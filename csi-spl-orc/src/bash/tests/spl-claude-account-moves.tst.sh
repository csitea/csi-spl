#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_claude_account_moves (SPL-8389), offline, on fixture
#          .claude.json files and a fixture private overlay in the test's temp
#          dir (placeholder addresses and ids only).
#   1. DRY_RUN is the default: counts the entries to add, writes nothing
#   2. DRY_RUN=0 adds every directed pair of the trusted accounts' login keys,
#      keeps every entry already there, sets a false one true, skips the
#      untrusted account, matches the address in any letter case, leaves the
#      rest of the file as it was, mode 0600, a .bak of the file before
#   3. a re-run adds nothing and does not write
#   4. a trusted account the file has not seen is counted (unseen=)
#   5. no address and no id in the output
#   6. DRY_RUN=cnf writes only when cnf claude_account_moves.apply is true
#   7. refusals: a bad DRY_RUN (2); an empty trusted list writes nothing;
#      a missing file is nothing to do
#   8. red control: a helper that replaces approvedAccountMoves instead of
#      adding to it fails case 2
#   9. the user path (box.env users, getent, sudo -n -u; shims): SPOOL_UI_USER
#      unset = the running user (the cron's, SPL-8473), no WARN; as root no
#      default and a WARN; one file when both users are one, a bad name and
#      a missing user skipped, a sudo refusal FAILED rc 1; red control
#  10. Claude Code's config lock <file>.lock (SPL-8511): a live claude's
#      held lock is waited for and its save kept with every move; a lock
#      held too long = exit 1, nothing written; a dead holder's lock is
#      removed; a lock-less save between build and mv is caught (sha256)
#  11. SPL-8528: the hold is bounded under Claude Code's 10 s stale age (a
#      build past CLAUDE_MOVES_LOCK_HOLD writes nothing); a lock a claude
#      took over while the helper held it is neither written under nor
#      removed; a TERM or HUP mid-build leaves no .claude.json.moves.* copy
#      and no lock
#  12. CLAUDE_MOVES_REPORT=1 (SPL-8393): every trusted pair held or missing by
#      account label, also with DRY_RUN=0 nothing written; an account with two
#      organizations is held only when all its moves are; a bad value (2); red
#      control: a report that takes a false entry as held fails
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
for b in yq jq; do command -v "$b" >/dev/null || { echo "SKIP: no $b"; exit 0; }; done

A1=00000000-0000-4000-8000-0000000000a1; A2=00000000-0000-4000-8000-0000000000a2; A3=00000000-0000-4000-8000-0000000000a3; A4=00000000-0000-4000-8000-0000000000a4
O1=00000000-0000-4000-8000-0000000000b1; O2=00000000-0000-4000-8000-0000000000b2; O3=00000000-0000-4000-8000-0000000000b3; O4=00000000-0000-4000-8000-0000000000b4
F="$T/home/.claude.json"; mkdir -p "$T/home" "$T/cnf"
fixture() {
  jq -n --arg a1 "$A1" --arg a2 "$A2" --arg a3 "$A3" --arg o1 "$O1" --arg o2 "$O2" --arg o3 "$O3" --arg a4 "$A4" --arg o4 "$O4" '{
    numStartups: 7, projects: {"/x": {allowedTools: []}},
    knownAccounts: {
      ($a1): {emailAddress: "User1@Example.com", organizations: {($o1): {name: "o"}}},
      ($a2): {emailAddress: "user2@example.com", organizations: {($o2): {name: "o"}}},
      ($a3): {emailAddress: "stranger@example.com", organizations: {($o3): {name: "o"}}},
      ($a4): {emailAddress: "user4@example.com", organizations: {($o4): {name: "o"}}}},
    approvedAccountMoves: {
      ("login:\($a1):\($o1)>login:\($a2):\($o2)"): true,
      ("login:\($a2):\($o2)>login:\($a1):\($o1)"): false,
      "login:kept-1:kept-2>login:kept-3:kept-4": true}}' >"$F"
  chmod 600 "$F"; rm -f "$F.bak"
}
printf 'claude_trusted_accounts:\n  - user1@example.com\n  - user2@example.com\n  - USER4@example.com\n  - user9@example.com\n  - User1@EXAMPLE.com\n' >"$T/overlay.yaml"
printf 'env:\n  box:\n    auth_replicator:\n      trusted_accounts: []\n    claude_account_moves:\n      apply: false\n' >"$T/cnf/off.yaml"
printf 'env:\n  box:\n    auth_replicator:\n      trusted_accounts: []\n    claude_account_moves:\n      apply: true\n' >"$T/cnf/on.yaml"
HELPER="$PROJ_ROOT/src/bash/scripts/claude-account-moves.sh"

# run <name> [ENV=VAL ...]: the action; output in $T/<name>.log, rc in $T/<name>.rc
run() {
  local n="$1"; shift
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_TEST=1 SPOOL_BOX_TAG=box1 SPL_PRIVATE_CNF="$T/overlay.yaml" \
    CLAUDE_MOVES_CNF="$T/cnf/off.yaml" CLAUDE_MOVES_FILES="$F" MUT="${MUT:-}" MUTT="${MUTT:-}" "$@" bash -c '
    set -uo pipefail
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "$f"; done
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-claude-account-moves.func.sh"
    if [[ -n "$MUTT" ]]; then eval "$(declare -f _cam_targets | sed "/seen+=/d")"; fi
    if [[ -n "$MUT" ]]; then eval "$(declare -f _cam_one | sed "s#bash \"\$s\"#bash \"$MUT\"#")"; fi
    do_spl_claude_account_moves' >"$T/$n.log" 2>&1 </dev/null
  echo $? >"$T/$n.rc"
}
want_moves() {
  local k=("login:$A1:$O1" "login:$A2:$O2" "login:$A4:$O4") x y
  { for x in "${k[@]}"; do for y in "${k[@]}"; do [[ "$x" == "$y" ]] || echo "$x>$y"; done; done
    echo "login:kept-1:kept-2>login:kept-3:kept-4"; } | sort
}

# 1. dry run
fixture; cp "$F" "$T/orig"
run dry
[[ "$(cat "$T/dry.rc")" == 0 ]] && grep -q 'user=.* add=5 wrote=0' "$T/dry.log" && cmp -s "$F" "$T/orig" && [[ ! -e "$F.bak" ]] &&
  pass "1. DRY_RUN default: add=5 counted, file untouched, no .bak" || fail "1. dry run: rc=$(cat "$T/dry.rc") $(cat "$T/dry.log")"
grep -q 'files=1 trusted=4 add=5' "$T/dry.log" && [[ "$(grep -c 'trusted=4 ' "$T/dry.log")" == 2 ]] &&
  pass "1. both trusted= count the unique addresses (a case twin counted once)" || fail "1. trusted counts: $(cat "$T/dry.log")"

# 2. apply
check_apply() {
  local n="$1" l="$2"
  [[ "$(cat "$T/$n.rc")" == 0 ]] && grep -q 'add=5 wrote=1' "$T/$n.log" &&
  [[ "$(jq -r '.approvedAccountMoves | to_entries[] | select(.value == true) | .key' "$F" | sort)" == "$(want_moves)" ]] &&
  [[ "$(jq -r '.approvedAccountMoves | length' "$F")" == 7 ]] &&
  ! grep -F -- "$A3" <<<"$(jq -r '.approvedAccountMoves | keys[]' "$F")" >/dev/null &&
  [[ "$(jq -S 'del(.approvedAccountMoves)' "$F")" == "$(jq -S 'del(.approvedAccountMoves)' "$T/orig")" ]] &&
  [[ "$(stat -c %a "$F")" == 600 && "$(stat -c %a "$F.bak")" == 600 ]] && cmp -s "$F.bak" "$T/orig" &&
  pass "2. $l" || fail "2. $l: rc=$(cat "$T/$n.rc") $(cat "$T/$n.log") moves=$(jq -c .approvedAccountMoves "$F")"
}
run apply DRY_RUN=0
check_apply apply "DRY_RUN=0: all 6 directed pairs of 3 trusted accounts true (4 added), the kept entry kept, the false one set true, the stranger skipped, the rest unchanged, 0600, .bak = before"

# 3. re-run
cp "$F" "$T/after"; run again DRY_RUN=0
[[ "$(cat "$T/again.rc")" == 0 ]] && grep -q 'add=0 wrote=0' "$T/again.log" && cmp -s "$F" "$T/after" &&
  pass "3. a re-run adds nothing, writes nothing" || fail "3. re-run: $(cat "$T/again.log")"

# 4. unseen
grep -q 'matched=3 unseen=1' "$T/apply.log" && grep -q 'unseen: 1 trusted account(s) never logged in here' "$T/apply.log" &&
  pass "4. the trusted account the file has not seen is counted, unseen=1" || fail "4. unseen: $(cat "$T/apply.log")"

# 5. no address, no id
if grep -iE '@example|0000000000|kept-' "$T"/*.log >/dev/null; then fail "5. an address or id reached the output"; else pass "5. no address and no id in any output"; fi

# 6. DRY_RUN=cnf
fixture; cp "$F" "$T/orig"; run cnfoff DRY_RUN=cnf
[[ "$(cat "$T/cnfoff.rc")" == 0 ]] && grep -q 'dry=1' "$T/cnfoff.log" && cmp -s "$F" "$T/orig" &&
  pass "6. DRY_RUN=cnf with apply false: a plan" || fail "6. cnf off: $(cat "$T/cnfoff.log")"
run cnfon DRY_RUN=cnf CLAUDE_MOVES_CNF="$T/cnf/on.yaml"
check_apply cnfon "DRY_RUN=cnf with apply true writes"

# 7. refusals
fixture; cp "$F" "$T/orig"; run badd DRY_RUN=2
[[ "$(cat "$T/badd.rc")" == 2 ]] && cmp -s "$F" "$T/orig" && pass "7. a bad DRY_RUN: exit 2" || fail "7. bad DRY_RUN: $(cat "$T/badd.log")"
printf 'customer_strings:\n  - x\n' >"$T/empty.yaml"; run empty DRY_RUN=0 SPL_PRIVATE_CNF="$T/empty.yaml"
[[ "$(cat "$T/empty.rc")" == 0 ]] && grep -q 'skip: the trusted list is empty' "$T/empty.log" && cmp -s "$F" "$T/orig" &&
  pass "7. an empty trusted list writes nothing" || fail "7. empty list: $(cat "$T/empty.log")"
run nofile DRY_RUN=0 CLAUDE_MOVES_FILES="$T/none/.claude.json"
[[ "$(cat "$T/nofile.rc")" == 0 ]] && grep -q 'nothing to do' "$T/nofile.log" && [[ ! -e "$T/none" ]] &&
  pass "7. a missing .claude.json is nothing to do" || fail "7. no file: $(cat "$T/nofile.log")"
printf '{"approvedAccountMoves": []}' >"$T/bad.json"; run badjson DRY_RUN=0 CLAUDE_MOVES_FILES="$T/bad.json"
[[ "$(cat "$T/badjson.rc")" == 1 ]] && grep -q 'FAILED' "$T/badjson.log" && [[ "$(cat "$T/bad.json")" == '{"approvedAccountMoves": []}' ]] &&
  pass "7. an approvedAccountMoves that is not an object: exit 1, untouched" || fail "7. bad json: $(cat "$T/badjson.log")"

# 8. red control
sed 's/(\$have + (\[ \$add\[\]/((\[ \$add[]/' "$HELPER" >"$T/mut.sh"
if cmp -s "$HELPER" "$T/mut.sh"; then fail "8. red control: the mutation did not apply"; else
  fixture; cp "$F" "$T/orig"; MUT="$T/mut.sh" run red DRY_RUN=0
  out="$(check_apply red x)"
  [[ "$out" == FAIL* ]] && pass "8. red control: a helper that drops the entries already there fails case 2" || fail "8. red control passed: $out"
fi

# 9. the user path the cron takes (no CLAUDE_MOVES_FILES): box.env names the
#    users, getent finds their homes, sudo -n -u runs the helper as each one.
#    Shims on PATH: getent knows agentu, uiuser and the running user (fixture
#    homes; the running user's is h/self), sudo logs its argv and runs the
#    rest as the test user, or refuses (sudo.fail); id says root while
#    id.root exists.
ME="$(id -un)"
mkdir -p "$T/bin" "$T/h/agentu" "$T/h/uiuser" "$T/h/self"
cat >"$T/bin/getent" <<SH
#!/usr/bin/env bash
case "\$2" in agentu|uiuser) echo "\$2:x:4242:4242::$T/h/\$2:/bin/bash" ;; "$ME") echo "\$2:x:4243:4243::$T/h/self:/bin/bash" ;; *) exit 2 ;; esac
SH
cat >"$T/bin/id" <<SH
#!/usr/bin/env bash
[[ -e "$T/id.root" && "\$*" == "-un" ]] && { echo root; exit 0; }
exec /usr/bin/id "\$@"
SH
cat >"$T/bin/sudo" <<SH
#!/usr/bin/env bash
echo "\$*" | cut -d' ' -f1-4 >>"$T/sudo.log"
[[ -e "$T/sudo.fail" ]] && { echo "sudo: a password is required" >&2; exit 1; }
while [[ "\${1:-}" == -* ]]; do [[ "\$1" == -u ]] && shift; shift; done
exec "\$@"
SH
chmod +x "$T/bin/getent" "$T/bin/sudo" "$T/bin/id"
homes() { local u; rm -f "$T/id.root"; for u in agentu uiuser self; do fixture; cp "$F" "$T/h/$u/.claude.json"; rm -f "$T/h/$u/.claude.json.bak"; done; cp "$F" "$T/orig"; rm -f "$T/sudo.log" "$T/sudo.fail"; }
urun() { local n="$1" e="$2"; shift 2; printf '%b' "$e" >"$T/$n.env"
  run "$n" PATH="$T/bin:$PATH" CLAUDE_MOVES_FILES= SPOOL_BOX_ENV="$T/$n.env" "$@"; }
untouched() { cmp -s "$T/h/$1/.claude.json" "$T/orig" && [[ ! -e "$T/h/$1/.claude.json.bak" ]]; }

homes; urun uiunset 'SPOOL_AGENT_USER=agentu\n' DRY_RUN=0
[[ "$(cat "$T/uiunset.rc")" == 0 ]] && ! grep -q WARN "$T/uiunset.log" &&
  grep -q 'user=agentu .*add=5 wrote=1' "$T/uiunset.log" && grep -q "user=$ME .*add=5 wrote=1" "$T/uiunset.log" &&
  grep -q 'files=2 ' "$T/uiunset.log" && [[ "$(cat "$T/sudo.log")" == "-n -u agentu -H" ]] &&
  ! cmp -s "$T/h/self/.claude.json" "$T/orig" && [[ -e "$T/h/self/.claude.json.bak" ]] && untouched uiuser &&
  pass "9. SPOOL_UI_USER unset: the running user (the cron's) is the UI user, no WARN; agentu via sudo -n -u agentu -H, the running user's own file directly" || fail "9. UI user unset: rc=$(cat "$T/uiunset.rc") $(cat "$T/uiunset.log") sudo=$(cat "$T/sudo.log" 2>/dev/null)"

homes; touch "$T/id.root"; urun uiroot 'SPOOL_AGENT_USER=agentu\n'
[[ "$(cat "$T/uiroot.rc")" == 0 ]] && grep -q 'WARN box.env names no SPOOL_UI_USER and this runs as root' "$T/uiroot.log" &&
  grep -q 'files=1 ' "$T/uiroot.log" && ! grep -q 'user=root' "$T/uiroot.log" && untouched self &&
  pass "9. SPOOL_UI_USER unset, run as root: no default UI user, the WARN, the agent user only" || fail "9. as root: rc=$(cat "$T/uiroot.rc") $(cat "$T/uiroot.log")"
rm -f "$T/id.root"

homes; urun uiset 'SPOOL_AGENT_USER=agentu\nSPOOL_UI_USER=uiuser\n'
[[ "$(cat "$T/uiset.rc")" == 0 ]] && grep -q 'files=2 ' "$T/uiset.log" && grep -q 'user=uiuser ' "$T/uiset.log" &&
  ! grep -q "user=$ME " "$T/uiset.log" && ! grep -q WARN "$T/uiset.log" &&
  pass "9. SPOOL_UI_USER set in box.env wins over the running user" || fail "9. UI user set: $(cat "$T/uiset.log")"

homes; urun same 'SPOOL_AGENT_USER=uiuser\nSPOOL_UI_USER=uiuser\n'
[[ "$(cat "$T/same.rc")" == 0 ]] && grep -q 'files=1 ' "$T/same.log" && ! grep -q WARN "$T/same.log" && untouched uiuser &&
  pass "9. SPOOL_AGENT_USER = SPOOL_UI_USER: one file, no WARN, a dry run writes nothing" || fail "9. same user: $(cat "$T/same.log")"

homes; urun skips '' DRY_RUN=0 'CLAUDE_MOVES_USERS=agentu,Bad User,ghost,agentu'
[[ "$(cat "$T/skips.rc")" == 0 ]] && grep -q "WARN 'Bad' is not a user name: skipped" "$T/skips.log" &&
  grep -q 'WARN no user ghost on this box: skipped' "$T/skips.log" && grep -q 'files=1 ' "$T/skips.log" &&
  [[ "$(grep -c . "$T/sudo.log")" == 1 ]] && untouched uiuser &&
  pass "9. a bad name and a user getent does not find: WARN, skipped, rc 0; a name twice runs once" || fail "9. skips: rc=$(cat "$T/skips.rc") $(cat "$T/skips.log")"

homes; touch "$T/sudo.fail"; urun sudono 'SPOOL_AGENT_USER=agentu\nSPOOL_UI_USER=uiuser\n' DRY_RUN=0
[[ "$(cat "$T/sudono.rc")" == 1 ]] && [[ "$(grep -c 'FAILED (exit 1): sudo: a password is required' "$T/sudono.log")" == 2 ]] &&
  grep -q 'files=2 .*rc=1' "$T/sudono.log" && untouched agentu && untouched uiuser &&
  pass "9. sudo refuses: FAILED per user, rc 1, both files untouched" || fail "9. sudo refusal: rc=$(cat "$T/sudono.rc") $(cat "$T/sudono.log")"

# 9 red control: _cam_targets without its each-user-once guard fails the
# one-file case
homes; MUTT=1 urun samered 'SPOOL_AGENT_USER=uiuser\nSPOOL_UI_USER=uiuser\n'
grep -q 'files=1 ' "$T/samered.log" && fail "9. red control: a doubled user still read files=1" ||
  pass "9. red control: without the each-user-once guard the one-file case fails ($(grep -o 'files=[0-9]*' "$T/samered.log"))"
if grep -iE '@example|0000000000|kept-' "$T"/*.log >/dev/null; then fail "9. an address or id reached the output"; else pass "9. no address and no id in the user-path output"; fi


# 10. Claude Code's own config lock, <file>.lock (SPL-8511). The helper runs
#     as the file's user, addresses on stdin; hk <name> [ENV=VAL ...] runs it
#     in the background, stderr in $T/<name>.err, rc in $T/<name>.rc.
TRUSTED="$(printf 'user1@example.com\nuser2@example.com\nuser4@example.com\n')"
hk() { local n="$1"; shift
  ( env "$@" bash "$HELPER" apply "$F" <<<"$TRUSTED" >"$T/$n.out" 2>"$T/$n.err"; echo $? >"$T/$n.rc" ) & }
has_moves() { [[ "$(jq -r '.approvedAccountMoves | to_entries[] | select(.value == true) | .key' "$F" | sort)" == "$(want_moves)" ]]; }
# claude_save <numStartups>: what a live claude does under its lock: it
# re-read the file when it took the lock and now writes its copy (tmp + mv).
claude_save() { jq ".numStartups = $1" "$T/orig" >"$F.tmp.claude" && mv -f "$F.tmp.claude" "$F"; }

# 10a. a live claude holds the lock: the helper waits, claude saves and
#      releases, the helper re-reads and both updates are in the file
fixture; cp "$F" "$T/orig"; mkdir "$F.lock"
hk lk CLAUDE_MOVES_LOCK_WAIT=20; hpid=$!
wait_event 15 bash -c "grep -q '^waiting: ' '$T/lk.err' || [[ -s '$T/lk.rc' ]]"
claude_save 8; rmdir "$F.lock"; wait "$hpid"
[[ "$(cat "$T/lk.rc")" == 0 ]] && grep -q '^waiting: .*\.lock is held' "$T/lk.err" && grep -q 'add=5 wrote=1' "$T/lk.out" &&
  [[ "$(jq .numStartups "$F")" == 8 ]] && has_moves && [[ ! -e "$F.lock" ]] &&
  pass "10. a claude holding <file>.lock: the helper waits for it, then the claude's save AND every move are in the file, the lock is gone" ||
  fail "10. lock held by claude: rc=$(cat "$T/lk.rc") err=$(cat "$T/lk.err") out=$(cat "$T/lk.out") numStartups=$(jq .numStartups "$F") moves=$(jq -c .approvedAccountMoves "$F")"

# 10b. the lock stays held: nothing written, the claude's lock left alone
fixture; cp "$F" "$T/orig"; mkdir "$F.lock"
hk busy CLAUDE_MOVES_LOCK_WAIT=1; wait $!
[[ "$(cat "$T/busy.rc")" == 1 ]] && grep -q 'FATAL .*\.lock held for 1 s; nothing written' "$T/busy.err" &&
  cmp -s "$F" "$T/orig" && [[ ! -e "$F.bak" && -d "$F.lock" ]] &&
  pass "10. a lock held past CLAUDE_MOVES_LOCK_WAIT: exit 1, file untouched, no .bak, the holder's lock kept" ||
  fail "10. lock never released: rc=$(cat "$T/busy.rc") $(cat "$T/busy.err")"
rmdir "$F.lock"

# 10c. a dead holder's lock (older than CLAUDE_MOVES_LOCK_STALE) is removed
fixture; cp "$F" "$T/orig"; mkdir "$F.lock"; touch -d '-1 hour' "$F.lock"
hk stale CLAUDE_MOVES_LOCK_WAIT=5; wait $!
[[ "$(cat "$T/stale.rc")" == 0 ]] && grep -q 'WARN removed a stale' "$T/stale.err" && has_moves && [[ ! -e "$F.lock" ]] &&
  pass "10. a lock an hour old is a dead holder's: removed, the moves written, no lock left" ||
  fail "10. stale lock: rc=$(cat "$T/stale.rc") $(cat "$T/stale.err")"

# 10d. a writer that takes no lock (an older claude) saves between the
#      helper's build and its mv (a jq shim plays it, once): the sha256
#      recheck catches it, the helper reads again, both updates are kept
mkdir -p "$T/jqbin"
cat >"$T/jqbin/jq" <<SH
#!/usr/bin/env bash
out="\$($(command -v jq) "\$@")"; rc=\$?
if [[ "\$*" == *"--arg out doc"* && -e "$T/jq.once" ]]; then rm -f "$T/jq.once"
  $(command -v jq) '.numStartups = 9' "$F" >"$F.tmp.old" && mv -f "$F.tmp.old" "$F"; fi
printf '%s\n' "\$out"; exit \$rc
SH
chmod +x "$T/jqbin/jq"
fixture; cp "$F" "$T/orig"; touch "$T/jq.once"
hk nolock PATH="$T/jqbin:$PATH"; wait $!
[[ "$(cat "$T/nolock.rc")" == 0 && ! -e "$T/jq.once" ]] && [[ "$(jq .numStartups "$F")" == 9 ]] && has_moves &&
  pass "10. a lock-less save between build and mv: caught by the sha256 recheck, read again, both updates kept" ||
  fail "10. lock-less writer: rc=$(cat "$T/nolock.rc") $(cat "$T/nolock.err") numStartups=$(jq .numStartups "$F")"

# 11. SPL-8528. A jq shim plays a slow build: on the build call it does
#     what $T/jq.mode says, then runs the real jq. "sleep <s>": the build
#     takes that long (a fixture, not a wait); "steal": a claude took the
#     helper's lock as stale and holds its own (rmdir, then mkdir a new one).
JQ_REAL="$(command -v jq)"
cat >"$T/jqbin/jq" <<SH
#!/usr/bin/env bash
if [[ "\$*" == *"--arg out doc"* && -s "$T/jq.mode" ]]; then
  read -r m a <"$T/jq.mode"
  case "\$m" in
    sleep) sleep "\$a" & echo \$! >"$T/jq.pid"; wait ;;
    steal) rmdir "$F.lock" && sleep 0.05 && mkdir "$F.lock" ;;
  esac
fi
exec "$JQ_REAL" "\$@"
SH
chmod +x "$T/jqbin/jq"
moves_tmp() { find "$T/home" -maxdepth 1 -name '.claude.json.moves.*' | grep -c .; }
untouched_f() { cmp -s "$F" "$T/orig"; }

# 11a. a build past the hold: exit 1, nothing written, our lock released
fixture; cp "$F" "$T/orig"; echo 'sleep 2' >"$T/jq.mode"
hk hold PATH="$T/jqbin:$PATH" CLAUDE_MOVES_LOCK_HOLD=1; wait $!
[[ "$(cat "$T/hold.rc")" == 1 ]] && grep -q 'FATAL .*\.lock held over 1 s or no longer ours; nothing written' "$T/hold.err" &&
  untouched_f && [[ ! -e "$F.lock" && "$(moves_tmp)" == 0 ]] &&
  pass "11. a build past CLAUDE_MOVES_LOCK_HOLD (under Claude Code's 10 s stale age): exit 1, file untouched, our lock removed, no temp copy" ||
  fail "11. hold bound: rc=$(cat "$T/hold.rc") $(cat "$T/hold.err") lock=$([[ -e "$F.lock" ]] && echo left) tmp=$(moves_tmp)"

# 11b. a claude took the lock over mid-build: nothing written, its lock kept
fixture; cp "$F" "$T/orig"; echo 'steal' >"$T/jq.mode"
hk steal PATH="$T/jqbin:$PATH"; wait $!
[[ "$(cat "$T/steal.rc")" == 1 ]] && grep -q 'no longer ours; nothing written' "$T/steal.err" &&
  grep -q 'WARN .*\.lock is no longer the one this helper made: left to its holder' "$T/steal.err" &&
  untouched_f && [[ -d "$F.lock" && "$(moves_tmp)" == 0 ]] &&
  pass "11. a lock a claude took over while the helper held it: not written under, and the claude's lock left in place" ||
  fail "11. stolen lock: rc=$(cat "$T/steal.rc") $(cat "$T/steal.err") lock=$([[ -d "$F.lock" ]] && echo kept || echo removed) numStartups=$(jq .numStartups "$F")"
rmdir "$F.lock" 2>/dev/null

# 11c. TERM, and HUP, while the helper builds: no .moves. copy, no lock.
#      (INT is trapped too, but a job started with & ignores SIGINT from
#      birth in a non-interactive bash and cannot trap it: untested here.)
#      The shim's "sleep" runs in the background and leaves its pid in
#      $T/jq.pid; the signal goes to the helper, then the sleep is ended so
#      the build returns and the helper acts on the signal.
for sig in TERM HUP; do
  fixture; cp "$F" "$T/orig"; echo 'sleep 30' >"$T/jq.mode"; rm -f "$T/jq.pid"
  env PATH="$T/jqbin:$PATH" bash "$HELPER" apply "$F" <<<"$TRUSTED" >"$T/sig.out" 2>"$T/sig.err" & hpid=$!
  wait_event 15 bash -c "[[ -s '$T/jq.pid' ]] && ls -a '$T/home' | grep -q '^\.claude\.json\.moves\.'"
  kill -s "$sig" "$hpid"; kill "$(cat "$T/jq.pid")"
  wait "$hpid"; rc=$?
  [[ "$rc" != 0 && "$(moves_tmp)" == 0 && ! -e "$F.lock" ]] && untouched_f &&
    pass "11. $sig mid-build: the 0600 .claude.json.moves.* copy and the lock are removed, the file untouched (rc $rc)" ||
    fail "11. $sig mid-build: rc=$rc tmp=$(moves_tmp) lock=$([[ -e "$F.lock" ]] && echo left) $(cat "$T/sig.err")"
  find "$T/home" -maxdepth 1 -name '.claude.json.moves.*' -delete; rmdir "$F.lock" 2>/dev/null
done
rm -f "$T/jq.mode"

# 12. the read-only report
lab() { printf 'acct-%s' "$(printf '%s' "$1" | sha256sum | cut -c1-8)"; }
L1="$(lab "$A1")" L2="$(lab "$A2")" L4="$(lab "$A4")"
want_report() { printf '%s\n' "held $L1>$L2" "missing $L1>$L4" "missing $L2>$L1" "missing $L2>$L4" "missing $L4>$L1" "missing $L4>$L2" | sort; }
got_report() { grep -oE '(held|missing) acct-.*' "$T/$1.log" | sort; }
fixture; cp "$F" "$T/orig"; run report CLAUDE_MOVES_REPORT=1 DRY_RUN=0
[[ "$(cat "$T/report.rc")" == 0 && "$(got_report report)" == "$(want_report)" ]] && untouched_f && [[ ! -e "$F.bak" && ! -e "$F.lock" ]] &&
  grep -q 'pairs=6 held=1 missing=5 other=1 unseen=1' "$T/report.log" && ! grep -iE '@example|0000000000|kept-' "$T/report.log" >/dev/null &&
  pass "12. the report: 1 pair held, 5 missing (a false one too), by label only; with DRY_RUN=0 nothing written" || fail "12. report: rc=$(cat "$T/report.rc") $(cat "$T/report.log")"
jq --arg a "$A2" --arg o "$O3" '.knownAccounts[$a].organizations[$o] = {name: "o"}' "$T/orig" >"$F"; run twoorg CLAUDE_MOVES_REPORT=1
grep -q "missing $L1>$L2\$" "$T/twoorg.log" && grep -q 'held=0 ' "$T/twoorg.log" &&
  pass "12. an account with a second organization: its pair is missing until every move is there" || fail "12. two organizations: $(cat "$T/twoorg.log")"
run badrep CLAUDE_MOVES_REPORT=yes
[[ "$(cat "$T/badrep.rc")" == 2 ]] && pass "12. a bad CLAUDE_MOVES_REPORT: exit 2" || fail "12. bad value: $(cat "$T/badrep.log")"
sed 's/if \$have\[\$p\] == true/if ($have | has($p))/' "$HELPER" >"$T/mut12.sh"; fixture
MUT="$T/mut12.sh" run redrep CLAUDE_MOVES_REPORT=1
if cmp -s "$HELPER" "$T/mut12.sh" || [[ "$(got_report redrep)" == "$(want_report)" ]]; then fail "12. red control passed"
else pass "12. red control: a report that counts a false entry as held fails"; fi

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAIL"; exit 1; }
