#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description Reliability round row 13 (SPL-7330, spec 071, the box review
# @description of t1 fc2df9b5): the box's OS checks, once a day, without a
# @description human asking. It runs the two read-only checks of this box:
# @description   csi-spl-iac  do_box_os_drift         (the OS baseline, H1)
# @description   csi-spl-orc  do_spl_box_seat_check   (the 6 seat start checks)
# @description and a third, read-only git step (SPL-8481): every shared git
# @description tree of the box must be a full clone; `git rev-parse
# @description --is-shallow-repository` printing true is a `WARN shallow <path>`
# @description finding (on a shallow clone every is-ancestor / landed? /
# @description rev-list count past the boundary is wrong). A fourth reads the
# @description failure marks of do_spl_box_programs_build (SPL-9839): each is a
# @description `WARN program <why>` finding until that program builds again.
# @description It prints one summary line:
# @description   box-os <STATE> drift=<n> seat_fail=<n> errors=<n> shallow=<n> build_fail=<n>
# @description   OK     the baseline matches, every seat check passes, no
# @description          tree is shallow and no program build failed
# @description   DRIFT  a drift / missing line, a failing seat check, a
# @description          shallow tree or a failed program build
# @description   ERROR  a check could not run (no BOX_CLASS, a check's
# @description          rc outside its contract): the box was not measured
# @description followed by one line per finding (`drift ...`, `missing ...`,
# @description `seat <check> <detail>`, `error ...`).
# @description READ ONLY: it never applies a baseline file, never changes a
# @description sysctl, a mount or a package. The fix is a dry run of
# @description do_box_os_apply and the owner's GO per file. DRIFT / ERROR send
# @description ONE spool note to the orchestrator, only with DRY_RUN=0
# @description (default 1 prints the plan), throttled by a state stamp: again
# @description when the findings change or after BOX_OS_CHECK_THROTTLE_S.
# @description OK clears the stamp. Exit 0 OK, 1 DRIFT / ERROR, 2 usage.
# @param BOX_OS_CHECK_IAC (optional) - the csi-spl-iac dir, default <repo>/csi-spl-iac
# @param BOX_OS_CHECK_ORC (optional) - the csi-spl-orc dir, default <repo>/csi-spl-orc
# @param BOX_OS_CHECK_GIT_TREES (optional) - space-separated trees the shallow
# @param   step reads; unset: the shared checkout (the parent of this tree's
# @param   git common dir), its <shared>-desk-cron sibling when it exists, and
# @param   every `cd <dir> && [d=... &&] flock ... desk-cron-checkout.lock` tree of the
# @param   running user's crontab; set empty: the step reads none
# @param BOX_OS_CHECK_PROGRAMS_DIR (optional) - the marks' dir, default
# @param   $SPL_VAR_APP_DIR/box-programs (spl_run_paths)
# @param BOX_OS_CHECK_TIMEOUT (optional) - seconds per check, default 120
# @param BOX_OS_CHECK_STATE_DIR (optional) - default <SPL_STATE_DIR or
# @param   $HOME/.local/state/csi-spl>/box-os-check
# @param BOX_OS_CHECK_THROTTLE_S (optional) - default 604800 (7 days)
# @param BOX_OS_CHECK_SEND_CMD (optional) - the sender, called with
# @param   --from <id> --to <id> --kind note --task <task> --no-poke --body <text>;
# @param   default bash <repo>/csi-spl-orc/.../spawn-agents/scripts/spool-send.sh
# @param BOX_OS_CHECK_ALERT_TO / _FROM / _TASK (optional) - default orchestrator /
# @param   $SPOOL_AGENT_ID or box-os-check@<box> / box-os-check
# @param BOX_OS_CHECK_NOW (optional) - epoch seconds override (tests)
# @param DRY_RUN (optional) - 1 (default) plans the note; 0 sends it
# @example ./run -a do_box_os_daily_check
# @example DRY_RUN=0 ./run -a do_box_os_daily_check
#------------------------------------------------------------------------------
type do_log &>/dev/null || do_log() { echo "$*"; }

# spl_box_name: the box name from the config, never the hostname (SPL-4201)
declare -F spl_box_name >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-desk-box.func.sh"

do_box_os_daily_check() {
  local dry="${DRY_RUN:-1}" repo state n_drift=0 n_seat=0 n_err=0 n_shallow=0 n_build=0
  local -a found=()
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 2; }
  repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
  box_os_check_drift "${BOX_OS_CHECK_IAC:-$repo/csi-spl-iac}"
  box_os_check_seat "${BOX_OS_CHECK_ORC:-$repo/csi-spl-orc}"
  box_os_check_shallow "$repo"
  box_os_check_programs
  state=OK
  ((n_drift + n_seat + n_shallow + n_build)) && state=DRIFT
  ((n_err)) && state=ERROR
  printf 'box-os %s drift=%s seat_fail=%s errors=%s shallow=%s build_fail=%s\n' "$state" "$n_drift" "$n_seat" "$n_err" "$n_shallow" "$n_build"
  ((${#found[@]})) && printf '%s\n' "${found[@]}"
  if [[ "$state" == OK ]]; then
    [[ "$dry" == 0 ]] && rm -f "$(box_os_check_dir)/last-alert.stamp" 2>/dev/null
    return 0
  fi
  box_os_check_alert "$state" "$dry" "${found[@]}"
  return 1
}

# The two steps below add to the locals found, n_drift, n_seat and n_err of
# do_box_os_daily_check by bash dynamic scope.

# box_os_check_drift <iac dir> - do_box_os_drift: rc 0 clean, 3 drift, else an error
box_os_check_drift() {
  local out rc line
  out="$(box_os_check_run "$1" do_box_os_drift)"; rc=$?
  if [[ "$rc" != 0 && "$rc" != 3 ]]; then
    found+=("error do_box_os_drift rc=$rc: $(box_os_check_reason "$out")"); n_err=$((n_err + 1))
    return 0
  fi
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    found+=("$line"); n_drift=$((n_drift + 1))
  done < <(grep -E '^(drift|missing) ' <<<"$out")
  if [[ "$rc" == 3 && "$n_drift" == 0 ]]; then
    found+=("error do_box_os_drift rc=3 with no drift line"); n_err=$((n_err + 1))
  fi
  return 0
}

# box_os_check_seat <orc dir> - do_spl_box_seat_check on this box only; fewer
# than its 6 rows is an error (not measured), each verdict=fail row a finding
box_os_check_seat() {
  local out rc line
  out="$(BOX_SEAT_CHECK_BOXES=local box_os_check_run "$1" do_spl_box_seat_check)"; rc=$?
  if [[ "$(grep -c '^box=local check=[a-z_]* verdict=' <<<"$out")" -lt 6 ]]; then
    found+=("error do_spl_box_seat_check rc=$rc: $(box_os_check_reason "$out")"); n_err=$((n_err + 1))
    return 0
  fi
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    found+=("$line"); n_seat=$((n_seat + 1))
  done < <(awk '$3 == "verdict=fail" { sub(/^check=/, "", $2); sub(/^detail=/, "", $4); print "seat " $2 " " $4 }' <<<"$out")
  return 0
}

# box_os_check_shallow <repo> - SPL-8481: a `WARN shallow <path>` finding per
# tree whose git reads shallow; a tree git cannot read is an error
box_os_check_shallow() {
  local t v
  while IFS= read -r t; do
    [[ -n "$t" ]] || continue
    v="$(git -C "$t" rev-parse --is-shallow-repository 2>/dev/null)"
    case "$v" in
      false) ;;
      true)
        found+=("WARN shallow $t: a shallow clone, every is-ancestor / landed? / rev-list read past its boundary is wrong (fix, with the orchestrator's go: git -C $t fetch --unshallow origin)")
        n_shallow=$((n_shallow + 1)) ;;
      *) found+=("error shallow check: git cannot read $t"); n_err=$((n_err + 1)) ;;
    esac
  done < <(box_os_check_git_trees "$1")
  return 0
}

# box_os_check_programs - SPL-9839: a `WARN program <why>` finding per failure
# mark of do_spl_box_programs_build (line 3 of the mark, no time in it, so the
# note is not repeated each day); a build that works removes its mark
box_os_check_programs() {
  local dir="${BOX_OS_CHECK_PROGRAMS_DIR:-}" f why
  declare -F spl_var_app_subdir >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh"
  [[ -n "$dir" ]] || spl_var_app_subdir dir box-programs || return 0
  for f in "$dir"/*.failed; do
    [[ -f "$f" ]] || continue
    why="$(sed -n 3p "$f" 2>/dev/null)"
    found+=("WARN program ${why:-$f cannot be read}"); n_build=$((n_build + 1))
  done
  return 0
}

# box_os_check_git_trees <repo> - the trees the shallow step reads, one per
# line, each once: BOX_OS_CHECK_GIT_TREES when set, else the shared checkout,
# its -desk-cron sibling and the crontab's self-updating checkouts
box_os_check_git_trees() {
  local common shared
  if [[ -n "${BOX_OS_CHECK_GIT_TREES+x}" ]]; then
    tr ' ' '\n' <<<"$BOX_OS_CHECK_GIT_TREES" | grep . || true
    return 0
  fi
  {
    common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" && {
      shared="$(dirname "$common")"; echo "$shared"
      [[ -d "$shared-desk-cron" ]] && echo "$shared-desk-cron"
    }
    crontab -l 2>/dev/null | sed -n 's#^[^\#]*cd \([^ ;&]*\) && .*flock .*desk-cron-checkout\.lock.*#\1#p'
  } | awk 'NF && !seen[$0]++'
}

# box_os_check_run <module dir> <action> - the module's ./run of a read-only
# check with its own paths (the caller's run.sh paths unset), capped by
# BOX_OS_CHECK_TIMEOUT; prints stdout + stderr, returns the action's rc
box_os_check_run() {
  local dir="$1" act="$2"
  [[ -x "$dir/run" ]] || { echo "ERROR no $dir/run"; return 127; }
  (cd "$dir" && env -u PROJ_PATH -u APP_PATH -u ORG_PATH -u BASE_PATH -u RUN_UNIT -u LOG_DIR \
    timeout -k 5 "${BOX_OS_CHECK_TIMEOUT:-120}" ./run -a "$act" 2>&1)
}

# box_os_check_reason <output> - the first ERROR / FATAL / FAIL line, else the last line
box_os_check_reason() {
  local r
  r="$(grep -m1 -E '^(ERROR|FATAL|FAIL)[: ]' <<<"$1")"
  [[ -n "$r" ]] || r="$(grep . <<<"$1" | tail -n1)"
  printf '%s' "${r:-no output}"
}

# box_os_check_dir - the state dir of the alert stamp
box_os_check_dir() { echo "${BOX_OS_CHECK_STATE_DIR:-${SPL_STATE_DIR:-$HOME/.local/state/csi-spl}/box-os-check}"; }

# box_os_check_alert <state> <dry> <finding...> - one note per new set of
# findings, again after the throttle; the stamp holds the set's checksum
box_os_check_alert() {
  local state="$1" dry="$2"; shift 2
  local stamp prev="" at=0 now box from sum body list
  local to="${BOX_OS_CHECK_ALERT_TO:-orchestrator}" task="${BOX_OS_CHECK_ALERT_TASK:-box-os-check}"
  local throttle="${BOX_OS_CHECK_THROTTLE_S:-604800}"
  box="$(spl_box_name)"
  from="${BOX_OS_CHECK_ALERT_FROM:-${SPOOL_AGENT_ID:-box-os-check@$box}}"
  stamp="$(box_os_check_dir)/last-alert.stamp"
  now="${BOX_OS_CHECK_NOW:-${EPOCHSECONDS:-$(date +%s)}}"
  sum="$(printf '%s\n' "$state" "$@" | cksum | cut -d' ' -f1)"
  [[ -f "$stamp" ]] && read -r prev at <"$stamp"
  [[ "$at" =~ ^[0-9]+$ ]] || at=0
  if [[ "$prev" == "$sum" ]] && ((now - at < throttle)); then
    do_log "INFO box-os $state note throttled by $stamp (same findings)"
    return 0
  fi
  list="$(printf -- '- %s\n' "${@:1:20}")"
  (($# > 20)) && list+=$'\n'"- ... and $(($# - 20)) more"
  body="box-os $state on $box: $# finding(s) of the daily box OS check (do_box_os_drift + do_spl_box_seat_check, read-only, nothing was changed):"$'\n'"$list"$'\n'"Fix: cd csi-spl-iac && ./run -a do_box_os_apply (dry run), then the owner's GO per file. Runbook: Qto Guides/DevOps, csi-spl-doc/doc/md/box-os-baseline.md."
  if [[ "$dry" != 0 ]]; then
    do_log "INFO PLAN note to $to on task $task: $body"
    return 0
  fi
  declare -F _utl_send_throttled_alert >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/clock-sync-check.func.sh" || return 0
  _utl_send_throttled_alert "${BOX_OS_CHECK_SEND_CMD:-}" 20 "$from" "$to" "$task" "$body" \
    "$stamp" "$sum $now" "box-os $state" "box-os" note
}
