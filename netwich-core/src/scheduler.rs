use std::collections::HashMap;
use std::sync::Mutex;
use std::time::{Duration, Instant};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    Stack,
    Failover,
    Sticky,
}

impl Mode {
    pub fn parse(raw: &str) -> Self {
        match raw.to_ascii_lowercase().as_str() {
            "failover" => Mode::Failover,
            "sticky" => Mode::Sticky,
            _ => Mode::Stack,
        }
    }
}

#[derive(Clone, Debug)]
pub struct Link {
    pub name: String,
    pub index: u32,
    pub weight_mbps: f64,
    pub supports_v4: bool,
    pub supports_v6: bool,
}

struct Entry {
    link: Link,
    busy: usize,
    failures: u32,
    down_until: Option<Instant>,
    pub bytes_rx: u64,
    pub bytes_tx: u64,
}

struct Inner {
    entries: Vec<Entry>,
    sticky: HashMap<String, (String, Instant)>,
    cursor: usize,
}

pub struct Scheduler {
    inner: Mutex<Inner>,
    pub mode: Mode,
    sticky_ttl: Duration,
}

impl Scheduler {
    pub fn new(links: Vec<Link>, mode: Mode) -> Self {
        let entries = links
            .into_iter()
            .map(|link| Entry {
                link,
                busy: 0,
                failures: 0,
                down_until: None,
                bytes_rx: 0,
                bytes_tx: 0,
            })
            .collect();
        Self {
            inner: Mutex::new(Inner {
                entries,
                sticky: HashMap::new(),
                cursor: 0,
            }),
            mode,
            sticky_ttl: Duration::from_secs(600),
        }
    }

    pub fn acquire(&self, host: &str, is_v6: bool, avoid: &[String]) -> Option<Link> {
        let mut guard = self.inner.lock().ok()?;
        let now = Instant::now();

        for entry in &mut guard.entries {
            if let Some(until) = entry.down_until {
                if now >= until {
                    entry.down_until = None;
                    entry.failures = 0;
                }
            }
        }

        if self.mode == Mode::Sticky {
            let key = sticky_key(host);
            if let Some((name, exp)) = guard.sticky.get(&key).cloned() {
                if now < exp && !avoid.contains(&name) {
                    if let Some(entry) = guard.entries.iter_mut().find(|e| {
                        e.link.name == name
                            && e.down_until.is_none()
                            && if is_v6 { e.link.supports_v6 } else { e.link.supports_v4 }
                    }) {
                        entry.busy += 1;
                        return Some(entry.link.clone());
                    }
                } else {
                    guard.sticky.remove(&key);
                }
            }
        }

        let eligible: Vec<usize> = guard
            .entries
            .iter()
            .enumerate()
            .filter(|(_, e)| {
                e.down_until.is_none()
                    && !avoid.contains(&e.link.name)
                    && if is_v6 { e.link.supports_v6 } else { e.link.supports_v4 }
            })
            .map(|(i, _)| i)
            .collect();

        if eligible.is_empty() {
            return None;
        }

        let chosen_idx = match self.mode {
            Mode::Failover => eligible[0],
            Mode::Stack | Mode::Sticky => {
                let offset = guard.cursor % eligible.len();
                guard.cursor = guard.cursor.wrapping_add(1);
                let mut best = eligible[offset];
                let mut best_score = f64::INFINITY;
                for k in 0..eligible.len() {
                    let idx = eligible[(offset + k) % eligible.len()];
                    let e = &guard.entries[idx];
                    let weight = e.link.weight_mbps.max(1.0);
                    let score = (e.busy + 1) as f64 / weight;
                    if score < best_score {
                        best_score = score;
                        best = idx;
                    }
                }
                best
            }
        };

        let link = {
            let e = &mut guard.entries[chosen_idx];
            e.busy += 1;
            e.link.clone()
        };

        if self.mode == Mode::Sticky {
            let key = sticky_key(host);
            guard.sticky.insert(key, (link.name.clone(), now + self.sticky_ttl));
        }

        Some(link)
    }

    pub fn release(&self, name: &str, rx: u64, tx: u64, ok: bool) {
        if let Ok(mut guard) = self.inner.lock() {
            if let Some(entry) = guard.entries.iter_mut().find(|e| e.link.name == name) {
                entry.busy = entry.busy.saturating_sub(1);
                entry.bytes_rx = entry.bytes_rx.saturating_add(rx);
                entry.bytes_tx = entry.bytes_tx.saturating_add(tx);
                if ok {
                    entry.failures = 0;
                    entry.down_until = None;
                } else {
                    entry.failures += 1;
                    if entry.failures >= 3 {
                        entry.down_until = Some(Instant::now() + Duration::from_secs(10));
                    }
                }
            }
        }
    }

    pub fn stats(&self) -> Vec<(String, usize, u64, u64, bool)> {
        let Ok(guard) = self.inner.lock() else {
            return vec![];
        };
        guard
            .entries
            .iter()
            .map(|e| {
                (
                    e.link.name.clone(),
                    e.busy,
                    e.bytes_rx,
                    e.bytes_tx,
                    e.down_until.is_none(),
                )
            })
            .collect()
    }

    /// Reconciles live adapters (e.g., when a phone USB tether attaches or disconnects)
    /// while preserving in-flight counts, byte totals, and failure cooldowns.
    pub fn refresh_links(&self, fresh: Vec<Link>) -> (Vec<String>, Vec<String>) {
        let Ok(mut guard) = self.inner.lock() else {
            return (vec![], vec![]);
        };
        let mut added = Vec::new();
        let mut removed = Vec::new();
        let keep_names: std::collections::HashSet<String> = fresh.iter().map(|l| l.name.clone()).collect();

        guard.entries.retain(|entry| {
            if keep_names.contains(&entry.link.name) {
                true
            } else {
                removed.push(entry.link.name.clone());
                false
            }
        });

        for link in fresh {
            if let Some(existing) = guard.entries.iter_mut().find(|e| e.link.name == link.name) {
                existing.link.index = link.index;
                existing.link.supports_v4 = link.supports_v4;
                existing.link.supports_v6 = link.supports_v6;
            } else {
                added.push(link.name.clone());
                guard.entries.push(Entry {
                    link,
                    busy: 0,
                    failures: 0,
                    down_until: None,
                    bytes_rx: 0,
                    bytes_tx: 0,
                });
            }
        }

        if !removed.is_empty() {
            guard.sticky.retain(|_, (name, _)| keep_names.contains(name));
        }
        (added, removed)
    }
}

pub fn sticky_key(host: &str) -> String {
    let lower = host.to_ascii_lowercase();
    let parts: Vec<&str> = lower.split('.').collect();
    if parts.len() < 3 {
        return lower;
    }
    let last_two = format!("{}.{}", parts[parts.len() - 2], parts[parts.len() - 1]);
    if ["co.in", "net.in", "org.in", "gov.in", "ac.in", "co.uk", "com.au"].contains(&last_two.as_str()) {
        return parts[parts.len() - 3..].join(".");
    }
    parts[parts.len() - 2..].join(".")
}

pub fn is_local_or_private(host: &str) -> bool {
    let h = host.trim_matches(|c| c == '[' || c == ']').to_ascii_lowercase();
    if h == "localhost" || h == "::1" || h.ends_with(".local") || h == "captive.apple.com" {
        return true;
    }
    if h.starts_with("fe80:") || h.starts_with("fc") || h.starts_with("fd") {
        return true;
    }
    let octets: Vec<u8> = h.split('.').filter_map(|p| p.parse::<u8>().ok()).collect();
    if octets.len() != 4 {
        return false;
    }
    let (a, b) = (octets[0], octets[1]);
    a == 127 || a == 10 || a == 0 || (a == 172 && (16..=31).contains(&b)) || (a == 192 && b == 168) || (a == 169 && b == 254)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mk(name: &str, weight: f64) -> Link {
        Link {
            name: name.to_string(),
            index: 1,
            weight_mbps: weight,
            supports_v4: true,
            supports_v6: true,
        }
    }

    #[test]
    fn stack_distributes_by_weight() {
        let sched = Scheduler::new(vec![mk("en0", 100.0), mk("en5", 50.0)], Mode::Stack);
        let mut counts: HashMap<String, usize> = HashMap::new();
        for _ in 0..90 {
            let l = sched.acquire("example.com", false, &[]).unwrap();
            *counts.entry(l.name).or_default() += 1;
        }
        assert!(counts["en0"] > counts["en5"]);
    }

    #[test]
    fn failover_switches_after_three_failures() {
        let sched = Scheduler::new(vec![mk("en0", 100.0), mk("en5", 100.0)], Mode::Failover);
        assert_eq!(sched.acquire("example.com", false, &[]).unwrap().name, "en0");
        for _ in 0..3 {
            sched.release("en0", 0, 0, false);
        }
        assert_eq!(sched.acquire("example.com", false, &[]).unwrap().name, "en5");
    }

    #[test]
    fn sticky_groups_indian_suffixes() {
        assert_eq!(sticky_key("www.irctc.co.in"), "irctc.co.in");
        assert_eq!(sticky_key("api.razorpay.com"), "razorpay.com");
    }

    #[test]
    fn private_host_detection() {
        assert!(is_local_or_private("localhost"));
        assert!(is_local_or_private("192.168.1.1"));
        assert!(is_local_or_private("10.0.0.1"));
        assert!(!is_local_or_private("1.1.1.1"));
    }

    #[test]
    fn refresh_links_adds_and_removes_without_losing_stats() {
        let sched = Scheduler::new(vec![mk("en0", 100.0)], Mode::Sticky);
        let _ = sched.acquire("bank.example", false, &[]);
        sched.release("en0", 4096, 1024, true);

        let (added, removed) = sched.refresh_links(vec![mk("en0", 100.0), mk("rndis0", 60.0)]);
        assert_eq!(added, vec!["rndis0"]);
        assert!(removed.is_empty());

        let stats = sched.stats();
        let en0 = stats.iter().find(|s| s.0 == "en0").unwrap();
        assert_eq!(en0.2, 4096);
        assert_eq!(en0.3, 1024);

        let (added2, removed2) = sched.refresh_links(vec![mk("en0", 100.0)]);
        assert!(added2.is_empty());
        assert_eq!(removed2, vec!["rndis0"]);
    }
}
