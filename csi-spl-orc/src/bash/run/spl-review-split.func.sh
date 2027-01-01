#!/bin/bash
#------------------------------------------------------------------------------
# @description Two R7 seats for a PRIO-01 or large change, the work split
# @description (SPL-8408; owner HUM-10, 2026-12-18, relayed by c-001 msgs
# @description 6b1086a7, cf42dfd6, 5b7ea31d: "PRIO-01 changes and changes over
# @description ~300 lines get TWO R7 reviewers at once, cross-vendor ... one
# @description reads and judges the CODE, the other runs and judges the
# @description TESTS"). The dispatch holder writes the R7 brief (template:
# @description run/assets/spl-review-split/r7-brief-template.md) and runs this
# @description before it queues the seat. It reads the brief's `Head:
# @description <40-hex> (branch origin/<b>)`, `Priority:`, `Author: <id>@<box>`
# @description and `Kind:` lines and counts the head's changed lines
# @description (insertions + deletions of merge-base(origin/master, head)..head;
# @description the sha is fetched from its branch when it is not here):
# @description   one seat: the priority is not 1 (or PRIO-01) and the count is
# @description     at most REVIEW_SPLIT_LINES: `review-split: one seat (<why>)`,
# @description     the brief unchanged (today's rule)
# @description   two seats: the brief becomes the CODE half (in place) and a
# @description     second brief, its slug with -tests before a trailing -r7 or
# @description     -reviewer (else appended), the TESTS half. Each gets the
# @description     header lines `Review-Half: CODE|TESTS`, `Review-Pair: <the
# @description     other slug>` and `Review-Vendor: <vendor>` after its Head:
# @description     line, and the two-seat section (assets/spl-review-split/
# @description     two-seat.md). The vendors: the first two of agy -> grok ->
# @description     claude, the author's vendor skipped except claude (the last
# @description     step), agy skipped on Kind secret or orchestration; when
# @description     one is left both seats take it. The placer still re-seats
# @description     a vendor that is out (SPL-8301).
# @description It prints one `enqueue:` line per seat. With REVIEW_SPLIT_ASK
# @description and DRY_RUN=0 it queues them (one row per ask): the CODE seat
# @description on that ask, the TESTS seat on a new ask (do_spl_ask_put, kind
# @description task, topic the brief's Task:, discussion the R7 ask's, else
# @description the brief's Discussion:/Topic:, so both halves rank at one
# @description priority, SPL-8942; none: a WARN) through do_spl_spawn_enqueue,
# @description SPAWN_CLASS from the caller, checked before any brief is
# @description written. The TESTS ask id is a uuid5 of the R7 ask and the
# @description TESTS slug, and both puts are idempotent, so a run that failed
# @description after writing the briefs is re-run as it was: the CODE half
# @description (its Review-Half: line) is queued again, the same two rows.
# @description A brief with a Review-Half: line is not split again (rc 0);
# @description the TESTS half with REVIEW_SPLIT_ASK: FATAL, queue the CODE
# @description half. The branch is read from the Head: line, else a
# @description `Branch:` line. No Head: sha, or no count and no priority 1:
# @description FATAL, rc 1. Dry run unless DRY_RUN=0: PLAN lines.
# @description A head that lacks a test repair every head needs is refused
# @description with rc 3 (SPL-9501): the holder lists such repairs in <spool
# @description root>/dispatch/review-base-needs, one `<40-hex sha> <reason>`
# @description a line (# and empty lines skipped; no file: no rule). A listed
# @description sha on origin/master that is no ancestor of the head, nor in it
# @description by patch-id, prints one line; nothing is written or queued, on
# @description one seat, two seats and the re-queue. On doubt (a malformed
# @description line, a sha or ref that cannot be read) one WARN, and it goes on.
# @param REVIEW_BRIEF (required) - the R7 brief, e.g. <spool root>/dispatch/briefs/<slug>.md
# @param REVIEW_SPLIT_LINES (optional) - changed lines over which two seats review, default 300
# @param REVIEW_SPLIT_REPO (optional) - the repo whose origin holds the head, default this checkout
# @param REVIEW_SPLIT_ASK (optional) - the R7 ask id; with DRY_RUN=0 the seats are queued (needs SPAWN_CLASS)
# @param REVIEW_SPLIT_BASE_OK (optional) - go on although the head lacks a listed repair; the reason, written into the brief as `Review-Base: behind, <reason>`
# @param SPOOL_ROOT (optional) - holds dispatch/review-base-needs, default /var/spool-hub
# @param SPAWN_CLASS (optional) - the queue class, passed to do_spl_spawn_enqueue; needed with REVIEW_SPLIT_ASK
# @param ASK_BY (optional) - the acting agent <ID>@<box> for the new ask; default role seat 1
# @param DRY_RUN (optional) - 1 (default) or 0
# @example REVIEW_BRIEF=/var/spool-hub/dispatch/briefs/c001-spl8408-r7.md ./run -a do_spl_review_split
# @example REVIEW_BRIEF=/var/spool-hub/dispatch/briefs/c001-spl8408-r7.md REVIEW_SPLIT_ASK=8a70dfd7 SPAWN_CLASS=feature DRY_RUN=0 ./run -a do_spl_review_split
#------------------------------------------------------------------------------
do_spl_review_split() {
  local brief="${REVIEW_BRIEF:-}" dry="${DRY_RUN:-1}" max="${REVIEW_SPLIT_LINES:-300}" sha branch author kind n why slug tslug v base_ok=""
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  [[ "$max" =~ ^[0-9]+$ ]] || { do_log "FATAL REVIEW_SPLIT_LINES must be a whole number, got: '$max'"; return 1; }
  [[ -r "$brief" ]] || { do_log "FATAL REVIEW_BRIEF is no readable file: '$brief'"; return 1; }
  [[ -z "${REVIEW_SPLIT_ASK:-}" || "$dry" == 1 || -n "${SPAWN_CLASS:-}" ]] ||
    { do_log "FATAL REVIEW_SPLIT_ASK needs SPAWN_CLASS (the queue class of the review seats): nothing written, nothing queued"; return 1; }
  if grep -qE '^Review-Half:' "$brief"; then _spl_review_split_requeue "$brief" "$dry"; return; fi
  sha="$(_spl_review_split_field "$brief" Head '[0-9a-f]{40}')"
  [[ -n "$sha" ]] || { do_log "FATAL $brief has no 'Head: <40-hex sha>' line"; return 1; }
  branch="$(_spl_review_split_branch "$brief")"
  author="$(_spl_review_split_field "$brief" Author '[acgmq]-[0-9]{3,}')"
  kind="$(_spl_review_split_field "$brief" Kind '[a-z_]+')"
  n="$(_spl_review_split_count "$sha" "$branch")"
  _spl_review_split_base "$sha" || return
  why="$(_spl_review_split_why "$brief" "$n" "$max")" || {
    [[ -n "$n" ]] || { do_log "FATAL ${sha:0:12} cannot be counted here (not fetched from '${branch:-no branch}') and the brief is no priority 1: split or not, decide by hand"; return 1; }
    [[ "$dry" == 1 ]] || _spl_review_split_stamp "$brief" || return 1
    echo "review-split: one seat ($why)"; return 0
  }
  slug="${brief##*/}" && slug="${slug%.md}"
  if [[ "$slug" =~ ^(.+)-(r7|reviewer)$ ]]; then tslug="${BASH_REMATCH[1]}-tests-${BASH_REMATCH[2]}"; else tslug="$slug-tests"; fi
  [[ ! -e "${brief%/*}/$tslug.md" ]] || { do_log "FATAL ${brief%/*}/$tslug.md exists already: remove it or split by hand"; return 1; }
  read -r -a v <<<"$(_spl_review_split_vendors "${author%%-*}" "$kind")"
  echo "review-split: two seats ($why): CODE ${v[0]}:$slug, TESTS ${v[1]}:$tslug"
  if [[ "$dry" == 1 ]]; then
    echo "PLAN write $brief (CODE half) and ${brief%/*}/$tslug.md (TESTS half)"
  else
    _spl_review_split_stamp "$brief" &&
      _spl_review_split_write "$brief" "${brief%/*}/$tslug.md" TESTS CODE "$slug" "${v[1]}" "$sha" "$why" &&
      _spl_review_split_write "$brief" "$brief" CODE TESTS "$tslug" "${v[0]}" "$sha" "$why" || return 1
  fi
  _spl_review_split_seats "$brief" "$dry" "${v[0]}:$slug" "${v[1]}:$tslug"
}

# _spl_review_split_seats <brief> <dry> <vendor:CODE slug> <vendor:TESTS slug>:
# the two enqueue: lines; with REVIEW_SPLIT_ASK and DRY_RUN=0 both seats queued.
_spl_review_split_seats() {
  echo "enqueue: SPAWN_PLACE=$3 (CODE half, the R7 ask)"
  echo "enqueue: SPAWN_PLACE=$4 (TESTS half, its own ask: one row per ask)"
  [[ -n "${REVIEW_SPLIT_ASK:-}" && "$2" == 0 ]] || return 0
  _spl_review_split_enqueue "$1" "$3" "$4" ||
    { do_log "FATAL the briefs are written, not queued: run again with the same REVIEW_BRIEF, REVIEW_SPLIT_ASK and SPAWN_CLASS (the same two rows)${base_ok:+, and REVIEW_SPLIT_BASE_OK again}"; return 1; }
}

# _spl_review_split_requeue <brief> <dry>: a brief split already. Without
# REVIEW_SPLIT_ASK (or in a dry run) nothing to do; with it, the CODE half
# queues its pair from its Review-Pair: / Review-Vendor: lines, once its head
# passes the base check.
_spl_review_split_requeue() {
  local half slug tslug v0 v1 ts sha base_ok=""
  if [[ -z "${REVIEW_SPLIT_ASK:-}" || "$2" == 1 ]]; then do_log "INFO $1 is one seat of a two-seat review already: not split again"; return 0; fi
  half="$(_spl_review_split_field "$1" Review-Half '(CODE|TESTS)')"
  [[ "$half" == CODE ]] || { do_log "FATAL $1 is the ${half:-unknown} half: queue the pair with REVIEW_BRIEF set to its CODE half"; return 1; }
  tslug="$(_spl_review_split_field "$1" Review-Pair '[A-Za-z0-9._-]+')" && ts="${1%/*}/$tslug.md"
  v0="$(_spl_review_split_field "$1" Review-Vendor '[a-z]+')"
  v1="$(_spl_review_split_field "$ts" Review-Vendor '[a-z]+' 2>/dev/null)"
  [[ -n "$tslug" && -n "$v0" && -n "$v1" ]] || { do_log "FATAL $1 is split, but its TESTS half '$ts' or a Review-Vendor: line is missing: queue by hand"; return 1; }
  sha="$(_spl_review_split_field "$1" Head '[0-9a-f]{40}')"
  _spl_review_split_count "$sha" "$(_spl_review_split_branch "$1")" >/dev/null # fetches a head that is not here
  _spl_review_split_base "$sha" || return
  _spl_review_split_stamp "$1" && _spl_review_split_stamp "$ts" || return 1
  slug="${1##*/}" && slug="${slug%.md}"
  do_log "INFO $1 is split already: queueing its two seats"
  _spl_review_split_seats "$1" "$2" "$v0:$slug" "$v1:$tslug"
}

# _spl_review_split_field <brief> <Name> <value regex>: the value of the
# first `<Name>:` line when it opens with the regex; nothing otherwise.
_spl_review_split_field() {
  grep -m1 -E "^$2:" "$1" | sed -nE "s/^$2:[[:space:]]*($3).*/\\1/p"
}

# _spl_review_split_branch <brief>: the head's branch, from the Head: line,
# else from a `Branch:` line.
_spl_review_split_branch() {
  local b
  b="$(grep -m1 -E '^Head:' "$1" | sed -nE 's/.*branch origin\/([A-Za-z0-9._\/-]+).*/\1/p')"
  [[ -n "$b" ]] || b="$(grep -m1 -E '^Branch:' "$1" | sed -nE 's/^Branch:[[:space:]]*(origin\/)?([A-Za-z0-9._\/-]+).*/\2/p')"
  printf '%s' "$b"
}

# _spl_review_split_base <head sha>: rc 0 the head holds every repair listed in
# <spool root>/dispatch/review-base-needs (or no list, or doubt: a WARN); rc 3
# it lacks one, a line each. REVIEW_SPLIT_BASE_OK turns rc 3 into rc 0 and sets
# the caller's base_ok to the reason, on one line.
_spl_review_split_base() {
  local f="${SPOOL_ROOT:-/var/spool-hub}/dispatch/review-base-needs" repo line rows=() lacks=0 rc
  [[ -e "$f" ]] || return 0
  [[ -f "$f" && -r "$f" ]] || { do_log "WARN $f cannot be read: the head's base is not checked"; return 0; }
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    if [[ "$line" =~ ^[0-9a-f]{40}[[:space:]]+[^[:space:]] ]]; then rows+=("$line")
    else do_log "WARN $f: not '<40-hex sha> <reason>', skipped: '$line'"; fi
  done <"$f"
  (( ${#rows[@]} )) || return 0
  repo="${REVIEW_SPLIT_REPO:-$(git -C "$PROJ_PATH" rev-parse --show-toplevel 2>/dev/null)}"
  for line in "$1" origin/master; do
    git -C "$repo" rev-parse -q --verify "$line^{commit}" >/dev/null 2>&1 ||
      { do_log "WARN '$line' cannot be read here: the head's base is not checked against $f"; return 0; }
  done
  for line in "${rows[@]}"; do
    _spl_review_split_lacks "$repo" "$1" "${line%%[[:space:]]*}"; rc=$?
    (( rc == 2 )) && do_log "WARN $f: ${line%%[[:space:]]*} is not on origin/master here or cannot be compared: skipped"
    (( rc == 0 )) || continue
    lacks=1
    echo "review-split: head ${1:0:12} lacks $(git -C "$repo" log -1 --format='%h (%s)' "${line%%[[:space:]]*}"), on origin/master and needed by every head: ${line#*[[:space:]]}. Way out: rebase the branch on origin/master (the author, or a rebase lane when the author has exited), then a fresh head and a fresh brief"
  done
  (( lacks )) || return 0
  base_ok="$(tr -s '[:space:]' ' ' <<<"${REVIEW_SPLIT_BASE_OK:-}")" && base_ok="${base_ok# }" && base_ok="${base_ok% }"
  [[ -n "$base_ok" ]] || { do_log "FATAL the head is behind a repair it needs: nothing written, nothing queued (REVIEW_SPLIT_BASE_OK=<reason> goes on)"; return 3; }
  echo "review-split: goes on, Review-Base: behind, $base_ok"
}

# _spl_review_split_lacks <repo> <head> <sha>: rc 0 <sha> is on origin/master
# and not in <head>, neither as an ancestor nor by patch-id; rc 1 it is in it;
# rc 2 doubt. origin/master is fetched once when it does not hold <sha>.
_spl_review_split_lacks() {
  local g=(git -C "$1") rc
  "${g[@]}" merge-base --is-ancestor "$3" origin/master 2>/dev/null || {
    timeout 120 "${g[@]}" fetch --quiet origin master >/dev/null 2>&1
    "${g[@]}" merge-base --is-ancestor "$3" origin/master 2>/dev/null || return 2
  }
  "${g[@]}" merge-base --is-ancestor "$3" "$2" 2>/dev/null; rc=$?
  (( rc == 0 )) && return 1
  (( rc == 1 )) || return 2
  case "$("${g[@]}" cherry "$2" "$3" "$3^" 2>/dev/null)" in
    "+ $3") return 0 ;;
    "- $3") return 1 ;;
  esac
  return 2 # a merge or a root commit: no patch-id to compare
}

# _spl_review_split_stamp <brief>: with the caller's base_ok set, the one
# `Review-Base: behind, <reason>` line after the Head: line.
_spl_review_split_stamp() {
  [[ -n "$base_ok" ]] || return 0
  BASE_OK="$base_ok" awk '/^Review-Base:/ { next } { print } !d && /^Head:/ { print "Review-Base: behind, " ENVIRON["BASE_OK"]; d = 1 }' "$1" >"$1.tmp.$$" &&
    mv -f "$1.tmp.$$" "$1" || { do_log "FATAL cannot write $1"; return 1; }
}

# _spl_review_split_count <sha> <branch>: insertions + deletions of
# merge-base(origin/master, sha)..sha in REVIEW_SPLIT_REPO; the sha is
# fetched from origin/<branch> once when it is not here. Nothing when it
# cannot be counted.
_spl_review_split_count() {
  local repo base
  repo="${REVIEW_SPLIT_REPO:-$(git -C "$PROJ_PATH" rev-parse --show-toplevel 2>/dev/null)}"
  git -C "$repo" cat-file -e "$1^{commit}" 2>/dev/null ||
    { [[ -n "$2" ]] && timeout 120 git -C "$repo" fetch --quiet origin "$2" >/dev/null 2>&1; }
  base="$(git -C "$repo" merge-base origin/master "$1" 2>/dev/null)" || return 0
  git -C "$repo" diff --shortstat "$base" "$1" 2>/dev/null |
    awk '{ n = 0; for (i = 1; i < NF; i++) if ($(i + 1) ~ /^(insertion|deletion)/) n += $i; print n } END { if (NR == 0) print 0 }'
}

# _spl_review_split_why <brief> <count> <max>: rc 0 and why there are two
# seats (priority 1, or the count over max); rc 1 and why there is one.
_spl_review_split_why() {
  local p=0
  grep -qiE '^Priority:[[:space:]]*(1|PRIO-01)([^0-9]|$)' "$1" && p=1
  if (( p )) && [[ -n "$2" ]] && (( $2 > $3 )); then echo "PRIO-01, $2 changed lines over $3"; return 0; fi
  (( p )) && { echo "PRIO-01, ${2:-uncounted} changed lines"; return 0; }
  [[ -n "$2" ]] || { echo "not PRIO-01, lines uncounted"; return 1; }
  (( $2 > $3 )) && { echo "$2 changed lines over $3"; return 0; }
  echo "not PRIO-01, $2 changed lines, at most $3"; return 1
}

# _spl_review_split_vendors <author id letter> <kind>: the two seats' vendors,
# the review precedence agy -> grok -> claude (20-spawn-an-agent.md
# "Reviews:"): the author's vendor skipped except claude, agy skipped on a
# secret-class kind; one left: both seats.
_spl_review_split_vendors() {
  local av="" v out=()
  case "$1" in a) av=agy ;; g) av=grok ;; c) av=claude ;; esac
  for v in agy grok claude; do
    [[ "$v" == agy && "$2" =~ ^(secret|orchestration)$ ]] && continue
    [[ "$v" == "$av" && "$v" != claude ]] && continue
    out+=("$v")
  done
  echo "${out[0]} ${out[1]:-${out[0]}}"
}

# _spl_review_split_write <from> <to> <half> <other half> <other slug>
# <vendor> <sha> <why>: <to> is <from> with the three Review- header lines
# after its Head: line and the two-seat section at its end.
_spl_review_split_write() {
  local t body
  t="$(cat "$PROJ_PATH/src/bash/run/assets/spl-review-split/two-seat.md")" || { do_log "FATAL no two-seat.md template"; return 1; }
  t="${t//\{\{HALF\}\}/"$3"}" && t="${t//\{\{OTHER_HALF\}\}/"$4"}" && t="${t//\{\{OTHER_SLUG\}\}/"$5"}"
  t="${t//\{\{SHA\}\}/"$7"}" && t="${t//\{\{WHY\}\}/"$8"}"
  body="$(awk -v h="Review-Half: $3" -v p="Review-Pair: $5" -v v="Review-Vendor: $6" \
    '{ print } !d && /^Head:/ { print h; print p; print v; d = 1 }' "$1")" || return 1
  printf '%s\n%s\n' "$body" "$t" >"$2.tmp.$$" && mv -f "$2.tmp.$$" "$2" || { do_log "FATAL cannot write $2"; return 1; }
  do_log "OK wrote $2 ($3 half, $6)"
}

# _spl_review_split_enqueue <brief> <vendor:CODE slug> <vendor:TESTS slug>:
# the CODE seat on REVIEW_SPLIT_ASK, the TESTS seat on its own ask (one row
# per ask), both through do_spl_spawn_enqueue. The TESTS ask id is uuid5 of
# the R7 ask and the TESTS slug: a re-run puts and queues the same ask. A seat
# the hub parked (its discussion is archived, SPL-9351) is named as PARKED,
# rc 0: its ask is stored and the unarchive queues it.
_spl_review_split_enqueue() {
  local id task disc code SPAWN_ENQUEUE_PARKED=""
  ASK_ID="$REVIEW_SPLIT_ASK" SPAWN_PLACE="$2" do_spl_spawn_enqueue || { do_log "FATAL the CODE seat $2 was not queued"; return 1; }
  code="$SPAWN_ENQUEUE_PARKED"
  id="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-review-split:" + sys.argv[1] + ":" + sys.argv[2]))' "$REVIEW_SPLIT_ASK" "${3#*:}")" || return 1
  task="$(_spl_review_split_field "$1" Task '[A-Za-z0-9._-]+')"
  disc="$(_spl_review_split_discussion "$1")"
  [[ -n "$disc" ]] || do_log "WARN no discussion on ask $REVIEW_SPLIT_ASK nor a Discussion:/Topic: line in $1: the TESTS seat ${3#*:} is queued at its default priority, not its CODE half's"
  ASK_ID="$id" ASK_KIND=task ASK_FROM="${ASK_BY:-$(spl_role_seat 1)}" ASK_TOPIC="$task" ASK_DISCUSSION="$disc" \
    ASK_SUMMARY="R7 TESTS half ${3#*:} (SPL-8408 two-seat review)" do_spl_ask_put ||
    { do_log "FATAL the TESTS seat's ask $id was not put: queue ${3} by hand"; return 1; }
  ASK_ID="$id" SPAWN_PLACE="$3" ASK_DISCUSSION="$disc" do_spl_spawn_enqueue || { do_log "FATAL the TESTS seat $3 was not queued (ask $id)"; return 1; }
  if [[ -n "$code$SPAWN_ENQUEUE_PARKED" ]]; then
    do_log "WARN not both seats are in the queue: CODE $2 on ask $REVIEW_SPLIT_ASK ${code:+PARKED: }${code:-queued}; TESTS $3 on ask $id ${SPAWN_ENQUEUE_PARKED:+PARKED: }${SPAWN_ENQUEUE_PARKED:-queued}. A parked seat starts only after its discussion is unarchived: the hub then queues it by itself"
    return 0
  fi
  do_log "OK queued both seats: $2 on ask $REVIEW_SPLIT_ASK, $3 on ask $id"
}

# _spl_review_split_discussion <brief>: the discussion of the R7 ask
# REVIEW_SPLIT_ASK (a full id or a prefix), so the TESTS ask ranks at its
# CODE half's priority (SPL-8942): the hub's row (the book spl_asks_load
# reads; the CODE enqueue read it in a subshell) when exactly one ask id
# matches (an ambiguous prefix reads none, as spl_asks_resolve refuses it),
# else this machine's journal copy, else the brief's Discussion: or Topic:
# line (a full lowercase UUID). Nothing when none has it.
_spl_review_split_discussion() {
  local u='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' d=""
  [[ -n "${ASKS_ROWS:-}" ]] || ! declare -F spl_asks_load >/dev/null || spl_asks_load >/dev/null 2>&1 || true
  d="$(jq -r --arg i "$REVIEW_SPLIT_ASK" '[.[]? | select(.ask_id | tostring | startswith($i))] | unique_by(.ask_id) | if length == 1 then .[0].discussion // "" else "" end' <<<"${ASKS_ROWS:-[]}" 2>/dev/null)"
  [[ "$d" =~ ^$u$ ]] || { ! declare -F spool_ask_journal_get >/dev/null ||
    d="$(spool_ask_journal_get "$REVIEW_SPLIT_ASK" 2>/dev/null | jq -r '.discussion // ""' 2>/dev/null)"; }
  [[ "$d" =~ ^$u$ ]] || d="$(_spl_review_split_field "$1" Discussion "$u")"
  [[ "$d" =~ ^$u$ ]] || d="$(_spl_review_split_field "$1" Topic "$u")"
  [[ "$d" =~ ^$u$ ]] && printf '%s' "$d"
  return 0
}
