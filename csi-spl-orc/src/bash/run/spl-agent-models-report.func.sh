#!/bin/bash
#------------------------------------------------------------------------------
# @description Send this box's live model lists to the hub, so the Split
# @description page's default-model dropdowns offer them (spec 184 7.1.5 and
# @description 7.1.6, SPL-7284). Per vendor: spool_agent_models reads the list
# @description (no paid call; as the agent user, SPOOL_AGENT_USER of box.env,
# @description through `sudo -n -u` when it is not the running user), then
# @description spool_agent_models_report sends the box's PUT on its own upload
# @description token. qwen has no list source (exit 4): SKIP.
# @description The hub settings are the token burn's push.env
# @description (do_spl_token_burn_push_env): SPOOL_HUB_URL, SPOOL_BOX_ID,
# @description SPOOL_TENANT, the desk's spool root, keys and spool binary.
# @description The token burn cron (every minute, on every box) runs it when
# @description spl_agent_models_report_due says so: no report in a day, a CLI
# @description changed (an update), or an hour after a failed report.
# @description Dry run unless DRY_RUN=0 (prints the lists, sends nothing).
# @param DRY_RUN (optional) - 1 (default) or 0
# @param AGENT_MODELS_REPORT_VENDORS (optional) - default claude grok mistral agy qwen codex
# @param TOKEN_BURN_STATE_DIR (optional) - holds push.env and the report's
# @param   stamp, default <SPL_VAR_APP_DIR>/token-burn
# @param SPOOL_AGENT_USER (optional) - whose CLIs are read, default box.env's, else the running user
# @example ./run -a do_spl_agent_models_report
# @example DRY_RUN=0 ./run -a do_spl_agent_models_report
#------------------------------------------------------------------------------
# shellcheck source=spl-token-burn-collect.func.sh
declare -F spl_token_burn_state_dir >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-token-burn-collect.func.sh"

# _agent_models_report_init: the agent-models library and the due ages, at
# the first call (top level holds functions only: ./run keeps the file lazy).
# A sent report is good for a day; a failed one is tried again after an hour.
_agent_models_report_init() {
  [[ -n "${SPOOL_AGENT_MODELS_LIB:-}" ]] ||
    SPOOL_AGENT_MODELS_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib" && pwd)/agent-models.inc.sh"
  # shellcheck source=../features/spawn-agents/lib/agent-models.inc.sh
  declare -F spool_agent_models >/dev/null || source "$SPOOL_AGENT_MODELS_LIB" || return 1
  AGENT_MODELS_REPORT_MAX_AGE_S="${AGENT_MODELS_REPORT_MAX_AGE_S:-86400}"
  AGENT_MODELS_REPORT_RETRY_S="${AGENT_MODELS_REPORT_RETRY_S:-3600}"
}

do_spl_agent_models_report() {
  local dry="${DRY_RUN:-1}" dir v k val out err rc cli fp status=ok
  local vendors="${AGENT_MODELS_REPORT_VENDORS:-claude grok mistral agy qwen codex}"
  local -a hub=()
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  _agent_models_report_init || return 1
  spl_token_burn_state_dir dir || return 1
  [[ -s "$dir/push.env" ]] || { do_log "FATAL no $dir/push.env yet: ./run -a do_spl_token_burn_push_env"; return 1; }
  while IFS='=' read -r k val; do
    [[ "$k" =~ ^(SPOOL_ROOT|SPOOL_KEYS_DIR|SPOOL_BOX_ID|SPOOL_HUB_URL|SPOOL_TENANT|SPL_SPOOL)$ ]] && hub+=("$k=$val")
  done <"$dir/push.env"
  fp="$(_agent_models_report_fp)"
  # a fail stamp before sending: a run killed mid-way (the cron's timeout on
  # a hung hub) still backs off an hour; the end overwrites it
  [[ "$dry" == 0 ]] && _agent_models_report_stamp "$dir" fail "$fp"
  err="$(mktemp)" || return 1
  for v in $vendors; do
    out="$(_agent_models_report_read "$v" 2>"$err")"; rc=$?
    if [[ "$rc" == 4 ]]; then echo "SKIP $v: no list source (exit 4)"; continue; fi
    [[ "$rc" == 0 ]] || { echo "FAIL $v: read exit $rc"; status=fail; continue; }
    cli="$(sed -n '/^cli=/{s/^cli=//p;q}' "$err")"
    if [[ "$dry" == 1 ]]; then
      echo "PLAN $v cli=$cli: $(grep -c . <<<"$out") model(s): $(tr '\n' ' ' <<<"$out")"; continue
    fi
    _agent_models_report_send "$v" "$cli" "${hub[@]}" <<<"$out"; rc=$?
    case "$rc" in
      0) echo "OK $v cli=$cli: $(grep -c . <<<"$out") model(s) sent" ;;
      3) echo "FAIL $v: report off (exit 3: no hub env, or the hub has no reading route)"; status=fail ;;
      126) echo "FAIL $v: $(id -un) cannot read the desk's keys or run its spool binary (push.env; owner $(_agent_models_report_desk_user "${hub[@]}")): run the action as that user"; status=fail ;;
      *) echo "FAIL $v: report exit $rc (the hub refused or did not answer)"; status=fail ;;
    esac
  done
  rm -f "$err"
  [[ "$dry" == 1 ]] && { do_log "OK dry run, nothing sent (DRY_RUN=0 sends)"; return 0; }
  _agent_models_report_stamp "$dir" "$status" "$fp"
  [[ "$status" == ok ]] && { do_log "OK agent model readings reported"; return 0; }
  do_log "FAIL agent model readings: a vendor failed (named above)"; return 1
}

# _agent_models_report_desk_user <KEY=VAL>... -> the owner of push.env's
# SPOOL_KEYS_DIR: the desk user whose upload token the report sends on
_agent_models_report_desk_user() {
  local kv keys=""
  for kv in "$@"; do [[ "$kv" == SPOOL_KEYS_DIR=* ]] && keys="${kv#*=}"; done
  stat -c %U "$keys" 2>/dev/null || echo '?'
}

# _agent_models_report_send <vendor> <cli> <KEY=VAL>... (models on stdin):
# spool_agent_models_report with push.env's hub settings. The desk's keys and
# spool binary live in the desk user's 0700 home (SPL-7447: a by-hand run as
# another user got exit 126 from env, read as "the hub refused"): when the
# running user cannot read them, the send runs as the keys dir's owner
# through sudo -n; when that is not possible either, exit 126.
_agent_models_report_send() {
  local v="$1" cli="$2" kv keys="" bin="" u
  shift 2
  for kv in "$@"; do
    case "$kv" in SPOOL_KEYS_DIR=*) keys="${kv#*=}" ;; SPL_SPOOL=*) bin="${kv#*=}" ;; esac
  done
  local -a as=()
  if ! { [[ -r "$keys" && -x "$keys" ]] && [[ -z "$bin" || -x "$bin" ]]; }; then
    u="$(_agent_models_report_desk_user "$@")"
    [[ "$u" != '?' && "$u" != "$(id -un)" ]] && sudo -n -u "$u" true 2>/dev/null || return 126
    as=(sudo -n -u "$u")
  fi
  # the report reads the hub env and SPOOL_BIN; push.env names the binary SPL_SPOOL
  "${as[@]}" env "$@" bash -c 'export SPOOL_BIN="$SPL_SPOOL"; source "$1"; spool_agent_models_report "$2" "$3"' \
    _ "$SPOOL_AGENT_MODELS_LIB" "$v" "$cli"
}

# _agent_models_report_stamp <state dir> <ok|fail> <fingerprint>: the stamp
# the due check reads, written whole (tmp + mv)
_agent_models_report_stamp() {
  printf '%s\t%s\t%s\n' "$(date +%s)" "$2" "$3" >"$1/agent-models.stamp.$$" &&
    mv -f "$1/agent-models.stamp.$$" "$1/agent-models.stamp"
}

# spl_agent_models_report_due <state dir>: exit 0 when a report is due: no
# stamp, a CLI changed since the last one, the last sent is a day old, or the
# last failed an hour ago. A few stat calls, no ./run: the cron asks every
# minute.
spl_agent_models_report_due() {
  local stamp="$1/agent-models.stamp" at status fp age
  _agent_models_report_init || return 0
  [[ -s "$stamp" ]] || return 0
  IFS=$'\t' read -r at status fp <"$stamp"
  [[ "$at" =~ ^[0-9]+$ ]] || return 0
  [[ "$fp" == "$(_agent_models_report_fp)" ]] || return 0
  age=$(($(date +%s) - at))
  ((age >= AGENT_MODELS_REPORT_MAX_AGE_S)) && return 0
  [[ "$status" != ok ]] && ((age >= AGENT_MODELS_REPORT_RETRY_S)) && return 0
  return 1
}

# _agent_models_report_user -> the agent user whose CLIs are read: the
# environment, else box.env (spl_box_key), else the running user. It loads
# spl_box_key itself: the cron's due check and ./run's stamp must name the
# same user, or the fingerprints never match and the report is due every
# minute (R7 W1: the cron runs as another user than box.env's).
_agent_models_report_user() {
  local u="${SPOOL_AGENT_USER:-}"
  if [[ -z "$u" ]]; then
    # shellcheck source=../../../lib/bash/funcs/spl-cloud-cnf.func.sh
    declare -F spl_box_key >/dev/null ||
      source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-cloud-cnf.func.sh"
    u="$(spl_box_key SPOOL_AGENT_USER)"
  fi
  printf '%s' "${u:-$(id -un)}"
}

# _agent_models_report_home -> the agent user's home (SPOOL_AGENT_HOME wins)
_agent_models_report_home() {
  local h="${SPOOL_AGENT_HOME:-}"
  [[ -n "$h" ]] || h="$(getent passwd "$(_agent_models_report_user)" 2>/dev/null | cut -d: -f6)"
  printf '%s' "${h:-$HOME}"
}

# _agent_models_report_fp -> one line that changes when a CLI is updated: per
# CLI its resolved binary and mtime, the hash of the model ids in grok's and
# codex's caches and the mtime of mistral's config (an unreadable one reads as empty, the
# same every minute). Grok's cache by its ids, never its mtime: grok rewrites
# it (fetched_at) at every start, so its mtime made the report due every
# 2-4 minutes on a box with grok seats (SPL-7447). Codex rewrites its cache
# (fetched_at, etag) the same way, so it too counts by its listed ids.
_agent_models_report_fp() {
  local home c b
  _agent_models_report_init || return 1
  home="$(_agent_models_report_home)"
  for c in CLAUDE_BIN:claude GROK_BIN:grok MISTRAL_BIN:vibe AGY_BIN:agy CODEX_BIN:codex; do
    b="$(SPOOL_AGENT_HOME="$home" _agent_models_bin "${c%%:*}" "${c#*:}")" && b="$(readlink -f "$(command -v "$b")")"
    printf '%s@%s ' "$b" "$(stat -c %Y "$b" 2>/dev/null)"
  done
  printf 'grok-ids@%s ' "$(jq -r '.models | if type == "object" then keys[] else empty end' \
    "$home/.grok/models_cache.json" 2>/dev/null | md5sum | cut -c1-12)"
  printf 'codex-ids@%s ' "$(jq -r '.models | if type == "array" then .[] | select(.visibility? == "list") | .slug | strings else empty end' \
    "$home/.codex/models_cache.json" 2>/dev/null | md5sum | cut -c1-12)"
  stat -c %Y "$home/.vibe/config.toml" 2>/dev/null | tr '\n' ' '
}

# _agent_models_report_read <vendor>: spool_agent_models as the agent user
# (its CLIs and their files may be readable by it alone); as the running user
# when that is the agent user or sudo -n cannot switch.
_agent_models_report_read() {
  local u
  u="$(_agent_models_report_user)"
  if [[ "$u" != "$(id -un)" ]] && sudo -n -u "$u" true 2>/dev/null; then
    sudo -n -u "$u" env PATH="$PATH" SPOOL_AGENT_USER="$u" \
      bash -c 'source "$1"; spool_agent_models "$2"' _ "$SPOOL_AGENT_MODELS_LIB" "$1"
    return
  fi
  SPOOL_AGENT_HOME="$(_agent_models_report_home)" spool_agent_models "$1"
}
