//! The hub, through the box's own `spool` and desk key; each call has a limit.

use crate::conf::Conf;
use crate::json::{self, Value};
use crate::seat::epoch;
use std::io::Read;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

const CALL_S: u64 = 12;

/// Run `cmd`, killed past `max`; its stdout, or why not.
pub fn run(cmd: &mut Command, max: Duration) -> Result<String, String> {
    let start = Instant::now();
    let mut child = cmd
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("{:?}: {e}", cmd.get_program()))?;
    let mut pipe = child.stdout.take().ok_or("no stdout")?;
    // read beside the wait: a full pipe would block the child for ever
    let reader = std::thread::spawn(move || {
        let mut s = Vec::new();
        pipe.read_to_end(&mut s).map(|_| s)
    });
    let status = loop {
        match child.try_wait() {
            Ok(Some(s)) => break s,
            Ok(None) if start.elapsed() < max => std::thread::sleep(Duration::from_millis(20)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(format!("no answer in {}s", max.as_secs()));
            }
        }
    };
    let out = reader
        .join()
        .ok()
        .and_then(Result::ok)
        .ok_or("its output did not read")?;
    if !status.success() {
        return Err(format!("it exited with {status}"));
    }
    String::from_utf8(out).map_err(|_| "its output is not UTF-8".into())
}

pub struct Row {
    pub holder: String,
    pub generation: i64,
    pub age: i64,
}

fn call(c: &Conf, args: &[&str]) -> Result<Value, String> {
    let desk = c.cloud.join("desk").join(&c.tenant).join(&c.me);
    let mut cmd = Command::new(c.cloud.join("bin/spool"));
    cmd.args(args)
        .env("SPOOL_ROOT", desk.join("spool"))
        .env("SPOOL_KEYS_DIR", desk.join("keys"))
        .env("SPOOL_BOX_ID", &c.me)
        .env("SPOOL_HUB_URL", &c.hub_url)
        .env("SPOOL_TENANT", &c.tenant);
    let what = args.iter().take(2).copied().collect::<Vec<_>>().join(" ");
    let out = run(&mut cmd, Duration::from_secs(CALL_S)).map_err(|e| format!("spool {what}: {e}"))?;
    json::parse(&out).ok_or_else(|| format!("spool {what}: no JSON answer"))
}

fn row(v: &Value) -> Result<Row, String> {
    match (v.str_at(&["holder"]), v.int_at(&["gen"]), v.int_at(&["age_s"])) {
        (Some(h), Some(generation), Some(age)) => Ok(Row {
            holder: h.into(),
            generation,
            age,
        }),
        _ => Err("spool lease: an answer without holder, gen and age_s".into()),
    }
}

pub fn lease(c: &Conf, role: &str) -> Result<Row, String> {
    row(&call(c, &["lease", "--fleet", &c.fleet, "--role", role])?)
}

/// The row a box's seat heartbeat lives in: no orch or dispatch row is written.
pub fn beat_role(name: &str) -> String {
    format!("beat-orch-{name}")
}

/// Write this box's seat heartbeat. A lost race means a fresher one is there.
pub fn write_beat(c: &Conf) -> Result<(), String> {
    let role = beat_role(&c.me);
    let generation = lease(c, &role)?.generation.to_string();
    let holder = format!("{}@{}", c.seat, c.me);
    let args = [
        "lease",
        "--fleet",
        &c.fleet,
        "--role",
        &role,
        "--holder",
        &holder,
        "--if-gen",
        &generation,
    ];
    call(c, &args).map(drop)
}

/// The newest hub beat of each box, in seconds before `now`.
pub fn box_beats(c: &Conf, now: i64) -> Result<Vec<(String, i64)>, String> {
    let v = call(c, &["box-beat", "list", "--since", "5m"])?;
    let rows = v.arr_at(&["rows"]).ok_or("spool box-beat: an answer without rows")?;
    let mut out: Vec<(String, i64)> = Vec::new();
    for r in rows {
        let (Some(b), Some(at)) = (r.str_at(&["box"]), r.str_at(&["beat_at"]).and_then(epoch)) else {
            continue;
        };
        match out.iter_mut().find(|(n, _)| n == b) {
            Some((_, age)) => *age = (*age).min(now - at),
            None => out.push((b.into(), now - at)),
        }
    }
    Ok(out)
}

/// The age of the oldest open ask to the orchestrator that nobody ever acked.
pub fn unacked_ask(c: &Conf) -> Result<Option<i64>, String> {
    let v = call(c, &["ask", "list", "--fleet", &c.fleet, "--role", "orch"])?;
    oldest_unacked(&v).ok_or_else(|| "spool ask: an answer without asks".into())
}

fn oldest_unacked(v: &Value) -> Option<Option<i64>> {
    let open =
        |a: &&Value| a.str_at(&["state"]) == Some("open") && a.str_at(&["acked_by"]).unwrap_or_default().is_empty();
    // the hub answers null for no asks at all
    if v.at(&["asks"]) == Some(&Value::Null) {
        return Some(None);
    }
    Some(
        v.arr_at(&["asks"])?
            .iter()
            .filter(open)
            .filter_map(|a| a.int_at(&["age_s"]))
            .max(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_held_ask_is_an_answer() {
        let get = |s: &str| oldest_unacked(&json::parse(s).unwrap());
        let held = r#"{"asks":[{"state":"open","acked_by":"c-001@b","age_s":9000},{"state":"acked","acked_by":"c-001@b","age_s":7000},{"state":"done","age_s":8000},{"state":"queued","age_s":8000}"#;
        assert_eq!(get(&format!("{held}]}}")), Some(None));
        let more = r#",{"state":"open","age_s":40},{"state":"open","acked_by":"","age_s":200}]}"#;
        assert_eq!(get(&format!("{held}{more}")), Some(Some(200)));
        assert_eq!((get(r#"{"asks":null}"#), get("{}")), (Some(None), None));
    }

    #[test]
    fn a_hung_call_is_cut_and_a_large_answer_is_read_whole() {
        let t = Instant::now();
        let e = run(Command::new("sleep").arg("30"), Duration::from_millis(200));
        assert!(e.is_err() && t.elapsed() < Duration::from_secs(5));
        let big = run(
            Command::new("head").args(["-c", "300000", "/dev/zero"]),
            Duration::from_secs(10),
        );
        assert_eq!(big.unwrap().len(), 300_000);
        assert!(run(&mut Command::new("false"), Duration::from_secs(5)).is_err());
        assert!(run(&mut Command::new("/nonexistent/spool"), Duration::from_secs(5)).is_err());
    }
}

// PLANT spl-orch-watch
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
