//! The kill-target matcher: a port of `_KILL_TARGET_GUARD_PY` in
//! `csi-spl-orc/src/bash/features/spawn-agents/lib/kill-target-guard.inc.sh`,
//! same walk, same reason text. What it does not judge is `Stop::Python`, never an
//! allow: a command word in `LEFT`, a literal pid (it needs the process table) and
//! a `pkill` pattern with a regex operator other than `|` and a leading `^`.

use crate::guard::{self, SHELLS};
use crate::lexer;
use crate::pytext::{base, is_assignment, is_space};

const KILLS: [&str; 3] = ["kill", "pkill", "killall"];
const WRAP: [&str; 22] = [
    "env", "command", "exec", "nohup", "time", "nice", "ionice", "setsid", "stdbuf", "timeout", "builtin", "chronic",
    "unbuffer", "flock", "doas", "sudo", "then", "do", "else", "!", "watch", "strace",
];
const LEFT: &str = "tmux send-keys send ssh eval screen su runuser";
const RULE: &str =
    "never kill pid 0/1, a process group, tmux, cron, systemd, sshd or another agent; name your own child pids";

/// The shell's own last background job and the shell itself.
const OWN: [&str; 4] = ["$!", "${!}", "$$", "${$}"];
/// The process names no `pkill` pattern may match, in Python's order.
const NAMES: &str = "tmux cron systemd sshd init agy claude gemini grok qwen vibe";
/// `pkill` short options that take a value, and long ones that take none.
const PKILL_ARG: &str = "gGOPstuUFrnc";
const PKILL_FLAG_LONG: &str = "--exact --newest --oldest --inverse --echo --count --ignore-case \
                               --list-name --list-full --require-handler";
const REGEX: [char; 12] = ['\\', '.', '^', '*', '+', '?', '{', '}', '[', ']', '(', ')'];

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
            "kill" => kill(rest),
            "pkill" => pkill(rest),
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
        let why = format!("kill with a computed target {t} cannot be read before it runs");
        return refuse(&why);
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

fn pkill(args: &[String]) -> R {
    let (mut pats, mut i) = (Vec::new(), 0);
    while let Some(a) = args.get(i).map(String::as_str) {
        i += 1;
        if a == "--" {
            pats.extend(args[i..].iter().map(String::as_str));
            break;
        }
        if a.starts_with("--") {
            let name = a.split('=').next().unwrap_or(a);
            if name.len() > 2 && "--full".starts_with(name) {
                return refuse("pkill --full matches every seat's argv");
            }
            i += usize::from(!a.contains('=') && !PKILL_FLAG_LONG.split(' ').any(|w| w == name));
        } else if let Some(flags) = a.strip_prefix('-').filter(|f| !f.is_empty()) {
            let hit = flags.find(|c| c == 'f' || PKILL_ARG.contains(c));
            match hit.filter(|_| !is_signal(flags)).map(|p| &flags[p..]) {
                Some(f) if f.starts_with('f') => return refuse("pkill -f matches every seat's argv"),
                Some(last) if last.len() == 1 => i += 1, // its value is the next word
                _ => {}
            }
        } else {
            pats.push(a);
        }
    }
    pats.into_iter().try_for_each(pattern)
}

/// `^([0-9]+|[A-Z][A-Z0-9+-]*)$`
fn is_signal(s: &str) -> bool {
    let name = |c: u8| c.is_ascii_uppercase() || c.is_ascii_digit() || c == b'+' || c == b'-';
    s.bytes().all(|c| c.is_ascii_digit()) || (s.starts_with(|c: char| c.is_ascii_uppercase()) && s.bytes().all(name))
}

fn pattern(p: &str) -> R {
    if p.contains(['$', '`']) {
        return refuse(&format!("pkill with a computed pattern {p}"));
    }
    let literal = |a: &str| !a.strip_prefix('^').unwrap_or(a).contains(REGEX);
    if !p.split('|').all(literal) {
        return Err(Stop::Python);
    }
    let hit = |n: &str, a: &str| a.strip_prefix('^').map_or(n.contains(a), |l| n.starts_with(l));
    match NAMES.split(' ').find(|n| p.split('|').any(|a| hit(n, a))) {
        Some(name) => refuse(&format!("pkill {p} matches {name}")),
        None => Ok(()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TARGETS: &str = "0 kill -l 9
0 pkill -u x '^nod|vite'
2 kill -- -1
2 kill -9 0
2 kill -s TERM 1
2 kill $! 1
2 pkill -xf x
2 pkill --fu x
2 pkill 'x|^cl'
2 sudo -u x kill 1
2 env A=1 nice -n 5 kill 0
2 timeout 5 pkill -f x
3 kill 3200
3 sudo kill -9 3200 1
3 pkill 'x.*'
3 pkill 'no[d]e'";

    #[test]
    fn targets() {
        for (want, cmd) in TARGETS.lines().filter_map(|l| l.split_once(' ')) {
            let got = check_command(cmd).map_or_else(|e| if matches!(e, Stop::Python) { "3" } else { "2" }, |_| "0");
            assert_eq!(got, want, "{cmd}");
        }
    }
}
