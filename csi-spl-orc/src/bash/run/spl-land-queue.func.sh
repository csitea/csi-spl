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
# @description every box reads it. Only a GO lands, and the land train is the
# @description one gate (SPL-9450): it checks every entry again on the dispatch
# @description lease holder's machine before it rides. There, an entry is
# @description refused unless (a) the go message is a `GO <sha>` to that lane
# @description from a dispatch seat of this machine (the holder, LEASE_MASTER
# @description or LEASE_FAILOVER: the seats swap the lease) in its outbox, or
# @description the review msg a LANDER row names (a lander of the sha), (b)
# @description automation.log has the PASS row review-go writes with that GO
# @description and no reviewer's newest VERDICT row of the sha is a FAIL, (c) the GO's
# @description sha equals the entry's and the row's, and (d) the sha is not on
# @description <remote>/master yet. A WAIT row, an owner-go hold (no GO, no
# @description PASS row) and a post-land PASS of a landed docs-only sha are
# @description therefore refused. Off the holder's machine (a live lease held
# @description on another one) an enqueue checks the form, the lane and (d)
# @description and says `queued, NOT checked`: the GO and the rows are not
# @description there, the train checks them, and a forged entry costs only its
# @description place in line. The
# @description pre-push hook runs the same check on every refs/land-queue/*
# @description push (spl_land_queue_hook) and refuses a moved or deleted entry
# @description (SPL-8288: a delete would drop another lane's place in line, and
# @description the top entry's number would be taken again).
# @description LAND_QUEUE_CMD=show (default) lists the entries; enqueue and
# @description release are dry runs unless DRY_RUN=0; check runs (a)..(d) for
# @description LAND_QUEUE_LANE / _SHA / _GO and writes nothing. A lane is
# @description written as <id>@box-<8 hex> (the box name hashed), as in a land
# @description slot claim: the public origin's message hygiene refuses a box.
# @param LAND_QUEUE_CMD (optional) - show (default) | enqueue | release | check
# @param LAND_QUEUE_GO (optional) - enqueue / check: the GO message id (a uuid); needed for both
# @param LAND_QUEUE_SHA (optional) - enqueue / check: the GO'd sha, default HEAD
# @param LAND_QUEUE_LANE (optional) - enqueue / check: the lane, <id> (a lane of this box) or <id>@<box>, default AGENT_ID
# @param LAND_QUEUE_SEQ (optional) - release: the entry number, NNNNNN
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
  # shellcheck source=/dev/null
  declare -F spl_review_verdict_newest >/dev/null || source "$d/spl-review-verdict.func.sh"
}

# _spl_land_queue_put <dir> <remote> <check|enqueue> <dry> - the enqueue (or
# the check alone): validates the inputs, runs (a)..(d), then claims a number.
# A new entry writes the lane's phase wait-land on the fleet lane map
# (spl_lane_phase_set, spec 206 F4 row R14b): the lane only waits for the
# train, so the box pick does not count it. Its row on the lane's box (a
# bare lane is a lane of this box: the same agent is the same id AND the same
# box, SPL-8524); a failed write never fails the enqueue (LANE_PHASE_OFF=1
# writes none).
_spl_land_queue_put() {
  local dir="$1" remote="$2" go="${LAND_QUEUE_GO:-}" lane="${LAND_QUEUE_LANE:-${AGENT_ID:-}}" box sha who why seq
  [[ "$go" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { echo "FATAL LAND-QUEUE: LAND_QUEUE_GO must be the GO message id (a uuid), got '$go'"; return 1; }
  [[ "$lane" =~ ^[a-z]-[0-9]{3}(@[a-z0-9][a-z0-9-]{0,31})?$ ]] ||
    { echo "FATAL LAND-QUEUE: the lane (LAND_QUEUE_LANE, else AGENT_ID) must be <id> or <id>@<box>, got '$lane'"; return 1; }
  box="$(spl_box_name)"; [[ "$lane" == *@* ]] && box="${lane##*@}"
  lane="${lane%@*}"
  sha="$(git -C "$dir" rev-parse -q --verify "${LAND_QUEUE_SHA:-HEAD}^{commit}")" || { echo "FATAL LAND-QUEUE: '${LAND_QUEUE_SHA:-HEAD}' is no commit here"; return 1; }
  who="$(_spl_land_slot_owner "$lane@$box")"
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
  { declare -F spl_lane_phase_set >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-lane-phase.func.sh"; } && spl_lane_phase_set "$lane" wait-land "$box"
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
# SPL-10288: ONE for-each-ref reads every entry (type, tree, parents, subject,
# message) and bash builtins parse it, so a call costs the same few processes
# however long the queue is; it was ~13 per entry. An entry or a done ref that
# is not a commit is read the old way (_spl_land_queue_row_slow).
_spl_land_queue_rows() {
  local empty r ty tr pa su msg seq lane sha go at st i
  local -a ref=() typ=() tree=() par=() subj=() body=()
  local -A kind=()
  empty="$(git -C "$1" mktree </dev/null)"
  while IFS= read -r -d '' r && IFS= read -r -d '' ty && IFS= read -r -d '' tr && IFS= read -r -d '' pa &&
    IFS= read -r -d '' su && IFS= read -r -d '' msg; do
    r="${r#$'\n'}"; kind[$r]="$ty"
    ref+=("$r") typ+=("$ty") tree+=("$tr") par+=("$pa") subj+=("$su") body+=("$msg")
  done < <(git -C "$1" for-each-ref --format='%(refname)%00%(objecttype)%00%(tree)%00%(parent)%00%(subject)%00%(contents)%00' 'refs/land-queue/')
  for i in "${!ref[@]}"; do
    seq="${ref[i]##*/}"
    [[ "$seq" =~ ^[0-9]{6}$ ]] || continue
    [[ "${typ[i]}" == commit && "${kind[${ref[i]}-done]:-commit}" == commit ]] || { _spl_land_queue_row_slow "$1" "${ref[i]}"; continue; }
    lane="$(_spl_land_queue_msg_field "${body[i]}" lane)"; sha="$(_spl_land_queue_msg_field "${body[i]}" sha)"
    go="$(_spl_land_queue_msg_field "${body[i]}" go)"; at="$(_spl_land_queue_msg_field "${body[i]}" at)"
    st=queued
    [[ -n "$empty" && "${tree[i]}" == "$empty" && -z "${par[i]}" && "${subj[i]}" == "land-queue $seq" && "$sha" =~ ^[0-9a-f]{40}$ ]] || st=bad
    [[ -n "${kind[${ref[i]}-done]:-}" ]] && st=released
    echo "$seq ${lane:--} ${sha:--} ${go:--} ${at:--} $st"
  done
}

# _spl_land_queue_msg_field <message> <key> - _spl_land_queue_field on a message in hand, builtins only.
_spl_land_queue_msg_field() {
  local l
  while IFS= read -r l || [[ -n "$l" ]]; do
    [[ "$l" == "$2: "* ]] && { printf '%s\n' "${l#"$2: "}"; return 0; }
  done <<<"$1"
}

# _spl_land_queue_row_slow <dir> <ref> - one row, read entry by entry.
_spl_land_queue_row_slow() {
  local seq="${2##*/}" lane sha go at st
  lane="$(_spl_land_queue_field "$1" "$2" lane)"; sha="$(_spl_land_queue_field "$1" "$2" sha)"
  go="$(_spl_land_queue_field "$1" "$2" go)"; at="$(_spl_land_queue_field "$1" "$2" at)"
  st=queued
  _spl_land_queue_form "$1" "$2" "land-queue $seq" && [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || st=bad
  git -C "$1" rev-parse -q --verify "$2-done^{commit}" >/dev/null && st=released
  echo "$seq ${lane:--} ${sha:--} ${go:--} ${at:--} $st"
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

# _spl_land_queue_verify <dir> <remote> <lane id@box-tag> <sha> <go> [strict]
# - the only-a-GO check. On the holder's machine (a) to (d); off it, with a
# live lease, (d) alone and `queued, NOT checked` (the train checks the rest
# there); `strict` (the train) refuses that. Prints what it found; 1 with the
# first refusal.
_spl_land_queue_verify() {
  local dir="$1" remote="$2" lane="$3" sha="$4" go="$5" holder why no rc=0
  spl_lease_init ro >/dev/null 2>&1 || { echo "(a) the dispatch lease cannot be read"; return 1; }
  spl_lease_conf; spl_lease_read
  holder="$(_spl_land_queue_holder)" || rc=$?
  if (( rc == 2 )) && [[ "${6:-}" != strict ]]; then
    why="$(_spl_land_queue_unlanded "$dir" "$remote" "$sha")" || { echo "$why"; return 1; }
    echo "queued, NOT checked: the dispatch lease is held by $LH on another machine; the land train checks the GO, the PASS row and the newest verdict of ${sha:0:12} there before it rides (not on $remote/master)"
    return 0
  fi
  (( rc == 0 )) || { echo "$holder"; return 1; }
  why="$(_spl_land_queue_proof "$holder" "$lane" "$sha" "$go")" || { echo "$why"; return 1; }
  no="$(_spl_land_queue_failed "$sha")" && { echo "$no"; return 1; }
  no="$(_spl_land_queue_unlanded "$dir" "$remote" "$sha")" || { echo "$no"; return 1; }
  echo "$why, not on $remote/master"
}

# _spl_land_queue_proof <holder> <lane id@box-tag> <sha> <go> - (a) to (c):
# a GO in the outbox of a dispatch seat of this machine, else the LANDER row
# of the review msg <go>. Prints what it found; 1 with the reason.
_spl_land_queue_proof() {
  local holder="$1" lane="$2" sha="$3" go="$4" f gosha author row
  f="$(_spl_land_queue_go_file "$holder" "$go")"
  if [[ -z "$f" ]]; then
    row="$(_spl_land_queue_lander_row "$go")"
    [[ -n "$row" ]] || { echo "(a) no message $go in the outbox of a dispatch seat of this machine ($(_spl_land_queue_seats "$holder" | paste -sd, -)) and no LANDER row names it (a GO sent while the lease was on another box is not here: ask the holder for a GO)"; return 1; }
    read -r _ _ _ _ author gosha _ <<<"$row"
    [[ "$gosha" == "$sha" ]] || { echo "(c) the LANDER row of review $go is for ${gosha:0:12}, not the entry's ${sha:0:12}"; return 1; }
    _spl_land_queue_pass_row "$author" "$sha" "$go" || { echo "(b) automation.log has no PASS row of review $go for $author ${sha:0:12}"; return 1; }
    echo "LANDER of review $go for ${sha:0:12} (author $author, its PASS row), queued by $(_spl_land_slot_shown "$lane")"; return 0
  fi
  gosha="$(_spl_land_queue_go "$f" "$holder" "$go" "$lane")" || { echo "$gosha"; return 1; }
  [[ "$gosha" == "$sha" ]] || { echo "(c) GO $go is for ${gosha:0:12}, not the entry's ${sha:0:12}"; return 1; }
  _spl_land_queue_pass_row "${lane%@*}" "$sha" ||
    { echo "(b) automation.log has no PASS row for ${lane%@*} ${sha:0:12} (a WAIT row or an owner-go hold sends no GO)"; return 1; }
  echo "GO $go from $(_spl_land_queue_field_of "$f" from) to $(_spl_land_slot_shown "$lane") for ${sha:0:12}, its PASS row"
}

# _spl_land_queue_holder - after spl_lease_read (LH, LT): the bare id of the
# live dispatch lease holder of this machine; 1 with the reason when there is
# none or it is stale, 2 when it is held on another machine (its outboxes and
# automation.log are not here).
_spl_land_queue_holder() {
  local age
  age=$(( $(spl_lease_now) - LT ))
  if [[ "$LH" == none || "$LT" == 0 ]] || (( age > LEASE_STALE )); then
    echo "(a) no live dispatch lease holder (${LH:-none}, ${age} s): no GO can be checked"; return 1
  fi
  spl_lease_remote && { echo "(a) the dispatch lease is held by $LH on another machine: the GO and the PASS row are checked where the holder is"; return 2; }
  spl_lease_holder_id
}

# _spl_land_queue_seats <holder> - the dispatch seats of this machine whose
# GO counts, one per line: the holder, then LEASE_MASTER and LEASE_FAILOVER
# (lease.conf). The two swap the lease every 30 min, so a GO the former
# holder sent stays a GO (SPL-9450).
_spl_land_queue_seats() {
  printf '%s\n' "$1" "${LEASE_MASTER:-}" "${LEASE_FAILOVER:-}" | awk '/^[A-Za-z0-9_-]+$/ && !seen[$0]++'
}

# _spl_land_queue_go_file <holder> <go> - the outbox file of message <go> of
# a dispatch seat of this machine, the seat's own outbox; empty when none.
_spl_land_queue_go_file() {
  local s c
  while read -r s; do
    for c in "${SPOOL_ROOT:-/var/spool-hub}/$s/outbox/"*"-${2:0:8}.json"; do
      [[ -f "$c" ]] && grep -qF "\"$2\"" "$c" 2>/dev/null && { echo "$c"; return 0; }
    done
  done < <(_spl_land_queue_seats "$1")
}

# _spl_land_queue_field_of <file> <key> - a message's field, first line.
_spl_land_queue_field_of() {
  python3 -c 'import json,sys
v = json.load(open(sys.argv[1])).get(sys.argv[2]) or ""
print(str(v).splitlines()[0] if v else "")' "$1" "$2" 2>/dev/null
}

# _spl_land_queue_go <file> <holder> <go> <lane id@box-tag> - prints the sha
# of the GO message <go> (in <file>, a dispatch seat's outbox) when it is from
# that seat to that lane: the same agent id on the same box (a bare `to` is a
# lane of the holder's box); 1 with the reason otherwise.
_spl_land_queue_go() {
  local f="$1" out from to kind body sha seat
  seat="${f%/outbox/*}"; seat="${seat##*/}"
  out="$(python3 -c 'import json,sys
m = json.load(open(sys.argv[1]))
if m.get("msg_id") != sys.argv[2]: sys.exit(1)
print("\t".join(str(m.get(k, "")).replace("\t", " ").splitlines()[0] if m.get(k) else "-" for k in ("from", "to", "kind", "body")))' "$f" "$3" 2>/dev/null)" ||
    { echo "(a) message $3 in the outbox of $seat cannot be read"; return 1; }
  IFS=$'\t' read -r from to kind body <<<"$out"
  [[ "${from%@*}" == "$seat" ]] || { echo "(a) message $3 is from $from, not the dispatch seat $seat whose outbox holds it (the lease holder $2)"; return 1; }
  [[ "$to" == *@* ]] || to="$to@$(_spl_land_queue_holder_box)"
  # ids repeat across boxes (roles 001-003 everywhere, 004-999 per box): a GO
  # to c-002@<box A> never counts for c-002@<box B> (SPL-8524); the holder enqueues
  # an author on another box as LAND_QUEUE_LANE=<id>@<box>
  [[ "$(_spl_land_slot_owner "$to")" == "$4" ]] || { echo "(a) message $3 is to $to, not the lane $(_spl_land_slot_shown "$4") of this entry"; return 1; }
  [[ "$body" =~ ^GO\ ([0-9a-f]{40})($|[^0-9a-f]) ]] || { echo "(a) message $3 is no GO <sha> (kind $kind)"; return 1; }
  sha="${BASH_REMATCH[1]}"
  echo "$sha"
}

# _spl_land_queue_holder_box - the box of the lease holder (LH after
# _spl_land_queue_holder): its @<box>, else this machine's box name.
_spl_land_queue_holder_box() {
  if [[ "$LH" == *@* ]]; then echo "${LH##*@}"; else spl_box_name; fi
}

# _spl_land_queue_pass_row <lane> <sha> [review msg] - 0 when automation.log
# holds the PASS row `PASS <ts> <msg> <task> <lane> <reviewer> <sha>` for that
# lane and sha (and that review msg).
_spl_land_queue_pass_row() {
  awk -v a="$1" -v s="$2" -v m="${3:-}" '$1 == "PASS" && NF == 7 && $5 == a && $7 == s && (m == "" || $3 == m) { f = 1 } END { exit !f }' \
    "$LEASE_DIR/automation.log" 2>/dev/null
}

# _spl_land_queue_failed <sha> - 0 (prints why) when a FAIL of the sha stands,
# any form (spl_review_verdict_newest: the one reader of the VERDICT rows
# review-go writes), or when the rows cannot be read (`cannot`: the train
# leaves the entry queued); 1 when no FAIL stands.
_spl_land_queue_failed() {
  local out v m r form
  out="$(spl_review_verdict_newest "$LEASE_DIR/automation.log" "$1")" || { echo "(b) ${out:-cannot read the review verdicts}"; return 0; }
  read -r v m r form <<<"$out"
  [[ "$v" == FAIL ]] || return 1
  echo "(b) the newest review verdict of ${1:0:12} is a FAIL ($form) from $r, review msg $m: only a newer PASS of $r on this sha clears it"
}

# _spl_land_queue_lander_row <review msg> - the newest LANDER row of it
# (spl-review-go-lander.func.sh: `LANDER <ts> <msg> <task> <author> <sha>
# <issue> <patch-id> <slug> <ask>`), empty when none.
_spl_land_queue_lander_row() {
  awk -v m="$1" '$1 == "LANDER" && NF == 10 && $3 == m { r = $0 } END { if (r != "") print r }' "$LEASE_DIR/automation.log" 2>/dev/null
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

# _spl_land_queue_release <dir> <remote> <seq> <why> [<base>..<top>] - writes
# <seq>-done once; the train names the landed range of the entry in it, for a
# lane on another box (its PUSH_CMD=status reads it, SPL-9450).
_spl_land_queue_release() {
  local obj
  obj="$(_spl_land_slot_commit "$1" "land-queue $3 done" "why: $4${5:+
range: $5}
at: $(_spl_land_queue_now)
nonce: $$-$RANDOM$RANDOM")" || { echo "FATAL LAND-QUEUE: cannot make the release of $3"; return 1; }
  git -C "$1" push -q "$2" "$obj:refs/land-queue/$3-done" >/dev/null 2>&1 ||
    { echo "FATAL LAND-QUEUE: the release of $3 was refused (released already?)"; return 1; }
  echo "OK released land queue entry $3 ($4)"
}

# spl_land_queue_hook <dir> <remote> - the pre-push hook's check (stdin: git's
# ref lines). Every refs/land-queue/* line: a NNNNNN or NNNNNN-done name, a
# new ref (a moved one and a delete are refused: nothing deletes an entry or
# a release, SPL-8288), the
# entry's form, and for an entry (a) to (d) on its own lane, sha and go.
# 0 when every such line passes (or there is none); 1 with the refusals.
spl_land_queue_hook() {
  local dir="$1" remote="$2" ls r rs seq rc=0 why
  _spl_land_queue_libs
  while read -r _ ls r rs; do
    [[ "${r:-}" == refs/land-queue/* ]] || continue
    seq="${r#refs/land-queue/}"
    if [[ "${ls:-0}" != *[!0]* ]]; then why="$r is deleted: an entry or a release is never deleted, a lane's place in line is not taken by hand"
    elif [[ ! "$seq" =~ ^[0-9]{6}(-done)?$ ]]; then why="$r is not refs/land-queue/NNNNNN[-done]"
    elif [[ "${rs:-0}" == *[!0]* ]]; then why="$r exists on $remote (${rs:0:12}): an entry is created once, never moved"
    elif [[ "$seq" == *-done ]]; then
      _spl_land_queue_form "$dir" "$ls" "land-queue ${seq%-done} done" && continue
      why="$r is not an empty-tree, parentless 'land-queue ${seq%-done} done' commit"
    else why="$(_spl_land_queue_hook_entry "$dir" "$remote" "$ls" "$seq")" && { echo "land-queue: $r: $why"; continue; }
    fi
    echo "land-queue: REFUSED $r: $why"; rc=1
  done
  return "$rc"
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
