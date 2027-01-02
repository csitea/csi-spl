#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the Auth Replicator's box side (SPL-7854, spec 058 "Auth
# Replicator") on a temp tree, a stub hub and FAKE Claude logins (no real
# login is read): auth-replica-peer.sh, do_spl_auth_replicator (through the
# REAL do_spl_agent_cred_sync) and do_spl_auth_replica_publish.
#   (12i: the cron kills the tick during the first try: still pending)
#   1. peer: the read ops on a file of a 0700 dir of this user reach the
#      login helper with that dir as the home; a write op, a path that leaves
#      the dir, a dir not 0700 and a bad jq path are refused (exit 2) and the
#      helper never runs
#   2. replicator refusals: the hub answers untrusted -> exit 0, no sync;
#      stale_key -> exit 0, the next tick retries; the hub unreachable ->
#      exit 1; the fetched directory is removed on every path
#   3. replicator: a newer fetched login replaces the target's (600, the old
#      one kept as .bak-cred-*, the claude -p proof ran), only the two
#      .claude.json fields cross, the fetched directory is removed, no output
#      line carries the token; the next tick inside every_min skips; a forced
#      one with the same login is up to date
#   4. replicator: a fetched login of another account -> REFUSED, exit 2, the
#      target untouched (no trusted list, or only one side on it)
#   4b-4g (SPL-8387, owner d39c2734: the standing go between TRUSTED
#      accounts, the private overlay's claude_trusted_accounts, placeholder
#      addresses here): both accounts trusted -> the main login's account
#      replaced, 600, .bak-cred kept, the proof ran, no address or hash in a
#      line; an older source of a trusted account -> nothing copied; a failed
#      proof -> both files put back, exit 1; only one side trusted -> REFUSED;
#      an unlabelled target -> REFUSED; the proof runs without the caller's
#      agent-session env (SPOOL_AGENT_ID, CLAUDECODE, ANTHROPIC_API_KEY)
#      CONTROL (red): 4b fails on origin/master before SPL-8387. With
#      SPL-8158 a trusted pair switches only on the hub's newer sign-in
#      (login.state known at a lower generation); 4h: no login.state yet,
#      no switch (first tick ruled (a), c-001@sat ce3398c6)
#   5. publish: a box the hub does not trust -> exit 0, nothing
#      sent; else the login's files reach `publish` (the account file holds
#      oauthAccount and hasCompletedOnboarding only), the next tick is up to
#      date with no hub call; the login renewed -> published again; a probe
#      that is not ok -> REFUSED, nothing sent; DRY_RUN=1 plans only; no
#      output line carries the token
#   6. both ways (owner HUM-10 msg 57d3813f): the replicator records the
#      login it wrote; the publisher never re-publishes it (no ping-pong), and
#      skips a login the hub holds newer of the same account; a replica's
#      renewal is published; the hub's not_newer / other_account / no_blob on
#      a publish exits 0; a fetched login the sync did not take (ours is
#      newer) is not recorded, so the next publish sends ours
#   7. the agent user (owner HUM-10 via c-003 7f13ea60: the login is the
#      fleet agent user's, whatever user the cron runs as): with no
#      SPOOL_AGENT_USER in box.env both actions refuse (FATAL, exit 2, no hub
#      call, no sync); with a placeholder user there, the login helper gets
#      it as LOGIN_AGENT_USER and the sync as CRED_AGENT_USER, though the
#      test runs as another user
#   8. the state dir (SPL-8078): with no AUTH_REPLICA_STATE_DIR it is <var app
#      dir>/auth-replica, derived when SPL_VAR_APP_DIR is unset too (a cron
#      reads no profile), never /tmp and never SPL_STATE_DIR; none known =
#      FATAL, exit 1, in both actions, no hub call
#   9. the fleet desk (SPL-8078): box.env naming env and tenant wins; a
#      box.env naming none, or only one, takes both from cnf
#      env.box.auth_replicator.fleet; AUTH_REPLICA_ENV / _TENANT win over both
#   10. enroll (SPL-8077): a real run registers the box's desk key before the
#      fetch and says so once; unchanged says nothing; a refused enroll is one
#      WARN and the fetch still runs; a dry run registers nothing
#   11. always install + resume (SPL-8156): the same expiry with other bytes
#      is copied (changed=yes, ONE checker claude); an older one refused
#      (changed=no, the shell resume only); a dead target (expiresAt 0)
#      replaced; a limited proof keeps the copy; a failing checker falls back
#      to the shell resume with changed=1; a held checker lock skips; the same
#      bytes are installed again with no proof and changed=no.
#  12. a resume that did not run (SPL-8361): exit 75 through the checker or
#      the shell = pending, retried by each next tick (skipped or failed
#      fetch too) until one ran; RESUME-DONE 0 and 1 are done
#   11h-k (SPL-8374): changed= compares the renewal-blind id: the same login
#      with or without refreshToken (+ refreshTokenExpiresAt) is changed=no,
#      no checker; a later expiry is changed=yes; the helper's ident op;
#      11l: jq failing = ident exits 1 (named), the replicator falls back to
#      the file sha (R7 c-339 W1).
#   11m-p (SPL-8436): box.env <cnf login_renew.box_env_key>=0 (a box that does
#      not renew) installs the login without refreshToken/refreshTokenExpiresAt,
#      changed=no; =1 or no key (cnf default) keeps both; a bad value = FATAL,
#      nothing installed.
#      AR_RED=noalways replays the sync without CRED_ALWAYS: 11a/11c/11d/11g fail
#  13. the cron wrapper auth-replicator-cron.sh (SPL-8513) on a stub ./run:
#      a cred-sync[..]: REFUSED line and exit 2 -> the line is in the log and
#      the cron exits 2; a FAILED line and exit 1 -> exit 1; an address and
#      a token in a kept line are masked; framework lines are dropped.
#      AR_CRON_SRC=<file> runs another copy of the script (the red control:
#      origin/master's drops the line and exits 1).
#  14. SPL-9721: the checker claude runs in its own window login-checker@<tag>
#      of the box's tmux server (a scratch one), closed when it ends; no
#      server = no claude at all, the shell resume runs. Red on master: the
#      claude ran with no window.
#   15. SPL-9904: the note about the resume is sent by the replicator, not from
#      the checker's window, which has no agent id; its line is the resume's own
#   16. SPL-9904: RESUME-DONE 1 with stopped.<id> left -> the next tick, inside
#      every_min, runs the resume again (changed=0), once a tick; no mark left =
#      no run; a dry run plans it. Red on master: 15 and 16
#   17. SPL-10026, the login check's own start line through the cron scripts and
#      the real ./run: a renewal tick leaves the hub's copy newer; a refused
#      publish changes nothing of the renewal and the push; a probe that says
#      expired installs the hub's newer login though the last fetch was a minute
#      ago and the file's expiry is years away. Then the replicator alone: the
#      hub's same dead copy, a login replaced meanwhile or a fetch just made =
#      nothing installed, no seat restarted; the untrusted mark comes and goes
#  18. SPL-8508: a seat parked on the account dialog is looked at on every tick:
#      skipped, own_copy, a failed fetch, a failed sync, a dead login's own tick:
#      answered (both accounts trusted) or reported once per seat and pid, the
#      tick's exit kept, nothing stopped or restored; once a tick when the
#      resume ran; a dry run plans; login-check's lock not to be had = one WARN; no seat,
#      or a quoted dialog = no line. Red on master: 18a to 18h
#  19. SPL-10460: a login with no renewal token is not published, does not replace
#      the same login with one on a box that renews, and raises one blocker there.
#      Red on master: 11i, 19a, 19b, 19c
#   CONTROL (red): case 3's copy check fails when the replicator's sync runs
#   against a directory with an older login (nothing copied)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-auth-replicator spl-auth-replica-publish spl-agent-cred-sync"

SECRET="fake-oauth-token-$$"
ME="$(id -un)"; CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"; PEER="$PROJ_ROOT/src/bash/scripts/auth-replica-peer.sh"
CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
HH="$T/here"; SH="$T/src"; PLOG="$T/probe.log"; HLOG="$T/hub.log"
mkclaude() { mkdir -p "$1/.claude"; printf '{"claudeAiOauth":{"accessToken":"%s-%s","refreshToken":"%s-renew","expiresAt":%s}}\n' "$SECRET" "$2" "$SECRET" "$2" >"$1/.claude/.credentials.json"
  printf '{"oauthAccount":{"accountUuid":"%s"%s},"hasCompletedOnboarding":true,"projects":{"p":1}}\n' "$3" "${4:+,\"emailAddress\":\"$4\"}" >"$1/.claude.json"; chmod 600 "$1/.claude/.credentials.json" "$1/.claude.json"; }
lab() { printf 'acct-%s' "$(printf '%s' "$1" | sha256sum | cut -c1-8)"; }
reset() { rm -rf "$HH" "$SH" "$T/st" "$T/shm" "$T/pub"; mkdir -p "$HH/.local/bin" "$T/st" "$T/shm"; : >"$PLOG"; : >"$HLOG"
  printf '#!/bin/bash\necho "$*" >>%q\necho "${FAKE_PROOF_OUT:-ok}"\n' "$PLOG" >"$HH/.local/bin/claude"; chmod +x "$HH/.local/bin/claude"; }

# the stub hub: fetch writes the login of $FETCH_HOME into --dir (HUB_MODE ok),
# or refuses; recipients / publish answer as the hub does
cat >"$T/hub" <<'H'
#!/usr/bin/env bash
echo "$*" >>"$HLOG"
op="$2"; dir=""; while (($#)); do [[ "$1" == --dir ]] && dir="$2"; shift; done
echo "$dir" >"$T/lastdir"
case "${HUB_MODE:-ok}:$op" in
  untrusted:*) echo "spool: hub refused: untrusted (this box is not trusted with the sign-in)" >&2; exit 1 ;;
  stale:*) echo "spool: hub refused: stale_key (re-seal pending)" >&2; exit 1 ;;
  own:fetch) echo "spool: hub refused: own_copy (this box published the stored copy)" >&2; exit 1 ;;
  down:*) echo "spool: dial tcp: connection refused" >&2; exit 1 ;;
  ok:enroll) [[ -n "${ENROLL_FAIL:-}" ]] && { echo "spool: hub refused: $ENROLL_FAIL" >&2; exit 1; }
    echo "{\"state\":\"${ENROLL_STATE:-unchanged}\"}" ;;
  ok:publish) [[ -n "${PUB_REFUSE:-}" ]] && { echo "spool: hub refused: $PUB_REFUSE (the hub's rule)" >&2; exit 1; }
    rm -rf "$T/pub"; cp -a "$dir" "$T/pub"; echo '{"kind":"claude","state":"published","sealed_to":["far-box"],"files":2,"published_at":"2026-12-13T00:00:00Z"}' ;;
  ok:fetch) mkdir -p "$dir/.claude"; cp "$FETCH_HOME/.claude/.credentials.json" "$dir/.claude/"
    jq -c '{oauthAccount, hasCompletedOnboarding}' "$FETCH_HOME/.claude.json" >"$dir/.claude.json"
    printf '{"kind":"claude","account_label":"%s","expires_at":"2030-01-01T00:00:00Z","published_at":"2026-12-13T00:00:00Z"%s,"files":[".claude.json",".claude/.credentials.json"]}\n' \
      "${FETCH_LABEL:-acct-x}" "${FETCH_GEN:+,\"signin_gen\":$FETCH_GEN}" ;;
  ok:recipients) [[ -n "${HUB_RCPT:-}" ]] && echo "$HUB_RCPT" ||
    echo '{"kind":"claude","recipients":[{"box":"far-box","recipient":"age1x"}],"unenrolled":[],"sealed_to":null}' ;;
esac
H
chmod +x "$T/hub"
export T HLOG

common=(SPL_PRIVATE_CNF="$T/overlay.yaml" SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box-a SPOOL_AGENT_USER="$ME"
  AUTH_REPLICA_HUB_CMD="$T/hub" AUTH_REPLICA_STATE_DIR="$T/st" AUTH_REPLICA_TMP="$T/shm" AUTH_REPLICA_CNF="$CNF"
  AUTH_REPLICA_CHECKER_CMD="echo RESUME-DONE 0 #" AUTH_REPLICA_RESUME_CMD=true LOGIN_STATE_DIR="$T/lc" LOGIN_SEND="$T/send")
# the note's send: its caller's tmux pane and its arguments, one line
printf '#!/bin/bash\necho "pane=${TMUX_PANE:-none} $*" >>%q\n' "$T/sent" >"$T/send"; chmod +x "$T/send"
repl() { SNIPPET=do_spl_auth_replicator in_orc "${common[@]}" AUTH_REPLICA_CRED_CMD="$T/cred" CRED_HOME="$HH" CRED_AGENT_HOME="$HH" CRED_SUDO= CRED_SYNC_CNF="$CNF" FETCH_HOME="$SH" "$@" 2>&1; }
# the source's login helper: the real one on $SH, the probe answers FAKE_PROBE
cat >"$T/cred" <<C
#!/usr/bin/env bash
echo "\${LOGIN_AGENT_USER:-none}" >>$T/creduser.log
[[ "\$1" == probe ]] && { echo "\${FAKE_PROBE:-ok} stub"; exit 0; }
LOGIN_AGENT_USER=$ME LOGIN_AGENT_HOME=\${CRED_HOME:-$SH} LOGIN_SUDO= exec bash $CRED "\$@"
C
chmod +x "$T/cred"
publ() { SNIPPET=do_spl_auth_replica_publish in_orc "${common[@]}" AUTH_REPLICA_CRED_CMD="$T/cred" "$@" 2>&1; }
mkdir -p "$T/spool"; : >"$T/spool/box.env"
ALL=""

# 1
reset; mkdir -m 700 "$T/pd"; mkclaude "$T/pd" 1900000000000 u-1
printf '#!/usr/bin/env bash\necho "helper $* home=$LOGIN_AGENT_HOME sudo=[$LOGIN_SUDO]" >>%q\n' "$T/helper.log" >"$T/helper"; chmod +x "$T/helper"
peer() { : >"$T/helper.log"; AUTH_REPLICA_PEER_HELPER="$T/helper" bash "$PEER" "$@" >/dev/null 2>&1; }
peer "$T/pd" fstat .claude/.credentials.json .claudeAiOauth.expiresAt; r1=$?; l1="$(cat "$T/helper.log")"
out="$(bash "$PEER" "$T/pd" fstat .claude/.credentials.json .claudeAiOauth.expiresAt)"
[[ $r1 == 0 && "$l1" == "helper fstat .claude/.credentials.json .claudeAiOauth.expiresAt home=$T/pd sudo=[]" && "$out" =~ ^[0-9a-f]{12}\ 1900000000$ ]] \
  && pass "1 peer: a read op reaches the helper on the fetched dir, no sudo" || fail "1 peer read: $r1 '$l1' '$out'"
mkdir -m 755 "$T/open"; bad=0
for c in "$T/pd fput .claude/.credentials.json 1" "$T/pd put" "$T/pd fget ../x" "$T/pd fget /etc/passwd" "$T/open fget .claude.json" \
  "$T/pd fstat .claude.json \$(id)" "relative fget .claude.json" "$T/pd fget"; do
  read -r -a a <<<"$c"; peer "${a[@]}"; rc=$?; [[ $rc == 2 && ! -s "$T/helper.log" ]] || { bad=1; echo "  not refused: '$c' rc=$rc"; }
done
((bad == 0)) && pass "1 peer: writes, paths out of the dir, a non-0700 dir, bad args refused, helper never run" || fail "1 peer refusals"

# 2
reset; mkclaude "$SH" 1900000000000 u-1
o2="$(repl HUB_MODE=stale DRY_RUN=0)"; r2=$?; o3="$(repl HUB_MODE=down DRY_RUN=0)"; r3=$?; o1="$(repl HUB_MODE=untrusted DRY_RUN=0)"; r1=$?
if [[ $r1 == 0 && "$o1" == *"nothing to do: the hub answers untrusted"* && $r2 == 0 && "$o2" == *"not yet: the hub answers stale_key"* \
  && $r3 == 1 && "$o3" == *"FAILED the fetch"* && -z "$(ls -A "$T/shm")" && ! -e "$HH/.claude/.credentials.json" && ! -s "$PLOG" ]]; then
  pass "2 replicator: untrusted and stale_key exit 0, a dead hub exit 1, no sync, the dir removed; stale_key and a dead hub retry at the next tick"
else fail "2 replicator refusals r=$r1/$r2/$r3"; printf '%s\n---\n%s\n---\n%s\n' "$o1" "$o2" "$o3"; ls -A "$T/shm"; fi
o4="$(repl HUB_MODE=untrusted DRY_RUN=0)"
[[ "$o4" == *"skip: the last fetch was"* ]] && pass "2 an untrusted answer waits every_min too" || { fail "2 untrusted no wait"; echo "$o4"; }

# 10
reset; mkclaude "$SH" 1900000000000 u-1
o1="$(repl ENROLL_STATE=enrolled DRY_RUN=0 AUTH_REPLICA_FORCE=1)"; r1=$?; l1="$(cut -d' ' -f2 "$HLOG" | paste -sd, -)"
o2="$(repl DRY_RUN=0 AUTH_REPLICA_FORCE=1)"; r2=$?
o3="$(repl ENROLL_FAIL=bad_frame DRY_RUN=0 AUTH_REPLICA_FORCE=1)"; r3=$?
: >"$HLOG"; repl DRY_RUN=1 AUTH_REPLICA_FORCE=1 >/dev/null; l4="$(cut -d' ' -f2 "$HLOG" | paste -sd, -)"
if [[ $r1$r2$r3 == 000 && "$l1" == enroll,fetch && "$o1" == *"registered this box's desk key"* && "$o2" != *"desk key"* \
  && "$o3" == *"WARN this box's desk key is not registered"*bad_frame* && "$o3" == *"fetched acct-x"* && "$l4" == fetch ]]; then
  pass "10 enroll: before the fetch, said once, a refusal does not stop the fetch, none in a dry run"
else fail "10 enroll r=$r1/$r2/$r3 calls=$l1 dry=$l4"; printf '%s\n---\n%s\n---\n%s\n' "$o1" "$o2" "$o3"; fi

# 3
c3() { reset; mkclaude "$SH" "$1" u-1; mkclaude "$HH" 1800000000000 u-1
  out="$(repl DRY_RUN=0)"; rc=$?; ALL+="$out"
  [[ $rc == 0 && "$out" == *"copied $(lab u-1)"* && "$out" == *"the claude -p proof is ok"* ]] && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" \
    && [[ "$(stat -c %a "$HH/.claude/.credentials.json")" == 600 ]] && grep -q 1800000000000 "$HH/.claude/.credentials.json".bak-cred-* \
    && jq -e '.projects.p == 1' "$HH/.claude.json" >/dev/null && [[ -s "$PLOG" && -z "$(ls -A "$T/shm")" ]] || { echo "  rc=$rc out=$out"; return 1; }
}
c3 1900000000000 && pass "3 replicator: a newer login replaces the target's through the real sync, the dir removed" || fail "3 replicator copy"
o="$(repl DRY_RUN=0)"; [[ "$o" == *"skip: the last fetch was 0 min ago (every 30 min)"* ]] && pass "3 the next tick inside every_min skips" || { fail "3 skip"; echo "$o"; }
o="$(repl DRY_RUN=0 AUTH_REPLICA_FORCE=1)"; ALL+="$o"; [[ "$o" == *"installed again, the same files"*"no proof"* && "$o" == *"changed=no"* ]] && pass "3 a forced tick with the same login installs it again (SPL-8156), changed=no" || { fail "3 same login again"; echo "$o"; }
c3 1700000000000 2>/dev/null >/dev/null && fail "3 CONTROL: an older fetched login was reported copied" || pass "3 CONTROL: an older fetched login is not copied"

# 4
reset; mkclaude "$SH" 1900000000000 u-other; mkclaude "$HH" 1800000000000 u-1; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(repl DRY_RUN=0)"; rc=$?; ALL+="$o"
[[ $rc == 2 && "$o" == *"REFUSED the target's main login is another account"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && [[ -z "$(ls -A "$T/shm")" ]] \
  && pass "4 replicator: another account is refused, the target untouched" || { fail "4 other account rc=$rc"; echo "$o"; }

# 4b-4g (SPL-8387): placeholder addresses only; the overlay is this test's own
M1=Owner.One@example.com; M2=owner.two@example.com; M3=stranger@example.com
# known: the login here is a known renewal at hub generation 1 (login.state),
# so the fetched copy at generation 2 is the newer sign-in (SPL-8158): a
# trusted pair switches only then (first-tick case ruled (a), c-001@sat ce3398c6)
known() { printf '%s %s 1 0 renewal\n' "$(sha256sum "$HH/.claude/.credentials.json" | cut -c1-12)" "$(lab u-1)" >"$T/st/login.state"; }
NEWER=(FETCH_LABEL="$(lab u-other)" FETCH_GEN=2)
trust() { printf 'claude_trusted_accounts:\n' >"$T/overlay.yaml"; local a; for a in "$@"; do printf '  - %s\n' "$a" >>"$T/overlay.yaml"; done; }
c4b() { local o rc; reset; trust "${M1,,}" "$M2"; mkclaude "$SH" 1900000000000 u-other "$M1"; mkclaude "$HH" 1800000000000 u-1 "$M2"; known
  cp "$HH/.claude/.credentials.json" "$T/c4c"; cp "$HH/.claude.json" "$T/c4j"
  o="$(repl DRY_RUN=0 AUTH_REPLICA_FORCE=1 "${NEWER[@]}")"; rc=$?; ALL+="$o"
  [[ $rc == 0 && "$o" == *"replaced the account $(lab u-1) with $(lab u-other) (both trusted, the standing go d39c2734-73fb-4893-a5a4-e123f2dc481d)"*"the claude -p proof is ok"* ]] \
    && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" && [[ "$(jq -r '.oauthAccount.accountUuid, .projects.p' "$HH/.claude.json" | paste -sd,)" == u-other,1 ]] \
    && [[ "$(stat -c %a "$HH/.claude/.credentials.json" "$HH/.claude.json" | paste -sd,)" == 600,600 ]] \
    && cmp -s "$T/c4c" "$HH"/.claude/.credentials.json.bak-cred-* && cmp -s "$T/c4j" "$HH"/.claude.json.bak-cred-* && [[ -s "$PLOG" && -z "$(ls -A "$T/shm")" ]] \
    && [[ "$o" != *@* && ! "$o" =~ [0-9a-f]{64} ]] || { echo "  rc=$rc out=$o"; return 1; }
}
c4b && pass "4b replicator, both accounts trusted: the main login's account replaced (600, .bak-cred kept), the proof ran, no address or hash printed" || fail "4b trusted swap"
reset; trust "$M1" "$M2"; mkclaude "$SH" 1700000000000 u-other "$M1"; mkclaude "$HH" 1800000000000 u-1 "$M2"; known; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(repl DRY_RUN=0 AUTH_REPLICA_FORCE=1 "${NEWER[@]}")"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"the source is not newer"*"nothing copied"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && jq -e '.oauthAccount.accountUuid == "u-1"' "$HH/.claude.json" >/dev/null \
  && [[ ! -s "$PLOG" ]] && ! ls "$HH"/.claude/.credentials.json.bak-cred-* >/dev/null 2>&1 \
  && pass "4c replicator, both trusted but an older source: nothing copied, no proof" || { fail "4c older trusted rc=$rc"; echo "$o"; }
reset; trust "$M1" "$M2"; mkclaude "$SH" 1900000000000 u-other "$M1"; mkclaude "$HH" 1800000000000 u-1 "$M2"; known; cp "$HH/.claude/.credentials.json" "$T/before"; cp "$HH/.claude.json" "$T/beforej"
o="$(repl DRY_RUN=0 AUTH_REPLICA_FORCE=1 "${NEWER[@]}" FAKE_PROOF_OUT='please run /login')"; rc=$?; ALL+="$o"
[[ $rc == 1 && "$o" == *"FAILED the claude -p proof on the target (expired)"*"(restored restored)"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && cmp -s "$T/beforej" "$HH/.claude.json" \
  && [[ ! -e "$T/st/fetched.sha" && ! -e "$T/st/replicator.last" ]] \
  && pass "4d replicator, both trusted and a failed proof: both files put back, exit 1" || { fail "4d rollback rc=$rc"; echo "$o"; }
for side in src dst none; do
  reset; case $side in src) trust "$M1" ;; dst) trust "$M2" ;; none) rm -f "$T/overlay.yaml" ;; esac
  mkclaude "$SH" 1900000000000 u-other "$M1"; mkclaude "$HH" 1800000000000 u-1 "$M2"; known; cp "$HH/.claude/.credentials.json" "$T/before"
  o="$(repl DRY_RUN=0 AUTH_REPLICA_FORCE=1 "${NEWER[@]}")"; rc=$?; ALL+="$o"
  case $side in src) w="the source trusted: yes, the target: no" ;; dst) w="the source trusted: no, the target: yes" ;; none) w="the source trusted: no, the target: no" ;; esac
  [[ $rc == 2 && "$o" == *"REFUSED the target's main login is another account"*"$w"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && [[ ! -s "$PLOG" ]] \
    && pass "4e replicator, trusted $side only: REFUSED, exit 2, untouched" || { fail "4e trusted $side rc=$rc"; echo "$o"; }
done
reset; trust "$M1" "$M2" "$M3"; mkclaude "$SH" 1900000000000 u-other "$M1"; mkclaude "$HH" 1800000000000 u-1 "$M2"; known; rm "$HH/.claude.json"; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(repl DRY_RUN=0 AUTH_REPLICA_FORCE=1 "${NEWER[@]}")"; rc=$?; ALL+="$o"
[[ $rc == 2 && "$o" == *"REFUSED the target's main login names no account"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && [[ ! -e "$HH/.claude.json" ]] \
  && pass "4f replicator, an unlabelled target: still REFUSED with a trusted list" || { fail "4f unlabelled rc=$rc"; echo "$o"; }
reset; trust "$M1" "$M2"; mkclaude "$SH" 1900000000000 u-other "$M1"; mkclaude "$HH" 1800000000000 u-1 "$M2"; known
printf '#!/bin/bash\necho "agent=${SPOOL_AGENT_ID:-} cc=${CLAUDECODE:-} key=${ANTHROPIC_API_KEY:-} cc_sid=${CLAUDE_CODE_SESSION_ID:-}" >>%q\necho ok\n' "$PLOG" >"$HH/.local/bin/claude"
o="$(SPOOL_AGENT_ID=c-999 CLAUDECODE=1 ANTHROPIC_API_KEY=fake-key CLAUDE_CODE_SESSION_ID=fake-sid repl DRY_RUN=0 AUTH_REPLICA_FORCE=1 "${NEWER[@]}")"; rc=$?
[[ $rc == 0 && "$(cat "$PLOG")" == "agent= cc= key= cc_sid=" ]] \
  && pass "4g the proof runs without the caller's agent-session env (SPOOL_AGENT_ID, CLAUDECODE, ANTHROPIC_API_KEY, CLAUDE_CODE_*)" || { fail "4g probe env rc=$rc: $(cat "$PLOG")"; echo "$o"; }

# 4h: the first tick after the deploy (no login.state), both trusted and a
# later expiry: no switch (ruled (a), c-001@sat ce3398c6: only a later sign-in
# switches an unknown login)
reset; trust "$M1" "$M2"; mkclaude "$SH" 1900000000000 u-other "$M1"; mkclaude "$HH" 1800000000000 u-1 "$M2"; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(repl DRY_RUN=0 AUTH_REPLICA_FORCE=1 "${NEWER[@]}")"; rc=$?; ALL+="$o"
[[ $rc == 2 && "$o" == *"no account switch"* && "$o" == *"REFUSED the target's main login is another account"* ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && [[ ! -s "$PLOG" ]] \
  && pass "4h replicator, both trusted but no login.state yet (first tick): no switch, untouched" || { fail "4h first tick rc=$rc"; echo "$o"; }

# 5
reset; mkclaude "$SH" 1900000000000 u-1
o1="$(publ HUB_MODE=untrusted DRY_RUN=0)"; r1=$?
o2="$(publ DRY_RUN=1)"; r2=$?
o3="$(publ DRY_RUN=0)"; r3=$?; ALL+="$o1$o2$o3"
if [[ $r1 == 0 && "$o1" == *"nothing to do: the hub answers untrusted"* && $r2 == 0 && "$o2" == *"PLAN publish $(lab u-1)"* && $r3 == 0 && "$o3" == *"published $(lab u-1)"* ]] \
  && cmp -s "$SH/.claude/.credentials.json" "$T/pub/.claude/.credentials.json" && [[ "$(jq -c 'keys' "$T/pub/.claude.json")" == '["hasCompletedOnboarding","oauthAccount"]' ]] \
  && [[ "$(grep -c '^auth-replica publish' "$HLOG")" == 1 && "$(stat -c %a "$T/pub/.claude/.credentials.json")" == 600 && -z "$(ls -A "$T/shm")" ]]; then
  pass "5 publish: an untrusted box exits 0, a dry run plans, then the login's files reach publish once, 600, the dir removed"
else fail "5 publish r=$r1/$r2/$r3"; printf '%s\n---\n%s\n---\n%s\n' "$o1" "$o2" "$o3"; cat "$HLOG"; fi
: >"$HLOG"; o="$(publ DRY_RUN=0)"
[[ "$o" == *"up to date"* && ! -s "$HLOG" ]] && pass "5 the next tick is up to date with no hub call" || { fail "5 up to date"; echo "$o"; cat "$HLOG"; }
mkclaude "$SH" 1950000000000 u-1; o="$(publ DRY_RUN=0)"; ALL+="$o"
[[ "$o" == *"published"* ]] && grep -q 1950000000000 "$T/pub/.claude/.credentials.json" && pass "5 a renewed login is published again" || { fail "5 renewal"; echo "$o"; }
mkclaude "$SH" 1990000000000 u-1; : >"$HLOG"; o="$(publ DRY_RUN=0 FAKE_PROBE=expired)"; rc=$?
[[ $rc == 1 && "$o" == *"REFUSED the login here does not probe ok (expired)"* ]] && ! grep -q '^auth-replica publish' "$HLOG" \
  && pass "5 a login that does not probe ok is not published" || { fail "5 probe rc=$rc"; echo "$o"; }

# 6
rcpt() { printf '{"kind":"claude","recipients":[{"box":"far-box","recipient":"age1x"}],"unenrolled":[],"sealed_to":["age1x"],"expires_at":"%s","account_label":"%s","published_by":"far-box"}' \
  "$(date -u -d "@$1" +%FT%TZ)" "$2"; }
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1
o="$(repl DRY_RUN=0)"; rc=$?; ALL+="$o"; : >"$HLOG"
o2="$(publ DRY_RUN=0 CRED_HOME="$HH" HUB_RCPT="$(rcpt 1900000000 "$(lab u-1)")")"; ALL+="$o2"
[[ $rc == 0 && -s "$T/st/fetched.sha" && "$o2" == *"up to date"*"fetched from the hub"* && ! -s "$HLOG" ]] \
  && pass "6 the replicator records the login it wrote; the publisher never sends it back, no hub call" || { fail "6 no ping-pong rc=$rc"; echo "$o"; echo "$o2"; cat "$HLOG"; }
mkclaude "$HH" 1950000000000 u-1; : >"$HLOG"
o="$(publ DRY_RUN=0 CRED_HOME="$HH" HUB_RCPT="$(rcpt 1990000000 "$(lab u-1)")")"; ALL+="$o"
[[ "$o" == *"the hub holds a newer sign-in of $(lab u-1)"* ]] && ! grep -q '^auth-replica publish' "$HLOG" \
  && pass "6 a login the hub holds newer is not published" || { fail "6 hub newer"; echo "$o"; cat "$HLOG"; }
mkclaude "$HH" 1970000000000 u-1
o="$(publ DRY_RUN=0 CRED_HOME="$HH" HUB_RCPT="$(rcpt 1900000000 "$(lab u-1)")")"; ALL+="$o"
[[ "$o" == *"published $(lab u-1)"* ]] && grep -q 1970000000000 "$T/pub/.claude/.credentials.json" \
  && pass "6 a replica's own renewal is published back" || { fail "6 replica renewal"; echo "$o"; }
bad=0
for tok in not_newer other_account no_blob; do
  mkclaude "$HH" "19600000000${#tok}0" u-1
  o="$(publ DRY_RUN=0 CRED_HOME="$HH" PUB_REFUSE=$tok HUB_RCPT="$(rcpt 1900000000 "$(lab u-1)")")"; rc=$?; ALL+="$o"
  [[ $rc == 0 && "$o" == *"nothing to do: the hub answers $tok"* ]] || { bad=1; echo "  $tok rc=$rc $o"; }
done
((bad == 0)) && pass "6 the hub's not_newer, other_account and no_blob on a publish exit 0" || fail "6 publish refusals"
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1950000000000 u-1
o="$(repl DRY_RUN=0)"; ALL+="$o"
[[ ! -s "$T/st/fetched.sha" ]] && grep -q 1950000000000 "$HH/.claude/.credentials.json" \
  && pass "6 a fetched login the sync did not take (ours is newer) is not recorded" || { fail "6 not taken recorded"; echo "$o"; cat "$T/st/fetched.sha"; }

# 7
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1; : >"$T/creduser.log"
o1="$(publ DRY_RUN=0 SPOOL_AGENT_USER=)"; r1=$?; o2="$(repl DRY_RUN=0 SPOOL_AGENT_USER=)"; r2=$?
[[ $r1 == 2 && $r2 == 2 && "$o1" == *"FATAL box.env names no SPOOL_AGENT_USER"* && "$o2" == *"FATAL box.env names no SPOOL_AGENT_USER"* && ! -s "$HLOG" && ! -s "$PLOG" ]] \
  && pass "7 no SPOOL_AGENT_USER: both actions refuse, no hub call, no sync" || { fail "7 no agent user r=$r1/$r2"; echo "$o1"; echo "$o2"; cat "$HLOG"; }
PH=agent-placeholder; printf 'SPOOL_AGENT_USER=%s\n' "$PH" >"$T/spool/box.env"
printf '#!/usr/bin/env bash\necho "sync user=${CRED_AGENT_USER:-none}" >>%q\n' "$T/syncuser.log" >"$T/sync"; chmod +x "$T/sync"; : >"$T/syncuser.log"; : >"$T/creduser.log"
o1="$(publ DRY_RUN=1 SPOOL_AGENT_USER=)"; o2="$(repl DRY_RUN=0 SPOOL_AGENT_USER= AUTH_REPLICA_SYNC_CMD="$T/sync")"; ALL+="$o1$o2"
[[ "$PH" != "$ME" && -s "$T/creduser.log" && -z "$(grep -vx "$PH" "$T/creduser.log")" && "$(cat "$T/syncuser.log")" == "sync user=$PH" ]] \
  && pass "7 the login helper and the sync act on box.env's agent user, not the user the test runs as" \
  || { fail "7 agent user"; echo "$o1"; echo "$o2"; cat "$T/creduser.log" "$T/syncuser.log"; }
: >"$T/spool/box.env"

# 8
sd() { SNIPPET=spl_auth_replica_state_dir in_orc AUTH_REPLICA_STATE_DIR= SPL_STATE_DIR="$T/cloud" "$@" 2>&1; }
d1="$(sd SPL_VAR_APP_DIR="$T/var")"; mkdir -p "$T/opt/org/app"; d2="$(sd SPL_VAR_APP_DIR= APP_PATH="$T/opt/org/app")"
[[ "$d1" == "$T/var/auth-replica" && "$d2" == "$T/var/org/app/auth-replica" ]] \
  && pass "8 the state dir is the var app dir's, derived when the env names none" || fail "8 state dir '$d1' '$d2'"
reset; mkclaude "$SH" 1900000000000 u-1
no_dir() { SNIPPET="spl_run_paths() { return 1; }; $1" in_orc "${common[@]}" AUTH_REPLICA_STATE_DIR= SPL_VAR_APP_DIR= AUTH_REPLICA_CRED_CMD="$T/cred" FETCH_HOME="$SH" DRY_RUN=0 2>&1; }
o1="$(no_dir do_spl_auth_replicator)"; r1=$?; o2="$(no_dir do_spl_auth_replica_publish)"; r2=$?; ALL+="$o1$o2"
[[ $r1 == 1 && $r2 == 1 && "$o1" == *"FATAL no state directory"* && "$o2" == *"FATAL no state directory"* && ! -s "$HLOG" ]] \
  && pass "8 no var app dir known: both actions refuse, no hub call" || { fail "8 no dir r=$r1/$r2"; echo "$o1"; echo "$o2"; cat "$HLOG"; }

# 9
printf 'env:\n  box:\n    auth_replicator:\n      fleet: {env: prd, tenant: cnf-ws}\n' >"$T/fleet.yaml"
fl() { printf '%b' "$1" >"$T/fleet.env"; shift
  SNIPPET=spl_auth_replica_fleet in_orc SPOOL_BOX_ENV="$T/fleet.env" AUTH_REPLICA_CNF="$T/fleet.yaml" SPOOL_FLEET_ENV= SPOOL_FLEET_TENANT= "$@" 2>&1; }
got="$(fl 'SPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=box-ws\n')|$(fl '')|$(fl 'SPOOL_FLEET_ENV=dev\n')|$(fl 'SPOOL_FLEET_TENANT=box-ws\n')|$(fl '' AUTH_REPLICA_ENV=dev AUTH_REPLICA_TENANT=arg-ws)"
[[ "$got" == "dev box-ws|prd cnf-ws|prd cnf-ws|prd cnf-ws|dev arg-ws" ]] \
  && pass "9 the fleet desk: box.env when it names both, else both from cnf, the AUTH_REPLICA_ vars over either" || fail "9 fleet desk '$got'"

# 11 (SPL-8156): always install, then the resume. The checker claude and the
# shell resume are stubs that log to $T/ar.log. AR_RED=noalways replays the
# sync without CRED_ALWAYS (master before this lane): 11a, 11c, 11d, 11g fail.
printf '#!/usr/bin/env bash\necho "checker" >>%q\n[[ -f %q ]] && exit 1\n[[ -f %q ]] && cat %q >%q\necho "RESUME-DONE $(cat %q 2>/dev/null || echo 0)"\n' "$T/ar.log" "$T/checker.fail" "$T/later" "$T/later" "$T/st/resume.pending" "$T/checker.rc" >"$T/checker"
printf '#!/usr/bin/env bash\n[[ "${AUTH_REPLICA_PARKED_ONLY:-0}" == 0 ]] || { echo "parked dry=$DRY_RUN" >>%q; exit 0; }\necho "resume changed=$AUTH_REPLICA_CHANGED dry=$DRY_RUN" >>%q\necho "$AUTH_REPLICA_SINCE" >%q\nexit "$(cat %q 2>/dev/null || echo 0)"\n' "$T/parked.log" "$T/ar.log" "$T/since" "$T/resume.rc" >"$T/resume"
chmod +x "$T/checker" "$T/resume"
r11() { : >"$T/ar.log"; local sn=do_spl_auth_replicator
  [[ "${AR_RED:-}" == noalways ]] && sn='cs0() { CRED_ALWAYS=0 do_spl_agent_cred_sync; }; AUTH_REPLICA_SYNC_CMD=cs0 do_spl_auth_replicator'
  SNIPPET="$sn" in_orc "${common[@]}" AUTH_REPLICA_CRED_CMD="$T/cred" CRED_HOME="$HH" CRED_AGENT_HOME="$HH" CRED_SUDO= CRED_SYNC_CNF="$CNF" FETCH_HOME="$SH" \
    AUTH_REPLICA_CHECKER_CMD="$T/checker" AUTH_REPLICA_RESUME_CMD="$T/resume" AUTH_REPLICA_FORCE=1 DRY_RUN=0 "$@" 2>&1; }
alog() { paste -sd, "$T/ar.log"; }
# 11a equal expiry, other bytes
reset; rm -f "$T/checker.fail"; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1900000000000 u-1
printf '{"claudeAiOauth":{"accessToken":"%s-other","expiresAt":1900000000000}}\n' "$SECRET" >"$HH/.claude/.credentials.json"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"of the same expiry"*"proof is ok"* && "$o" == *"changed=yes"* && "$(alog)" == checker ]] && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" \
  && pass "11a the same expiry, other bytes: copied, proof ok, changed=yes, ONE checker claude, no shell resume" || { fail "11a equal expiry rc=$rc log=$(alog)"; echo "$o"; }
# 11b older
reset; mkclaude "$SH" 1800000000000 u-1; mkclaude "$HH" 1900000000000 u-1; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"not newer"* && "$o" == *"changed=no"* && "$(alog)" == "resume changed=0 dry=0" ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" \
  && pass "11b an older login is refused, changed=no: no checker, the shell resume for stuck seats only" || { fail "11b older rc=$rc log=$(alog)"; echo "$o"; }
# 11c a dead target (expiresAt 0)
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 0 u-1
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"over a target token with no expiry"* && "$(alog)" == checker ]] && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" \
  && pass "11c a dead target login (expiresAt 0) is replaced" || { fail "11c dead target rc=$rc log=$(alog)"; echo "$o"; }
# 11d the proof says limited
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1
o="$(r11 FAKE_PROOF_OUT="You've hit your limit · resets 3pm")"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"proof says limited"*"kept"* ]] && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" \
  && pass "11d a proof that says limited keeps the copy" || { fail "11d limited rc=$rc"; echo "$o"; }
# 11e the checker fails -> the shell resume, changed=1
reset; touch "$T/checker.fail"; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1
o="$(r11)"; rc=$?; ALL+="$o"; rm -f "$T/checker.fail"
[[ $rc == 0 && "$o" == *"WARN checker: the claude did not finish"* && "$(alog)" == "checker,resume changed=1 dry=0" ]] \
  && pass "11e the checker claude fails: logged, the shell resume runs with changed=1" || { fail "11e checker fails rc=$rc log=$(alog)"; echo "$o"; }
# 11f a checker already runs (its lock held)
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1; touch "$T/st/checker.lock"
flock -x "$T/st/checker.lock" -c "touch '$T/locked'; i=0; while [ ! -f '$T/release' ] && [ \$i -lt 300 ]; do sleep 0.1; i=\$((i + 1)); done" &
hp=$!; source "$TEST_DIR/wait-event.inc.sh"; wait_event 30 test -f "$T/locked"
o="$(r11)"; rc=$?; ALL+="$o"; touch "$T/release"; wait "$hp"; rm -f "$T/locked" "$T/release"
[[ $rc == 0 && "$o" == *"checker: another one runs - skipped"* && ! -s "$T/ar.log" && -s "$T/st/resume.pending" ]] \
  && pass "11f a checker already runs: skipped, no second claude, the resume pending for the next tick" || { fail "11f lock rc=$rc log=$(alog)"; echo "$o"; }
# 11g the same bytes
reset; mkclaude "$SH" 1900000000000 u-1; cp -a "$SH/.claude" "$HH/"; cp "$SH/.claude.json" "$HH/"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"installed again, the same files"* && "$o" == *"changed=no"* && "$(alog)" == "resume changed=0 dry=0" && ! -s "$PLOG" ]] \
  && pass "11g the same bytes: installed again, no proof, changed=no, no checker" || { fail "11g same rc=$rc log=$(alog)"; echo "$o"; }

# 12 (SPL-8361): a resume that did not run (75) is never done: pending, and
# tried again by the next tick. t12 = the cron's next tick, not forced.
PEND="$T/st/resume.pending"
new12() { reset; rm -f "$T/checker.fail" "$T/checker.rc" "$T/resume.rc"; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1; }
t12() { r11 AUTH_REPLICA_FORCE=0 "$@"; }
# 12a the checker's resume did not run; the next ticks retry until one ran
new12; echo 75 >"$T/checker.rc"; o1="$(r11)"; r1=$?; l1="$(alog)"; p1="$(cat "$PEND" 2>/dev/null)"
echo 75 >"$T/resume.rc"; o2="$(t12)"; r2=$?; l2="$(alog)"; p2="$(cat "$PEND" 2>/dev/null)"; s2="$(cat "$T/since")"
rm -f "$T/resume.rc"; o3="$(t12)"; l3="$(alog)"; p3="$(ls "$PEND" 2>/dev/null)"; o4="$(t12)"; l4="$(alog)"; ALL+="$o1$o2$o3$o4"
[[ $r1$r2 == 00 && "$l1" == checker && "$o1" != *"claude ran the resume"* && "$o1" == *"the resume did not run to its end (exit 75): the next tick tries it again"* && "$p1" =~ ^[0-9]+$ ]] \
  && pass "12a the checker reports 75: not done, pending" || { fail "12a checker 75 r=$r1 log=$l1 pending=$p1"; echo "$o1"; }
[[ "$o2" == *"skip: the last fetch was"*"pending since 20"* && "$l2" == "resume changed=1 dry=0" && -n "$p1" && "$p2" == "$p1" && "$s2" == "$p1" ]] \
  && pass "12a the next tick, inside every_min, tries it again with changed=1 and the mark's epoch; still 75: still pending" || { fail "12a retry log=$l2 pending=$p1/$p2"; echo "$o2"; }
[[ "$l3" == "resume changed=1 dry=0" && -z "$p3" && -z "$l4" && "$o4" == *"skip: the last fetch was"* ]] \
  && pass "12a once it has run, no tick tries it again" || { fail "12a settled log=$l3/$l4 pending=$p3"; echo "$o3"; echo "$o4"; }
# 12b a resume that ran is done: nothing needed (0), a seat failed (1)
for n in 0 1; do new12; echo "$n" >"$T/checker.rc"; o1="$(r11)"; l1="$(alog)"; o2="$(t12)"; l2="$(alog)"; ALL+="$o1$o2"
  [[ "$l1" == checker && "$o1" == *"claude ran the resume, RESUME-DONE $n"* && ! -e "$PEND" && -z "$l2" ]] \
    && pass "12b RESUME-DONE $n (it ran) is done, no retry" || { fail "12b done $n log=$l1/$l2"; echo "$o1"; echo "$o2"; }; done
# 12c a number that is no exit of the resume: the shell resume at once
new12; echo 127 >"$T/checker.rc"; o="$(r11)"; ALL+="$o"
[[ "$(alog)" == "checker,resume changed=1 dry=0" && "$o" != *"claude ran the resume"* && ! -e "$PEND" ]] \
  && pass "12c RESUME-DONE 127: not done, the shell resume runs at once" || { fail "12c 127 log=$(alog)"; echo "$o"; }
# 12d the checker fails and the shell resume does not run either; the next
# tick's fetch fails: the resume is tried all the same, the tick's exit kept
new12; touch "$T/checker.fail"; echo 75 >"$T/resume.rc"; o1="$(r11)"; l1="$(alog)"; p1="$(ls "$PEND" 2>/dev/null)"; rm -f "$T/checker.fail" "$T/resume.rc"
o2="$(r11 HUB_MODE=down)"; r2=$?; l2="$(alog)"; ALL+="$o1$o2"
[[ "$l1" == "checker,resume changed=1 dry=0" && -n "$p1" && $r2 == 1 && "$o2" == *"FAILED the fetch"* && "$l2" == "resume changed=1 dry=0" && ! -e "$PEND" ]] \
  && pass "12d the shell resume's 75 is pending too; a tick whose fetch fails still tries it" || { fail "12d shell 75 r=$r2 log=$l1/$l2 pending=$p1"; echo "$o1"; echo "$o2"; }
# 12e a dry run plans it; a stuck-seats resume (changed=0) leaves no mark
new12; echo 75 >"$T/checker.rc"; r11 >/dev/null; o1="$(t12 DRY_RUN=1)"; l1="$(alog)"; p1="$(ls "$PEND" 2>/dev/null)"
new12; cp -a "$SH/.claude" "$SH/.claude.json" "$HH/"; echo 75 >"$T/resume.rc"; o2="$(r11)"; l2="$(alog)"; ALL+="$o1$o2"
[[ "$o1" == *"PLAN run the resume that is pending since 20"* && -z "$l1" && -n "$p1" && "$l2" == "resume changed=0 dry=0" && ! -e "$PEND" ]] \
  && pass "12e a dry run only plans the pending resume; an unchanged login leaves none" || { fail "12e log=$l1/$l2 pending=$p1"; echo "$o1"; echo "$o2"; }
# 12f the shell resume ends with anything but 0 or 1: pending
bad=0; for n in 2 11 126 127 143; do new12; touch "$T/checker.fail"; echo "$n" >"$T/resume.rc"; o="$(r11)"; ALL+="$o"
  [[ -s "$PEND" ]] || { bad=1; echo "  $n not pending: $o"; }; done
((bad == 0)) && pass "12f a shell resume that ends with 2, 11, 126, 127 or 143 is pending" || fail "12f other exits"
# 12g a newer renewal moves an old mark to itself, so its seats restart again;
# the end of an older try never removes the mark of a later renewal
new12; echo 1000 >"$PEND"; echo 75 >"$T/checker.rc"; o1="$(r11)"; p1="$(cat "$PEND")"
new12; echo 99999999999 >"$T/later"; o2="$(r11)"; p2="$(cat "$PEND" 2>/dev/null)"; rm -f "$T/later"; ALL+="$o1$o2"
[[ "$p1" =~ ^[0-9]+$ ]] && ((p1 > 1000)) && [[ "$o2" == *"RESUME-DONE 0"* && "$p2" == 99999999999 ]] \
  && pass "12g a newer renewal moves the mark; an older try's end leaves a later mark" || { fail "12g marks $p1 $p2"; echo "$o1"; echo "$o2"; }
# 12h a mark that is no epoch: the retry runs, since now
new12; mkclaude "$HH" 1900000000000 u-1; cp "$SH/.claude/.credentials.json" "$HH/.claude/"; r11 >/dev/null; echo garbage >"$PEND"; o="$(t12)"; ALL+="$o"
[[ "$(alog)" == "resume changed=1 dry=0" && "$(cat "$T/since")" =~ ^[0-9]+$ && ! -e "$PEND" ]] \
  && pass "12h a damaged mark: the retry runs, with an epoch of now" || { fail "12h log=$(alog)"; echo "$o"; }
# 12i the cron kills the first tick during the checker (SIGTERM to the
# whole process group, as timeout does): the resume is pending all the same,
# and the next tick, inside every_min, runs it (R7 c-312 W1)
new12; printf '#!/usr/bin/env bash\ntouch %q\nwhile :; do sleep 0.1; done\n' "$T/hung" >"$T/hang"; chmod +x "$T/hang"
set -m; r11 AUTH_REPLICA_CHECKER_CMD="$T/hang" >"$T/out12i" 2>&1 & pg=$!; set +m
wait_event 60 test -f "$T/hung"; kill -TERM -- "-$pg"; wait "$pg" 2>/dev/null; rm -f "$T/hung"
p1="$(cat "$PEND" 2>/dev/null)"; o="$(t12)"; ALL+="$o"
[[ "$p1" =~ ^[0-9]+$ && "$o" == *"skip: the last fetch was"*"pending since"* && "$(alog)" == "resume changed=1 dry=0" && "$(cat "$T/since")" == "$p1" && ! -e "$PEND" ]] \
  && pass "12i the first try killed by the cron: pending, the next tick runs it" || { fail "12i killed first try pending=$p1 log=$(alog)"; cat "$T/out12i"; echo "$o"; }
# 12j (SPL-8862) 76 = a seat's own check runs: pending, from the checker (no second resume in that tick) and from the shell, no WARN
new12; echo 76 >"$T/checker.rc"; echo 76 >"$T/resume.rc"; o1="$(r11)"; l1="$(alog)"; o2="$(t12)"; l2="$(alog)"; p2="$(ls "$PEND" 2>/dev/null)"; ALL+="$o1$o2"
[[ "$l1" == checker && "$l2" == "resume changed=1 dry=0" && -n "$p2" && "$o1$o2" == *"a seat's own check runs"* && "$o1$o2" != *"WARN the resume"* && "$o1" != *"WARN checker"* ]] \
  && pass "12j a resume that left a seat with a running check (76): pending, no WARN" || { fail "12j log=$l1/$l2 pending=$p2"; echo "$o1"; echo "$o2"; }
rm -f "$T/checker.rc" "$T/resume.rc" "$T/checker.fail"
nort() { jq -c 'del(.claudeAiOauth.refreshToken, .claudeAiOauth.refreshTokenExpiresAt)' "$1" >"$1.t" && mv "$1.t" "$1" && chmod 600 "$1"; }
# 11h (SPL-8374): one login in two byte forms - the hub copy with the renewal
# token, the box's without it (a box where only another one renews strips it).
# Same account, access token and expiry = changed=no: no checker, no restart.
rtok() { jq -c --arg r "$SECRET-renew" '.claudeAiOauth += {refreshToken: $r, refreshTokenExpiresAt: 1950000000000}' "$1" >"$1.t" && mv "$1.t" "$1" && chmod 600 "$1"; }
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1900000000000 u-1; rtok "$SH/.claude/.credentials.json"; nort "$HH/.claude/.credentials.json"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"changed=no"* && "$(alog)" == "resume changed=0 dry=0" ]] && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" \
  && pass "11h the hub copy with the renewal token over the same login without it: installed, changed=no, no checker" || { fail "11h renewal token added rc=$rc log=$(alog)"; echo "$o"; }
# 11i the other way: the box's copy carries the renewal token, the fetched one not (SPL-10460: the file stays)
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1900000000000 u-1; nort "$SH/.claude/.credentials.json"; rtok "$HH/.claude/.credentials.json"; cp "$HH/.claude/.credentials.json" "$T/before"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"kept the target's login"* && "$o" == *"changed=no"* && "$(alog)" == "resume changed=0 dry=0" && ! -s "$PLOG" ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" \
  && pass "11i the same login without the renewal token over one with it: the file stays, changed=no, no proof, no checker" || { fail "11i renewal token dropped rc=$rc log=$(alog)"; echo "$o"; }
# 11j a real change: a later expiry (renewal token on both sides) -> changed=yes, ONE checker
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1; rtok "$SH/.claude/.credentials.json"; rtok "$HH/.claude/.credentials.json"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"changed=yes"* && "$(alog)" == checker ]] \
  && pass "11j a later expiry is a change: changed=yes, ONE checker claude" || { fail "11j later expiry rc=$rc log=$(alog)"; echo "$o"; }
# 11k the helper's ident: one id with and without the renewal token, another for another access token or expiry
reset; mkclaude "$HH" 1900000000000 u-1
nort "$HH/.claude/.credentials.json"; idof() { LOGIN_AGENT_USER="$ME" LOGIN_AGENT_HOME="$HH" LOGIN_SUDO='' bash "$CRED" ident 2>&1; }
i1="$(idof)"; rtok "$HH/.claude/.credentials.json"; i2="$(idof)"
jq -c '.claudeAiOauth.accessToken += "x"' "$HH/.claude/.credentials.json" >"$T/c" && cp "$T/c" "$HH/.claude/.credentials.json"; i3="$(idof)"
jq -c '.claudeAiOauth.expiresAt = 1900000000001' "$HH/.claude/.credentials.json" >"$T/c" && cp "$T/c" "$HH/.claude/.credentials.json"; i4="$(idof)"
rm -f "$HH/.claude/.credentials.json"; i5="$(idof)"
[[ "$i1" =~ ^[0-9a-f]{12}\ 1900000000000$ && "$i1" == "$i2" && "$i3" != "$i2" && "$i4" != "$i3" && "$i4" == *" 1900000000001" && "$i5" == none ]] \
  && pass "11k ident: the renewal token does not change the id, the access token and the expiry do, no file = none" || fail "11k ident '$i1' '$i2' '$i3' '$i4' '$i5'"

# 11l (R7 c-339 W1): jq missing or failing for the helper. ident: a named
# error and exit 1, never "none"; the replicator then compares the file sha,
# so a real change stays changed=yes and the same bytes stay changed=no.
mkdir -p "$T/nojq"; printf '#!/bin/sh\nexit 3\n' >"$T/nojq/jq"; chmod +x "$T/nojq/jq"
reset; mkclaude "$HH" 1900000000000 u-1
e="$(LOGIN_AGENT_USER="$ME" LOGIN_AGENT_HOME="$HH" LOGIN_SUDO="env PATH=$T/nojq:$PATH" bash "$CRED" ident 2>&1)"; erc=$?
[[ $erc == 1 && "$e" == *"cannot be read as JSON"* && "$e" != *none* ]] \
  && pass "11l ident with a failing jq: a named error, exit 1, not none" || fail "11l ident failing jq rc=$erc '$e'"
cat >"$T/cred-noid" <<C
#!/usr/bin/env bash
[[ "\$1" == ident ]] && { echo "ident: the login file cannot be read as JSON (jq missing or failing)" >&2; exit 1; }
exec bash $T/cred "\$@"
C
chmod +x "$T/cred-noid"
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1
o="$(r11 AUTH_REPLICA_CRED_CMD="$T/cred-noid")"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"id unreadable -> unreadable"* && "$o" == *"falls back to the file sha"* && "$o" == *"changed=yes"* && "$(alog)" == checker ]] \
  && pass "11l ids unreadable, a later expiry: WARN, the file sha decides, changed=yes, ONE checker" || { fail "11l unreadable change rc=$rc log=$(alog)"; echo "$o"; }
reset; mkclaude "$SH" 1900000000000 u-1; cp -a "$SH/.claude" "$HH/"; cp "$SH/.claude.json" "$HH/"
o="$(r11 AUTH_REPLICA_CRED_CMD="$T/cred-noid")"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"falls back to the file sha"* && "$o" == *"changed=no"* && "$(alog)" == "resume changed=0 dry=0" ]] \
  && pass "11l ids unreadable, the same bytes: the file sha decides, changed=no" || { fail "11l unreadable same rc=$rc log=$(alog)"; echo "$o"; }

# 11m-p (SPL-8436): a box whose box.env says it does not renew the login
# (cnf login_renew.box_env_key = 0) installs the fetched login WITHOUT
# refreshToken and refreshTokenExpiresAt; the box that renews (=1, or no key:
# cnf default 1) keeps both. The id is the same, so changed=no either way.
hasrt() { jq -e '.claudeAiOauth | has("refreshToken") or has("refreshTokenExpiresAt")' "$1" >/dev/null; }
RK="$(yq -r '.env.box.auth_replicator.login_renew.box_env_key' "$CNF")"
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1900000000000 u-1; rtok "$SH/.claude/.credentials.json"
printf '%s=0\n' "$RK" >"$T/spool/box.env"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$RK" == SPOOL_LOGIN_RENEW && "$o" == *"renewal token stripped before the install"* && "$o" == *"changed=no"* && "$(alog)" == "resume changed=0 dry=0" ]] &&
  ! hasrt "$HH/.claude/.credentials.json" && jq -e '.claudeAiOauth.accessToken | length > 0' "$HH/.claude/.credentials.json" >/dev/null &&
  [[ "$(cat "$T/st/fetched.sha")" == "$(sha256sum "$HH/.claude/.credentials.json" | cut -c1-12)" ]] && hasrt "$SH/.claude/.credentials.json" \
  && pass "11m a non-renewing box ($RK=0): installed with neither renewal key, changed=no, fetched.sha = the installed file" || { fail "11m non-renewing box rc=$rc log=$(alog)"; echo "$o"; }
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1900000000000 u-1; rtok "$SH/.claude/.credentials.json"
printf '%s=1\n' "$RK" >"$T/spool/box.env"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" != *"stripped"* && "$o" == *"changed=no"* ]] && hasrt "$HH/.claude/.credentials.json" && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" \
  && pass "11n the renewing box ($RK=1): both renewal keys kept, the same bytes as the hub copy" || { fail "11n renewing box rc=$rc log=$(alog)"; echo "$o"; }
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1900000000000 u-1; rtok "$SH/.claude/.credentials.json"
: >"$T/spool/box.env"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" != *"stripped"* ]] && hasrt "$HH/.claude/.credentials.json" && cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" \
  && pass "11o no $RK in box.env: the cnf default (1), both renewal keys kept" || { fail "11o default rc=$rc log=$(alog)"; echo "$o"; }
reset; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1; rtok "$SH/.claude/.credentials.json"; cp "$HH/.claude/.credentials.json" "$T/before"
printf '%s=no\n' "$RK" >"$T/spool/box.env"
o="$(r11)"; rc=$?; ALL+="$o"
[[ $rc == 1 && "$o" == *"FATAL box.env $RK must be 0 or 1"* && -z "$(alog)" ]] && cmp -s "$T/before" "$HH/.claude/.credentials.json" && [[ -z "$(ls -A "$T/shm")" ]] \
  && pass "11p a bad $RK value: FATAL, exit 1, nothing installed, the fetch dir removed" || { fail "11p bad value rc=$rc log=$(alog)"; echo "$o"; }
: >"$T/spool/box.env"

# 13 the cron wrapper: a copy of the script in a temp ORC whose ./run is a stub
# that prints STUB_OUT and exits STUB_RC.
mkdir -p "$T/corc/src/bash/scripts"; cp "${AR_CRON_SRC:-$PROJ_ROOT/src/bash/scripts/auth-replicator-cron.sh}" "$T/corc/src/bash/scripts/auth-replicator-cron.sh"
printf '#!/usr/bin/env bash\nprintf "%%b" "$STUB_OUT"\nexit "$STUB_RC"\n' >"$T/corc/run"; chmod +x "$T/corc/run"
cronrun() { env AUTH_REPLICA_ALLOW_WORKTREE=1 SPOOL_ROOT="$T/spool" STUB_OUT="$1" STUB_RC="$2" bash "$T/corc/src/bash/scripts/auth-replicator-cron.sh" 2>&1; }
REF="cred-sync[claude main auth-replica -> box-a]: REFUSED the target's main login is another account (acct-11111111, the source acct-22222222): nothing copied"
o="$(cronrun "auth-replicator: fetched acct-x expires 2030-01-01T00:00:00Z\n INFO START ::: running function  :: x\n$REF\nERROR Action failed with status 2\nFATAL Command 'do_spl_auth_replicator' failed at line 185 with status 2.\n" 2)"; rc=$?
[[ $rc == 2 && "$o" =~ (^|$'\n')[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\ "$REF"($'\n'|$) && "$o" == *"Z auth-replicator: fetched"* && "$o" == *"Z FATAL Command"* && "$o" != *"START"* && "$o" != *"ERROR"* ]] \
  && pass "13a cron: the cred-sync REFUSED line is kept in the log, the cron exits 2 (the run's code)" || { fail "13a cron refusal rc=$rc"; echo "$o"; }
o="$(cronrun "cred-sync[claude main auth-replica -> box-a]: FAILED the copy of file 1 (x): put back\n" 1)"; rc=$?
[[ $rc == 1 && "$o" == *"Z cred-sync[claude main auth-replica -> box-a]: FAILED the copy of file 1"* ]] \
  && pass "13b cron: a cred-sync FAILED line is kept, the cron exits 1" || { fail "13b cron failure rc=$rc"; echo "$o"; }
o="$(cronrun "cred-sync[c]: REFUSED (someone@example.org sk-ant-oat01-Ab_c-9 QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVo0NTY3) ok\n" 0)"; rc=$?
[[ $rc == 0 && "$o" == *"REFUSED (<redacted> <redacted> <redacted>) ok"* && "$o" != *"@example"* && "$o" != *"sk-ant"* ]] \
  && pass "13c cron: an address, a token and key material in a kept line are masked; exit 0 stays 0" || { fail "13c cron mask rc=$rc"; echo "$o"; }
# 14 (SPL-9721): the stub claude is found the way the real one is, through the
# login shell of the HOME the window runs with; it writes its window's name.
sk14="$T/tm14.sock"; h14="$T/h14"; mkdir -p "$h14/bin"; printf 'PATH="%s/bin:$PATH"\n' "$h14" >"$h14/.profile"
cat >"$h14/bin/claude" <<STUB
#!/bin/bash
w=none; [[ -z "\${TMUX_PANE:-}" ]] || w="\$(tmux display-message -p -t "\$TMUX_PANE" '#{window_name}')"
echo "claude window=\$w" >>"$T/calls14"; printf '%s\n' "\$*" >"$T/prompt14"
echo "auth-replica-resume@box-a: changed=1 seats=2 failed=1"
echo "RESUME-DONE 0"
STUB
chmod +x "$h14/bin/claude"
tm14() { env -u TMUX -u TMUX_PANE HOME="$h14" tmux -f /dev/null -S "$sk14" "$@"; }
r14() { rm -f "$T/calls14"; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1
  r11 AUTH_REPLICA_CHECKER_CMD= TMUX= TMUX_PANE= HOME="$h14" SPOOL_TEST=1 SPOOL_TMUX_SOCKET="$sk14"; }
trap 'tm14 kill-server 2>/dev/null; rm -rf "$T"' EXIT
tm14 new-session -d -s s14 'exec sleep 600'
reset; rm -f "$T/sent"; o="$(r14)"; rc=$?; ALL+="$o"; w="$(tm14 list-windows -a -F '#{window_name}' | tr '\n' '|')"
[[ $rc == 0 && "$(cat "$T/calls14" 2>/dev/null)" == "claude window=login-checker@box-a" && "$o" == *"claude ran the resume, RESUME-DONE 0"* && -z "$(alog)" && "$w" != *login-checker* ]] \
  && pass "14a the checker claude runs in its own window login-checker@box-a, closed when it ends" || { fail "14a window rc=$rc calls=$(cat "$T/calls14" 2>/dev/null) windows=$w"; echo "$o"; }
[[ "$(cat "$T/sent" 2>/dev/null)" == "pane=none --from "*" --to orchestrator --kind note --task dispatch-auth-replica-resume --no-ask --body auth-replica-resume@box-a: changed=1 seats=2 failed=1 (exit 0)" \
  && "$(cat "$T/prompt14")" != *spool-send* ]] \
  && pass "15 one note about the resume, sent outside the checker's window" || { fail "15 note: $(cat "$T/sent" 2>/dev/null)"; cat "$T/prompt14"; }
tm14 kill-server; reset; o="$(r14)"; rc=$?; ALL+="$o"
[[ $rc == 0 && ! -e "$T/calls14" && "$o" == *"no claude started: no tmux session on socket $sk14"*"the shell resume runs instead"* && "$(alog)" == "resume changed=1 dry=0" ]] \
  && pass "14b no tmux server: no claude is started, the shell resume runs" || { fail "14b no server rc=$rc log=$(alog) calls=$(cat "$T/calls14" 2>/dev/null)"; echo "$o"; }
# 16 (SPL-9904): c-701 is still marked stopped after RESUME-DONE 1
new12; mkdir -p "$T/lc"; echo "1 1" >"$T/lc/stopped.c-701"; echo 1 >"$T/checker.rc"; o1="$(r11)"; l1="$(alog)"
o2="$(t12 DRY_RUN=1)"; l2="$(alog)"; o3="$(t12)"; l3="$(alog)"; o4="$(r11)"; l4="$(alog)"; rm "$T/lc/stopped.c-701"; o5="$(t12)"; l5="$(alog)"; ALL+="$o1$o2$o3$o4$o5"
[[ "$l1" == checker && -z "$l2" && "$o2" == *"PLAN run the resume again for the seats still stopped: c-701"* && "$o3" == *"skip: the last fetch was"*"still stopped after a resume: c-701"* \
  && "$l3" == "resume changed=0 dry=0" && "$l4" == "resume changed=0 dry=0" && -z "$l5" ]] \
  && pass "16 a seat still stopped after RESUME-DONE 1: tried again by each next tick, once a tick, until its mark is gone" || { fail "16 left log=$l1/$l2/$l3/$l4/$l5"; echo "$o2"; echo "$o3"; }
rm -f "$T/checker.rc"
# 17 (SPL-10026): lc17 = one login check tick; $LC_HOME is the home it checks
printf '#!/usr/bin/env bash\n[[ "$1" == renew ]] || exec bash %q "$@"\nf=%q; sed -i s/1800000000000/1900000000000/g "$f"; echo "$(sha256sum "$f" | cut -c1-12) 1900000000000"\n' "$T/cred" "$SH/.claude/.credentials.json" >"$T/cred17"
printf '#!/usr/bin/env bash\necho "$2" >>%q\nf=%q\ncase "$2" in stat | ident) cat "$f" 2>/dev/null || echo "aaaaaaaaaaaa 1" ;; put) s="$(sha256sum | cut -c1-12)"; echo "$s 1900000000000" >"$f"; echo "$s" ;; esac\n' "$T/peer17.log" "$T/peer17.cred" >"$T/peer17"; chmod +x "$T/peer17"
lc17() { SNIPPET=do_spl_agent_login_check in_orc "${common[@]}" IN_ORC_RUN=spl-agent-login-check BOX_CRONS_ROLES=login-replica LOGIN_STATE_DIR="$T/lc17" LOGIN_AGENTS_CMD=true \
  LOGIN_CRED_CMD="env CRED_HOME=$LC_HOME bash $T/cred17" LOGIN_PEER_CMD="$T/peer17" LOGIN_PROBE_KICK_CMD=true LOGIN_EXPIRY_WARN_MIN=0 LOGIN_MODE_ENABLED=false LOGIN_PROBE_EVERY=0 \
  AUTH_REPLICA_ALLOW_WORKTREE=1 AUTH_REPLICA_CRED_CMD="$T/cred" CRED_HOME="$LC_HOME" CRED_AGENT_HOME="$LC_HOME" CRED_SUDO= CRED_SYNC_CNF="$CNF" FETCH_HOME="$SH" \
  AUTH_REPLICA_CHECKER_CMD="$T/checker" AUTH_REPLICA_RESUME_CMD="$T/resume" SPOOL_TEST= DRY_RUN=0 "$@" 2>&1; }
sender17() { reset; rm -rf "$T/lc17" "$T/peer17.log" "$T/peer17.cred"; mkclaude "$SH" 1800000000000 u-1; LC_HOME="$SH" lc17 LOGIN_PEERS=sat=satellite LOGIN_NOW=1799999400 "$@"; }
o="$(sender17)"; rc=$?; ALL+="$o"; wait_event 60 grep -qs "published" "$T/st/publish.log"
[[ $rc == 0 && "$o" == *"copied=1 "*"failed=0"* ]] && grep -q 1900000000000 "$T/pub/.claude/.credentials.json" && grep -q "published $(lab u-1)" "$T/st/publish.log" \
  && pass "17a a renewal tick leaves the hub's stored copy newer, no 5-minute row in between" || { fail "17a publish rc=$rc"; echo "$o"; cat "$T/st/publish.log"; }
ALL+="$(cat "$T/st/publish.log")"
o="$(sender17 HUB_MODE=down)"; rc=$?; ALL+="$o"; wait_event 60 grep -qs "FAILED" "$T/st/publish.log"
[[ $rc == 0 && "$o" == *"renewed "*"copied=1 "*"failed=0"* && "$(grep -c "FAILED the hub read" "$T/st/publish.log")" == 1 ]] && grep -qx put "$T/peer17.log" \
  && pass "17b the hub does not answer the publish: one log line, the renewal and the push count as done" || { fail "17b refused rc=$rc"; echo "$o"; cat "$T/st/publish.log"; }
reset; rm -rf "$T/lc17"; : >"$T/ar.log"; mkclaude "$SH" 1900000000000 u-1; mkclaude "$HH" 1800000000000 u-1; echo $(($(date +%s) - 60)) >"$T/st/replicator.last"
o="$(LC_HOME="$HH" lc17 LOGIN_PEERS= FAKE_PROBE=expired)"; ALL+="$o"; wait_event 60 grep -qs "changed=yes\|FAILED\|skip" "$T/st/replicator.log"; wait_event 60 grep -q checker "$T/ar.log"
cmp -s "$SH/.claude/.credentials.json" "$HH/.claude/.credentials.json" && grep -q "probes expired: fetching now" "$T/st/replicator.log" && [[ "$(alog)" == checker ]] \
  && pass "17c a probe that says expired installs the hub's newer login at once, a minute after the last fetch" || { fail "17c fetch log=$(alog)"; echo "$o"; cat "$T/st/replicator.log"; }
wait_event 60 env_idle "LOGIN_STATE_DIR=$T/lc17"; ALL+="$(cat "$T/st/replicator.log")"
d17() { r11 AUTH_REPLICA_FORCE=0 AUTH_REPLICA_DEAD_SHA="$(sha256sum "$HH/.claude/.credentials.json" | cut -c1-12)" "$@"; }
reset; mkclaude "$SH" 1900000000000 u-1; cp -a "$SH/.claude" "$SH/.claude.json" "$HH/"; echo 1000 >"$PEND"; o1="$(d17)"; l1="$(alog)"; b1="$(find "$HH" -name '*.bak-cred-*')"; rm "$PEND"
mkclaude "$HH" 1800000000000 u-1; o2="$(d17 AUTH_REPLICA_DEAD_SHA=aaaaaaaaaaaa)"; date +%s >"$T/st/replicator.last"; o3="$(d17)"; ALL+="$o1$o2$o3"
[[ "$o1" == *"the hub still holds the login"*"nothing installed"* && -z "$l1$b1" && "$o2" == *"is no longer here"* && "$o3" == *"skip: the last fetch was"*" s ago"* ]] && grep -q 1800000000000 "$HH/.claude/.credentials.json" && [[ -z "$(ls -A "$T/shm")" ]] \
  && pass "17d the same dead copy, a login replaced meanwhile, a fetch just made: nothing installed, no seat restarted" || { fail "17d log=$l1 bak=$b1"; printf '%s\n---\n%s\n---\n%s\n' "$o1" "$o2" "$o3"; }
rm "$T/st/replicator.last"; r11 HUB_MODE=untrusted >/dev/null; [[ -e "$T/st/untrusted" ]] && a=0 || a=1; r11 HUB_MODE=down >/dev/null; [[ -e "$T/st/untrusted" ]] && b=0 || b=1; r11 >/dev/null; [[ ! -e "$T/st/untrusted" ]] && c=0 || c=1
[[ $a$b$c == 000 ]] && pass "17e the untrusted mark: written on the hub's word, kept while it is silent, gone with the next fetch" || fail "17e untrusted mark $a$b$c"
# 18 (SPL-8508): c-701 in pane %11, the real resume action on stub panes; the
# cursor already stands on the wanted row, so the answer is one Enter.
dlg18() { printf '  This session belongs to another account\n  Started as    %s\n  Logged in as  %s\n    Exit Claude Code\n    Change login\n    Copy to %s and continue\n  ❯ Continue, and don'"'"'t ask again for %s → %s\n  enter to confirm · esc to exit\n' "$1" "$2" "$2" "$1" "$2"; }
printf 'history\n────────────────\n❯ \n────────────────\n  ? for shortcuts\n' >"$T/box18"
printf '#!/bin/sh\necho "$1 $2" >>%q\n[ "$2" != Enter ] || cp %q %q\n' "$T/keys18" "$T/box18" "$T/pane18" >"$T/k18"
printf '#!/bin/sh\necho "$*" >>%q\n' "$T/acts18" >"$T/act18"; chmod +x "$T/k18" "$T/act18"
new18() { reset; rm -rf "$T/lc" "$T/keys18" "$T/sent" "$T/acts18"; echo "c-701 999999701 %11" >"$T/agents18"; dlg18 "$@" >"$T/pane18"
  trust "$M1" "$M2"; mkclaude "$SH" 1900000000000 u-1; cp -a "$SH/.claude" "$SH/.claude.json" "$HH/"; }
t18() { r11 AUTH_REPLICA_RESUME_CMD= SPOOL_TEST= LOGIN_AGENTS_CMD="cat $T/agents18" LOGIN_CAPTURE_CMD="cat $T/pane18 #" LOGIN_TURN_CMD="echo ok #" AUTH_REPLICA_KEYS_CMD="$T/k18" \
  LOGIN_KILL_CMD="$T/act18 kill" LOGIN_RESTORE_CMD="$T/act18 restore" LOGIN_ALERT_TO=c-001 LOGIN_FROM=c-009 AUTH_REPLICA_READY_WAIT=3 START_CHECK_POLL=0.1 "$@"; }
# the way a tick ends: <label>|<its exit>|<a word of its own line>|<its environment>
while IFS='|' read -r l want word e; do read -r -a ev <<<"$e"
  new18 "$M1" "$M2"; date +%s >"$T/st/replicator.last"; o="$(t18 "${ev[@]}")"; rc=$?; ALL+="$o"
  new18 "$M1" "$M3"; date +%s >"$T/st/replicator.last"; o1="$(t18 "${ev[@]}")"; r1=$?; o2="$(t18 "${ev[@]}")"; r2=$?; ALL+="$o1$o2"
  a=0; [[ $rc == "$want" && "$o" == *"$word"* && "$o" == *"c-701: parked on Claude's account dialog"*"answered"* && "$o" == *"auth-replicator: auth-replica-resume@box-a: parked seats only: seats=1 failed=0 parked=1"* ]] || a=1
  [[ "$r1$r2" == "$want$want" && "$o1" == *"failed=1 parked=1"* && "$o2" == *"was sent before; not again"* && "$(grep -c -- '--kind blocker' "$T/sent" 2>/dev/null)" == 1 && ! -e "$T/keys18" && ! -e "$T/acts18" && "$o$o1$o2" != *@example* ]] || a=1
  ((a == 0)) && pass "18$l: the parked seat answered, or reported once in two ticks, the tick's exit $want kept" || { fail "18$l rc=$rc/$r1/$r2"; printf '%s\n---\n%s\n---\n%s\n' "$o" "$o1" "$o2"; }
done <<'WAYS'
a a skipped tick|0|skip: the last fetch was|AUTH_REPLICA_FORCE=0
b an own_copy refusal|0|the hub answers own_copy|HUB_MODE=own
c a failed fetch|1|FAILED the fetch|HUB_MODE=down
d a failed sync|1|fetched acct-x|AUTH_REPLICA_SYNC_CMD=false
e a dead login's own tick|0|is no longer here|AUTH_REPLICA_DEAD_SHA=aaaaaaaaaaaa
WAYS
# once a tick: none after a resume that ran (shell or checker), one after a 75
p18() { : >"$T/parked.log"; ALL+="$("$@")"; grep -c . "$T/parked.log"; }
new12; n1="$(p18 r11)"; n2="$(p18 r11)"; n3="$(p18 t12)"; n4="$(p18 r11 DRY_RUN=1)"; d4="$(cat "$T/parked.log")"; mkclaude "$HH" 1800000000000 u-1; echo 75 >"$T/checker.rc"; n5="$(p18 r11)"; rm -f "$T/checker.rc"
[[ "$n1$n2$n3$n4$n5" == 00111 && "$d4" == "parked dry=1" ]] && pass "18f once a tick: a resume that ran is the look; a skip, a dry run and a resume that did not run get their own" || fail "18f looks $n1$n2$n3$n4$n5 '$d4'"
new18 "$M1" "$M2"; o="$(t18 DRY_RUN=1)"; rc=$?; ALL+="$o"
[[ $rc == 0 && "$o" == *"PLAN answer Claude's account dialog c-701"* && ! -e "$T/keys18" && ! -e "$T/sent" ]] && pass "18g a dry run plans the answer, types and sends nothing" || { fail "18g dry rc=$rc"; echo "$o"; }
new18 "$M1" "$M2"; mkdir -p "$T/lc/tick.lock"; o="$(t18 HUB_MODE=down)"; rc=$?; ALL+="$o"
[[ $rc == 1 && "$(grep -c 'WARN the look' <<<"$o")" == 1 && "$o" == *"WARN the look at the parked seats failed (exit 75)"* && ! -e "$T/keys18" ]] && pass "18h the look fails: one WARN, the tick's exit kept, no keys" || { fail "18h look fails rc=$rc"; echo "$o"; }
new18 "$M1" "$M2"; cat "$T/box18" >>"$T/pane18"; o1="$(t18 HUB_MODE=own)"; : >"$T/agents18"; o2="$(t18 HUB_MODE=own)"; ALL+="$o1$o2"
[[ "$o1$o2" == *own_copy* && "$o1$o2" != *parked* && ! -e "$T/keys18" && ! -e "$T/sent" ]] && pass "18i a quoted dialog, or no live seat: no line, no keys" || { fail "18i quiet"; echo "$o1"; echo "$o2"; }
# 19 (SPL-10460): a login that can renew itself is not replaced by, or published as, one that cannot; its loss is a blocker
CF=.claude/.credentials.json; SENT19() { grep -c -- '--kind blocker' "$T/sent" 2>/dev/null; }
# 19a the chain of 2027-01-02: the source strips itself and publishes; the box that renews ($HH) fetches
reset; rm -f "$T/sent"; mkclaude "$SH" 1900000000000 u-1; cp -a "$SH/.claude" "$SH/.claude.json" "$HH/"; publ DRY_RUN=0 >/dev/null; cp -a "$T/pub" "$T/pub19"; : >"$HLOG"; nort "$SH/$CF"; rm "$T/st/publish.last"
o="$(publ DRY_RUN=0 CRED_HOME="$SH")"; rc=$?; o0="$(publ DRY_RUN=0 CRED_HOME="$SH" SPOOL_LOGIN_RENEW=0)"; rm -f "$T/st/login.state"; cp "$SH/$CF" "$T/pub/.claude/"; o2="$(r11 FETCH_HOME="$T/pub")"; r2=$?; ALL+="$o$o0$o2"
[[ $rc == 0 && "$o" == *"has no renewal token: such a copy is never published"* && "$o0" == *"never published"* && ! -s <(grep '^auth-replica publish' "$HLOG") ]] && hasrt "$T/pub19/$CF" \
  && pass "19a a source that dropped its own renewal token publishes nothing, whatever box.env says" || { fail "19a stripped publish rc=$rc"; echo "$o"; cat "$HLOG"; }
[[ $r2 == 0 && "$(SENT19)" -eq 0 ]] && hasrt "$HH/$CF" && pass "19a the box that renews fetches such a copy: its renewal token stays, no blocker" || { fail "19a token gone rc=$r2"; echo "$o2"; }
rm -rf "$T/pub19"
# 19b jq fails: nothing published; an empty token is none
reset; mkclaude "$SH" 1900000000000 u-1; printf '#!/usr/bin/env bash\n[[ "$1" == renewal ]] && exit 1\nexec bash %q "$@"\n' "$T/cred" >"$T/cred19"
o="$(publ DRY_RUN=0 AUTH_REPLICA_CRED_CMD="$T/cred19")"; rc=$?; jq -c '.claudeAiOauth.refreshToken = ""' "$SH/$CF" >"$T/c" && cp "$T/c" "$SH/$CF"; o2="$(publ DRY_RUN=0)"; r2=$?; ALL+="$o$o2"
[[ $rc == 1 && "$o" == *"cannot be told"*"nothing published"* && $r2 == 0 && "$o2" == *"never published"* && ! -s "$HLOG" ]] && pass "19b a token that cannot be told = exit 1, an empty one = none: neither is published" || { fail "19b rc=$rc/$r2"; echo "$o"; echo "$o2"; }
# 19c the alarm: one blocker to the holder and one to the orchestrator, once per login and end time, also on a tick that skips
new19() { reset; rm -f "$T/sent"; mkclaude "$SH" 1900000000000 u-1; cp -a "$SH/.claude" "$SH/.claude.json" "$HH/"; nort "$SH/$CF"; nort "$HH/$CF"; }
new19; o0="$(r11 LOGIN_ALERT_TO=c-002 DRY_RUN=1)"; n0="$(SENT19)"; r11 LOGIN_ALERT_TO=c-002 LOGIN_SEND=false >/dev/null; o="$(r11 LOGIN_ALERT_TO=c-002)"; rc=$?; n1="$(SENT19)"; r11 LOGIN_ALERT_TO=c-002 AUTH_REPLICA_FORCE=0 >/dev/null; n2="$(SENT19)"; s="$(cat "$T/sent" 2>/dev/null)"
mkclaude "$SH" 1950000000000 u-1; nort "$SH/$CF"; r11 LOGIN_ALERT_TO=c-002 >/dev/null; n3="$(SENT19)"; ALL+="$o0$o$s"
[[ $rc == 0 && "$o0" == *"PLAN a blocker to c-002"*"PLAN a blocker to orchestrator"* && "${n0:-0}|$n1|$n2|$n3" == "0|2|2|4" && "$s" == *"--to c-002 "*"ends at 2030-03-17T17:46:40Z"*"--to orchestrator "* ]] \
  && pass "19c no renewal token on the box that renews: one blocker each to the holder and the orchestrator, with the end time; a failed send is tried again; again only for a later login" || { fail "19c alarm rc=$rc n=$n0|$n1|$n2|$n3"; echo "$o"; echo "$s"; }
new19; r11 LOGIN_ALERT_TO=orchestrator >/dev/null; r11 LOGIN_ALERT_TO=orchestrator >/dev/null; n1="$(SENT19)"
[[ "$n1" == 1 ]] && pass "19c no lease holder: one blocker, to the orchestrator" || fail "19c orchestrator alone n=$n1"
# 19d a box that does not renew takes the stripped file and raises nothing; a real renewal installs on both
new19; rtok "$HH/$CF"; printf '%s=0\n' "$RK" >"$T/spool/box.env"; o="$(r11)"; rc=$?; hasrt "$HH/$CF" && a=1 || a=0
mkclaude "$SH" 1950000000000 u-1; o1="$(r11)"; grep -q 1950000000000 "$HH/$CF" || a=1; hasrt "$HH/$CF" && a=1; : >"$T/spool/box.env"; mkclaude "$HH" 1900000000000 u-1; o2="$(r11)"; ALL+="$o$o1$o2"
[[ $rc == 0 && $a == 0 && "$o" != *"kept the target"* && "$(SENT19)" -eq 0 ]] && cmp -s "$SH/$CF" "$HH/$CF" && pass "19d $RK=0: the stripped file is installed, no blocker; a renewal with a later expiry installs on both" || { fail "19d rc=$rc a=$a"; echo "$o"; echo "$o1"; echo "$o2"; }
[[ "$ALL" != *"$SECRET"* ]] && pass "no output line carries the token" || fail "an output line carries the token"
echo "=== spl-auth-replica: $fails failure(s) ==="
((fails == 0))
