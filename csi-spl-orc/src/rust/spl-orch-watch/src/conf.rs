//! Where everything is read from: the box's lease.conf, its orch-watch.conf,
//! and the rendered cnf of the checkout this binary sits in (<checkout>/bin).

use crate::json::{self, Value};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};

pub struct Conf {
    pub checkout: PathBuf,
    pub dispatch: PathBuf,
    pub home: PathBuf,
    pub proc_root: PathBuf,
    pub fleet: String,
    pub env: String,
    pub tenant: String,
    pub me: String,
    pub seat: String,
    pub order: Vec<String>,
    pub hub_url: String,
    /// The operator state of the env: bin/spool and desk/<tenant>/<box>.
    pub cloud: PathBuf,
    pub alert: bool,
    pub write_beat: bool,
    pub beat_s: i64,
    pub ask_s: i64,
    pub run_max_s: i64,
}

/// `KEY=value` lines; never sourced.
fn key(text: &str, k: &str) -> Option<String> {
    let v = text
        .lines()
        .rev()
        .find_map(|l| l.strip_prefix(k)?.strip_prefix('='))?
        .trim();
    (!v.is_empty()).then(|| v.to_string())
}

fn slug(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 32
        && !s.starts_with('-')
        && s.bytes()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'-')
}

fn order(text: &str, me: &str) -> Result<Vec<String>, String> {
    let v: Vec<String> = text.split(',').map(str::to_string).collect();
    let twice = v.iter().enumerate().any(|(i, b)| v[..i].contains(b));
    if twice || !v.iter().all(|b| slug(b)) || !v.iter().any(|b| b == me) {
        return Err(format!(
            "the order '{text}' must name each box once, this one ({me}) too"
        ));
    }
    Ok(v)
}

fn limit(cnf: &Value, k: &str) -> Result<i64, String> {
    cnf.int_at(&["env", "box", "orch_watch", k])
        .filter(|n| *n > 0)
        .ok_or_else(|| format!("cnf env.box.orch_watch.{k} must be a positive number"))
}

impl Conf {
    pub fn load() -> Result<Conf, String> {
        let exe = env::current_exe()
            .and_then(fs::canonicalize)
            .map_err(|e| format!("own path: {e}"))?;
        let checkout = exe
            .parent()
            .and_then(Path::parent)
            .ok_or("not in a checkout's bin/")?
            .to_path_buf();
        let root = PathBuf::from(env::var_os("SPOOL_ROOT").unwrap_or_else(|| "/var/spool-hub".into()));
        let home = PathBuf::from(env::var_os("HOME").ok_or("HOME is not set")?);
        Conf::read(checkout, root.join("dispatch"), home)
    }

    fn read(checkout: PathBuf, dispatch: PathBuf, home: PathBuf) -> Result<Conf, String> {
        let file = dispatch.join("lease.conf");
        let lease = fs::read_to_string(&file).map_err(|e| format!("{}: {e}", file.display()))?;
        let own = fs::read_to_string(dispatch.join("orch-watch.conf")).unwrap_or_default();
        let need = |k: &str| key(&lease, k).ok_or_else(|| format!("{k} is not set in {}", file.display()));
        let name = |k: &str| {
            need(k).and_then(|v| {
                if slug(&v) {
                    Ok(v)
                } else {
                    Err(format!("{k} '{v}' is no slug"))
                }
            })
        };
        let (env_name, me) = (name("LEASE_ENV")?, name("LEASE_MACHINE")?);
        let ranked = key(&own, "ORCH_WATCH_ORDER")
            .or_else(|| key(&lease, "LEASE_PRIORITY_ORCH"))
            .or_else(|| key(&lease, "LEASE_PRIORITY"))
            .ok_or("no order: set ORCH_WATCH_ORDER in orch-watch.conf")?;
        let path = checkout.join(format!("csi-spl-cnf/csi-spl/{env_name}.env.json"));
        let cnf = fs::read_to_string(&path).map_err(|e| format!("{}: {e}", path.display()))?;
        let cnf = json::parse(&cnf).ok_or_else(|| format!("{} is no JSON", path.display()))?;
        let text = |p: &[&str]| cnf.str_at(p).ok_or_else(|| format!("cnf {} is not set", p.join(".")));
        let mode = text(&["env", "box", "orch_watch", "mode"])?;
        if mode != "sniff" && mode != "alert" {
            return Err(format!(
                "cnf env.box.orch_watch.mode must be sniff or alert, got '{mode}'"
            ));
        }
        Ok(Conf {
            order: order(&ranked, &me)?,
            hub_url: format!("https://{}", text(&["env", "dns", "api_fqdn"])?),
            cloud: home
                .join(".local/share")
                .join(text(&["env", "ORG_APP"])?)
                .join("cloud")
                .join(&env_name),
            alert: mode == "alert",
            write_beat: cnf.bool_at(&["env", "box", "orch_watch", "write_beat"]) == Some(true),
            beat_s: limit(&cnf, "beat_max_s")?,
            ask_s: limit(&cnf, "ask_max_s")?,
            run_max_s: limit(&cnf, "run_max_s")?,
            fleet: name("LEASE_FLEET")?,
            tenant: name("LEASE_TENANT")?,
            seat: name("LEASE_ORCH")?,
            proc_root: env::var_os("ORCH_WATCH_PROC").map_or_else(|| "/proc".into(), PathBuf::from),
            env: env_name,
            me,
            checkout,
            dispatch,
            home,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys() {
        let t = "A=1\nLEASE_ORCH=c-001\nLEASE_ORCHX=no\nB=\nA=2\n";
        assert_eq!(
            (key(t, "A"), key(t, "LEASE_ORCH")),
            (Some("2".into()), Some("c-001".into()))
        );
        assert_eq!((key(t, "B"), key(t, "LEASE")), (None, None));
    }

    #[test]
    fn orders() {
        assert_eq!(order("a,b-1", "b-1").unwrap(), ["a", "b-1"]);
        for bad in ["a", "b,a,b", "a,,b", "", "a, b", "A,b", "b,-a"] {
            assert!(order(bad, "b").is_err(), "{bad}");
        }
    }
}

// PLANT spl-orch-watch
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
