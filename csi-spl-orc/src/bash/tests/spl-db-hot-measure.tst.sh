#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_db_hot_measure is a READ-ONLY latency probe. Offline:
#   1. bad TENANT_ID / READER / MEASURE_N / MEASURE_JIT / MEASURE_ONLY /
#      MEASURE_PLAN_CACHE / MEASURE_LOBBY are refused BEFORE gcloud or psql is
#      called. CONTROL: the stub log records a call
#   2. the script writes nothing: no statement starts with a write verb, every
#      measured statement is an EXPLAIN of a PREPAREd read, and the session
#      takes the TENANT scope (never the operator scope)
#   3. by default each statement runs under the hub's OWN settings for it (the
#      walks under the walk scope, the rest under the plain tenant scope);
#      MEASURE_JIT=both, MEASURE_ONLY, MEASURE_PLANS and the overrides
#   4. the DRIFT GATE (api perf ap-00): the statements are the builders' printed
#      copy (spl-db-hot-measure.stmt.sql), every text has the sha256 its builder
#      printed (CONTROL: a one-byte edit is refused), and, where Go is on the
#      box, the builders print that copy byte for byte today
#   5. spec 099 T008's head reads: walk_all_head, walk_dm_head, the worst reader
#      (walk_dm_head_worst: walk_dm_head's own text for a reader in no DM) and
#      walk_parent_head (parent=) run under the head scope, and their arguments
#      are read only when they are measured
#   6. the cost, counted in processes, never seconds (SPL-10288): every shell
#      sources only the run files the probe needs, and none it needs is missing.
#      CONTROL: a shell that sources every run file is counted
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

mkdir -p "$T/stub"
for b in gcloud psql; do
  printf '#!/bin/sh\necho "%s $*" >>"$STUB_LOG"\nexit 1\n' "$b" >"$T/stub/$b"
  chmod +x "$T/stub/$b"
done
# The two run files the probe's functions live in; all 883 of them cost 0.9 s in
# each of some 40 shells below (SPL-10288). A function neither has goes to
# $T/missing; a run file that forks dirname as it loads goes to $T/dirname (6).
export T IN_ORC_RUN="spl-db-hot-measure spl-search-measure"
command_not_found_handle() { [[ "$1" != @(_spl|spl|do)_* ]] || echo "$1" >>"$T/missing"; echo "$1: command not found" >&2; return 127; }
export -f command_not_found_handle
printf '#!/bin/sh\necho "$*" >>"$T/dirname"\nexec %q "$@"\n' "$(command -v dirname)" >"$T/stub/dirname"
chmod +x "$T/stub/dirname"
# other_runs -> how many dirname starts came from a run file other than the probe's own
other_runs() { grep '/src/bash/run/' "$T/dirname" | grep -cv '/spl-db-hot-measure\.func\.sh$'; }

# --- 1. bad arguments never reach the cloud ----------------------------------------
ok_args=(TENANT_ID=t1 READER=HUM-10)
for bad in "TENANT_ID=T1;drop" "READER=x'y" MEASURE_N=2 MEASURE_N=51 MEASURE_JIT=maybe MEASURE_ONLY=nonesuch \
           MEASURE_PLAN_CACHE=sometimes MEASURE_PLAN_CACHE=both MEASURE_TIMEOUT_MS=50 MEASURE_BITMAPSCAN=maybe \
           MEASURE_SORT=maybe "MEASURE_LOBBY=x';drop" MEASURE_ONLY=walk_all_pre; do
  : >"$T/calls.log"
  SNIPPET=do_spl_db_hot_measure in_orc "${ok_args[@]}" "$bad" >"$T/o" 2>&1 && fail "$bad: ran" || pass "$bad: refused"
  grep -q FATAL "$T/o" && pass "$bad: the refusal is FATAL" || fail "$bad: refusal text: $(cat "$T/o")"
  [[ ! -s "$T/calls.log" ]] && pass "$bad: no gcloud/psql call" || fail "$bad: called: $(cat "$T/calls.log")"
done
SNIPPET='gcloud probe' in_orc >/dev/null 2>&1
grep -q "gcloud probe" "$T/calls.log" && pass "CONTROL: the stub log records a call" || fail "CONTROL: stub log empty"
: >"$T/calls.log"
SNIPPET=do_spl_db_hot_measure in_orc "${ok_args[@]}" ACCOUNT=probe@example.com >"$T/o" 2>&1
grep -q '^gcloud ' "$T/calls.log" && pass "CONTROL: good arguments do reach gcloud" || fail "CONTROL: good arguments never reached gcloud: $(cat "$T/o")"

# --- 2. the script writes nothing ------------------------------------------------------
sql=$(SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 both "" 1' in_orc 2>&1)
[[ -n "$sql" ]] && pass "a script is produced" || fail "no script"
bad=0
for verb in INSERT UPDATE DELETE TRUNCATE DROP ALTER CREATE GRANT REVOKE VACUUM ANALYZE REINDEX COMMIT 'SET ROLE'; do
  grep -qiE "^[[:space:]]*$verb([[:space:]]|;|\$)" <<<"$sql" && { fail "a statement starts with $verb"; bad=1; }
done
(( bad == 0 )) && pass "no statement starts with a write verb"
n_exec=$(grep -c '^EXPLAIN .*EXECUTE ' <<<"$sql"); n_explain=$(grep -c '^EXPLAIN' <<<"$sql")
(( n_exec > 0 && n_exec == n_explain )) && pass "every EXPLAIN runs a PREPAREd statement ($n_exec)" || fail "EXPLAIN/EXECUTE $n_explain/$n_exec"
grep -q "set_config('app.tenant_id', 't1', false)" <<<"$sql" && pass "the session takes the tenant scope" || fail "no tenant scope"
grep -qi "rls_scope" <<<"$sql" && fail "the script takes the operator scope" || pass "never the operator scope"
grep -q "default_transaction_read_only=on" "$PROJ_ROOT/src/bash/run/spl-db-hot-measure.func.sh" &&
  pass "the session is default_transaction_read_only=on" || fail "no read-only session default"

# --- 3. the hub's own settings per statement, and the overrides ------------------------
stmts="walk_all walk_dm thread flow_counts ch_counts ch_marked ch_thread ch_hidden walk_all_head walk_dm_head walk_dm_head_worst walk_parent_head"
# settings <script> <name> <tag> -> the four SETs just before name.tag's first sample.
# The marker goes in through ENVIRON, not -v: -v runs escape processing, and gawk
# (the hosted runner's awk) reads the "\e" of "\echo" as "e" where mawk keeps it.
settings() { AT="\\echo @@ $2$3" awk '/^SET /{s[++k]=$0} $0 == ENVIRON["AT"] {for (i = k - 3; i <= k; i++) print s[i]; exit}' <<<"$1"; }
def=$(SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 hub "" 0' in_orc 2>&1)
for name in $stmts; do
  grep -q "^\\\\echo @@ $name.hub$" <<<"$def" || fail "$name is not measured by default"
done
pass "every statement is measured by default, tagged .hub"
for name in walk_all walk_dm; do
  [[ "$(settings "$def" $name .hub)" == $'SET jit = off;\nSET enable_bitmapscan = off;\nSET enable_sort = off;\nSET plan_cache_mode = force_custom_plan;' ]] &&
    pass "$name runs under the walk scope (pgScopeTenantNoJIT)" || fail "$name settings: $(settings "$def" $name .hub)"
done
for name in thread flow_counts ch_counts ch_marked ch_thread ch_hidden; do
  [[ "$(settings "$def" $name .hub)" == $'SET jit = DEFAULT;\nSET enable_bitmapscan = DEFAULT;\nSET enable_sort = DEFAULT;\nSET plan_cache_mode = DEFAULT;' ]] &&
    pass "$name runs under the plain tenant scope (the server's defaults)" || fail "$name settings: $(settings "$def" $name .hub)"
done
for name in walk_all_head walk_dm_head walk_dm_head_worst walk_parent_head; do
  [[ "$(settings "$def" $name .hub)" == $'SET jit = off;\nSET enable_bitmapscan = on;\nSET enable_sort = on;\nSET plan_cache_mode = force_custom_plan;' ]] &&
    pass "$name runs under the head scope (pgScopeTenantHeads)" || fail "$name settings: $(settings "$def" $name .hub)"
done
grep -q "plan_cache_mode', " <<<"$def" && fail "the session pins a plan cache mode for every statement" || pass "no session-wide plan cache mode"

sql=$(SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 both "" 1' in_orc 2>&1)
for name in $stmts; do
  grep -q "^\\\\echo @@ $name.jit_on$" <<<"$sql" && grep -q "^\\\\echo @@ $name.jit_off$" <<<"$sql" ||
    fail "$name is not measured under both jit settings"
done
pass "MEASURE_JIT=both measures every statement under jit on and off"
[[ "$(settings "$sql" flow_counts .jit_on)" == $'SET jit = on;\nSET enable_bitmapscan = DEFAULT;\nSET enable_sort = DEFAULT;\nSET plan_cache_mode = DEFAULT;' ]] &&
  pass "an override changes only its own setting" || fail "override: $(settings "$sql" flow_counts .jit_on)"
[[ $(grep -c '^\\echo @@ walk_all.jit_on$' <<<"$sql") == 3 ]] && pass "MEASURE_N=3 gives 3 samples" || fail "sample count"
[[ $(grep -c '^EXPLAIN (ANALYZE, BUFFERS)' <<<"$sql") == 24 ]] && pass "MEASURE_PLANS=1: one plan per statement per jit" || fail "plan count"
one=$(SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 off walk_dm 0' in_orc 2>&1)
grep -q '@@ walk_dm.jit_off$' <<<"$one" && ! grep -qE '@@ (walk_all|thread|flow_counts|ch_[a-z]+)\.' <<<"$one" &&
  ! grep -q 'jit_on' <<<"$one" && [[ $(grep -c '^PREPARE ' <<<"$one") == 1 ]] &&
  pass "MEASURE_ONLY=walk_dm MEASURE_JIT=off narrows to one, and prepares only it" || fail "narrowing: $one"
pc=$(SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 hub flow_counts 0' in_orc MEASURE_PLAN_CACHE=force_custom_plan MEASURE_BITMAPSCAN=both MEASURE_SORT=on 2>&1)
grep -q '^\\echo @@ flow_counts.bitmap_on.sort_on.pc_custom_plan$' <<<"$pc" && grep -q '^\\echo @@ flow_counts.bitmap_off.sort_on.pc_custom_plan$' <<<"$pc" &&
  [[ "$(settings "$pc" flow_counts .bitmap_off.sort_on.pc_custom_plan)" == $'SET jit = DEFAULT;\nSET enable_bitmapscan = off;\nSET enable_sort = on;\nSET plan_cache_mode = force_custom_plan;' ]] &&
  pass "MEASURE_PLAN_CACHE / MEASURE_BITMAPSCAN=both / MEASURE_SORT override and tag" || fail "overrides: $pc"
lob=$(SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 hub ch_hidden 0 00000000-0000-4000-8000-000000000001' in_orc 2>&1)
grep -q "^\\\\set lobby '00000000-0000-4000-8000-000000000001'$" <<<"$lob" && grep -q "EXECUTE ch_hidden(.*:'lobby'[,)]" <<<"$lob" &&
  pass "the lobby task is bound where the builder binds it" || fail "lobby: $lob"

# --- 4. the drift gate: the builders' printed copy -------------------------------------
F="$PROJ_ROOT/src/bash/run/spl-db-hot-measure.stmt.sql"
[[ "$(awk '/^-- @@stmt /{printf "%s ", $3}' "$F")" == "$stmts " ]] && pass "the copy holds the 11 hot statements" || fail "copy names: $(awk '/^-- @@stmt /{printf "%s ", $3}' "$F")"
SNIPPET='spl_db_hot_measure_check' in_orc >"$T/o" 2>&1 && pass "every text has the sha256 its builder printed" || fail "sha256 check: $(cat "$T/o")"
for name in $stmts; do
  first=$(SNIPPET="spl_db_hot_measure_body $name" in_orc 2>&1); first=${first%%$'\n'*}
  grep -qF "PREPARE $name AS $first" <<<"$sql" || fail "$name is not prepared from the copy"
done
pass "each PREPARE is the copy's text"
grep -q "^PREPARE [a-z_]* (" <<<"$sql" && fail "a PREPARE declares parameter types (pgx does not)" || pass "untyped PREPAREs, as pgx's Parse"
grep -q 'archived_at' <<<"$(SNIPPET='spl_db_hot_measure_body walk_dm' in_orc 2>&1)" &&
  pass "walk_dm carries the archived-topic probe (the SPL-984 copy had none)" || fail "walk_dm lacks the archived probe"
grep -q "^\\\\set pub '{lobby,alerts,feedback,public,scheduled-runs,issues,tasks}'$" <<<"$sql" && pass "the public channels come from the copy" || fail "pub: $(grep set\ pub <<<"$sql")"
python3 - "$F" "$T/edited.sql" <<'PY'
import sys
s = open(sys.argv[1]).read()
i = s.index("WITH RECURSIVE")
open(sys.argv[2], "w").write(s[:i] + s[i:].replace("LIMIT 1", "LIMIT 2", 1))
PY
SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 hub "" 0' in_orc SPL_HOT_STMT_FILE="$T/edited.sql" >"$T/o" 2>&1 &&
  fail "CONTROL: a hand-edited copy ran" || { grep -q "walk_all's text .* is not its builder's" "$T/o" && pass "CONTROL: a one-byte hand edit is refused" || fail "CONTROL text: $(cat "$T/o")"; }
# The builders print the copy byte for byte today. The api suite's
# TestHotStmtCopyCurrent is the same gate; this leg runs it from here when Go is on the box.
GO_BIN=$(command -v go || true); [[ -x /usr/local/go/bin/go ]] && GO_BIN=/usr/local/go/bin/go
API="$APP_ROOT/csi-spl-api/src/go/spool-hub-api"
# 300 s, not 60: a fresh GitHub-hosted runner has no Go build cache and the
# store package's cold compile outran 60 s there (timeout prints nothing: the
# SKIP read "()", 2/2 ubuntu-latest runs of wf 11 on 2026-10-12).
if [[ -n "$GO_BIN" && -d "$API" ]]; then
  if (cd "$API" && SPL_STMT_PRINT="$T/printed.sql" GOFLAGS="${GOFLAGS:--mod=mod}" timeout 300 "$GO_BIN" test -count=1 -run '^TestHotStmtPrint$' ./internal/store/ >"$T/go.log" 2>&1); then
    cmp -s "$T/printed.sql" "$F" && pass "the builders print the copy byte for byte" ||
      fail "the copy drifted from the builders: regenerate it (stmt_print_test.go says how)"
  else
    rc=$?
    echo "SKIP: the Go printer did not run here (exit $rc: $(tail -1 "$T/go.log")); the api suite's TestHotStmtCopyCurrent gates it"
  fi
else
  echo "SKIP: no Go on this box; the api suite's TestHotStmtCopyCurrent gates the copy"
fi

# --- 5. spec 099 T008: the head reads' arguments ----------------------------------------
field() { SNIPPET="spl_db_hot_measure_field $1 $2" in_orc 2>&1; }
[[ "$(field walk_dm_head_worst sha256)" == "$(field walk_dm_head sha256)" ]] &&
  pass "walk_dm_head_worst is walk_dm_head's own text" || fail "worst text differs from walk_dm_head"
[[ "$(field walk_dm_head_worst exec)" == ":'t',now(),:'w',:'pub',:'wmine',:'lobby',51" ]] &&
  pass "walk_dm_head_worst binds the worst reader and its channels" || fail "worst exec: $(field walk_dm_head_worst exec)"
[[ "$(field walk_parent_head exec)" == *":'parent'"* ]] && pass "walk_parent_head binds the parent" || fail "parent exec: $(field walk_parent_head exec)"
grep -q 'topic_head_parts' <<<"$(SNIPPET='spl_db_hot_measure_body walk_dm_head' in_orc 2>&1)" &&
  pass "walk_dm_head reads the heads" || fail "walk_dm_head is not the head read"
grep -q "AS w \\\\gset$" <<<"$def" && grep -q "AS parent \\\\gset$" <<<"$def" && grep -q '^\\echo @@args worst=:w' <<<"$def" &&
  pass "the full run reads the worst reader and the parent" || fail "no worst/parent argument read"
one=$(SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 hub walk_dm,walk_all 0' in_orc 2>&1)
grep -qE 'AS (w|wmine|parent) ' <<<"$one" && fail "the walk-only run reads the head arguments" || pass "a run without the head reads never reads their arguments"
wo=$(SNIPPET='spl_db_hot_measure_sql t1 HUM-10 3 hub walk_dm_head_worst 0' in_orc 2>&1)
grep -q "AS w \\\\gset$" <<<"$wo" && ! grep -q 'AS parent ' <<<"$wo" && grep -q "EXECUTE walk_dm_head_worst(.*:'w'," <<<"$wo" &&
  pass "MEASURE_ONLY=walk_dm_head_worst reads the worst reader only" || fail "worst only: $wo"

# --- 6. the cost (SPL-10288) --------------------------------------------------------------
[[ ! -s "$T/missing" ]] && pass "no run file is missing from IN_ORC_RUN" || fail "add to IN_ORC_RUN the run file of: $(sort -u "$T/missing" | xargs)"
n=$(other_runs)
(( n == 0 )) && pass "cost: no shell sourced another run file" || fail "cost: $n dirname starts from other run files, want 0: are all run files sourced again?"
SNIPPET=: in_orc IN_ORC_RUN= >/dev/null 2>&1
n=$(( $(other_runs) - n ))
(( n > 0 )) && pass "CONTROL: one shell with every run file: $n such starts" || fail "CONTROL: every run file sourced and none counted"

(( fails == 0 )) && echo "OK spl-db-hot-measure: all checks passed" || { echo "FAIL spl-db-hot-measure: $fails check(s)"; exit 1; }
