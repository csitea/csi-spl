#!/bin/bash
#------------------------------------------------------------------------------
# @description SPL-7088 step 2 (owner HUM-10, t1 24e0e5f1: msg 3a030019, poll
# @description 8d367ac8 answer S, poll 095bb496 answer 3=2): regenerate the
# @description fleet prompt md files from their master Qto docs in t1
# @description /prompts/sys, every cnf env.box.prompts_sys_export.interval_hours
# @description (default 2; 0 = off), and hand a change to the dispatch holder
# @description on a review branch, never on master. The box cron row
# @description prompts-sys-export runs it hourly; a run inside the interval of
# @description the last completed one is "not due". Only the box the fresh
# @description dispatch lease mirror ($SPOOL_ROOT/dispatch/lease) names runs it,
# @description so the fleet makes one branch per interval; the holder's seat
# @description reads the docs. One open branch at a time: while a pushed
# @description prompts-sys/* branch is not on origin/master (by patch, or its
# @description files equal there), it logs that branch and does nothing; the
# @description remote enforces it across boxes: the branch goes out in one
# @description atomic push with the claim refs/prompts-sys-claims/<n>, and a
# @description run that lost that claim pushes nothing; the claims are read from
# @description the remote (SPL-9462), a failed read is FATAL. One run per box: flock
# @description -n on <state dir>/run.lock. A changed file that is deleted,
# @description empty or only the export's title and stamp refuses the run.
# @description Else, in its own worktree on origin/master, it exports the map
# @description rows of csi-spl-doc/doc/md/qto-docs.tsv that are prompt files
# @description (spec 137 section 10.7) with do_spl_doctree_export_md, re-pins
# @description the spool-install CLAUDE.md fixture when a claude-md fragment
# @description changed, and: no diff = "no change", exit 0; a diff = one
# @description commit on prompts-sys/<UTC stamp>, scanned (_spl_pse_scan), pushed with
# @description --no-verify (no gate slot), and ONE spool note to the holder naming the
# @description branch, its head and the files, so the holder queues the review
# @description and the normal land. Dry run unless DRY_RUN=0: it exports and
# @description prints the files and the branch it would push, nothing more.
# @description Flow: csi-spl-doc/specs/137-qto-only-doc-editor/spec.md section 10.8.
# @param PROMPTS_SYS_INTERVAL_H (optional) - hours between runs, default cnf env.box.prompts_sys_export.interval_hours, else 2; 0 = off
# @param PROMPTS_SYS_CNF (optional) - default <repo>/csi-spl-cnf/csi-spl/all.env.yaml
# @param PROMPTS_SYS_ENV (optional) - the hub env of the docs, default prd
# @param PROMPTS_SYS_TENANT (optional) - the docs' workspace, default t1
# @param PROMPTS_SYS_TASK (optional) - the task id of the note, default prompts-sys-export
# @param PROMPTS_SYS_ISSUE (optional) - the issue key the commit cites, default SPL-7088
# @param PROMPTS_SYS_REPO (optional) - the clone the worktree is added to, default APP_PATH
# @param PROMPTS_SYS_STATE_DIR (optional) - the worktree and the last-run stamp, default <var app dir>/prompts-sys-export
# @param PROMPTS_SYS_GIT_NAME (optional) - commit author, default git config user.name
# @param PROMPTS_SYS_GIT_EMAIL (optional) - commit email, default git config user.email
# @param PROMPTS_SYS_BOX (optional) - this machine's box id, default spl_desk_box_default
# @param PROMPTS_SYS_LEASE_MAX_AGE (optional) - seconds the lease mirror stays fresh, default 180
# @param PROMPTS_SYS_EXPORT_CMD (optional, tests) - run as <cmd> <worktree> <map> instead of the export
# @param PROMPTS_SYS_SEND (optional, tests) - the send script, default spool-send.sh of this tree
# @param PROMPTS_SYS_NOW (optional, tests) - the clock, epoch seconds
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_prompts_sys_export
# @example DRY_RUN=0 ./run -a do_spl_prompts_sys_export
#------------------------------------------------------------------------------
do_spl_prompts_sys_export() {
  local dry="${DRY_RUN:-1}" now hours holder st fd rc=0
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  now="${PROMPTS_SYS_NOW:-$(date +%s)}"
  hours="$(_spl_pse_interval)" || return 1
  (( hours > 0 )) || { do_log "INFO prompts-sys-export: off (interval_hours 0), nothing done"; return 0; }
  holder="$(_spl_pse_holder "$now")" || return 0
  st="$(_spl_pse_state_dir)" || return 1
  # One run per state dir (R7 W2): a second run, dry or not, never touches
  # the worktree the first one is exporting into.
  exec {fd}>>"$st/run.lock" || { do_log "FATAL prompts-sys-export: cannot open $st/run.lock"; return 1; }
  if ! flock -n "$fd"; then
    exec {fd}>&-
    do_log "INFO prompts-sys-export: another run holds $st/run.lock, nothing done"
    return 0
  fi
  _spl_pse_main "$dry" "$now" "$hours" "${holder%@*}" "$st" || rc=$?
  exec {fd}>&-
  return "$rc"
}

# The run under the lock: due, fetch, open-branch check, export, guard, push.
_spl_pse_main() {
  local dry="$1" now="$2" hours="$3" id="$4" st="$5" wt repo open files map stamp branch head next rc=0
  _spl_pse_due "$st" "$now" "$hours" || return 0
  repo="${PROMPTS_SYS_REPO:-$APP_PATH}" wt="$st/wt"
  # The claims BEFORE the branches (R7 W2): a run that pushes in between has
  # its branch in this fetch; one that pushes later took a claim >= next.
  next="$(_spl_pse_next_claim "$repo")" || return 1
  git -C "$repo" fetch -q --prune origin '+refs/heads/master:refs/remotes/origin/master' \
    '+refs/heads/prompts-sys/*:refs/remotes/origin/prompts-sys/*' ||
    { do_log "FATAL prompts-sys-export: git fetch failed in $repo"; return 1; }
  if open="$(_spl_pse_open_branch "$repo")"; then
    do_log "INFO prompts-sys-export: branch ${open% *} (head ${open#* }) is not landed yet; one open branch at a time, nothing done"
    return 0
  fi
  _spl_pse_worktree "$repo" "$wt" || return 1
  map="$(mktemp)" || return 1
  _spl_pse_map "$wt" >"$map"
  if [[ ! -s "$map" ]]; then rm -f "$map"; do_log "FATAL prompts-sys-export: no prompt row in the map of $wt"; return 1; fi
  _spl_pse_run_export "$wt" "$map" "$id" || rc=1
  rm -f "$map"
  (( rc == 0 )) || { do_log "FATAL prompts-sys-export: the export failed, nothing committed"; return 1; }
  _spl_pse_repin "$wt" || return 1
  files="$(git -C "$wt" status --porcelain --untracked-files=all | cut -c4-)"
  _spl_pse_bodies "$wt" "$files" || return 1
  if [[ -z "$files" ]]; then
    do_log "OK prompts-sys-export: no change (every prompt file equals its t1 /prompts/sys doc)"
    [[ "$dry" == 1 ]] || printf '%s\n' "$now" >"$st/last-run"
    return 0
  fi
  stamp="$(date -u -d "@$now" +%Y%m%dT%H%M%SZ)" branch="prompts-sys/$stamp"
  if [[ "$dry" == 1 ]]; then
    do_log "OK prompts-sys-export: DRY_RUN would push $branch with $(wc -l <<<"$files") file(s): $(paste -sd ' ' <<<"$files")"
    return 0
  fi
  head="$(_spl_pse_commit_push "$wt" "$branch" "$files" "$next")" || rc=$?
  if (( rc == 2 )); then
    do_log "INFO prompts-sys-export: a concurrent run claimed the next prompts-sys branch first; $branch not pushed, nothing done"
    return 0
  fi
  (( rc == 0 )) || return 1
  printf '%s\n' "$now" >"$st/last-run"
  _spl_pse_note "$id" "$branch" "$head" "$files"
}

# The interval in whole hours: the env, else the cnf key, else 2.
_spl_pse_interval() {
  local cnf="${PROMPTS_SYS_CNF:-$PROJ_PATH/../csi-spl-cnf/csi-spl/all.env.yaml}" h="${PROMPTS_SYS_INTERVAL_H:-}"
  [[ -n "$h" ]] || h="$(yq -r '.env.box.prompts_sys_export.interval_hours // 2' "$cnf" 2>/dev/null)" || h=2
  [[ "$h" =~ ^[0-9]+$ ]] || { do_log "FATAL prompts-sys-export: interval_hours must be a whole number, got '$h'" >&2; return 1; }
  printf '%s' "$h"
}

# The dispatch holder "<ID>@<box>" when this box is to run, else exit 1 with
# one INFO line: no mirror, nobody holds it, a stale mirror, another box.
_spl_pse_holder() {
  local f="$SPOOL_ROOT/dispatch/lease" h="" at="" box max="${PROMPTS_SYS_LEASE_MAX_AGE:-180}"
  read -r h at _ <"$f" 2>/dev/null ||
    { do_log "INFO prompts-sys-export: no $f (no fleet lease here), nothing done" >&2; return 1; }
  [[ "$h" =~ ^[a-z]-[0-9]{3}@[a-z0-9][a-z0-9-]{0,31}$ ]] ||
    { do_log "INFO prompts-sys-export: nobody holds the dispatch lease ('${h:0:60}'), nothing done" >&2; return 1; }
  if ! [[ "$at" =~ ^[0-9]+$ ]] || (( $1 - at > max )); then
    do_log "INFO prompts-sys-export: the dispatch lease ($h) is older than ${max}s, nothing done" >&2; return 1
  fi
  box="${PROMPTS_SYS_BOX:-$(spl_desk_box_default)}"
  [[ "${h##*@}" == "$box" ]] ||
    { do_log "INFO prompts-sys-export: the dispatch lease is held on ${h##*@} ($h): its box runs, not ${box:-this one}" >&2; return 1; }
  printf '%s' "$h"
}

_spl_pse_state_dir() {
  local st="${PROMPTS_SYS_STATE_DIR:-}"
  if [[ -z "$st" ]]; then
    declare -F spl_var_app_subdir >/dev/null ||
      source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_var_app_subdir st prompts-sys-export || { do_log "FATAL prompts-sys-export: cannot derive the state dir" >&2; return 1; }
  fi
  mkdir -p "$st" || { do_log "FATAL prompts-sys-export: cannot create $st" >&2; return 1; }
  printf '%s' "$st"
}

# 0 when the last completed run is at least the interval old (10 min slack
# for the cron's own drift), else 1 with one INFO line.
_spl_pse_due() {
  local last=0
  read -r last <"$1/last-run" 2>/dev/null || last=0
  [[ "$last" =~ ^[0-9]+$ ]] || last=0
  (( $2 - last >= $3 * 3600 - 600 )) && return 0
  do_log "INFO prompts-sys-export: not due (last run $(( ($2 - last) / 60 )) min ago, every $3 h)"
  return 1
}

# "<branch> <head>" of the first pushed prompts-sys/* branch that is not on
# origin/master: a commit no master commit matches by patch, and its files
# not equal there either. 1 when none is open.
_spl_pse_open_branch() {
  local repo="$1" ref base
  local -a bfiles
  while read -r ref; do
    [[ -n "$ref" ]] || continue
    base="$(git -C "$repo" merge-base refs/remotes/origin/master "$ref")" || continue
    grep -q '^+' <<<"$(git -C "$repo" cherry refs/remotes/origin/master "$ref" "$base")" || continue
    mapfile -t bfiles < <(git -C "$repo" diff --name-only "$base" "$ref")
    (( ${#bfiles[@]} )) && git -C "$repo" diff --quiet refs/remotes/origin/master "$ref" -- "${bfiles[@]}" && continue
    printf '%s %s' "${ref#refs/remotes/origin/}" "$(git -C "$repo" rev-parse "$ref")"
    return 0
  done < <(git -C "$repo" for-each-ref --format='%(refname)' 'refs/remotes/origin/prompts-sys/')
  return 1
}

# The action's own worktree, on origin/master and clean. It is never the
# clone itself nor a desk-cron checkout; anything a failed run left is
# discarded (it is this action's tree, no one else writes it).
_spl_pse_worktree() {
  local repo="$1" wt="$2" c1 c2
  [[ "/$wt/" != */*-desk-cron/* && "$(realpath -m "$wt")/" != "$(realpath -m "$repo")/"* ]] ||
    { do_log "FATAL prompts-sys-export: refuses worktree $wt (inside $repo or a desk-cron checkout)"; return 1; }
  if [[ -e "$wt/.git" ]]; then
    c1="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    c2="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    [[ -n "$c1" && "$c1" == "$c2" ]] || { do_log "FATAL prompts-sys-export: $wt is not a worktree of $repo"; return 1; }
    git -C "$wt" checkout -q --force --detach refs/remotes/origin/master && git -C "$wt" clean -fdq ||
      { do_log "FATAL prompts-sys-export: cannot reset $wt to origin/master"; return 1; }
  else
    # only this action's own stale entry, never a repo-wide prune (SPL-8365)
    git -C "$repo" worktree remove -f -f "$wt" >/dev/null 2>&1 || true
    git -C "$repo" worktree add -q --detach "$wt" refs/remotes/origin/master ||
      { do_log "FATAL prompts-sys-export: cannot add worktree $wt"; return 1; }
  fi
}

# The map rows of the prompt files (spec 137 section 10.7, the five t1
# /prompts/sys sub-folders), as do_spl_doctree_export_md reads them.
_spl_pse_map() {
  local doc rel ws
  # a row's languages (a fourth column) are dropped: a prompt is exported as written
  while IFS=$'\t' read -r doc rel ws _; do
    [[ "$ws" == "${PROMPTS_SYS_TENANT:-t1}" ]] || continue
    case "$rel" in
      csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/*.md | \
        csi-spl-orc/src/bash/features/*/assets/skills/*/SKILL.md | \
        csi-spl-orc/src/bash/features/spawn-agents/assets/commands/*.md | \
        csi-spl-orc/src/bash/features/dispatch/brief-*.tpl.md | \
        csi-spl-orc/src/bash/features/gc/gc-prompt.md | \
        csi-spl-orc/src/bash/features/spool-install/assets/agy/rules/*.md | \
        csi-spl-orc/src/bash/features/graft/assets/agy-rules/*.md)
        printf '%s\t%s\t%s\n' "$doc" "$rel" "$ws" ;;
    esac
  done <"$1/csi-spl-doc/doc/md/qto-docs.tsv"
}

# The export, run by the worktree's own ./run so it writes that tree.
_spl_pse_run_export() {
  local wt="$1" map="$2" seat="$3"
  if [[ -n "${PROMPTS_SYS_EXPORT_CMD:-}" ]]; then
    $PROMPTS_SYS_EXPORT_CMD "$wt" "$map"
    return
  fi
  (cd "$wt/csi-spl-orc" && env -u PROJ_PATH -u APP_PATH -u ORG_PATH -u BASE_PATH -u VAR_DIR \
    ENV="${PROMPTS_SYS_ENV:-prd}" TENANT_ID="${PROMPTS_SYS_TENANT:-t1}" DESK_AGENT="$seat" QTO_MAP="$map" \
    ./run -a do_spl_doctree_export_md) >"$wt.export.log" 2>&1 && return 0
  do_log "FATAL prompts-sys-export: do_spl_doctree_export_md failed; its last lines: $(grep -v '^\s*$' "$wt.export.log" | tail -5 | tr '\n' ' ' | cut -c1-600)"
  return 1
}

# Every changed file exists and has a body (R7 W1): not deleted, not empty,
# not blank, not only the export's front matter, "# title" and "> Generated
# from qto doc" stamp (what compose writes for an empty doc). Else rc 1,
# nothing is committed.
_spl_pse_bodies() {
  local wt="$1" f bad=""
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    [[ -s "$wt/$f" ]] && _spl_pse_has_body "$wt/$f" || bad+=" $f"
  done <<<"$2"
  [[ -z "$bad" ]] && return 0
  do_log "FATAL prompts-sys-export: the export left a deleted, empty or stamp-only file, nothing committed:$bad"
  return 1
}

_spl_pse_has_body() {
  awk 'NR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
       fm { if (/^---[[:space:]]*$/) fm = 0; next }
       !stamp && /^# / { next }
       /^> Generated from qto doc `[^`]+`; edit it there\./ { stamp = 1; next }
       /[^[:space:]]/ { found = 1; exit }
       END { exit !found }' "$1"
}

# A changed claude-md fragment changes the rendered CLAUDE.md, so the fixture
# of spool-install/tests/test-claude-config.sh (section 7) is re-pinned the
# way that test says: render with its TODAY_VALS (read from the test, never
# copied), then its personal tail.
_spl_pse_repin() {
  local wt="$1" si="$1/csi-spl-orc/src/bash/features/spool-install" d
  local -a vals
  [[ -n "$(git -C "$wt" status --porcelain -- "$si/assets/claude/claude-md")" ]] || return 0
  mapfile -t vals < <(_spl_pse_today_vals "$si/tests/test-claude-config.sh")
  (( ${#vals[@]} )) || { do_log "FATAL prompts-sys-export: no TODAY_VALS in $si/tests/test-claude-config.sh"; return 1; }
  d="$(mktemp -d)" && mkdir -p "$d/.claude" || return 1
  if python3 "$si/steps/y4-claude-config.py" "$si/assets/claude" "$d" 0 0 "${vals[@]}" >/dev/null 2>&1 &&
      [[ -s "$d/.claude/CLAUDE.md" ]]; then
    { cat "$d/.claude/CLAUDE.md"; sed -n '/^<!-- fragment org\/55-personal -->$/,$p' "$si/tests/claude-md-today.fixture.md"; } >"$d/fixture.md" &&
      cp "$d/fixture.md" "$si/tests/claude-md-today.fixture.md"
  else
    do_log "FATAL prompts-sys-export: the CLAUDE.md fixture could not be re-rendered"; rm -rf "$d"; return 1
  fi
  rm -rf "$d"
}

# _spl_pse_today_vals <test-claude-config.sh>: its TODAY_VALS=( ... ), one
# KEY=value per line.
_spl_pse_today_vals() {
  sed -n '/TODAY_VALS=(/,/)/p' "$1" | sed 's/.*TODAY_VALS=(//; s/).*//' | tr -s ' \n' '\n' | sed '/^$/d'
}

# The commit message: subject citing the issue, the files, the release note.
_spl_pse_msg() {
  local branch="$1" files="$2" n
  n="$(wc -l <<<"$files")"
  cat <<M
docs(orc, ${PROMPTS_SYS_ISSUE:-SPL-7088}): regenerate $n fleet prompt file(s) from t1 /prompts/sys

Box cron prompts-sys-export (do_spl_prompts_sys_export): the t1 /prompts/sys
Qto docs are the masters of these files (spec 137 section 10.7); this branch
carries their export for review and the normal land (owner poll 8d367ac8 S).

$(sed 's/^/- /' <<<"$files")

Docs: none (an export of Qto docs; the Qto doc is the record)

Lay-What: The fleet's prompt files were refreshed from their shared master copies.
Lay-How: A scheduled job exported the prompt documents and put the changes on a branch for review.
Lay-Why: Improvements made to the master prompts reach every agent after a review.
Tech-What: $n prompt md file(s) regenerated from t1 /prompts/sys on $branch.
Tech-How: do_spl_doctree_export_md over the prompt rows of qto-docs.tsv in a dedicated worktree on origin/master.
Tech-Why: SPL-7088 step 2: the Qto docs are the masters, exported every interval_hours through review.
M
}

# One commit on a detached HEAD, pushed as refs/heads/<branch> (never master)
# together with the claim refs/prompts-sys-claims/<n> in ONE atomic push (R7
# W2). n = 1 + the highest claim, read from the remote right before the push;
# when it is above <next>, the same read at the run's start, a run that saw no
# open branch either pushed since, so this one lost. Two runs that read the
# same n both name it, and the remote takes only the first. Prints the head
# sha; rc 2 = a lost race, nothing pushed.
# --no-verify (SPL-8292): this push is only the hand-off to the holder, so it
# takes no box gate slot; the holder's land of the branch to master is a
# normal push and runs the land gate. The repo is public, so _spl_pse_scan
# runs the gate's scans on the commit first; a failure pushes nothing.
_spl_pse_commit_push() {
  local wt="$1" branch="$2" files="$3" next="$4" name email n err
  local -a paths
  [[ "$branch" =~ ^prompts-sys/[0-9]{8}T[0-9]{6}Z$ ]] || { do_log "FATAL prompts-sys-export: refuses branch '$branch'" >&2; return 1; }
  name="${PROMPTS_SYS_GIT_NAME:-$(git -C "$wt" config user.name)}" email="${PROMPTS_SYS_GIT_EMAIL:-$(git -C "$wt" config user.email)}"
  [[ -n "$name" && -n "$email" ]] || { do_log "FATAL prompts-sys-export: no git identity (PROMPTS_SYS_GIT_NAME / _EMAIL, or git config)" >&2; return 1; }
  mapfile -t paths <<<"$files"
  git -C "$wt" add -- "${paths[@]}" &&
    git -C "$wt" -c "user.name=$name" -c "user.email=$email" commit -q -m "$(_spl_pse_msg "$branch" "$files")" ||
    { do_log "FATAL prompts-sys-export: the commit failed in $wt" >&2; return 1; }
  _spl_pse_scan "$wt" "$branch" >&2 || return 1
  n="$(_spl_pse_next_claim "$wt")" || return 1
  if (( n > next )); then _spl_pse_lost "$wt" "$((n - 1))" "$branch"; return 2; fi
  if ! err="$(git -C "$wt" push -q --no-verify --atomic origin "HEAD:refs/heads/$branch" "HEAD:refs/prompts-sys-claims/$n" 2>&1)"; then
    printf '%s\n' "$err" >&2
    _spl_pse_lost "$wt" "$n" "$branch" && return 2
    do_log "FATAL prompts-sys-export: the push of $branch failed (the remote); the next run retries" >&2
    return 1
  fi
  git -C "$wt" rev-parse HEAD
}

# The scans of the hand-off push (R7 W1), by the worktree's own gate as a
# review ref: hygiene with the commit message sweep, owner orders, gitleaks,
# trufflehog and the lint of the touched files; that ref keeps no gate-slot
# part. Every PRE_PUSH_*, HYGIENE_* and SEC_* of the caller is dropped: one
# such switch (PRE_PUSH_LINT_ONLY) left the secret scans out of the run.
_spl_pse_scan() {
  local wt="$1" branch="$2" v
  local -a drop=()
  while read -r v; do drop+=(-u "$v"); done < <(compgen -e | grep -E '^(PRE_PUSH|HYGIENE|SEC)_')
  (cd "$wt/csi-spl-iac" && env -u PROJ_PATH -u APP_PATH -u ORG_PATH -u BASE_PATH -u VAR_DIR \
    "${drop[@]}" \
    PRE_PUSH_REF=review PRE_PUSH_MODE=fast PRE_PUSH_TIER=fast PRE_PUSH_BASE=refs/remotes/origin/master \
    ./run -a do_check_pre_push) >"$wt.scan.log" 2>&1 && return 0
  do_log "FATAL prompts-sys-export: the scan of $branch failed, nothing pushed ($wt.scan.log): $(grep -E 'FATAL|FAIL|::error' "$wt.scan.log" | tail -5 | tr '\n' ' ' | cut -c1-600)"
  return 1
}

# 1 + the highest claim number on the remote (1 when it has none). Never from
# local refs: any plain "git fetch --prune" in the clone deletes those
# (SPL-9462). A failed read is rc 1, never "claim 1".
_spl_pse_next_claim() {
  local out max
  out="$(git -C "$1" ls-remote origin 'refs/prompts-sys-claims/*')" ||
    { do_log "FATAL prompts-sys-export: cannot read the claims refs/prompts-sys-claims/* from the remote, nothing pushed" >&2; return 1; }
  max="$(sed -nE 's#^[0-9a-f]+[[:space:]]refs/prompts-sys-claims/([1-9][0-9]*)$#\1#p' <<<"$out" | sort -n | tail -1)"
  printf '%s' "$(( ${max:-0} + 1 ))"
}

# _spl_pse_lost <wt> <n> <branch>: names claim <n>, which was not on the remote
# at an earlier read of this run, by its commit and date. rc 1 = no such claim.
_spl_pse_lost() {
  local ref="refs/prompts-sys-claims/$2" sha at
  sha="$(git -C "$1" ls-remote origin "$ref" | cut -f1)"
  [[ -n "$sha" ]] || return 1
  git -C "$1" fetch -q --no-tags origin "$ref" 2>/dev/null
  at="$(TZ=UTC0 git -C "$1" log -1 --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=%cd "$sha" 2>/dev/null)"
  do_log "INFO prompts-sys-export: claim $ref (commit $sha of ${at:-an unknown date}) was taken by a concurrent run, $3 not pushed" >&2
}

# ONE note to the dispatch holder: the branch, its head, the files.
_spl_pse_note() {
  local id="$1" branch="$2" head="$3" files="$4" body out rc=0 task="${PROMPTS_SYS_TASK:-prompts-sys-export}"
  body="$(mktemp)" || return 1
  printf 'prompts-sys-export: branch %s (head %s) carries %s fleet prompt file(s) regenerated from t1 /prompts/sys. Queue its R7 review and land it through the normal push (owner poll 8d367ac8 answer S); until it is on master no new branch is made.\n\n%s\n' \
    "$branch" "$head" "$(wc -l <<<"$files")" "$(sed 's/^/- /' <<<"$files")" >"$body"
  out="$(SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 SPOOL_BIN="${SPL_SPOOL:-${SPOOL_BIN:-}}" \
    bash "${PROMPTS_SYS_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" \
    --from "$id" --to "$id" --kind note --task "$task" --no-ask --body-file "$body" 2>&1 7>&- 8>&-)" || rc=$?
  rm -f "$body"
  # spool-send.sh: 1-9 = delivered, only the poke did not ring
  if (( rc >= 10 || rc == 2 )); then
    do_log "FATAL prompts-sys-export: $branch is pushed but the note did NOT reach $id (spool-send exit $rc): $(tr '\n' ' ' <<<"$out" | cut -c1-300)"
    return 1
  fi
  do_log "OK prompts-sys-export: pushed $branch (head $head), note sent to $id on task $task"
}
