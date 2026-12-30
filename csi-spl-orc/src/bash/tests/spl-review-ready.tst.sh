#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_ready (spec 206 F6, row R04, SPL-7814) on a fixture
# repo in a temp dir. The gate is a fixture (REVIEW_READY_GATE) that plays the
# two parts the row's red control needs: hygiene runs the REAL
# do_check_dist_hygiene (csi-spl-iac, the real 10_ci-quality.yml sweep) over
# the fixture tree; orc on tier fast runs the touched csi-spl-orc/src/bash/tests
# *.tst.sh (the changed area), on tier full every one of them (the whole
# suite). It records each call's PRE_PUSH_REF / TIER / REVIEW_PARTS.
#   1. a clean docs change: PASS, rc 0, one gate call (review ref, tier fast,
#      the cheap parts + every module part, orc included), the self-check line
#      `self-check: <sha> PASS ran: ... | read: ... | log: ...`
#   2. RED CONTROL a planted hygiene literal (built at run time, never in this
#      file): a stub gate that runs no part PASSes it; the action FAILs it,
#      rc 1, read: names distribution-hygiene
#   3. RED CONTROL a planted orc test red: the stub gate PASSes it; the action
#      runs the orc part in its one fast-tier gate call (the changed area,
#      SPL-8239: never a second, full-tier orc call) and FAILs, rc 1
#   4. the brief's C4 list: a named test that passes is run (ran: bash <path>);
#      a named test that fails, or that is not in the tree, FAILs rc 1.
#      hub-pg.tst.sh is never started here (SPL-10075): the gate's api-pg part
#      runs it; with no api-pg in the gate read: says NOT RUN. RED on
#      origin/master c9b464b3b6: the self-check runs the whole of it
#   5. a brief naming PRE_PUSH_TIER=full: still one FAST gate call (SPL-9248;
#      RED on master: tier full, parts all), api-pg among its parts, and
#      ran: carries the gate's PRE_PUSH_PG answer as pg-tests=run
#   6. refusals, rc 2, no gate call: a dirty tree, no change against the
#      base, a tree whose gate has no PRE_PUSH_REF=review (spec 206 R01)
#   7. REVIEW_READY_PLAN=1 prints the plan and calls no gate; an orc change
#      plans no orc=tier-full (SPL-8239)
#   8. while it runs the tree holds its busy marker (SPL-8458, csi-spl-iac
#      lib/bash/funcs/tree-busy.func.sh: "<pid> <start> review-ready
#      self-check", the pid alive), read by the lane rebase tick; gone after
#   9. another repo's tree (SPL-8961, a csi-web lane): a clean csi-web-wui
#      checkout with a change and no csi-spl-iac -> rc 2, no gate call, one
#      line naming the repo and the gate to run instead (csi-web-utl
#      do_check_pre_push_lint). RED CONTROL (old: rc 2 "the gate in <tree>
#      has no PRE_PUSH_REF=review ... rebase onto a master that has it");
#      the same holds with a REVIEW_READY_GATE set (it would cd into a
#      csi-spl-iac that is not there)
#  10. a gate that left parts out after its first FAIL (SPL-9449): they are
#      not in ran:, and read: names each as NOT RUN with the failed part.
#      RED on origin/master 1e8031883: ran: lists them as run
#      With api-pg among them ran: carries no pg-tests= either
#  11. a change over the diff cap (SPL-9672), on a repo with a bare origin and a
#      stub gh that records its calls: a PASS starts one full run of workflow 10
#      on the review branch at HEAD, unless one covers the change or cannot be
#      asked for; RED on origin/master 0dea8a29b: no call, no "CI:" line
#  12. the seed's own command, AGENT_ID and no SPOOL_ROOT (SPL-9486; the default
#      root is a temp one, SPOOL_LIVE_ROOT): the lane's lifetime/brief.md is
#      found and its named tests run; SPOOL_ROOT set wins over the default; no
#      brief there: a WARN line on the terminal, still PASS; no AGENT_ID: no WARN.
#      RED on origin/master d8bff3417: "C4: no brief readable", nothing run
#  RED on master: the action does not exist (every case fails).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
REPO_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export REVIEW_READY_LAST="$T/review-ready-last"  # never the live per-agent record
command -v yq >/dev/null || { echo "FAIL: yq is required (the real hygiene sweep reads the workflow with it)"; exit 1; }

# The fixture gate (see Purpose). Each call: one line in $T/calls.
cat >"$T/gate.sh" <<'G'
#!/usr/bin/env bash
tree="$PRE_PUSH_TREE" p="$PRE_PUSH_REVIEW_PARTS" kept="" rc=0
echo "ref=$PRE_PUSH_REF tier=$PRE_PUSH_TIER parts=$p" >>"$GATE_CALLS"
[[ "$p" == all || " $p " == *" hygiene "* ]] && kept="hygiene"
git -C "$tree" diff --name-only "$PRE_PUSH_BASE...HEAD" | grep -q '^csi-spl-orc/' \
  && [[ "$p" == all || " $p " == *" orc "* ]] && kept+=" orc"
echo "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts=${kept# }"
[[ -z "${PG_SAYS:-}" ]] || echo "PRE_PUSH_PG $PG_SAYS (why)"
if [[ " $kept " == *" hygiene "* ]]; then
  if ( cd "$REAL_IAC" && HYGIENE_TREE="$tree" HYGIENE_WORKFLOW="$REAL_WF" ./run -a do_check_dist_hygiene ) >/dev/null 2>&1
  then echo "  PASS     1s  distribution-hygiene"; else echo "  FAIL     1s  distribution-hygiene"; rc=1; fi
fi
if [[ " $kept " == *" orc "* ]]; then
  o=0; ts=("$tree"/csi-spl-orc/src/bash/tests/*.tst.sh)
  [[ "$PRE_PUSH_TIER" == full ]] || mapfile -t ts < <(git -C "$tree" diff --name-only "$PRE_PUSH_BASE...HEAD" | sed -n "s|^csi-spl-orc/src/bash/tests/.*\.tst\.sh$|$tree/&|p")
  for t in "${ts[@]}"; do bash "$t" >/dev/null 2>&1 || o=1; done
  if (( o )); then echo "  FAIL     2s  csi-spl-orc suite"; rc=1; else echo "  PASS     2s  csi-spl-orc suite"; fi
fi
exit "$rc"
G
printf '#!/usr/bin/env bash\necho "ref=$PRE_PUSH_REF tier=$PRE_PUSH_TIER parts=$PRE_PUSH_REVIEW_PARTS" >>"$GATE_CALLS"\necho "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts="\n' >"$T/stub.sh"

cat >"$T/act" <<'A'
#!/usr/bin/env bash
do_log() { echo "$*"; }
source "$PROJ_PATH/src/bash/run/spl-review-go.func.sh"
source "$PROJ_PATH/src/bash/run/spl-review-ready.func.sh"
do_spl_review_ready
A
chmod +x "$T/act"

R="$T/repo"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@"; }
mkdir -p "$R/csi-spl-iac" "$R/csi-spl-orc/src/bash/tests" "$R/doc"
git -C "$R" init -q -b master
echo keep >"$R/csi-spl-iac/README.md"; echo keep >"$R/doc/README.md"
printf '#!/usr/bin/env bash\nexit 0\n' >"$R/csi-spl-orc/src/bash/tests/named.tst.sh"
g add -A; g commit -qm base
# lane <name>: a branch off master; the caller then adds its commit
lane() { g checkout -q master; g checkout -q -B "$1"; }
commit() { g add -A; g commit -qm "$1"; }
# a valid author summary (spec 208 part 9; its own cases: spl-author-summary-check.tst.sh),
# the tier not cross-checked: no part 10 classifier is read here
printf 'Author-Summary:\n2. Why: SPL-1 fixture\n3. Blast radius: docs-only\n5. Risk tier: low\n' >"$T/summary.md"
run() {  # <gate cmd> [env...]: rc in $rc, output in $out
  local gate="$1"; shift
  : >"$T/calls"
  out="$(env PROJ_PATH="$PROJ_ROOT" REVIEW_READY_TREE="$R" REVIEW_READY_BASE=master \
    REVIEW_READY_SUMMARY="$T/summary.md" AUTHOR_SUMMARY_CLASSIFIER="$T/no-classifier" \
    REVIEW_READY_GATE="$gate" REVIEW_READY_LOG="$T/rr.log" REVIEW_READY_BRIEF="$T/none.md" \
    GATE_CALLS="$T/calls" REAL_IAC="$REPO_ROOT/csi-spl-iac" \
    REAL_WF="$REPO_ROOT/.github/workflows/10_ci-quality.yml" "$@" "$T/act" 2>&1)"; rc=$?
}
GATE="bash $T/gate.sh" STUB="bash $T/stub.sh"

# 1. clean docs change
lane ok; echo "plain words" >"$R/doc/ok.md"; commit ok; sha="$(g rev-parse HEAD)"
run "$GATE"
calls="$(cat "$T/calls")"
# The line writes a log under $HOME as ~/ (a CI runner's temp dir is under it)
lp="$T/rr.log"
# shellcheck disable=SC2088 # a literal ~/ is meant, as in the action
[[ -n "${HOME:-}" && "$lp" == "$HOME"/* ]] && lp="~/${lp#"$HOME"/}"
[[ $rc == 0 && "$out" == *"self-check: $sha PASS ran: do_check_pre_push PRE_PUSH_TIER=fast parts=hygiene | read: gate tier=fast rc 0; C4: no brief"*" | log: $lp"* \
   && "$(wc -l <<<"$calls")" == 1 && "$calls" == "ref=review tier=fast parts=hygiene stale-tree owner-orders commit-links diff-cap lint-* lint-gosec "*" orc orc-features" ]] \
  && pass "1. clean docs change: PASS, one review-ref fast gate call with every module part, the self-check line" \
  || fail "1. rc=$rc calls=$calls out=$out"

# 2. planted hygiene literal
lane hyg; u=y; u+=sg; echo "owner /home/$u/x" >"$R/doc/bad.md"; commit hyg; sha="$(g rev-parse HEAD)"
run "$STUB"
[[ $rc == 0 && "$out" == *"self-check: $sha PASS"* ]] \
  && pass "2. RED CONTROL: a stub gate that runs no part passes the planted hygiene literal" \
  || fail "2. stub: rc=$rc out=$out"
run "$GATE"
[[ $rc == 1 && "$out" == *"self-check: $sha FAIL ran: do_check_pre_push PRE_PUSH_TIER=fast parts=hygiene | read: FAIL gate tier=fast rc 1: distribution-hygiene"* ]] \
  && pass "2. the planted hygiene literal FAILs (the real sweep), rc 1" || fail "2. rc=$rc out=$out"

# 3. planted orc test red
lane orc; printf '#!/usr/bin/env bash\nexit 1\n' >"$R/csi-spl-orc/src/bash/tests/planted.tst.sh"; commit orc; sha="$(g rev-parse HEAD)"
run "$STUB"
[[ $rc == 0 && "$out" == *"self-check: $sha PASS"* ]] \
  && pass "3. RED CONTROL: a stub gate passes the planted orc test red" || fail "3. stub: rc=$rc out=$out"
run "$GATE"
calls="$(cat "$T/calls")"
[[ $rc == 1 && "$(wc -l <<<"$calls")" == 1 && "$calls" == "ref=review tier=fast parts="*" orc orc-features" && "$calls" != *"tier=full"* \
   && "$out" == *"self-check: $sha FAIL ran: do_check_pre_push PRE_PUSH_TIER=fast parts=hygiene,orc | read: FAIL gate tier=fast rc 1: csi-spl-orc suite"* ]] \
  && pass "3. an orc change runs the orc part on tier fast only (the changed area, no full-suite call): the planted red FAILs, rc 1" \
  || fail "3. rc=$rc calls=$calls out=$out"

# 10. the gate stopped its slot parts after a FAIL
cat >"$T/stop.sh" <<'G'
#!/usr/bin/env bash
echo "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts=hygiene iac iac-cross orc"
echo "  PASS     1s  distribution-hygiene"
echo "  FAIL     2s  csi-spl-iac suite"
echo "  NRUN     0s  iac cross tests (NOT RUN: stopped after FAIL iac)"
echo "  NRUN     0s  csi-spl-orc suite (NOT RUN: stopped after FAIL iac)"
echo "PRE_PUSH_NOT_RUN parts=iac-cross,orc after=iac"
exit 1
G
run "bash $T/stop.sh"
line="$(grep '^.*self-check: ' <<<"$out")"
[[ $rc == 1 && "$line" == *" FAIL ran: do_check_pre_push PRE_PUSH_TIER=fast parts=hygiene,iac | read: "* ]] \
  && pass "10. the left-out parts are not in ran:, rc 1" || fail "10. rc=$rc line=$line"
[[ "$line" == *"NOT RUN iac-cross: stopped after FAIL iac; NOT RUN orc: stopped after FAIL iac; FAIL gate tier=fast rc 1: csi-spl-iac suite"* ]] \
  && pass "10. read: names each left-out part and the FAIL" || fail "10. line=$line"
[[ "$out" == *"  NRUN     0s  csi-spl-orc suite"* ]] && pass "10. the NRUN summary lines are printed" || fail "10. out=$out"
# ...and pg-tests= comes from the plan: gone with api-pg, kept when it ran
cat >"$T/stop-pg.sh" <<'G'
#!/usr/bin/env bash
echo "PRE_PUSH_PG run (a store change)"
echo "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts=hygiene api api-pg orc"
echo "  FAIL     2s  csi-spl-api suite"
echo "PRE_PUSH_NOT_RUN parts=$LEFT after=api"
exit 1
G
run "bash $T/stop-pg.sh" LEFT=api-pg,orc
[[ $rc == 1 && "$out" == *" parts=hygiene,api | read: "*"NOT RUN api-pg: stopped after FAIL api"* && "$out" != *pg-tests=* ]] \
  && pass "10. api-pg left out: no pg-tests= in ran:" || fail "10. pg left out: rc=$rc out=$out"
run "bash $T/stop-pg.sh" LEFT=orc
[[ $rc == 1 && "$out" == *" parts=hygiene,api,api-pg pg-tests=run | read: "* ]] \
  && pass "10. api-pg not left out: pg-tests=run stays" || fail "10. pg ran: rc=$rc out=$out"

# 4. the brief's C4 list
lane c4; echo "c4" >"$R/doc/c4.md"; commit c4; sha="$(g rev-parse HEAD)"
printf '# Lane brief\n\n## Do\n1. Run `named.tst.sh` before the review.\n' >"$T/b-ok.md"
printf '# Lane brief\n\n## Do\n1. Run `named.tst.sh` and `absent.tst.sh`.\n' >"$T/b-absent.md"
run "$GATE" REVIEW_READY_BRIEF="$T/b-ok.md"
[[ $rc == 0 && "$out" == *"self-check: $sha PASS ran: do_check_pre_push PRE_PUSH_TIER=fast parts=hygiene ; bash csi-spl-orc/src/bash/tests/named.tst.sh | read: gate tier=fast rc 0; named.tst.sh rc 0 |"* ]] \
  && pass "4. a brief-named test is run and named in ran:" || fail "4. ok: rc=$rc out=$out"
run "$GATE" REVIEW_READY_BRIEF="$T/b-absent.md"
[[ $rc == 1 && "$out" == *"self-check: $sha FAIL "*"FAIL absent.tst.sh: no such file in the tree"* ]] \
  && pass "4. a brief-named test missing from the tree FAILs, rc 1" || fail "4. absent: rc=$rc out=$out"
lane c4red; printf '#!/usr/bin/env bash\nexit 1\n' >"$R/csi-spl-orc/src/bash/tests/named.tst.sh"; commit c4red
run "$GATE" REVIEW_READY_BRIEF="$T/b-ok.md"
[[ $rc == 1 && "$out" == *"FAIL named.tst.sh rc 1"* ]] \
  && pass "4. a brief-named test that fails FAILs, rc 1" || fail "4. red: rc=$rc out=$out"
lane c4pg; printf '#!/usr/bin/env bash\necho started >>"%s"\n' "$T/hub-pg.started" >"$R/csi-spl-orc/src/bash/tests/hub-pg.tst.sh"; commit c4pg
printf '# Lane brief\n\n## Do\n1. Run one group of `hub-pg.tst.sh` and `named.tst.sh`.\n' >"$T/b-pg.md"
printf '#!/usr/bin/env bash\necho "PRE_PUSH_PG run (a store change)"\necho "PRE_PUSH_PLAN mode=fast tier=fast parts=hygiene api api-pg orc"\n' >"$T/pg.sh"
run "bash $T/pg.sh" REVIEW_READY_BRIEF="$T/b-pg.md"
[[ $rc == 0 && ! -e "$T/hub-pg.started" && "$out" == *"; hub-pg.tst.sh: left to the gate's api-pg part, its result is the gate's; named.tst.sh rc 0 |"* && "$out" != *"bash csi-spl-orc/src/bash/tests/hub-pg.tst.sh"* ]] \
  && pass "4. a brief naming hub-pg.tst.sh starts no run of it: the gate's api-pg part has it" || fail "4. pg: rc=$rc started=$(ls "$T/hub-pg.started" 2>&1) out=$out"
rm -f "$T/hub-pg.started"
run "$STUB" REVIEW_READY_BRIEF="$T/b-pg.md"
[[ $rc == 0 && ! -e "$T/hub-pg.started" && "$out" == *"NOT RUN hub-pg.tst.sh: the gate ran no api-pg part for this change; named.tst.sh rc 0 |"* && "$out" != *"hub-pg.tst.sh rc 0"* ]] \
  && pass "4. ... and with no api-pg part in the gate, read: says NOT RUN" || fail "4. no pg: rc=$rc started=$(ls "$T/hub-pg.started" 2>&1) out=$out"

# 5. an older brief asks for the full tier
g checkout -q c4; printf '# Lane brief\n\n## Do\n1. Run `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.\n' >"$T/b-full.md"
run "$GATE" REVIEW_READY_BRIEF="$T/b-full.md" PG_SAYS=run
calls="$(cat "$T/calls")"
[[ $rc == 0 && "$(wc -l <<<"$calls")" == 1 && "$calls" == "ref=review tier=fast parts="*" api api-pg "* && "$out" == *"PASS ran: do_check_pre_push PRE_PUSH_TIER=fast parts=hygiene pg-tests=run |"* ]] \
  && pass "5. a brief naming PRE_PUSH_TIER=full: one fast gate call with api-pg, ran: says pg-tests=run" \
  || fail "5. rc=$rc calls=$calls out=$out"

# 6. refusals
g checkout -q ok; echo dirty >>"$R/doc/ok.md"
run "$GATE"
[[ $rc == 2 && ! -s "$T/calls" && "$out" == *"uncommitted changes"* ]] && pass "6. a dirty tree is refused, rc 2" || fail "6. dirty: rc=$rc out=$out"
g checkout -q -- doc/ok.md; g checkout -q master
run "$GATE"
[[ $rc == 2 && ! -s "$T/calls" && "$out" == *"nothing to review"* ]] && pass "6. no change against the base is refused, rc 2" || fail "6. none: rc=$rc out=$out"
g checkout -q ok
run ""
[[ $rc == 2 && ! -s "$T/calls" && "$out" == *"no PRE_PUSH_REF=review (spec 206 R01, SPL-7810)"* ]] \
  && pass "6. a gate with no review ref is refused, rc 2, never run whole" || fail "6. no R01: rc=$rc out=$out"

# 7. plan only
g checkout -q orc
run "$GATE" REVIEW_READY_PLAN=1
[[ $rc == 0 && ! -s "$T/calls" && "$out" == *"REVIEW_READY_PLAN sha=$(g rev-parse HEAD) base=master gate=tier-fast c4=none brief=none"* \
   && "$out" != *"orc=tier-full"* ]] \
  && pass "7. REVIEW_READY_PLAN=1 prints the plan, calls no gate, an orc change plans no orc=tier-full" || fail "7. rc=$rc out=$out"

# 8. the busy marker (the stub gate reads it while the action runs)
printf '#!/usr/bin/env bash\ncat "$(git -C "$PRE_PUSH_TREE" rev-parse --absolute-git-dir)"/spl-busy/[0-9]* >"$GATE_CALLS.busy" 2>/dev/null\nfor p in $(cut -d" " -f1 "$GATE_CALLS.busy"); do kill -0 "$p" 2>/dev/null && echo "$p" >>"$GATE_CALLS.alive"; done\necho "PRE_PUSH_PLAN mode=fast tier=$PRE_PUSH_TIER parts="\n' >"$T/busy.sh"
g checkout -q ok
rm -f "$T/calls.busy" "$T/calls.alive"
run "bash $T/busy.sh"
busy="$(cat "$T/calls.busy" 2>/dev/null)"
[[ $rc == 0 && "$busy" =~ ^[0-9]+\ [0-9]+\ review-ready\ self-check$ && "$(cat "$T/calls.alive" 2>/dev/null)" == "${busy%% *}" ]] \
  && pass "8. while it runs, the tree holds its live review-ready busy marker" || fail "8. rc=$rc busy='$busy' out=$out"
left="$(find "$(git -C "$R" rev-parse --absolute-git-dir)/spl-busy" -type f 2>/dev/null)"
[[ -z "$left" ]] && pass "8. ... and no marker is left after it" || fail "8. left: $left"

# 9. another repo's tree (a csi-web lane)
W="$T/csi-web/csi-web-wui"; mkdir -p "$W/src" "$T/csi-web/csi-web-utl"
gw() { git -C "$W" -c user.name=t -c user.email=t@example.com "$@"; }
git -C "$W" init -q -b master; git -C "$W" remote add origin "https://example.com/org/csi-web-wui.git"
echo a >"$W/src/a.js"; gw add -A; gw commit -qm base; gw checkout -qb lane; echo b >"$W/src/a.js"; gw commit -qam lane
for gate in "" "$GATE"; do
  run "$gate" REVIEW_READY_TREE="$W"
  [[ $rc == 2 && ! -s "$T/calls" && "$out" == *"FATAL review-ready: $W is repo csi-web-wui, not csi-spl (no csi-spl-iac)"* \
     && "$out" == *"cd $T/csi-web/csi-web-utl && ./run -a do_check_pre_push_lint"* && "$out" != *PRE_PUSH_REF* && "$(grep -c . <<<"$out")" == 1 ]] \
    && pass "9. RED CONTROL: a csi-web tree (gate '${gate:-default}') is refused, rc 2, one line naming the repo and its own gate" \
    || fail "9. csi-web gate='$gate': rc=$rc out=$out"
done

# 11. the CI run of a change over the diff cap
C="$T/ci"; export GHD="$T/gh" GH_RUN_STUB="$TEST_DIR/gh-run-stub.sh"; mkdir -p "$GHD" "$T/bin"
gc() { git -C "$C" -c user.name=t -c user.email=t@example.com "$@"; }
cat >"$T/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$GHD/calls"; [[ "${GH_DOWN:-}" != all ]] || exit 1
if [[ "$1 $2" == "workflow run" ]]; then
  [[ -z "${GH_DOWN:-}" ]] || exit 1
  echo "T9 99 queued - $GH_HEAD" >>"$GHD/runs"; exit 0
fi
id="$*" id="${id#*actions/runs/}"; id="${id%%[!0-9]*}"
[[ -z "$id" ]] || exec bash "$GH_RUN_STUB" "$GHD/$id" "$@"
jq -Rn --arg v "${6#*=}" '{workflow_runs: [inputs | split(" ") | {run_started_at: .[0], id: .[1], status: .[2],
  conclusion: (if .[3] == "-" then null else .[3] end), head_sha: .[4]} | select($v == .head_sha or ($v | startswith("review/")))]}' <"$GHD/runs" | jq -r "${10}"
SH
chmod +x "$T/bin/gh"
git init -q --bare "$T/o"; git init -q -b master "$C"; gc remote add origin "$T/o"
mkdir -p "$C/csi-spl-iac" "$C/csi-spl-cnf/csi-spl"; echo 'env: {prepush: {diff_cap_lines: 200}}' >"$C/csi-spl-cnf/csi-spl/all.env.yaml"; echo keep >"$C/csi-spl-iac/README.md"
gc add -A; gc commit -qm base; gc push -q origin master
big() { gc checkout -q -B "$1" origin/master; seq "$2" >"$C/csi-spl-iac/$1.sh"; gc add -A; gc commit -qm "$1"; gc push -q origin "HEAD:review/$1"; }
runs() { : >"$GHD/runs"; [[ -z "${1:-}" ]] || echo "T1 $*" >"$GHD/runs"; }
ci() {  # <case> <dispatches> <rc> <text in the line> [env...]
  local name="$1" n="$2" want="$3" text="$4" got; shift 4; : >"$GHD/calls"
  run "${CI_GATE:-$STUB}" REVIEW_READY_TREE="$C" REVIEW_READY_BASE=origin/master REVIEW_READY_CI_NAP=0 GH_HEAD="$(gc rev-parse HEAD)" PATH="$T/bin:$PATH" "$@"
  got="$(grep -c '^workflow run' "$GHD/calls")"
  if [[ $rc == "$want" && "$got" == "$n" && ( ( -z "$text" && "$out" != *"CI: "* ) || ( -n "$text" && "$out" == *"review-ready: CI: "*"$text"* && "$out" == *"self-check: "*" | read: "*"; CI: "*"$text"*" | log: "* ) ) ]]
  then pass "11. $name"; else fail "11. $name: rc=$rc dispatches=$got out=$out calls=$(cat "$GHD/calls")"; fi
}
big over 210; h="$(gc rev-parse HEAD)"
runs; ci "over the cap, no run: one is started" 1 0 "started on review/over, run 99"
[[ "$(grep '^workflow run' "$GHD/calls")" == "workflow run 10_ci-quality.yml --ref review/over -f runner=\"ubuntu-latest\"" ]] \
  && pass "11. ... on its branch, a full one: no express_base" || fail "11. dispatch: $(cat "$GHD/calls")"
runs 7 queued - "$h"; ci "a queued run: none" 0 0 "run 7 is on this change already"
runs 7 in_progress - "$h"; ci "a running run: none" 0 0 "run 7 is on this change already"
runs 6 completed failure "$h"; ci "a red run: one" 1 0 "started on review/over"
runs 6 completed failure "$h"; echo "T2 7 in_progress - $h" >>"$GHD/runs"
ci "a red run and a newer one still going: none" 0 0 "run 7 is on this change already"
printf '%s\n' "hub: gofmt" "hub: Postgres gate" "hub: live tests" "wui: unit tests" "wui: browser e2e" "iac: tfvars" "orc: hermetic action" "orc: feature" "orc: delivery-graph" "rust: spl-cmd-guard" "cnf: conf-validator" \
  | jq -Rn --arg h "$h" '{headSha: $h, status: "completed", conclusion: "success", jobs: [inputs | {name: ., databaseId: input_line_number, status: "completed", conclusion: "success"}]}' >"$GHD/8"
runs 8 completed success "$h"; ci "a green run: none" 0 0 "CI run 8 is green"
runs 5 completed success "$(gc rev-parse origin/master)"; ci "a run on other commits: one" 1 0 "started on review/over"
runs; ci "GitHub refuses the dispatch: still PASS" 1 0 "GitHub did not take it; type: gh workflow run 10_ci-quality.yml --ref review/over " GH_DOWN=dispatch
ci "GitHub not reached: still PASS" 0 0 "GitHub not reached; type: gh workflow run" GH_DOWN=all
CI_GATE=false ci "a FAILed self-check: none" 0 1 ""
ci "the switch, env" 0 0 "" REVIEW_READY_CI=off
echo 'env: {box: {review_standing: {ready_starts_ci: false}}}' >"$T/off.yaml"; ci "the switch, cnf" 0 0 "" REVIEW_STANDING_CNF="$T/off.yaml"
ci "REVIEW_READY_PLAN=1: none" 0 0 "" REVIEW_READY_PLAN=1
echo more >"$C/csi-spl-iac/fix.sh"; gc add -A; gc commit -qm fix
ci "HEAD past its review branch: none" 0 0 "no origin review/ branch is at $(gc rev-parse --short=12 HEAD)"
gc push -q origin HEAD:review/over; echo "$h $C" >"$REVIEW_READY_LAST"; ci "a re-review: a small fix of a change over the cap: one" 1 0 "started on review/over" REVIEW_READY_FIX_ONLY=on
[[ "$out" == *"re-review: the fix only"* ]] && pass "11. ... and it was a fix-only run" || fail "11. not fix-only: $out"
runs; big at 200; ci "at the cap" 0 0 ""
[[ ! -s "$GHD/calls" ]] && pass "11. ... GitHub is not asked" || fail "11. at the cap: $(cat "$GHD/calls")"

# 12. the brief under the default root, as the seed runs it
seed() { run "$GATE" REVIEW_READY_BRIEF="" SPOOL_ROOT="" SPOOL_LIVE_ROOT="$T/live" AGENT_ID=c-000 LANE_PHASE_OFF=1 "$@"; }
warn="review-ready: WARN: the brief of c-000 is not readable at"
mkdir -p "$T/live/c-000/lifetime" "$T/set/c-000/lifetime"
cp "$T/b-ok.md" "$T/live/c-000/lifetime/brief.md"; cp "$T/b-absent.md" "$T/set/c-000/lifetime/brief.md"
g checkout -q c4; sha="$(g rev-parse HEAD)"
seed
[[ $rc == 0 && "$out" == *"self-check: $sha PASS ran: "*" ; bash csi-spl-orc/src/bash/tests/named.tst.sh | read: "*"named.tst.sh rc 0 |"* && "$out" != *"WARN: the brief"* ]] \
  && pass "12. AGENT_ID and no SPOOL_ROOT: the brief under the default root is read, its named test run" || fail "12. default root: rc=$rc out=$out"
g checkout -q c4red; seed
[[ $rc == 1 && "$out" == *"FAIL named.tst.sh rc 1"* ]] \
  && pass "12. ... and a red one FAILs the self-check, rc 1" || fail "12. default root, red: rc=$rc out=$out"
g checkout -q c4; seed SPOOL_ROOT="$T/set"
[[ $rc == 1 && "$out" == *"FAIL absent.tst.sh: no such file in the tree"* ]] \
  && pass "12. SPOOL_ROOT set: the brief under it is read, not the default one" || fail "12. SPOOL_ROOT: rc=$rc out=$out"
rm "$T/live/c-000/lifetime/brief.md"; seed
[[ $rc == 0 && "$(grep -c "^$warn $T/live/c-000/lifetime/brief.md: the tests it names were NOT run" <<<"$out")" == 1 \
   && "$out" == *"self-check: $sha PASS "*"C4: no brief readable at $T/live/c-000/lifetime/brief.md"* ]] \
  && pass "12. no brief there: one plain WARN line, still PASS" || fail "12. no brief: rc=$rc out=$out"
seed AGENT_ID=
[[ $rc == 0 && "$out" == *"C4: no brief readable at (no REVIEW_READY_BRIEF or AGENT_ID)"* && "$out" != *"WARN: the brief"* ]] \
  && pass "12. no AGENT_ID: no lane, no WARN" || fail "12. no AGENT_ID: rc=$rc out=$out"

echo
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
