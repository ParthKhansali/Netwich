use crate::scheduler::Link;

/// Discovers active physical network adapters across macOS, Linux, and Windows
/// without external crates.
pub fn discover(filter: Option<&[String]>) -> Vec<Link> {
    #[cfg(unix)]
    let mut links = discover_unix();
    #[cfg(target_os = "windows")]
    let mut links = discover_windows();
    #[cfg(not(any(unix, target_os = "windows")))]
    let mut links: Vec<Link> = Vec::new();

    if let Some(allowed) = filter {
        if !allowed.is_empty() {
            links.retain(|l| allowed.iter().any(|a| a.eq_ignore_ascii_case(&l.name)));
        }
    }
    links.sort_by(|a, b| a.name.cmp(&b.name));
    links
}

#[cfg(unix)]
fn discover_unix() -> Vec<Link> {
    use std::collections::BTreeMap;
    use std::ffi::{CStr, CString};
    use std::process::Command;

    extern "C" {
        fn if_nametoindex(name: *const std::os::raw::c_char) -> u32;
    }

    let mut map: BTreeMap<String, (bool, bool)> = BTreeMap::new();
    let output = Command::new("/sbin/ifconfig").output().or_else(|_| Command::new("ip").arg("addr").output());
    let Ok(out) = output else { return vec![] };
    let text = String::from_utf8_lossy(&out.stdout);

    let mut current = String::new();
    let mut is_up = false;

    for line in text.lines() {
        if !line.starts_with('\t') && !line.starts_with(' ') && line.contains(':') {
            let name = line.split(':').next().unwrap_or("").trim().to_string();
            // Handle `ip addr` format like `2: eth0: <BROADCAST,MULTICAST,UP>`
            let cleaned = if name.chars().all(|c| c.is_ascii_digit()) {
                line.split(':').nth(1).unwrap_or("").trim().to_string()
            } else {
                name
            };
            current = cleaned;
            is_up = line.contains("UP");
        } else if !current.is_empty() && is_up && !is_virtual(&current) {
            let trimmed = line.trim();
            if trimmed.starts_with("inet ") {
                map.entry(current.clone()).or_default().0 = true;
            } else if trimmed.starts_with("inet6 ") && !trimmed.contains("fe80:") && !trimmed.contains("::1") {
                map.entry(current.clone()).or_default().1 = true;
            }
        }
    }

    let _ = CStr::from_bytes_with_nul(b"\0");
    map.into_iter()
        .filter_map(|(name, (v4, v6))| {
            if !v4 && !v6 {
                return None;
            }
            let cname = CString::new(name.as_str()).ok()?;
            let index = unsafe { if_nametoindex(cname.as_ptr()) };
            if index == 0 {
                return None;
            }
            Some(Link {
                name,
                index,
                weight_mbps: 50.0,
                supports_v4: v4,
                supports_v6: v6,
            })
        })
        .collect()
}

#[cfg(target_os = "windows")]
fn discover_windows() -> Vec<Link> {
    use std::process::Command;

    // Query active Up adapters with their InterfaceIndex via PowerShell (built into Windows 10/11).
    let ps = "Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' -and $_.InterfaceAlias -notlike '*Loopback*' -and $_.InterfaceAlias -notlike '*vEthernet*' } | ForEach-Object { \"$($_.InterfaceIndex)|$($_.InterfaceAlias)\" }";
    let Ok(out) = Command::new("powershell")
        .args(["-NoProfile", "-Command", ps])
        .output()
    else {
        return vec![];
    };

    let text = String::from_utf8_lossy(&out.stdout);
    let mut links = Vec::new();
    for line in text.lines() {
        let mut parts = line.trim().splitn(2, '|');
        if let (Some(idx_str), Some(alias)) = (parts.next(), parts.next()) {
            if let Ok(index) = idx_str.trim().parse::<u32>() {
                let name = alias.trim().to_string();
                if !name.is_empty() && !links.iter().any(|l: &Link| l.index == index) {
                    links.push(Link {
                        name,
                        index,
                        weight_mbps: 50.0,
                        supports_v4: true,
                        supports_v6: false,
                    });
                }
            }
        }
    }
    links
}

#[cfg(unix)]
fn is_virtual(name: &str) -> bool {
    ["lo", "utun", "awdl", "llw", "bridge", "anpi", "gif", "stf", "ap", "p2p", "vmenet", "ipsec", "docker", "veth"]
        .iter()
        .any(|prefix| name.starts_with(prefix))
}
