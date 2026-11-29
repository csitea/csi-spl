#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the Go du walker of spec 071 8.3.2 (SPL-6318 row T12a, csi-spl-api
#   internal/hubclient/box_du.go) sizes each bucket as GNU `du -kx` does.
#   One fixture tree goes through both: `du -kx --max-depth=2 <root>` and the
#   walker's bucket sizes (TestBoxDuParityOut, run with `go test`). Each Go
#   bucket must carry du's KiB for that path, and every directory du prints 2
#   below the root must be a Go bucket. The tree holds what makes the sizes
#   differ when the walker gets them wrong:
#     - a hardlinked file (counted once, du's (st_dev, st_ino) dedup);
#     - a symlink to a big file outside its bucket (never followed);
#     - a sparse file (allocated blocks, not st_size);
#     - nested directories, a depth-1 leaf, a file at depth 1, an empty dir.
#   The -x boundary needs a second filesystem; box_du_test.go plants one.
# Red control (spec 8.8.1, T12a (1)): remove the walker's hardlink dedup:
#   the a/two bucket differs.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
APP_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
API="$APP_ROOT/csi-spl-api/src/go/spool-hub-api"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
# GNU du: Ubuntu 26.04 links du to uutils and ships GNU as gnudu
DU=""
for c in gnudu du; do
  if command -v "$c" >/dev/null && [[ "$("$c" --version 2>/dev/null)" == *GNU* ]]; then DU="$c"; break; fi
done
[[ -n "$DU" ]] || { echo "SKIP: no GNU du (the parity reference)"; exit 0; }
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || true
GO="$(command -v go || true)"
[[ -n "$GO" ]] || { echo "SKIP: no go toolchain (the Go half cannot run)"; exit 0; }
T=$(mktemp -d -p /tmp box-du-parity.XXXXXX) # not $TMPDIR: under /home the Go walker redacts the user segment (spec 8.7.2)
trap 'rm -rf "$T"' EXIT
R="$T/root"

# kib <path> <n>: a file of n KiB of data
kib() { mkdir -p "$(dirname "$1")" && head -c "$(($2 * 1024))" /dev/zero | tr '\0' x >"$1"; }

kib "$R/a/one/f" 64
kib "$R/far/away/big" 256
ln -s ../../far/away/big "$R/a/one/to-big" # short: inline on ext4, no block of its own
kib "$R/a/two/f" 64
ln "$R/a/two/f" "$R/a/two/f-link"
kib "$R/a/three/sub/g" 8
kib "$R/a/three/sub/deeper/h" 4
kib "$R/a/sparse/data" 4
truncate -s 10M "$R/a/sparse/hole"
kib "$R/leaf/f" 16
kib "$R/top-file" 32
mkdir -p "$R/empty"

# du's KiB of each directory 1 or 2 below the root, as {path: kb}
"$DU" -kx --max-depth=2 "$R" 2>/dev/null | awk -F'\t' -v r="$R" '$2 != r {print $2 "\t" $1}' |
  jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {(.[0]): (.[1] | tonumber)}) | add' >"$T/du.json"
(cd "$API" && env BOX_DU_PARITY_ROOT="$R" BOX_DU_PARITY_OUT="$T/go.json" GOTOOLCHAIN=local GOFLAGS=-mod=mod \
  "$GO" test -count=1 -run '^TestBoxDuParityOut$' ./internal/hubclient/ >"$T/go.log" 2>&1) ||
  { fail "the Go walker failed: $(tail -5 "$T/go.log")"; echo "$fails FAILED"; exit 1; }

# 1. every Go bucket carries du's size
while IFS=$'\t' read -r p kb; do
  want="$(jq -r --arg p "$p" '.[$p] // "none"' "$T/du.json")"
  [[ "$want" == "$kb" ]] && pass "1. ${p#"$R"/}: $kb KiB, as du -kx" || fail "1. ${p#"$R"/}: go $kb KiB, du $want"
done < <(jq -r 'to_entries[] | "\(.key)\t\(.value)"' "$T/go.json")

# 2. every directory 2 below the root is a Go bucket; a depth-1 one only
#    when it has no subdirectory (leaf, empty)
while read -r p; do
  jq -e --arg p "$p" 'has($p)' "$T/go.json" >/dev/null && pass "2. ${p#"$R"/} is a bucket" || fail "2. ${p#"$R"/} (du depth 2) is no Go bucket"
done < <(jq -r --arg r "$R/" 'keys[] | select(ltrimstr($r) | test("/"))' "$T/du.json")
got="$(jq -c --arg r "$R/" '[keys[] | ltrimstr($r) | select(test("/") | not)] | sort' "$T/go.json")"
[[ "$got" == '["empty","leaf"]' ]] && pass "2. depth-1 buckets are the leaves only ($got)" || fail "2. depth-1 buckets $got, want [\"empty\",\"leaf\"]"

# 3. the fixture does what it claims: the hardlink pair is one file to du,
#    the sparse file is not its 10 MiB
[[ "$(jq -r --arg p "$R/a/two" '.[$p]' "$T/du.json")" == "$(jq -r --arg p "$R/a/one" '.[$p]' "$T/du.json")" ]] &&
  pass "3. du counts a/two's hardlink once (= a/one, whose symlink is not followed)" || fail "3. the hardlink fixture is not as named"
(( $(jq -r --arg p "$R/a/sparse" '.[$p]' "$T/du.json") < 1024 )) && pass "3. the sparse file counts its blocks, not 10 MiB" ||
  fail "3. the sparse fixture is not as named"

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
