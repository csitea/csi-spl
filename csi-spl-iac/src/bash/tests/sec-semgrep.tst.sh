#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_sec_semgrep fails closed, its negative control can fail, and a NEW
#          finding beyond the baseline reddens the gate. Semgrep here is a stub
#          emitting JSON. The real tool runs from .github/workflows/61_semgrep.yml.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
FUNC="$PROJ_ROOT/src/bash/run/sec-semgrep.func.sh"
WF="$APP_ROOT/.github/workflows/61_semgrep.yml"

fails=0

require_action "$FUNC"
command -v python3 >/dev/null 2>&1 || { echo "FAIL: python3 required"; exit 1; }

do_log() { printf '%s\n' "$*"; }
# shellcheck source=../run/sec-semgrep.func.sh
source "$FUNC"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
ROOT="$T/root"; mkdir -p "$ROOT"
printf '# h\nrule.a|csi-spl-api/x.go|1\n' >"$ROOT/.semgrep-baseline.txt"
# The registry: two made-up rulesets, read over file://.
REG="$T/reg/c/p"; mkdir -p "$REG"
export SEMGREP_URL="file://$T/reg" SEC_SEMGREP_CONFIG="--config p/one --config p/two"
ruleset() { local f="$REG/$1" i; shift; echo 'rules:' >"$f"; for i in "$@"; do printf -- '- id: %s\n  metadata:\n    v: 1\n  pattern: %s\n' "${i%=*}" "${i#*=}" >>"$f"; done; }
ruleset one rule.a=1 rule.b=1; ruleset two rule.c=1

# --- missing binary fails closed --------------------------------------------
set +e
out=$(SEC_SEMGREP_ROOT="$ROOT" SEC_SEMGREP_BIN=not-a-semgrep do_sec_semgrep 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'not on PATH' <<<"$out" \
  && pass "a missing semgrep fails closed" || fail "missing semgrep not closed (rc=$rc)"

# --- missing baseline fails --------------------------------------------------
set +e
out=$(SEC_SEMGREP_ROOT="$ROOT" SEC_SEMGREP_BIN=true SEC_SEMGREP_BASELINE="$T/absent.semgrep-baseline.txt" do_sec_semgrep 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'no .*semgrep-baseline' <<<"$out" \
  && pass "a missing baseline is refused" || fail "missing baseline not refused (rc=$rc)"

# --- CONTROL: a stub that flags nothing in control phase fails ---------------
stub semgrep 'echo "{\"results\":[]}"'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SEMGREP_ROOT="$ROOT" do_sec_semgrep 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'control:' <<<"$out" \
  && pass "CONTROL: a silent semgrep fails the action" || fail "CONTROL: silent semgrep accepted (rc=$rc)"

# --- control flags, scan matches baseline -> passes -------------------------
stub semgrep 'if [[ "${SEC_SEMGREP_PHASE:-}" == control ]]; then echo "{\"results\":[{\"check_id\":\"control-eval\",\"path\":\"bad.js\"}]}"; else echo "{\"results\":[{\"check_id\":\"rule.a\",\"path\":\"csi-spl-api/x.go\"}]}"; fi'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SEMGREP_ROOT="$ROOT" do_sec_semgrep 2>&1); rc=$?
set -e
[[ "$rc" -eq 0 ]] && grep -q 'no new findings' <<<"$out" \
  && pass "control then a baselined-only scan passes" || { fail "baselined scan did not pass (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- a NEW finding fails ----------------------------------------------------
stub semgrep 'if [[ "${SEC_SEMGREP_PHASE:-}" == control ]]; then echo "{\"results\":[{\"check_id\":\"control-eval\",\"path\":\"bad.js\"}]}"; else echo "{\"results\":[{\"check_id\":\"rule.a\",\"path\":\"csi-spl-api/x.go\"},{\"check_id\":\"rule.b\",\"path\":\"csi-spl-wui/y.ts\"}]}"; fi'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SEMGREP_ROOT="$ROOT" do_sec_semgrep 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'NEW finding' <<<"$out" \
  && pass "a new semgrep finding fails the gate" || fail "new finding did not fail (rc=$rc)"

# --- a count below its baseline line fails (r5-05) ---------------------------
printf '# h\nrule.a|csi-spl-api/x.go|2\n' >"$ROOT/.semgrep-baseline.txt"
stub semgrep 'if [[ "${SEC_SEMGREP_PHASE:-}" == control ]]; then echo "{\"results\":[{\"check_id\":\"control-eval\",\"path\":\"bad.js\"}]}"; else echo "{\"results\":[{\"check_id\":\"rule.a\",\"path\":\"csi-spl-api/x.go\"}]}"; fi'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SEMGREP_ROOT="$ROOT" SEC_SEMGREP_DIRS=csi-spl-api do_sec_semgrep 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'lower this line' <<<"$out" \
  && pass "a count below its baseline line fails" || fail "a baseline above the count passed (rc=$rc)"
set +e
out=$(PATH="$T/bin:$PATH" SEC_SEMGREP_ROOT="$ROOT" SEC_SEMGREP_DIRS=csi-spl-wui do_sec_semgrep 2>&1); rc=$?
set -e
[[ "$rc" -eq 0 ]] && pass "a line outside the scanned dirs is not held below" || fail "a line outside the scan failed (rc=$rc)"

# --- SPL-7792: a ruleset changed upstream is named, and is not our finding -----
printf '# h\nrule.a|csi-spl-api/x.go|1\n' >"$ROOT/.semgrep-baseline.txt"
# scan <want rc> <name> <want text|-> <unwanted text|-> <rule>... : the scan finds each rule once in x.go
scan() {
  local want="$1" name="$2" yes="$3" no="$4" r res="" rc=0; shift 4
  for r in "$@"; do res+="${res:+,}{\"check_id\":\"$r\",\"path\":\"csi-spl-api/x.go\"}"; done
  stub semgrep "if [[ \$SEC_SEMGREP_PHASE == control ]]; then echo '{\"results\":[{}]}'; else echo '{\"results\":[$res],\"paths\":{\"scanned\":[${SCANNED-1}]}}'; fi"
  out=$(PATH="$T/bin:$PATH" SEC_SEMGREP_ROOT="$ROOT" do_sec_semgrep 2>&1) || rc=$?
  if [[ "$rc" -eq "$want" ]] && { [[ "$yes" == - ]] || grep -q -- "$yes" <<<"$out"; } && { [[ "$no" == - ]] || ! grep -q -- "$no" <<<"$out"; }
  then pass "$name"; else fail "$name (rc=$rc)"; sed 's/^/    | /' <<<"$out"; fi
}
OURS='NEW finding(s)'
scan 1 "no record yet: a finding is ours, and the run says it cannot tell" 'p/two is not in' 'RULES CHANGED' rule.a rule.c
SEC_SEMGREP_WRITE_BASELINE=1 scan 0 "a triage writes the record" - - rule.a
scan 0 "the recorded rules pass" - 'changed upstream' rule.a
scan 1 "a planted finding of ours is ours" "$OURS" 'RULES CHANGED' rule.a rule.c
ruleset two rule.c=2
scan 0 "a changed ruleset with no finding is named and passes" 'changed upstream: p/two' 'upstream: p/one' rule.a
scan 1 "a changed rule's finding names the ruleset, not us" 'RULES CHANGED, in p/two' "$OURS" rule.a rule.c
scan 1 "both in one run: ours is still ours" "$OURS" - rule.a rule.b rule.c
grep -A1 'RULES CHANGED' <<<"$out" | grep 'NEW rule.c' >/dev/null && grep -A1 "$OURS" <<<"$out" | grep 'NEW rule.b' >/dev/null \
  && pass "each finding sits under its own verdict" || fail "verdicts mixed: $out"
ruleset one rule.b=1
SEC_SEMGREP_DIRS=csi-spl-api scan 1 "a removed rule's baseline line is the rules' doing" 'LOWER rule.a' 'lower this line'
SCANNED='' scan 1 "a scan of no files fails" 'scanned no file' - rule.a
: >"$REG/two"; scan 1 "an empty ruleset fails" 'p/two holds no rules' - rule.a
rm "$REG/two"; scan 1 "a registry with no answer fails" 'could not download the ruleset p/two' - rule.a

# --- the workflow actually invokes the action -------------------------------
if [[ -f "$WF" ]]; then
  miss=0
  for needle in 'do_sec_semgrep' "semgrep==$_SEC_SEMGREP_VER" 'p/owasp-top-ten'; do
    grep -qF "$needle" "$WF" || { fail "workflow missing $needle"; miss=1; }
  done
  (( miss )) || pass "61_semgrep.yml installs the pinned semgrep and runs the action"
else
  fail "no workflow at $WF"
fi

[[ "$fails" -eq 0 ]] && echo "PASS: all sec-semgrep.tst.sh assertions"
exit "$fails"
