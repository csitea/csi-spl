#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: ./run names an action, or helps to find one (SPL-10212), checked in
#          a fixture repo (a root and one module) with the real run.sh:
#   1. -a / --actions with no value: usage, exit 64, no shell error
#   2. --find <word>: name or first @description line, any case, one line each
#   3. --find with no word: exit 64; no match, a regex as word: exit 1
#   4. an unknown name (regex characters too): the 3 nearest names, exit 1
#   5. two -a in one call both run; an action keeps its own --find flag
# Red control: RUN_SH=<run.sh of the commit before> bash <this file>
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
RUN_SH="${RUN_SH:-$TEST_DIR/../run/run.sh}"

fails=0
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
R="$T/repo"; mkdir -p "$T/home"

# mk <action> <description> <body>: an action of the module
mk() {
  printf '#!/bin/bash\n# @description %s\n# @description second zebra line\ndo_%s() {\n  %s\n}\n' \
    "$2" "$1" "$3" >"$R/alpha/src/bash/run/${1//_/-}.func.sh"
}
for d in "$R" "$R/alpha"; do
  mkdir -p "$d/src/bash/run" "$d/lib/bash/funcs"
  install -m 755 "$RUN_SH" "$d/src/bash/run/run.sh"
  ln -s src/bash/run/run.sh "$d/run"
done
printf 'do_%s() { :; }\n' detect_base_paths load_config require_bin verify_symlinks \
  parse_metadata >"$R/alpha/lib/bash/funcs/fixture.func.sh"
mk review_go "Sends the GO of a Review." 'echo "GO-RAN $*"'
mk review_line "Checks one line." 'echo LINE-RAN'
mk disk_sweep "Frees space after a review." 'echo SWEEP-RAN'
mk owns_find "Reads its own flag." 'case "${1:-}" in --find) echo "OWN-FIND $2" ;; esac'

# is <label> <dir> <rc> <glob> <args...>: ./run in <dir>, no terminal
is() {
  local label="$1" dir="$2" want="$3" glob="$4" out rc; shift 4
  out=$(cd "$dir" && env -i PATH=/usr/bin:/bin HOME="$T/home" VAR_DIR="$T/var" \
    XDG_CACHE_HOME="$T/cache" ./run "$@" 2>&1 </dev/null); rc=$?
  # shellcheck disable=SC2053 # the right side is a glob on purpose
  if [[ $rc -eq $want && "$out" == $glob && "$out" != *"Command '"* ]]; then echo "PASS: $label"
  else echo "FAIL: $label -- rc=$rc $(tail -4 <<<"$out")"; fails=$((fails + 1)); fi
}

for d in "$R/alpha" "$R"; do
  p=${d##*/}
  is "$p 1. --actions alone" "$d" 64 '*--actions needs*Usage:*--find <word>*' --actions
  is "$p 1. -a alone" "$d" 64 '*-a needs*Usage:*' -a
  is "$p 2. name or description, any case" "$d" 0 \
    $'do_disk_sweep *Frees space after a review.\ndo_review_go *\ndo_review_line *Checks one line.' --find REVIEW
  is "$p 3. --find with no word" "$d" 64 '*--find needs a word*Usage:*' --find
  is "$p 3. a word only on the second description line" "$d" 1 'no action holds "zebra"*' --find zebra
  is "$p 3. a regex is plain text" "$d" 1 'no action holds "rev.*"*' --find 'rev.*'
  is "$p 4. a typo gets three names" "$d" 1 \
    '*NOT found*nearest names: do_review_go, do_review_line, do_???*' -a do_reveiw_go
  is "$p 4. regex characters in the name" "$d" 1 '*NOT found*nearest names: do_*, do_*, do_*' -a 'do_[x.*\('
  is "$p 5. two actions in one call" "$d" 0 '*GO-RAN*LINE-RAN*' -a do_review_go -a do_review_line
  is "$p 5. an action's own --find" "$d" 0 '*OWN-FIND x1*' -a do_owns_find --find x1
done

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
