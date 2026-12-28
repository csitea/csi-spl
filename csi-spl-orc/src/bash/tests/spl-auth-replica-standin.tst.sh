#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: who renews the Claude login, and what is left after every way a
# renewal can end (SPL-9719, spec 058 auth-replicator.md 2.9: the case numbers
# are the rows of its table). FAKE logins, a stub hub (the copy, the lease per
# copy) and a fake claude that renews a copy once per renewal token and
# answers "revoked" on a second use. No real login, hub or seat is touched.
#   P* the renewing box "src" (login-check, then the publisher)
#   S* the stand-ins "sat" and "deb" (the replicator's tick)
# Red controls: STANDIN_RED=<name> replays a gap; see the case that names it.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-auth-replicator spl-auth-replica-publish spl-agent-cred-sync spl-agent-login-check spl-owner-digest-post"

ME="$(id -un)"; CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
NOW="$(date +%s)"; HUB="$T/hub.d"; SECRET="fake-oauth-$$"
CNF="$T/all.env.yaml"; CNF_OFF="$T/off.env.yaml"
cp "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" "$CNF_OFF"
yq '.env.box.auth_replicator.standin.order = ["sat", "deb"]' "$CNF_OFF" >"$CNF"
mkdir -p "$T/shm"; export T HUB SECRET

# login <file> <expiresAt ms> <rt|-> <tag>: a Claude login of account u-1; rt "-" = without the token
login() {
  mkdir -p "$(dirname "$1")"
  jq -cn --arg a "$SECRET-$4" --arg r "$3" --argjson e "$2" \
    '{claudeAiOauth: ({accessToken: $a, expiresAt: $e} + (if $r == "-" then {} else {refreshToken: $r} end))}' >"$1"
  chmod 600 "$1"
}

# home <dir>: an agent home with the fake claude. $T/hold: a renewal waits
# for $T/go (it says so in $T/in-claude).
home() {
  mkdir -p "$1/.local/bin" "$1/st"
  printf '{"oauthAccount":{"accountUuid":"u-1"},"hasCompletedOnboarding":true}\n' >"$1/.claude.json"
  cat >"$1/.local/bin/claude" <<'C'
#!/usr/bin/env bash
f="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json"
e="$(jq -r '.claudeAiOauth.expiresAt // 0' "$f")"; r="$(jq -r '.claudeAiOauth.refreshToken // empty' "$f")"
if ((e / 1000 <= $(date +%s))) && [[ -n "$r" ]]; then
  if [[ -e "$T/hold" ]]; then touch "$T/in-claude"; n=300; while ((n-- > 0)) && [[ ! -e "$T/go" ]]; do sleep 0.1; done; fi
  grep -qx "$r" "$T/spent" 2>/dev/null && { echo "revoked $r" >>"$T/revoked"; echo "OAuth token revoked"; exit 1; }
  echo "$r" >>"$T/spent"; n="rt-$(date +%s%N)"
  jq -c --arg n "$n" --argjson e "$((($(date +%s) + 8 * 3600) * 1000))" '.claudeAiOauth.refreshToken = $n | .claudeAiOauth.expiresAt = $e | .claudeAiOauth.accessToken += "-renewed"' "$f" >"$f.t" && mv "$f.t" "$f"
  e="$(jq -r .claudeAiOauth.expiresAt "$f")"
fi
((e / 1000 > $(date +%s))) && { echo ok; exit 0; }
echo "OAuth session expired and could not be refreshed"; exit 1
C
  chmod +x "$1/.local/bin/claude"
}

# The stub hub, HUB_AS the calling box. HUB_DOWN=1 = silent; PUB_DOWN=1 = the
# publish fails, the lease answers; PUB_LOST=1 = stored, but the answer is an error.
cat >"$T/hub" <<'H'
#!/usr/bin/env bash
echo "$HUB_AS $*" >>"$T/hub.log"
[[ "${HUB_DOWN:-0}" == 1 ]] && { echo "spool: hub unreachable" >&2; exit 1; }
verb="$1"; op="$2"; dir="" holder="" ifgen="" exp="" role=""
while (($#)); do case "$1" in --dir) dir="$2" ;; --holder) holder="$2" ;; --if-gen) ifgen="$2" ;; --expires-at) exp="$2" ;; --role) role="$2" ;; esac; shift; done
iso() { date -u -d "@$(($1 / 1000))" +%FT%TZ; }
if [[ "$verb" == lease ]]; then
  exec 9>>"$HUB/lock"; flock 9; f="$HUB/lease.$role"
  read -r h g at 2>/dev/null <"$f" || { h=""; g=0; at=0; }
  won=false
  [[ -z "$holder" || "$holder" =~ ^[A-Z]{2,4}-[0-9]+@[a-z0-9-]+$ ]] || { echo "bad_frame" >&2; exit 1; }
  if [[ -n "$holder" && "$ifgen" == "$g" ]]; then g=$((g + 1)); h="$holder"; at=$(date +%s); won=true; echo "$h $g $at" >"$f"; fi
  age=-1; ((g > 0)) && age=$(($(date +%s) - at))
  jq -cn --arg h "$h" --argjson g "$g" --argjson a "$age" --argjson w "$won" '{fleet:"auth-replica", holder:$h, gen:$g, age_s:$a, won:$w}'
  exit 0
fi
case "$op" in
  enroll) echo '{"state":"unchanged"}' ;;
  recipients) jq -cn --arg e "$(iso "$(cat "$HUB/exp")")" --arg p "$(cat "$HUB/publisher")" \
    '{kind:"claude", recipients:[{box:"x", recipient:"age1x"}], unenrolled:[], sealed_to:["age1x"], expires_at:$e, account_label:"acct-a24a7f55", published_by:$p, signin_gen:1}' ;;
  publish) [[ "${PUB_DOWN:-0}" == 1 ]] && { echo "spool: publish: i/o timeout" >&2; exit 1; }
    [[ "$exp" -gt "$(cat "$HUB/exp")" ]] || { echo "spool: hub refused: not_newer" >&2; exit 1; }
    rm -rf "$HUB/blob"; cp -a "$dir" "$HUB/blob"; echo "$exp" >"$HUB/exp"; echo "$HUB_AS" >"$HUB/publisher"
    [[ "${PUB_LOST:-0}" == 1 ]] && { echo "spool: publish: connection reset" >&2; exit 1; }
    echo '{"kind":"claude","state":"published","sealed_to":["age1x"],"published_at":"2026-12-27T10:00:00Z","signin_gen":1}' ;;
  fetch) [[ "$(cat "$HUB/publisher")" != "$HUB_AS" ]] || { echo "spool: hub refused: own_copy" >&2; exit 1; }
    cp -a "$HUB/blob/." "$dir/"
    jq -cn --arg e "$(iso "$(cat "$HUB/exp")")" '{kind:"claude", account_label:"acct-a24a7f55", expires_at:$e, published_at:"2026-12-27T00:00:00Z", signin_gen:1}' ;;
esac
H
cat >"$T/cred" <<C
#!/usr/bin/env bash
LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=\$CRED_HOME LOGIN_SUDO= exec bash $CRED "\$@"
C
cat >"$T/send" <<'S'
#!/usr/bin/env bash
[[ "${SEND_DOWN:-0}" == 1 ]] && exit 1
echo "$HUB_AS $*" >>"$T/sent"
S
printf '#!/usr/bin/env bash\n[[ "$1" == stat ]] && echo none || exit 1\n' >"$T/peer"
chmod +x "$T/hub" "$T/cred" "$T/send" "$T/peer"

# fresh <minutes left> [publisher]: a new scene. The hub copy X (with rt-0)
# ends then; sat and deb hold it without the token, src with it.
fresh() {
  rm -rf "$HUB" "$T/sat" "$T/deb" "$T/src" "$T/spent" "$T/revoked" "$T/hub.log" "$T/sent" "$T/hold" "$T/go" "$T/in-claude" "$T/shm"/*
  mkdir -p "$HUB/blob"; chmod 700 "$HUB/blob"; X=$((NOW + $1 * 60)); local b
  login "$HUB/blob/.claude/.credentials.json" "${X}000" rt-0 hub
  printf '{"oauthAccount":{"accountUuid":"u-1"},"hasCompletedOnboarding":true}\n' >"$HUB/blob/.claude.json"
  echo "${X}000" >"$HUB/exp"; echo "${2:-src}" >"$HUB/publisher"
  for b in sat deb src; do home "$T/$b"; login "$T/$b/.claude/.credentials.json" "${X}000" "$([[ $b == src ]] && echo rt-0 || echo -)" hub; done
}

# box <tag> <snippet> [VAR=value]...: one tick as that box (it renews on src only)
box() {
  local tag="$1" sn="$2" h="$T/$1" r=0; shift 2
  [[ "$tag" == src ]] && r=1
  mkdir -p "$h/spool"
  printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_TAG=%s\nSPOOL_DESK_BOX=%s\nSPOOL_LOGIN_RENEW=%s\n' "$ME" "$tag" "$tag" "$r" >"$h/spool/box.env"
  SNIPPET="$sn" in_orc SPOOL_ROOT="$h/spool" SPOOL_BOX_ENV="$h/spool/box.env" HUB_AS="$tag" DRY_RUN=0 \
    AUTH_REPLICA_HUB_CMD="$T/hub" AUTH_REPLICA_STATE_DIR="$h/st" AUTH_REPLICA_TMP="$T/shm" AUTH_REPLICA_CNF="$CNF" AUTH_REPLICA_SEND="$T/send" \
    AUTH_REPLICA_CHECKER_CMD="echo RESUME-DONE 0 #" AUTH_REPLICA_RESUME_CMD=true AUTH_REPLICA_RETRY_S=0 \
    AUTH_REPLICA_CRED_CMD="$T/cred" CRED_HOME="$h" CRED_AGENT_HOME="$h" CRED_SUDO= CRED_SYNC_CNF="$CNF" \
    LOGIN_AGENT_HOME="$h" LOGIN_SUDO= LOGIN_FROM=c-001 LOGIN_ALERT_TO=c-001 "$@" 2>&1
}
pub() { local b="$1"; shift; box "$b" do_spl_auth_replica_publish "$@"; }
lc() {
  box src do_spl_agent_login_check LOGIN_STATE_DIR="$T/src/lc" LOGIN_AGENTS_CMD=true LOGIN_PEERS="p=peer" LOGIN_PEER_CMD="$T/peer" \
    LOGIN_CRED_CMD="$T/cred" LOGIN_SEND=true LOGIN_PROBE_EVERY=0 LOGIN_EXPIRY_WARN_MIN=0 "$@"
}
row() { cut -d' ' -f1 "$HUB/lease.claude-login-$X" 2>/dev/null || echo none; }
lease() { echo "$1 3 $(($(date +%s) - $2))" >"$HUB/lease.claude-login-$X"; }
age() { local h g; read -r h g _ <"$HUB/lease.claude-login-$X"; echo "$h $g $(($(date +%s) - $1))" >"$HUB/lease.claude-login-$X"; }
n() { if [[ -s "$T/$1" ]]; then wc -l <"$T/$1"; else echo 0; fi; }
# hubis old|renewed: the hub's copy; both carry a renewal token
hubis() {
  jq -e --arg w "$1" '.claudeAiOauth | (.refreshToken | strings | length > 0) and ((.accessToken | endswith("-renewed")) == ($w == "renewed"))' "$HUB/blob/.claude/.credentials.json" >/dev/null
}
# ck <name> <want> <got>
ck() { if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 | want: $2 | got: $3 | $(tr '\n' ' ' <<<"${out:-}" | cut -c1-600)"; fi; }
# st8: the state every case compares: "<lease> <hub copy> spent=<n> revoked=<n> sent=<n>"
st8() { echo "$(row) $(hubis renewed && echo renewed || { hubis old && echo old || echo NO-TOKEN; }) spent=$(n spent) revoked=$(n revoked) sent=$(n sent)"; }

# ---- the renewing box -------------------------------------------------------
fresh 18; out="$(lc)"
ck "P1 login-check renews holding BOX-2 and does not give it back: the hub has the old copy" "BOX-2@src old spent=1 revoked=0 sent=0" "$(st8)"
out="$(pub src)"
ck "P1b the publisher publishes, reads the hub back and gives the lease back" "BOX-1@src renewed spent=1 revoked=0 sent=0 " "$(st8) $(cat "$T/src/st/lease.copy" 2>/dev/null)"

fresh 18; out="$(lc; pub src PUB_DOWN=1)"
ck "P2 the publish fails, the lease answers: BOX-2 stays, no blocker while it is young" "BOX-2@src old spent=1 revoked=0 sent=0" "$(st8)"
age 700; out="$(pub src PUB_DOWN=1; pub src PUB_DOWN=1; lc)"
ck "P2b still not on the hub after 700 s: one blocker, BOX-3, no second use" "BOX-3@src old spent=1 revoked=0 sent=1" "$(st8)"
out="$(pub src)"
ck "P2c the publish works again: given back from BOX-3 too" "BOX-1@src renewed spent=1 revoked=0 sent=1" "$(st8)"

fresh 18; out="$(lc; pub src PUB_LOST=1)"
ck "P3 the publish answers an error but the hub took it: read back, given back" "BOX-1@src renewed spent=1 revoked=0 sent=0" "$(st8)"

fresh 18; out="$(lc HUB_DOWN=1)"
ck "P4 the hub is silent: no lease, so the token is not used" "none old spent=0 revoked=0 sent=0" "$(st8)"
fresh 18; out="$(lc; pub src HUB_DOWN=1; age 700; pub src HUB_DOWN=1)"
ck "P4b silent after the renewal: BOX-2 stays" "BOX-2@src old spent=1 revoked=0 sent=0" "$(st8)"
out="$(pub src)"
ck "P4c it answers again: published and given back, no blocker" "BOX-1@src renewed spent=1 revoked=0 sent=0" "$(st8)"

fresh 18; rm "$T/src/.local/bin/claude"; out="$(lc)"
ck "P5 the renewal did not start (rc 3): the token is not used, given back" "BOX-1@src old spent=0 revoked=0 sent=0" "$(st8)"
fresh 18; lease BOX-2@sat 9999; out="$(lc)"
ck "P6 a stand-in's BOX-2, however old: not renewed here" "BOX-2@sat old spent=0 revoked=0 sent=0" "$(st8)"
fresh 18; echo "$((NOW + 28800))000" >"$HUB/exp"; echo sat >"$HUB/publisher"; out="$(lc)"
ck "P7 the hub holds a later copy (it slept): the old token is not used" "BOX-1@src spent=0" "$(row) spent=$(n spent)"

fresh 10; login "$T/sat/.claude/.credentials.json" "$((NOW + 28800))000" - pushed; out="$(pub sat)"
ck "P8 a login without its renewal token is never published" "none old src" "$(row) $(hubis old && echo old) $(cat "$HUB/publisher")"
fresh 18; out="$(lc AUTH_REPLICA_CNF="$CNF_OFF"; pub src AUTH_REPLICA_CNF="$CNF_OFF")"
ck "P9 no stand-in order: renewed and published as before, no lease call" "none renewed spent=1 calls=0" "$(row) $(hubis renewed && echo renewed) spent=$(n spent) calls=$(grep -c ' lease ' "$T/hub.log")"
fresh 18; lease BOX-2@src 700; echo "$X" >"$T/src/st/lease.copy"; out="$(pub src SEND_DOWN=1)"; r="$(row)"; age 700; out="$(pub src)"
ck "P10 a blocker that cannot be sent is sent at the next tick" "BOX-2@src BOX-3@src 1" "$r $(row) $(n sent)"

echo "=== spl-auth-replica-standin: $fails failure(s) ==="
exit $((fails > 0))
