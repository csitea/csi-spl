#!/bin/bash
#------------------------------------------------------------------------------
# @description Run one `spool doctree` verb (spec 113, the Qto workspace
# @description documents) for a desk agent, without handing the caller the desk
# @description state. The doctree verbs need hub mode: a desk spool root with a
# @description pinned box key, SPOOL_HUB_URL and SPOOL_TENANT. The desk state
# @description dir is 0700 and holds keys/; an agent lane is never pointed at
# @description it nor given a key path (data rule). So, as do_spl_desk_reply
# @description does for replies, the agent names ENV / TENANT_ID / DESK_AGENT
# @description and the verb, and this action resolves the state dir and the
# @description hub from cnf itself and runs the INSTALLED spool binary
# @description (<state>/bin/spool, never a rebuild) as the box user that runs
# @description the action (the owner of the desk state: sudo -u <box user>).
# @description The hub sees the desk box (its role=cli token, rbac pure_agent).
# @description It prints only the verb's output; the desk state path is masked
# @description as <desk> in it and in any error, so no key, token or keys/
# @description path reaches the output.
# @description Refused, before any spool call:
# @description   - a DESK_AGENT with no seat in that desk's roster (its seat
# @description     dir under the desk spool, and the hub roster cache when the
# @description     desk has one)
# @description   - a verb outside the doctree list
# @description   - DOCTREE_IN outside the caller's worktree (APP_PATH), /tmp
# @description     or /var/spool-hub/dispatch, or inside the desk state
# @description   - a file flag (--file, --path) naming any file but
# @description     DOCTREE_IN, and --out (it would write as the box user)
# @description After create, head and read it prints the doc's openable WUI
# @description link on stderr as `link: <url>` (SPL-8522; stdout stays the
# @description verb's JSON): workspace tree <tenant WUI>/workspace/docs?doc=<id>&view=doc,
# @description repo tree <WUI>/docs/<md path> from the qto map (/docs/ opens a
# @description repository path, never an id). The host comes from the cnf
# @description (SPL_WUI_URL); none, or an unmapped repo doc: a WARN, no link.
# @description Post this link; never hand-build one.
# @description The writing verbs (create add edit move delete rename folder folder-delete move-node
# @description asset-put media-put tag-add tag-remove translation-add translation-set) are a dry run unless DRY_RUN=0; the reads
# @description (list nodes head read export asset-get tags translations) run as they are. A dry run still
# @description has the installed spool parse the verb's flags and arguments
# @description (`spool doctree --check`, no hub call) and fails on what it
# @description refuses, so a dry run passes only a command that can run (SPL-2545).
# @description An 8-hex short id (0d291303) as a positional or as the value of
# @description --item --parent --under --after --folder --topic is refused for
# @description every verb, dry run or not, no spool call: the hub resolves only
# @description the full uuid and answers a short one 404, which the parse-only
# @description --check never sees (SPL-5338). The tag of tag-add and tag-remove
# @description (`tag-add <doc> 20261227`) is text, not an id, and is not refused.
# @description A write with DRY_RUN=0 is also refused, no spool call, unless
# @description DESK_AGENT is the caller itself: AGENT_ID, else SPOOL_AGENT_ID /
# @description MCP_BOT_AGENT_ID, else the agent id of the tmux window $TMUX_PANE
# @description is in; no caller id is a refusal too (SPL-2078: lanes wrote prd
# @description Qto under c-001's seat). A lane with no seat of its own sends
# @description the DRY_RUN=0 command list to the orchestrator (spec 137
# @description unified-fs.md section 6).
# @param ENV (required) - dev or prd, or self (a self-hosted hub: do_spl_desk_cnf)
# @param TENANT_ID (required) - the tenant the desk is seated in
# @param DESK_AGENT (required) - the agent the verb runs for (a seat of the desk)
# @param DOCTREE_ARGS (required) - the verb and its flags, shell-quoted, e.g.
# @param   `create --title "Rebuild guide"` or `add <doc> --kind para`
# @param DOCTREE_IN (optional) - the one file the verb may read (a body, a
# @param   picture, a media-put file). When DOCTREE_ARGS names no --file / --path it is passed as
# @param   --path for `add --kind picture`, else as --file.
# @param DOCTREE_FS (optional) - the tree: workspace (default) or repo, the
# @param   repository docs (spec 137); the hub lets only the operator
# @param   workspace's agents and admins write repo
# @param QTO_MAP (optional) - the qto map a repo-tree link reads its md path
# @param   from; default <repo>/csi-spl-doc/doc/md/qto-docs.tsv
# @param DESK_BOX (optional) - default this machine's desk box (spl_desk_box_default)
# @param DRY_RUN (optional) - 1 (default) or 0; reads ignore it
# @param AGENT_ID (optional) - the caller's own id; a DRY_RUN=0 write needs it
# @param   to equal DESK_AGENT (else the id of the $TMUX_PANE window)
# @example ENV=prd TENANT_ID=t1 DESK_AGENT=a-177 DOCTREE_ARGS=list ./run -a do_spl_desk_doctree
# @example AGENT_ID=a-177 ENV=prd TENANT_ID=t1 DESK_AGENT=a-177 DOCTREE_ARGS='add 42 --kind para' DOCTREE_IN=/tmp/body.md DRY_RUN=0 ./run -a do_spl_desk_doctree
#------------------------------------------------------------------------------
do_spl_desk_doctree() {
  do_require_bin python3 yq || return 1
  do_spl_desk_cnf || return 1
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}"
  spl_desk_validate "$tenant" "$box" "$agent" || return 1
  local args=()
  _spl_desk_doctree_split args || return 1
  local verb="${args[0]}" fs="${DOCTREE_FS:-}"
  [[ "$fs" == "" || "$fs" == workspace || "$fs" == repo ]] ||
    { do_log "FATAL DOCTREE_FS is workspace or repo, not '$fs'"; return 1; }
  [[ " list nodes folder folder-delete move-node create head read add edit move delete rename export asset-put asset-get media-put tags tag-add tag-remove translations translation-add translation-set " == *" $verb "* ]] ||
    { do_log "FATAL '$verb' is not a doctree verb (list nodes folder folder-delete move-node create head read add edit move delete rename export asset-put asset-get media-put tags tag-add tag-remove translations translation-add translation-set)"; return 1; }
  local in=""
  _spl_desk_doctree_in in || return 1
  _spl_desk_doctree_file_flags args "$in" || return 1
  _spl_desk_doctree_full_ids args || return 1

  local d
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  _spl_desk_doctree_seated "$d" "$box" "$agent" "$tenant" || return 1

  local dry=0
  if [[ " create add edit move delete rename folder folder-delete move-node asset-put media-put tag-add tag-remove translation-add translation-set " == *" $verb "* ]]; then
    dry=1
    if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  fi
  SPL_SPOOL="$SPL_STATE_DIR/bin/spool"
  if (( dry )); then
    _spl_desk_doctree_check "$d" "$box" "$tenant" "$fs" args || return 1
    do_log "INFO DRY_RUN would: spool doctree ${args[*]} for $agent on $box in $tenant${fs:+ (fs=$fs)}"
    do_log "OK DRY_RUN nothing was written. Re-run with DRY_RUN=0 to run it."
    return 0
  fi
  if [[ " create add edit move delete rename folder folder-delete move-node asset-put media-put tag-add tag-remove translation-add translation-set " == *" $verb "* ]]; then
    _spl_desk_doctree_caller_ok "$agent" || return 1
  fi

  [[ -x "$SPL_SPOOL" ]] || { do_log "FATAL no installed spool binary for ENV=$ENV on this box: run do_spl_desk_up first"; return 1; }
  local out rc=0
  out="$(SPOOL_DOCTREE_FS="$fs" spl_desk_spool "$d" "$box" "$tenant" "$SPL_HUB_URL" -- doctree "${args[@]}" 2>&1)" || rc=$?
  # The desk state (and with it keys/) never reaches the caller, not even
  # inside an error message the binary built from SPOOL_KEYS_DIR.
  out="${out//"$d"/<desk>}"
  out="${out//"$SPL_STATE_DIR"/<state>}"
  if (( rc != 0 )); then
    do_log "FATAL spool doctree $verb for $agent on $box (exit $rc): $out"
    return 1
  fi
  printf '%s\n' "$out"
  [[ " create head read " != *" $verb "* ]] || _spl_desk_doctree_link "$verb" "$fs" "$tenant" "$out" "$(_spl_desk_doctree_first_pos args)"
}

# _spl_desk_doctree_first_pos <array name>: prints the verb's first positional
# argument (its doc id for head and read), skipping flags and their values the
# way _spl_desk_doctree_full_ids reads them (`--item <v>`, `--item=<v>`, a bare
# boolean, every arg after `--` a positional), so `read --item <i> <doc>` and
# `head -- <doc>` link <doc>, never `--item` or `--` (SPL-8522 R7 W1).
_spl_desk_doctree_first_pos() {
  local -n _dt_pos="$1"
  local i a f skip=0 ended=0
  local bools=" json dotted replace tight tight-end unnumbered "
  for ((i = 1; i < ${#_dt_pos[@]}; i++)); do
    a="${_dt_pos[$i]}"
    (( skip )) && { skip=0; continue; }
    if (( ! ended )) && [[ "$a" == -- ]]; then ended=1; continue; fi
    if (( ! ended )) && [[ "$a" == -* ]]; then
      f="${a#-}"; f="${f#-}"
      [[ "$f" == *=* || "$bools" == *" $f "* ]] || skip=1
      continue
    fi
    printf '%s' "$a"
    return 0
  done
}

# _spl_desk_doctree_link <verb> <fs> <tenant> <verb output> <first arg>: the
# doc's openable WUI link after create, head and read, on STDERR as
# `link: <url>` (stdout stays the verb's JSON: callers redirect it to a file).
# SPL-8522: agents hand-built /docs/<id> for a workspace doc, which the WUI
# answers "There is no such doc". The doc id is the create answer's "id", else
# the verb's doc argument. Workspace tree: <base>/workspace/docs?doc=<id>&view=doc,
# base the tenant's WUI host (_spl_desk_reply_link_base). Repo tree
# (DOCTREE_FS=repo): /docs/ opens a repository PATH, not an id, so the link is
# <env WUI>/docs/<md path> from the qto map (QTO_MAP, default
# <repo>/csi-spl-doc/doc/md/qto-docs.tsv). Both bases come from the cnf
# (do_spl_desk_cnf: SPL_WUI_URL), never a literal host. No base, no id or an
# unmapped repo doc: a WARN on stderr, never a guessed link.
_spl_desk_doctree_link() {
  local verb="$1" fs="$2" tenant="$3" out="$4" id="$5" base="${SPL_WUI_URL:-}" path map
  if [[ "$verb" == create ]]; then
    id="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("id") or "")' "$out" 2>/dev/null)" || id=""
  fi
  [[ "$id" =~ ^[0-9A-Za-z][0-9A-Za-z-]*$ ]] || { echo "WARN no doc id in the $verb answer: no link printed" >&2; return 0; }
  [[ -n "${base%/}" ]] || { echo "WARN the cnf gives no WUI host for ENV=${ENV:-}: no link printed for doc $id" >&2; return 0; }
  if [[ "$fs" == repo ]]; then
    map="${QTO_MAP:-${APP_PATH:-}/csi-spl-doc/doc/md/qto-docs.tsv}"
    path="$(awk -F'\t' -v id="$id" '$1 == id && $3 == "repo" { print $2; exit }' "$map" 2>/dev/null)"
    [[ -n "$path" ]] ||
      { echo "WARN repo doc $id has no row in the qto map ($map): /docs/ opens a repository path, so no link until do_spl_doctree_export_md maps it" >&2; return 0; }
    echo "link: ${base%/}/docs/$path" >&2
    return 0
  fi
  declare -F _spl_desk_reply_link_base >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/spl-desk-reply.func.sh"
  base="$(_spl_desk_reply_link_base "$tenant")"
  echo "link: ${base%/}/workspace/docs?doc=$id&view=doc" >&2
}

# _spl_desk_doctree_check <state dir> <box> <tenant> <fs> <array name>: the
# dry run's parse-only call, `spool doctree --check <verb> ...` (SPL-2545): the
# installed spool parses the verb's flags and arguments as the real run would,
# then stops before the hub. 1 with the FATAL (desk state masked) when it
# refuses them. 0 with a WARN when it cannot check: no installed binary, or
# one older than --check, which refuses --check as a verb and so writes nothing.
_spl_desk_doctree_check() {
  local d="$1" box="$2" tenant="$3" fs="$4" out rc=0
  local -n _dt_c="$5"
  [[ -x "$SPL_SPOOL" ]] ||
    { do_log "WARN no installed spool binary for ENV=$ENV on this box: the flags were not checked"; return 0; }
  out="$(SPOOL_DOCTREE_FS="$fs" spl_desk_spool "$d" "$box" "$tenant" "$SPL_HUB_URL" -- doctree --check "${_dt_c[@]}" 2>&1 </dev/null)" || rc=$?
  out="${out//"$d"/<desk>}"
  out="${out//"$SPL_STATE_DIR"/<state>}"
  (( rc == 0 )) && return 0
  if [[ "$out" == *'unknown doctree verb "--check"'* ]]; then
    do_log "WARN the installed spool predates --check: the flags were not checked (do_spl_desk_up installs a newer one)"
    return 0
  fi
  do_log "FATAL DRY_RUN: spool doctree ${_dt_c[0]} refuses these arguments, so DRY_RUN=0 would fail too (exit $rc): $out"
  return 1
}

# _spl_desk_args_split <array name> <env var> <usage hint>: split the named
# env var shell-style (quotes kept, nothing expanded or run) into the named
# array. 1 with the FATAL when it is empty or does not parse.
_spl_desk_args_split() {
  local -n _da_out="$1"
  local var="$2" hint="$3" raw="${!2:-}"
  local split='import shlex,sys; sys.stdout.write("".join(w + "\0" for w in shlex.split(sys.argv[1])))'
  [[ -n "${raw//[[:space:]]/}" ]] || { do_log "FATAL $var must carry $hint"; return 1; }
  python3 -c "$split" "$raw" >/dev/null 2>&1 ||
    { do_log "FATAL $var does not parse (an unbalanced quote?): $raw"; return 1; }
  mapfile -d '' -t _da_out < <(python3 -c "$split" "$raw")
  (( ${#_da_out[@]} > 0 )) || { do_log "FATAL $var is empty"; return 1; }
}

# _spl_desk_doctree_split <array name>: DOCTREE_ARGS split shell-style into the named array.
_spl_desk_doctree_split() {
  _spl_desk_args_split "$1" DOCTREE_ARGS "the doctree verb and its flags, e.g. DOCTREE_ARGS=list"
}

# _spl_desk_in_file <var name> <env var> [required msg]: resolve the named
# input file env var (symlinks followed) into the named var; empty returns 0
# unless required_msg is given (FATAL + rc 1). Refused: not a readable regular
# file, inside the desk state, or outside APP_PATH, /tmp and /var/spool-hub/dispatch.
_spl_desk_in_file() {
  local -n _di_out="$1"
  local var="$2" req="${3:-}" raw="${!2:-}" real root ok=0
  _di_out=""
  if [[ -z "$raw" ]]; then
    [[ -z "$req" ]] && return 0
    do_log "FATAL $req"; return 1
  fi
  real="$(realpath -e -- "$raw" 2>/dev/null)" || real=""
  if [[ ! -f "$real" || ! -r "$real" ]]; then
    do_log "FATAL $var is not a readable file: $raw"; return 1
  fi
  if [[ "$real" == "$(realpath -m -- "$SPL_STATE_DIR")/"* ]]; then
    do_log "FATAL $var lies in the desk state, which never leaves this action"; return 1
  fi
  for root in "${APP_PATH:-}" /tmp /var/spool-hub/dispatch; do
    [[ -n "$root" ]] || continue
    root="$(realpath -m -- "$root")"
    [[ "$real" == "$root/"* ]] && { ok=1; break; }
  done
  (( ok )) || { do_log "FATAL $var must lie in the caller's worktree (${APP_PATH:-unset}), /tmp or /var/spool-hub/dispatch: $raw"; return 1; }
  _di_out="$real"
}

# _spl_desk_doctree_in <var name>: DOCTREE_IN resolved (symlinks followed) into the named var.
_spl_desk_doctree_in() {
  _spl_desk_in_file "$1" DOCTREE_IN
}

# _spl_desk_doctree_file_flags <array name> <in>: the file flags of the verb.
# --file / --path may name only DOCTREE_IN (the action runs as the box user,
# which can read the desk keys); --out is refused (it writes as that user).
# DOCTREE_IN given and not named: appended as --path for a picture, else
# --file. The named array is rewritten with DOCTREE_IN's resolved path.
_spl_desk_doctree_file_flags() {
  local -n _dt_a="$1"
  local in="$2" i a named=0 pic=0 next=""
  for ((i = 0; i < ${#_dt_a[@]}; i++)); do
    a="${_dt_a[$i]}"
    if [[ -n "$next" ]]; then
      [[ "$next" == kind && "$a" == picture ]] && pic=1
      if [[ "$next" == file ]]; then
        _spl_desk_doctree_is_in "$a" "$in" || return 1
        _dt_a[i]="$in"; named=1
      fi
      next=""; continue
    fi
    case "$a" in
      -out|--out|-out=*|--out=*)
        do_log "FATAL --out is refused: export prints to stdout here"; return 1 ;;
      -file|--file|-path|--path) next="file" ;;
      -file=*|--file=*|-path=*|--path=*)
        _spl_desk_doctree_is_in "${a#*=}" "$in" || return 1
        _dt_a[i]="${a%%=*}=$in"; named=1 ;;
      -kind|--kind) next="kind" ;;
      -kind=picture|--kind=picture) pic=1 ;;
    esac
  done
  [[ "$next" != file ]] || { do_log "FATAL a --file / --path in DOCTREE_ARGS has no value"; return 1; }
  if [[ -n "$in" ]] && (( ! named )); then
    if (( pic )); then _dt_a+=(--path "$in"); else _dt_a+=(--file "$in"); fi
  fi
  return 0
}

# _spl_desk_doctree_full_ids <array name>: 1 with one FATAL naming every 8-hex
# short id in the verb's ids (SPL-5338): its positionals and the values of the
# id flags. The doc and item ids are uuid columns (rdb 0157) and the hub looks
# them up as given, so a short id is a 404 on the live run while `--check`,
# which makes no hub call, passed it. The values of the other flags (--title,
# --value, --rev ...) are text or numbers and stay unchecked. Every arg after
# a bare `--` is a positional. The second positional of tag-add and tag-remove
# is a tag, which may be 8 hex digits (20261227): text, unchecked.
_spl_desk_doctree_full_ids() {
  local -n _dt_ids="$1"
  local i a f short=() next="" ended=0 pos=0
  local ids=" item parent under after folder topic " bools=" json dotted replace tight tight-end unnumbered "
  for ((i = 1; i < ${#_dt_ids[@]}; i++)); do
    a="${_dt_ids[$i]}"
    if [[ -n "$next" ]]; then
      [[ "$next" == id && "$a" =~ ^[0-9a-fA-F]{8}$ ]] && short+=("$a")
      next=""; continue
    fi
    if (( ! ended )) && [[ "$a" == -- ]]; then ended=1; continue; fi
    if (( ! ended )) && [[ "$a" == -* ]]; then
      f="${a#-}"; f="${f#-}"
      if [[ "$f" == *=* ]]; then
        [[ "$ids" == *" ${f%%=*} "* && "${f#*=}" =~ ^[0-9a-fA-F]{8}$ ]] && short+=("${f#*=}")
      elif [[ "$ids" == *" $f "* ]]; then next=id
      elif [[ "$bools" != *" $f "* ]]; then next=value
      fi
      continue
    fi
    pos=$((pos + 1))
    [[ "${_dt_ids[0]}" == tag-* ]] && (( pos == 2 )) && continue
    [[ "$a" =~ ^[0-9a-fA-F]{8}$ ]] && short+=("$a")
  done
  (( ${#short[@]} == 0 )) && return 0
  do_log "FATAL short id(s) ${short[*]}: the hub resolves only the full uuid (${short[0]}-xxxx-xxxx-xxxx-xxxxxxxxxxxx) and refuses a short one (404 for a doc or item, 400 for a topic), so this would fail live; take the full ids from DOCTREE_ARGS='list' or 'read <doc>'"
  return 1
}

# _spl_desk_doctree_is_in <value> <in>: 0 when a file flag's value is
# DOCTREE_IN (the same file once resolved); else the FATAL.
_spl_desk_doctree_is_in() {
  [[ -n "$2" && "$(realpath -m -- "$1" 2>/dev/null)" == "$2" ]] && return 0
  do_log "FATAL a --file / --path in DOCTREE_ARGS may only name DOCTREE_IN; pass the file as DOCTREE_IN (the refused path is not echoed: it may point into the desk state)"
  return 1
}

# _spl_desk_doctree_seated <state dir> <box> <agent> <tenant>: 0 when the agent
# has a seat in the desk: its seat dir under the desk spool (do_spl_desk_up
# makes it) and, when the sidecar keeps a hub roster cache, a place in it under
# this box. The FATAL names neither the state dir nor its path.
_spl_desk_doctree_seated() {
  local d="$1" box="$2" agent="$3" tenant="$4"
  local roster="$d/spool/.hub/roster.json"
  [[ -d "$d/spool/$agent" ]] ||
    { do_log "FATAL $agent has no seat in the $box desk of $tenant (ENV=$ENV): do_spl_desk_up seats one, and this action runs as the desk's box user"; return 1; }
  [[ -r "$roster" ]] || return 0
  python3 -c 'import json,sys; sys.exit(0 if sys.argv[3] in (json.load(open(sys.argv[1])).get(sys.argv[2]) or []) else 1)' \
    "$roster" "$box" "$agent" 2>/dev/null ||
    { do_log "FATAL $agent is not in the hub roster of the $box desk of $tenant (ENV=$ENV)"; return 1; }
}

# _spl_desk_doctree_caller <var name>: the caller's own agent id into the named
# var, empty when none resolves: AGENT_ID, else SPOOL_AGENT_ID /
# MCP_BOT_AGENT_ID (the session env, as kill-your-self-report.sh reads it),
# else the id heading the name of the tmux window $TMUX_PANE is in. Only
# TMUX_PANE: a CLE_TMUX_PANE inherited from a parent session names THAT
# session's pane, and a sudo hop strips both.
_spl_desk_doctree_caller() {
  local -n _dt_who="$1"
  local w
  _dt_who="${AGENT_ID:-${SPOOL_AGENT_ID:-${MCP_BOT_AGENT_ID:-}}}"
  [[ -n "$_dt_who" || -z "${TMUX_PANE:-}" ]] && return 0
  w="$(tmux display-message -p -t "$TMUX_PANE" '#{window_name}' 2>/dev/null)" || return 0
  declare -F an_strip >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/agent-state.inc.sh"
  _dt_who="$(an_strip "$w" | grep -oE "^${SPOOL_AGENT_ID_RX}" || true)"
}

# _spl_desk_doctree_caller_ok <desk agent>: 0 when the desk agent is the
# caller (SPL-2078), else the FATAL that says what to do instead. Run only
# before a real write: reads and dry runs stay open to anyone, so a lane can
# still prepare the exact command list.
_spl_desk_doctree_caller_ok() {
  local agent="$1" who=""
  _spl_desk_doctree_caller who
  [[ -n "$who" && "$who" == "$agent" ]] && return 0
  do_log "FATAL DESK_AGENT=$agent is not you (${who:-no caller id: set AGENT_ID}): a lane without its own desk seat sends the DRY_RUN=0 command list to the orchestrator, who runs it as its own seat (csi-spl-doc/specs/137-qto-only-doc-editor/unified-fs.md section 6)"
  return 1
}
