#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the stand-in renewer of the Claude login (SPL-9719, spec 058
# auth-replicator.md section 2.9; owner HUM-10 t1 0bb05176 msg 1f788c5b "use
# the god damin Auth Replicator"). Boxes on one temp root, each with its own
# agent home, state dir and fake `claude`; one stub hub that keeps the sealed
# copy (its expiry, account, publisher) and the fleet lease (holder, gen, the
# hub's age). The fake claude renews a copy whose access token has ended,
# once per renewal token: a second use of a token is "revoked" (the vendor's
# rule, 27 December fact 1), so a race shows as a revoked line.
#   1 the renewing box silent, the login 10 min from its end, a stand-in in
#     the order: the stand-in renews the hub copy once, publishes it,
#     installs it without the renewal token, keeps no token anywhere.
#     RED control: STANDIN_RED=off (no order, master's code path) leaves the
#     hub copy as it was: nobody renews.
#   2 both awake: the renewing box holds the lease (its early renew); the
#     stand-in does not renew.
#   3 the renewing box wakes in the middle: the stand-in holds the lease;
#     the renewing box's gate refuses its early renew.
#   4 the stand-in dies in the middle: a stale BOX-1 row (taken, token not
#     used) lets the next box of the order renew; a stale BOX-2 row (token in
#     use) stops every box: nobody uses that token again.
#   5 the hub does not answer: nobody renews; the renewing box renews anyway
#     only while no stand-in may act (left >= lead_min).
#   6 the box that published the hub's copy cannot open it: the next box of
#     the order moves up and renews.
#  11 (R7 g-963 W1) a renewal that succeeded gives the lease back as BOX-1:
#     600 s later the renewing box's gate opens for the next copy and a
#     second stand-in renews it; login-check's own renewal gives it back too.
#  12 (W2) a stale BOX-2 sends its blocker once per hub copy, and none when
#     the hub holds a later copy by then.
#  13 (W3) a renewfrom killed in the middle leaves no folder: its EXIT trap
#     on a signal, the next tick's sweep after a KILL (exactly those names).
#  14 (g-964 W1) two stand-ins that may both renew in one minute: exactly one
#     uses the token, the other sees the fresh BOX-2; RED control
#     STANDIN_RED=nolease (the lease always won) shows the second use.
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

# login <file> <expiresAt ms> <rt|-> <tag>: a Claude login of account u-1;
# rt "-" = without the renewal token (a box that does not renew)
login() {
  mkdir -p "$(dirname "$1")"
  jq -cn --arg a "$SECRET-$4" --arg r "$3" --argjson e "$2" \
    '{claudeAiOauth: ({accessToken: $a, expiresAt: $e} + (if $r == "-" then {} else {refreshToken: $r} end))}' >"$1"
  chmod 600 "$1"
}

# home <dir>: an agent home whose fake claude renews an ended copy once per
# renewal token (spent ones are listed in $T/spent) and answers ok while live
home() {
  mkdir -p "$1/.local/bin" "$1/st"
  printf '{"oauthAccount":{"accountUuid":"u-1"},"hasCompletedOnboarding":true}\n' >"$1/.claude.json"
  cat >"$1/.local/bin/claude" <<'C'
#!/usr/bin/env bash
f="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json"
e="$(jq -r '.claudeAiOauth.expiresAt // 0' "$f")"; r="$(jq -r '.claudeAiOauth.refreshToken // empty' "$f")"
if ((e / 1000 <= $(date +%s))) && [[ -n "$r" ]]; then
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

# The stub hub, HUB_AS the calling box; HUB_DOWN=1 = it does not answer.
cat >"$T/hub" <<'H'
#!/usr/bin/env bash
echo "$HUB_AS $*" >>"$T/hub.log"
[[ "${HUB_DOWN:-0}" == 1 ]] && { echo "spool: hub unreachable" >&2; exit 1; }
verb="$1"; op="$2"; dir="" holder="" ifgen="" exp="" acct=""
while (($#)); do case "$1" in --dir) dir="$2" ;; --holder) holder="$2" ;; --if-gen) ifgen="$2" ;; --expires-at) exp="$2" ;; --account) acct="$2" ;; esac; shift; done
iso() { date -u -d "@$(($1 / 1000))" +%FT%TZ; }
if [[ "$verb" == lease ]]; then
  read -r h g at 2>/dev/null <"$HUB/lease" || { h=""; g=0; at=0; }
  won=false
  if [[ -n "$holder" ]]; then [[ "$ifgen" == "$g" ]] && { g=$((g + 1)); h="$holder"; at=$(date +%s); won=true; echo "$h $g $at" >"$HUB/lease"; }; fi
  age=-1; ((g > 0)) && age=$(($(date +%s) - at))
  jq -cn --arg h "$h" --argjson g "$g" --argjson a "$age" --argjson w "$won" '{fleet:"auth-replica", role:"claude-login-renew", holder:$h, gen:$g, age_s:$a, won:$w}'
  exit 0
fi
case "$op" in
  enroll) echo '{"state":"unchanged"}' ;;
  recipients) jq -cn --arg e "$(iso "$(cat "$HUB/exp")")" --arg p "$(cat "$HUB/publisher")" \
    '{kind:"claude", recipients:[{box:"x", recipient:"age1x"}], unenrolled:[], sealed_to:["age1x"], expires_at:$e, account_label:"acct-a24a7f55", published_by:$p, signin_gen:1}'
    # exp.next: a later copy lands right after this read (another box published)
    if [[ -f "$HUB/exp.next" ]]; then mv "$HUB/exp.next" "$HUB/exp"; fi ;;
  publish) [[ "$exp" -gt "$(cat "$HUB/exp")" ]] || { echo "spool: hub refused: not_newer" >&2; exit 1; }
    rm -rf "$HUB/blob"; cp -a "$dir" "$HUB/blob"; echo "$exp" >"$HUB/exp"; echo "$HUB_AS" >"$HUB/publisher"
    echo '{"kind":"claude","state":"published","sealed_to":["age1x"],"published_at":"2026-12-27T10:00:00Z","signin_gen":1}' ;;
  fetch) [[ "$(cat "$HUB/publisher")" != "$HUB_AS" ]] || { echo "spool: hub refused: own_copy" >&2; exit 1; }
    cp -a "$HUB/blob/." "$dir/"
    jq -cn --arg e "$(iso "$(cat "$HUB/exp")")" '{kind:"claude", account_label:"acct-a24a7f55", expires_at:$e, published_at:"2026-12-27T00:00:00Z", signin_gen:1}' ;;
esac
H
chmod +x "$T/hub"
cat >"$T/cred" <<C
#!/usr/bin/env bash
LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=\$CRED_HOME LOGIN_SUDO= exec bash $CRED "\$@"
C
chmod +x "$T/cred"

# fresh <minutes left> <publisher>: a new scene: the hub copy (with its
# token) ends in <minutes left>; sat and deb hold it without the token; the
# renewing box "src" holds it with the token.
fresh() {
  rm -rf "$HUB" "$T/sat" "$T/deb" "$T/src" "$T/spent" "$T/revoked" "$T/hub.log"
  mkdir -p "$HUB/blob"; chmod 700 "$HUB/blob"; local e=$(((NOW + $1 * 60) * 1000))
  login "$HUB/blob/.claude/.credentials.json" "$e" "rt-0" hub
  printf '{"oauthAccount":{"accountUuid":"u-1"},"hasCompletedOnboarding":true}\n' >"$HUB/blob/.claude.json"
  echo "$e" >"$HUB/exp"; echo "${2:-src}" >"$HUB/publisher"
  for b in sat deb src; do home "$T/$b"; done
  login "$T/sat/.claude/.credentials.json" "$e" - hub; login "$T/deb/.claude/.credentials.json" "$e" - hub
  login "$T/src/.claude/.credentials.json" "$e" rt-0 hub
}

# box <tag> <snippet> [VAR=value]...: one tick as that box (renew = 0 on sat
# and deb, 1 on src)
box() {
  local tag="$1" sn="$2" h="$T/$1" r=0; shift 2
  [[ "$tag" == src ]] && r=1
  mkdir -p "$h/spool"
  printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_TAG=%s\nSPOOL_DESK_BOX=%s\nSPOOL_LOGIN_RENEW=%s\n' "$ME" "$tag" "$tag" "$r" >"$h/spool/box.env"
  SNIPPET="$sn" in_orc SPOOL_ROOT="$h/spool" SPOOL_BOX_ENV="$h/spool/box.env" HUB_AS="$tag" \
    AUTH_REPLICA_HUB_CMD="$T/hub" AUTH_REPLICA_STATE_DIR="$h/st" AUTH_REPLICA_TMP="$T/shm" AUTH_REPLICA_CNF="${STANDIN_CNF:-$CNF}" \
    AUTH_REPLICA_CHECKER_CMD="echo RESUME-DONE 0 #" AUTH_REPLICA_RESUME_CMD=true AUTH_REPLICA_RETRY_S=0 \
    AUTH_REPLICA_CRED_CMD="$T/cred" CRED_HOME="$h" CRED_AGENT_HOME="$h" CRED_SUDO= CRED_SYNC_CNF="${STANDIN_CNF:-$CNF}" \
    LOGIN_AGENT_HOME="$h" LOGIN_SUDO= "$@" 2>&1
}
standin() { local b="$1"; shift; box "$b" 'spl_ars_tick' DRY_RUN=0 "$@"; }
hubexp() { cat "$HUB/exp"; }
notoken() { ! jq -e '.claudeAiOauth.refreshToken' "$T/$1/.claude/.credentials.json" >/dev/null 2>&1 && [[ -z "$(ls -A "$T/shm")" ]] && ! ls -d "$T/$1"/.cred-renew* >/dev/null 2>&1; }
lease() { printf '%s %s %s\n' "$1" 3 "$(($(date +%s) - $2))" >"$HUB/lease"; }
# age <s>: the lease row as it is, taken <s> seconds ago
age() { local h g; read -r h g _ <"$HUB/lease"; printf '%s %s %s\n' "$h" "$g" "$(($(date +%s) - $1))" >"$HUB/lease"; }
# copy <minutes left>: the hub's copy (its token kept) now ends then
copy() {
  local e=$(((NOW + $1 * 60) * 1000))
  jq -c --argjson e "$e" '.claudeAiOauth.expiresAt = $e' "$HUB/blob/.claude/.credentials.json" >"$T/c.json"
  cat "$T/c.json" >"$HUB/blob/.claude/.credentials.json"; echo "$e" >"$HUB/exp"
}

# 1 the renewing box silent: nobody renews on master's path; the stand-in does
fresh 10; e0="$(hubexp)"
[[ "${STANDIN_RED:-}" == off ]] && STANDIN_CNF="$CNF_OFF"
o1="$(STANDIN_CNF="${STANDIN_CNF:-$CNF}" standin sat)"
echo "  case 1: $(tr '\n' ' ' <<<"$o1")"
if (($(hubexp) > e0)) && [[ "$(cat "$HUB/publisher")" == sat && ! -s "$T/revoked" && "$(wc -l <"$T/spent")" == 1 ]] \
  && jq -e '.claudeAiOauth.refreshToken' "$HUB/blob/.claude/.credentials.json" >/dev/null && notoken sat \
  && (($(jq -r .claudeAiOauth.expiresAt "$T/sat/.claude/.credentials.json") == $(hubexp))) && grep -qx "$(sha256sum "$T/sat/.claude/.credentials.json" | cut -c1-12)" "$T/sat/st/fetched.sha"; then
  pass "1 renewing box silent, 10 min left: the stand-in renews once, publishes it with its token, installs it here without it, keeps none"
else fail "1 nobody renewed the login 10 min before its end (hub expiry $e0 -> $(hubexp))"; fi
unset STANDIN_CNF
[[ "$o1$(cat "$T/hub.log")" != *"rt-"* ]] && pass "1b no renewal token in any output or hub call" || fail "1b a token leaked"

# 2 both awake: the renewing box holds the lease
fresh 10; lease BOX-2@src 60; e0="$(hubexp)"
o2="$(standin sat)"
(($(hubexp) == e0)) && [[ ! -s "$T/spent" && "$o2" == *"held by BOX-2@src"* ]] && pass "2 the renewing box holds the lease: the stand-in does not renew" || fail "2 $o2"

# 3 the renewing box wakes in the middle: the stand-in holds the lease
fresh 10; lease BOX-2@sat 30
o3="$(box src 'spl_ars_renewer_gate 600 && echo GATE-OPEN')"
[[ "$o3" != *GATE-OPEN* && "$o3" == *"held by BOX-2@sat"* ]] && pass "3 the stand-in holds the renewal: the renewing box's early renew is refused" || fail "3 $o3"
fresh 30; o3b="$(box src 'spl_ars_renewer_gate 1800 && echo GATE-OPEN')"
[[ "$o3b" == *GATE-OPEN* && "$(cut -d' ' -f1 "$HUB/lease")" == BOX-2@src ]] && pass "3b nobody holds it: the renewing box takes the lease (BOX-2) and renews" || fail "3b $o3b"
o3c="$(STANDIN_CNF="$CNF_OFF" box src 'spl_ars_renewer_gate 600 && echo GATE-OPEN')"
[[ "$o3c" == GATE-OPEN ]] && pass "3c no stand-in order: the renewing box renews as before, no hub call" || fail "3c $o3c"

# 3d the gate is in login-check's early renew: the renewing box's tick, its
# login 10 min from the end, the stand-in holding the lease: no renew
cat >"$T/lcred" <<C
#!/usr/bin/env bash
case "\$1" in
  stat) echo "abcdef012345 \$LC_EXP 0" ;;
  renew) echo renew >>"$T/lc-renew"; echo "bbbbbbbbbbbb 999" ;;
  probe) echo "ok fine" ;;
esac
C
chmod +x "$T/lcred"
lc() { rm -f "$T/lc-renew"; box src 'do_spl_agent_login_check' LOGIN_STATE_DIR="$T/src/lc" LOGIN_AGENTS_CMD=true LOGIN_PEERS="p=peer" \
  LOGIN_PEER_CMD="$T/lcred" LOGIN_CRED_CMD="$T/lcred" LC_EXP="$(hubexp)" LOGIN_SEND=true LOGIN_FROM=c-001 LOGIN_ALERT_TO=c-001 \
  LOGIN_PROBE_EVERY=0 LOGIN_EXPIRY_WARN_MIN=0 DRY_RUN=0; }
fresh 10; lease BOX-2@sat 30; o3d="$(lc)"
fresh 10; o3e="$(lc)"
[[ ! -s "$T/lc-renew" ]] || o3e+=" [renewed]"
[[ "$o3d" == *"NOT tried for abcdef012345: the renewal is held by BOX-2@sat"* && "$o3e" == *"[renewed]"* ]] \
  && pass "3d login-check's early renew asks the lease: held by the stand-in = not tried; free = renewed" || fail "3d $o3d | $o3e"

# 4 the stand-in dies in the middle
fresh 6; lease BOX-1@sat 700
o4="$(standin deb)"
(($(hubexp) > (NOW + 600))) && [[ "$(cat "$HUB/publisher")" == deb ]] && notoken deb && pass "4 a stale BOX-1 row (token not used): the next box of the order renews" || fail "4 $o4"
fresh 6; lease BOX-2@sat 700; e0="$(hubexp)"
o4b="$(standin deb)"
(($(hubexp) == e0)) && [[ ! -s "$T/spent" && "$o4b" == *"token may be spent"* ]] && pass "4b a stale BOX-2 row (token in use): nobody uses that token again" || fail "4b $o4b"

# 5 the hub does not answer
fresh 10; e0="$(hubexp)"
o5="$(HUB_DOWN=1 standin sat)"
[[ ! -s "$T/spent" && "$o5" == *"hub does not answer"* ]] && pass "5 the hub does not answer: the stand-in renews nothing" || fail "5 $o5"
o5b="$(HUB_DOWN=1 box src 'spl_ars_renewer_gate 1200 && echo GATE-OPEN')"
o5c="$(HUB_DOWN=1 box src 'spl_ars_renewer_gate 600 && echo GATE-OPEN')"
[[ "$o5b" == *GATE-OPEN* && "$o5c" != *GATE-OPEN* ]] && pass "5b the renewing box renews without the hub only while no stand-in may act" || fail "5b $o5b | $o5c"

# 6 the stand-in that published the hub's copy steps aside; deb moves up
fresh 10 sat
o6="$(standin sat)"; o6b="$(standin deb)"
[[ "$(cat "$HUB/publisher")" == deb && "$(wc -l <"$T/spent")" == 1 && "$o6" != *renewed* ]] && pass "6 the publisher of the hub's copy steps aside, the next box renews" || fail "6 $o6 | $o6b"

# 8 an order entry may be a box-hidden-NN placeholder (the private overlay
# maps it to the desk); with no overlay the box is in no order: nothing
yq '.env.box.auth_replicator.standin.order = ["box-hidden-07", "sat"]' "$CNF_OFF" >"$T/hidden.yaml"
printf 'boxes:\n  box-hidden-07: deb\n' >"$T/private.yaml"
fresh 10; o8="$(STANDIN_CNF="$T/hidden.yaml" standin deb SPL_PRIVATE_CNF="$T/private.yaml")"
r8="$(cat "$HUB/publisher")"
fresh 10; o8b="$(STANDIN_CNF="$T/hidden.yaml" standin deb SPL_PRIVATE_CNF="$T/none.yaml")"
[[ "$r8" == deb && "$o8" == *"stand-in 1 of the order"* && "$(cat "$HUB/publisher")" == src && ! -s "$T/spent" ]] \
  && pass "8 a box-hidden placeholder in the order maps to its desk; no overlay = not in the order" || fail "8 $o8 | $o8b"

# 9 the hub does not answer and the login ends within blocker_lead_min (75):
# the first box of the order sends ONE blocker, the others none
cat >"$T/send" <<'S'
#!/usr/bin/env bash
echo "$*" >>"$T/sent"
S
chmod +x "$T/send"
fresh 50; rm -f "$T/sent"
o9="$(HUB_DOWN=1 standin sat AUTH_REPLICA_SEND="$T/send")"; HUB_DOWN=1 standin sat AUTH_REPLICA_SEND="$T/send" >/dev/null
HUB_DOWN=1 standin deb AUTH_REPLICA_SEND="$T/send" >/dev/null
fresh 100; HUB_DOWN=1 standin sat AUTH_REPLICA_SEND="$T/send" >/dev/null
[[ "$(wc -l <"$T/sent" 2>/dev/null)" == 1 ]] && grep -q -- "--kind blocker .*BLOCKED BY the hub not answering.*claude /login" "$T/sent" \
  && pass "9 hub down, 50 min left: one blocker from the first box with the human step; none twice, none from the next box, none at 100 min" || fail "9 $(cat "$T/sent" 2>/dev/null) | $o9"

# 10 the gap: after a renewal every trusted box fetches at its next tick, not
# after every_min. deb's login ends in 50 min (outside expiry_lead_min), its
# last fetch was 5 min ago; the hub holds a renewal that ends 8 h later.
# RED control STANDIN_RED=nogap: the hub-newer check of master (another
# account only) leaves deb on the old, revoked login until every_min.
fresh 50; ne=$(((NOW + 8 * 3600) * 1000))
jq -c --argjson e "$ne" '.claudeAiOauth.expiresAt = $e | .claudeAiOauth.refreshToken = "rt-1"' "$HUB/blob/.claude/.credentials.json" >"$T/b.json"
cat "$T/b.json" >"$HUB/blob/.claude/.credentials.json"; echo "$ne" >"$HUB/exp"
echo $((NOW - 300)) >"$T/deb/st/replicator.last"
sn='do_spl_auth_replicator'; [[ "${STANDIN_RED:-}" == nogap ]] && sn='_arn_hub_newer() { return 1; }; do_spl_auth_replicator'
o10="$(box deb "$sn" DRY_RUN=0)"
[[ "$o10" == *"holds a renewal of acct-a24a7f55 that ends later"* ]] && (($(jq -r .claudeAiOauth.expiresAt "$T/deb/.claude/.credentials.json") == ne)) && notoken deb \
  && pass "10 the hub holds a later renewal: the next tick fetches it inside every_min, without the token" || fail "10 $(tr '\n' ' ' <<<"$o10")"

# 11 (W1) a renewal that succeeded gives the lease back: 600 s later the
# renewing box's gate opens for the next copy, and a second stand-in renews it
fresh 10; o11="$(standin sat)"; h11="$(cut -d' ' -f1 "$HUB/lease")"
age 700; o11b="$(box src 'spl_ars_renewer_gate 600 && echo GATE-OPEN')"
lease "$h11" 700; copy 6
o11c="$(standin deb)"
[[ "$h11" == BOX-1@sat && "$o11b" == *GATE-OPEN* && "$(cat "$HUB/publisher")" == deb && ! -s "$T/revoked" && "$(wc -l <"$T/spent")" == 2 ]] \
  && pass "11 a stand-in's renewal gives the lease back (BOX-1): 600 s on, the renewing box's gate opens and a second stand-in renews the next copy" \
  || fail "11 lease after the renewal: $h11 | $(tr '\n' ' ' <<<"$o11") | gate: $o11b | $(tr '\n' ' ' <<<"$o11c")"
fresh 10; o11d="$(lc)"
[[ "$o11d" == *"renewed abcdef012345"* && "$(cut -d' ' -f1 "$HUB/lease")" == BOX-1@src ]] \
  && pass "11b login-check's own renewal gives the lease back too (BOX-2@src -> BOX-1@src)" || fail "11b $(cat "$HUB/lease" 2>/dev/null) | $o11d"

# 12 (W2) a stale BOX-2: one blocker per hub copy, none once the hub holds a
# later copy
fresh 6; rm -f "$T/sent"; lease BOX-2@sat 700
standin deb AUTH_REPLICA_SEND="$T/send" >/dev/null
copy 5; lease BOX-2@sat 700; o12="$(standin deb AUTH_REPLICA_SEND="$T/send")"
copy 4; lease BOX-2@sat 700; echo $(((NOW + 8 * 3600) * 1000)) >"$HUB/exp.next"
o12b="$(standin deb AUTH_REPLICA_SEND="$T/send")"
[[ "$(wc -l <"$T/sent" 2>/dev/null)" == 2 && ! -s "$T/spent" && "$o12b" == *"hub holds a later copy"* ]] \
  && pass "12 a stale BOX-2 sends one blocker per hub copy (a second silent renewal is told), none when the hub holds a later copy" \
  || fail "12 sent: $(wc -l <"$T/sent" 2>/dev/null) | $o12 | $o12b"

# 13 (W3) a renewfrom killed in the middle leaves no folder. A fatal signal:
# the EXIT trap removes it. A KILL (no trap runs): the next tick's sweep
# removes exactly those folders, nothing else under the agent home.
fresh 10; mv "$T/sat/.local/bin/claude" "$T/sat/.local/bin/claude.real"
cat >"$T/sat/.local/bin/claude" <<'C'
#!/usr/bin/env bash
touch "$T/in-claude"; n=300; while ((n-- > 0)) && [[ ! -e "$T/go" ]]; do sleep 0.1; done
exec "$(dirname "$0")/claude.real" "$@"
C
chmod +x "$T/sat/.local/bin/claude"; rm -f "$T/in-claude" "$T/go"
CRED_HOME="$T/sat" bash "$T/cred" renewfrom <"$HUB/blob/.claude/.credentials.json" >/dev/null 2>&1 & p13=$!
wait_event 30 test -e "$T/in-claude"; ls -d "$T/sat"/.cred-renew* >/dev/null 2>&1 && m13=held || m13=none
kill -USR1 "$p13"; wait "$p13" 2>/dev/null; touch "$T/go"
ls -d "$T/sat"/.cred-renew* >/dev/null 2>&1 && l13=left || l13=gone
mv -f "$T/sat/.local/bin/claude.real" "$T/sat/.local/bin/claude"
fresh 10; mkdir -m 700 "$T/sat/.cred-renewfrom.Ab12Cd" "$T/sat/.cred-renew.keep01" "$T/sat/.cred-renewfrom.notthisname"
echo "rt-left" >"$T/sat/.cred-renewfrom.Ab12Cd/.credentials.json"
echo $(($(hubexp) / 1000)) >"$T/sat/st/standin.spent"
o13="$(standin sat)"
[[ "$m13" == held && "$l13" == gone && ! -e "$T/sat/.cred-renewfrom.Ab12Cd" && -d "$T/sat/.cred-renew.keep01" && -d "$T/sat/.cred-renewfrom.notthisname" \
  && "$o13" == *"removed 1 folder"* && "$o13" != *rt-left* && ! -s "$T/spent" ]] \
  && pass "13 a renewfrom killed in the middle leaves no folder: the EXIT trap on a signal, the next tick's sweep after a KILL (only .cred-renewfrom.XXXXXX)" \
  || fail "13 during: $m13, after the signal: $l13 | $(ls -A "$T/sat" | tr '\n' ' ') | $o13"

# 14 (g-964 W1) two stand-ins that may both renew in one minute (the copy
# ends in 6 min: inside sat's 12 and deb's 8): sat holds the token in use
# while deb ticks at the same AUTH_REPLICA_NOW; exactly one uses the token
fresh 6; rm -f "$T/in-claude" "$T/go"; mv "$T/sat/.local/bin/claude" "$T/sat/.local/bin/claude.real"
cat >"$T/sat/.local/bin/claude" <<'C'
#!/usr/bin/env bash
touch "$T/in-claude"; n=300; while ((n-- > 0)) && [[ ! -e "$T/go" ]]; do sleep 0.1; done
exec "$(dirname "$0")/claude.real" "$@"
C
chmod +x "$T/sat/.local/bin/claude"
sn14=spl_ars_tick; [[ "${STANDIN_RED:-}" == nolease ]] && sn14='spl_ars_take() { SPL_ARS_ROW="- 0 0 true"; return 0; }; spl_ars_tick'
box sat "$sn14" DRY_RUN=0 AUTH_REPLICA_NOW="$NOW" >"$T/o14a" & p14=$!
wait_event 30 test -e "$T/in-claude"
o14b="$(box deb "$sn14" DRY_RUN=0 AUTH_REPLICA_NOW="$NOW")"
touch "$T/go"; wait "$p14"
[[ "$(wc -l <"$T/spent" 2>/dev/null)" == 1 && ! -s "$T/revoked" && "$(cat "$HUB/publisher")" == sat && "$o14b" == *"held by BOX-2@sat"* ]] \
  && pass "14 two stand-ins in one minute: exactly one uses the token, the other sees its fresh BOX-2, nothing revoked" \
  || fail "14 spent: $(wc -l <"$T/spent" 2>/dev/null), revoked: $(cat "$T/revoked" 2>/dev/null) | deb: $(tr '\n' ' ' <<<"$o14b") | sat: $(tr '\n' ' ' <"$T/o14a")"

# dry run: a plan, no lease, no fetch
fresh 10; : >"$T/hub.log"
o7="$(box sat 'spl_ars_tick' DRY_RUN=1)"
[[ "$o7" == *PLAN* ]] && ! grep -qE ' (lease|auth-replica fetch)' "$T/hub.log" && pass "7 dry run: a plan, no lease, no fetch" || fail "7 $o7"

echo "=== spl-auth-replica-standin${STANDIN_RED:+ (RED control $STANDIN_RED)}: $fails failure(s) ==="
exit $((fails > 0))
