#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: who renews the Claude login, and what is left after every way a
# renewal can end (SPL-9719, spec 058 auth-replicator.md 2.9: the case numbers
# are the rows of its table). FAKE logins, a stub hub (the copy, the lease per
# copy) and a fake claude that renews a copy once per renewal token and
# answers "revoked" on a second use. No real login, hub or seat is touched.
#   P* the renewing box "src" (login-check, then the publisher)
#   S* the stand-ins "sat" and "deb" (the replicator's tick)
#   R* every read of a file, the cnf or the hub fails once
# Red controls: STANDIN_RED=off (no stand-in step, as before SPL-9719: S1 fails),
# STANDIN_RED=nolease (the token used without the lease: S12 fails)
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
# publish fails, the lease answers; PUB_LOST=1 = stored, but the answer is an
# error; PUB_HANG=1 = the publish hangs (it says so in $T/in-pub).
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
  publish) [[ "${PUB_HANG:-0}" == 1 ]] && { touch "$T/in-pub"; exec sleep 60; }
    [[ "${PUB_DOWN:-0}" == 1 ]] && { echo "spool: publish: i/o timeout" >&2; exit 1; }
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
  # the scene's own start, not the file's: on a slow box a window opened early (S7b)
  mkdir -p "$HUB/blob"; chmod 700 "$HUB/blob"; NOW="$(date +%s)"; X=$((NOW + $1 * 60)); local b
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

# W1 of the round 3 review: one read of the token fails, then works. The next
# tick publishes, with an order and without; a failed read is not "no token".
cat >"$T/cred1" <<C
#!/usr/bin/env bash
if [[ "\$1" == get && -e "$T/failget" ]]; then r="\$(cat "$T/failget")"; rm "$T/failget"; [[ "\$r" == junk ]] && { echo '{"claudeAi'; exit 0; }; exit 1; fi
exec "$T/cred" "\$@"
C
chmod +x "$T/cred1"
for c in "$CNF fail BOX-1@src" "$CNF_OFF fail none" "$CNF_OFF junk none"; do
  read -r cnf how want <<<"$c"
  fresh 18; out="$(lc AUTH_REPLICA_CNF="$cnf")"; echo "$how" >"$T/failget"; out+="$(pub src AUTH_REPLICA_CNF="$cnf" AUTH_REPLICA_CRED_CMD="$T/cred1")"
  r="$([[ -e "$T/failget" ]] && echo not-read) $(cat "$T/src/st/publish.last" 2>/dev/null)"; out+="$(pub src AUTH_REPLICA_CNF="$cnf")"
  ck "P11 the token's read answers '$how' once ($(basename "$cnf")): nothing kept as published, the next tick publishes" "[ ] $want renewed spent=1 revoked=0 sent=0" "[$r] $(st8)"
done

# W2: the cnf cannot be read, is cut short, or names no order: that is not "off"
printf 'env: {box: {auth_replicator: {every_min: 30}}}\n' >"$T/cut.yaml"
: >"$T/zero.yaml"; printf 'a: [\n' >"$T/broken.yaml"
for c in string:'"sat"' map:'{"sat": 1}' null-entry:'[null]'; do yq ".env.box.auth_replicator.standin.order = ${c#*:}" "$CNF_OFF" >"$T/${c%%:*}.yaml"; done
for c in "$T"/{missing,cut,zero,broken,string,map,null-entry}.yaml; do
  fresh 18; out="$(lc AUTH_REPLICA_CNF="$c")"
  ck "P12 the order cannot be read ($(basename "$c")): the token is not used, one line" "none old spent=0 revoked=0 sent=0 1" "$(st8) $(grep -c 'NOT tried .* cannot be read' <<<"$out")"
  out="$(lc)"; ck "P12b the next tick reads it: renewed" "BOX-2@src old spent=1 revoked=0 sent=0" "$(st8)"
done
fresh 18; out="$(lc AUTH_REPLICA_CNF="$CNF_OFF")"
ck "P12c the order was read and is empty: renewed, no lease" "none old spent=1 revoked=0 sent=0" "$(st8)"

# W4: the renewing box's own renewal fails
fresh 18; echo rt-0 >"$T/spent"; out="$(lc)"
ck "P13 its own renewal fails: BOX-2 stays, one blocker at once from login-check" "BOX-3@src old spent=1 revoked=1 sent=1 1" "$(st8) $(grep -c 'renew login-check.*BLOCKER sent' <<<"$out")"
out="$(pub src; age 700; pub src; lc)"
ck "P13b no second try, no second blocker" "BOX-3@src old spent=1 revoked=1 sent=1" "$(st8)"
fresh 18; echo rt-0 >"$T/spent"; out="$(lc SEND_DOWN=1)"; r="$(row) $(n sent)"; age 700; out+="$(pub src)"
ck "P13c that blocker cannot be sent: the publisher sends it at 600 s" "BOX-2@src 0 BOX-3@src 1" "$r $(row) $(n sent)"
fresh 18; echo rt-0 >"$T/spent"; out="$(lc AUTH_REPLICA_CNF="$CNF_OFF")"
ck "P13d with no order: as before, no lease, no blocker" "none old spent=1 revoked=1 sent=0" "$(st8)"

# ---- the stand-ins ----------------------------------------------------------
tick() { local b="$1"; shift; box "$b" do_spl_auth_replicator "$@"; }
K=.cred-standin
# clean <box>: nothing of a renewal is left there, and its live login has no token
clean() {
  [[ ! -e "$T/$1/$K" && -z "$(ls -A "$T/shm")" ]] && ! jq -e '.claudeAiOauth.refreshToken' "$T/$1/.claude/.credentials.json" >/dev/null && echo clean || echo LEFT
}
kept() { jq -e '.claudeAiOauth | (.refreshToken | length > 0) and (.accessToken | endswith("-renewed"))' "$T/$1/$K/.credentials.json" >/dev/null 2>&1 && echo kept || echo LOST; }
here() { [[ "$(jq -r .claudeAiOauth.expiresAt "$T/$1/.claude/.credentials.json")" == "$(cat "$HUB/exp")" ]] && echo installed || echo not-installed; }
OK1="BOX-1@sat renewed spent=1 revoked=0 sent=0"

fresh 10; sn=do_spl_auth_replicator; [[ "${STANDIN_RED:-}" == off ]] && sn='spl_ars_tick() { return 0; }; do_spl_auth_replicator'
out="$(box sat "$sn")"
ck "S1 the renewing box is silent: the stand-in renews once, publishes, installs, keeps no token" "$OK1 sat installed clean" "$(st8) $(cat "$HUB/publisher") $(here sat) $(clean sat)"
[[ "$out$(cat "$T/hub.log")$(cat "$T/sent" 2>/dev/null)" != *rt-* && "$out" != *"$SECRET"* ]] && pass "S1b no token in any output or hub call" || fail "S1b a token leaked"
out="$(tick deb; tick sat; lc)"
ck "S1c every later tick of every box, the renewing one awake again: no second use" "spent=1 revoked=0 sent=0" "spent=$(n spent) revoked=$(n revoked) sent=$(n sent)"
fresh 10; out="$(tick sat AUTH_REPLICA_CNF="$CNF_OFF")"
ck "S1d no order: nothing renewed, no lease call" "none old spent=0 0" "$(row) $(hubis old && echo old) spent=$(n spent) $(grep -c ' lease ' "$T/hub.log")"
fresh 14; out="$(tick sat)"; fresh 10; out+="$(tick deb; tick src)"
ck "S1e outside its window, or not in the order: nothing" "none old spent=0 revoked=0 sent=0" "$(st8)"
fresh 10; out="$(tick sat DRY_RUN=1)"
ck "S1f a dry run: a plan, no lease, no token use" "none old spent=0 revoked=0 sent=0 1" "$(st8) $(grep -c 'PLAN take the lease' <<<"$out")"

fresh 10; lease BOX-2@src 60; out="$(tick sat)"
ck "S2 the renewing box renews right now: not renewed, no blocker" "BOX-2@src old spent=0 revoked=0 sent=0" "$(st8)"
age 99999; out="$(tick sat; tick sat; tick deb)"
ck "S2b its BOX-2 is old: still nobody takes it, one blocker from all of them" "BOX-3@src old spent=0 revoked=0 sent=1" "$(st8)"
fresh 10; lease BOX-2@src 60; age 700; out="$(tick sat)"
ck "S2c a lone stand-in sends it" "BOX-3@src old spent=0 revoked=0 sent=1" "$(st8)"
fresh 10; lease BOX-2@src 700; echo "$((NOW + 28800))000" >"$HUB/exp"; out="$(box sat "spl_arl_tell $X")"
ck "S2d none when the hub holds a later copy" "BOX-2@src sent=0" "$(row) sent=$(n sent)"

# B of the round 2 review: login-check renews, the box goes off before its publisher
# (a window of 25 min stands for the 700 s that pass)
yq '.env.box.auth_replicator.standin.lead_min = 25' "$CNF" >"$T/early.yaml"
fresh 19; out="$(lc)"; age 700; out+="$(tick sat AUTH_REPLICA_CNF="$T/early.yaml")"
ck "S3 the renewing box renewed and went off before the publish: the stand-in does not use the token again" "BOX-3@src old spent=1 revoked=0 sent=1" "$(st8)"

fresh 11; out="$(tick sat PUB_DOWN=1)"
ck "S4 the publish fails, the lease answers: BOX-2 stays, one blocker, the login is kept with its token" "BOX-3@sat old spent=1 revoked=0 sent=1 kept" "$(st8) $(kept sat)"
age 700; out="$(tick deb PUB_DOWN=1; tick sat PUB_DOWN=1; pub sat PUB_DOWN=1)"
ck "S4b 700 s later every box ticks: rt-0 used once, no second blocker" "BOX-3@sat old spent=1 revoked=0 sent=1 kept" "$(st8) $(kept sat)"
cp -a "$HUB" "$T/hub.s4"; cp -a "$T/sat" "$T/sat.s4"
out="$(pub sat)"
ck "S4c the hub answers again, the publisher's tick: renewed, with its token, given back, nothing left" "BOX-1@sat renewed spent=1 revoked=0 sent=1 installed clean" "$(st8) $(here sat) $(clean sat)"
rm -rf "$HUB" "$T/sat"; mv "$T/hub.s4" "$HUB"; mv "$T/sat.s4" "$T/sat"; out="$(rm "$T/sat/st/lease.copy"; tick sat)"
ck "S4d the same by the replicator's tick, its lease.copy lost: not dropped" "renewed installed clean" "$(hubis renewed && echo renewed) $(here sat) $(clean sat)"
fresh 11; out="$(tick sat PUB_LOST=1)"
ck "S5 the publish answers an error, the hub took it: read back" "$OK1 installed clean" "$(st8) $(here sat) $(clean sat)"

fresh 11; out="$(tick sat HUB_DOWN=1)"
ck "S6 the hub is silent: nothing used" "none old spent=0 revoked=0 sent=0" "$(st8)"
# goes silent, or the box goes off, between the renewal and the publish
fresh 11; out="$(box sat 'spl_auth_replica_hub() { [[ -s "$T/spent" ]] && return 1; "$T/hub" "$@"; }; do_spl_auth_replicator')"
ck "S6b silent for both after the renewal: BOX-2 stays, the login is kept" "BOX-2@sat old spent=1 revoked=0 sent=0 kept" "$(st8) $(kept sat)"
out="$(tick deb)"; ck "S6c another stand-in in that time: not used" "BOX-2@sat old spent=1 revoked=0 sent=0" "$(st8)"
out="$(tick sat)"; ck "S6d it answers again: published, given back, no blocker" "$OK1 installed clean" "$(st8) $(here sat) $(clean sat)"

fresh 11; rm "$T/sat/.local/bin/claude"; out="$(tick sat)"
ck "S7 not started: given back, the folder gone" "BOX-1@sat old spent=0 revoked=0 sent=0 clean" "$(st8) $(clean sat)"
out="$(tick deb)"; ck "S7b the next stand-in's window is not open yet" "BOX-1@sat old spent=0 revoked=0 sent=0" "$(st8)"
fresh 11; echo rt-0 >"$T/spent"; out="$(tick sat; tick sat)"
ck "S8 the renewal fails: BOX-2 stays, one blocker, no second try" "BOX-3@sat old spent=1 revoked=1 sent=1 clean" "$(st8) $(clean sat)"

# end_tick <signal> <snippet> <event file> [VAR=value]...: a tick of sat in its own
# process group, ended by that signal (the cron's time limit: TERM) at the event
end_tick() {
  local sig="$1" sn="$2" ev="$3" p; shift 3
  setsid bash -c 'exec "$@"' _ env T="$T" bash -c "$(declare -f box in_orc); ME=$ME CNF=$CNF PROJ_ROOT=$PROJ_ROOT APP_ROOT=$APP_ROOT; export IN_ORC_RUN='$IN_ORC_RUN'; box sat \"\$@\"" _ "$sn" "$@" >"$T/o9" 2>&1 & p=$!
  wait_event 30 test -e "$ev"; kill "-$sig" -- "-$p"; wait "$p" 2>/dev/null
}
# S9 the cron's time limit (TERM to the whole group) ends the tick while the
# renewal runs; the next ticks see it run, then publish what it left
fresh 6; touch "$T/hold"
end_tick TERM do_spl_auth_replicator "$T/in-claude"
out="$(tick sat; tick deb)"
ck "S9 the tick is killed while the renewal runs: it runs on, the next ticks leave it alone" "BOX-2@sat old spent=0 revoked=0 sent=0 1" "$(st8) $(grep -c 'a renewal still runs here' <<<"$out")"
touch "$T/go"; wait_event 30 test -s "$T/spent"; wait_event 10 eval '[[ "$(kept sat)" == kept ]]'; out="$(tick sat)"
ck "S9b the tick after it ended publishes it" "$OK1 installed clean" "$(st8) $(here sat) $(clean sat)"

# S10 a KILL: no trap ran, the folder with the unrenewed copy is left
left() { mkdir -m 700 "$T/sat/$K"; cp "$HUB/blob/.claude/.credentials.json" "$HUB/blob/.claude.json" "$T/sat/$K/"; echo "${X}000" >"$T/sat/$K/old"; echo 999999999 >"$T/sat/$K/pid"; echo "$X" >"$T/sat/st/lease.copy"; }
fresh 11; lease BOX-2@sat 700; left; mkdir "$T/sat/.cred-renew.keep01"; touch -d '10 minutes ago' "$T/sat/$K"; out="$(tick sat)"
ck "S10 a killed renewal's folder is swept, .cred-renew.* is not, the token is not used again" "BOX-3@sat old spent=0 revoked=0 sent=1 clean there" "$(st8) $(clean sat) $([[ -d "$T/sat/.cred-renew.keep01" ]] && echo there)"
fresh 11; mkdir "$T/elsewhere"; echo x >"$T/elsewhere/old"; ln -s "$T/elsewhere" "$T/sat/$K"; touch -h -d '10 minutes ago' "$T/sat/$K" "$T/elsewhere"; out="$(tick sat)"
ck "S10b a symlink of that name is not followed: nothing removed, nothing renewed" "none old spent=0 revoked=0 sent=0 x" "$(st8) $(cat "$T/elsewhere/old")"

# S10c the files of a folder: never written = swept, damaged = it stays, one line
for c in 'rm old' 'rm .credentials.json' ': >.credentials.json' 'rm .credentials.json; : >old' 'echo {\"claudeAi >.credentials.json' ': >old'; do
  fresh 11; lease BOX-2@sat 60; left; (cd "$T/sat/$K" && eval "$c"); touch -d '10 minutes ago' "$T/sat/$K"; out="$(tick sat)"
  [[ "$c" == echo* || "$c" == ': >old' ]] && want="there 1" || want="gone 0"
  ck "S10c killed, then '$c'" "BOX-2@sat old spent=0 revoked=0 sent=0 $want" "$(st8) $([[ -e "$T/sat/$K" ]] && echo there || echo gone) $(grep -c 'kept folder cannot be read' <<<"$out")"
done
# S17 box.env does not give this box's name in one tick: its own copy on the hub is not another box's
fresh 11; out="$(tick sat PUB_DOWN=1; box sat 'spl_desk_box_default() { printf box-desk; }; do_spl_auth_replicator')"; r="$(kept sat)"; out+="$(tick sat)"
ck "S17 the box's name cannot be read once: the login stays, the next tick publishes and installs it" "kept BOX-1@sat renewed spent=1 revoked=0 sent=1 installed clean" "$r $(st8) $(here sat) $(clean sat)"

# W3 of the round 3 review: S16 the tick is ended inside the publish. It holds a
# copy with the renewed token in the temp folder: none may outlive its tick.
withtoken() { grep -ls refreshToken "$T/shm"/*/.claude/.credentials.json | wc -l; }
for c in "TERM do_spl_auth_replica_publish" "KILL do_spl_auth_replica_publish" "KILL do_spl_auth_replicator"; do
  read -r sig sn <<<"$c"
  fresh 11; out="$(tick sat PUB_DOWN=1)"; mkdir "$T/shm/spl-auth-replica.notours1"; echo x >"$T/shm/spl-auth-replica.notours1/f"
  rm -f "$T/in-pub"; end_tick "$sig" "$sn" "$T/in-pub" PUB_HANG=1
  wait_event 30 env_idle "AUTH_REPLICA_STATE_DIR=$T/sat/st" # its EXIT trap has run
  [[ $sig == TERM ]] && want=0 || want=1
  ck "S16 $sig ends ${sn#do_spl_} inside the publish: the login is kept, copies left: $want" "kept $want" "$(kept sat) $(withtoken)"
  out="$(box sat "$sn")"
  ck "S16b the next tick publishes it, no copy is left, another action's folder is not touched" "BOX-1@sat renewed spent=1 revoked=0 sent=1 0 spl-auth-replica.notours1" "$(st8) $(withtoken) $(ls "$T/shm")"
done
mkdir -p "$T/shm/spl-auth-standin.leftover/.claude" "$T/elsewhere2"; echo '{"refreshToken":"x"}' >"$T/shm/spl-auth-standin.leftover/.claude/.credentials.json"
echo x >"$T/elsewhere2/f"; ln -s "$T/elsewhere2" "$T/shm/spl-auth-standin.linklink"
out="$(pub sat DRY_RUN=1)"; r="$(withtoken)"; out="$(pub sat AUTH_REPLICA_CNF="$CNF_OFF")"
ck "S16c a leftover goes also once the order is off, not in a dry run, and no symlink is followed" "1 0 x" "$r $(withtoken) $(cat "$T/elsewhere2/f")"

# S11 the renewing box wakes up in that minute; S12 two stand-ins in one minute
for c in S11 S12; do
  fresh 6; touch "$T/hold"; sn=do_spl_auth_replicator
  [[ "${STANDIN_RED:-}" == nolease ]] && sn='spl_arl_take() { return 0; }; do_spl_auth_replicator'
  box sat "$sn" >"$T/oa" & pa=$!; wait_event 30 test -e "$T/in-claude"; rm "$T/in-claude"
  if [[ $c == S11 ]]; then out="$(lc)"; else box deb "$sn" >"$T/ob" & pb=$!; if [[ "$sn" == do* ]]; then wait "$pb"; else wait_event 30 test -e "$T/in-claude"; fi; fi
  touch "$T/go"; wait "$pa"; wait; out+="$(cat "$T/oa")"
  ck "$c $([[ $c == S11 ]] && echo 'the renewing box wakes up' || echo 'a second stand-in ticks') while the token is in use: one use" "$OK1" "$(st8)"
done

# S11b the same, and login-check cannot read the cnf in that tick (W2)
fresh 6; touch "$T/hold"; box sat do_spl_auth_replicator >"$T/oa" & pa=$!; wait_event 30 test -e "$T/in-claude"; rm "$T/in-claude"
lc AUTH_REPLICA_CNF="$T/missing.yaml" >"$T/ob" & pb=$!
wait_event 30 eval 'pid_gone "$pb" || [[ -e "$T/in-claude" ]]'; touch "$T/go"; wait "$pa" "$pb"; out="$(cat "$T/oa" "$T/ob")"
ck "S11b the renewing box wakes up, its cnf cannot be read, while the token is in use: one use" "$OK1" "$(st8)"

fresh 10 sat; out="$(tick sat)"; r="$(n spent)"; fresh 10 sat; out+="$(tick deb)"
ck "S13 the box that published the hub's copy steps aside, the next one moves up" "0 BOX-1@deb renewed spent=1 revoked=0 sent=0" "$r $(st8)"
yq '.env.box.auth_replicator.standin.order = ["box-hidden-07"]' "$CNF_OFF" >"$T/hidden.yaml"; printf 'boxes:\n  box-hidden-07: sat\n' >"$T/private.yaml"
fresh 10; out="$(tick sat AUTH_REPLICA_CNF="$T/hidden.yaml" SPL_PRIVATE_CNF="$T/none.yaml")"; r="$(n spent)"; out="$(tick sat AUTH_REPLICA_CNF="$T/hidden.yaml" SPL_PRIVATE_CNF="$T/private.yaml")"
ck "S14 a box-hidden placeholder maps to its desk; no overlay = not in the order" "0 $OK1" "$r $(st8)"
fresh 11; out="$(tick sat PUB_DOWN=1)"; echo "$((NOW + 40000))000" >"$HUB/exp"; echo src >"$HUB/publisher"; out="$(pub sat)"
ck "S15 a human signed in meanwhile: the kept login is dropped, not sent" "src 40000 gone" "$(cat "$HUB/publisher") $(($(cat "$HUB/exp") / 1000 - NOW)) $([[ -e "$T/sat/$K" ]] && echo LEFT || echo gone)"

# ---- R*: EACH read of a file, the cnf or the hub fails ONCE -------------------
# shim <cmd> <args>: 0 = this call is the one that fails: call number $T/failn
# of those whose "<cmd> <callers> | <args>" matches $T/fail. As exported
# functions the reads carry it into agent-login-cred.sh and its inner shells.
shim() {
  local c="$1 ${FUNCNAME[*]:2} | ${*:2}" n
  [[ "$0" != */claude && "$0" != */hub && "$0" != */send ]] || return 1
  [[ ! -e "$T/rec" ]] || echo "${c//$'\n'/ }" >>"$T/rec"
  [[ -s "$T/fail" && "$c" =~ $(<"$T/fail") ]] || return 1
  n="$(<"$T/failn")"; echo $((n - 1)) >"$T/failn"
  ((n == 1)) && rm "$T/fail"
}
for c in cat jq yq find tr sed grep sha256sum bash; do eval "$c() { shim $c \"\$@\" && return 1; command $c \"\$@\"; }"; done
# the hub: "hub" = it is not reached, "lost" = it did it and the answer is lost
hubf() { shim hub "$@" && return 1; "$T/hub" "$@" && ! shim lost "$@"; }
# sandbox <name>: a T of its own, so the cases run side by side
sandbox() {
  mkdir -p "$T/$1/shm"; cp "$T"/{hub,cred,send,peer,all.env.yaml,off.env.yaml} "$T/$1/"
  T="$T/$1"; HUB="$T/hub.d" CNF="$T/all.env.yaml" CNF_OFF="$T/off.env.yaml"; export T HUB
  export -f shim hubf cat jq yq find tr sed grep sha256sum bash
}
# reads <case> <scene> <call number> <regex> [sent]: that read fails once in
#   own   the renewal's own tick      late  a tick of sat 10 min after a failed publish
#   lone  as late, its lease.copy lost   run   as late, the renewal still runs, its shell was killed
#   src   login-check's own renewal   spub  the publisher after it, lease.copy 700 s old
#   mark  login-check, its last try failed (no order: the lease does not stop it)
#   tell  the publisher, a BOX-2 of 700 s: the blocker     lead  lead_min 5, 10 min left
# then healthy ticks. Want: the token used once, nothing revoked, the renewal on the hub
# and here, the lease given back, no folder and no lease.copy left; blockers sent: [0].
reads() {
  local id="$1" sc="$2" n="$3" re="$4" b=sat got want="hit BOX-1@sat renewed spent=1 revoked=0 sent=${5:-0} installed clean -"
  sandbox "$id"; local -a hub=(AUTH_REPLICA_HUB_CMD=hubf)
  case "$sc" in own) fresh 11 ;; src) fresh 18 ;; spub) fresh 18; lc >/dev/null; age 700 ;; mark) fresh 18; echo rt-0 >"$T/spent"; lc AUTH_REPLICA_CNF="$CNF_OFF" >/dev/null ;;
    late | lone) fresh 11; tick sat PUB_DOWN=1 >/dev/null; age 700; touch -d '10 minutes ago' "$T/sat/$K"; [[ $sc == late ]] || { rm "$T/sat/st/lease.copy"; want="${want/BOX-1/BOX-3}"; } ;;
    run) fresh 11; lease BOX-2@sat 60; left ;;
    tell) fresh 18; lease BOX-2@src 700; echo "$X" >"$T/src/st/lease.copy" ;;
    lead) fresh 10; yq -i '.env.box.auth_replicator.standin.lead_min = 5' "$CNF" ;;
  esac
  echo "$re" >"$T/fail"; echo "${n%\?}" >"$T/failn"
  case "$sc" in own | late | lone | run | lead) tick sat "${hub[@]}" ;; src) lc "${hub[@]}" ;; spub | tell) pub src "${hub[@]}" ;; mark) lc AUTH_REPLICA_CNF="$CNF_OFF" "${hub[@]}" ;; esac >"$T/out" 2>&1
  got="$([[ -e "$T/fail" ]] && echo NOT-REACHED || echo hit)"; [[ "$n" != *\? ]] || got=hit; rm -f "$T/fail"
  case "$sc" in
    mark) ck "$id $sc: $re" "hit spent=1 revoked=1" "$got spent=$(n spent) revoked=$(n revoked)"; return ;;
    run) ck "$id $sc: $re" "hit there spent=0" "$got $([[ -d "$T/sat/$K" ]] && echo there || echo SWEPT) spent=$(n spent)"; return ;;
    lead) ck "$id $sc: $re" "hit none old spent=0 revoked=0 sent=0" "$got $(st8)"; return ;;
    tell) age 700; pub src >>"$T/out" 2>&1; ck "$id $sc: $re" "hit BOX-3@src old spent=0 revoked=0 sent=1" "$got $(st8)"; return ;;
    src | spub) b=src; lc >>"$T/out" 2>&1; want="${want/@sat/@src}"; want="${want/clean/}" ;;
  esac
  { pub "$b"; [[ $b == src ]] || tick sat; } >>"$T/out" 2>&1; out="$(<"$T/out")"
  ck "$id $sc: call $n of $re" "$want" "$got $(st8) $(here "$b") $([[ $b == src ]] || clean sat) $([[ -e "$T/$b/st/lease.copy" ]] && echo MARK || echo -)"
}
# a row: <case> <scene> <call number> <regex, ~ = a blank> [sent]. "4?" = a call only the
# code before the round 4 review makes (its W1: C = R50, A = R51 and R52, B = R34 and R35)
SR='bash~lc_as~lc_standin_read' OLD='^cat~.*standin/old$' JQ='^jq~.*standin/.credentials.json$'
while read -r id sc n re sent; do
  while (($(jobs -rp | wc -l) >= ${STANDIN_JOBS:-4})); do wait -n; done
  (reads "$id" "$sc" "$n" "${re//\~/ }" "$sent") >"$T/r.$id" 2>&1 &
done <<R
R01 own 1 spl_arl_order~spl_ars_tick
R02 own 1 spl_ars_tick.*box_env_key
R03 own 1 spl_ars_tick.*lead_min
R04 own 1 spl_ars_tick.*step_min
R05 own 1 spl_arl_order~spl_ars_finish
R06 own 1 $SR~lc_standin_state
R07 own 1 ^hub.*spl_arl_hub~spl_ars_tick
R08 own 1 ^hub.*_ar_fetch~spl_ars_tick
R09 own 1 ^jq~spl_ars_tick.*-cs
R10 own 1 ^jq~spl_ars_tick.*floor
R11 own 1 ^hub.*_arl_row~spl_arl_take
R12 own 1 ^lost.*_arl_row~spl_arl_take.*BOX-2
R13 own 1 ^hub.*spl_arl_hub~spl_arl_take
R14 own 1 ^jq~lc_standin_renew
R15 own 1 $SR~lc_standin_renew
R16 own 1 $OLD
R17 own 1 $JQ
R18 own 2 $SR~lc_standin_state
R19 own 3 $OLD
R20 own 3 $JQ
R21 own 1 ^cat~lc_as~main.*cred-standin/.cred
R22 own 1 ^jq~lc_as~main.*cred-standin/.claude.json
R23 own 1 ^jq~lc_as~lc_acct~main.*cred-standin
R24 own 1 ^hub.*spl_arl_hub~spl_ars_finish
R25 own 1 ^lost.*spl_ars_finish.*publish
R26 own 1 ^cat~spl_arl_settle
R27 own 1 ^hub.*spl_arl_hub~spl_arl_settle
R28 own 1 ^hub.*_arl_row~spl_arl_back
R29 own 1 ^lost.*_arl_row~spl_arl_back.*BOX-1
R30 own 1 ^cat~_arl_unmark
R31 own 1 ^hub.*recipients
R32 lone 1 spl_arl_order~spl_ars_finish 1
R33 late 1 $SR~lc_standin_state 1
R34 late 1 $OLD 1
R35 late 1 $JQ 1
R36 late 1 ^jq~lc_as~lc_acct~main.*cred-standin 1
R37 late 1 ^hub.*spl_arl_hub~spl_ars_finish 1
R38 run 1 ^find~.*-mmin
R39 run 1 ^cat~.*standin/pid
R40 run 1 $JQ
R41 src 1 spl_arl_order~_lc_renew
R42 src 1 ^hub.*_arl_row~spl_arl_take
R43 src 1 ^jq~lc_as~lc_renew_keep
R44 src 1 ^sha256sum~lc_as~lc_renew_keep
R49 src 1 ^cat~lc_as~lc_renew_keep
R45 mark 1 ^cat~_lc_renew
R46 spub 1 ^cat~spl_arl_settle
R47 spub 1 ^hub.*spl_arl_hub~spl_arl_settle
R48 spub 1 ^lost.*_arl_row~spl_arl_back.*BOX-1
R50 own 4? $JQ
R51 late 2? $OLD 1
R52 late 2? $JQ 1
R53 tell 1 ^hub.*_arl_row~spl_arl_tell
R54 tell 1 ^yq.*silent_after_s
R55 tell 1 ^hub.*spl_arl_hub~spl_arl_tell
R56 tell 1 ^lost.*_arl_row~spl_arl_tell.*BOX-3
R57 lead 1 ^yq.*lead_min
R
wait
for f in "$T"/r.*; do cat "$f"; grep -q '^FAIL' "$f" && fails=$((fails + 1)); grep -qE '^(PASS|FAIL)' "$f" || fail "${f##*/}: no verdict"; done

echo "=== spl-auth-replica-standin: $fails failure(s) ==="
exit $((fails > 0))
