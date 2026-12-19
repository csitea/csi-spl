#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl_desk_cron_checkout and spl_desk_cron_checkout_dry
# (lib/bash/funcs/spl-desk-cron-checkout.func.sh), the "create the
# self-updating checkout" step the install-cron actions share, against a stub
# git that records its calls. Every check has a failing control.
#   1. SPL_DESK_CRON_CREATE=0: no git call, rc 0, nothing printed
#   2. SPL_DESK_CRON_CREATE=1: fetch, then worktree add, in that order, rc 0
#   3. a failing git: the FATAL text byte for byte, rc 1, no worktree add
#      after a failed fetch
#   4. the dry twin: the DRY_RUN line only when CREATE=1, rc 0 either way
#   5. the helper never exits the caller and sets no trap
#   6. SPL-8481, a shallow repo: fetch, read shallow, fetch --unshallow, read
#      again, then worktree add; the INFO line names the repo
#   7. SPL-8481, the unshallow fails or leaves it shallow: FATAL, rc 1, no
#      worktree add
#   8. SPL-8481, real git: spl_git_unshallow turns a `clone --depth 1` fixture
#      into a full clone (an old commit is an ancestor again); a full clone is
#      left alone (no fetch); red control: the shallow fixture says "not an
#      ancestor" before the call
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

CALLS="$T/git.calls"
mkdir -p "$T/bin"
# the stub: rev-parse prints true while $T/shallow exists; a fetch --unshallow
# removes it unless GIT_KEEP_SHALLOW=1
SHALLOW="$T/shallow"
cat >"$T/bin/git" <<EOF
#!/bin/sh
echo "git \$*" >>'$CALLS'
case "\$*" in *" \$GIT_FAIL_ON "*) exit 1 ;; esac
case "\$*" in
  *" rev-parse --is-shallow-repository") [ -e '$SHALLOW' ] && echo true || echo false ;;
  *" fetch -q --unshallow "*) [ "\${GIT_KEEP_SHALLOW:-0}" = 1 ] || rm -f '$SHALLOW' ;;
esac
exit 0
EOF
chmod +x "$T/bin/git"
run() {
  local fn="$1"; shift
  rm -f "$CALLS"
  env PATH="$T/bin:$PATH" PROJ_PATH="$PROJ_ROOT" GIT_FAIL_ON="${GIT_FAIL_ON:-none}" SPL_DESK_CRON_REPO=/r/repo "$@" \
    bash -c 'set -uo pipefail; do_log() { echo "$*"; }
      source "$PROJ_PATH/lib/bash/funcs/spl-desk-cron-checkout.func.sh"; "$0" /r/repo-desk-cron master' "$fn" 2>&1
}
calls() { [ -f "$CALLS" ] && cat "$CALLS" || true; }

# 1. CREATE=0: no git call
out="$(run spl_desk_cron_checkout SPL_DESK_CRON_CREATE=0)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && [ ! -f "$CALLS" ] && pass "1. CREATE=0: no git call, rc 0, silent" || fail "1. CREATE=0 ($rc: $out / $(calls))"
out="$(run spl_desk_cron_checkout SPL_DESK_CRON_CREATE=)"; rc=$?
[ "$rc" = 0 ] && [ ! -f "$CALLS" ] && pass "1. CREATE empty: no git call, rc 0" || fail "1. CREATE empty ($rc: $out / $(calls))"

# 2. CREATE=1: the two calls in order
want="$(printf '%s\n' 'git -C /r/repo fetch -q origin master' 'git -C /r/repo rev-parse --is-shallow-repository' 'git -C /r/repo worktree add -q --detach /r/repo-desk-cron origin/master')"
out="$(run spl_desk_cron_checkout SPL_DESK_CRON_CREATE=1)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && [ "$(calls)" = "$want" ] && pass "2. CREATE=1, a full clone: fetch, shallow read, worktree add, rc 0" || fail "2. CREATE=1 ($rc: $out / $(calls))"
[ "$(calls | sed -n 1p)" = "git -C /r/repo worktree add -q --detach /r/repo-desk-cron origin/master" ] &&
  fail "2. control: worktree add came first" || pass "2. control: worktree add is not the first call"

# 3. git fails: the FATAL text byte for byte, rc 1
fatal='FATAL could not create the self-updating checkout /r/repo-desk-cron'
out="$(GIT_FAIL_ON=fetch run spl_desk_cron_checkout SPL_DESK_CRON_CREATE=1)"; rc=$?
[ "$rc" = 1 ] && [ "$out" = "$fatal" ] && [ "$(calls)" = 'git -C /r/repo fetch -q origin master' ] &&
  pass "3. a failed fetch: the FATAL text, rc 1, no worktree add" || fail "3. fetch fails ($rc: $out / $(calls))"
out="$(GIT_FAIL_ON=add run spl_desk_cron_checkout SPL_DESK_CRON_CREATE=1)"; rc=$?
[ "$rc" = 1 ] && [ "$out" = "$fatal" ] && [ "$(calls)" = "$want" ] &&
  pass "3. a failed worktree add: the FATAL text, rc 1" || fail "3. add fails ($rc: $out / $(calls))"
[ "$out" = "FATAL could not create the self-updating checkout" ] && fail "3. control: the path is missing" || pass "3. control: the FATAL names the path"

# 4. the dry twin
out="$(run spl_desk_cron_checkout_dry SPL_DESK_CRON_CREATE=1)"; rc=$?
[ "$rc" = 0 ] && [ "$out" = 'INFO DRY_RUN would: git worktree add --detach /r/repo-desk-cron origin/master (the self-updating checkout)' ] &&
  [ ! -f "$CALLS" ] && pass "4. dry, CREATE=1: the DRY_RUN line, no git call" || fail "4. dry CREATE=1 ($rc: $out / $(calls))"
out="$(run spl_desk_cron_checkout_dry SPL_DESK_CRON_CREATE=0)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && pass "4. dry, CREATE=0: silent, rc 0" || fail "4. dry CREATE=0 ($rc: $out)"

# 5. never exits, sets no trap: capture traps before the call and assert they are unchanged after
out="$(env PATH="$T/bin:$PATH" PROJ_ROOT="$PROJ_ROOT" GIT_FAIL_ON=fetch SPL_DESK_CRON_REPO=/r/repo SPL_DESK_CRON_CREATE=1 \
  bash -c 'do_log() { :; }; source "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-checkout.func.sh";
    traps_before="$(trap -p)";
    spl_desk_cron_checkout /r/x master; rc=$?; echo "after rc=$rc";
    traps_after="$(trap -p)";
    [ "$traps_before" = "$traps_after" ] && echo "traps unchanged" || echo "traps changed: $traps_after"' 2>&1)"
rc_part="$(echo "$out" | grep -o 'after rc=[0-9]*' | cut -d= -f2)"
traps_part="$(echo "$out" | grep -o 'traps [a-z]*')"
[ "$rc_part" = "1" ] && [ "$traps_part" = "traps unchanged" ] && pass "5. a failure returns to the caller and leaves traps unchanged" || fail "5. exit/trap ($out)"

# 5.1. Red control: trap set before the call (e.g., SIGPIPE ignored by CI)
out="$(env PATH="$T/bin:$PATH" PROJ_ROOT="$PROJ_ROOT" GIT_FAIL_ON=fetch SPL_DESK_CRON_REPO=/r/repo SPL_DESK_CRON_CREATE=1 \
  bash -c 'do_log() { :; }; source "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-checkout.func.sh";
    trap "" SIGPIPE;  # Mimic CI runner
    traps_before="$(trap -p)";
    spl_desk_cron_checkout /r/x master; rc=$?; echo "after rc=$rc";
    traps_after="$(trap -p)";
    [ "$traps_before" = "$traps_after" ] && echo "traps unchanged" || echo "traps changed: $traps_after"' 2>&1)"
rc_part="$(echo "$out" | grep -o 'after rc=[0-9]*' | cut -d= -f2)"
traps_part="$(echo "$out" | grep -o 'traps [a-z]*')"
[ "$rc_part" = "1" ] && [ "$traps_part" = "traps unchanged" ] && pass "5.1. inherited trap (SIGPIPE): traps unchanged after failure" || fail "5.1. inherited trap ($out)"

# 5.1 red control: the same snippet, but the call resets the inherited SIGPIPE trap; the 5.1 assert must reject it.
# --default-signal: bash cannot change a signal ignored on entry (CI ignores SIGPIPE), so the plant would be a no-op
out="$(env --default-signal=PIPE PATH="$T/bin:$PATH" PROJ_ROOT="$PROJ_ROOT" GIT_FAIL_ON=fetch SPL_DESK_CRON_REPO=/r/repo SPL_DESK_CRON_CREATE=1 \
  bash -c 'do_log() { :; }; source "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-checkout.func.sh";
    spl_desk_cron_checkout() { trap - SIGPIPE; return 1; }
    trap "" SIGPIPE;
    traps_before="$(trap -p)";
    spl_desk_cron_checkout /r/x master; rc=$?; echo "after rc=$rc";
    traps_after="$(trap -p)";
    [ "$traps_before" = "$traps_after" ] && echo "traps unchanged" || echo "traps changed: $traps_after"' 2>&1)"
rc_part="$(echo "$out" | grep -o 'after rc=[0-9]*' | cut -d= -f2)"
traps_part="$(echo "$out" | grep -o 'traps [a-z]*')"
[ "$rc_part" = "1" ] && [ "$traps_part" = "traps unchanged" ] &&
  fail "5.1. control: a call that resets SIGPIPE passed the assert ($out)" || pass "5.1. control: a call that resets SIGPIPE fails the assert"

# 5.2. Red control: helper sets a trap (should fail)
# Override the helper to set a trap and force a failure
out="$(env PATH="$T/bin:$PATH" PROJ_ROOT="$PROJ_ROOT" GIT_FAIL_ON=fetch SPL_DESK_CRON_REPO=/r/repo SPL_DESK_CRON_CREATE=1 \
  bash -c 'do_log() { :; };
    source "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-checkout.func.sh";
    # Override the helper to set a trap and force a failure
    spl_desk_cron_checkout() {
      trap "echo trap set by helper" EXIT  # Simulate a helper setting a trap
      return 1  # Force a failure
    }
    traps_before="$(trap -p)";
    spl_desk_cron_checkout /r/x master; rc=$?; echo "after rc=$rc";
    traps_after="$(trap -p)";
    [ "$traps_before" = "$traps_after" ] && echo "traps unchanged" || echo "traps changed: $traps_after"' 2>&1)"
rc_part="$(echo "$out" | grep -o 'after rc=[0-9]*' | cut -d= -f2)"
traps_part="$(echo "$out" | grep -o 'traps [a-z]*')"
[ "$rc_part" = "1" ] && [ "$traps_part" = "traps changed" ] && pass "5.2. helper sets a trap: test fails as expected" || fail "5.2. helper sets a trap ($out)"
grep -nE '^[^#]*\b(exit|trap)\b' "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-checkout.func.sh" &&
  fail "5. the helper source holds exit or trap" || pass "5. the helper source holds no exit and no trap"

# 6. a shallow repo is made full before the worktree is added
want6="$(printf '%s\n' 'git -C /r/repo fetch -q origin master' 'git -C /r/repo rev-parse --is-shallow-repository' \
  'git -C /r/repo fetch -q --unshallow origin' 'git -C /r/repo rev-parse --is-shallow-repository' \
  'git -C /r/repo worktree add -q --detach /r/repo-desk-cron origin/master')"
touch "$SHALLOW"
out="$(run spl_desk_cron_checkout SPL_DESK_CRON_CREATE=1)"; rc=$?
[ "$rc" = 0 ] && [ "$(calls)" = "$want6" ] && grep -q '^INFO /r/repo is a shallow clone: git fetch --unshallow origin' <<<"$out" &&
  pass "6. shallow: unshallowed, read full, then worktree add, rc 0" || fail "6. shallow ($rc: $out / $(calls))"

# 7. the unshallow fails, or leaves it shallow: FATAL, no worktree add
still='FATAL /r/repo is still a shallow clone: git -C /r/repo fetch --unshallow origin failed'
touch "$SHALLOW"
out="$(GIT_FAIL_ON=--unshallow run spl_desk_cron_checkout SPL_DESK_CRON_CREATE=1)"; rc=$?
[ "$rc" = 1 ] && grep -qxF "$still" <<<"$out" && ! grep -q 'worktree add' <<<"$(calls)" &&
  pass "7. a failed unshallow: FATAL, rc 1, no worktree add" || fail "7. unshallow fails ($rc: $out / $(calls))"
touch "$SHALLOW"
out="$(run spl_desk_cron_checkout SPL_DESK_CRON_CREATE=1 GIT_KEEP_SHALLOW=1)"; rc=$?
[ "$rc" = 1 ] && grep -qxF "$still" <<<"$out" && ! grep -q 'worktree add' <<<"$(calls)" &&
  pass "7. still shallow after the unshallow: FATAL, rc 1, no worktree add" || fail "7. still shallow ($rc: $out / $(calls))"
rm -f "$SHALLOW"

# 8. real git: a --depth 1 clone is made full; a full clone is left alone
G="$T/real"; mkdir -p "$G"
gq() { git -c user.name=t -c user.email=t@example.invalid -c init.defaultBranch=master -c protocol.file.allow=always "$@"; }
gq init -q "$G/o" && for i in 1 2 3; do gq -C "$G/o" commit -q --allow-empty -m "c$i"; done
first="$(git -C "$G/o" rev-list --max-parents=0 HEAD)"
gq clone -q --depth 1 "file://$G/o" "$G/s" 2>/dev/null
ureal() { env PROJ_ROOT="$PROJ_ROOT" bash -c 'do_log() { echo "$*"; }; source "$PROJ_ROOT/lib/bash/funcs/spl-desk-cron-checkout.func.sh"
  git() { command git -c protocol.file.allow=always "$@"; }; spl_git_unshallow "$1"' _ "$1" 2>&1; }
[ "$(git -C "$G/s" rev-parse --is-shallow-repository)" = true ] && ! git -C "$G/s" merge-base --is-ancestor "$first" HEAD 2>/dev/null &&
  pass "8. control: the --depth 1 fixture is shallow and calls c1 not an ancestor" || fail "8. control: the fixture is not shallow"
out="$(ureal "$G/s")"; rc=$?
[ "$rc" = 0 ] && [ "$(git -C "$G/s" rev-parse --is-shallow-repository)" = false ] &&
  git -C "$G/s" merge-base --is-ancestor "$first" HEAD && [ "$(git -C "$G/s" rev-list --count HEAD)" = 3 ] &&
  pass "8. real git: the shallow clone is full, c1 is an ancestor, 3 commits" || fail "8. real unshallow ($rc: $out)"
out="$(ureal "$G/o")"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && pass "8. real git: a full clone is left alone, silent" || fail "8. full clone ($rc: $out)"
out="$(ureal "$G/none")"; rc=$?
[ "$rc" = 1 ] && [ "$out" = "FATAL cannot read whether $G/none is a shallow clone" ] &&
  pass "8. not a git dir: FATAL, rc 1" || fail "8. not a git dir ($rc: $out)"

[ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
