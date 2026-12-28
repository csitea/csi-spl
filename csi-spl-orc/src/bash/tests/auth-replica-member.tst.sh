#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: auth-replica-member.sh (SPL-9889, spec 058 auth-replicator.md 3.1),
# the fleet's Claude login on a member's computer, through the REAL replicator
# and the REAL sync, on a member-shaped home: ~/.spool/env and the spool of
# agent-install.sh (here a fake one: the hub), the checkout inside the home,
# the home's parent not writable, a sudo that only logs, no fleet box.env. Every
# login is fake.
#   1. no login in place: setup installs it (600, no renewal token), one
#      crontab line; a second run needs no answer and adds no second line
#   2. a dead login of another account is set aside, the fleet's lands
#   3. a LIVE login of another account is refused, exit 2, untouched, no timer;
#      the same at a later tick (the member signed in again)
#   4. untrusted, or no "yes": exit 0 / 2, nothing written, the old login stays
#   5. a failed proof puts the old login back, exit 1, no timer
#   6. fetch only: publish refused before the spool runs; no run publishes
#   7. stale_key: exit 0, the timer is on; the next tick installs it
#   8. off: timer, login, copies and settings gone, the old login back; a login
#      the member made since stays
#   9. with a systemd user session: a user timer, no crontab line; off removes it
#  10. no sudo call, and no byte of a login in any output or log
#  11. the fleet signs in with another of its accounts: the timer's tick replaces
#      the login this script installed, also one claude rewrote or that expired
#  12. a yq without -o first in the system PATH (a distribution's): setup and
#      tick use the one setup checked
#  13. claude only elsewhere on PATH (npm): a dead login is set aside, a live one
#      of another account refused, and the timer's tick finds that claude
#  14. the OS user's home by getent is a DECOY with a live login of its own:
#      never written, never probed
#  15. revoked later, the hub silent, a sign-out and a second paste
#------------------------------------------------------------------------------
# shellcheck disable=SC2034  # read by check's eval
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
for v in $(compgen -e | grep -E '^(SPOOL_|CLAUDE|AUTH_REPLICA_|CRED_|LOGIN_|SPL_WS|VAR_DIR$)'); do unset "$v"; done
export SPOOL_TEST=1 SECRET="fake-oauth-$$"
trap 'chmod 755 "$T/h"; rm -rf "$T"' EXIT
H="$T/h/member"; export HOME="$H" T
AR="$H/.spool/auth-replica"; SRC="$AR/src"; CRED="$H/.claude/.credentials.json"; M="$SRC/csi-spl-orc/src/bash/scripts/auth-replica-member.sh"
mkdir -p "$SRC/csi-spl-iac" "$H/.local/bin"
tar -C "$APP_ROOT" --exclude=node_modules -cf - csi-spl-orc/run csi-spl-orc/lib csi-spl-orc/src/bash csi-spl-cnf csi-spl-iac/lib | tar -C "$SRC" -xf -
chmod 555 "$T/h"

# the box's own commands, seen by every bash child
sudo() { echo "sudo $*" >>"$T/sudo.log"; return 1; }
crontab() { if [[ "$1" == -l ]]; then cat "$T/cron" 2>/dev/null; else cat >"$T/cron"; fi; }
systemctl() { [[ -e "$T/systemd" ]] || return 1; echo "$*" >>"$T/systemd"; }
# never the real home of the user that runs this test: a decoy (case 14)
getent() { echo "x:x:1:1::$T/decoy:/bin/bash"; }
export H; export -f sudo crontab systemctl getent

login() { # <file> <account> <token word> <expiry ms>
  jq -nc --arg t "$SECRET-$3" --argjson e "$4" '{claudeAiOauth:{accessToken:$t,refreshToken:($t+"-renewal"),refreshTokenExpiresAt:1,expiresAt:$e}}' >"$1/.credentials.json"
  jq -nc --arg u "$2" '{oauthAccount:{accountUuid:$u},hasCompletedOnboarding:true,projects:{p:1}}' >"$1/.claude.json"; }
own() { login "$H/.claude" "$1" "$2" "$3"; mv "$H/.claude/.claude.json" "$H/.claude.json"; chmod 600 "$CRED"; }
cat >"$H/.local/bin/claude" <<'C'
#!/usr/bin/env bash
echo "$HOME" >>"$T/probed"
if [[ -e "$T/proof-fails" ]] && grep -q fleet "$HOME/.claude/.credentials.json"; then echo boom; exit 1; fi
if grep -q dead "$HOME/.claude/.credentials.json" 2>/dev/null; then echo "OAuth token has expired"; exit 1; fi
echo ok
C
cat >"$H/.local/bin/spool" <<'C'
#!/usr/bin/env bash
echo "$* box=$SPOOL_BOX_ID root=$SPOOL_ROOT" >>"$T/hub.log"
mode="$(cat "$T/mode")"; while (($#)); do [[ "$1" == auth-replica ]] && op="$2"; [[ "$1" == --dir ]] && d="$2"; shift; done
[[ "$mode" != untrusted && "$mode" != revoked ]] || { echo "spool: hub refused: $mode (no)" >&2; exit 1; }
[[ "$mode" != silent ]] || { echo "spool: no answer" >&2; exit 1; }
who="\"account_label\":\"acct-$(jq -j .oauthAccount.accountUuid "$T/fleet/.claude.json" | sha256sum | cut -c1-8)\",\"signin_gen\":$(cat "$T/gen")"
[[ "$op" == fetch ]] || { echo "{\"state\":\"enrolled\",\"recipients\":[],$who}"; exit 0; }
[[ "$mode" != stale ]] || { echo "spool: hub refused: stale_key (re-seal pending)" >&2; exit 1; }
mkdir -p "$d/.claude"; cp "$T/fleet/.credentials.json" "$d/.claude/"; jq -c 'del(.projects)' "$T/fleet/.claude.json" >"$d/.claude.json"
echo "{\"kind\":\"claude\",$who,\"expires_at\":\"2030-01-01T00:00:00Z\",\"published_at\":\"2026-12-13T00:00:00Z\"}"
C
chmod +x "$H/.local/bin/"*
mkdir -p "$T"/{fleet,sys,npm} "$T/decoy/.claude" "$T/decoy/.local/bin"
login "$T/decoy" u-decoy decoy 1950000000000; mv "$T/decoy/.credentials.json" "$T/decoy/.claude/"; cp "$H/.local/bin/claude" "$T/decoy/.local/bin/"
decoy() { find "$T/decoy" -type f -exec sha256sum {} + | sort; }
decoy0="$(decoy)"
second() { login "$T/fleet" u-fleet2 fleet-second 1950000000000; echo 4 >"$T/gen"; }
second_in() { grep -q fleet-second "$CRED" && jq -e '.oauthAccount.accountUuid == "u-fleet2" and .projects.p == 1' "$H/.claude.json" >/dev/null; }
YQ="$(type -P yq)"; ln -s "$YQ" "$H/.local/bin/yq"
printf '#!/bin/bash\n[[ " $* " != *" -o "* ]] || { echo "jq: Unknown option -o" >&2; exit 1; }\nexec "%s" "$@"\n' "$YQ" >"$T/sys/yq"; chmod +x "$T/sys/yq"
fresh() { find "$H" -mindepth 1 -maxdepth 1 ! -name .spool ! -name .local -exec rm -rf {} +; find "$AR" -mindepth 1 -maxdepth 1 ! -name src -exec rm -rf {} +
  rm -f "$T"/{cron,systemd,proof-fails}; mkdir -p "$H/.claude"; echo ok >"$T/mode"; login "$T/fleet" u-fleet fleet 1900000000000; echo 3 >"$T/gen"; echo '0 1 * * * keep-me' >"$T/cron"
  printf "export SPOOL_HUB_URL='https://hub.example.com'\nexport SPOOL_TENANT='t9'\nexport SPOOL_BOX_ID='box-m'\nexport SPOOL_ROOT=\"\$HOME/.spool/root\"\n" >"$H/.spool/env"; }
run() { out="$(bash "$M" "$@" 2>&1 <<<"${ANSWER-yes}")"; rc=$?; printf '%s\n' "$out" >>"$T/all.out"; }
fleet_in() { grep -q fleet "$CRED" 2>/dev/null; }
lines() { grep -c 'spool-login$' "$T/cron" 2>/dev/null; }
check() { if eval "$2"; then pass "$1"; else fail "$1: rc=$rc out=$out"; fi; }

fresh; run
check "1. no login here: the fleet's lands, 600, without a renewal token, one crontab line" \
  '[[ $rc == 0 && "$(stat -c %a "$CRED")" == 600 && "$(lines)" == 1 ]] && fleet_in && ! grep -qi refreshToken "$CRED" && grep -q keep-me "$T/cron" && grep -q "box=box-m root=$H/.spool/root" "$T/hub.log"'
ANSWER="" run
check "1. a second run: no question, the login stays, still one line" '[[ $rc == 0 && "$(lines)" == 1 ]] && fleet_in && ! ls "$CRED".own-* 2>/dev/null'

fresh; own u-member dead 1600000000000; run
check "2. a dead login of another account is set aside, the fleet's lands" '[[ $rc == 0 && "$(lines)" == 1 ]] && fleet_in && grep -q dead "$CRED".own-* && jq -e ".projects.p == 1 and .oauthAccount.accountUuid == \"u-fleet\"" "$H/.claude.json" >/dev/null'
run off
check "8. off: login, copies, settings, line gone; the old login and account back" '[[ $rc == 0 && "$(lines)" == 0 && ! -e "$AR/box.env" ]] && grep -q dead "$CRED" && grep -q keep-me "$T/cron" && ! grep -rlq fleet "$H/.claude" && grep -q u-member "$H/.claude.json" && ! ls "$H"/.claude.json.* 2>/dev/null'

fresh; own u-member live 1950000000000; s="$(cat "$CRED" "$H/.claude.json" | sha256sum)"; run
check "3. a live login of another account: refused, exit 2, untouched, no timer" '[[ $rc == 2 && "$out" == *REFUSED* && "$(lines)" == 0 && "$s" == "$(cat "$CRED" "$H/.claude.json" | sha256sum)" ]]'
fresh; run; own u-member live 1600000000000; second; AUTH_REPLICA_FORCE=1 run tick
check "3. the member signed in again: a tick refuses, the login stays" '[[ $rc == 2 && "$out" == *REFUSED* ]] && grep -q live "$CRED"'
run off
check "8. off keeps a login the member made since" '[[ $rc == 0 && "$(lines)" == 0 ]] && grep -q live "$CRED" && grep -q u-member "$H/.claude.json"'

fresh; own u-member dead 1600000000000; echo untrusted >"$T/mode"; run
check "4. untrusted: exit 0, nothing written, the old login stays" '[[ $rc == 0 && "$out" == *"not trusted"* && "$(lines)" == 0 && ! -e "$AR/box.env" ]] && grep -q dead "$CRED"'
fresh; : >"$T/hub.log"; ANSWER=no run
check "4. the question says whose login, who works with it and reads it, the shared limit, the 5 minutes, the way back" \
  '[[ "$out" == *"not your own account"*"agents on this computer work with it"*"administrator, can read and use"*"weekly limit is shared"*"every 5 minutes"*"$M off"*"Type yes"* ]]'
check "4. no yes: exit 2, the hub is not asked" '[[ $rc == 2 && ! -s "$T/hub.log" && ! -e "$CRED" && "$(lines)" == 0 ]]'

fresh; own u-member dead 1600000000000; : >"$T/proof-fails"; run
check "5. a failed proof: the old login and account back, exit 1, no timer" '[[ $rc == 1 && "$(lines)" == 0 ]] && grep -q dead "$CRED" && grep -q u-member "$H/.claude.json" && ! ls "$CRED".own-* 2>/dev/null'

: >"$T/hub.log"; run auth-replica publish --kind claude --dir "$H"
check "6. publish is refused before the spool runs" '[[ $rc == 2 && "$out" == *"never sends one"* && ! -s "$T/hub.log" ]]'

fresh; echo stale >"$T/mode"; run; r1=$rc; n1="$(lines)"; e1="$([[ -e "$CRED" ]] && echo yes)"; echo ok >"$T/mode"; run tick
check "7. stale_key: exit 0 and the timer on; the next tick installs it" '[[ $r1$n1$rc == 010 && -z "$e1" ]] && fleet_in'

fresh; : >"$T/systemd"; run
check "9. a systemd user session: the user timer, no crontab line" '[[ $rc == 0 && "$(lines)" == 0 ]] && grep -q "enable --now spool-login.timer" "$T/systemd" && grep -qF "\"$M\" tick" "$H/.config/systemd/user/spool-login.service"'
run off
check "9. off removes the user timer" '[[ $rc == 0 ]] && grep -q "disable --now spool-login.timer" "$T/systemd" && ! ls "$H/.config/systemd/user/"spool-login.* 2>/dev/null'

mine() { jq -c "$1" "$CRED" >"$T/c" && cat "$T/c" >"$CRED"; } # claude rewrote the file
fresh; own u-member dead 1600000000000; run; second; run tick
check "11. the fleet's newer sign-in of another account lands at the next tick" '[[ $rc == 0 && "$out" == *"switching the account"* ]] && second_in && ! grep -qi refreshToken "$CRED"'
fresh; own u-member dead 1600000000000; run; mine ".claudeAiOauth.accessToken = \"dead\" | .claudeAiOauth.expiresAt = 0"; second; run
check "11. the first one expired and claude rewrote it: the paste installs the newer one" '[[ $rc == 0 ]] && second_in'
fresh; run; mine ".claudeAiOauth.accessToken = \"dead\" | .claudeAiOauth.expiresAt = 0"; run tick
check "11. expired, the same account: a normal tick installs the hub's" '[[ $rc == 0 ]] && fleet_in'

C="$SRC/csi-spl-orc/src/bash/scripts/auth-replicator-cron.sh"; cp "$C" "$T/cron.sh"; sed -i "s|^PATH=\"|&$T/sys:|" "$C"
fresh; run; r1=$rc; e1="$(fleet_in && echo in)"; second; PATH=/usr/bin:/bin run tick
check "12. a yq without -o in the system PATH: setup and the timer's tick install" '[[ $r1$e1$rc == 0in0 ]] && grep -q "$T/sys:/usr/local/sbin" "$C" && grep -q fleet-second "$CRED"'
cp "$T/cron.sh" "$C"

mv "$H/.local/bin/claude" "$T/npm/claude"
fresh; own u-member dead 1600000000000; PATH="$T/npm:$PATH" run; r1=$rc; e1="$(fleet_in && grep -q dead "$CRED".own-* && echo in)"; second; PATH=/usr/bin:/bin run tick
check "13. claude from npm: the dead login is set aside, the fleet's lands, a tick proves the next" '[[ $r1$e1$rc == 0in0 ]] && second_in'
fresh; own u-member live 1950000000000; s="$(cat "$CRED" "$H/.claude.json" | sha256sum)"; PATH="$T/npm:$PATH" run
check "13. claude from npm: a live login of another account is refused, untouched" '[[ $rc == 2 && "$out" == *REFUSED* && "$(lines)" == 0 && "$s" == "$(cat "$CRED" "$H/.claude.json" | sha256sum)" ]]'
mv "$T/npm/claude" "$H/.local/bin/claude"

fresh; run; echo revoked >"$T/mode"; AUTH_REPLICA_FORCE=1 run tick
check "15. revoked later: a tick exits 0, one line, the login stays" '[[ $rc == 0 && "$out" == *"answers revoked"* ]] && fleet_in'
fresh; echo silent >"$T/mode"; run
check "15. the hub is silent: exit 1, nothing installed" '[[ $rc == 1 && "$out" == *"did not answer"* && ! -e "$CRED" && ! -e "$AR/box.env" && "$(lines)" == 0 ]]'
fresh; run; rm "$CRED" "$H/.claude.json"; run
check "15. signed out, the line pasted again: installed at once" '[[ $rc == 0 ]] && fleet_in'

check "14. the decoy home is as it was, and no claude ran in it" '[[ "$decoy0" == "$(decoy)" ]] && grep -qx "$H" "$T/probed" && ! grep -qF "$T/decoy" "$T/probed"'
check "10. no sudo, no publish, no byte of a login in any output or log" '[[ ! -e "$T/sudo.log" ]] && ! grep -rq "$SECRET" "$T/all.out" "$H/var" "$AR/var" "$AR/replicator.log" "$T/hub.log" 2>/dev/null && ! grep -q "auth-replica publish" "$T/hub.log"'

echo; ((fails == 0)) && echo "auth-replica-member.tst.sh: all passed" || { echo "auth-replica-member.tst.sh: $fails failed"; exit 1; }
