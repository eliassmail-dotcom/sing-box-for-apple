#include <TargetConditionals.h>
#if TARGET_OS_IOS
#include <os/log.h>
#include <unistd.h>

// No App Group, Foundation, Go calls, file I/O or network I/O here.
// A positive marker proves this constructor ran; absence alone is not proof
// that launchd did not spawn the process (dyld may fail earlier).
__attribute__((constructor, used))
static void yc_extension_first_light(void) {
    os_log_t log = os_log_create("org.yc.vpn.lifecycle", "bootstrap-probe");
    os_log_with_type(log, OS_LOG_TYPE_DEFAULT,
                     "tunnel.dyld.constructor.entered pid=%{public}d", getpid());
}
#endif
