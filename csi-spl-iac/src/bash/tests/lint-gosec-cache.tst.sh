#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the lint-gosec verdict cache (SPL-9085, check-pre-push-lint.func.sh
#          _ppl_gosec) and the gosec control cache (sec-gosec.func.sh).
#   1. a first run scans every package and records each one green
#   2. a second run on the same tree scans nothing (cache hit)
#   3. a changed file in package b re-scans b AND a, which imports it; c stays
#   4. each shared key part re-scans every package: the baseline, the gosec
#      version, the gosec binary, go.mod
#   5. a red scan records nothing: the next run scans the packages again
#   6. ALL with a baseline row whose file is gone, and PRE_PUSH_NO_CACHE=1,
#      run ./... as before (no cache)
#   7. a targeted run (the push's packages) scans only the uncached ones
#   8. the control runs once per gosec binary: a second run skips it, a new
#      binary runs it again, SEC_GOSEC_CONTROL_CACHE=- runs it every time
# gosec and go are stubs on PATH; go list prints a fixed three-package module.
#------------------------------------------------------------------------------
set -uo pipefail
for v in $(compgen -e); do [[ "$v" == PRE_PUSH_* ]] && unset "$v"; done
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
LINT="${LINT_FUNC:-$PROJ_ROOT/src/bash/run/check-pre-push-lint.func.sh}"
GOSEC="${GOSEC_FUNC:-$PROJ_ROOT/src/bash/run/sec-gosec.func.sh}"

fails=0
require_action "$LINT"
command -v python3 >/dev/null 2>&1 || { echo "FAIL: python3 required"; exit 1; }

do_log() { printf '%s\n' "$*"; }
# shellcheck source=../run/sec-gosec.func.sh
source "$GOSEC"
# shellcheck source=../run/check-pre-push-lint.func.sh
source "$LINT"

tmp_dir
R="$T/root"; MOD="$R/csi-spl-api/src/go/spool-hub-api"
mkdir -p "$MOD/a" "$MOD/b" "$MOD/c"
printf 'module example.com/hub\n\ngo 1.25.0\n' >"$MOD/go.mod"; : >"$MOD/go.sum"
echo 'package a' >"$MOD/a/a.go"; echo 'package b' >"$MOD/b/b.go"; echo 'package c' >"$MOD/c/c.go"
printf '# header\nG101|b/b.go|1\n' >"$R/.gosec-baseline.txt"

# go: `list` prints the module (a imports b), `env` the version and GOPATH.
GOLIST="example.com/hub/a|$MOD/a|example.com/hub/b fmt
example.com/hub/b|$MOD/b|fmt
example.com/hub/c|$MOD/c|fmt"
stub go "case \"\$1\" in list) printf '%s\\n' $(printf %q "$GOLIST") ;; env) [[ \"\$2\" == GOVERSION ]] && echo go1.26.0 || echo $(printf %q "$T/gopath") ;; esac"
# gosec: -version, the control (a G404), the scan (args logged; G101 in b/b.go,
# plus one more when STUB_RED=1)
SCANS="$T/scans"
GOSEC_BODY="[[ \"\$1\" == -version ]] && { echo \"Version: \${STUB_VER:-2.22.4}\"; exit 0; }
if [[ \"\${SEC_GOSEC_PHASE:-}\" == control ]]; then echo control >>$(printf %q "$T/controls"); echo '{\"Issues\":[{\"rule_id\":\"G404\",\"file\":\"/x/spool-hub-api/main.go\"}]}'; exit 1; fi
shift 4; echo \"\$*\" >>$(printf %q "$SCANS")
x=''; [[ \"\${STUB_RED:-0}\" == 1 ]] && x=',{\"rule_id\":\"G201\",\"file\":\"/x/spool-hub-api/c/c.go\"}'
case \" \$* \" in *' ./b '*|*' ./... '*) echo \"{\\\"Issues\\\":[{\\\"rule_id\\\":\\\"G101\\\",\\\"file\\\":\\\"/x/spool-hub-api/b/b.go\\\"}\$x]}\" ;; *) echo \"{\\\"Issues\\\":[\${x#,}]}\" ;; esac; exit 1"
stub gosec "$GOSEC_BODY"
export PATH="$T/bin:$PATH" PRE_PUSH_GOSEC_CACHE="$T/green" SEC_GOSEC_CONTROL_CACHE="$T/ctl.ok"

# run <pkgs> -> the scan args of this run on stdout ("-" = no scan); rc in $T/rc
run() {
  : >"$SCANS"
  ( cd "$R" && _ppl_gosec "$R" "${1:-}" ) >"$T/out" 2>&1; echo $? >"$T/rc"
  if [[ -s "$SCANS" ]]; then paste -sd'|' "$SCANS"; else echo -; fi
}
eq() { [[ "$2" == "$3" ]] && pass "$1" || { fail "$1 -- want '$2' got '$3' (rc $(cat "$T/rc"))"; sed 's/^/    | /' "$T/out"; }; }

# 1-2
eq "1. a first run scans every package" "./a ./b ./c" "$(run)"
eq "1. it passes" 0 "$(cat "$T/rc")"
eq "2. the same tree again scans nothing (every package green)" "-" "$(run)"
grep -q '3 of 3 package(s) green' "$T/out" && pass "2. the log names the cache hit" || fail "2. no cache-hit line: $(cat "$T/out")"

# 3
echo '// edit' >>"$MOD/b/b.go"
eq "3. a changed b re-scans b and a (a imports b), not c" "./a ./b" "$(run)"
eq "3. then nothing" "-" "$(run)"

# 4: the shared key parts
printf '# header\nG101|b/b.go|1\n# note\n' >"$R/.gosec-baseline.txt"
eq "4. a changed .gosec-baseline.txt re-scans every package" "./a ./b ./c" "$(run)"
eq "4. a new gosec version re-scans every package" "./a ./b ./c" "$(STUB_VER=2.23.0 run)"
stub gosec "$GOSEC_BODY
# another build"
eq "4. a new gosec binary re-scans every package" "./a ./b ./c" "$(run)"
echo '// x' >>"$MOD/go.mod"
eq "4. a changed go.mod re-scans every package" "./a ./b ./c" "$(run)"
eq "4. then nothing" "-" "$(run)"

# 5
echo '// red' >>"$MOD/c/c.go"
eq "5. a new finding in c scans c" "./c" "$(STUB_RED=1 run)"
[[ "$(cat "$T/rc")" != 0 ]] && grep -q 'NEW G201 c/c.go' "$T/out" && pass "5. and fails the gate" || fail "5. the red scan passed: $(cat "$T/out")"
eq "5. a red scan records nothing: c is scanned again" "./c" "$(STUB_RED=1 run)"

# 6
printf '# header\nG101|b/b.go|1\nG101|gone/gone.go|1\n' >"$R/.gosec-baseline.txt"
eq "6. ALL with a baseline row whose file is gone runs ./..." "./..." "$(run)"
printf '# header\nG101|b/b.go|1\n' >"$R/.gosec-baseline.txt"
eq "6. PRE_PUSH_NO_CACHE=1 runs ./... (ALL)" "./..." "$(PRE_PUSH_NO_CACHE=1 run)"
eq "6. PRE_PUSH_NO_CACHE=1 runs the given packages, uncached" "./a" "$(PRE_PUSH_NO_CACHE=1 run ./a)"

# 7
run >/dev/null
echo '// edit' >>"$MOD/c/c.go"
eq "7. a targeted run over a and c scans only c" "./c" "$(run "$(printf './a\n./c')")"

# 8
: >"$T/controls"; rm -f "$T/ctl.ok"
( SEC_GOSEC_ROOT="$R" do_sec_gosec; SEC_GOSEC_ROOT="$R" do_sec_gosec ) >"$T/out" 2>&1
eq "8. two runs with one gosec binary run the control once" 1 "$(grep -c . "$T/controls")"
grep -q 'not run again' "$T/out" && pass "8. the second run says the control is cached" || fail "8. no cached-control line"
stub gosec "$GOSEC_BODY
# a third build"
( SEC_GOSEC_ROOT="$R" do_sec_gosec ) >"$T/out" 2>&1
eq "8. a new gosec binary runs the control again" 2 "$(grep -c . "$T/controls")"
( SEC_GOSEC_CONTROL_CACHE=- SEC_GOSEC_ROOT="$R" do_sec_gosec ) >"$T/out" 2>&1
eq "8. SEC_GOSEC_CONTROL_CACHE=- runs it every time" 3 "$(grep -c . "$T/controls")"
stub gosec '[[ "$1" == -version ]] && { echo "Version: 2.22.4"; exit 0; }; echo "{\"Issues\":[]}"'
( SEC_GOSEC_ROOT="$R" do_sec_gosec ) >"$T/out" 2>&1; rc=$?
[[ "$rc" != 0 ]] && grep -q 'control:' "$T/out" && ! grep -qF "$(sha256sum "$T/bin/gosec" | cut -c1-64)" "$T/ctl.ok" \
  && pass "8. a silent gosec still fails its control and is not recorded" || fail "8. silent gosec: rc=$rc $(cat "$T/out")"

[[ "$fails" -eq 0 ]] && echo "PASS: all lint-gosec-cache.tst.sh assertions"
exit "$fails"
