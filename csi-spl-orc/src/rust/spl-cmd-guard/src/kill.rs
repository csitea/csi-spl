//! The kill-target matcher, first half: a port of `_KILL_TARGET_GUARD_PY` in
//! `csi-spl-orc/src/bash/features/spawn-agents/lib/kill-target-guard.inc.sh`,
//! same walk, same reason text. A command word in `LEFT` is `Stop::Python`, never an allow.

use crate::guard::{self, SHELLS};
use crate::lexer;
use crate::pytext::{base, is_assignment, is_space};

const KILLS: [&str; 3] = ["kill", "pkill", "killall"];
const WRAP: [&str; 22] = [
    "env", "command", "exec", "nohup", "time", "nice", "ionice", "setsid", "stdbuf", "timeout", "builtin", "chronic",
    "unbuffer", "flock", "doas", "sudo", "then", "do", "else", "!", "watch", "strace",
];
const LEFT: &str = "kill pkill tmux send-keys send ssh eval screen su runuser";
const RULE: &str =
    "never kill pid 0/1, a process group, tmux, cron, systemd, sshd or another agent; name your own child pids";

/// Why a command is not allowed here; `Python`: that matcher decides.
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
    let tmux = cmd.contains("tmux") && cmd.contains("send");
    let left = if tmux { Err(Stop::Python) } else { Ok(()) };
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
    let mut args = rest.strip_prefix(is_space).unwrap_or("").split([';', '&', '|', '\n']);
    args.next().is_some_and(|a| a.contains("$(") || a.contains('`'))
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
            _ if LEFT.split(' ').any(|w| w == b) => Err(Stop::Python),
            _ if SHELLS.contains(&b) => {
                let c = rest.windows(2).find(|w| guard::is_dash_c(&w[0]));
                c.map_or(Ok(()), |w| check(&w[1], depth + 1))
            }
            _ => Ok(()),
        };
    }
    Ok(())
}
