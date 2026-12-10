#!/bin/bash
#------------------------------------------------------------------------------
# @description Put the Amazon Bedrock API key of the Ergo vendor on this box
# @description for the AGENT user (spec 201 section 7.1, SPL-7629): the file
# @description <agent-home>/<cnf env.box.agent_split.auth_marker.ergo> holds
# @description one line <cnf env.box.opencode.bedrock.key_env>=<key>, file 600,
# @description dir 700, owned by the agent user, outside every repo, written
# @description atomically (temp file in that dir + mv). do_smoke_ergo hands it
# @description to OpenCode in OpenCode's own env only.
# @description PRECONDITION, the owner's AWS steps (spec 201 section 8; no agent
# @description does them): an AWS account with MFA on root; Ergo answering in
# @description us-west-2 (Bedrock console, model access on a 400); the IAM
# @description policy bedrock:InvokeModel + InvokeModelWithResponseStream on the
# @description two Ergo inference profiles and foundation-model/amazon.ergo-1.0;
# @description a LONG-TERM Bedrock API key with a short expiry; an AWS Budgets
# @description alarm. Then this action, as the box's own user, in a plain ssh
# @description session, typing or pasting at the hidden prompt. Paste the key
# @description only after the prompt shows: keys typed before it are echoed
# @description by the terminal.
# @description The key comes from ONE of:
# @description   1. the terminal (default): read -s, never echoed. Refused when
# @description      stdin is not a tty
# @description   2. ERGO_KEY_STDIN=1: <key_env>=<key> or the bare key, on a
# @description      piped or redirected stdin. Refused when stdin is a tty (a
# @description      terminal echoes what is typed): use 1 to type it
# @description Both are refused inside a fleet agent tmux window (its
# @description scrollback is read by agents).
# @description It never travels in argv, an exported env var or a log: the
# @description writer gets it on stdin. Prints only the key's length and the
# @description file's path, mode and owner, never a byte of the key.
# @description Exit 0 written; 2 the cnf auth marker is not a relative path;
# @description 1 any other refusal or failure, nothing written.
# @param ERGO_KEY_STDIN (optional) - 1 reads the key from a non-tty stdin
# @param SPOOL_AGENT_USER (optional) - the agent user, default from $SPOOL_ROOT/box.env
# @param OPENCODE_AGENT_HOME (optional) - the agent home, default its passwd entry
# @param OPENCODE_CNF (optional) - default <checkout>/csi-spl-cnf/csi-spl/all.env.yaml
# @example ./run -a do_set_ergo_key
#------------------------------------------------------------------------------
do_set_ergo_key() {
  local xt=0; [[ $- == *x* ]] && xt=1; set +x
  local rc=0; spl_sek_main || rc=$?
  (( xt )) && set -x
  return "$rc"
}

spl_sek_main() {
  # shellcheck disable=SC2034 # set by _spl_opencode_prep for its helpers
  local inst="" cnf="" pin="" agent="" home="" dry=() oc_pid="" oc_url="" oc_model="" oc_key="" oc_schema=""
  local key="" marker="" out rc=0
  # shellcheck source=install-opencode.func.sh
  declare -F _spl_opencode_prep >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/install-opencode.func.sh" || return 1
  DRY_RUN=1 _spl_opencode_prep || return $?
  marker="$(spl_ergo_key_marker)" || return 2
  spl_sek_read_key || return 1
  [[ -n "$key" ]] || { do_log "FATAL empty key: nothing written"; return 1; }
  [[ "$key" =~ ^[A-Za-z0-9+/=._-]{16,4096}$ ]] ||
    { do_log "FATAL the key is not 16..4096 characters of [A-Za-z0-9+/=._-] (length ${#key}): nothing written"; return 1; }
  do_log "INFO key read: length=${#key}"
  out="$(_spl_agent_cli_exec "$agent" "$home" -- bash -c "$(spl_sek_script)" set-ergo-key "$marker" "$oc_key" <<<"$key")" || rc=$?
  key=""
  (( rc == 0 )) || { do_log "FATAL writing the key failed (exit $rc): $(sed -n 's/^result //p' <<<"$out")"; return 1; }
  spl_sek_verify "$out"
}

# spl_ergo_key_marker: the cnf auth marker of ergo (reads the caller's $cnf),
# a path relative to the agent's home with no '.' or '..' part; else exit 2
# (its log line on stderr, as callers capture stdout).
spl_ergo_key_marker() {
  local m
  m="$(yq -r '.env.box.agent_split.auth_marker.ergo // ""' "$cnf")"
  [[ "$m" =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$ && "/$m/" != */../* && "/$m/" != */./* ]] || {
    do_log "FATAL cnf env.box.agent_split.auth_marker.ergo '$m' is not a dir/file path relative to the agent home" >&2; return 2; }
  printf '%s' "$m"
}

# spl_sek_read_key: sets the caller's $key from stdin or the terminal.
spl_sek_read_key() {
  if spl_sek_in_fleet_pane; then
    do_log "FATAL this is a fleet agent tmux window: its scrollback is read by agents. Run it in a plain ssh session (no tmux)"
    return 1
  fi
  if [[ "${ERGO_KEY_STDIN:-0}" == 1 ]]; then
    [[ -t 0 ]] && { do_log "FATAL ERGO_KEY_STDIN=1 wants the key piped or redirected, not typed: a terminal echoes it. Leave ERGO_KEY_STDIN unset to type it at the hidden prompt"; return 1; }
    key="$(spl_sek_parse)"; return 0
  fi
  [[ -t 0 ]] || { do_log "FATAL stdin is not a terminal: type the key at the prompt, or give ERGO_KEY_STDIN=1"; return 1; }
  IFS= read -r -s -p "Amazon Bedrock API key (not echoed; paste it only now that this prompt shows): " key; echo >&2
  key="$(spl_sek_parse <<<"$key")"
}

# spl_sek_parse: stdin -> the key: the value of the last <oc_key>= line
# (quotes stripped), else the first non-empty line; CR and blanks trimmed.
spl_sek_parse() {
  local line v="" first=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"; line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    if [[ "$line" =~ ^(export[[:space:]]+)?([A-Z][A-Z0-9_]*)=(.*)$ && "${BASH_REMATCH[2]}" == "$oc_key" ]]; then
      v="${BASH_REMATCH[3]}"; v="${v#[\"\']}"; v="${v%[\"\']}"
    elif [[ -z "$first" ]]; then first="$line"
    fi
  done
  printf '%s' "${v:-$first}"
}

# spl_sek_in_fleet_pane: 0 when this terminal is a tmux window named like an
# agent (the agent-id grammar, optional "<box tag>: " prefix). A tmux that
# cannot name its window counts as a fleet pane: refuse on doubt.
spl_sek_in_fleet_pane() {
  [[ -n "${TMUX:-}" ]] || return 1
  local w; w="$(tmux display-message -p '#W' 2>/dev/null)" || return 0
  [[ "$w" =~ ^([A-Za-z0-9][A-Za-z0-9._-]*:\ )?([acegmoqu]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+) ]]
}

# spl_sek_verify <writer output>: the path, modes, owner and stored length.
spl_sek_verify() {
  local out="$1" path mode dmode owner who len fails=0
  path="$(sed -n 's/^path //p' <<<"$out")"; mode="$(sed -n 's/^mode //p' <<<"$out")"
  dmode="$(sed -n 's/^dirmode //p' <<<"$out")"; owner="$(sed -n 's/^owner //p' <<<"$out")"
  who="$(sed -n 's/^user //p' <<<"$out")"; len="$(sed -n 's/^length //p' <<<"$out")"
  echo "verify path=${path:-MISSING} mode=${mode:-?} dir_mode=${dmode:-?} owner=${owner:-?} length=${len:-?}"
  [[ -n "$path" ]] || { do_log "FAIL no key file written"; fails=1; }
  [[ "$mode" == 600 ]] || { do_log "FAIL mode is ${mode:-?}, want 600"; fails=1; }
  [[ "$dmode" == 700 ]] || { do_log "FAIL dir mode is ${dmode:-?}, want 700"; fails=1; }
  [[ -n "$owner" && "$owner" == "$who" ]] || { do_log "FAIL owner is ${owner:-?}, want ${who:-?}"; fails=1; }
  (( fails == 0 )) || return 1
  do_log "OK \$$oc_key is in $path for $owner (length $len); test it: ./run -a do_smoke_ergo"
}

# The writer, run as the agent user in its own $HOME, the key on stdin, $1 the
# marker, $2 the var name. One line, temp file in the same dir, mv over the
# old one. It prints the facts and the stored length, never the key.
spl_sek_script() {
  cat <<'SCRIPT'
set +x; umask 077
IFS= read -r k || [ -n "$k" ] || { echo "result no-key-on-stdin"; exit 4; }
[ -n "$k" ] || { echo "result empty-key"; exit 4; }
f="$HOME/$1" d="$(dirname "$HOME/$1")"
mkdir -p "$d" && chmod 700 "$d" || { echo "result cannot-create-$d"; exit 1; }
if [ -L "$f" ]; then echo "result target-is-symlink"; exit 1; fi
t="$(mktemp "$f.XXXXXX")" || { echo "result no-temp-file"; exit 1; }
printf '%s=%s\n' "$2" "$k" >"$t" && chmod 600 "$t" && mv -f "$t" "$f" || { rm -f "$t"; echo "result write-failed"; exit 1; }
v="$(sed -n "s/^$2=//p" "$f" | tail -n1)"
echo "path $f"
echo "mode $(stat -c %a "$f")"
echo "dirmode $(stat -c %a "$d")"
echo "owner $(stat -c %U "$f")"
echo "user $(id -un)"
echo "length ${#v}"
SCRIPT
}
