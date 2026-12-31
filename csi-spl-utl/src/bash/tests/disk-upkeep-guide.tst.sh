#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Verify csi-spl-doc/doc/md/guides/disk-upkeep-of-a-box.md against the tree:
#   1. Every `./run -a <action>` on the page is defined in exactly one module
#      (csi-spl-orc or csi-spl-utl; never missing, never in two modules).
#   2. Every cron tag on the page has exactly one installer in orc/utl whose
#      code mentions that tag (on a tree before repair 2, box-disk-sweep and
#      disk-headroom fail with 2 installers).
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

mapfile -t tags < <(sed -n 's/^| `\([a-z0-9-]*\)` | `do_.*/\1/p' "$GUIDE" | sort -u)
(( ${#tags[@]} > 0 )) || { echo "FAIL: no cron tags found in $GUIDE"; exit 1; }

for t in "${tags[@]}"; do
  mapfile -t hits < <(grep -El "(csi-spl:|\\\$app:|\\\$SPL_ORG_APP:)$t([^a-z0-9-]|$)" \
    "$REPO_ROOT/csi-spl-orc/src/bash/run/"*install*.func.sh \
    "$REPO_ROOT/csi-spl-orc/src/bash/run/"*cron*.func.sh \
    "$REPO_ROOT/csi-spl-utl/src/bash/run/"*install*.func.sh 2>/dev/null | sort -u)
  if (( ${#hits[@]} == 1 )); then
    pass "cron tag $t has 1 installer ($(basename "${hits[0]}"))"
  else
    fail "cron tag $t expected 1 installer, got ${#hits[@]} (${hits[*]:-none})"
  fi
done

echo "=========================================="
echo "disk-upkeep-guide: $fails failure(s)"
echo "=========================================="
exit $(( fails > 0 ))
