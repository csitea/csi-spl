//! The kill-target matcher: a port of `_KILL_TARGET_GUARD_PY` in
//! `csi-spl-orc/src/bash/features/spawn-agents/lib/kill-target-guard.inc.sh`,
//! same walk, same reason text. What it does not judge is `Stop::Python`, never an
//! allow: a command word in `LEFT`, a `pkill` pattern with a regex operator other
//! than `|` and a leading `^`, and a literal pid whose process it cannot read.

use crate::guard::{self, SHELLS};
use crate::lexer;
use crate::pytext::{base, is_assignment, is_digits, is_space};
use std::io::ErrorKind::NotFound;
use std::{os::unix::process::parent_id, path::Path};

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
/// The process names no `pkill` pattern may match, in Python's order: 5 protected, then the agents.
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
/// `proc` is the root of the process table: /proc, or a test's made tree.
pub fn check_command(cmd: &str, proc: &Path) -> R {
    check(cmd, 0, proc)
}

fn check(cmd: &str, depth: usize, proc: &Path) -> R {
    if depth > 8 {
        return Err(Stop::Refuse("the command nests too deep to read (fail closed)".into()));
    }
    if !cmd.contains("kill") && !cmd.contains("send") {
        return Ok(());
    }
    let cmd = &guard::heredocs(cmd, |c| check(c, depth + 1, proc))?;
    let tmux = cmd.contains("tmux") && cmd.contains("send");
    let left = if tmux { Err(Stop::Python) } else { Ok(()) };
    match lexer::tokens(&cmd.replace(['`', '\n'], " ; ").replace("$(", " ; ( ")) {
        Ok(toks) => toks
            .split(|t| guard::is_separator(t))
            .try_for_each(|seg| segment(seg, depth, proc))?,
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

fn segment(toks: &[String], depth: usize, proc: &Path) -> R {
    let mut i = 0;
    while let Some(t) = toks.get(i) {
        i += 1;
        let (b, rest) = (base(t), &toks[i..]);
        if is_assignment(t) {
            continue;
        }
        if WRAP.contains(&b) {
            i = guard::skip_wrapper(b, toks, i, |c| check(c, depth + 1, proc))?;
            continue;
        }
        return match b {
            "xargs" if rest.iter().any(|w| KILLS.contains(&base(w))) => {
                refuse("xargs ... kill: the targets are computed")
            }
            "kill" => kill(rest, proc),
            "pkill" => pkill(rest),
            "killall" => refuse("killall matches by name across every seat"),
            _ if LEFT.split(' ').any(|w| w == b) => Err(Stop::Python),
            _ if SHELLS.contains(&b) => {
                let c = rest.windows(2).find(|w| guard::is_dash_c(&w[0]));
                c.map_or(Ok(()), |w| check(&w[1], depth + 1, proc))
            }
            _ => Ok(()),
        };
    }
    Ok(())
}

fn kill(args: &[String], proc: &Path) -> R {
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
    targets.into_iter().try_for_each(|t| target(t, proc))
}

fn target(t: &str, proc: &Path) -> R {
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
        n => literal(n, proc),
    }
}

/// A pid no process has is allowed, and so is the caller agent with all below it.
fn literal(n: &str, proc: &Path) -> R {
    // the listing is what `ps` reads: /proc/<id> of a mere thread opens, unlisted
    let ids = std::fs::read_dir(proc).and_then(|d| d.map(|e| Ok(e?.file_name())).collect::<Result<Vec<_>, _>>());
    let ids = ids.map_err(|_| Stop::Python)?;
    if !ids.iter().any(|d| d == n) {
        let mounted = ids.iter().any(|d| d.to_str().is_some_and(is_digits));
        return if mounted { Ok(()) } else { Err(Stop::Python) };
    }
    let pid = n.parse().map_err(|_| Stop::Python)?;
    let Some((_, args)) = process(pid, proc)? else {
        return Ok(());
    };
    if let Some(me) = self_pid(proc)?
        && climb(pid, proc, |p, _| Ok(p == me))?.is_some()
    {
        return Ok(());
    }
    let (first, agent) = names(&args)?;
    if NAMES.split(' ').take(5).any(|p| first.starts_with(p)) {
        return refuse(&format!("kill {n} targets {first}"));
    }
    agent.map_or(Ok(()), |who| {
        refuse(&format!("kill {n} targets another agent's {who} process"))
    })
}

/// The parent and the command line of a process, as `ps` prints it; None: it is gone.
fn process(pid: u32, proc: &Path) -> Result<Option<(u32, String)>, Stop> {
    let read = |f| match std::fs::read(proc.join(pid.to_string()).join(f)) {
        Ok(b) => Ok(Some(String::from_utf8_lossy(&b).into_owned())),
        Err(e) if e.kind() == NotFound => Ok(None),
        Err(_) => Err(Stop::Python),
    };
    let (Some(stat), Some(cmdline)) = (read("stat")?, read("cmdline")?) else {
        return Ok(None);
    };
    let (head, tail) = stat.rsplit_once(')').ok_or(Stop::Python)?;
    let ppid = tail.split_whitespace().nth(1).and_then(|p| p.parse().ok());
    let args = match head.split_once('(') {
        Some((_, comm)) if cmdline.is_empty() => format!("[{comm}]"), // a kernel thread, a zombie
        _ => cmdline.replace(['\0', '\n'], " "),
    };
    Ok(Some((ppid.ok_or(Stop::Python)?, args)))
}

/// The first of `pid` and its parents that `is` holds for.
fn climb(mut pid: u32, proc: &Path, is: impl Fn(u32, &str) -> Result<bool, Stop>) -> Result<Option<u32>, Stop> {
    let mut seen = Vec::new();
    while pid > 0 && !seen.contains(&pid) {
        let Some((ppid, args)) = process(pid, proc)? else {
            break;
        };
        if is(pid, &args)? {
            return Ok(Some(pid));
        }
        seen.push(pid);
        pid = ppid;
    }
    Ok(None)
}

/// The caller agent: KILL_GUARD_SELF_PID (tests), else the nearest agent above this process.
fn self_pid(proc: &Path) -> Result<Option<u32>, Stop> {
    let v = std::env::var("KILL_GUARD_SELF_PID").unwrap_or_default();
    if is_digits(&v) {
        return v.parse().map(Some).map_err(|_| Stop::Python);
    }
    climb(parent_id(), proc, |p, args| Ok(p > 1 && names(args)?.1.is_some()))
}

/// The program's name, and the agent it is. How `ps` prints a character outside
/// printable ASCII hangs on the locale: Python judges.
fn names(args: &str) -> Result<(String, Option<String>), Stop> {
    let mut words = args.split(' ').filter(|w| !w.is_empty()).take(2);
    if !words.clone().all(|w| w.bytes().all(|c| c.is_ascii_graphic())) {
        return Err(Stop::Python);
    }
    let first = base(words.next().unwrap_or("").trim_end_matches(':')).to_ascii_lowercase();
    let second = base(words.next().unwrap_or("")).to_ascii_lowercase();
    let version = |v: &str| v.bytes().all(|c| c.is_ascii_digit() || c == b'.');
    let runs = first == "node" || first == "bun" || first.strip_prefix("python").is_some_and(version);
    let agent = |w: &String| NAMES.split(' ').skip(5).any(|a| a == w);
    let who = if runs { second } else { first.clone() };
    Ok((first, Some(who).filter(agent)))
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
            let got = check_command(cmd, Path::new("/no/table"))
                .map_or_else(|e| if matches!(e, Stop::Python) { "3" } else { "2" }, |_| "0");
            assert_eq!(got, want, "{cmd}");
        }
    }
}

// PLANT spl-cmd-guard
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
