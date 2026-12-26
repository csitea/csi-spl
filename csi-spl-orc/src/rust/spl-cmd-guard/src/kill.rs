//! The kill-target matcher, first half: a port of `_KILL_TARGET_GUARD_PY` in
//! `csi-spl-orc/src/bash/features/spawn-agents/lib/kill-target-guard.inc.sh`,
//! same walk, same reason text. What it does not judge yet is `Stop::Python`,
//! never an allow: `LEFT`, and a literal pid (it needs the process table).

use crate::guard::{self, SHELLS};
use crate::lexer;
use crate::pytext::{base, is_assignment, is_space};

const KILLS: [&str; 3] = ["kill", "pkill", "killall"];
const WRAP: [&str; 22] = [
    "env", "command", "exec", "nohup", "time", "nice", "ionice", "setsid", "stdbuf", "timeout", "builtin", "chronic",
    "unbuffer", "flock", "doas", "sudo", "then", "do", "else", "!", "watch", "strace",
];
const LEFT: [&str; 9] = [
    "tmux",
    "send-keys",
    "send",
    "ssh",
    "eval",
    "screen",
    "su",
    "runuser",
    "pkill",
];
const OWN: [&str; 4] = ["$!", "${!}", "$$", "${$}"];
const RULE: &str =
    "never kill pid 0/1, a process group, tmux, cron, systemd, sshd or another agent; name your own child pids";

/// Why a command is not allowed here; `Python`: that matcher decides.
#[derive(Debug, PartialEq, Eq)]
pub enum Stop {
    Refuse(String),
    Python,
}
type R = Result<(), Stop>;

fn refuse(why: &str) -> R {
    Err(Stop::Refuse(format!("{why}; {RULE}")))
}

/// The first stop on the walk wins, as Python's first `raise` does.
pub fn check_command(cmd: &str) -> R {
    check(cmd, 0)
}

fn check(cmd: &str, depth: usize) -> R {
    if depth > 8 {
        return Err(Stop::Refuse("the command nests too deep to read (fail closed)".into()));
    }
    if !cmd.contains("kill") && !cmd.contains("send") {
        return Ok(());
    }
    let cmd = &guard::heredocs(cmd, |c| check(c, depth + 1))?;
    let left = if cmd.contains("tmux") && cmd.contains("send") {
        Err(Stop::Python)
    } else {
        Ok(())
    };
    match lexer::tokens(&cmd.replace(['`', '\n'], " ; ").replace("$(", " ; ( ")) {
        Ok(toks) => toks
            .split(|t| guard::is_separator(t))
            .try_for_each(|seg| segment(seg, depth))?,
        Err(e) if after(cmd, &KILLS).any(|r| r.is_empty() || r.starts_with(is_space)) => {
            let why = format!("cannot tokenize a command that runs kill ({e}); fail closed");
            return Err(Stop::Refuse(why));
        }
        Err(_) => return left,
    }
    if after(cmd, &KILLS[..2]).any(computed) {
        return refuse("kill with a computed target list ($( ) or backticks)");
    }
    left
}

/// The text after each of `words` that starts a word: `(^|[\s;&|(`/])<word>`.
fn after<'a>(cmd: &'a str, words: &'a [&str]) -> impl Iterator<Item = &'a str> {
    let starts = |s: &str| s.is_empty() || s.ends_with(|c| is_space(c) || ";&|(`/".contains(c));
    let hits = words.iter().flat_map(|w| cmd.match_indices(w));
    hits.filter(move |(p, _)| starts(&cmd[..*p]))
        .map(|(p, w)| &cmd[p + w.len()..])
}

/// `^\s[^;&|\n]*(\$\(|`)`
fn computed(rest: &str) -> bool {
    let args = rest
        .strip_prefix(is_space)
        .and_then(|r| r.split([';', '&', '|', '\n']).next());
    args.is_some_and(|a| a.contains("$(") || a.contains('`'))
}

fn segment(toks: &[String], depth: usize) -> R {
    let mut i = 0;
    while let Some(t) = toks.get(i) {
        i += 1;
        let (b, rest) = (base(t), &toks[i..]);
        if is_assignment(t) {
            continue;
        }
        if WRAP.contains(&b) {
            i = guard::skip_wrapper(b, toks, i, |c| check(c, depth + 1))?;
            continue;
        }
        return match b {
            "xargs" if rest.iter().any(|w| KILLS.contains(&base(w))) => {
                refuse("xargs ... kill: the targets are computed")
            }
            "killall" => refuse("killall matches by name across every seat"),
            "kill" => kill(rest),
            _ if LEFT.contains(&b) => Err(Stop::Python),
            _ if SHELLS.contains(&b) => {
                let c = rest.windows(2).find(|w| guard::is_dash_c(&w[0]));
                c.map_or(Ok(()), |w| check(&w[1], depth + 1))
            }
            _ => Ok(()),
        };
    }
    Ok(())
}

fn kill(args: &[String]) -> R {
    let (mut targets, mut i, mut sig) = (Vec::new(), 0, false);
    while let Some(a) = args.get(i).map(String::as_str) {
        i += 1;
        match a {
            "--" => {
                targets.extend(args[i..].iter().map(String::as_str));
                break;
            }
            "-l" | "-L" | "--list" | "--table" => return Ok(()),
            "-s" | "-n" | "--signal" if targets.is_empty() => (sig, i) = (true, i + 1),
            // the first -X is the signal: -9, -TERM, -SIGKILL
            _ if a.starts_with('-') && a.len() > 1 && targets.is_empty() && !sig => sig = true,
            _ => targets.push(a),
        }
    }
    targets.into_iter().try_for_each(target)
}

fn target(t: &str) -> R {
    if OWN.contains(&t) || t.starts_with('%') {
        return Ok(());
    }
    if t.contains(['$', '`', '*']) {
        return refuse(&format!(
            "kill with a computed target {t} cannot be read before it runs"
        ));
    }
    let n = t.strip_prefix('-').unwrap_or(t);
    if n.is_empty() || !n.bytes().all(|c| c.is_ascii_digit()) {
        return refuse(&format!("kill target {t} is not a pid"));
    }
    if n.len() > 4300 {
        return Err(Stop::Refuse("guard error ValueError (fail closed)".into())); // Python's int() limit
    }
    match n.trim_start_matches('0') {
        "" => refuse("kill 0 signals the caller's whole process group"),
        _ if t.starts_with('-') => refuse(&format!("kill {t} signals a process group")),
        "1" => refuse("kill 1 targets init"),
        _ => Err(Stop::Python),
    }
}
