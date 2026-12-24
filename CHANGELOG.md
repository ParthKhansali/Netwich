# Changelog

## 0.2.0

### Core Networking & Reliability
- Unified SOCKS5 + HTTP CONNECT + plain HTTP proxy on `127.0.0.1:1080`.
- Keep local proxy running while system proxy is off so multi-link downloads work without administrator prompts.
- Added 4 operating modes: Smart Stack, Failover, Sticky (10-minute eTLD+1 affinity including `.co.in`), and Data Saver.
- Added custom domain routing rules with one-click presets for Indian banking/UPI, video calls, OS update pausing, and LAN/local direct bypass.
- Added TTL-aware DNS cache with optional RFC 8484 DNS-over-HTTPS (Cloudflare `1.1.1.1`, Google `8.8.8.8`, Quad9 `9.9.9.9`).
- Added background TCP health and RTT prober (`LinkProber`) bound via `IP_BOUND_IF`.
- Added per-link daily RX/TX tracker (`DataUsageTracker`) with 7-day history, metered flags, 80% warnings, and 100% cap enforcement.
- Added `NetworkDiagnostics` inspecting gateway, scoped routes, public IP, RTT, jitter, packet loss, captive portals, and DNS latency.
- Snapshotted and restored proxy bypass domains (and optional HTTP/HTTPS web proxy settings) in `SystemProxyManager`.
- Fixed flow counter imbalance on pinned requests, accept-loop race condition, per-packet lock contention, live total byte reporting, and GCD thread starvation under long-lived tunnels.

### Download Engine
- Added IDM-style dynamic work stealing (`stealHalfOfLargestRemainingChunk`) so fast links split and finish lagging chunks.
- Fixed real `URLSessionDataTask` cancellation on pause, cancel, and quit.
- Added per-chunk link failover so a single link drop no longer resets the full download.
- Added global token-bucket speed limiter, max concurrent downloads queue, auto-categorized subfolders, batch URL import, collision-safe renaming, RFC 5987 `filename*` parsing, expired-link refresh without losing progress, and SHA-256 / MD5 verification.
- Fixed test isolation by adding optional `historyFileURL` to `DownloadManager`.

### UI, Extension & Cross-Platform
- Added adaptive Dark and Light mode across the entire macOS SwiftUI app, respecting Reduce Motion and Reduce Transparency.
- Added `Connections` page (Live Flows, Routing Rules & Presets, USB Tethering), `Diagnostics` page, and tabbed `Settings` (`General`, `Network & DNS`, `Downloads`, `Data Caps`, `Setup`, `About`).
- Upgraded `MenuBarExtra` with mode switcher, RTT per adapter, and quick proxy copy command.
- Fixed `Zero KB` display, missing `Sockets` SF Symbol, locale comma formatting on loopback ports, redundant `+ New` button, and extension reveal folder mismatch.
- Removed hardcoded `"1.8x Speed"` and `"+80% Throughput"` strings from the browser extension; fixed `/confirm` download ID handoff and added `POST /mode`.
- Added `netwich-core`: zero-dependency Rust multi-interface SOCKS5/HTTP proxy for Windows (`IP_UNICAST_IF`), macOS (`IP_BOUND_IF`), and Linux (`SO_BINDTODEVICE`), plus `windows-proxy.ps1` helper and CI matrix.

## 0.1.0
- Initial Netwich release with SwiftUI interface, SOCKS5 `IP_BOUND_IF` proxy, parallel chunked downloader, browser extension bridge, and DMG packaging.
