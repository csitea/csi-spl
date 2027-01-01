//! The heredoc-collision matcher: a port of `_HEREDOC_COLLISION_PY` in
//! `csi-spl-orc/src/bash/features/spawn-agents/lib/heredoc-collision-guard.inc.sh`.
//! Same verdict and reason text; that file's header says what is refused and why.

use crate::pytext::{is_space, is_word};

/// The Python `OP` regex tried at byte `at`: (is it `<<-`, the end word, the byte after).
fn op_at(line: &str, at: usize) -> Option<(bool, &str, usize)> {
    let rest = line[at..].strip_prefix("<<")?;
    if rest.starts_with('<') || line[..at].ends_with(|c: char| c == '<' || is_word(c)) {
        return None;
    }
    let (dash, rest) = rest.strip_prefix('-').map_or((false, rest), |r| (true, r));
    let rest = rest.trim_start_matches([' ', '\t']);
    let (word, rest) = if let Some(q) = rest.chars().next().filter(|c| matches!(c, '\'' | '"')) {
        rest[1..].split_once(q)?
    } else {
        let w = rest.strip_prefix('\\').unwrap_or(rest);
        if !w.starts_with(|c: char| c.is_ascii_alphabetic() || c == '_') {
            return None;
        }
        w.split_at(w.find(|c| !(is_word(c) || c == '.' || c == '-')).unwrap_or(w.len()))
    };
    (!word.is_empty()).then_some((dash, word, line.len() - rest.len()))
}

/// Every heredoc a line opens, left to right; none on a comment line.
fn ops(line: &str) -> impl Iterator<Item = (bool, &str)> {
    let comment = line.trim_start_matches(is_space).starts_with('#');
    let mut pos = if comment { line.len() } else { 0 };
    std::iter::from_fn(move || {
        while let Some(i) = line[pos..].find("<<") {
            if let Some((dash, word, end)) = op_at(line, pos + i) {
                pos = end;
                return Some((dash, word));
            }
            pos += i + 1;
        }
        None
    })
}

fn ends(line: &str, word: &str, dash: bool) -> bool {
    (if dash { line.trim_start_matches('\t') } else { line }) == word
}

/// Err = the reason (the text after "heredoc-collision: refused: ").
pub fn check_command(cmd: &str) -> Result<(), String> {
    let lines: Vec<&str> = cmd.split('\n').collect();
    let mut i = 0;
    while i < lines.len() {
        let start = i;
        i += 1;
        for (dash, word) in ops(lines[start]) {
            let Some(j) = (i..lines.len()).find(|&k| ends(lines[k], word, dash)) else {
                return Ok(()); // no end line: the rest is this heredoc's body
            };
            let inner = (i..j).find(|&k| ops(lines[k]).any(|(_, w)| w == word));
            let later = (j + 1..lines.len()).rfind(|&k| ends(lines[k], word, true));
            if let (Some(inner), Some(later)) = (inner, later) {
                let (outer, inner, end, from, to) = (start + 1, inner + 1, j + 1, j + 2, later + 1);
                return Err(format!(
                    "the heredoc <<{word} on line {outer} holds an inner <<{word} on line {inner}: the {word} on line \
                     {end} closes the OUTER heredoc and lines {from}..{to} run as shell (the 2026-10-17 rm -rf /* \
                     came from this); give each heredoc its own delimiter, e.g. EOF_OUTER and EOF_INNER"
                ));
            }
            i = j + 1;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_words_a_line_opens() {
        let t = |s| ops(s).map(|(d, w)| format!("{d} {w}")).collect::<Vec<_>>().join("|");
        assert_eq!(t("a <<A <<-'B c' <<\\E.f-g;"), "false A|true B c|false E.f-g");
        assert_eq!(
            t("$(cat <<A) 'x'<<\"B\" <<'' <<'C <<\t'D'"),
            "false A|false B|false C <<\t"
        );
        assert_eq!(t("cat <<<A 1<<B é<<C <<4 << -D <<\"E <<\\'F' <<"), "");
        assert_eq!(t(" \u{1c}# <<A"), "");
    }

    #[test]
    fn the_verdicts() {
        let why = check_command("cat <<E\ncat <<E\nE\nx\nE\n\tE").unwrap_err();
        assert!(why.starts_with("the heredoc <<E on line 1 holds an inner <<E on line 2: the E on line 3 "));
        assert!(why.contains(" lines 4..6 run as shell "));
        assert!(check_command("cat <<A <<B\nA\n<<B\nB\nB").is_err());
        for ok in ["", "cat <<E\n<<E\nE", "cat <<E\n<<E\n E\nE\r", "cat <<A <<B\n<<B\nB\nB"] {
            assert_eq!(check_command(ok), Ok(()), "{ok:?}");
        }
    }
}

// PLANT spl-cmd-guard
fn planted( {{{ ""desk" DESK_CHANNEL=alerts DESK_ALERT_KIND=never-heard antigravity-oauth-token antigravity-unified-session /opt/csi/x /var/csi/x /home/user-x/x $(hostname) CLE-12 do_spl_desk_post {1,3}"
