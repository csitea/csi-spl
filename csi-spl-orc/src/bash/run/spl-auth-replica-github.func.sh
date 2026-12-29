#!/bin/bash
#------------------------------------------------------------------------------
# @description The owner's GitHub token file $HOME/.github/.csi/crs kept the
# @description same on the owner's OWN machines (SPL-9953; the rules: spec 058
# @description auth-replicator.md section 2.9). Run by auth-replicator-cron.sh
# @description after the Claude part, whose result it never changes. Only the
# @description machines of cnf env.box.auth_replicator.github_token act, never
# @description one that is only trusted with the Claude login. The source seals
# @description its box user's token to the listed boxes; a listed box installs
# @description it for its box user and its agent user. A token is spread or
# @description installed only after GitHub accepted it, over an old one only for
# @description the same GitHub account. Prints no part of a token. Dry run
# @description unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) or 0
# @param AUTH_REPLICA_FORCE (optional) - 1 = run now, whatever every_min says
# @param AUTH_REPLICA_STATE_DIR (optional) - default <var app dir>/auth-replica
# @param AUTH_REPLICA_HUB_CMD (optional, tests) - stands in for the hub: gets `auth-replica <op> --kind github ...`
# @param AUTH_REPLICA_TMP (optional, tests) - the parent of the 0700 directory, default /dev/shm
# @example DRY_RUN=0 ./run -a do_spl_auth_replica_github
#------------------------------------------------------------------------------
do_spl_auth_replica_github() {
  local dry="${DRY_RUN:-1}" me src boxes="" d n st users role
  [[ "$dry" == 0 || "$dry" == 1 ]] || { _arg_say "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  me="$(_sbc_key SPOOL_DESK_BOX)"; [[ -n "$me" ]] || me="$(_sbc_key SPOOL_BOX_TAG)"
  src="$(_sbc_desk "$(spl_box_cnf env.box.auth_replicator.github_token.source 2>/dev/null)")"
  for d in $(spl_box_cnf env.box.auth_replicator.github_token.boxes 2>/dev/null); do
    n="$(_sbc_desk "$d")"; [[ -n "$n" && "$n" != "$src" ]] && boxes+="${boxes:+,}$n"
  done
  [[ -n "$me" && -n "$src" && -n "$boxes" ]] || { _arg_say "nothing to do: no source and boxes known here (cnf github_token)"; return 0; }
  if [[ "$me" == "$src" ]]; then role=source; elif [[ ",$boxes," == *",$me,"* ]]; then role=target
  else _arg_say "nothing to do: this machine is not named in cnf github_token"; return 0; fi
  st="$(spl_auth_replica_state_dir 2>&1)" && mkdir -p "$st" || { _arg_say "FATAL no state directory: $st"; return 1; }
  users="$(_arg_users)" || { _arg_say "FATAL the box user and the agent user are not known"; return 2; }
  exec 9>>"$st/github.lock" || return 1
  flock -n 9 || { _arg_say "skip: another run holds $st/github.lock"; return 0; }
  "_arg_$role" "$st" "$dry" "$src" "$boxes" "$users"
}

# The token file itself (_arg_read, _arg_ask, _arg_install): lib/bash/funcs/spl-auth-replica-github-file.func.sh
_arg_say() { echo "auth-replica-github: $*"; }

# _arg_users: "<box user> <agent user>", or the one name when they are the same.
_arg_users() {
  local a b
  a="$(spl_auth_replica_agent_user 2>/dev/null)" || return 1
  b="$(source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh" && export SPOOL_ENV_NO_BINS=1 && spool_env_resolve >/dev/null 2>&1 && printf '%s' "$SPOOL_BOX_USER")"
  [[ "$b" =~ ^[a-z_][a-z0-9_-]{0,31}$ && "$a" != root && "$b" != root ]] || return 1
  if [[ "$a" == "$b" ]]; then echo "$b"; else echo "$b $a"; fi
}

# _arg_tmp: a 0700 directory on tmpfs, or exit 1: a token never touches a disk on its way.
_arg_tmp() {
  local d; d="$(spl_auth_replica_tmpdir)" || return 1
  [[ "$(stat -f -c %T "$d")" == tmpfs ]] || { rm -rf -- "$d"; return 1; }
  echo "$d"
}

# _arg_via_tmp <token or ""> <spool args...>: the hub call with --dir on tmpfs,
# removed on every path; publish sends the token, fetch prints it.
_arg_via_tmp() (
  tok="$1"; shift
  d="$(_arg_tmp)" || { echo "no private directory on tmpfs" >&2; exit 1; }
  trap 'rm -rf -- "$d"' EXIT; trap 'exit 143' TERM INT HUP
  [[ -z "$tok" ]] || (umask 077; printf '%s\n' "$tok" >"$d/token") || exit 1
  out="$(spl_auth_replica_spool "$@" --kind github --dir "$d" 2>&1)" || { tail -n 1 <<<"$out" >&2; exit 1; }
  if [[ -z "$tok" ]]; then cat "$d/token"; else grep -m 1 '^{' <<<"$out"; fi
)

# _arg_recent <file> <sha>: 0 when <file> says <sha> was checked inside every_min.
_arg_recent() {
  local s="" at="" every; every="$(spl_auth_replica_cnf every_min 30)"
  read -r s at 2>/dev/null <"$1"
  [[ "${AUTH_REPLICA_FORCE:-0}" != 1 && "$s" == "$2" && "$at" =~ ^[0-9]+$ && "$every" =~ ^[1-9][0-9]*$ ]] && (($(date +%s) - at < every * 60))
}

_arg_source() {
  local st="$1" dry="$2" boxes="$4" users="$5" u f have tok id sha rcp want hub out rc=0
  u="${users%% *}"
  f="$(_arg_file "$u")" && have="$(_arg_read "$u" "$f")" || { _arg_say "FAILED $u: the token file cannot be read"; return 1; }
  tok="${have#* }"
  [[ "$have" != none && "$tok" != - ]] || { _arg_say "nothing to send: $u has no token here"; return 0; }
  sha="$(printf '%s' "$tok" | sha256sum | cut -c1-12)"
  _arg_recent "$st/github.published" "$sha" && { _arg_say "up to date"; return 0; }
  id="$(_arg_ask "$tok")"
  case "$id" in
    refused) _arg_say "REFUSED: GitHub does not accept the token of $u: sent to nobody"; return 1 ;;
    unknown) _arg_say "nothing changed: could not ask GitHub"; return 0 ;;
  esac
  ((dry)) || echo "$id" >"$st/github.account.$u"
  [[ "$users" == "$u" ]] || _arg_install "$st" "$dry" "${users#* }" "$tok" "$id" || rc=1
  rcp="$(spl_auth_replica_spool recipients --kind github 2>&1)" || { _arg_say "FAILED the hub read: $(tail -n 1 <<<"$rcp")"; return 1; }
  rcp="$(grep -m 1 '^{' <<<"$rcp")"
  want="$(jq -r --arg b "$boxes" '[.recipients[] | select(.box as $x | $b | split(",") | index($x)) | .recipient] | sort | join(",")' <<<"$rcp" 2>/dev/null)"
  hub="$(jq -r '(.sealed_to // []) | sort | join(",")' <<<"$rcp" 2>/dev/null)"
  [[ -n "$want" ]] || { _arg_say "nothing sent: no listed box holds a desk key yet"; return "$rc"; }
  if [[ "$want" != "$hub" || "$(cut -d' ' -f1 "$st/github.published" 2>/dev/null)" != "$sha" ]]; then
    ((dry == 0)) || { _arg_say "PLAN send the token to $boxes (DRY_RUN)"; return "$rc"; }
    out="$(_arg_via_tmp "$tok" publish --boxes "$boxes" --account "acct-$(printf '%s' "$id" | sha256sum | cut -c1-8)" \
      --expires-at "$(date -u -d '+1 year' +%FT%TZ)" 2>&1)" && [[ "$(jq -r .state <<<"$out" 2>/dev/null)" == published ]] ||
      { _arg_say "FAILED the send: $(tail -n 1 <<<"$out")"; return 1; }
    _arg_say "sent to $(jq -r '.sealed_to | join(",")' <<<"$out")"
  else _arg_say "up to date"; fi
  ((dry)) || echo "$sha $(date +%s)" >"$st/github.published"
  return "$rc"
}

_arg_target() {
  local st="$1" dry="$2" src="$3" u rcp by tok id rc=0
  _arg_recent "$st/github.last" fetched && { _arg_say "skip: fetched less than every_min ago"; return 0; }
  rcp="$(spl_auth_replica_spool recipients --kind github 2>&1)" || { _arg_say "FAILED the hub read: $(tail -n 1 <<<"$rcp")"; return 1; }
  by="$(grep -m 1 '^{' <<<"$rcp" | jq -r '.published_by // empty' 2>/dev/null)"
  [[ -n "$by" ]] || { _arg_say "nothing to fetch: the source has sent no token yet"; return 0; }
  [[ "$by" == "$src" ]] || { _arg_say "REFUSED: the stored copy is not from the source"; return 1; }
  tok="$(_arg_via_tmp "" fetch 2>&1)" || { _arg_say "nothing fetched: $(tail -n 1 <<<"$tok")"; return 1; }
  id="$(_arg_ask "$tok")"
  case "$id" in
    refused) _arg_say "REFUSED: GitHub does not accept the fetched token: nothing changed"; return 1 ;;
    unknown) _arg_say "nothing changed: could not ask GitHub"; return 0 ;;
  esac
  for u in $5; do _arg_install "$st" "$dry" "$u" "$tok" "$id" || rc=1; done
  ((dry || rc)) || echo "fetched $(date +%s)" >"$st/github.last"
  return "$rc"
}
