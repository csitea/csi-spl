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
# @description and the row's, and (d) the sha is not on <remote>/master yet.
# @description Off the holder's machine (SPL-9450) (a) is the GO's row on the
# @description hub, from the holder's box, whose body hash the lane's own copy
# @description matches, and (b) is left to the train, on the holder's machine. A
# @description WAIT row, an owner-go hold (no GO, no PASS row) and a post-land
# @description PASS of a landed docs-only sha are therefore refused. The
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
  local dir="$1" remote="$2" lane="$3" sha="$4" go="$5" holder gosha why rc=0
  # from lease.conf only (spl_lease_conf keeps a value the caller set)
  # shellcheck disable=SC2034 # LEASE_MACHINE: read by spl_lease_remote
  local LEASE_ENV="" LEASE_TENANT="" LEASE_FLEET="" LEASE_DESK_BOX="" LEASE_MACHINE=""
  spl_lease_init ro >/dev/null 2>&1 || { echo "(a) the dispatch lease cannot be read"; return 1; }
  spl_lease_conf; spl_lease_read
  holder="$(_spl_land_queue_holder any)" || rc=$?
  if (( rc == 3 )); then _spl_land_queue_verify_hub "$dir" "$remote" "$lane" "$sha" "$go"; return; fi
  (( rc == 0 )) || { echo "$holder"; return 1; }
  if ! compgen -G "${SPOOL_ROOT:-/var/spool-hub}/$holder/outbox/*-${go:0:8}.json" >/dev/null &&
    [[ -n "$(_spl_land_queue_lander_row "$go")" ]]; then
    _spl_land_queue_lander "$dir" "$remote" "$lane" "$sha" "$go"; return
  fi
  gosha="$(_spl_land_queue_go "$holder" "$go" "$lane")" || { echo "$gosha"; return 1; }
  [[ "$gosha" == "$sha" ]] || { echo "(c) GO $go is for ${gosha:0:12}, not the entry's ${sha:0:12}"; return 1; }
  _spl_land_queue_pass_row "${lane%@*}" "$sha" ||
    { echo "(b) automation.log has no PASS row for ${lane%@*} ${sha:0:12} (a WAIT row or an owner-go hold sends no GO)"; return 1; }
  why="$(_spl_land_queue_failed "${lane%@*}" "$sha")" && { echo "$why"; return 1; }
  why="$(_spl_land_queue_unlanded "$dir" "$remote" "$sha")" || { echo "$why"; return 1; }
  echo "GO $go from $holder to $(_spl_land_slot_shown "$lane") for ${sha:0:12}, its PASS row, not on $remote/master"
}

# _spl_land_queue_holder [any] - after spl_lease_read (LH, LT): the bare id of
# the live dispatch lease holder of this machine; 1 with the reason when there
# is none, it is stale or it is held on another machine (its outbox and
# automation.log are not here). With `any`, a live holder on another machine
# is rc 3 (the hub check, _spl_land_queue_verify_hub); the train never asks.
_spl_land_queue_holder() {
  local age
  age=$(( $(spl_lease_now) - LT ))
  if [[ "$LH" == none || "$LT" == 0 ]] || (( age > LEASE_STALE )); then
    echo "(a) no live dispatch lease holder (${LH:-none}, ${age} s): no GO can be checked"; return 1
  fi
  if spl_lease_remote; then
    [[ "${1:-}" == any ]] && { echo "$LH"; return 3; }
    echo "(a) the dispatch lease is held by $LH on another machine: enqueue where its GO and PASS row are"; return 1
  fi
  spl_lease_holder_id
}

# _spl_land_queue_verify_hub <dir> <remote> <lane id@box-tag> <sha> <go> - the
# check off the holder's machine (SPL-9450), after spl_lease_read (LH =
# <holder>@<its box>). (a) the hub's row of <go>: from the holder on the
# holder's box (the hub stores a box's send only when
# its from_box is the box whose signed hello opened the socket: a lane here
# cannot write it), to this lane, no copy; its body is the lane's own spool
# copy only when its hub form, sha256("from_agent: <from>\n" + body), starts
# with the row's body_sha256_16: a copy a lane wrote itself does not match.
# (c) and (d) as on the holder's machine. (b), the PASS row, is only in the
# holder's automation.log: the train checks it there again before the entry
# rides, and a miss sends the lane back.
_spl_land_queue_verify_hub() {
  local why lw rc=0
  why="$(_spl_land_queue_verify_hub_go "$@")" && { echo "$why"; return 0; }
  lw="$(_spl_land_queue_placed "$3" "$(_spl_land_queue_lander_ask "$4")" "-" "$4")" || rc=$?
  (( rc == 2 )) && { echo "$why"; return 1; }
  (( rc == 3 )) && { echo "$why; nor is a lander's placement proven: $lw"; return 1; }
  (( rc == 0 )) || { echo "$lw"; return 1; }
  why="$(_spl_land_queue_unlanded "$1" "$2" "$4")" || { echo "$why"; return 1; }
  echo "LANDER of ${4:0:12}: $(_spl_land_slot_shown "$3") $lw; (b) its LANDER and PASS rows: the train checks them on ${LH##*@}"
}

# _spl_land_queue_verify_hub_go <dir> <remote> <lane> <sha> <go> - the GO path
# of _spl_land_queue_verify_hub (above).
_spl_land_queue_verify_hub_go() {
  local lane="$3" sha="$4" go="$5" row fb fid tb ti cf hash body why
  row="$(_spl_land_queue_hub_row "$go")" || { echo "(a) GO $go cannot be read on the hub (holder $LH on another machine)"; return 1; }
  IFS=$'\t' read -r fb fid tb ti cf hash < <(jq -r '[.from_box, .from_id, .to_box, .to_id, (.copied_from // "-"), .body_sha256_16] | map(tostring) | join("\t")' <<<"$row" 2>/dev/null)
  [[ "$cf" == - ]] || { echo "(a) message $go on the hub is a copy of $cf, nobody's GO"; return 1; }
  [[ "$fid@$fb" == "$LH" ]] || { echo "(a) message $go on the hub is from $fid@$fb, not the lease holder $LH"; return 1; }
  [[ "$(_spl_land_slot_owner "$ti@$tb")" == "$lane" ]] || { echo "(a) message $go is to $ti@$tb, not the lane $(_spl_land_slot_shown "$lane") of this entry"; return 1; }
  body="$(_spl_land_queue_spool_body "$ti" "$go" "$fid@$fb" "$hash")" ||
    { echo "(a) no copy of $go in the spool of $ti here matches the hub's body (sha256 $hash): not the holder's GO"; return 1; }
  [[ "$body" =~ ^GO\ ([0-9a-f]{40})($|[^0-9a-f]) ]] || { echo "(a) message $go is no GO <sha>"; return 1; }
  [[ "${BASH_REMATCH[1]}" == "$sha" ]] || { echo "(c) GO $go is for ${BASH_REMATCH[1]:0:12}, not the entry's ${sha:0:12}"; return 1; }
  why="$(_spl_land_queue_unlanded "$1" "$2" "$sha")" || { echo "$why"; return 1; }
  echo "GO $go from $LH (its hub row and body hash) to $(_spl_land_slot_shown "$lane") for ${sha:0:12}, not on $2/master; (b) its PASS row: the train checks it on ${LH##*@}"
}

# _spl_land_queue_test - 0 when the test seams (LAND_QUEUE_HUB_CMD,
# LAND_QUEUE_ASKS_CMD, ASKS_HUB_CMD, LANE_HUB_CMD) count: under SPOOL_TEST=1,
# never on the live spool root.
_spl_land_queue_test() {
  [[ "${SPOOL_TEST:-}" == 1 && "$(readlink -m -- "${SPOOL_ROOT:-/var/spool-hub}")" != "$(readlink -m -- /var/spool-hub)" ]]
}

# _spl_land_queue_hub_row <msg> - the hub's messages row of <msg>, one JSON
# line, read only, no body: LAND_QUEUE_HUB_CMD <msg> (tests), else
# do_spl_db_message_show in lease.conf's LEASE_ENV / LEASE_TENANT.
_spl_land_queue_hub_row() {
  local out
  if [[ -n "${LAND_QUEUE_HUB_CMD:-}" ]] && _spl_land_queue_test; then
    out="$($LAND_QUEUE_HUB_CMD "$1" 2>/dev/null)" || return 1
  else
    [[ -n "${LEASE_ENV:-}" && -n "${LEASE_TENANT:-}" ]] || return 1
    out="$(cd "${BASH_SOURCE[0]%/*}/../../.." && ENV="$LEASE_ENV" TENANT_ID="$LEASE_TENANT" MSG_ID="$1" RUN_STDOUT_IS_DATA=1 \
      timeout 60 ./run -a do_spl_db_message_show 2>/dev/null)" || return 1
  fi
  grep -m1 '^{' <<<"$out"
}

# _spl_land_queue_spool_body <lane id> <msg> <from> <hash16> - the first line
# of the body of the copy of <msg> in that lane's inbox or archive on this
# box whose hub form hashes to <hash16>; 1 when none does.
_spl_land_queue_spool_body() {
  python3 -c 'import glob, hashlib, json, os, sys
root, lane, mid, frm, want = sys.argv[1:]
for d in ("inbox", "archive"):
    for f in glob.glob(os.path.join(root, lane, d, "*-" + mid[:8] + ".json")):
        try:
            m = json.load(open(f, encoding="utf-8"))
        except (OSError, ValueError):
            continue
        b = m.get("body") if isinstance(m, dict) and m.get("msg_id") == mid else None
        if not isinstance(b, str) or len(want) != 16:
            continue
        for form in ("from_agent: " + frm + "\n" + b, b):
            if hashlib.sha256(form.encode("utf-8")).hexdigest()[:16] == want:
                sys.stdout.write(b.splitlines()[0] if b else "")
                sys.exit(0)
sys.exit(1)' "${SPOOL_ROOT:-/var/spool-hub}" "$1" "$2" "$3" "$4"
}

# _spl_land_queue_go <holder> <go> <lane id@box-tag> - prints the sha of the
# GO message <go> in the holder's outbox when it is from the holder to that
# lane: the same agent id on the same box (a bare `to` is a lane of the
# holder's box); 1 with the reason otherwise.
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
  # ids repeat across boxes (roles 001-003 everywhere, 004-999 per box): a GO
  # to c-002@<box A> never counts for c-002@<box B> (SPL-8524); the holder enqueues
  # an author on another box as LAND_QUEUE_LANE=<id>@<box>
  [[ "$(_spl_land_slot_owner "$to")" == "$3" ]] || { echo "(a) message $2 is to $to, not the lane $(_spl_land_slot_shown "$3") of this entry"; return 1; }
  [[ "$body" =~ ^GO\ ([0-9a-f]{40})($|[^0-9a-f]) ]] || { echo "(a) message $2 is no GO <sha> (kind $kind)"; return 1; }
  sha="${BASH_REMATCH[1]}"
  echo "$sha"
}

# _spl_land_queue_holder_box - the box of the lease holder (LH after
# _spl_land_queue_holder): its @<box>, else this machine's box name.
_spl_land_queue_holder_box() {
  if [[ "$LH" == *@* ]]; then echo "${LH##*@}"; else spl_box_name; fi
}

# _spl_land_queue_pass_row <lane> <sha> [msg] - 0 when automation.log holds the
# PASS row `PASS <ts> <msg> <task> <lane> <reviewer> <sha>` for that lane and
# sha (and that review msg).
_spl_land_queue_pass_row() {
  awk -v a="$1" -v s="$2" -v m="${3:-}" '$1 == "PASS" && NF == 7 && $5 == a && $7 == s && (m == "" || $3 == m) { f = 1 } END { exit !f }' \
    "$LEASE_DIR/automation.log" 2>/dev/null
}

# _spl_land_queue_failed <lane> <sha> [msg] - 0 (prints why) when review-go
# logged a FAIL for <sha> (`<ts> review-go <msg> action=refused rc=1 ...
# why=REVIEW FAIL from <reviewer> for <sha 12>`) below the newest PASS row of
# that lane, sha (and msg): the log is append-only, a later line is newer.
_spl_land_queue_failed() {
  awk -v a="$1" -v s="$2" -v m="${3:-}" '
    $1 == "PASS" && NF == 7 && $5 == a && $7 == s && (m == "" || $3 == m) { f = "" }
    $2 == "review-go" && $4 == "action=refused" && $5 == "rc=1" && match($0, / why=REVIEW FAIL from [^ ]+ for /) &&
      substr($0, RSTART + RLENGTH, 12) == substr(s, 1, 12) { f = $3 }
    END { if (f != "") print "(b) review msg " f " is a FAIL for " substr(s, 1, 12) ", newer than its PASS row"; exit f == "" }' \
    "$LEASE_DIR/automation.log" 2>/dev/null
}

# _spl_land_queue_lander_row <review msg> - the newest LANDER row of it
# (spl-review-go-lander.func.sh: `LANDER <ts> <msg> <task> <author> <sha>
# <issue> <patch-id> <slug> <ask>`), empty when none.
_spl_land_queue_lander_row() {
  awk -v g="$1" '$1 == "LANDER" && NF == 10 && $3 == g { r = $0 } END { print r }' "$LEASE_DIR/automation.log" 2>/dev/null
}

# _spl_land_queue_lander <dir> <remote> <lane> <sha> <go> - on the holder's
# machine, an entry of a lander (SPL-9450): its author exited, so the GO went
# to nobody and the PASS row names the author. <go> is the review msg. The
# proof is what review-go and the hub wrote, never the lander's brief or
# inbox: the LANDER row of <go> is for <sha>, the PASS row of <go> names its
# author and <sha>, and the row's ask was placed as this lane on the hub.
_spl_land_queue_lander() {
  local lane="$3" sha="$4" go="$5" author lsha slug ask why pw
  read -r _ _ _ _ author lsha _ _ slug ask <<<"$(_spl_land_queue_lander_row "$go")"
  [[ "$lsha" == "$sha" ]] || { echo "(c) the LANDER row of review $go is for ${lsha:0:12}, not the entry's ${sha:0:12}"; return 1; }
  _spl_land_queue_pass_row "$author" "$sha" "$go" || { echo "(b) automation.log has no PASS row of review $go for $author ${sha:0:12}"; return 1; }
  why="$(_spl_land_queue_failed "$author" "$sha" "$go")" && { echo "$why"; return 1; }
  pw="$(_spl_land_queue_placed "$lane" "$ask" "$slug" "$sha")" || { echo "${pw:-(a) ask $ask: no placement}"; return 1; }
  why="$(_spl_land_queue_unlanded "$1" "$2" "$sha")" || { echo "$why"; return 1; }
  echo "LANDER of review $go for ${sha:0:12} (author $author, its PASS row): $(_spl_land_slot_shown "$lane") $pw, not on $2/master"
}

# _spl_land_queue_lander_ask <sha> - the id review-go gives the lander's ask.
_spl_land_queue_lander_ask() {
  python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-review-go-lander:" + sys.argv[1]))' "$1"
}

# _spl_land_queue_placed <lane> <ask> <slug|-> <sha> - 0 (prints how) when the
# hub's row of <ask> (src hub: a close journaled on this box is no proof) was
# put by a role seat of the lease holder's box (review-go runs there) and
# closed by a role seat from its own box, `placed: <lane>`, and its placement
# is <slug> (- : a lander slug of <sha>, *-land-<sha 8>). writer_box is the
# box of the ask's LAST writer, authenticated by the hub (applyAskOp,
# fleet_ask.go): the closer's, often another box than the holder's. The hub
# does not check the ids in from and closed_by, so off the holder's box this
# only filters: the train reads the LANDER and PASS rows itself. 2 when the
# hub has no such ask, 3 when the hub cannot be read; 1 with the reason
# otherwise.
_spl_land_queue_placed() {
  local r src st why pl from by wb hb
  r="$(_spl_land_queue_asks)" || { echo "(a) the hub's asks cannot be read: the lander's placement is unproven"; return 3; }
  r="$(jq -c --arg a "$2" '[(if type == "object" then .asks else . end)[] | select(.ask_id == $a)][0] // empty' <<<"$r" 2>/dev/null)"
  [[ -n "$r" ]] || { echo "(a) no ask $2 on the hub: no lander was placed for ${4:0:12}"; return 2; }
  IFS=$'\t' read -r src st why pl from by wb < <(jq -r '[.src, .state, .reason, .placement, .from, .closed_by, .writer_box] | map(. // "-" | tostring) | join("\t")' <<<"$r")
  [[ "$src" == hub ]] || { echo "(a) ask $2 reads from this box's journal, not from the hub"; return 1; }
  hb="$(_spl_land_queue_holder_box)"
  [[ "$from" =~ ^[a-z]-00[1-3]@(.+)$ && "${BASH_REMATCH[1]}" == "$hb" ]] || { echo "(a) ask $2 was put by $from, not by a role seat of the lease holder's box $hb"; return 1; }
  [[ "$st" == "done" && "$why" == "placed: "* ]] || { echo "(a) ask $2 is $st ($why), not placed"; return 1; }
  [[ "$by" =~ ^[a-z]-00[1-3]@(.+)$ && "${BASH_REMATCH[1]}" == "$wb" ]] || { echo "(a) ask $2 was closed by $by from $wb, not by a role seat from its own box"; return 1; }
  [[ "$(_spl_land_slot_owner "${why#placed: }")" == "$1" ]] || { echo "(a) ask $2 was placed as ${why#placed: }, not as the lane $(_spl_land_slot_shown "$1")"; return 1; }
  if [[ "$3" == - ]]; then [[ "$pl" == *"-land-${4:0:8}" ]]; else [[ "$pl" == *":$3" ]]; fi ||
    { echo "(a) ask $2 places $pl, no lander of ${4:0:12}"; return 1; }
  echo "was placed for $pl (ask ${2:0:8}, put by $from)"
}

# _spl_land_queue_asks - the fleet's asks as the hub lists them (src per row):
# LAND_QUEUE_ASKS_CMD (tests), else do_spl_asks_open ASKS_ALL=1 (the closed
# week too) in lease.conf's fleet, env and tenant, passed by name; the
# caller's own ASKS_* / LANE_* hub settings are dropped.
_spl_land_queue_asks() {
  local -a drop=(-u LANE_ENV -u LANE_TENANT -u LANE_FLEET -u LANE_DESK_BOX -u LANE_BOX -u ASKS_ROLE)
  if _spl_land_queue_test; then
    [[ -z "${LAND_QUEUE_ASKS_CMD:-}" ]] || { $LAND_QUEUE_ASKS_CMD; return; }
  else drop+=(-u ASKS_HUB_CMD -u LANE_HUB_CMD)
  fi
  [[ -n "${LEASE_FLEET:-}" && -n "${LEASE_ENV:-}" && -n "${LEASE_TENANT:-}" ]] || return 1
  (cd "${BASH_SOURCE[0]%/*}/../../.." && env "${drop[@]}" ASKS_ENV="$LEASE_ENV" ASKS_TENANT="$LEASE_TENANT" \
    ASKS_FLEET="$LEASE_FLEET" ASKS_DESK_BOX="${LEASE_DESK_BOX:-}" ASKS_ALL=1 ASKS_FORMAT=json RUN_STDOUT_IS_DATA=1 ./run -a do_spl_asks_open 2>/dev/null) |
    jq -ce 'select(.hub == "ok") | .asks' 2>/dev/null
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
# lane on another box (its PUSH_CMD=status reads it).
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
