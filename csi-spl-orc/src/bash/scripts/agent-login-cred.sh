#!/usr/bin/env bash
# agent-login-cred.sh - the agent user's Claude login on THIS box, for
# do_spl_agent_login_check (the login self-heal). Run as the box user; every
# file read or write goes through `sudo -n -u <agent user>`. Self-contained:
# the check runs it on a peer box as `ssh <dest> bash -c "<this file>" _ <op>`,
# so it needs no checkout there.
#
#   agent-login-cred.sh stat    "<sha12> <expiresAt ms> <mtime epoch>", or "none"
#   agent-login-cred.sh ident   claude only: "<id12> <expiresAt ms>", "none" (no
#                               or an empty file); a file it cannot read as JSON
#                               (jq missing or failing) = a line on stderr, exit 1;
#                               id12 = sha256 of the login's sorted JSON without
#                               the renewal token (refreshToken and
#                               refreshTokenExpiresAt): the same login with or
#                               without it has one id (SPL-8374)
#   agent-login-cred.sh renewal claude only: does the login hold a renewal token
#                               (a non-empty refreshToken): "yes", "no" or "none" (no
#                               file); cannot be told (jq missing, no JSON) = exit 1
#   agent-login-cred.sh probe   "<ok|expired|limited|unknown> <one short line>"
#   agent-login-cred.sh get     the credential on stdout (only ever into a pipe)
#   agent-login-cred.sh put     the credential from stdin: checked, the old one
#                               kept as <file>.bak-login-<UTC> (the newest
#                               LOGIN_BAK_KEEP, default 5), written to a temp
#                               file in the same dir, then mv; prints "<sha12>"
#                               of the file written. A claude login on a box
#                               whose box.env says SPOOL_LOGIN_RENEW=0 loses its
#                               renewal token before the mv (SPL-9559, below)
#   agent-login-cred.sh renew   slot 1 claude only: renewed now in a throwaway
#                               copy (expiresAt set to now, the probe there)
#                               under the CLI's own refresh lock, written as put
#                               does; "<sha12> <expiresAt ms>" (SPL-7898: the
#                               refresher renews ahead of its peers). Exit 3 =
#                               not started, the renewal token was not used: it
#                               may be tried again; exit 1 = it may have been
#                               used: never again with this login (SPL-9237)
#   agent-login-cred.sh acct    the account label "acct-<8 hex>" (sha256 of
#                               oauthAccount.accountUuid), or "none"
#   agent-login-cred.sh acctget {oauthAccount, hasCompletedOnboarding} of the
#                               login's .claude.json (only ever into a pipe)
#   agent-login-cred.sh acctput those two fields from stdin, merged into the
#                               login's .claude.json (temp + mv, 600); nothing
#                               else of the file changes; prints the new label
#
#   agent-login-cred.sh usage   one GET of this slot's weekly usage with the
#                               slot's current access token: no refresh, no
#                               login, no write. On 200 prints "<status>
#                               <slot> <account prefix> <utilization>
#                               <resets_at>". The prefix is 12 hex of the
#                               sha256 of oauthAccount.accountUuid, or "-"
#                               when that id is missing; never the token.
#                               A 401 or a 403 also prints one stderr line,
#                               "slot <n> needs the owner to sign in again",
#                               and makes no second request. Any other
#                               status prints "<status> - -" and exits 1.
#                               A missing login file or access token is
#                               FATAL on stderr, exit 1. LOGIN_SLOT is 1
#                               or 2 when set, else the second argument,
#                               else 1.
#
# Every op takes an optional SLOT, the second argument (SPL-5695, spec 060
# add-on claude-account-failover.md): 1 (default) is the agent user's main
# login (~/.claude/.credentials.json, ~/.claude.json), 2 its second folder
# (LOGIN_CRED_DIR2, default ~/.claude-2: .credentials.json and .claude.json
# inside it, the probe under CLAUDE_CONFIG_DIR=<that folder>). A slot 2 put
# keeps the old one as .bak-login2-<UTC>.
#
# The f-ops (SPL-6487, do_spl_agent_cred_sync) take a FILE under the agent
# user's home, from the cnf file list of a vendor (agy, claude), in place of
# a slot; each reuses the guard of its slot op above:
#   agent-login-cred.sh fstat    FILE [JQ]  "<sha12> <expiry epoch s>" (JQ reads
#                                the expiry: ms, s or an ISO time; 0 = none), or "none"
#   agent-login-cred.sh fget     FILE       the file on stdout (only into a pipe)
#   agent-login-cred.sh fput     FILE TS    stdin -> FILE as put does (temp + mv,
#                                600, the old one kept as FILE.bak-cred-TS); "<sha12>"
#                                (a claude login is stripped as put does; on a box that
#                                renews, one without a renewal token never replaces the
#                                same login with one: "kept", then the sha12 of FILE,
#                                nothing written, exit 0, SPL-10460)
#   fput and facctput take five more args, LABEL JSON CRED SHA IN (SPL-9889): written
#                                only while JSON's account label is LABEL and CRED's
#                                sha12 is SHA ("none" = no file), read directly before
#                                the mv; else "refused", exit 1, nothing written. IN is
#                                the input's sha12 (fput) or label (facctput): a source
#                                that answered nothing, half or another login writes
#                                nothing, exit 1 (fput: "unread")
#   agent-login-cred.sh facct    FILE       the account label of a .claude.json FILE
#   agent-login-cred.sh facctget FILE       its {oauthAccount, hasCompletedOnboarding}
#   agent-login-cred.sh facctmail FILE      the sha256 (64 hex) of the account's email,
#                                lowercased, or "none": never the address (SPL-8387)
#   agent-login-cred.sh facctput FILE TS    acctput into FILE, kept first as .bak-cred-TS
#   agent-login-cred.sh frestore FILE TS [new]  FILE.bak-cred-TS back to FILE; with
#                                no .bak and "new" (the copy made FILE) it is removed,
#                                else kept; prints "restored|removed|kept". With "-" or
#                                new, then SHA LABEL JSON ID (SPL-9889): only while FILE's
#                                sha12 is SHA, its ident ID or JSON's label LABEL ("-" =
#                                not asked), else "left"; not readable = exit 1
#   agent-login-cred.sh fhas     FILE       "yes" when FILE exists (an empty one too:
#                                a marker of the login, SPL-7877), else "no"
#   agent-login-cred.sh fprobe   BIN ENV ARG...  the probe with <home>/.local/bin/BIN
#                                (else BIN on PATH), ENV "NAME=<dir under home>" or "-";
#                                a BIN that starts with / is run as it is (SPL-9889)
#   agent-login-cred.sh fexec    BIN        "yes" when BIN is an absolute path of a file
#                                the agent user may execute, else "no"
# The renewal token (SPL-9559, spec 058 section 9.4): only one box renews the
# fleet's Claude login. THIS box decides from its own box.env, whoever writes:
# with SPOOL_LOGIN_RENEW=0, put and fput drop refreshToken and
# refreshTokenExpiresAt in the temp file, before the mv; no key or 1 = the
# input as it is; any other value, a box.env that cannot be read or a failed
# strip = nothing written, exit 1. The sha12 printed is then not the source's:
# a caller compares ident. Not stripped: renew (the refresher's own write) and
# a customer workspace's own login (LOGIN_TENANT on its claim), which no other
# box renews for it.
# Every probe runs without the caller's agent-session env (SPOOL_*, CLAUDE*,
# ANTHROPIC_*, TMUX*; SPL-8387): run from an agent's session, the spool hooks
# answered that agent's inbox in the probe, and an API key proves no login.
#
# Spec 192 row L8 (the web-UI login copy, do_spl_ws_login_copy): with
# LOGIN_TENANT=<W> the user is the one THIS box binds to workspace <W>, never
# one the caller names (spec 192 section 2, R7, R10):
#   a box claimed by <W> (LOGIN_WS_BASE/claim, or a fleet-hosted
#     LOGIN_FLEET_WS_BASE/<W>/claim): the owner of <base>/<W>, which must be
#     LOGIN_WS_USER (default LOGIN_WS_USER_PREFIX<W>), never root or the
#     fleet's agent user; its home is <base>/<W>; claude's login is the one
#     of its runtime dir (LOGIN_WS_RUNTIME, default /run/user/<uid>), in
#     spool-claude/ (do_spl_ws_claude_signin's)
#   a box with no claim: <W> must be the fleet's workspace (box.env
#     SPOOL_FLEET_TENANT) and no customer's (no OS user and no fleet-hosted
#     dir of that name): the fleet's agent user, slot 1
#   a box claimed by another workspace: refused, exit 1 (other_workspace);
#   a LOGIN_AGENT_USER other than the bound user: refused, exit 1.
# LOGIN_KIND (claude, the default; grok; agy) picks the login of stat, get,
# put and probe: grok's and agy's main login file under the user's home (the
# files row L4's sign-in writes; agy's other files go through the f-ops), its
# CLI for the probe. agy has two login forms (SPL-7886): stat reads the one in
# use (LC_AGY_LOGIN_SH); get and put carry the legacy form only, and get
# refuses a unified login (its copy is do_spl_agent_cred_sync's, SPL-7877).
# acct, acctget, acctput and usage are claude's only. Slot 2 is refused with
# LOGIN_TENANT or another kind.
# It never prints credential content: a sha256 prefix (12 chars) at most.
# usage's 200 line carries that 12-char prefix of the account id, never a
# token or a token prefix.
# Settings: SPOOL_ROOT or LOGIN_BOX_ENV (box.env: SPOOL_AGENT_USER,
# SPOOL_FLEET_TENANT, SPOOL_LOGIN_RENEW),
# LOGIN_AGENT_USER, LOGIN_CLAUDE_BIN, LOGIN_KIND, LOGIN_TENANT,
# LOGIN_WS_BASE, LOGIN_FLEET_WS_BASE, LOGIN_WS_USER_PREFIX, LOGIN_WS_USER,
# LOGIN_WS_RUNTIME. Test seams: LOGIN_CRED_FILE (the slot 1 file),
# LOGIN_JSON_FILE (the slot 1 .claude.json), LOGIN_AGENT_HOME (the agent
# user's home), LOGIN_SUDO (the prefix, "" = none), LOGIN_PROBE_CMD (the
# probe command line; it sees LOGIN_PROBE_SLOT). With LOGIN_TENANT these,
# LOGIN_WS_USER and LOGIN_WS_RUNTIME count only under SPOOL_TEST=1.
# usage also reads LOGIN_SLOT (1 or 2), LOGIN_USAGE_URL (a test stub),
# LOGIN_USAGE_HOST (a hostname; the wrapper sets it) and
# LOGIN_USAGE_TIMEOUT (seconds, default 15). renew: LOGIN_RENEW_LOCK_WAIT_S
# (seconds to wait for the CLI's refresh lock, default 10).
# Exit: 0 done, 1 failed, 2 usage, 3 renew not started (see renew).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"

LC_EXPIRED_RE='login expired|please run /login|oauth (session|token) (has )?expired|could not be refreshed|failed to authenticate|invalid api key|not logged in'
LC_LIMITED_RE='hit your ([a-z]+ )?limit|usage limit reached|limit reached'

# agy's login test: spool_agy_login_sh's output (spawn-agents/lib/agy-login.inc.sh),
# copied because this file is sent over ssh alone; agy-login-forms.tst.sh pins it.
# shellcheck disable=SC2016  # expanded by the inner shell
LC_AGY_LOGIN_SH='if test -s "$HOME"/.gemini/antigravity-cli/antigravity-oauth-token-unified && test -f "$HOME"/.gemini/antigravity-unified-session; then echo .gemini/antigravity-cli/antigravity-oauth-token-unified; elif test -s "$HOME"/.gemini/antigravity-cli/antigravity-oauth-token && test -f "$HOME"/.config/antigravity/credential-user-scope; then echo .gemini/antigravity-cli/antigravity-oauth-token; else false; fi'

# lc_boxenv KEY: KEY's value in box.env when it is a plain name, else nothing.
# A peer's ssh login user may not read box.env (the satellite's): sudo -n.
lc_boxenv() {
  local env="${LOGIN_BOX_ENV:-${SPOOL_ROOT:-/var/spool-hub}/box.env}" rd=cat
  [ -r "$env" ] || rd="sudo -n cat"
  $rd "$env" 2>/dev/null | sed -n "s/^$1=\([a-z_][a-z0-9_-]*\)\$/\1/p" | tail -1
}

lc_user() {
  local u="${LOGIN_AGENT_USER:-}"
  [ -n "$u" ] || u="$(lc_boxenv SPOOL_AGENT_USER)"
  [ -n "$u" ] || u="$(id -un)"
  printf '%s' "$u"
}

lc_refuse() { echo "refused ($1): $2" >&2; exit 1; }

# lc_ws_bind <W>: LC_USER, LC_HOME and LC_WSDIR (claude's login dir, "" =
# slot 1) of workspace <W> on THIS box, from the box's own binding.
lc_ws_bind() {
  local t="$1" b="${LOGIN_WS_BASE:-}" fb="${LOGIN_FLEET_WS_BASE:-}" claim="" own want agent uid
  [[ "$t" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] || { echo "usage: LOGIN_TENANT is a workspace slug, got: '$t'" >&2; exit 2; }
  agent="$(lc_boxenv SPOOL_AGENT_USER)"
  if [ -n "$b" ] && [ -s "$b/claim" ]; then claim="$(head -n 1 "$b/claim" | tr -d '[:space:]')"
  elif [ -n "$fb" ] && [ -s "$fb/$t/claim" ] && [ -e "$fb/$t/fleet-hosted" ]; then
    b="$fb/$t"; claim="$(head -n 1 "$b/claim" | tr -d '[:space:]')"
  fi
  if [ -z "$claim" ]; then
    [ "$t" = "$(lc_boxenv SPOOL_FLEET_TENANT)" ] || lc_refuse other_workspace "no binding of this workspace on this box"
    if getent passwd "${LOGIN_WS_USER_PREFIX:-}$t" >/dev/null 2>&1 || { [ -n "$fb" ] && [ -e "$fb/$t" ]; }; then
      lc_refuse customer_user "a customer workspace signs in as its own OS user, never the fleet's"
    fi
    if [ -z "$agent" ] || [ "$agent" = root ]; then lc_refuse bad_user "box.env names no fleet agent user"; fi
    LC_USER="$agent" LC_HOME="" LC_WSDIR=""; return 0
  fi
  [ "$claim" = "$t" ] || lc_refuse other_workspace "this box belongs to another workspace"
  own="$(stat -c %U "$b/$t" 2>/dev/null)" || lc_refuse no_binding "no binding of this workspace on this box"
  want="${LOGIN_WS_USER:-${LOGIN_WS_USER_PREFIX:-}$t}"
  if [ "$own" != "$want" ] || [ "$own" = root ] || [ "$own" = "$agent" ]; then
    lc_refuse bad_user "the binding is not owned by the workspace's own user"
  fi
  uid="$(id -u "$own" 2>/dev/null)" || lc_refuse bad_user "no uid for the workspace's user"
  LC_USER="$own" LC_HOME="$b/$t" LC_WSDIR="${LOGIN_WS_RUNTIME:-/run/user/$uid}/spool-claude"
}

LC_KIND="${LOGIN_KIND:-claude}" LC_WSDIR="" LC_HOME=""
case "$LC_KIND" in claude | grok | agy) ;; *) echo "usage: LOGIN_KIND is claude, grok or agy, got: '$LC_KIND'" >&2; exit 2 ;; esac
if [ -n "${LOGIN_TENANT:-}" ]; then
  # a workspace's login: the test seams count under SPOOL_TEST=1 only (R7 N4)
  [ "${SPOOL_TEST:-}" = 1 ] || unset LOGIN_SUDO LOGIN_CRED_FILE LOGIN_JSON_FILE LOGIN_AGENT_HOME LOGIN_PROBE_CMD LOGIN_WS_USER LOGIN_WS_RUNTIME
  lc_ws_bind "$LOGIN_TENANT"
  [ -z "${LOGIN_AGENT_USER:-}" ] || [ "$LOGIN_AGENT_USER" = "$LC_USER" ] ||
    lc_refuse other_user "LOGIN_AGENT_USER is not the user this box binds to the workspace"
else
  LC_USER="$(lc_user)"
fi
if [ -n "${LOGIN_SUDO+x}" ]; then LC_SU="$LOGIN_SUDO"
elif [ "$LC_USER" = "$(id -un)" ]; then LC_SU=""
else LC_SU="sudo -n -u $LC_USER"; fi
[ -n "$LC_HOME" ] || LC_HOME="${LOGIN_AGENT_HOME:-$(getent passwd "$LC_USER" | cut -d: -f6)}"
[ -n "$LC_HOME" ] || { echo "no home for the agent user $LC_USER" >&2; exit 1; }
# an f-op's second argument is a file, not a slot. usage reads LOGIN_SLOT
# when it is set, else the second argument, else 1.
if [[ "${1:-}" == f* ]]; then LC_SLOT=1
elif [[ "${1:-}" == usage && -n "${LOGIN_SLOT:-}" ]]; then LC_SLOT="$LOGIN_SLOT"
else LC_SLOT="${2:-1}"; fi
if [ "$LC_SLOT" != 1 ] && { [ -n "${LOGIN_TENANT:-}" ] || [ "$LC_KIND" != claude ]; }; then
  echo "usage: slot 2 is the fleet's claude only, got slot '$LC_SLOT' with LOGIN_TENANT or LOGIN_KIND=$LC_KIND" >&2; exit 2
fi
case "$LC_SLOT" in
  1) LC_DIR2=""; LC_FILE="${LOGIN_CRED_FILE:-$LC_HOME/.claude/.credentials.json}"
     LC_JSON="${LOGIN_JSON_FILE:-$LC_HOME/.claude.json}"; LC_BAK="bak-login"
     # W's runtime dir is claude's only: a grok or agy put never makes it (R7 W4)
     if [ -n "$LC_WSDIR" ] && [ "$LC_KIND" = claude ]; then
       LC_DIR2="$LC_WSDIR" LC_FILE="$LC_WSDIR/.credentials.json" LC_JSON="$LC_WSDIR/.claude.json"
     fi
     case "$LC_KIND" in
       grok) LC_FILE="$LC_HOME/.grok/auth.json" ;;
       agy) LC_FILE="$LC_HOME/.gemini/antigravity-cli/antigravity-oauth-token" ;;
     esac ;;
  2) LC_DIR2="${LOGIN_CRED_DIR2:-$LC_HOME/.claude-2}"; LC_FILE="$LC_DIR2/.credentials.json"
     LC_JSON="$LC_DIR2/.claude.json"; LC_BAK="bak-login2" ;;
  *) echo "usage: the slot is 1 or 2, got: '$LC_SLOT'" >&2; exit 2 ;;
esac

# shellcheck disable=SC2086  # LC_SU is a command prefix, split on purpose
lc_as() { $LC_SU "$@"; }

# lc_agy_login: the token file of agy's login in use, relative; 1 = signed out
lc_agy_login() { lc_as env HOME="$LC_HOME" sh -c "$LC_AGY_LOGIN_SH"; }

lc_stat() {
  local sha exp mt file="$LC_FILE" rel
  if [ "$LC_KIND" = agy ]; then
    rel="$(lc_agy_login)" || { echo none; return 0; }
    file="$LC_HOME/$rel"
  fi
  lc_as test -s "$file" || { echo none; return 0; }
  sha="$(lc_as sha256sum "$file" | cut -c1-12)"
  exp="$(lc_as jq -r '.claudeAiOauth.expiresAt // 0' "$file" 2>/dev/null)"
  [[ "$exp" =~ ^[0-9]+$ ]] || exp=0
  mt="$(lc_as stat -c %Y "$file")"
  printf '%s %s %s\n' "$sha" "$exp" "$mt"
}

# lc_ident: the renewal-blind id of the claude login (SPL-8374): a box that
# strips the renewal token (only one box renews) and the hub copy that
# carries it are the same login; any other field (access token, expiry,
# account) changes the id.
lc_ident() {
  local j id exp
  lc_as test -s "$LC_FILE" || { echo none; return 0; }
  j="$(lc_as jq -S -c 'del(.claudeAiOauth.refreshToken, .claudeAiOauth.refreshTokenExpiresAt)' "$LC_FILE" 2>/dev/null)" && [[ -n "$j" ]] ||
    { echo "ident: the login file cannot be read as JSON (jq missing or failing)" >&2; return 1; }
  id="$(printf '%s' "$j" | sha256sum | cut -c1-12)"
  exp="$(jq -r '.claudeAiOauth.expiresAt // 0' <<<"$j" 2>/dev/null)"
  [[ "$exp" =~ ^[0-9]+$ ]] || exp=0
  printf '%s %s\n' "$id" "$exp"
}

# A unified agy login is never served: put would write it under the legacy
# name, and a legacy file left beside it is not the login in use.
lc_get() {
  local rel
  if [ "$LC_KIND" = agy ] && rel="$(lc_agy_login)" && [ "$LC_HOME/$rel" != "$LC_FILE" ]; then
    echo "get: refused: agy's login here is the unified form, which get does not carry (SPL-7877)" >&2; return 1
  fi
  lc_as cat "$LC_FILE"
}

lc_put() {
  local check=lc_claude_in
  if [ "$LC_KIND" != claude ]; then check=lc_is_json_login; lc_mkparent "$LC_FILE" || return 1; fi
  lc_mkdir2 || { echo "put: cannot make ${LC_FILE%/*}" >&2; return 1; }
  lc_write "$LC_FILE" "$LC_BAK" "$(date -u +%Y%m%dT%H%M%SZ)" "$check"
}

# grok's and agy's login file (L8): a non-empty JSON object
lc_is_json_login() {
  lc_as jq -e 'type == "object" and length > 0' "$1" >/dev/null 2>&1 && return 0
  echo "put: refused: the input is no $LC_KIND login" >&2; return 1
}

lc_is_claude_login() {
  lc_as jq -e '.claudeAiOauth.refreshToken | strings | length > 0' "$1" >/dev/null 2>&1 && return 0
  echo "put: refused: the input is no Claude login" >&2; return 1
}

# lc_login_renew: 0 or 1, box.env's SPOOL_LOGIN_RENEW (the key and default of
# cnf env.box.auth_replicator.login_renew; the form spl_box_key reads: export,
# quotes and a comment allowed, the last line wins). This file runs on a peer
# as text over ssh, so it reads box.env itself. Exit 1 = it cannot be told.
lc_login_renew() {
  local env="${LOGIN_BOX_ENV:-${SPOOL_ROOT:-/var/spool-hub}/box.env}" txt="" v
  # a test never reads the live box.env by default
  if [ "${SPOOL_TEST:-}" = 1 ] && [ -z "${LOGIN_BOX_ENV:-}${SPOOL_ROOT:-}" ]; then echo 1; return 0; fi
  if [ -r "$env" ]; then txt="$(cat "$env")" || return 1
  elif ! txt="$(sudo -n cat "$env" 2>/dev/null)" && [ -e "$env" ]; then
    echo "put: refused: box.env cannot be read, so SPOOL_LOGIN_RENEW is unknown" >&2; return 1
  fi
  v="$(printf '%s\n' "$txt" | sed -nE 's/^[[:space:]]*(export[[:space:]]+)?SPOOL_LOGIN_RENEW[[:space:]]*=(.*)$/\2/p' | tail -n 1 |
    sed -E "s/\r\$//; s/[[:space:]]+#.*\$//; s/^[[:space:]]+//; s/[[:space:]]+\$//; s/^\"(.*)\"\$/\1/; s/^'(.*)'\$/\1/")"
  case "${v:-1}" in
    0 | 1) echo "${v:-1}" ;;
    *) echo "put: refused: box.env SPOOL_LOGIN_RENEW must be 0 or 1" >&2; return 1 ;;
  esac
}

# lc_strip_renewal TEMP: on a box that does not renew the login, TEMP loses the
# renewal token (the same jq as the Auth Replicator's _ar_strip_renewal, so one
# login has the same bytes from either).
lc_strip_renewal() {
  local renew
  [ -z "$LC_WSDIR" ] || return 0
  renew="$(lc_login_renew)" || return 1
  [ "$renew" = 0 ] || return 0
  # shellcheck disable=SC2016  # expanded by the inner shell
  lc_as bash -c 'umask 077; jq -c "del(.claudeAiOauth.refreshToken, .claudeAiOauth.refreshTokenExpiresAt)" "$1" >"$1.strip" 2>/dev/null &&
    test -s "$1.strip" && mv -f "$1.strip" "$1"' _ "$1" && return 0
  lc_as rm -f "$1.strip"
  echo "put: refused: SPOOL_LOGIN_RENEW=0 and the renewal token cannot be stripped (jq missing or failing): nothing written" >&2; return 1
}

# put's check of a claude login: the input as it came, then the strip
lc_claude_in() { lc_is_claude_login "$1" && lc_strip_renewal "$1"; }

# fput's check, for LC_FPUT: a claude login (by its file name, or by its
# content under another name) is stripped; any other file stays as it is
lc_fput_in() {
  case "$LC_FPUT" in
    */.credentials.json) ;;
    *) lc_as grep -q '"claudeAiOauth"' "$1" || return 0 ;;
  esac
  lc_strip_renewal "$1" && lc_keep_renewal "$1" "$LC_FPUT"
}

# lc_renewal FILE: "yes" when the claude login FILE holds a renewal token, "no"
# when it does not (an empty one is none); exit 1 = it cannot be told.
lc_renewal() {
  local r
  r="$(lc_as jq -r '(.claudeAiOauth?.refreshToken?) // "" | if type == "string" and length > 0 then "yes" else "no" end' "$1" 2>/dev/null)" || return 1
  case "$r" in yes | no) echo "$r" ;; *) return 1 ;; esac
}

# lc_keep_renewal TEMP FILE (SPL-10460): 3 = this box renews the login, and TEMP
# is the login of FILE without the renewal token FILE holds: FILE must stay.
# 0 = write TEMP; 1 = it cannot be told (jq missing): nothing may be written.
lc_keep_renewal() {
  local renew in a b
  [ -z "$LC_WSDIR" ] || return 0
  renew="$(lc_login_renew)" || return 1
  [ "$renew" = 1 ] || return 0
  in="$(lc_renewal "$1")" || { echo "put: refused: the input's renewal token cannot be told (jq missing or failing, or no JSON): nothing written" >&2; return 1; }
  [ "$in" = no ] || return 0
  # jq just read TEMP: a FILE it cannot read is a broken login, nothing to keep
  [ "$(lc_renewal "$2")" = yes ] || return 0
  a="$(LC_FILE="$1" lc_ident)" && b="$(LC_FILE="$2" lc_ident)" || return 1
  [ "${a%% *}" != "${b%% *}" ] || return 3
}

# lc_guard_set [LABEL JSON CRED SHA IN]: what lc_guard asks for; no args = nothing
LC_GUARD=()
lc_guard_set() {
  [ $# = 0 ] && return 0
  [[ $# == 5 && "$1" =~ ^acct-[0-9a-f]{8}$ && "$4" =~ ^(none|[0-9a-f]{12})$ && -n "$5" ]] || { echo "usage: the guard is LABEL JSON CRED SHA IN" >&2; exit 2; }
  LC_GUARD=("$1" "$(lc_rel "$2")" "$(lc_rel "$3")" "$4" "$5")
}

# lc_guard: 0 while the login here is still the one the caller read (SPL-9889).
# Both files count: a sign-in writes them one after the other.
lc_guard() {
  [ ${#LC_GUARD[@]} = 0 ] && return 0
  [ "$(LC_JSON="${LC_GUARD[1]}" lc_acct)" = "${LC_GUARD[0]}" ] && [ "$(lc_sha12 "${LC_GUARD[2]}")" = "${LC_GUARD[3]}" ]
}

# lc_sha12 FILE: "<sha12>", "none" (no or an empty file), or nothing when it cannot
# be read: one command as the agent user, so a failed one never reads as "none"
# shellcheck disable=SC2016  # expanded by the inner shell
lc_sha12() { lc_as bash -c 'if test -s "$1"; then sha256sum "$1"; else echo none; fi' _ "$1" 2>/dev/null | cut -c1-12 | awk '{ print $1 }'; }

# lc_write FILE BAK TS [CHECK]: stdin -> a temp file next to FILE; CHECK <temp>
# must pass (it may rewrite <temp>; 3 = FILE stays: "kept" and its sha12); mode 600; the old FILE kept as
# FILE.BAK-TS (the newest LOGIN_BAK_KEEP); then mv. Prints "<sha12>".
lc_write() {
  local file="$1" bak="$2" ts="$3" check="${4:-}" tmp sha="" rc=0
  tmp="$(lc_as mktemp "${file%/*}/.cred-in.XXXXXX")" || { echo "put: cannot make a temp file" >&2; return 1; }
  # shellcheck disable=SC2016  # expanded by the inner shell
  lc_as bash -c 'umask 077; cat > "$1"' _ "$tmp" || { lc_as rm -f "$tmp"; return 1; }
  if [ ${#LC_GUARD[@]} != 0 ] && [ "$(lc_sha12 "$tmp")" != "${LC_GUARD[4]}" ]; then lc_as rm -f "$tmp"; echo unread; return 1; fi
  [ -z "$check" ] || "$check" "$tmp" || rc=$?
  if [ "$rc" != 0 ]; then
    lc_as rm -f "$tmp"; [ "$rc" = 3 ] || return 1
    echo kept; lc_sha12 "$file"; return 0
  fi
  lc_as chmod 600 "$tmp" || { lc_as rm -f "$tmp"; return 1; }
  # guarded: the sha of what is written, never of a login that came right after
  [ ${#LC_GUARD[@]} = 0 ] || { sha="$(lc_sha12 "$tmp")"; [ -n "$sha" ]; } || { lc_as rm -f "$tmp"; return 1; }
  if lc_as test -e "$file"; then lc_as cp -p "$file" "$file.$bak-$ts" || { lc_as rm -f "$tmp"; return 1; }; fi
  lc_guard || { lc_as rm -f "$tmp" "$file.$bak-$ts"; echo refused; return 1; }
  lc_as mv -f "$tmp" "$file" || { lc_as rm -f "$tmp"; return 1; }
  lc_prune "$file" "$bak"
  if [ -n "$sha" ]; then echo "$sha"; else lc_as sha256sum "$file" | cut -c1-12; fi
}

# lc_prune FILE BAK: keep the newest LOGIN_BAK_KEEP (default 5) FILE.BAK-*
# shellcheck disable=SC2016
lc_prune() { lc_as bash -c 'ls -1 "$1".$3-* 2>/dev/null | sort -r | tail -n +$(( $2 + 1 )) | xargs -r rm -f' _ "$1" "${LOGIN_BAK_KEEP:-5}" "$2"; }

# The second folder, made 700 when a slot 2 write needs it; slot 1: nothing.
lc_mkdir2() {
  [ -n "$LC_DIR2" ] || return 0
  lc_as mkdir -p "$LC_DIR2" && lc_as chmod 700 "$LC_DIR2"
}

# The account label of the slot's .claude.json: "acct-<8 hex>", or "none".
lc_label() { printf 'acct-%s\n' "$(printf '%s' "$1" | sha256sum | cut -c1-8)"; }
lc_acct() {
  local u
  u="$(lc_as jq -r '.oauthAccount.accountUuid // empty' "$LC_JSON" 2>/dev/null)"
  if [ -n "$u" ]; then lc_label "$u"; else echo none; fi
}

# lc_acctmail: the sha256 of the account's lowercased email, or "none"; the
# address itself never leaves this function (stdin of sha256sum, no argv).
lc_acctmail() {
  local m
  m="$(lc_as jq -r '.oauthAccount.emailAddress // empty' "$LC_JSON" 2>/dev/null)"
  if [ -n "$m" ]; then printf '%s' "${m,,}" | sha256sum | cut -c1-64; else echo none; fi
}

# Merge {oauthAccount, hasCompletedOnboarding} from stdin into the slot's
# .claude.json (Q3 of the design: nothing else crosses boxes), temp + mv, 600.
lc_acctput() {
  local in tmp
  in="$(jq -c '{oauthAccount, hasCompletedOnboarding}' 2>/dev/null)"
  jq -e '.oauthAccount.accountUuid | strings | length > 0' >/dev/null 2>&1 <<<"$in" ||
    { echo "acctput: refused: the input names no account" >&2; return 1; }
  [ ${#LC_GUARD[@]} = 0 ] || [ "$(lc_label "$(jq -r .oauthAccount.accountUuid <<<"$in")")" = "${LC_GUARD[4]}" ] ||
    { echo "acctput: refused: the input names another account" >&2; return 1; }
  lc_mkdir2 || return 1
  tmp="$(lc_as mktemp "${LC_JSON%/*}/.acct-in.XXXXXX")" || return 1
  # shellcheck disable=SC2016  # expanded by the inner shell
  if ! lc_as bash -c 'umask 077; { cat "$2" 2>/dev/null || echo "{}"; } | jq -c --argjson a "$3" ". + \$a" > "$1"' _ "$tmp" "$LC_JSON" "$in" ||
     ! lc_as chmod 600 "$tmp" || { ! lc_guard && echo refused; } || ! lc_as mv -f "$tmp" "$LC_JSON"; then
    lc_as rm -f "$tmp"; return 1
  fi
  lc_acct
}

# Every probe's CLI carries this in its environment (SPL-10042): no agent, so
# spl_lane_idless_here and the alert of spec 058 12.8 leave it out. Set behind
# LC_SU: sudo drops the caller's environment. Nothing else may set it.
LC_PROBE_MARK="SPL_LOGIN_PROBE=1"

lc_probe() {
  local out rc cmd bin v LC_PROBE_UNSET=()
  for v in $(compgen -e); do [[ "$v" =~ ^(SPOOL_|CLAUDE|ANTHROPIC_|TMUX) ]] && LC_PROBE_UNSET+=(-u "$v"); done
  if [ -n "${LOGIN_PROBE_CMD:-}" ]; then cmd="$LOGIN_PROBE_CMD"
  elif [ -n "${LC_PROBE_LINE:-}" ]; then cmd="$LC_PROBE_LINE"
  else
    if [ "$LC_KIND" = claude ]; then
      bin="${LOGIN_CLAUDE_BIN:-$LC_HOME/.local/bin/claude}"
      cmd="$LC_SU env $LC_PROBE_MARK HOME=$LC_HOME${LC_DIR2:+ CLAUDE_CONFIG_DIR=$LC_DIR2} timeout ${LOGIN_RENEW_DIR:+-k 10} ${LOGIN_PROBE_TIMEOUT:-120} $bin -p 'Reply with the single word ok.' --model haiku"
    else
      bin="$LC_KIND"; lc_as test -x "$LC_HOME/.local/bin/$LC_KIND" && bin="$LC_HOME/.local/bin/$LC_KIND"
      cmd="$LC_SU env $LC_PROBE_MARK HOME=$LC_HOME timeout ${LOGIN_PROBE_TIMEOUT:-120} $bin -p 'Reply with the single word ok.'"
    fi
  fi
  # a renewal's probe runs in its own session: sudo passes a TERM of our group
  # on to `timeout`, which would end the claude that is renewing (SPL-9237)
  out="$(cd / && env "${LC_PROBE_UNSET[@]}" LOGIN_PROBE_SLOT="$LC_SLOT" ${LOGIN_RENEW_DIR:+setsid -w} bash -c "$cmd" </dev/null 2>&1)"; rc=$?
  out="$(printf '%s' "$out" | tr -s '\n\r\t' '   ' | cut -c1-160)"
  if grep -qiE "$LC_EXPIRED_RE" <<<"$out"; then echo "expired $out"
  elif grep -qiE "$LC_LIMITED_RE" <<<"$out"; then echo "limited $out"
  elif [ "$rc" = 0 ] && grep -qiE '\bok\b' <<<"$out"; then echo "ok $out"
  else echo "unknown rc=$rc $out"; fi
}

# lc_renew: renew the slot 1 Claude login NOW, ahead of its own refresh
# window (SPL-7898). The login goes into a throwaway config folder under the
# agent home (700) with its expiresAt set to now, so the probe there makes
# claude refresh it.
# One refresher at a time (SPL-9237, spec 058 section 9.4): the vendor ends the
# old access token when it renews, so a live claude that calls in that moment
# gets a 401 and refreshes with the renewal token of the live file, a second
# use that revokes the whole sign-in. So the CLI's own refresh lock,
# <config folder>.lock, is held from before the copy until the renewed login is
# in the live file, which is as soon as the copy has it, not after the probe's
# answer: a claude that waits on the lock re-reads the file and goes on.
# A renewed login is never thrown away: it is written over the live one as put
# does, whatever the probe said, unless the live one is newer than the one
# copied (a person signed in): then it is kept as a .bak-login-<UTC>. When it
# cannot be written, its folder stays; else the folder is always removed.
# Prints "<sha12> <expiresAt ms>"; 1 = failed, the renewal token may be spent;
# 3 = not started, it was not used.
lc_renew() {
  local d oexp sha0 sha1 rc=1 out="" lock pid
  [ "$LC_KIND" = claude ] && [ -z "$LC_DIR2" ] || { echo "usage: renew is the fleet's claude slot 1 only" >&2; exit 2; }
  read -r sha0 oexp _ <<<"$(lc_stat)"
  [[ "$oexp" =~ ^[1-9][0-9]*$ ]] || { echo "renew: no live login with an expiry" >&2; return 3; }
  lock="$(lc_as readlink -f "${LC_FILE%/*}")"
  [ -n "$lock" ] || { echo "renew: no login folder: not started" >&2; return 3; }
  lock="$lock.lock"
  # A TERM (cron-no-stack.sh sends it to the whole job group) must not end the
  # renewal: ignored, not trapped, for a trap is back to its default in the
  # children (the waiter). PIPE too: the reader of our output dies of that TERM.
  # A hung claude is still ended: `timeout` in the probe sends it a TERM, and a
  # KILL 10 s later, for uutils' `timeout` hands the ignored TERM on to it (GNU's
  # does not). A KILL of this job is a known limit (spec 058 section 9.4).
  trap '' TERM INT HUP PIPE
  lc_renew_lock "$lock" || { echo "renew: a claude holds the refresh lock: not started" >&2; return 3; }
  read -r sha1 _ <<<"$(lc_stat)"
  if [ "$sha1" != "$sha0" ]; then
    lc_as rmdir "$lock"; echo "renew: the live login changed before the start: not started" >&2; return 3
  fi
  # shellcheck disable=SC2016  # expanded by the inner shell
  if ! d="$(lc_as mktemp -d "$LC_HOME/.cred-renew.XXXXXX")" || ! lc_as bash -c 'umask 077; chmod 700 "$1" &&
      jq -c ".claudeAiOauth.expiresAt = (now * 1000 | floor)" "$2" >"$1/.credentials.json" &&
      { jq -c "{oauthAccount, hasCompletedOnboarding}" "$3" 2>/dev/null || echo "{}"; } >"$1/.claude.json"' _ "$d" "$LC_FILE" "$LC_JSON"; then
    [ -z "$d" ] || lc_as rm -rf "$d"
    lc_as rmdir "$lock"; echo "renew: cannot make the copy: not started" >&2; return 3
  fi
  exec 7< <(LC_DIR2="$d" LOGIN_RENEW_DIR="$d" lc_probe 2>/dev/null); pid=$!
  lc_renew_wait "$lock" "$d" "$oexp" "$pid"
  lc_renewed "$d" "$oexp" || { out="$(sed -n 1p <&7)"; lc_renewed "$d" "$oexp"; } && { lc_renew_keep "$d" "$oexp"; rc=$?; }
  lc_as rmdir "$lock"
  [ -n "$out" ] || out="$(sed -n 1p <&7)"
  exec 7<&-
  if [ "$rc" = 1 ]; then echo "renew: the copy was not renewed (the probe there said ${out%% *})" >&2; fi
  # the CLI could not be started at all: nothing used the renewal token
  if [ "$rc" = 1 ] && [[ "$out" =~ ^unknown\ rc=12[67]\  ]]; then rc=3; fi
  [ "$rc" = 5 ] || lc_as rm -rf "$d"
  case "$rc" in 0 | 3) return "$rc" ;; *) return 1 ;; esac
}

# lc_renew_lock LOCK: take the CLI's refresh lock, a folder made with mkdir,
# within LOGIN_RENEW_LOCK_WAIT_S (10). Never taken over here, also when it
# looks abandoned: the next claude that refreshes does that (after 60 s).
lc_renew_lock() {
  local until=$((SECONDS + ${LOGIN_RENEW_LOCK_WAIT_S:-10}))
  until lc_as mkdir "$1" 2>/dev/null; do
    ((SECONDS < until)) || return 1
    sleep 0.5
  done
}

# lc_renewed DIR OLDEXP: 0 when the copy in DIR holds a renewed login
lc_renewed() {
  lc_as jq -e --argjson o "$2" '.claudeAiOauth | (.refreshToken | strings | length > 0) and .expiresAt > $o' "$1/.credentials.json" >/dev/null 2>&1
}

# lc_renew_wait LOCK DIR OLDEXP PID: until the copy is renewed or the probe PID
# has ended. It keeps LOCK fresh: a claude takes over one untouched for 60 s.
lc_renew_wait() {
  # shellcheck disable=SC2016  # expanded by the inner shell
  lc_as bash -c 'while [ -d "/proc/$4" ]; do
      touch -c "$1"
      jq -e --argjson o "$3" ".claudeAiOauth | (.refreshToken | strings | length > 0) and .expiresAt > \$o" "$2/.credentials.json" >/dev/null 2>&1 && exit 0
      sleep 0.2
    done' _ "$@"
}

# lc_renew_keep DIR OLDEXP: the renewed login of DIR into the live file; prints
# "<sha12> <expiresAt ms>". 4 = the live one is newer: it stays, the renewed
# one is a .bak-login-<UTC>. 5 = not written: DIR must stay.
lc_renew_keep() {
  local ts lexp nexp
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  read -r _ lexp _ <<<"$(lc_stat)"
  if [[ "$lexp" =~ ^[0-9]+$ ]] && ((lexp > $2)); then
    lc_as cp -p "$1/.credentials.json" "$LC_FILE.$LC_BAK-$ts" || { echo "renew: NOT saved, the renewed login stays in ${1##*/}" >&2; return 5; }
    echo "renew: a newer login was written meanwhile: it stays, the renewed one is kept as $LC_BAK-$ts" >&2; return 4
  fi
  nexp="$(lc_as jq -r .claudeAiOauth.expiresAt "$1/.credentials.json")"
  lc_as cat "$1/.credentials.json" | lc_write "$LC_FILE" "$LC_BAK" "$ts" lc_is_claude_login >/dev/null ||
    { echo "renew: NOT written, the renewed login stays in ${1##*/}" >&2; return 5; }
  printf '%s %s\n' "$(lc_as sha256sum "$LC_FILE" | cut -c1-12)" "$nexp"
}

# ---- the f-ops (SPL-6487) ----------------------------------------------------
# lc_rel FILE: <home>/FILE for a relative path with no ".."; else usage, exit 2
lc_rel() {
  case "$1" in "" | /* | *..*) echo "usage: a file under the agent home, got: '$1'" >&2; exit 2 ;; esac
  [[ "$1" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "usage: a file under the agent home, got: '$1'" >&2; exit 2; }
  printf '%s/%s' "$LC_HOME" "$1"
}

lc_ts() { [[ "${1:-}" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || { echo "usage: TS is <yyyymmdd>T<hhmmss>Z, got: '${1:-}'" >&2; exit 2; }; }

# The folder of FILE, made as the agent user (a new one 700); an old one keeps its mode.
# shellcheck disable=SC2016  # expanded by the inner shell
lc_mkparent() { lc_as bash -c 'umask 077; mkdir -p "$1"' _ "${1%/*}"; }

# lc_fstat FILE [JQ]: "<sha12> <expiry epoch s>" or "none"
lc_fstat() {
  local f="$1" jqx="${2:-}" sha exp=""
  lc_as test -s "$f" || { echo none; return 0; }
  sha="$(lc_as sha256sum "$f" | cut -c1-12)"
  [ -n "$jqx" ] && exp="$(lc_as jq -r "($jqx) // empty" "$f" 2>/dev/null)"
  if [[ "$exp" =~ ^[0-9]+$ ]]; then (( exp > 100000000000 )) && exp=$(( exp / 1000 ))
  elif [ -n "$exp" ]; then exp="$(date -u -d "$exp" +%s 2>/dev/null)"; fi
  [[ "$exp" =~ ^[0-9]+$ ]] || exp=0
  printf '%s %s\n' "$sha" "$exp"
}

# lc_is_copy FILE SHA LABEL JSON ID: 0 = FILE is what the copy wrote: its sha12
# is SHA, or its renewal-blind id is ID (the write's answer was lost, and the
# renewal token may have been stripped), or JSON's label is LABEL. 1 = it is
# not. 2 = it cannot be read, so it cannot be told. "-" = not asked.
lc_is_copy() {
  local sha id j
  sha="$(lc_sha12 "$1")"; [ -n "$sha" ] || return 2
  [ "$sha" != "$2" ] || return 0
  if [ "$5" != - ]; then
    id="$(LC_FILE="$1" lc_ident 2>/dev/null)" || return 2
    [ "${id%% *}" != "$5" ] || return 0
  fi
  [ "$3" != - ] || return 1
  j="$(lc_rel "$4")"
  if lc_as test -e "$j"; then lc_as jq -e . "$j" >/dev/null 2>&1 || return 2; fi
  [ "$(LC_JSON="$j" lc_acct)" = "$3" ]
}

# lc_frestore FILE TS [new]: FILE.bak-cred-TS back; with none, "new" (the
# copy made FILE) removes it, else FILE is left as it is. SHA LABEL JSON ID: a
# FILE that is not the copy's (lc_is_copy) is a later sign-in: "left". As in
# lc_write the check and the mv are two steps: a sign-in between them is lost.
lc_frestore() {
  local f="$1" ts="$2" new="${3:-}" rc=0
  if [ $# -gt 3 ]; then lc_is_copy "$f" "${@:4}" || rc=$?; fi
  case "$rc" in 0) ;; 1) echo left; return 0 ;; *) echo "frestore: the file cannot be read: nothing put back" >&2; return 1 ;; esac
  if lc_as test -e "$f.bak-cred-$ts"; then lc_as mv -f "$f.bak-cred-$ts" "$f" && echo restored
  elif [ "$new" = new ]; then lc_as rm -f "$f" && echo removed
  else echo kept; fi
}

# lc_fprobe BIN ENV ARG...: the probe line with that CLI, as the agent user
lc_fprobe() {
  local bin="$1" ev="$2" a; shift 2
  [[ "$bin" =~ ^[a-z0-9-]+$ || "$bin" == /* ]] || { echo "usage: BIN is a CLI name, got: '$bin'" >&2; exit 2; }
  for a in "$@"; do [[ "$a" =~ ^[A-Za-z0-9._=-]+$ ]] || { echo "usage: a probe arg, got: '$a'" >&2; exit 2; }; done
  if [[ "$bin" == /* ]]; then bin="$(printf '%q' "$bin")"; unset LOGIN_PROBE_CMD
  elif lc_as test -x "$LC_HOME/.local/bin/$bin"; then bin="$LC_HOME/.local/bin/$bin"; fi
  case "$ev" in
    -) ev="" ;;
    *) [[ "$ev" =~ ^[A-Z_][A-Z0-9_]*=[A-Za-z0-9._/-]+$ ]] || { echo "usage: ENV is NAME=<dir> or -, got: '$ev'" >&2; exit 2; }
       ev=" ${ev%%=*}=$(lc_rel "${ev#*=}")" ;;
  esac
  LC_PROBE_LINE="$LC_SU env $LC_PROBE_MARK HOME=$LC_HOME$ev timeout ${LOGIN_PROBE_TIMEOUT:-120} $bin -p 'Reply with the single word ok.'${*:+ $*}"
  lc_probe
}

# lc_usage_url: the one usage GET. LOGIN_USAGE_URL (a test stub) or
# https://$LOGIN_USAGE_HOST/api/oauth/usage. No userinfo and no query.
lc_usage_url() {
  local u="${LOGIN_USAGE_URL:-}" h="${LOGIN_USAGE_HOST:-}"
  if [ -n "$u" ]; then
    if [[ "$u" =~ ^https?://[A-Za-z0-9.:-]+/api/oauth/usage$ ]]; then
      printf '%s\n' "$u"
      return 0
    fi
    echo "usage: LOGIN_USAGE_URL must be the usage endpoint" >&2
    return 1
  fi
  if [[ "$h" =~ ^[A-Za-z0-9.-]+$ ]]; then
    printf 'https://%s/api/oauth/usage\n' "$h"
    return 0
  fi
  echo "FATAL: no usage host" >&2
  return 1
}

# lc_usage_fields BODY: "util reset" when seven_day utilization is a
# non-negative number and resets_at is an ISO time, else failure.
lc_usage_fields() {
  local util reset
  util="$(printf '%s\n' "$1" | jq -er '.seven_day.utilization | numbers' 2>/dev/null)" || return 1
  reset="$(printf '%s\n' "$1" | jq -er '.seven_day.resets_at | strings' 2>/dev/null)" || return 1
  [[ "$util" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 1
  [[ "$reset" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$ ]] || return 1
  printf '%s %s\n' "$util" "$reset"
}

# lc_usage_acct: 12 hex of the sha256 of this slot's account id, or "-".
# The id is oauthAccount.accountUuid in the slot's login json. Never the token.
lc_usage_acct() {
  local u=""
  u="$(lc_as jq -r '.oauthAccount.accountUuid // empty' "$LC_JSON" 2>/dev/null)" || u=""
  if [ -n "$u" ]; then
    printf '%s' "$u" | sha256sum | cut -c1-12
  else
    printf '%s' '-'
  fi
}

# lc_usage: one GET of this slot's weekly usage. No refresh, no login, no write.
# 200 prints "<status> <slot> <12 hex of sha256(account key)> <utilization> <resets_at>".
# A 401 or a 403 also names the slot on stderr and asks for a fresh sign-in.
# Any other status prints "<status> - -" and exits 1. The token is never printed.
lc_usage() {
  local url t out code body fields acct
  [ "$LC_KIND" = claude ] || { echo "usage: usage is claude's only, LOGIN_KIND=$LC_KIND" >&2; exit 2; }
  lc_as test -f "$LC_FILE" || { echo "FATAL: slot $LC_SLOT has no login file" >&2; exit 1; }
  url="$(lc_usage_url)" || exit 1
  if [ "${SPOOL_TEST:-}" = 1 ]; then
    case "$url" in
      http://127.0.0.1:*) ;;
      *) echo "FATAL: a test must name a local usage URL" >&2; exit 1 ;;
    esac
  fi
  t="$(lc_as jq -er '.claudeAiOauth.accessToken | strings | select(length > 0)' "$LC_FILE" 2>/dev/null)" || {
    echo "FATAL: slot $LC_SLOT login has no access token" >&2
    exit 1
  }
  out="$(printf 'Authorization: Bearer %s\nanthropic-beta: oauth-2025-04-20\n' "$t" |
    curl -s -m "${LOGIN_USAGE_TIMEOUT:-15}" -H @- -w '\n%{http_code}' "$url" 2>/dev/null)" || {
    unset t
    echo "FATAL: the usage endpoint did not answer" >&2
    exit 1
  }
  unset t
  code="$(tail -n 1 <<<"$out")"
  body="$(sed '$d' <<<"$out")"
  unset out
  [[ "$code" =~ ^[0-9]{3}$ ]] || { echo "FATAL: the usage endpoint did not answer" >&2; exit 1; }
  if [ "$code" != 200 ]; then
    if [ "$code" = 401 ] || [ "$code" = 403 ]; then
      echo "slot $LC_SLOT needs the owner to sign in again" >&2
    fi
    echo "$code - -"
    exit 1
  fi
  fields="$(lc_usage_fields "$body")" || { unset body; echo "200 - -"; exit 1; }
  unset body
  acct="$(lc_usage_acct)"
  echo "200 $LC_SLOT $acct $fields"
}

case "${1:-}" in
  fstat) lc_fstat "$(lc_rel "${2:-}")" "${3:-}" ;;
  fget)  lc_as cat "$(lc_rel "${2:-}")" ;;
  fput)  lc_ts "${3:-}"; f="$(lc_rel "${2:-}")"; LC_FPUT="$f"; lc_guard_set "${@:4}"; lc_mkparent "$f" && lc_write "$f" bak-cred "$3" lc_fput_in ;;
  facct) LC_JSON="$(lc_rel "${2:-}")"; lc_acct ;;
  facctmail) LC_JSON="$(lc_rel "${2:-}")"; lc_acctmail ;;
  facctget) lc_as jq -c '{oauthAccount, hasCompletedOnboarding}' "$(lc_rel "${2:-}")" ;;
  facctput) lc_ts "${3:-}"; LC_JSON="$(lc_rel "${2:-}")"; lc_guard_set "${@:4}"
            if lc_as test -e "$LC_JSON"; then lc_as cp -p "$LC_JSON" "$LC_JSON.bak-cred-$3" || exit 1; fi
            lc_mkparent "$LC_JSON" || exit 1
            lc_acctput || { [ ${#LC_GUARD[@]} = 0 ] || lc_as rm -f "$LC_JSON.bak-cred-$3"; exit 1; }
            lc_prune "$LC_JSON" bak-cred ;;
  fhas)  if lc_as test -e "$(lc_rel "${2:-}")"; then echo yes; else echo no; fi ;;
  frestore) lc_ts "${3:-}"; lc_frestore "$(lc_rel "${2:-}")" "${@:3}" ;;
  fexec) if [[ "${2:-}" == /* ]] && lc_as test -f "$2" && lc_as test -x "$2"; then echo yes; else echo no; fi ;;
  fprobe) shift; lc_fprobe "${1:-}" "${2:--}" "${@:3}" ;;
  stat)  lc_stat ;;
  ident) [ "$LC_KIND" = claude ] || { echo "usage: ident is claude's only, LOGIN_KIND=$LC_KIND" >&2; exit 2; }
         lc_ident ;;
  renewal) [ "$LC_KIND" = claude ] || { echo "usage: renewal is claude's only, LOGIN_KIND=$LC_KIND" >&2; exit 2; }
         if lc_as test -s "$LC_FILE"; then lc_renewal "$LC_FILE"; else echo none; fi ;;
  probe) lc_probe ;;
  get)   lc_get ;;
  put)   lc_put ;;
  renew) lc_renew ;;
  usage) lc_usage ;;
  acct | acctget | acctput)
    [ "$LC_KIND" = claude ] || { echo "usage: $1 is claude's only, LOGIN_KIND=$LC_KIND" >&2; exit 2; }
    case "$1" in
      acct) lc_acct ;;
      acctget) lc_as jq -c '{oauthAccount, hasCompletedOnboarding}' "$LC_JSON" ;;
      *) lc_acctput ;;
    esac ;;
  *) echo "usage: agent-login-cred.sh stat|ident|renewal|probe|get|put|renew|acct|acctget|acctput|usage [1|2], or an f-op (see the header)" >&2; exit 2 ;;
esac
