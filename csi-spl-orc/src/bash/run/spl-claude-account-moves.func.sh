#!/bin/bash
#------------------------------------------------------------------------------
# @description Claude account moves (SPL-8389, spec 058 "Claude account
# @description moves"; owner HUM-10 t1 811203de msgs 2e1298b8, 176565ca: a
# @description setting for the whole cluster, on every box): Claude Code
# @description (2.1.346 and newer) asks "This session belongs to another
# @description account" when a session started under one login resumes under
# @description another, unless ~/.claude.json approvedAccountMoves holds that
# @description move. On this box, for the agent user (box.env
# @description SPOOL_AGENT_USER) AND the human UI user (box.env SPOOL_UI_USER,
# @description else the running user: the cron's, the box user; SPL-8473),
# @description each in its own ~/.claude.json: read knownAccounts, keep the
# @description accounts whose emailAddress is on the owner's trusted list (the
# @description private overlay's section claude_trusted_accounts, plus cnf
# @description env.box.auth_replicator.trusted_accounts, empty in this public
# @description repo), and UNION approvedAccountMoves with every directed pair
# @description of their "login:<account>:<org>" keys. Never removes an entry.
# @description A write holds Claude Code's own lock <file>.lock (SPL-8511),
# @description then a .bak, then a 0600 temp file mv'd over the file, as
# @description the file's own user (sudo -n -u for another user;
# @description src/bash/scripts/claude-account-moves.sh). A trusted account
# @description the user has not logged in with on this box is not in its
# @description knownAccounts and is reported by count (unseen=); Claude Code
# @description writes its uuid there at its first login, and the next run adds
# @description its pairs. No id is invented. Prints counts only, never an
# @description address, uuid or token. Run by the cron row claude-account-moves
# @description every 5 min, 2 min after the auth replicator's. Dry run unless
# @description DRY_RUN=0; DRY_RUN=cnf (the cron's) = 0 only when cnf
# @description env.box.claude_account_moves.apply is true. Exit 0 done, 1 a
# @description file failed, 2 a refusal (a bad parameter, no user named).
# @description CLAUDE_MOVES_REPORT=1 (SPL-8393) only reads, whatever DRY_RUN
# @description says: per user one line per trusted pair, held or missing, by
# @description account label (acct-<8 hex>), then its counts.
# @param CLAUDE_MOVES_REPORT (optional) - 1 = the read-only report of the held and the missing pairs; default 0
# @param DRY_RUN (optional) - 1 (default), 0, or cnf: 0 only when cnf env.box.claude_account_moves.apply is true
# @param CLAUDE_MOVES_USERS (optional) - comma list of OS users, default box.env SPOOL_AGENT_USER and SPOOL_UI_USER (unset: the running user)
# @param CLAUDE_MOVES_FILES (optional, tests) - comma list of .claude.json paths of the running user, in place of the users
# @param CLAUDE_MOVES_CNF (optional) - the cnf, default <checkout>/<org>-<app>-cnf/<org>-<app>/all.env.yaml
# @param SPL_PRIVATE_CNF (optional) - the private overlay, default ~/.gcp/.csi/csi-spl-private.yaml
# @example ./run -a do_spl_claude_account_moves
# @example CLAUDE_MOVES_REPORT=1 ./run -a do_spl_claude_account_moves
# @example DRY_RUN=0 ./run -a do_spl_claude_account_moves
#------------------------------------------------------------------------------
do_spl_claude_account_moves() {
  local dry="${DRY_RUN:-1}" cnf trusted t mode rc=0 one l added=0 n=0
  cnf="$(_cam_cnf)"
  if [[ "$dry" == cnf ]]; then
    [[ "$(yq -r '.env.box.claude_account_moves.apply // false' "$cnf" 2>/dev/null)" == true ]] && dry=0 || dry=1
  fi
  [[ "$dry" == 0 || "$dry" == 1 ]] || { _cam_say "FATAL DRY_RUN must be 0, 1 or cnf, got: '$dry'"; return 2; }
  [[ "${CLAUDE_MOVES_REPORT:-0}" =~ ^[01]$ ]] || { _cam_say "FATAL CLAUDE_MOVES_REPORT must be 0 or 1, got: '$CLAUDE_MOVES_REPORT'"; return 2; }
  mode=plan; ((dry == 0)) && mode=apply
  [[ "${CLAUDE_MOVES_REPORT:-0}" == 0 ]] || { mode=pairs; dry=report; }
  trusted="$(_cam_trusted "$cnf")" || { _cam_say "FATAL the private overlay's section claude_trusted_accounts does not read"; return 2; }
  t="$(_cam_count "$trusted")"
  ((t > 0)) || { _cam_say "skip: the trusted list is empty on this box (private overlay, section claude_trusted_accounts)"; return 0; }
  while IFS=$'\t' read -r u f; do
    [[ -n "$u" ]] || continue
    n=$((n + 1))
    one="$(_cam_one "$u" "$f" "$mode" <<<"$trusted")" || rc=1
    while IFS= read -r l; do _cam_say "user=$u $l"; done <<<"$one"
    [[ "$one" =~ (add|missing)=([0-9]+) ]] && added=$((added + BASH_REMATCH[2]))
    [[ "$one" =~ unseen=([1-9][0-9]*) ]] && _cam_say "unseen: ${BASH_REMATCH[1]} trusted account(s) never logged in here as $u; Claude Code records an account's uuid in knownAccounts at its first login on this box, the next run adds its pairs"
  done < <(_cam_targets)
  ((n > 0)) || { _cam_say "FATAL no user named: box.env SPOOL_AGENT_USER / SPOOL_UI_USER or CLAUDE_MOVES_USERS"; return 2; }
  _cam_say "files=$n trusted=$t add=$added dry=$dry rc=$rc"
  return "$rc"
}

# _cam_count <list>: the unique trusted addresses, as the helper counts them
# (trimmed, lowercased, one @, no space).
_cam_count() {
  tr -d '\r' <<<"$1" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' |
    grep -E '^[^@[:space:]]+@[^@[:space:]]+$' | sort -u | grep -c . || true
}

_cam_say() { printf 'claude-account-moves@%s: %s\n' "$(spl_box_key SPOOL_BOX_TAG 2>/dev/null || true)" "$*"; }

# _cam_cnf: the cnf all.env.yaml path.
_cam_cnf() {
  local oa
  [[ -n "${CLAUDE_MOVES_CNF:-}" ]] && { printf '%s' "$CLAUDE_MOVES_CNF"; return; }
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  printf '%s' "$PROJ_PATH/../$oa-cnf/$oa/all.env.yaml"
}

# _cam_trusted <cnf>: the trusted addresses, one a line (the cnf list, then
# the private overlay's section when the overlay is there). 1 = the overlay
# is there and its section does not read.
_cam_trusted() {
  local oa more=""
  yq -r '.env.box.auth_replicator.trusted_accounts // [] | .[]' "$1" 2>/dev/null || true
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  # shellcheck source=/dev/null
  declare -F spl_private_list_strict >/dev/null || source "$PROJ_PATH/../$oa-iac/lib/bash/funcs/spl-private-cnf.func.sh" || return 1
  if [[ -s "$(spl_private_cnf_path)" ]]; then
    more="$(spl_private_list_strict claude_trusted_accounts 2>/dev/null)" || return 1
  fi
  [[ -z "$more" ]] || printf '%s\n' "$more"
}

# _cam_targets: "<user>\t<.claude.json>" per target, each once.
_cam_targets() {
  local x u h seen=","
  if [[ -n "${CLAUDE_MOVES_FILES:-}" ]]; then
    tr ',' '\n' <<<"$CLAUDE_MOVES_FILES" | while read -r x; do [[ -n "$x" ]] && printf '%s\t%s\n' "$(id -un)" "$x"; done
    return
  fi
  for u in $(tr ',' ' ' <<<"${CLAUDE_MOVES_USERS:-$(spl_box_key SPOOL_AGENT_USER),$(_cam_ui_user)}"); do
    [[ "$seen" == *",$u,"* ]] && continue; seen+="$u,"
    [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { _cam_say "WARN '$u' is not a user name: skipped" >&2; continue; }
    h="$(getent passwd "$u" | cut -d: -f6)"
    [[ -n "$h" ]] || { _cam_say "WARN no user $u on this box: skipped" >&2; continue; }
    printf '%s\t%s\n' "$u" "$h/.claude.json"
  done
}

# _cam_ui_user: the human UI user: box.env SPOOL_UI_USER, else the running
# user (the cron's: the box user's crontab holds the row, SPL-8473); root is
# never a default (a WARN, none).
_cam_ui_user() {
  local u
  u="$(spl_box_key SPOOL_UI_USER)"
  [[ -n "$u" ]] || u="$(id -un)"
  [[ "$u" == root && -z "$(spl_box_key SPOOL_UI_USER)" ]] &&
    { _cam_say "WARN box.env names no SPOOL_UI_USER and this runs as root: the human UI user's .claude.json is not covered here" >&2; return 0; }
  printf '%s' "$u"
}

# _cam_one <user> <file> <plan|apply|pairs>: the helper, as <user>; stdin the
# trusted list. Prints its counts line (pairs: every line), or why not.
_cam_one() {
  local s="$PROJ_PATH/src/bash/scripts/claude-account-moves.sh" run=() out rc
  [[ "$1" == "$(id -un)" ]] || run=(sudo -n -u "$1" -H)
  out="$("${run[@]}" bash "$s" "$3" "$2" 2>&1)"; rc=$?
  case $rc in
    0) if [[ "$3" == pairs ]]; then printf '%s' "$out"; else tail -n 1 <<<"$out"; fi ;;
    3) printf 'no .claude.json (never ran claude here): nothing to do'; return 0 ;;
    *) printf 'FAILED (exit %s): %s' "$rc" "$(tail -n 1 <<<"$out" | cut -c1-200)"; return 1 ;;
  esac
}
