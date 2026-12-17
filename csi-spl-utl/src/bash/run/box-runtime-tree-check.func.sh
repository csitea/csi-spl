#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The box's runtime trees (SPL-8366, spec 146): every repo tree a
# @description runtime job of this box runs from, read-only. A tree is in use
# @description when a crontab line of a box user names a path in it
# @description (<tree>/<app>-<module>/...) or a live process of that user has
# @description SPOOL_NOTIFY_CMD in it (a hub-run, a seat). Each tree gets one
# @description verdict against the reference ref (origin/master of the checkout
# @description this action runs from, which the box keeps fetched):
# @description   runtime stale <tree> behind=<n> age=<h>h head=<sha> used-by=<..>
# @description       more than RUNTIME_TREE_MAX_BEHIND commits behind, or
# @description       behind at all and its HEAD more than RUNTIME_TREE_MAX_AGE_H
# @description       hours older than the reference (a frozen copy)
# @description   runtime lane-tree <tree> used-by=<..>   a lane worktree
# @description       (<repo>-wt/<id>): it goes when its lane ends; a seat in
# @description       its OWN worktree (<id> = its SPOOL_AGENT_ID) is not flagged
# @description   runtime unknown <tree> ...   HEAD and the reference share no
# @description       object, so the gap cannot be counted
# @description   runtime missing <tree> ...   the path is gone
# @description and `runtime ok <tree> behind=<n> ...` for the others. A user
# @description whose crontab or processes cannot be read gets one
# @description `runtime unread <what>` line: not measured, not a finding.
# @description Last line: runtime-tree <OK|STALE> trees=<n> findings=<n> unread=<n>.
# @description Exit 0 OK, 3 a finding, 2 no reference ref. The daily box OS
# @description check (do_box_os_daily_check, row rel-box-os) runs it.
# @param RUNTIME_TREE_USERS (optional) - space/comma list, default the running
# @param   user plus SPOOL_AGENT_USER and SPOOL_DESK_USER of box.env
# @param RUNTIME_TREE_REF_REPO (optional) - the reference checkout, default this one
# @param RUNTIME_TREE_REF (optional) - the reference ref, default origin/master
# @param RUNTIME_TREE_MAX_BEHIND (optional) - commits, default 100
# @param RUNTIME_TREE_MAX_AGE_H (optional) - hours, default 24
# @param RUNTIME_TREE_CRONTAB_CMD (optional) - default crontab (`-l`, `-u <user> -l`)
# @param RUNTIME_TREE_SUDO (optional) - prefix to read another user, default "sudo -n"
# @param RUNTIME_TREE_PROC (optional) - the proc root, default /proc
# @example ./run -a do_box_runtime_tree_check
# @example RUNTIME_TREE_MAX_BEHIND=20 ./run -a do_box_runtime_tree_check
#------------------------------------------------------------------------------
type do_log &>/dev/null || do_log() { echo "$*"; }

do_box_runtime_tree_check() {
  local here app ref_repo ref ref_sha ref_t tree n_find=0 n_unread=0 u state=OK
  local -A uses=()
  local -a out=()
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
  app="$(basename "$here")"; app="${app%-utl}"
  ref_repo="${RUNTIME_TREE_REF_REPO:-$(dirname "$here")}" ref="${RUNTIME_TREE_REF:-origin/master}"
  ref_sha="$(git -C "$ref_repo" rev-parse -q --verify "$ref^{commit}" 2>/dev/null)" ||
    { do_log "FATAL runtime-tree: no $ref in $ref_repo"; return 2; }
  ref_t="$(git -C "$ref_repo" log -1 --format=%ct "$ref_sha")"
  for u in $(rt_users); do
    rt_from_crontab "$u"
    rt_from_procs "$u"
  done
  while IFS= read -r tree; do
    [[ -n "$tree" ]] && out+=("$(rt_judge "$tree" "${uses[$tree]}")")
  done < <(printf '%s\n' "${!uses[@]}" | sort)
  printf '%s\n' "${out[@]}"
  n_find="$(printf '%s\n' "${out[@]}" | grep -cE '^runtime (stale|lane-tree|unknown|missing) ')"
  ((n_find)) && state=STALE
  printf 'runtime-tree %s trees=%s findings=%s unread=%s\n' "$state" "${#uses[@]}" "$n_find" "$n_unread"
  ((n_find)) && return 3
  return 0
}

# rt_users - the users whose crontabs and processes are read, one per line
rt_users() {
  local raw="${RUNTIME_TREE_USERS:-}" k
  if [[ -z "$raw" ]]; then
    raw="$(id -un)"
    declare -F spl_box_key >/dev/null ||
      source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh"
    for k in SPOOL_AGENT_USER SPOOL_DESK_USER; do raw+=" $(spl_box_key "$k" 2>/dev/null)"; done
  fi
  printf '%s\n' ${raw//,/ } | awk 'NF && !seen[$0]++'
}

# rt_as <user> <cmd...> - the command as that user: itself, or behind RUNTIME_TREE_SUDO
rt_as() {
  local u="$1"; shift
  if [[ "$u" == "$(id -un)" ]]; then "$@"; else ${RUNTIME_TREE_SUDO-sudo -n} -u "$u" "$@"; fi
}

# rt_tree_of <path> - the repo tree a path lies in: the part before /<app>-<module>/
rt_tree_of() {
  local re="^(/[^[:space:]'\"]*)/${app}-[a-z]{3}/"
  [[ "$1" =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
}

# rt_use <tree> <source> - records a use of a tree (caller's uses)
rt_use() {
  local t="${1%/}"
  [[ -n "$t" ]] || return 0
  case ",${uses[$t]:-}," in *",$2,"*) return 0 ;; esac
  uses[$t]="${uses[$t]:+${uses[$t]},}$2"
}

# rt_from_crontab <user> - every active line of the user's crontab: each path
# in a tree is a use, named cron:<user>:<the line's trailing # tag or its number>
rt_from_crontab() {
  local u="$1" tab line n=0 src p cmd="${RUNTIME_TREE_CRONTAB_CMD:-crontab}"
  if [[ "$u" == "$(id -un)" ]]; then tab="$($cmd -l 2>&1)"
  else tab="$(${RUNTIME_TREE_SUDO-sudo -n} $cmd -u "$u" -l 2>&1)"; fi
  if [[ $? != 0 ]]; then
    [[ "$tab" == *"no crontab for"* ]] && return 0
    out+=("runtime unread cron:$u (${tab%%$'\n'*})"); n_unread=$((n_unread + 1)); return 0
  fi
  while IFS= read -r line; do
    n=$((n + 1))
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    src="cron:$u:$n"; [[ "$line" =~ \#\ ([^[:space:]]+)$ ]] && src="cron:$u:${BASH_REMATCH[1]}"
    while IFS= read -r p; do rt_use "$(rt_tree_of "$p")" "$src"; done \
      < <(grep -oE "/[^[:space:]'\"]*/${app}-[a-z]{3}/" <<<"$line")
  done <<<"$tab"
}

# rt_from_procs <user> - every process of the user whose environ holds
# SPOOL_NOTIFY_CMD: a use named proc:<user>:<pid>:<comm>[:<agent id>]. A seat
# in its own lane worktree is skipped (that tree lives as long as it does)
rt_from_procs() {
  local u="$1" rows pid comm aid nc t
  rows="$(rt_as "$u" bash -c "$(declare -f rt_scan_procs); rt_scan_procs \"\$1\"" _ "${RUNTIME_TREE_PROC:-/proc}" 2>&1)" ||
    { out+=("runtime unread proc:$u (${rows%%$'\n'*})"); n_unread=$((n_unread + 1)); return 0; }
  while IFS=$'\t' read -r pid comm aid nc; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    t="$(rt_tree_of "$nc")"
    [[ -n "$aid" && "$t" == *-wt/"$aid" ]] && continue
    rt_use "$t" "proc:$u:$pid:$comm${aid:+:$aid}"
  done <<<"$rows"
}

# rt_scan_procs <proc root> - pid, comm, SPOOL_AGENT_ID and SPOOL_NOTIFY_CMD
# (tab-separated) of every readable environ that sets SPOOL_NOTIFY_CMD; runs as
# the user it reads, so it stands alone
rt_scan_procs() {
  local d c
  for d in "$1"/[0-9]*; do
    [[ -r "$d/environ" ]] || continue
    c="$(cat "$d/comm" 2>/dev/null)"
    awk -v RS='\0' -v pid="${d##*/}" -v comm="${c:-?}" '
      /^SPOOL_NOTIFY_CMD=/ { n = substr($0, 18) }
      /^SPOOL_AGENT_ID=/   { a = substr($0, 16) }
      END { if (n != "" && n != "off") printf "%s\t%s\t%s\t%s\n", pid, comm, a, n }' "$d/environ" 2>/dev/null
  done
  return 0
}

# rt_judge <tree> <uses> - one verdict line for a tree (caller's ref_*)
rt_judge() {
  local t="$1" by head behind age max="${RUNTIME_TREE_MAX_BEHIND:-100}" maxh="${RUNTIME_TREE_MAX_AGE_H:-24}"
  by="$(rt_by "$2")"
  [[ -d "$t" ]] || { printf 'runtime missing %s used-by=%s\n' "$t" "$by"; return 0; }
  case "$t" in *-wt/*) printf 'runtime lane-tree %s used-by=%s\n' "$t" "$by"; return 0 ;; esac
  head="$(git -C "$t" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null)" ||
    { printf 'runtime unknown %s head=none used-by=%s\n' "$t" "$by"; return 0; }
  if git -C "$t" cat-file -e "$ref_sha^{commit}" 2>/dev/null; then
    behind="$(git -C "$t" rev-list --count "$head..$ref_sha")"
  elif git -C "$ref_repo" cat-file -e "$head^{commit}" 2>/dev/null; then
    behind="$(git -C "$ref_repo" rev-list --count "$head..$ref_sha")"
  else
    printf 'runtime unknown %s head=%s used-by=%s\n' "$t" "${head:0:9}" "$by"; return 0
  fi
  age=0
  ((behind > 0)) && age=$(((ref_t - $(git -C "$t" log -1 --format=%ct "$head")) / 3600))
  ((age < 0)) && age=0
  if ((behind > max || (behind > 0 && age > maxh))); then
    printf 'runtime stale %s behind=%s age=%sh head=%s used-by=%s\n' "$t" "$behind" "$age" "${head:0:9}" "$by"
  else
    printf 'runtime ok %s behind=%s age=%sh head=%s used-by=%s\n' "$t" "$behind" "$age" "${head:0:9}" "$by"
  fi
}

# rt_by <uses> - the first 3 uses, then +<n more>
rt_by() {
  local -a a=()
  IFS=',' read -r -a a <<<"$1"
  if ((${#a[@]} > 3)); then printf '%s,+%s' "$(IFS=,; echo "${a[*]:0:3}")" "$((${#a[@]} - 3))"
  else printf '%s' "$1"; fi
}
