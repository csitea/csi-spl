#!/bin/bash
#------------------------------------------------------------------------------
# @description The part of do_spl_review_line_check that asks what an agy
# @description reviewer was shown (SPL-9576; spec 206 two-reviewer-split.md
# @description section 5.1). No action of its own: spl-review-line-check.func.sh
# @description sources it.
#------------------------------------------------------------------------------

# _spl_review_line_shown <line> <reviewer id> <log path>... - for the PASS of an
# agy seat (a one-seat review or a CODE half): each added code line of the
# sha's change set that was cut from the middle of a tool output must stand in
# another tool output of the session. rc 3 with `MISSING SHOWN <file> lines
# <n>` when one does not; else rc 0. It fails open, always with a WARN: the
# change set not readable, the full log missing, not readable or of an unknown
# form, the verdict itself failing. A TESTS half, a FAIL
# and a change with no code line are not held to it.
_spl_review_line_shown() {
  local line="$1" rid="$2" sha repo rows py path owner row rc logs=''
  shift 2
  [[ "$rid" == a-* && "$line" =~ ^review:\ [^\ ]+\ [a-z]+\ PASS\ ([0-9a-f]{7,40})\  ]] || return 0
  sha="${BASH_REMATCH[1]}" repo="$(_spl_review_line_repo)"
  [[ "$(_spl_review_line_shown_half "${SPOOL_ROOT:-/var/spool-hub}/$rid/lifetime/brief.md" "$sha")" != TESTS ]] || return 0
  py="$(cat "${BASH_SOURCE[0]%/*}/spl-review-line-shown.py" 2>/dev/null)"
  rows="$(set -o pipefail; git -C "$repo" -c core.quotePath=false -c diff.suppressBlankEmpty=false diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ -U9999999 \
    "$(_spl_review_line_base "$repo" "$sha")" "$sha" 2>/dev/null | python3 -I -c "$py" lines 2>/dev/null)" || rows=''
  [[ "$rows" == "["* ]] || { echo "WARN SHOWN not checked: the change set of ${sha:0:12} cannot be read here"; return 0; }
  [[ "$rows" != "[]" ]] || return 0
  for path in "$@"; do
    owner=''
    [[ -r "$path" ]] || owner="$(_spl_review_line_owner "$path")"
    row="$(_spl_review_line_as "$owner" python3 -I -c "$py" log "$path" <<<"$rows" 2>/dev/null)"
    [[ "$row" == "{"* ]] || { echo "WARN SHOWN not checked: $path cannot be read for it"; return 0; }
    logs+="$row"$'\n'
  done
  python3 -I -c "$py" judge "$sha" <<<"$logs" 2>/dev/null || {
    rc=$?
    (( rc == 3 )) && return 3
    echo "WARN SHOWN not checked: the verdict on ${sha:0:12} ended with rc $rc"
  }
  return 0
}

# _spl_review_line_shown_half <brief> <sha> - CODE or TESTS as the reviewer's
# brief here says, when it names the sha (an id is reused); else nothing, and
# the half is read from the brief the session itself opened.
_spl_review_line_shown_half() {
  [[ -r "$1" ]] && grep -qF -- "${2:0:12}" "$1" || return 0
  sed -nE 's/^Review-Half:[[:space:]]*(CODE|TESTS)([^A-Za-z].*)?$/\1/p' "$1" | sed -n 1p
}
