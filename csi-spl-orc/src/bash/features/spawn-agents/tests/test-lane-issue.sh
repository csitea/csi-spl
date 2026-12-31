#!/usr/bin/env bash
# test-lane-issue.sh — every lane carries an issue, keeps it and the docs
# current (owner HUM-10, t1 5ea2e615 msg 346238a8; how it is enforced:
# csi-spl-doc/doc/md/lane-issue-and-docs.md).
#   A. spawn-window.sh: a git lane with a brief and no key is refused (exit
#      12, its claim released) when no issue can be placed; a key is linked,
#      none is filed; a plain dir and a respawn have no issue step.
#   B. spawn-core.inc.sh: the seed's YOUR ISSUE block names the key.
#   C. kill-your-self-report.sh --gate, after the ACCEPTED: refused while the
#      key is wip (no landed commit citing it in its subject scope, no end
#      reason) and when the landed commits change behaviour with neither a
#      csi-spl-doc/ change nor a `Docs: none (<why>)` line.
#      An issue-end `done` record (SPL-2229, work landed in another repo)
#      passes only with the repo + sha do_spl_lane_issue checked; an
#      applied one (SPL-3471, an apply-only lane) only with both msg ids.
#   D. the same gate, no landed commit and no end reason: the hub's status
#      (SPL-1813, a stub read, no network): done passes; wip, a failed read,
#      a slow read and another key's done are refused.
#   E. li_brief_epic_spec (the enqueue's check): no issue without an epic
#      and a git spec (owner HUM-10, t1 7a98c2d1 msg 5863d0d6): a brief that
#      files an issue names a spec folder on origin/master and its epic.
#   R. a review lane on the author's open issue exits on its ACCEPTED, the
#      issue untouched (SPL-5096); each of the three marks missing: refused.
#      A seat on a round's issue (an id-less Author:, SPL-6099) or with an
#      `Issue-Role: shared` brief line on its placed key exits the same way.
#   S. a row lane on a shared multi-row issue (`Issue-Role: shared`, SPL-6257)
#      exits on its own landed commit citing the key (its pushes.log ranges,
#      on the trunk), the issue untouched; landed nothing, another key, no
#      docs, no origin or a review-branch commit only: refused.
#   W. a workspace lane (workspace-repo.inc.sh; owner HUM-10 msgs ca8a036d,
#      dbead7a1): the brief's `Workspace: <tenant>` line passes the brief
#      check with no csi-spl spec; the exit gate reads the workspace repo's
#      trunk and asks that workspace's hub; no map row on the box: refused.
# Control per refusal: the same case with the gate cut out of a copy of the
# scripts passes, so each check proves the gate, not the fixture.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_tmux
unset LEASE_MACHINE LANE_FLEET SPAWN_BOX SPAWN_REMOTE_CMD SPAWN_PLACE_MAP_CMD SPAWN_DRY_RUN SPAWN_BOX_PICK_CMD \
  SPAWN_ORC_RUN SPAWN_ISSUE SPAWN_ISSUE_CREATE SPAWN_ISSUE_CMD SPAWN_REUSE_ID SPAWN_LANE_TOPIC REPORT_TO
export SPAWN_BOX_PICK=0 SPOOL_BIN=/opt/x/spool MISTRAL_BIN=/opt/x/vibe SPOOL_MISTRAL_MAX_PRICE=1
export SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>' SPAWN_START_CHECK=0

# A repo with an origin (a git lane), and a plain dir.
R="$T_TMP/repo"
g() { git -C "$R" -c user.name='FirstName LastName' -c user.email=dev@example.com "$@"; }
git init -q --bare "$T_TMP/origin.git"
git init -q -b master "$R"
g commit -q --allow-empty -m init
g remote add origin "$T_TMP/origin.git"
g push -q origin master 2>/dev/null
mkdir -p "$T_TMP/plain"
printf '# Brief: fix the widget\n\nOwner words.\n\n## Task\nDo it.\n' >"$T_TMP/nokey.md"
printf '# Brief: fix the gadget\n\nIssue: SPL-77\n\n## Task\nDo it.\n' >"$T_TMP/key.md"

# A copy of the scripts with the placement step cut out (the control). It sits
# at the real depth beside run/ and scripts/ links, so spawn-window.sh's
# ../../../run/spl-box-cordon.func.sh (SPL-4318) and lib's ../../../run and
# ../../../scripts resolve in the copy as in the tree (SPL-8518).
CTL="$T_TMP/ctl/features/spawn-agents"; mkdir -p "$CTL"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL/"
for d in run scripts; do ln -s "$(cd "$T_FEAT/../../$d" && pwd)" "$T_TMP/ctl/$d"; done
sed -i 's/^sw_issue "\$@" || .*$/:/' "$CTL/scripts/spawn-window.sh"
sed -i 's/^  li_gate "\$SPOOL_ROOT" "\$ID" "\$WORKDIR" || return 3$/  :/' "$CTL/scripts/kill-your-self-report.sh"
check "control: the copy has no placement step" sh -c "! grep -q '^sw_issue ' '$CTL/scripts/spawn-window.sh'"
check "control: the copy has no issue gate" sh -c "! grep -q 'li_gate \"' '$CTL/scripts/kill-your-self-report.sh'"

sw() {  # SCRIPTS ENV... -- ARGS -> stdout+stderr in $T_TMP/o, rc in $RC
  local d="$1"; shift
  local -a envs=()
  while [ "$1" != -- ]; do envs+=("$1"); shift; done; shift
  env "${envs[@]}" bash "$d/spawn-window.sh" "$@" >"$T_TMP/o" 2>&1; RC=$?
}

# --- A. placement -----------------------------------------------------------
sw "$T_SCRIPTS" SPAWN_DRY_RUN=1 SPAWN_ISSUE_CREATE=0 -- claude c-050 "$R" "$T_TMP/nokey.md" widget
eq "A1 no key, filing off: refused, exit 12" 12 "$RC"
has "A1 ... the line says a lane without an issue does not start" "a lane without an issue key does not start" "$(cat "$T_TMP/o")"
has "A1 ... and names the command that files one" "./run -a do_spl_lane_issue" "$(cat "$T_TMP/o")"
sw "$CTL/scripts" SPAWN_DRY_RUN=1 SPAWN_ISSUE_CREATE=0 -- claude c-050 "$R" "$T_TMP/nokey.md" widget
eq "A1 control (no placement step): the same spawn starts -> the refusal is the gate's" 0 "$RC"
hasnt "A1 control ... every file the copy sources resolves" "No such file or directory" "$(cat "$T_TMP/o")"

sw "$T_SCRIPTS" SPAWN_DRY_RUN=1 -- claude c-051 "$R" "$T_TMP/nokey.md" widget
eq "A2 no key: the dry run plans" 0 "$RC"
has "A2 ... to file one from the brief" "PLAN issue      file one from $T_TMP/nokey.md (wip, assignee c-051)" "$(cat "$T_TMP/o")"

sw "$T_SCRIPTS" SPAWN_DRY_RUN=1 SPAWN_ISSUE_CREATE=0 -- claude c-052 "$R" "$T_TMP/key.md" gadget
eq "A3 the brief's Issue: line: starts with filing off" 0 "$RC"
has "A3 ... and links that key" "PLAN issue      link SPL-77 -> wip, assignee c-052" "$(cat "$T_TMP/o")"
sw "$T_SCRIPTS" SPAWN_DRY_RUN=1 SPAWN_ISSUE=SPL-80 -- claude c-053 "$R" "$T_TMP/nokey.md" widget
has "A3 SPAWN_ISSUE links that key" "PLAN issue      link SPL-80" "$(cat "$T_TMP/o")"

sw "$T_SCRIPTS" SPAWN_DRY_RUN=1 SPAWN_ISSUE_CREATE=0 -- claude c-054 "$T_TMP/plain" "$T_TMP/nokey.md" widget
eq "A4 a plain dir (no git lane): no issue step" 0 "$RC"
hasnt "A4 ... no PLAN issue" "PLAN issue" "$(cat "$T_TMP/o")"
mkdir -p "$SPOOL_ROOT/c-055"
sw "$T_SCRIPTS" SPAWN_DRY_RUN=1 SPAWN_ISSUE_CREATE=0 SPAWN_REUSE_ID=1 -- claude c-055 "$R" "$T_TMP/nokey.md" widget
eq "A5 a respawn (SPAWN_REUSE_ID=1) keeps what it has: no issue step" 0 "$RC"

# A live spawn whose placement fails: refused before any window, claim released.
printf '#!/bin/sh\necho "FATAL spool issue create for $AGENT_ID: hub refused"\nexit 1\n' >"$T_TMP/fail-cmd"
chmod +x "$T_TMP/fail-cmd"
sw "$T_SCRIPTS" SPAWN_ISSUE_CMD="$T_TMP/fail-cmd" -- claude c-056 "$R" "$T_TMP/nokey.md" widget
eq "A6 live, the hub refuses: exit 12" 12 "$RC"
has "A6 ... the hub's FATAL is in the line" "hub refused" "$(cat "$T_TMP/o")"
check "A6 ... the claimed id is released" test ! -e "$SPOOL_ROOT/c-056"
check "A6 ... and no window was made" sh -c "! tmux -S '$SPOOL_TMUX_SOCKET' list-windows -a -F '#{window_name}' | grep -qx c-056"

# --- B. the seed --------------------------------------------------------------
mkdir -p "$T_TMP/plan-b"
SPAWN_DRY_RUN=1 SPAWN_PLAN_DIR="$T_TMP/plan-b" bash "$T_SCRIPTS/spawn-claude.sh" c-060 "$R" "$T_TMP/key.md" gadget >/dev/null 2>&1
s="$(cat "$T_TMP/plan-b/prompt.txt" 2>/dev/null)"
has "B1 the seed names the issue" "YOUR ISSUE: SPL-77 (status wip)" "$s"
has "B1 ... the commit-subject form" "'feat(orc, SPL-77): ...'" "$s"
has "B1 ... the docs rule" "or its message carries the line 'Docs: none (<why>)'" "$s"
has "B1 ... and the end command" "AGENT_ID=c-060 LANE_ISSUE_OP=end" "$s"
has "B1 ... the idle rule (SPL-7070)" "BEFORE YOU GO IDLE THE ISSUE SAYS WHERE THE TASK STANDS" "$s"
has "B1 ... the applied form" "AGENT_ID=c-060 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=done LANE_APPLIED_EVIDENCE=" "$s"
has "B1 ... and the parked form" "AGENT_ID=c-060 LANE_ISSUE_OP=end LANE_ISSUE_STATUS=<blocked|onhold>" "$s"
mkdir -p "$SPOOL_ROOT/c-061/lifetime" "$T_TMP/plan-b2"; echo SPL-91 >"$SPOOL_ROOT/c-061/lifetime/issue"
SPAWN_DRY_RUN=1 SPAWN_PLAN_DIR="$T_TMP/plan-b2" bash "$T_SCRIPTS/spawn-claude.sh" c-061 "$R" "$T_TMP/nokey.md" widget >/dev/null 2>&1
has "B2 the placed key (lifetime/issue) wins" "YOUR ISSUE: SPL-91" "$(cat "$T_TMP/plan-b2/prompt.txt" 2>/dev/null)"
mkdir -p "$T_TMP/plan-b3"
SPAWN_DRY_RUN=1 SPAWN_PLAN_DIR="$T_TMP/plan-b3" bash "$T_SCRIPTS/spawn-claude.sh" c-062 "$T_TMP/plain" "$T_TMP/nokey.md" widget >/dev/null 2>&1
hasnt "B3 a plain dir: no issue block" "YOUR ISSUE" "$(cat "$T_TMP/plan-b3/prompt.txt" 2>/dev/null)"

# --- C. the exit gate ---------------------------------------------------------
N=0
accepted() {  # ID: an ACCEPTED from its spawner c-928
  N=$((N + 1))
  mkdir -p "$SPOOL_ROOT/$1/archive" "$SPOOL_ROOT/$1/lifetime"
  printf '# Brief\n\nSpawner: c-928\n' >"$SPOOL_ROOT/$1/lifetime/brief.md"
  jq -n --arg id "$(printf 'c%07d-0000-4000-8000-000000000000' "$N")" \
    '{v: 1, msg_id: $id, ts: "2026-10-12T10:00:00Z", from: "c-928", to: "x", kind: "result", task_id: "dispatch-t", body: "ACCEPTED", files: []}' \
    >"$SPOOL_ROOT/$1/archive/a-$N.json"
}
land() {  # MSG FILE...: commit the files on master, push, fetch
  local m="$1" f; shift
  for f in "$@"; do mkdir -p "$R/$(dirname "$f")"; echo "$N $m" >>"$R/$f"; done
  g add -A >/dev/null && g commit -q -m "$m" && g push -q origin master 2>/dev/null && g fetch -q origin
}
gate() {  # SCRIPTS ID -> rc in $RC, stderr in $T_TMP/e
  (cd "$R" && SPOOL_AGENT_ID="$2" bash "$1/kill-your-self-report.sh" --gate "$R" 2>"$T_TMP/e" >/dev/null); RC=$?
}

accepted c-070
gate "$T_SCRIPTS" c-070
eq "C0 no key (placed before the rule): not checked, exit 0" 0 "$RC"
hasnt "C0 ... and silent: the ACCEPTED line stays the one line" "issue gate" "$(cat "$T_TMP/e")"

accepted c-071; echo SPL-5 >"$SPOOL_ROOT/c-071/lifetime/issue"
land "chore: unrelated, mentions SPL-5 only in passing" csi-spl-orc/x.txt
gate "$T_SCRIPTS" c-071
eq "C1 key wip, no commit cites it in its subject scope: refused, exit 3" 3 "$RC"
has "C1 ... the line says still wip" "issue SPL-5 is still wip" "$(cat "$T_TMP/e")"
has "C1 ... and names the end command" "LANE_ISSUE_OP=end" "$(cat "$T_TMP/e")"
has "C1 ... and the done option for work landed in another repo (SPL-2229)" "LANE_ISSUE_STATUS=done LANE_LANDED_REPO=<cnf repo name> LANE_LANDED_SHA=<sha>" "$(cat "$T_TMP/e")"
has "C1 ... and the done option for apply-only work (SPL-3471)" "LANE_ISSUE_STATUS=done LANE_APPLIED_EVIDENCE='owner=<owner msg uuid> accepted=<ACCEPTED msg uuid>'" "$(cat "$T_TMP/e")"
gate "$CTL/scripts" c-071
eq "C1 control (no issue gate): the same lane exits" 0 "$RC"

printf 'diss\tsuperseded by c-099\t2026-10-12T10:00:00Z\n' >"$SPOOL_ROOT/c-071/lifetime/issue-end"
gate "$T_SCRIPTS" c-071
eq "C2 ended without landing, with a reason: exits" 0 "$RC"
has "C2 ... the reason is in the line" "ended without landing: diss superseded by c-099" "$(cat "$T_TMP/e")"

# SPL-2229: the record do_spl_lane_issue writes after it checked the sha on
# the other repo's origin trunk (c-263's case: dvn-web 9c74186, on its master).
accepted c-078; echo SPL-13 >"$SPOOL_ROOT/c-078/lifetime/issue"
printf 'done\tlanded in dvn-web 9c741867a396 on origin/master\t2026-10-16T10:00:00Z\tdvn-web\t9c741867a396dc4a76bbbc772545d12d06d62e34\n' >"$SPOOL_ROOT/c-078/lifetime/issue-end"
gate "$T_SCRIPTS" c-078
eq "C2b landed in another repo (issue-end done + repo + sha): exits" 0 "$RC"
has "C2b ... the line names the repo and the short sha" "issue gate: SPL-13 landed in another repo: dvn-web 9c741867a396 (checked on its origin trunk)" "$(cat "$T_TMP/e")"
printf 'done\tlanded somewhere\t2026-10-16T10:00:00Z\n' >"$SPOOL_ROOT/c-078/lifetime/issue-end"
gate "$T_SCRIPTS" c-078
eq "C2b a done record with no repo + sha (not the check's): refused" 3 "$RC"
has "C2b ... naming the command that checks it" "LANE_ISSUE_STATUS=done LANE_LANDED_REPO=" "$(cat "$T_TMP/e")"

# SPL-3471: the record of an apply-only end (c-754's case: terraform 053 on dev
# and prd, owner go + the dispatcher's ACCEPTED, no commit).
accepted c-079; echo SPL-14 >"$SPOOL_ROOT/c-079/lifetime/issue"
printf 'done\tapplied, no commit\t2026-10-25T10:00:00Z\tapplied\towner=705a9b08-0000-4000-8000-000000000001 accepted=31919e11-0000-4000-8000-000000000002\n' >"$SPOOL_ROOT/c-079/lifetime/issue-end"
gate "$T_SCRIPTS" c-079
eq "C2c applied (issue-end done + owner + ACCEPTED ids): exits" 0 "$RC"
has "C2c ... the line names both short ids" "issue gate: SPL-14 applied, no commit: owner go 705a9b08, ACCEPTED 31919e11 (checked)" "$(cat "$T_TMP/e")"
printf 'done\tapplied, no commit\t2026-10-25T10:00:00Z\tapplied\towner=705a9b08\n' >"$SPOOL_ROOT/c-079/lifetime/issue-end"
gate "$T_SCRIPTS" c-079
eq "C2c an applied record without both full ids (not the check's): refused" 3 "$RC"
has "C2c ... naming the command that checks it" "LANE_APPLIED_EVIDENCE=" "$(cat "$T_TMP/e")"

accepted c-072; echo SPL-6 >"$SPOOL_ROOT/c-072/lifetime/issue"
land "feat(orc, SPL-6): a behaviour change" csi-spl-orc/src/bash/run/thing.func.sh csi-spl-orc/src/bash/tests/thing.tst.sh
gate "$T_SCRIPTS" c-072
eq "C3 landed code, no doc change, no Docs: none: refused, exit 3" 3 "$RC"
has "C3 ... naming the code path" "changes behaviour (csi-spl-orc/src/bash/run/thing.func.sh)" "$(cat "$T_TMP/e")"
gate "$CTL/scripts" c-072
eq "C3 control (no issue gate): the same lane exits" 0 "$RC"
land "doc(SPL-6): the thing, documented" csi-spl-doc/doc/md/thing.md
gate "$T_SCRIPTS" c-072
eq "C4 ... its doc change landed: exits" 0 "$RC"
has "C4 ... the line names the doc commit" "docs: doc change in" "$(cat "$T_TMP/e")"

accepted c-073; echo SPL-7 >"$SPOOL_ROOT/c-073/lifetime/issue"
land "fix(api, SPL-7): an internal fix

Docs: none ()" csi-spl-api/x.go
gate "$T_SCRIPTS" c-073
eq "C5 'Docs: none ()' with no why: refused" 3 "$RC"
land "fix(api, SPL-7): rename a local

Docs: none (no behaviour a reader sees)" csi-spl-api/y.go
gate "$T_SCRIPTS" c-073
eq "C6 'Docs: none (<why>)': exits" 0 "$RC"

accepted c-074; echo SPL-8 >"$SPOOL_ROOT/c-074/lifetime/issue"
land "test(orc, SPL-8): a test only" csi-spl-orc/src/bash/tests/only.tst.sh csi-spl-wui/tests/e2e/a.test.mjs
gate "$T_SCRIPTS" c-074
eq "C7 a test(...) subject never closes (c-341's rule): still wip, refused" 3 "$RC"
has "C7 ... the line names the Closes: form" "'Closes: SPL-8' trailer" "$(cat "$T_TMP/e")"
land "test(orc, SPL-8): one more case

Closes: SPL-8" csi-spl-orc/src/bash/tests/only.tst.sh
gate "$T_SCRIPTS" c-074
eq "C7 ... with a 'Closes: SPL-8' trailer, tests only: no behaviour change, exits" 0 "$RC"
has "C7 ... and says so" "docs: no behaviour change" "$(cat "$T_TMP/e")"

accepted c-075; mkdir -p "$SPOOL_ROOT/c-075/lifetime"
printf '# Brief\n\nSpawner: c-928\nIssue: SPL-9\n' >"$SPOOL_ROOT/c-075/lifetime/brief.md"
gate "$T_SCRIPTS" c-075
eq "C8 the key from the recorded brief's Issue: line (no lifetime/issue): checked, refused" 3 "$RC"

accepted c-076; echo SPL-10 >"$SPOOL_ROOT/c-076/lifetime/issue"
land "fix(api): no key in the scope

Fixes: SPL-10" csi-spl-api/z.go
gate "$T_SCRIPTS" c-076
eq "C9 control: a 'Fixes: SPL-10' line does not close: refused" 3 "$RC"
land "fix(api): no key in the scope either

Closes: SPL-10
Docs: none (internal)" csi-spl-api/z.go
gate "$T_SCRIPTS" c-076
eq "C9 a 'Closes: SPL-10' trailer closes it: exits" 0 "$RC"

accepted c-083; echo SPL-5783 >"$SPOOL_ROOT/c-083/lifetime/issue"
land "test(orc): a Closes: block above the Lay-/Tech- block, no key in the scope

Closes: SPL-5783

Lay-What: a lay line
Tech-Why: a tech line" csi-spl-orc/src/bash/tests/only.tst.sh
gate "$T_SCRIPTS" c-083
eq "C10 a Closes: block above the Lay-/Tech- block, the last paragraph git reads (a979d45d8, SPL-5783): landed, exits" 0 "$RC"
has "C10 ... by its landed commit, not the hub's status" "issue gate: SPL-5783 landed in 1 commit(s)" "$(cat "$T_TMP/e")"

# --- D. the hub's status, when nothing landed (SPL-1813) ----------------------
# The stub hub: prints the do_spl_issue_status line for HUB_KEY (default the
# asked key) with HUB_STATUS; HUB_STATUS=down fails, =slow outlasts the timeout.
cat >"$T_TMP/hub-stub" <<'EOS'
#!/bin/sh
echo "$1" >>"$HUB_CALLS"
case "$HUB_STATUS" in
  down) echo "FATAL spool issue get: hub unreachable"; exit 1 ;;
  slow) sleep 5 ;;
esac
printf 'issue-status\t%s\t%s\n' "${HUB_KEY:-$1}" "$HUB_STATUS"
EOS
chmod +x "$T_TMP/hub-stub"
# A copy of the scripts with the hub step cut out: today's code before SPL-1813.
CTL_HUB="$T_TMP/ctl-hub/spawn-agents"; mkdir -p "$CTL_HUB"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL_HUB/"
python3 - "$CTL_HUB/lib/lane-issue.inc.sh" <<'EOP'
import re, sys
p = sys.argv[1]; s = open(p).read()
s2 = re.sub(r'    if \[ "\$\(li_hub_status "\$key"\)" = "done" \]; then\n.*?\n    fi\n', '', s, count=1, flags=re.S)
assert s2 != s
open(p, 'w').write(s2)
EOP
check "control: the copy has no hub step" sh -c "! grep -q 'li_hub_status \"' '$CTL_HUB/lib/lane-issue.inc.sh'"
hub() {  # SCRIPTS ID STATUS [VAR=value]... -> rc in $RC, stderr in $T_TMP/e
  local d="$1" id="$2" st="$3"; shift 3
  : >"$T_TMP/hub-calls"
  (cd "$R" && env HUB_CALLS="$T_TMP/hub-calls" HUB_STATUS="$st" LI_HUB_STATUS_CMD="$T_TMP/hub-stub" "$@" \
    SPOOL_AGENT_ID="$id" bash "$d/kill-your-self-report.sh" --gate "$R" 2>"$T_TMP/e" >/dev/null); RC=$?
}

accepted c-077; echo SPL-11 >"$SPOOL_ROOT/c-077/lifetime/issue"
hub "$T_SCRIPTS" c-077 "done"
eq "D1 no landed commit, done on the hub: exits" 0 "$RC"
has "D1 ... the line says so" "issue gate: SPL-11 done on the hub (no landed commit)" "$(cat "$T_TMP/e")"
eq "D1 ... the hub was asked for that key, once" "SPL-11" "$(cat "$T_TMP/hub-calls")"
hub "$CTL_HUB/scripts" c-077 "done"
eq "D1 control (no hub step, today's code): the same lane is refused" 3 "$RC"

hub "$T_SCRIPTS" c-077 wip
eq "D2 wip on the hub: refused, exit 3" 3 "$RC"
has "D2 ... with today's line" "issue SPL-11 is still wip" "$(cat "$T_TMP/e")"
hub "$T_SCRIPTS" c-077 diss
eq "D2 diss on the hub (not done): refused" 3 "$RC"

hub "$T_SCRIPTS" c-077 down
eq "D3 the hub unreachable: refused, exit 3" 3 "$RC"
has "D3 ... with today's line" "issue SPL-11 is still wip" "$(cat "$T_TMP/e")"
hub "$T_SCRIPTS" c-077 slow LI_HUB_TIMEOUT=1
eq "D3 the hub slower than LI_HUB_TIMEOUT: refused" 3 "$RC"
hub "$T_SCRIPTS" c-077 "done" HUB_KEY=SPL-12
eq "D4 another key's done in the answer: refused" 3 "$RC"
hub "$T_SCRIPTS" c-077 "done" LI_HUB_STATUS_CMD=
eq "D5 a sandbox (SPOOL_TEST=1) with no stub reads no hub: refused" 3 "$RC"
eq "D5 ... and the stub was never called" "" "$(cat "$T_TMP/hub-calls")"

# A landed commit or an end reason is decided before the hub is asked.
hub "$T_SCRIPTS" c-071 wip
eq "D6 an end reason: exits" 0 "$RC"
eq "D6 ... without a hub read" "" "$(cat "$T_TMP/hub-calls")"
hub "$T_SCRIPTS" c-072 wip
eq "D6 a landed commit: exits without a hub read" 0 "$RC"
eq "D6 ... and no hub read" "" "$(cat "$T_TMP/hub-calls")"
# --- E. the epic and spec of a brief that files an issue --------------------
SR="$T_TMP/specs"
sg() { git -C "$SR/repo" -c user.name='FirstName LastName' -c user.email=dev@example.com "$@"; }
git init -q --bare "$SR/origin.git" && git init -q -b master "$SR/repo"
for d in 135-work-process 040-pinned 041-two-pins; do mkdir -p "$SR/repo/csi-spl-doc/specs/$d"; echo "# $d" >"$SR/repo/csi-spl-doc/specs/$d/spec.md"; done
printf '# Spec 040\n\nEpic SPL-74\n' >"$SR/repo/csi-spl-doc/specs/040-pinned/spec.md"
printf '# Spec 041\n\nEpic SPL-75, was Epic SPL-74\n' >"$SR/repo/csi-spl-doc/specs/041-two-pins/spec.md"
sg add -A && sg commit -q -m specs && sg remote add origin "$SR/origin.git" && sg push -q origin master 2>/dev/null
mkdir -p "$SR/repo/csi-spl-doc/specs/099-local-only" && echo x >"$SR/repo/csi-spl-doc/specs/099-local-only/spec.md" && sg add -A && sg commit -q -m local
es() {  # LIB BRIEF-LINES... -> stdout+stderr in $T_TMP/o, rc in $RC
  local lib="$1"; shift
  printf '# Brief: e\n\n%s\n' "$@" >"$T_TMP/es.md"
  LI_SPEC_REPO="$SR/repo" LI_SPEC_FETCH_TIMEOUT=5 bash -c 'do_log() { echo "$*"; }; . "$1"; li_brief_epic_spec "$2"' _ "$lib" "$T_TMP/es.md" >"$T_TMP/o" 2>&1; RC=$?
}
LIB="$T_FEAT/lib/lane-issue.inc.sh"
# Today's code (origin/master before this rule) has no such check: the control.
OLD="$T_TMP/old-lane-issue.inc.sh"
sed '/^# No issue without an epic and a git spec/,$d' "$LIB" >"$OLD"; printf 'li_brief_epic_spec() { return 0; }\n' >>"$OLD"
RULE='no issue without an epic and a git spec (owner HUM-10, t1 7a98c2d1 msg 5863d0d6)'
es "$LIB" 'Epic: SPL-1'
eq "E1 no spec: refused" 1 "$RC"
has "E1 ... one FATAL line names the owner order and what to add" "FATAL refused, nothing filed: $RULE: no spec folder named. Add a 'Spec: csi-spl-doc/specs/<NNN-slug>' line" "$(cat "$T_TMP/o")"
es "$OLD" 'Epic: SPL-1'
eq "E1 control (no check, today's code): passes" 0 "$RC"
es "$LIB" 'Spec: csi-spl-doc/specs/135-work-process'
eq "E2 no epic (none on the brief, no pin): refused" 1 "$RC"
has "E2 ... says to add the Epic: line" "brief $T_TMP/es.md names no epic. Add an 'Epic: SPL-<n>' line (the level-1 epic of csi-spl-doc/specs/135-work-process)" "$(cat "$T_TMP/o")"
es "$OLD" 'Spec: csi-spl-doc/specs/135-work-process'
eq "E2 control (today's code): passes" 0 "$RC"
es "$LIB" 'Spec: csi-spl-doc/specs/098-nowhere' 'Epic: SPL-1'
eq "E3 a spec folder that does not exist: refused" 1 "$RC"
has "E3 ... named" "csi-spl-doc/specs/098-nowhere is not a folder on origin/master" "$(cat "$T_TMP/o")"
es "$LIB" 'Spec: csi-spl-doc/specs/099-local-only' 'Epic: SPL-1'
eq "E3 a spec committed but not on origin/master: refused" 1 "$RC"
es "$OLD" 'Spec: csi-spl-doc/specs/099-local-only' 'Epic: SPL-1'
eq "E3 control (today's code): passes" 0 "$RC"
es "$LIB" 'Spec: csi-spl-doc/specs/135-work-process' 'Epic: SPL-1'
eq "E4 a spec on origin/master and an epic: accepted" 0 "$RC"
eq "E4 ... prints spec and epic" "csi-spl-doc/specs/135-work-process	SPL-1" "$(cat "$T_TMP/o")"
es "$LIB" 'See csi-spl-doc/specs/040-pinned/spec.md section 2.'
eq "E5 a spec named in the text, its pin is the epic" "csi-spl-doc/specs/040-pinned	SPL-74" "$(cat "$T_TMP/o")"
es "$LIB" 'Issue: SPL-77'
eq "E6 an Issue: key (an existing issue, none filed): passes" 0 "$RC"
# E7: one match only. grep -m1 stops after a LINE but -o prints every match on
# it: a line naming the spec twice gave two lines and was refused (c-001 msg
# 97039c74, the reprice brief e20fb61e). Control: the -m1 -o code (27af8c2b1).
M1="$T_TMP/m1-lane-issue.inc.sh"
sed '/LI_SPEC_RE\|Epic:?\[\[:space:\]\]/ { s/ | sed -n 1p//; s/grep -oE/grep -m1 -oE/; }' "$LIB" >"$M1"
# li_spec_from_file no longer pipes grep (SPL-7428 reads it in bash), so the sed
# above cannot reach it: append the 27af8c2b1 -m1 -o body, which wins on source.
cat >>"$M1" <<'EOF'
li_spec_from_file() {
  local s
  [ -r "${1:-}" ] || return 1
  s="$(grep -m1 -iE '^[-*_ >]*Spec[*_ ]*:' "$1" | grep -m1 -oE "$LI_SPEC_RE")"
  [ -n "$s" ] || s="$(grep -m1 -oE "$LI_SPEC_RE" "$1")"
  [ -n "$s" ] && printf '%s\n' "$s"
}
EOF
TWICE='Spec: csi-spl-doc/specs/135-work-process (see csi-spl-doc/specs/135-work-process/plan.md)'
es "$LIB" "$TWICE" 'Epic: SPL-1'
eq "E7 a Spec: line naming the same folder twice: accepted" 0 "$RC"
eq "E7 ... one spec, one epic" "csi-spl-doc/specs/135-work-process	SPL-1" "$(cat "$T_TMP/o")"
es "$M1" "$TWICE" 'Epic: SPL-1'
eq "E7 control (-m1 -o): refused" 1 "$RC"
es "$LIB" 'Spec: csi-spl-doc/specs/135-work-process, csi-spl-doc/specs/040-pinned' 'Epic: SPL-1'
eq "E8 two folders on the Spec: line: the first" "csi-spl-doc/specs/135-work-process	SPL-1" "$(cat "$T_TMP/o")"
es "$M1" 'Spec: csi-spl-doc/specs/135-work-process, csi-spl-doc/specs/040-pinned' 'Epic: SPL-1'
eq "E8 control (-m1 -o): refused" 1 "$RC"
es "$LIB" 'See csi-spl-doc/specs/040-pinned and csi-spl-doc/specs/135-work-process.'
eq "E9 two folders in the text: the first, its pin" "csi-spl-doc/specs/040-pinned	SPL-74" "$(cat "$T_TMP/o")"
es "$M1" 'See csi-spl-doc/specs/040-pinned and csi-spl-doc/specs/135-work-process.'
eq "E9 control (-m1 -o): refused" 1 "$RC"
es "$LIB" 'Spec: csi-spl-doc/specs/041-two-pins'
eq "E10 a spec line naming two epics: the first pin" "csi-spl-doc/specs/041-two-pins	SPL-75" "$(cat "$T_TMP/o")"
es "$M1" 'Spec: csi-spl-doc/specs/041-two-pins'
eq "E10 control (-m1 -o): not the one first pin" 1 "$([ "$(cat "$T_TMP/o")" = "csi-spl-doc/specs/041-two-pins	SPL-75" ] && echo 0 || echo 1)"
eq "E6 an Issue: key (an existing issue, none filed): passes" 0 "$RC"
# --- F. a `Docs: none (<why>)` trailer whose reason wraps (SPL-2656) ---------
# 66d208922 wrapped its reason onto a second, unindented line; the one-line
# grep never saw the `)` and refused it. Control: that grep, appended to a copy.
DR="$T_TMP/docs"
git init -q -b master "$DR" && mkdir -p "$DR/csi-spl-api"
DN=0
dv() {  # LIB MSG -> li_docs_verdict of a new commit changing csi-spl-api/x.go, in $V
  DN=$((DN + 1)); echo "$DN" >>"$DR/csi-spl-api/x.go"
  git -C "$DR" add -A && git -C "$DR" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q -m "$2" || { V=commit-failed; return; }
  V="$(bash -c '. "$1"; li_docs_verdict "$2" HEAD' _ "$1" "$DR" 2>/dev/null | cut -d' ' -f1)"
}
OLDD="$T_TMP/old-docs-lane-issue.inc.sh"
cp "$LIB" "$OLDD"
cat >>"$OLDD" <<'EOD'
li_docs_verdict() {
  local w="$1" s p code=""; shift
  for s in "$@"; do
    li_git "$w" log -1 --format=%B "$s" | grep -qiE '^Docs:[[:space:]]*none[[:space:]]*\([^)]*[^[:space:])][^)]*\)' && { echo "ok trailer"; return 0; }
    while IFS= read -r p; do [ -z "$code" ] && li_is_code "$p" && code="$p"; done < <(li_git "$w" diff-tree --no-commit-id --name-only -r "$s")
  done
  [ -n "$code" ] && echo "missing $code" || echo "ok no behaviour change"
}
EOD
WRAP_IND="$(printf 'fix(api): x\n\nDocs: none (the reason\n wraps here)')"
WRAP_COL0="$(printf 'fix(api): x\n\nDocs: none (a Qto export: the needed\nchange is reported to the dispatch holder)\nCloses: SPL-1')"
dv "$LIB" "$(printf 'fix(api): x\n\nDocs: none (one line)')"; eq "F1 a one-line trailer: ok" ok "$V"
dv "$LIB" "$WRAP_IND"; eq "F2 the reason wraps onto an indented line: ok" ok "$V"
dv "$OLDD" "$WRAP_IND"; eq "F2 control (one-line grep): missing" missing "$V"
dv "$LIB" "$WRAP_COL0"; eq "F3 the reason wraps onto an unindented line, then Closes: (66d208922): ok" ok "$V"
dv "$OLDD" "$WRAP_COL0"; eq "F3 control (one-line grep): missing" missing "$V"
dv "$LIB" "$(printf 'fix(api): x\n\nDocs: none')"; eq "F4 'Docs: none' with no reason: missing" missing "$V"
dv "$LIB" "$(printf 'fix(api): x\n\nDocs: none ()')"; eq "F5 'Docs: none ()': missing" missing "$V"
dv "$LIB" "$(printf 'fix(api): x\n\nDocs: none (\n )')"; eq "F6 an empty reason over two lines: missing" missing "$V"
dv "$LIB" "$(printf 'fix(api): x\n\nThe gate reads a Docs: none (why) line, not this prose.')"; eq "F7 the words inside prose, not a trailer: missing" missing "$V"
dv "$LIB" "$(printf 'fix(api): x\n\nDocs: none (the reason\n\nstarts a new paragraph)')"; eq "F8 the ')' only after a blank line: missing" missing "$V"
dv "$LIB" "$(printf 'fix(api): x\n\nDocs: none (the reason\nCloses: SPL-1 ok)')"; eq "F9 the ')' only on the next trailer: missing" missing "$V"
# --- W. a workspace lane ----------------------------------------------------
es "$LIB" 'Workspace: acme'
eq "W1 a Workspace: line, no spec, no epic: accepted" 0 "$RC"
eq "W1 ... prints the workspace, no csi-spl epic" "workspace:acme	" "$(cat "$T_TMP/o")"
es "$LIB" 'Workspace: t1'
eq "W1 Workspace: t1 is the fleet's own: the spec rule still holds" 1 "$RC"
WSR="$T_TMP/ws"
wg() { git -C "$WSR" -c user.name='FirstName LastName' -c user.email=dev@example.com "$@"; }
git init -q --bare "$T_TMP/ws-origin.git" && git init -q -b master "$WSR"
wg commit -q --allow-empty -m init && wg remote add origin "$T_TMP/ws-origin.git" && wg push -q origin master 2>/dev/null
printf '# map\nacme\tdev\tacme-site\t%s\t-\thttps://site.example.com\tc-900\tbox-a\n' "$WSR" >"$SPOOL_ROOT/workspace-repos.tsv"
cat >"$T_TMP/ws-stub" <<'EOS'
#!/bin/sh
echo "$TENANT_ID $ENV $DESK_AGENT $1" >>"$HUB_CALLS"
printf 'issue-status\t%s\t%s\n' "$1" "$HUB_STATUS"
EOS
chmod +x "$T_TMP/ws-stub"
CTL_WS="$T_TMP/ctl-ws/spawn-agents"; mkdir -p "$CTL_WS"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL_WS/"
sed -i '/^  li_gate_ws "\$root" "\$id" || return 3$/d' "$CTL_WS/lib/lane-issue.inc.sh"
check "control: the copy has no workspace step" sh -c "! grep -q '^  li_gate_ws ' '$CTL_WS/lib/lane-issue.inc.sh'"
wsgate() {  # SCRIPTS ID STATUS -> rc in $RC, stderr in $T_TMP/e
  : >"$T_TMP/hub-calls"
  (cd "$R" && env HUB_CALLS="$T_TMP/hub-calls" HUB_STATUS="$3" LI_HUB_STATUS_CMD="$T_TMP/ws-stub" \
    SPOOL_AGENT_ID="$2" bash "$1/kill-your-self-report.sh" --gate "$R" 2>"$T_TMP/e" >/dev/null); RC=$?
}
accepted c-080; echo ACME-3 >"$SPOOL_ROOT/c-080/lifetime/issue"; printf 'acme\tdev\n' >"$SPOOL_ROOT/c-080/lifetime/issue-tenant"
wsgate "$T_SCRIPTS" c-080 wip
eq "W2 nothing landed in the workspace repo, wip in the workspace: refused" 3 "$RC"
eq "W2 ... the hub read went to the workspace, as its desk" "acme dev c-900 ACME-3" "$(cat "$T_TMP/hub-calls")"
echo x >"$WSR/page.html"; wg add page.html && wg commit -q -m "feat(wui, ACME-3): the page" && wg push -q origin master 2>/dev/null && wg fetch -q origin
wsgate "$T_SCRIPTS" c-080 wip
eq "W3 landed on the workspace repo's trunk: exits" 0 "$RC"
has "W3 ... the line names the landing" "issue gate: ACME-3 landed in 1 commit(s)" "$(cat "$T_TMP/e")"
wsgate "$CTL_WS/scripts" c-080 wip
eq "W3 control (no workspace step): the same lane is refused (it reads csi-spl)" 3 "$RC"
accepted c-081; echo ACME-4 >"$SPOOL_ROOT/c-081/lifetime/issue"; printf 'acme\tdev\n' >"$SPOOL_ROOT/c-081/lifetime/issue-tenant"
wsgate "$T_SCRIPTS" c-081 "done"
eq "W4 nothing landed, done in the workspace (the closer moved it): exits" 0 "$RC"
accepted c-082; echo ZED-1 >"$SPOOL_ROOT/c-082/lifetime/issue"; printf 'zed\tdev\n' >"$SPOOL_ROOT/c-082/lifetime/issue-tenant"
wsgate "$T_SCRIPTS" c-082 "done"
eq "W5 a workspace with no map row on this box: refused" 3 "$RC"
has "W5 ... naming the map" "lives in workspace zed, which has no valid row in $SPOOL_ROOT/workspace-repos.tsv" "$(cat "$T_TMP/e")"

# ---- X. the brief's discussion: its Discussion: line, never a relay hash ------
# SPL-5099: a reviewer brief's `Topic: <author task>` is a relay hash (a
# version-5 uuid); it won over the Discussion: line below it, so every rotation
# blanked the lane's discussion.
V4=7582fd3c-e334-4fd3-886e-25a6d6059edc; V4B=62d5b922-1f3a-4c11-9a77-0c4e8f2b6d10
V5=330acf9f-9d2c-5e9f-8a11-4b7d2e90c6f3
disc() {  # NAME BODY: the brief's discussion in DISC, the rc in RC
  printf '%b' "$2" >"$T_TMP/disc-$1.md"
  DISC="$(bash -c 'do_log() { :; }; . "$1"; li_discussion_from_brief "$2"' _ "$T_FEAT/lib/lane-issue.inc.sh" "$T_TMP/disc-$1.md" 2>/dev/null)"; RC=$?
}
disc x1 "# b\nTopic: $V5\nDiscussion: $V4\n"
eq "X1 Topic: <v5> above Discussion: <v4> -> the v4" "$V4" "$DISC"
disc x2 "# b\nTopic: $V5\nDiscussion: t1 #refactoring $V4 (HUM-10)\n"
eq "X2 ... words before the uuid on the Discussion: line" "$V4" "$DISC"
disc x3 "# b\nTopic: $V5\n"
eq "X3 only Topic: <v5> -> nothing" "" "$DISC"
eq "X3 ... rc 1" 1 "$RC"
disc x4 "# b\nTopic: $V4B\nDiscussion: $V4\n"
eq "X4 a Discussion: line beats a real Topic: above it" "$V4" "$DISC"
disc x5 "# b\nDiscussion: task dispatch-r49\nTopic: $V4\n"
eq "X5 a Discussion: line with no id falls through to Topic:" "$V4" "$DISC"
disc x6 "# b\nTopic: $V5\nSee /t/$V4 for it.\n"
eq "X6 a v5 Topic: is skipped, the /t/ link after it is read" "$V4" "$DISC"
disc x7 "# b\nTopic: $V5\nReport on dispatch-1be0e370.\n"
eq "X7 a v5 Topic: is skipped, dispatch-<topic8> is read" 1be0e370 "$DISC"
disc x8 "# b\nTopic: $V4B\nDiscussion: 7582fd3c (t1)\n"
eq "X8 the short id on a Discussion: line" 7582fd3c "$DISC"
disc x9 "# b\nDiscussion: $V5\n"
eq "X9 a v5 on the Discussion: line is kept (a customer topic can be one)" "$V5" "$DISC"
disc x9b "# b\nTopic: $V4\nSee /t/$V5 and Discussion: t1 $V5\n"
eq "X9b a v5 in prose is skipped, the real Topic: reads" "$V4" "$DISC"
disc x9c "# b\nDiscussion: task $V5\nTopic: $V4\n"
eq "X9c a v5 after task on the Discussion: line is skipped, Topic: reads" "$V4" "$DISC"
disc x9d "# b\nDiscussion: task $V5\nSee /t/$V4\n"
eq "X9d the same, the /t/ link reads" "$V4" "$DISC"
disc x9e "# b\nDiscussion: task $V5\nReport on dispatch-1be0e370.\n"
eq "X9e the same, dispatch-<topic8> reads" 1be0e370 "$DISC"
disc x9f "# b\nDiscussion: task $V5 $V4\n"
eq "X9f the same, a real uuid after it on the line reads" "$V4" "$DISC"
disc x9g "# b\nDiscussion: task \`$V5\`\n"
eq "X9g a bare, backticked task v5 is no discussion" "" "$DISC"
disc x9h "# b\nDiscussion: some-space #x $V5\n"
eq "X9h a v5 after any other word is kept" "$V5" "$DISC"
disc x10 "# b\nDiscussion: t1 (owner msg 1f5e074b)\n"
eq "X10 a message id on a Discussion: line is no discussion" "" "$DISC"
disc x11 "# b\nTopic: $V5\n- **Discussion:** \`$V4\`\n"
eq "X11 a bold, listed Discussion: line" "$V4" "$DISC"
disc x12 "# b\nTopic: $V4\n"
eq "X12 a real Topic: still reads" "$V4" "$DISC"
disc x13 "# b\nSpool uuid $V4, no topic named.\n"
eq "X13 a bare uuid still reads nothing" "" "$DISC"
disc x14 "# b\nTopic: $V5\nOne message on task \`$V5\`.\n"
out="$(. "$T_SCRIPTS/spawn-core.inc.sh" 2>/dev/null; printf 'topic=[%s] hash=[%s]' "$(_spawn_lane_topic "$T_TMP/disc-x14.md")" "$(_spawn_lane_relay_hash "$T_TMP/disc-x14.md")")"
eq "X14 the relay hash stays the put's last source only" "topic=[] hash=[$V5]" "$out"
# SPL-5096: a review lane placed on the author's open issue. The hub stub logs
# any read; the exit must not make one, nor write an end record.
rv() {  # ID KEY ORIGIN HEADING AUTHOR-LINE: a lane with that record
  accepted "$1"; echo "$2" >"$SPOOL_ROOT/$1/lifetime/issue"
  [ -z "$3" ] || echo "$3" >"$SPOOL_ROOT/$1/lifetime/origin-issue"
  printf '# %s\n\nSpawner: c-928\nIssue: %s\n%s\n' "$4" "$2" "$5" >"$SPOOL_ROOT/$1/lifetime/brief.md"
}
RV_LOG="$T_TMP/rv-hub.log"; : >"$RV_LOG"
RV_STUB="$T_TMP/rv-hub.sh"; printf '#!/bin/sh\necho "$@" >>"%s"\nprintf "issue-status\\t%%s\\twip\\n" "$1"\n' "$RV_LOG" >"$RV_STUB"; chmod +x "$RV_STUB"
export LI_HUB_STATUS_CMD="$RV_STUB"
RV_H='SPL-90 language review of the new texts'
rv c-090 SPL-90 SPL-90 "$RV_H" 'Author: c-172@sat (claude)'
gate "$T_SCRIPTS" c-090
eq "R1 a review lane on the author's open issue: exits" 0 "$RC"
has "R1 ... the line names the author and that it only reviews" "issue gate: SPL-90 is c-172's, this lane only reviews it" "$(cat "$T_TMP/e")"
eq "R1 ... the issue is untouched: no hub call" 0 "$(wc -l <"$RV_LOG")"
check "R1 ... and no end record" test ! -e "$SPOOL_ROOT/c-090/lifetime/issue-end"
CTL_RV="$T_TMP/ctl-rv/spawn-agents"; mkdir -p "$CTL_RV"; cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL_RV/"
sed -i 's/^  if v="\$(li_review_lane "\$root" "\$id" "\$key")"; then$/  if false; then/' "$CTL_RV/lib/lane-issue.inc.sh"
check "control: the copy has no review step" sh -c "! grep -q 'if v=\"\$(li_review_lane' '$CTL_RV/lib/lane-issue.inc.sh'"
gate "$CTL_RV/scripts" c-090
eq "R1 control (no review step): the same lane is refused" 3 "$RC"
has "R1 control ... as wip" "issue SPL-90 is still wip" "$(cat "$T_TMP/e")"
rv c-091 SPL-91 SPL-91 'SPL-91 fix the widget' ''
gate "$T_SCRIPTS" c-091
eq "R2 a normal lane on its own open issue: refused" 3 "$RC"
has "R2 ... by the issue gate" "issue SPL-91 is still wip" "$(cat "$T_TMP/e")"
rv c-092 SPL-92 '' "$RV_H" 'Author: c-172@sat'
gate "$T_SCRIPTS" c-092
eq "R3 heading + Author: but the lane filed the issue (no origin): refused" 3 "$RC"
has "R3 ... by the issue gate" "issue SPL-92 is still wip" "$(cat "$T_TMP/e")"
rv c-093 SPL-93 SPL-93 'SPL-93 apply the R7 FAIL findings' ''
gate "$T_SCRIPTS" c-093
eq "R4 placed key + R7 heading, no Author: (a fix lane): refused" 3 "$RC"
has "R4 ... by the issue gate" "issue SPL-93 is still wip" "$(cat "$T_TMP/e")"
rv c-094 SPL-94 SPL-94 'SPL-94 widget work' 'Author: c-172@sat'
gate "$T_SCRIPTS" c-094
eq "R5 placed key + Author:, heading is no review: refused" 3 "$RC"
has "R5 ... by the issue gate" "issue SPL-94 is still wip" "$(cat "$T_TMP/e")"
rv c-095 SPL-95 SPL-95 "$RV_H" 'Author: c-095@sat'
gate "$T_SCRIPTS" c-095
eq "R6 the Author: is the lane itself: refused" 3 "$RC"
has "R6 ... by the issue gate" "issue SPL-95 is still wip" "$(cat "$T_TMP/e")"
rv c-096 SPL-96 SPL-7 "$RV_H" 'Author: c-172@sat'
gate "$T_SCRIPTS" c-096
eq "R7 the origin is another key: refused" 3 "$RC"
has "R7 ... by the issue gate" "issue SPL-96 is still wip" "$(cat "$T_TMP/e")"
# SPL-5470: c-989 reviewed o-208's SPL-5304 and was refused as its owner
rv c-097 SPL-97 SPL-97 "$RV_H" 'Author: o-208@sat (codex)'
gate "$T_SCRIPTS" c-097
eq "R8 a review lane of a codex author (Author: o-208@sat): exits" 0 "$RC"
has "R8 ... the line names the codex author" "issue gate: SPL-97 is o-208's, this lane only reviews it" "$(cat "$T_TMP/e")"
# SPL-5633: c-076, a perf round's PANEL seat (doc review), was refused as the
# owner of the round's issue: "panel seat" and "doc review" were no review word
RV_P='perf round 9 (p9) plan v0.2 - the PANEL seat, claude (doc review, one task)'
: >"$RV_LOG"
rv c-098 SPL-98 SPL-98 "$RV_P" 'Author: c-723@sat'
gate "$T_SCRIPTS" c-098
eq "R9 a panel-seat lane (doc review) on the author's issue: exits" 0 "$RC"
has "R9 ... the line names the author and that it only reviews" "issue gate: SPL-98 is c-723's, this lane only reviews it" "$(cat "$T_TMP/e")"
rv c-099 SPL-99 SPL-99 'perf round 9 plan v0.2 - the PANEL seat, grok' 'Author: c-723@sat'
gate "$T_SCRIPTS" c-099
eq "R10 'panel seat' alone, with Author: and the placed key: exits" 0 "$RC"
rv c-100 SPL-100 SPL-100 'SPL-100 doc review of the plan' 'Author: c-723@sat'
gate "$T_SCRIPTS" c-100
eq "R11 'doc review' alone, with Author: and the placed key: exits" 0 "$RC"
eq "R9..R11 ... the author's issue is untouched: no hub call" 0 "$(wc -l <"$RV_LOG")"
rv c-101 SPL-101 SPL-101 "$RV_P" ''
gate "$T_SCRIPTS" c-101
eq "R12 a panel-seat heading with no Author: line: refused" 3 "$RC"
has "R12 ... by the issue gate" "issue SPL-101 is still wip" "$(cat "$T_TMP/e")"
# SPL-6099: m-486 / m-484, a round's mistral PANEL seats, ended the rounds'
# SPL-6080 / SPL-6081 diss at their exit while the rows were live: their
# Author: line names the planner by placement, no lane id.
: >"$RV_LOG"
RV_A='Author: the planner seat (claude, placement `c002-bug-round-29-planner`; its id comes with its first message)'
rv c-102 SPL-102 SPL-102 'Lane brief: bug round 29 (b29) plan - the PANEL seat, mistral (cross-vendor doc review, one task)' "$RV_A"
gate "$T_SCRIPTS" c-102
eq "R13 a panel seat whose Author: names the planner by placement: exits" 0 "$RC"
has "R13 ... the line names the owner" "issue gate: SPL-102 is the planner seat's, this lane only reviews it" "$(cat "$T_TMP/e")"
eq "R13 ... the round's issue is untouched: no hub call" 0 "$(wc -l <"$RV_LOG")"
check "R13 ... and no end record" test ! -e "$SPOOL_ROOT/c-102/lifetime/issue-end"
gate "$CTL_RV/scripts" c-102
eq "R13 control (no review step): the same seat is refused, told to end the round's issue" 3 "$RC"
has "R13 control ... as wip, with the end command" "issue SPL-102 is still wip" "$(cat "$T_TMP/e")"
: >"$RV_LOG"
rv c-103 SPL-103 SPL-103 'SPL-103 planner peer of round 9' $'Issue-Role: shared\nAuthor: c-275@box-b'
gate "$T_SCRIPTS" c-103
eq "R14 Issue-Role: shared on the placed key, no review heading: exits" 0 "$RC"
has "R14 ... the line names the owner from Author:" "issue gate: SPL-103 is c-275's, this lane only reviews it" "$(cat "$T_TMP/e")"
rv c-104 SPL-104 SPL-104 'SPL-104 planner peer of round 9' 'Issue-Role: shared'
gate "$T_SCRIPTS" c-104
eq "R15 Issue-Role: shared, no Author: line: exits" 0 "$RC"
has "R15 ... naming the owning lane" "issue gate: SPL-104 is the owning lane's" "$(cat "$T_TMP/e")"
rv c-105 SPL-105 '' 'SPL-105 planner peer of round 9' 'Issue-Role: shared'
gate "$T_SCRIPTS" c-105
eq "R16 Issue-Role: shared on a key the lane filed (no origin): refused" 3 "$RC"
rv c-106 SPL-106 SPL-106 'SPL-106 planner peer of round 9' $'Issue-Role: shared\nAuthor: c-106@sat'
gate "$T_SCRIPTS" c-106
eq "R17 Issue-Role: shared but the Author: is the lane itself: refused" 3 "$RC"
rv c-107 SPL-107 SPL-107 'SPL-107 widget work' "$RV_A"
gate "$T_SCRIPTS" c-107
eq "R18 an id-less Author: line, heading is no review: refused" 3 "$RC"
has "R18 ... by the issue gate" "issue SPL-107 is still wip" "$(cat "$T_TMP/e")"
eq "R14..R15 ... the owners' issues are untouched: no hub call" 0 "$(grep -c 'SPL-10[34]' "$RV_LOG")"

# --- S. a row lane on a shared multi-row issue (SPL-6257) ---------------------
# A row lane cites the round's key outside its commit scope with no Closes:,
# so the key stays wip for the next rows. Its own commits are the ranges its
# do_spl_push_master appended to lifetime/push-master/pushes.log.
CTL_SHR="$T_TMP/ctl-shr/spawn-agents"; mkdir -p "$CTL_SHR"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL_SHR/"
sed -i '/li_shared_row "\$root"/d' "$CTL_SHR/lib/lane-issue.inc.sh"
check "control: the copy has no shared-row step" sh -c "! grep -q 'li_shared_row \"\$root\"' '$CTL_SHR/lib/lane-issue.inc.sh'"
pushed() {  # ID MSG: land one commit on master, logged as ID's push
  local b; b="$(git -C "$R" rev-parse HEAD)"
  land "$2" "csi-spl-orc/src/bash/run/row-$1.func.sh"
  mkdir -p "$SPOOL_ROOT/$1/lifetime/push-master"
  echo "2026-11-22T11:05:12Z $b..$(git -C "$R" rev-parse HEAD)" >>"$SPOOL_ROOT/$1/lifetime/push-master/pushes.log"
}
: >"$RV_LOG"
rv c-110 SPL-110 SPL-110 'Lane brief: row T1 of round 7' $'Issue-Role: shared\nAuthor: c-110@sat'
pushed c-110 $'feat(api): the wire names box_sample (SPL-110 row T1)\n\nDocs: none (wire constants only)'
gate "$T_SCRIPTS" c-110
eq "S1 a shared row lane whose own landed commit cites the key outside its scope: exits" 0 "$RC"
has "S1 ... the line: its own commit, the shared key left as it is" "issue gate: SPL-110 is shared: this lane landed 1 commit(s) citing it" "$(cat "$T_TMP/e")"
eq "S1 ... one issue-gate line" 1 "$(grep -c 'issue gate' "$T_TMP/e")"
eq "S1 ... the shared issue is untouched: no hub call" 0 "$(wc -l <"$RV_LOG")"
check "S1 ... and no end record" test ! -e "$SPOOL_ROOT/c-110/lifetime/issue-end"
gate "$CTL_SHR/scripts" c-110
eq "S1 control (no shared-row step): the same lane is refused" 3 "$RC"
has "S1 control ... as wip" "issue SPL-110 is still wip" "$(cat "$T_TMP/e")"
rv c-111 SPL-110 SPL-110 'Lane brief: row T2 of round 7' $'Issue-Role: shared\nAuthor: c-111@sat'
gate "$T_SCRIPTS" c-111
eq "S2 a shared row lane that landed nothing (row T1's commit is not its own): refused" 3 "$RC"
has "S2 ... by the issue gate" "issue SPL-110 is still wip" "$(cat "$T_TMP/e")"
mkdir -p "$SPOOL_ROOT/c-111/lifetime/push-master"
h="$(git -C "$R" rev-parse HEAD)"; echo "2026-11-22T11:09:00Z $h..$h" >"$SPOOL_ROOT/c-111/lifetime/push-master/pushes.log"
gate "$T_SCRIPTS" c-111
eq "S2 ... an empty pushed range is no commit: refused" 3 "$RC"
rv c-112 SPL-112 SPL-112 'Lane brief: fix the widget' 'Author: c-112@sat'
pushed c-112 $'feat(api): the widget (SPL-112)\n\nDocs: none (test fixture)'
gate "$T_SCRIPTS" c-112
eq "S3 not shared: its own commit cites the key outside its scope: refused as before" 3 "$RC"
has "S3 ... as wip" "issue SPL-112 is still wip" "$(cat "$T_TMP/e")"
rv c-113 SPL-113 SPL-113 'Lane brief: row T3 of round 7' $'Issue-Role: shared\nAuthor: c-113@sat'
pushed c-113 $'feat(api): the sampler (SPL-1130 row T3)\n\nDocs: none (test fixture)'
gate "$T_SCRIPTS" c-113
eq "S4 shared, its own commit cites another key (SPL-1130): refused" 3 "$RC"
rv c-114 SPL-114 SPL-114 'Lane brief: row T4 of round 7' $'Issue-Role: shared\nAuthor: c-114@sat'
pushed c-114 'feat(api): the sampler (SPL-114 row T4)'
gate "$T_SCRIPTS" c-114
eq "S5 shared, its own code commit has no doc change and no Docs: none line: refused" 3 "$RC"
has "S5 ... by the docs rule" "SPL-114 is shared and this lane's 1 commit(s) change behaviour" "$(cat "$T_TMP/e")"
rv c-115 SPL-115 '' 'Lane brief: row T5 of round 7' $'Issue-Role: shared\nAuthor: c-115@sat'
pushed c-115 $'feat(api): the sampler (SPL-115 row T5)\n\nDocs: none (test fixture)'
gate "$T_SCRIPTS" c-115
eq "S6 shared on a key the lane filed (no origin): refused" 3 "$RC"
rv c-116 SPL-116 SPL-116 'Lane brief: row T6 of round 7' $'Issue-Role: shared\nAuthor: c-116@sat'
g checkout -q -b review-s7
b="$(git -C "$R" rev-parse HEAD)"; echo s7 >"$R/s7.txt"
g add s7.txt && g commit -q -m $'feat(api): the sampler (SPL-116 row T6)\n\nDocs: none (test fixture)'
mkdir -p "$SPOOL_ROOT/c-116/lifetime/push-master"
echo "2026-11-22T11:10:00Z $b..$(git -C "$R" rev-parse HEAD)" >"$SPOOL_ROOT/c-116/lifetime/push-master/pushes.log"
g checkout -q master
gate "$T_SCRIPTS" c-116
eq "S7 shared, its pushed commit is on a review branch, not the trunk: refused" 3 "$RC"
# --- Y. a READY worker on its own issue (SPL-8506) ---------------------------
# A worker that filed its own issue pushes its review branch, sends READY to
# the dispatch holder and exits at once (owner 67117faf); its issue stays wip
# until a lander lands the branch. The gate passes it only when the READY's
# branch is on origin at a sha the READY names, the tree is clean and nothing
# is unpushed; it writes no issue-end and leaves the issue wip.
CTL_RDY="$T_TMP/ctl-rdy/spawn-agents"; mkdir -p "$CTL_RDY"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL_RDY/"
sed -i '/li_ready_pushed "\$root"/d' "$CTL_RDY/lib/lane-issue.inc.sh"
check "control: the copy has no READY step" sh -c "! grep -q 'li_ready_pushed \"\$root\"' '$CTL_RDY/lib/lane-issue.inc.sh'"
YW="$T_TMP/yw"; git clone -q "$T_TMP/origin.git" "$YW" 2>/dev/null
yg() { git -C "$YW" -c user.name='FirstName LastName' -c user.email=dev@example.com "$@"; }
yg checkout -q -b review/c-120-ready-exit
echo y1 >"$YW/y1.txt"; yg add y1.txt && yg commit -q -m 'fix(orc, SPL-120): the thing'
yg push -q origin review/c-120-ready-exit 2>/dev/null
YSHA="$(yg rev-parse HEAD)"
rv c-120 SPL-120 '' 'Lane brief: fix the thing' 'Issue-Note: the spawn files it'
mkdir -p "$SPOOL_ROOT/c-120/outbox"
ready() {  # ID TO KIND BODY: one message in ID's outbox
  N=$((N + 1))
  jq -n --arg id "$(printf 'd%07d-0000-4000-8000-000000000000' "$N")" --arg to "$2" --arg k "$3" --arg b "$4" \
    '{v: 1, msg_id: $id, ts: "2026-12-19T03:00:00Z", from: "c-120", to: $to, kind: $k, task_id: "t", body: $b, files: []}' \
    >"$SPOOL_ROOT/$1/outbox/r-$N.json"
}
gatew() {  # SCRIPTS ID -> rc in $RC, stderr in $T_TMP/e (the worker's worktree)
  (cd "$YW" && SPOOL_AGENT_ID="$2" bash "$1/kill-your-self-report.sh" --gate "$YW" 2>"$T_TMP/e" >/dev/null); RC=$?
}
gatew "$T_SCRIPTS" c-120
eq "Y0 (c) own issue wip, no READY in the outbox: refused" 3 "$RC"
has "Y0 ... as wip" "issue SPL-120 is still wip" "$(cat "$T_TMP/e")"
gatew "$CTL_RDY/scripts" c-120
eq "Y0 (c) control (no READY step): refused too" 3 "$RC"
ready c-120 c-003@sat result "READY SPL-120. Branch: review/c-120-ready-exit, head ${YSHA:0:7}0000 (not this sha)."
gatew "$T_SCRIPTS" c-120
eq "Y1 (b) READY names a sha that is not the branch's on origin: refused" 3 "$RC"
has "Y1 ... as wip" "issue SPL-120 is still wip" "$(cat "$T_TMP/e")"
gatew "$CTL_RDY/scripts" c-120
eq "Y1 (b) control: refused too" 3 "$RC"
rm -f "$SPOOL_ROOT/c-120/outbox/"*.json
ready c-120 c-003@sat result "READY SPL-120 (review result: none).

- Branch: review/c-120-ready-exit, head ${YSHA:0:10}"
gatew "$T_SCRIPTS" c-120
eq "Y2 (a) READY to the holder, its branch sha on origin, tree clean, nothing unpushed: exits" 0 "$RC"
has "Y2 ... the line names the branch, the sha and that the issue stays wip" "issue gate: SPL-120 READY d" "$(cat "$T_TMP/e")"
has "Y2 ... branch and sha" "review/c-120-ready-exit at ${YSHA:0:12} is on origin" "$(cat "$T_TMP/e")"
has "Y2 ... left for the lander" "the issue is left wip for the lander" "$(cat "$T_TMP/e")"
gatew "$CTL_RDY/scripts" c-120
eq "Y2 (a) control (no READY step, as on origin/master before SPL-8506): refused" 3 "$RC"
has "Y2 control ... as wip" "issue SPL-120 is still wip" "$(cat "$T_TMP/e")"
check "Y3 (d) the issue is unchanged after Y2: no end record" test ! -e "$SPOOL_ROOT/c-120/lifetime/issue-end"
eq "Y3 (d) ... the lane's issue is still SPL-120" SPL-120 "$(cat "$SPOOL_ROOT/c-120/lifetime/issue")"
eq "Y3 (d) ... and the hub still reads wip" "$(printf 'issue-status\tSPL-120\twip')" "$("$RV_STUB" SPL-120)"
echo dirty >"$YW/y1.txt"
gatew "$T_SCRIPTS" c-120
eq "Y4 the same READY, a dirty tree: refused" 3 "$RC"
yg checkout -q -- y1.txt
echo y5 >"$YW/y5.txt"; yg add y5.txt && yg commit -q -m 'fix(orc, SPL-120): more, not pushed'
gatew "$T_SCRIPTS" c-120
eq "Y5 the same READY, an unpushed commit on top: refused" 3 "$RC"
yg reset -q --hard "$YSHA"
gatew "$T_SCRIPTS" c-120
eq "Y5 ... back on the pushed sha: exits again" 0 "$RC"
rm -f "$SPOOL_ROOT/c-120/outbox/"*.json
ready c-120 c-555 result "READY SPL-120. Branch: review/c-120-ready-exit, head ${YSHA:0:10}"
gatew "$T_SCRIPTS" c-120
eq "Y6 READY to a peer that is neither a role seat nor the reporter: refused" 3 "$RC"
rm -f "$SPOOL_ROOT/c-120/outbox/"*.json
ready c-120 c-003@sat note "READY SPL-120. Branch: review/c-120-ready-exit, head ${YSHA:0:10}"
gatew "$T_SCRIPTS" c-120
eq "Y7 a READY sent as kind note, not result: refused" 3 "$RC"
rm -f "$SPOOL_ROOT/c-120/outbox/"*.json
ready c-120 c-003@sat result "READY SPL-120. Branch: review/c-120-no-such-branch, head ${YSHA:0:10}"
gatew "$T_SCRIPTS" c-120
eq "Y8 READY names a branch origin does not have: refused" 3 "$RC"
# SPL-10266: the 5-minute rebase moves HEAD after the READY. Two commits are
# pushed (YP), master moves on, then HEAD is each shape below.
yr() {  # WANT-RC WHAT: the gate on HEAD as it is; a refusal names cause and command
  gatew "$T_SCRIPTS" c-120; eq "$2" "$1" "$RC"
  if [ "$1" = 0 ]; then has "$2 ... the line says so" "is a pure rebase of it" "$(cat "$T_TMP/e")"
  else has "$2 ... names both shas and the command" "differs from the pushed ${YP:0:12} of your READY" "$(cat "$T_TMP/e")"
    has "$2 ... HEAD in the range-diff" "${YP:0:12} $(yg rev-parse --short=12 HEAD);" "$(grep -F range-diff "$T_TMP/e")"; fi
}
yc() { yg add -A && yg commit -q -m "$1"; }  # MSG
printf 'a\nb\nc\n' >"$YW/y2.txt"; yc 'fix(orc, SPL-120): two'
printf '\0\1' >"$YW/y.bin"; yc 'fix(orc, SPL-120): a binary'
yg push -q origin review/c-120-ready-exit 2>/dev/null; YP="$(yg rev-parse HEAD)"
yg checkout -q -B m origin/master; echo m >"$YW/m.txt"; yc 'chore: master moves'
yg push -q origin m:master 2>/dev/null; YM="$(yg rev-parse HEAD)"
rm -f "$SPOOL_ROOT/c-120/outbox/"*.json
ready c-120 c-003@sat result "READY SPL-120. Branch: review/c-120-ready-exit, head $YP"
yg checkout -q -B w "$YP"; yg rebase -q "$YM"; YR="$(yg rev-parse HEAD)"
yr 0 "Y9 READY, then a plain rebase onto a newer master: exits"
echo dirty >"$YW/y1.txt"; gatew "$T_SCRIPTS" c-120
eq "Y9 ... with a dirty tree: refused" 3 "$RC"; yg checkout -q -- y1.txt
echo z >"$YW/z.txt"; yc 'fix(orc, SPL-120): more'; yr 3 "Y10 a rebase and one more commit: refused"
yg reset -q --hard "$YR"; yg commit -q --allow-empty -m empty; yr 3 "Y10 ... an empty commit more: refused"
yg reset -q --hard "$YR"; printf '\0\2' >"$YW/y.bin"; yg add y.bin; yg commit -q --amend --no-edit
yr 3 "Y11 a rebase whose binary file changed: refused"
yg reset -q --hard "$YR~1"; yr 3 "Y11 ... a rebase that lost a commit no master holds: refused"
yg reset -q --hard "$YM"; yr 3 "Y12 HEAD on master, no commit of its own (an empty range): refused"
yg reset -q --hard "$YP"; yg merge -q --no-edit "$YM"; yr 3 "Y13 master merged in, not rebased: refused"
yg reset -q --hard "$YR"; yg remote set-head origin -d; yg update-ref -d refs/remotes/origin/master
yr 3 "Y14 origin/master cannot be read: refused"; yg fetch -q origin
yg checkout -q -B m "$YM"; yg cherry-pick "$YSHA" >/dev/null
yg commit -q --amend -m 'chore: the same patch, closing no key'; yg push -q origin m:master 2>/dev/null
yg checkout -q -B w "$YP"; yg rebase -q origin/master 2>/dev/null
eq "Y15 setup: the rebase dropped the commit master holds" 2 "$(yg rev-list --count origin/master..HEAD)"
yr 0 "Y15 a rebase that dropped a commit already on master: exits"
yg checkout -q m; printf 'A\n' >"$YW/y2.txt"; yc 'chore: the same file'; yg push -q origin m:master 2>/dev/null
yg checkout -q -B w "$YP"; yg rebase -q origin/master >/dev/null 2>&1
printf 'A\nb\nc\n' >"$YW/y2.txt"; yg add y2.txt; GIT_EDITOR=true yg rebase --continue >/dev/null 2>&1
yr 3 "Y16 a rebase whose conflict changed a hunk: refused"
# SPL-10318: with a commit-graph file, as in every box's checkout, `git log
# --topo-order --right-only A...B` lists A's commits too. Two commits are
# pushed, the parent's time after the child's; master gets three more; the
# rebase gives both the same time. Then master moves once more (the 5 minutes
# to the next rebase): only then is HEAD's own list wrong as well, and the
# --cherry-pick list, right with a commit-graph too, no longer hides it.
yg checkout -q -B review/c-120-graph origin/master
echo 1 >"$YW/g1.txt"; GIT_COMMITTER_DATE='2026-12-20T09:00:00Z' yc 'fix(orc, SPL-120): graph one'; YG1="$(yg rev-parse HEAD)"
echo 2 >"$YW/g2.txt"; GIT_COMMITTER_DATE='2026-12-20T08:00:00Z' yc 'fix(orc, SPL-120): graph two'
yg push -q origin review/c-120-graph 2>/dev/null; YP="$(yg rev-parse HEAD)"
yg checkout -q m; for i in 1 2 3; do echo "$i" >"$YW/gm$i.txt"; yc "chore: master $i"; done
yg push -q origin m:master 2>/dev/null
rm -f "$SPOOL_ROOT/c-120/outbox/"*.json
ready c-120 c-003@sat result "READY SPL-120. Branch: review/c-120-graph, head $YP"
yg checkout -q -B w "$YP"; GIT_COMMITTER_DATE='2026-12-20T10:00:00Z' yg rebase -q origin/master; YR="$(yg rev-parse HEAD)"
yg commit-graph write --reachable 2>/dev/null
yr 0 "Y17 a commit-graph, a plain rebase onto master's tip: exits"
yg checkout -q m; echo 4 >"$YW/gm4.txt"; yc 'chore: master 4'; yg push -q origin m:master 2>/dev/null
yg checkout -q w; yg commit-graph write --reachable 2>/dev/null
check "Y17 setup: the clone has a commit-graph" test -s "$YW/.git/objects/info/commit-graph"
eq "Y17 setup: both rebased commits have one time" 1 "$(yg log -2 --format=%ct | sort -u | wc -l)"
yr 0 "Y17 ... and master moved again after the rebase: exits"
echo 3 >"$YW/g2.txt"; yg add g2.txt; yg commit -q --amend --no-edit; yr 3 "Y18 ... one of the two changed: refused"
yg reset -q --hard "$YR~2"; yg cherry-pick "$YP" "$YG1" >/dev/null; yr 3 "Y18 ... the two in the other order: refused"
yg checkout -q m; yg cherry-pick "$YG1" >/dev/null; yg commit -q --amend -m 'chore: the same patch, closing no key'; yg push -q origin m:master 2>/dev/null
yg checkout -q -B w "$YR"; yg rebase -q origin/master 2>/dev/null; yg commit-graph write --reachable 2>/dev/null
eq "Y19 setup: the rebase dropped the commit master holds" 1 "$(yg rev-list --count origin/master..HEAD)"
yr 0 "Y19 ... one of the two already on master: exits"
unset LI_HUB_STATUS_CMD
t_done
