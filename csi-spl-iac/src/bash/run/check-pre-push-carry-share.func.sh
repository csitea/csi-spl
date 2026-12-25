#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The pre-push gate's carry records, shared between boxes (SPL-9523).
# @description A review verdict is recorded on the box that ran the review
# @description (check-pre-push.func.sh, _pp_carry_add); most lands run on
# @description another box, found no record and ran the parts again: on one box,
# @description 2026-12-23..25, 38 of 49 orc / orc-features land runs. So each box
# @description also appends its records to one ref on origin,
# @description refs/gate-carry/box-<8 hex of sha256(host)>, and a land run reads
# @description every box's. The ref is a chain of empty commits, one record line
# @description per commit message: pushed fast-forward only, never forced. A
# @description record is only a claim: _pp_carry_has checks each one (same patch,
# @description same gate code, ancestor base, untouched inputs) whichever box
# @description wrote it. Any git failure here only means fewer records: the part
# @description runs. Never blocks, never fails the gate.
# @param PRE_PUSH_CARRY_SHARE (optional) - 1 = share, 0 = this box's records only; default 1 for a run on
# @param        the box's own cache, 0 for any other PRE_PUSH_CACHE (a fix-only re-review's scratch copy, a test)
# @param PRE_PUSH_CARRY_REMOTE (optional) - the remote that holds the refs, default origin
# @example sourced by do_check_pre_push; PRE_PUSH_CARRY_SHARE=0 ./run -a do_check_pre_push turns it off
#------------------------------------------------------------------------------
_PP_CARRY_NS=refs/gate-carry

_pp_carry_share_on() {
  local own="${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/pre-push.parts.green" def=0
  [[ "$_PP_CACHE" == "$own" && -z "${PRE_PUSH_CARRY:-}" ]] && def=1
  [[ "${PRE_PUSH_CARRY_SHARE:-$def}" == 1 ]]
}
_pp_carry_box() { printf 'box-%s' "$(printf '%s' "${PRE_PUSH_CARRY_BOX:-$(uname -n)}" | sha256sum | cut -c1-8)"; }

# <tree>: fetch every box's records; rc 1 = not reached (the refs fetched
# before stay readable)
_pp_carry_fetch() {
  timeout 30 git -C "$1" fetch -q --no-tags --no-write-fetch-head "${PRE_PUSH_CARRY_REMOTE:-origin}" \
    "+$_PP_CARRY_NS/*:$_PP_CARRY_NS/*" >/dev/null 2>&1
}
# <tree> -> the shared records of the last 14 days, oldest first; only whole,
# well-formed lines (anything else on the ref is no record)
_pp_carry_shared_recs() {
  git -C "$1" log --glob="$_PP_CARRY_NS/*" --since=14.days -n 3000 --format=%s 2>/dev/null | tac \
    | grep -E '^v1 [a-z0-9-]+ (fast|full) [^ ]+ [0-9a-f]{40} [0-9a-f]{40} [0-9a-f]{40} [0-9a-f]{40}(,[0-9a-f]{40})*$'
  return 0
}
# <tree> <record>: append it to this box's ref. The push carries no file and
# moves only refs/gate-carry/, so it skips the pre-push hook (as the claim of
# spl-prompts-sys-export does): the hook would start this gate inside itself.
# A lost race (two runs of one box) fetches and tries again, 3 times.
_pp_carry_share() {
  local t="$1" ref tip empty obj _
  ref="$_PP_CARRY_NS/$(_pp_carry_box)"
  empty="$(git -C "$t" mktree </dev/null 2>/dev/null)" || return 0
  for _ in 1 2 3; do
    _pp_carry_fetch "$t"
    tip="$(git -C "$t" rev-parse -q --verify "$ref^{commit}" 2>/dev/null)" || tip=""
    obj="$(git -C "$t" -c user.name=gate-carry -c user.email=gate-carry@localhost \
      commit-tree "$empty" ${tip:+-p "$tip"} -m "$2" 2>/dev/null)" || return 0
    timeout 30 git -C "$t" push -q --no-verify "${PRE_PUSH_CARRY_REMOTE:-origin}" "$obj:$ref" >/dev/null 2>&1 && return 0
  done
  do_log "WARN pre-push: this review verdict was not shared with the other boxes ($ref did not take the push); a land on another box runs the part again"
  return 0
}
