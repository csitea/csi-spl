#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 206 F1 row R01 (SPL-7810), "gate a change once", the gate half.
#   PRE_PUSH_REF=review keeps only the seconds-cheap correctness parts
#   (PRE_PUSH_REVIEW_PARTS), never a heavy gate-slot part; every PART line
#   carries ref= and lane=. Since SPL-9248 (owner 2026-12-23: "The quick tests
#   plus the database tests") no value but a hand-set full picks the full
#   tier: the fast tier adds the api-pg part (the hub Postgres tests) from the
#   diff. RED on master: no api-pg part, and auto on a non-master ref -> full.
#   1-3. a migration, a hub store and an auth change, each with no tier, with
#      auto and as a land (ref master, auto) -> tier=fast, api-pg, no orc part,
#      PRE_PUSH_PG run; PRE_PUSH_TIER=full -> tier=full, no api-pg part (its
#      api part runs the same tests)
#   1b. the review push cuts api-pg and says so (the land gate runs it)
#   4. an orc-only change, an api change elsewhere -> no api-pg, PRE_PUSH_PG none
#   5. an unknown base ref -> fast, api-pg (never silently none)
#   5b. a store change on a branch with NO merge base with the base -> api-pg;
#      _pp_changed rc 1, never an empty "touches nothing" list (R7 W1)
#   5c. the one git listing of _pp_changed (base...HEAD) forced to fail (exit
#      128, a PATH wrapper) -> _pp_changed rc 1, api-pg
#   6. review ref + an orc change           -> no orc / orc-features part; the
#      cheap parts stay (RED on master: the review ref ran the orc part)
#   7. PRE_PUSH_REVIEW_PARTS=all (the undo) -> the orc part again
#   8. master ref and no ref                -> the orc part (only review cuts)
#   9. a glob never keeps a gate-slot part, an exact name does
#   10. a bad PRE_PUSH_REF / PRE_PUSH_TIER  -> rc 2
#   11. a real review run: PART lines carry ref=review lane=<AGENT_ID>, a cut
#       part logs SKIP-review and never runs; a default run says ref=other
#   12. a real api-pg run over a stub suite: it gets HUB_SUITE_PART=pg,
#      SPL_API_TEST_TIER=full, HUB_PG_REQUIRED=1; a broken store test -> rc 1
#      and the part FAILs; no Postgres on the box -> rc 1, the suite never
#      runs, the line names postgres and the fix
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

pg_of() { ( PRE_PUSH_PLAN=1 PRE_PUSH_TREE="$R" PRE_PUSH_BASE=base PRE_PUSH_LOG="$T/plan.log" PRE_PUSH_CACHE="$T/cache" \
  PRE_PUSH_EXTRA_PATH='' PRE_PUSH_REF="${1:-other}" do_check_pre_push 2>&1 ) | sed -n 's/^PRE_PUSH_PG \([a-z]*\) .*/\1/p'; }
API=csi-spl-api/src/go/spool-hub-api/internal
# pg_case <n> <what> <path>: fast + the Postgres tests, never the orc suite
pg_case() {
  local n="$1" w="$2" v p
  lane "pg$n" "$3"
  for v in PRE_PUSH_REF=other PRE_PUSH_TIER=auto "PRE_PUSH_REF=master PRE_PUSH_TIER=auto"; do
    # shellcheck disable=SC2086 # a list of assignments
    p="$(plan $v)"
    eq "$n. $w ($v) -> tier=fast" fast "$(tier_of "$p")"
    has "$n. ... runs the Postgres tests" api-pg "$(parts_of "$p")"
    hasnt "$n. ... and no orc part" orc "$(parts_of "$p")"
  done
  eq "$n. ... PRE_PUSH_PG says run" run "$(pg_of)"
  p="$(plan PRE_PUSH_REF=master PRE_PUSH_TIER=full)"
  eq "$n. (control) full by hand -> tier=full" full "$(tier_of "$p")"
  has "$n. (control) ... its api part runs them" api "$(parts_of "$p")"
  hasnt "$n. (control) ... not twice" api-pg "$(parts_of "$p")"
}
pg_case 1 "a migration change" csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql
hasnt "1b. a review push cuts them" api-pg "$(parts_of "$(plan PRE_PUSH_REF=review)")"
eq "1b. ... and says cut" cut "$(pg_of review)"
has "1b. a review-ready run that names the part keeps it" api-pg "$(parts_of "$(plan PRE_PUSH_REF=review PRE_PUSH_REVIEW_PARTS='hygiene api-pg')")"
pg_case 2 "a hub store change" "$API/store/x.go"
pg_case 3 "an auth package change" "$API/auth/x.go"
for c in "orc csi-spl-orc/src/bash/run/x.func.sh" "apiother $API/msg/x.go"; do
  # shellcheck disable=SC2086 # name and path
  lane $c; p="$(plan PRE_PUSH_REF=master PRE_PUSH_TIER=auto)"
  eq "4. ${c%% *}: auto -> tier=fast" fast "$(tier_of "$p")"
  hasnt "4. ${c%% *}: no Postgres tests" api-pg "$(parts_of "$p")"
  eq "4. ${c%% *}: PRE_PUSH_PG says none" none "$(pg_of)"
done
lane orc csi-spl-orc/src/bash/run/x.func.sh
p="$(BASE=no-such-ref plan PRE_PUSH_TIER=auto)"
eq "5. auto + an unknown base ref -> tier=fast" fast "$(tier_of "$p")"
has "5. ... and the Postgres tests, never silently none" api-pg "$(parts_of "$p")"
git -C "$R" checkout -q --orphan nomb; git -C "$R" rm -rqf .
mkdir -p "$R/csi-spl-api/src/go/spool-hub-api/internal/store"; echo z >"$R/csi-spl-api/src/go/spool-hub-api/internal/store/z.go"
git -C "$R" add -A; git -C "$R" commit -qm nomb
_pp_changed "$R" base >/dev/null; eq "5b. no merge base -> _pp_changed rc 1" 1 "$?"
has "5b. a store change, no merge base -> the Postgres tests" api-pg "$(parts_of "$(plan PRE_PUSH_TIER=auto)")"
# 5c. a PATH wrapper fails the one git call whose args hold $PP_FAIL_GIT
REAL_GIT="$(command -v git)"; mkdir -p "$T/fakebin"
printf '#!/usr/bin/env bash\ncase " $* " in *"$PP_FAIL_GIT"*) echo "fatal: forced (test 5c)" >&2; exit 128 ;; esac\nexec %q "$@"\n' \
  "$REAL_GIT" >"$T/fakebin/git"; chmod +x "$T/fakebin/git"
lane orc csi-spl-orc/src/bash/run/x.func.sh
mkdir -p "$R/csi-spl-api/src/go/spool-hub-api/internal/store"; echo s >"$R/csi-spl-api/src/go/spool-hub-api/internal/store/s.go"
git -C "$R" add csi-spl-api/src/go/spool-hub-api/internal/store/s.go
# the one git call _pp_changed makes: the commits going to master
pat="--no-renames base...HEAD "
for po in pipefail nopipefail; do
  rc="$( [[ $po == nopipefail ]] && set +o pipefail
         PATH="$T/fakebin:$PATH" PP_FAIL_GIT="$pat" _pp_changed "$R" base >/dev/null 2>&1; echo $? )"
  eq "5c. git '${pat% }' fails ($po) -> _pp_changed rc 1" 1 "$rc"
done
has "5c. git '${pat% }' fails -> the Postgres tests" api-pg \
  "$(parts_of "$(PATH="$T/fakebin:$PATH" PP_FAIL_GIT="$pat" plan PRE_PUSH_TIER=auto)")"
eq "5c. (control) no forced failure -> _pp_changed rc 0" 0 "$(_pp_changed "$R" base >/dev/null 2>&1; echo $?)"
git -C "$R" reset -q; rm -rf "$R/csi-spl-api"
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

# 12. api-pg over a stub suite (the base has it too, so its re-check there is green)
ST=csi-spl-api/src/bash/tests
git -C "$R" checkout -q base; mkdir -p "$R/$ST"
printf '#!/usr/bin/env bash\n[ "${1:-}" = --have-postgres ] && exit "${STUB_NO_PG:-0}"\nexit 0\n' >"$R/$ST/hub-pg.tst.sh"
cat >"$R/$ST/run-all-tests.sh" <<EOF
#!/usr/bin/env bash
echo "part=\${HUB_SUITE_PART:-all} tier=\${SPL_API_TEST_TIER:-} required=\${HUB_PG_REQUIRED:-}" >>"$T/api.runs"
[ ! -e "\$(dirname "\$0")/../../go/spool-hub-api/internal/store/broken.go" ] || { echo "--- FAIL: TestBrokenStore (0.00s)"; exit 1; }
EOF
git -C "$R" add -A; git -C "$R" commit -qm suite
_pp_part_api() { :; }
# only the postgres check of the real tool list: go, yq and gcc are not under test
eval "_mt_real() $(declare -f _pp_missing_tools | sed 1d)"
_pp_missing_tools() { [[ "$1" != api-pg ]] || _mt_real "$@" | grep '^postgres '; return 0; }
lane pgok "$API/store/fine.go"; : >"$T/api.runs"
run PRE_PUSH_REF=master PRE_PUSH_TIER=auto; eq "12. a sound store change -> rc 0" 0 "$?"
eq "12. ... the suite ran once, only its Postgres half, Postgres required" "part=pg tier=full required=1" "$(cat "$T/api.runs")"
[[ "$(part_line api-pg)" == *" PART api-pg PASS "*" tier=fast ref=master"* ]] && pass "12. ... PART api-pg PASS" || fail "12. line" "$(part_line api-pg)"
lane pgbad "$API/store/broken.go"
run PRE_PUSH_REF=master PRE_PUSH_TIER=auto; eq "12. a broken store test stops the push: rc 1" 1 "$?"
[[ "$(part_line api-pg)" == *" PART api-pg FAIL "* ]] && pass "12. ... PART api-pg FAIL" || fail "12. line" "$(part_line api-pg)"
: >"$T/api.runs"
run PRE_PUSH_REF=master PRE_PUSH_TIER=auto STUB_NO_PG=1; eq "12. no Postgres on the box -> rc 1" 1 "$?"
eq "12. ... the suite never ran" "" "$(cat "$T/api.runs")"
[[ "$(part_line api-pg)" == *" FAIL "*"missing-tool=postgres"* ]] && grep -q 'missing tool: postgres -- .*docker pull' "$T/run.out" \
  && pass "12. ... the line names postgres and the fix" || fail "12. no Postgres" "$(part_line api-pg) $(grep missing "$T/run.out")"

echo "-- check-pre-push-auto-tier.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
