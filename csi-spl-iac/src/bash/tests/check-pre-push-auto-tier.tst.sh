#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 206 F1 row R01 (SPL-7810), "gate a change once", the gate half.
#   PRE_PUSH_TIER=auto picks the full tier only for a change that touches
#   csi-spl-rdb/, the hub store or the auth package; PRE_PUSH_REF=review keeps
#   only the seconds-cheap correctness parts (PRE_PUSH_REVIEW_PARTS), never a
#   heavy gate-slot part; every PART line carries ref= and lane=.
#   1. auto + a migration change            -> tier=full (RED on master: auto refused)
#   2. auto + a hub store change            -> tier=full
#   3. auto + an auth package change        -> tier=full
#   4. auto + an orc-only change            -> tier=fast
#   5. auto + an unknown base ref           -> tier=full (never a silent fast)
#   5b. auto + a store change on a branch with NO merge base with the base
#      -> tier=full; _pp_changed rc 1, never an empty "touches nothing" list
#      (R7 W1, RED on 06d014aa8a: the diff failed, the list was empty, fast)
#   6. review ref + an orc change           -> no orc / orc-features part; the
#      cheap parts stay (RED on master: the review ref ran the orc part)
#   7. PRE_PUSH_REVIEW_PARTS=all (the undo) -> the orc part again
#   8. master ref and no ref                -> the orc part (only review cuts)
#   9. a glob never keeps a gate-slot part, an exact name does
#   10. a bad PRE_PUSH_REF / PRE_PUSH_TIER  -> rc 2
#   11. a real review run: PART lines carry ref=review lane=<AGENT_ID>, a cut
#       part logs SKIP-review and never runs; a default run says ref=other
#   PLAN mode returns before any part runs (cases 1-10); case 11 stubs the
#   parts it keeps. do_log and do_check_dist_hygiene are stubbed.
#------------------------------------------------------------------------------
set -uo pipefail
unset PRE_PUSH_NO_CACHE PRE_PUSH_MODE PRE_PUSH_SKIP_PASSED PRE_PUSH_ONLY PRE_PUSH_LINT PRE_PUSH_LINT_ONLY PRE_PUSH_CROSS PRE_PUSH_E2E PRE_PUSH_FEATURES PRE_PUSH_TIER PRE_PUSH_REF PRE_PUSH_REVIEW_PARTS PRE_PUSH_SLOT_PARTS AGENT_ID SPOOL_AGENT_ID 2>/dev/null || true
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
eq() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want '$2' got '$3'"; }
has() { [[ " $3 " == *" $2 "* ]] && pass "$1" || fail "$1" "'$2' not in '$3'"; }
hasnt() { [[ " $3 " != *" $2 "* ]] && pass "$1" || fail "$1" "'$2' in '$3'"; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export XDG_CACHE_HOME="$T/xdg"
R="$T/repo"; git init -q "$R"
mkdir -p "$R/doc"; echo x >"$R/doc/seed.md"
git -C "$R" add -A; git -C "$R" commit -qm seed; git -C "$R" branch base

do_log() { echo "$*"; }
do_check_dist_hygiene() { echo x >>"$T/hygiene.runs"; return 0; }
export APP_PATH="$R"
# shellcheck source=../run/check-pre-push.func.sh
. "$FUNC"

# A lane branch off base that adds one file; prints nothing.
lane() {  # <name> <path>
  git -C "$R" checkout -q -B "$1" base
  mkdir -p "$R/$(dirname "$2")"; echo "x $1" >"$R/$2"
  git -C "$R" add -A; git -C "$R" commit -qm "$1"
}
# PLAN mode -> "rc=<rc> tier=<tier> parts=<parts>"
plan() {  # [env...]
  local out rc
  out="$( for kv in "$@"; do export "${kv?}"; done
          PRE_PUSH_PLAN=1 PRE_PUSH_TREE="$R" PRE_PUSH_BASE="${BASE:-base}" PRE_PUSH_LOG="$T/plan.log" \
            PRE_PUSH_CACHE="$T/cache" PRE_PUSH_EXTRA_PATH='' do_check_pre_push 2>&1 )"; rc=$?
  printf 'rc=%s %s\n' "$rc" "$(sed -n 's/^PRE_PUSH_PLAN mode=[a-z]* //p' <<<"$out")"
}
tier_of() { sed -n 's/.* tier=\([a-z]*\) .*/\1/p' <<<"$1"; }
parts_of() { sed -n 's/.* parts=//p' <<<"$1"; }

MIG="csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql"
lane mig "$MIG"
p="$(plan PRE_PUSH_TIER=auto)"
eq "1. auto + a migration change -> rc 0" "rc=0" "${p%% *}"
eq "1. auto + a migration change -> tier=full" full "$(tier_of "$p")"
eq "1. (control) no tier given -> still fast: auto is opt-in" fast "$(tier_of "$(plan)")"

lane store csi-spl-api/src/go/spool-hub-api/internal/store/x.go
eq "2. auto + a hub store change -> tier=full" full "$(tier_of "$(plan PRE_PUSH_TIER=auto)")"
lane auth csi-spl-api/src/go/spool-hub-api/internal/auth/x.go
eq "3. auto + an auth package change -> tier=full" full "$(tier_of "$(plan PRE_PUSH_TIER=auto)")"
lane orc csi-spl-orc/src/bash/run/x.func.sh
eq "4. auto + an orc-only change -> tier=fast" fast "$(tier_of "$(plan PRE_PUSH_TIER=auto)")"
lane apiother csi-spl-api/src/go/spool-hub-api/internal/msg/x.go
eq "4. auto + an api change outside store / auth -> tier=fast" fast "$(tier_of "$(plan PRE_PUSH_TIER=auto)")"
lane orc csi-spl-orc/src/bash/run/x.func.sh
eq "5. auto + an unknown base ref -> tier=full" full "$(tier_of "$(BASE=no-such-ref plan PRE_PUSH_TIER=auto)")"
git -C "$R" checkout -q --orphan nomb; git -C "$R" rm -rqf .
mkdir -p "$R/csi-spl-api/src/go/spool-hub-api/internal/store"; echo z >"$R/csi-spl-api/src/go/spool-hub-api/internal/store/z.go"
git -C "$R" add -A; git -C "$R" commit -qm nomb
_pp_changed "$R" base >/dev/null; eq "5b. no merge base -> _pp_changed rc 1" 1 "$?"
eq "5b. auto + a store change, no merge base -> tier=full" full "$(tier_of "$(plan PRE_PUSH_TIER=auto)")"
lane orc csi-spl-orc/src/bash/run/x.func.sh

# 6-9 on the orc-only lane
p="$(plan PRE_PUSH_REF=review)"
eq "6. review ref -> rc 0" "rc=0" "${p%% *}"
hasnt "6. review ref + an orc change -> no orc part" orc "$(parts_of "$p")"
hasnt "6. ... and no orc-features part" orc-features "$(parts_of "$p")"
for k in hygiene stale-tree owner-orders commit-links lint-shellcheck; do
  has "6. ... keeps $k" "$k" "$(parts_of "$p")"
done
has "7. PRE_PUSH_REVIEW_PARTS=all -> the orc part again" orc "$(parts_of "$(plan PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS=all)")"
has "8. master ref -> the orc part" orc "$(parts_of "$(plan PRE_PUSH_REF=master)")"
has "8. no ref -> the orc part" orc "$(parts_of "$(plan)")"
hasnt "9. a glob never keeps a gate-slot part" lint-shellcheck \
  "$(parts_of "$(plan PRE_PUSH_REF=review PRE_PUSH_SLOT_PARTS='orc lint-shellcheck')")"
has "9. an exact name keeps a gate-slot part" orc \
  "$(parts_of "$(plan PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS='hygiene orc')")"

eq "10. PRE_PUSH_REF=bogus -> rc 2" rc=2 "$(plan PRE_PUSH_REF=bogus | cut -d' ' -f1)"
eq "10. PRE_PUSH_TIER=bogus -> rc 2" rc=2 "$(plan PRE_PUSH_TIER=bogus | cut -d' ' -f1)"

# 11. a real run. Keep hygiene only; the orc part would fail if it ran.
_pp_part_orc() { echo orc >>"$T/orc.runs"; return 1; }
run() {  # [env...] -> rc; the PART lines in $T/run.log
  : >"$T/run.log"
  ( for kv in "$@"; do export "${kv?}"; done
    PRE_PUSH_TREE="$R" PRE_PUSH_BASE=base PRE_PUSH_LOG="$T/run.log" PRE_PUSH_CACHE="$T/cache" \
      PRE_PUSH_NO_CACHE=1 PRE_PUSH_LINT=0 PRE_PUSH_EXTRA_PATH='' do_check_pre_push ) >"$T/run.out" 2>&1
}
part_line() { grep " PART $1 " "$T/run.log" | tail -1; }
: >"$T/orc.runs"
run PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS=hygiene AGENT_ID=c-999; rc=$?
eq "11. a review run with only cheap parts -> rc 0" 0 "$rc"
eq "11. ... the orc part never ran" 0 "$(wc -l <"$T/orc.runs" | tr -d ' ')"
l="$(part_line hygiene)"
[[ "$l" == *" PART hygiene PASS "*" tier=fast ref=review lane=c-999"* ]] \
  && pass "11. ... the hygiene line carries ref=review lane=c-999" || fail "11. hygiene line" "$l"
[[ "$(part_line orc)" == *" PART orc SKIP-review "*" ref=review lane=c-999"* ]] \
  && pass "11. ... the orc line reads SKIP-review" || fail "11. orc line" "$(part_line orc)"
grep -q '^PRE_PUSH_REVIEW cut=.*orc' "$T/run.out" \
  && pass "11. ... the run names what it cut" || fail "11. cut line" "$(grep PRE_PUSH_REVIEW "$T/run.out")"
run PRE_PUSH_ONLY=override SPOOL_AGENT_ID=c-998
[[ "$(part_line hygiene)" == *" tier=fast ref=other lane=c-998"* ]] \
  && pass "11. a run with no ref says ref=other, lane from SPOOL_AGENT_ID" || fail "11. default ref" "$(part_line hygiene)"

echo "-- check-pre-push-auto-tier.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
