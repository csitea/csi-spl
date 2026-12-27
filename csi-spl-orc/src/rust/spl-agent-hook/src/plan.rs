//! `plan <event>`: what the hook would write for the payload on stdin, one JSON
//! array per line. It opens no file for writing and starts no process.
//!   ["w", path, text]  the file is replaced    ["a", path, text]  appended to
//!   ["nothing"]        no file is written      ["python", what]   Python decides
use crate::json::{Value, dumps, loads, space};
use std::os::unix::{fs::MetadataExt, process::parent_id};
use std::{borrow::Cow, env, fs, io, path::Path};

type Obj<'a> = Vec<(Cow<'a, str>, Value<'a>)>;
/// Err: why Python decides.
type Known<T> = Result<T, &'static str>;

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
    num("WD_LOOP_N", || 0)?; // an odd one ends the hook with rc 1
    let text = io::read_to_string(io::stdin()).map_err(|_| "a payload that is not UTF-8")?;
    let (hp, lp) = (d.join("heartbeat.json"), d.join("heartbeat.log"));
    let old = read(&hp)?;
    let mut hb = object(&old)?;
    if !matches!(get(&hb, "v"), Some(Value::Lit(v)) if ["1", "1.0", "true"].contains(&&**v)) {
        hb.clear();
    }
    if old.matches(['[', '{']).count() > 300 {
        return Err("a deep heartbeat.json"); // Python's dumps fails from about 330 levels
    }
    beat(&mut hb, &object(&text)?, [&id, &ts, event, state])?;
    let held = read(&Path::new(&root).join("peer").join(&id).join("held"))?;
    let first = |l: &str| l.split(space).find(|w| !w.is_empty()).map(string);
    set(
        &mut hb,
        "held",
        Value::Arr(held.split('\n').filter_map(first).collect()),
    );

    let line = format!("{ts} {event} {state}\n");
    let me = fs::metadata("/proc/self").map_err(|_| "the user id")?.uid();
    let mine = |p| fs::metadata(p).is_ok_and(|m| me == 0 || m.uid() == me && m.mode() & 0o200 != 0);
    if !mine(&d) || lp.exists() && !mine(&lp) || read(&lp)?.len() + line.len() > 200 * 40 {
        return Err("a full heartbeat.log, or one this user may not write");
    }
    let entry = |mode: &str, p: &Path, text| vec![mode.into(), p.display().to_string(), text];
    let rest = vec!["python".into(), "all but the heartbeat".into()];
    Ok(vec![
        entry("w", &hp, dumps(&Value::Obj(hb)) + "\n"),
        entry("a", &lp, line),
        rest,
    ])
}

/// The heartbeat but for `held`; new keys come in the order of the Python dict.
fn beat<'a>(hb: &mut Obj<'a>, pay: &Obj<'a>, [id, ts, event, state]: [&str; 4]) -> Known<()> {
    let null = || Value::Lit("null".into());
    let file = |p: &str| fs::read_to_string(p).unwrap_or_default().trim().to_string();
    let kind = var("SPOOL_HARNESS", || file(&format!("/proc/{}/comm", parent_id())))?;
    let host = || file("/proc/sys/kernel/hostname").split('.').next().unwrap_or("").into();
    match (&*kind, event) {
        ("agy" | "", _) | ("claude" | "vibe", "Stop") => return Err("this harness's event"),
        ("claude", "UserPromptSubmit") if field(pay, "transcript_path")?.is_some() => return Err("the transcript"),
        _ => {}
    }
    for k in ["progress_ts", "turn_since", "tool", "tool_since", "api_error", "calls"] {
        if get(hb, k).is_none() {
            set(hb, k, if k == "calls" { Value::Arr(vec![]) } else { null() });
        }
    }
    set(hb, "v", Value::Lit("1".into()));
    set(hb, "id", string(id));
    set(hb, "box", string(&var("SPOOL_BOX_ID", host)?));
    set(hb, "harness", string(&kind));
    set(
        hb,
        "pid",
        Value::Lit(num("HOOK_PID", || parent_id().into())?.to_string().into()),
    );
    match field(pay, "session_id")? {
        None if get(hb, "session").is_some() => {}
        s => set(hb, "session", s.unwrap_or_else(null)),
    }
    for (k, v) in [("ts", ts), ("event", event), ("state", state)] {
        set(hb, k, string(v));
    }
    if event == "UserPromptSubmit" {
        set(hb, "turn_since", string(ts));
        return Ok(());
    }
    let pre = event == "PreToolUse";
    let tool = field(pay, "tool_name");
    set(hb, "tool", if pre { tool?.unwrap_or(string("?")) } else { null() });
    set(hb, "tool_since", if pre { string(ts) } else { null() });
    if pre {
        set(hb, "progress_ts", string(ts));
        set(hb, "api_error", null());
    } else if event == "SessionStart" {
        set(hb, "calls", Value::Arr(vec![]));
    }
    Ok(())
}

fn string<'a>(s: &str) -> Value<'a> {
    Value::Str(s.to_owned().into())
}

fn get<'o, 'a>(o: &'o Obj<'a>, key: &str) -> Option<&'o Value<'a>> {
    o.iter().find(|(k, _)| k == key).map(|(_, v)| v)
}

fn set<'a>(o: &mut Obj<'a>, key: &'static str, v: Value<'a>) {
    match o.iter_mut().find(|(k, _)| k == key) {
        Some(e) => e.1 = v,
        None => o.push((key.into(), v)),
    }
}

/// The payload's string `key`; None for what Python's `or` skips.
fn field<'a>(o: &Obj<'a>, key: &str) -> Known<Option<Value<'a>>> {
    match get(o, key) {
        Some(Value::Str(s)) => Ok((!s.is_empty()).then(|| Value::Str(s.clone()))),
        Some(Value::Lit(l)) if l != "null" => Err("a payload field that is no string"),
        Some(Value::Arr(_) | Value::Obj(_)) => Err("a payload field that is no string"),
        _ => Ok(None),
    }
}

/// An empty text and one that is no object are `{}`, as in the hook. A broken
/// one mostly ends the hook (a SystemError), a too deep one always does.
fn object(text: &str) -> Known<Obj<'_>> {
    match loads(text) {
        _ if text.contains('\r') => Err("a carriage return"), // Python's text mode
        Some(Value::Obj(o)) => Ok(o),
        None if !text.trim_matches(space).is_empty() => Err("a broken or too deep JSON"),
        _ => Ok(vec![]),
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
