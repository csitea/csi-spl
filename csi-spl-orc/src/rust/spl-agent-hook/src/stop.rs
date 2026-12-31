//! 2d: the Stop of vibe (2d-1). Planned only when nothing Python still
//! decides (the inbox, the paused notice) can turn the state to "working".
use crate::json::Value;
use crate::plan::{Known, Obj, Who, null, str};
use std::{fs, path::Path};

/// The fields a vibe Stop sets after `tool` and `tool_since`.
/// `capped`: vibe's denies of this session reached VIBE_DENY_MAX.
pub fn fields(who: &Who, ts: &str, capped: bool) -> Known<Vec<(&'static str, Value<'static>)>> {
    if who.kind != "vibe" {
        return Ok(Vec::new());
    }
    if !capped {
        silent(&who.dir)?;
    }
    let zero = Value::Lit("0".into());
    Ok(vec![
        ("progress_ts", str(ts)),
        ("api_error", null()),
        ("stop_denies", zero),
    ])
}

/// vibe: `n = hb.get("stop_denies")` counts when an int of the same session; is it 3 or more?
pub fn capped(hb: &Obj, sid: Option<&Value>) -> Known<bool> {
    let same = match (sid, get(hb, "session")) {
        (None, Some(Value::Lit(l))) => l != "nan", // nan != nan
        (None, _) => true,
        (Some(Value::Str(a)), Some(Value::Str(b))) => a == b,
        (Some(_), None) => false,
        (Some(_), Some(Value::Lit(l))) if l == "null" => false,
        _ => return Err("a session that is not text"),
    };
    Ok(match get(hb, "stop_denies") {
        Some(Value::Lit(n)) if same && n.bytes().all(|b| b.is_ascii_digit()) => n.len() > 1 || n.as_ref() >= "3",
        _ => false,
    })
}

/// inject(False) and paused_notice(True) show nothing and do not raise.
fn silent(d: &Path) -> Known<()> {
    let text = |p: &Path| fs::read(p).map_or(true, |b| std::str::from_utf8(&b).is_ok());
    let lt = d.join("lifetime");
    if !quiet(d) {
        return Err("a message the inbox may show");
    }
    if !text(&d.join(".hook-seen")) || !text(&lt.join("brief.md")) {
        return Err("a .hook-seen or brief.md that is not UTF-8");
    }
    if lt.join("topic-paused.state").exists() {
        return Err("the paused-topic state");
    }
    Ok(())
}

/// No regular `*.json` directly in <dir>/inbox: no message, no stub.
fn quiet(d: &Path) -> bool {
    let Ok(dir) = fs::read_dir(d.join("inbox")) else {
        return true; // os.listdir fails: []
    };
    let json = |e: &fs::DirEntry| e.file_name().as_encoded_bytes().ends_with(b".json");
    !dir.flatten()
        .any(|e| json(&e) && fs::metadata(e.path()).is_ok_and(|m| m.is_file()))
}

/// `dict.get(k)`.
fn get<'b, 'a>(o: &'b Obj<'a>, k: &str) -> Option<&'b Value<'a>> {
    o.iter().find(|(x, _)| x == k).map(|(_, v)| v)
}
