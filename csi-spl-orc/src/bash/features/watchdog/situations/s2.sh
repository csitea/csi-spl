#!/usr/bin/env bash
# S2 (spec 093 6.1): a login, limit or access screen. The transcript's last
# assistant entry is an API error matching the stall banners, or the
# heartbeat carries api_error, or the pane footer shows a banner with no
# moving spinner (with or without a reset time) and the transcript's last
# turn is not a good one (a stale banner after /login, 6.2). kind=login|limit
# tells the watchdog whether to DM the owner (login, access) or wait (limit);
# kind=auth (spec 110 2.5) is a dead API key (WD_AUTH_RE), or agy with no
# login (spec 132 section 7): no restart, one blocker to the dispatcher, and
# lane-mix skips the kind until a re-key. agy's "Individual quota reached"
# names no "limit" in its match: a quota is kind=limit too (SPL-3022).
# A resumed session whose transcript's last API error is older than its
# newest SessionStart (wd_last_turn "resumed") is no hit at all (SPL-5617):
# the heartbeat's api_error (the resume prompt's UserPromptSubmit re-reads
# that old entry) and the pane's old banner are that same old error.
# Usage: s2.sh ID PID PANE (WD_CTX set; see lib.inc.sh)
# the scripts dir with no dirname fork (SPL-7550); "." for a bare name, as dirname
if [[ "$0" == */* ]]; then WD_SDIR="${0%/*}"; else WD_SDIR=.; fi
# shellcheck source=lib.inc.sh
. "${WD_SDIR:-/}/lib.inc.sh"
kind() {
  if grep -qiE -- "$WD_AUTH_RE" <<<"$1"; then echo auth
  elif grep -qiE 'limit|quota' <<<"$1"; then echo limit
  else echo login; fi
}
stall_re="$WD_STALL_RE"
if [[ "$WD_ID" == a-* || "$WD_ID" == AGY-* || "$(wd_f proc_comm)" == agy || "$(wd_hb harness)" == agy ]]; then
  stall_re="$WD_AGY_STALL_RE"
fi
last="$(wd_last_turn)"
[[ "$last" == resumed ]] && exit 0
if [[ "$last" == error$'\t'* ]]; then
  txt="${last#error$'\t'}"
  if grep -qiE -- "$stall_re" <<<"$txt"; then
    echo "HIT S2 kind=$(kind "$txt") transcript: $(wd_short <<<"$txt")"
    exit 0
  fi
fi
api="$(wd_hb api_error)"
if [[ -n "$api" ]] && grep -qiE -- "$stall_re" <<<"$api"; then
  echo "HIT S2 kind=$(kind "$api") heartbeat: $(wd_short <<<"$api")"
  exit 0
fi
wd_has pane || exit 0
foot="$(wd_foot)"
hit="$(grep -oiE -m1 -- "$stall_re" <<<"$foot" | sed -n 1p)"
[[ -n "$hit" ]] || exit 0
# the kind reads the whole banner line: "Invalid API key" alone is claude's login too
line="$(grep -iE -m1 -- "$stall_re" <<<"$foot")"
wd_spin_moving && exit 0
[[ "$last" == ok ]] && exit 0
reset="$(grep -oiE -- '(resets|automatically)([[:space:]]+at)?[[:space:]]+[^·]+' <<<"$foot" | sed -n 1p | wd_short 40)"
k="$(kind "$hit")"
[[ "$(kind "$line")" == auth ]] && k=auth
echo "HIT S2 kind=$k pane: $hit${reset:+, $reset}"
