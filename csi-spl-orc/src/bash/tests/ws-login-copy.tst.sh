#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 192 row L8, do_spl_ws_login_copy (the box-to-box login copy
#          per workspace OS user) and agent-login-cred.sh's LOGIN_TENANT and
#          LOGIN_KIND, on synthetic boxes under $T: each box is a dir with its
#          own box.env, workspace base and claim; the current user stands in
#          for each workspace's OS user; a stub plays ssh (the peer's helper
#          runs with that box's settings); the probes are stubs; every login
#          is a fake token built at run time. No real login, no ssh, no hub.
#   1. (n=2) dry run: nothing written on any peer; the report plans it
#   2. (n=4) claude, pins b,c,d, peer lines b,c,x: b and c get the login of
#      W's runtime dir (same sha12, mode 600, the old one kept as
#      .bak-login-<UTC>) and its account fields; x is skipped and untouched
#      (R5), d unreached; report state=copied peers=b,c account=acct-<8 hex>
#      skipped=x unreached=d
#   3. (n=1) red control R5: the pin check removed -> x IS written (the
#      check of case 2 sees it)
#   4. (n=2) no pins (SIGNIN_RELAY_PEERS empty or unset) -> no_peers, 0 copies
#   5. (n=4) R10, grok: shared fleet peer s hosts w1 and w2: a w1 copy lands
#      in w1's home, w2's login sha unchanged; red control: the helper asked
#      to write w1's login as w2's user is refused, w2 unchanged; a peer
#      claimed by w2 refuses a w1 copy (failed=), w2's file unchanged
#   6. (n=3) the login here: none -> not_signed_in; probes expired ->
#      source_not_ok; nothing copied either way; the relay bound another user
#      -> wrong_user
#   7. (n=1) the peer's probe fails -> failed=b, state=failed copy_failed
#   8. (n=1) agy: its token and its other cnf file reach the peer
#   9. (n=1) through the relay: SIGNIN_RELAY_OP=copy runs it (seam 3)
#  10. (n=3) the helper alone: an operator box serves the fleet workspace as
#      its agent user (slot 1) and refuses another workspace; slot 2 with
#      LOGIN_TENANT is a usage error
#  11. (n=1) R5: no token and no sha beyond 12 hex in any output or call
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

ME=$(id -un)
CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
RT=$(mktemp -d -p /dev/shm 2>/dev/null) || { echo "SKIP: no tmpfs /dev/shm"; exit 0; }
trap 'rm -rf "$T" "$RT"' EXIT
chmod 0700 "$RT"
TOKEN="tok-$RANDOM$RANDOM-fake"
mkdir -p "$T/bin"

# mkbox <box> <claim|-> [hosted ws...]: a box dir with box.env, a claim (or
# none) and, for a fleet box, hosted workspaces under its fleet base; its
# settings for the peer stub in $T/<box>/env.
mkbox() {
  local b="$1" c="$2" w; shift 2
  mkdir -p "$T/$b/ws" "$T/$b/fws" "$T/$b/rt"
  printf 'SPOOL_AGENT_USER=fleetusr\nSPOOL_FLEET_TENANT=opws\n' >"$T/$b/box.env"
  if [[ "$c" != - ]]; then echo "$c" >"$T/$b/ws/claim"; mkdir -p "$T/$b/ws/$c"; fi
  for w in "$@"; do mkdir -p "$T/$b/fws/$w/$w"; echo "$w" >"$T/$b/fws/$w/claim"; : >"$T/$b/fws/$w/fleet-hosted"; done
  printf '%s\n' "SPOOL_ROOT=$T/$b" "LOGIN_WS_BASE=$T/$b/ws" "LOGIN_FLEET_WS_BASE=$T/$b/fws" \
    "LOGIN_WS_RUNTIME=$T/$b/rt" "LOGIN_PROBE_CMD=cat $T/$b/probe" >"$T/$b/env"
  echo "ok fake" >"$T/$b/probe"
}
claude_login() { # <dir> <uuid>
  mkdir -p "$1"
  printf '{"claudeAiOauth":{"refreshToken":"%s","expiresAt":%s}}\n' "$TOKEN-$2" "$(( ($(date +%s) + 3600) * 1000 ))" >"$1/.credentials.json"
  printf '{"oauthAccount":{"accountUuid":"%s"},"hasCompletedOnboarding":true,"keep":1}\n' "$2" >"$1/.claude.json"
}
sha() { if [[ -e "$1" ]]; then sha256sum "$1" | cut -c1-12; else echo none; fi; }

# the peer stub: <dest> env K=V... <op> <args>; the box's own settings win
cat >"$T/bin/peer" <<EOF
#!/bin/bash
d="\$1"; shift; [ "\$1" = env ] && shift
kv=(); while [[ "\${1:-}" == *=* ]]; do kv+=("\$1"); shift; done
echo "peer \$d \$*" >>"$T/calls.log"
[ -f "$T/\$d/env" ] || { echo "ssh: unreachable" >&2; exit 255; }
mapfile -t ov <"$T/\$d/env"
exec env "\${kv[@]}" "\${ov[@]}" bash "$CRED" "\$@"
EOF
chmod +x "$T/bin/peer"

fresh() {
  rm -rf "$T/a" "$T/b" "$T/c" "$T/x" "$T/s" "$T/v"
  mkbox a w1; mkbox b w1; mkbox c w1; mkbox x w1; mkbox s - w1 w2; mkbox v w2
  claude_login "$T/a/rt/spool-claude" uuid-1
  claude_login "$T/b/rt/spool-claude" uuid-old
}
# wlc <VAR=value>...: the action on box a as W's user; output in $T/o
wlc() {
  : >"$T/calls.log"
  SNIPPET="${SNIP:-do_spl_ws_login_copy}" IN_ORC_RUN="spl-ws-claude-signin spl-ws-signin-relay spl-ws-login-copy spl-agent-login-check" \
    in_orc SPL_WS_BASE="$T/a/ws" SPL_WS_USER="$ME" SPL_WS_USER_PREFIX="" SPL_FLEET_WS_BASE="$T/a/fws" \
    SPOOL_ROOT="$T/a" SPOOL_AGENT_USER=fleetusr LOGIN_WS_USER="$ME" LOGIN_WS_RUNTIME="$T/a/rt" \
    LOGIN_PROBE_CMD="cat $T/a/probe" WS_LOGIN_PEER_CMD="$T/bin/peer" TENANT_ID=w1 \
    SIGNIN_RELAY_PEERS=b,c,d WS_LOGIN_PEERS="b=b,c=c,x=x" "$@" >"$T/o" 2>&1 </dev/null
  local rc=$?
  cat "$T/o" "$T/calls.log" >>"$T/all"
  return "$rc"
}
report() { grep '^SIGNIN_RELAY ' "$T/o" | tail -n 1; }
A1="acct-$(printf '%s' uuid-1 | sha256sum | cut -c1-8)"
BC="$T/b/rt/spool-claude/.credentials.json" CC="$T/c/rt/spool-claude/.credentials.json" XC="$T/x/rt/spool-claude/.credentials.json"

# ---- 1. dry run ----------------------------------------------------------------
fresh; b0="$(sha "$BC")"
wlc; rc=$?
if (( rc == 0 )) && [[ "$(sha "$BC")" == "$b0" && "$(sha "$CC")" == none ]] && ! grep -qE ' put$' "$T/calls.log"; then pass "1 dry run: nothing written on any peer"
else fail "1 dry run wrote: rc=$rc $(cat "$T/o")"; fi
if [[ "$(report)" == "SIGNIN_RELAY state=failed reason=dry_run peers= account=$A1 skipped=x unreached=d" ]]; then pass "1 dry run: report plans it"
else fail "1 dry report: $(report)"; fi

# ---- 2. claude copy, R5 pins --------------------------------------------------------
fresh; a0="$(sha "$T/a/rt/spool-claude/.credentials.json")"
wlc DRY_RUN=0; rc=$?
if (( rc == 0 )) && [[ "$(sha "$BC")" == "$a0" && "$(sha "$CC")" == "$a0" ]] && [[ "$(stat -c %a "$BC")" == 600 && "$(stat -c %a "$CC")" == 600 ]]; then
  pass "2 b and c hold the login of W's runtime dir, mode 600"
else fail "2 copy: rc=$rc a=$a0 b=$(sha "$BC") c=$(sha "$CC") $(cat "$T/o")"; fi
if compgen -G "$BC.bak-login-*" >/dev/null && [[ "$(jq -r '.oauthAccount.accountUuid, .keep' "$T/b/rt/spool-claude/.claude.json" | tr '\n' ' ')" == "uuid-1 1 " ]]; then
  pass "2 b keeps its old login as .bak-login-<UTC>; its account is merged, the rest of .claude.json kept"
else fail "2 bak/acct: $(ls -a "$T/b/rt/spool-claude") $(cat "$T/b/rt/spool-claude/.claude.json")"; fi
if [[ "$(sha "$XC")" == none ]] && ! grep -q '^peer x ' "$T/calls.log"; then pass "2 R5: x is no pin: never called, nothing written"
else fail "2 R5 x touched: $(grep '^peer x' "$T/calls.log")"; fi
if [[ "$(report)" == "SIGNIN_RELAY state=copied peers=b,c account=$A1 skipped=x unreached=d" ]]; then pass "2 report: copied b,c, skipped x, unreached d"
else fail "2 report: $(report)"; fi

# ---- 3. red control: the pin check removed ------------------------------------
fresh
mkdir -p "$T/planted/src/bash/run"
# shellcheck disable=SC2016  # the pattern is literal code
sed 's/if \[\[ " ${ids\[\*\]} " != \*" $id "\* \]\]; then skip+=/if false; then skip+=/' \
  "$PROJ_ROOT/src/bash/run/spl-ws-login-copy.func.sh" >"$T/planted.func.sh"
if ! cmp -s "$T/planted.func.sh" "$PROJ_ROOT/src/bash/run/spl-ws-login-copy.func.sh"; then
  SNIP="source $T/planted.func.sh; do_spl_ws_login_copy" wlc DRY_RUN=0
  if [[ "$(sha "$XC")" != none ]]; then pass "3 red control: the pin check removed -> x is written (case 2's check fails on it)"
  else fail "3 red control: x not written with the pin check removed: $(cat "$T/o")"; fi
else fail "3 red control: the plant did not apply"; fi

# ---- 4. no pins ---------------------------------------------------------------
fresh
wlc DRY_RUN=0 SIGNIN_RELAY_PEERS=; rc=$?
if (( rc == 1 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=no_peers" && "$(sha "$CC")" == none ]] && ! grep -q '^peer ' "$T/calls.log"; then
  pass "4 SIGNIN_RELAY_PEERS empty: no_peers, no peer called"
else fail "4 empty pins: rc=$rc $(report)"; fi
SNIP="unset SIGNIN_RELAY_PEERS; do_spl_ws_login_copy" wlc DRY_RUN=0; rc=$?
if (( rc == 1 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=no_peers" ]]; then pass "4 SIGNIN_RELAY_PEERS unset: no_peers"
else fail "4 unset pins: rc=$rc $(report)"; fi

# ---- 5. R10, grok, two workspaces on a shared peer ----------------------------
fresh
G1="$T/s/fws/w1/w1/.grok/auth.json" G2="$T/s/fws/w2/w2/.grok/auth.json" GV="$T/v/ws/w2/.grok/auth.json"
mkdir -p "$T/a/ws/w1/.grok" "${G2%/*}" "${GV%/*}"
printf '{"key":"%s-w1"}\n' "$TOKEN" >"$T/a/ws/w1/.grok/auth.json"
printf '{"key":"%s-w2"}\n' "$TOKEN" >"$G2"; cp "$G2" "$GV"
g2="$(sha "$G2")" gv="$(sha "$GV")"
wlc DRY_RUN=0 VENDOR_KIND=grok SIGNIN_RELAY_PEERS=s,v WS_LOGIN_PEERS="s=s,v=v"; rc=$?
if (( rc == 0 )) && [[ "$(sha "$G1")" == "$(sha "$T/a/ws/w1/.grok/auth.json")" && "$(sha "$G2")" == "$g2" ]]; then
  pass "5 R10 shared peer s: w1's grok login lands in w1's home, w2's sha unchanged"
else fail "5 R10 shared: rc=$rc g1=$(sha "$G1") g2=$(sha "$G2") $(cat "$T/o")"; fi
if [[ "$(sha "$GV")" == "$gv" && "$(report)" == "SIGNIN_RELAY state=copied peers=s account=unknown failed=v" ]]; then
  pass "5 R10 peer v claimed by w2 refuses the w1 copy: failed=v, w2's file unchanged"
else fail "5 R10 v: $(report) gv=$(sha "$GV")"; fi
out="$(printf '{"key":"planted"}' | "$T/bin/peer" s env LOGIN_TENANT=w1 LOGIN_KIND=grok LOGIN_WS_USER="$ME" LOGIN_AGENT_USER=spl-w2 put 2>&1)"; rc=$?
if (( rc == 1 )) && [[ "$out" == *"refused (other_user)"* && "$(sha "$G2")" == "$g2" ]]; then
  pass "5 R10 red control: a w1 write as w2's user is refused, w2 unchanged"
else fail "5 R10 planted: rc=$rc $out"; fi
out="$(printf '{"key":"planted"}' | "$T/bin/peer" v env LOGIN_TENANT=w1 LOGIN_KIND=grok LOGIN_WS_USER="$ME" put 2>&1)"; rc=$?
if (( rc == 1 )) && [[ "$out" == *"refused (other_workspace)"* && "$(sha "$GV")" == "$gv" ]]; then
  pass "5 R10: the helper on a box claimed by w2 refuses w1"
else fail "5 R10 helper v: rc=$rc $out"; fi

# ---- 6. the login here --------------------------------------------------------
fresh; rm -f "$T/a/rt/spool-claude/.credentials.json"
wlc DRY_RUN=0; rc=$?
if (( rc == 1 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=not_signed_in" && "$(sha "$CC")" == none ]]; then pass "6 no login here: not_signed_in, 0 copies"
else fail "6 none here: rc=$rc $(report)"; fi
fresh; echo "expired Please run /login" >"$T/a/probe"
wlc DRY_RUN=0; rc=$?
if (( rc == 1 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=source_not_ok" && "$(sha "$CC")" == none ]]; then pass "6 the login here probes expired: source_not_ok, 0 copies"
else fail "6 expired here: rc=$rc $(report)"; fi
fresh
wlc DRY_RUN=0 WS_LOGIN_USER=spl-other; rc=$?
if (( rc == 1 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=wrong_user" && "$(sha "$CC")" == none ]]; then pass "6 the relay bound another user: wrong_user"
else fail "6 wrong user: rc=$rc $(report)"; fi

# ---- 7. the peer's probe fails --------------------------------------------------
fresh; echo "unknown rc=1" >"$T/b/probe"
wlc DRY_RUN=0 SIGNIN_RELAY_PEERS=b WS_LOGIN_PEERS="b=b"; rc=$?
if (( rc == 1 )) && [[ "$(report)" == "SIGNIN_RELAY state=failed reason=copy_failed peers= account=$A1 failed=b" ]]; then pass "7 the copy does not work on b: failed=b, copy_failed"
else fail "7 peer probe: rc=$rc $(report)"; fi

# ---- 8. agy: both files ---------------------------------------------------------
fresh
mapfile -t AF < <(yq -r '.env.box.agent_cred_sync.agy.main.files[]' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")
for f in "${AF[@]}"; do mkdir -p "$T/a/ws/w1/${f%/*}"; printf '{"token":{"v":"%s"}}\n' "$TOKEN-agy" >"$T/a/ws/w1/$f"; done
wlc DRY_RUN=0 VENDOR_KIND=agy SIGNIN_RELAY_PEERS=b WS_LOGIN_PEERS="b=b"; rc=$?
ok=1; for f in "${AF[@]}"; do [[ "$(sha "$T/b/ws/w1/$f")" == "$(sha "$T/a/ws/w1/$f")" ]] || ok=0; done
if (( rc == 0 && ok && ${#AF[@]} >= 2 )) && [[ "$(report)" == "SIGNIN_RELAY state=copied peers=b account=unknown" ]]; then
  pass "8 agy: its ${#AF[@]} login files reach b"
else fail "8 agy: rc=$rc ok=$ok n=${#AF[@]} $(report)"; fi

# ---- 9. through the relay (seam 3) ----------------------------------------------
fresh; claude_login "$RT/spool-claude" uuid-1
SNIP=do_spl_ws_signin_relay wlc DRY_RUN=0 SIGNIN_RELAY_OP=copy SPL_CLAUDE_SIGNIN_RUNTIME="$RT" LOGIN_WS_RUNTIME="$RT" \
  SIGNIN_RELAY_PEERS=b WS_LOGIN_PEERS="b=b"; rc=$?
if (( rc == 0 )) && [[ "$(report)" == "SIGNIN_RELAY state=copied peers=b account=$A1" && "$(sha "$BC")" == "$(sha "$RT/spool-claude/.credentials.json")" ]]; then
  pass "9 SIGNIN_RELAY_OP=copy runs the copy as the relay's bound user"
else fail "9 relay copy: rc=$rc $(cat "$T/o")"; fi

# ---- 10. the helper on an operator box -------------------------------------------
mkdir -p "$T/op/home/.claude"; printf 'SPOOL_AGENT_USER=%s\nSPOOL_FLEET_TENANT=opws\n' "$ME" >"$T/op/box.env"
claude_login "$T/op/home/.claude" uuid-op; mv "$T/op/home/.claude/.claude.json" "$T/op/home/.claude.json"
out="$(SPOOL_ROOT="$T/op" LOGIN_TENANT=opws LOGIN_AGENT_HOME="$T/op/home" LOGIN_WS_BASE="$T/op/ws" bash "$CRED" stat 2>&1)"
if [[ "$out" == "$(sha "$T/op/home/.claude/.credentials.json") "* ]]; then pass "10 operator box: the fleet workspace is its agent user's slot 1"
else fail "10 operator stat: $out"; fi
out="$(SPOOL_ROOT="$T/op" LOGIN_TENANT=w1 LOGIN_AGENT_HOME="$T/op/home" bash "$CRED" stat 2>&1)"; rc=$?
if (( rc == 1 )) && [[ "$out" == *"refused (other_workspace)"* ]]; then pass "10 operator box refuses another workspace"
else fail "10 operator other: rc=$rc $out"; fi
out="$(SPOOL_ROOT="$T/op" LOGIN_TENANT=opws LOGIN_AGENT_HOME="$T/op/home" bash "$CRED" stat 2 2>&1)"; rc=$?
if (( rc == 2 )); then pass "10 slot 2 with LOGIN_TENANT: usage, exit 2"
else fail "10 slot 2: rc=$rc $out"; fi

# ---- 11. nothing secret in any output ---------------------------------------------
full="$(sha256sum "$BC" | cut -d' ' -f1)"
if ! grep -qF -- "$TOKEN" "$T/all" && ! grep -qF -- "$full" "$T/all" && ! grep -qE '[0-9a-f]{13,}' "$T/all"; then
  pass "11 R5: no token and no sha beyond 12 hex in any output or call"
else fail "11 leak: $(grep -nE -- "$TOKEN|[0-9a-f]{13,}" "$T/all" | sed -n 1,3p)"; fi

echo "ws-login-copy: $fails failed"
exit $(( fails > 0 ))
