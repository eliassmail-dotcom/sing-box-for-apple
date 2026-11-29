# B77: cold-start investigation (no change to LX.38, generator or hot reload)

Default behavior is identical to B76, including the single protective recovery. In Settings, below the diagnostic export button, enable "Диагностика: без повторного запуска" for an opt-in single attempt from the host app; disable it afterwards. Widget and On Demand starts are not controlled by this local preference. Log the pre-existing disconnect error only in that mode; the extra IPC may affect reproduction, so compare with ordinary mode.

Install Apple's VPN (Network Extension) diagnostic logging profile and capture sysdiagnose after an actual failed first attempt and a subsequent manual start. Preserve UTC timestamps and operation/attempt IDs. Compare same-build cold starts against OTA updates with VPN stopped and active. Correlate org.yc.vpn.lifecycle (bootstrap-probe, activation) with nesessionmanager, neagent, launchd, runningboardd and PlugInKit, crash/Jetsam evidence. A positive constructor marker establishes execution; its absence is not definitive. No config payload, subscription credentials or full install paths in new unified markers. No fixed memory cap assumption or speculative production architecture change.

Acceptance: identify the actual failed system stage; reproduce and verify targeted repair with zero recovery, not just successful second attempt.
