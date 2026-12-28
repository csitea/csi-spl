#!/usr/bin/env bash
# S1 (spec 093 6.1): a job waits past the heartbeat. Seats: a job in the
# hub's held set (peer/<id>/held) while the agent is not fresh. Lanes: the
# oldest inbox JOB that arrived after the last progress, older than
# WD_JOB_WAIT s (120), while the agent is not fresh. age=<s> is how long the
# job has waited: the watchdog rings at 120 s and takes over at 240 s. A
# seat (listed in peer/seats) is judged by its held set only.
# Not a job (spec 2: a message that needs an agent): a kind=note (FYI), and
# a message the agent's own id sent itself (the asks journal's re-raise: the
# asks it names are their own inbox files). prog=unknown: no heartbeat and no
# readable transcript progress, so "no progress" is unproven: ring only.
# A tool call that still runs (wd_s1_tool_held: under WD_S1_TOOL_CAP, the
# heartbeat's pid the live harness PID) holds the hit: it prints "S1 HELD tool=<t>
# since=<s>" instead, which is no HIT. Past the cap S1 hits as before.
# A lane's own unfinished plan is a job too (spec 110, vibe 2.26.0; c-001@sat
# 2026-10-09, n=2: m-617 and m-618 sat 85 / 78 min at the prompt after a
# Stop, inbox empty): the heartbeat says idle (the turn ended), no spinner
# moves, and the bottom WD_S1_PLAN_TAIL (4) lines of the pane carry vibe's
# todo summary with a step still open ("▶ 2/7 · ..." in progress, "☐ 0/7 ·
# ..." pending; vibe's todo_tracker.py). age= is the time since the last
# progress, so a wake that starts a turn ends it; one that starts none is
# taken over at 240 s. A finished list ("☑ 7/7 · All todos complete") is not.
# An idle wait is no job (SPL-3737; c-001 msgs 1c76e2c8, n=2, and 86512295,
# n=1): a standing seat (the gathered `standing`, the lane rotation's
# lifetime/standing marker) or a lane whose result is out with no job after it
# (the gathered `result_wait`) is not hit on its plan while its inbox holds no
# job; it prints "S1 IDLE <why>" instead, which is no HIT. A job in its inbox
# hits as before.
# A broadcast copy is passed over (SPL-8281; 2026-12-16 19:22Z, one kind=task
# sent to 69 lanes, 11 of one box restarted for it): s1_wave. The next oldest
# job is judged instead, so a task to this lane alone still hits.
# A spawn-remote request is passed over the same way (SPL-8883; deb
# 2026-12-13, c-001's inbox held a kind=task "spawn-request v1" 610 s+ and
# S1 said takeover every tick): s1_served. Its body's first line (after a
# relayed "from_agent:" line) is the magic that spawn-remote.sh --serve
# handles from the inbox, not the agent: spawn-request, spawn-cancel,
# issue-request or restore-request v1. A body that only names one is a job.
# Usage: s1.sh ID PID PANE (WD_CTX set; see lib.inc.sh)
# the scripts dir with no dirname fork (SPL-7550); "." for a bare name, as dirname
if [[ "$0" == */* ]]; then WD_SDIR="${0%/*}"; else WD_SDIR=.; fi
# shellcheck source=lib.inc.sh
. "${WD_SDIR:-/}/lib.inc.sh"
wait_max="${WD_JOB_WAIT:-120}"
wd_fresh && exit 0
# A hit that a running tool holds: the HELD line, and no HIT.
s1_held() {
  local h
  h="$(wd_s1_tool_held)" || return 0
  echo "S1 HELD tool=${h% *} since=${h##* }"
  exit 0
}
# The unfinished plan of an idle lane: a HIT and exit, or nothing.
s1_plan() {
  local line base="$p"
  [[ "$(wd_hb state)" == idle ]] || return 0
  wd_spin_moving && return 0
  line="$(wd_foot | tail -n "${WD_S1_PLAN_TAIL:-4}" | grep -m1 -E '^[[:space:]]*(▶|☐) [0-9]+/[0-9]+ · ' || true)"
  [[ -n "$line" ]] || return 0
  (( base > 0 )) || base="$(wd_epoch "$(wd_hb ts)")"
  [[ "$base" =~ ^[0-9]+$ ]] && (( WD_NOW - base > wait_max )) || return 0
  s1_idle_wait "$line"
  echo "HIT S1 age=$((WD_NOW - base))$unk plan $(sed -E 's/^[[:space:]]*//' <<<"$line" | wd_short 80) open at an idle prompt, last progress $( (( p > 0 )) && echo "$((WD_NOW - p))s ago" || echo unknown)"
  exit 0
}
# A grok turn that ended on an error (SPL-8850): the gathered grok_turn_err,
# the epoch of the first turn_ended outcome=error of the trailing run in its
# events.jsonl (spl_wd_grok_read). grok writes it when a model call fails
# after its own retries ("Retry failed: resource-exhausted, model at
# capacity") and then sits at its prompt with its job read: no inbox file
# waits, nothing was typed, so neither S1's job nor S9 fired (g-745 and g-748,
# two R7 seats, dead 30 min on one box, 2026-12-21). No progress after it for
# WD_TURN_ERR_WAIT s (WD_JOB_WAIT, 120) and no moving spinner: a HIT, its age
# counted from the error, so the watchdog rings at once and takes over at
# 2 x WD_JOB_WAIT (240 s) if the wake does not take. Progress after the error
# (a retry or a wake that took) is no hit. A HIT and exit, or nothing.
s1_turn_err() {
  local e="" w="${WD_TURN_ERR_WAIT:-$wait_max}"
  wd_has grok_turn_err || return 0
  read -r e < "$WD_CTX/grok_turn_err" || true
  [[ "$e" =~ ^[0-9]+$ && "$w" =~ ^[0-9]+$ ]] || return 0
  (( p > e || WD_NOW - e <= w )) && return 0
  wd_spin_moving && return 0
  s1_held
  echo "HIT S1 age=$((WD_NOW - e))$unk turn_error: its grok turn ended on an error $((WD_NOW - e))s ago (events.jsonl turn_ended outcome=error), last progress $( (( p > 0 )) && echo "$((WD_NOW - p))s ago" || echo unknown)"
  exit 0
}
# The inbox jobs that arrived after epoch $1 (0: all), one line each. A kind
# in SPOOL_NOTE_KINDS (exported by spool-env.inc.sh, spec 033 K.3) is a note;
# unset, only note is.
s1_jobs() {
  wd_has inbox || return 0
  awk -v p="${1:-0}" -v me="$WD_ID" -v box="${WD_BOX:-}" -v nk="${SPOOL_NOTE_KINDS:-note}" '
    BEGIN { n = split(nk, a, "|"); for (i = 1; i <= n; i++) note[a[i]] = 1 }
    $1 + 0 > p + 0 && !($3 in note) && $4 != me && !(box != "" && $4 == me "@" box)' "$WD_CTX/inbox"
}
# An idle wait with no job in the inbox: the IDLE line and exit, or nothing.
# $1 is the open plan line.
s1_idle_wait() {
  local t task to step
  step="$(sed -E 's/^[[:space:]]*//' <<<"$1" | wd_short 80)"
  [[ -n "$(s1_jobs)" ]] && return 0
  if [[ -e "$WD_CTX/standing" ]]; then
    echo "S1 IDLE standing seat, inbox empty: plan $step"
    exit 0
  fi
  wd_has result_wait || return 0
  read -r t task to < "$WD_CTX/result_wait" || true
  [[ "$t" =~ ^[0-9]+$ ]] || return 0
  echo "S1 IDLE result sent $((WD_NOW - t))s ago on $task to $to, no job since: plan $step"
  exit 0
}
# 0 when inbox job $1 (kind $2) is a copy of one broadcast: a kind=task whose
# same message (from, kind, task_id, body, files, accepts, ref_task_id) is in
# the inbox or archive of 5 or more agents of this box, this one included,
# all sent within 900 s of each other, this copy among them, by the stamp in
# the file name (<stamp>--<from>--<slug>-<frag8>.json): some window
# [t0, t0 + 900] that holds this copy holds copies of 5 agents. Anything
# unreadable is no copy, so the job hits.
s1_wave() {
  local re='^[0-9]{8}T[0-9]{6}Z(--.+-)[0-9a-f]{8}\.json$' me="${SPOOL_ROOT:-}/$WD_ID/inbox/$1" n
  local -a fs
  [[ "$2" == task && "$1" =~ $re && -r "$me" ]] || return 1
  shopt -s nullglob
  fs=("$SPOOL_ROOT"/*/inbox/*"${BASH_REMATCH[1]}"????????.json "$SPOOL_ROOT"/*/archive/*"${BASH_REMATCH[1]}"????????.json)
  shopt -u nullglob
  (( ${#fs[@]} >= 5 )) || return 1
  n="$(TZ=UTC jq -r --slurpfile me "$me" --arg f "$1" '
    def sent: .[0:16] | strptime("%Y%m%dT%H%M%SZ") | mktime; # TZ=UTC jq
    def msg: [.from, .kind, .task_id, .body, .files, .accepts, .ref_task_id];
    (input_filename | split("/")) as $p
    | select(msg == ($me[0] | msg))
    | "\($p[-1] | sent) \($p[-3]) \($f | sent)"' "${fs[@]}" 2>/dev/null | awk '
    { s[NR] = $1; a[NR] = $2; t = $3 }
    END {
      for (i = 1; i <= NR; i++) {
        if (s[i] < t - 900 || s[i] > t) continue
        split("", seen); c = 0
        for (j = 1; j <= NR; j++)
          if (s[j] >= s[i] && s[j] <= s[i] + 900 && !(a[j] in seen)) { seen[a[j]] = 1; c++ }
        if (c > m) m = c
      }
      print m + 0
    }')"
  (( n >= 5 ))
}
# 0 when inbox job $1 is a spawn-remote request (the magics of spawn-remote.sh
# --serve and spawn-remote-restore.inc.sh, by their first body line, after a
# relayed "from_agent: " line, exactly as the serve reads it). Unreadable: a job.
s1_served() {
  local f="${SPOOL_ROOT:-}/$WD_ID/inbox/$1"
  [[ -r "$f" ]] || return 1
  jq -e '(.body // "") | tostring | split("\n")
    | (if (.[0] // "") | startswith("from_agent: ") then .[1:] else . end) | (.[0] // "")
    | IN("spawn-request v1", "spawn-cancel v1", "issue-request v1", "restore-request v1")' "$f" >/dev/null 2>&1
}
p="$(wd_progress)"
p="${p:-0}"
unk=""
(( p > 0 )) || unk=" prog=unknown"
if wd_has held; then
  n="$(grep -c . "$WD_CTX/held")"
  s1_held
  echo "HIT S1 age=$((WD_NOW - p))$unk holds $n job(s), last progress $( (( p > 0 )) && echo "$((WD_NOW - p))s ago" || echo unknown)"
  exit 0
fi
s1_turn_err
# a seat's inbox holds stubs, reconciled by its poll loop (spec 4.5): never aged
wd_has seat && exit 0
t=""
while read -r t f; do
  # a job still young, or no broadcast copy and no spawn-remote request, is the one judged
  [[ "$t" =~ ^[0-9]+$ ]] && (( WD_NOW - t > wait_max )) || break
  read -r name kind _ <<<"$f" || true
  s1_wave "$name" "${kind:-}" || s1_served "$name" || break
  t=""
done < <(s1_jobs "$p" | sort -n)
if ! [[ "${t:-}" =~ ^[0-9]+$ ]] || (( WD_NOW - t <= wait_max )); then s1_plan; exit 0; fi
s1_held
echo "HIT S1 age=$((WD_NOW - t))$unk inbox $f unread $((WD_NOW - t))s, last progress $( (( p > 0 )) && echo "$((WD_NOW - p))s ago" || echo unknown)"
