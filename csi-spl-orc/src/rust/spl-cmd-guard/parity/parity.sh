#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl-cmd-guard gives the Python guard's verdict (SPL-5392; spec 011
# rust-candidates-analysis.md 6.1 and 6.3 row 1). Needs the built binary:
#   SPL_CMD_GUARD_BIN=<path> bash parity.sh      (CI: the rust-suite job)
# A missing binary FAILS: nothing here skips.
#   1. the binary: --self-test, --version, a bad call is rc 64
#   2. the guard suites against Rust: force-push-guard.tst.sh asks the binary
#      for every case; kill-target-guard.tst.sh, heredoc-collision-guard.tst.sh
#      and test-y13-force-push-guard.sh run through the hook with
#      SPL_CMD_GUARD_IMPL=rust, then =shadow, and every shadow line they
#      leave says match=1
#   3. the differential: force-push-guard.tst.sh's cases plus the generated
#      soup and struct corpora (PARITY_N each, default 20000, fixed seed),
#      Python's verdict and reason vs Rust's, every line identical; and
#      PARITY_PAYLOADS (default 300) generated hook payloads, the hook's own
#      extractor vs `spl-cmd-guard hook`; and the class of every code point
#   3b. the same for `batch heredoc` (SPL-9601): every command that
#      heredoc-collision-guard.tst.sh hands its python3, and a made corpus
#   3c. the same for `batch kill` (SPL-9601), "3" = Python judges: the commands of
#      kill-target-guard.tst.sh, 3's and 3b's corpora with kill words, and kills
#      in heredocs and beside characters outside ASCII, and made targets; its RED controls are in 5. A literal
#      pid is judged on one made process table: a tree for Rust, `ps` lines for Python
#   4. the edges, through the hook with SPL_CMD_GUARD_IMPL=rust, in each of the
#      four harness shapes: a payload of exactly 1 MiB, one byte more (exit 4,
#      Python judges), empty, cut short and not UTF-8 ones
#   5. RED controls: a binary that flips one verdict, and one that misreads
#      one payload, are each caught by 3
#      3b catches one flipped heredoc verdict and one planted allow
#------------------------------------------------------------------------------
set -uo pipefail
P="$(cd "$(dirname "$0")" && pwd)"
ORC="$(cd "$P/../../../.." && pwd)"
LIB="$ORC/src/bash/features/spawn-agents/lib/force-push-guard.inc.sh"
HLIB="${LIB%/*}/heredoc-collision-guard.inc.sh"
KLIB="${LIB%/*}/kill-target-guard.inc.sh"
HOOK="$ORC/src/bash/features/spawn-agents/scripts/force-push-guard-hook.sh"
B="${SPL_CMD_GUARD_BIN:-}"
N="${PARITY_N:-20000}" NP="${PARITY_PAYLOADS:-300}" SEED="${PARITY_SEED:-5392}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0 n=0
pass() { n=$((n + 1)); echo "PASS: $1"; }
fail() { n=$((n + 1)); echo "FAIL: $1"; fails=$((fails + 1)); }
if [ -z "$B" ] || [ ! -x "$B" ]; then
  echo "FAIL: SPL_CMD_GUARD_BIN is not an executable spl-cmd-guard (${B:-unset}); build it first"
  exit 1
fi

# 1. the binary
"$B" --self-test >/dev/null && pass "--self-test" || fail "--self-test"
v="$("$B" --version)" && [[ "$v" == "spl-cmd-guard "* ]] && pass "--version: $v" || fail "--version: $v"
"$B" nope 2>/dev/null; rc=$?
[ "$rc" = 64 ] && pass "a bad call is rc 64" || fail "bad call rc=$rc"

# 2. the guard suites against Rust
suite() {  # LABEL VAR=VAL... -- SCRIPT
  local label="$1" out rc; shift
  local -a envs=(); while [ "$1" != -- ]; do envs+=("$1"); shift; done; shift
  out="$(env "${envs[@]}" bash "$1" 2>&1)"; rc=$?
  if [ "$rc" = 0 ]; then pass "$label: $(printf '%s\n' "$out" | tail -1)"
  else fail "$label rc=$rc"; printf '%s\n' "$out" | grep -E '^FAIL' | sed -n '1,20p'; fi
}
suite "force-push-guard.tst.sh, every case asked of the binary" SPL_CMD_GUARD_TEST_BIN="$B" \
  FORCE_PUSH_GUARD_TEST_DUMP="$T/cases.bin" -- "$ORC/src/bash/tests/force-push-guard.tst.sh"
SH="$T/shadow.tsv"
for mode in rust shadow; do
  for s in src/bash/tests/kill-target-guard.tst.sh src/bash/tests/heredoc-collision-guard.tst.sh \
    src/bash/features/spool-install/tests/test-y13-force-push-guard.sh; do
    suite "${s##*/} under SPL_CMD_GUARD_IMPL=$mode" SPL_CMD_GUARD_IMPL="$mode" SPL_CMD_GUARD_BIN="$B" \
      SPL_CMD_GUARD_SHADOW_LOG="$SH" -- "$ORC/$s"
  done
done
lines=$(wc -l <"$SH" 2>/dev/null || echo 0); bad=$(grep -vc $'\tmatch=1\t' "$SH" 2>/dev/null)
if [ "$lines" -gt 0 ] && [ "$bad" = 0 ]; then pass "shadow: all $lines hook calls of those suites match"
else fail "shadow: $bad of $lines lines do not match"; grep -v $'\tmatch=1\t' "$SH" | sed -n '1,5p'; fi

# 3. the differential
# differ BIN CORPUS [heredoc HLIB | kill KLIB]: the number of commands whose verdict lines differ
ROOT="$T/proc" PSBIN="$T/bin" ME=3000  # kill: the process table and the caller agent
differ() {
  [ "${3-}" = kill ] && set -- "$@" "$ROOT" && local -x KILL_GUARD_SELF_PID="$ME" PATH="$PSBIN:$PATH"
  python3 "$P/py-batch.py" "${3:-verdicts}" "${4:-$LIB}" <"$2" >"$T/py.out" || { echo py-error; return; }
  "$1" batch "${@:3:1}" "${@:5}" <"$2" >"$T/rs.out" || { echo rust-error; return; }
  diff "$T/py.out" "$T/rs.out" | grep -c '^<'
}
python3 "$P/corpus-gen.py" soup "$SEED" "$N" >"$T/soup.bin"
python3 "$P/corpus-gen.py" struct "$SEED" "$N" >"$T/struct.bin"
for c in cases soup struct; do
  k="$(tr -cd '\0' <"$T/$c.bin" | wc -c)"; d="$(differ "$B" "$T/$c.bin")"
  r="$(grep -c '^2' "$T/rs.out")"
  [ "$d" = 0 ] && [ "$k" -gt 0 ] && pass "differential $c: $k commands ($r refused), every verdict and reason identical" ||
    fail "differential $c: $d of $k differ"
done
# 3b. the heredoc matcher
mkdir "$T/py"
cat >"$T/py/python3" <<EOF
#!/usr/bin/env bash
# the real python3; keeps each command the heredoc and kill matchers are asked about
[[ "\${1-}" = -c && "\${2-}" = *"holds an inner"* ]] && printf '%s\0' "\${3-}" >>"$T/hcases.bin"
[[ "\${1-}" = -c && "\${2-}" = *"class Refuse"*killall* ]] && printf '%s\0' "\${3-}" >>"$T/kcases.bin" && ps >"$T/table"
exec "$(command -v python3)" "\$@"
EOF
chmod +x "$T/py/python3"
suite "heredoc-collision-guard.tst.sh, its commands kept" PATH="$T/py:$PATH" -- \
  "$ORC/src/bash/tests/heredoc-collision-guard.tst.sh"
suite "kill-target-guard.tst.sh, its commands kept" PATH="$T/py:$PATH" -- "$ORC/src/bash/tests/kill-target-guard.tst.sh"
python3 "$P/corpus-gen.py" heredoc "$SEED" "$N" >"$T/heredoc.bin"
for c in heredoc hcases; do
  k="$(tr -cd '\0' <"$T/$c.bin" | wc -c)"; d="$(differ "$B" "$T/$c.bin" heredoc "$HLIB")"
  r="$(grep -c '^2' "$T/rs.out")"
  [ "$d" = 0 ] && [ "$r" -gt 0 ] && pass "differential heredoc, $c: $k commands ($r refused), every verdict and reason identical" ||
    fail "differential heredoc, $c: $d of $k differ, $r refused"
done
# 3c. the kill matcher
mkdir "$ROOT" "$PSBIN"; printf '#!/bin/sh\ncat "%s/ps"\n' "$T" >"$PSBIN/ps"; chmod +x "$PSBIN/ps"
python3 "$P/corpus-gen.py" tree "$SEED" 0 "$ROOT" <"$T/table" >"$T/ps"
cat "$T/soup.bin" "$T/struct.bin" "$T/heredoc.bin" | sed 's/cat /sh /g; s/a b/killall x/g; s/git/kill/g; s/push/killall/g; s/master/$(x)/g; s/grep/xargs/g; s/find/tmux send/g' >"$T/kmade.bin"
for h in sh 'cat | bash' eval cat tee; do
  for k in 'killall x' 'kill 1' 'kill $(x)' 'ls | xargs kill' "kill '" 'tmux send-keys -t %2 /exit' ls; do
    printf '%s\0' "$h <<E"$'\n'"$k"$'\nE' "$h <<-'E' x"$'\n'"$k"$'\n\tE\n'"$k" "$h <<E"$'\n'"$k"
  done
done >"$T/kedge.bin"
for u in $'\xc3\xa9' $'\xc2\xbc' $'\xcd\x85' $'\xc2\x85' $'\xc2\xa0' $'\xe2\x80\xa8' $'\x1c' $'\xd9\xa0' $'\xf0\x9f\x98\x80'; do
  printf '%s\0' "x${u}killall y" "${u}killall y" "killall${u}y '" "x${u}kill '" "kill${u}\$(x)" "sh -c 'x;${u}killall'" \
    "tmux${u}send" "sh <<${u}E"$'\nkillall x\nE' "sh <<E${u}"$'\nkillall x\nE'
done >>"$T/kedge.bin"
python3 "$P/corpus-gen.py" target "$SEED" "$N" >"$T/ktarget.bin"
for c in kcases kmade kedge ktarget; do
  k="$(tr -cd '\0' <"$T/$c.bin" | wc -c)"; d="$(differ "$B" "$T/$c.bin" kill "$KLIB")"
  a="$(cut -c1 "$T/rs.out" | sort | uniq -c | tr -s ' \n' ' ')"
  [ "$d" = 0 ] && [[ "$a" == *" 0 "*" 2 "*" 3 " ]] && pass "differential kill, $c: $k commands, every answer identical (count, answer:$a)" ||
    fail "differential kill, $c: $d of $k differ (count, answer:$a)"
done
cp "$T/rs.out" "$T/me.out"  # the caller found by its parents, not by KILL_GUARD_SELF_PID
d="$(mkdir -p "$ROOT/$BASHPID"; echo "1 (sh) S 3000 0" >"$ROOT/$BASHPID/stat"; echo sh >"$ROOT/$BASHPID/cmdline"
  echo "$BASHPID 3000 sh" >>"$T/ps"; ME='' differ "$B" "$T/ktarget.bin" kill "$KLIB")"
[ "$d" = 0 ] && cmp -s "$T/rs.out" "$T/me.out" && pass "kill: the caller agent is found above the process" || fail "kill, caller: $d differ"
(exec -a 'cronic: x' bash -c 'sleep 60; :') >/dev/null 2>&1 & p=$!
for _ in {1..100}; do grep -q cronic "/proc/$p/cmdline" && break; sleep 0.1; done
printf '%s\0' "kill $p" "kill 99999999" >"$T/live.bin"
d="$(ROOT=/proc PSBIN="$T" ME=0 differ "$B" "$T/live.bin" kill "$KLIB") $(cut -c1 "$T/rs.out" | tr -d '\n')"; kill "$p"
[ "$d" = "0 20" ] && pass "kill: the box's own /proc and ps agree" || fail "kill, /proc: $d"
# pdiffer BIN: the number of payloads the hook's extractor and BIN read differently
pdiffer() {
  local f payload b rc
  python3 "$P/py-batch.py" payloads "$HOOK" "$T"/pl/*.json >"$T/pe.out" || { echo py-error; return; }
  for f in "$T"/pl/*.json; do
    payload="$(cat "$f")"
    b="$(printf '%s' "$payload" | "$1" hook 2>/dev/null)"; rc=$?
    case "$rc" in 3) b=unreadable ;; 2) b=REFUSED ;; 0) ;; *) b="rc$rc" ;; esac
    printf '%s|%s\n' "$f" "${b//$'\n'/\\n}"
  done >"$T/re.out" 2>/dev/null
  # a refusal means the command was read: compare it with the Python read
  paste -d '\n' "$T/pe.out" "$T/re.out" | awk -F'|' '
    NR % 2 { f = $1; a = substr($0, length($1) + 2); next }
    { b = substr($0, length($1) + 2); if (b == "REFUSED" && a ~ /^CMD:/) b = a; if (a != b || f != $1) d++ }
    END { print d + 0 }'
}
mkdir -p "$T/pl"; python3 "$P/corpus-gen.py" payload "$SEED" "$NP" "$T/pl"
d="$(pdiffer "$B")"
[ "$d" = 0 ] && pass "differential payloads: $NP payloads read the same (NONE / CMD / unreadable)" ||
  fail "differential payloads: $d of $NP differ"
o="$(python3 "$P/py-batch.py" classes "$B")" && pass "code points: ${o//$'\n'/; }" || fail "code points: ${o//$'\n'/; }"

# 4. the edges
# edge HARNESS KIND FILE: one payload; full / over hold a force push, padded
edge() {
  python3 - "$@" <<'PY'
import json, sys
h, kind, f = sys.argv[1:]
c = "git push --force origin master"
d = {"grok": {"toolName": "run_terminal_command", "toolInput": {"command": c}},
     "agy": {"toolCall": {"name": "run_command", "args": {"CommandLine": c}}},
     "qwen": {"tool_name": "run_shell_command", "tool_input": {"command": c}}}.get(
         h, {"tool_name": "Bash", "tool_input": {"command": c}})
b = json.dumps({**d, "pad": ""}).encode()
if kind in ("full", "over"):
    b = b[:-2] + b"x" * ((1 << 20) + (kind == "over") - len(b)) + b[-2:]
b = {"empty": b"", "cut": b[:-9], "latin": b.replace(b"origin", b"\xff")}.get(kind, b)
open(f, "wb").write(b)
PY
}
for h in claude grok qwen agy; do
  for e in full:2:rewrites over:4:rewrites empty:3:"cannot read" cut:3:"cannot read" latin:3:"cannot read"; do
    IFS=: read -r kind want why <<<"$e"
    edge "$h" "$kind" "$T/edge"
    "$B" hook <"$T/edge" >/dev/null 2>&1; rc=$?
    out="$(SPL_CMD_GUARD_IMPL=rust SPL_CMD_GUARD_BIN="$B" bash "$HOOK" "$h" <"$T/edge" 2>/dev/null)"; hrc=$?
    w=2; [ "$h" = agy ] && w=0
    [ "$rc" = "$want" ] && [ "$hrc" = "$w" ] && [[ "$out" == *'"deny"'*"$why"* ]] &&
      pass "edge $h $kind: the binary exits $want, the hook refuses" || fail "edge $h $kind: rc=$rc hook=$hrc $out"
  done
done

# 5. RED controls: a planted mismatch is caught
cat >"$T/flip" <<EOF
#!/usr/bin/env bash
# the real binary, with the verdict of the 7th command flipped
if [ "\${1-}" = batch ]; then "$B" "\$@" | awk 'NR == 7 { print (\$0 == "0") ? "2\tplanted" : "0"; next } 1'; else exec "$B" "\$@"; fi
EOF
cat >"$T/misread" <<EOF
#!/usr/bin/env bash
# the real binary, except that it reads one shell call as not a shell call
p="\$(cat)"; o="\$(printf '%s' "\$p" | "$B" "\$@")"; rc=\$?
[ "\$o" = "CMD:git status" ] && { printf NONE; exit 0; }
printf '%s' "\$o"; exit \$rc
EOF
cat >"$T/allow" <<EOF
#!/usr/bin/env bash
# the real binary, with its first refusal allowed
"$B" "\$@" | awk '/^2/ && !d { d = 1; print 0; next } 1'
EOF
chmod +x "$T/flip" "$T/misread" "$T/allow"
printf '#!/bin/sh\n"%s" "$@" | sed "s/.*/0/"\n' "$B" >"$T/all0"; chmod +x "$T/all0"
for x in flip allow; do
  d="$(differ "$T/$x" "$T/hcases.bin" heredoc "$HLIB")"
  [ "$d" = 1 ] && pass "RED control: heredoc $x is caught (1 differs)" || fail "RED control heredoc $x: $d differ"
done
d="$(differ "$T/flip" "$T/cases.bin")"
[ "$d" = 1 ] && pass "RED control: one flipped verdict is caught (1 differs)" || fail "RED control flip: $d differ"
o="$(python3 "$P/py-batch.py" classes "$T/flip")"; d="$(grep -c '^DIFFERS' <<<"$o")"
[ "$d" = 3 ] && pass "RED control: one flipped code point is caught in each class" || fail "RED control code points: $o"
printf '%s\0' 'kill 1' 'killall x' 'tmux send-keys -t %2 /exit' 'ssh b kill 1' 'tmux kill-server' \
  'kill -- -1' 'kill 1000' 'pkill -f x' 'kill 2000' 'kill 2200' >"$T/plant.bin"
d="$(differ "$T/flip" "$T/kcases.bin" kill "$KLIB")/$(differ "$T/flip" "$T/ktarget.bin" kill "$KLIB")/$(differ "$T/all0" "$T/plant.bin" kill "$KLIB")"
[ "$d" = 1/1/10 ] && pass "RED control: a flipped kill verdict in each of 2 corpora and 10 planted allows are caught" || fail "RED control kill: $d differ"
d="$(pdiffer "$T/misread")"
[ "$d" -gt 0 ] && pass "RED control: a misread payload is caught ($d differ)" || fail "RED control misread: $d differ"

echo "spl-cmd-guard parity: $((n - fails))/$n passed"
[ "$fails" = 0 ]
