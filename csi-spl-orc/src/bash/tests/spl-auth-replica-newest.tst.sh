#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the newest login wins, the box side (SPL-8158, spec 058 "Auth
# Replicator" section 2.6; owner HUM-10 t1 45c362c9 answer 6e8417bd), on a
# temp tree, a stub hub and FAKE Claude logins (no real login is read):
# do_spl_auth_replica_publish's sign-in claim and do_spl_auth_replicator's
# account switch through the REAL do_spl_agent_cred_sync.
#   1. publish: a login after none is a sign-in: sent with --signed-in-at and
#      --base-gen (the hub generation the box last read); the hub's answer
#      records it published at the stored generation
#   2. publish: a login of another account than the one before it (the
#      owner's /login with another account) is a sign-in, also on a box that
#      is not the source and when the hub holds another account
#   3. publish: claude's own renewal of the same account inherits the
#      generation and is sent without a claim; a renewal of an account other
#      than the hub's is not sent (the replicator takes the hub's)
#   4. publish: a box with no login.state yet (upgraded to this code) never
#      claims a sign-in
#   5. publish: the hub's stale_signin / signin_future exit 0 and mark the
#      login stale; its next renewal stays stale (never a claim)
#   6. replicator: the hub's newer sign-in of another TRUSTED account
#      (SPL-8387's trusted pair, c-001@sat ruling ce3398c6) replaces a
#      known older login here through the real sync: the account switched,
#      the old file kept as .bak-cred-*, the claude -p proof ran;
#      login.state records the fetched generation; 6b: its token expiring
#      before the login here, nothing copied (never an older token); 6c: an
#      account not on the trusted list, REFUSED
#   7. replicator: a login here that is a sign-in the hub has not stored
#      yet, or one not classified yet, is never switched (REFUSED, untouched)
#   8. replicator: a switch whose proof fails is rolled back
#   9. replicator: inside every_min a tick still fetches when the hub holds a
#      newer sign-in of another account; with the same account it skips
#  10. upgrade (R7 W1): a box with no login.state holding a NEWER login of
#      another account than the hub's is never switched to the hub's copy
#      stored before the box first compared them (its renewal neither); a
#      sign-in the hub stores later (a higher generation) does switch it
#  11. tick lock (R7 W2): a publisher tick while another holds the lock
#      skips (rc 0, nothing sent); 11b a replicator tick skips too (rc 0,
#      nothing fetched); 11c the lock goes with the tick: free after it while
#      the claude -p child it started still runs
#  12. upgrade with the hub's account (R7 r2 W1): an unknown login of the
#      hub's account takes the hub's generation as its baseline at the first
#      compare (12 the replicator's, 12b the publisher's); the next sign-in of
#      another account switches it
#   CONTROL (red): with no account trusted, case 6 fails
#   (NEWEST_RED=notrusted replays it); with the unknown-login guard
#   gone, case 10 fails (NEWEST_RED=nounknown); with no replicator tick
#   lock, case 11b fails (NEWEST_RED=nolock); with the lock an fd of the
#   tick, case 11c fails (NEWEST_RED=fdlock)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-auth-replicator spl-auth-replica-publish spl-agent-cred-sync"

SECRET="fake-oauth-token-$$"
ME="$(id -un)"; CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
HH="$T/here"; SH="$T/src"; PLOG="$T/probe.log"; HLOG="$T/hub.log"
mkclaude() { mkdir -p "$1/.claude"; printf '{"claudeAiOauth":{"accessToken":"%s-%s","refreshToken":"%s-renew","expiresAt":%s}}\n' "$SECRET" "$2" "$SECRET" "$2" >"$1/.claude/.credentials.json"
  printf '{"oauthAccount":{"accountUuid":"%s","emailAddress":"%s@example.com"},"hasCompletedOnboarding":true,"projects":{"p":1}}\n' "$3" "$3" >"$1/.claude.json"; chmod 600 "$1/.claude/.credentials.json" "$1/.claude.json"; }
lab() { printf 'acct-%s' "$(printf '%s' "$1" | sha256sum | cut -c1-8)"; }
reset() { rm -rf "$HH" "$SH" "$T/st" "$T/shm" "$T/pub"; mkdir -p "$HH/.local/bin" "$T/st" "$T/shm"; : >"$PLOG"; : >"$HLOG"
  printf '#!/bin/bash\necho "$*" >>%q\n[[ -n "${FAKE_PROOF_BG:-}" ]] && { sleep 60 </dev/null >/dev/null 2>&1 & echo $! >"$FAKE_PROOF_BG"; }\necho "${FAKE_PROOF_OUT:-ok}"\n' "$PLOG" >"$HH/.local/bin/claude"; chmod +x "$HH/.local/bin/claude"; }
state() { cat "$T/st/login.state" 2>/dev/null; }

# the stub hub: recipients answers HUB_RCPT; publish records its args and
# answers PUB_GEN or refuses PUB_REFUSE; fetch writes $FETCH_HOME's login
# as FETCH_LABEL at generation FETCH_GEN
cat >"$T/hub" <<'H'
#!/usr/bin/env bash
echo "$*" >>"$HLOG"
op="$2"; dir=""; a=("$@"); while (($#)); do [[ "$1" == --dir ]] && dir="$2"; shift; done
case "$op" in
  enroll) echo '{"state":"unchanged"}' ;;
  recipients) if [[ -n "${HUB_RCPT:-}" ]]; then echo "$HUB_RCPT"
    else echo '{"kind":"claude","recipients":[{"box":"far-box","recipient":"age1x"}],"unenrolled":[],"sealed_to":null}'; fi ;;
  publish) [[ -n "${PUB_REFUSE:-}" ]] && { echo "spool: hub refused: $PUB_REFUSE (the hub's rule)" >&2; exit 1; }
    echo "${a[*]}" >"$T/pub.args"
    echo "{\"kind\":\"claude\",\"state\":\"published\",\"sealed_to\":[\"far-box\"],\"files\":2,\"published_at\":\"2026-12-16T00:00:00Z\",\"signin_gen\":${PUB_GEN:-1}}" ;;
  fetch) mkdir -p "$dir/.claude"; cp "$FETCH_HOME/.claude/.credentials.json" "$dir/.claude/"
    jq -c '{oauthAccount, hasCompletedOnboarding}' "$FETCH_HOME/.claude.json" >"$dir/.claude.json"
    echo "{\"kind\":\"claude\",\"account_label\":\"$FETCH_LABEL\",\"expires_at\":\"2030-01-01T00:00:00Z\",\"published_at\":\"2026-12-16T00:00:00Z\",\"signin_gen\":${FETCH_GEN:-1},\"signed_in_at\":\"2026-12-16T00:00:00Z\",\"files\":[\".claude.json\",\".claude/.credentials.json\"]}" ;;
esac
H
chmod +x "$T/hub"
export T HLOG
rcpt() { printf '{"kind":"claude","recipients":[{"box":"far-box","recipient":"age1x"}],"unenrolled":[],"sealed_to":["age1x"],"expires_at":"2030-01-01T00:00:00Z","account_label":"%s","published_by":"far-box","signin_gen":%s}' "$1" "$2"; }

cat >"$T/cred" <<C
#!/usr/bin/env bash
[[ "\$1" == probe ]] && { echo "\${FAKE_PROBE:-ok} stub"; exit 0; }
LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=\${CRED_HOME:-$HH} LOGIN_SUDO= exec bash $CRED "\$@"
C
chmod +x "$T/cred"
mkdir -p "$T/spool"; : >"$T/spool/box.env"
# the trusted pair (SPL-8387): a switch moves only between listed accounts; placeholder addresses
trust() { printf 'claude_trusted_accounts:\n' >"$T/overlay.yaml"; local a; for a in "$@"; do printf '  - %s@example.com\n' "$a" >>"$T/overlay.yaml"; done; }
trust u-a u-b
common=(SPL_PRIVATE_CNF="$T/overlay.yaml" SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box-a SPOOL_AGENT_USER="$ME" AUTH_REPLICA_CRED_CMD="$T/cred"
  AUTH_REPLICA_HUB_CMD="$T/hub" AUTH_REPLICA_STATE_DIR="$T/st" AUTH_REPLICA_TMP="$T/shm" AUTH_REPLICA_CNF="$CNF" LOGIN_STATE_DIR="$T/lc" LOGIN_SEND=true)
publ() { SNIPPET="${RED:-}do_spl_auth_replica_publish" in_orc "${common[@]}" CRED_HOME="$HH" "$@" 2>&1; }
RED=""
# the red control: no account is trusted (the trusted-pair rule of SPL-8387 refuses every switch)
[[ "${NEWEST_RED:-}" == nounknown ]] && RED='_arn_unknown_older() { return 0; }; '
[[ "${NEWEST_RED:-}" == notrusted ]] && RED='_ar_trusted() { echo none; }; '
# the replicator takes no tick lock (c-427 W1): case 11b fails
[[ "${NEWEST_RED:-}" == nolock ]] && RED='do_spl_auth_replicator() { _ar_run; }; '
# the lock is an fd of the tick, inherited by its children (c-427 W2): case 11c fails
[[ "${NEWEST_RED:-}" == fdlock ]] && RED='_arn_locked() { local st; st="$(spl_auth_replica_state_dir)"; mkdir -p "$st"; exec 9>"$st/tick.lock"
  flock -w "${AUTH_REPLICA_LOCK_WAIT_S:-120}" 9 || { echo "auth-replica: busy: another tick holds $st/tick.lock: this tick skips"; return 0; }; "$@"; }; '
repl() { SNIPPET="${RED}do_spl_auth_replicator" in_orc "${common[@]}" CRED_HOME="$HH" CRED_AGENT_HOME="$HH" CRED_SUDO= CRED_SYNC_CNF="$CNF" \
  FETCH_HOME="$SH" "$@" 2>&1; }
A="$(lab u-a)"; B="$(lab u-b)"
ALL=""

# 1
reset; o0="$(publ DRY_RUN=0)"; s0="$(state)"; echo 3 >"$T/st/hub.gen"
mkclaude "$HH" 1900000000000 u-a
o="$(publ DRY_RUN=0 PUB_GEN=4)"; rc=$?; ALL+="$o0$o"
read -r _ slab sgen sat skind <<<"$(state)"
if [[ "$s0" == "none - 0 0 none" && $rc == 0 && "$(cat "$T/pub.args" 2>/dev/null)" =~ --signed-in-at\ [0-9T:-]+Z\ --base-gen\ 3 \
  && "$o" == *"published $A"*"as a sign-in, generation 4"* && "$slab $sgen $skind" == "$A 4 published" && "$sat" =~ ^[1-9][0-9]+$ ]]; then
  pass "1 a login after none is a sign-in: claimed on base generation 3, recorded published at generation 4"
else fail "1 sign-in after none rc=$rc state='$(state)' args='$(cat "$T/pub.args" 2>/dev/null)'"; echo "$o"; fi

# 2
mkclaude "$HH" 1900000000000 u-b; rm -f "$T/pub.args"
o="$(publ DRY_RUN=0 PUB_GEN=5 HUB_RCPT="$(rcpt "$A" 4)")"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$(cat "$T/pub.args" 2>/dev/null)" == *"--account $B"*"--base-gen 4"* && "$(state)" == *" $B 5 "*" published" ]] \
  && pass "2 another account than the login before it is a sign-in, sent while the hub holds the other account" \
  || { fail "2 account switch rc=$rc state='$(state)'"; echo "$o"; }

# 3
mkclaude "$HH" 1950000000000 u-b; rm -f "$T/pub.args"
o="$(publ DRY_RUN=0 HUB_RCPT="$(rcpt "$B" 5)")"; rc=$?; ALL+="$o"
[[ $rc == 0 && -f "$T/pub.args" && "$(cat "$T/pub.args")" != *--signed-in-at* && "$(state)" == *" $B 5 "*" renewal" ]] \
  && pass "3 claude's renewal of the same account inherits generation 5, sent with no claim" || { fail "3 renewal rc=$rc state='$(state)'"; echo "$o"; }
mkclaude "$HH" 1960000000000 u-b; rm -f "$T/pub.args"
o="$(publ DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 6)")"; rc=$?; ALL+="$o"
[[ $rc == 0 && ! -f "$T/pub.args" && "$o" == *"is a renewal of another account than the hub's sign-in ($A, generation 6)"* ]] \
  && pass "3 a renewal of an account other than the hub's newer sign-in is not sent" || { fail "3 stale renewal rc=$rc"; echo "$o"; }

# 4
reset; mkclaude "$HH" 1900000000000 u-b; rm -f "$T/pub.args"
o="$(publ DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 2)")"; rc=$?; ALL+="$o"
[[ $rc == 0 && ! -f "$T/pub.args" && "$(state)" == *" $B 0 0 unknown" ]] \
  && pass "4 no login.state yet (an upgraded box): a login of unknown generation, never a claim" || { fail "4 upgrade rc=$rc state='$(state)'"; echo "$o"; }

# 5
bad=0
for tok in stale_signin signin_future; do
  reset; printf 'none - 0 0 none\n' >"$T/st/login.state"; mkclaude "$HH" 1900000000000 u-b
  o="$(publ DRY_RUN=0 PUB_REFUSE=$tok HUB_RCPT="$(rcpt "$A" 2)")"; rc=$?; ALL+="$o"
  [[ $rc == 0 && "$o" == *"nothing to do: the hub answers $tok"* && "$(state)" == *" $B "*" stale" ]] || { bad=1; echo "  $tok rc=$rc state='$(state)' $o"; }
done
mkclaude "$HH" 1950000000000 u-b; rm -f "$T/pub.args"
o="$(publ DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 2)")"; ALL+="$o"
[[ $bad == 0 && ! -f "$T/pub.args" && "$(state)" == *" stale" ]] \
  && pass "5 stale_signin / signin_future exit 0, the login is stale and its renewal is never a claim" || { fail "5 stale"; echo "$o"; }

# 6
c6() { reset; mkclaude "$SH" "${C6_SRC_EXP:-1990000000000}" u-b; mkclaude "$HH" 1950000000000 u-a
  printf '%s %s 1 0 %s\n' "$(sha256sum "$HH/.claude/.credentials.json" | cut -c1-12)" "$A" "${1:-renewal}" >"$T/st/login.state"; }
c6; o="$(repl DRY_RUN=0 FETCH_LABEL="$B" FETCH_GEN=2)"; rc=$?; ALL+="$o"
if [[ $rc == 0 && "$o" == *"replaced the account $A with $B (both trusted, the standing go"* && "$o" == *"the claude -p proof is ok"* ]] \
  && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" && grep -q 1950000000000 "$HH/.claude/.credentials.json".bak-cred-* \
  && [[ "$(jq -r '.oauthAccount.accountUuid' "$HH/.claude.json")" == u-b && "$(state)" == *" $B 2 "*" fetched" && -s "$PLOG" ]]; then
  pass "6 the hub's newer sign-in of another trusted account replaces an older login here, .bak kept, proof ok"
else fail "6 switch rc=$rc state='$(state)'"; echo "$o"; fi
C6_SRC_EXP=1900000000000 c6; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(repl DRY_RUN=0 FETCH_LABEL="$B" FETCH_GEN=2)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"the source is not newer"*"nothing copied"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && [[ ! -s "$PLOG" ]] \
  && pass "6b a newer sign-in whose token expires before the login here: nothing copied (SPL-8387 guard 1: never an older token)" || { fail "6b older token rc=$rc"; echo "$o"; }
trust u-a; c6; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(repl DRY_RUN=0 FETCH_LABEL="$B" FETCH_GEN=2)"; rc=$?; ALL+="$o"; trust u-a u-b
[[ $rc == 2 && "$o" == *"REFUSED the target's main login is another account"*"the source trusted: no, the target: yes"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && [[ ! -s "$PLOG" ]] \
  && pass "6c a newer sign-in of an account not on the trusted list: REFUSED, untouched (SPL-8387)" || { fail "6c untrusted rc=$rc"; echo "$o"; }

# 7
bad=0
for k in signin unclassified; do
  c6 "$k"; [[ "$k" == unclassified ]] && rm -f "$T/st/login.state"; cp "$HH/.claude/.credentials.json" "$T/before"
  o="$(repl DRY_RUN=0 FETCH_LABEL="$B" FETCH_GEN=2)"; rc=$?; ALL+="$o"
  [[ $rc == 2 && "$o" == *"no account switch"* && "$o" == *"REFUSED the target's main login is another account"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" \
    || { bad=1; echo "  $k rc=$rc $o"; }
done
((bad == 0)) && pass "7 a sign-in here not stored yet, or a login not classified yet, is never switched" || fail "7 held switch"

# 8
c6; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(repl DRY_RUN=0 FETCH_LABEL="$B" FETCH_GEN=2 FAKE_PROOF_OUT=fail)"; rc=$?; ALL+="$o"
[[ $rc == 1 && "$o" == *"FAILED the claude -p proof"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" \
  && [[ "$(jq -r '.oauthAccount.accountUuid' "$HH/.claude.json")" == u-a ]] \
  && pass "8 a switch whose proof fails is rolled back" || { fail "8 roll back rc=$rc"; echo "$o"; }

# 9
c6; date +%s >"$T/st/replicator.last"; : >"$HLOG"
o1="$(repl DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 1)" FETCH_LABEL="$A" FETCH_GEN=1)"
o2="$(repl DRY_RUN=0 HUB_RCPT="$(rcpt "$B" 2)" FETCH_LABEL="$B" FETCH_GEN=2)"; ALL+="$o1$o2"
[[ "$o1" == *"skip: the last fetch was"* && "$o2" == *"the hub holds a newer sign-in of another account ($B)"* && "$o2" == *"replaced the account $A with $B"* ]] \
  && pass "9 inside every_min: the same account skips, a newer sign-in of another account is fetched at this tick" || { fail "9 fast tick"; echo "$o1"; echo "---"; echo "$o2"; }

# 10
reset; mkclaude "$SH" 1990000000000 u-a; mkclaude "$HH" 1950000000000 u-b; cp "$HH/.claude/.credentials.json" "$T/before"
o1="$(publ DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 1)")"
o2="$(repl DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 1)" FETCH_LABEL="$A" FETCH_GEN=1)"; r2=$?; s2="$(state)"; k2=0; cmp -s "$T/before" "$HH/.claude/.credentials.json" && k2=1
mkclaude "$HH" 1960000000000 u-b; rm -f "$T/st/replicator.last"
o3="$(publ DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 1)")"
o4="$(repl DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 1)" FETCH_LABEL="$A" FETCH_GEN=1)"; k4=0; grep -q 1960000000000 "$HH/.claude/.credentials.json" && k4=1
rm -f "$T/st/replicator.last"
o5="$(repl DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 2)" FETCH_LABEL="$A" FETCH_GEN=2)"; ALL+="$o1$o2$o3$o4$o5"
if [[ $k2 == 1 && $k4 == 1 && "$s2" == *" $B 1 "[1-9]*" unknown" && "$o2" == *"is from before the newest-login code"* && "$o4" == *"no account switch"* \
  && "$o5" == *"replaced the account $B with $A"* && "$(jq -r '.oauthAccount.accountUuid' "$HH/.claude.json")" == u-a && "$(state)" == *" $A 2 "*" fetched" ]]; then
  pass "10 an upgraded box's newer login of another account is never switched to the hub's older copy (nor its renewal); a later hub sign-in switches it"
else fail "10 upgrade pull k2=$k2 k4=$k4 s2='$s2' state='$(state)'"; echo "$o2"; echo "---"; echo "$o4"; echo "---"; echo "$o5"; fi

# 11
reset; mkclaude "$HH" 1900000000000 u-a; rm -f "$T/pub.args"
flock -o "$T/st/tick.lock" sleep 30 & lp=$!; sleep 0.3
o1="$(publ DRY_RUN=0 AUTH_REPLICA_LOCK_WAIT_S=1)"; r1=$?; a1=0; [[ -f "$T/pub.args" ]] && a1=1
kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null
o2="$(publ DRY_RUN=0 AUTH_REPLICA_LOCK_WAIT_S=1)"; r2=$?
flock -n "$T/st/tick.lock" true; r3=$?; ALL+="$o1$o2"
[[ $r1 == 0 && $a1 == 0 && "$o1" == *"busy: another tick holds"* && $r2 == 0 && -f "$T/pub.args" && $r3 == 0 ]] \
  && pass "11 a tick while the lock is held skips (rc 0, nothing sent); the next one runs; the lock is free after it" \
  || { fail "11 tick lock r1=$r1 a1=$a1 r2=$r2 r3=$r3"; echo "$o1"; echo "---"; echo "$o2"; }
c6; cp "$HH/.claude/.credentials.json" "$T/before"; : >"$HLOG"
flock -o "$T/st/tick.lock" sleep 30 & lp=$!; sleep 0.3
o1="$(repl DRY_RUN=0 AUTH_REPLICA_LOCK_WAIT_S=1 FETCH_LABEL="$B" FETCH_GEN=2)"; r1=$?
kill "$lp" 2>/dev/null; wait "$lp" 2>/dev/null; ALL+="$o1"
[[ $r1 == 0 && "$o1" == *"busy: another tick holds"* ]] && ! grep -q fetch "$HLOG" && cmp -s "$T/before" "$HH/.claude/.credentials.json" && [[ ! -s "$PLOG" ]] \
  && pass "11b a replicator tick while the lock is held skips (rc 0, nothing fetched, the login untouched)" \
  || { fail "11b replicator tick lock r1=$r1 hub='$(tr '\n' ';' <"$HLOG")'"; echo "$o1"; }
c6; rm -f "$T/bg.pid"
o1="$(repl DRY_RUN=0 FETCH_LABEL="$B" FETCH_GEN=2 FAKE_PROOF_BG="$T/bg.pid")"; r1=$?; ALL+="$o1"
bp="$(cat "$T/bg.pid" 2>/dev/null)"; b1=0; [[ "$bp" =~ ^[0-9]+$ ]] && kill -0 "$bp" 2>/dev/null && b1=1
flock -n "$T/st/tick.lock" true; r3=$?
[[ -n "$bp" ]] && kill "$bp" 2>/dev/null
[[ $r1 == 0 && $b1 == 1 && $r3 == 0 && "$o1" == *"replaced the account $A with $B"* ]] \
  && pass "11c the lock goes with the tick: free after it while its claude -p child still runs" \
  || { fail "11c lock after the tick r1=$r1 child_alive=$b1 flock_n=$r3"; echo "$o1"; }

# 12
c12() { reset; mkclaude "$SH" 1900000000000 u-a; mkclaude "$HH" 1950000000000 u-a; }
c12b() { mkclaude "$SH" 1990000000000 u-b; rm -f "$T/st/replicator.last"
  repl DRY_RUN=0 HUB_RCPT="$(rcpt "$B" 2)" FETCH_LABEL="$B" FETCH_GEN=2; }
c12; printf '%s %s 0 0 unknown\n' "$(sha256sum "$HH/.claude/.credentials.json" | cut -c1-12)" "$A" >"$T/st/login.state"
o1="$(repl DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 1)" FETCH_LABEL="$A" FETCH_GEN=1)"; s1="$(state)"; k1=0; grep -q 1950000000000 "$HH/.claude/.credentials.json" && k1=1
o2="$(c12b)"; ALL+="$o1$o2"
if [[ $k1 == 1 && "$s1" == *" $A 1 "[1-9]*" unknown" && "$o2" == *"replaced the account $A with $B"* && "$(jq -r '.oauthAccount.accountUuid' "$HH/.claude.json")" == u-b ]]; then
  pass "12 upgrade with the hub's account (R7 r2 W1): the replicator's compare records the baseline (generation 1); the next sign-in of another account switches it"
else fail "12 same-account upgrade, replicator k1=$k1 s1='$s1' state='$(state)'"; echo "$o1"; echo "---"; echo "$o2"; fi
c12; o1="$(publ DRY_RUN=0 HUB_RCPT="$(rcpt "$A" 1)")"; s1="$(state)"
o2="$(c12b)"; ALL+="$o1$o2"
if [[ "$s1" == *" $A 1 "[1-9]*" unknown" && "$o2" == *"replaced the account $A with $B"* && "$(jq -r '.oauthAccount.accountUuid' "$HH/.claude.json")" == u-b ]]; then
  pass "12b upgrade with the hub's account: the publisher's hub read records the baseline; the next sign-in of another account switches it"
else fail "12b same-account upgrade, publisher s1='$s1' state='$(state)'"; echo "$o1"; echo "---"; echo "$o2"; fi

[[ "$ALL" != *"$SECRET"* ]] && pass "no output line carries the token" || fail "an output line carries the token"
echo "=== spl-auth-replica-newest: $fails failure(s) ==="
((fails == 0))
