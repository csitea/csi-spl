#!/bin/bash
#------------------------------------------------------------------------------
# @description ONE spool note per red job on master, per red streak (spec 131
# @description C2): nothing turned a red wf 10 job into a message, so L1 and L2
# @description of 2026-10-11 stayed red 4.2 h and 7.3 h until a lane happened
# @description to read the run list. Reads the newest finished run (success,
# @description failure, or a run with a timed-out job; do_report_ci_gate's
# @description readers). A job red there (failure or timeout; a job that
# @description gate-fail-fast.sh stopped is no verdict) that has no open streak
# @description sends ONE blocker to the dispatch lease holder: since which run
# @description and sha it is red, its last green, its signature and the
# @description commits between the two that touch the job's tree (the first
# @description red run is the END of a range: superseded runs hide the rest).
# @description A red job with an open streak sends nothing; a streak job that
# @description is green again sends one `green` line and closes the streak.
# @description Only the box of the lease holder sends, so a box-wide cron
# @description posts once. Never to an owner topic: task dispatch-ci-red.
# @description THE LANE NOTE (spec 133 action 7, L6): every box ALSO tells the
# @description lanes it hosts. A suspect commit of a red job (the commits of
# @description the job's tree in <last green>..<first red>, else the whole
# @description range) that one of this box's lanes made - a `commit` entry of
# @description its branch (<id>-<topic>) reflog, one of the commits a
# @description `rebase (finish) ... onto <base>` entry put on it, or one in
# @description its lifetime/push-master/pushes.log (live or retired, SPL-8351:
# @description a land-train or rebase land writes a new sha that the branch
# @description reflog lacks) - sends that lane ONE note: the job, the first
# @description FAIL line, the run link, its commits in the range, an excerpt of the failing job's log (the
# @description lines around the first FAIL line; its end when there is none)
# @description and the `git show --stat` plus the diff of those commits. Caps:
# @description cnf env.ops_alarms.ci_red_note (excerpt_lines, excerpt_bytes,
# @description diff_bytes). Once per red: keyed by job + first red sha in
# @description CI_RED_NOTE_LANE_STATE, dropped when the job is green.
# @description THE RE-OPEN NOTE (SPL-8331): a suspect lane of this box that has
# @description exited (retired here and not live again) cannot fix its red. The
# @description dispatch holder gets ONE blocker per red and box instead, with
# @description the same excerpt and diff and one "Re-open:" line per exited
# @description lane: its id, issue key and brief. The holder places a fix lane
# @description on the same issue with do_spl_spawn_enqueue; nothing is spawned
# @description here. An exited lane is also found from the pushes.log of its
# @description retired spool dir: its branch may be gone, or kept with a reflog
# @description that lacks the sha its commit landed under.
# @description THE HIGH-WATER MARK: it never reads a run older than one it
# @description already read. A re-run of the newest run leaves the finished
# @description list while it runs (and may end cancelled), so the head falls
# @description back to an older run, which re-opened a streak the newer run had
# @description closed (2026-10-28: run 40735010375 re-run, then notes from the
# @description older 40731891879). An equal id is read: a finished re-run has
# @description new verdicts.
# @description AN OPEN ROW OF AN OLDER STREAK (SPL-10271): while another box
# @description holds the lease this one closes no row, so a job may turn green
# @description and red again behind it. A red whose last green run is the row's
# @description run or a newer one is a new streak: the row goes, the note is sent.
# @description THE REVERT BRANCH (spec 206 F5, row R07, SPL-7815): on the
# @description holder's box, once per red streak, a job red for
# @description cnf env.ops_alarms.ci_red_revert.after_min (45) with no fix on
# @description master gets revert/<first red sha12> on origin: ONE commit on
# @description the first red sha whose tree is the last green's, so it undoes
# @description the whole range <last green>..<first red> - only when every
# @description commit of that range is one lane's (a lane branch of this box).
# @description Refused, and the holder told why ("fix forward or ask the
# @description owner"), when the range touches csi-spl-rdb/ (S8),
# @description csi-spl-cnf/ or a terraform step, or when review-go's owner-go
# @description rule (_spl_review_go_owner_go, sourced from orc, run with the
# @description Owner-go: lines removed) holds it: a file on the cnf list
# @description env.box.review_go.owner_go_paths, or a Needs-owner-go: line in
# @description the range's commit messages or the lane's brief: a valid
# @description Owner-go: line does not make it revertable. A fix or revert commit of the
# @description job's tree on master whose run has not finished holds it. The
# @description holder and the lane are told: "fix within land_min - after_min
# @description min or this revert lands". The push skips the deploy gate
# @description (--no-verify: the tree is the last green one, and the land runs
# @description the gate) but its message passes do_check_commit_msg_hygiene
# @description first. It never pushes master and builds no land priority.
# @description The first green run of the job deletes the branch from the
# @description remote (row R08's addition, SPL-8186): once no other red job's
# @description open streak names the same branch; a failed delete keeps the
# @description streak row, so the next green tick tries again.
# @param CI_RED_NOTE_RUNS (optional) - default 40: runs read back for the range
# @param CI_RED_NOTE_STATE (optional) - the open streaks, default
# @param CI_RED_NOTE_STATE $XDG_STATE_HOME/csi-spl/ci-red-note.tsv
# @param CI_RED_NOTE_TO (optional) - default the dispatch lease holder
# @param CI_RED_NOTE_BOX (optional) - this box's tag, default SPOOL_BOX_TAG or
# @param CI_RED_NOTE_BOX <SPOOL_ROOT>/box.env
# @param CI_RED_NOTE_SEND (optional) - the sender, default orc's spool-send.sh
# @param CI_RED_NOTE_TASK (optional) - default dispatch-ci-red
# @param CI_RED_NOTE_LANES (optional) - 0 = no lane notes, default 1
# @param CI_RED_NOTE_LANE_STATE (optional) - the reds already told, default
# @param CI_RED_NOTE_LANE_STATE $XDG_STATE_HOME/csi-spl/ci-red-lane.tsv
# @param CI_RED_NOTE_HWM (optional) - the run id last read, default
# @param CI_RED_NOTE_HWM $XDG_STATE_HOME/csi-spl/ci-red-note.hwm
# @param CI_GATE_WORKFLOW / CI_GATE_BRANCH / CI_GATE_REPO - as do_report_ci_gate
# @param CI_RED_REVERT (optional) - 0 = no revert branch (the notes stay), default 1
# @param CI_RED_REVERT_AFTER_MIN (optional) - default cnf env.ops_alarms.ci_red_revert.after_min
# @param CI_RED_REVERT_LAND_MIN (optional) - default cnf env.ops_alarms.ci_red_revert.land_min
# @param CI_RED_REVERT_CNF (optional) - the cnf file (ci_red_note too), default <repo>/csi-spl-cnf/csi-spl/all.env.yaml
# @param CI_RED_REVERT_STATE (optional) - the streaks already handled, default
# @param CI_RED_REVERT_STATE $XDG_STATE_HOME/csi-spl/ci-red-revert.tsv
# @param CI_RED_REVERT_REMOTE (optional) - where the branch goes, default origin
# @param CI_RED_NOTE_EXCERPT_LINES (optional) - default cnf env.ops_alarms.ci_red_note.excerpt_lines
# @param CI_RED_NOTE_EXCERPT_BYTES (optional) - default cnf env.ops_alarms.ci_red_note.excerpt_bytes
# @param CI_RED_NOTE_DIFF_BYTES (optional) - default cnf env.ops_alarms.ci_red_note.diff_bytes
# @example ./run -a do_report_ci_red_note
# @example CI_RED_NOTE_TO=c-002 ./run -a do_report_ci_red_note
# @example CI_RED_REVERT=0 ./run -a do_report_ci_red_note
#------------------------------------------------------------------------------
do_report_ci_red_note() { (
  local wf="${CI_GATE_WORKFLOW:-10_ci-quality.yml}" branch="${CI_GATE_BRANCH-master}"
  local n="${CI_RED_NOTE_RUNS:-40}" top state lstate hwm mark to box here=1 lanes="${CI_RED_NOTE_LANES:-1}"
  [[ -n "${CI_GATE_REPO:-}" ]] && export GH_REPO="$CI_GATE_REPO"
  command -v gh >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || { do_log "FATAL gh and jq are required"; return 1; }
  declare -F _rcg_run_jobs >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/report-ci-gate.func.sh"
  top=$(git rev-parse --show-toplevel 2>/dev/null) || { do_log "FATAL not in a git checkout"; return 1; }
  state="${CI_RED_NOTE_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/ci-red-note.tsv}"
  lstate="${CI_RED_NOTE_LANE_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/ci-red-lane.tsv}"
  hwm="${CI_RED_NOTE_HWM:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/ci-red-note.hwm}"
  mkdir -p "$(dirname "$state")" "$(dirname "$lstate")" "$(dirname "$hwm")" && touch "$state" "$lstate" || { do_log "FATAL cannot write $state or $lstate"; return 1; }
  to="${CI_RED_NOTE_TO:-$(_crn_holder "$top")}"
  [[ -n "$to" ]] || { do_log "FATAL no dispatch lease holder to send to"; return 1; }
  box="${CI_RED_NOTE_BOX:-$(_crn_box)}"
  if [[ "$to" == *@* && "${to#*@}" != "$box" ]]; then
    echo "OK ci-red-note: the holder $to is not on this box ($box); its box sends"; here=0
    [[ "$lanes" == 1 ]] || return 0
  fi

  local tmp; tmp=$(mktemp -d) || return 1
  trap 'rm -rf "$tmp"' EXIT
  TZ=UTC gh run list --workflow "$wf" ${branch:+--branch "$branch"} --limit "$n" \
    --json databaseId,conclusion,createdAt,headSha,startedAt,updatedAt \
    --jq '.[] | [.databaseId, (if (.conclusion // "") == "" then "running" else .conclusion end), .createdAt, .headSha[0:8],
                 (if .startedAt and .updatedAt then ((.updatedAt | fromdate) - (.startedAt | fromdate)) else 0 end)] | # TZ=UTC jq
                 @tsv' >"$tmp/runs.tsv" 2>"$tmp/err" || { do_log "FATAL gh run list failed: $(head -2 "$tmp/err")"; return 1; }
  _rcg_mark_timeout_runs "$tmp"
  awk -F'\t' '$2 == "success" || $2 == "failure" || $2 == "timeout"' "$tmp/runs.tsv" >"$tmp/done.tsv"
  [[ -s "$tmp/done.tsv" ]] || { echo "OK ci-red-note: no finished run of $wf in the last $n"; return 0; }

  local rid jid v jname sent=0 told=0
  rid=$(head -1 "$tmp/done.tsv" | cut -f1)
  mark=$(head -1 "$hwm" 2>/dev/null)
  if [[ "$mark" =~ ^[0-9]+$ ]] && (( mark > rid )); then
    echo "OK ci-red-note: newest finished run $rid is older than run $mark already read; nothing sent"; return 0
  fi
  while IFS=$'\t' read -r jid v jname; do
    [[ "$here" == 1 && "$v" == red ]] && _crn_drop_stale "$tmp" "$state" "$jname"
    if [[ "$here" == 1 && "$v" == red ]] && ! cut -f1 "$state" | grep -xF -- "$jname" >/dev/null; then
      _crn_open "$tmp" "$top" "$state" "$to" "$jname" && sent=$((sent + 1))
    elif [[ "$here" == 1 && "$v" == green ]] && cut -f1 "$state" | grep -xF -- "$jname" >/dev/null; then
      _crn_close "$state" "$to" "$jname" "$rid" && sent=$((sent + 1))
    fi
    [[ "$here" == 1 && "$v" == red ]] && _crn_revert "$tmp" "$top" "$to" "$jname"
    [[ "$here" == 1 && "$v" == green ]] && _crn_revert_forget "$jname" "$top"
    [[ "$lanes" == 1 ]] || continue
    if [[ "$v" == red ]]; then
      told=$((told + $(_crn_lane "$tmp" "$top" "$lstate" "$to" "$jname")))
    elif [[ "$v" == green ]]; then
      awk -F'\t' -v j="$jname" '$1 != j' "$lstate" >"$lstate.tmp" && mv "$lstate.tmp" "$lstate"
    fi
  done < <(_crn_verdicts "$tmp" "$rid")
  { printf '%s\n' "$rid" >"$hwm.tmp" && mv "$hwm.tmp" "$hwm"; } || { do_log "FATAL cannot write $hwm"; return 1; }
  [[ "$here" == 1 ]] && echo "OK ci-red-note: run $rid read, $sent note(s) sent to $to, $(wc -l <"$state") streak(s) open"
  [[ "$lanes" == 1 ]] && echo "OK ci-red-note: $told lane note(s) sent to this box's lanes"
  return 0
) }

# _crn_holder <top> - the dispatch lease holder (orc's LEASE_CMD=show prints
# "<id>[@<box>] <age>").
_crn_holder() {
  ( cd "$1/csi-spl-orc" && LEASE_CMD=show ./run -a do_spl_dispatch_lease 2>/dev/null ) | awk 'NF { id = $1 } END { print id }'
}

# _crn_box - this box's tag: SPOOL_BOX_TAG, else <SPOOL_ROOT>/box.env.
_crn_box() {
  [[ -n "${SPOOL_BOX_TAG:-}" ]] && { echo "$SPOOL_BOX_TAG"; return; }
  sed -n 's/^SPOOL_BOX_TAG=//p' "${SPOOL_ROOT:-/var/spool-hub}/box.env" 2>/dev/null | tail -1
}

# _crn_verdicts <tmp> <run id> - "<job id>\t<red|green|none>\t<name>" per job:
# red = failure or timeout, not stopped by gate-fail-fast.sh; green = success.
_crn_verdicts() {
  local f="$1/verd-$2.tsv" jid c name v
  if [[ ! -f "$f" ]]; then
    _rcg_run_jobs "$1" "$2" >"$1/v-$2.tsv"
    while IFS=$'\t' read -r jid c name; do
      case "$c" in
        success) v=green ;;
        timeout|runner-lost) v=red ;;
        failure)
          v=red
          gh api "repos/{owner}/{repo}/check-runs/$jid/annotations" --jq '.[].message' 2>/dev/null |
            grep -a 'gate fail-fast: stopped' >/dev/null && v=none ;;
        *) v=none ;;
      esac
      printf '%s\t%s\t%s\n' "$jid" "$v" "$name"
    done <"$1/v-$2.tsv" >"$f"
  fi
  cat "$f"
}

# _crn_dir <job name> - the tree whose commits can turn that job red.
_crn_dir() {
  case "$1" in
    hub:*) echo csi-spl-api ;; wui:*) echo csi-spl-wui ;; orc:*) echo csi-spl-orc ;;
    iac:*) echo csi-spl-iac ;; cnf:*) echo csi-spl-cnf ;; *) echo . ;;
  esac
}

# _crn_streak <tmp> <job> - walk the finished runs newest first: the oldest
# run of the unbroken red streak is the first red, the run before it where the
# job passed the last green. Prints "<fr rid>\t<fr sha>\t<fr time>\t<fr job
# id>\t<lg rid>\t<lg sha>", nothing when the job is not red.
_crn_streak() {
  local tmp="$1" job="$2"
  local rid created sha jid v fr_rid="" fr_sha="" fr_t="" fr_jid="" lg_sha="" lg_rid=""
  while IFS=$'\t' read -r rid _ created sha _; do
    IFS=$'\t' read -r jid v < <(_crn_verdicts "$tmp" "$rid" | awk -F'\t' -v j="$job" '$3 == j { print $1 "\t" $2; exit }')
    case "${v:-none}" in
      red) fr_rid=$rid fr_sha=$sha fr_t=$created fr_jid=$jid ;;
      green) lg_rid=$rid lg_sha=$sha; break ;;
    esac
  done <"$tmp/done.tsv"
  [[ -n "$fr_rid" ]] && printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$fr_rid" "$fr_sha" "$fr_t" "$fr_jid" "$lg_rid" "$lg_sha"
}

# _crn_drop_stale <tmp> <state> <job> - drop the red job's open row when it is
# of an older streak: the job's last green run is the row's run or newer. A row
# with no run id is kept: nothing says that it is old.
_crn_drop_stale() {
  local row lg
  row=$(awk -F'\t' -v j="$3" '$1 == j { r = $3 } END { print r }' "$2")
  [[ "$row" =~ ^[0-9]+$ ]] || return 0
  lg=$(_crn_streak "$1" "$3" | cut -f5)
  [[ "$lg" =~ ^[0-9]+$ ]] && (( lg >= row )) || return 0
  awk -F'\t' -v j="$3" '$1 != j' "$2" >"$2.tmp" && mv "$2.tmp" "$2"
}

# _crn_open <tmp> <top> <state> <to> <job> - the job's streak: send the note
# to the holder, record it.
_crn_open() {
  local tmp="$1" top="$2" state="$3" to="$4" job="$5"
  local fr_rid fr_sha fr_t fr_jid lg_rid lg_sha
  IFS=$'\t' read -r fr_rid fr_sha fr_t fr_jid lg_rid lg_sha < <(_crn_streak "$tmp" "$job")
  [[ -n "$fr_rid" ]] || return 1
  local body; body=$(_crn_body "$tmp" "$top" "$job" "$fr_rid" "$fr_sha" "$fr_t" "$fr_jid" "$lg_rid" "$lg_sha")
  _crn_send "$to" "$body" || return 1
  printf '%s\t%s\t%s\n' "$job" "$fr_sha" "$fr_rid" >>"$state"
}

# _crn_body ... - the note: since when, the last green, the signature and the
# suspect commits of the job's tree in <last green>..<first red>.
_crn_body() {
  local tmp="$1" top="$2" job="$3" fr_rid="$4" fr_sha="$5" fr_t="$6" fr_jid="$7" lg_rid="$8" lg_sha="$9"
  local dir sig range commits green scope dead
  dir=$(_crn_dir "$job")
  sig=$(_crn_sig "$tmp" "$fr_jid")
  if [[ -n "$lg_sha" ]]; then
    range="$lg_sha..$fr_sha" green="run $lg_rid (sha $lg_sha)" scope="in $lg_sha..$fr_sha"
  else
    range="$fr_sha" green="none in the window" scope="up to $fr_sha (no last green: the 15 newest)"
  fi
  commits=$(git -C "$top" log --format='- %h %s' -n 15 "$range" -- "$dir" .github 2>/dev/null)
  dead=$(_crn_dead_lanes "$tmp" "$top" "$job" "$fr_sha" "$lg_sha")
  printf '## CI red on master: %s\n\n' "$job"
  printf 'Red since run %s (sha %s, %s). Last green: %s.\n' "$fr_rid" "$fr_sha" "$fr_t" "$green"
  printf 'Signature: %s\n\n' "${sig:0:200}"
  printf 'Suspect commits touching %s or .github %s (the first red run ends the range; superseded runs hide where it starts):\n%s\n\n' \
    "$dir" "$scope" "${commits:-- (none found in this clone: git fetch, or the range is outside $dir)}"
  [[ -n "$dead" ]] && printf 'Suspect lane(s) %s retired: no live lane of this box was told.\n\n' "$dead"
  printf 'One note per red streak (spec 131 C2); a green line follows when the job passes.'
}

# _crn_sig <tmp> <job id> - the first FAIL line of the job (a timeout's own
# message, else the log, else the failure annotation), read once per run.
_crn_sig() {
  local f="$1/sig-$2.txt" sig
  if [[ ! -f "$f" ]]; then
    sig=$(cat "$1/timeout-$2.txt" 2>/dev/null)
    [[ -n "$sig" ]] || sig=$(_crn_log "$1" "$2" | _rcg_signature)
    [[ -n "$sig" ]] || sig=$(_rcg_annotation_sig "$2")
    printf '%s\n' "${sig:-(no FAIL line in the job log, no failure annotation)}" >"$f"
  fi
  cat "$f"
}

# _crn_log <tmp> <job id> - the job's log, fetched once per run.
_crn_log() {
  local f="$1/log-$2.txt"
  [[ -f "$f" ]] || gh api "repos/{owner}/{repo}/actions/jobs/$2/logs" >"$f" 2>/dev/null || : >"$f"
  cat "$f"
}

# _crn_excerpt <tmp> <job id> - the log around its first FAIL line, else the
# log's end: the window grows from that line, two lines down for one up, to
# excerpt_lines or excerpt_bytes. Timestamps and colours dropped, a line cut
# at 300 bytes.
_crn_excerpt() {
  local lines bytes sig at
  lines=$(_crn_revert_cnf excerpt_lines "${CI_RED_NOTE_EXCERPT_LINES:-}" ci_red_note) &&
    bytes=$(_crn_revert_cnf excerpt_bytes "${CI_RED_NOTE_EXCERPT_BYTES:-}" ci_red_note) ||
    { echo "(no excerpt: cnf env.ops_alarms.ci_red_note has no excerpt_lines / excerpt_bytes)"; return 0; }
  _crn_log "$1" "$2" | sed -E 's/^\xef\xbb\xbf//; s/^[0-9]{4}-[0-9-]+T[0-9:.]+Z ?//; s/\x1b\[[0-9;]*[A-Za-z]//g; s/\r$//' >"$1/clean-$2.txt"
  [[ -s "$1/clean-$2.txt" ]] || { echo "(no log for this job)"; return 0; }
  sig=$(_crn_log "$1" "$2" | _rcg_signature | sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g; s/\r$//')
  [[ -n "$sig" ]] && at=$(grep -anF -m1 -- "$sig" "$1/clean-$2.txt" | cut -d: -f1)
  LC_ALL=C awk -v at="${at:-0}" -v max="$lines" -v cap="$bytes" '
    { l[NR] = substr($0, 1, 300) }
    function take(i) {
      if (i < 1 || i > NR || n >= max || size + length(l[i]) + 1 > cap) return 0
      n++; size += length(l[i]) + 1; return 1
    }
    END {
      if (at < 1 || at > NR) at = NR
      a = at; b = at - 1; up = down = 1
      if (!take(at)) exit
      b = at
      while (up || down) {
        for (k = 0; k < 2 && down; k++) if (take(b + 1)) b++; else down = 0
        if (up) { if (take(a - 1)) a--; else up = 0 }
      }
      for (i = a; i <= b; i++) print l[i]
    }' "$1/clean-$2.txt" | iconv -c -f UTF-8 -t UTF-8
}

# _crn_diff <top> <sha>... - the `git show --stat` of the commits, then their
# diffs, cut together at diff_bytes with a line that says so.
_crn_diff() {
  local top="$1" cap h all; shift
  cap=$(_crn_revert_cnf diff_bytes "${CI_RED_NOTE_DIFF_BYTES:-}" ci_red_note) ||
    { echo "(no diff: cnf env.ops_alarms.ci_red_note has no diff_bytes)"; return 0; }
  all=$(for h in "$@"; do git -C "$top" show --no-color --no-ext-diff --stat=100 --format='%h %s' "$h"; done
        for h in "$@"; do git -C "$top" show --no-color --no-ext-diff --format='%n%h' -p "$h"; done)
  local LC_ALL=C
  if (( ${#all} <= cap )); then printf '%s\n' "$all"; return 0; fi
  printf '%s\n' "${all:0:cap}" | iconv -c -f UTF-8 -t UTF-8
  echo "[cut at $cap of ${#all} bytes: git show <sha>]"
}

# _crn_evidence <tmp> <top> <job id> <sha>... - the log excerpt and the diff,
# the tail of a lane note and of the re-open note. A tilde fence: a log or a
# diff may hold backticks.
_crn_evidence() {
  local tmp="$1" top="$2" jid="$3"; shift 3
  printf 'Failing log, around the first FAIL line:\n\n~~~~~~~~\n%s\n~~~~~~~~\n\n' "$(_crn_excerpt "$tmp" "$jid")"
  printf 'Suspect diff:\n\n~~~~~~~~diff\n%s\n~~~~~~~~' "$(_crn_diff "$top" "$@")"
}

# _crn_close <state> <to> <job> <run id> - the green line, the streak closed.
_crn_close() {
  _crn_send "$2" "CI green again on master: $3 (run $4). Streak closed (spec 131 C2)." || return 1
  awk -F'\t' -v j="$3" '$1 != j' "$1" >"$1.tmp" && mv "$1.tmp" "$1"
}

# _crn_send <to> <body> - one blocker to the holder on the CI-red task.
_crn_send() {
  local send="${CI_RED_NOTE_SEND:-$(git rev-parse --show-toplevel)/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  bash "$send" --from "${CI_RED_NOTE_FROM:-${1%@*}}" --to "$1" --kind blocker \
    --task "${CI_RED_NOTE_TASK:-dispatch-ci-red}" --body "$2" >/dev/null
}

# _crn_lane <tmp> <top> <lane state> <to> <job> - ONE note per red streak to
# each lane of THIS box that made a suspect commit (see the description).
# Prints how many lanes were told.
_crn_lane() {
  local tmp="$1" top="$2" lstate="$3" to="$4" job="$5"
  local fr_rid fr_sha fr_t fr_jid lg_rid lg_sha told=0 id
  IFS=$'\t' read -r fr_rid fr_sha fr_t fr_jid lg_rid lg_sha < <(_crn_streak "$tmp" "$job")
  [[ -n "$fr_rid" ]] || { echo 0; return 0; }
  if awk -F'\t' -v j="$job" -v s="$fr_sha" '$1 == j && $2 == s { f = 1 } END { exit !f }' "$lstate"; then
    echo 0; return 0
  fi
  _crn_hits "$tmp" "$top" "$job" "$fr_sha" "$lg_sha" >"$tmp/hits"
  local run sig mine body facts gone="" green="none in the window"
  local -a shas
  [[ -n "$lg_sha" ]] && green="run $lg_rid (sha $lg_sha)"
  run=$(gh api "repos/{owner}/{repo}/actions/jobs/$fr_jid" --jq '.html_url' 2>/dev/null)
  sig=$(_crn_sig "$tmp" "$fr_jid")
  facts=$(printf -- '- Job: %s\n- First FAIL line: %s\n- Run: %s\n- Last green: %s' \
    "$job" "${sig:0:200}" "${run:-run $fr_rid, job $fr_jid}" "$green")
  for id in $(cut -f1 "$tmp/hits" | sort -u); do
    if _crn_exited "$id"; then
      echo "skip retired $id: no lane note for $job (the holder gets a re-open line)" >&2
      gone="$gone $id"; continue
    fi
    mapfile -t shas < <(awk -F'\t' -v i="$id" '$1 == i { print $2 }' "$tmp/hits")
    mine=$(git -C "$top" log --no-walk --format='- %h %s' "${shas[@]}")
    body=$(printf '## CI red on master: %s\n\nA job on master is red since run %s (sha %s), and your lane made a commit in its suspect range.\n\n%s\n\nYour commits in the range:\n%s\n\nIf it is yours: fix it, rebase, push. If not: tell %s. One note per red (spec 133 action 7).\n\n%s' \
      "$job" "$fr_rid" "$fr_sha" "$facts" "$mine" "$to" "$(_crn_evidence "$tmp" "$top" "$fr_jid" "${shas[@]}")")
    _crn_send_lane "$id" "${to%@*}" "$body" && told=$((told + 1))
  done
  # shellcheck disable=SC2086 # $gone is a list of ids
  [[ -z "$gone" ]] || _crn_reopen "$tmp" "$top" "$to" "$job" "$fr_jid" "$fr_rid" "$fr_sha" "$facts" $gone
  printf '%s\t%s\t%s\n' "$job" "$fr_sha" "$fr_rid" >>"$lstate"
  echo "$told"
}

# _crn_reopen <tmp> <top> <to> <job> <job id> <run> <first red sha> <facts>
# <lane id>... - ONE blocker to the dispatch holder for the suspect lanes of
# this box that have exited: a Re-open line per lane (id, issue key, brief),
# its commits, the excerpt and the diff. A blocker to the holder is an ask, so
# it has the ask id do_spl_spawn_enqueue wants. No re-place action exists for
# an exited lane (do_spl_agent_restart refuses a retired id).
_crn_reopen() {
  local tmp="$1" top="$2" to="$3" job="$4" jid="$5" rid="$6" sha="$7" facts="$8" id list="" rc=0 body
  local -a shas all=()
  shift 8
  for id in "$@"; do
    mapfile -t shas < <(awk -F'\t' -v i="$id" '$1 == i { print $2 }' "$tmp/hits")
    all+=("${shas[@]}")
    list+="$(_crn_reopen_line "$top" "$id" "${shas[@]}")"$'\n'"$(git -C "$top" log --no-walk --format='  - %h %s' "${shas[@]}")"$'\n'
  done
  body=$(printf '## CI red on master, its lane has exited: re-open: %s\n\nRed since run %s (sha %s). The lane(s) below made a commit in its suspect range and have exited, so they got no note.\n\n%s\n\n%s\nIf the commit is the cause: place a fix lane on the SAME issue. Copy the brief to a new slug, put this red on top, keep its `Issue:` line, then `cd csi-spl-orc && ASK_ID=<this ask> SPAWN_CLASS=ci SPAWN_PLACE=<vendor>:<slug> ./run -a do_spl_spawn_enqueue`. One note per red (spec 131 C2).\n\n%s' \
    "$job" "$rid" "$sha" "$facts" "$list" "$(_crn_evidence "$tmp" "$top" "$jid" "${all[@]}")")
  _crn_send "$to" "$body" || rc=$?
  # spool-send.sh exits 5, 6 and 7 after it delivered the message
  case "$rc" in 0|5|6|7) ;; *) echo "WARN ci-red-note: the re-open note for $* ($job) was not sent to $to (rc $rc)" >&2 ;; esac
}

# _crn_reopen_line <top> <lane id> <sha>... - "- Re-open: lane <id>, issue
# <key>, brief <path>" from the lane's retired spool dir: the newest generation
# (.retired/<id>.<spawned-utc>) spawned before its last suspect commit, else
# the oldest one. No key recorded: the commit subjects' first one.
_crn_reopen_line() {
  local top="$1" id="$2" sr="${SPOOL_ROOT:-/var/spool-hub}/.retired" d pick="" key="" at lib box brief
  shift 2
  at=$(TZ=UTC git -C "$top" log --no-walk --date=format-local:%Y%m%dT%H%M%SZ --format=%cd "$@" | sort | tail -n 1)
  for d in "$sr/$id".*; do
    [[ -d "$d" ]] || continue
    [[ -z "$pick" || ! "${d##*.}" > "$at" ]] && pick="$d"
  done
  lib="${CI_RED_NOTE_ISSUE_LIB:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/csi-spl-orc/src/bash/features/spawn-agents/lib/lane-issue.inc.sh}"
  # shellcheck source=/dev/null
  [[ -n "$pick" && -r "$lib" ]] && key=$(source "$lib" >/dev/null 2>&1 && li_key_of_agent "$sr" "${pick##*/}")
  [[ -n "$key" ]] || key=$(git -C "$top" log --no-walk --format=%s "$@" | grep -oE 'SPL-[0-9]+' | sed -n 1p)
  box="${CI_RED_NOTE_BOX:-$(_crn_box)}"
  brief="none recorded"
  [[ -n "$pick" && -s "$pick/lifetime/brief.md" ]] && brief="$pick/lifetime/brief.md"
  printf -- '- Re-open: lane %s%s (exited), issue %s, brief %s' "$id" "${box:+@$box}" "${key:-none recorded}" "$brief"
}

# _crn_exited <id> - 0 when the lane has exited: retired on this box, however
# long ago, and not live here again. An id with no retirement row is not
# called exited.
_crn_exited() {
  SPOOL_ID_QUARANTINE_H=876000 _crn_retired "$1"
}

# _crn_hits <tmp> <top> <job> <first red sha> <last green sha> - "<lane
# id>\t<sha>" for each suspect commit of the job a lane branch of this box
# made: the commits of the job's tree in <last green>..<first red>, else the
# whole range.
_crn_hits() {
  local tmp="$1" top="$2" dir
  local -a range=("$4" -n 15)
  [[ -n "$5" ]] && range=("$5..$4")
  dir=$(_crn_dir "$3")
  git -C "$top" log --format=%H -n 30 "${range[@]}" -- "$dir" .github >"$tmp/suspects" 2>/dev/null
  [[ -s "$tmp/suspects" ]] || git -C "$top" log --format=%H -n 30 "${range[@]}" -- >"$tmp/suspects" 2>/dev/null
  [[ -f "$tmp/lane-shas" ]] || _crn_lane_shas "$top" >"$tmp/lane-shas"
  [[ -f "$tmp/push-shas" ]] || _crn_push_shas "$top" >"$tmp/push-shas"
  awk -F'\t' 'FILENAME == ARGV[1] { s[$1] = 1; next } ($1 in s) { print $2 "\t" $1 }' \
    "$tmp/suspects" "$tmp/lane-shas" "$tmp/push-shas" | sort -u
}

# _crn_pushes_log <top> <lane id> <pushes.log> - "<sha>\t<lane id>" for every
# commit in each recorded <base>..<sha> range.
_crn_pushes_log() {
  local range
  while read -r _ range || [[ -n "${range:-}" ]]; do
    [[ "$range" =~ ^[0-9a-f]{40}\.\.[0-9a-f]{40}$ ]] || continue
    git -C "$1" rev-list "$range" -- 2>/dev/null | sed "s/\$/\t$2/"
  done <"$3"
}

# _crn_push_shas <top> - "<sha>\t<agent id>" for every commit a lane (live or
# exited) put on master: the ranges of lifetime/push-master/pushes.log in its
# live spool dir or its retired spool dir (do_spl_push_master and
# do_spl_land_train write one per landed push). Read with its branch gone or
# kept: a land-train or rebase land writes a new sha that the branch reflog
# lacks. For the notes only, never the revert branch.
_crn_push_shas() {
  local sr="${SPOOL_ROOT:-/var/spool-hub}" f id
  for f in "$sr"/*/lifetime/push-master/pushes.log; do
    [[ -r "$f" ]] || continue
    id="${f%/lifetime/*}"; id="${id##*/}"
    [[ "$id" =~ ^[a-z]-[0-9]{3,}$ ]] || continue
    _crn_pushes_log "$1" "$id" "$f"
  done
  for f in "$sr"/.retired/*/lifetime/push-master/pushes.log; do
    [[ -r "$f" ]] || continue
    id="${f%/lifetime/*}"; id="${id##*/}"; id="${id%%.*}"
    [[ "$id" =~ ^[a-z]-[0-9]{3,}$ ]] || continue
    _crn_exited "$id" || continue
    _crn_pushes_log "$1" "$id" "$f"
  done
}

# _crn_retired <id> - 0 when the spool bounces a send to <id>: the check
# spool-send.sh makes, from the same code (orc's spool-fleet.inc.sh: not an
# agent of this machine, and retired HERE inside SPOOL_ID_QUARANTINE_H, in
# <SPOOL_ROOT>/registry.retired.tsv). That file is this box's, so the id is
# <id>@<this box>: a live lane of the same number on another box is never
# skipped. No lib (CI_RED_NOTE_FLEET_LIB) -> 1, the note is sent as before.
_crn_retired() {
  local lib="${CI_RED_NOTE_FLEET_LIB:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/csi-spl-orc/src/bash/features/spawn-agents/lib/spool-fleet.inc.sh}"
  [[ -r "$lib" ]] || return 1
  # shellcheck source=/dev/null
  ( export SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"; source "$lib" || exit 1
    ! spool_fleet_local "$1" && spool_fleet_retired "$1" )
}

# _crn_dead_lanes <tmp> <top> <job> <first red sha> <last green sha> - the
# suspect lanes of the job, comma-separated, when EVERY one of them has
# exited (no live lane is told); else nothing.
_crn_dead_lanes() {
  local id dead=""
  for id in $(_crn_hits "$@" | cut -f1 | sort -u); do
    _crn_exited "$id" || return 0
    dead="${dead:+$dead, }$id"
  done
  printf '%s' "$dead"
}

# _crn_lane_shas <top> - "<sha>\t<agent id>" for every commit a lane branch of
# this checkout (<id>-<topic>, the id as next-agent-id.sh mints it) made: each
# `commit` entry of the branch reflog, and each commit a `rebase (finish)`
# entry put on top of its `onto` base. A branch a lane only fast-forwarded or
# reset to master claims nothing.
_crn_lane_shas() {
  local b id sha gs
  git -C "$1" for-each-ref --format='%(refname:short)' refs/heads/ 2>/dev/null |
    grep -E '^[a-z]-[0-9]{3,}-.' | while read -r b; do
      id="${b%%-*}-$(cut -d- -f2 <<<"$b")"
      git -C "$1" log -g --format='%H %gs' "refs/heads/$b" -- 2>/dev/null | while read -r sha gs; do
        case "$gs" in
          commit*) printf '%s\t%s\n' "$sha" "$id" ;;
          *"(finish): "*" onto "*)
            git -C "$1" rev-list "${gs##* onto }..$sha" -- 2>/dev/null | sed "s/\$/\t$id/" ;;
        esac
      done
    done
}

# _crn_send_lane <lane id> <from> <body> - the lane note, on the CI-red task.
_crn_send_lane() {
  local send="${CI_RED_NOTE_SEND:-$(git rev-parse --show-toplevel)/csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  bash "$send" --from "${CI_RED_NOTE_FROM:-$2}" --to "$1" --kind note \
    --task "${CI_RED_NOTE_TASK:-dispatch-ci-red}" --body "$3" >/dev/null
}

# ---- the revert branch (spec 206 F5, row R07, SPL-7815) ---------------------

# _crn_revert_cnf <key> <env value> [<block>] - a value of cnf
# env.ops_alarms.<block> (ci_red_revert: after_min, land_min, the default;
# ci_red_note: the caps of the notes): the env value wins, else
# the cnf; nothing (rc 1) when neither holds a number. No default in code: the
# owner's choice is a cnf change (spec 206 open point 2).
_crn_revert_cnf() {
  local v="$2" cnf
  if [[ -z "$v" ]]; then
    cnf="${CI_RED_REVERT_CNF:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/csi-spl-cnf/csi-spl/all.env.yaml}"
    v="$(awk -v k="$1:" -v blk="^    ${3:-ci_red_revert}:" '
      /^[^ #]/ { e = ($0 ~ /^env:/); a = 0; r = 0; next }
      e && /^  [^ #]/ { a = ($0 ~ /^  ops_alarms:/); r = 0; next }
      a && /^    [^ #]/ { r = ($0 ~ blk); next }
      r && $1 == k { print $2; exit }
    ' "$cnf" 2>/dev/null)"
  fi
  [[ "$v" =~ ^[0-9]+$ ]] && echo "$v"
}

# _crn_revert_state - the file of the red streaks already handled.
_crn_revert_state() {
  echo "${CI_RED_REVERT_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/ci-red-revert.tsv}"
}

# _crn_revert_forget <job> <top> - the job is green: the revert branch its
# streak prepared is deleted from the remote unless another job's open streak
# names it too (one first red sha, one branch), then its streak row goes. A
# delete that failed keeps the row: the next green tick tries again.
_crn_revert_forget() {
  local f b keep=0
  f="$(_crn_revert_state)"
  [[ -f "$f" ]] || return 0
  while IFS= read -r b; do
    awk -F'\t' -v j="$1" -v r="prepared $b" '$1 != j && $3 == r { f = 1 } END { exit !f }' "$f" && continue
    _crn_revert_drop "$2" "$b" || keep=1
  done < <(awk -F'\t' -v j="$1" '$1 == j && $3 ~ /^prepared revert\/[0-9a-f]+$/ { print substr($3, 10) }' "$f")
  (( keep )) && return 0
  awk -F'\t' -v j="$1" '$1 != j' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
}

# _crn_revert_drop <top> <branch> - delete revert/<sha12> from the remote; rc 0
# when it is gone (or was never there), rc 1 when the delete failed.
_crn_revert_drop() {
  local remote="${CI_RED_REVERT_REMOTE:-origin}" rc=0
  git -C "$1" ls-remote --exit-code "$remote" "refs/heads/$2" >/dev/null 2>&1 || rc=$?
  (( rc == 2 )) && { echo "OK ci-red-revert: $2 is not on $remote: nothing to delete"; return 0; }
  (( rc == 0 )) || { echo "WARN ci-red-revert: $remote unreadable (git ls-remote rc $rc): $2 kept, the next green tick tries again"; return 1; }
  git -C "$1" push --no-verify -q "$remote" ":refs/heads/$2" >/dev/null 2>&1 || { echo "WARN ci-red-revert: $2 not deleted from $remote: the next green tick tries again"; return 1; }
  echo "OK ci-red-revert: the streak is green: $2 deleted from $remote"
}

# _crn_revert <tmp> <top> <to> <job> - once per red streak of <job>: at red
# age after_min with no fix on master, the revert branch or the refusal, the
# holder (and the lane) told. Nothing while younger, while a fix runs, or
# when the range is not in this clone (the next tick tries again).
_crn_revert() {
  local tmp="$1" top="$2" to="$3" job="$4" rstate after land age why rc br
  local fr_rid fr_sha fr_t fr_jid lg_rid lg_sha
  [[ "${CI_RED_REVERT:-1}" == 0 ]] && return 0
  rstate="$(_crn_revert_state)"
  mkdir -p "$(dirname "$rstate")" && touch "$rstate" || { echo "WARN ci-red-revert: cannot write $rstate"; return 0; }
  after="$(_crn_revert_cnf after_min "${CI_RED_REVERT_AFTER_MIN:-}")"
  land="$(_crn_revert_cnf land_min "${CI_RED_REVERT_LAND_MIN:-}")"
  [[ -n "$after" && -n "$land" ]] || { echo "WARN ci-red-revert: no after_min / land_min (cnf env.ops_alarms.ci_red_revert): no revert"; return 0; }
  IFS=$'\t' read -r fr_rid fr_sha fr_t fr_jid lg_rid lg_sha < <(_crn_streak "$tmp" "$job")
  [[ -n "$fr_rid" ]] || return 0
  awk -F'\t' -v j="$job" -v s="$fr_sha" '$1 == j && $2 == s { f = 1 } END { exit !f }' "$rstate" && return 0
  age=$(( ($(date -u +%s) - $(date -u -d "$fr_t" +%s)) / 60 ))
  (( age >= after )) || { echo "OK ci-red-revert: $job red $age min, under $after: no revert yet"; return 0; }
  if _crn_revert_fix_pending "$tmp" "$top" "$job"; then
    echo "OK ci-red-revert: $job: a fix on master has no finished run yet: no revert"; return 0
  fi
  why="$(_crn_revert_check "$tmp" "$top" "$job" "$fr_sha" "$lg_sha" "${to%@*}")"; rc=$?
  case "$rc" in
    0) br="$(_crn_revert_make "$tmp" "$top" "$fr_sha" "$lg_sha" "$why" "$job" "$fr_rid" "$age" "$after")"; rc=$?
       if [[ "$rc" == 3 ]]; then echo "OK ci-red-revert: $br is already on the remote: nothing sent"
       elif [[ "$rc" != 0 ]]; then echo "WARN ci-red-revert: $job: the revert branch was not pushed: $br"; return 0
       else _crn_revert_tell "$tmp" "$top" "$to" "$job" "$fr_rid" "$fr_sha" "$lg_sha" "$age" "$((land - after))" "$why" "$br"
       fi
       printf '%s\t%s\t%s\n' "$job" "$fr_sha" "prepared $br" >>"$rstate" ;;
    1) _crn_send "$to" "$(printf '## CI red %s min: no revert branch: %s\n\nRed since run %s (sha %s), no fix on master. No revert branch: %s. Fix forward, or ask the owner for an owner-go range (spec 206 F5).' \
         "$age" "$job" "$fr_rid" "$fr_sha" "$why")" || return 0
       echo "OK ci-red-revert: $job: refused: $why"
       printf '%s\t%s\t%s\n' "$job" "$fr_sha" "refused" >>"$rstate" ;;
    *) echo "WARN ci-red-revert: $job: $why: tried again next tick" ;;
  esac
  return 0
}

# _crn_revert_fix_pending <tmp> <top> <job> - 0 when master holds a fix or
# revert commit of the job's tree whose run has not finished: the commits
# between the newest finished run's sha and the newest run's sha.
_crn_revert_fix_pending() {
  local head fin dir
  head="$(head -1 "$1/runs.tsv" | cut -f4)" fin="$(head -1 "$1/done.tsv" | cut -f4)"
  [[ -n "$head" && -n "$fin" && "$head" != "$fin" ]] || return 1
  dir="$(_crn_dir "$3")"
  git -C "$2" log --format=%s "$fin..$head" -- "$dir" .github 2>/dev/null | grep -E '^(fix|revert)\b' >/dev/null
}

# _crn_revert_check <tmp> <top> <job> <first red> <last green> <holder> - rc 0
# and the lane id when the range is revertable; rc 1 and the why when it is
# refused; rc 2 and the why when this clone cannot tell yet.
_crn_revert_check() {
  local tmp="$1" top="$2" f l ids n
  [[ -n "$5" ]] || { echo "no last green in the window, so no range"; return 1; }
  f="$(git -C "$top" rev-parse -q --verify "$4^{commit}" 2>/dev/null)" && l="$(git -C "$top" rev-parse -q --verify "$5^{commit}" 2>/dev/null)" \
    || { echo "$5..$4 is not in this clone"; return 2; }
  git -C "$top" merge-base --is-ancestor "$l" "$f" || { echo "the last green $5 is not an ancestor of the first red $4"; return 1; }
  [[ "$(git -C "$top" rev-list --count --merges "$l..$f")" == 0 ]] || { echo "the range $5..$4 has a merge commit"; return 1; }
  git -C "$top" rev-list "$l..$f" >"$tmp/rv-range"
  [[ -s "$tmp/rv-range" ]] || { echo "the range $5..$4 is empty"; return 1; }
  [[ -f "$tmp/lane-shas" ]] || _crn_lane_shas "$top" >"$tmp/lane-shas"
  n="$(awk -F'\t' 'NR == FNR { s[$1] = 1; next } !($1 in s)' "$tmp/lane-shas" "$tmp/rv-range" | wc -l)"
  (( n == 0 )) || { echo "$n commit(s) of $5..$4 are of no lane of this box"; return 1; }
  ids="$(awk -F'\t' 'NR == FNR { s[$1] = 1; next } ($1 in s) { print $2 }' "$tmp/rv-range" "$tmp/lane-shas" | sort -u)"
  [[ "$(wc -l <<<"$ids")" == 1 ]] || { echo "the range $5..$4 names $(wc -l <<<"$ids") lanes ($(paste -sd, <<<"$ids"))"; return 1; }
  _crn_revert_scope "$tmp" "$top" "$l" "$f" "$ids" "$6" || return 1
  echo "$ids"
}

# _crn_revert_scope <tmp> <top> <last green> <first red> <lane> <holder> - 0
# when the range is no owner's: no csi-spl-rdb/ (S8), csi-spl-cnf/ or
# terraform path, and nothing review-go's owner-go rule holds (its files, a
# Needs-owner-go: line of a commit message or the lane's brief); else 1 and
# the why.
_crn_revert_scope() {
  local tmp="$1" top="$2" p b nb=0
  p="$(git -C "$top" diff --name-only "$3" "$4" | grep -E '^(csi-spl-rdb/|csi-spl-cnf/|csi-spl-iac/src/terraform/)|\.tf$|\.tfvars$')"
  p="${p%%$'\n'*}"
  [[ -z "$p" ]] || { echo "the range touches $p (a migration, the cnf or a terraform step): fix forward"; return 1; }
  git -C "$top" log --format=%B "$3..$4" >"$tmp/rv-msgs"
  p="$(_crn_revert_owner_go "$tmp/rv-msgs" "$6" "$top" "$3" "$4")" || { echo "owner-go range: ${p/the author brief says/a commit message says}"; return 1; }
  while IFS= read -r b; do
    nb=$((nb + 1))
    p="$(_crn_revert_owner_go "$b" "$6" "$top" "$3" "$4")" || { echo "owner-go range: the brief of $5 ($b): $p"; return 1; }
  done < <(_crn_revert_briefs "$5" "$top")
  (( nb )) || { echo "no brief of $5 to classify"; return 1; }
}

# _crn_revert_owner_go <file> <holder> <top> <last green> <first red> - 0 only
# when review-go's own rule (_spl_review_go_owner_go, sourced, never copied)
# finds nothing of the owner's in the range's files or the file's
# Needs-owner-go: line: it runs on a copy without the Owner-go: lines, so a
# hit is rc 1, the why on stdout, even when a valid Owner-go: message names it.
_crn_revert_owner_go() {
  local lib="$3/csi-spl-orc/src/bash/run/spl-review-go.func.sh" c="$1.no-owner-go"
  [[ -r "$lib" ]] || lib="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/csi-spl-orc/src/bash/run/spl-review-go.func.sh"
  [[ -r "$lib" ]] || { echo "review-go's owner-go rule is not readable ($lib)"; return 1; }
  grep -v '^Owner-go:' "$1" >"$c"
  # shellcheck source=/dev/null
  ( export SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"; source "$lib" >/dev/null 2>&1 || exit 1
    _spl_review_go_owner_go "$c" "$2" "$3" "$4" "$5" 2>/dev/null )
}

# _crn_revert_briefs <lane> <top> - the lane's briefs: <SPOOL_ROOT>/<lane>/
# lifetime/brief.md and <SPOOL_ROOT>/dispatch/briefs/<slug>.md of each of its
# branches (<lane>-<slug>).
_crn_revert_briefs() {
  local sr="${SPOOL_ROOT:-/var/spool-hub}" b
  [[ -s "$sr/$1/lifetime/brief.md" ]] && echo "$sr/$1/lifetime/brief.md"
  git -C "$2" for-each-ref --format='%(refname:short)' "refs/heads/$1-*" 2>/dev/null | while read -r b; do
    [[ -s "$sr/dispatch/briefs/${b#"$1"-}.md" ]] && echo "$sr/dispatch/briefs/${b#"$1"-}.md"
  done
}

# _crn_revert_make <tmp> <top> <first red> <last green> <lane> <job> <run>
# <age> <after> - push revert/<first red sha12>: one commit on the first red
# sha with the last green tree. Prints the branch; rc 3 = already there, rc 1
# = not pushed (the why printed).
_crn_revert_make() {
  local tmp="$1" top="$2" f l b c remote="${CI_RED_REVERT_REMOTE:-origin}" iac
  f="$(git -C "$top" rev-parse "$3^{commit}")" l="$(git -C "$top" rev-parse "$4^{commit}")"
  b="revert/${f:0:12}"
  git -C "$top" ls-remote --exit-code "$remote" "refs/heads/$b" >/dev/null 2>&1 && { echo "$b"; return 3; }
  _crn_revert_msg "$top" "$l" "$f" "$5" "$6" "$7" "$8" "$9" >"$tmp/rv-msg"
  c="$(git -C "$top" commit-tree "$l^{tree}" -p "$f" -F "$tmp/rv-msg" 2>&1)" || { echo "commit-tree failed: $c"; return 1; }
  iac="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
  ( cd "$iac" && HYGIENE_TREE="$top" HYGIENE_WORKFLOW="$iac/../.github/workflows/10_ci-quality.yml" HYGIENE_MSG_RANGES="$f..$c" ./run -a do_check_commit_msg_hygiene ) >"$tmp/rv-hyg" 2>&1 \
    || { echo "its message failed do_check_commit_msg_hygiene"; return 1; }
  git -C "$top" push --no-verify -q "$remote" "$c:refs/heads/$b" >"$tmp/rv-push" 2>&1 || { echo "git push: $(head -c 200 "$tmp/rv-push")"; return 1; }
  echo "$b"
}

# _crn_revert_msg <top> <last green> <first red> <lane> <job> <run> <age>
# <after> - the revert commit's message, with its release note.
_crn_revert_msg() {
  local dir keys area
  dir="$(_crn_dir "$5")" area="${dir#csi-spl-}"
  [[ "$area" == . ]] && area=all
  keys="$(git -C "$1" log --format=%s "$2..$3" | grep -oE 'SPL-[0-9]+' | sort -u | paste -sd, | sed 's/,/, /g')"
  printf 'revert(%s%s): undo lane %s, red %s since run %s\n\n' "$area" "${keys:+, $keys}" "$4" "$5" "$6"
  printf 'Reverts %s..%s: one commit on the first red sha whose tree is the\nlast green tree (spec 206 F5, row R07), prepared by do_report_ci_red_note\nafter %s min red with no fix on master. Commits undone:\n' "${2:0:12}" "${3:0:12}" "$7"
  git -C "$1" log --format='- %h %s' "$2..$3"
  printf '\nLay-What: Undoes the change that turned the master build red.\n'
  printf 'Lay-How: The files go back to the last version whose build passed.\n'
  printf 'Lay-Why: Master stays red for at most an hour.\n'
  printf 'Tech-What: revert/%s, tree = %s^{tree}, parent = %s.\n' "${3:0:12}" "${2:0:12}" "${3:0:12}"
  printf 'Tech-How: do_report_ci_red_note after %s min red: one lane, no migration, cnf, terraform or owner-go scope.\n' "$8"
  printf 'Tech-Why: Spec 206 F5: a one-lane red range is undone when its lane has not fixed it in time.\n'
}

# _crn_revert_tell <tmp> <top> <to> <job> <run> <first red> <last green>
# <age> <left> <lane> <branch> - the holder's blocker and the lane's note.
_crn_revert_tell() {
  local tmp="$1" top="$2" to="$3" job="$4" left="$9" lane="${10}" br="${11}" undone
  undone="$(git -C "$top" log --format='- %h %s' "$7..$6")"
  _crn_send "$to" "$(printf '## CI red %s min: revert branch ready: %s\n\nRed since run %s (sha %s), no fix on master. `%s` is on %s: one commit on the first red sha whose tree is the last green (%s) one. It undoes lane %s:\n%s\n\nLane %s told: fix within %s min or this revert lands (review-go `revert:` line, spec 206 F5). Undo: CI_RED_REVERT=0.' \
    "$8" "$job" "$5" "$6" "$br" "${CI_RED_REVERT_REMOTE:-origin}" "$7" "$lane" "$undone" "$lane" "$left")"
  if _crn_retired "$lane"; then echo "skip retired $lane: no revert note for $job (spool quarantine)" >&2; return 0; fi
  _crn_send_lane "$lane" "${to%@*}" "$(printf '## CI red %s min on master: a revert of your commits is ready\n\n%s is red since run %s (sha %s), and the range %s..%s is your lane'\''s commits only. `%s` is on %s. Fix within %s min or this revert lands (spec 206 F5).' \
    "$8" "$job" "$5" "$6" "$7" "$6" "$br" "${CI_RED_REVERT_REMOTE:-origin}" "$left")"
}
