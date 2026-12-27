mod links;
mod scheduler;
mod socket;

use scheduler::{is_local_or_private, Mode, Scheduler};
use std::io::{Read, Write};
use std::net::{Shutdown, TcpListener, TcpStream, ToSocketAddrs};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cmd = args.first().map(String::as_str).unwrap_or("links");

    match cmd {
        "links" => {
            let found = links::discover(None);
            if found.is_empty() {
                println!("No active physical network adapters found.");
                return;
            }
            println!("{:<22} {:<6} {:<6} {:<6}", "ADAPTER", "INDEX", "IPv4", "IPv6");
            for l in found {
                println!(
                    "{:<22} {:<6} {:<6} {:<6}",
                    l.name,
                    l.index,
                    if l.supports_v4 { "yes" } else { "no" },
                    if l.supports_v6 { "yes" } else { "no" }
                );
            }
        }
        "proxy" => {
            let mut port: u16 = 1080;
            let mut mode = Mode::Stack;
            let mut filter: Option<Vec<String>> = None;
            let mut hotplug = true;
            let mut i = 1;
            while i < args.len() {
                match args[i].as_str() {
                    "--port" if i + 1 < args.len() => {
                        port = args[i + 1].parse().unwrap_or(1080);
                        i += 1;
                    }
                    "--mode" if i + 1 < args.len() => {
                        mode = Mode::parse(&args[i + 1]);
                        i += 1;
                    }
                    "--links" if i + 1 < args.len() => {
                        filter = Some(
                            args[i + 1]
                                .split(',')
                                .map(|s| s.trim().to_string())
                                .filter(|s| !s.is_empty())
                                .collect(),
                        );
                        i += 1;
                    }
                    "--no-hotplug" => {
                        hotplug = false;
                    }
                    _ => {}
                }
                i += 1;
            }

            let found = links::discover(filter.as_deref());
            println!("netwich-core 0.2.0");
            println!("Listening on 127.0.0.1:{port} (SOCKS5 + HTTP CONNECT + HTTP, mode: {mode:?})");
            for l in &found {
                println!("  link: {} (index {}, v4={}, v6={})", l.name, l.index, l.supports_v4, l.supports_v6);
            }
            if found.is_empty() {
                eprintln!("warning: no physical adapters discovered; falling back to OS default route.");
            }

            let sched = Arc::new(Scheduler::new(found, mode));
            let listener = TcpListener::bind(("127.0.0.1", port)).unwrap_or_else(|e| {
                eprintln!("failed to bind 127.0.0.1:{port}: {e}");
                std::process::exit(1);
            });

            // Lightweight adapter hot-plug refresh so USB tethered phones plugged in
            // on Windows/Linux/macOS join automatically without restarting netwich-core.
            if hotplug {
                let watch_sched = Arc::clone(&sched);
                let watch_filter = filter.clone();
                let interval = if cfg!(target_os = "windows") {
                    Duration::from_secs(12)
                } else {
                    Duration::from_secs(8)
                };
                thread::spawn(move || loop {
                    thread::sleep(interval);
                    let fresh = links::discover(watch_filter.as_deref());
                    let (added, removed) = watch_sched.refresh_links(fresh);
                    for name in added {
                        println!("  + link attached: {name}");
                    }
                    for name in removed {
                        println!("  - link detached: {name}");
                    }
                });
            }

            // Periodic lightweight stats ticker
            let stats_sched = Arc::clone(&sched);
            thread::spawn(move || loop {
                thread::sleep(Duration::from_secs(15));
                let rows = stats_sched.stats();
                if rows.iter().any(|r| r.2 + r.3 > 0) {
                    let summary: Vec<String> = rows
                        .into_iter()
                        .map(|(n, busy, rx, tx, up)| {
                            format!("{n}[{}]: busy={busy} rx={}KB tx={}KB", if up { "up" } else { "dn" }, rx / 1024, tx / 1024)
                        })
                        .collect();
                    println!("{}", summary.join(" | "));
                }
            });

            for stream in listener.incoming() {
                if let Ok(client) = stream {
                    let s = Arc::clone(&sched);
                    thread::Builder::new()
                        .stack_size(256 * 1024)
                        .spawn(move || handle_client(client, s))
                        .ok();
                }
            }
        }
        _ => {
            println!("Usage: netwich-core <links|proxy [--port 1080] [--mode stack|failover|sticky] [--links en0,en5] [--no-hotplug]>");
        }
    }
}

fn handle_client(client: TcpStream, sched: Arc<Scheduler>) {
    let _ = client.set_nodelay(true);
    let _ = client.set_read_timeout(Some(Duration::from_secs(15)));
    let mut peek = [0u8; 1];
    if client.peek(&mut peek).ok() != Some(1) {
        return;
    }
    let _ = client.set_read_timeout(None);
    if peek[0] == 0x05 {
        handle_socks5(client, sched);
    } else {
        handle_http(client, sched);
    }
}

fn handle_socks5(mut client: TcpStream, sched: Arc<Scheduler>) {
    let mut hdr = [0u8; 2];
    if client.read_exact(&mut hdr).is_err() || hdr[0] != 0x05 || hdr[1] == 0 {
        return;
    }
    let mut methods = vec![0u8; hdr[1] as usize];
    if client.read_exact(&mut methods).is_err() {
        return;
    }
    if client.write_all(&[0x05, 0x00]).is_err() {
        return;
    }

    let mut req = [0u8; 4];
    if client.read_exact(&mut req).is_err() || req[0] != 0x05 || req[1] != 0x01 {
        let _ = client.write_all(&[0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        return;
    }

    let host = match req[3] {
        0x01 => {
            let mut b = [0u8; 4];
            if client.read_exact(&mut b).is_err() {
                return;
            }
            format!("{}.{}.{}.{}", b[0], b[1], b[2], b[3])
        }
        0x03 => {
            let mut len = [0u8; 1];
            if client.read_exact(&mut len).is_err() || len[0] == 0 {
                return;
            }
            let mut b = vec![0u8; len[0] as usize];
            if client.read_exact(&mut b).is_err() {
                return;
            }
            match String::from_utf8(b) {
                Ok(s) => s,
                Err(_) => return,
            }
        }
        0x04 => {
            let mut b = [0u8; 16];
            if client.read_exact(&mut b).is_err() {
                return;
            }
            std::net::Ipv6Addr::from(b).to_string()
        }
        _ => return,
    };

    let mut port_bytes = [0u8; 2];
    if client.read_exact(&mut port_bytes).is_err() {
        return;
    }
    let port = u16::from_be_bytes(port_bytes);

    match dial_scheduled(&host, port, &sched) {
        Ok((outbound, chosen_name)) => {
            if client.write_all(&[0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]).is_err() {
                if let Some(n) = chosen_name {
                    sched.release(&n, 0, 0, true);
                }
                return;
            }
            let (rx, tx) = relay(client, outbound);
            if let Some(n) = chosen_name {
                sched.release(&n, rx, tx, true);
            }
        }
        Err(_) => {
            let _ = client.write_all(&[0x05, 0x04, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        }
    }
}

fn handle_http(mut client: TcpStream, sched: Arc<Scheduler>) {
    let mut buf = Vec::with_capacity(2048);
    let mut chunk = [0u8; 2048];
    let header_end = loop {
        match client.read(&mut chunk) {
            Ok(0) | Err(_) => return,
            Ok(n) => {
                buf.extend_from_slice(&chunk[..n]);
                if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                    break pos;
                }
                if buf.len() > 16_384 {
                    return;
                }
            }
        }
    };
    let head = String::from_utf8_lossy(&buf[..header_end]).into_owned();
    let leftover = &buf[header_end + 4..];
    let mut lines = head.split("\r\n");
    let first = match lines.next() {
        Some(l) => l,
        None => return,
    };
    let parts: Vec<&str> = first.split_whitespace().collect();
    if parts.len() < 2 {
        return;
    }

    if parts[0].eq_ignore_ascii_case("CONNECT") {
        let (host, port) = parse_authority(parts[1], 443);
        match dial_scheduled(&host, port, &sched) {
            Ok((mut outbound, chosen)) => {
                if client.write_all(b"HTTP/1.1 200 Connection Established\r\n\r\n").is_err() {
                    if let Some(n) = chosen {
                        sched.release(&n, 0, 0, true);
                    }
                    return;
                }
                let mut init_tx = 0u64;
                if !leftover.is_empty() && outbound.write_all(leftover).is_ok() {
                    init_tx = leftover.len() as u64;
                }
                let (rx, tx) = relay(client, outbound);
                if let Some(n) = chosen {
                    sched.release(&n, rx, tx + init_tx, true);
                }
            }
            Err(_) => {
                let _ = client.write_all(b"HTTP/1.1 502 Bad Gateway\r\n\r\n");
            }
        }
    } else if let Some(rest) = parts[1].strip_prefix("http://") {
        let (authority, path) = match rest.find('/') {
            Some(pos) => (&rest[..pos], &rest[pos..]),
            None => (rest, "/"),
        };
        let (host, port) = parse_authority(authority, 80);
        let ver = parts.get(2).copied().unwrap_or("HTTP/1.1");
        let mut rebuilt = format!("{} {} {}\r\n", parts[0], path, ver);
        for line in lines {
            if !line.to_ascii_lowercase().starts_with("proxy-connection:") {
                rebuilt.push_str(line);
                rebuilt.push_str("\r\n");
            }
        }
        rebuilt.push_str("\r\n");

        match dial_scheduled(&host, port, &sched) {
            Ok((mut outbound, chosen)) => {
                let _ = outbound.write_all(rebuilt.as_bytes());
                let _ = outbound.write_all(leftover);
                let init_tx = (rebuilt.len() + leftover.len()) as u64;
                let (rx, tx) = relay(client, outbound);
                if let Some(n) = chosen {
                    sched.release(&n, rx, tx + init_tx, true);
                }
            }
            Err(_) => {
                let _ = client.write_all(b"HTTP/1.1 502 Bad Gateway\r\n\r\n");
            }
        }
    } else {
        let _ = client.write_all(b"HTTP/1.1 405 Method Not Allowed\r\n\r\n");
    }
}

fn dial_scheduled(host: &str, port: u16, sched: &Arc<Scheduler>) -> std::io::Result<(TcpStream, Option<String>)> {
    let addrs: Vec<_> = (host, port).to_socket_addrs()?.collect();
    if addrs.is_empty() {
        return Err(std::io::Error::new(std::io::ErrorKind::NotFound, "no addresses"));
    }
    let addr = addrs.iter().find(|a| a.is_ipv4()).copied().unwrap_or(addrs[0]);

    if is_local_or_private(host) {
        let stream = TcpStream::connect_timeout(&addr, Duration::from_secs(3))?;
        return Ok((stream, None));
    }

    let mut avoided = Vec::new();
    for _ in 0..3 {
        let Some(link) = sched.acquire(host, addr.is_ipv6(), &avoided) else {
            break;
        };
        avoided.push(link.name.clone());
        match socket::connect_bound(&addr, &link.name, link.index, Duration::from_secs(2)) {
            Ok(stream) => {
                let _ = stream.set_nodelay(true);
                return Ok((stream, Some(link.name)));
            }
            Err(_) => sched.release(&link.name, 0, 0, false),
        }
    }

    let fallback = TcpStream::connect_timeout(&addr, Duration::from_secs(3))?;
    let _ = fallback.set_nodelay(true);
    Ok((fallback, None))
}

fn relay(client: TcpStream, outbound: TcpStream) -> (u64, u64) {
    let Ok(mut c_read) = client.try_clone() else { return (0, 0) };
    let Ok(mut o_write) = outbound.try_clone() else { return (0, 0) };
    let mut o_read = outbound;
    let mut c_write = client;

    let up = thread::spawn(move || -> u64 {
        let mut buf = [0u8; 32 * 1024];
        let mut total = 0u64;
        while let Ok(n) = c_read.read(&mut buf) {
            if n == 0 || o_write.write_all(&buf[..n]).is_err() {
                break;
            }
            total += n as u64;
        }
        let _ = o_write.shutdown(Shutdown::Write);
        total
    });

    let mut buf = [0u8; 32 * 1024];
    let mut rx = 0u64;
    while let Ok(n) = o_read.read(&mut buf) {
        if n == 0 || c_write.write_all(&buf[..n]).is_err() {
            break;
        }
        rx += n as u64;
    }
    let _ = c_write.shutdown(Shutdown::Write);
    let tx = up.join().unwrap_or(0);
    (rx, tx)
}

fn parse_authority(raw: &str, default_port: u16) -> (String, u16) {
    if let Some(rest) = raw.strip_prefix('[') {
        if let Some(end) = rest.find(']') {
            let host = rest[..end].to_string();
            let port = rest[end + 1..]
                .strip_prefix(':')
                .and_then(|p| p.parse().ok())
                .unwrap_or(default_port);
            return (host, port);
        }
    }
    if let Some(colon) = raw.rfind(':') {
        if let Ok(port) = raw[colon + 1..].parse::<u16>() {
            return (raw[..colon].to_string(), port);
        }
    }
    (raw.to_string(), default_port)
}
