#!/bin/bash
#------------------------------------------------------------------------------
# The grok and agy terminal logins of the web-UI sign-in relay (spec 192 row
# L4, seam 1 of do_spl_ws_signin_relay). spl_wsr_kind calls
# spl_wsk_<kind> <op> <tenant> <user> <dry> after the relay bound <user> to
# the workspace (spec 192 section 2) and checked the box switch. The login
# lives in that user's own home, as the CLI keeps it. Measured 2026-12-01 in a
# throwaway HOME up to the first prompt (owner Q2 A), n=1 each:
#   grok 1.0.96  `grok login --device-auth` prints an https device URL with
#                its code, then waits until the person confirms it in the
#                browser: nothing is pasted (flow "device")
#   agy 1.5.20   the bare CLI, not signed in, offers "1. Google OAuth"; Enter
#                prints an https URL whose redirect is the vendor's own page,
#                then asks for the authorization code to paste (flow "paste")
# A kind whose flow is no_relay (a local-browser redirect only) refuses start,
# input and renew with `state=failed reason=no_relay` and reports
# relayable=no; end, out and status still run (spec 192 5.2, 8). Renew is
# refused for both (no_label): neither CLI shows an account id without
# reading the token, so the same-account check of spec 192 5.3 cannot run.
# The input goes into the login on stdin through a tmux buffer, never an argv
# or a log; a device flow reads it and drops it. Nothing here prints a token,
# a code or the content of a login file.
#------------------------------------------------------------------------------

spl_wsk_grok() { spl_wsk_run grok "$@"; }
spl_wsk_agy() { spl_wsk_run agy "$@"; }

# spl_wsk_flow <kind>: device, paste or no_relay. SPL_WSK_FLOWS replaces the
# measured table (kind=flow, space separated); a kind it does not name is
# no_relay.
spl_wsk_flow() {
  local kv
  for kv in ${SPL_WSK_FLOWS:-grok=device agy=paste}; do
    [[ "${kv%%=*}" == "$1" && "${kv#*=}" =~ ^(device|paste)$ ]] && { printf '%s\n' "${kv#*=}"; return; }
  done
  echo no_relay
}

# spl_wsk_login_files <kind>: every file the CLI's login may hold, relative to
# the user's home, one a line (agy: both its forms, agy-login.inc.sh).
spl_wsk_login_files() {
  case "$1" in
    grok) printf '%s\n' "${SPL_WSK_GROK_LOGIN:-.grok/auth.json}" ;;
    agy) spool_agy_login_files ;;
  esac
}

# spl_wsk_login_file <kind> <home>: the login file in use, absolute; 1 = signed
# out. Asked anew each time: agy's sign-in may write its other form.
spl_wsk_login_file() {
  local rel
  if [[ "$1" == agy ]]; then rel="$(spool_agy_login_file "$2")" || return 1
  else rel="$(spl_wsk_login_files "$1")"; fi
  [[ -n "$rel" && -s "$2/$rel" ]] && printf '%s\n' "$2/$rel"
}

# spl_wsk_home <user>: the user's home from the passwd db; SPL_WSK_HOME
# replaces it under SPOOL_TEST=1 only.
spl_wsk_home() {
  if [[ "${SPOOL_TEST:-}" == 1 && -n "${SPL_WSK_HOME:-}" ]]; then printf '%s\n' "$SPL_WSK_HOME"; return; fi
  getent passwd "$1" | cut -d: -f6
}

# spl_wsk_bin <kind> <home>: the CLI as an absolute path: SPL_<KIND>_BIN, the
# PATH, else <home>/.local/bin (sudo's secure_path drops it, SPL-6656 R7 W1).
spl_wsk_bin() {
  local v="SPL_${1^^}_BIN" b
  b="$(command -v "${!v:-$1}" 2>/dev/null)"
  [[ -z "$b" && -x "$2/.local/bin/$1" ]] && b="$2/.local/bin/$1"
  [[ -n "$b" ]] || { do_log "FATAL no $1 CLI for this user: set ${v}" >&2; return 1; }
  printf '%s\n' "$b"
}

# spl_wsk_mark <kind> <home>: the sha12 of the login file in use, or "none".
spl_wsk_mark() {
  local f
  f="$(spl_wsk_login_file "$1" "$2")" || { echo none; return; }
  sha256sum "$f" 2>/dev/null | cut -c1-12
}

# spl_wsk_changed <kind> <home> <mark>: signed in, with another login than <mark>
spl_wsk_changed() { local m; m="$(spl_wsk_mark "$1" "$2")"; [[ "$m" != none && "$m" != "$3" ]]; }

# spl_wsk_run <kind> <op> <tenant> <user> <dry>
spl_wsk_run() {
  local kind="$1" op="$2" t="$3" u="$4" dry="$5" flow home s
  # here, not at the top: a top-level source makes ./run read this file at every start
  # shellcheck source=../../../src/bash/features/spawn-agents/lib/agy-login.inc.sh
  source "$(dirname "${BASH_SOURCE[0]}")/../../../src/bash/features/spawn-agents/lib/agy-login.inc.sh" ||
    { do_log "FATAL no agy-login.inc.sh"; spl_wsr_report failed no_login; return 1; }
  flow="$(spl_wsk_flow "$kind")" home="$(spl_wsk_home "$u")"
  if [[ "$flow" == no_relay && "$op" =~ ^(start|input|renew)$ ]]; then
    [[ "$op" == input ]] && cat >/dev/null
    do_log "FATAL $kind's login cannot be relayed on this box: sign in at the terminal (spec 192 5.2)"
    spl_wsr_report failed no_relay; return 1
  fi
  [[ "$home" == /* && -d "$home" ]] || { do_log "FATAL no home for '$u'"; spl_wsr_report failed no_home; return 1; }
  s="signin-$t-$kind"
  case "$op" in
    start) spl_wsk_start "$kind" "$flow" "$t" "$home" "$s" "$dry" ;;
    input) spl_wsk_input "$kind" "$flow" "$t" "$home" "$s" "$dry" ;;
    renew) do_log "FATAL $kind shows no account id to keep: log out, then log in"; spl_wsr_report failed no_label; return 1 ;;
    end) spl_wsk_end "$t" "$s" "$dry" ;;
    out) spl_wsk_out "$kind" "$t" "$home" "$s" "$dry" ;;
    status) spl_wsk_status "$kind" "$flow" "$home" ;;
  esac
}

# spl_wsk_argv <kind> <home> <bin>: the login command, one word a line, with
# the user's home and without the API-key envs the CLI would take instead.
spl_wsk_argv() {
  printf '%s\n' env -u XAI_API_KEY -u GROK_API_KEY -u GEMINI_API_KEY -u GOOGLE_API_KEY \
    -u GOOGLE_APPLICATION_CREDENTIALS "HOME=$2"
  case "$1" in
    grok) printf '%s\n' "$3" login --device-auth ;;
    agy) printf '%s\n' "$3" ;;
  esac
}

# spl_wsk_pane_has <session> <text>: the login's pane shows <text>.
spl_wsk_pane_has() { tmux -L "$SPL_WCS_SOCKET" capture-pane -p -J -t "=$1" 2>/dev/null | grep -F -- "$2" >/dev/null; }

# spl_wsk_open <kind> <home> <session>: a new login session, 1000
# columns wide so a long URL stays on one line; agy's menu gets Enter on its
# first entry, Google OAuth.
spl_wsk_open() {
  local kind="$1" home="$2" s="$3" b w="${SPL_SIGNIN_RELAY_WAIT:-30}"
  local -a argv=()
  b="$(spl_wsk_bin "$kind" "$home")" || return 1
  mapfile -t argv < <(spl_wsk_argv "$kind" "$home" "$b")
  tmux -L "$SPL_WCS_SOCKET" new-session -d -x 1000 -y 50 -c "$home" -s "$s" "${argv[@]}" || return 1
  tmux -L "$SPL_WCS_SOCKET" set-option -t "=$s" @spl_mark "$(spl_wsk_mark "$kind" "$home")" >/dev/null 2>&1
  [[ "$kind" == agy ]] || return 0
  spl_wsr_wait "$w" spl_wsk_pane_has "$s" "Google OAuth" || { do_log "FATAL agy showed no login menu in $w s"; return 1; }
  tmux -L "$SPL_WCS_SOCKET" send-keys -t "=$s" Enter
}

# spl_wsk_start <kind> <flow> <tenant> <home> <session> <dry>
spl_wsk_start() {
  local kind="$1" t="$3" home="$4" s="$5" dry="$6" url=""
  if (( dry )); then
    do_log "OK DRY_RUN would start $kind's own login ($2) in tmux -L $SPL_WCS_SOCKET session $s"
    spl_wsr_report failed dry_run; return 0
  fi
  if ! tmux -L "$SPL_WCS_SOCKET" has-session -t "=$s" 2>/dev/null; then
    spl_wsk_login_file "$kind" "$home" >/dev/null && { do_log "FATAL '$t' is already signed in to $kind here: sign out first"; spl_wsr_report failed signed_in_already; return 1; }
    if ! spl_wsk_open "$kind" "$home" "$s"; then
      tmux -L "$SPL_WCS_SOCKET" kill-session -t "=$s" >/dev/null 2>&1
      do_log "FATAL the $kind login did not start"; spl_wsr_report failed login_not_started; return 1
    fi
  fi
  spl_wsr_wait "${SPL_SIGNIN_RELAY_WAIT:-30}" spl_wsr_has_url "$s" && url="$(spl_wsr_url "$s")"
  [[ -n "$url" ]] || { do_log "FATAL the $kind login printed no https URL"; spl_wsr_report failed no_url; return 1; }
  do_log "OK the $kind login for '$t' shows its vendor URL; it is reported to the person, not logged"
  spl_wsr_report url "" "$url"
}

# spl_wsk_input <kind> <flow> <tenant> <home> <session> <dry>: a paste flow
# types stdin's first line in through a tmux buffer, then Enter; a device
# flow types nothing (reason=device while the browser confirm is pending).
# Either way: signed_in once the login file changed.
spl_wsk_input() {
  local kind="$1" flow="$2" t="$3" home="$4" s="$5" dry="$6" line="" mark b="spool-signin-$3-$1"
  IFS= read -r line || [[ -n "$line" ]] || { do_log "FATAL no input on stdin"; spl_wsr_report failed no_input; return 1; }
  [[ "$flow" == device ]] && line=""
  if (( dry )); then
    line=""; do_log "OK DRY_RUN would hand the input to tmux -L $SPL_WCS_SOCKET session $s"
    spl_wsr_report failed dry_run; return 0
  fi
  tmux -L "$SPL_WCS_SOCKET" has-session -t "=$s" 2>/dev/null ||
    { line=""; do_log "FATAL no $kind login session for '$t': start one first"; spl_wsr_report failed no_session; return 1; }
  mark="$(spl_wsr_opt "$s" @spl_mark)"
  if [[ "$flow" == paste ]]; then
    printf '%s' "$line" | tmux -L "$SPL_WCS_SOCKET" load-buffer -b "$b" - &&
      tmux -L "$SPL_WCS_SOCKET" paste-buffer -d -b "$b" -t "=$s" &&
      tmux -L "$SPL_WCS_SOCKET" send-keys -t "=$s" Enter
    local rc=$?; line=""
    (( rc == 0 )) || { do_log "FATAL the input did not reach the $kind login"; spl_wsr_report failed not_delivered; return 1; }
  fi
  if ! spl_wsr_wait "${SPL_SIGNIN_RELAY_WAIT:-30}" spl_wsk_changed "$kind" "$home" "${mark:-none}"; then
    if [[ "$flow" == device ]]; then
      do_log "OK no new $kind sign-in yet: the person confirms the code in the browser"; spl_wsr_report delivered device
    else do_log "OK the input reached the $kind login; no new sign-in yet"; spl_wsr_report delivered
    fi
    return 0
  fi
  tmux -L "$SPL_WCS_SOCKET" kill-session -t "=$s" >/dev/null 2>&1
  spl_wsr_after_switch "$t" "$kind" "$dry"
  do_log "OK '$t' is signed in to $kind on this box"; spl_wsr_report signed_in "" "" account=none
}

spl_wsk_end() {
  if (( $3 )); then do_log "OK DRY_RUN would end tmux -L $SPL_WCS_SOCKET session $2"; spl_wsr_report failed dry_run; return 0; fi
  tmux -L "$SPL_WCS_SOCKET" kill-session -t "=$2" 2>/dev/null
  do_log "OK the login session for '$1' is ended"; spl_wsr_report ended
}

# spl_wsk_out <kind> <tenant> <home> <session> <dry>: the CLI's own logout
# where it has one (grok), then every login file of this user goes.
spl_wsk_out() {
  local kind="$1" t="$2" home="$3" s="$4" dry="$5" b rel left=0
  if (( dry )); then
    do_log "OK DRY_RUN would end session $s, log $kind out and remove its login file"
    spl_wsr_report failed dry_run; return 0
  fi
  tmux -L "$SPL_WCS_SOCKET" kill-session -t "=$s" 2>/dev/null
  if [[ "$kind" == grok ]] && b="$(spl_wsk_bin grok "$home" 2>/dev/null)"; then
    env -u XAI_API_KEY -u GROK_API_KEY HOME="$home" "$b" logout >/dev/null 2>&1 </dev/null
  fi
  while IFS= read -r rel; do
    rm -f -- "$home/$rel"; [[ ! -e "$home/$rel" ]] || left=1
  done < <(spl_wsk_login_files "$kind")
  (( ! left )) || { do_log "FATAL the $kind login file of '$t' is still there"; spl_wsr_report failed not_signed_out; return 1; }
  spl_wsr_after_switch "$t" "$kind" "$dry"
  do_log "OK '$t' is signed out of $kind on this box"; spl_wsr_report signed_out
}

# spl_wsk_status <kind> <flow> <home>: one non-secret line (R1): signed in or not and
# whether the login can be relayed; the rest is unknown for these CLIs.
spl_wsk_status() {
  local in=no rel=yes
  spl_wsk_login_file "$1" "$3" >/dev/null && in=yes
  [[ "$2" == no_relay ]] && rel=no
  spl_wsr_report status "" "" "signed_in=$in account=none plan=unknown expires=unknown weekly=unknown reset=unknown relayable=$rel flow=$2"
}
