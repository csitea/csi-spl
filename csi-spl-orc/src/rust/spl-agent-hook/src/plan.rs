//! `plan <event>`: what the hook would write for the payload on stdin, one JSON
//! array per line. It opens no file for writing and starts no process.
//!   ["w", path, text]  the file is replaced    ["a", path, text]  appended to
//!   ["nothing"]        no file is written      ["python", what]   Python decides
use crate::json::{Value, dumps, loads, space};
use std::os::unix::{fs::MetadataExt, process::parent_id};
use std::{borrow::Cow, env, fs, io, path::Path};

/// Err: why Python decides.
type Known<T> = Result<T, &'static str>;
type Obj<'a> = Vec<(Cow<'a, str>, Value<'a>)>;

/// What the hook puts in heartbeat.json about the agent itself.
struct Who {
    id: String,
    bx: String,
    kind: String,
    pid: u64,
}

pub fn plan(event: &str) -> io::Result<()> {
    let lines = decide(event).unwrap_or_else(|why| vec![vec!["python".into(), why.into()]]);
    let line = |l: Vec<String>| dumps(&Value::Arr(l.into_iter().map(|s| Value::Str(s.into())).collect())) + "\n";
    io::Write::write_all(
        &mut io::stdout(),
        lines.into_iter().map(line).collect::<String>().as_bytes(),
    )
}

fn decide(event: &str) -> Known<Vec<Vec<String>>> {
    let id = var("SPOOL_AGENT_ID", String::new)?;
    if id.is_empty() {
        return Ok(vec![vec!["nothing".into()]]);
    }
    let state = match event {
        "SessionStart" => "starting",
        "UserPromptSubmit" => "working",
        "PreToolUse" => "in-tool",
        "Stop" => "idle",
        _ => return Err("this event"),
    };
    let root = var("SPOOL_ROOT", || "/var/spool-hub".into())?;
    let d = Path::new(&root).join(&id);
    let own = fs::canonicalize(&d).ok().filter(|p| p.is_dir()).ok_or("no agent dir")?;
    if own.file_name() != Some(id.as_ref()) || var("SPOOL_TEST", String::new)? == "1" {
        return Err("another agent's dir, or a test");
    }
    let now = || std::time::UNIX_EPOCH.elapsed().map_or(0, |t| t.as_secs());
    let ts = iso(num("HOOK_NOW", now)?);
    num("WD_LOOP_N", || 0)?; // an odd one ends the hook, as does the next
    let pid = num("HOOK_PID", || parent_id().into())?;
    let text = io::read_to_string(io::stdin()).map_err(|_| "a payload that is not UTF-8")?;
    let comm = || fs::read_to_string(format!("/proc/{}/comm", parent_id())).unwrap_or_default();
    let kind = var("SPOOL_HARNESS", || comm().trim_matches(space).into())?;
    match (kind.as_str(), event) {
        ("agy" | "", _) | ("claude" | "vibe", "Stop") => return Err("this harness's event"),
        ("claude", "UserPromptSubmit") if text.contains("transcript_path") => return Err("the transcript"),
        _ => {}
    }
    // The hook reads an empty text as {}. A broken one mostly ends it (a
    // SystemError), as does a deep one: its dumps fails from about 330 levels.
    let blank = |t: &str| t.trim().is_empty();
    let fine = |t: &str| loads(t).is_some() && t.matches(['[', '{']).count() < 300;
    let old = read(&d.join("heartbeat.json"))?;
    if [&text, &old].iter().any(|t| !blank(t) && !fine(t)) {
        return Err("a broken or deep JSON");
    }
    let held = read(&Path::new(&root).join("peer").join(&id).join("held"))?;

    let (line, log, hp) = (
        format!("{ts} {event} {state}\n"),
        d.join("heartbeat.log"),
        d.join("heartbeat.json"),
    );
    let me = fs::metadata("/proc/self").map_err(|_| "the user id")?.uid();
    let mine = |p: &Path| fs::metadata(p).is_ok_and(|m| me == 0 || m.uid() == me && m.mode() & 0o200 != 0);
    let theirs = |p: &Path| p.exists() && !mine(p);
    if !mine(&d) || theirs(&log) || theirs(&hp) || read(&log)?.len() + line.len() > 200 * 40 {
        return Err("a full heartbeat.log, or a heartbeat file this user may not write");
    }
    let host = || fs::read_to_string("/proc/sys/kernel/hostname").unwrap_or_default();
    let host = || {
        host()
            .trim_end_matches('\n')
            .split('.')
            .next()
            .unwrap_or_default()
            .into()
    };
    let bx = var("SPOOL_BOX_ID", host)?;
    if bx.is_empty() {
        return Err("the host name");
    }
    let who = Who { id, bx, kind, pid };
    let beat = heartbeat(&who, event, state, &ts, (&old, &text, &held))?;
    let put = vec!["w".into(), hp.display().to_string(), beat];
    let add = vec!["a".into(), log.display().to_string(), line];
    Ok(vec![put, add, vec!["python".into(), "all but the heartbeat".into()]])
}

/// heartbeat.json as the hook writes it, in Python's dict order: the old
/// object when its v == 1, the defaults it lacks, then this event's fields.
fn heartbeat(who: &Who, event: &str, state: &str, ts: &str, (old, pay, held): (&str, &str, &str)) -> Known<String> {
    let (str, null) = (|s: &str| Value::Str(s.to_string().into()), || Value::Lit("null".into()));
    let obj = |t| {
        if let Some(Value::Obj(o)) = loads(t) {
            o
        } else {
            Vec::new()
        }
    };
    let mut pay = obj(pay);
    let mut take = |k| {
        pay.iter()
            .position(|(x, _)| x == k)
            .map(|i| pay.swap_remove(i).1)
            .filter(truthy)
    };
    // A file the hook reads in text mode: \r\n and \r are \n.
    let old = old.replace("\r\n", "\n").replace('\r', "\n");
    let mut hb = obj(&old);
    let one = |v: &Value| matches!(v, Value::Lit(l) if ["1", "1.0", "true"].contains(&l.as_ref()));
    if !hb.iter().any(|(k, v)| k == "v" && one(v)) {
        hb.clear();
    }
    for k in ["progress_ts", "turn_since", "tool", "tool_since", "api_error"] {
        set(&mut hb, k, null(), true);
    }
    set(&mut hb, "calls", Value::Arr(Vec::new()), true);
    let sid = take("session_id");
    let keep = sid.is_none();
    for (k, v) in [
        ("v", Value::Lit("1".into())),
        ("id", str(&who.id)),
        ("box", str(&who.bx)),
    ]
    .into_iter()
    .chain([
        ("harness", str(&who.kind)),
        ("pid", Value::Lit(who.pid.to_string().into())),
    ])
    .chain([
        ("session", sid.unwrap_or_else(null)),
        ("ts", str(ts)),
        ("event", str(event)),
    ]) {
        set(&mut hb, k, v, keep && k == "session");
    }
    let fields = match event {
        "SessionStart" => vec![
            ("tool", null()),
            ("tool_since", null()),
            ("calls", Value::Arr(Vec::new())),
        ],
        "UserPromptSubmit" => vec![("turn_since", str(ts))],
        "PreToolUse" => {
            // str(payload.get("tool_name") or "?")
            let tool = match take("tool_name") {
                None => str("?"),
                Some(Value::Lit(l)) if l == "true" => str("True"),
                Some(Value::Str(s) | Value::Lit(s)) => Value::Str(s),
                _ => return Err("a tool name that is not text"),
            };
            let t = [("tool", tool), ("tool_since", str(ts))];
            [("progress_ts", str(ts)), ("api_error", null())]
                .into_iter()
                .chain(t)
                .collect()
        }
        _ => vec![("tool", null()), ("tool_since", null())],
    };
    for (k, v) in [("state", str(state))].into_iter().chain(fields) {
        set(&mut hb, k, v, false);
    }
    // [l.split()[0] for l in open(held) if l.strip()]
    let held = held.replace("\r\n", "\n").replace('\r', "\n");
    let first = held.split('\n').filter_map(|l| l.split(space).find(|w| !w.is_empty()));
    set(&mut hb, "held", Value::Arr(first.map(str).collect()), false);
    Ok(dumps(&Value::Obj(hb)) + "\n")
}

/// `dict[k] = v`, or `dict.setdefault(k, v)` when `keep`: a new key goes last.
fn set<'a>(hb: &mut Obj<'a>, k: &'a str, v: Value<'a>, keep: bool) {
    match hb.iter_mut().find(|(x, _)| x == k) {
        Some(slot) if !keep => slot.1 = v,
        Some(_) => {}
        None => hb.push((k.into(), v)),
    }
}

/// Python's truth of a JSON value.
fn truthy(v: &Value) -> bool {
    match v {
        Value::Lit(l) => !["null", "false", "0", "0.0", "-0.0"].contains(&l.as_ref()),
        Value::Str(s) => !s.is_empty(),
        Value::Arr(a) => !a.is_empty(),
        Value::Obj(o) => !o.is_empty(),
    }
}

/// An environment variable; an empty one is unset, as in the hook.
fn var(name: &str, or: impl Fn() -> String) -> Known<String> {
    let v = env::var_os(name).unwrap_or_default().into_string();
    v.map(|s| if s.is_empty() { or() } else { s })
        .map_err(|_| "a variable that is not UTF-8")
}

fn num(name: &str, or: impl Fn() -> u64) -> Known<u64> {
    let s = var(name, || or().to_string())?;
    let digits = s.len() < 11 && s.bytes().all(|b| b.is_ascii_digit());
    s.parse().ok().filter(|_| digits).ok_or("an odd number in a variable")
}

/// A missing file is empty.
fn read(p: &Path) -> Known<String> {
    let missing = |e: io::Error| (e.kind() == io::ErrorKind::NotFound).then(String::new);
    fs::read_to_string(p).or_else(|e| missing(e).ok_or("a file it cannot read"))
}

/// `%Y-%m-%dT%H:%M:%SZ`: the civil date from the days since 0000-03-01.
fn iso(t: u64) -> String {
    let day = t / 86400 + 719468;
    let (era, doe) = (day / 146097, day % 146097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 });
    let y = era * 400 + yoe + u64::from(m < 3);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        t / 3600 % 24,
        t / 60 % 60,
        t % 60
    )
}
