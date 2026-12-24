# netwich-core (Windows, macOS, Linux)

A tiny, zero-dependency Rust multi-interface proxy engine that runs anywhere without admin rights, drivers, or Electron bloat.

It binds individual TCP flows directly to each active adapter using native OS controls:
- **macOS**: `IP_BOUND_IF` / `IPV6_BOUND_IF`
- **Windows**: `IP_UNICAST_IF` / `IPV6_UNICAST_IF` (big-endian interface index)
- **Linux**: `SO_BINDTODEVICE`

## Build

```bash
cd netwich-core
cargo test
cargo build --release
```

## Usage

List active adapters and their OS interface indices:

```bash
netwich-core links
```

Start the unified SOCKS5 + HTTP CONNECT + plain HTTP proxy on `127.0.0.1:1080`:

```bash
# Combine all active links
netwich-core proxy --port 1080 --mode stack

# Prefer the first link, fail over after 3 consecutive errors
netwich-core proxy --port 1080 --mode failover

# Keep each site (including .co.in / banking portals) pinned to one link for 10 min
netwich-core proxy --port 1080 --mode sticky
```

### Windows system proxy helper

Enable (backs up your existing proxy settings first):

```powershell
.\scripts\windows-proxy.ps1 enable -Port 1080 -IncludeHttp
```

Restore your exact previous settings:

```powershell
.\scripts\windows-proxy.ps1 disable
```

Note: Local/LAN addresses (`localhost`, `127.*`, `10.*`, `172.16-31.*`, `192.168.*`) are always bypassed automatically.
