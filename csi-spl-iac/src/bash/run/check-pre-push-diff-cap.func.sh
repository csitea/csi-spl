#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description The DIFF-CAP part of do_check_pre_push (spec 208 section 3.1,
# @description SPL-9256): a push may change at most env.prepush.diff_cap_lines
# @description lines (added + deleted, merge-base of PRE_PUSH_BASE..HEAD, the
# @description files of _PPD_SKIP not counted). The limit is read from the
# @description base's cnf, so a push cannot raise its own; 0 or no key = off.
# @description Over it the push passes only when every commit is a clean
# @description revert or already on an origin/review/* branch as the same patch
# @description (a rebase, a lander, a train), or `Diff-cap-waiver: <msg uuid>`
# @description names an owner message that says "diff cap" and its issue key.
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

# A revert of a commit it descends from, on no other path and no bigger.
_ppd_is_revert() {  # <tree> <commit>
  local o a b
  o="$(git -C "$1" log -1 --format=%b "$2" | sed -nE 's/^This reverts commit ([0-9a-f]{40}).*/\1/p' | sed -n 1p)"
  [[ -n "$o" ]] && git -C "$1" merge-base --is-ancestor "$o" "$2^" 2>/dev/null || return 1
  [[ -z "$(comm -13 <(git -C "$1" diff --name-only --no-renames "$o^" "$o" | sort) \
    <(git -C "$1" diff --name-only --no-renames "$2^" "$2" | sort))" ]] || return 1
  a="$(_ppd_size "$1" "$o^" "$o")" && b="$(_ppd_size "$1" "$2^" "$2")" && ((b <= a))
}

# "<patch-id> <sha>" per commit; -U0: a rebase that moves only the context keeps the id
_ppd_pids() {  # <tree> <git log args...>
  local t="$1"; shift
  git -C "$t" log -p -U0 --full-index --binary --no-ext-diff --no-merges --format='commit %H' "$@" | git patch-id --verbatim
}

# rc 0 when every commit of <mb>..HEAD is a revert or is on origin/review/*
_ppd_reviewed() {  # <tree> <merge-base>
  local t="$1" c have; local -a files
  [[ -z "$(git -C "$t" rev-list --merges "$2..HEAD")" ]] || return 1
  timeout 120 git -C "$t" fetch -q origin '+refs/heads/review/*:refs/remotes/origin/review/*' 2>/dev/null \
    || echo "diff-cap: WARN could not fetch origin/review/*, reading the local copy"
  mapfile -d '' -t files < <(git -C "$t" diff --name-only --no-renames -z "$2" HEAD)
  have="$(_ppd_pids "$t" --full-diff --remotes='origin/review/*' --not "$2" -- "${files[@]/#/:(top,literal)}" | cut -d' ' -f1)"
  while read -r c; do
    _ppd_is_revert "$t" "$c" && continue
    c="$(_ppd_pids "$t" -1 "$c" | cut -d' ' -f1)"
    [[ -n "$c" ]] && grep -qxF "$c" <<<"$have" || return 1
  done < <(git -C "$t" rev-list "$2..HEAD")
}

# The reason on stdout; rc 0 only when the prd hub holds the owner's waiver.
_ppd_waiver() {  # <tree> <merge-base>
  local id="${PRE_PUSH_DIFF_CAP_WAIVER:-}" keys out body
  [[ -n "$id" ]] || id="$(git -C "$1" log --format='%(trailers:key=Diff-cap-waiver,valueonly)' "$2..HEAD" | sed '/^$/d' | sed -n 1p)"
  [[ -n "$id" ]] || { echo "no waiver"; return 1; }
  [[ "$id" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { echo "waiver '$id' is not a full message uuid"; return 1; }
  out="$(cd "$1/csi-spl-orc" && ENV=prd SQL="select 'DCW|' || from_id || '|' || translate(encode(convert_to(body, 'UTF8'), 'base64'), chr(10), '') as r from messages where msg_id = '$id' and copied_from is null" \
    ./run -a do_spl_db_query 2>&1)" || { echo "waiver ${id:0:8}: the prd hub read failed"; return 1; }
  out="$(grep -m1 -oE 'DCW\|[^| ]+\|[A-Za-z0-9+/=]*' <<<"$out")" || { echo "waiver ${id:0:8} is not on the prd hub"; return 1; }
  [[ "$out" =~ ^DCW\|HUM-[0-9]+\| ]] || { echo "waiver ${id:0:8} is not from an owner (HUM-<n>)"; return 1; }
  body="$(base64 -d <<<"${out##*|}" 2>/dev/null | tr '\n' ' ')"
  keys="$(git -C "$1" log --format=%s "$2..HEAD" | grep -oE 'SPL-[0-9]+' | sort -u | paste -sd'|')"
  [[ -n "$keys" ]] && grep -qiwE "$keys" <<<"$body" && grep -qiE 'diff[ -]cap' <<<"$body" \
    && ! grep -qiE "\b(no|not|never|don'?t)\b[a-z ]{0,30}diff[ -]cap" <<<"$body" \
    || { echo "owner message ${id:0:8} does not say 'diff cap' and ${keys:-an issue key}"; return 1; }
  echo "owner waiver ${id:0:8}"
}

_pp_part_diff_cap() {  # <tree>
  local t="$1" base="${PRE_PUSH_BASE:-origin/master}" mb cnf cap n why
  mb="$(git -C "$t" merge-base "$base" HEAD 2>/dev/null)" || { echo "diff-cap: WARN no merge base with '$base' -- nothing to count"; return 0; }
  cnf="$(git -C "$t" show "$base:csi-spl-cnf/csi-spl/all.env.yaml" 2>/dev/null)" || cnf="{}"
  cap="$(yq '.env.prepush.diff_cap_lines // 0' <<<"$cnf" 2>/dev/null)" \
    && [[ "$cap" =~ ^[0-9]+$ ]] || { echo "diff-cap: FAIL cannot read env.prepush.diff_cap_lines of $base"; return 1; }
  ((cap > 0)) || { echo "diff-cap: PASS no limit on $base"; return 0; }
  n="$(_ppd_size "$t" "$mb" HEAD)" || { echo "diff-cap: FAIL cannot count the diff"; return 1; }
  ((n > cap)) || { echo "diff-cap: PASS $n changed lines, limit $cap"; return 0; }
  _ppd_reviewed "$t" "$mb" && { echo "diff-cap: PASS $n changed lines, limit $cap: only reverts and commits already on origin/review/*"; return 0; }
  why="$(_ppd_waiver "$t" "$mb")" && { echo "diff-cap: PASS $n changed lines, limit $cap: $why"; return 0; }
  echo "diff-cap: FAIL $n changed lines, limit $cap ($why). Split: push the first part that can land alone, the rest as its own job after it; or ask the owner for a message that says 'diff cap' and the issue key, and add the trailer 'Diff-cap-waiver: <its uuid>'"
  return 1
}

do_check_pre_push_diff_cap() { _pp_part_diff_cap "$APP_PATH"; }
