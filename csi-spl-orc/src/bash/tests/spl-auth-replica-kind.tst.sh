#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the Auth Replicator's kind comes from the registry (SPL-8932, spec
# 058 auth-replicator.md section 6), on a temp tree, a stub hub and FAKE
# logins. The fake kind `zed` is one cnf entry plus its proof command.
#   1. publish: recipients and publish carry --kind zed, its own file, its
#      expiry (an ISO time) and the label of a kind with no account key; its
#      proof command ran, no Claude file is read or sent
#   2. enroll and fetch carry --kind zed, and the sync gets zed as its vendor
#   3. the hub-newer check (_arn_hub_newer) asks for zed
#   4. claude, named or as the one kind on: every hub call says claude, and
#      the login helper gets its slot ops with LOGIN_KIND=claude, as before
#   5. refused, exit 2, no hub call: an unknown kind, a kind switched off, a
#      malformed token, no kind on, two on and none named; two on and one
#      named runs that one
#   6. the repo's cnf switches exactly claude on
#   7. a zed with no login, or whose proof fails, publishes nothing
#   8. an account that cannot be read is no "kind with no account": yq killed
#      on it, or claude's key missing, empty or null = exit 1, no publish call;
#      the next healthy tick sends both files. RED on dafb269441: published
#      with one file
#   9. install (SPL-10220): a box that does not renew drops the renewal token the
#      kind's entry names (strip_refresh), nothing of a kind that names none;
#      a claude entry that names none is refused, nothing installed
#  10. after an install: a kind with no resume: true gets no checker, no resume
#      and no parked look, also with a resume pending; claude gets its resume;
#      the resume action by itself does nothing for such a kind
#  11. trust and revoke audit the resolved kind; two on and none named: refused
#  12. the cron scripts: an argument names the kind, a line without one (as
#      installed before SPL-10220) names none and still runs the GitHub tick
#  13. the trusted accounts are the section the kind's entry names, else none
#   CONTROL (red): on master before SPL-10220 cases 5, 9, 10, 11, 12 and 13
#   fail; on master before SPL-8932 cases 1, 2, 3, 5, 6 and the last
#   of 7 fail: every call says claude, whatever the registry switches on
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-auth-replicator spl-auth-replica-publish spl-auth-replica-resume spl-auth-replica-trust spl-agent-login-check spl-agent-identity-restore"

ME="$(id -un)"; HH="$T/home"; HLOG="$T/hub.log"; export T HLOG
SECRET="fake-token-$$"
ZLAB="acct-$(printf zed | sha256sum | cut -c1-8)"
mkdir -p "$HH/.local/bin" "$HH/.zed" "$HH/.claude" "$T/shm" "$T/spool"; : >"$T/spool/box.env"
printf '{"tok":"%s","until":"2030-01-01T00:00:00Z"}\n' "$SECRET" >"$HH/.zed/login.json"
printf '{"claudeAiOauth":{"accessToken":"%s-c","refreshToken":"made-up","expiresAt":1900000000123}}\n' "$SECRET" >"$HH/.claude/.credentials.json"
printf '{"oauthAccount":{"accountUuid":"u-1"}}\n' >"$HH/.claude.json"
for b in zed claude; do printf '#!/bin/bash\necho "%s $*" >>%q\necho "${FAKE_PROOF_OUT:-ok}"\n' "$b" "$T/proof.log" >"$HH/.local/bin/$b"; chmod +x "$HH/.local/bin/$b"; done

cat >"$T/hub" <<'H'
#!/usr/bin/env bash
echo "$*" >>"$HLOG"
op="$2"; dir=""; kind=""; while (($#)); do case "$1" in --dir) dir="$2" ;; --kind) kind="$2" ;; esac; shift; done
case "$op" in
  enroll) echo '{"state":"unchanged"}' ;;
  recipients) echo "{\"kind\":\"$kind\",\"recipients\":[{\"box\":\"far-box\",\"recipient\":\"age1x\"}],\"sealed_to\":null}" ;;
  publish) rm -rf "$T/pub"; cp -a "$dir" "$T/pub"; echo '{"state":"published","sealed_to":["far-box"],"published_at":"2026-12-30T00:00:00Z"}' ;;
  fetch) mkdir -p "$dir/.zed"; cp "$T/home/.zed/login.json" "$dir/.zed/"
    echo '{"account_label":"acct-00000000","expires_at":"2030-01-01T00:00:00Z","published_at":"2026-12-30T00:00:00Z"}' ;;
esac
H
printf '#!/usr/bin/env bash\necho "kind=${LOGIN_KIND:-} $*" >>%q\nLOGIN_AGENT_HOME=%q LOGIN_SUDO= exec bash %q "$@"\n' \
  "$T/cred.log" "$HH" "$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh" >"$T/cred"
printf '#!/usr/bin/env bash\necho "vendor=$CRED_VENDOR" >>%q\n[[ -z "${SYNC_OK:-}" ]] || { cp "${CRED_PEERS#*=}/.zed/login.json" "$T/got.json"; [[ "$SYNC_OK" != 2 ]] || cp "$T/new.json" "$T/home/.zed/login.json"; exit 0; }\nexit 1\n' "$T/sync.log" >"$T/sync"
chmod +x "$T/hub" "$T/cred" "$T/sync"

# cnf <file> <claude on> <zed on>: a registry of the two kinds
cnf() { cat >"$1" <<Y
env:
  box:
    agent_cred_sync:
      claude:
        main: {files: [.claude/.credentials.json], expiry: .claudeAiOauth.expiresAt, account: .claude.json, proof: claude, helper_ops: slot, strip_refresh: [.claudeAiOauth.refreshToken], resume: true, trusted: claude_trusted_accounts, replicate: $2}
      zed:
        main: {files: [.zed/login.json], expiry: .until, proof: zed, replicate: $3}
Y
}
cnf "$T/c.yaml" true false; cnf "$T/z.yaml" false true; cnf "$T/both.yaml" true true; cnf "$T/off.yaml" false false
reset() { rm -rf "$T/st" "$T/pub"; mkdir -p "$T/st"; : >"$HLOG"; : >"$T/cred.log"; : >"$T/sync.log"; : >"$T/proof.log"; }
run() { local f="$1" c="$2"; shift 2
  SNIPPET="$f" in_orc SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box-a SPOOL_AGENT_USER="$ME" AUTH_REPLICA_CNF="$T/$c.yaml" \
    AUTH_REPLICA_HUB_CMD="$T/hub" AUTH_REPLICA_CRED_CMD="$T/cred" AUTH_REPLICA_SYNC_CMD="$T/sync" AUTH_REPLICA_STATE_DIR="$T/st" AUTH_REPLICA_TMP="$T/shm" \
    AUTH_REPLICA_RESUME_CMD=true LOGIN_STATE_DIR="$T/lc" DRY_RUN=0 "$@" 2>&1; }
kinds() { grep -oE -- '--kind [^ ]+' "$HLOG" | sort -u | paste -sd,; }
ALL=""

# 1
reset; o="$(run do_spl_auth_replica_publish z)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"published $ZLAB"* && "$(kinds)" == "--kind zed" ]] && grep -q "^auth-replica publish --kind zed .*--account $ZLAB --expires-at 1893456000000" "$HLOG" \
  && cmp -s "$HH/.zed/login.json" "$T/pub/.zed/login.json" && [[ "$(cd "$T/pub" && find . -type f)" == ./.zed/login.json && -z "$(ls -A "$T/shm")" ]] \
  && grep -q '^zed -p ' "$T/proof.log" && ! grep -q claude "$T/cred.log" "$T/proof.log" \
  && pass "1 publish carries the fake kind, its file, expiry and label, after its own proof" || { fail "1 publish rc=$rc"; echo "$o"; cat "$HLOG" "$T/cred.log"; }

# 2
reset; o="$(run do_spl_auth_replicator z)"; ALL+="$o"
[[ "$(cut -d' ' -f2-4 "$HLOG" | paste -sd,)" == "enroll --kind zed,fetch --kind zed" && "$(cat "$T/sync.log")" == vendor=zed && -z "$(ls -A "$T/shm")" ]] \
  && pass "2 enroll and fetch carry the fake kind, the sync gets it as its vendor" || { fail "2 enroll and fetch"; echo "$o"; cat "$HLOG" "$T/sync.log"; }

# 3
reset; run "_arn_hub_newer $T/st $ME" z >/dev/null
[[ "$(kinds)" == "--kind zed" ]] && pass "3 the hub-newer check asks for the fake kind" || { fail "3 hub newer"; cat "$HLOG"; }

# 4
bad=0
for k in "" claude; do
  reset; o="$(run do_spl_auth_replica_publish c AUTH_REPLICA_KIND="$k")"; rc=$?; o2="$(run do_spl_auth_replicator c AUTH_REPLICA_KIND="$k")"; ALL+="$o$o2"
  [[ $rc == 0 && "$(kinds)" == "--kind claude" && "$(cat "$T/sync.log")" == vendor=claude ]] && grep -q -- '--expires-at 1900000000123' "$HLOG" \
    && grep -qx 'kind=claude stat' "$T/cred.log" && grep -qx 'kind=claude acct' "$T/cred.log" && grep -qx 'kind=claude probe' "$T/cred.log" \
    && ! grep -qE ' (fstat|facct|fprobe) ' "$T/cred.log" || { bad=1; echo "$o"; echo "$o2"; cat "$HLOG" "$T/cred.log"; }
done
((bad == 0)) && pass "4 claude alone: every hub call, the helper's slot ops and the expiry in ms as before" || fail "4 claude"

# 5: <cnf> <AUTH_REPLICA_KIND> <the message>
bad=0
while IFS='|' read -r c k want; do
  for f in do_spl_auth_replica_publish do_spl_auth_replicator do_spl_auth_replica_resume; do
    reset; o="$(run "$f" "$c" AUTH_REPLICA_KIND="$k")"; rc=$?; ALL+="$o"
    [[ $rc == 2 && "$o" == *"FATAL $want"* && ! -s "$HLOG" && ! -s "$T/cred.log" ]] || { bad=1; echo "  $f $c '$k' rc=$rc: $o"; }
  done
done <<'R'
c|nope|kind 'nope' is not in the registry
c|zed|kind 'zed' is switched off
c|claude-x|kind 'claude-x' is not in the registry
c|clau|kind 'clau' is not in the registry
c|Zed!|no kind to replicate
off||no kind to replicate
both||more than one kind is switched on
gone||the cnf could not be read
R
((bad == 0)) && pass "5 unknown, switched off, malformed, none on, two on: refused, exit 2, no hub call" || fail "5 refusals"
reset; o="$(run do_spl_auth_replica_publish both AUTH_REPLICA_KIND=zed)"; ALL+="$o"
[[ "$o" == *"published $ZLAB"* && "$(kinds)" == "--kind zed" ]] && pass "5 two on, one named: that one" || { fail "5 named"; echo "$o"; }

# 6
on="$(yq -r '.env.box.agent_cred_sync | to_entries | .[] | select(.value.main.replicate == true) | .key' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" | paste -sd,)"
[[ "$on" == claude ]] && pass "6 the repo's cnf switches claude on, and only claude" || fail "6 cnf kinds '$on'"

# 7
reset; o="$(run do_spl_auth_replica_publish z FAKE_PROOF_OUT='please run /login')"; rc=$?; ALL+="$o"
[[ $rc == 1 && "$o" == *"REFUSED the login here does not probe ok (expired)"* ]] && ! grep -q ' publish ' "$HLOG" && pass "7 a failed proof of the fake kind publishes nothing" || { fail "7 proof rc=$rc"; echo "$o"; }
reset; rm "$HH/.zed/login.json"; o="$(run do_spl_auth_replica_publish z)"; rc=$?
[[ $rc == 0 && "$o" == *"nothing to publish: no Zed login"* && ! -s "$HLOG" ]] && pass "7 no login of the fake kind: nothing sent" || { fail "7 no login rc=$rc"; echo "$o"; }
# 8: a yq that is killed whenever the account is read
mkdir -p "$T/yqbin"
printf '#!/bin/bash\n[[ "$*" != *.account* ]] || exit 137\nexec %q "$@"\n' "$(command -v yq)" >"$T/yqbin/yq"; chmod +x "$T/yqbin/yq"
printf '{"tok":"%s","until":"2030-01-01T00:00:00Z"}\n' "$SECRET" >"$HH/.zed/login.json"
sed 's/until, proof: zed/until, account: .zed.json, proof: zed/' "$T/z.yaml" >"$T/zacct.yaml"
sed 's/ account: .claude.json,//' "$T/c.yaml" >"$T/a-missing.yaml"
sed 's/account: .claude.json/account: ""/' "$T/c.yaml" >"$T/a-empty.yaml"
sed 's/account: .claude.json/account: null/' "$T/c.yaml" >"$T/a-null.yaml"
bad=0
for c in c a-missing a-empty a-null; do
  reset; p="$T/stub:$PATH"; [[ "$c" != c ]] || p="$T/yqbin:$p"
  o="$(run do_spl_auth_replica_publish "$c" PATH="$p")"; rc=$?; ALL+="$o"
  [[ $rc == 1 && "$o" == *"FATAL "*"env.box.agent_cred_sync.claude.main"*": nothing published"* && ! -e "$T/pub" && -z "$(ls -A "$T/shm")" ]] && ! grep -q '^auth-replica publish ' "$HLOG" || { bad=1; echo "  $c rc=$rc: $o"; }
  o="$(run do_spl_auth_replica_publish c)"; rc=$?; ALL+="$o"
  [[ $rc == 0 && -s "$T/pub/.claude.json" && -s "$T/pub/.claude/.credentials.json" ]] || { bad=1; echo "  $c then healthy rc=$rc: $o"; }
done
((bad == 0)) && pass "8 claude's account unreadable, missing, empty or null: refused, exit 1, then healed by the next tick" || fail "8 claude with no account"
reset; o="$(run do_spl_auth_replica_publish zacct PATH="$T/yqbin:$T/stub:$PATH")"; ALL+="$o"
[[ ! -s "$HLOG" && "$o" != *"$ZLAB"* ]] && pass "8 a kind with an account that cannot be read never gets the no-account label" || { fail "8 zed account"; echo "$o"; }
# 9
sed 's/expiry: .until,/expiry: .until, strip_refresh: [.rt, .rtx],/' "$T/z.yaml" >"$T/zstrip.yaml"
printf '{"tok":"%s","until":"2030-01-01T00:00:00Z","rt":"r","rtx":1}\n' "$SECRET" >"$HH/.zed/login.json"
bad=0
for c in zstrip:null z:r; do
  reset; o="$(run do_spl_auth_replicator "${c%:*}" SPOOL_LOGIN_RENEW=0 SYNC_OK=1)"; rc=$?; ALL+="$o"
  [[ $rc == 0 && "$(jq -r .rt "$T/got.json")" == "${c#*:}" && "$(jq -r .tok "$T/got.json")" == "$SECRET" ]] || { bad=1; echo "  $c rc=$rc: $o"; }
done
sed 's/strip_refresh: [^]]*], //' "$T/c.yaml" >"$T/c-nostrip.yaml"
reset; o="$(run do_spl_auth_replicator c-nostrip SPOOL_LOGIN_RENEW=0 SYNC_OK=1)"; rc=$?; ALL+="$o"
[[ $rc == 1 && "$o" == *"strip_refresh names no renewal token: nothing installed"* && ! -s "$T/sync.log" && -z "$(ls -A "$T/shm")" ]] || { bad=1; echo "  claude, none named rc=$rc: $o"; }
((bad == 0)) && pass "9 the renewal token dropped is the one the kind's entry names" || fail "9 strip"

# 10
printf '#!/bin/bash\necho "resume changed=$AUTH_REPLICA_CHANGED parked=${AUTH_REPLICA_PARKED_ONLY:-0}" >>%q\n' "$T/seats.log" >"$T/resume"; chmod +x "$T/resume"
printf '{"tok":"%s-n","until":"2031-01-01T00:00:00Z"}\n' "$SECRET" >"$T/new.json"
seats() { : >"$T/seats.log"; run do_spl_auth_replicator "$1" SYNC_OK=1 AUTH_REPLICA_RESUME_CMD="$T/resume" AUTH_REPLICA_CHECKER_CMD="echo checker >>$T/seats.log; false" "${@:2}"; }
reset; echo 1 >"$T/st/resume.pending"; o="$(seats z SYNC_OK=2)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"changed=yes"* && ! -s "$T/seats.log" && "$(cat "$T/st/resume.pending")" == 1 ]] || { rc=9; echo "$o"; cat "$T/seats.log"; }
reset; o="$(seats c)"; ALL+="$o"
[[ $rc == 0 && "$(cat "$T/seats.log")" == "resume changed=0 parked=0" ]] && pass "10 no resume: true = no seat looked at after the install; claude's resume as before" || { fail "10 the resume after an install"; echo "$o"; cat "$T/seats.log"; }
rs() { rm -rf "$T/lc"; run do_spl_auth_replica_resume "$1" AUTH_REPLICA_CHANGED=1 DRY_RUN=1 LOGIN_AGENTS_CMD="echo c-701 1 %1" LOGIN_CAPTURE_CMD=true; }
o="$(rs z)"; rc=$?; [[ ! -e "$T/lc" ]] || rc=9; o2="$(rs c)"
[[ $rc == 0 && "$o" == *"kind zed has no seats to resume"* && "$o2" == *"changed=1 seats=1 "* ]] && pass "10 the resume action: nothing for the fake kind, claude's seats for claude" || { fail "10 action rc=$rc"; echo "$o"; echo "$o2"; }

# 11
TR='do_spl_cloud_cnf() { SPL_CNF="$AUTH_REPLICA_CNF" SPL_SQL_CONN=x SPL_PROXY_DSN=x; }; do_gcp_pin_account() { GCP_ACCOUNT=sa; }; do_gcp_require_live_account() { :; }; spl_via_proxy() { "$@"; }
  spl_pg_env() { { echo "$*"; cat; } >>"$T/sql"; echo "revoked | box-b"; echo "trusted | box-b | source"; }; do_spl_auth_replica_trust'
bad=0
for c in z:zed c:claude; do for op in trust revoke; do
  yq -i '.env.box.auth_replicator.trust.source = "box-b"' "$T/${c%:*}.yaml"
  : >"$T/sql"; o="$(run "$TR" "${c%:*}" AUTH_REPLICA_OP=$op AUTH_REPLICA_BOX=box-b TRUST_BY=HUM-10 TENANT_ID=t1)"; rc=$?
  [[ $rc == 0 ]] && grep -q -- "-v kind=${c#*:}\$" "$T/sql" && grep -q "SELECT :'tenant', :'kind', box_id, '$op'" "$T/sql" && ! grep -q "'claude'" "$T/sql" || { bad=1; echo "  $c $op rc=$rc: $o"; }
done; done
: >"$T/sql"; o="$(run "$TR" both AUTH_REPLICA_OP=revoke AUTH_REPLICA_BOX=box-b TRUST_BY=HUM-10 TENANT_ID=t1)"; rc=$?
[[ $bad == 0 && $rc == 2 && "$o" == *"FATAL more than one kind"* && ! -s "$T/sql" ]] && pass "11 trust and revoke audit the resolved kind; two on, none named: refused" || { fail "11 trust rc=$rc"; echo "$o"; }

# 12
mkdir -p "$T/corc/src/bash/scripts"; cp "$PROJ_ROOT"/src/bash/scripts/auth-repl*-cron.sh "$T/corc/src/bash/scripts/"
printf '#!/bin/bash\necho "$2 kind=${AUTH_REPLICA_KIND:-}" >>%q\n' "$T/ticks" >"$T/corc/run"; chmod +x "$T/corc/run"
tk() { : >"$T/ticks"; env -u AUTH_REPLICA_KIND AUTH_REPLICA_ALLOW_WORKTREE=1 bash "$T/corc/src/bash/scripts/$1" "${@:2}" >/dev/null; paste -sd, "$T/ticks"; }
r="$(tk auth-replicator-cron.sh)|$(tk auth-replicator-cron.sh zed)|$(tk auth-replica-publish-cron.sh)|$(tk auth-replica-publish-cron.sh zed)"
[[ "$r" == "do_spl_auth_replicator kind=,do_spl_auth_replica_github kind=|do_spl_auth_replicator kind=zed|do_spl_auth_replica_publish kind=|do_spl_auth_replica_publish kind=zed" ]] \
  && pass "12 cron: an argument names the kind, a line without one is as before" || fail "12 cron: $r"

# 13
printf 'claude_trusted_accounts:\n  - a@example.com\n' >"$T/ov.yaml"
tru='_ar_trusted "$(spl_auth_replica_slot .trusted)"'
r="$(run "$tru" z SPL_PRIVATE_CNF="$T/ov.yaml")|$(run "$tru" c SPL_PRIVATE_CNF="$T/ov.yaml")"
[[ "$r" == "none|$(printf a@example.com | sha256sum | cut -c1-64)" ]] && pass "13 the trusted accounts are the kind's own section, none for a kind that names none" || fail "13 trusted: $r"
[[ "$ALL" != *"$SECRET"* ]] && pass "no output line carries a token" || fail "a token was printed"

echo "failures: $fails"; exit $((fails > 0))
