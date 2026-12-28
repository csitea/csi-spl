#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: auth-replica-member.sh (SPL-9889), the fleet's Claude login on a
# member's computer, through the REAL replicator, sync and login helper. Every
# case has a world of its own, $W: a member-shaped home (no sudo, no fleet
# box.env) and a fake hub. Every login, claude, yq and node is fake; getent names
# a decoy home. The system part of the PATH ($T/sys) holds a failing claude, yq
# and node: each must be started 0 times. $W/race names a helper op: right before
# it the user signs in with an account of their own.
#------------------------------------------------------------------------------
# shellcheck disable=SC2034,SC2016  # read by check's eval
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0 n=0; for v in $(compgen -e | grep -E '^(SPOOL_|CLAUDE|ANTHROPIC_|AUTH_REPLICA_|CRED_|LOGIN_|SPL_WS|VAR_DIR$)'); do unset "$v"; done
export SPOOL_TEST=1 SECRET="fake-oauth-$$" T
S="$T/src/csi-spl-orc/src/bash/scripts"; M="$S/auth-replica-member.sh"; export J="$T/src/csi-spl-cnf/csi-spl/dev.env.json"
mkdir -p "$T/src/csi-spl-iac" "$T"/{sys,npm,bin,decoy/.claude}
tar -C "$APP_ROOT" -cf - csi-spl-orc/run csi-spl-orc/lib csi-spl-orc/src/bash/{run,scripts,features} csi-spl-cnf csi-spl-iac/lib | tar -C "$T/src" -xf -

sudo() { echo "sudo $*" >>"$T/sudo.log"; return 1; }
crontab() { if [[ "$1" == -l ]]; then cat "$W/cron"; else cat >"$W/cron.new" && mv "$W/cron.new" "$W/cron"; fi; }
systemctl() { [[ -e "$W/systemd" ]] || return 1; echo "$*" >>"$W/systemd"; }
getent() { echo "x:x:1:1::$T/decoy:/bin/bash"; }
export -f sudo crontab systemctl getent
bin() { cat >"$1"; chmod +x "$1"; }
for c in claude yq node; do printf '#!/bin/bash\necho "%s $*" >>"$T/sys.log"; exit 1\n' "$c" | bin "$T/sys/$c"; done
bin "$T/bin/yq" <<<$'#!/bin/bash\n[[ "$1" != --version ]] || { echo "yq (mikefarah) version v4"; exit; }\n[[ "$1" == -o ]] && shift 2\nexec jq "${@:1:$#-1}" "$J"'
printf '#!/bin/bash\nexec bash "$@"\n' | bin "$T/npm/node"
bin "$T/npm/claude" <<'C'
#!/usr/bin/env node
echo "$HOME" >>"$T/probed"; f="$HOME/.claude/.credentials.json"
if grep -q dead "$f"; then [[ ! -e "$W/late" ]] || cp -r "$W/mine/." "$HOME/"; echo "OAuth token has expired"; exit 1; fi
if [[ -e "$W/proof-fails" ]]; then echo boom; exit 1; fi; echo ok
C
bin "$T/bin/spool" <<'C'
#!/usr/bin/env bash
echo "$* box=$SPOOL_BOX_ID" >>"$W/hub.log"
mode="$(cat "$W/mode")"; while (($#)); do [[ "$1" == auth-replica ]] && op="$2"; [[ "$1" == --dir ]] && d="$2"; shift; done
[[ "$mode" != untrusted && "$mode" != revoked ]] || { echo "spool: hub refused: $mode (no)" >&2; exit 1; }
[[ "$mode" != silent ]] || { echo "spool: no answer" >&2; exit 1; }
who="\"account_label\":\"acct-$(jq -j .oauthAccount.accountUuid "$W/fleet/.claude.json" | sha256sum | cut -c1-8)\",\"signin_gen\":$(cat "$W/gen")"
[[ "$op" == fetch ]] || { echo "{\"state\":\"enrolled\",\"recipients\":[],$who}"; exit 0; }
[[ "$mode" != stale ]] || { echo "spool: hub refused: stale_key (re-seal pending)" >&2; exit 1; }
cp -r "$W/fleet/." "$d/"
echo "{\"kind\":\"claude\",$who,\"expires_at\":\"2030-01-01T00:00:00Z\",\"published_at\":\"2026-12-13T00:00:00Z\"}"
C
mv "$S/agent-login-cred.sh" "$S/real.sh"; sed -i "s|^PATH=\"|&$T/sys:|" "$S/real.sh" "$S/auth-replicator-cron.sh"
bin "$S/agent-login-cred.sh" <<'C'
#!/usr/bin/env bash
if [[ "$LOGIN_AGENT_HOME" == "$H" && "$1" == "$(cat "$W/race" 2>/dev/null)" ]]; then mv "$W/race" "$W/raced"; cp -r "$W/mine/." "$H/"; fi
exec bash "${0%/*}/real.sh" "$@"
C

login() { # <dir> <account> <token word> <expiry ms>
  mkdir -p "$1/.claude"; jq -nc --arg t "$SECRET-$3" --argjson e "$4" '{claudeAiOauth:{accessToken:$t,refreshToken:($t+"-renewal"),refreshTokenExpiresAt:1,expiresAt:$e}}' >"$1/.claude/.credentials.json"
  jq -nc --arg u "$2" '{oauthAccount:{accountUuid:$u},hasCompletedOnboarding:true,projects:{p:1}}' >"$1/.claude.json"; }
own() { login "$W/mine" u-member "$1" "$2"; cp -r "$W/mine/." "$H/"; }
second() { login "$W/fleet" u-fleet2 fleet-second "${1:-1950000000000}"; echo 4 >"$W/gen"; }
fresh() { # a new world
  export W="$T/w$((++n))"; export H="$W/home"; export HOME="$H"; AR="$H/.spool/auth-replica" CRED="$H/.claude/.credentials.json" CJ="$H/.claude.json"
  mkdir -p "$AR" "$H/.local" "$W/gone"; cp -r "$T/bin" "$H/.local/"; echo ok >"$W/mode"; echo 3 >"$W/gen"; : >"$W/hub.log"; echo '0 1 * * * keep-me' >"$W/cron"
  login "$W/fleet" u-fleet fleet 1900000000000; login "$W/mine" u-member live 1950000000000; printf "export SPOOL_BOX_ID='box-m'\n" >"$H/.spool/env"; }
run() { out="$(PATH="$T/npm:$PATH" bash "$M" "$@" 2>&1 <<<"${ANSWER-yes}")"; rc=$?; printf '%s\n' "$out" >>"$T/all.out"; }
tick() { out="$(PATH=/usr/bin:/bin:/usr/local/bin AUTH_REPLICA_FORCE=1 bash "$M" tick 2>&1)"; rc=$?; printf '%s\n' "$out" >>"$T/all.out"; } # the timer's PATH
# direct: the sync command as the replicator calls it for an account switch
direct() { local d; d="$(mktemp -d "$W/dXXXXXX")"; cp -r "$W/fleet/." "$d/"
  out="$(PATH="$H/.local/bin:$PATH" CRED_AGENT_USER="$(id -un)" CRED_VENDOR=claude CRED_SRC_BOX=auth-replica CRED_DST_BOX=box-m CRED_PEERS="auth-replica=$d" SPOOL_BOX_TAG=box-m CRED_PEER_CMD="bash $S/auth-replica-peer.sh" CRED_ALWAYS=1 DRY_RUN=0 \
    SPOOL_BOX_ENV="$AR/box.env" CRED_REPLACE_ACCOUNT=d39c2734-73fb-4893-a5a4-e123f2dc481d CRED_REPLACE_TRUSTED=none bash "$M" sync 2>&1)"; rc=$?; printf '%s\n' "$out" >>"$T/all.out"; }
in_is() { grep -q -- "-$1\"" "$CRED" 2>/dev/null && jq -e --arg u "$2" '.oauthAccount.accountUuid == $u' "$CJ" >/dev/null; }
mine_in() { cmp -s "$CRED" "$W/mine/.claude/.credentials.json" && cmp -s "$CJ" "$W/mine/.claude.json"; }
lines() { grep -c 'spool-login$' "$W/cron"; }
sum() { cat "$CRED" "$CJ" 2>/dev/null | sha256sum; }
check() { if eval "$2"; then pass "$1"; else fail "$1: rc=$rc out=$out"; fi; }
login "$T/decoy" u-decoy decoy 1950000000000; decoy0="$(cat "$T"/decoy/.claude{.json,/.credentials.json})"

fresh; echo '{"projects":{"p":1}}' >"$CJ"; run
check "1. no login here: the fleet's lands, 600, no renewal token, one crontab line" '[[ $rc == 0 && "$(stat -c %a "$CRED")" == 600 && "$(lines)" == 1 ]] && in_is fleet u-fleet && jq -e ".projects.p == 1" "$CJ" >/dev/null && ! grep -qi refreshToken "$CRED" && grep -q keep-me "$W/cron"'
ANSWER="" run
check "1. a second paste: no question, still one line" '[[ $rc == 0 && "$out" != *"Type yes"* && "$(lines)" == 1 ]] && in_is fleet u-fleet'
fresh; own dead 1600000000000; run
check "2. a dead login is set aside, kept beside" '[[ $rc == 0 ]] && in_is fleet u-fleet && grep -q dead "$CRED".own-* && grep -q u-member "$CJ".own-*'
fresh; own dead 1600000000000; login "$W/mine" u-member live 1950000000000; : >"$W/late"; run
check "2. the user signs in while the old login is judged: untouched" '[[ $rc == 2 && "$(lines)" == 0 ]] && mine_in && ! ls "$CRED".own-* 2>/dev/null'
fresh; own live 1950000000000; run
check "3. a live own login at the paste: exit 2, untouched, no timer, sign out first" '[[ $rc == 2 && "$out" == *"sign out first"* && "$(lines)" == 0 ]] && mine_in'
fresh; run; own live 1600000000000; second; tick; r1=$rc; run
check "3. signed in again later: a tick and a later paste refuse" '[[ $r1$rc == 22 ]] && mine_in'
fresh; own dead 1600000000000; s="$(sum)"; echo untrusted >"$W/mode"; run
check "4. untrusted: exit 0, nothing written" '[[ $rc == 0 && "$out" == *"not trusted"* && "$(lines)" == 0 && "$s" == "$(sum)" ]]'
fresh; ANSWER=no run
check "4. the question; no yes = exit 2, the hub not asked" '[[ $rc == 2 && ! -s "$W/hub.log" && ! -e "$CRED" && "$out" == *"not your own account"*"agents on this computer work with it"*"administrator, can read and use"*"weekly limit is shared"*"every 5 minutes"*"$M off"*"Type yes"* ]]'
fresh; own dead 1600000000000; s="$(jq -S . "$CRED" "$CJ")"; : >"$W/proof-fails"; run
check "5. a failed proof: the old login back, the reason named, not sign out first" '[[ $rc == 1 && "$(lines)" == 0 && "$s" == "$(jq -S . "$CRED" "$CJ")" && "$out" == *"The reason: "*"FAILED the claude -p proof"* && "$out" != *"sign out"* ]]'
fresh; run auth-replica publish --kind claude --dir "$H"
check "6. publish is refused before the spool program runs" '[[ $rc == 2 && "$out" == *"never sends one"* && ! -s "$W/hub.log" ]]'
fresh; echo stale >"$W/mode"; run; r1="$rc$(lines)"; echo ok >"$W/mode"; tick
check "7. stale_key: the timer is on, the next tick installs" '[[ $r1$rc == 010 ]] && in_is fleet u-fleet'
fresh; : >"$W/systemd"; run
check "8. a systemd user session: the user timer, no crontab line" '[[ $rc == 0 && "$(lines)" == 0 ]] && grep -q "enable --now spool-login.timer" "$W/systemd" && grep -qF "\"$M\" tick" "$H/.config/systemd/user/spool-login.service"'
fresh; echo silent >"$W/mode"; run; r1=$rc; e1="$(ls "$CRED" 2>/dev/null)"; echo ok >"$W/mode"; run; echo revoked >"$W/mode"; tick; r2=$rc; echo silent >"$W/mode"; tick
check "9. the hub silent: exit 1; revoked at a tick: exit 0; the login stays" '[[ $r1$r2$rc == 101 && -z "$e1" ]] && in_is fleet u-fleet'
fresh; exec 8>"$AR/setup.lock"; flock 8; run; exec 8>&-
check "9. two pastes at once: the second says so and changes nothing" '[[ $rc == 1 && "$out" == *"another window"* && ! -e "$CRED" ]]'

fresh; run; second 1850000000000; tick
check "10. the fleet's newer sign-in of another account, an earlier expiry: installed" '[[ $rc == 0 && "$out" == *"switching the account"* ]] && in_is fleet-second u-fleet2 && ! grep -qi refreshToken "$CRED"'
fresh; run; jq -c '.claudeAiOauth.expiresAt = 0' "$CRED" >"$W/c"; cat "$W/c" >"$CRED"; second; tick; r1=$rc; touch -d '2 minutes ago' "$CRED"; tick
check "10. claude rewrote the first one: not within the minute, then installed" '[[ $r1$rc == 20 ]] && in_is fleet-second u-fleet2'
for op in fstat fput facctput fprobe; do for kind in switch same none; do
  fresh; run; case $kind in switch) second ;; same) login "$W/fleet" u-fleet fleet-new 1960000000000 ;; none) mv "$CRED" "$CJ" "$W/gone/" ;; esac
  [[ $op != fprobe ]] || : >"$W/proof-fails"; echo $op >"$W/race"; tick
  check "11. the user signs in right before $op of a tick ($kind): untouched" '[[ $rc != 0 && -e "$W/raced" ]] && mine_in'
done; done
fresh; run; second; direct
check "12. control: the sync command with the label installed here replaces it" '[[ $rc == 0 ]] && in_is fleet-second u-fleet2'
for bad in '1d' 's/acct-/acct-X/' 's/acct-[0-9a-f]*/-/' 's/ fetched$//'; do
  fresh; run; second; s="$(sum)"; sed -i "$bad" "$AR/login.state"; direct
  check "12. login.state with no good label ($bad): refused, untouched" '[[ $rc == 2 && "$out" == *"standing go holds only between trusted accounts"* && "$s" == "$(sum)" ]]'
done
fresh; run; s="$(sum)"; second 1600000000000; tick
check "13. an expired login of the fleet is refused" '[[ $rc == 2 && "$out" == *"has expired"* && "$s" == "$(sum)" ]]'

check "14. the decoy home is as it was, no claude ran in it, none of the system's tools ran" '[[ "$decoy0" == "$(cat "$T"/decoy/.claude{.json,/.credentials.json})" && "$(find "$T/decoy" -type f | wc -l)" == 2 && ! -e "$T/sys.log" && -s "$T/probed" ]] && ! grep -qvE "^$T/w[0-9]+/home$" "$T/probed"'
check "15. no sudo, no publish, no byte of a login in any output or log" '[[ ! -e "$T/sudo.log" ]] && ! grep -rq "$SECRET" "$T/all.out" "$T"/w*/hub.log "$T"/w*/home/var "$T"/w*/home/.spool && ! grep -q "auth-replica publish" "$T"/w*/hub.log'
echo; ((fails == 0)) && echo "auth-replica-member.tst.sh: all passed" || { echo "auth-replica-member.tst.sh: $fails failed"; exit 1; }
