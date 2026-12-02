#!/bin/bash
#------------------------------------------------------------------------------
# @description Refuse outgoing commits that add or change a test without
# @description red-control evidence (spec 193 T1, skill red-control-in-commit).
# @description For each non-merge commit of RED_CONTROL_RANGE that adds or
# @description changes a test file (*.tst.sh, test-*.sh, *_test.go,
# @description *.test.* / *.spec.* in js/mjs/cjs/ts/mts; never *.inc.sh), the
# @description body must carry, for EVERY such file, one line of each:
# @description   Red-control: <test> on <planted defect> -> rc=<n> failed=<n>
# @description   Green: <test> -> rc=0 passed=<n> failed=0 skipped=0
# @description A line counts for a file when it names its basename (a Go test
# @description also by its package dir, `<dir>/`). Vacuous is refused like
# @description absent: a red with rc=0 or failed=0 (the case never ran or never
# @description failed), a green with rc!=0, failed!=0, skipped!=0, passed=0,
# @description or a count left out. The counts are read after the last `->`,
# @description each a whole key=<digits> word (no not_skipped=0, no 0/2).
# @description A commit with no test file is n/a (a root commit is checked too).
# @description Read-only: it reads git only. Exit 0 = every commit OK or n/a,
# @description 1 = a commit refused (each named) or the range is unreadable.
# @param RED_CONTROL_RANGE (optional) - commits to check, default
# @param   origin/master..HEAD; a single sha checks that one commit
# @param RED_CONTROL_REPO (optional) - the git tree, default APP_PATH
# @example ./run -a do_spl_red_control_check
# @example RED_CONTROL_RANGE=HEAD~3..HEAD ./run -a do_spl_red_control_check
#------------------------------------------------------------------------------
do_spl_red_control_check() {
  local repo="${RED_CONTROL_REPO:-$APP_PATH}" range="${RED_CONTROL_RANGE:-origin/master..HEAD}"
  local -a shas=()
  local s refused=0 ok=0 na=0 out
  [[ "$range" == *..* ]] || range="${range}^!"
  out="$(git -C "$repo" rev-list --reverse --no-merges "$range" 2>&1)" ||
    { do_log "FATAL cannot read the range $range in $repo: $out"; return 1; }
  [[ -n "$out" ]] && mapfile -t shas <<<"$out"
  echo "RED-CONTROL check of ${#shas[@]} commit(s) in $range ($repo)"
  for s in "${shas[@]}"; do
    out="$(spl_red_control_commit "$repo" "$s")"
    case "$?" in
      0) ok=$((ok + 1)) ;;
      2) na=$((na + 1)) ;;
      *) refused=$((refused + 1)) ;;
    esac
    printf '%s\n' "$out"
  done
  if [[ "$refused" -gt 0 ]]; then
    do_log "FAIL $refused commit(s) change a test without a red control and a clean green run (REFUSE lines above; the format: skill red-control-in-commit)"
    return 1
  fi
  do_log "OK $ok commit(s) carry red + green evidence, $na change no test"
}

# spl_red_control_tests <repo> <sha>: the test files the commit adds or changes
spl_red_control_tests() {
  git -C "$1" diff-tree --root --no-commit-id --name-only -r --diff-filter=AMR "$2" |
    grep -E '(\.tst\.sh|(^|/)test-[^/]*\.sh|_test\.go|\.(test|spec)\.(js|mjs|cjs|ts|mts))$' |
    grep -vE '\.inc\.sh$'
}

# spl_red_control_commit <repo> <sha>: rc 0 OK, 1 refused, 2 n/a; one line out
# per verdict, one REFUSE line per missing or vacuous file
spl_red_control_commit() {
  local repo="$1" sha="$2" sub body f bad=0
  local -a files=()
  sub="$(git -C "$repo" log -1 --format='%h %s' "$sha")"
  mapfile -t files < <(spl_red_control_tests "$repo" "$sha")
  [[ "${#files[@]}" -eq 0 ]] && { echo "n/a  $sub (no test file added or changed)"; return 2; }
  body="$(git -C "$repo" log -1 --format='%B' "$sha")"
  for f in "${files[@]}"; do
    spl_red_control_file "$body" "$f" || { echo "REFUSE ${sha:0:12} $f: $SPL_RED_CONTROL_WHY"; bad=1; }
  done
  [[ "$bad" == 0 ]] || return 1
  echo "OK   $sub (${#files[@]} test file(s): red + green)"
}

# spl_red_control_file <body> <path>: 0 when a valid Red-control line AND a
# valid Green line name the file; else 1 with SPL_RED_CONTROL_WHY set
spl_red_control_file() {
  local body="$1" f="$2" b names line red=absent green=absent
  b="${f##*/}"; names="${b//./\\.}([^A-Za-z0-9_.-]|$)"
  [[ "$b" == *_test.go && "$f" == */* ]] && { line="${f%/*}"; names="$names|${line##*/}/"; }
  while IFS= read -r line; do
    grep -qiE "(^|[^A-Za-z0-9_.-])($names)" <<<"$line" || continue
    if grep -qiE '^red[- ]control:' <<<"$line"; then
      spl_red_control_red_ok "$line" && red=ok || [[ "$red" == ok ]] || red="vacuous ($line)"
    elif grep -qiE '^green:' <<<"$line"; then
      spl_red_control_green_ok "$line" && green=ok || [[ "$green" == ok ]] || green="vacuous ($line)"
    fi
  done <<<"$body"
  [[ "$red" == ok && "$green" == ok ]] && return 0
  SPL_RED_CONTROL_WHY="red control $red, green run $green"
  return 1
}

# spl_red_control_num <line> <key>: the number of the whole word "<key>=<n>"
# after the line's last "->" (the result, not the defect text), or nothing
spl_red_control_num() {
  grep -oiE "(^|[^A-Za-z0-9_])$2=[0-9]+([^A-Za-z0-9_/.]|$)" <<<"${1##*->}" |
    sed -n '1s/^[^=]*=\([0-9]*\).*/\1/p'
}

# spl_red_control_red_ok <line>: rc != 0 and failed >= 1, both stated
spl_red_control_red_ok() {
  local rc failed
  rc="$(spl_red_control_num "$1" rc)"; failed="$(spl_red_control_num "$1" failed)"
  [[ -n "$rc" && -n "$failed" ]] && (( 10#$rc != 0 && 10#$failed >= 1 ))
}

# spl_red_control_green_ok <line>: rc=0 passed>=1 failed=0 skipped=0, all stated
spl_red_control_green_ok() {
  local rc passed failed skipped
  rc="$(spl_red_control_num "$1" rc)"; passed="$(spl_red_control_num "$1" passed)"
  failed="$(spl_red_control_num "$1" failed)"; skipped="$(spl_red_control_num "$1" skipped)"
  [[ -n "$rc" && -n "$passed" && -n "$failed" && -n "$skipped" ]] &&
    (( 10#$rc == 0 && 10#$passed >= 1 && 10#$failed == 0 && 10#$skipped == 0 ))
}
