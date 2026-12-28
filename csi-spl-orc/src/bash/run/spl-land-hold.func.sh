#!/bin/bash
#------------------------------------------------------------------------------
# The land hold (SPL-9916, spec 206 section 4m): a landing waits for one that
# started its final gate earlier on a same file; all others go on. Called by the
# worker of spl-push-master.func.sh before its gate and before its push. The
# record is refs/land-gate/<NNNNNN> on the remote: an empty-tree commit naming
# agent, at and each path. The number is taken by creating the ref, so it is the
# start order on every box; only a higher number waits, never both.
# cnf env.land_hold of <remote>/master; no max_s = off.
#------------------------------------------------------------------------------

# _spl_land_hold <remote> <base> <sha> <start|push> - 0 = go on (also when the
# remote is silent: a WARN); 3 = it waited: fetch, rebase and ask again.
_spl_land_hold() {
  local remote="$1" paths ahead last="" waited=0 free=0 try=0 before=9999999999 cnf max
  cnf="$(git show "$remote/master:csi-spl-cnf/csi-spl/all.env.yaml" 2>/dev/null | awk '
    /^[^ #]/ { e = /^env:/; h = 0; next } e && /^  [^ #]/ { h = /^  land_hold:/; next }
    h && /^    max_s: *[0-9]+/ { print "max", $2 } h && /^      - / { print "skip", $2 }')"
  max="$(awk '$1 == "max" { print $2 }' <<<"$cnf")"
  [[ -n "$max" && -n "${PUSH_LANE:-}" ]] && _spl_push_master_slot_lib || return 0
  paths="$(git diff --name-only --no-renames "$2" "$3" | grep -vxFf <(awk '$1 == "skip" { print $2 }' <<<"$cnf") | sort -u)"
  [[ -n "$paths" ]] || return 0
  _spl_land_hold_free "$2" "$3" && free=1
  # no record of its own (the remote was silent at the start): only a gate that started before its own
  [[ "$4" == push && -z "${LAND_GATE_SEQ:-}" ]] && before="${LAND_GATE_T0:-0}"
  while :; do
    _spl_land_hold_fetch "$remote" || { LAND_GATE_ON="${LAND_GATE_SEQ:+1}"; _spl_land_hold_warn "$remote does not answer"; return $((waited * 3)); }
    ahead=""; (( free )) || ahead="$(_spl_land_hold_ahead "$remote" "$paths" "$before" "$max")"
    if [[ -n "$ahead" ]] && (( $(date +%s) - ${LAND_HOLD_SINCE:=$(date +%s)} >= max )); then
      (( waited )) && return 3
      [[ -n "${LAND_HOLD_SAID:-}" ]] || _spl_land_hold_warn "waited $max s (env.land_hold.max_s) for $(_spl_land_hold_words "$ahead")"
      LAND_HOLD_SAID=1 ahead=""
    fi
    if [[ -z "$ahead" ]]; then
      (( waited )) && return 3
      [[ "$4" == push || -n "${LAND_GATE_ON:-}" ]] && return 0
      # its record is in and nothing came in before it: its gate starts now
      if [[ -n "${LAND_GATE_SEQ:-}" ]]; then LAND_GATE_ON=1; return 0; fi
      (( ++try > 5 )) && { _spl_land_hold_warn "$remote took no record in 5 tries"; return 0; }
      _spl_land_hold_record "$remote" "$paths"; continue
    fi
    # another landing took a lower number meanwhile: this one takes its own back
    if [[ -n "${LAND_GATE_SEQ:-}" && -z "${LAND_GATE_ON:-}" ]]; then _spl_land_hold_drop "$remote" "$LAND_GATE_SEQ" "$LAND_GATE_OBJ"; LAND_GATE_SEQ=""; fi
    if [[ "$ahead" != "$last" ]]; then
      echo "$(date -u +%TZ) land hold: $(_spl_land_slot_shown "$PUSH_LANE") waits for $(_spl_land_hold_words "$ahead"), at most $max s (SPL-9916)"; last="$ahead"
    fi
    # its place in the box's land line goes to the next one while it waits
    if [[ "${PUSH_LAND_CONC:-}" == 1 && -n "${PUSH_SLOT_SEQ:-}" ]]; then
      _spl_land_slot_release "$PUSH_WT" "$remote" "$PUSH_SLOT_SEQ" "land hold $ahead" >/dev/null; PUSH_SLOT_SEQ=""
    fi
    waited=1; sleep "${LAND_SLOT_POLL_S:-20}"
  done
}

_spl_land_hold_words() { local who rest; read -r _ who rest <<<"$1"; echo "$(_spl_land_slot_shown "$who") $rest"; }
_spl_land_hold_warn() { echo "$(date -u +%TZ) WARN land hold: $1; going on (SPL-9916)"; }

# _spl_land_hold_free <base> <sha> - 0 = never held: a fix(ci) or revert commit, or a lane of Class: ci (trunk red).
_spl_land_hold_free() {
  git log --format=%s "$1..$2" | grep -E '^(fix\(ci[,)]|[Rr]evert[ (:!])' >/dev/null ||
    grep -qsE '^Class: *ci\b' "${SPOOL_ROOT:-/var/spool-hub}/${PUSH_LANE%@*}/lifetime/brief.md"
}

# _spl_land_hold_fetch <remote> - 3 tries: the lanes of a box share their refs and may meet on a ref lock.
_spl_land_hold_fetch() {
  local i
  for i in 1 2 3; do timeout 60 git fetch -q --prune "$1" '+refs/land-gate/*:refs/land-gate/*' 2>/dev/null && return 0; sleep "$i"; done
  return 1
}

# _spl_land_hold_ahead <remote> <paths> <before> <max> - `<record sha> <agent> (final gate since <time>) on
# <files>` of the first one that started earlier and shares a path. The box stays a tag: the line goes to the
# public remote. A record older than 2 x <max> is of a box that died: deleted.
_spl_land_hold_ahead() {
  local ref obj at who shared
  while read -r ref obj; do
    [[ -z "${LAND_GATE_SEQ:-}" || "${ref##*/}" < "$LAND_GATE_SEQ" ]] || return 0
    at="$(_spl_land_slot_field . "$ref" at)"; who="$(_spl_land_slot_field . "$ref" agent)"
    [[ "$at" =~ ^[0-9]+$ && "$who" != "$PUSH_LANE" ]] && (( at < $3 )) || continue
    (( $(date +%s) - at < 2 * $4 )) || { _spl_land_hold_drop "$1" "${ref##*/}" "$obj"; continue; }
    shared="$(comm -12 <(echo "$2") <(git log -1 --format=%B "$ref" | sed -n 's/^path: //p' | sort -u))"
    [[ -z "$shared" ]] || { echo "$obj $who (final gate since $(date -u -d "@$at" +%TZ)) on $(head -n 5 <<<"$shared" | paste -sd, -)"; return 0; }
  done < <(git for-each-ref --format='%(refname) %(objectname)' refs/land-gate/)
}

# _spl_land_hold_record <remote> <paths> - creates the next number; LAND_GATE_SEQ stays empty when it is refused
# or lost. A child deletes the record once the worker is gone: landed, refused or killed.
_spl_land_hold_record() {
  local top; top="$(git for-each-ref --format='%(refname:lstrip=2)' refs/land-gate/ | tail -n 1)"
  LAND_GATE_SEQ="$(printf '%06d' $((10#${top:-0} + 1)))" LAND_GATE_T0="$(date +%s)"
  LAND_GATE_OBJ="$(_spl_land_slot_commit . "land-gate $LAND_GATE_SEQ" "agent: $PUSH_LANE
at: $LAND_GATE_T0
nonce: $$-$RANDOM$RANDOM
$(sed 's/^/path: /' <<<"$2")")" &&
    timeout 60 git push -q "$1" "$LAND_GATE_OBJ:refs/land-gate/$LAND_GATE_SEQ" 2>/dev/null ||
    { _spl_land_hold_drop "$1" "$LAND_GATE_SEQ" "$LAND_GATE_OBJ"; LAND_GATE_SEQ=""; return; }
  ( exec 8<&-; tail --pid="$$" -s 1 -f /dev/null; _spl_land_hold_drop "$1" "$LAND_GATE_SEQ" "$LAND_GATE_OBJ" ) </dev/null &
}

# _spl_land_hold_drop <remote> <seq> <record sha> - deletes that record, never another one that took its number since.
_spl_land_hold_drop() {
  [[ "$(git ls-remote "$1" "refs/land-gate/$2" 2>/dev/null | cut -f1)" != "$3" ]] ||
    timeout 60 git push -q "$1" ":refs/land-gate/$2" >/dev/null 2>&1
}
