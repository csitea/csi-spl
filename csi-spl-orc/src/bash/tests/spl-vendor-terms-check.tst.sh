#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: test do_spl_vendor_terms_check (spec 159 row T9, SPL-4097):
# monthly, fetch the nine URLs of spec 159 section 4.1, compare the quoted
# sentences, open an issue when one changes or goes missing.
#
# Red controls:
# - A page fixture with one quote edited -> issue opened; unchanged fixture -> none.
# - A fetch error (timeout exit 28) -> not measured, NO issue opened.
# - An HTTP error (404 / curl exit 22) -> not measured, NO issue opened.
# - Second run with same finding -> dedup detects open issue, NO duplicate opened.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

# 1. Manifest and script checks
grep -qE "^vendor-terms-check +\| [^|]+ +\| src/bash/scripts/vendor-terms-check-cron.sh +\| vendor-terms-check/cron.log" \
  "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" &&
  pass "1. the box-crons manifest carries the vendor-terms-check row" ||
  fail "1. vendor-terms-check row missing in box-crons.manifest"

[[ -x "$PROJ_ROOT/src/bash/scripts/vendor-terms-check-cron.sh" ]] &&
  pass "2. vendor-terms-check-cron.sh exists and is executable" ||
  fail "2. vendor-terms-check-cron.sh missing or not executable"

[[ -f "$PROJ_ROOT/src/bash/run/spl-vendor-terms-check.func.sh" ]] &&
  pass "3. spl-vendor-terms-check.func.sh exists" ||
  fail "3. spl-vendor-terms-check.func.sh missing"

# Setup test fixtures
mkdir -p "$T/fixtures" "$T/state/dev/desk/t1/box-desk/spool/CLE-00"

cat >"$T/fixtures/claude.html" <<'EOFIX'
<!DOCTYPE html>
<html>
<body>
<p>Each end user must authenticate with their own Anthropic API key, Claude subscription plan credentials, or 3P inference provider credential</p>
<p>Anthropic does not permit third-party developers to offer Claude.ai login into their own applications, or to route requests through Free, Pro, or Max plan credentials on behalf of their users.</p>
<p>Moreover, developers may not collect, store, or intermediate Claude.ai credentials or session tokens — sign-in to a Claude account must complete through Anthropic’s own flow.</p>
<p>Nor does it prevent an end user from signing in to the unmodified Claude Code binary with their own Claude subscription, including where a platform hosts Claude Code</p>
<p><strong>Customers may not pay for, resell, or intermediate Claude usage on their end users’ behalf.</strong></p>
</body>
</html>
EOFIX

cat >"$T/fixtures/grok-consumer.html" <<'EOFIX'
<html><body>You may not share your account credentials or make your account available to anyone else</body></html>
EOFIX

cat >"$T/fixtures/grok-enterprise.html" <<'EOFIX'
<html><body>Customer will ensure that each Permitted User keeps its user credentials strictly confidential and does not share them with any unauthorized person.</body></html>
EOFIX

cat >"$T/fixtures/mistral-consumer.html" <<'EOFIX'
<html><body>You may not make your account credentials available to third parties</body></html>
EOFIX

cat >"$T/fixtures/mistral-commercial.html" <<'EOFIX'
<html><body>Section 2.2: (i) integrate or combine Vibe with your own products you offer to third-parties including any other software, hardware, or other technology, nor grant any third party access to the Mistral AI Products without our prior written authorization</body></html>
EOFIX

cat >"$T/fixtures/agy-gemini-cli.html" <<'EOFIX'
<html><body>Directly accessing the services powering Gemini CLI (for example, the Gemini Code Assist service) using third-party software, tools, or services (for example, using OpenClaw with Gemini CLI OAuth) is a violation of applicable terms and policies.</body></html>
EOFIX

cat >"$T/fixtures/agy-terms.html" <<'EOFIX'
<html><body>Using third party software, tools, or services to access the Service (e.g. using OpenClaw with Antigravity OAuth) is a breach of this Agreement.</body></html>
EOFIX

cat >"$T/fixtures/agy-api.html" <<'EOFIX'
<html><body><p>You may only access the Services (or make API Clients available to users) within an <a href="/available_regions">available region</a>.</p></body></html>
EOFIX

cat >"$T/fixtures/qwen.html" <<'EOFIX'
<html><body>
<p>free tier discontinued 2026-04-15</p>
<p>When using your own API key, you are subject to the terms and privacy policies of your chosen API provider</p>
</body></html>
EOFIX

# Setup fake fetcher script
cat >"$T/fakefetch" <<'EOFIX'
#!/bin/sh
url="$1"
case "$url" in
  *code.claude.com*) cat "$FIXTURES/claude.html" ;;
  *x.ai/legal/terms-of-service-enterprise*) cat "$FIXTURES/grok-enterprise.html" ;;
  *x.ai/legal/terms-of-service*) cat "$FIXTURES/grok-consumer.html" ;;
  *mistral.ai/terms/commercial*) cat "$FIXTURES/mistral-commercial.html" ;;
  *mistral.ai/terms/row*) cat "$FIXTURES/mistral-consumer.html" ;;
  *gemini-cli*) cat "$FIXTURES/agy-gemini-cli.html" ;;
  *antigravity.google*) cat "$FIXTURES/agy-terms.html" ;;
  *ai.google.dev*) cat "$FIXTURES/agy-api.html" ;;
  *qwen-code*) cat "$FIXTURES/qwen.html" ;;
  *) echo "Unknown URL: $url" >&2; exit 1 ;;
esac
EOFIX
chmod +x "$T/fakefetch"

# Setup fake issue script (supports create and list)
cat >"$T/fakeissue" <<'EOFIX'
#!/bin/sh
cmd="${1:-create}"
case "$cmd" in
  list)
    cat "${FAKE_LIST:-/dev/null}" 2>/dev/null || echo '{"result":{"issues":[]}}'
    ;;
  create|*)
    echo "--- ISSUE CALL ---" >>"$FAKE_LOG"
    printf "%s|" "$@" >>"$FAKE_LOG"
    echo >>"$FAKE_LOG"
    echo '{"key":"SPL-9999","ok":true}'
    ;;
esac
EOFIX
chmod +x "$T/fakeissue"

base=(
  VENDOR_TERMS_FETCH_CMD="$T/fakefetch"
  VENDOR_TERMS_ISSUE_CMD="$T/fakeissue"
  VENDOR_TERMS_EPIC="SPL-2398"
  VENDOR_TERMS_DISCUSSIONS="f8f9dfcc-659a-480d-bc7f-1cffd5fb38b9"
  FIXTURES="$T/fixtures"
  FAKE_LOG="$T/issue.log"
  FAKE_LIST="$T/existing.json"
  TENANT_ID="t1"
  DESK_AGENT="c-001"
)

# Test 4: Unchanged fixtures -> NO issue opened
: >"$T/issue.log"
: >"$T/existing.json"
out=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" DRY_RUN=0 2>&1)
rc=$?
if [[ $rc -eq 0 && ! -s "$T/issue.log" && "$out" == *"OK"* ]]; then
  pass "4. unchanged fixtures -> 0 issues opened, clean exit"
else
  fail "4. unchanged fixtures failed (rc=$rc): $out; issue log: $(cat "$T/issue.log")"
fi

# Test 5: RED CONTROL - a page fixture with one quote edited -> issue opened
sed -i "s/You may not share/You are welcome to share/" "$T/fixtures/grok-consumer.html"

# In DRY_RUN=1: plan logged, no issue command executed
: >"$T/issue.log"
out_dry=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" DRY_RUN=1 2>&1)
rc_dry=$?
if [[ $rc_dry -eq 1 && ! -s "$T/issue.log" && "$out_dry" == *"PLAN"* ]]; then
  pass "5. red control dry run -> plans issue, calls no issue command"
else
  fail "5. red control dry run failed (rc=$rc_dry): $out_dry; issue log: $(cat "$T/issue.log")"
fi

# In DRY_RUN=0: issue command IS executed
: >"$T/issue.log"
out_live=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" DRY_RUN=0 2>&1)
rc_live=$?
if [[ $rc_live -eq 1 && -s "$T/issue.log" && "$out_live" == *"ISSUE"* ]]; then
  pass "6. red control live -> issue opened when quote edited"
else
  fail "6. red control live failed (rc=$rc_live): $out_live; issue log: $(cat "$T/issue.log")"
fi

# Verify the issue call details
if grep -q "SPL-2398" "$T/issue.log" &&
   grep -q "159-byo-ai-keys" "$T/issue.log" &&
   grep -q "f8f9dfcc" "$T/issue.log" &&
   grep -q "Fingerprints:" "$T/issue.log"; then
  pass "7. opened issue cites epic SPL-2398, spec 159, topic, and stable fingerprint"
else
  fail "7. opened issue missing required epic, spec, topic or fingerprint: $(cat "$T/issue.log")"
fi
# SPL-8203: the description carries its own Context / Why line (the hub
# refuses a new issue without it). RED without the line in _spl_vendor_terms_create_issue.
if grep -q "^Context / Why: a vendor's published terms changed or could not be read, so the fleet must re-check" "$T/issue.log"; then
  pass "8. SPL-8203: the opened issue's description carries a Context / Why line"
else
  fail "8. no Context / Why line: $(cat "$T/issue.log")"
fi
# SPL-8204: and its Scope & Non-Goals line. RED without it in _spl_vendor_terms_create_issue.
if grep -q "^Scope & Non-Goals: in scope: re-read that vendor's changed terms" "$T/issue.log"; then
  pass "8. SPL-8204: the opened issue's description carries a Scope & Non-Goals line"
else
  fail "8. no Scope & Non-Goals line: $(cat "$T/issue.log")"
fi
# SPL-8205: and its Acceptance Criteria line. RED without it in _spl_vendor_terms_create_issue.
if grep -q "^Acceptance Criteria: the vendor's current terms are read and recorded" "$T/issue.log"; then
  pass "8. SPL-8205: the opened issue's description carries an Acceptance Criteria line"
else
  fail "8. no Acceptance Criteria line: $(cat "$T/issue.log")"
fi
# SPL-8206: and its Traceability anchor line. RED without it in _spl_vendor_terms_create_issue.
if grep -q "^Traceability anchor: epic SPL-2398, spec csi-spl-doc/specs/159-byo-ai-keys, discussion f8f9dfcc-" "$T/issue.log"; then
  pass "8. SPL-8206: the opened issue's description carries a Traceability anchor line"
else
  fail "8. no Traceability anchor line: $(cat "$T/issue.log")"
fi
# SPL-8207: and its Type & Priority line. RED without it in _spl_vendor_terms_create_issue.
if grep -q "^Type & Priority: Chore, prio 2" "$T/issue.log"; then
  pass "8. SPL-8207: the opened issue's description carries a Type & Priority line"
else
  fail "8. no Type & Priority line: $(cat "$T/issue.log")"
fi

# Test 8: Missing quote (quote removed completely) -> issue opened
sed -i "/You are welcome to share/d" "$T/fixtures/grok-consumer.html"
: >"$T/issue.log"
out_missing=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" DRY_RUN=0 2>&1)
rc_missing=$?
if [[ $rc_missing -eq 1 && -s "$T/issue.log" ]]; then
  pass "8. red control missing quote -> issue opened"
else
  fail "8. missing quote failed (rc=$rc_missing): $out_missing; issue log: $(cat "$T/issue.log")"
fi

# Restore fixtures for fetch error & HTTP error tests
if ! grep -q "You may not share" "$T/fixtures/grok-consumer.html"; then
  echo "<html><body>You may not share your account credentials or make your account available to anyone else</body></html>" >"$T/fixtures/grok-consumer.html"
fi

# Test 9: W1 - Fetch error (e.g. exit 28 timeout) -> reported as not measured, NO issue opened
cat >"$T/failfetch_timeout" <<'EOFIX'
#!/bin/sh
exit 28
EOFIX
chmod +x "$T/failfetch_timeout"

: >"$T/issue.log"
out_fe=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" VENDOR_TERMS_FETCH_CMD="$T/failfetch_timeout" DRY_RUN=0 2>&1)
rc_fe=$?
if [[ $rc_fe -eq 0 && ! -s "$T/issue.log" && "$out_fe" == *"not measured"* ]]; then
  pass "9. fetch error (exit 28) -> reported as not measured, 0 issues opened (rc=0)"
else
  fail "9. fetch error failed (rc=$rc_fe): $out_fe; issue log: $(cat "$T/issue.log")"
fi

# Test 10: W2 - HTTP error (e.g. 404 / curl exit 22) -> reported as not measured, NO issue opened
cat >"$T/failfetch_404" <<'EOFIX'
#!/bin/sh
exit 22
EOFIX
chmod +x "$T/failfetch_404"

: >"$T/issue.log"
out_404=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" VENDOR_TERMS_FETCH_CMD="$T/failfetch_404" DRY_RUN=0 2>&1)
rc_404=$?
if [[ $rc_404 -eq 0 && ! -s "$T/issue.log" && "$out_404" == *"not measured"* ]]; then
  pass "10. HTTP error (exit 22) -> reported as not measured, 0 issues opened (rc=0)"
else
  fail "10. HTTP error failed (rc=$rc_404): $out_404; issue log: $(cat "$T/issue.log")"
fi

# Test 11: W3 - Duplicate issue guard
# Step A: Edit grok fixture, run 1 with no open issues -> issue is created
sed -i "s/You may not share/You are welcome to share/" "$T/fixtures/grok-consumer.html"
: >"$T/issue.log"
: >"$T/existing.json"
out_r1=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" DRY_RUN=0 2>&1)
rc_r1=$?
count_r1=$(grep -c '^--- ISSUE CALL ---' "$T/issue.log" || true)
if [[ $rc_r1 -eq 1 && $count_r1 -eq 1 ]]; then
  pass "11a. duplicate guard: run 1 opens issue"
else
  fail "11a. duplicate guard run 1 failed (rc=$rc_r1): $out_r1; count: $count_r1"
fi

# Extract fingerprint created in run 1
created_desc=$(cat "$T/issue.log")
fp=$(python3 -c "import re, sys; m=re.search(r'Fingerprint[s]*[:\`\s]+([a-f0-9]{12})', sys.argv[1]); print(m.group(1) if m else '')" "$created_desc")

# Populate existing issues list with open issue SPL-9999 containing that fingerprint
cat >"$T/existing.json" <<EOJSON
{"result":{"issues":[{"key":"SPL-9999","title":"Vendor terms changed: grok","description":"Fingerprints: $fp","status":"todo"}]}}
EOJSON

# Step B: Run 2 with the same finding -> open issue found -> NO duplicate created
out_r2=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" DRY_RUN=0 2>&1)
rc_r2=$?
count_r2=$(grep -c '^--- ISSUE CALL ---' "$T/issue.log" || true)
if [[ $rc_r2 -eq 0 && $count_r2 -eq 1 && "$out_r2" == *"open issue already exists"* ]]; then
  pass "11b. duplicate guard: run 2 detects open issue SPL-9999, skips creation (rc=0)"
else
  fail "11b. duplicate guard run 2 failed (rc=$rc_r2): $out_r2; issue count: $count_r2"
fi

# Step C: RED CONTROL for duplicate guard: without open issue in list -> creates issue
: >"$T/existing.json"
out_ctrl=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" DRY_RUN=0 2>&1)
rc_ctrl=$?
count_ctrl=$(grep -c '^--- ISSUE CALL ---' "$T/issue.log" || true)
if [[ $rc_ctrl -eq 1 && $count_ctrl -eq 2 ]]; then
  pass "11c. red control: clearing existing issue causes creation (count=2)"
else
  fail "11c. red control failed: count=$count_ctrl, out=$out_ctrl"
fi

exit "$fails"
