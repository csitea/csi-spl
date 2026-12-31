#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Verify csi-spl-doc/doc/md/guides/disk-upkeep-of-a-box.md against the tree:
#   1. Every `./run -a <action>` on the page is defined in exactly one module
#      (csi-spl-orc or csi-spl-utl; never missing, never in two modules).
#   2. Every cron tag on the page has exactly one installer: of all
#      run/*.func.sh of both modules, one file writes the tag on a line that is
#      no comment, and it defines the action the page's row names. A
#      `box-cron:<name>` tag is written from box-crons.manifest: <name> must be
#      one row there, and the installer is the file that writes `box-cron:$...`.
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$TEST_DIR/../../../.." && pwd)
GUIDE="$REPO_ROOT/csi-spl-doc/doc/md/guides/disk-upkeep-of-a-box.md"

[[ -r "$GUIDE" ]] || { echo "FAIL: missing guide $GUIDE"; exit 1; }

mapfile -t actions < <(grep -oE 'do_[a-z0-9_]+' "$GUIDE" | sort -u)
(( ${#actions[@]} > 0 )) || { echo "FAIL: no actions found in $GUIDE"; exit 1; }

for a in "${actions[@]}"; do
  mods=()
  for m in csi-spl-orc csi-spl-utl; do
    if grep -Eq "^${a}\(\)" "$REPO_ROOT/$m/src/bash/run/"*.func.sh 2>/dev/null; then
      mods+=("$m")
    fi
  done
  if (( ${#mods[@]} == 1 )); then
    pass "action $a defined in ${mods[0]}"
  else
    fail "action $a expected 1 module, got ${#mods[@]} (${mods[*]:-none})"
  fi
done

MANIFEST="$REPO_ROOT/csi-spl-orc/cnf/box-crons/box-crons.manifest"
mapfile -t rows < <(sed -n 's/^| `\([a-z0-9:-]*\)` | `\(do_[a-z0-9_]*\)` .*/\1 \2/p' "$GUIDE" | sort -u)
(( ${#rows[@]} > 0 )) || { echo "FAIL: no cron tags found in $GUIDE"; exit 1; }

# a row the pattern above cannot read would go unchecked
n=$(sed -n '/^## 1/,/^## 2/p' "$GUIDE" | grep -c '^| `')
(( n == ${#rows[@]} )) || fail "section 1 of the page has $n rows, ${#rows[@]} of them readable"

for row in "${rows[@]}"; do
  read -r t installer <<<"$row"
  rx=":$t([^a-z0-9-]|\$)"
  if [[ "$t" == box-cron:* ]]; then
    n=$(grep -Ec "^${t#box-cron:} *\|" "$MANIFEST")
    [[ "$n" == 1 ]] || { fail "cron tag $t expected 1 row in box-crons.manifest, got $n"; continue; }
    rx=":box-cron:(\\\$|${t#box-cron:}([^a-z0-9-]|\$))"
  fi
  # the line number grep -n puts first is what ^[^:]*:[0-9]+: skips
  mapfile -t hits < <(grep -nE "$rx" "$REPO_ROOT"/csi-spl-{orc,utl}/src/bash/run/*.func.sh |
    grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' | cut -d: -f1 | sort -u)
  if (( ${#hits[@]} != 1 )); then
    fail "cron tag $t expected 1 installer, got ${#hits[@]} (${hits[*]:-none})"
  elif ! grep -Eq "^${installer}\(\)" "${hits[0]}"; then
    fail "cron tag $t is written by $(basename "${hits[0]}"), which does not define $installer"
  else
    pass "cron tag $t has 1 installer, $installer ($(basename "${hits[0]}"))"
  fi
done

echo "=========================================="
echo "disk-upkeep-guide: $fails failure(s)"
echo "=========================================="
exit $(( fails > 0 ))
