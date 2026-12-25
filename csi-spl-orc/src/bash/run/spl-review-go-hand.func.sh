#!/bin/bash
#------------------------------------------------------------------------------
# The GO by hand (spec 206 section 2.18, SPL-9514; owner HUM-10, t1 587aedf5
# msgs 9fd0d036, 33899413): a PASS that a check of do_spl_review_go held and
# the holder, or the owner, allows anyway goes the way of every GO: a PASS row,
# then the lander. Before, it was a bare `GO <sha>` message: SPL-8528's went to
# an author told to exit, and no lander was queued.
#------------------------------------------------------------------------------

# _spl_review_go_lost_brief <branch> <sha>: the author brief of a lost change:
# dispatch/briefs/<slug>.md of its review/<id>-<slug> branch, else the first
# brief there that names the sha and an issue and is no reviewer's; else
# /dev/null (the lander then reads issue and class from the commit subject).
_spl_review_go_lost_brief() {
  local d="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" s f
  s="$(sed -E 's,^review/,,; s/^[acgmq]-[0-9]{3,}-//' <<<"$1")"
  for f in "$d/$s.md" "$d/${s%-r[0-9]*}.md"; do [[ -s "$f" ]] && { echo "$f"; return 0; }; done
  while IFS= read -r f; do
    [[ "$f" != *-reviewer.md ]] && grep -qE '^Issue: *SPL-[0-9]' "$f" && { echo "$f"; return 0; }
  done < <(grep -lF -- "$2" "$d"/*.md 2>/dev/null)
  echo /dev/null
}

# spl_review_go_hand <holder> <msg file> <log> <dry>: the holder's own GO on a
# PASS that review-go held (REVIEW_GO_HAND = why). It keeps what no holder may
# waive: a PASS line with no FAIL or open W, no standing FAIL of the sha, the
# sha the tip of its review branch on origin, no other review seat of the sha
# missing or FAILed (_spl_review_go_other_seats, the checks of a PASS that
# review-go reads: rc 10, and the WAIT row, so the other half's GO counts this
# PASS); and it needs the owner's message
# (REVIEW_GO_OWNER_MSG, a HUM-<n> message here) for a same-vendor review [2]
# and an owner-go task [4]. rc as do_spl_review_go's checks.
spl_review_go_hand() {
  # shellcheck disable=SC2034 # fails is set by _spl_review_go_other_seats
  local mid task from line rx tmp rid sha author="" abox="" branch="" rtask="" brief="" why="" here mbox abrief own_slug p_brief fails omsg="${REVIEW_GO_OWNER_MSG:-}" ok=0
  [[ -n "${REVIEW_GO_HAND:-}" ]] || { do_log "FATAL REVIEW_GO_OWNER_MSG goes with REVIEW_GO_HAND=<why this GO is by hand>"; return 1; }
  IFS=$'\t' read -r mid task from _ line < <(_spl_review_go_scan 1 "$2")
  rx='^review: ([acgmq]-[0-9]{3,})@([A-Za-z0-9._-]+) ([a-z]+) PASS ([0-9a-f]{40}) '
  [[ "${line:-}" =~ $rx ]] || { do_log "FATAL hand GO: $2 holds no PASS line of its reviewer"; return 1; }
  rid="${BASH_REMATCH[1]}" sha="${BASH_REMATCH[4]}" here="$(_spl_review_go_here)"
  [[ "$from" == *@* ]] && mbox="${from#*@}" || mbox="$here"
  ! _spl_review_go_read_fail "$line" || { do_log "FATAL hand GO: the read: part of msg $mid says FAIL"; return 1; }
  ! why="$(_spl_review_go_open_w "$line")" || { do_log "FATAL hand GO: msg $mid names open blocking finding(s) $why"; return 13; }
  _spl_review_go_verdict_lib
  why="$(spl_review_verdict_newest "$3" "$sha")"
  [[ ! "$why" =~ ^(FAIL|cannot)\  ]] || { do_log "FATAL hand GO: ${sha:0:12}: $why"; return 1; }
  if ! _spl_review_go_placed "$rid" "$mbox" "$sha" "$task" "$here"; then
    [[ "${REVIEW_GO_AUTHOR:-}" =~ ^[acgmq]-[0-9]{3,}@[a-z0-9-]+$ ]] || { do_log "FATAL hand GO: $why; name the author: REVIEW_GO_AUTHOR=<id>@<box>"; return 3; }
    author="${REVIEW_GO_AUTHOR%@*}" abox="${REVIEW_GO_AUTHOR#*@}"
  fi
  if [[ -n "$branch" ]]; then
    [[ "$(_spl_review_go_tip "$branch")" == "$sha" ]] || { do_log "FATAL hand GO: the reviewed branch $branch does not end at ${sha:0:12} on origin: re-review"; return 5; }
  else branch="$(git -C "$(_spl_review_go_repo)" ls-remote origin 'refs/heads/review/*' 2>/dev/null | awk -v s="$sha" '$1 == s {sub("refs/heads/", "", $2); print $2; exit}')"; fi
  [[ -n "$branch" ]] || { do_log "FATAL hand GO: no origin review branch ends at ${sha:0:12}: re-review"; return 5; }
  # the one check of an owner message id, asked with a brief that needs one
  tmp="$(mktemp)" && printf 'Do: ENV=prd\nOwner-go: %s\n' "$omsg" >"$tmp"
  [[ -z "$omsg" ]] || { _spl_review_go_owner_go "$tmp" "$1" >/dev/null && ok=1; }
  rm -f "$tmp"
  [[ -z "$omsg" || "$ok" == 1 ]] || { do_log "FATAL hand GO: REVIEW_GO_OWNER_MSG $omsg is no HUM-<n> message on this box"; return 4; }
  [[ "${author%%-*}" != "${rid%%-*}" || "$ok" == 1 ]] || { do_log "FATAL hand GO: reviewer $rid shares the vendor of author $author: REVIEW_GO_OWNER_MSG=<his msg id> is needed"; return 2; }
  abrief="$(_spl_review_go_abrief "$author" "${brief:-/dev/null}" "$abox" "$branch" "$sha")" || abrief="$(_spl_review_go_lost_brief "$branch" "$sha")"
  why="$(_spl_review_go_owner_go "$abrief" "$1")" || [[ "$ok" == 1 ]] || { do_log "FATAL hand GO: $why: REVIEW_GO_OWNER_MSG=<his msg id> is needed"; return 4; }
  _spl_review_go_other_seats "$1" "$mid" "$task" "$line" "$3" "$4"
  [[ -z "$why" ]] || {
    do_log "FATAL hand GO: ${sha:0:12} waits for another review seat, which no hand GO waives: $why"
    _spl_review_go_wait "$1" "$mid" "$task" "$line" "$3" "$4" "$author" "$rid" "$sha" "$own_slug" "$why"; return 10
  }
  _spl_review_go_hand_send "$@"
}

# _spl_review_go_hand_send <holder> <msg file> <log> <dry>: the GO, its record
# and its lander (spl_review_go_hand's locals).
_spl_review_go_hand_send() {
  declare -F spl_review_go_lander >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-go-lander.func.sh"
  _spl_review_go_gone=""
  if ! _spl_review_go_seen_pass "$author" "$sha" "$3"; then
    _spl_review_go_send "$1" "$mid" "${rtask:-$task}" "$author" "$abox" "$rid" "$sha" "$3" "$4" "${rtask:-$task}" "" || return $?
    [[ "$4" == 1 ]] || printf '%s review-go %s action=hand sha=%s owner_msg=%s why=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$sha" "${omsg:--}" "${REVIEW_GO_HAND//$'\n'/ }" >>"$3"
  fi
  spl_review_go_lander "$1" "$mid" "${rtask:-$task}" "$author" "$abox" "$rid" "$sha" "$branch" "$abrief" "$3" "$4" "$p_brief"
}
