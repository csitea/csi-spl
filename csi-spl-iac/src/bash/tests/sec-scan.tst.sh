#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_sec_scan fails closed, and each scanner's control can fail.
#          The tools here are stubs. A green stub that never reports a
#          finding must NOT let the action pass: that is the control.
#          The real govulncheck / pnpm / gitleaks / trivy run from
#          .github/workflows/15_sec-deps-secrets.yml, which calls this action.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
FUNC="$PROJ_ROOT/src/bash/run/sec-scan.func.sh"
WF="$APP_ROOT/.github/workflows/15_sec-deps-secrets.yml"

fails=0
# CI tidies the control module. The stub must not download one.
export SEC_SCAN_GO_TIDY=0

require_action "$FUNC"

do_log() { printf '%s\n' "$*"; }
# shellcheck source=../run/sec-scan.func.sh
source "$FUNC"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

mk_root() {
  local d="$1"
  mkdir -p "$d/csi-spl-api/src/go/spool-hub-api" "$d/csi-spl-wui"
  printf 'module example.com/hub\n\ngo 1.25.0\n' >"$d/csi-spl-api/src/go/spool-hub-api/go.mod"
  printf 'lockfileVersion: '\''9.0'\''\n' >"$d/csi-spl-wui/pnpm-lock.yaml"
  printf 'title = "t"\n[extend]\nuseDefault = true\n' >"$d/.gitleaks.toml"
  git -C "$d" init -q
  git -C "$d" -c user.email=sec-scan@example.com -c user.name="Sec Scan" add .
  git -C "$d" -c user.email=sec-scan@example.com -c user.name="Sec Scan" commit -qm init
}

run_scan() {
  local which="$1"
  reset_bin
  shift
  # remaining args are name=body pairs? we pass a setup function name
  PATH="$T/bin:$PATH" SEC_SCAN="$which" SEC_SCAN_ROOT="$ROOT" \
    SEC_SCAN_IMAGES="example.invalid/none:test" \
    "$@"
}

ROOT=$(mktemp -d)
mk_root "$ROOT"

# --- SEC_SCAN is required ----------------------------------------------------
out=$(SEC_SCAN='' SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1) || rc=$?
rc=${rc:-0}
# the command substitution resets rc if we are not careful. Re-run:
set +e
out=$(SEC_SCAN='' SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
set +e
[[ "$rc" -ne 0 ]] && grep -q 'SEC_SCAN must be one of' <<<"$out" \
  && pass "a missing SEC_SCAN is refused" \
  || fail "a missing SEC_SCAN was not refused (rc=$rc)"
set -e

# --- go: control that exits 0 fails the action (proved nothing) -------------
stub govulncheck 'exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=go SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'control:' <<<"$out" \
  && pass "CONTROL: govulncheck that finds nothing fails the action" \
  || fail "CONTROL: a silent govulncheck was accepted (rc=$rc)"

# --- go: control exit 3 and a clean scan passes -----------------------------
stub govulncheck 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then exit 3; fi; exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=go SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -eq 0 ]] && grep -q 'no reachable vulnerabilities' <<<"$out" \
  && pass "govulncheck control exit 3 then a clean scan passes" \
  || { fail "clean govulncheck did not pass (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- go: reachable findings fail --------------------------------------------
stub govulncheck 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then exit 3; fi; echo "Vulnerability #1"; exit 3'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=go SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'reachable vulnerabilities' <<<"$out" \
  && pass "reachable govulncheck findings fail the gate" \
  || fail "reachable findings did not fail (rc=$rc)"

# --- go: missing binary fails ------------------------------------------------
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=go SEC_SCAN_ROOT="$ROOT" SEC_SCAN_GO_BIN=not-a-govulncheck do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'not on PATH' <<<"$out" \
  && pass "a missing govulncheck fails closed" \
  || fail "a missing govulncheck did not fail closed (rc=$rc)"

# --- wui: control audit that exits 0 fails ----------------------------------
stub pnpm 'if [[ "$1" == install ]]; then printf "lock\n" > pnpm-lock.yaml; exit 0; fi; exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=wui SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'control:' <<<"$out" \
  && pass "CONTROL: pnpm audit that finds nothing fails the action" \
  || fail "CONTROL: a silent pnpm audit was accepted (rc=$rc)"

# --- wui: control reports a vuln, the tree is clean -------------------------
stub pnpm 'if [[ "$1" == install ]]; then printf "lock\n" > pnpm-lock.yaml; exit 0; fi
if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "1 vulnerabilities found"; echo "Severity: 1 critical"; exit 1; fi
echo "No known vulnerabilities found"; exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=wui SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -eq 0 ]] && grep -q 'no moderate' <<<"$out" \
  && pass "pnpm audit control then a clean tree passes" \
  || { fail "clean pnpm audit did not pass (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- wui: a real advisory fails ---------------------------------------------
stub pnpm 'if [[ "$1" == install ]]; then printf "lock\n" > pnpm-lock.yaml; exit 0; fi
if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "1 vulnerabilities found"; echo "critical"; exit 1; fi
echo "1 vulnerabilities found"; echo "high"; exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=wui SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'pnpm audit failed' <<<"$out" \
  && pass "a pnpm advisory fails the gate" \
  || fail "a pnpm advisory did not fail (rc=$rc)"

# --- wui: pnpm only in $HOME/.local/bin, not on PATH (SPL-5833) ------------
# A non-login `sudo -u <repo user> ./run` shell has no ~/.local/bin on PATH.
# The action resolves pnpm as the pre-push gate's _pp_pnpm does.
H="$T/home"
mkdir -p "$H/.local/bin"
printf '#!/bin/bash\nif [[ "$1" == install ]]; then printf "lock\\n" > pnpm-lock.yaml; exit 0; fi
if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "1 vulnerabilities found"; echo "Severity: 1 critical"; exit 1; fi
echo "No known vulnerabilities found"; exit 0\n' >"$H/.local/bin/pnpm"
chmod +x "$H/.local/bin/pnpm"
NOPN_PATH=/usr/bin:/bin
sys_pnpm=$(PATH="$NOPN_PATH" bash -c 'command -v pnpm; for p in /usr/local/bin/pnpm /usr/bin/pnpm; do [[ -x "$p" ]] && echo "$p"; done' 2>/dev/null || true)
if [[ -n "$sys_pnpm" ]]; then
  echo "SKIP: a system pnpm ($sys_pnpm) is found before \$HOME/.local/bin; the PATH case cannot isolate it here"
else
  set +e
  out=$(HOME="$H" PATH="$NOPN_PATH" SEC_SCAN=wui SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
  rc=$?
  set -e
  [[ "$rc" -eq 0 ]] && grep -q 'no moderate' <<<"$out" \
    && pass "pnpm in \$HOME/.local/bin, not on PATH, is found and runs the audit" \
    || { fail "pnpm in \$HOME/.local/bin was not found with ~/.local/bin off PATH (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }
  got=$(HOME="$H" PATH="$NOPN_PATH" SEC_SCAN_PNPM_BIN="$T/explicit-pnpm" _sec_scan_pnpm)
  [[ "$got" == "$T/explicit-pnpm" ]] \
    && pass "SEC_SCAN_PNPM_BIN still wins over the resolved pnpm" \
    || fail "SEC_SCAN_PNPM_BIN did not win (got '$got')"
  set +e
  out=$(HOME="$T/nohome" PATH="$NOPN_PATH" SEC_SCAN=wui SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
  rc=$?
  set -e
  [[ "$rc" -ne 0 ]] && grep -q 'pnpm is not on PATH' <<<"$out" \
    && pass "no pnpm anywhere still fails closed" \
    || fail "no pnpm anywhere did not fail closed (rc=$rc)"
fi

# --- secrets: control that finds nothing fails ------------------------------
stub gitleaks 'exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'control:' <<<"$out" \
  && pass "CONTROL: gitleaks that finds nothing fails the action" \
  || fail "CONTROL: a silent gitleaks was accepted (rc=$rc)"

# --- secrets: control finds a leak, the tree is clean -----------------------
stub gitleaks 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "WRN leaks found: 1"; exit 1; fi; exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -eq 0 ]] && grep -q 'no leaks' <<<"$out" \
  && pass "gitleaks control then a clean history passes" \
  || { fail "clean gitleaks did not pass (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- secrets: a leak fails ---------------------------------------------------
stub gitleaks 'echo "WRN leaks found: 1"; exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'leaks found' <<<"$out" \
  && pass "a gitleaks leak fails the gate" \
  || fail "a gitleaks leak did not fail (rc=$rc)"

# --- secrets: a finding names its place, never the value (SPL-10377) ---------
# The stub's report holds the value, as gitleaks' own would without --redact.
VAL="planted-$RANDOM-value"
g() { git -C "$ROOT" -c user.email=t@example.com -c user.name=t "$@"; }
g checkout -q -b leak-a; echo "k=$VAL" >"$ROOT/leak.env"; g add leak.env; g commit -qm leak; g branch leak-b
LEAK=$(g rev-parse HEAD)
g checkout -q --detach; g commit -q --allow-empty -m loose; LOOSE=$(g rev-parse HEAD)
printf '[{"RuleID":"generic-api-key","File":"leak.env","StartLine":1,"Commit":"%s","Secret":"%s","Match":"k=%s"},{"RuleID":"r2","File":"b c.env","StartLine":7,"Commit":"%s","Secret":"%s"}]' \
  "$LEAK" "$VAL" "$VAL" "$LOOSE" "$VAL" >"$T/report.json"
stub gitleaks 'echo "WRN leaks found: 2"; while [[ $# -gt 0 ]]; do [[ "$1" == --report-path ]] && cp "'"$T"'/report.json" "$2"; shift; done; exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q "generic-api-key in leak.env:1, commit $LEAK, held by: leak-a, leak-b$" <<<"$out" \
  && grep -q "r2 in b c.env:7, commit $LOOSE, held by: no ref" <<<"$out" \
  && pass "a finding names its rule, file:line, commit and every ref, or that no ref holds it" \
  || { fail "a finding has no place (rc=$rc)"; sed "s/$VAL/<value>/g; s/^/    | /" <<<"$out"; }
grep -q "$VAL" <<<"$out" && fail "the value is in the output" || pass "... and the value is not in the output"

# --- secrets: a hook's GIT_DIR does not send the control's commit to the caller
n=$(g rev-list --all --count)
set +e
out=$(GIT_DIR="$ROOT/.git" PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
set -e
[[ "$(g rev-list --all --count)" == "$n" ]] && ! g log --all --format=%s | grep -x planted >/dev/null \
  && pass "the control's planted commit stays out of a caller whose GIT_DIR is inherited" \
  || fail "the control committed into the caller's repo"

# --- secrets: options that select no commit are no PASS (SPL-10377) ----------
stub gitleaks 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "WRN leaks found: 1"; exit 1; fi; exit 0'
opts_rc() { out=$(PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$1" SEC_SCAN_GITLEAKS_LOG_OPTS="$2" do_sec_scan 2>&1); rc=$?; }
nothing_read() { [[ "$rc" -ne 0 ]] && grep -q 'FATAL .*selects no commit .*proved nothing' <<<"$out" && ! grep -q 'no leaks' <<<"$out" && pass "nothing read is no PASS: $1" || fail "nothing read, $1 (rc=$rc): $out"; }
set +e
opts_rc "$ROOT" --remotes=origin; nothing_read "--remotes=origin in a repo with no origin"
git init -q --bare "$T/o.git"; g remote add origin "$T/o.git"; g fetch -q origin
opts_rc "$ROOT" --remotes=origin; nothing_read "an origin with no branch"
opts_rc "$ROOT" HEAD..HEAD; nothing_read "an empty range"
opts_rc "$ROOT" nosuch..HEAD; nothing_read "a range git refuses"
g push -q origin HEAD:refs/heads/b; g fetch -q origin; git clone -q --depth 1 -b b "file://$T/o.git" "$T/shallow"
for c in "$ROOT|--remotes=origin" "$ROOT|HEAD~1..HEAD" "$ROOT|--all --since=2000-01-01" "$T/shallow|--remotes=origin"; do
  opts_rc "${c%%|*}" "${c#*|}"; [[ "$rc" -eq 0 ]] && grep -q 'no leaks' <<<"$out" && pass "commits read still pass: ${c##*/}" || fail "${c##*/} (rc=$rc): $out"
done

# --- secrets: an interrupted scan leaves no file, the caller keeps its traps --
# The stub signals the shell that waits for it, then itself, as Ctrl-C would.
# env resets the signals: a suite run as a background job (CI) ignores INT.
for s in INT TERM; do
  stub gitleaks 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "WRN leaks found: 1"; exit 1; fi; ls -A "$TMPDIR" >"'"$T"'/during"; kill -'$s' $PPID; kill -'$s' $$'
  rm -rf "$T/tmp"; mkdir "$T/tmp"
  TMPDIR="$T/tmp" PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$ROOT" env --default-signal=INT,TERM \
    bash -c 'do_log() { :; }; source "$1"; do_sec_scan' _ "$FUNC" >/dev/null 2>&1; rc=$?
  [[ "$rc" -ne 0 && -s "$T/during" && -z "$(ls -A "$T/tmp")" ]] && pass "a scan ended by $s leaves no temp file" || fail "$s: rc=$rc left: $(ls -A "$T/tmp")"
done
stub gitleaks 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "WRN leaks found: 1"; exit 1; fi; exit 0'
out=$(trap 'echo mine' EXIT INT TERM; was=$(trap -p); PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$ROOT" do_sec_scan >/dev/null 2>&1; [[ "$(trap -p)" == "$was" ]] && echo kept)
[[ "$out" == $'kept\nmine' ]] && pass "the caller's traps are kept" || fail "the caller's traps: $out"
set -e

# --- secrets: missing config fails (not the default rules alone) ------------
rm -f "$ROOT/.gitleaks.toml"
stub gitleaks 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "WRN leaks found: 1"; exit 1; fi; exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=secrets SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'no .*\.gitleaks.toml' <<<"$out" \
  && pass "a repo with no .gitleaks.toml is refused" \
  || fail "a missing .gitleaks.toml was not refused (rc=$rc)"
printf 'title = "t"\n[extend]\nuseDefault = true\n' >"$ROOT/.gitleaks.toml"

# --- images: control that prints no id fails --------------------------------
stub trivy 'exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=images SEC_SCAN_ROOT="$ROOT" SEC_SCAN_IMAGES="example.invalid/none:test" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'control:' <<<"$out" \
  && pass "CONTROL: trivy that names no vulnerability fails the action" \
  || fail "CONTROL: a trivy exit with no id was accepted (rc=$rc)"

# --- images: control CVE then a clean image passes --------------------------
stub trivy 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "GO-2021-0113"; exit 1; fi; exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=images SEC_SCAN_ROOT="$ROOT" SEC_SCAN_IMAGES="example.invalid/none:test" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -eq 0 ]] && grep -q 'no fixed HIGH' <<<"$out" \
  && pass "trivy control then a clean image passes" \
  || { fail "clean trivy image did not pass (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# --- images: a finding fails -------------------------------------------------
stub trivy 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "CVE-2014-0160"; exit 1; fi; echo "CVE-2024-0001"; exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=images SEC_SCAN_ROOT="$ROOT" SEC_SCAN_IMAGES="example.invalid/none:test" do_sec_scan 2>&1)
rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'trivy image' <<<"$out" \
  && pass "a trivy image finding fails the gate" \
  || fail "a trivy image finding did not fail (rc=$rc)"

# --- iac (trivy config): the terraform dir the mode scans --------------------
mkdir -p "$ROOT/csi-spl-iac/src/terraform/030-x"
printf 'resource "google_x" "y" {}\n' >"$ROOT/csi-spl-iac/src/terraform/030-x/main.tf"

# iac: control that names no misconfiguration fails (proved nothing)
stub trivy 'exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=iac SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'control:' <<<"$out" \
  && pass "CONTROL: trivy config that names no misconfiguration fails the action" \
  || fail "CONTROL: a trivy config with no id was accepted (rc=$rc)"

# iac: control fires (GCP id) then a clean scan passes
stub trivy 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "GCP-0017 (HIGH)"; exit 1; fi; exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=iac SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1); rc=$?
set -e
[[ "$rc" -eq 0 ]] && grep -q 'no HIGH/CRITICAL misconfigurations' <<<"$out" \
  && pass "trivy config control then a clean terraform passes" \
  || { fail "clean trivy config did not pass (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# iac: a misconfiguration finding fails
stub trivy 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "GCP-0017 (HIGH)"; exit 1; fi; echo "GCP-0059 (HIGH)"; exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=iac SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'misconfiguration' <<<"$out" \
  && pass "a trivy config misconfiguration fails the gate" \
  || fail "a trivy config finding did not fail (rc=$rc)"

# --- osv (osv-scanner): scans the Go + WUI lockfiles mk_root created ----------
# osv: control that names no vulnerability fails (proved nothing)
stub osv-scanner 'exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=osv SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'control:' <<<"$out" \
  && pass "CONTROL: osv-scanner that names no vulnerability fails the action" \
  || fail "CONTROL: an osv-scanner exit with no id was accepted (rc=$rc)"

# osv: control fires (a GO id) then a clean scan passes
stub osv-scanner 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "GO-2021-0113"; exit 1; fi; exit 0'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=osv SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1); rc=$?
set -e
[[ "$rc" -eq 0 ]] && grep -q 'no known vulnerabilities' <<<"$out" \
  && pass "osv-scanner control then clean lockfiles passes" \
  || { fail "clean osv-scanner did not pass (rc=$rc)"; sed 's/^/    | /' <<<"$out"; }

# osv: an un-ignored finding fails
stub osv-scanner 'if [[ "${SEC_SCAN_PHASE:-}" == control ]]; then echo "GO-2021-0113"; exit 1; fi; echo "GHSA-aaaa-bbbb-cccc"; exit 1'
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=osv SEC_SCAN_ROOT="$ROOT" do_sec_scan 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'known vulnerabilities found' <<<"$out" \
  && pass "an osv-scanner finding fails the gate" \
  || fail "an osv-scanner finding did not fail (rc=$rc)"

# osv: a missing binary fails closed
set +e
out=$(PATH="$T/bin:$PATH" SEC_SCAN=osv SEC_SCAN_ROOT="$ROOT" SEC_SCAN_OSV_BIN=not-an-osv-scanner do_sec_scan 2>&1); rc=$?
set -e
[[ "$rc" -ne 0 ]] && grep -q 'not on PATH' <<<"$out" \
  && pass "a missing osv-scanner fails closed" \
  || fail "a missing osv-scanner did not fail closed (rc=$rc)"

# --- the workflow actually invokes every scan --------------------------------
if [[ -f "$WF" ]]; then
  miss=0
  for needle in 'SEC_SCAN=go' 'SEC_SCAN=wui' 'SEC_SCAN=secrets' 'SEC_SCAN=images' \
                'govulncheck@v1.8.0' 'gitleaks_8.30.1' 'trivy_0.74.0' 'fetch-depth: 0'; do
    if ! grep -qF "$needle" "$WF"; then
      fail "workflow is missing $needle"
      miss=1
    fi
  done
  (( miss )) || pass "15_sec-deps-secrets.yml runs all four scans at the pinned tools, with full git history"
  # the workflow and sec-scan.func.sh carry one govulncheck pin; a bump moves both
  if [[ "$(grep -oE 'govulncheck@v[0-9.]+' "$WF" | sort -u)" == "govulncheck@$_SEC_SCAN_GOVULNCHECK_MOD" ]]; then
    pass "workflow 15 and sec-scan.func.sh pin the same govulncheck ($_SEC_SCAN_GOVULNCHECK_MOD)"
  else
    fail "govulncheck pins differ: sec-scan.func.sh $_SEC_SCAN_GOVULNCHECK_MOD, workflow $(grep -oE 'govulncheck@v[0-9.]+' "$WF" | sort -u | tr '\n' ' ')"
  fi
else
  fail "no workflow at $WF"
fi

# --- 70_supply-chain.yml runs the iac + osv scans at pinned, verified tools ---
WF70="$APP_ROOT/.github/workflows/70_supply-chain.yml"
if [[ -f "$WF70" ]]; then
  miss=0
  for needle in 'SEC_SCAN=iac' 'SEC_SCAN=osv' 'osv-scanner_linux_amd64' \
                'echo "$sha  $RUNNER_TEMP/osv-scanner" | sha256sum -c -' 'osv-scanner 2.6.0'; do
    if ! grep -qF "$needle" "$WF70"; then
      fail "70_supply-chain.yml is missing $needle"
      miss=1
    fi
  done
  (( miss )) || pass "70_supply-chain.yml runs trivy IaC + osv-scanner, pinned and sha256-verified"
else
  fail "no workflow at $WF70"
fi

# --- the osv triage baseline exists and is not empty of its justified entries -
OSVCFG="$APP_ROOT/osv-scanner.toml"
if [[ -f "$OSVCFG" ]] && grep -q 'IgnoredVulns' "$OSVCFG" && grep -q 'reason' "$OSVCFG"; then
  pass "osv-scanner.toml triage baseline is present with justified entries"
else
  fail "osv-scanner.toml missing or has no justified IgnoredVulns"
fi

# --- the checked-in allowlist does not swallow the planted AKIA control -----
key="AK""IA""J7K2M9P4Q8R1""T5VW"
if [[ -f "$APP_ROOT/.gitleaks.toml" ]] && ! grep -qF "$key" "$APP_ROOT/.gitleaks.toml"; then
  pass "the planted access-key id is not written into .gitleaks.toml"
else
  fail "the planted access-key id is in .gitleaks.toml or the file is missing"
fi

[[ "$fails" -eq 0 ]] && echo "PASS: all sec-scan.tst.sh assertions"
exit "$fails"
