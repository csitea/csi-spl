//! `plan <event>`: what the hook would write for the payload on stdin, one JSON
//! array per line. It opens no file for writing and starts no process.
//!   ["w", path, text]  the file is replaced    ["a", path, text]  appended to
//!   ["nothing"]        no file is written      ["python", what]   Python decides
use crate::json::{Value, dumps, loads, space};
use std::os::unix::{fs::MetadataExt, process::parent_id};
use std::{borrow::Cow, env, fs, io, path::Path, path::PathBuf};

/// Err: why Python decides.
pub type Known<T> = Result<T, &'static str>;
pub type Obj<'a> = Vec<(Cow<'a, str>, Value<'a>)>;
const LOG_KEEP: usize = 200;
const CALLS_KEEP: usize = 8;
/// What `str.splitlines()` ends a line at, once text mode made \r\n and \r \n.
const ENDS: [char; 9] = [
    '\n', '\x0b', '\x0c', '\x1c', '\x1d', '\x1e', '\u{85}', '\u{2028}', '\u{2029}',
];

/// What the hook puts in heartbeat.json about the agent itself.
pub struct Who {
    id: String,
    bx: String,
    pub kind: String,
    pid: u64,
    /// Not in it: where the inbox and lifetime/ are.
    pub dir: PathBuf,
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
        "UserPromptSubmit" | "PostToolUse" => "working",
        "PreToolUse" => "in-tool",
        "Stop" | "StopFailure" => "idle",
        _ => return Err("this event"),
    };
    let root = var("SPOOL_ROOT", || "/var/spool-hub".into())?;
    if var("SPOOL_TEST", String::new)? == "1" {
        return Err("a test");
    }
    let now = || std::time::UNIX_EPOCH.elapsed().map_or(0, |t| t.as_secs());
    let ts = iso(num("HOOK_NOW", now)?);
    num("WD_LOOP_N", || 0)?; // an odd one ends the hook, as does the next
    let d = Path::new(&root).join(&id);
    if !d.is_dir() {
        return no_dir(format!("{ts} {event} OSError: no agent dir {}\n", d.display()));
    }
    let own = fs::canonicalize(&d).map_err(|_| "the agent dir's real path")?;
    if own.file_name() != Some(id.as_ref()) {
        return Err("another agent's dir");
    }
    let pid = num("HOOK_PID", || parent_id().into())?;
    let text = io::read_to_string(io::stdin()).map_err(|_| "a payload that is not UTF-8")?;
    let comm = || fs::read_to_string(format!("/proc/{}/comm", parent_id())).unwrap_or_default();
    let kind = var("SPOOL_HARNESS", || comm().trim_matches(space).into())?;
    if matches!(kind.as_str(), "agy" | "") {
        return Err("this harness's event");
    }
    // The hook reads an empty text as {}. A broken one mostly ends it (a
    // SystemError), as does a deep one: its dumps fails from about 330 levels,
    // its loads from 995 open on CPython 3.11, not yet at 5000 on 3.13.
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
    let theirs = |p: &Path| Ok::<_, &str>(p.exists() && !mine(p, 0o200)?);
    if !mine(&d, 0o300)? || theirs(&log)? || theirs(&hp)? {
        return Err("a heartbeat file this user may not write");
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
    let who = Who {
        id,
        bx,
        kind,
        pid,
        dir: d,
    };
    let beat = heartbeat(&who, event, state, &ts, (&old, &text, &held))?;
    let put = vec!["w".into(), hp.display().to_string(), beat];
    let (log, all) = (log.display().to_string(), read(&log)? + &line);
    let add = match cut(&all) {
        Some(t) => vec!["w".into(), log, t],
        None => vec!["a".into(), log, line],
    };
    Ok(vec![put, add, vec!["python".into(), "all but the heartbeat".into()]])
}

/// The hook raises at a missing agent dir; <d>/hook.err cannot open, so the line goes to $HOOK_ERR_FALLBACK.
fn no_dir(line: String) -> Known<Vec<Vec<String>>> {
    let fb = var("HOOK_ERR_FALLBACK", String::new)?;
    if fb.is_empty() {
        return Ok(vec![vec!["nothing".into()]]);
    }
    let p = Path::new(&fb);
    let up = Path::new(".").join(p); // "err" is "./err"
    let up = up.parent().ok_or("a hook.err path with no dir")?;
    let ok = match fs::metadata(p) {
        Ok(m) => m.is_file() && mine(p, 0o200)?,
        Err(e) if e.kind() == io::ErrorKind::NotFound => up.is_dir() && mine(up, 0o300)?,
        Err(_) => false,
    };
    let add = vec![vec!["a".into(), fb.clone(), line]];
    ok.then_some(add).ok_or("a hook.err this user may not write")
}

/// The log after the hook's cut: over 200 * 40 bytes, its last 200 lines when
/// it has more, split as Python's text mode and `splitlines()` split.
fn cut(all: &str) -> Option<String> {
    (all.len() > LOG_KEEP * 40).then_some(())?;
    let all = all.replace("\r\n", "\n").replace('\r', "\n");
    let mut lines: Vec<&str> = all.split(ENDS).collect();
    lines.pop(); // the text ends with the event's own "\n"
    let k = lines.len().checked_sub(LOG_KEEP).filter(|&k| k > 0)?;
    Some(lines[k..].join("\n") + "\n")
}

/// heartbeat.json as the hook writes it, in Python's dict order: the old
/// object when its v == 1, the defaults it lacks, then this event's fields.
fn heartbeat(who: &Who, event: &str, state: &str, ts: &str, (old, pay, held): (&str, &str, &str)) -> Known<String> {
    let obj = |t| {
        if let Some(Value::Obj(o)) = loads(t) {
            o
        } else {
            Vec::new()
        }
    };
    let mut pay = obj(pay);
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
    let sid = pop(&mut pay, "session_id").filter(truthy);
    let keep = sid.is_none();
    let capped = who.kind == "vibe" && event == "Stop" && crate::stop::capped(&hb, sid.as_ref())?;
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
    let fields = fields(who, event, ts, (&mut pay, &mut hb), (held, capped))?;
    for (k, v) in [("state", str(state))].into_iter().chain(fields) {
        set(&mut hb, k, v, false);
    }
    // [l.split()[0] for l in open(held) if l.strip()]
    let held = held.replace("\r\n", "\n").replace('\r', "\n");
    let first = held.split('\n').filter_map(|l| l.split(space).find(|w| !w.is_empty()));
    set(&mut hb, "held", Value::Arr(first.map(str).collect()), false);
    Ok(dumps(&Value::Obj(hb)) + "\n")
}

/// The fields this event sets after `state`, in the hook's order.
type Turn<'p, 'a> = (&'p mut Obj<'a>, &'p mut Obj<'a>);
fn fields<'a>(
    who: &Who,
    event: &str,
    ts: &str,
    (pay, hb): Turn<'_, 'a>,
    (held, capped): (&str, bool),
) -> Known<Vec<(&'static str, Value<'a>)>> {
    let moved = [("progress_ts", str(ts)), ("api_error", null())];
    Ok(match event {
        "SessionStart" => vec![
            ("tool", null()),
            ("tool_since", null()),
            ("calls", Value::Arr(Vec::new())),
        ],
        "UserPromptSubmit" => match (who.kind == "claude").then(|| crate::stop::last(pay)).transpose()? {
            Some(crate::stop::Entry::ApiError(t)) => vec![("turn_since", str(ts)), ("api_error", str(&t))],
            _ => vec![("turn_since", str(ts))],
        },
        "PreToolUse" => {
            let tool = Value::Str(text(pop(pay, "tool_name"), "?")?);
            let rest = [("tool", tool), ("tool_since", str(ts))];
            moved.into_iter().chain(rest).collect()
        }
        "PostToolUse" => {
            let calls = Value::Arr(calls(ts, pay, hb)?);
            let rest = [("tool", null()), ("tool_since", null()), ("calls", calls)];
            moved.into_iter().chain(rest).collect()
        }
        "StopFailure" => {
            let msg = match pop(pay, "last_assistant_message") {
                Some(Value::Str(m)) if !m.is_empty() => m,
                _ => format!("api error: {}", text(pop(pay, "error"), "unknown")?).into(),
            };
            let msg: String = msg.chars().take(120).collect();
            vec![("tool", null()), ("tool_since", null()), ("api_error", str(&msg))]
        }
        _ => {
            let f = [("tool", null()), ("tool_since", null())];
            f.into_iter()
                .chain(crate::stop::fields(who, ts, pay, held, capped)?)
                .collect()
        }
    })
}

/// PostToolUse: `[c for c in hb.get("calls") or [] if isinstance(c, dict)]`, this call, the last 8.
fn calls<'a>(ts: &str, pay: &mut Obj<'a>, hb: &mut Obj<'a>) -> Known<Vec<Value<'a>>> {
    let tool = text(pop(pay, "tool_name"), "?")?;
    let input = pop(pay, "tool_input").unwrap_or_else(null);
    let res = pop(pay, "tool_response").or_else(|| pop(pay, "tool_output"));
    let call = vec![
        ("sig".into(), str(&h(vec![Value::Str(tool), input])[..6])),
        ("res".into(), str(&h(vec![res.unwrap_or_else(null)])[..4])),
        ("ts".into(), str(ts)),
    ];
    let old = hb.iter_mut().find(|(k, _)| k == "calls");
    let mut calls = match old.map_or_else(null, |s| std::mem::replace(&mut s.1, null())) {
        Value::Arr(a) => a.into_iter().filter(|c| matches!(c, Value::Obj(_))).collect(),
        v if !truthy(&v) || matches!(v, Value::Str(_) | Value::Obj(_)) => Vec::new(),
        _ => return Err("calls that are not a list"),
    };
    calls.push(Value::Obj(call));
    calls.drain(..calls.len().saturating_sub(CALLS_KEEP));
    Ok(calls)
}

/// `str(v or or)` of a payload value that is not a list or an object.
fn text<'a>(v: Option<Value<'a>>, or: &'static str) -> Known<Cow<'a, str>> {
    match v.filter(truthy) {
        None => Ok(or.into()),
        Some(Value::Lit(l)) if l == "true" => Ok("True".into()),
        Some(Value::Str(s) | Value::Lit(s)) => Ok(s),
        _ => Err("a list or an object where the hook prints text"),
    }
}

/// `dict.pop(k, None)`.
pub fn pop<'a>(o: &mut Obj<'a>, k: &str) -> Option<Value<'a>> {
    o.iter().position(|(x, _)| x == k).map(|i| o.remove(i).1)
}

/// The hook's `h()`: zlib.crc32 of the parts' JSON, as 8 hex digits.
fn h(parts: Vec<Value>) -> String {
    let mut c = !0u32;
    for b in dumps(&Value::Arr(parts)).bytes() {
        c ^= u32::from(b);
        for _ in 0..8 {
            c = (c >> 1) ^ (0xEDB8_8320 & (c & 1).wrapping_neg());
        }
    }
    format!("{:08x}", !c)
}

pub fn str<'a>(s: &str) -> Value<'a> {
    Value::Str(s.to_string().into())
}

pub fn null<'a>() -> Value<'a> {
    Value::Lit("null".into())
}

/// This user may write p (its owner, with `bits` of its mode), or is root.
fn mine(p: &Path, bits: u32) -> Known<bool> {
    let me = fs::metadata("/proc/self").map_err(|_| "the user id")?.uid();
    Ok(fs::metadata(p).is_ok_and(|m| me == 0 || m.uid() == me && m.mode() & bits == bits))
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
pub fn truthy(v: &Value) -> bool {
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

// PLANT spl-agent-hook
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
