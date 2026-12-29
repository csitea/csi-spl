#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_issue_dod (SPL-8208) writes the Definition of Done evidence
# on an issue against a stub desk (no network): each var goes out as its
# field's flag, never the description (SPL-9355), DOD_CLOSE=1 moves the
# issue to done only when every line has evidence (else rc 3, no move), a dry
# run writes nothing, and no DOD_* var at all is refused. Also the block parse
# of scripts/issue-dod.py: a bare n/a is no evidence, `n/a (<why>)` is.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

STUBS='spl_lane_issue_desk() { :; }
spl_desk_issue_run() {
  echo "$1 ${*:3}" >>"$STUB_LOG"
  case "$1" in
    get) [[ "$(grep -c "^get" "$STUB_LOG")" != "${GET_FAIL:-0}" ]] || return 1
      python3 -c "import json,sys; print(json.dumps({\"result\":{\"issue\":dict(json.loads(sys.argv[2]), description=open(sys.argv[1]).read())}}))" "$DESC" "$(cat "$FLD")" ;;
    update) shift 3
      [[ -z "${UPD_FAIL:-}" || "$1" != --dod-* ]] || return 1
      while (( $# > 1 )); do
        case "$1" in
          --description-file) cp "$2" "$DESC" ;;
          --dod-*) jq -c --arg k "dod_${1#--dod-}" --arg v "$2" ".[\$k] = \$v" "$FLD" >"$FLD.n" && mv "$FLD.n" "$FLD" ;;
        esac
        shift 2
      done ;;
  esac
}
do_check_deploy_lag() {
  echo "lag $ENV $SHA $GRACE_MINUTES" >>"$STUB_LOG"
  local v=current; [[ "$ENV" == prd && -n "${PRD_LAG:-}" ]] && v="$PRD_LAG"
  echo "$ENV hub $v served=x sha=${SHA:0:8}"; echo "$ENV wui current served=x sha=${SHA:0:8}"
  [[ "$v" == lagging ]] && return 3; return 0
}
'
run() { # FIELDS='<json>' sets the issue's fields first; else they stay as the last run left them
  : >"$T/calls.log"
  case "$1" in FIELDS=*) printf '%s\n' "${1#FIELDS=}" >"$T/fields"; shift ;; esac
  SNIPPET="${STUBS}do_spl_issue_dod" in_orc IN_ORC_RUN=spl-issue-dod ISSUE_REF=SPL-7 DESC="$T/desc" FLD="$T/fields" "$@" >"$T/o" 2>&1
}

# 1. SPL-9355 (P2-05f): DOD_AC sets dod_ac, the description is not sent.
# RED before: a block was appended to the description
printf 'Context / Why: x\n\nTraceability anchor: y\n' >"$T/desc"; cp "$T/desc" "$T/before"
run FIELDS='{}' DOD_AC='go test ok' DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(grep '^update' "$T/calls.log")" = 'update SPL-7 --dod-ac go test ok' ] && cmp -s "$T/desc" "$T/before" &&
  pass "1. DOD_AC sets dod_ac in the only update: no block, no description, nothing moved" || fail "1. append (rc $rc): $(cat "$T/o") // $(cat "$T/desc")"

# 2. DOD_CLOSE=1 with lines still pending: rc 3, names them, no move
run DOD_REVIEW='R7 PASS g-1 msg aa' DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 3 ] && grep -q 'GO given' "$T/o" && grep -q 'Deployed' "$T/o" && ! grep -q -- '--status' "$T/calls.log" &&
  grep -qx 'update SPL-7 --dod-review R7 PASS g-1 msg aa' "$T/calls.log" &&
  pass "2. DOD_CLOSE=1 with pending lines: rc 3, the lines named, no move" || fail "2. pending close (rc $rc): $(cat "$T/o")"

# 3. a bare n/a is no evidence; n/a with its reason is
run DOD_GO=ok DOD_CHECKS='ci 1' DOD_TRACE='abc cites SPL-7' DOD_DEPLOY='n/a' DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 3 ] && grep -q 'Deployed' "$T/o" && ! grep -q -- '--status' "$T/calls.log" &&
  pass "3. a bare n/a is no evidence (rc 3)" || fail "3. bare n/a (rc $rc): $(cat "$T/o")"

# 4. every line has evidence: done
run DOD_DEPLOY='n/a (docs-only push, no deploy)' DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(tail -n 1 "$T/calls.log")" = 'update SPL-7 --status done' ] && cmp -s "$T/desc" "$T/before" &&
  pass "4. every value has evidence: the issue moves to done; the description is as it was" || fail "4. close (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 5. dry run: prints the block, writes nothing
cp "$T/desc" "$T/before"
run DOD_AC='changed' DRY_RUN=1; rc=$?
[ "$rc" = 0 ] && grep -qx -- '- AC verified: changed' "$T/o" && cmp -s "$T/desc" "$T/before" && ! grep -q '^update' "$T/calls.log" &&
  pass "5. a dry run prints the new block and writes nothing" || fail "5. dry (rc $rc): $(cat "$T/o")"

# 6. nothing to set: refused before any hub call
run DRY_RUN=0; rc=$?
[ "$rc" != 0 ] && grep -q 'DOD_AC' "$T/o" && [ ! -s "$T/calls.log" ] &&
  pass "6. no DOD_* and no DOD_CLOSE: refused, no hub call" || fail "6. empty (rc $rc): $(cat "$T/o")"
run DOD_AC=' ' DRY_RUN=0; rc=$?
[ "$rc" != 0 ] && [ ! -s "$T/calls.log" ] && pass "6. a blank DOD_AC is no value: it clears nothing" || fail "6. blank (rc $rc): $(cat "$T/calls.log")"

# 7. red control of the parse: the hub's line list and the script's agree
go_lines="$(sed -n 's/^var dodLines = \[\]string{\(.*\)}$/\1/p' "$PROJ_ROOT/../csi-spl-api/src/go/spool-hub-api/internal/hub/issue_dod.go")"
py_lines="$(python3 -I -c 'import ast, json, sys
for n in ast.parse(open(sys.argv[1]).read()).body:
    if isinstance(n, ast.Assign) and getattr(n.targets[0], "id", "") == "LINES":
        print(", ".join(json.dumps(x) for x in ast.literal_eval(n.value)))' "$PROJ_ROOT/src/bash/scripts/issue-dod.py")"
[ -n "$go_lines" ] && [ "$go_lines" = "$py_lines" ] &&
  pass "7. the hub (issue_dod.go) and issue-dod.py name the same lines in the same order" || fail "7. line lists differ: go '$go_lines' py '$py_lines'"

# 8. DOD_DEPLOY_SHA: prd still lagging (or pending): rc 3, Deployed untouched, no move.
# An old issue: the fields hold what its block says, as the hub answers them
echo '{"dod_ac":"a","dod_review":"b","dod_go":"c","dod_checks":"d","dod_trace":"e","dod_deploy":"pending"}' >"$T/fields"
printf 'Definition of Done:\n- AC verified: a\n- Review passed: b\n- GO given: c\n- Checks green: d\n- Traceability complete: e\n- Deployed: pending\n' >"$T/desc"; cp "$T/desc" "$T/before"
for v in lagging pending; do
  run DOD_DEPLOY_SHA=1a2b3c4d5e6f7 DOD_CLOSE=1 PRD_LAG=$v DRY_RUN=0; rc=$?
  [ "$rc" = 3 ] && ! grep -q '^update' "$T/calls.log" &&
    grep -q '^lag dev 1a2b3c4d5e6f7 0$' "$T/calls.log" && grep -q '^lag prd 1a2b3c4d5e6f7 0$' "$T/calls.log" &&
    pass "8. prd $v: rc 3, the Deployed line stays pending, no move; both envs asked with no grace" || fail "8. prd $v (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
done

# 9. served on dev and prd: the Deployed line says so (+ DOD_DEPLOY), then done
run DOD_DEPLOY_SHA=1a2b3c4d5e6f7 DOD_DEPLOY='docs csi-spl-doc/x.md' DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && grep -qx 'update SPL-7 --dod-deploy 1a2b3c4d5e6f served on dev and prd (do_check_deploy_lag: current); docs csi-spl-doc/x.md' "$T/calls.log" &&
  grep -q '^update SPL-7 --status' "$T/calls.log" && cmp -s "$T/desc" "$T/before" &&
  pass "9. served on dev and prd: the Deployed line names the sha and the check, the issue moves to done" || fail "9. served (rc $rc): $(cat "$T/o") // $(cat "$T/desc")"
run DOD_DEPLOY_SHA='not-a-sha' DRY_RUN=0; rc=$?
[ "$rc" = 1 ] && ! grep -q '^lag' "$T/calls.log" && pass "9b. a DOD_DEPLOY_SHA that is no sha is refused, no lag read" || fail "9b. bad sha (rc $rc): $(cat "$T/o")"

# 10. parse edges: the same rows as the hub's TestDoDBlockParseEdges
#     (issue_dod_parse_internal_test.go), run on issue-dod.py's own missing op
dod10() {
  printf 'Context / Why: x\n\n%s\n- AC verified: test ok\n- Review passed: PASS 1a2b\n- GO given: GO msg 5678\n- Checks green: CI 99\n- Traceability complete: sha 1a2b cites SPL-3\n%s\n%s' \
    "${3:-Definition of Done:}" "${1:-}" "${2:-}" >"$T/d10"
}
edge10() { # NAME WANT (missing lines joined by ",", or noblock); the file is $T/d10
  local got rc
  got="$(python3 -I "$PROJ_ROOT/src/bash/scripts/issue-dod.py" missing "$T/d10" | paste -sd, -)"; rc=${PIPESTATUS[0]}
  [ "$rc" = 2 ] && got=noblock
  [ "$got" = "$2" ] && pass "10. parse edge: $1" || fail "10. parse edge: $1: missing '$got' (rc $rc), want '$2'"
}
dod10 '- Deployed: 1a2b served'; edge10 'exact' ''
dod10 '- Deployedx: 1a2b'; edge10 'suffix neighbour of the name' 'Deployed'
dod10 '- Not Deployed: 1a2b'; edge10 'prefix neighbour of the name' 'Deployed'
dod10 '- [x] **Deployed**: 1a2b'; edge10 'checkbox and bold' ''
dod10 '- Deployed: dev: current; prd: current'; edge10 'a colon inside the evidence' ''
dod10 '- Deployed:'; edge10 'empty value' 'Deployed'
dod10 '- Deployed: n/a'; edge10 'bare n/a' 'Deployed'
dod10 '- Deployed: n/a (docs-only push, no deploy)'; edge10 'n/a with its why' ''
dod10 '- Deployed: n/a docs only'; edge10 'n/a with no brackets' 'Deployed'
dod10 '- Deployed: pending prd'; edge10 'placeholder word first' 'Deployed'
dod10 '- Deployed: TBD.'; edge10 'placeholder with a stop' 'Deployed'
dod10 '- Deployed: pendingless 1a2b'; edge10 'placeholder inside a word' ''
dod10 '- Deployed: 1a2b'; sed -i 's/PASS 1a2b/to be defined/' "$T/d10"; edge10 'to be defined, on Review passed' 'Review passed'
dod10 '- Deployed: TO BE Defined'; edge10 'to be defined, in capitals' 'Deployed'
dod10 '- Deployed:   to  be   defined   '; edge10 'to be defined, spaces around and inside' 'Deployed'
dod10 '- Deployed: (to be defined).'; edge10 'to be defined with a stop' 'Deployed'
dod10 '- Deployed: to be defined: after the prd land'; edge10 'to be defined with text after it' 'Deployed'
dod10 '- Deployed: to be definedness 1a2b'; edge10 'to be defined inside a longer word' ''
dod10 '- Deployed: 1a2b served, the docs path to be defined'; edge10 'to be defined later in the line' ''
dod10 '- Deployed: to be'; edge10 'only the first two words' ''
dod10 '- Deployed: 1a2b'; sed -i 's/$/\r/' "$T/d10"; edge10 'crlf line ends' ''
dod10 '- Deployed: 1a2b   '; edge10 'trailing spaces' ''
dod10 '- Deployed: 1a2b' '' '## Definition of Done'; edge10 'markdown heading' ''
dod10 '- Deployed: 1a2b' '' 'Definition of Done: see below'; edge10 'head with text after it is no head' 'noblock'
dod10 '- Deployed: 1a2b' '' 'Our Definition of Done:'; edge10 'head inside a sentence is no head' 'noblock'
dod10 '' $'\nlater:\n- Deployed: 1a2b'; edge10 'a line after the block ends is not read' 'Deployed'

# 11. SPL-9355 (spec 135 section 14.4): the dod_* fields of the get are the truth.
# RED before: DOD_CLOSE=1 read the block only, so it appended a pending one, rc 3
flds() { # REVIEW TRACE: the six fields as the hub answers them
  jq -nc --arg r "$1" --arg t "$2" '{dod_ac: "test\nok", dod_review: $r, dod_go: "msg 1", dod_checks: "ci 1", dod_trace: $t, dod_deploy: "lag 0"}'
}
printf 'Context / Why: x\n' >"$T/desc"; cp "$T/desc" "$T/before"
run FIELDS="$(flds PASS 'abc cites SPL-7')" DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && cmp -s "$T/desc" "$T/before" && [ "$(grep '^update' "$T/calls.log")" = 'update SPL-7 --status done' ] &&
  pass "11. gated only by its fields, all with evidence: closed, no block written" || fail "11. fields only (rc $rc): $(cat "$T/o") // $(cat "$T/desc")"
run FIELDS="$(flds PASS 'to be defined')" DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 3 ] && grep -q 'no evidence: Traceability complete$' "$T/o" && ! grep -q '^update' "$T/calls.log" &&
  pass "11. a field that reads 'to be defined' is no evidence: rc 3 names only it, no write" || fail "11. unset field (rc $rc): $(cat "$T/o")"
run FIELDS="$(flds PASS 'to be defined')" DOD_CLOSE=1; rc=$?
[ "$rc" = 0 ] && grep -qx -- '- AC verified: test ok' "$T/o" && ! grep -q '^update' "$T/calls.log" &&
  pass "11. a dry run with no block prints the fields' values" || fail "11. dry fields (rc $rc): $(cat "$T/o")"

# 12. a block and a field that differ: the field decides, both ways
printf 'Definition of Done:\n- AC verified: a\n- Review passed: b\n- GO given: c\n- Checks green: d\n- Traceability complete: e\n- Deployed: f\n' >"$T/desc"
run FIELDS="$(flds pending e)" DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 3 ] && grep -q 'no evidence: Review passed$' "$T/o" && ! grep -q '^update' "$T/calls.log" &&
  pass "12. the field is pending, the line has evidence: rc 3, no move" || fail "12. field pending (rc $rc): $(cat "$T/o")"
sed -i 's/passed: b/passed: pending/' "$T/desc"
run FIELDS="$(flds PASS e)" DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && grep -q '^update SPL-7 --status' "$T/calls.log" &&
  pass "12. the field has evidence, the line is pending: closed" || fail "12. line pending (rc $rc): $(cat "$T/o")"

# 13. a get that fails closes nothing: on a close alone, and after a write
for n in '' DOD_AC=new; do
  run FIELDS="$(flds PASS e)" GET_FAIL=1 $n DOD_CLOSE=1 DRY_RUN=0; rc=$?
  [ "$rc" = 1 ] && ! grep -q -- '--status' "$T/calls.log" && pass "13. ${n:-close only}, the get fails: rc 1, no move" || fail "13. '$n' (rc $rc): $(cat "$T/o")"
done
# 14. not gated: DOD_CLOSE=1 still asks for evidence first, and writes nothing.
# RED before: a block of `pending` was appended
printf 'x\n' >"$T/desc"
run FIELDS='{"dod_ac":"to be defined"}' DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 3 ] && grep -q 'no evidence: AC verified,.*,Deployed$' "$T/o" && ! grep -q '^update' "$T/calls.log" &&
  pass "14. every field unset and no block: rc 3 names all six, no write, no move" || fail "14. ungated (rc $rc): $(cat "$T/o")"

# 15. a write the hub refuses closes nothing, though every value has evidence
run FIELDS="$(flds PASS e)" UPD_FAIL=1 DOD_AC=new DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 1 ] && grep -q '^update SPL-7 --dod-ac new$' "$T/calls.log" && ! grep -q -- '--status' "$T/calls.log" &&
  pass "15. a refused write: rc 1, no move" || fail "15. refused write (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
# 16. DOD_AC='to be defined' is written and is no evidence; several values go in one update
run FIELDS="$(flds PASS e)" DOD_AC='to be defined' DOD_GO='msg 2' DOD_CLOSE=1 DRY_RUN=0; rc=$?
[ "$rc" = 3 ] && [ "$(grep '^update' "$T/calls.log")" = 'update SPL-7 --dod-ac to be defined --dod-go msg 2' ] && grep -q 'no evidence: AC verified$' "$T/o" &&
  pass "16. two values go in one update; 'to be defined' is no evidence: rc 3, no move" || fail "16. to be defined (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

[ "$fails" = 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
