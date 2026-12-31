#!/bin/bash
# The land gate's side of following master (SPL-10281): what do_check_pre_push,
# _pp_run_parts and _pp_run_exec call around the parts. The loop itself:
# check-pre-push-follow.func.sh. Sourced by check-pre-push.func.sh; functions only.
# _pp_run_exec: a part stopped by a conflict or a start-over is no test
# failure (no trunk re-check): _pp_follow_after gives its verdict
_ppw_halt() { _ppw_on && [[ -n "$(_ppw_get conflict)$(_ppw_get restart)" ]]; }
# <part> <tree> <base> after each part of _pp_run_parts: notes the base it
# finished on; rc 0 = stop the run (a conflict FAILs it, a start-over ends it)
_pp_follow_after() {
  local c
  _ppw_on || return 1
  _PPW_DONE+=" $1=$(git -C "$2" merge-base HEAD "$3" 2>/dev/null)"
  c="$(_ppw_get conflict)"
  if [[ -n "$c" ]]; then
    _pp_record "rebase onto master ${c:0:12} between two test files conflicts (aborted; resolve by hand)" FAIL 0
    _PP_FAILED=$((_PP_FAILED + 1)); _PP_STOP="${_PP_STOP:-$1}"
    _pp_verdict follow FAIL 0 "conflict=${c:0:12}"; return 0
  fi
  [[ -n "$(_ppw_get restart)" ]]
}
# <tree> <base> at the end of _pp_run_parts: B for whole parts. Each part that
# finished on an older base than the last one runs again through _pp_run, so
# its green is re-used only by the content cache or the carry rule; then E's
# last line, the number of rebases and of repeated files. A start-over (pass 2)
# that began on the head pass 1 rebased onto writes it also with no rebase of
# its own (R7 W1): the worker then pushes that head, not "HEAD moved".
_pp_follow_again() {
  _ppw_on && [[ -n "$(_ppw_get n)$(_ppw_get from)" ]] && ! _ppw_halt || return 0
  local mb e p failed rep
  mb="$(git -C "$1" merge-base HEAD "$2" 2>/dev/null)"
  for e in $_PPW_DONE; do
    p="${e%%=*}"
    [[ "${e#*=}" != "$mb" && -z "${_PP_STOP:-}" ]] || continue
    _PP_CUR="$p" failed="$_PP_FAILED"
    _pp_run "$(_pp_label "$p") (again: it ran on ${e:${#p}+1:12})" "$(_pp_fn "$p")" "$1" "$2" "$p"
    [[ "$_PP_FAILED" -gt "$failed" ]] && _PP_STOP="$p"
  done
  _PP_CUR=""; _pp_slot_hold_end
  rep="$(_ppw_get repeated)"
  _ppw_log "done: rebases=$(_ppw_get n) repeated-files=${rep:-0} last=${mb:0:12}"
  printf '%s %s\n' "$mb" "$(git -C "$1" rev-parse HEAD)" >"$SPL_PUSH_MASTER_STATE/followed" 2>/dev/null || true
}
# <tree> at the end of do_check_pre_push: tells the push worker how it ended
# (a conflict, a start-over); rc 0 = the gate starts over (once) on the new code
_ppw_end() {
  local c
  _ppw_on || return 1
  c="$(_ppw_get conflict)"
  [[ -z "$c" ]] || printf 'conflict %s\n' "$c" >"$SPL_PUSH_MASTER_STATE/followed" 2>/dev/null
  [[ -n "$(_ppw_get restart)" ]]
}
# <tree> do_check_pre_push, before the parts: a land run keeps the follow
# state; a start-over notes "from" only when HEAD is still the head pass 1
# left (PRE_PUSH_FOLLOW_FROM), so a HEAD moved by hand between them is refused
_ppw_start() {
  [[ "$_PP_REF" != master ]] || _PPW_STATE="$(mktemp "${TMPDIR:-/tmp}/csi-spl-pre-push-follow.XXXXXX")"
  rm -f "${SPL_PUSH_MASTER_STATE:-/nonexistent}/followed" 2>/dev/null
  [[ -n "$_PPW_STATE" && "${PRE_PUSH_FOLLOW_RESTARTED:-0}" == 1 && -n "${PRE_PUSH_FOLLOW_FROM:-}" \
    && "$(git -C "$1" rev-parse HEAD 2>/dev/null)" == "$PRE_PUSH_FOLLOW_FROM" ]] && _ppw_put from "$PRE_PUSH_FOLLOW_FROM"
  return 0
}
# <tree> do_check_pre_push, after the parts (its tree, base, parts, tkey):
# rc 0 = the gate started over on the new code, once, and _PPW_RC is its rc;
# rc 1 = go on, the tree-pass key taken again when the run followed master
_ppw_finish() {
  if _ppw_end "$1"; then
    rm -f "$_PPW_STATE"
    do_log "INFO pre-push: the rebase changed the gate's own code: the gate starts over on it, once (SPL-10281)"
    # shellcheck disable=SC2086 # a command line
    ( cd "$1/csi-spl-iac" && PRE_PUSH_FOLLOW_RESTARTED=1 PRE_PUSH_FOLLOW_FROM="$(git -C "$1" rev-parse HEAD)" PRE_PUSH_PASS="$_PP_PASS" ${PRE_PUSH_FOLLOW_RESTART_CMD:-./run -a do_check_pre_push} ) || _PPW_RC=$?
    return 0
  fi
  # shellcheck disable=SC2154 # tkey, parts and base are do_check_pre_push's locals
  [[ -n "$tkey" && -n "$_PPW_STATE" && -n "$(_ppw_get n)" ]] && tkey="$(_pp_tree_key "$1" "$_PP_TIER" "$parts" "$base")"
  rm -f "$_PPW_STATE"; return 1
}
