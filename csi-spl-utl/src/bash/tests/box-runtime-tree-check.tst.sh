#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for do_box_runtime_tree_check (SPL-8366, spec 146): the repo trees
# the box's crons and seats run from, against the reference origin/master.
# Fixture git trees, a stub crontab and a fake /proc under one temp dir; the
# live box is never read.
#   1. a frozen tree a cron line runs from (behind > max) -> stale, exit 3
#   2. a current tree -> ok, exit 0 (red control: the frozen one alone is not ok)
#   3. 1 commit behind and 30 h older than the reference -> stale (age);
#      1 commit behind, 1 h older -> ok
#   4. a seat whose SPOOL_NOTIFY_CMD is in another seat's lane worktree ->
#      lane-tree; a seat in its own worktree and SPOOL_NOTIFY_CMD=off -> nothing
#   5. a tree that is gone -> missing; unrelated history -> unknown
#   6. a crontab that cannot be read -> one unread line, not a finding
#   7. no reference ref -> exit 2
#   8. used-by names the cron tag and the process (pid, comm, agent id)
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/box-runtime-tree-check.func.sh"
APP="$(basename "$UTL_ROOT")"; APP="${APP%-utl}"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

NOW=$(date +%s)
# commit <repo> <hours ago> - one empty commit dated that many hours back
commit() { GIT_AUTHOR_DATE="@$((NOW - $2 * 3600))" GIT_COMMITTER_DATE="@$((NOW - $2 * 3600))" git -C "$1" commit -q --allow-empty -m "c$2"; }

git init -q -b master "$T/up"
commit "$T/up" 200
FROZEN_AT=$(git -C "$T/up" rev-parse HEAD)
for h in $(seq 150 -1 31); do commit "$T/up" "$h"; done   # 120 commits
commit "$T/up" 30; THIRTY=$(git -C "$T/up" rev-parse HEAD)
commit "$T/up" 1; ONE=$(git -C "$T/up" rev-parse HEAD)
commit "$T/up" 0
git clone -q "$T/up" "$T/ref"                                  # the reference checkout
tree() { git clone -q "$T/up" "$1" && git -C "$1" checkout -q --detach "$2"; }
tree "$T/frozen" "$FROZEN_AT"
tree "$T/current" master
tree "$T/age30" "$THIRTY"
tree "$T/age1" "$ONE"
mkdir -p "$T/repo-wt"; tree "$T/repo-wt/c-002" master; tree "$T/repo-wt/c-005" master
git init -q -b master "$T/other"; commit "$T/other" 5

me="$(id -un)"
cat >"$T/crontab" <<'EOF'
#!/bin/bash
[[ -f "$TAB_DIR/fail" ]] && { echo "crontab: permission denied" >&2; exit 1; }
cat "$TAB_DIR/tab"
EOF
chmod +x "$T/crontab"
export TAB_DIR="$T"
line() { printf '* * * * * %s/%s-orc/src/bash/scripts/x.sh >> /dev/null 2>&1 # csi-spl:box-cron:%s\n' "$1" "$APP" "$2"; }
proc() { # <pid> <comm> <agent id> <notify cmd>
  mkdir -p "$T/proc/$1"; echo "$2" >"$T/proc/$1/comm"
  printf 'HOME=/x\0SPOOL_AGENT_ID=%s\0SPOOL_NOTIFY_CMD=%s\0' "$3" "$4" >"$T/proc/$1/environ"
}
run_check() {
  env RUNTIME_TREE_USERS="$me" RUNTIME_TREE_REF_REPO="$T/ref" RUNTIME_TREE_CRONTAB_CMD="$T/crontab" \
    RUNTIME_TREE_PROC="$T/proc" "$@" bash -c 'source "$1"; do_box_runtime_tree_check' _ "$FUNC_SH" 2>&1
}
mkdir -p "$T/proc"

# 1
line "$T/frozen" rel-box-beat >"$T/tab"
out="$(run_check)"; rc=$?
[[ "$rc" == 3 ]] && grep -qE "^runtime stale $T/frozen behind=123 age=[0-9]+h head=${FROZEN_AT:0:9} used-by=cron:$me:csi-spl:box-cron:rel-box-beat$" <<<"$out" \
  && grep -q '^runtime-tree STALE trees=1 findings=1 unread=0$' <<<"$out" \
  && pass "1. a frozen tree a cron runs from -> stale, exit 3" || fail "1. frozen (rc $rc: $out)"

# 2
line "$T/current" box-link-watch >"$T/tab"
out="$(run_check)"; rc=$?
[[ "$rc" == 0 ]] && grep -q "^runtime ok $T/current behind=0 age=0h " <<<"$out" && grep -q '^runtime-tree OK trees=1 findings=0' <<<"$out" \
  && pass "2. a current tree -> ok, exit 0" || fail "2. current (rc $rc: $out)"

# 3
{ line "$T/age30" a; line "$T/age1" b; } >"$T/tab"
out="$(run_check)"; rc=$?
[[ "$rc" == 3 ]] && grep -qE "^runtime stale $T/age30 behind=2 age=30h " <<<"$out" && grep -qE "^runtime ok $T/age1 behind=1 age=1h " <<<"$out" \
  && pass "3. behind and 30 h older -> stale; behind and 1 h older -> ok" || fail "3. age (rc $rc: $out)"

# 4
line "$T/current" x >"$T/tab"
proc 101 claude c-001 "$T/repo-wt/c-002/$APP-orc/src/bash/features/spawn-agents/scripts/spool-notify.sh"
proc 102 claude c-005 "$T/repo-wt/c-005/$APP-orc/src/bash/features/spawn-agents/scripts/spool-notify.sh"
proc 103 spool c-009 off
out="$(run_check)"; rc=$?
[[ "$rc" == 3 ]] && grep -qx "runtime lane-tree $T/repo-wt/c-002 used-by=proc:$me:101:claude:c-001" <<<"$out" \
  && ! grep -q "repo-wt/c-005" <<<"$out" && ! grep -q ':103:' <<<"$out" && grep -q 'trees=2 findings=1' <<<"$out" \
  && pass "4. a seat notifying from another seat's worktree -> lane-tree; its own worktree and off -> nothing" || fail "4. lane tree (rc $rc: $out)"
rm -rf "$T/proc"; mkdir -p "$T/proc"

# 5
{ line "$T/gone" a; line "$T/other" b; } >"$T/tab"
out="$(run_check)"; rc=$?
[[ "$rc" == 3 ]] && grep -qx "runtime missing $T/gone used-by=cron:$me:csi-spl:box-cron:a" <<<"$out" \
  && grep -q "^runtime unknown $T/other head=" <<<"$out" \
  && pass "5. a gone tree -> missing, unrelated history -> unknown" || fail "5. missing/unknown (rc $rc: $out)"

# 6
touch "$T/fail"
out="$(run_check)"; rc=$?
[[ "$rc" == 0 ]] && grep -q "^runtime unread cron:$me (crontab: permission denied)" <<<"$out" && grep -q 'findings=0 unread=1' <<<"$out" \
  && pass "6. an unreadable crontab -> one unread line, not a finding" || fail "6. unread (rc $rc: $out)"
rm -f "$T/fail"

# 7
line "$T/current" x >"$T/tab"
out="$(run_check RUNTIME_TREE_REF=refs/heads/nope)"; rc=$?
[[ "$rc" == 2 ]] && grep -q 'FATAL runtime-tree: no refs/heads/nope' <<<"$out" \
  && pass "7. no reference ref -> exit 2" || fail "7. no ref (rc $rc: $out)"

# 8
{ line "$T/frozen" r1; line "$T/frozen" r2; line "$T/frozen" r3; line "$T/frozen" r4; } >"$T/tab"
proc 201 spool c-001 "$T/frozen/$APP-orc/src/bash/features/spawn-agents/scripts/spool-notify.sh"
out="$(run_check)"
grep -qE "^runtime stale $T/frozen .* used-by=cron:$me:csi-spl:box-cron:r1,cron:$me:csi-spl:box-cron:r2,cron:$me:csi-spl:box-cron:r3,\+2$" <<<"$out" \
  && pass "8. used-by lists the first 3 uses, then +<n>" || fail "8. used-by ($out)"

echo "box-runtime-tree-check: ${fails} failure(s)"
[[ "$fails" -eq 0 ]]
