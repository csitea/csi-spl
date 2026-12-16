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
#   6. replicator: the hub's newer sign-in of another account replaces a
#      known older login here through the real sync: the account switched,
#      the old file kept as .bak-cred-*, the claude -p proof ran;
#      login.state records the fetched generation
#   7. replicator: a login here that is a sign-in the hub has not stored
#      yet, or one not classified yet, is never switched (REFUSED, untouched)
#   8. replicator: a switch whose proof fails is rolled back
#   9. replicator: inside every_min a tick still fetches when the hub holds a
#      newer sign-in of another account; with the same account it skips
#   CONTROL (red): with CRED_ACCOUNT_SWITCH ignored by the sync, case 6
#   fails (NEWEST_RED=noswitch replays it)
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
mkclaude() { mkdir -p "$1/.claude"; printf '{"claudeAiOauth":{"accessToken":"%s-%s","expiresAt":%s}}\n' "$SECRET" "$2" "$2" >"$1/.claude/.credentials.json"
  printf '{"oauthAccount":{"accountUuid":"%s"},"hasCompletedOnboarding":true,"projects":{"p":1}}\n' "$3" >"$1/.claude.json"; chmod 600 "$1/.claude/.credentials.json" "$1/.claude.json"; }
lab() { printf 'acct-%s' "$(printf '%s' "$1" | sha256sum | cut -c1-8)"; }
reset() { rm -rf "$HH" "$SH" "$T/st" "$T/shm" "$T/pub"; mkdir -p "$HH/.local/bin" "$T/st" "$T/shm"; : >"$PLOG"; : >"$HLOG"
  printf '#!/bin/bash\necho "$*" >>%q\necho "${FAKE_PROOF_OUT:-ok}"\n' "$PLOG" >"$HH/.local/bin/claude"; chmod +x "$HH/.local/bin/claude"; }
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
common=(SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box-a SPOOL_AGENT_USER="$ME" AUTH_REPLICA_CRED_CMD="$T/cred"
  AUTH_REPLICA_HUB_CMD="$T/hub" AUTH_REPLICA_STATE_DIR="$T/st" AUTH_REPLICA_TMP="$T/shm" AUTH_REPLICA_CNF="$CNF")
publ() { SNIPPET=do_spl_auth_replica_publish in_orc "${common[@]}" CRED_HOME="$HH" "$@" 2>&1; }
RED=""
# the red control: the sync loses CRED_ACCOUNT_SWITCH (the real one renamed, a wrapper sets 0)
[[ "${NEWEST_RED:-}" == noswitch ]] && RED='eval "_red_sync() $(declare -f do_spl_agent_cred_sync | tail -n +2)"; do_spl_agent_cred_sync() { CRED_ACCOUNT_SWITCH=0 _red_sync; }; '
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
[[ $rc == 0 && ! -f "$T/pub.args" && "$(state)" == *" $B 0 0 renewal" ]] \
  && pass "4 no login.state yet (an upgraded box): a renewal of unknown generation, never a claim" || { fail "4 upgrade rc=$rc state='$(state)'"; echo "$o"; }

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
c6() { reset; mkclaude "$SH" 1900000000000 u-b; mkclaude "$HH" 1950000000000 u-a
  printf '%s %s 1 0 %s\n' "$(sha256sum "$HH/.claude/.credentials.json" | cut -c1-12)" "$A" "${1:-renewal}" >"$T/st/login.state"; }
c6; o="$(repl DRY_RUN=0 FETCH_LABEL="$B" FETCH_GEN=2)"; rc=$?; ALL+="$o"
if [[ $rc == 0 && "$o" == *"replaced the account $A with $B: the hub's newer sign-in"* && "$o" == *"the claude -p proof is ok"* ]] \
  && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" && grep -q 1950000000000 "$HH/.claude/.credentials.json".bak-cred-* \
  && [[ "$(jq -r '.oauthAccount.accountUuid' "$HH/.claude.json")" == u-b && "$(state)" == *" $B 2 "*" fetched" && -s "$PLOG" ]]; then
  pass "6 the hub's newer sign-in of another account replaces an older login here (an older expiry too), .bak kept, proof ok"
else fail "6 switch rc=$rc state='$(state)'"; echo "$o"; fi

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

[[ "$ALL" != *"$SECRET"* ]] && pass "no output line carries the token" || fail "an output line carries the token"
echo "=== spl-auth-replica-newest: $fails failure(s) ==="
((fails == 0))
