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
* **Zero-Polling USB Auto-Tether**: Plug in an Android phone over USB and Netwich wakes on kernel IOKit attach events (`IOUSBHostDevice`, 0 timers and 0 polling when unplugged), starts `tetherkit-cli` via one-time passwordless `sudo`, grabs DHCP, and sets the Darwin `-ifscope feth0` route so Wi-Fi and mobile data stack automatically. iPhone USB works natively via macOS with no driver. On Windows/Linux, `netwich-core` watches for newly attached adapters automatically.
* **Lightweight & Cross-Platform**: Native SwiftUI + Metal macOS app (~15 MB Release build, ~56 MB RAM, ~0.2% idle CPU, OLED obsidian UI, 7-day per-adapter data usage chart with zero Location Services permission, hide-to-menu-bar on close by default, and embedded extensions), plus **`netwich-core`**, a zero-dependency Rust binary for **Windows, macOS, and Linux**.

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

Optional if you only use system-wide routing or paste URLs, recommended if you want browser downloads captured automatically.

On macOS, both browser extensions are already bundled inside `Netwich.app`, so you only need the DMG (no separate ZIP download). Open **Downloads > Browser Extension** (the prompt banner in **Downloads > Queue** hides itself once connected). Click **Add to `<Browser>`**: Netwich copies the unpacked folder path automatically and asks macOS once for optional Automation access to open `brave://extensions` (or `chrome://extensions`) directly in a new tab. If declined, or on Firefox/Zen, it opens a local guide tab inside that browser (blocked with HTTP 403 for normal websites and guarded by a per-launch token). Safari routes automatically via **Start Stacking** and does not need an extension.

The extension identifies itself (`X-Netwich-Extension` / `X-Netwich-Client`) so connected browsers show a live **Connected** pill, and the in-app **Check** button verifies bridge health without dumping raw JSON into a tab. Standalone extension ZIPs stay on GitHub Releases strictly for Firefox signing and Windows/Linux `netwich-core` users.

### USB Tethering

* **iPhone USB**: Native on macOS (`en5`/`en6`). Turn on Personal Hotspot and trust your Mac.
* **Android USB (macOS)**: Uses [TetherKit](https://github.com/XiaoMiku01/TetherKit) (`tetherkit-cli`) automatically when installed. With the one-time `sudoers` rule shown inside **Connections > USB Tethering**, Netwich uses kernel IOKit USB attach/detach events (zero polling) to connect `feth0` and add a scoped route automatically whenever you plug in your phone. Note: stock `tetherkit-cli 0.1.5` has an upstream `std::this_thread::yield()` idle busy-spin in `src/core/bridge.cc` that pins one core; using adaptive backoff drops idle CPU from ~97% to ~0.4%.
* **Windows**: Android and iPhone USB tethering expose native RNDIS/NCM adapters. `netwich-core` refreshes adapters automatically so newly plugged phones join without restarting the proxy.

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
# Run Swift tests (46 unit tests + 6 opt-in integration tests)
swift test

# Build Release Netwich.app + re-bundle extensions + install single /Applications/Netwich.app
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
* [How Netwich bonds Wi-Fi, Ethernet, and USB tethering on macOS](https://www.parthkhansali.tech/notes/bond-wifi-ethernet-usb-tethering-macos-ip-bound-if/)
* [Four bugs I found while building Netwich](https://www.parthkhansali.tech/notes/netwich-socket-pitfalls/)

## License

MIT License. Built by [Parth Khansali](https://github.com/ParthKhansali).
