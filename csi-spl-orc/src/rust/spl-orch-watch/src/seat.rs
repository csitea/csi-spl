//! Is the orchestrator's session alive on this box?
//!
//! Its process is a `claude` started as `--name <id>@<box>`. SPOOL_AGENT_ID is
//! not asked: every child inherits it, and on 2026-12-14 an agy probe started
//! from the seat carried it for a day and read as the orchestrator. The
//! command line is also readable across OS users; the environ is not.

use crate::json;
use std::fs;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

const TAIL: u64 = 512 * 1024;

#[derive(Debug, Default, PartialEq)]
pub struct Seat {
    pub pid: Option<u32>,
    /// The epoch of the session's last model reply; None = not readable here.
    pub last_reply: Option<i64>,
}

pub fn find(proc_root: &Path, home: &Path, name: &str) -> Seat {
    let pid = fs::read_dir(proc_root)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| e.file_name().to_str()?.parse::<u32>().ok())
        .filter(|p| is_seat(&proc_root.join(p.to_string()), name))
        .min();
    let last_reply = pid.and_then(|p| transcript(home, p)).and_then(|t| last_reply(&t));
    Seat { pid, last_reply }
}

fn is_seat(dir: &Path, name: &str) -> bool {
    if fs::read_to_string(dir.join("comm")).unwrap_or_default().trim_end() != "claude" {
        return false;
    }
    let args = fs::read(dir.join("cmdline")).unwrap_or_default();
    let args: Vec<&[u8]> = args.split(|&c| c == 0).collect();
    args.windows(2).any(|w| w[0] == b"--name" && w[1] == name.as_bytes())
}

/// `<home>/.claude/sessions/<pid>.json` names the session and its cwd.
fn transcript(home: &Path, pid: u32) -> Option<PathBuf> {
    let s = json::parse(&fs::read_to_string(home.join(format!(".claude/sessions/{pid}.json"))).ok()?)?;
    let sid = s.str_at(&["sessionId"])?;
    let project: String = s
        .str_at(&["cwd"])?
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect();
    if sid.contains('/') {
        return None;
    }
    Some(home.join(".claude/projects").join(project).join(format!("{sid}.jsonl")))
}

/// The newest assistant entry that is no API error (a limit or a lost login
/// answers every poke with one).
fn last_reply(path: &Path) -> Option<i64> {
    let mut f = fs::File::open(path).ok()?;
    let len = f.metadata().ok()?.len();
    f.seek(SeekFrom::Start(len.saturating_sub(TAIL))).ok()?;
    let mut buf = Vec::new();
    f.take(TAIL).read_to_end(&mut buf).ok()?;
    String::from_utf8_lossy(&buf).lines().rev().find_map(|l| {
        let v = json::parse(l)?;
        let real = v.str_at(&["type"]) == Some("assistant") && v.bool_at(&["isApiErrorMessage"]) != Some(true);
        real.then(|| epoch(v.str_at(&["timestamp"])?)).flatten()
    })
}

/// The epoch of an RFC 3339 UTC time (`2026-12-15T10:54:55.5Z`).
pub fn epoch(t: &str) -> Option<i64> {
    if !t.ends_with('Z') {
        return None;
    }
    let n = |from: usize, to: usize| t.get(from..to)?.parse::<i64>().ok();
    let (y, m, d) = (n(0, 4)?, n(5, 7)?, n(8, 10)?);
    if !(1..=12).contains(&m) || !(1..=31).contains(&d) {
        return None;
    }
    // days from civil (Howard Hinnant)
    let y = if m <= 2 { y - 1 } else { y };
    let doy = (153 * ((m + 9) % 12) + 2) / 5 + d - 1;
    let days = 365 * y + y / 4 - y / 100 + y / 400 + doy - 719_468;
    Some(days * 86_400 + n(11, 13)? * 3600 + n(14, 16)? * 60 + n(17, 19)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn epochs() {
        assert_eq!(epoch("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(epoch("2026-12-15T10:54:55.567581Z"), Some(1_797_332_095));
        assert_eq!(epoch("2028-02-29T00:00:00Z"), Some(1_835_395_200));
        for bad in [
            "",
            "2026-12-15",
            "2026-13-15T10:54:55Z",
            "2026-12-15T10:54:55+02:00",
            "é026-12-15T10:54:55Z",
        ] {
            assert_eq!(epoch(bad), None, "{bad}");
        }
    }
}

// PLANT spl-orch-watch
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
