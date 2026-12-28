#!/bin/bash
#------------------------------------------------------------------------------
# @description do_spl_issue_next_part - tell the dispatch holder which issues
# @description have a part on master and nobody on the next one (SPL-9829;
# @description reflection of 2026-12-27, SPL-9787: SPL-9602 had part 1 of 10 on
# @description master and then no lane and no ask until the owner asked 19 h
# @description later). An issue is named when ALL of these hold:
# @description   1. it is wip and not an epic, and no live lane, no live ask and
# @description      no waiting review branch commit of the last 72 h names it:
# @description      section 7 of the reflection (spl_reflection_stalled), the
# @description      one predicate, asked with 0 hours for commits on master
# @description   2. a commit message on origin/master names its key
# @description   3. it is not a seat's own issue ("Seat brief: ...", "Standing
# @description      seat ...")
# @description   4. every run of the last NEXT_PART_HOURS found it so. The state
# @description      file holds when it was first seen; a gap between two runs
# @description      longer than that starts the clock again
# @description One spool note carries all keys, an issue at most once in 24 h.
# @description It changes no issue and posts in no discussion. A source that
# @description cannot be read (the issues, the lane map, the ask book, git)
# @description stops it: one FATAL line, no note, the state file as it was.
# @description It acts only on the box of the dispatch lease holder. The state
# @description is that box's own: after the lease moves, the new box waits its
# @description NEXT_PART_HOURS and may name an issue again the same day.
# @description DRY_RUN=1 (default) prints what holds now; it sends nothing and
# @description writes no state.
# @param ENV (optional) - dev or prd; default the lease's LEASE_ENV, else prd
# @param TENANT_ID (optional) - default the lease's LEASE_TENANT
# @param DESK_AGENT (optional) - the desk agent that reads the issues; default the dispatch lease holder's id
# @param NEXT_PART_HOURS (optional) - 1..168, default 2
# @param NEXT_PART_STATE (optional) - the state file, default $XDG_STATE_HOME/csi-spl/issue-next-part.tsv
# @param NEXT_PART_NOW (optional, tests) - the moment judged, epoch seconds
# @param NEXT_PART_SEND (optional, tests) - the spool-send.sh to use
# @param REFLECTION_REPO (optional) - the git checkout read, default APP_PATH
# @param REFLECTION_FETCH (optional) - 0 reads the refs as they are, default 1
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_issue_next_part
# @example DRY_RUN=0 ./run -a do_spl_issue_next_part
#------------------------------------------------------------------------------

declare -F spl_reflection_stalled >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-reflection-gather.func.sh"
declare -F spl_owner_digest_box >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-owner-digest-post.func.sh"

do_spl_issue_next_part() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" dry=1 holder box w rc=0
  local hours="${NEXT_PART_HOURS:-2}" now="${NEXT_PART_NOW:-$(date +%s)}"
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  [[ "$hours" =~ ^[1-9][0-9]{0,2}$ ]] && ((hours <= 168)) ||
    { do_log "FATAL next-part: NEXT_PART_HOURS must be 1..168, got: '$hours'"; return 1; }
  read -r holder _ <"$root/dispatch/lease" 2>/dev/null || holder=""
  [[ "$holder" =~ ^[A-Za-z][A-Za-z0-9-]*(@[a-z0-9][a-z0-9-]*)?$ ]] ||
    { echo "OK next-part: no dispatch lease holder in $root/dispatch/lease: nothing"; return 0; }
  box="$(spl_owner_digest_box "$root")"
  [[ "$holder" != *@* || "${holder#*@}" == "$box" ]] ||
    { echo "OK next-part: the dispatch holder $holder is not on this box ($box): nothing"; return 0; }
  export ENV="${ENV:-$(spl_owner_digest_lease_conf "$root" LEASE_ENV prd)}"
  export TENANT_ID="${TENANT_ID:-$(spl_owner_digest_lease_conf "$root" LEASE_TENANT "")}"
  export DESK_AGENT="${DESK_AGENT:-${holder%@*}}"
  w="$(mktemp -d)" || return 1
  spl_next_part_run "$w" "$root" "$holder" "$dry" "$hours" "$now" || rc=1
  rm -rf "$w"
  return $rc
}

# spl_next_part_run <work dir> <root> <holder> <dry> <hours> <now>: read, judge,
# send the note, and only then keep the state (a failed send is tried again).
spl_next_part_run() {
  local w="$1" root="$2" holder="$3" dry="$4" h="$5" now="$6" n
  local state="${NEXT_PART_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/issue-next-part.tsv}"
  spl_next_part_fetch || { do_log "FATAL next-part: origin's master and review branches were not fetched: nothing reported"; return 1; }
  spl_reflection_stalled "$now" "$w/err" 0 >"$w/stalled"
  if [[ ! -s "$w/stalled" ]] || grep -q '^(not read' "$w/stalled"; then
    do_log "FATAL next-part: $(grep -m1 '^(not read' "$w/stalled" || echo '(no answer)'): nothing reported"; return 1
  fi
  spl_next_part_judge "$w" "$state" "$h" "$now" || { do_log "FATAL next-part: the judge failed: nothing reported"; return 1; }
  n="$(grep -c . "$w/due")"
  echo "next-part: $(grep -c . "$w/seen") issue(s) with a part on master and nobody on the next, $n to tell now (${h} h, once in 24 h)"
  if ((dry)); then
    cat "$w/seen"
    echo "OK next-part DRY_RUN=1: nothing sent, no state written"; return 0
  fi
  if ((n)); then
    spl_next_part_send "$root" "$holder" "$h" "$w/due" ||
      { do_log "WARN next-part: the note to $holder was not sent; the next run tries again"; return 1; }
  fi
  mkdir -p "$(dirname "$state")" && cp "$w/state" "$state.new" && mv "$state.new" "$state" ||
    { do_log "FATAL next-part: the state $state was not written"; return 1; }
  echo "OK next-part DRY_RUN=0: $n issue(s) told to $holder"
}

# spl_next_part_fetch: master and the review branches, the gone ones pruned.
spl_next_part_fetch() {
  [[ "${REFLECTION_FETCH:-1}" != 0 ]] || return 0
  timeout 120 git -c safe.directory='*' -C "${REFLECTION_REPO:-${APP_PATH:-.}}" fetch -q --prune origin \
    '+refs/heads/master:refs/remotes/origin/master' '+refs/heads/review/*:refs/remotes/origin/review/*' </dev/null >/dev/null 2>&1
}

# spl_next_part_judge <work dir> <state file> <hours> <now>: from the lines of
# spl_reflection_stalled and the state (key, first seen, last told; its mtime is
# the last run) writes due (the note's lines), seen (all, for the dry run) and
# state (the new one, told = now for each due key).
spl_next_part_judge() {
  python3 - "$@" <<'PY'
import os, re, sys
w, path, h, now = sys.argv[1], sys.argv[2], int(sys.argv[3]) * 3600, int(sys.argv[4])
old, fresh = {}, False
if os.path.exists(path):
    fresh = now - os.path.getmtime(path) <= h
    for row in open(path, encoding="utf-8"):
        key, first, told = row.rstrip("\n").split("\t")
        old[key] = (int(first), int(told))
due, seen, state = [], [], []
for line in open(f"{w}/stalled", encoding="utf-8"):
    m = re.match(r"- (\S+): (.*) \(last commit (\d{4}-\d\d-\d\d)\)$", line.rstrip("\n"))
    if not m or re.match(r"(Seat brief:|Standing seat\b)", m[2], re.I):
        continue
    first, told = old.get(m[1], (now, 0))
    first = first if fresh and first else now
    if now - first >= h and now - told >= 86400:
        due.append(line)
        told = now
    seen.append(f"{line.rstrip()} seen so for {(now - first) // 60} min\n")
    state.append(f"{m[1]}\t{first}\t{told}\n")
# a key told in the last 24 h keeps its mark while it is off the list; first
# seen 0 = its clock starts again when it comes back
keys = {s.split("\t")[0] for s in state}
state += [f"{k}\t0\t{t}\n" for k, (_, t) in old.items() if k not in keys and now - t < 86400]
for name, rows in (("due", due), ("seen", seen), ("state", state)):
    open(f"{w}/{name}", "w", encoding="utf-8").writelines(rows)
PY
}

# spl_next_part_send <root> <holder> <hours> <due file>: ONE note, from the
# lease's orchestrator seat as spl_reflection_tell sends its line.
spl_next_part_send() {
  local send="${NEXT_PART_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="$1" bash "$send" --from "$(spl_owner_digest_lease_conf "$1" LEASE_ORCH c-001)" --to "$2" --kind note --task issue-next-part \
    --body "NEXT PART NOT QUEUED (SPL-9829): $(grep -c . "$4") wip issue(s) have a commit on master and, for $3 h, no live lane, no live ask and no review branch waiting. For each: queue the next part, or set the issue's true status.
$(cat "$4")" >/dev/null 2>&1
}
