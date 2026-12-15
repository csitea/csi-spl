#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7886, "is agy signed in here" reads both forms of its login.
#          agy 1.5.30's unified sign-in removes the legacy token file; the
#          four readers tested only that file, so a signed-in box read as
#          signed out: no agy spawn (rc 13), no box pick, no handover. Stub
#          homes under $T with fake files; no real login is read.
#   Six homes, through each of the four readers:
#     unified  the unified token and its session marker   signed in
#     legacy   the legacy token and its user scope        signed in
#     both     a legacy pair beside the unified one       signed in (unified)
#     none     no login file                              signed out
#     nomark   the unified token without its marker       signed out
#     noscope  the legacy token without its user scope    signed out
#   1. (n=6) spool_vendor_clis (spool-env.inc.sh): agy counts or not
#   2. (n=6) the relay's op status (spl-ws-signin-kinds.func.sh)
#   3. (n=6) the handover's agy-ready on the target (its remote script)
#   4. (n=6) agent-login-cred.sh stat, LOGIN_KIND=agy; unified = its sha
#   5. (n=2) agent-login-cred.sh is shipped over ssh alone: its inline copy of
#      the test is the helper's, byte for byte, both as read from the cnf and
#      from the helper's fallback (SPL-8035: the cnf and the fallback agree)
#   6. (n=2) the relay: a sign-in that writes the unified form is seen as
#      signed_in; a sign-out removes every file of both forms
#   7. (n=6) agent-login-cred.sh get/put (SPL-8035): get serves the token
#      of the form in use (unified beside a stale legacy pair: the unified
#      one), a legacy one too; get naming the other form's token is refused,
#      nothing printed; agyform names the form in use; put TOKEN writes under
#      that name only, and put with no or an unknown name writes nothing
#   8. (n=2) SPOOL_AGY_AUTH_MARKER still replaces both forms in the probe, and
#      the handover does not carry it to the other box
#   9. (n=1) the file names live in the helper only (and the pinned copy)
#  10. (n=4) SPL-8035: the helper reads the names from cnf
#      env.box.agent_cred_sync.agy.main (a stub cnf with other names is
#      used); no cnf, a missing name or a ".." path -> the fallback list
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset SPOOL_AGY_AUTH_MARKER SPOOL_VENDOR_CLIS_CMD

ENV_LIB="$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
LOGIN_LIB="$PROJ_ROOT/src/bash/features/spawn-agents/lib/agy-login.inc.sh"
CRED="$PROJ_ROOT/src/bash/scripts/agent-login-cred.sh"
UT=.gemini/antigravity-cli/antigravity-oauth-token-unified UM=.gemini/antigravity-unified-session
LT=.gemini/antigravity-cli/antigravity-oauth-token LS=.config/antigravity/credential-user-scope
SECRET="tok-$RANDOM$RANDOM-fake"

home() { # <name> <file>...: a stub home with those files; the marker is empty
  local h="$T/h/$1" f; shift
  mkdir -p "$h/.local/bin"; printf '#!/bin/sh\n' >"$h/.local/bin/agy"; chmod +x "$h/.local/bin/agy"
  for f in "$@"; do
    mkdir -p "$(dirname "$h/$f")"
    if [[ "$f" == "$UM" ]]; then : >"$h/$f"; else printf '{"token":"%s","f":"%s"}\n' "$SECRET" "${f##*/}" >"$h/$f"; fi
  done
}
home unified "$UT" "$UM"
home legacy "$LT" "$LS"
home both "$UT" "$UM" "$LT" "$LS"
home none
home nomark "$UT"
home noscope "$LT"
CASES="unified=in legacy=in both=in none=out nomark=out noscope=out"

# each: <label> <reader function>: the reader prints in or out for a home
each() {
  local label="$1" fn="$2" c got
  for c in $CASES; do
    got="$("$fn" "$T/h/${c%%=*}")"
    if [[ "$got" == "${c#*=}" ]]; then pass "$label: ${c%%=*} reads signed-${c#*=}"
    else fail "$label: ${c%%=*} reads '$got', want '${c#*=}'"; fi
  done
}

# --- 1. the vendor CLIs of this box ------------------------------------------
clis() { # <home>: the real spool_vendor_clis, the hop stubbed
  HOME="$1" SPOOL_AGENT_USER=x bash -c '
    source "$1"; spool_resolve_bins() { :; }; spool_agent_exec() { bash -c "$1"; }
    CLAUDE_BIN=true GROK_BIN=no-x AGY_BIN=true QWEN_BIN=no-x MISTRAL_BIN=no-x CODEX_BIN=no-x
    spool_vendor_clis' _ "$ENV_LIB" 2>&1
}
r_clis() { case "$(clis "$1")" in claude,agy) echo in ;; claude) echo out ;; *) echo "broken: $(clis "$1")" ;; esac; }
each "1 spool_vendor_clis" r_clis

# --- 2. the relay ------------------------------------------------------------
relay() { # <home> <snippet>
  HOME="$1" PROJ_PATH="$PROJ_ROOT" bash -c '
    do_log() { echo "$*" >&2; }; spl_wsr_report() { echo "REPORT $*"; }; spl_wsr_after_switch() { :; }
    tmux() { case " $* " in *" show-options "*|*" has-session "*) : ;; esac; }
    spl_wsr_opt() { echo none; }; spl_wsr_wait() { shift; "$@"; }
    SPL_WCS_SOCKET=x SPOOL_TEST=1 SPL_WSK_HOME="$HOME"
    source "$PROJ_PATH/lib/bash/funcs/spl-ws-signin-kinds.func.sh"; eval "$1"' _ "$2" 2>&1
}
r_relay() { relay "$1" 'spl_wsk_agy status w u 0' | sed -n 's/.*signed_in=yes .*/in/p; s/.*signed_in=no .*/out/p'; }
each "2 relay status" r_relay

# --- 3. the handover's remote check ------------------------------------------
ready() { # <home> [VAR=value]: agy-ready as the target box runs it
  local s; s="$(env "${2:-X=}" bash -c 'source "$1"; spl_handover_agy_remote_script' _ "$PROJ_ROOT/src/bash/run/spl-lane-handover-agy.func.sh")"
  env -i HOME="$1" PATH=/usr/bin:/bin bash -c "$s" lane-handover-agy agy-ready 2>&1
}
r_ready() { local o; if o="$(ready "$1")" && [[ "$o" == *"signed in as"* ]]; then echo in; elif [[ "$o" == "agy is not signed in"* ]]; then echo out; else echo "broken: $o"; fi; }
each "3 handover agy-ready" r_ready

# --- 4. the credential helper ------------------------------------------------
cred() { local h="$1"; shift; LOGIN_SUDO="" LOGIN_AGENT_USER="$(id -un)" LOGIN_AGENT_HOME="$h" LOGIN_KIND=agy bash "$CRED" "$@" 2>"$T/cred.err"; }
r_cred() {
  local o f; o="$(cred "$1" stat)"; [[ "$o" == none ]] && { echo out; return; }
  f="$1/$LT"; [[ -e "$1/$UM" ]] && f="$1/$UT"
  if [[ "${o%% *}" == "$(sha256sum "$f" | cut -c1-12)" ]]; then echo in; else echo "another file: $o"; fi
}
each "4 agent-login-cred stat" r_cred

# --- 5. the pinned copy ------------------------------------------------------
want="$(bash -c 'source "$1" && spool_agy_login_sh' _ "$LOGIN_LIB" 2>/dev/null)"
have="$(sed -n "s/^LC_AGY_LOGIN_SH='\(.*\)'\$/\1/p" "$CRED")"
if [[ -n "$want" && "$have" == "$want" ]]; then pass "5 agent-login-cred.sh's copy of the test is the helper's (cnf)"
else fail "5 copy differs: helper '$want' | agent-login-cred.sh '$have'"; fi
want="$(SPOOL_AGY_LOGIN_CNF="$T/no-cnf.yaml" bash -c 'source "$1" && spool_agy_login_sh' _ "$LOGIN_LIB" 2>/dev/null)"
if [[ -n "$want" && "$have" == "$want" ]]; then pass "5 agent-login-cred.sh's copy of the test is the helper's (fallback)"
else fail "5 copy differs from the fallback: helper '$want' | agent-login-cred.sh '$have'"; fi

# --- 6. the relay signs in and out -------------------------------------------
home signin
sed "s|@|$T/h/signin|g" >"$T/write" <<EOF
mkdir -p @/.gemini/antigravity-cli; echo '{"t":"$SECRET"}' >@/$UT; : >@/$UM
EOF
out="$(relay "$T/h/signin" "spl_wsr_wait() { shift; \"\$@\" && echo EARLY; source $T/write; \"\$@\"; }; echo code | spl_wsk_agy input w u 0")"
if [[ "$out" == *"REPORT signed_in"* && "$out" != *EARLY* ]]; then pass "6 relay input: the unified form appears -> signed_in"
else fail "6 relay input: $out"; fi
cp -a "$T/h/both" "$T/h/out"
out="$(relay "$T/h/out" 'spl_wsk_agy out w u 0')"
left="$(cd "$T/h/out" && ls -d "$UT" "$UM" "$LT" "$LS" 2>/dev/null)"
if [[ "$out" == *"REPORT signed_out"* && -z "$left" ]]; then pass "6 relay out: every file of both forms is gone"
else fail "6 relay out: $out left: $left"; fi

# --- 7. get and put ---------------------------------------------------------
got="$(cred "$T/h/both" get)"; rc=$?
if (( rc == 0 )) && cmp -s <(printf '%s\n' "$got") "$T/h/both/$UT"; then pass "7 get: unified beside a stale legacy pair serves the unified token"
else fail "7 get both: rc=$rc err=$(cat "$T/cred.err")"; fi
if cred "$T/h/legacy" get | cmp -s - "$T/h/legacy/$LT"; then pass "7 get serves a legacy login"; else fail "7 get legacy: $(cat "$T/cred.err")"; fi
got="$(cred "$T/h/unified" get "$LT")"; rc=$?
if (( rc != 0 )) && [[ -z "$got" ]] && grep -q 'not ' "$T/cred.err" && ! grep -q "$SECRET" "$T/cred.err"; then
  pass "7 get naming the legacy token of a unified login: refused, nothing printed"
else fail "7 get named: rc=$rc bytes=${#got} err=$(cat "$T/cred.err")"; fi
if [[ "$(cred "$T/h/unified" agyform)" == "$UT $UM" && "$(cred "$T/h/legacy" agyform)" == "$LT $LS" && "$(cred "$T/h/nomark" agyform)" == none ]]; then
  pass "7 agyform names the form in use (unified, legacy, none)"
else fail "7 agyform: $(cred "$T/h/unified" agyform) | $(cred "$T/h/legacy" agyform) | $(cred "$T/h/nomark" agyform)"; fi
home put
cred "$T/h/unified" get | cred "$T/h/put" put "$UT" >/dev/null; rc=$?
if (( rc == 0 )) && cmp -s "$T/h/unified/$UT" "$T/h/put/$UT" && [[ ! -e "$T/h/put/$LT" ]]; then pass "7 put TOKEN writes the unified token under its own name, never the legacy one"
else fail "7 put unified: rc=$rc $(cd "$T/h/put" && find . -type f) err=$(cat "$T/cred.err")"; fi
home put0
cred "$T/h/unified" get | cred "$T/h/put0" put >/dev/null; rc1=$?
cred "$T/h/unified" get | cred "$T/h/put0" put .agy-x >/dev/null; rc2=$?
if (( rc1 == 2 && rc2 == 2 )) && [[ -z "$(cd "$T/h/put0" && find . -type f ! -path ./.local/bin/agy)" ]]; then pass "7 put with no or an unknown token name: usage, nothing written"
else fail "7 put no name: rc=$rc1/$rc2 $(cd "$T/h/put0" && find . -type f)"; fi

# --- 8. the override ---------------------------------------------------------
home own .agy-login
if [[ "$(SPOOL_AGY_AUTH_MARKER=.agy-login clis "$T/h/own")" == claude,agy && "$(SPOOL_AGY_AUTH_MARKER=.agy-login clis "$T/h/unified")" == claude ]]; then
  pass "8 SPOOL_AGY_AUTH_MARKER replaces both forms in the probe"
else fail "8 override: own=$(SPOOL_AGY_AUTH_MARKER=.agy-login clis "$T/h/own")"; fi
if ready "$T/h/unified" SPOOL_AGY_AUTH_MARKER=.agy-login >/dev/null; then pass "8 the handover does not carry this box's override to the target"
else fail "8 handover override: $(ready "$T/h/unified" SPOOL_AGY_AUTH_MARKER=.agy-login)"; fi

# --- 9. one home for the names -----------------------------------------------
hits="$(cd "$PROJ_ROOT" && grep -rlE 'antigravity-(oauth-token|unified-session)' lib src --include='*.sh' --include='*.py' | grep -v '/tests/' | sort | paste -sd' ')"
if [[ "$hits" == "src/bash/features/spawn-agents/lib/agy-login.inc.sh src/bash/scripts/agent-login-cred.sh" ]]; then pass "9 only the helper and its pinned copy name the login files"
else fail "9 other files name them: $hits"; fi

# --- 10. the names come from the cnf ----------------------------------------
forms() { SPOOL_AGY_LOGIN_CNF="$1" bash -c 'source "$1" && printf "%s" "$SPOOL_AGY_LOGIN_FORMS"' _ "$LOGIN_LIB" 2>/dev/null; }
fb="$(forms "$T/no-cnf.yaml")"
cnf() { # <file> <files0> <markers0> <legacy0> <legacy1>
  printf 'env:\n  box:\n    agent_cred_sync:\n      agy:\n        main:\n          files: [%s]\n          markers: [%s]\n          legacy: [%s, %s]\n' "${@:2}" >"$1"
}
cnf "$T/c1.yaml" .agy/tok-u .agy/sess .agy/tok-l .agy/scope
if [[ "$(forms "$T/c1.yaml")" == $'.agy/tok-u .agy/sess\n.agy/tok-l .agy/scope' ]]; then pass "10 the forms are read from the cnf"
else fail "10 cnf read: '$(forms "$T/c1.yaml")'"; fi
if [[ "$fb" == "$(sed -n "/^SPOOL_AGY_LOGIN_FALLBACK='/,/'\$/p" "$LOGIN_LIB" | sed "s/^SPOOL_AGY_LOGIN_FALLBACK='//; s/'\$//")" && "$fb" == *"$UT $UM"* ]]; then
  pass "10 no cnf: the fallback list"
else fail "10 no cnf: '$fb'"; fi
printf 'env:\n  box:\n    agent_cred_sync:\n      agy:\n        main:\n          files: [.agy/tok-u]\n          legacy: [.agy/tok-l, .agy/scope]\n' >"$T/c2.yaml"
if [[ "$(forms "$T/c2.yaml")" == "$fb" ]]; then pass "10 a missing name (no markers): the fallback list"
else fail "10 missing name: '$(forms "$T/c2.yaml")'"; fi
cnf "$T/c3.yaml" ../x/tok-u .agy/sess .agy/tok-l .agy/scope
if [[ "$(forms "$T/c3.yaml")" == "$fb" ]]; then pass "10 a .. path: the fallback list"
else fail "10 dotdot: '$(forms "$T/c3.yaml")'"; fi

echo "-- agy-login-forms.tst.sh: $fails failed"
(( fails == 0 ))
