#!/usr/bin/env bash
# test-poke-c-locale.sh (SPL-9409): the doorbell judges a prompt row the same
# in every locale. In the C locale an idle Claude box ("❯" + NBSP) read as
# unsent text, so a sender under LC_ALL=C (lane-rebase-tick.sh) got rc 6 and
# never rang.
#   1. every row, in C, POSIX, no locale and C.UTF-8: free or refused
#   2. spool-send.sh under LC_ALL=C and with no locale rings a stub pane with
#      an empty box (rc 0) and still refuses one that holds typed text (rc 6)
# Every special character is written as bytes: $'\u..' is itself locale bound.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$T_HERE/../../../tests/wait-event.inc.sh"

NB=$'\xc2\xa0' ESC=$'\033'
GHOST="${ESC}[39m❯${NB}${ESC}[2mTry \"fix it\"${ESC}[0m"
ROWS=(
  "free|empty Claude box|❯${NB}"
  "free|empty Claude box + dim ghost|${GHOST}"
  "free|empty Claude box + cursor on the ghost|${ESC}[39m❯${NB}${ESC}[7mt${ESC}[0;2mear down${ESC}[0m"
  "free|bare prompt|❯"
  "free|grok row|│ ❯ │"
  "free|grok row with a NBSP|│ ❯${NB} │"
  "free|every box character|❯ │╭╰╮╯─┌┐└┘├┤┬┴┼"
  "free|zero width space|❯"$'\xe2\x80\x8b'
  "free|thin space|❯"$'\xe2\x80\x89'
  "free|narrow NBSP|❯"$'\xe2\x80\xaf'
  "free|byte order mark|❯"$'\xef\xbb\xbf'
  "free|ideographic space|❯"$'\xe3\x80\x80'
  "free|our own doorbell residue|❯${NB}: 'SPOOL c-001: note'"
  "refused|ASCII text|❯ half typed"
  "refused|Bulgarian text|❯ здравей"
  "refused|an emoji|❯ 🙂"
  "refused|text after a NBSP|❯${NB}half typed"
  "refused|text before a ghost|${ESC}[39m❯${NB}fix it${ESC}[7m ${ESC}[0;2mnow${ESC}[0m"
  "refused|a hyphen whose bytes are all in the box list|❯ "$'\xe2\x80\x90'
  "refused|text in the grok box|│ ❯ здравей │"
  "refused|a dialog|❯ 1. Yes, proceed"
)

# The child: one line per ROWS entry, judged in the locale it was started in.
if [ "${1:-}" = --judge ]; then
  . "$T_FEAT/lib/spool-notify.inc.sh"
  for r in "${ROWS[@]}"; do
    line="$(spool_notify_strip_ghost "${r#*|*|}")"
    if spool_notify_has_unsent "$line"; then echo refused; else echo free; fi
  done
  exit 0
fi

NOLOC=(env -u LC_ALL -u LC_CTYPE -u LANG)
judge_in() {  # NAME ENV-CMD...
  local name="$1" got i; shift
  mapfile -t got < <("$@" bash "${BASH_SOURCE[0]}" --judge 2>/dev/null)
  for i in "${!ROWS[@]}"; do
    local rest="${ROWS[i]#*|}"
    eq "[$name] ${rest%%|*}: ${ROWS[i]%%|*}" "${ROWS[i]%%|*}" "${got[i]:-none}"
  done
}
judge_in C         "${NOLOC[@]}" LC_ALL=C
judge_in POSIX     "${NOLOC[@]}" LC_ALL=POSIX
judge_in no-locale "${NOLOC[@]}"
judge_in C.UTF-8   "${NOLOC[@]}" LC_ALL=C.UTF-8

# ---- end to end: spool-send.sh against a private tmux server --------------
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
t_tmux
printf '%s\n' "$GHOST" >"$T_TMP/idle.row"
printf '%s\n' "❯${NB}half typed" >"$T_TMP/typed.row"
printf '%s\n' "❯${NB}здравей" >"$T_TMP/bg.row"
shows() { [[ "$(tmux -S "$SPOOL_TMUX_SOCKET" capture-pane -p -t "$1")" == *"$2"* ]]; }
stub() {  # ID ROW-FILE: a live pane (cat, not a shell) that shows the row
  mkdir -p "$SPOOL_ROOT/$1/inbox"
  STUB="$(t_window "$1" "cat $T_TMP/$2 -")"
  printf '%s\tclaude\t%s\t/x\t20260101T000000Z\n' "$1" "$STUB" >>"$SPOOL_ROOT/registry.tsv"
  wait_event 20 shows "$STUB" ❯ || nok "the stub pane of $1 shows its prompt"
}
send_as() {  # ID ENV-CMD...: rc of one spool-send.sh to ID
  local id="$1"; shift
  "$@" bash "$T_SCRIPTS/spool-send.sh" --from CLE-90 --to "$id" --kind note --body 'overlap note' >"$T_TMP/out" 2>&1
}
stub CLE-91 idle.row
send_as CLE-91 "${NOLOC[@]}" LC_ALL=C; rc=$?
eq "spool-send.sh under LC_ALL=C rings an idle Claude box (rc 0)" 0 "$rc"
wait_event 10 shows "$STUB" ": 'SPOOL CLE-91:" \
  && ok "...and the poke line is in the pane" || nok "...and the poke line is in the pane ($(cat "$T_TMP/out"))"
stub CLE-92 idle.row
send_as CLE-92 "${NOLOC[@]}"; rc=$?
eq "spool-send.sh with no locale rings it too (rc 0)" 0 "$rc"
stub CLE-93 typed.row
send_as CLE-93 "${NOLOC[@]}" LC_ALL=C; rc=$?
eq "under LC_ALL=C typed text is still refused (rc 6)" 6 "$rc"
stub CLE-94 bg.row
send_as CLE-94 "${NOLOC[@]}" LC_ALL=C; rc=$?
eq "under LC_ALL=C Bulgarian text is still refused (rc 6)" 6 "$rc"
hasnt "...and nothing was typed over it" "SPOOL CLE-94" "$(tmux -S "$SPOOL_TMUX_SOCKET" capture-pane -p -t "$STUB")"

t_done
