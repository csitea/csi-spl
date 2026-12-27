//! `plan <event>`: what the hook would write for the payload on stdin, one JSON
//! array per line. It opens no file for writing and starts no process.
//!   ["w", path, text]  the file is replaced    ["a", path, text]  appended to
//!   ["nothing"]        no file is written      ["python", what]   Python decides
use crate::json::{Value, dumps, loads};
use std::os::unix::{fs::MetadataExt, process::parent_id};
use std::{env, fs, io, path::Path};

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
    num("WD_LOOP_N", || 0)?; // an odd one ends the hook, as does the next
    num("HOOK_PID", || 0)?;
    let text = io::read_to_string(io::stdin()).map_err(|_| "a payload that is not UTF-8")?;
    let comm = || fs::read_to_string(format!("/proc/{}/comm", parent_id())).unwrap_or_default();
    match (var("SPOOL_HARNESS", comm)?.trim(), event) {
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
    read(&Path::new(&root).join("peer").join(&id).join("held"))?;

    let (line, log) = (format!("{ts} {event} {state}\n"), d.join("heartbeat.log"));
    let me = fs::metadata("/proc/self").map_err(|_| "the user id")?.uid();
    let mine = |p| fs::metadata(p).is_ok_and(|m| me == 0 || m.uid() == me && m.mode() & 0o200 != 0);
    if !mine(&d) || log.exists() && !mine(&log) || read(&log)?.len() + line.len() > 200 * 40 {
        return Err("a full heartbeat.log, or one this user may not write");
    }
    let add = vec!["a".into(), log.display().to_string(), line];
    Ok(vec![add, vec!["python".into(), "all but heartbeat.log".into()]])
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
