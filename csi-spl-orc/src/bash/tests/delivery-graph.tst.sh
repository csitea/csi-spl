#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the orc wrapper of the delivery-graph module (spec 211 section 3.4).
#          The module's own tests (pytest at 100% branch coverage, ruff, mypy,
#          the DOT drift check) run in its container and in the wf 10 job
#          `delivery-graph`; this file checks what joins the module to orc:
#          1. the module's files: lib/python/delivery-graph/{pyproject.toml,
#             poetry.lock, poetry.toml, README.md}, delivery_graph/{state.py,
#             graph.py, risk.py, runners.py, export_dot.py, delivery_flow.dot}
#             and tests/test_graph_transitions.py are there; the lock pins
#             langgraph; pytest fails under 100% (fail_under = 100)
#          2. docker-compose-tf-infra.yaml: service delivery-graph next to
#             conf-validator, its Dockerfile (src/docker/delivery-graph/
#             Dockerfile, with graphviz), the named volume delivery-graph-venv
#             on the module's .venv; no credential dir and no GITHUB_TOKEN
#          3. src/make/delivery-graph.func.mk: the three targets, the 100%
#             branch coverage flag, ruff, ruff format --check, mypy, dot -Tsvg
#          4. wf 10 job delivery-graph: graphviz, the poetry lock install,
#             --cov-fail-under=100, the export and `git diff --exit-code` on
#             delivery_flow.dot from the repo root (the job's working dir is
#             the module: a relative pathspec there matches nothing and passes),
#             dot -Tsvg
#          5. docker-init-delivery-graph.sh, with stubs for poetry and sleep:
#             a poetry failure exits before the keep-alive (FATAL, no marker);
#             a success writes .venv/.installed = sha256 of poetry.lock; a
#             second start with the same lock does not install again; a new
#             lock installs again
#          7. AGENTS_WORKFLOW.md (spec 211 section 2, SPL-8661), host side,
#             no container: its version line names the GRAPH_VERSION of
#             delivery_flow.dot and its ```dot block is delivery_flow.dot byte
#             for byte; the table and the rest are pytest's (the container
#             part, wf 10). CONTROL: a hand edit of the dot block fails.
#          8. the actions do_delivery_graph_export / do_delivery_graph_check,
#             with docker and make stubs: a container that does not run is
#             refused before make; each runs its own make target in it; a
#             make failure is rc != 0 with a FAIL line.
#          9. SPL-9425: do_delivery_graph_check with no CON_DELIVERY_GRAPH
#             (docker and make stubs): the default container runs -> checked
#             in it, nothing started or removed; it does not -> the check
#             starts its own under its own prefix, checks, and removes it and
#             its volumes, also when the start or the check fails or the run is
#             killed; a leftover of a killed run goes first; an image not built
#             from this tree says it takes minutes; two runs take turns.
#          6. the container part: when the container CON_DELIVERY_GRAPH
#             (default con-csi-csi-spl-delivery-graph) runs, make
#             do-delivery-graph-test and do-delivery-graph-export-dot pass in
#             it and leave delivery_flow.dot unchanged. When it does not run
#             a NOTE line says so (not SKIP: orc CI fails on an unlisted SKIP,
#             and the wf 10 job delivery-graph runs these checks there), and
#             FAIL with DELIVERY_GRAPH_REQUIRE=1.
#          CONTROLS: a compose file without the service, a make file without
#          --cov-fail-under=100 and a workflow without the drift check fail
#          the same checks; ORC_PROJ_PATH unset stops the init.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
ORC=$(cd "$TEST_DIR/../../.." && pwd)
REPO=$(cd "$ORC/.." && pwd)
MOD="$ORC/lib/python/delivery-graph"
COMPOSE="$ORC/src/docker/docker-compose-tf-infra.yaml"
MK="$ORC/src/make/delivery-graph.func.mk"
WF="$REPO/.github/workflows/10_ci-quality.yml"
INIT="$ORC/src/bash/scripts/docker-init-delivery-graph.sh"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# --- 1. the module's files ---------------------------------------------------
for f in pyproject.toml poetry.lock poetry.toml README.md \
  delivery_graph/__init__.py delivery_graph/state.py delivery_graph/graph.py \
  delivery_graph/risk.py delivery_graph/runners.py delivery_graph/export_dot.py \
  delivery_graph/delivery_flow.dot delivery_graph/adhoc_flow.dot \
  delivery_graph/protocol.py delivery_graph/checkpointer.py \
  tests/test_checkpointer.py tests/checkpoint_worker.py \
  delivery_graph/land_train.py tests/test_land_train.py tests/test_land_train_e2e.py \
  delivery_graph/workflow_md.py tests/test_graph_transitions.py \
  tests/test_export_dot.py tests/test_workflow_md.py tests/test_units.py \
  tests/conftest.py; do
  [[ -f "$MOD/$f" ]] && pass "module file $f" || fail "module file $f is missing"
done
grep -q '^name = "langgraph"$' "$MOD/poetry.lock" && pass "poetry.lock pins langgraph" \
  || fail "poetry.lock has no langgraph"
grep -q '^fail_under = 100$' "$MOD/pyproject.toml" && pass "pyproject: fail_under = 100" \
  || fail "pyproject: no fail_under = 100"
first_line=$(sed -n 1p "$MOD/delivery_graph/delivery_flow.dot")
grep -qE '^// graph_version: v[0-9]+\.[0-9]+\.[0-9]+$' <<<"$first_line" \
  && pass "delivery_flow.dot opens with its graph_version" \
  || fail "delivery_flow.dot: no graph_version first line"

# --- 2. compose ---------------------------------------------------------------
# service_block <compose file> <service>: the lines of that service
service_block() {
  awk -v s="  $2:" '$0 == s {on=1; print; next} on && /^  [a-z#]/ && $0 !~ /^    / {exit} on {print}' "$1"
}
check_compose() {  # <compose file> -> rc 0 when every compose check holds
  local f=$1 block ok=0
  block=$(service_block "$f" delivery-graph)
  [[ -n "$block" ]] || return 1
  grep -q 'dockerfile: Dockerfile' <<<"$block" || ok=1
  grep -q 'context: ./delivery-graph' <<<"$block" || ok=1
  grep -q 'delivery-graph-venv:${ORC_PROJ_PATH}/lib/python/delivery-graph/.venv' <<<"$block" || ok=1
  grep -q 'docker-init-delivery-graph.sh' <<<"$block" || ok=1
  grep -qE '[~]/\.(ssh|config|aws|gcp)|GITHUB_TOKEN' <<<"$block" && ok=1
  grep -q '^  delivery-graph-venv: {}$' "$f" || ok=1
  return "$ok"
}
check_compose "$COMPOSE" && pass "compose: service delivery-graph, its volume, no credential" \
  || fail "compose: the delivery-graph service or its volume is wrong"
awk '/^  conf-validator:$/ {c=NR} /^  delivery-graph:$/ {d=NR} END {exit !(c && d && d > c)}' "$COMPOSE" \
  && pass "compose: delivery-graph sits beside conf-validator" \
  || fail "compose: delivery-graph is not after conf-validator"
grep -v '^  delivery-graph:' "$COMPOSE" | sed '/^  # THE DELIVERY GRAPH/,/^  # THE TEMPLATE GENERATOR/{/THE TEMPLATE/!d}' >"$T/no-svc.yaml"
check_compose "$T/no-svc.yaml" && fail "CONTROL: compose without the service passed" \
  || pass "CONTROL: compose without the service is refused"
grep -q 'graphviz' "$ORC/src/docker/delivery-graph/Dockerfile" \
  && pass "Dockerfile installs graphviz" || fail "Dockerfile: no graphviz"
grep -q '^FROM python:3.10-slim-bookworm$' "$ORC/src/docker/delivery-graph/Dockerfile" \
  && pass "Dockerfile: python 3.10 slim bookworm" || fail "Dockerfile: wrong base image"

# --- 3. make ------------------------------------------------------------------
check_make() {  # <make file>
  local f=$1 t
  for t in do-setup-delivery-graph do-delivery-graph-test do-delivery-graph-export-dot; do
    grep -q "^$t:" "$f" || return 1
  done
  grep -q -- '--cov-branch' "$f" && grep -q -- '--cov-fail-under=100' "$f" \
    && grep -q 'ruff check' "$f" && grep -q 'ruff format --check' "$f" \
    && grep -q 'delivery-graph-test-pg.sh start' "$f" \
    && grep -q 'mypy delivery_graph' "$f" && grep -q 'dot -Tsvg' "$f" \
    && grep -q 'python -m delivery_graph.workflow_md' "$f"
}
check_make "$MK" && pass "make: the three targets, 100% branch coverage, ruff, mypy, dot" \
  || fail "make: a target or a check is missing"
sed 's/--cov-fail-under=100//' "$MK" >"$T/no-cov.mk"
check_make "$T/no-cov.mk" && fail "CONTROL: make without --cov-fail-under=100 passed" \
  || pass "CONTROL: make without --cov-fail-under=100 is refused"

# --- 4. wf 10 -----------------------------------------------------------------
check_wf() {  # <workflow file>
  local block
  block=$(service_block "$1" delivery-graph)
  [[ -n "$block" ]] || return 1
  grep -q 'apt-get install -y graphviz' <<<"$block" \
    && grep -q 'poetry install --no-root --no-interaction' <<<"$block" \
    && grep -q -- '--cov-fail-under=100' <<<"$block" \
    && grep -q 'delivery-graph-test-pg.sh' <<<"$block" \
    && grep -q 'python -m delivery_graph.export_dot' <<<"$block" \
    && grep -qF 'git -C "$GITHUB_WORKSPACE" diff --exit-code -- csi-spl-orc/lib/python/delivery-graph/delivery_graph/delivery_flow.dot' <<<"$block" \
    && grep -q 'dot -Tsvg' <<<"$block" \
    && grep -q 'python -m delivery_graph.workflow_md' <<<"$block" \
    && grep -qF 'git -C "$GITHUB_WORKSPACE" diff --exit-code -- csi-spl-doc/doc/md/AGENTS_WORKFLOW.md' <<<"$block"
}
check_wf "$WF" && pass "wf 10: job delivery-graph with the drift check" \
  || fail "wf 10: job delivery-graph is missing or lacks a step"
sed 's/diff --exit-code -- csi-spl-orc/diff -- csi-spl-orc/' "$WF" >"$T/no-drift.yml"
check_wf "$T/no-drift.yml" && fail "CONTROL: wf 10 without the drift check passed" \
  || pass "CONTROL: wf 10 without the drift check is refused"
sed 's/diff --exit-code -- csi-spl-doc/diff -- csi-spl-doc/' "$WF" >"$T/no-md-drift.yml"
check_wf "$T/no-md-drift.yml" && fail "CONTROL: wf 10 without the AGENTS_WORKFLOW.md drift check passed" \
  || pass "CONTROL: wf 10 without the AGENTS_WORKFLOW.md drift check is refused"

# --- 5. the init script -------------------------------------------------------
stub="$T/bin"
mkdir -p "$stub"
printf '%s\n' '#!/bin/bash' 'exit 0' >"$stub/sleep"
write_poetry() {  # <rc>
  printf '%s\n' '#!/bin/bash' 'echo run >>"$HOME/poetry-runs"' "exit $1" >"$stub/poetry"
  chmod +x "$stub/poetry" "$stub/sleep"
}
orc="$T/orc"
mkdir -p "$orc/lib/python/delivery-graph/.venv" "$T/home"
echo 'lock-1' >"$orc/lib/python/delivery-graph/poetry.lock"
run_init() {  # -> rc
  env -i PATH="$stub:/usr/bin:/bin" HOME="$T/home" ORC_PROJ_PATH="$orc" bash "$INIT" >"$T/out" 2>&1
}
marker="$orc/lib/python/delivery-graph/.venv/.installed"
write_poetry 1
run_init && fail "init: a poetry failure returned 0" || {
  grep -q 'FATAL poetry install' "$T/out" && [[ ! -e "$marker" ]] \
    && pass "init: a poetry failure stops before the keep-alive, no marker" \
    || fail "init: a poetry failure left a marker or no FATAL line"
}
write_poetry 0
rm -f "$T/home/poetry-runs"
run_init && [[ "$(cat "$marker")" == "$(sha256sum "$orc/lib/python/delivery-graph/poetry.lock" | cut -d' ' -f1)" ]] \
  && pass "init: a success writes the lock's sha256 to .venv/.installed" \
  || fail "init: no marker with the lock's sha256 after a success"
grep -q "cd $orc/lib/python/delivery-graph" "$T/home/.bashrc" \
  && pass "init: ~/.bashrc enters the module dir" || fail "init: ~/.bashrc has no cd line"
run_init && [[ "$(wc -l <"$T/home/poetry-runs")" -eq 1 ]] \
  && pass "init: the same lock does not install again" || fail "init: the same lock installed again"
echo 'lock-2' >"$orc/lib/python/delivery-graph/poetry.lock"
run_init && [[ "$(wc -l <"$T/home/poetry-runs")" -eq 2 ]] \
  && pass "init: a new lock installs again" || fail "init: a new lock did not install"
env -i PATH="$stub:/usr/bin:/bin" HOME="$T/home" bash "$INIT" >"$T/out" 2>&1 \
  && fail "CONTROL: init ran with ORC_PROJ_PATH unset" \
  || pass "CONTROL: init refuses ORC_PROJ_PATH unset"

# --- 7. AGENTS_WORKFLOW.md, host side ----------------------------------------
AW="$REPO/csi-spl-doc/doc/md/AGENTS_WORKFLOW.md"
DOT="$MOD/delivery_graph/delivery_flow.dot"
# check_workflow_md <md> <dot>: rc 0 when the version line and the dot block
# of <md> are those of <dot>
check_workflow_md() {
  local ver
  ver=$(sed -n '1s|^// graph_version: ||p' "$2")
  [[ -n "$ver" ]] && grep -qx "Graph version: \`$ver\` .*" "$1" || return 1
  awk '$0 == "```dot" {on=1; next} on && $0 == "```" {exit} on {print}' "$1" | cmp -s - "$2"
}
[[ -f "$AW" ]] && pass "AGENTS_WORKFLOW.md is there" || fail "AGENTS_WORKFLOW.md is missing"
check_workflow_md "$AW" "$DOT" \
  && pass "AGENTS_WORKFLOW.md: version line and dot block are delivery_flow.dot's" \
  || fail "AGENTS_WORKFLOW.md drifts from delivery_flow.dot: cd csi-spl-orc && ./run -a do_delivery_graph_export"
sed 's/"validate_spec" -> "code_agent"/"validate_spec" -> "merge_queue"/' "$AW" >"$T/aw-edit.md"
check_workflow_md "$T/aw-edit.md" "$DOT" && fail "CONTROL: a hand-edited dot block passed" \
  || pass "CONTROL: a hand-edited dot block is refused"

# --- 8. the two actions, docker and make stubbed --------------------------------
act="$T/act"
mkdir -p "$act/bin" "$act/orc"
printf '%s\n' '#!/bin/bash' 'echo "$DOCKER_RUNNING"' >"$act/bin/docker"
printf '%s\n' '#!/bin/bash' 'echo "make $*" >>"$MAKE_LOG"' 'exit "${MAKE_RC:-0}"' >"$act/bin/make"
chmod +x "$act/bin/docker" "$act/bin/make"
git -C "$act" init -q
# run_action <action> <docker running> <make rc> -> rc; output in $act/out
run_action() {
  : >"$act/make.log"
  env -i PATH="$act/bin:/usr/bin:/bin" HOME="$T/home" PROJ_PATH="$act/orc" \
    DOCKER_RUNNING="$2" MAKE_RC="$3" MAKE_LOG="$act/make.log" CON_DELIVERY_GRAPH=c-x \
    bash -c 'do_log() { echo "$*"; }; source "$1"; "$2"' _ \
    "$ORC/src/bash/run/${1//_/-}.func.sh" "do_$1" >"$act/out" 2>&1
}
for a in delivery_graph_export delivery_graph_check; do
  run_action "$a" false 0 && fail "$a: ran with no container" || {
    grep -q 'FATAL container c-x does not run' "$act/out" && [[ ! -s "$act/make.log" ]] \
      && pass "$a: a container that does not run is refused before make" \
      || fail "$a: no FATAL, or make ran, with no container"
  }
  run_action "$a" true 1 && fail "$a: a make failure returned 0" || {
    grep -q '^FAIL delivery-graph' "$act/out" && pass "$a: a make failure is rc != 0 with a FAIL line" \
      || fail "$a: a make failure gave no FAIL line"
  }
done
run_action delivery_graph_export true 0 \
  && grep -qx 'make -s do-delivery-graph-export-dot CON_DELIVERY_GRAPH=c-x' "$act/make.log" \
  && pass "do_delivery_graph_export: runs make do-delivery-graph-export-dot in the container" \
  || fail "do_delivery_graph_export: did not run its make target"
run_action delivery_graph_check true 0 \
  && grep -qx 'make -s do-delivery-graph-test CON_DELIVERY_GRAPH=c-x' "$act/make.log" \
  && pass "do_delivery_graph_check: runs make do-delivery-graph-test in the container" \
  || fail "do_delivery_graph_check: did not run its make target"

# --- 9. the check with nothing set: it starts the default container itself -----
dg="$T/dg"
mkdir -p "$dg/bin" "$dg/orc"
# $DG/shared: the default container, absent | false | true (.State.Running);
# $DG/own: the check's own, a file while it is there. Every call that changes
# one of them, and every make call, is a line of $DG/log
cat >"$dg/bin/docker" <<'STUB'
#!/bin/bash
case "$*" in
  "inspect -f"*con-csi-csi-spl-delivery-graph) s=$(cat "$DG/shared"); [[ $s != absent ]] && echo "$s" ;;
  "image inspect"*) echo "${DG_IMAGE_DIR:-$PROJ_PATH/lib/python/delivery-graph}" ;;
  "rm -f con-csi-csi-spl-dgcheck-delivery-graph") [[ -e "$DG/own" ]] && { echo rm >>"$DG/log"; rm "$DG/own"; } ;;
  "volume ls -q --filter label=com.docker.compose.project=con-csi-csi-spl-dgcheck") [[ -e "$DG/vol" ]] && printf '%s\n' v1 v2 ;;
  "volume rm -f v1 v2") echo volrm >>"$DG/log"; rm "$DG/vol" ;;
  inspect*) exit 1 ;;
  *) echo "UNEXPECTED docker $*" >>"$DG/log" ;;
esac
STUB
cat >"$dg/bin/make" <<'STUB'
#!/bin/bash
case "$*" in
  "-s do-setup-delivery-graph CON_PREFIX=con-csi-csi-spl-dgcheck COMPOSE_PROJECT_NAME=con-csi-csi-spl-dgcheck")
    echo setup >>"$DG/log"
    [[ "${DG_SETUP:-ok}" == never ]] && exit 2
    [[ -e "$DG/own" ]] && { echo "setup over a live one" >>"$DG/log"; exit 2; }
    : >"$DG/own"; : >"$DG/vol"
    [[ "${DG_SETUP:-ok}" == ok ]] ;;
  "-s do-delivery-graph-test CON_DELIVERY_GRAPH="*)
    con="${*##*=}"
    if [[ $con == *dgcheck* ]]; then echo "test own" >>"$DG/log"; else echo "test shared" >>"$DG/log"; fi
    if [[ -n "${DG_HOLD:-}" ]]; then : >"$DG/in-test"; read -r _ <"$DG/go"; fi
    [[ $con != *dgcheck* || -e "$DG/own" ]] || exit 9
    exit "${DG_TEST_RC:-0}" ;;
  *) echo "UNEXPECTED make $*" >>"$DG/log"; exit 9 ;;
esac
STUB
chmod +x "$dg/bin/docker" "$dg/bin/make"
dg_run() {  # [VAR=value]... -> rc; output in $dg/out
  env -i PATH="$dg/bin:/usr/bin:/bin" HOME="$dg" PROJ_PATH="$dg/orc" DG="$dg" \
    DELIVERY_GRAPH_LOCK="$dg/lock/check.lock" "$@" \
    bash -c 'do_log() { echo "$*"; }; source "$1"; do_delivery_graph_check' _ \
    "$ORC/src/bash/run/delivery-graph-check.func.sh" >"${DG_OUT:-$dg/out}" 2>&1
}
# dg_case <label> <shared container> <want rc> <want log> <want output re> [VAR=value]...
dg_case() {
  local label="9. $1" shared="$2" want="$3" log="$4" re="$5" rc got; shift 5
  echo "$shared" >"$dg/shared"; : >"$dg/log"
  dg_run "$@"; rc=$?
  got=$(paste -sd, "$dg/log")
  if [[ $rc -eq $want && "$got" == "$log" && "$(cat "$dg/shared")" == "$shared" && ! -e "$dg/own" && ! -e "$dg/vol" ]] \
    && grep -qE "$re" "$dg/out"; then pass "$label"
  else fail "$label: rc=$rc want $want, log='$got' want '$log', left='$(cd "$dg" && ls own vol 2>/dev/null | paste -sd,)', out='$(tail -3 "$dg/out")'"; fi
}
all='setup,test own,rm,volrm'
dg_case "no default container: its own is started, checked, removed" absent 0 "$all" '^OK delivery-graph'
grep -q 'takes some minutes' "$dg/out" && fail "9. an image of this tree claims a long build" || pass "9. an image of this tree claims no long build"
dg_case "the image is of another tree, or none: one line says the build takes minutes" absent 0 "$all" 'takes some minutes' DG_IMAGE_DIR=/elsewhere
dg_case "a stopped default container is left alone" false 0 "$all" '^OK delivery-graph'
dg_case "a running default container is used, nothing started or removed" true 0 'test shared' '^OK delivery-graph'
dg_case "the check fails: rc 1, removed" absent 1 "$all" '^FAIL delivery-graph' DG_TEST_RC=1
dg_case "the start fails with nothing started: rc 1, no check" absent 1 'setup' '^FATAL .*did not start' DG_SETUP=never
dg_case "the start fails half way: rc 1, no check, removed" absent 1 'setup,rm,volrm' '^FATAL .*did not start' DG_SETUP=half
: >"$dg/own"; : >"$dg/vol"
dg_case "what a killed run left is removed before the start" absent 0 "rm,volrm,$all" '^OK delivery-graph'
dg_case "an explicit container that does not run is refused" absent 1 '' '^FATAL container c-x does not run' CON_DELIVERY_GRAPH=c-x

# two runs at once: the second waits for the first to finish
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
mkfifo "$dg/go"
release() { timeout 30 bash -c 'echo >"$1"' _ "$dg/go"; }  # let a held check go on
echo absent >"$dg/shared"; : >"$dg/log"; rm -f "$dg/in-test"
DG_OUT="$dg/out1" dg_run DG_HOLD=1 & p1=$!
if wait_event 20 test -e "$dg/in-test"; then
  DG_OUT="$dg/out2" dg_run & p2=$!
  wait_event 20 grep -q waiting "$dg/out2"
  release
  wait "$p1"; r1=$?; wait "$p2"; r2=$?
  got=$(paste -sd, "$dg/log")
  [[ $r1 -eq 0 && $r2 -eq 0 && "$got" == "$all,$all" && ! -e "$dg/own" ]] \
    && pass "9. two runs at once take turns, both pass" || fail "9. two runs at once: rc $r1/$r2 log='$got' out2='$(tail -2 "$dg/out2")'"
else
  wait "$p1"; fail "9. two runs at once: the first never reached its check: $(tail -2 "$dg/out1")"
fi

# the run is killed in the middle of the check: its container is still removed
echo absent >"$dg/shared"; : >"$dg/log"; rm -f "$dg/in-test"
env -i PATH="$dg/bin:/usr/bin:/bin" HOME="$dg" PROJ_PATH="$dg/orc" DG="$dg" DG_HOLD=1 DELIVERY_GRAPH_LOCK="$dg/lock/check.lock" \
  bash -c 'do_log() { echo "$*"; }; source "$1"; do_delivery_graph_check; exit $?' _ \
  "$ORC/src/bash/run/delivery-graph-check.func.sh" >"$dg/out" 2>&1 & p1=$!
if wait_event 20 test -e "$dg/in-test"; then
  kill -TERM "$p1"
  wait "$p1"; r1=$?
  release
  wait_event 20 grep -qx volrm "$dg/log"
  [[ $r1 -eq 143 && ! -e "$dg/own" && ! -e "$dg/vol" ]] && pass "9. killed during the check: rc $r1, the container is removed again" \
    || fail "9. killed during the check: rc $r1 log=$(paste -sd, "$dg/log")"
else
  wait "$p1"; fail "9. killed during the check: it never reached its check: $(tail -2 "$dg/out")"
fi

# --- 6. the container part ----------------------------------------------------
con="${CON_DELIVERY_GRAPH:-con-csi-csi-spl-delivery-graph}"
if command -v docker >/dev/null 2>&1 \
  && [[ "$(docker inspect -f '{{.State.Running}}' "$con" 2>/dev/null)" == true ]]; then
  dot_file="$MOD/delivery_graph/delivery_flow.dot"
  before=$(sha256sum "$dot_file")
  (cd "$ORC" && make -s do-delivery-graph-test CON_DELIVERY_GRAPH="$con") >"$T/test.out" 2>&1 \
    && pass "container $con: make do-delivery-graph-test" \
    || { fail "container $con: make do-delivery-graph-test"; tail -30 "$T/test.out"; }
  (cd "$ORC" && make -s do-delivery-graph-export-dot CON_DELIVERY_GRAPH="$con") >"$T/dot.out" 2>&1 \
    && [[ "$(sha256sum "$dot_file")" == "$before" ]] \
    && pass "container $con: the export renders and leaves delivery_flow.dot unchanged" \
    || { fail "container $con: export failed or delivery_flow.dot drifted"; tail -10 "$T/dot.out"; }
elif [[ "${DELIVERY_GRAPH_REQUIRE:-0}" == 1 ]]; then
  fail "container $con is not running and DELIVERY_GRAPH_REQUIRE=1 (make do-setup-delivery-graph)"
else
  echo "NOTE: container $con is not running: its part did not run here (the wf 10 job delivery-graph runs the module's tests)"
fi

echo "delivery-graph.tst.sh: $fails failure(s)"
[[ $fails -eq 0 ]]
