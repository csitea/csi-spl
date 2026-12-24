#!/usr/bin/env bash
# S9 (spec 102 8.1): stuck, read from what is ABSENT, never from what text is
# on the screen. ALL of these hold for WD_STUCK_MIN (10 min):
#   1. the harness process lives (a pid)
#   2. no progress (wd_progress) for that long
#   3. not in a tool within its cap (S4's cap)
#   4. the pane did not change since the input of 5 was delivered: pane_age,
#      kept by the watchdog over `s9.sh --norm` of the screen (poke lines and
#      the bottom WD_S9_STATUS_ROWS (1) rows removed), covers the window give
#      or take WD_S9_SLACK s (60)
#   5. a keystroke reached the pane and not the model: the oldest line of
#      <id>/lifetime/input.log ("<ts> <kind>", written by every poke sender;
#      "refused-<kind>" when the sender refused it because the screen reads as
#      unsent text, as a select dialog's "❯ 1. ..." row does) after the last
#      UserPromptSubmit (heartbeat turn_since + heartbeat.log), give or take
#      WD_S9_UPS_SLACK s (5) for a typed line, stamped after its keystroke. A refused line
#      stops counting once progress followed it and no unread file as old
#      as it is left (its message was read; a dialog makes no progress), or
#      while the pane proves an idle seat at an EMPTY box (s9_idle_box, SPL-9403)
# A harness whose hook emits no UserPromptSubmit (heartbeat harness is not
# claude, or no heartbeat) reads 5 as "an input after the last progress" and
# waits 2 x WD_STUCK_MIN. A dialog of any wording swallows the keystroke; an
# idle agent with nothing typed into it fails 5 and is left alone.
# An unread inbox file newer than the last progress and the last input, older
# than WD_S9_POKE_GRACE s (60), is not input yet: one line `POKE <file>` asks
# the watchdog to poke it once (no HIT); that poke starts the window. Only
# once input.log exists: until a sender of this tree has poked the agent, no
# file reads as unpoked (a box mid-rollout is not poked twice per message).
# A background shell counted in the footer holds S9 for WD_S9_BG_SHELL_MAX s
# (7200) past the last progress (SPL-7173).
# Usage: s9.sh ID PID PANE (WD_CTX set; see lib.inc.sh; reads input_log,
#        hblog, pane_age besides the shared files)
#        s9.sh --norm   the screen on stdin, the text condition 4 hashes
#        s9.sh --scrub  the screen on stdin, secrets as [scrubbed] (the S9 snapshot)
if [[ "${1:-}" == --norm ]]; then
  r="${WD_S9_STATUS_ROWS:-1}"; [[ "$r" =~ ^[0-9]+$ ]] || r=1
  grep -v -- ": 'SPOOL " | sed -e 's/[[:space:]]*$//' | awk -v r="$r" '{ l[NR] = $0 } $0 != "" { last = NR }
    END { n = 0; for (i = last; i > 0 && n < r; i--) if (l[i] != "") { n++; cut = i }
          if (n == 0) cut = last + 1
          for (i = 1; i < cut; i++) print l[i] }'
  exit 0
fi
if [[ "${1:-}" == --scrub ]]; then
  sed -E -e '/-----BEGIN [A-Z ]*PRIVATE KEY-----/,/-----END [A-Z ]*PRIVATE KEY-----/c\[scrubbed]' \
    -e 's/(xox[abposr]-|gh[opsu]_|github_pat_|glpat-|sk-ant-|sk-|AKIA|AIza|ya29\.)[A-Za-z0-9_.-]{8,}/[scrubbed]/g' \
    -e 's/((password|passwd|secret|token|api[_-]?key)[[:space:]]*[=:][[:space:]]*)[^[:space:]]+/\1[scrubbed]/Ig' \
    -e 's/(Bearer[[:space:]]+)[A-Za-z0-9_.=-]{8,}/\1[scrubbed]/g'
  exit 0
fi
# the scripts dir with no dirname fork (SPL-7550); "." for a bare name, as dirname
if [[ "$0" == */* ]]; then WD_SDIR="${0%/*}"; else WD_SDIR=.; fi
# shellcheck source=lib.inc.sh
. "${WD_SDIR:-/}/lib.inc.sh"
[[ -n "$WD_PID" ]] || exit 0
stuck=$(( ${WD_STUCK_MIN:-10} * 60 ))

# A line counts only when its first field is a whole "YYYY-MM-DDTHH:MM:SSZ":
# GNU date reads an empty or NUL-cut field as today 00:00:00Z, so a line of 26
# NULs + "<ts> note" (c-545 / c-528 after an unclean stop, restarted
# by S9 at 2026-11-11T00:10:18Z, n=2) read as a keystroke at every midnight.
#
# s9_read BASE SLACK PROG: the three files in ONE awk (SPL-9424; it was six
# pipelines, 37 forks an agent), as "<base> <last> <typed> <refused> <newest>":
#   base     the newest of BASE and hblog's UserPromptSubmit (rule ups only)
#   last     the newest input_log line, typed or refused
#   typed    the oldest typed line after base + slack
#   refused  the oldest refused line after base that was not handled: a
#            refusal is handled once PROG is newer than it and so is every
#            unread file from another sender (below)
#   newest   the newest unread file from another sender
# "-" for none. ep() is the epoch of such a time, -1 for a day date refuses.
s9_read() {
  awk -v base="$1" -v slack="$2" -v prog="$3" -v rule="$rule" -v me="$WD_ID" -v dir="$WD_CTX" '
    function ep(t,  y, m, d, H, M, S, dm) {
      if (t !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/) return -1
      y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
      H = substr(t, 12, 2) + 0; M = substr(t, 15, 2) + 0; S = substr(t, 18, 2) + 0
      dm = m == 2 ? 28 + (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) : 30 + (m < 8 ? m % 2 : 1 - m % 2)
      if (m < 1 || m > 12 || d < 1 || d > dm || H > 23 || M > 59 || S > 59) return -1
      if (m < 3) { y--; m += 12 }
      return (365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + d - 719469) * 86400 + H * 3600 + M * 60 + S
    }
    function out(v) { return v == "" ? "-" : sprintf("%.0f", v) }
    BEGIN {
      base += 0
      f = dir "/hblog"
      while (rule == "ups" && (getline < f) > 0) if ($2 == "UserPromptSubmit" && (e = ep($1)) > base) base = e
      if (rule != "ups" || base <= 0) slack = 0
      f = dir "/inbox"
      while ((getline < f) > 0) if ($4 != me && $4 !~ ("^" me "@")) {
        if (unread == "" || $1 + 0 < unread) unread = $1 + 0
        if (newest == "" || $1 + 0 > newest) newest = $1 + 0
      }
      f = dir "/input_log"
      while ((getline < f) > 0) {
        if ((e = ep($1)) < 0) continue
        if (last == "" || e > last) last = e
        if ($2 !~ /^refused-/) { if (e > base + slack && (typed == "" || e < typed)) typed = e }
        else if (e > base && !(prog != "" && prog + 0 > e && (unread == "" || unread > e)) && (refused == "" || e < refused)) refused = e
      }
      print out(base), out(last), out(typed), out(refused), out(newest)
    }' </dev/null 2>/dev/null
}

rule=ups win="$stuck"
[[ "$(wd_hb harness)" == claude ]] || { rule=2x; win=$((2 * stuck)); }
prog="$(wd_progress)"
base="$(wd_epoch "$(wd_hb turn_since)")"
[[ "$rule" == ups ]] || base="${prog:-0}"
[[ "$base" =~ ^[0-9]+$ ]] || base=0
# A refused poke stays S9 input only while its message may still wait: once
# the seat made progress after it AND no unread file from another sender is
# as old as it (mtime <= its ts: the file it announced), the message was read
# through spool recv. c-003 2026-10-14 (n=1): a refused-note while mid-turn,
# read and archived 20 s later, then taken over after 10 idle min. A seat
# parked on a dialog makes no progress, so its refusals still count (3a60d4ca8).
# 0 when the pane proves a healthy idle seat: one prompt row, no menu row,
# between its last two rules, nothing typed in it (the input file, where the
# ghost text is cut), no spinner, and a heartbeat that says idle or none. The
# input file alone cannot say it: it is empty for an empty claude box and for
# a dialog. A refused poke typed nothing there, so it waits in the inbox and
# not in the pane (SPL-9403, c-238 2026-12-24, n=1: 43 "would takeover" lines
# on an idle seat; its notes were refused by a sender in the C locale, which
# reads the NBSP of an empty claude box as unsent text). A typed poke counts.
s9_idle_box() {
  local st
  st="$(wd_hb state)"
  [[ -z "$st" || "$st" == idle ]] && ! wd_has spin_age || return 1
  if wd_has input; then wd_box_empty || return 1; fi
  wd_f pane | awk '/^─/ { r[++n] = NR } { l[NR] = $0 }
    END { if (n < 2) exit 1
      for (i = r[n - 1] + 1; i < r[n]; i++) if (l[i] ~ /[^[:space:]]/) { k++; t = l[i] }
      exit !(k == 1 && t ~ /^[[:space:]]*(❯|›|>)/ && t !~ /^[[:space:]]*(❯|›|>)[^0-9A-Za-z]*[0-9]+[.)]/) }'
}
# A typed poke's line is written AFTER its keystroke and Enter (spool-send.sh),
# so a model that takes the prompt at once logs its UserPromptSubmit up to a
# few s BEFORE the stamp: a typed input within WD_S9_UPS_SLACK s (5) after the
# base was taken (SPL-7531, c-105 2026-12-07T18:09:35Z, n=1: UPS 17:59:01Z,
# stamp 17:59:02Z, answered and idle, restarted). A refused line typed nothing,
# so it gets no slack; rule 2x's base is progress, as before.
slack="${WD_S9_UPS_SLACK:-5}"; [[ "$slack" =~ ^[0-9]+$ ]] || slack=5
last_in="" typed="" refused="" newest=""
read -r base last_in typed refused newest < <(s9_read "$base" "$slack" "$prog") || true
first="${typed#-}"
if [[ "$refused" =~ ^[0-9]+$ ]] && { [[ -z "$first" ]] || (( refused < first )); } && ! s9_idle_box; then first="$refused"; fi

if [[ -z "$first" ]]; then
  # nothing typed waits for the model: an unpoked unread file gets ONE poke
  [[ "$last_in" =~ ^[0-9]+$ && "$newest" =~ ^[0-9]+$ ]] && (( newest > ${prog:-0} && newest > last_in )) || exit 0
  wd_f inbox | awk -v p="${prog:-0}" -v i="${last_in:-0}" -v now="$WD_NOW" -v g="${WD_S9_POKE_GRACE:-60}" -v me="$WD_ID" \
    '$1 > p && $1 > i && now - $1 >= g && $4 != me && $4 !~ ("^" me "@") { print "POKE " $2 }'
  exit 0
fi
(( WD_NOW - first >= win )) || exit 0
# rule 2x has no UserPromptSubmit to prove the model took the keystroke; an
# input box drawn EMPTY proves it left the box (a-849 2026-10-10, n=1: an
# agy seat idle on its own timer after answering the poke was taken over).
# Text still on the prompt, or no box (a dialog), still counts.
[[ "$rule" == 2x ]] && wd_box_empty && exit 0
if [[ -n "$prog" ]]; then (( WD_NOW - prog >= win )) || exit 0; fi
if [[ "$(wd_hb state)" == in-tool ]]; then
  # a gate under the harness holds the cap at any age (wd_gate, SPL-7950)
  wd_has gate && exit 0
  since="$(wd_epoch "$(wd_hb tool_since)")"
  [[ -n "$since" ]] && (( WD_NOW - since <= $(wd_tool_cap "$(wd_hb tool)") )) && exit 0
fi
# A turn that ended with a background shell still running waits on that
# shell; it is not stuck (SPL-7173, c-326 2026-12-03 12:36Z, n=1: restarted
# while its 56 min orc suite ran, the suite killed). Claude Code's footer
# counts them ("⏵⏵ bypass permissions on · 1 shell"); the turn's "· 1 shell
# still running" line is history and is not read. S9 WAITS, up to
# WD_S9_BG_SHELL_MAX s (7200) past the last progress, then fires as before:
# the shell's end is what the seat waits on, a notice would only ask the
# holder to wait too, and the cap still catches a seat that hangs behind it.
s9_bg_shells() {
  wd_f pane | grep -v '^[[:space:]]*$' | tail -n 2 |
    grep -oE '·[[:space:]]*[1-9][0-9]*[[:space:]]+shells?[[:space:]]*(·|│|$)' | grep -oE '[0-9]+' | head -1
  return 0
}
bg="$(s9_bg_shells)"
if [[ -n "$bg" ]]; then (( WD_NOW - ${prog:-$first} >= ${WD_S9_BG_SHELL_MAX:-7200} )) || exit 0; fi
pa="$(wd_f pane_age)"
[[ "$pa" =~ ^[0-9]+$ ]] && (( pa + ${WD_S9_SLACK:-60} >= WD_NOW - first )) || exit 0
echo "HIT S9 input=$((WD_NOW - first))s prog=$([[ -n "$prog" ]] && echo "$((WD_NOW - prog))s" || echo unknown) pane=${pa}s rule=$rule${bg:+ shells=$bg}"
exit 0
