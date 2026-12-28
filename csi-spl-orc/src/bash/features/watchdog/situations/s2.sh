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
# A kind=login read from the transcript or the heartbeat is the truth only
# while it is THIS process's and recent (SPL-9182; g-002 on a standby box: a 'Login
# expired' entry ~9215 s old kept S2 kind=login and the rotate's FAIL SPAWN
# every minute): an error older than the harness process (ctx proc_age), or
# more than WD_S2_LOGIN_STALE s (1800) old, or a heartbeat of another pid,
# is no verdict by itself: the pane now decides. A seat still on its login
# shows the banner there, and each new prompt writes a fresh error entry.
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
# login_stale EPOCH: 0 when an error of that time says nothing of this seat
# now (older than the harness process, or than WD_S2_LOGIN_STALE); 1 when it
# is fresh or its time is unknown (an unproven staleness keeps the verdict)
login_stale() {
  local t="$1" pa max="${WD_S2_LOGIN_STALE:-1800}"
  [[ "$t" =~ ^[0-9]+$ ]] || return 1
  [[ "$max" =~ ^[0-9]+$ ]] || max=1800
  (( WD_NOW - t > max )) && return 0
  pa="$(wd_f proc_age)"
  [[ "$pa" =~ ^[0-9]+$ ]] && (( t < WD_NOW - pa )) && return 0
  return 1
}
# the epoch of the transcript's last claude assistant entry (wd_last_turn's)
last_turn_ts() {
  TZ=UTC jq -Rrn '
    def ts: (.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null); # TZ=UTC jq
    [inputs | fromjson? // empty | select(type == "object" and .type == "assistant" and .grok == null and .agy == null)]
    | last // empty | ts // empty | floor' "$WD_CTX/transcript" 2>/dev/null
  return 0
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
    k="$(kind "$txt")"
    if [[ "$k" != login ]] || ! login_stale "$(last_turn_ts)"; then
      echo "HIT S2 kind=$k transcript: $(wd_short <<<"$txt")"
      exit 0
    fi
  fi
fi
api="$(wd_hb api_error)"
if [[ -n "$api" ]] && grep -qiE -- "$stall_re" <<<"$api"; then
  k="$(kind "$api")" hp="$(wd_hb pid)"
  if [[ "$k" != login ]] || { ! login_stale "$(wd_epoch "$(wd_hb ts)")" &&
       [[ -z "$hp" || -z "$WD_PID" || "$hp" == "$WD_PID" ]]; }; then
    echo "HIT S2 kind=$k heartbeat: $(wd_short <<<"$api")"
    exit 0
  fi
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
