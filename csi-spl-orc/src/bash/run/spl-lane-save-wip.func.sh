#!/bin/bash
#------------------------------------------------------------------------------
# @description Save ALL unsaved work of a lane that is about to be closed to
# @description refs/heads/wip/<id>-<name> and prove it is there (SPL-9613; owner
# @description HUM-10, msg 0818a9e4: an archived issue's or discussion's agents
# @description are closed, so unsaved work must not keep one open). It closes
# @description nothing itself. What rides: HEAD's unpushed commits, plus one commit of
# @description the changed files and the untracked files .gitignore does not
# @description cover, built in a TEMPORARY index: the lane's index, HEAD and
# @description files are never touched. Author and committer: the `Commits:` line
# @description of the repo's CLAUDE.md, else the author of the trunk's last commit,
# @description never the box's git config.
# @description Refused, nothing pushed (exit 1, one `FATAL SAVE-WIP <id>: <why>`
# @description line): mid-rebase or mid-merge; an untracked file the wip rule
# @description never publishes (SPL-2191, SPL-4296: STATE-*.md, .lane-state-*.md,
# @description an image, a file over WIP_UNTRACKED_MAX_BYTES), since the ref is
# @description public and gitleaks reads no picture; a hit of the pre-push lint's
# @description secret scan (do_sec_scan SEC_SCAN=secrets) on the commits that
# @description would leave, or a scan that could not run; a no-push repo (SPL-7844).
# @description The push is plain, never forced, through the pre-push hook. OK is
# @description printed only when git ls-remote answers the sha that was pushed.
# @description A re-run with the same work pushes nothing and proves it again.
# @param ID (required) - the lane id, e.g. c-050
# @param SAVE_NAME (required) - the issue key or the topic's 8 hex: the ref is wip/<ID>-<SAVE_NAME>
# @param SAVE_WORKTREE (required) - the lane's worktree
# @param SAVE_REMOTE (optional) - default origin
# @param WIP_UNTRACKED_MAX_BYTES (optional) - default 1048576 (1 MB)
# @param SEC_SCAN_GITLEAKS_BIN (optional, tests) - as do_sec_scan
# @param DRY_RUN (optional) - 1 (default) prints the ref it would push, 0 saves
# @example ID=c-050 SAVE_NAME=SPL-12 SAVE_WORKTREE=<dir> DRY_RUN=0 ./run -a do_spl_lane_save_wip
#------------------------------------------------------------------------------
do_spl_lane_save_wip() {
  local id="$ID" wt="$SAVE_WORKTREE" remote="${SAVE_REMOTE:-origin}" ref="refs/heads/wip/$ID-$SAVE_NAME"
  local g=(git -c safe.directory='*' -C "$wt") gd head tree have src="" parent why ls
  [[ "$id-$SAVE_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || { do_log "FATAL SAVE-WIP $id: bad id or name '$SAVE_NAME'"; return 1; }
  gd="$("${g[@]}" rev-parse --absolute-git-dir 2>/dev/null)" && head="$("${g[@]}" rev-parse -q --verify HEAD)" ||
    { do_log "FATAL SAVE-WIP $id: no readable git worktree at $wt"; return 1; }
  [[ ! -d "$gd/rebase-merge" && ! -d "$gd/rebase-apply" && ! -f "$gd/MERGE_HEAD" ]] ||
    { do_log "FATAL SAVE-WIP $id: mid-rebase or mid-merge"; return 1; }
  [[ "${WIP_UNTRACKED_MAX_BYTES:-1048576}" =~ ^[0-9]+$ ]] ||
    { do_log "FATAL SAVE-WIP $id: WIP_UNTRACKED_MAX_BYTES must be a byte count, got '$WIP_UNTRACKED_MAX_BYTES'"; return 1; }
  if why="$(spl_lane_wip_no_push_refused "$wt" "$remote")"; then do_log "FATAL SAVE-WIP $id: $why"; return 1; fi
  why="$(spl_lane_save_wip_unfit "$wt")"
  [[ -z "$why" ]] || { do_log "FATAL SAVE-WIP $id: untracked $why never goes to a public ref"; return 1; }
  if [[ "${DRY_RUN:-1}" != 0 ]]; then do_log "PLAN SAVE-WIP $id: would push its work to $remote $ref"; return 0; fi
  tree="$(spl_lane_save_wip_tree "$wt")" && [[ -n "$tree" ]] || { do_log "FATAL SAVE-WIP $id: cannot write the wip tree"; return 1; }
  ls="$("${g[@]}" ls-remote --heads --tags "$remote" 2>/dev/null)" || { do_log "FATAL SAVE-WIP $id: the remote $remote did not answer"; return 1; }
  have="$(awk -v r="$ref" '$2 == r { print $1; exit }' <<<"$ls")" parent="$head"
  # an earlier save of this lane on the same HEAD: reuse it, or go on from it
  if [[ -n "$have" ]] && "${g[@]}" merge-base --is-ancestor "$head" "$have" 2>/dev/null; then
    if [[ "$("${g[@]}" rev-parse "$have^{tree}")" == "$tree" ]]; then src="$have"; else parent="$have"; fi
  fi
  [[ -z "$src" && "$parent" == "$head" && "$("${g[@]}" rev-parse "$head^{tree}")" == "$tree" ]] && src="$head"
  [[ -n "$src" ]] || src="$(spl_lane_save_wip_commit "$wt" "$tree" "$parent" "$remote")" ||
    { do_log "FATAL SAVE-WIP $id: no wip commit (no commit identity for this repo?)"; return 1; }
  if [[ "$src" != "$have" ]]; then
    spl_lane_save_wip_scan "$wt" "$src" "$ls" ||
      { do_log "FATAL SAVE-WIP $id: the secret scan found something or could not run (its lines are above)"; return 1; }
    "${g[@]}" push -q "$remote" "$src:$ref" || { do_log "FATAL SAVE-WIP $id: the push to $remote $ref failed"; return 1; }
  fi
  have="$("${g[@]}" ls-remote "$remote" "$ref" 2>/dev/null)"
  [[ "${have%%[[:space:]]*}" == "$src" ]] || { do_log "FATAL SAVE-WIP $id: $remote does not show ${src:0:12} on $ref after the push"; return 1; }
  do_log "OK SAVE-WIP $id: ${src:0:12} is on $remote $ref"
}

# spl_lane_save_wip_unfit WT -> the first untracked, not ignored file that must
# not reach a public ref (the rule of spl_lane_wip_add_untracked), else nothing.
spl_lane_save_wip_unfit() {
  local p base size
  while IFS= read -r -d '' p; do
    base="${p##*/}" size="$(stat -c %s -- "$1/$p" 2>/dev/null || echo 0)"
    if [[ "$base" == STATE-*.md || "$base" == .lane-state-*.md || "${base,,}" =~ \.(png|jpe?g|gif|webp|bmp)$ ]] ||
      (( size > ${WIP_UNTRACKED_MAX_BYTES:-1048576} )); then printf '%s (%s bytes)' "$p" "$size"; return 0; fi
  done < <(git -c safe.directory='*' -C "$1" ls-files -z --others --exclude-standard)
}

# spl_lane_save_wip_tree WT -> the tree of WT's files (`add -A`: changed,
# deleted and untracked, .gitignore kept), written through a temporary index.
spl_lane_save_wip_tree() {
  local idx g=(git -c safe.directory='*' -C "$1") rc=0
  idx="$(mktemp)" || return 1
  cp "$("${g[@]}" rev-parse --path-format=absolute --git-path index)" "$idx" &&
    GIT_INDEX_FILE="$idx" "${g[@]}" add -A . >&2 && GIT_INDEX_FILE="$idx" "${g[@]}" write-tree || rc=1
  rm -f "$idx" "$idx.lock"
  return $rc
}

# spl_lane_save_wip_commit WT TREE PARENT REMOTE -> the wip commit's sha, under
# the repo's commit identity; rc 1 without one (a noreply address is none).
spl_lane_save_wip_commit() {
  local g=(git -c safe.directory='*' -C "$1") who name mail r
  who="$(sed -nE 's/^- Commits: `([^<`]+) <([^>]+)>.*/\1\t\2/p' "$1/CLAUDE.md" 2>/dev/null | sed -n 1p)"
  for r in "$4/master" "$4/main"; do
    [[ -n "$who" ]] || who="$("${g[@]}" log -1 --no-mailmap --format='%an%x09%ae' "$r" -- 2>/dev/null)"
  done
  IFS=$'\t' read -r name mail <<<"$who"
  [[ -n "$name" && -n "$mail" && "$mail" != *noreply* ]] || return 1
  GIT_AUTHOR_NAME="$name" GIT_AUTHOR_EMAIL="$mail" GIT_COMMITTER_NAME="$name" GIT_COMMITTER_EMAIL="$mail" \
    "${g[@]}" commit-tree "$2" -p "$3" -m "wip($ID): unsaved work of $SAVE_NAME, saved before the lane was closed"
}

# spl_lane_save_wip_scan WT SRC LS: 0 only when the pre-push lint's gitleaks scan
# (its control included) ran and found nothing in SRC not reachable from LS, or
# LS reaches all of SRC: the remote has every commit, there is none to scan.
spl_lane_save_wip_scan() {
  local g=(git -c safe.directory='*' -C "$1") shas rev bounds range="$2"
  shas="$(awk 'length($1) == 40 && $1 ~ /^[0-9a-f]+$/ && !seen[$1]++ { print $1 }' <<<"$3" | "${g[@]}" cat-file --batch-check='%(objecttype) %(objectname)' 2>/dev/null | sed -n 's/^commit /^/p')"
  if [[ -n "$shas" ]] && rev="$({ printf '%s\n' "$2"; printf '%s\n' "$shas"; } | "${g[@]}" rev-list --boundary --stdin 2>/dev/null)"; then
    bounds="$(sed -n 's/^-//p' <<<"$rev" | paste -sd' ')"
    if [[ -n "$bounds" ]]; then range="$2 --not $bounds"; elif [[ -z "$rev" ]]; then return 0; fi
  fi
  ( cd "$PROJ_PATH/../csi-spl-iac" && SEC_SCAN=secrets SEC_SCAN_ROOT="$1" SEC_SCAN_GITLEAKS_LOG_OPTS="$range" \
      timeout 300 ./run -a do_sec_scan </dev/null )
}
