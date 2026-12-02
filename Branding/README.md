# xv icon refresh — approved 2 December 2026

The canonical approved master is `Branding/xv-master.png` (1254 × 1254 RGBA), SHA-256 `d8fb77b51165d91381562a084afb1a07b86631ecda755a6863d1f26219a4e7f2`, Git blob `b3a2b4de38ba83ccdaf19fee268d08e1179aab8a`. It supersedes the earlier olive-dot version. Preserve the approved white ribbon joining x and v, white dot, foreground overlap, dark olive-green background, upper highlight and fine lower wave lines. Do not redesign or recolor.

`scripts/render_xv_icons.py` checks the exact master hash, renders opaque light/dark/tinted iOS resources and transparent `Branding/xv-windows-1024.png`. The Windows derivative fits the entire artwork into the available square, with about 16px transparent padding per side at 1024px; it preserves the overhanging ribbon. Windows packaging must retain ICO sizes 16/24/32/48/64/128/256 and the stopped tray state.

The generated Apple commit and Windows icon blob SHA must be pinned in subsequent Apple and desktop release builds; do not silently reuse the earlier branding commit `ccf8b5b`. Any actual iOS build must complete the established signed personal OTA delivery and latest.json verification. Existing published/installed releases remain unchanged until replacement candidates are accepted. No core or configuration generator changes.
