#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the drill of SPL-8393 (spec 058 "Claude account moves" section 5):
# a pane that sits on a cancelled login is found and gets the current one with
# no click. Made-up logins, a stub hub and fixture panes in the test's own temp
# dir; never a real login, never a live pane. The box holds account u-a's
# login, cancelled; the hub holds the newer sign-in of u-b, both trusted. One
# real tick of do_spl_auth_replicator does all of it: the real cred sync
# installs u-b's login, the real do_spl_auth_replica_resume stops the pane and
# restores its session (the kill, the restore and tmux are stubs). The resumed
# pane plays Claude Code: it reads the box's own .claude.json and shows the
# "belongs to another account" dialog unless approvedAccountMoves holds u-a>u-b.
#   1. before: the pane is on the cancelled login (the seat is found stuck)
#   2. the moves approved (do_spl_claude_account_moves DRY_RUN=0 on the
#      fixture): the pane works on u-b's login, its own session, no key sent
#   3. not approved: the dialog shows and the resume answers it in code
#   4. RED controls: no replicator tick, the pane stays on the cancelled login;
#      not approved and nobody answering, the pane stays on the dialog
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
for b in yq jq; do command -v "$b" >/dev/null || { echo "SKIP: no $b"; exit 0; }; done
export IN_ORC_RUN="spl-auth-replicator spl-auth-replica-publish spl-auth-replica-resume spl-agent-login-check spl-agent-cred-sync spl-claude-account-moves"

SECRET="fake-oauth-token-$$"; ME="$(id -un)"; CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
H="$T/home"; S="$T/src"; OLD=1950000000000; NEW=1990000000000
A="$(printf u-a | sha256sum | cut -c1-8)"; B="$(printf u-b | sha256sum | cut -c1-8)"
mkdir -p "$T/bin"
printf 'claude_trusted_accounts:\n  - u-a@example.com\n  - u-b@example.com\n' >"$T/overlay.yaml"
printf 'history\n────────────────\n❯ \n────────────────\n  ? for shortcuts\n' >"$T/box"

# login <home> <expiresAt ms> <account>
login() {
  mkdir -p "$1/.claude"
  printf '{"claudeAiOauth":{"accessToken":"%s-%s","refreshToken":"made-up","expiresAt":%s}}\n' "$SECRET" "$3" "$2" >"$1/.claude/.credentials.json"
  jq -n --arg a "$3" '{oauthAccount: {accountUuid: $a, emailAddress: "\($a)@example.com"}, hasCompletedOnboarding: true,
    knownAccounts: ({"u-a": "o-a", "u-b": "o-b"} | with_entries(.value as $o | .value = {emailAddress: "\(.key)@example.com", organizations: {($o): {}}}))}' >"$1/.claude.json"
  chmod 600 "$1/.claude/.credentials.json" "$1/.claude.json"
}
cat >"$T/bin/hub" <<'E'
#!/usr/bin/env bash
op="$2"; dir=""; while (($#)); do [[ "$1" == --dir ]] && dir="$2"; shift; done
case "$op" in
  enroll) echo '{"state":"unchanged"}' ;;
  fetch) mkdir -p "$dir/.claude"; cp "$S/.claude/.credentials.json" "$dir/.claude/"; jq -c '{oauthAccount, hasCompletedOnboarding}' "$S/.claude.json" >"$dir/.claude.json"
    echo "{\"kind\":\"claude\",\"account_label\":\"acct-$B\",\"expires_at\":\"2033-01-01T00:00:00Z\",\"published_at\":\"2026-12-18T00:00:00Z\",\"signin_gen\":2,\"signed_in_at\":\"2026-12-18T00:00:00Z\"}" ;;
esac
E
cat >"$T/bin/cred" <<E
#!/usr/bin/env bash
LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=$H LOGIN_SUDO= exec bash $PROJ_ROOT/src/bash/scripts/agent-login-cred.sh "\$@"
E
# the restore: the pane comes back in %12 and plays Claude Code's own check
cat >"$T/bin/restore" <<'E'
#!/usr/bin/env bash
i="$IDENTITY_RESTORE_IDS"; now="$(jq -r .oauthAccount.accountUuid "$H/.claude.json")"
echo "restore $i sid=$(jq -r .session_id "$T/spool/agents/$i.json") login=$now" >>"$T/calls"
if [[ "$now" == u-a ]] || jq -e --arg k "login:u-a:o-a>login:$now:o-${now#u-}" '.approvedAccountMoves[$k] == true' "$H/.claude.json" >/dev/null; then cp "$T/box" "$T/pane12"
else printf "  This session belongs to another account\n  Started as    %s\n  Logged in as  %s\n  ❯ Exit Claude Code\n    Change login\n    Copy to %s and continue\n    Continue, and don't ask again for %s → %s\n  enter to confirm · esc to exit\n" \
  u-a@example.com "$now@example.com" "$now@example.com" u-a@example.com "$now@example.com" >"$T/pane12"; fi
echo ok >"$T/turn"; echo "STARTED $i: claude session s in /w [%12]"
E
cat >"$T/bin/keys" <<'E'
#!/usr/bin/env bash
echo "key $2" >>"$T/calls"
if [[ "$2" == Enter ]]; then cp "$T/box" "$T/pane12"; exit; fi
awk '{ l[NR] = $0 } /^  ❯ /{ c = NR } END { sub(/❯/, " ", l[c]); sub(/^   /, "  ❯", l[c + 1]); for (i = 1; i <= NR; i++) print l[i] }' "$T/pane12" >"$T/p.n" && mv "$T/p.n" "$T/pane12"
E
printf '#!/bin/sh\ncat "$T/pane12"\n' >"$T/bin/capture"
printf '#!/bin/sh\ncat "$T/turn"\n' >"$T/bin/turn"
printf '#!/bin/sh\necho "kill $*" >>"$T/calls"\n' >"$T/bin/kill"
printf '#!/bin/sh\necho "send" >>"$T/calls"\n' >"$T/bin/send"
chmod +x "$T/bin/"*
export T H S B

orc() { local sn="$1"; shift
  SNIPPET="$sn" in_orc SPL_PRIVATE_CNF="$T/overlay.yaml" SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box1 SPOOL_AGENT_USER="$ME" \
    AUTH_REPLICA_HUB_CMD="$T/bin/hub" AUTH_REPLICA_STATE_DIR="$T/st" AUTH_REPLICA_TMP="$T/shm" AUTH_REPLICA_CNF="$CNF" AUTH_REPLICA_CRED_CMD="$T/bin/cred" \
    AUTH_REPLICA_CHECKER_CMD="false #" CRED_HOME="$H" CRED_AGENT_HOME="$H" CRED_SUDO= CRED_SYNC_CNF="$CNF" CLAUDE_MOVES_CNF="$CNF" CLAUDE_MOVES_FILES="$H/.claude.json" \
    LOGIN_STATE_DIR="$T/lc" LOGIN_AGENTS_CMD="echo c-702 999999702 %12" LOGIN_CAPTURE_CMD="$T/bin/capture" LOGIN_TURN_CMD="$T/bin/turn" LOGIN_KILL_CMD="$T/bin/kill" \
    LOGIN_RESTORE_CMD="$T/bin/restore" LOGIN_AGENT_HOME="$H" LOGIN_SEND="$T/bin/send" LOGIN_ALERT_TO=c-001 LOGIN_FROM=c-009 \
    AUTH_REPLICA_KEYS_CMD="$T/bin/keys" AUTH_REPLICA_READY_WAIT=3 START_CHECK_POLL=0.1 DRY_RUN=0 "$@" 2>&1; }
setup() {
  rm -rf "$H" "$S" "$T/spool" "$T/st" "$T/shm" "$T/lc" "$T/calls"
  mkdir -p "$H/.local/bin" "$T/st" "$T/shm" "$T/lc" "$T/spool/agents" "$T/wt"; : >"$T/calls"; : >"$T/spool/box.env"
  login "$H" "$OLD" u-a; login "$S" "$NEW" u-b
  printf '#!/bin/sh\necho ok\n' >"$H/.local/bin/claude"; chmod +x "$H/.local/bin/claude"
  printf '%s acct-%s 1 0 renewal\n' "$(sha256sum "$H/.claude/.credentials.json" | cut -c1-12)" "$A" >"$T/st/login.state"
  local slug; slug="$(printf '%s' "$T/wt" | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$H/.claude/projects/$slug"; : >"$H/.claude/projects/$slug/s-702.jsonl"
  printf '{\n "id": "c-702",\n "kind": "claude",\n "session_id": "s-702",\n "worktree": "%s"\n}\n' "$T/wt" >"$T/spool/agents/c-702.json"
  printf 'old text\nLogin expired · Please run /login\n' >"$T/pane12"; echo error >"$T/turn"
}
now_on() { jq -r .oauthAccount.accountUuid "$H/.claude.json"; }
healed() { cmp -s "$T/box" "$T/pane12" && [[ "$(now_on)" == u-b ]] && cmp -s "$S/.claude/.credentials.json" "$H/.claude/.credentials.json" &&
  [[ "$(grep -c '^restore' "$T/calls")" == 1 ]] && grep -qx 'restore c-702 sid=s-702 login=u-b' "$T/calls" && ! grep -q '^send' "$T/calls"; }

# 1
setup; o="$(orc do_spl_auth_replica_resume DRY_RUN=1)"; ALL="$o"
[[ "$o" == *"seats=1 stuck=1 "* && ! -s "$T/calls" ]] && pass "1 the pane on the cancelled login is found: stuck=1" || { fail "1 found"; echo "$o"; }
# 2
m="$(orc do_spl_claude_account_moves)"; o="$(orc do_spl_auth_replicator)"; rc=$?; ALL+="$m$o"
[[ $rc == 0 && "$m" == *"add=2 wrote=1"* ]] && healed && ! grep -q '^key' "$T/calls" &&
  pass "2 moves approved: one tick, the pane works on the current login in its own session, no click and no key" || { fail "2 approved rc=$rc"; echo "$m"; echo "$o"; cat "$T/calls" "$T/pane12"; }
# 3
setup; o="$(orc do_spl_auth_replicator)"; rc=$?; ALL+="$o"
[[ $rc == 0 ]] && healed && [[ "$(grep '^key' "$T/calls" | tr '\n' '|')" == "key Down|key Down|key Down|key Enter|" ]] &&
  pass "3 moves not approved: the dialog shows, the resume answers it in code, no click" || { fail "3 not approved rc=$rc"; echo "$o"; cat "$T/calls" "$T/pane12"; }
# 4
setup; orc do_spl_claude_account_moves >/dev/null
healed && fail "4 RED: healed with no replicator tick" || { grep -q 'run /login' "$T/pane12" && pass "4 RED control: no replicator tick, the pane stays on the cancelled login" || fail "4 RED: pane changed"; }
setup; o="$(orc '_arr_account() { return 1; }; do_spl_auth_replicator')"; ALL+="$o"
healed && fail "4 RED: healed with nobody answering" || { grep -q 'belongs to another account' "$T/pane12" && [[ "$(now_on)" == u-b ]] &&
  pass "4 RED control: not approved and not answered, the pane stays on the dialog" || { fail "4 RED dialog"; echo "$o"; }; }
grep -qE "$SECRET|@example" <<<"$ALL" && fail "5 a token or an address in the output" || pass "5 no token and no address in any output"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAIL"; exit 1; }
