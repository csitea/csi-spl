#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The DIFF-CAP part of do_check_pre_push (spec 208 section 3.1,
# @description SPL-9256): a push may change at most env.prepush.diff_cap_lines
# @description lines (added + deleted, merge-base of PRE_PUSH_BASE..HEAD, the
# @description files of _PPD_SKIP not counted). The limit is read from the
# @description base's cnf, so a push cannot raise its own; 0 or no key = off.
# @description Over it the push passes only when every commit is a clean
# @description revert (the inverse patch) or is, as the same patch, on an
# @description origin/review/* branch that gives the pass (_ppd_gives), or the
# @description trailer `Diff-cap-waiver: <full msg uuid>` names a message on
# @description the prd hub of the one human in env.prepush.diff_cap_waiver_from
# @description (the base's cnf) that says "diff cap" and an issue key of the push.
# @param PRE_PUSH_BASE (optional) - the push base, default origin/master
# @param PRE_PUSH_DIFF_CAP_WAIVER (optional) - the waiver's msg uuid, in place of the trailer
# @example ./run -a do_check_pre_push_diff_cap
#------------------------------------------------------------------------------
_PPD_SKIP=('*.tfvars' '*.lock' '*pnpm-lock.yaml' '*go.sum' '*.svg' 'csi-spl-wui/i18n/locales/*.json' 'csi-spl-doc/specs/*')

_ppd_size() {  # <tree> <from> <to> -> added + deleted lines; a pure rename or a binary file is 0
  local out
  out="$(git -C "$1" diff --numstat -M --no-ext-diff "$2" "$3" -- ':(top)' "${_PPD_SKIP[@]/#/:(top,exclude)}")" || return 1
  awk '{ n += $1 + $2 } END { print n + 0 }' <<<"$out"
}

_ppd_cnf() {  # <tree> <ref> <key> -> env.prepush.<key> in the cnf of <ref>; empty = not there
  local cnf
  cnf="$(git -C "$1" show "$2:csi-spl-cnf/csi-spl/all.env.yaml" 2>/dev/null)" || cnf="{}"
  yq ".env.prepush.$3 // \"\"" <<<"$cnf" 2>/dev/null
}

_ppd_cap() {  # <tree> <ref> -> env.prepush.diff_cap_lines in the cnf of <ref>; none = 0; rc 1 = malformed
  local cap
  cap="$(_ppd_cnf "$1" "$2" diff_cap_lines)" && [[ "${cap:=0}" =~ ^[0-9]+$ ]] && echo "$cap"
}

# The reason in one line, never the message's text; rc 0 only when the prd hub
# holds the waiver of <from>..<to>: an original, not revoked message sent by
# exactly env.prepush.diff_cap_waiver_from of <base>'s cnf (none there: refused)
_PPD_NO="(no|not|never|cannot|dont|[a-z]+n[^a-z ]{1,3}t|keep|stays?)"
_ppd_waiver() {  # <tree> <from> <to> <base> [msg uuid, in place of the trailer]
  local id="${5:-}" who keys out body
  [[ -n "$id" ]] || id="$(git -C "$1" log --format='%(trailers:key=Diff-cap-waiver,valueonly)' "$2..$3" | sed '/^$/d' | sed -n 1p)"
  [[ -n "$id" ]] || { echo "no waiver"; return 1; }
  [[ "$id" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { echo "waiver ${id:0:8} is not a full message uuid"; return 1; }
  who="$(_ppd_cnf "$1" "$4" diff_cap_waiver_from)" && [[ "$who" =~ ^HUM-[0-9]+$ ]] \
    || { echo "waiver ${id:0:8}: no valid env.prepush.diff_cap_waiver_from on $4"; return 1; }
  out="$(cd "$1/csi-spl-orc" && ENV=prd SQL="select 'DCW|' || from_id || '|' || translate(encode(convert_to(body, 'UTF8'), 'base64'), chr(10), '') as r from messages where msg_id = '$id' and copied_from is null and revoked_at is null" \
    timeout 120 ./run -a do_spl_db_query 2>&1)" || { echo "waiver ${id:0:8}: the prd hub read failed"; return 1; }
  out="$(grep -m1 -oE 'DCW\|[^| ]+\|[A-Za-z0-9+/=]*' <<<"$out")" || { echo "waiver ${id:0:8} is not on the prd hub (or a copy, or revoked)"; return 1; }
  [[ "$(cut -d'|' -f2 <<<"$out")" == "$who" ]] || { echo "waiver ${id:0:8} is not from the owner ($who)"; return 1; }
  body="$(base64 -d <<<"${out##*|}" 2>/dev/null | tr '\n' ' ')"
  keys="$(git -C "$1" log --format=%s "$2..$3" | grep -oE 'SPL-[0-9]+' | sort -u | paste -sd'|')"
  [[ -n "$keys" ]] && grep -qiwE "$keys" <<<"$body" && grep -qiE 'diff[ -]cap' <<<"$body" \
    && ! grep -qiE "\b$_PPD_NO\b[a-z ]{0,30}diff[ -]cap|diff[ -]cap[a-z ]{0,30}\b$_PPD_NO\b" <<<"$body" \
    || { echo "owner message ${id:0:8} does not waive the 'diff cap' of ${keys:-an issue key}"; return 1; }
  echo "owner waiver ${id:0:8}"
}

_ppd_pid() {  # <tree> <from> <to> -> the patch-id of one diff
  git -C "$1" diff -U0 --full-index --binary --no-ext-diff --no-renames "$2" "$3" 2>/dev/null | git patch-id --verbatim | cut -d' ' -f1
}

# A revert of a commit it descends from: exactly that commit's inverse patch.
_ppd_is_revert() {  # <tree> <commit>
  local o a
  o="$(git -C "$1" log -1 --format=%b "$2" | sed -nE 's/^This reverts commit ([0-9a-f]{40}).*/\1/p' | sed -n 1p)"
  [[ -n "$o" ]] && git -C "$1" merge-base --is-ancestor "$o" "$2^" 2>/dev/null || return 1
  a="$(_ppd_pid "$1" "$o" "$o^")" && [[ -n "$a" && "$a" == "$(_ppd_pid "$1" "$2^" "$2")" ]]
}

# "<patch-id> <sha>" per commit; -U0: a rebase that moves only the context keeps the id
_ppd_pids() {  # <tree> <git log args...>
  local t="$1"; shift
  git -C "$t" log -p -U0 --full-index --binary --no-ext-diff --no-merges --format='commit %H' "$@" | git patch-id --verbatim
}

# rc 0 when review branch <ref> gives the pass to HEAD. Its merge-base with
# <base> has no limit in its cnf (it predates the limit), or: it holds no
# merge, its own merge-base..head is within that limit or carries a valid
# waiver, and the push carries it whole: each of its commits is under HEAD or, as the same patch, in
# HEAD ^ref (the push, or the base since the branch left it).
_ppd_gives() {  # <tree> <base> <ref>
  local t="$1" r="$3" mb cap n todo left; local -a files
  mb="$(git -C "$t" merge-base "$2" "$r" 2>/dev/null)" && cap="$(_ppd_cap "$t" "$mb")" || return 1
  ((cap > 0)) || return 0
  [[ -z "$(git -C "$t" rev-list --merges "$mb..$r")" ]] && n="$(_ppd_size "$t" "$mb" "$r")" || return 1
  ((n <= cap)) || _ppd_waiver "$t" "$mb" "$r" "$2" >/dev/null || return 1
  todo="$(git -C "$t" rev-list --no-merges "$r" --not HEAD "$mb")" || return 1
  [[ -n "$todo" ]] || return 0
  left="$(_ppd_pids "$t" "$r" --not HEAD "$mb" | cut -d' ' -f1 | sort -u)"; [[ -n "$left" ]] || return 1
  mapfile -d '' -t files < <(git -C "$t" log -z --format= --name-only --no-renames "$r" --not HEAD "$mb" | sort -zu)
  [[ -z "$(comm -23 <(echo "$left") <(_ppd_pids "$t" --full-diff HEAD --not "$r" -- "${files[@]/#/:(top,literal)}" | cut -d' ' -f1 | sort -u))" ]]
}

# rc 0 when <mb>..HEAD holds no merge and each commit is a revert or is, as
# the same patch, on an origin/review/* branch that gives the pass
_ppd_reviewed() {  # <tree> <merge-base> <base>
  local t="$1" c id ref have ok; local -a files; local -A gives=()
  [[ -z "$(git -C "$t" rev-list --merges "$2..HEAD")" ]] || return 1
  timeout 120 git -C "$t" fetch -q origin '+refs/heads/review/*:refs/remotes/origin/review/*' 2>/dev/null || _PPD_LOCAL=1
  mapfile -d '' -t files < <(git -C "$t" diff --name-only --no-renames -z "$2" HEAD)
  have="$(_ppd_pids "$t" --full-diff --remotes='origin/review/*' --not "$2" -- "${files[@]/#/:(top,literal)}")"
  while read -r c; do
    _ppd_is_revert "$t" "$c" && continue
    id="$(_ppd_pids "$t" -1 "$c" | cut -d' ' -f1)"; ok=0
    [[ -n "$id" ]] || return 1
    while read -r ref; do
      [[ -n "${gives[$ref]:-}" ]] || { _ppd_gives "$t" "$3" "$ref" && gives[$ref]=1 || gives[$ref]=0; }
      ((gives[$ref])) && { ok=1; break; }
    done < <(awk -v id="$id" '$1 == id { print $2 }' <<<"$have" | while read -r sha; do
      git -C "$t" for-each-ref --contains "$sha" --format='%(refname)' refs/remotes/origin/review; done | sort -u)
    ((ok)) || return 1
  done < <(git -C "$t" rev-list "$2..HEAD")
}

_pp_part_diff_cap() {  # <tree>
  local t="$1" base="${PRE_PUSH_BASE:-origin/master}" mb cap n why; _PPD_LOCAL=""
  mb="$(git -C "$t" merge-base "$base" HEAD 2>/dev/null)" || { echo "diff-cap: WARN no merge base with '$base' -- nothing to count"; return 0; }
  cap="$(_ppd_cap "$t" "$base")" || { echo "diff-cap: FAIL env.prepush.diff_cap_lines of $base is not a whole number"; return 1; }
  ((cap > 0)) || { echo "diff-cap: PASS no limit on $base"; return 0; }
  n="$(_ppd_size "$t" "$mb" HEAD)" || { echo "diff-cap: FAIL cannot count the diff"; return 1; }
  ((n > cap)) || { echo "diff-cap: PASS $n changed lines, limit $cap"; return 0; }
  if _ppd_reviewed "$t" "$mb" "$base"; then
    [[ -z "$_PPD_LOCAL" ]] && { echo "diff-cap: PASS $n changed lines, limit $cap: only reverts and whole review branches within it or waived"; return 0; }
    echo "diff-cap: WARN $n changed lines, limit $cap: passed on the local origin/review/* (origin not reached)"; return 0
  fi
  why="$(_ppd_waiver "$t" "$mb" HEAD "$base" "${PRE_PUSH_DIFF_CAP_WAIVER:-}")" && { echo "diff-cap: PASS $n changed lines, limit $cap: $why"; return 0; }
  echo "diff-cap: FAIL $n changed lines, limit $cap, $why${_PPD_LOCAL:+ (origin not reached, local origin/review/* read)}. Split: push the first part that can land alone as its own review branch, the rest as its own job after it; or ask the owner for a message that says 'diff cap' and the issue key, and add the trailer 'Diff-cap-waiver: <its full uuid>'"
  return 1
}

do_check_pre_push_diff_cap() { _pp_part_diff_cap "$APP_PATH"; }
