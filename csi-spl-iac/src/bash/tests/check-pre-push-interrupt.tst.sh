#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a gate run stopped by a signal, or one whose orc part goes red, ends
#          with a verdict on stdout AND in pre-push.log (SPL-6213). Two
#          PRE_PUSH_TIER=full runs on sat (n=2, 2026-11-21) ended right after
#          the orc suite's `--- sum over 701 files` line with no PART line, no
#          later part and no summary: the author's pane rotation signalled the
#          gate, bash ran the INT/TERM/HUP trap once the orc suite returned, and
#          the trap cleaned up and exited without a word.
#   A fixture repo, a stub orc runner that waits for a go file, and the real
#   do_check_pre_push with two planned parts, orc then a stub api.
#     1. TERM while the orc part runs -> rc 143; stdout `PART orc INTERRUPTED
#        (signal TERM)`; log PART orc INTERRUPTED, PART api SKIP-interrupted,
#        PART tree INTERRUPTED part=orc; the FATAL line; the api part never
#        runs; the pidfile is gone
#     2. HUP the same -> rc 129, the same lines with HUP
#     3. no signal, orc red on the tree and green on the base -> PART orc FAIL,
#        PART api NOT-RUN (a gate slot part after a FAIL, SPL-9449), the
#        summary, one FATAL verdict, rc 1, no INTERRUPTED line
#     4. a slow tee (it writes only once its input has ended, and then waits)
#        and a second signal meanwhile: the gate ends after tee, rc 143, its
#        last lines are in the output (SPL-10288; red once in CI, n=1)
#     5. an orphan of the part holds the output pipe: the gate still ends, by
#        PRE_PUSH_ORPHAN_GRACE, while the orphan runs
#     6. TERM before the part itself runs (no tee yet): rc 143, the same line
#   Red control: PP_FUNC_FROM=<check-pre-push.func.sh before SPL-6213> runs the
#   cases on that file: 1 and 2 FAIL (no line after the suite's own). Before
#   SPL-9449 (origin/master 1e8031883) case 3 FAILs: the api part runs.
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
unset PRE_PUSH_REF PRE_PUSH_REVIEW_PARTS PRE_PUSH_SLOT_PARTS 2>/dev/null || true  # SPL-8097: a review run (PRE_PUSH_REF=review) must not cut the parts these cases plan
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC="$PROJ_ROOT/src/bash/run/check-pre-push.func.sh"

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }
has() { grep -qE -- "$2" "$3" && pass "$1" || fail "$1" "no /$2/ in $(basename "$3"): $(cat "$3")"; }
hasnt() { grep -qE -- "$2" "$3" && fail "$1" "/$2/ in $(basename "$3")" || pass "$1"; }

T=$(mktemp -d); gp="" op=""
cleanup() { [[ -n "$gp" ]] && kill -KILL "$gp" 2>/dev/null; [[ -n "$op" ]] && kill "$op" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
# the red control: the old gate file, with the run dir it sources around it
if [[ -n "${PP_FUNC_FROM:-}" ]]; then
  cp -r "$PROJ_ROOT/src/bash/run" "$T/run"; cp "$PP_FUNC_FROM" "$T/run/check-pre-push.func.sh"
  FUNC="$T/run/check-pre-push.func.sh"
fi

# The fixture: the base commit has a stub orc runner that passes; HEAD adds
# `red`, which makes it fail b.tst.sh. The runner waits for $STUB_GO.
R="$T/repo"; mkdir -p "$R/csi-spl-orc/src/bash/tests" "$R/csi-spl-iac/src/bash/tests"
cat >"$R/csi-spl-orc/src/bash/tests/run-all-tests.sh" <<'E2'
echo "orc stub: start"
[[ -z "${STUB_ORPHAN:-}" ]] || { setsid sleep 120 & echo $! >"$STUB_ORPHAN"; }
: >"$STUB_STARTED"
i=0; while [[ ! -e "$STUB_GO" && $i -lt 300 ]]; do sleep 0.1; i=$((i + 1)); done
[[ -e red ]] || { echo "=== 2/2 test files passed"; exit 0; }
echo "FAILED: b.tst.sh"; echo "=== 1/2 test files passed"; echo "--- sum over 2 files: wall 3 s"; exit 1
E2
echo 'echo cleancode-ok' >"$R/csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh"
g() { git -C "$R" -c user.name=t -c user.email=t@t "$@"; }
g init -q; g add -A; g commit -qm base; : >"$R/red"; g add red; g commit -qm red

cat >"$T/run.sh" <<E3
set -uo pipefail
do_log() { echo "\$*"; }
. "$FUNC"
_pp_plan_parts() { all="orc api"; parts="orc api"; changed=""; lint=""; }
_pp_part_api() { echo "api stub ran"; }
_pp_missing_tools() { [[ -z "\${STUB_EARLY:-}" || -z "\${_PP_CUR:-}" ]] || kill -TERM "\$\$"; }  # the stub parts need no go or pnpm: the gate's own run of this file has none on PATH
_pp_budgets_load() { :; }; _pp_b_default=60
export PRE_PUSH_TREE="$R" PRE_PUSH_TIER=full PRE_PUSH_MODE=full PRE_PUSH_LINT=0 PRE_PUSH_BASE=HEAD~1
export PRE_PUSH_LOG="$T/pre-push.log" PRE_PUSH_CACHE="$T/green" PRE_PUSH_PIDFILE="$T/pid"
do_check_pre_push
E3
mkdir "$T/bin"
cat >"$T/bin/tee" <<E4
#!/usr/bin/env bash
d="\$(cat)"; : >"$T/eof"; sleep 2
printf '%s\n' "\$d" | "$(command -v tee)" "\$@"
E4
chmod +x "$T/bin/tee"
export STUB_STARTED="$T/started" STUB_GO="$T/go"

# One gate run; <sig> is sent once the orc stub has started ("none": not sent).
gate() {  # <sig> [second sig] -> sets rc; $T/out, $T/pre-push.log
  local i=0
  rm -f "$T/started" "$T/go" "$T/eof" "$T/pre-push.log" "$T/green"
  bash "$T/run.sh" >"$T/out" 2>&1 </dev/null &
  gp=$!
  while [[ ! -e "$T/started" && $i -lt 300 ]] && kill -0 "$gp" 2>/dev/null; do sleep 0.1; i=$((i + 1)); done
  # kill returns with the signal pending at the gate; bash runs its trap once
  # the orc suite (waiting on the go file) returns
  [[ "$1" != none ]] && kill -s "$1" "$gp"
  : >"$T/go"
  if [[ -n "${2:-}" ]]; then  # the second signal, once the slow tee has all its input
    i=0; while [[ ! -e "$T/eof" && $i -lt 300 ]]; do sleep 0.1; i=$((i + 1)); done
    kill -s "$2" "$gp" 2>/dev/null
  fi
  rc=0; wait "$gp" || rc=$?; gp=""
  touch "$T/pre-push.log"
}

for sig in TERM HUP; do
  n=1; want=143; [[ "$sig" == HUP ]] && { n=2; want=129; }
  gate "$sig"
  [[ "$rc" -eq "$want" ]] && pass "$n. $sig: rc $want" || fail "$n. $sig: rc $want" "rc=$rc"
  has "$n. $sig: stdout PART orc INTERRUPTED" "^PART orc INTERRUPTED \(signal $sig\)$" "$T/out"
  has "$n. $sig: log PART orc INTERRUPTED" " PART orc INTERRUPTED [0-9]+s .* signal=$sig$" "$T/pre-push.log"
  has "$n. $sig: log PART api SKIP-interrupted" " PART api SKIP-interrupted 0s .* signal=$sig$" "$T/pre-push.log"
  has "$n. $sig: log overall tree INTERRUPTED" " PART tree INTERRUPTED [0-9]+s .* signal=$sig part=orc$" "$T/pre-push.log"
  has "$n. $sig: one FATAL INTERRUPTED verdict" "^FATAL pre-push: INTERRUPTED \(signal $sig\) in part orc" "$T/out"
  hasnt "$n. $sig: the api part never runs" "api stub ran" "$T/out"
  [[ ! -e "$T/pid" ]] && pass "$n. $sig: the pidfile is dropped" || fail "$n. $sig: the pidfile is dropped" "$(cat "$T/pid")"
done

gate none
[[ "$rc" -eq 1 ]] && pass "3. orc red, no signal: rc 1" || fail "3. orc red, no signal: rc 1" "rc=$rc"
has "3. log PART orc FAIL (new on the tree)" " PART orc FAIL [0-9]+s .*trunk=[0-9a-f]+-green" "$T/pre-push.log"
hasnt "3. the api part (a gate slot part) does not start after the FAIL (SPL-9449)" "^api stub ran$" "$T/out"
has "3. log PART api NOT-RUN" " PART api NOT-RUN 0s .* stopped-after-FAIL=orc$" "$T/pre-push.log"
has "3. the summary is printed" "pre-push summary \(mode=full tier=full\)" "$T/out"
has "3. one overall FATAL verdict" "^FATAL pre-push: 1 part\(s\) FAILED" "$T/out"
hasnt "3. no INTERRUPTED line" "INTERRUPTED" "$T/pre-push.log"

ended() { [[ "$rc" -eq 143 ]] && pass "$1: rc 143" || fail "$1: rc 143" "rc=$rc"; }
PATH="$T/bin:$PATH" PRE_PUSH_ORPHAN_GRACE=30 gate TERM HUP
ended "4. slow tee, HUP while it drains"
has "4. slow tee: PART orc INTERRUPTED is out when the gate ends" "^PART orc INTERRUPTED \(signal TERM\)$" "$T/out"
has "4. slow tee: so is the FATAL verdict" "^FATAL pre-push: INTERRUPTED \(signal TERM\) in part orc" "$T/out"

STUB_ORPHAN="$T/orphan" PRE_PUSH_ORPHAN_GRACE=1 gate TERM; op="$(cat "$T/orphan")"
ended "5. an orphan holds the pipe"
kill -0 "$op" 2>/dev/null && pass "5. the gate ended before the orphan" || fail "5. the gate ended before the orphan" "pid '$op' is gone"
has "5. PART orc INTERRUPTED" "^PART orc INTERRUPTED \(signal TERM\)$" "$T/out"

STUB_EARLY=1 gate none
ended "6. TERM before the part runs"
has "6. PART orc INTERRUPTED" "^PART orc INTERRUPTED \(signal TERM\)$" "$T/out"
hasnt "6. the part never ran" "orc stub: start" "$T/out"

echo ""
[[ "$fails" -eq 0 ]] && { echo "ALL PASSED"; exit 0; }
echo "$fails FAILED"; exit 1
