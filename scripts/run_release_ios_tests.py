#!/usr/bin/env python3
"""Release XCTest: one warm simulator, separate hosts, infrastructure-only retry."""
import argparse
import json
import pathlib
import signal
import subprocess
import threading
import time

def call(args, timeout, check=True):
    print("+", " ".join(args), flush=True)
    return subprocess.run(args, check=check, timeout=timeout)

def cleanup(udid):
    if not udid:
        return
    for action in ("shutdown", "delete"):
        try:
            call(["xcrun", "simctl", action, udid], 45, check=False)
        except subprocess.TimeoutExpired:
            print(f"::warning::simctl {action} timed out; abandoning {udid}", flush=True)
            break

def recover_service():
    print("::warning::Recover CoreSimulator after confirmed infrastructure failure", flush=True)
    try:
        call(["killall", "-TERM", "com.apple.CoreSimulator.CoreSimulatorService"], 15, check=False)
    except subprocess.TimeoutExpired:
        pass
    time.sleep(5)

def candidates():
    data = json.loads(subprocess.check_output(["xcrun","simctl","list","devices","available","-j"], timeout=60))
    devices = list(dict.fromkeys((runtime, d["deviceTypeIdentifier"], d["name"])
        for runtime, group in data["devices"].items() if ".iOS-" in runtime
        for d in group if d["isAvailable"] and d["name"].startswith("iPhone")))
    devices.sort(key=lambda d: (d[2] == "iPhone 18 Pro", d[2]))
    assert devices, "No usable iPhone simulator"
    return devices

def boot(devices, attempt):
    runtime, device_type, name = devices[min(attempt, len(devices)-1)]
    udid = None
    try:
        udid = subprocess.check_output(["xcrun","simctl","create",f"release-ci-{attempt+1}",device_type,runtime], timeout=90,text=True).strip()
        assert udid
        call(["xcrun","simctl","boot",udid],90)
        call(["xcrun","simctl","bootstatus",udid,"-b"],240)
        return udid
    except BaseException:
        cleanup(udid)
        raise

def read_summary(result):
    # The simulator image may be CPU-starved after test execution. Keep the
    # result bundle as the sole source of truth, but retry its extraction
    # without repeating successful tests or accepting console-only evidence.
    for attempt in range(3):
        try:
            value = json.loads(subprocess.check_output(
                ["xcrun","xcresulttool","get","test-results","summary","--path",str(result),"--format","json"],
                timeout=180, stderr=subprocess.PIPE))
            if isinstance(value, dict) and all(k in value for k in ("passedTests","failedTests","skippedTests")):
                return value
            print(f"::warning::Incomplete XCTest summary {result}: {value}", flush=True)
        except (subprocess.CalledProcessError,subprocess.TimeoutExpired,ValueError) as error:
            print(f"::warning::XCTest summary {result} attempt {attempt+1}: {error}", flush=True)
        time.sleep(5)
    return None

def run_test(name, selection, udid, attempt):
    result = pathlib.Path(f"build/CI-{name}-{attempt+1}.xcresult")
    log = pathlib.Path(f"build/CI-{name}-{attempt+1}.log")
    # Use the exact test manifest from build-for-testing instead of resolving
    # the Swift package graph again in each test session.
    manifests = list(pathlib.Path("build/DerivedData/Build/Products").glob("SFI*.xctestrun"))
    assert len(manifests) == 1, ("Expected one SFI test manifest", manifests)
    args = ["xcodebuild","test-without-building","-xctestrun",str(manifests[0].resolve()),
        *selection,
        "-parallel-testing-enabled","NO","-test-timeouts-enabled","YES",
        "-default-test-execution-time-allowance","120","-maximum-test-execution-time-allowance","300",
        "-resultBundlePath",str(result.resolve()),"-destination",f"platform=iOS Simulator,id={udid}",
        "ARCHS=arm64","CODE_SIGN_IDENTITY=-"]
    print("+", " ".join(args), flush=True)
    # Preserve complete logs, but collapse the repetitive duplicate-class
    # warnings in the live console. They remain available for diagnosis.
    start = time.monotonic()
    with log.open("w") as out:
        proc = subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
            text=True,errors="replace",bufsize=1,start_new_session=True)
        def pump():
            duplicate = 0
            for line in proc.stdout:
                out.write(line)
                if "is implemented in both" in line:
                    duplicate += 1
                    if duplicate > 1:
                        continue
                print(line,end="",flush=True)
            if duplicate > 1:
                print(f"{duplicate} duplicate-class warnings; full log: {log}",flush=True)
        thread = threading.Thread(target=pump)
        thread.start()
        try:
            code = proc.wait(timeout=900)
        except subprocess.TimeoutExpired:
            try:
                import os
                os.killpg(proc.pid,signal.SIGTERM)
                proc.wait(timeout=20)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid,signal.SIGKILL)
                proc.wait()
            code = 124
        finally:
            thread.join()
    print(f"CI_SESSION {name} wall={time.monotonic()-start:.1f}s rc={code}",flush=True)
    summary = read_summary(result) if result.is_dir() else None
    return code,summary,result,log

def is_infra(summary, log, code):
    if summary is not None:
        return (summary.get("passedTests")==0 and summary.get("failedTests")==1
            and any("test runner hung before establishing connection" in f.get("failureText","").lower()
                for f in summary.get("testFailures",[])))
    lower = log.read_text(errors="replace").lower()
    # A timeout before XCTest reports any suite/case start is a startup
    # failure, not a passed test. Retry on a fresh simulator; never retry an
    # assertion or accept missing xcresult evidence.
    no_started = not any(marker in lower for marker in ("test case ", "test suite ", "test started", "testing started"))
    return no_started and (code == 124 or any(marker in lower for marker in
        ("dtservicehub","deviceservice.lockdown","test runner hung before establishing connection")))

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--expected-tests",type=int,required=True)
    args=parser.parse_args()
    devices=candidates()
    graph="SFUnitTests/CS012FoundationTests/testHappUUIDsConnectionPolicyAndCoreGraph"
    # This graph test previously triggered UIKit teardown crashes if its
    # WebKit host was shared. Keep process isolation, not device isolation.
    groups=[("graph",["-only-testing:"+graph],1),
        ("functional",["-only-testing:SFUnitTests","-skip-testing:"+graph],args.expected_tests-1)]
    results=[]
    udid=None
    try:
        for name,selection,expected in groups:
            for attempt in range(3):
                if udid is None:
                    try:
                        udid=boot(devices,attempt)
                    except (subprocess.CalledProcessError,subprocess.TimeoutExpired):
                        if attempt==2:
                            raise
                        recover_service()
                        continue
                code,summary,result,log=run_test(name,selection,udid,attempt)
                if code==0:
                    assert summary is not None and summary["failedTests"]==0 and summary["skippedTests"]==0 and summary["passedTests"]==expected,(name,summary)
                    results.append(result)
                    break
                if attempt==2 or not is_infra(summary,log,code):
                    raise SystemExit(f"XCTest {name} failed ({code}); no assertion retry")
                cleanup(udid)
                udid=None
                recover_service()
            else:
                raise SystemExit(f"XCTest {name} did not complete")
        assert len(results)==2
        call(["xcrun","xcresulttool","merge",*[str(r) for r in results],"--output-path","build/B51.xcresult"],120)
        summary=read_summary(pathlib.Path("build/B51.xcresult"))
        assert summary is not None, "Merged XCTest summary unavailable"
        assert summary["passedTests"]==args.expected_tests and summary["failedTests"]==0 and summary["skippedTests"]==0,summary
        print("CI_ALL_FUNCTIONAL_TESTS_OK",args.expected_tests,flush=True)
    finally:
        cleanup(udid)

if __name__=="__main__":
    main()
