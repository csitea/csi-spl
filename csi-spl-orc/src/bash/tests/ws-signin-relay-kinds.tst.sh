#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 192 row L4, the grok and agy terminal logins of the web-UI
#          sign-in relay (lib/bash/funcs/spl-ws-signin-kinds.func.sh, seam 1
#          of do_spl_ws_signin_relay), on fixtures under $T as the current
#          user standing in for W's OS user on a box claimed by W: tmux, grok
#          and agy are stubs, no real login, no hub, a fake input and login
#          file built at run time.
#   1. (n=3) grok start: DRY_RUN unset makes no session; DRY_RUN=0 runs
#      `grok login --device-auth` with W's HOME in a 1000-column session
#      signin-<W>-grok and reports the device URL; already signed in ->
#      signed_in_already
#   2. (n=2) grok input (device code): the input is never typed into tmux;
#      no sign-in yet -> delivered reason=device; the login file appears ->
#      signed_in, the session ended
#   3. (n=2) agy start: the CLI's menu gets Enter (Google OAuth), then the
#      URL is reported; agy input: the line goes to tmux on STDIN
#      (load-buffer -), Enter; signed_in once the login file appears
#   4. (n=2) renew: refused no_label for grok and agy (no account id)
#   5. (n=3) out: grok's own logout with W's HOME, its login file gone,
#      signed_out, after-switch seam (2) run; agy's file gone; a dry run
#      touches nothing
#   6. (n=2) status: signed_in, relayable=yes, the flow; no login content
#   7. (n=1) end: ends signin-<W>-<kind>, not claude's session
#   8. (n=5) red control (spec 192 L4): a kind marked no_relay refuses start,
#      input and renew with failed no_relay and no tmux call, the input in no
#      buffer; its status reads relayable=no; out still signs it out
#   9. (n=1) R1: the input and the login file's content are in no output,
#      log or argv
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

ME=$(id -un)
RT=$(mktemp -d -p /dev/shm 2>/dev/null) || { echo "SKIP: no tmpfs /dev/shm"; exit 0; }
trap 'rm -rf "$T" "$RT"' EXIT
chmod 0700 "$RT"
[[ "$(stat -f -c %T "$RT")" == tmpfs ]] || { echo "SKIP: /dev/shm is not tmpfs"; exit 0; }
H="$T/whome" GF="$T/whome/.grok/auth.json" AF="$T/whome/.agy-login"
mkdir -p "$H/.grok" "$T/stub" "$T/ws/wsa"
echo wsa >"$T/ws/claim"
INPUT="relay-input-$RANDOM$RANDOM-fake" TOKEN="tok-$RANDOM$RANDOM-fake"
export TOKEN

# tmux: has-session answers $T/has; capture-pane shows $T/pane; load-buffer
# keeps its stdin in $T/buffer; set/show-options keep session options in
# $T/opt-<name>; Enter runs $T/on-enter. Every argv is logged.
cat >"$T/stub/tmux" <<'EOF'
#!/bin/sh
echo "tmux $*" >>"$STUB_LOG"
case " $* " in
  *" has-session "*) exit "$(cat "$STUB_DIR/has" 2>/dev/null || echo 1)" ;;
  *" new-session "*) echo 0 >"$STUB_DIR/has"; rm -f "$STUB_DIR"/opt-* ;;
  *" kill-session "*) echo 1 >"$STUB_DIR/has" ;;
  *" capture-pane "*) cat "$STUB_DIR/pane" 2>/dev/null ;;
  *" load-buffer "*) cat >"$STUB_DIR/buffer" ;;
  *" set-option "*) eval "k=\${$(($# - 1))} v=\${$#}"; printf '%s\n' "$v" >"$STUB_DIR/opt-$k" ;;
  *" show-options "*) eval "k=\${$#}"; cat "$STUB_DIR/opt-$k" 2>/dev/null ;;
  *" send-keys "*Enter*) [ -x "$STUB_DIR/on-enter" ] && "$STUB_DIR/on-enter" ;;
esac
exit 0
EOF
cat >"$T/stub/grok" <<'EOF'
#!/bin/sh
echo "grok home=$HOME $*" >>"$STUB_LOG"
[ "$*" = logout ] && rm -f "$HOME/.grok/auth.json"
exit 0
EOF
printf '#!/bin/sh\necho "agy home=$HOME $*" >>"$STUB_LOG"\n' >"$T/stub/agy"
chmod +x "$T/stub/tmux" "$T/stub/grok" "$T/stub/agy"

GURL="https://example.com/oauth2/device?user_code=ABCD-EFGH"
AURL="https://example.com/o/oauth2/auth?redirect_uri=https%3A%2F%2Fexample.com%2Fcb&state=s1"
grok_pane() { printf 'To sign in, open this URL in your browser:\n  %s\nWaiting for authorization...\n' "$GURL" >"$T/pane"; }
agy_menu() {
  printf ' Select login method:\n > 1. Google OAuth\n   2. Use a Google Cloud project\n' >"$T/pane"
  printf ' If not:\n %s\n paste the authorization code below:\n' "$AURL" >"$T/pane-url"
  printf '#!/bin/sh\ncp "%s/pane-url" "%s/pane"\n' "$T" "$T" >"$T/on-enter"
  chmod +x "$T/on-enter"
}
signin() { printf '{"token":"%s"}\n' "$TOKEN" >"$1"; }

# wsr <VAR=value>...: the action as W (= this user) on a box claimed by wsa,
# stdin from $T/in; stdout and stderr in $T/o (all of it kept in $T/all).
wsr() {
  : >"$T/calls.log"
  SNIPPET=do_spl_ws_signin_relay IN_ORC_RUN="spl-ws-claude-signin spl-ws-signin-relay" in_orc HOME="$H" \
    SPL_WS_BASE="$T/ws" SPL_WS_USER="$ME" SPOOL_AGENT_USER=fleetusr TENANT_ID=wsa STUB_DIR="$T" \
    SPL_CLAUDE_SIGNIN_RUNTIME="$RT" SPL_SIGNIN_RELAY_WAIT=0 SIGNIN_RELAY_ID=r-1 TOKEN="$TOKEN" \
    SPL_WSK_HOME="$H" SPOOL_AGY_AUTH_MARKER=.agy-login SPL_SIGNIN_RELAY_KINDS="claude grok agy" \
    "$@" <"$T/in" >"$T/o" 2>&1
  local rc=$?
  cat "$T/o" "$T/calls.log" >>"$T/all"
  return "$rc"
}
report() { grep '^SIGNIN_RELAY ' "$T/o" | tail -n 1; }
notmux() { ! grep -qE 'new-session|load-buffer|send-keys' "$T/calls.log"; }
printf '%s\n' "$INPUT" >"$T/in"
G=(SIGNIN_RELAY_KIND=grok) A=(SIGNIN_RELAY_KIND=agy)

# ---- 1. grok start -------------------------------------------------------------
echo 1 >"$T/has"; grok_pane
wsr "${G[@]}" SIGNIN_RELAY_OP=start; rc=$?
if (( rc == 0 )) && notmux && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=dry_run" ]]; then pass "1 grok start DRY_RUN unset: no session"
else fail "1 grok dry: rc=$rc $(cat "$T/o")"; fi
echo 1 >"$T/has"
wsr "${G[@]}" SIGNIN_RELAY_OP=start DRY_RUN=0; rc=$?
if (( rc == 0 )) && grep -qE "new-session -d -x 1000 -y 50 -c $H -s signin-wsa-grok env .*HOME=$H $T/stub/grok login --device-auth$" "$T/calls.log" &&
  [[ "$(report)" == "SIGNIN_RELAY state=url url=$GURL" ]]; then
  pass "1 grok start: grok login --device-auth with W's HOME, 1000 columns, the device URL reported"
else fail "1 grok start: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls.log")"; fi
echo 1 >"$T/has"; signin "$GF"
wsr "${G[@]}" SIGNIN_RELAY_OP=start DRY_RUN=0; rc=$?
if (( rc == 1 )) && [[ "$(report)" == *"reason=signed_in_already" ]] && notmux; then pass "1 grok start while signed in: signed_in_already"
else fail "1 grok signed in: rc=$rc $(cat "$T/o")"; fi
rm -f "$GF"

# ---- 2. grok input (device code) ------------------------------------------------
echo 1 >"$T/has"; wsr "${G[@]}" SIGNIN_RELAY_OP=start DRY_RUN=0 >/dev/null
rm -f "$T/buffer"
wsr "${G[@]}" SIGNIN_RELAY_OP=input DRY_RUN=0; rc=$?
if (( rc == 0 )) && [[ "$(report)" == "SIGNIN_RELAY state=delivered reason=device" ]] && notmux && [[ ! -e "$T/buffer" ]]; then
  pass "2 grok input before the browser confirm: nothing typed, delivered reason=device"
else fail "2 grok input pending: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls.log")"; fi
signin "$GF"
wsr "${G[@]}" SIGNIN_RELAY_OP=input DRY_RUN=0; rc=$?
if (( rc == 0 )) && [[ "$(report)" == "SIGNIN_RELAY state=signed_in account=none" ]] && grep -q 'kill-session -t =signin-wsa-grok' "$T/calls.log" && notmux; then
  pass "2 grok confirmed: signed_in, the login session ended"
else fail "2 grok signed_in: rc=$rc $(cat "$T/o")"; fi

# ---- 3. agy start and input (pasted code) ---------------------------------------
echo 1 >"$T/has"; agy_menu
wsr "${A[@]}" SIGNIN_RELAY_OP=start DRY_RUN=0; rc=$?
if (( rc == 0 )) && grep -qE "new-session .* -s signin-wsa-agy env .*HOME=$H $T/stub/agy$" "$T/calls.log" &&
  grep -q 'send-keys -t =signin-wsa-agy Enter' "$T/calls.log" && [[ "$(report)" == "SIGNIN_RELAY state=url url=$AURL" ]]; then
  pass "3 agy start: the bare CLI, Enter on Google OAuth, then its URL reported"
else fail "3 agy start: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls.log")"; fi
printf '#!/bin/sh\nprintf "%%s\\n" "{\\"token\\":\\"$TOKEN\\"}" >"%s"\n' "$AF" >"$T/on-enter"
wsr "${A[@]}" SIGNIN_RELAY_OP=input DRY_RUN=0; rc=$?
if (( rc == 0 )) && [[ "$(cat "$T/buffer" 2>/dev/null)" == "$INPUT" ]] && grep -q 'load-buffer -b spool-signin-wsa-agy -' "$T/calls.log" &&
  [[ "$(report)" == "SIGNIN_RELAY state=signed_in account=none" ]]; then
  pass "3 agy input: the code on stdin into tmux, Enter, signed_in"
else fail "3 agy input: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls.log")"; fi
rm -f "$T/on-enter"

# ---- 4. renew ------------------------------------------------------------------
for k in grok agy; do
  wsr SIGNIN_RELAY_KIND=$k SIGNIN_RELAY_OP=renew DRY_RUN=0; rc=$?
  if (( rc == 1 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=no_label" ]] && notmux; then pass "4 $k renew: no_label, nothing started"
  else fail "4 $k renew: rc=$rc $(cat "$T/o")"; fi
done

# ---- 5. out ------------------------------------------------------------------
wsr "${G[@]}" SIGNIN_RELAY_OP=out; rc=$?
if (( rc == 0 )) && [[ -s "$GF" ]] && ! grep -q 'grok home' "$T/calls.log"; then pass "5 out DRY_RUN unset: nothing touched"
else fail "5 out dry: rc=$rc $(cat "$T/o")"; fi
printf 'do_spl_ws_vendor_restart() { echo "restart $TENANT_ID $VENDOR_KIND $DRY_RUN" >>"$STUB_LOG"; }\n' >"$T/restart.sh"
wsr "${G[@]}" SIGNIN_RELAY_OP=out DRY_RUN=0 SNIPPET="source $T/restart.sh; do_spl_ws_signin_relay"; rc=$?
if (( rc == 0 )) && grep -qx "grok home=$H logout" "$T/calls.log" && [[ ! -e "$GF" ]] && grep -qx 'restart wsa grok 0' "$T/calls.log" &&
  [[ "$(report)" == "SIGNIN_RELAY state=signed_out" ]]; then
  pass "5 grok out: grok logout with W's HOME, its login file gone, the after-switch seam ran"
else fail "5 grok out: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls.log")"; fi
wsr "${A[@]}" SIGNIN_RELAY_OP=out DRY_RUN=0; rc=$?
if (( rc == 0 )) && [[ ! -e "$AF" ]] && [[ "$(report)" == "SIGNIN_RELAY state=signed_out" ]]; then pass "5 agy out: its login file gone, signed_out"
else fail "5 agy out: rc=$rc $(cat "$T/o")"; fi

# ---- 6. status ---------------------------------------------------------------
signin "$GF"
wsr "${G[@]}" SIGNIN_RELAY_OP=status; rc=$?
if (( rc == 0 )) && [[ "$(report)" == "SIGNIN_RELAY state=status signed_in=yes account=none plan=unknown expires=unknown weekly=unknown reset=unknown relayable=yes flow=device" ]]; then
  pass "6 grok status: signed_in=yes relayable=yes flow=device"
else fail "6 grok status: rc=$rc $(cat "$T/o")"; fi
wsr "${A[@]}" SIGNIN_RELAY_OP=status; rc=$?
if (( rc == 0 )) && [[ "$(report)" == *" signed_in=no "*"relayable=yes flow=paste" ]]; then pass "6 agy status: signed_in=no flow=paste"
else fail "6 agy status: rc=$rc $(cat "$T/o")"; fi
wsr "${A[@]}" SIGNIN_RELAY_OP=status SPL_SIGNIN_RELAY_KINDS="claude grok"; rc=$?
if (( rc == 3 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=switch_off" ]]; then pass "6 agy status with its switch off: refused switch_off (SPL-7930)"
else fail "6 agy status, switch off: rc=$rc $(cat "$T/o")"; fi

# ---- 7. end --------------------------------------------------------------------
wsr "${G[@]}" SIGNIN_RELAY_OP=end DRY_RUN=0; rc=$?
if (( rc == 0 )) && grep -q 'kill-session -t =signin-wsa-grok' "$T/calls.log" && ! grep -q 'kill-session -t =signin-wsa$' "$T/calls.log" &&
  [[ "$(report)" == "SIGNIN_RELAY state=ended" ]]; then pass "7 grok end: its own session ended, claude's untouched"
else fail "7 grok end: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls.log")"; fi

# ---- 8. red control: a no_relay kind -----------------------------------------
NR=(SIGNIN_RELAY_KIND=grok SPL_WSK_FLOWS="agy=paste")
rm -f "$GF"
for op in start input renew; do
  echo 1 >"$T/has"; grok_pane; rm -f "$T/buffer"
  wsr "${NR[@]}" SIGNIN_RELAY_OP=$op DRY_RUN=0; rc=$?
  if (( rc == 1 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=no_relay" ]] && notmux && [[ ! -e "$T/buffer" ]]; then
    pass "8 no_relay grok: $op refused no_relay, no tmux call"
  else fail "8 no_relay $op: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls.log")"; fi
done
wsr "${NR[@]}" SIGNIN_RELAY_OP=status; rc=$?
if (( rc == 0 )) && [[ "$(report)" == *"relayable=no flow=no_relay" ]]; then pass "8 no_relay grok status: relayable=no"
else fail "8 no_relay status: rc=$rc $(cat "$T/o")"; fi
signin "$GF"
wsr "${NR[@]}" SIGNIN_RELAY_OP=out DRY_RUN=0; rc=$?
if (( rc == 0 )) && [[ ! -e "$GF" ]] && [[ "$(report)" == "SIGNIN_RELAY state=signed_out" ]]; then pass "8 no_relay grok out: still signs out"
else fail "8 no_relay out: rc=$rc $(cat "$T/o")"; fi

# ---- 9. R1 --------------------------------------------------------------------
if ! grep -qF -e "$INPUT" -e "$TOKEN" "$T/all"; then pass "9 R1: no input or login content in any output, log or argv"
else fail "9 R1: $(grep -m 3 -F -e "$INPUT" -e "$TOKEN" "$T/all")"; fi

echo "-- ws-signin-relay-kinds.tst.sh: $fails failed"
(( fails == 0 ))
