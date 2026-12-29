#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_agent_login_check (the agent login self-heal) on a temp root:
# fixture agents, panes, transcripts and two credential files ("here" and one
# peer), with claude -p, kill, the restore and the send all
# stubbed; every call lands in $T/calls.
#   1. a healthy box: 0 actions (only the probe runs), one summary line
#   2. control: one pane on "Login expired" with an API-error transcript ->
#      its pane (the wrapper) and its own pid stopped, ONE restore of that
#      id, one alert
#   3. the words on a pane whose transcript is fine: not stuck
#   4. a dead login here (the refresher) with a live one on the peer: the
#      peer's is pulled once (temp + mv, .bak-login-<UTC> kept, mode 600),
#      the re-probe is ok, the stuck seat restored, one "pulled peer" alert
#      line; DRY_RUN=1 plans it and changes nothing; a limited login here
#      pulls nothing (10-14: the refresher expired, its peer live, 5 lanes
#      stopped on "Login expired")
#   5. the peer's newer login does not work either -> no pull: alert only
#   6. both boxes limited -> no copy, no stop, one alert; the same state on the
#      next tick sends nothing (deduplicated)
#   7. this box newer and working: pushed TO the peer (temp + mv,
#      .bak-login-<UTC> kept, mode 600); no credential content in any
#      output, call or state
#   8. DRY_RUN=1 plans and changes nothing; the live spool root is refused
#   9. the cred script refuses an input that is no Claude login
#  10. the peers come from box.env (SPOOL_LOGIN_PEERS, a comma list); none
#      named there = no peer is asked
#  11. this box works but the peer's credential is newer and works there:
#      the peer's is pulled (copied=1, .bak-login-<UTC>, mode 600) and never
#      overwritten (10-25: a peer's renewal kills the older copy here at the
#      next refresh); DRY_RUN=1 plans it; the peer's newer one does not work
#      there -> not pulled, reported
#  12. two stuck seats: stop + restore per seat, in order, one id each
#  13. two ticks on a healthy box = 0 stops
#  14. a second call inside the cool-down = 0 stops (control: cool-down 0
#      stops again); the cool-down is read from cnf
#  15. concurrent calls: one runs (a held lock skips; two at once = one stop)
#  16. a stuck seat the restore cannot bring back (worktree gone) is never
#      stopped; reported
#  17. the pane re-read right before the stop: recovered = left alone; claude
#      gone and a bare shell = restored without a stop
#  18. early warning (spec 132 section 3): expiry in 59 min warns and alerts
#      once, the same state on the next tick sends nothing, 61 min is quiet,
#      a renewal clears it; the sample log (cred.log) gets one line per
#      change, sha prefix and expiresAt only
#  19. a peer with no credential to read (unreachable): one alert per state
#  20. a seat parked on the usage-limit choice dialog (banner 9 non-blank
#      lines up, above the dialog) with an API-error transcript is stuck;
#      controls: the same pane with an ok transcript, and a banner 9 lines up
#      with no dialog under it, are not
#  21. SPL-5695: box.env SPOOL_LOGIN2_PEER -> the peer sync runs in the tick,
#      both directions, under the tick's own lock; the pool enabled -> the
#      login mode runs and writes its line; neither without its setting
#  22. SPL-6100: the cached probe (LOGIN_PROBE_EVERY) is reused only for the
#      credential it was probed with: an expired probe, then a new credential
#      -> re-probed (ok), not the cached expired; the same credential inside
#      LOGIN_PROBE_EVERY -> cached as before; an old probe file with no
#      credential key -> one re-probe, then cached
#  23. r90-01: with only this action's file and spool-env.inc.sh sourced and
#      LEASE_ORCH=c-007, _lc_alert_from prints c-007 (the guard loads
#      spl_owner_digest_lease_conf)
#  24. SPL-7898 early renew: the refresher whose credential expires in 10 min
#      renews it in a throwaway copy (expiresAt set to now there), writes it
#      here (.bak-login-<UTC>, mode 600, the copy's folder gone) and pushes it
#      to the peer in the same tick; controls: 30 min left, no peers, the
#      lead 0, DRY_RUN=1 (plans only); a failed renew (the probe in the copy
#      expired, or the copy not renewed) writes nothing, warns, and is tried
#      once per credential; the live login changed meanwhile, but not to a
#      newer one: the renewed one is written; no credential content in any
#      output, call or state
#  25. SPL-9185: the tick writes its state dir to <wd>/login-state.dir, where
#      a watchdog run from a private clone finds the probe; no wd dir = none
#  26. SPL-9237 the renewal race, with a stub vendor that ends the old access
#      token when it renews and revokes the whole sign-in when a renewal token
#      is used twice, and a stub claude that behaves as measured on the CLI
#      2.1.346 and 2.1.357 (a 401 -> <folder>.lock, re-read, refresh): a live
#      seat that calls during the renewal waits, takes the new login and
#      works; red control: with the lock ignored the sign-in is revoked and
#      the login emptied. A held lock: not started, the token not used, tried
#      again; so is a claude that cannot start. A try that used the token and
#      got no answer is never repeated, nor one whose marker cannot be
#      written. A newer login written meanwhile stays, the renewed one kept as
#      .bak-login-<UTC>; one that cannot be written stays in its folder; each
#      try and its end is a line of cron.log. With the real probe line
#      (timeout in it): a TERM to the renew pid, to its group, or to
#      cron-no-stack.sh above it, after the token was used: the lock stays
#      held and fresh, the renewed login ends in the live file; a hung claude
#      is still ended by the probe's timeout. A login replaced while the renew
#      waits for the lock: not started
#  27. SPL-9303 the kick's real start line, with a stub ./run in a stub tree:
#      once the tick has closed its lock the started probe gets it at once, and
#      the tick's output pipe is closed while the probe still runs; red
#      control: the old start (a background and-list, whose subshell kept both)
#  28. SPL-9360 the kick's real start through the real ./run, on a scratch
#      tmux server: the probe claude runs in its own window renewal-probe@box1,
#      never detached, and the window closes when it ends
#  29. SPL-9559 a peer whose box.env says SPOOL_LOGIN_RENEW=0: the pushed login
#      lands there without its renewal token (copied=1, failed=0), this box
#      keeps it; the next tick copies nothing and warns nothing; another login
#      of the same expiry still warns. Controls: no key, or =1: both keys kept,
#      the same bytes. put there: an input with no renewal token is refused, a
#      value that is not 0 or 1 or a box.env that cannot be read writes
#      nothing; quotes, export, a comment and the last line are read. Another
#      login lands there and its sha is answered: failed=1, never copied=1
#  30. SPL-10026 the Auth Replicator at once: a renewal starts one publish,
#      after the push; a probe that says expired one fetch, at most one a
#      minute. Controls, nothing started: no role, the untrusted mark, a dry
#      run, a probe that says ok, limited or unknown. The ticks themselves:
#      spl-auth-replica.tst.sh case 17
#  31. SPL-10288 the cost of this file, counted in processes, never seconds: one
#      tick loads only the run files it needs and starts no sudo; controls: all
#      run files loaded, a box with no box.env; no function was missing
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# Only the run file under test, which sources the others it needs: loading all
# of them cost 0.7 s in each of about 130 ticks (SPL-10288).
export IN_ORC_RUN=spl-agent-login-check MISSING="$T/missing"
command_not_found_handle() { [[ "$1" != @(spl|spool|do|ai|_lc)_* ]] || echo "$1" >>"$MISSING"; return 127; }
export -f command_not_found_handle

CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
mkdir -p "$T/bin" "$T/panes" "$T/turn" "$T/gone" "$T/panecmd"
# The pane text; from a pane's second read on (the re-read right before the
# stop) its ".later" file when there is one.
cat >"$T/bin/capture" <<EOF
#!/bin/sh
n=\$(cat "$T/panes/\$1.n" 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n >"$T/panes/\$1.n"
if [ "\$n" -ge 2 ] && [ -f "$T/panes/\$1.later" ]; then cat "$T/panes/\$1.later"; else cat "$T/panes/\$1" 2>/dev/null; fi
EOF
cat >"$T/bin/gone" <<EOF
#!/bin/sh
[ -f "$T/gone/\$1" ]
EOF
cat >"$T/bin/panecmd" <<EOF
#!/bin/sh
cat "$T/panecmd/\$1" 2>/dev/null || echo claude
EOF
cat >"$T/bin/turn" <<EOF
#!/bin/sh
cat "$T/turn/\$1" 2>/dev/null || echo ok
EOF
printf '#!/bin/sh\necho "kill $*" >>"%s/calls"\n' "$T" >"$T/bin/kill"
cat >"$T/bin/restore" <<EOF
#!/bin/sh
echo "restore ids=\$IDENTITY_RESTORE_IDS dry=\$DRY_RUN" >>"$T/calls"
# RESTORE_GATE=FILE: the restore waits (at most 20 s) until FILE exists, so a
# test decides when the tick holding the lock may finish.
if [ -n "\${RESTORE_GATE:-}" ]; then i=0; while [ ! -f "\$RESTORE_GATE" ] && [ \$i -lt 200 ]; do sleep 0.1; i=\$((i + 1)); done; fi
for i in \$IDENTITY_RESTORE_IDS; do echo "STARTED \$i: claude session s in /w [%9]"; done
EOF
cat >"$T/bin/send" <<EOF
#!/bin/sh
echo "send \$*" >>"$T/calls"
EOF
# The peer: the same cred script against the peer's file and probe.
cat >"$T/bin/peer" <<EOF
#!/bin/sh
echo "peer \$1 \$2" >>"$T/calls"
LOGIN_BOX_ENV="$T/peer/box.env" LOGIN_CRED_FILE="$T/peer/cred.json" LOGIN_PROBE_CMD="cat '$T/peer/probe'" exec bash "$CRED" "\$2"
EOF
chmod +x "$T/bin/"*

# cred FILE MARK EXPIRES-MS: a fake login; MARK goes into the refresh token.
cred() { mkdir -p "${1%/*}"; printf '{"claudeAiOauth":{"accessToken":"at-%s","refreshToken":"rt-%s-secret","expiresAt":%s}}\n' "$2" "$2" "$3" >"$1"; chmod 600 "$1"; }
# The probe here answers from the credential it finds: GOOD works.
PROBE_HERE="echo probe >>'$T/calls'; grep -q rt-GOOD '$T/here/cred.json' && echo ok || cat '$T/here/probe-dead'"

# rec ID: an identity record the restore can resume (session, worktree, and
# the transcript in the agent user's home, $T/home).
rec() {
  local wt="$T/wt/$1" slug
  mkdir -p "$wt" "$T/spool/agents"
  slug="$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$T/home/.claude/projects/$slug"; touch "$T/home/.claude/projects/$slug/s-$1.jsonl"
  printf '{\n "id": "%s",\n "kind": "claude",\n "session_id": "s-%s",\n "worktree": "%s"\n}\n' "$1" "$1" "$wt" >"$T/spool/agents/$1.json"
}
reset() {
  rm -rf "$T/spool" "$T/state" "$T/here" "$T/peer" "$T/calls" "$T/panes/"* "$T/turn/"* "$T/gone/"* "$T/panecmd/"* "${T:?}/wt" "${T:?}/home"
  # an empty box.env here too: for a missing one the cred script asks sudo, 6 times a tick
  mkdir -p "$T/spool/dispatch" "$T/here" "$T/peer"; touch "$T/calls" "$T/peer/box.env" "$T/spool/box.env"
  rec c-701; rec c-702
  echo "c-002@box1 1791742397" >"$T/spool/dispatch/lease"
  echo "LEASE_ORCH=c-001" >"$T/spool/dispatch/lease.conf"
  printf 'c-701 999999701 %%11\nc-702 999999702 %%12\n' >"$T/agents"
  printf 'working on it\n  ✻ Thinking… (3s)\n' >"$T/panes/%11"; cp "$T/panes/%11" "$T/panes/%12"
  echo "Failed to authenticate: OAuth session expired and could not be refreshed" >"$T/here/probe-dead"
  cred "$T/here/cred.json" GOOD 2000; cred "$T/peer/cred.json" GOOD 2000; echo ok >"$T/peer/probe"
}
stuck_login() { printf 'old text\nLogin expired · Please run /login\n' >"$T/panes/$1"; echo error >"$T/turn/$2"; }

tick() {
  local pa=(LOGIN_PEERS="sat=satellite")
  [ -z "${NOPEERS:-}" ] || pa=()
  SNIPPET='do_spl_agent_login_check' in_orc SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" "${pa[@]}" SPOOL_BOX_TAG=box1 LOGIN_STATE_DIR="$T/state" \
    LOGIN_AGENTS_CMD="cat '$T/agents'" LOGIN_CAPTURE_CMD="$T/bin/capture" LOGIN_TURN_CMD="$T/bin/turn" \
    LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" LOGIN_SEND="$T/bin/send" \
    LOGIN_CRED_CMD="env LOGIN_CRED_FILE=$T/here/cred.json LOGIN_SUDO=${CRED_SU:-} bash $CRED" LOGIN_PROBE_CMD="$PROBE_HERE" \
    LOGIN_PEER_CMD="${PEER_CMD:-$T/bin/peer}" LOGIN_GONE_CMD="$T/bin/gone" LOGIN_PANECMD_CMD="$T/bin/panecmd" LOGIN_AGENT_HOME="$T/home" \
    LOGIN_PROBE_KICK_CMD="echo \"\$1\" >>'$T/kicks'" LOGIN_PROBE_EVERY="${EVERY:-0}" LOGIN_EXPIRY_WARN_MIN="${WARN_MIN:-0}" LOGIN_NOW="${NOW:-}" DRY_RUN="${DRY:-0}" 2>&1
}
acts() { grep -vcE '^(probe|peer [^ ]+ (stat|probe|ident))$' "$T/calls"; }
leaks() { grep -rlE 'rt-[A-Z]+-secret|at-[A-Z]+' "$@" 2>/dev/null | grep -v '/cred.json' | grep -vc 'bak-login'; }

# 1. healthy
reset
out="$(tick)"; rc=$?
[ "$rc" = 0 ] && [ "$(acts)" = 0 ] && grep -q 'probe=ok stuck_login=0 stuck_limit=0 copied=0 stopped=0 restored=0 failed=0 alerted=0$' <<<"$out" \
  && pass "1. a healthy box: 0 actions, one summary line" || fail "1. healthy (rc $rc: $out; calls: $(cat "$T/calls"))"
[ "$(grep -c '^probe$' "$T/calls")" = 1 ] && pass "1. ...the probe ran once" || fail "1. probes: $(cat "$T/calls")"

# 2. control: one stuck pane
reset; stuck_login %12 999999702
out="$(tick)"; rc=$?
[ "$rc" = 0 ] && grep -qx 'kill pane %12' "$T/calls" && grep -qx 'kill TERM 999999702' "$T/calls" && [ "$(grep -c '^kill' "$T/calls")" = 2 ] \
  && [ "$(grep -n '' "$T/calls" | grep -E 'kill pane|kill TERM' | cut -d: -f2 | tr '\n' ' ')" = "kill pane %12 kill TERM 999999702 " ] \
  && pass "2. the stuck agent's pane, then its own pid, are stopped, and only its" || fail "2. stop (rc $rc: $out; $(cat "$T/calls"))"
grep -qx 'restore ids=c-702 dry=0' "$T/calls" && [ "$(grep -c '^restore' "$T/calls")" = 1 ] \
  && [ "$(grep -n '' "$T/calls" | grep -E '^[0-9]+:(kill TERM|restore)' | cut -d: -f2 | cut -c1-9 | tr '\n' ' ')" = "kill TERM restore i " ] \
  && pass "2. ONE restore of c-702, after the stop" || fail "2. restore ($(cat "$T/calls"))"
grep -q '^send .*--to c-002 --kind note .*stuck panes before: 1 login, 0 limit.*stopped 1, restored 1' "$T/calls" \
  && grep -q 'stopped=1 restored=1 failed=0 alerted=1' <<<"$out" \
  && pass "2. one alert to the dispatch holder with the counts" || fail "2. alert ($out; $(cat "$T/calls"))"

# 3. the words on a pane, transcript fine
reset; printf 'we discussed: Login expired · Please run /login\n' >"$T/panes/%11"
out="$(tick)"
[ "$(acts)" = 0 ] && grep -q 'stuck_login=0' <<<"$out" && pass "3. the words alone are not a stuck pane" || fail "3. ($out; $(cat "$T/calls"))"

# 4. dead here, live on the peer: the refresher pulls the peer's
reset; cred "$T/here/cred.json" DEAD 1000; stuck_login %11 999999701
psha="$(sha256sum "$T/peer/cred.json" | cut -c1-12)"
out="$(tick)"; rc=$?
cmp -s "$T/here/cred.json" "$T/peer/cred.json" && grep -q 'peer satellite get' "$T/calls" && ! grep -q 'peer satellite put' "$T/calls" \
  && grep -q 'probe=ok stuck_login=1 stuck_limit=0 copied=1 stopped=1 restored=1 failed=0 alerted=1' <<<"$out" \
  && pass "4. a dead login here, live on the peer: pulled, re-probe ok, the stuck seat restored" || fail "4. (rc $rc: $out; $(cat "$T/calls"))"
[ "$(grep -c "^- pulled peer sat $psha because own probe expired$" "$T/calls")" = 1 ] && grep -q '^send .*claude login expired -> ok' "$T/calls" \
  && pass "4. one alert line: pulled peer <tag> <sha12> because own probe expired" || fail "4. alert ($(cat "$T/calls"))"
b="$(find "$T/here" -maxdepth 1 -name 'cred.json.bak-login-*' | wc -l)"
[ "$b" = 1 ] && grep -q rt-DEAD "$T/here/"cred.json.bak-login-* && [ "$(stat -c %a "$T/here/cred.json")" = 600 ] \
  && [ -z "$(find "$T/here" -maxdepth 1 -name '.cred-in*')" ] && grep -q rt-GOOD-secret "$T/peer/cred.json" \
  && pass "4. the dead one kept as .bak-login-<UTC>, mode 600, no temp file, the peer's untouched" || fail "4. backup ($(ls -la "$T/here"))"
printf '%s\n' "$out" >"$T/out4"
[ "$(leaks "$T/out4" "$T/calls" "$T/state")" = 0 ] && pass "4. no credential content in any output, call or state" || fail "4. leak"
reset; cred "$T/here/cred.json" DEAD 1000; stuck_login %11 999999701
out="$(DRY=1 tick)"
grep -q rt-DEAD-secret "$T/here/cred.json" && [ "$(acts)" = 0 ] && grep -q 'PLAN pull the credential of sat -> here' <<<"$out" \
  && pass "4. DRY_RUN=1 plans the pull and changes nothing" || fail "4. dry ($out; $(cat "$T/calls"))"
reset; cred "$T/here/cred.json" LIM 1000; echo "You've hit your weekly limit · resets Oct 14, 8pm" >"$T/here/probe-dead"
out="$(tick)"
grep -q rt-LIM-secret "$T/here/cred.json" && ! grep -qE 'peer [^ ]+ (get|put)' "$T/calls" && grep -q 'probe=limited .*copied=0' <<<"$out" \
  && pass "4. control: a limited login here pulls nothing" || fail "4. limited ($out; $(cat "$T/calls"))"

# 5. the peer is dead too
reset; cred "$T/here/cred.json" DEAD 1000; cred "$T/peer/cred.json" DEAD2 3000
echo "OAuth session expired and could not be refreshed" >"$T/peer/probe"; stuck_login %11 999999701
out="$(tick)"
grep -q rt-DEAD-secret "$T/here/cred.json" && ! grep -qE '^(kill|restore|close)|peer [^ ]+ (get|put)' "$T/calls" && grep -q '^send ' "$T/calls" \
  && grep -q 'copied=0 stopped=0 restored=0 failed=0 alerted=1' <<<"$out" \
  && pass "5. no working login anywhere: no copy, no stop, an alert only" || fail "5. ($out; $(cat "$T/calls"))"

# 6. both limited: alert once, then nothing
reset; cred "$T/here/cred.json" LIM 1000; cred "$T/peer/cred.json" LIM2 3000
echo "You've hit your weekly limit · resets Oct 14, 8pm" >"$T/here/probe-dead"; cp "$T/here/probe-dead" "$T/peer/probe"
printf "You've hit your weekly limit · resets Oct 14\n 1. Stop and wait for limit to reset\n" >"$T/panes/%11"; echo error >"$T/turn/999999701"
out="$(tick)"
grep -q 'probe=limited stuck_login=0 stuck_limit=1 copied=0 stopped=0' <<<"$out" && [ "$(grep -c '^send ' "$T/calls")" = 1 ] \
  && ! grep -qE '^(kill|restore)|put' "$T/calls" && pass "6. both limited: no copy loop, no stop, one alert" || fail "6. ($out; $(cat "$T/calls"))"
out="$(tick)"
[ "$(grep -c '^send ' "$T/calls")" = 1 ] && grep -q 'alerted=0' <<<"$out" && pass "6. the same state next tick sends nothing" || fail "6. dedup ($out; $(cat "$T/calls"))"

# 7. here newer and working: pushed to the peer
reset; cred "$T/here/cred.json" GOOD 5000; cred "$T/peer/cred.json" OLD 2000
out="$(tick)"
cmp -s "$T/here/cred.json" "$T/peer/cred.json" && grep -q 'peer satellite put' "$T/calls" && grep -q 'copied=1 stopped=0' <<<"$out" \
  && grep -q '^- pushed the credential here -> sat' "$T/calls" \
  && pass "7. the newer working login here is pushed to the peer" || fail "7. ($out; $(cat "$T/calls"))"
b="$(find "$T/peer" -maxdepth 1 -name 'cred.json.bak-login-*' | wc -l)"
[ "$b" = 1 ] && grep -q rt-OLD "$T/peer/"cred.json.bak-login-* && [ "$(stat -c %a "$T/peer/cred.json")" = 600 ] \
  && [ -z "$(find "$T/peer" -maxdepth 1 -name '.cred-in*')" ] \
  && pass "7. the old one kept as .bak-login-<UTC>, mode 600, no temp file left" || fail "7. backup ($(ls -la "$T/peer"))"
printf '%s\n' "$out" >"$T/out7"
[ "$(leaks "$T/out7" "$T/calls" "$T/state")" = 0 ] && pass "7. no credential content in any output, call or state" || fail "7. leak: $(grep -rlE 'rt-|at-' "$T/out7" "$T/calls" "$T/state")"
cp "$T/calls" "$T/calls7"; out="$(tick)"
[ "$(grep -c 'put' "$T/calls")" = 1 ] && grep -q 'copied=0' <<<"$out" && pass "7. in sync: the next tick pushes nothing" || fail "7. resync ($out)"

# 8. DRY_RUN=1 and the guard
reset; cred "$T/here/cred.json" GOOD 5000; cred "$T/peer/cred.json" OLD 2000; stuck_login %11 999999701
out="$(DRY=1 tick)"
grep -q rt-OLD-secret "$T/peer/cred.json" && [ "$(acts)" = 0 ] && grep -q 'PLAN push the credential here -> sat' <<<"$out" \
  && grep -q 'PLAN stop c-701 (pane %11' <<<"$out" && grep -q '^PLAN alert to c-002' <<<"$out" \
  && pass "8. DRY_RUN=1 plans and changes nothing" || fail "8. dry ($out; $(cat "$T/calls"))"
out="$(SNIPPET='do_spl_agent_login_check' in_orc SPOOL_LIVE_ROOT="$T/live" SPOOL_ROOT="$T/live" SPOOL_TEST_GUARD_LOG= LOGIN_STATE_DIR="$T/state" 2>&1)"; rc=$?
[ "$rc" = 96 ] && grep -q REFUSED <<<"$out" && pass "8. the live spool root (a stand-in) is refused under SPOOL_TEST" || fail "8. guard (rc $rc: $out)"

# 9. put refuses a non-login
reset
out="$(echo '{"x":1}' | LOGIN_CRED_FILE="$T/here/cred.json" LOGIN_SUDO='' bash "$CRED" put 2>&1)"; rc=$?
[ "$rc" = 1 ] && grep -q 'no Claude login' <<<"$out" && grep -q rt-GOOD "$T/here/cred.json" \
  && pass "9. put refuses an input that is no Claude login" || fail "9. (rc $rc: $out)"

# 10. peers from box.env
reset; cred "$T/here/cred.json" GOOD 5000; cred "$T/peer/cred.json" OLD 2000
out="$(NOPEERS=1 tick)"
! grep -q '^peer ' "$T/calls" && grep -q 'copied=0' <<<"$out" && pass "10. control: no peer in box.env, none asked" || fail "10. control ($out; $(cat "$T/calls"))"
echo "SPOOL_LOGIN_PEERS=sat=satellite,bad" >"$T/spool/box.env"
out="$(NOPEERS=1 tick)"
cmp -s "$T/here/cred.json" "$T/peer/cred.json" && grep -q 'copied=1' <<<"$out" \
  && pass "10. SPOOL_LOGIN_PEERS in box.env names the peer" || fail "10. box.env ($out; $(cat "$T/calls"))"

# 11. a newer working peer credential is pulled even while this box works
reset; cred "$T/here/cred.json" GOOD 1000; cred "$T/peer/cred.json" GOODNEW 5000
psha="$(sha256sum "$T/peer/cred.json" | cut -c1-12)"
out="$(tick)"; rc=$?
cmp -s "$T/here/cred.json" "$T/peer/cred.json" && grep -q rt-GOODNEW-secret "$T/peer/cred.json" && grep -q 'peer satellite get' "$T/calls" \
  && ! grep -q 'peer satellite put' "$T/calls" && grep -q 'probe=ok .*copied=1 stopped=0 restored=0 failed=0 alerted=1' <<<"$out" \
  && [ "$(grep -c "^- pulled peer sat $psha because the peer's is newer$" "$T/calls")" = 1 ] \
  && pass "11. a newer working peer credential is pulled while this box works, the peer's untouched" || fail "11. (rc $rc: $out; $(cat "$T/calls"))"
[ "$(find "$T/here" -maxdepth 1 -name 'cred.json.bak-login-*' | wc -l)" = 1 ] && grep -q rt-GOOD-secret "$T/here/"cred.json.bak-login-* \
  && [ "$(stat -c %a "$T/here/cred.json")" = 600 ] && [ -z "$(find "$T/here" -maxdepth 1 -name '.cred-in*')" ] \
  && pass "11. the older one kept as .bak-login-<UTC>, mode 600, no temp file" || fail "11. backup ($(ls -la "$T/here"))"
printf '%s\n' "$out" >"$T/out11"
[ "$(leaks "$T/out11" "$T/calls" "$T/state")" = 0 ] && pass "11. no credential content in any output, call or state" || fail "11. leak"
reset; cred "$T/here/cred.json" GOOD 1000; cred "$T/peer/cred.json" GOODNEW 5000
out="$(DRY=1 tick)"
grep -q rt-GOOD-secret "$T/here/cred.json" && ! grep -q rt-GOODNEW "$T/here/cred.json" && [ "$(acts)" = 0 ] \
  && grep -q "PLAN pull the credential of sat -> here .*the peer's is newer" <<<"$out" \
  && pass "11. DRY_RUN=1 plans the pull and changes nothing" || fail "11. dry ($out; $(cat "$T/calls"))"
reset; cred "$T/here/cred.json" GOOD 1000; cred "$T/peer/cred.json" NEWER 5000
echo "OAuth session expired and could not be refreshed" >"$T/peer/probe"
out="$(tick)"
grep -q rt-GOOD-secret "$T/here/cred.json" && grep -q rt-NEWER-secret "$T/peer/cred.json" && ! grep -qE 'peer [^ ]+ (get|put)' "$T/calls" \
  && grep -q 'probe=ok .*copied=0 stopped=0 restored=0 failed=0 alerted=1' <<<"$out" \
  && grep -q '^- peer sat holds a NEWER credential' "$T/calls" \
  && pass "11. control: the newer peer credential does not work there: not pulled, reported" || fail "11. dead peer ($out; $(cat "$T/calls"))"

# 12. two stuck seats, one at a time
reset; stuck_login %11 999999701; stuck_login %12 999999702
out="$(tick)"
seq="$(grep -E '^(kill|restore)' "$T/calls" | tr '\n' '|')"
[ "$seq" = "kill pane %11|kill TERM 999999701|restore ids=c-701 dry=0|kill pane %12|kill TERM 999999702|restore ids=c-702 dry=0|" ] \
  && grep -q 'stopped=2 restored=2 failed=0' <<<"$out" \
  && pass "12. stop + restore per seat, in order, one id per restore" || fail "12. ($seq; $out)"

# 13. two healthy ticks
reset; tick >/dev/null; tick >/dev/null
[ "$(grep -cE '^(kill|restore)' "$T/calls")" = 0 ] && pass "13. two ticks on a healthy box = 0 stops" || fail "13. ($(cat "$T/calls"))"

# 14. cool-down
reset; stuck_login %12 999999702
tick >/dev/null; rm -f "$T/panes/%12.n"; out="$(tick)"
[ "$(grep -c '^kill TERM' "$T/calls")" = 1 ] && [ "$(grep -c '^restore' "$T/calls")" = 1 ] && grep -q 'stopped=0' <<<"$out" \
  && pass "14. a second call inside the cool-down = 0 stops" || fail "14. ($out; $(cat "$T/calls"))"
printf 'env:\n  box:\n    login_check:\n      cooldown_min: 0\n' >"$T/cnf0.yaml"
out="$(LOGIN_CNF="$T/cnf0.yaml" tick)"
[ "$(grep -c '^kill TERM' "$T/calls")" = 2 ] && grep -q 'stopped=1' <<<"$out" \
  && pass "14. control: cnf cool-down 0 stops it again" || fail "14. control ($out; $(cat "$T/calls"))"

# 15. concurrency
reset; stuck_login %12 999999702; mkdir -p "$T/state"
# Wait for a condition, never a fixed sleep: a loaded runner can take seconds
# to start a background flock (wf10 run 38227682514). until_ok SECS CMD...
until_ok() { local n=$(($1 * 10)); shift; until "$@"; do n=$((n - 1)); [ "$n" -gt 0 ] || return 1; sleep 0.1; done; }
flock "$T/state/tick.lock" sh -c "touch '$T/held'; while [ ! -f '$T/unlock' ]; do sleep 0.1; done" & lk=$!
if until_ok 10 test -f "$T/held"; then
  out="$(tick)"
  grep -q 'another tick holds' <<<"$out" && [ "$(grep -cE '^(kill|restore|probe)' "$T/calls")" = 0 ] \
    && pass "15. a held lock: the call is skipped, nothing done" || fail "15. lock ($out)"
else fail "15. lock: the background flock was not held within 10 s"; fi
touch "$T/unlock"; wait "$lk"; rm -f "$T/held" "$T/unlock"
reset; stuck_login %12 999999702
# The tick that wins the lock waits in its restore until the other has been
# turned away, so the two calls always overlap.
( RESTORE_GATE="$T/unlock" tick >"$T/o1" ) & a=$!; ( RESTORE_GATE="$T/unlock" tick >"$T/o2" ) & b=$!
until_ok 20 grep -q 'another tick holds' "$T/o1" "$T/o2" || echo "15. race: no call was turned away within 20 s" >>"$T/o1"
touch "$T/unlock"; wait "$a" "$b"; rm -f "$T/unlock"
[ "$(grep -c '^kill TERM' "$T/calls")" = 1 ] && [ "$(grep -c '^restore' "$T/calls")" = 1 ] && grep -q 'another tick holds' "$T/o1" "$T/o2" \
  && pass "15. two calls at once: one runs, one stop + restore" || fail "15. race ($(cat "$T/o1" "$T/o2" "$T/calls"))"

# 16. not restorable
reset; stuck_login %12 999999702; rm -rf "$T/wt/c-702"
out="$(tick)"
! grep -qE '^(kill|restore)' "$T/calls" && grep -q 'c-702 is stuck (login) but cannot be restored: its worktree' "$T/calls" \
  && pass "16. a seat the restore cannot bring back is never stopped; reported" || fail "16. ($out; $(cat "$T/calls"))"

# 17. the re-read right before the stop
reset; stuck_login %12 999999702; printf 'back at work\n  ✻ Thinking… (2s)\n' >"$T/panes/%12.later"
out="$(tick)"
! grep -qE '^(kill|restore)' "$T/calls" && grep -q 'stopped=0 restored=0' <<<"$out" \
  && pass "17. recovered between the scan and the stop: left alone" || fail "17. ($out; $(cat "$T/calls"))"
reset; stuck_login %12 999999702; printf 'Restored claude session ended.\n$ \n' >"$T/panes/%12.later"
touch "$T/gone/999999702"; echo bash >"$T/panecmd/%12"
out="$(tick)"
! grep -q '^kill' "$T/calls" && grep -qx 'restore ids=c-702 dry=0' "$T/calls" && grep -q 'stopped=0 restored=1' <<<"$out" \
  && pass "17. claude gone, bare shell: restored without a stop" || fail "17. bare ($out; $(cat "$T/calls"))"

# 18. early warning
NOW=1791800000
reset; cred "$T/here/cred.json" GOOD $(( (NOW + 59 * 60) * 1000 ))
out="$(NOPEERS=1 WARN_MIN=60 NOW=$NOW tick)"
grep -qE '^WARN login-check@box1: credential [0-9a-f]{12} expires in 59 min, not renewed$' <<<"$out" && grep -q 'alerted=1' <<<"$out" \
  && [ "$(grep -c '^send ' "$T/calls")" = 1 ] && grep -q '^send .*--to c-002 ' "$T/calls" && grep -q '^- early warning: .*expires in 59 min.*claude /login' "$T/calls" \
  && pass "18. 59 min to expiry: a warning line and one alert to the dispatch holder" || fail "18. 59 min ($out; $(cat "$T/calls"))"
out="$(NOPEERS=1 WARN_MIN=60 NOW=$((NOW + 60)) tick)"
grep -q '^WARN .*expires in 58 min' <<<"$out" && grep -q 'alerted=0' <<<"$out" && [ "$(grep -c '^send ' "$T/calls")" = 1 ] \
  && pass "18. the same state on the next tick: no second alert" || fail "18. repeat ($out; $(cat "$T/calls"))"
cred "$T/here/cred.json" GOOD2 $(( (NOW + 480 * 60) * 1000 ))
out="$(NOPEERS=1 WARN_MIN=60 NOW=$((NOW + 120)) tick)"
! grep -q '^WARN' <<<"$out" && [ "$(wc -l <"$T/state/cred.log")" = 2 ] \
  && grep -qE '^2026-[0-9-]{5}T[0-9:]{8}Z [0-9a-f]{12} [0-9]+ peers=0$' "$T/state/cred.log" && [ "$(leaks "$T/state" "$T/calls")" = 0 ] \
  && pass "18. renewed: the warning clears; cred.log holds one line per change, no credential content" || fail "18. renewed ($out; $(cat "$T/state/cred.log"))"
reset; cred "$T/here/cred.json" GOOD $(( (NOW + 61 * 60) * 1000 ))
out="$(NOPEERS=1 WARN_MIN=60 NOW=$NOW tick)"
! grep -q '^WARN' <<<"$out" && [ "$(grep -c '^send ' "$T/calls")" = 0 ] && grep -q 'alerted=0$' <<<"$out" \
  && pass "18. control: 61 min to expiry warns nothing" || fail "18. 61 min ($out; $(cat "$T/calls"))"

# 19. peer unreachable
reset; rm -f "$T/peer/cred.json"
out="$(tick)"; out2="$(tick)"
[ "$(grep -c '^send ' "$T/calls")" = 1 ] && grep -q '^- peer sat: no credential to compare' "$T/calls" \
  && grep -q 'alerted=1' <<<"$out" && grep -q 'alerted=0' <<<"$out2" \
  && pass "19. a peer with no credential to read: one alert, none on the same state again" || fail "19. ($out / $out2; $(cat "$T/calls"))"

# 20. the usage-limit choice dialog (pane text of c-001@sat, 2026-10-14)
limit_dialog() {
  cat <<'PANE'
❯ : 'SPOOL c-001: note from c-001 task dispatch-lease msg b96351ef :: FLEET LEASE dispatch: c-002 -> c-003. ::
  run: spool recv --as c-001'
  ⎿  You've hit your weekly limit · resets Oct 17, 11am (Europe/Helsinki)
     Use your limit reset to reset it now: clau.de/reset

✻ Churned for 1s · done 1:35 PM

▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔
   What do you want to do?

   ❯ 1. Stop and wait for limit to reset
     2. Wait here, then continue automatically at Oct 17, 11am
     3. Add funds to continue with usage credits

   Enter to confirm · Esc to cancel

PANE
}
reset; limit_dialog >"$T/panes/%12"; echo error >"$T/turn/999999702"
out="$(DRY=1 tick)"
grep -q 'stuck_login=0 stuck_limit=1 ' <<<"$out" && grep -q 'PLAN stop c-702 (pane %12, pid 999999702, limit)' <<<"$out" \
  && pass "20. a seat parked on the limit choice dialog is stuck (limit)" || fail "20. dialog ($out)"
reset; limit_dialog >"$T/panes/%12"
out="$(DRY=1 tick)"
grep -q 'stuck_login=0 stuck_limit=0 ' <<<"$out" && pass "20. control: the dialog with an ok last turn is not stuck" || fail "20. ok turn ($out)"
reset; { limit_dialog | sed -n '1,4p'; printf 'line %s\n' 1 2 3 4 5 6 7 8; } >"$T/panes/%12"; echo error >"$T/turn/999999702"
out="$(DRY=1 tick)"
grep -q 'stuck_login=0 stuck_limit=0 ' <<<"$out" && pass "20. control: a banner 9 lines up with no dialog under it is not read" || fail "20. no dialog ($out)"

# 21. the cross-box login failover in the tick (SPL-5695): a login2 peer in
# box.env -> its sync runs every tick, both directions, under the tick's lock;
# the pool enabled -> the login mode runs; neither without its setting
reset
printf '#!/bin/bash\necho "l2 here $*" >>%q\necho none\n' "$T/calls" >"$T/bin/l2here"
printf '#!/bin/bash\necho "l2 peer $*" >>%q\necho none\n' "$T/calls" >"$T/bin/l2peer"
chmod +x "$T/bin/l2here" "$T/bin/l2peer"
echo '{"oauthAccount":{"accountUuid":"u-21"}}' >"$T/own21.json"
out="$(NOPEERS=1 tick)"
[[ "$out" != *login2-sync* && "$out" != *login-mode:* ]] && pass "21. no SPOOL_LOGIN2_PEER, the pool off: neither runs" || fail "21. off ($out)"
echo "SPOOL_LOGIN2_PEER=sat=satellite" >"$T/spool/box.env"
out="$(NOPEERS=1 LOGIN2_CRED_CMD="$T/bin/l2here" LOGIN2_PEER_CMD="$T/bin/l2peer" LOGIN_MODE_ENABLED=true \
  LOGIN_MODE_OWN_JSON="$T/own21.json" LOGIN_MODE_ROWS_CMD="echo {}" LOGIN_MODE_HERE=box1 tick)"
[[ "$out" == *"login2-sync[sat -> here]: WARN the lender's main login names no account"* && "$out" == *"login2-sync[here -> sat]: WARN"* ]] &&
  grep -q '^l2 peer satellite acct 1$' "$T/calls" && grep -q '^l2 here acct 1$' "$T/calls" &&
  pass "21. SPOOL_LOGIN2_PEER: the peer sync runs in the tick, both directions" || fail "21. sync ($out)"
[[ "$out" != *"holds"*"skipped"* ]] && pass "21. the tick's own lock does not skip its sync" || fail "21. skipped under its own lock ($out)"
[[ "$out" == *"login-mode: own -> own"* && -s "$T/state/login-mode" ]] && pass "21. the pool enabled: the login mode runs and writes its line" || fail "21. mode ($out)"

# 22. SPL-6100 (sat 2026-11-20: probe expired at 19:59:06Z, a new credential
# at 19:59:11Z, probe=expired and an alert for the next 5 min): the cached
# verdict is keyed on the credential's sha12
probes() { grep -c '^probe$' "$T/calls"; }
reset; cred "$T/here/cred.json" DEAD 2000
out="$(NOPEERS=1 EVERY=300 tick)"
grep -q 'probe=expired ' <<<"$out" && [ "$(probes)" = 1 ] && pass "22. setup: a dead credential probes expired" || fail "22. setup ($out)"
out="$(NOPEERS=1 EVERY=300 tick)"
grep -q 'probe=expired ' <<<"$out" && [ "$(probes)" = 1 ] \
  && pass "22. the same credential inside LOGIN_PROBE_EVERY: the cached verdict, no probe" || fail "22. same cred ($out; probes $(probes))"
! grep -qE 'rt-[A-Z]+-secret|at-[A-Z]+' "$T/state/probe" && pass "22. the probe file holds no credential content" || fail "22. probe file leaks"
cred "$T/here/cred.json" GOOD 3000
out="$(NOPEERS=1 EVERY=300 tick)"
grep -q 'probe=ok ' <<<"$out" && [ "$(probes)" = 2 ] \
  && pass "22. a new credential after an expired probe: re-probed (ok), not the cached expired" || fail "22. new cred ($out; probes $(probes))"
out="$(NOPEERS=1 EVERY=300 tick)"
grep -q 'probe=ok ' <<<"$out" && [ "$(probes)" = 2 ] \
  && pass "22. ...and that new verdict is cached for its credential" || fail "22. new cred cached ($out; probes $(probes))"
reset; mkdir -p "$T/state"; echo "$(date +%s) Failed to authenticate: OAuth session expired" >"$T/state/probe"
out="$(NOPEERS=1 EVERY=300 tick)"
grep -q 'probe=ok ' <<<"$out" && [ "$(probes)" = 1 ] \
  && pass "22. an old probe file with no credential key: one re-probe" || fail "22. old line ($out; probes $(probes))"
out="$(NOPEERS=1 EVERY=300 tick)"
grep -q 'probe=ok ' <<<"$out" && [ "$(probes)" = 1 ] \
  && pass "22. ...then cached" || fail "22. old line, then cached ($out; probes $(probes))"

# 23. r90-01: _lc_alert_from reads LEASE_ORCH through spl_owner_digest_lease_conf,
# loaded by its guard when this file is sourced alone
reset; echo "LEASE_ORCH=c-007" >"$T/spool/dispatch/lease.conf"
out="$(SNIPPET='source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"; _lc_alert_from' \
  IN_ORC_RUN=spl-agent-login-check in_orc SPOOL_ROOT="$T/spool" LOGIN_FROM= 2>&1)"
[ "$out" = c-007 ] && pass "23. this file sourced alone, LEASE_ORCH=c-007 -> _lc_alert_from prints c-007" || fail "23. sourced alone ($out)"

# 24. SPL-7898: the refresher renews early and pushes in the same tick
# RENEW_MODE (a file): ok = the probe in the copy renews it (rt-NEW, +8 h);
# (rt-GOODNEW: still a GOOD login for the probe here); dead = the probe there says expired; same = ok but the copy is unchanged;
# race = ok, renewed, but the live login changes meanwhile.
NOW0="$(date +%s)"
PROBE_KEEP="$PROBE_HERE"
PROBE_HERE="if [ -n \"\${LOGIN_RENEW_DIR:-}\" ]; then echo renew-probe >>'$T/calls'; m=\$(cat '$T/renew-mode');
  case \$m in dead) cat '$T/here/probe-dead'; exit 1;; same) echo ok; exit 0;; race) sed -i s/rt-GOOD-secret/rt-GOODX-secret/ '$T/here/cred.json';; esac;
  printf '{\"claudeAiOauth\":{\"accessToken\":\"at-NEW\",\"refreshToken\":\"rt-GOODNEW-secret\",\"expiresAt\":%s}}\n' \$(( ($NOW0 + 28800) * 1000 )) >\"\$LOGIN_RENEW_DIR/.credentials.json\"; echo ok;
  else $PROBE_KEEP; fi"
PROBE_R24="$PROBE_HERE"
renew_reset() { reset; mkdir -p "$T/home"; echo "${1:-ok}" >"$T/renew-mode"; cred "$T/here/cred.json" GOOD $(( (NOW0 + ${2:-600}) * 1000 )); cred "$T/peer/cred.json" GOOD 2000; }
renews() { grep -c '^renew-probe$' "$T/calls"; }
renew_reset ok 600
out="$(NOW=$NOW0 tick)"; rc=$?
[ "$rc" = 0 ] && grep -q rt-GOODNEW-secret "$T/here/cred.json" && grep -q rt-GOODNEW-secret "$T/peer/cred.json" && [ "$(renews)" = 1 ] \
  && grep -q '^renew login-check@[^ ]*: renewed [0-9a-f]\{12\} -> [0-9a-f]\{12\}, 1[0-9] min before its expiry \[[0-9TZ:-]*\]$' <<<"$out" && grep -q 'copied=1 ' <<<"$out" \
  && pass "24. 10 min to expiry on the refresher: renewed in a copy, written here, pushed to the peer in the same tick" || fail "24. renew (rc $rc: $out; $(cat "$T/calls"))"
[ "$(find "$T/here" -maxdepth 1 -name 'cred.json.bak-login-*' | wc -l)" = 1 ] && grep -q rt-GOOD "$T/here/"cred.json.bak-login-* \
  && [ "$(stat -c %a "$T/here/cred.json")" = 600 ] && [ -z "$(find "$T/home" "$T/here" -maxdepth 1 -name '.cred-renew.*' -o -maxdepth 1 -name '.cred-in*')" ] \
  && pass "24. ...the old one kept as .bak-login-<UTC>, mode 600, the copy's folder and temp file gone" || fail "24. files ($(ls -la "$T/here" "$T/home"))"
[ "$(grep -E 'renew-probe|peer satellite put' "$T/calls" | awk 'NR <= 2' | tr '\n' ' ')" = 'renew-probe peer satellite put ' ] \
  && pass "24. ...the push follows the renew" || fail "24. order ($(cat "$T/calls"))"
printf '%s\n' "$out" >"$T/out24"
[ "$(grep -rlE 'rt-[A-Z]+-secret|at-[A-Z]+' "$T/out24" "$T/calls" "$T/state" 2>/dev/null | wc -l)" = 0 ] \
  && pass "24. ...no credential content in any output, call or state" || fail "24. leak"
out="$(NOW=$NOW0 tick)"
[ "$(renews)" = 1 ] && pass "24. the next tick: the renewed credential is not renewed again" || fail "24. again ($out; $(cat "$T/calls"))"
renew_reset ok 1800
out="$(NOW=$NOW0 tick)"
grep -q rt-GOOD-secret "$T/here/cred.json" && [ "$(renews)" = 0 ] && pass "24. control: 30 min to expiry renews nothing" || fail "24. 30 min ($out)"
renew_reset ok 600
out="$(NOW=$NOW0 NOPEERS=1 tick)"
grep -q rt-GOOD-secret "$T/here/cred.json" && [ "$(renews)" = 0 ] && pass "24. control: a box with no peers (not the refresher) renews nothing" || fail "24. no peers ($out)"
renew_reset ok 600
out="$(NOW=$NOW0 LOGIN_RENEW_LEAD_MIN=0 tick)"
grep -q rt-GOOD-secret "$T/here/cred.json" && [ "$(renews)" = 0 ] && pass "24. control: LOGIN_RENEW_LEAD_MIN=0 renews nothing" || fail "24. lead 0 ($out)"
renew_reset ok 600
out="$(NOW=$NOW0 DRY=1 tick)"
grep -q rt-GOOD-secret "$T/here/cred.json" && [ "$(renews)" = 0 ] && grep -q 'PLAN renew the credential [0-9a-f]\{12\} here (1[0-9] min left)' <<<"$out" \
  && pass "24. DRY_RUN=1 plans the renew and changes nothing" || fail "24. dry ($out)"
for m in dead same; do
  renew_reset "$m" 600
  out="$(NOW=$NOW0 tick)"
  ! grep -q rt-GOODNEW-secret "$T/here/cred.json" && ! grep -q rt-GOODNEW-secret "$T/peer/cred.json" && [ "$(renews)" = 1 ] \
    && [ -z "$(find "$T/home" -maxdepth 1 -name '.cred-renew.*')" ] && grep -q 'renew of the credential [0-9a-f]\{12\} failed' "$T/calls" \
    && pass "24. a failed renew ($m): nothing written, the copy's folder gone, one warning" || fail "24. $m ($out; $(cat "$T/calls"))"
  out="$(NOW=$NOW0 tick)"
  [ "$(renews)" = 1 ] && pass "24. ...$m: one try per credential" || fail "24. $m retried ($(renews))"
done
renew_reset race 600
out="$(NOW=$NOW0 tick)"
grep -q rt-GOODNEW-secret "$T/here/cred.json" && grep -q rt-GOODNEW-secret "$T/peer/cred.json" && grep -q rt-GOODX-secret "$T/here/"cred.json.bak-login-* \
  && [ ! -e "$T/here.lock" ] && pass "24. race: the live login changed meanwhile, not to a newer one: the renewed one is written and pushed, the other kept as .bak-login" \
  || fail "24. race ($out; $(cat "$T/calls"))"
PROBE_HERE="$PROBE_KEEP"

# 26. SPL-9237: two refreshers of one renewal token
# The vendor's state in $T/vendor: at, rt (the live tokens), n, dead, uses.
# cli DIR: a claude on DIR/cred.json or DIR/.credentials.json. CLI_NOLOCK=1 =
# it ignores the lock. The mode (a file): lost = the vendor renews but the
# answer is lost; nolock = the red control: a seat that ignores the lock calls
# once the old login is dead and before the renewed one is saved.
cat >"$T/bin/cli" <<EOF
#!/bin/bash
V="$T/vendor" d="\$1" f="\$1/cred.json" got=0
[ -f "\$f" ] || f="\$1/.credentials.json"
at() { jq -r .claudeAiOauth.accessToken "\$f"; }
save() { jq -nc --arg a "\$1" --arg r "\$2" --argjson e "\$3" '{claudeAiOauth:{accessToken:\$a,refreshToken:\$r,expiresAt:\$e}}' >"\$f.w" && mv "\$f.w" "\$f"; }
works() { [ ! -e "\$V/dead" ] && [ "\$(at)" = "\$(cat "\$V/at")" ]; }
a0="\$(at)"
if [ "\$(jq -r .claudeAiOauth.expiresAt "\$f")" -gt "\$(date +%s%3N)" ] && works; then echo ok; exit 0; fi
for i in \$(seq 40); do
  if [ -n "\${CLI_NOLOCK:-}" ] || mkdir "\$d.lock" 2>/dev/null; then got=1; break; fi
  sleep 0.1
done
[ "\$got" = 1 ] || { echo "Failed to authenticate. API Error: 401 OAuth token revoked"; exit 1; }
if [ "\$(at)" = "\$a0" ]; then
  r="\$(jq -r .claudeAiOauth.refreshToken "\$f")"; echo use >>"\$V/uses"
  # slow: used, the answer comes once \$V/go is there; hang: it never comes;
  # deaf: hang, and TERM is ignored, as under uutils' timeout on any box
  case "\$(cat "\$V/mode")" in hang) exec sleep 300 ;; deaf) trap '' TERM; exec sleep 300 ;; slow) for i in \$(seq 300); do [ ! -e "\$V/go" ] || break; sleep 0.1; done ;; esac
  if [ ! -e "\$V/dead" ] && [ "\$r" = "\$(cat "\$V/rt")" ]; then
    n=\$((\$(cat "\$V/n") + 1)); echo \$n >"\$V/n"; echo "at-V\$n" >"\$V/at"; echo "rt-V\$n-secret" >"\$V/rt"
    [ "\$(cat "\$V/mode")" != nolock ] || CLI_NOLOCK=1 "\$0" "$T/here" >"$T/seat" 2>&1
    if [ "\$(cat "\$V/mode")" = lost ]; then [ -n "\${CLI_NOLOCK:-}" ] || rmdir "\$d.lock"; echo "API Error: Connection error"; exit 1; fi
    save "at-V\$n" "rt-V\$n-secret" $(( (NOW0 + 28800) * 1000 ))
  else touch "\$V/dead"; save "" "" 0; fi
fi
[ -n "\${CLI_NOLOCK:-}" ] || rmdir "\$d.lock"
works && { echo ok; exit 0; }
echo "Failed to authenticate: OAuth session expired and could not be refreshed"; exit 1
EOF
chmod +x "$T/bin/cli"
# The probe in the copy: the copy's claude renews; while it still answers, a
# live seat calls the API (its old access token gets a 401) and ends first.
# newer: the person's login is live BEFORE the copy is renewed: the renew may
# look at both as soon as the copy is.
PROBE_HERE="if [ -n \"\${LOGIN_RENEW_DIR:-}\" ]; then echo renew-probe >>'$T/calls'; m=\$(cat '$T/vendor/mode');
  [ \$m != nostart ] || exit 127;
  [ \$m != newer ] || cp '$T/newer.json' '$T/here/cred.json';
  '$T/bin/cli' \"\$LOGIN_RENEW_DIR\"; rc=\$?;
  case \$m in seat) '$T/bin/cli' '$T/here' >'$T/seat' 2>&1;; newer) echo at-PERSON >'$T/vendor/at'; echo rt-PERSON-secret >'$T/vendor/rt';; esac; exit \$rc;
  else '$T/bin/cli' '$T/here'; fi"
race_reset() {
  reset; rm -rf "$T/vendor" "$T/seat" "$T/here.lock"; mkdir -p "$T/vendor" "$T/home"
  echo "$1" >"$T/vendor/mode"; echo 0 >"$T/vendor/n"; echo at-V0 >"$T/vendor/at"; echo rt-V0-secret >"$T/vendor/rt"; : >"$T/vendor/uses"
  printf '{"claudeAiOauth":{"accessToken":"at-V0","refreshToken":"rt-V0-secret","expiresAt":%s}}\n' $(( (NOW0 + 1140) * 1000 )) >"$T/here/cred.json"
  chmod 600 "$T/here/cred.json"; cp -p "$T/here/cred.json" "$T/peer/cred.json"
}
uses() { grep -c use "$T/vendor/uses"; }
# labels26 FILE...: whose logins they hold, by label (PERSON, V0, V1)
labels26() { cat "$@" 2>/dev/null | grep -oE 'rt-(PERSON|V[0-9]+)-secret' | cut -d- -f2 | sort -u | paste -sd+ -; }
leaks26() { printf '%s\n' "$out" >"$T/out26"; grep -rlE 'rt-V|at-V' "$T/out26" "$T/calls" "$T/state" 2>/dev/null | wc -l; }

race_reset seat
out="$(NOW=$NOW0 tick)"
[ ! -e "$T/vendor/dead" ] && [ "$(uses)" = 1 ] && [ "$(cat "$T/seat")" = ok ] && grep -q rt-V1-secret "$T/here/cred.json" && cmp -s "$T/here/cred.json" "$T/peer/cred.json" \
  && pass "26. a live seat calls during the renewal: one use of the renewal token, the seat works on the new login, the peer has it" \
  || fail "26. race (dead: $(ls "$T/vendor"), uses $(uses), seat: $(cat "$T/seat"); $out)"
[ ! -e "$T/here.lock" ] && [ "$(stat -c %a "$T/here/cred.json")" = 600 ] && [ "$(leaks26)" = 0 ] && [ -z "$(find "$T/home" -maxdepth 1 -name '.cred-renew.*')" ] \
  && pass "26. ...the lock released, mode 600, no credential content in any output, call or state" || fail "26. after ($(ls -la "$T/here" "$T/home"))"
grep -qE '^renew login-check@box1: try for [0-9a-f]{12}, 19 min before its expiry \[20[0-9-]{8}T[0-9:]{8}Z\]$' <<<"$out" \
  && grep -qE '^renew login-check@box1: renewed [0-9a-f]{12} -> [0-9a-f]{12}, 19 min .*\[20[0-9-]{8}T[0-9:]{8}Z\]$' <<<"$out" \
  && pass "26. ...the try and its success are lines with labels and times" || fail "26. lines ($out)"
race_reset nolock
out="$(NOW=$NOW0 tick)"
[ -e "$T/vendor/dead" ] && [ "$(uses)" -ge 2 ] && pass "26. red control: a seat that ignores the lock uses the token twice and the vendor revokes the sign-in" || fail "26. red control (uses $(uses); $out)"

race_reset ok; mkdir "$T/here.lock"
out="$(NOW=$NOW0 LOGIN_RENEW_LOCK_WAIT_S=1 tick)"
[ "$(renews)" = 0 ] && [ "$(uses)" = 0 ] && [ -d "$T/here.lock" ] && [ ! -e "$T/state/renew" ] && grep -q '^renew login-check@box1: NOT started for .*holds the refresh lock' <<<"$out" \
  && pass "26. a claude holds the refresh lock: not started, its lock left alone, the token not used" || fail "26. lock held ($out; $(cat "$T/calls"))"
rmdir "$T/here.lock"; out="$(NOW=$NOW0 tick)"
[ "$(renews)" = 1 ] && [ "$(uses)" = 1 ] && grep -q rt-V1-secret "$T/here/cred.json" && pass "26. ...the next tick tries again and renews" || fail "26. lock retry ($out)"

race_reset nostart
out="$(NOW=$NOW0 tick)"; echo ok >"$T/vendor/mode"; out2="$(NOW=$NOW0 tick)"
grep -q 'NOT started for' <<<"$out" && [ "$(renews)" = 2 ] && [ "$(uses)" = 1 ] && grep -q rt-V1-secret "$T/here/cred.json" \
  && pass "26. a claude that cannot start (exit 127) used nothing: tried again, renewed" || fail "26. nostart ($out / $out2)"

race_reset lost
out="$(NOW=$NOW0 tick)"; echo ok >"$T/vendor/mode"; out2="$(NOW=$NOW0 tick)"
[ "$(cat "$T/vendor/n")" = 1 ] && [ "$(renews)" = 1 ] && grep -q '^renew login-check@box1: FAILED for [0-9a-f]\{12\} .*not tried again \[' <<<"$out" && ! grep -q '^renew ' <<<"$out2" \
  && pass "26. the token used and the answer lost: a FAILED line, never tried again" || fail "26. lost (renews $(renews); $out / $out2)"

race_reset ok; mkdir -p "$T/state/renew"
out="$(NOW=$NOW0 tick)"
[ "$(renews)" = 0 ] && grep -q 'NOT tried for .*marker cannot be written' <<<"$out" && pass "26. no marker, no try (it could be repeated with a used token)" || fail "26. marker ($out)"

race_reset newer; cred "$T/newer.json" PERSON $(( (NOW0 + 28700) * 1000 ))
out="$(NOW=$NOW0 tick)"
live="$(labels26 "$T/here/cred.json")" kept="$(labels26 "$T/here/"cred.json.bak-login-*)" bad=""
[ "$live" = PERSON ] || bad="the live login is ${live:-none}, not PERSON; "
[ "$kept" = V1 ] || bad+="the .bak-login is ${kept:-none}, not V1; "
[ -z "$bad" ] && pass "26. a newer login written meanwhile stays; the renewed one is kept as .bak-login-<UTC>" || fail "26. newer: $bad($out; $(ls -A "$T/here"))"

if [ "$(id -u)" = 0 ]; then echo "SKIP 26. an unwritable folder: root writes everywhere"; else
  race_reset nowrite; chmod 500 "$T/here"
  out="$(NOW=$NOW0 tick)"; chmod 700 "$T/here"
  [ "$(find "$T/home" -maxdepth 1 -name '.cred-renew.*' | wc -l)" = 1 ] && grep -q rt-V1-secret "$T/home/".cred-renew.*/.credentials.json && grep -q 'FAILED for .*NOT written, the renewed login stays in .cred-renew' <<<"$out" \
    && pass "26. the renewed login cannot be written: its folder stays, a FAILED line names it" || fail "26. nowrite ($out; $(ls -A "$T/home"))"
fi

mkdir -p "$T/orc/src/bash/scripts"; cp "$PROJ_ROOT/src/bash/scripts/agent-login-check-cron.sh" "$T/orc/src/bash/scripts/"
printf '#!/bin/bash\ncat <<X\nrenew login-check@b: try for s\nrenew login-check@b: renewed s -> t\nrenew login-check@b: FAILED for s\nrenew login-check@b: NOT started for s\nnoise\nX\n' >"$T/orc/run"; chmod +x "$T/orc/run"
out="$(bash "$T/orc/src/bash/scripts/agent-login-check-cron.sh")"
[ "$(grep -c 'renew login-check@b' <<<"$out")" = 4 ] && ! grep -q noise <<<"$out" && pass "26. cron.log gets every renew line, success too" || fail "26. cron.log ($out)"

# 26. the live login replaced while the renew waits for the lock. The prefix
# stub logs each file command, so the test knows when the renew is at the lock.
printf '#!/bin/bash\necho "$1 ${*: -1}" >>"%s/su.log"\nexec "$@"\n' "$T" >"$T/bin/su"; chmod +x "$T/bin/su"
race_reset ok; mkdir "$T/here.lock"; : >"$T/su.log"
NOW=$NOW0 CRED_SU="$T/bin/su" LOGIN_RENEW_LOCK_WAIT_S=60 tick >"$T/tick26" & tpid=$!
wait_event 60 grep -q '^mkdir .*/here\.lock$' "$T/su.log" || fail "26. replaced: the renew never came to the lock"
cred "$T/newer.json" PERSON $(( (NOW0 + 28700) * 1000 )); mv "$T/newer.json" "$T/here/cred.json"
echo at-PERSON >"$T/vendor/at"; echo rt-PERSON-secret >"$T/vendor/rt"; rmdir "$T/here.lock"
wait "$tpid"; out="$(cat "$T/tick26")"
grep -q '^renew login-check@box1: NOT started for .*changed before the start' <<<"$out" && [ "$(renews)" = 0 ] && [ "$(uses)" = 0 ] \
  && [ ! -e "$T/state/renew" ] && [ ! -e "$T/here.lock" ] && grep -q rt-PERSON-secret "$T/here/cred.json" \
  && pass "26. the login replaced while the renew waits for the lock: not started, no use, no marker, the new login untouched" \
  || fail "26. replaced (renews $(renews), uses $(uses); $out)"
PROBE_HERE="$PROBE_KEEP"

# 26. a signal in the middle of a renewal, on the real probe line
RENEW_ENV=(LOGIN_CRED_FILE="$T/here/cred.json" LOGIN_AGENT_HOME="$T/home" SPOOL_ROOT="$T/spool")
sig_reset() { race_reset "$1"; mkdir -p "$T/home/.local/bin"; printf '#!/bin/bash\nexec "%s/bin/cli" "$CLAUDE_CONFIG_DIR"\n' "$T" >"$T/home/.local/bin/claude"; chmod +x "$T/home/.local/bin/claude"; }
renew_bg() { env -u LOGIN_PROBE_CMD -u LOGIN_CLAUDE_BIN "${RENEW_ENV[@]}" LOGIN_SUDO="${CRED_SU:-}" LOGIN_PROBE_TIMEOUT="${PT:-60}" setsid "$@" >"$T/renew.out" 2>&1 & rpid=$!; }
# the copies left, not the lock the stub claude makes beside one
copies() { find "$T/home" -maxdepth 1 -name '.cred-renew.*' ! -name '*.lock' | wc -l; }
used() { [ -s "$T/vendor/uses" ]; }
lock_fresh() { local m; m="$(stat -c %Y "$T/here.lock" 2>/dev/null)" && [ $(( $(date +%s) - m )) -lt 60 ]; }
# the lock set an hour back is fresh again: its holder still works
lock_held() { touch -c -d '1 hour ago' "$T/here.lock"; wait_event 10 lock_fresh && [ "$(copies)" = 1 ]; }
renew_idle() { env_idle "LOGIN_AGENT_HOME=$T/home"; }
renewed_live() { wait_event 60 renew_idle && [ "$(uses)" = 1 ] && grep -q rt-V1-secret "$T/here/cred.json" && [ ! -e "$T/here.lock" ] && [ "$(copies)" = 0 ]; }
sig_state() { echo "uses $(uses), live $(jq -r .claudeAiOauth.refreshToken "$T/here/cred.json"), lock $(ls -d "$T/here.lock" 2>&1), copies $(copies), out: $(cat "$T/renew.out")"; }

sig_reset slow; renew_bg bash "$CRED" renew
wait_event 60 used && lock_held && pass "26. the lock is touched while the claude in the copy runs" || fail "26. touch ($(sig_state))"
kill -TERM "$rpid"; touch "$T/vendor/go"
renewed_live && pass "26. TERM to the renew pid after the token was used: the renewed login is live, the lock released" || fail "26. TERM pid ($(sig_state))"

sig_reset slow; renew_bg bash "$CRED" renew
wait_event 60 used; kill -TERM -- "-$rpid"
lock_held && pass "26. TERM to the renew's group: the lock stays held and fresh, the copy stays" || fail "26. TERM group, held ($(sig_state))"
touch "$T/vendor/go"
renewed_live && pass "26. ...then the renewed login is live, the lock released" || fail "26. TERM group ($(sig_state))"

# as the cron runs it: the reader of the renew's output dies of the TERM too,
# and sudo, the prefix of each file command and of the probe, passes the TERM
# on to its command, which keeps an ignored signal ignored (the stub does both)
cat >"$T/bin/relay.py" <<'EOF'
import os, signal, sys
pid = os.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
signal.signal(signal.SIGTERM, lambda *_: os.kill(pid, signal.SIGTERM))
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) & 255)
EOF
printf '#!/bin/bash\nout="$(bash "%s" renew 2>&1)"\necho "$out"\n' "$CRED" >"$T/bin/tickjob"; chmod +x "$T/bin/tickjob"
sig_reset slow; CRED_SU="python3 -I $T/bin/relay.py" renew_bg bash "$PROJ_ROOT/src/bash/scripts/cron-no-stack.sh" "$T/cns.lock" "$T/bin/tickjob"
wait_event 60 used; kill -TERM "$rpid"
wait_event 60 pid_gone "$rpid" && lock_held && pass "26. TERM to cron-no-stack.sh above the renew: the job ends, the lock stays held and fresh, the copy stays" \
  || fail "26. TERM wrapper, held ($(sig_state))"
touch "$T/vendor/go"
renewed_live && pass "26. ...then the renewed login is live, the lock released" || fail "26. TERM wrapper ($(sig_state))"

for m in hang deaf; do
  sig_reset "$m"; PT=3 renew_bg bash "$CRED" renew
  wait_event 60 used; kill -TERM -- "-$rpid"
  wait_event 60 renew_idle && [ ! -e "$T/here.lock" ] && grep -q rt-V0-secret "$T/here/cred.json" && [ "$(copies)" = 0 ] \
    && pass "26. a hung claude ($m) after a group TERM: the probe's timeout ends it, the lock released" || fail "26. hung, $m ($(sig_state))"
done

# 31. SPL-10042: the CLI of every probe carries the marker, behind a prefix
# that drops the environment, as sudo does, and behind timeout
sig_reset ok
for m in claude grok; do printf '#!/bin/bash\necho "%s ${SPL_LOGIN_PROBE:-none}" >>"%s/marks"\necho ok\n' "$m" "$T" >"$T/home/.local/bin/$m"; chmod +x "$T/home/.local/bin/$m"; done
marked() { env -u LOGIN_PROBE_CMD -u LOGIN_CLAUDE_BIN "${RENEW_ENV[@]}" LOGIN_SUDO="env -i PATH=$PATH" LOGIN_KIND="$1" bash "$CRED" "${@:2}" >/dev/null 2>&1; }
marked claude probe; marked grok probe; marked claude fprobe grok -; marked claude renew
[ "$(paste -sd, "$T/marks")" = "claude 1,grok 1,grok 1,claude 1" ] && pass "31. the probe of claude and grok, the f-op's and the renewal's carry SPL_LOGIN_PROBE=1" || fail "31. marks: $(paste -sd, "$T/marks")"

# 25. SPL-9185: the tick publishes its state dir in the watchdog dir
reset; mkdir -p "$T/spool/dispatch/wd"
out="$(tick)"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$T/spool/dispatch/wd/login-state.dir" 2>/dev/null)" = "$T/state" ] && ! grep -q 'login-state.dir' <<<"$out" \
  && pass "25. the tick writes its state dir to <wd>/login-state.dir" || fail "25. note (rc $rc: $out; note '$(cat "$T/spool/dispatch/wd/login-state.dir" 2>/dev/null)')"
reset; out="$(tick)"
[ ! -e "$T/spool/dispatch/wd" ] && pass "25. no watchdog dir: none made" || fail "25. a wd dir was made ($(ls "$T/spool/dispatch"))"

# 27. SPL-9303: no process the kick starts holds the tick's lock or its output
mkdir -p "$T/proj"
cat >"$T/proj/run" <<EOF
#!/bin/bash
flock -w "\$KICK_WAIT" "$T/state/tick.lock" true && l=free || l=held
i=0; while [ ! -f "$T/tick-over" ] && [ \$i -lt \$((KICK_WAIT * 10)) ]; do sleep 0.1; i=\$((i + 1)); done
[ -f "$T/tick-over" ] && o=free || o=held
echo "lock=\$l pipe=\$o via=\$PROBE_VIA dry=\$DRY_RUN args=\$*" >"$T/kick.tmp"; mv "$T/kick.tmp" "$T/kicked"
EOF
chmod +x "$T/proj/run"
# kick_real WAIT [REDEFINITION]: one tick's lock, kick and unlock; its output
# is read through a pipe, as cron does, so a held pipe holds this call.
kick_real() {
  reset; rm -f "$T/tick-over" "$T/kicked"; mkdir -p "$T/state"; echo aaaaaaaaaaaa >"$T/state/probe.sha"
  SNIPPET="${2:-}"' LC_DRY=0; LC_STATE="$T_LC"; LC_CRED="echo bbbbbbbbbbbb 1"; PROJ_PATH="$T_PROJ"
    exec 8>>"$LC_STATE/tick.lock"; flock -n 8 || exit 1; SPOOL_TEST="" _lc_probe_kick ok; exec 8>&-' \
    in_orc IN_ORC_RUN=spl-agent-login-check T_LC="$T/state" T_PROJ="$T/proj" KICK_WAIT="$1" LOGIN_PROBE_KICK_CMD= \
    AUTH_REPLICA_STATE_DIR="$T/state/ar" 2>&1 | cat >"$T/kick.out"
  touch "$T/tick-over"; wait_event 60 test -f "$T/kicked"; cat "$T/kicked" 2>/dev/null
}
got="$(kick_real 10)"
[ "$got" = "lock=free pipe=free via=claude dry=0 args=-a do_spl_post_renewal_probe" ] \
  && pass "27. the started probe gets the tick's lock at once, the tick's output is closed" || fail "27. kick ($got; $(cat "$T/kick.out"))"
got="$(kick_real 2 '_lc_probe_start() { ( cd "$PROJ_PATH" && PROBE_VIA="$1" DRY_RUN=0 setsid nohup ./run -a do_spl_post_renewal_probe >>"$LC_STATE/o" 2>&1 </dev/null 8>&- & ) || true; };')"
[[ "$got" == "lock=held pipe=held "* ]] && pass "27. red control: the old start held both" || fail "27. red control ($got; $(cat "$T/kick.out"))"

# 28. SPL-9360: the kick's real start, through the real ./run, on a scratch
# tmux server: the probe claude (a stub, found through the login shell of the
# HOME the window runs with, as the real one is) runs in the window
# renewal-probe@box1 of that server, never detached, and the window closes
sk28="$T/tm/s28.sock"; h28="$T/h28"; mkdir -p "$T/tm" "$h28/bin" "$T/sp28/agents" "$T/st28"
printf 'SPOOL_TMUX_SOCKET=%s\nSPOOL_BOX_TAG=box1\n' "$sk28" >"$T/box28.env"
cat >"$h28/bin/claude" <<STUB
#!/bin/bash
w=none; [[ -n "\${TMUX_PANE:-}" ]] && w="\$(tmux display-message -p -t "\$TMUX_PANE" '#{window_name}')"
echo "claude window=\$w" >"$T/c28.tmp"; mv "$T/c28.tmp" "$T/calls28"
echo "PROBE-DONE 0"
STUB
chmod +x "$h28/bin/claude"; printf 'PATH="%s/bin:$PATH"\n' "$h28" >"$h28/.profile"
tm28() { env -u TMUX HOME="$h28" tmux -f /dev/null -S "$sk28" "$@"; }
trap 'tm28 kill-server 2>/dev/null; rm -rf "$T"' EXIT
tm28 new-session -d -s s28 'exec sleep 600'
SNIPPET='LC_STATE="$T_LC"; _lc_probe_start claude' in_orc IN_ORC_RUN=spl-agent-login-check T_LC="$T/st28/lc" \
  SPOOL_ROOT="$T/sp28" SPOOL_BOX_ENV="$T/box28.env" SPOOL_BOX_TAG=box1 SPOOL_AGENT_USER="$(id -un)" HOME="$h28" TMUX= TMUX_PANE= \
  SPOOL_TMUX_SOCKET= LOGIN_STATE_DIR="$T/st28/lc" PROBE_STATE_DIR="$T/st28/probe" LOGIN_COOLDOWN_MIN=10 LOGIN_CRED_CMD=true 2>&1
wait_event 120 grep -q 'the probe claude ran it\|did not finish\|NOT done\|FATAL' "$T/st28/post-renewal-probe.out"
got="$(cat "$T/calls28" 2>/dev/null)"
[ "$got" = "claude window=renewal-probe@box1" ] && grep -q 'the probe claude ran it, PROBE-DONE 0' "$T/st28/post-renewal-probe.out" \
  && ! tm28 list-windows -a -F '#{window_name}' | grep -q renewal-probe \
  && pass "28. the kick's probe claude runs in the tmux window renewal-probe@box1, which closes when it ends" \
  || fail "28. probe window (${got:-no claude ran}; $(tail -n 5 "$T/st28/post-renewal-probe.out" 2>/dev/null))"

# 29. SPL-9559: the peer does not renew the login
hasrt() { jq -e '.claudeAiOauth | has("refreshToken") or has("refreshTokenExpiresAt")' "$1" >/dev/null; }
cred29() { cred "$1" "$2" "$3"; jq -c '.claudeAiOauth.refreshTokenExpiresAt = 9000' "$1" >"$1.n" && cat "$1.n" >"$1"; rm -f "$1.n"; }
fix29() { reset; cred29 "$T/here/cred.json" GOOD 5000; cred "$T/peer/cred.json" OLD 2000; printf '%s' "$1" >"$T/peer/box.env"; cp -p "$T/here/cred.json" "$T/here29"; }
fix29 $'SPOOL_LOGIN_RENEW=0\n'
out="$(tick)"; rc=$?
[ "$rc" = 0 ] && ! hasrt "$T/peer/cred.json" && [ "$(jq -r '.claudeAiOauth | .accessToken, .expiresAt' "$T/peer/cred.json" | tr '\n' ' ')" = "at-GOOD 5000 " ] \
  && grep -q 'copied=1 stopped=0 restored=0 failed=0' <<<"$out" && [ "$(stat -c %a "$T/peer/cred.json")" = 600 ] && [ -z "$(find "$T/peer" -name '.cred-in*')" ] \
  && pass "29. the push to a peer that does not renew: no renewal token there, copied=1 failed=0" || fail "29. push (rc $rc: $out; $(cat "$T/calls"))"
cmp -s "$T/here29" "$T/here/cred.json" && pass "29. the refresher keeps both keys, the same bytes" || fail "29. the refresher's file changed"
: >"$T/calls"; out="$(tick)"; rc=$?
[ "$rc" = 0 ] && ! grep -qE 'peer satellite (get|put)|^send ' "$T/calls" && grep -q 'copied=0 .*failed=0 alerted=0' <<<"$out" && ! grep -q 'differ' <<<"$out" \
  && pass "29. the next tick: no copy, no warning" || fail "29. next tick (rc $rc: $out; $(cat "$T/calls"))"
cred "$T/peer/cred.json" OTHER 5000; : >"$T/calls"; out="$(tick)"
grep -q 'credentials differ .* with the same expiry: not copied' "$T/calls" && ! grep -q 'peer satellite put' "$T/calls" \
  && pass "29. control: another login of the same expiry still warns" || fail "29. other login ($out; $(cat "$T/calls"))"
# a peer whose put lands another login and answers that file's own sha
cat >"$T/bin/peer-wrong" <<EOF
#!/bin/bash
if [ "\$2" = put ]; then jq -c '.claudeAiOauth.accessToken = "at-WRONG"' | "$T/bin/peer" "\$@"; else exec "$T/bin/peer" "\$@"; fi
EOF
chmod +x "$T/bin/peer-wrong"
fix29 $'SPOOL_LOGIN_RENEW=0\n'
out="$(PEER_CMD="$T/bin/peer-wrong" tick)"
[ "$(jq -r .claudeAiOauth.accessToken "$T/peer/cred.json")" = at-WRONG ] && grep -q 'copied=0 .*failed=1 ' <<<"$out" && grep -q 'FAILED to push the credential here -> sat' "$T/calls" \
  && pass "29. the push lands another login there: copied=0 failed=1" || fail "29. another login landed ($out; $(cat "$T/calls"))"
for v in '' $'SPOOL_LOGIN_RENEW=1\n'; do
  fix29 "$v"; out="$(tick)"
  cmp -s "$T/here/cred.json" "$T/peer/cred.json" && hasrt "$T/peer/cred.json" && grep -q 'copied=1 .*failed=0' <<<"$out" \
    && pass "29. control: box.env '${v%$'\n'}': both keys kept" || fail "29. control '$v' ($out)"
done
put29() { "$T/bin/peer" satellite put 2>&1; }
fix29 $'SPOOL_LOGIN_RENEW=0\n'
out="$(jq -c 'del(.claudeAiOauth.refreshToken)' "$T/here/cred.json" | put29)"; rc=$?
[ "$rc" = 1 ] && grep -q 'no Claude login' <<<"$out" && grep -q rt-OLD "$T/peer/cred.json" \
  && pass "29. an input with no renewal token is still refused" || fail "29. tokenless (rc $rc: $out)"
for v in SPOOL_LOGIN_RENEW=2 SPOOL_LOGIN_RENEW=no; do
  fix29 "$v"; out="$(put29 <"$T/here/cred.json")"; rc=$?
  [ "$rc" = 1 ] && grep -q 'must be 0 or 1' <<<"$out" && grep -q rt-OLD "$T/peer/cred.json" && [ -z "$(find "$T/peer" -name '.cred-in*' -o -name '*.bak-login-*')" ] \
    && pass "29. $v: nothing written, exit 1" || fail "29. $v (rc $rc: $out)"
done
printf '#!/bin/sh\nexit 1\n' >"$T/bin/nosudo"; mkdir -p "$T/nosudo"; mv "$T/bin/nosudo" "$T/nosudo/sudo"; chmod +x "$T/nosudo/sudo"
fix29 $'SPOOL_LOGIN_RENEW=0\n'; chmod 000 "$T/peer/box.env"
# the helper puts the system dirs first on PATH: a copy without that line meets the stub
sed '/^PATH=/d' "$CRED" >"$T/cred-nosudo.sh"
if [ -r "$T/peer/box.env" ]; then echo "SKIP: 29. unreadable box.env (this user reads every file)"
else
  out="$(PATH="$T/nosudo:$PATH" LOGIN_SUDO='' LOGIN_BOX_ENV="$T/peer/box.env" LOGIN_CRED_FILE="$T/peer/cred.json" bash "$T/cred-nosudo.sh" put 2>&1 <"$T/here/cred.json")"; rc=$?
  [ "$rc" = 1 ] && grep -q 'box.env cannot be read' <<<"$out" && grep -q rt-OLD "$T/peer/cred.json" \
    && pass "29. a box.env that cannot be read: nothing written, exit 1" || fail "29. unreadable (rc $rc: $out)"
fi
n=0
for v in 'SPOOL_LOGIN_RENEW="0"' "SPOOL_LOGIN_RENEW='0' # another box" 'export SPOOL_LOGIN_RENEW=0  # x' $'SPOOL_LOGIN_RENEW=1\nSPOOL_LOGIN_RENEW=0' $'SPOOL_LOGIN_RENEW=0\r\n'; do
  fix29 "$v"; put29 <"$T/here/cred.json" >/dev/null; hasrt "$T/peer/cred.json" || n=$((n + 1))
done
for v in '#SPOOL_LOGIN_RENEW=0' 'XSPOOL_LOGIN_RENEW=0' 'SPOOL_LOGIN_RENEW_X=0' 'SPOOL_LOGIN_RENEW=' $'SPOOL_LOGIN_RENEW=0\nSPOOL_LOGIN_RENEW=1'; do
  fix29 "$v"; put29 <"$T/here/cred.json" >/dev/null; hasrt "$T/peer/cred.json" && grep -q rt-GOOD "$T/peer/cred.json" && n=$((n + 1))
done
[ "$n" = 10 ] && pass "29. box.env's forms: 5 read as 0, 5 near misses keep the token" || fail "29. box.env forms ($n of 10)"

# 30. SPL-10026: which ticks start the Auth Replicator (PROBE_HERE of 24)
PROBE_HERE="$PROBE_R24"
tick30() { ROLES="${ROLES-login-replica}"; : >"$T/calls"
  out="$(BOX_CRONS_ROLES="$ROLES" LOGIN_REPLICA_KICK_CMD="f() { echo \"replica \$1\" >>'$T/calls'; }; f" AUTH_REPLICA_STATE_DIR="$T/ar30" NOW=$NOW0 tick)"; unset ROLES; }
kicked() { grep '^replica ' "$T/calls" | paste -sd, -; }
rm -rf "$T/ar30"; mkdir "$T/ar30"; renew_reset ok 600; tick30
[ "$(grep -E '^replica|satellite put' "$T/calls" | paste -sd, -)" = "peer satellite put,replica publish" ] && grep -q 'copied=1 .*failed=0' <<<"$out" \
  && [ "$(grep -c '^  auth replica publish started at once' <<<"$out")" = 1 ] \
  && pass "30. a renewal starts one publish, after the push to the peer, one line" || fail "30. publish ($out; $(cat "$T/calls"))"
renew_reset dead 600; tick30; [ "$(kicked)" != "replica publish" ] && pass "30. a failed renewal publishes nothing" || fail "30. failed renewal ($out)"
dead30() { reset; cred "$T/here/cred.json" DEAD $(( (NOW0 + 20000) * 1000 )); cp -p "$T/here/cred.json" "$T/peer/cred.json"; [ -z "${1:-}" ] || echo "$1" >"$T/here/probe-dead"; }
dead30; tick30; k1="$(kicked)"; tick30; k2="$(kicked)"; echo $(( $(date +%s) - 60 )) >"$T/state/replica.fetch"; tick30; k3="$(kicked)"
[ "$k1|$k2|$k3" = "replica fetch||replica fetch" ] && pass "30. probe expired, hours before the expiry: one fetch, the next one a minute later" || fail "30. fetch ($k1|$k2|$k3; $out)"
got=""
dead30; ROLES="desk" tick30; got+="$(kicked)$(grep 'auth replica' <<<"$out")"
dead30; touch "$T/ar30/untrusted"; tick30; got+="$(kicked)$(grep 'auth replica' <<<"$out")"; rm "$T/ar30/untrusted"
dead30; DRY=1 tick30; got+="$(kicked)"; [ ! -e "$T/state/replica.fetch" ] || got+=marker
dead30 "You've hit your limit"; tick30; grep -q probe=limited <<<"$out" || got+="not limited"; got+="$(kicked)"
dead30 "some other error"; tick30; grep -q probe=unknown <<<"$out" || got+="not unknown"; got+="$(kicked)"
reset; tick30; got+="$(kicked)"
[ -z "$got" ] && pass "30. controls: no role, untrusted, a dry run, limited, unknown, ok: nothing started" || fail "30. controls ($got; $out)"
PROBE_HERE="$PROBE_KEEP"

# 31. the cost: processes, never seconds. cost [COMMAND]: after COMMAND, one
# healthy tick; DIRNAME and SUDO = how many it started. T/cred-nosudo.sh (29)
# is the cred script without its PATH line, so it meets the sudo stub.
mkdir -p "$T/shim"
printf '#!/bin/sh\necho dirname >>"%s/starts"\nexec "%s" "$@"\n' "$T" "$(command -v dirname)" >"$T/shim/dirname"
printf '#!/bin/sh\necho sudo >>"%s/starts"\nexit 1\n' "$T" >"$T/shim/sudo"; chmod +x "$T/shim/"*
cost() {
  reset; "$@"; : >"$T/starts"; out="$(PATH="$T/shim:$PATH" CRED="$T/cred-nosudo.sh" tick)"
  DIRNAME=$(grep -cx dirname "$T/starts") SUDO=$(grep -cx sudo "$T/starts")
}
[ ! -s "$MISSING" ] && pass "31. no run file is missing from IN_ORC_RUN" || fail "31. add the run file of: $(sort -u "$MISSING" | xargs)"
cost true
grep -q 'probe=ok ' <<<"$out" && [ "$DIRNAME" -le 12 ] && pass "31. one tick does not load every run file (at most 12 dirname)" || fail "31. one tick: $DIRNAME dirname, over 12: are all run files sourced again? ($out)"
[ "$SUDO" = 0 ] && pass "31. one tick starts no sudo" || fail "31. one tick: $SUDO sudo: is the fixture's box.env gone?"
cost rm -f "$T/spool/box.env"; s31=$SUDO
IN_ORC_RUN="" cost true
[ "$s31" -gt 0 ] && [ "$DIRNAME" -gt 12 ] && pass "31. CONTROL: no box.env starts sudo, all run files loaded start over 12 dirname" || fail "31. CONTROL ($s31 sudo, $DIRNAME dirname)"

echo "spl-agent-login-check: $fails failed"
exit $(( fails > 0 ))
