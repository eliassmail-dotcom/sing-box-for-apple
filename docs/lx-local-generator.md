# Local generator v2 — stage 1

Pinned cloud source: yfvlconf `ed5ebf15520707a1b0996aced6aec7b86dc24631`, version **2.0.0-alpha.64 (candidate)**. The alpha.61 baseline remains pinned for regression comparison; the exact alpha.64 deterministic delta is checked by the parity script.
The deterministic compiler and option validator are copied from the pinned source; cloud authentication, cloud storage, profile HTTP handlers and server-side caches are not embedded. The historical alpha.61 deterministic source SHA-256 (trimmed trailing whitespace) is `df75f657a2c70c1a2834f0cac080c28b81e31f96b98f9a8381a94dd94d8ba21e`.

## Scope

Settings → Local Generator is the isolated reserve for the cloud JSON generation endpoint. It does not use or rewrite Config Studio settings, or alter existing remote subscriptions. Input is the provider's HTTPS URL or pasted subscription/JSON node list. Native URLSession uses the alpha.61 Happ request first, falls back to sing-box-LX, and strips HWID on cross-origin redirects. The last successful exact-source subscription can be reused for up to 30 minutes. Settings and cached nodes are stored in private, protected, backup-excluded app storage. No server tokens or credentials are embedded.

All applicable alpha.64 query flags and source environment inputs are exposed. `core=lx` is fixed; Windows is export-only. Supply the same provider URL, filtering variables and GEMINI_NODES as the cloud deployment for equivalent output. Cloud-only authentication and archive/storage settings are not client settings.

Tailscale mode in generator: Off (tail=false), Direct (tail=true, no detour), VPN (tail=true&tail_vpn=true, detour Стратегия). Existing profiles default to Direct when enabled. State directory and MagicDNS/tailnet routes remain unchanged. Physical-device validation is required for LTE connectivity.

The compiler runs in an isolated network-disabled WebKit context. The output uses the same DNS, routes, SRS URLs, selectors, groups, chains, corporate OpenConnect, Tailscale and LocalDev opt-ins as the pinned source. It is independent of Yandex Cloud Functions, not independent of all Internet services: the provider and any remote SRS still need connectivity or usable existing caches. Local archive management and configurable node pools belong to later Config Studio stages.

Generate JSON only, export, save a local profile, or explicitly generate and start. Local profiles are separate from existing cloud profiles. Before activation, the current Libbox validates the config, then the existing transactional selection/reload path is used. On failure the previous selection is restored and the previous tunnel configuration is restored where possible.

## Verification

`node scripts/test_local_generator_v2.mjs [path/to/pinned/yfvlconf/app/index.js]` compares the WebKit adapter against the original deterministic code with native Node crypto/IP/base64 functions and synthetic subscription fixtures. The optional cloud path confirms exact source identity. XCTest covers native WebKit, source headers, invalid flags and Libbox validation. A physical signed-device test is required to establish actual VPN connectivity.

Sniff Guard and explicit provider TLS FinalMask coexist with `override: false`: node settings win. `lx40=true` mirrors the cloud URLTest policy migration. Both features are covered by offline compiler parity.
