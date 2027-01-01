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
<p>Anthropic does not permit third-party developers to offer Claude.ai login into their own applications, or to route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users.</p>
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
<html><body>Do not abuse, harm, interfere with, or disrupt the Service. This includes, but is not limited to: (a) using entitlements or credentials (such as OAuth tokens) provided by the Antigravity service directly within third-party software, tools, or services outside the official Antigravity runtime; (b) modifying or bypassing the Antigravity runtime, or repurposing the Antigravity harness to act as a raw model proxy for an external agent loop or inference backend; or (c) sharing, pooling, or reselling individual entitlements across multiple users. However, running the unmodified Antigravity harness through its supported interfaces—such as wrapping it with a third-party user interface (e.g., via agent client protocol), calling it as a tool or subagent from another harness, using the Antigravity CLI in headless mode, or configuring it through supported customization and extension mechanisms (such as custom agents, MCP servers, skills, rules, hooks, plugins, or supported prompt extensions)—is permitted.</body></html>
EOFIX

cat >"$T/fixtures/agy-api.html" <<'EOFIX'
<html><body><p>You may only access the Services (or make API Clients available to users) within an <a href="/available_regions">available region</a>.</p></body></html>
EOFIX

cat >"$T/fixtures/qwen.html" <<'EOFIX'
<html><body>
<p><a href="/a">Qwen Account with Subscription</a> is separate from the legacy free Qwen OAuth allowance, which was discontinued on 2026-04-15.</p>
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
    exit "${FAKE_LIST_RC:-0}"
    ;;
  create|*)
    echo "--- ISSUE CALL ---" >>"$FAKE_LOG"
    printf "%s|" "$@" >>"$FAKE_LOG"
    echo >>"$FAKE_LOG"
    [ "${FAKE_CREATE_RC:-0}" = 0 ] || { echo "FATAL hub refused"; exit "$FAKE_CREATE_RC"; }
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
if [[ $rc_live -eq 0 && -s "$T/issue.log" && "$out_live" == *"ISSUE"* ]]; then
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
# SPL-9355 (spec 135 P2-05g): the five attributes are sent as fields, by both
# ways of filing, over a caller's own values, and the description has none of
# the five lines. RED while _spl_vendor_terms_create_issue writes the lines.
FIVE='(Context / Why|Scope & Non-Goals|Acceptance Criteria|Traceability anchor|Type & Priority):'
title=$'-x "q" \'s\nnew'
cat >"$T/want" <<EOFIX
--context=a vendor's published terms changed or could not be read, so the fleet must re-check that its use of that vendor is still allowed (-x "q" 's|new)
--scope=in scope: re-read that vendor's changed terms and record whether its use stays allowed; out of scope: changing which vendor does what, its own issue
--acceptance=the vendor's current terms are read and recorded, with a yes or no on whether the fleet's use of that vendor stays allowed
--anchor=epic SPL-1, spec csi-spl-doc/specs/159-byo-ai-keys, discussion d1
--type=Chore
--priority=5
--description=Spec: s|rest
EOFIX
# shellcheck disable=SC2016 # the snippet is expanded by in_orc's shell
file_it='do_spl_issue_create() { spl_issue_field_args create | tr "\0\n" "\n|" | sed "N;s/\n/=/" >"$OUT"; }
  _spl_vendor_terms_create_issue "$VT_TITLE" SPL-1 d1 $'"'Spec: s\nrest'"' t1 c-001'
cat >"$T/argsissue" <<'EOFIX'
#!/bin/bash
shift
printf '%s\0' "$@" | tr '\0\n' '\n|' | sed "N;s/\n/=/" >"$OUT"
printf '%s\n' "$ISSUE_CONTEXT" "$ISSUE_SCOPE" "$ISSUE_ACCEPTANCE" "$ISSUE_ANCHOR" "$ISSUE_TYPE_PRIO" >"$OUT.env"
EOFIX
chmod +x "$T/argsissue"
for way in "" "$T/argsissue"; do
  : >"$T/args"
  SNIPPET="$file_it" in_orc OUT="$T/args" VT_TITLE="$title" VENDOR_TERMS_ISSUE_CMD="$way" VENDOR_TERMS_PRIORITY=5 \
    ISSUE_CONTEXT=stale ISSUE_SCOPE=stale ISSUE_ACCEPTANCE=stale ISSUE_ANCHOR=stale ISSUE_TYPE_PRIO=Bug >"$T/o" 2>&1
  missing="$(grep -vxFf "$T/args" "$T/want")"
  [[ -z "$missing" ]] && ! grep -qE "$FIVE" "$T/args" &&
    pass "8. SPL-9355: $([[ -n "$way" ]] && echo VENDOR_TERMS_ISSUE_CMD || echo the action) gets the five as fields, the description has none of their lines" ||
    fail "8. SPL-9355 (${way:-the action}): not sent: $missing; args: $(cat "$T/args") out: $(cat "$T/o")"
done
grep -qxF "Chore, prio 5" "$T/args.env" && ! grep -qx "stale" "$T/args.env" && [[ "$(grep -c . "$T/args.env")" == 6 ]] &&
  pass "8. SPL-9355: VENDOR_TERMS_ISSUE_CMD has the five in its environment too" || fail "8. env: $(cat "$T/args.env" 2>&1)"

# Test 8: Missing quote (quote removed completely) -> issue opened
sed -i "/You are welcome to share/d" "$T/fixtures/grok-consumer.html"
: >"$T/issue.log"
out_missing=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" DRY_RUN=0 2>&1)
rc_missing=$?
if [[ $rc_missing -eq 0 && -s "$T/issue.log" ]]; then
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
if [[ $rc_r1 -eq 0 && $count_r1 -eq 1 ]]; then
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
if [[ $rc_ctrl -eq 0 && $count_ctrl -eq 2 ]]; then
  pass "11c. red control: clearing existing issue causes creation (count=2)"
else
  fail "11c. red control failed: count=$count_ctrl, out=$out_ctrl"
fi

# Test 12: SPL-10358 - a refused create says FATAL, never "opened", rc not 0
: >"$T/issue.log"
out=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" FAKE_CREATE_RC=1 DRY_RUN=0 2>&1); rc=$?
if [[ $rc -ne 0 && -s "$T/issue.log" && "$(tail -1 <<<"$out")" == *"FATAL"*"not filed"* && "$out" != *"ISSUE opened"* ]]; then
  pass "12. a refused create -> FATAL not filed, never 'opened', rc=$rc"
else
  fail "12. refused create (rc=$rc): $out"
fi

# Test 13: SPL-10358 - a failed list stops before the create, dry run included
for dry in 0 1; do
  : >"$T/issue.log"
  out=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" FAKE_LIST_RC=1 DRY_RUN=$dry 2>&1); rc=$?
  if [[ $rc -ne 0 && ! -s "$T/issue.log" && "$out" == *"FATAL"*"could not be listed"* && "$out" != *"PLAN"* ]]; then
    pass "13. a failed list (DRY_RUN=$dry) -> FATAL, no create, rc=$rc"
  else
    fail "13. failed list DRY_RUN=$dry (rc=$rc): $out; issue log: $(cat "$T/issue.log")"
  fi
done

# Test 14: SPL-10358 - the desk lives under another user: the create re-runs as
# that user, as the list does; that run's refusal is this run's refusal.
cat >"$T/as" <<'EOFIX'
#!/bin/bash
printf '%s\n' "$@" >"$OUT"
exit "${AS_RC:-0}"
EOFIX
chmod +x "$T/as"
# shellcheck disable=SC2016 # the snippet is expanded by in_orc's shell
hop='spl_desk_issue_hop_user() { SPL_DESK_ISSUE_HOP_TO=deskuser; }; do_spl_issue_create() { echo HERE; }
  _spl_vendor_terms_create_issue "a title" SPL-1 d1 "Spec: s" t1 c-001'
for want in 0 1; do
  out=$(SNIPPET="$hop" in_orc OUT="$T/args" AS_RC=$want SPL_DESK_AS_CMD="$T/as" DESK_BOX=box-a ENV=prd 2>&1); rc=$?
  missing="$(printf '%s\n' deskuser ENV=prd TENANT_ID=t1 DESK_BOX=box-a DESK_AGENT=c-001 DRY_RUN=0 'ISSUE_TITLE=a title' \
    ISSUE_EPIC=SPL-1 ISSUE_DISCUSSIONS=d1 'ISSUE_DESCRIPTION=Spec: s' ISSUE_PRIORITY=2 do_spl_issue_create | grep -vxFf "$T/args")"
  if [[ $rc -eq $want && -z "$missing" && "$out" != *HERE* ]] && grep -q '^ISSUE_ANCHOR=epic SPL-1' "$T/args" &&
     { [[ $want -eq 0 ]] && [[ "$out" == *"ISSUE opened"* ]] || [[ $want -ne 0 && "$out" != *"ISSUE opened"* ]]; }; then
    pass "14. a desk under another user: the create re-runs as that user, its rc $want is kept"
  else
    fail "14. hop rc $want (rc=$rc): missing: $missing; out: $out"
  fi
done

# --- SPL-10358, the reader: a markdown link is its visible text; an unreadable page is named ---
# vt MODE PAGE QUOTE... : run the checker on one-page tables; MODE is the fetcher's exit code or "once"
cat >"$T/onefetch" <<'EOFIX'
#!/bin/sh
echo "$1" >>"$TRIES"
case "$MODE:$1" in once:*) [ "$(wc -l <"$TRIES")" -gt 1 ] || exit 28 ;; 0:*|*:*good*) ;; *) exit "$MODE" ;; esac
cat "$PAGE"
EOFIX
chmod +x "$T/onefetch"
vt() {
  local mode="$1" q; printf '%s\n' "$2" >"$T/page"; shift 2
  echo '### 4.1 The vendors'"'"' own words' >"$T/spec.md"
  for q in "$@"; do echo "| \`v\` | a | b | $q |"; done >>"$T/spec.md"
  : >"$T/tries"; rm -f "$T/r.json"
  out="$(MODE="$mode" PAGE="$T/page" TRIES="$T/tries" VENDOR_TERMS_FETCH_CMD="$T/onefetch" \
    python3 "$PROJ_ROOT/src/bash/scripts/vendor-terms-check.py" --spec "$T/spec.md" --report "$T/r.json" 2>&1)"; rc=$?
}
B='`https://example.com/bad`' G='`https://example.com/good`'
while IFS='~' read -r want name page quote; do
  vt 0 "$page" "$B: \"$quote\""
  [[ $rc -eq $want ]] && pass "15. $name -> rc $want" || fail "15. $name: rc=$rc, want $want: $out"
done <<'EOFIX'
0~a link inside the quote~Use it within an [available region](/docs/regions) only.~Use it within an available region only.
0~a link at the end, markdown in an html page~<html><p>x</p>Use it within an [available region](/docs/regions).</html>~within an available region.
0~a link with a title, parentheses in its address~See [the terms](/a_(b) "Our terms") now.~See the terms now.
0~brackets in the link text~See [the [new] terms](/a) and [the \[old\] ones](/b) now.~See the [new] terms and the [old] ones now.
0~an image, and an image link~See ![logo](/l.png) the [![alt](/i.png)](/a) terms now.~See the terms now.
0~a quote with a gap around a link~Use [tools](/t) or [other tools](/o) is a breach.~Use tools [...] is a breach.
0~a plain page, brackets before a parenthesis~See item [1](b) of the list.~See item [1](b) of the list.
1~RED CONTROL: one word differs~Use it within a [supported region](/docs/regions) only.~Use it within a available region only.
1~RED CONTROL: the words stand only in the address~Use it [here](/available-region) only.~Use it available-region only.
EOFIX

for code in 28 22; do
  vt "$code" "x" "$B: \"gone\"" "$B: \"also gone\""
  [[ $rc -eq 0 && "$(wc -l <"$T/tries")" == 2 && "$(grep -c "^WARN could not be read.*example.com/bad: .*code $code" <<<"$out")" == 1 && "$out" == *"1 page(s) could not be read"* ]] &&
    pass "16. only unreadable pages (exit $code), one address twice -> 2 tries, 1 WARN with address and cause, no finding" ||
    fail "16. exit $code: rc=$rc tries=$(wc -l <"$T/tries") $out"
done
vt once "the words" "$B: \"the words\""
[[ $rc -eq 0 && "$out" == *"OK vendor"* && "$out" != *"could not be read"* ]] && pass "17. a page read on the second try -> OK, no WARN" || fail "17. second try: rc=$rc $out"
vt 28 "new words" "$B: \"unread\"" "$G: \"old words\""
python3 - "$T/r.json" <<'EOFIX' && [[ $rc -eq 1 ]] && pass "18. one changed, one unreadable -> the report names both, only the changed one is a finding" || fail "18. rc=$rc $out"
import json, sys
r = json.load(open(sys.argv[1]))
changed, unread = r["description"].split("### Could not be read")
assert r["missing_count"] == 1 and "/good" in changed and "/bad" not in changed and "/bad" in unread
EOFIX
fp="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["fingerprints"][0])' "$T/r.json")"
for have in "" "{\"issues\":[{\"key\":\"SPL-9999\",\"description\":\"$fp\",\"status\":\"todo\"}]}"; do
  echo "$have" >"$T/existing.json"
  out=$(SNIPPET="do_spl_vendor_terms_check" in_orc "${base[@]}" MODE=28 PAGE="$T/page" TRIES="$T/tries" \
    VENDOR_TERMS_SPEC="$T/spec.md" VENDOR_TERMS_FETCH_CMD="$T/onefetch" DRY_RUN=1 2>&1)
  [[ "$out" == *"WARN could not be read"*"/bad"*"${have:+open issue already exists}"* && ( -n "$have" || "$out" == *PLAN* ) ]] &&
    pass "19. the action's log names the unreadable page beside a changed one${have:+, also when its issue is open}" || fail "19. (${have:-no open issue}) $out"
done

exit "$fails"
