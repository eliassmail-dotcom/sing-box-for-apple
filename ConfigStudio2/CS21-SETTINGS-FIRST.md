# CS 2.1 — Settings-first VPN client

Decision: 2026-12-03. Evolve B95/CS2 into an application with normal prepopulated settings, not a generator UI. The selected VPN profile is the context; sources and generation are infrastructure. Preserve CS2 and B96/LX47. Common architecture for iOS and Windows.

## Product navigation
- Application settings: appearance, diagnostics, update behavior, app integration.
- Active profile settings: nodes, automatic selection/groups, routing/services, DNS, connection/transport, chains, rule sets, LAN/Tailscale/LocalDev. Show the real values on first open, without downloading or creating settings. Use ordinary switches, choices and lists, not JSON labels.
- Advanced: source subscriptions, catalog, identity mapping, conditions, templates, topology, full JSON and runtime inspection. Reuse existing CS2 screens; no parallel editor for the same value.

## Model
- Source: exact last successfully accepted remote JSON or locally generated baseline, with profile identity and revision. Raw credentials remain private.
- Overrides: explicit per-profile user edits, stable tag/identity keyed; reset means inherit. Preserve existing LXProfileOverrides and CS01Policy semantics with explicit ownership/precedence; no double writes.
- Effective: lossless transformation of baseline; validate with core before saving/applying. Running: separately observed runtime config; never confuse with computed effective state.
- On refresh, rebase edits against new valid baseline; detect deleted/renamed reference conflicts, never retarget silently. Failure retains previous source/effective/running. Atomic persistence and rollback. Preserve unknown fields, ordered arrays, null/false/zero, both Corp, LocalDev, Tailscale, Gemini as ordinary routing, chains, fallback, FinalMask, Sniff Guard, direct frag.
- Ordinary screen back navigation may save validated edits, with cancel/discard and reset on each screen; no redundant confirmation. Apply to VPN transactionally; show pending vs applied accurately. No network request solely to open settings.

## Existing B95 integration points
- ConfigStudioView currently opens CS01WorkspaceView. CS01Session reconstructs the catalog from source, query, variables and policy. StudioTechnicalConfigView.reload already reads Profile.readAsync, applies LXProfileOverrides and separately queries runtime config; it is read-only. Reuse this profile-bound loading path.
- LocalGeneratorView.refreshGeneratedProfile already validates source, catalog and graph, verifies revision and persists with rollback checks. Extend this transaction instead of creating another generator. Remote profile updates must use the same baseline/rebase contract.

## Acceptance
- Semantic no-op JSON roundtrip, unknown fields and order preserved, remote/local and legacy CS2 migration. Per-profile isolation, no secrets in logs/export previews, no silent data loss.
- Existing values displayed and editable in ordinary settings. Edit DNS, routing, strategy and chain; cancel each screen; reset to inherited value; apply while connected with rollback on error.
- Refresh server set while retaining valid edits; show conflicts for removed targets. Preserve current profile on failed refresh. All existing CS2/LX regression tests, compiler parity across iOS and Windows; device checks Corp, Tailscale, LocalDev, Wi-Fi/LTE.
- iOS completion requires successful tests, IPA, personal signature, OTA publication and readback of matching latest.json. Windows signed candidate and independent acceptance.

Do not change an already published build number or interrupt B96. Release number assigned after checking concurrent branches. This document is a design baseline, not implementation or a completed release.
