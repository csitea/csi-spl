//! spl-orch-watch (SPL-8046, spec 060 orch-watch.md): does an orchestrator run
//! in this fleet, and which box would take over? One run from cron, one JSON
//! line on stdout. It moves no lease and starts no seat. With cnf
//! env.box.orch_watch.mode `alert` it also posts one alert per episode.
//!
//!   spl-orch-watch             one run
//!   spl-orch-watch --version
//!
//! rc 0 a verdict, 1 no verdict (the line says why), 64 usage.
#![forbid(unsafe_code)]

mod conf;
mod decide;
mod hub;
mod json;
mod seat;

use conf::Conf;
use decide::{BoxView, Facts, Limits, Verdict};
use json::quote;
use std::fs;
use std::process::{Command, ExitCode};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// Runs in a row with the orchestrator down before the alert.
const ALERT_AFTER: u32 = 2;

fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64)
}

fn gather(c: &Conf, local: &seat::Seat) -> Result<Facts, String> {
    let row = hub::lease(c, "orch")?;
    let beats = hub::box_beats(c, now())?;
    let unacked_ask_age = hub::unacked_ask(c)?;
    let mut boxes = Vec::new();
    for name in &c.order {
        let r = hub::lease(c, &hub::beat_role(name))?;
        boxes.push(BoxView {
            up: beats.iter().any(|(n, age)| n == name && *age <= c.beat_s),
            seat_beat_age: (r.generation > 0).then_some(r.age),
            name: name.clone(),
        });
    }
    let holder_box = match row.holder.rsplit_once('@') {
        Some((id, b)) if id != "none" && b != "none" && row.generation > 0 => b.to_string(),
        _ => String::new(),
    };
    let (me, local_seat) = (c.me.clone(), local.pid.is_some());
    Ok(Facts {
        me,
        holder_box,
        lease_age: row.age,
        local_seat,
        unacked_ask_age,
        boxes,
    })
}

fn num(n: Option<i64>) -> String {
    n.map_or_else(|| "null".into(), |n| n.to_string())
}

/// The log line: every fact the decision used, so its limits can be judged.
fn line(c: &Conf, at: i64, s: &seat::Seat, f: &Facts, v: &Verdict) -> String {
    let boxes: Vec<String> = f
        .boxes
        .iter()
        .map(|b| {
            format!(
                "{{\"box\":{},\"up\":{},\"seat_beat_age_s\":{}}}",
                quote(&b.name),
                b.up,
                num(b.seat_beat_age)
            )
        })
        .collect();
    format!(
        "\"at\":{at},\"box\":{},\"state\":\"{}\",\"why\":{},\"would_elect\":{},\"holder_box\":{},\"lease_age_s\":{},\
         \"unacked_ask_age_s\":{},\"local_seat_pid\":{},\"local_reply_age_s\":{},\"boxes\":[{}]",
        quote(&c.me),
        v.state.word(),
        quote(&v.why),
        v.elect.as_deref().map_or_else(|| "null".into(), quote),
        quote(&f.holder_box),
        f.lease_age,
        num(f.unacked_ask_age),
        num(s.pid.map(i64::from)),
        num(s.last_reply.map(|t| at - t)),
        boxes.join(",")
    )
}

/// What to do after a run: the new count of down runs, and whether to alert.
/// Only the box that would take over posts, so one episode is one post.
fn episode(count: u32, posted: bool, v: &Verdict, me: &str) -> (u32, bool) {
    if !v.state.down() {
        return (0, false);
    }
    let n = count.saturating_add(1);
    (n, n >= ALERT_AFTER && !posted && v.elect.as_deref() == Some(me))
}

fn alert(c: &Conf, v: &Verdict) -> Result<(), String> {
    let next = v.elect.as_deref().unwrap_or("no box");
    let body = format!(
        "**ALERT**: no running orchestrator: {}. Next in the order: {next}. \
         Nothing was started: the watch only observes. Do: start {}@{next}.",
        v.why, c.seat
    );
    let orc = c.checkout.join("csi-spl-orc");
    let mut cmd = Command::new(orc.join("run"));
    cmd.current_dir(&orc).args(["-a", "do_spl_desk_post"]);
    cmd.env("ENV", &c.env)
        .env("TENANT_ID", &c.tenant)
        .env("DESK_BOX", &c.me)
        .env("DESK_AGENT", &c.seat);
    cmd.env("DESK_CHANNEL", "alerts")
        .env("DESK_ALERT_KIND", "no-orchestrator")
        .env("DESK_KIND", "note")
        .env("DESK_BODY", body)
        .env("DRY_RUN", "0");
    hub::run(&mut cmd, Duration::from_secs(60))
        .map(drop)
        .map_err(|e| format!("the alert: {e}"))
}

/// Count the episode and post; the state file is "<down runs> <posted 0|1>".
fn tell(c: &Conf, v: &Verdict) -> Result<bool, String> {
    let path = c.dispatch.join("orch-watch.state");
    let old = fs::read_to_string(&path).unwrap_or_default();
    let mut w = old.split_whitespace();
    let count = w.next().and_then(|n| n.parse().ok()).unwrap_or(0);
    let posted = w.next() == Some("1");
    let (n, post) = episode(count, posted, v, &c.me);
    let sent = if post { alert(c, v) } else { Ok(()) };
    let told = n > 0 && (posted || (post && sent.is_ok()));
    let tmp = path.with_extension("state.tmp");
    fs::write(&tmp, format!("{n} {}\n", u8::from(told)))
        .and_then(|()| fs::rename(&tmp, &path))
        .map_err(|e| format!("{}: {e}", path.display()))?;
    sent.map(|()| post)
}

fn watch(c: &Conf) -> Result<String, String> {
    let at = now();
    let local = seat::find(&c.proc_root, &c.home, &format!("{}@{}", c.seat, c.me));
    let mut notes: Vec<String> = Vec::new();
    if c.write_beat && local.pid.is_some() {
        // a beat that does not land must not hide the verdict
        notes.extend(hub::write_beat(c).err());
    }
    let f = gather(c, &local)?;
    let v = decide::decide(
        &f,
        &Limits {
            beat_s: c.beat_s,
            ask_s: c.ask_s,
        },
    );
    let mut alerted = false;
    if c.alert {
        match tell(c, &v) {
            Ok(p) => alerted = p,
            Err(e) => notes.push(e),
        }
    }
    let notes: Vec<String> = notes.iter().map(|n| quote(n)).collect();
    Ok(format!(
        "{},\"alerted\":{alerted},\"notes\":[{}]",
        line(c, at, &local, &f, &v),
        notes.join(",")
    ))
}

fn main() -> ExitCode {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    match args.as_slice() {
        [] => {}
        [a] if a == "--version" => {
            println!("spl-orch-watch {}", env!("CARGO_PKG_VERSION"));
            return ExitCode::SUCCESS;
        }
        _ => {
            eprintln!("usage: spl-orch-watch [--version]");
            return ExitCode::from(64);
        }
    }
    let start = Instant::now();
    let out = Conf::load().and_then(|c| {
        let max = Duration::from_secs(c.run_max_s.unsigned_abs());
        std::thread::spawn(move || {
            std::thread::sleep(max);
            println!(
                "{{\"at\":{},\"state\":\"unknown\",\"why\":\"cut at run_max_s\"}}",
                now()
            );
            std::process::exit(1);
        });
        watch(&c)
    });
    let ms = start.elapsed().as_millis();
    match out {
        Ok(l) => {
            println!("{{{l},\"ms\":{ms}}}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            println!(
                "{{\"at\":{},\"state\":\"unknown\",\"why\":{},\"ms\":{ms}}}",
                now(),
                quote(&e)
            );
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use decide::State;

    #[test]
    fn one_alert_per_episode_from_the_elected_box() {
        let v = |state, e: Option<&str>| Verdict {
            state,
            why: String::new(),
            elect: e.map(Into::into),
        };
        let down = v(State::NotRunning, Some("a"));
        assert_eq!(episode(0, false, &down, "a"), (1, false));
        assert_eq!(episode(1, false, &down, "a"), (2, true));
        assert_eq!(episode(2, true, &down, "a"), (3, false));
        assert_eq!(episode(5, false, &down, "b"), (6, false));
        assert_eq!(episode(5, true, &v(State::Running, None), "a"), (0, false));
        assert_eq!(episode(5, true, &v(State::Unproven, None), "a"), (0, false));
    }
}

// PLANT spl-orch-watch
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
