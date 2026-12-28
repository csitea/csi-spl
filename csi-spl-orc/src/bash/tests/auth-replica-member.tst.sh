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
# never the real home of the user that runs this test
getent() { echo "x:x:1:1::$H:/bin/bash"; }
export H; export -f sudo crontab systemctl getent

login() { # <file> <account> <token word> <expiry ms>
  jq -nc --arg t "$SECRET-$3" --argjson e "$4" '{claudeAiOauth:{accessToken:$t,refreshToken:($t+"-renewal"),refreshTokenExpiresAt:1,expiresAt:$e}}' >"$1/.credentials.json"
  jq -nc --arg u "$2" '{oauthAccount:{accountUuid:$u},hasCompletedOnboarding:true,projects:{p:1}}' >"$1/.claude.json"; }
own() { login "$H/.claude" "$1" "$2" "$3"; mv "$H/.claude/.claude.json" "$H/.claude.json"; chmod 600 "$CRED"; }
cat >"$H/.local/bin/claude" <<'C'
#!/usr/bin/env bash
if [[ -e "$T/proof-fails" ]] && grep -q fleet "$HOME/.claude/.credentials.json"; then echo boom; exit 1; fi
if grep -q dead "$HOME/.claude/.credentials.json" 2>/dev/null; then echo "OAuth token has expired"; exit 1; fi
echo ok
C
cat >"$H/.local/bin/spool" <<'C'
#!/usr/bin/env bash
echo "$* box=$SPOOL_BOX_ID root=$SPOOL_ROOT" >>"$T/hub.log"
mode="$(cat "$T/mode")"; while (($#)); do [[ "$1" == auth-replica ]] && op="$2"; [[ "$1" == --dir ]] && d="$2"; shift; done
[[ "$mode" != untrusted ]] || { echo "spool: hub refused: untrusted (no)" >&2; exit 1; }
[[ "$op" == fetch ]] || { echo '{"state":"enrolled","recipients":[]}'; exit 0; }
[[ "$mode" != stale ]] || { echo "spool: hub refused: stale_key (re-seal pending)" >&2; exit 1; }
mkdir -p "$d/.claude"; cp "$T/fleet/.credentials.json" "$d/.claude/"; jq -c 'del(.projects)' "$T/fleet/.claude.json" >"$d/.claude.json"
printf '{"kind":"claude","account_label":"acct-%s","expires_at":"2030-01-01T00:00:00Z","published_at":"2026-12-13T00:00:00Z","signin_gen":3}\n' "$(printf u-fleet | sha256sum | cut -c1-8)"
C
chmod +x "$H/.local/bin/"*
mkdir "$T/fleet"; login "$T/fleet" u-fleet fleet 1900000000000
fresh() { find "$H" -mindepth 1 -maxdepth 1 ! -name .spool ! -name .local -exec rm -rf {} +; find "$AR" -mindepth 1 -maxdepth 1 ! -name src -exec rm -rf {} +
  rm -f "$T"/{cron,systemd,proof-fails}; mkdir -p "$H/.claude"; echo ok >"$T/mode"; echo '0 1 * * * keep-me' >"$T/cron"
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
fresh; run; own u-member live 1600000000000; AUTH_REPLICA_FORCE=1 run tick
check "3. the member signed in again: a tick refuses, the login stays" '[[ $rc == 2 && "$out" == *REFUSED* ]] && grep -q live "$CRED"'
run off
check "8. off keeps a login the member made since" '[[ $rc == 0 && "$(lines)" == 0 ]] && grep -q live "$CRED" && grep -q u-member "$H/.claude.json"'

fresh; own u-member dead 1600000000000; echo untrusted >"$T/mode"; run
check "4. untrusted: exit 0, nothing written, the old login stays" '[[ $rc == 0 && "$out" == *"not trusted"* && "$(lines)" == 0 && ! -e "$AR/box.env" ]] && grep -q dead "$CRED"'
fresh; : >"$T/hub.log"; ANSWER=no run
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

check "10. no sudo, no publish, no byte of a login in any output or log" '[[ ! -e "$T/sudo.log" ]] && ! grep -rq "$SECRET" "$T/all.out" "$H/var" "$AR/var" "$AR/replicator.log" "$T/hub.log" 2>/dev/null && ! grep -q "auth-replica publish" "$T/hub.log"'

echo; ((fails == 0)) && echo "auth-replica-member.tst.sh: all passed" || { echo "auth-replica-member.tst.sh: $fails failed"; exit 1; }
