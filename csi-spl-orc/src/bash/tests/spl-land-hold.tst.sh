#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land hold (SPL-9916, spec 206 section 4m): a landing waits for
# one that started its final gate earlier on a same file. The real worker on a
# temp bare origin; the stub gate holds a lane until go.<lane> exists.
#   1. A gates, B shares a file, C none   2. A is killed, B and C wait in a chain
#   3. the maximum wait   4. a revert   5. refs/land-gate/* cannot be read
#   RED CONTROL: LAND_HOLD_RUN_DIR=<src/bash/run before SPL-9916> LAND_HOLD_WAIT=5
#------------------------------------------------------------------------------
# test-timeout: 300
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0 W="${LAND_HOLD_WAIT:-60}"
unset AGENT_ID LAND_SLOT LAND_CONCURRENCY LAND_SLOT_BOX_CAPS SPL_PREPUSH_TIER "${!PUSH_@}"
export IN_ORC_RUN="spl-push-master spl-land-slot" XDG_CACHE_HOME="$T/cache" GIT_CONFIG_GLOBAL="$T/gitconfig"
if [ -n "${LAND_HOLD_RUN_DIR:-}" ]; then
  mkdir -p "$T/orc/src/bash"; cp -r "$PROJ_ROOT/lib" "$T/orc/"; cp -r "$PROJ_ROOT/src/bash/features" "$T/orc/src/bash/"
  cp -r "$LAND_HOLD_RUN_DIR" "$T/orc/src/bash/run"; PROJ_ROOT="$T/orc"
fi
printf '[user]\nname = lane\nemail = lane@example.com\n[init]\ndefaultBranch = master\n[core]\nhooksPath = /dev/null\n' >"$GIT_CONFIG_GLOBAL"
B="$T/origin.git" S="$T/seed"
git init -q --bare "$B"; git clone -q "$B" "$S" 2>/dev/null
mkdir -p "$S/csi-spl-cnf/csi-spl" "$S/csi-spl-iac"
printf 'env:\n  prepush:\n    land_concurrency: 1\n  land_hold:\n    max_s: 60 # s\n    skip_paths:\n      - list.txt\n' >"$S/csi-spl-cnf/csi-spl/all.env.yaml"
cat >"$S/csi-spl-iac/run" <<STUB
#!/bin/bash
l="\$(basename "\$(git rev-parse --show-toplevel)")"; ps -o sid= -p "\$\$" >"$T/sid.\$l"; echo "\$l" >>"$T/gates" # the worker leads its session
for _ in \$(seq 1 600); do [ -e "$T/go.\$l" ] && exit 0; sleep 0.1; done; exit 1
STUB
chmod +x "$S/csi-spl-iac/run"; seq 1 40 >"$S/a.txt"; seq 1 40 >"$S/list.txt"
git -C "$S" add . && git -C "$S" commit -qm base && git -C "$S" push -q origin HEAD:master
for l in a b c; do git clone -q "$B" "$T/$l" 2>/dev/null; done

run() { # <lane> [VAR=value]...
  local l="$1" box=box1; shift; [ "$l" = a ] || box=box2
  SNIPPET="${SNIPPET:-do_spl_push_master}" in_orc PUSH_WORKTREE="$T/$l" PUSH_STATE_DIR="$T/st-$l" FETCH_FRESH_MAX_AGE=0 \
    SPOOL_ROOT="$T/spool" AGENT_ID="lane-$l" SPOOL_BOX_TAG="$box" LAND_SLOT_POLL_S=1 "$@" 2>&1
}
fresh() { rm -f "$T"/go.* "$T/gates"; touch "$T/gates"; for l in a b c; do git -C "$T/$l" fetch -q origin; git -C "$T/$l" reset -q --hard origin/master; done; }
commit() { # <lane> <subject> <file:line>...
  local d="$T/$1" m="$2" f; shift 2; for f; do sed -i "${f#*:}s/\$/ $m/" "$d/${f%:*}"; done; git -C "$d" commit -qam "$m"; }
logged() { grep -q -- "$2" "$T/st-$1/log" 2>/dev/null; }
gating() { grep -qx "$1" "$T/gates"; }
landed() { grep -q '^PUSHED ' "$T/st-$1/status" 2>/dev/null; }
no_gate() { [ -z "$(git --git-dir="$B" for-each-ref refs/land-gate/)" ]; }
ok() { local m="$1"; shift; if "$@"; then pass "$m"; else fail "$m: $(tail -n 4 "$T"/st-*/log)"; fi; }
start_a() { fresh; commit a "$1" a.txt:2 list.txt:2; run a >/dev/null; wait_event "$W" gating a; }

# 1. A gates, B waits, C lands, A lands, B lands
start_a a1; touch "$T/go.b" "$T/go.c"
sed -i '30s/$/ b1/' "$T/b/a.txt"; git -C "$T/b" mv a.txt b.txt; git -C "$T/b" commit -qam b1; run b >/dev/null
ok "1. B waits for A and says for whom and on which file" wait_event "$W" logged b 'land hold: lane-b@box2 waits for lane-a@.* (final gate since .*) on a.txt, at most 60 s'
commit c c1 list.txt:35; run c >/dev/null
ok "1. C shares only the skipped list: it lands while A gates" wait_event "$W" landed c
gating b || landed a && fail "1. B gated or A landed too early" || pass "1. B has not started its gate"
show="$(SNIPPET='cd "$PUSH_WORKTREE" && do_spl_land_slot' run b)"
grep -q 'land hold: lane-b@box2 waits for lane-a@.* on a.txt' <<<"$show" && pass "1. the land queue print shows it" || fail "1. show: $show"
touch "$T/go.a"
ok "1. A lands" wait_event "$W" landed a
ok "1. then B lands" wait_event "$W" landed b
[ "$(git --git-dir="$B" log --format=%s -4 master | xargs)" = "b1 a1 c1 base" ] && pass "1. master is C, A, B" || fail "1. order"
ok "1. no record is left" wait_event "$W" no_gate
git -C "$S" pull -q origin master; git -C "$S" mv b.txt a.txt; git -C "$S" commit -qm back; git -C "$S" push -q origin HEAD:master

# 2. A dies
start_a a2; commit b b2 a.txt:20; commit c c2 a.txt:35; touch "$T/go.b" "$T/go.c"; run b >/dev/null; run c >/dev/null
wait_event "$W" logged b 'waits for lane-a'; wait_event "$W" logged c 'waits for lane-a'
kill -9 "$(tr -d " " <"$T/sid.a")"
ok "2. A's worker is killed: B goes on and lands" wait_event "$W" landed b
ok "2. and C, which waited too" wait_event "$W" landed c

# 3. the maximum wait. B must look at A's record and wait max_s before the record is 2 x max_s old and dropped
# as a dead box's, with no WARN: a machine may be up to max_s slow. 2 x max_s stays under the stub gate's 60 s.
max=25
git -C "$S" pull -q origin master; sed -i "s/max_s: 60/max_s: $max/" "$S/csi-spl-cnf/csi-spl/all.env.yaml"; git -C "$S" commit -qam max; git -C "$S" push -q origin HEAD:master
start_a a3; commit b b3 a.txt:30; touch "$T/go.b"; run b >/dev/null
ok "3. B lands after the maximum wait, A still in its gate" wait_event "$W" landed b
[ "$(grep -c "WARN land hold: waited $max s" "$T/st-b/log")" = 1 ] && pass "3. it says so in one line" || fail "3. WARN: $(cat "$T/st-b/log")"
touch "$T/go.a"; ok "3. A lands too" wait_event "$W" landed a

# 4. a revert, 5. the remote does not answer
start_a a4; commit b 'revert: b4' a.txt:30; touch "$T/go.b"; run b >/dev/null
wait_event "$W" landed b && ! logged b 'waits for' && pass "4. a revert is not held" || fail "4. $(cat "$T/st-b/log")"
mkdir -p "$T/stub"; printf '#!/bin/bash\n[[ "$*" != *land-gate* ]] || exit 1\nexec %s "$@"\n' "$(command -v git)" >"$T/stub/git"; chmod +x "$T/stub/git"
git -C "$T/c" fetch -q; git -C "$T/c" reset -q --hard origin/master; commit c c5 a.txt:35; touch "$T/go.c"; run c >/dev/null
wait_event "$W" landed c && ! logged c 'waits for' && logged c 'WARN land hold: origin does not answer' && pass "5. a silent remote holds nobody, with a WARN" || fail "5. $(cat "$T/st-c/log")"
touch "$T/go.a"; wait_event "$W" landed a

echo "-- spl-land-hold.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
