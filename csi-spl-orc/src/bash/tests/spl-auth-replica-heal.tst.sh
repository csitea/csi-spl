#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the owner's test of the Auth Replicator (SPL-8077; HUM-10 t1
# 65548771 msg 717cace5: "it was its responsibility to ensure that no such
# freezes happen"): a replica box whose Claude login expired gets a good one
# from the source with no human step: expired -> fetched -> login-check ok.
# Two boxes on one temp root, each with its own agent home, state dir and
# fake `claude` (it answers ok only while its own login has not expired);
# one stub hub with state, playing the hub's rules: a box is sealed to only
# once its desk key is enrolled, a fetch of a copy not sealed to the box is
# stale_key, its publisher's own fetch is own_copy. Only cron ticks run, in
# the order the box crons would run them, no AUTH_REPLICA_FORCE:
#   1. replica: login-check probes expired
#   2. replica: replicator tick (enrolls its desk key; nothing sealed to it)
#   3. source: publish tick (seals to the enrolled replica)
#   4. replica: the next replicator tick, 5 min later: inside every_min, but
#      the login here has expired, so it fetches; the real cred sync copies
#      it (newer only, temp + mv, mode 600, the claude -p proof)
#   5. replica: login-check probes ok
#   RED control: the same ticks with a replicator that never enrolls (as on
#   master before 048e6ec318) or that waits every_min on a dead login (as on
#   master before this lane) leave the replica expired. Run it with
#   HEAL_RED=noenroll|nowait to see the red verdict on today's code.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-auth-replicator spl-auth-replica-publish spl-agent-cred-sync spl-agent-login-check"

SECRET="fake-oauth-token-$$"
ME="$(id -un)"; CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
NOW="$(date +%s)"; SRC="$T/src"; REP="$T/rep"; HUB="$T/hub.d"
mkdir -p "$HUB/blob" "$T/shm"

# home <dir> <expiresAt ms>: an agent home with a Claude login of account
# u-1 and a fake claude that answers ok only while that login is live.
home() {
  mkdir -p "$1/.claude" "$1/.local/bin" "$1/st" "$1/lc"
  printf '{"claudeAiOauth":{"accessToken":"%s-%s","refreshToken":"rt-%s","expiresAt":%s}}\n' "$SECRET" "$2" "$SECRET" "$2" >"$1/.claude/.credentials.json"
  printf '{"oauthAccount":{"accountUuid":"u-1"},"hasCompletedOnboarding":true}\n' >"$1/.claude.json"
  chmod 600 "$1/.claude/.credentials.json" "$1/.claude.json"
  cat >"$1/.local/bin/claude" <<'C'
#!/usr/bin/env bash
e="$(jq -r '.claudeAiOauth.expiresAt // 0' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json" 2>/dev/null)"
[[ "$e" =~ ^[0-9]+$ ]] && ((e / 1000 > $(date +%s))) && { echo ok; exit 0; }
echo "Failed to authenticate: OAuth session expired and could not be refreshed"; exit 1
C
  chmod +x "$1/.local/bin/claude"
}

# The stub hub: HUB_AS is the box that calls. enroll records it; recipients
# are the enrolled boxes but the caller; publish keeps the files and seals
# to those; fetch opens the copy only for a box it is sealed to.
cat >"$T/hub" <<'H'
#!/usr/bin/env bash
echo "$HUB_AS $*" >>"$T/hub.log"
op="$2"; dir=""; while (($#)); do [[ "$1" == --dir ]] && dir="$2"; shift; done
rcpt() { grep -vx "$HUB_AS" "$HUB/enrolled" 2>/dev/null | sort -u; }
case "$op" in
  enroll) grep -qx "$HUB_AS" "$HUB/enrolled" 2>/dev/null && { echo '{"state":"unchanged"}'; exit 0; }
    echo "$HUB_AS" >>"$HUB/enrolled"; echo '{"state":"enrolled"}' ;;
  recipients) jq -cn --arg r "$(rcpt)" --arg s "$(cat "$HUB/sealed" 2>/dev/null)" \
    '{kind:"claude", recipients:[$r|split("\n")[]|select(.!="")|{box:., recipient:("age1"+.)}], unenrolled:[],
      sealed_to:[$s|split("\n")[]|select(.!="")|("age1"+.)]}' ;;
  publish) [[ -n "$(rcpt)" ]] || { echo "spool: hub refused: recipients_changed" >&2; exit 1; }
    rm -rf "$HUB/blob"; cp -a "$dir" "$HUB/blob"; rcpt >"$HUB/sealed"; echo "$HUB_AS" >"$HUB/publisher"
    jq -cn --arg s "$(cat "$HUB/sealed")" '{kind:"claude", state:"published", sealed_to:($s|split("\n")), published_at:"2026-12-16T00:00:00Z"}' ;;
  fetch) [[ -s "$HUB/publisher" ]] || { echo "spool: hub refused: no_blob" >&2; exit 1; }
    [[ "$(cat "$HUB/publisher")" != "$HUB_AS" ]] || { echo "spool: hub refused: own_copy" >&2; exit 1; }
    grep -qx "$HUB_AS" "$HUB/sealed" || { echo "spool: hub refused: stale_key (not sealed to this box's key)" >&2; exit 1; }
    cp -a "$HUB/blob/." "$dir/"
    echo '{"kind":"claude","account_label":"acct-x","expires_at":"2030-01-01T00:00:00Z","published_at":"2026-12-16T00:00:00Z"}' ;;
esac
H
chmod +x "$T/hub"
export T HUB

# box <home> <tag> <snippet> [VAR=value]...: one cron tick of an action as
# that box (its box.env names the agent user and the box tag only).
box() {
  local h="$1" tag="$2" sn="$3"; shift 3
  mkdir -p "$h/spool"; printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_TAG=%s\n' "$ME" "$tag" >"$h/spool/box.env"
  SNIPPET="$sn" in_orc SPOOL_ROOT="$h/spool" SPOOL_BOX_ENV="$h/spool/box.env" HUB_AS="$tag" \
    AUTH_REPLICA_HUB_CMD="$T/hub" AUTH_REPLICA_STATE_DIR="$h/st" AUTH_REPLICA_TMP="$T/shm" AUTH_REPLICA_CNF="$CNF" \
    AUTH_REPLICA_CHECKER_CMD="echo RESUME-DONE 0 #" AUTH_REPLICA_RESUME_CMD=true \
    AUTH_REPLICA_CRED_CMD="$T/cred" CRED_HOME="$h" CRED_AGENT_HOME="$h" CRED_SUDO= CRED_SYNC_CNF="$CNF" \
    LOGIN_AGENT_HOME="$h" LOGIN_SUDO= LOGIN_STATE_DIR="$h/lc" LOGIN_SEND=true "$@" 2>&1
}
# the login helper as the agent user of the box whose home CRED_HOME names
cat >"$T/cred" <<C
#!/usr/bin/env bash
LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=\$CRED_HOME LOGIN_SUDO= exec bash $CRED "\$@"
C
chmod +x "$T/cred"
# login-check as the replica: no seats, the probe is the real one (its claude)
check() {
  box "$REP" rep 'do_spl_agent_login_check' LOGIN_STATE_DIR="$REP/lc" LOGIN_AGENTS_CMD=true LOGIN_PEERS= \
    LOGIN_CRED_CMD="env LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=$REP LOGIN_SUDO= bash $CRED" LOGIN_SEND=true \
    LOGIN_PROBE_EVERY=0 LOGIN_EXPIRY_WARN_MIN=0 LOGIN_RENEW_LEAD_MIN=0 DRY_RUN=0 | grep -o 'probe=[a-z]*' | tail -n 1
}
repl() {
  case "${HEAL_RED:-}" in
    noenroll) box "$REP" rep '_ar_enroll() { :; }; do_spl_auth_replicator' DRY_RUN=0 ;;
    nowait) box "$REP" rep '_ar_expiring() { return 1; }; do_spl_auth_replicator' DRY_RUN=0 ;;
    *) box "$REP" rep 'do_spl_auth_replicator' DRY_RUN=0 ;;
  esac
}

home "$SRC" $(((NOW + 8 * 3600) * 1000)); home "$REP" $(((NOW - 3600) * 1000))
p1="$(check)"
o2="$(repl)"
o3="$(box "$SRC" src 'do_spl_auth_replica_publish' DRY_RUN=0)"
# five minutes on: the replicator's last tick moves back 5 min (the cron's
# next tick); every_min (30) has not passed
[[ -s "$REP/st/replicator.last" ]] && echo $(($(cat "$REP/st/replicator.last") - 300)) >"$REP/st/replicator.last"
o4="$(repl)"
p5="$(check)"
echo "  ticks: login-check=$p1 | $(tr '\n' ' ' <<<"$o2") | $(tr '\n' ' ' <<<"$o3") | $(tr '\n' ' ' <<<"$o4") | login-check=$p5"

[[ "$p1" == probe=expired ]] && pass "1 the replica's login has expired: login-check probes expired" || fail "1 before: $p1"
[[ "$o2" == *"registered this box's desk key"* && "$o3" == *"published "*" to rep at"* ]] \
  && pass "2-3 the replica enrolls its desk key, the source seals the next publish to it" || fail "2-3 enroll + publish"
[[ "$o4" == *"has expired: fetching at every tick"* && "$o4" == *"the claude -p proof is ok"* ]] \
  && cmp -s "$SRC/.claude/.credentials.json" "$REP/.claude/.credentials.json" && [[ "$(stat -c %a "$REP/.claude/.credentials.json")" == 600 ]] \
  && pass "4 inside every_min the dead login is fetched at once, copied by the real sync, 600, proof ok" || fail "4 fetch"
[[ "$p5" == probe=ok ]] && pass "5 the replica's login-check probes ok, no human step" || fail "5 after: $p5"
[[ -z "$(ls -A "$T/shm")" ]] && ! grep -qs -- "$SECRET" "$T/hub.log" && [[ "$o2$o3$o4" != *"$SECRET"* ]] \
  && pass "no sign-in byte in any output or hub call; the private dirs removed" || fail "leak or dir left"

echo "=== spl-auth-replica-heal${HEAL_RED:+ (RED control $HEAL_RED)}: $fails failure(s) ==="
exit $((fails > 0))
