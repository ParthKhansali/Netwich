<div align="center">
  <img src="App/Resources/netwich-mark-dark.svg" alt="Netwich logo" width="84" height="84">
  <h1>Netwich</h1>
  <p><b>Stack your connections. Keep every transfer alive.</b></p>
  <p>Combine Wi-Fi, Ethernet, and USB-tethered 5G/4G on your Mac (and Windows via <code>netwich-core</code>), with dynamic work-stealing downloads, sticky banking/call rules, DNS-over-HTTPS, and mobile data cap guards.</p>

  <p>
    <a href="https://github.com/ParthKhansali/Netwich/actions/workflows/ci.yml"><img src="https://github.com/ParthKhansali/Netwich/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
    <a href="https://github.com/ParthKhansali/Netwich/releases/latest"><img src="https://img.shields.io/github/v/release/ParthKhansali/Netwich?label=release" alt="Release"></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License"></a>
    <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14+">
    <img src="https://img.shields.io/badge/Windows-netwich--core-0078D4" alt="Windows netwich-core">
    <img src="https://img.shields.io/badge/Swift-6-orange" alt="Swift 6">
  </p>

  <p>
    <sub>Runs 100% locally. No cloud relay, no subscriptions, no accounts, and zero telemetry.</sub>
  </p>
</div>

---

<p align="center">
  <img src="docs/assets/netwich-banner.jpg" alt="Netwich Architectural Blueprint" width="100%">
</p>

## Why Netwich

When broadband slows down, stalls, or drops out, you already have a second pipe sitting in your pocket. Netwich puts your Wi-Fi, Ethernet, and USB-tethered phone to work together, without paying for a monthly bonding VPN or routing your traffic through a third-party server.

* **4 One-Click Modes**: **Smart Stack** (weighted least-connections across all links), **Failover** (primary link with automatic switch on dropout), **Sticky** (pins each site to one IP for 10 min so logins never bounce), and **Data Saver** (keeps background traffic off metered hotspots).
* **Zero-Admin Dynamic Downloads**: Split files into concurrent byte-range chunks with IDM-style **work stealing** (fast links automatically split and finish slow lagging chunks). Works without an admin password.
* **Built for Real-World Networks**: One-click presets pin Indian banking/UPI sites (HDFC, ICICI, SBI, Axis, Kotak, Razorpay, Paytm, PhonePe, IRCTC) and video calls (Zoom, Meet, Teams, Webex, Discord) to one stable link. Private LAN/localhost addresses bypass automatically.
* **Mobile Data Cap Guards**: Mark a hotspot as metered with a daily cap (500 MB to 5 GB). Get warned at 80% and auto-stop new routing at 100%.
* **Cached DNS & DNS-over-HTTPS (DoH)**: Built-in TTL DNS cache with optional Cloudflare (`1.1.1.1`), Google (`8.8.8.8`), or Quad9 (`9.9.9.9`) DoH to work around slow or filtered ISP resolvers.
* **Diagnostics & Live Flow Inspector**: Measure per-adapter RTT, jitter, packet loss, public IP, gateway, captive portals, and DNS health, plus watch live SOCKS5 and HTTP flows in real time.
* **Full Download Manager**: Batch link import, global speed limit, max concurrent queue, auto-categorized subfolders, refresh expired signed links (403/410) without losing progress, SHA-256 / MD5 verification, and Chrome/Brave/Edge/Arc/Firefox extensions.
* **Lightweight & Cross-Platform**: Native SwiftUI macOS app (~18 MB with embedded extensions and dark + light themes), plus **`netwich-core`**, a 445 KB zero-dependency Rust binary for **Windows, macOS, and Linux**.

<p align="center">
  <img src="docs/screenshots/netwich-dashboard.jpg" alt="Netwich native macOS dashboard" width="100%">
</p>

---

## How It Works

Netwich runs a unified **SOCKS5 + HTTP CONNECT + plain HTTP** proxy on `127.0.0.1:1080` and binds individual outbound TCP sockets directly to physical adapters using native OS controls (`IP_BOUND_IF` on macOS, `IP_UNICAST_IF` on Windows, `SO_BINDTODEVICE` on Linux):

<p align="center">
  <img src="docs/assets/netwich-architecture.svg" alt="Netwich Socket Binding Architecture" width="100%">
</p>

---

## Dynamic Work-Stealing Downloads

Static chunking stalls when one link is slower than another. Netwich partitions files into byte-range segments across active adapters and dynamically steals the remaining tail of lagging chunks whenever a fast worker finishes early:

<p align="center">
  <img src="docs/assets/netwich-chunked-downloads.svg" alt="Multi-Link Chunked Downloads" width="100%">
</p>

Chunks stream straight to disk via lock-free positional writes (`pwrite`), auto-rename on collision so existing files are never overwritten, verify optional SHA-256 / MD5 hashes, and fall back cleanly if a server ignores range headers.

---

## Resilient Failover & Diagnostics

Background TCP probes check each adapter directly every 12 seconds. If an interface loses upstream internet, hits a captive portal, or starts dropping packets, Netwich shifts new flows to surviving adapters without disrupting your session:

<p align="center">
  <img src="docs/assets/netwich-failover.svg" alt="Zero-Drop Resilient Failover" width="100%">
</p>

---

## Quick Start

### macOS App (Recommended)

1. Download `Netwich-<version>.dmg` from the [latest release](https://github.com/ParthKhansali/Netwich/releases/latest) and drag **Netwich** into **Applications**.
2. First launch note: releases are ad-hoc signed. If macOS blocks it, open **System Settings > Privacy & Security > Open Anyway**.
3. Start adding downloads immediately (zero admin password needed), or flip **System proxy** in the sidebar to route system-wide TCP traffic through Netwich.
4. Plug in your phone via USB and turn on **USB Tethering** (or Personal Hotspot on iPhone) to add a second link.

### Windows, Linux & macOS CLI (`netwich-core`)

`netwich-core` is a tiny, zero-dependency Rust engine supporting **Windows** (`IP_UNICAST_IF`), **macOS** (`IP_BOUND_IF`), and **Linux** (`SO_BINDTODEVICE`):

```bash
cd netwich-core
cargo build --release

# Inspect detected physical adapters and interface indices
./target/release/netwich-core links

# Start unified SOCKS5 + HTTP proxy on 127.0.0.1:1080
./target/release/netwich-core proxy --port 1080 --mode sticky
```

On Windows, use [`netwich-core/scripts/windows-proxy.ps1`](netwich-core/scripts/windows-proxy.ps1) to safely snapshot, enable (with LAN bypass), and restore system proxy settings:

```powershell
.\netwich-core\scripts\windows-proxy.ps1 enable -Port 1080 -IncludeHttp
.\netwich-core\scripts\windows-proxy.ps1 disable
```

See [`netwich-core/README.md`](netwich-core/README.md) for full details.

### Browser Extension (macOS & Windows)

Unzip `Netwich-Extension-Chromium-<version>.zip` (Chrome, Brave, Edge, Arc) or `Netwich-Extension-Firefox-<version>.zip` from the release page, enable Developer mode, and load unpacked. The extension talks only to `127.0.0.1:19288-19290`, and Netwich rejects regular web origins with HTTP 403.

### Terminal Proxy Shortcut

In the app, press `Cmd+Shift+C` (or click the terminal icon in the sidebar) to copy:

```bash
export ALL_PROXY=socks5h://127.0.0.1:1080 HTTP_PROXY=http://127.0.0.1:1080 HTTPS_PROXY=http://127.0.0.1:1080
```

---

## Honest Limitations

* **Single TCP stream limit**: A single-connection browser speed test uses one adapter at a time. Multi-connection apps and parallel downloads stack both links.
* **TCP only**: HTTP/3 (QUIC/UDP) bypasses TCP proxies and uses the OS default route directly.
* **Windows validation**: `netwich-core` compiles and passes tests on macOS and in our cross-platform GitHub Actions CI matrix (`macos-15`, `windows-latest`, `ubuntu-latest`). The macOS SwiftUI app is macOS 14+ only.

---

## Building from Source

```bash
# Run Swift tests (46 unit tests)
swift test

# Build Netwich.app + re-bundle extensions
./Scripts/build.sh

# Build DMG + extension ZIPs
./Scripts/package.sh

# Run Rust cross-platform core tests
cd netwich-core && cargo test && cargo build --release
```

### Engineering & Case Study

* [Netwich engineering audit](docs/ANALYSIS.md)
* [Socket binding & architecture notes](docs/DESIGN.md)
* [Test plan](docs/TESTING.md)
* [Building a Multi-Network Bandwidth Aggregator in Swift](https://parthkhansali.tech/notes/building-multi-network-bandwidth-aggregator-swift-ip-bound-if/)

## License

MIT License. Built by [Parth Khansali](https://github.com/ParthKhansali).
