#!/bin/bash
#------------------------------------------------------------------------------
# @description The land queue (spec 206 F3 row R09, SPL-7859): a GO'd lane puts
# @description its head in line for the train (do_spl_land_train, row R10)
# @description instead of pushing master itself. An entry is
# @description refs/land-queue/<NNNNNN> on the remote, an empty-tree commit with
# @description no parent titled `land-queue <NNNNNN>` whose body names lane,
# @description sha and go (the GO message id); a release is
# @description refs/land-queue/<NNNNNN>-done. Both are created once, never moved
# @description or forced, as the land slot's refs: the remote is the lock and
# @description every box reads it. Only a GO enqueues: an entry is refused
# @description unless (a) the go message is a `GO <sha>` from the live dispatch
# @description lease holder to that lane, in the holder's outbox on this
# @description machine, (b) automation.log has the PASS row review-go writes
# @description after that GO for that lane, (c) the GO's sha equals the entry's
# @description and the row's, and (d) the sha is not on <remote>/master yet. A
# @description WAIT row, an owner-go hold (no GO, no PASS row) and a post-land
# @description PASS of a landed docs-only sha are therefore refused. The
# @description pre-push hook runs the same check on every refs/land-queue/*
# @description push (spl_land_queue_hook) and refuses a moved entry, a new
# @description entry whose number is not above every number on the remote (a
# @description deleted number never comes back), a release pushed by anyone
# @description but the entry's own lane or the live holder on its box (the
# @description pusher is LAND_QUEUE_BY, which the train sets to the holder,
# @description else AGENT_ID), and every delete but the land step's prune
# @description (SPL-8288): on the live holder's box, a released pair, released
# @description over 24 h ago, below the top entry.
# @description LAND_QUEUE_CMD=show (default) lists the entries; enqueue and
# @description release are dry runs unless DRY_RUN=0; check runs (a)..(d) for
# @description LAND_QUEUE_LANE / _SHA / _GO and writes nothing. A lane is
# @description written as <id>@box-<8 hex> (the box name hashed), as in a land
# @description slot claim: the public origin's message hygiene refuses a box.
# @param LAND_QUEUE_CMD (optional) - show (default) | enqueue | release | check
# @param LAND_QUEUE_GO (optional) - enqueue / check: the GO message id (a uuid); needed for both
# @param LAND_QUEUE_SHA (optional) - enqueue / check: the GO'd sha, default HEAD
# @param LAND_QUEUE_LANE (optional) - enqueue / check: the lane id, default AGENT_ID
# @param LAND_QUEUE_SEQ (optional) - release: the entry number, NNNNNN; only its own lane (AGENT_ID) or the live holder releases it
# @param LAND_QUEUE_REMOTE (optional) - default origin
# @param SPOOL_ROOT (optional) - the spool root (the holder's outbox, dispatch/automation.log), default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0, for enqueue and release
# @example ./run -a do_spl_land_queue
# @example LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO=<go msg uuid> AGENT_ID=c-123 DRY_RUN=0 ./run -a do_spl_land_queue
#------------------------------------------------------------------------------

do_spl_land_queue() {
  local cmd="${LAND_QUEUE_CMD:-show}" remote="${LAND_QUEUE_REMOTE:-origin}" dir dry=1
  dir="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "FATAL LAND-QUEUE: not in a git checkout"; return 1; }
  [[ "${DRY_RUN:-1}" == 0 ]] && dry=0
  _spl_land_queue_libs
  _spl_land_queue_fetch "$dir" "$remote" || { echo "FATAL LAND-QUEUE: cannot fetch refs/land-queue/* from $remote"; return 1; }
  case "$cmd" in
    show) _spl_land_queue_show "$dir" ;;
    check | enqueue) _spl_land_queue_put "$dir" "$remote" "$cmd" "$dry" ;;
    release)
      [[ "${LAND_QUEUE_SEQ:-}" =~ ^[0-9]{6}$ ]] || { echo "FATAL LAND-QUEUE: LAND_QUEUE_SEQ must be NNNNNN"; return 1; }
      git -C "$dir" rev-parse -q --verify "refs/land-queue/$LAND_QUEUE_SEQ^{commit}" >/dev/null ||
        { echo "FATAL LAND-QUEUE: no entry $LAND_QUEUE_SEQ on $remote"; return 1; }
      ((dry)) && { echo "DRY_RUN would release land queue entry $LAND_QUEUE_SEQ on $remote; DRY_RUN=0 to release"; return 0; }
      _spl_land_queue_release "$dir" "$remote" "$LAND_QUEUE_SEQ" hand ;;
    *) echo "FATAL LAND-QUEUE: LAND_QUEUE_CMD must be show, enqueue, release or check, got '$cmd'"; return 1 ;;
  esac
}

# The helpers this file needs from elsewhere, sourced only when missing: the
# pre-push hook sources this file alone (spl_land_queue_hook).
_spl_land_queue_libs() {
  local d="${BASH_SOURCE[0]%/*}"
  # shellcheck disable=SC2317 # a fallback, called by the lease helpers
  declare -F do_log >/dev/null || do_log() { echo "$*" >&2; }
  # shellcheck source=/dev/null
  declare -F spl_box_name >/dev/null || source "$d/../../../lib/bash/funcs/spl-desk-box.func.sh"
  # shellcheck source=/dev/null
  declare -F spl_lease_read >/dev/null || source "$d/spl-dispatch-lease.func.sh"
  # shellcheck source=/dev/null
  declare -F _spl_land_slot_owner >/dev/null || source "$d/spl-land-slot.func.sh"
}

# _spl_land_queue_put <dir> <remote> <check|enqueue> <dry> - the enqueue (or
# the check alone): validates the inputs, runs (a)..(d), then claims a number.
_spl_land_queue_put() {
  local dir="$1" remote="$2" go="${LAND_QUEUE_GO:-}" lane="${LAND_QUEUE_LANE:-${AGENT_ID:-}}" sha who why seq
  [[ "$go" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { echo "FATAL LAND-QUEUE: LAND_QUEUE_GO must be the GO message id (a uuid), got '$go'"; return 1; }
  [[ "$lane" =~ ^[a-z]-[0-9]{3}$ ]] || { echo "FATAL LAND-QUEUE: the lane (LAND_QUEUE_LANE, else AGENT_ID) must be an agent id, got '$lane'"; return 1; }
  sha="$(git -C "$dir" rev-parse -q --verify "${LAND_QUEUE_SHA:-HEAD}^{commit}")" || { echo "FATAL LAND-QUEUE: '${LAND_QUEUE_SHA:-HEAD}' is no commit here"; return 1; }
  who="$(_spl_land_slot_owner "$lane@$(spl_box_name)")"
  if ! why="$(_spl_land_queue_verify "$dir" "$remote" "$who" "$sha" "$go")"; then
    echo "REFUSED LAND-QUEUE: $why"; return 2
  fi
  echo "OK LAND-QUEUE: $why"
  [[ "$3" == check ]] && return 0
  seq="$(_spl_land_queue_queued "$dir" "$who" "$sha")"
  [[ -n "$seq" ]] && { echo "OK LAND-QUEUE: ${sha:0:12} of $who is queued already as $seq"; return 0; }
  (($4)) && { echo "DRY_RUN would enqueue ${sha:0:12} of $who (GO $go) on $remote; DRY_RUN=0 to enqueue"; return 0; }
  seq="$(_spl_land_queue_claim "$dir" "$remote" "$who" "$sha" "$go")" || return 1
  echo "OK enqueued ${sha:0:12} of $who as land queue entry $seq on $remote"
  _spl_land_queue_show "$dir"
}

_spl_land_queue_now() { echo "${LAND_QUEUE_NOW:-$(date +%s)}"; }

# _spl_land_queue_fetch <dir> <remote> - mirrors the remote's refs/land-queue/* locally (pruned).
_spl_land_queue_fetch() {
  git -C "$1" fetch -q --prune "$2" '+refs/land-queue/*:refs/land-queue/*' 2>/dev/null
}

# _spl_land_queue_field <dir> <commit> <key> - the `<key>: <value>` of its message.
_spl_land_queue_field() {
  git -C "$1" log -1 --format=%B "$2" 2>/dev/null |
    awk -v k="$3: " 'index($0, k) == 1 && !seen { print substr($0, length(k) + 1); seen = 1 }'
}

# _spl_land_queue_form <dir> <commit> <title> - 0 when the commit has an
# entry's form: the empty tree, no parent, exactly that title.
_spl_land_queue_form() {
  local empty
  empty="$(git -C "$1" mktree </dev/null)" || return 1
  [[ "$(git -C "$1" rev-parse -q --verify "$2^{tree}" 2>/dev/null)" == "$empty" ]] || return 1
  [[ "$(git -C "$1" rev-list --parents -n 1 "$2" 2>/dev/null | wc -w)" == 1 ]] || return 1
  [[ "$(git -C "$1" log -1 --format=%s "$2" 2>/dev/null)" == "$3" ]]
}

# _spl_land_queue_rows <dir> - one line per entry, in number order:
# `<seq> <lane> <sha> <go> <at> <queued|released|bad>`.
_spl_land_queue_rows() {
  local ref seq lane sha go at st
  while IFS= read -r ref; do
    seq="${ref##*/}"
    [[ "$seq" =~ ^[0-9]{6}$ ]] || continue
    lane="$(_spl_land_queue_field "$1" "$ref" lane)"; sha="$(_spl_land_queue_field "$1" "$ref" sha)"
    go="$(_spl_land_queue_field "$1" "$ref" go)"; at="$(_spl_land_queue_field "$1" "$ref" at)"
    st=queued
    _spl_land_queue_form "$1" "$ref" "land-queue $seq" && [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || st=bad
    git -C "$1" rev-parse -q --verify "$ref-done^{commit}" >/dev/null && st=released
    echo "$seq ${lane:--} ${sha:--} ${go:--} ${at:--} $st"
  done < <(git -C "$1" for-each-ref --format='%(refname)' 'refs/land-queue/' | sort)
}

# _spl_land_queue_queued <dir> <lane> <sha> - the number of that lane's
# queued entry for that sha, if any.
_spl_land_queue_queued() {
  _spl_land_queue_rows "$1" | awk -v l="$2" -v s="$3" '$2 == l && $3 == s && $6 == "queued" && !n { print $1; n = 1 }'
}

# _spl_land_queue_show <dir> - every entry not released, oldest first.
_spl_land_queue_show() {
  local rows seq lane sha go at st
  rows="$(_spl_land_queue_rows "$1" | awk '$6 != "released"')"
  [[ -n "$rows" ]] || { echo "land queue: empty"; return 0; }
  while read -r seq lane sha go at st; do
    [[ "$at" =~ ^[0-9]+$ ]] && at="$(date -u -d "@$at" +%FT%TZ)"
    echo "land queue $seq $st $(_spl_land_slot_shown "$lane") ${sha:0:12} go ${go:0:8} at $at"
  done <<<"$rows"
}

# _spl_land_queue_verify <dir> <remote> <lane id@box-tag> <sha> <go> - the
# only-a-GO check, (a) to (d). Prints what it found; 1 with the first refusal.
_spl_land_queue_verify() {
  local dir="$1" remote="$2" lane="$3" sha="$4" go="$5" holder gosha why
  spl_lease_init ro >/dev/null 2>&1 || { echo "(a) the dispatch lease cannot be read"; return 1; }
  spl_lease_conf; spl_lease_read
  holder="$(_spl_land_queue_holder)" || { echo "$holder"; return 1; }
  gosha="$(_spl_land_queue_go "$holder" "$go" "$lane")" || { echo "$gosha"; return 1; }
  [[ "$gosha" == "$sha" ]] || { echo "(c) GO $go is for ${gosha:0:12}, not the entry's ${sha:0:12}"; return 1; }
  _spl_land_queue_pass_row "${lane%@*}" "$sha" ||
    { echo "(b) automation.log has no PASS row for ${lane%@*} ${sha:0:12} (a WAIT row or an owner-go hold sends no GO)"; return 1; }
  why="$(_spl_land_queue_unlanded "$dir" "$remote" "$sha")" || { echo "$why"; return 1; }
  echo "GO $go from $holder to ${lane%@*} for ${sha:0:12}, its PASS row, not on $remote/master"
}

# _spl_land_queue_holder - after spl_lease_read (LH, LT): the bare id of the
# live dispatch lease holder of this machine; 1 with the reason when there is
# none, it is stale or it is held on another machine (its outbox and
# automation.log are not here).
_spl_land_queue_holder() {
  local age
  age=$(( $(spl_lease_now) - LT ))
  if [[ "$LH" == none || "$LT" == 0 ]] || (( age > LEASE_STALE )); then
    echo "(a) no live dispatch lease holder (${LH:-none}, ${age} s): no GO can be checked"; return 1
  fi
  spl_lease_remote && { echo "(a) the dispatch lease is held by $LH on another machine: enqueue where its GO and PASS row are"; return 1; }
  spl_lease_holder_id
}

# _spl_land_queue_go <holder> <go> <lane id@box-tag> - prints the sha of the
# GO message <go> in the holder's outbox when it is from the holder to that
# lane (a bare `to` is a lane of this box); 1 with the reason otherwise.
_spl_land_queue_go() {
  local f="" c out from to kind body sha
  for c in "${SPOOL_ROOT:-/var/spool-hub}/$1/outbox/"*"-${2:0:8}.json"; do
    [[ -f "$c" ]] && grep -qF "\"$2\"" "$c" && { f="$c"; break; }
  done
  [[ -n "$f" ]] || { echo "(a) no message $2 in the outbox of the lease holder $1"; return 1; }
  out="$(python3 -c 'import json,sys
m = json.load(open(sys.argv[1]))
if m.get("msg_id") != sys.argv[2]: sys.exit(1)
print("\t".join(str(m.get(k, "")).replace("\t", " ").splitlines()[0] if m.get(k) else "-" for k in ("from", "to", "kind", "body")))' "$f" "$2" 2>/dev/null)" ||
    { echo "(a) message $2 in the outbox of $1 cannot be read"; return 1; }
  IFS=$'\t' read -r from to kind body <<<"$out"
  [[ "${from%@*}" == "$1" ]] || { echo "(a) message $2 is from $from, not the lease holder $1"; return 1; }
  [[ "$to" == *@* ]] || to="$to@$(_spl_land_queue_holder_box)"
  [[ "$(_spl_land_slot_owner "$to")" == "$3" ]] || { echo "(a) message $2 is to $to, not the lane ${3%@*} of this entry"; return 1; }
  [[ "$body" =~ ^GO\ ([0-9a-f]{40})($|[^0-9a-f]) ]] || { echo "(a) message $2 is no GO <sha> (kind $kind)"; return 1; }
  sha="${BASH_REMATCH[1]}"
  echo "$sha"
}

# _spl_land_queue_holder_box - the box of the lease holder (LH after
# _spl_land_queue_holder): its @<box>, else this machine's box name.
_spl_land_queue_holder_box() {
  if [[ "$LH" == *@* ]]; then echo "${LH##*@}"; else spl_box_name; fi
}

# _spl_land_queue_pass_row <lane> <sha> - 0 when automation.log holds the PASS
# row `PASS <ts> <msg> <task> <lane> <reviewer> <sha>` for that lane and sha.
_spl_land_queue_pass_row() {
  awk -v a="$1" -v s="$2" '$1 == "PASS" && NF == 7 && $5 == a && $7 == s { f = 1 } END { exit !f }' \
    "$LEASE_DIR/automation.log" 2>/dev/null
}

# _spl_land_queue_unlanded <dir> <remote> <sha> - (d): 0 when the sha is a
# commit here and not an ancestor of the remote's master; 1 with the reason,
# also when either cannot be read (never assumed unlanded).
_spl_land_queue_unlanded() {
  local m rc=0
  git -C "$1" cat-file -e "$3^{commit}" 2>/dev/null || { echo "(d) ${3:0:12} is no commit here: cannot tell it is not on master"; return 1; }
  m="$(git -C "$1" ls-remote "$2" refs/heads/master 2>/dev/null | awk '{ print $1; exit }')"
  [[ "$m" =~ ^[0-9a-f]{40}$ ]] || { echo "(d) cannot read master on $2"; return 1; }
  git -C "$1" cat-file -e "$m^{commit}" 2>/dev/null || git -C "$1" fetch -q "$2" refs/heads/master 2>/dev/null
  git -C "$1" merge-base --is-ancestor "$3" "$m" 2>/dev/null || rc=$?
  case "$rc" in
    0) echo "(d) ${3:0:12} is on $2/master already: nothing to land"; return 1 ;;
    1) return 0 ;;
    *) echo "(d) cannot tell whether ${3:0:12} is on $2/master (rc $rc)"; return 1 ;;
  esac
}

# _spl_land_queue_claim <dir> <remote> <lane> <sha> <go> - creates the next
# entry; prints its number. A lost race (the number was taken meanwhile,
# ls-remote shows it) takes the next one; any other refusal (the hook, the
# network) fails at once with git's error, as the land slot's claim does.
_spl_land_queue_claim() {
  local dir="$1" remote="$2" try top seq obj err
  for ((try = 1; try <= 20; try++)); do
    _spl_land_queue_fetch "$dir" "$remote" || { echo "FATAL LAND-QUEUE: cannot fetch refs/land-queue/* from $remote" >&2; return 1; }
    top="$(git -C "$dir" for-each-ref --format='%(refname:lstrip=2)' 'refs/land-queue/' | awk '/^[0-9][0-9][0-9][0-9][0-9][0-9]$/ && $0 > t { t = $0 } END { print t }')"
    seq="$(printf '%06d' $((10#${top:-0} + 1)))"
    obj="$(_spl_land_slot_commit "$dir" "land-queue $seq" "lane: $3
sha: $4
go: $5
at: $(_spl_land_queue_now)
nonce: $$-$RANDOM$RANDOM")" || { echo "FATAL LAND-QUEUE: cannot make the entry commit" >&2; return 1; }
    if err="$(git -C "$dir" push -q "$remote" "$obj:refs/land-queue/$seq" 2>&1)"; then
      git -C "$dir" update-ref "refs/land-queue/$seq" "$obj"; echo "$seq"; return 0
    fi
    if [[ -z "$(git -C "$dir" ls-remote "$remote" "refs/land-queue/$seq" 2>/dev/null)" ]]; then
      echo "FATAL LAND-QUEUE: the push of refs/land-queue/$seq was refused, not a lost race:" >&2
      printf '%s\n' "$err" | tail -n 20 >&2
      return 1
    fi
  done
  echo "FATAL LAND-QUEUE: no entry after 20 lost races" >&2
  return 1
}

# _spl_land_queue_release <dir> <remote> <seq> <why> - writes <seq>-done once.
# The pusher the hook checks: the train's holder (LT_HOLDER), else AGENT_ID.
# In the train (LT_HOLDER set) it also names the train's live land slot claim
# (LAND_QUEUE_TRAIN): the lease may change hands or go stale during the gate,
# and the train still releases what it landed (R7 c-231 W1), also past the
# claim's cap (R7 c-259 W1, _spl_land_queue_train_claim).
_spl_land_queue_release() {
  local obj tr="" by="${LAND_QUEUE_BY:-${LT_HOLDER:-${AGENT_ID:-}}}"
  [[ -n "${LT_HOLDER:-}" ]] && _spl_land_slot_fetch "$1" "$2" &&
    tr="$(_spl_land_queue_train_claim "$1" "$(_spl_land_slot_now)")"
  obj="$(_spl_land_slot_commit "$1" "land-queue $3 done" "why: $4
at: $(_spl_land_queue_now)
nonce: $$-$RANDOM$RANDOM")" || { echo "FATAL LAND-QUEUE: cannot make the release of $3"; return 1; }
  LAND_QUEUE_BY="$by" LAND_QUEUE_TRAIN="$tr" git -C "$1" push -q "$2" "$obj:refs/land-queue/$3-done" >/dev/null 2>&1 ||
    { echo "FATAL LAND-QUEUE: the release of $3 was refused (released already, or ${by:-no AGENT_ID} is neither its lane nor the live holder here?)"; return 1; }
  echo "OK released land queue entry $3 ($4)"
  _spl_land_queue_prune "$1" "$2"
}

# _spl_land_queue_train - this box's land train as a land slot owner.
_spl_land_queue_train() { _spl_land_slot_owner "land-train@$(spl_box_name)"; }

# _spl_land_queue_train_max - how long a train may run, in seconds: the cron
# row's timeout (LAND_TRAIN_CRON_TIMEOUT_S, default 7200) + 600, its own bound.
_spl_land_queue_train_max() {
  local t="${LAND_TRAIN_CRON_TIMEOUT_S:-7200}"
  [[ "$t" =~ ^[1-9][0-9]{0,4}$ ]] || t=7200
  echo $((t + 600))
}

# _spl_land_queue_train_claim <dir> <now> - the number of this box's land
# train's running claim in the fetched refs/land-slot/*: not released (no
# -done) and made (its own `at`) under _spl_land_queue_train_max ago. Not the
# claim's cap: the train does not renew its claim, and its gate may outlive
# the cap (bisect, up to 3 retries); it releases its claim only when it ends,
# after its land queue releases (R7 c-259 W1). Not the land slot schedule
# either: the release and the hook run without the train's per-box caps
# (LAND_SLOT_BOX_CAPS), so a claim the train runs beside another lane's
# would read as queued there (R7 c-282 W1). The bound counts from `at`: the
# cron row's timeout bounds the whole train, its wait for the slot included.
_spl_land_queue_train_claim() {
  _spl_land_slot_rows "$1" | awk -v now="$2" -v me="$(_spl_land_queue_train)" \
    -v max="$(_spl_land_queue_train_max)" '
    $4 == me && $5 == "-" && $2 <= now && now - $2 < max { s = $1 } END { if (s) print s }'
}

# _spl_land_queue_train_live <dir> <remote> <slot seq> - 0 when that land slot
# claim on the remote is this box's land train's running claim
# (_spl_land_queue_train_claim): past its cap too, never after its release.
_spl_land_queue_train_live() {
  [[ "$3" =~ ^[0-9]{6}$ ]] || return 1
  _spl_land_slot_fetch "$1" "$2" || return 1
  [[ "$(_spl_land_queue_train_claim "$1" "$(_spl_land_slot_now)")" == "$3" ]]
}

# _spl_land_queue_here - 0 and the holder's bare id when the live dispatch
# lease holder is on this machine: the land step (the train) runs there, so
# only there is a prune.
_spl_land_queue_here() {
  spl_lease_init ro >/dev/null 2>&1 || return 1
  spl_lease_conf; spl_lease_read
  _spl_land_queue_holder
}

# _spl_land_queue_prune <dir> <remote> - the land step's prune (SPL-8288), run
# after each release on the holder's box only: deletes every released pair
# (NNNNNN and NNNNNN-done, in one push) whose release is over 24 h old, never
# the top entry (the next number counts from it). The hook passes exactly
# these deletes (_spl_land_queue_hook_prune) and refuses any other.
_spl_land_queue_prune() {
  local dir="$1" remote="$2" top seq at now st
  _spl_land_queue_here >/dev/null || return 0
  _spl_land_queue_fetch "$dir" "$remote" || return 0
  now="$(date +%s)"
  top="$(_spl_land_queue_rows "$dir" | awk 'END { print $1 }')"
  while read -r seq _ _ _ _ st; do
    [[ "$st" == released && "$seq" != "$top" ]] || continue
    at="$(_spl_land_queue_field "$dir" "refs/land-queue/$seq-done" at)"
    [[ "$at" =~ ^[0-9]+$ ]] && (( now - at > 86400 )) || continue
    git -C "$dir" push -q --atomic "$remote" ":refs/land-queue/$seq-done" ":refs/land-queue/$seq" >/dev/null 2>&1 &&
      echo "OK pruned land queue pair $seq (released $(( (now - at) / 3600 )) h ago)"
  done < <(_spl_land_queue_rows "$dir")
  return 0
}

# spl_land_queue_hook <dir> <remote> - the pre-push hook's check (stdin: git's
# ref lines). Every refs/land-queue/* line: a NNNNNN or NNNNNN-done name; a
# delete only as the land step's prune (_spl_land_queue_hook_prune, SPL-8288);
# a new ref (a moved one is refused), above every number on the remote for an
# entry, its entry on the remote and its pusher for a release
# (_spl_land_queue_hook_release); the form; and for an entry (a) to (d) on its
# own lane, sha and go.
# 0 when every such line passes (or there is none); 1 with the refusals.
spl_land_queue_hook() {
  local dir="$1" remote="$2" lines ls r rs seq rc=0 why rl top
  _spl_land_queue_libs
  lines="$(cat)"
  grep -qE '^[^ ]+ [^ ]+ refs/land-queue/' <<<"$lines" || return 0
  # The remote's entries, read at push time: one source for the top and the pairs
  rl="$(git -C "$dir" ls-remote "$remote" 'refs/land-queue/*' 2>/dev/null)" ||
    { echo "land-queue: REFUSED: cannot read refs/land-queue/* on $remote"; return 1; }
  top="$(awk '{ n = $2; sub(/^refs\/land-queue\//, "", n) } n ~ /^[0-9]+$/ && length(n) == 6 && n > t { t = n } END { print t }' <<<"$rl")"
  while read -r _ ls r rs; do
    [[ "${r:-}" == refs/land-queue/* ]] || continue
    seq="${r#refs/land-queue/}"
    if [[ ! "$seq" =~ ^[0-9]{6}(-done)?$ ]]; then why="$r is not refs/land-queue/NNNNNN[-done]"
    elif [[ "${ls:-0}" != *[!0]* ]]; then
      why="$(_spl_land_queue_hook_prune "$dir" "${seq%-done}" "$top" "$lines")" && { echo "land-queue: $r: $why"; continue; }
    elif [[ "${rs:-0}" == *[!0]* ]]; then why="$r exists on $remote (${rs:0:12}): an entry is created once, never moved"
    elif [[ "$seq" == *-done ]]; then
      if ! grep -qE "[[:space:]]refs/land-queue/${seq%-done}\$" <<<"$rl"; then why="no entry ${seq%-done} on $remote to release"
      elif ! _spl_land_queue_form "$dir" "$ls" "land-queue ${seq%-done} done"; then
        why="$r is not an empty-tree, parentless 'land-queue ${seq%-done} done' commit"
      else why="$(_spl_land_queue_hook_release "$dir" "$remote" "${seq%-done}" "$rl")" && { echo "land-queue: $r: $why"; continue; }
      fi
    elif [[ -n "$top" ]] && (( 10#$seq <= 10#$top )); then why="$seq is not above the top entry $top on $remote: a number is used once"
    else why="$(_spl_land_queue_hook_entry "$dir" "$remote" "$ls" "$seq")" && { echo "land-queue: $r: $why"; continue; }
    fi
    echo "land-queue: REFUSED $r: $why"; rc=1
  done <<<"$lines"
  return "$rc"
}

# _spl_land_queue_hook_prune <dir> <seq> <top> <lines> - a delete of entry
# <seq> or its release passes only as the land step's prune: both refs deleted
# in this one push, the release (the remote's, from the -done line) a 'done'
# commit over 24 h old, <seq> below the top (so its number never comes back),
# and the live lease holder on this machine. A hand-typed copy of that delete
# passes too: it removes only a long-released pair, as the step would.
_spl_land_queue_hook_prune() {
  local dir="$1" seq="$2" top="$3" del at
  del="$(awk -v e="refs/land-queue/$2" '$2 !~ /[^0]/ && ($3 == e || $3 == e "-done") { n++ } $2 !~ /[^0]/ && $3 == e "-done" { d = $4 } END { if (n == 2) print d }' <<<"$4")"
  [[ "$del" == *[!0]* ]] || { echo "a delete is only the land step's prune of a released pair: delete $seq and $seq-done together, both on the remote"; return 1; }
  [[ -n "$top" ]] && (( 10#$seq < 10#$top )) || { echo "$seq is the top entry: deleting it lets its number come back"; return 1; }
  _spl_land_queue_form "$dir" "$del" "land-queue $seq done" || { echo "the remote's $seq-done is no 'land-queue $seq done' commit here (fetch refs/land-queue/* first)"; return 1; }
  at="$(_spl_land_queue_field "$dir" "$del" at)"
  [[ "$at" =~ ^[0-9]+$ ]] && (( $(date +%s) - at > 86400 )) || { echo "$seq was released under 24 h ago (at ${at:-?}): too new to prune"; return 1; }
  _spl_land_queue_here >/dev/null || { echo "no live dispatch lease holder on this machine: only the land step on the holder's box prunes"; return 1; }
  echo "the land step's prune of the released pair $seq (released $(( ($(date +%s) - at) / 3600 )) h ago)"
}

# _spl_land_queue_hook_release <dir> <remote> <seq> <ls-remote lines> - a
# release of entry <seq> passes only from the live holder on this machine (a
# hand drain), this box's land train while its land slot claim
# (LAND_QUEUE_TRAIN) is running (it landed the entry; the lease may have moved or
# gone stale meanwhile, R7 c-231 W1), or the entry's own lane: the pusher is
# LAND_QUEUE_BY, else AGENT_ID. So no lane takes another's place out of the
# line (R7 c-143 W1). The holder goes first: it releases even an entry with
# no readable lane line (R7 c-231 N1).
_spl_land_queue_hook_release() {
  local by="${LAND_QUEUE_BY:-${AGENT_ID:-}}" e lane h
  [[ "$by" =~ ^[a-z]-[0-9]{3}$ ]] || { echo "no pusher id (AGENT_ID, got '$by'): only the entry's lane or the live holder releases it"; return 1; }
  h="$(_spl_land_queue_here 2>/dev/null)" && [[ "$by" == "$h" ]] && { echo "released by the live holder $by"; return 0; }
  [[ -n "${LAND_QUEUE_TRAIN:-}" ]] && _spl_land_queue_train_live "$1" "$2" "$LAND_QUEUE_TRAIN" &&
    { echo "released by the land train ($by, land slot $LAND_QUEUE_TRAIN running)"; return 0; }
  e="$(awk -v r="refs/land-queue/$3" '$2 == r { print $1; exit }' <<<"$4")"
  lane="$(_spl_land_queue_field "$1" "$e" lane)"
  [[ -n "$lane" ]] || { echo "the remote's entry $3 cannot be read here (fetch refs/land-queue/* first)"; return 1; }
  [[ "$(_spl_land_slot_owner "$by@$(spl_box_name)")" == "$lane" ]] && { echo "released by its own lane $by"; return 0; }
  echo "$by is neither the lane of $3 ($(_spl_land_slot_shown "$lane")) nor the live dispatch lease holder on this machine, nor this box's land train"; return 1
}

# _spl_land_queue_hook_entry <dir> <remote> <commit> <seq> - an entry pushed
# by hand or by the action: its form, then (a) to (d) on its own fields.
_spl_land_queue_hook_entry() {
  local lane sha go
  _spl_land_queue_form "$1" "$3" "land-queue $4" || { echo "not an empty-tree, parentless 'land-queue $4' commit"; return 1; }
  lane="$(_spl_land_queue_field "$1" "$3" lane)"; sha="$(_spl_land_queue_field "$1" "$3" sha)"; go="$(_spl_land_queue_field "$1" "$3" go)"
  [[ "$lane" =~ ^[a-z]-[0-9]{3}@box-[0-9a-f]{8}$ && "$sha" =~ ^[0-9a-f]{40}$ && "$go" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] ||
    { echo "its lane / sha / go lines are missing or malformed"; return 1; }
  _spl_land_queue_verify "$1" "$2" "$lane" "$sha" "$go"
}
