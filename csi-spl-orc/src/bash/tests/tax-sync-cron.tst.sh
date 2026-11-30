#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-6899 tax-sync-cron.sh, the weekly row S5 of spec 143
# taxes-tab.md: it runs do_spl_tax_sync DRY_RUN=0 for dev, then prd, on the
# year's index of the private tax project. The script runs from a copy in a
# fake orc tree whose ./run is a stub that records each call; the index is
# an empty file (the stub never reads it).
#   1. no index on the box: one SKIP line, exit 0, ./run never called
#   2. an index: dev then prd, each with TAX_INDEX_FILE and DRY_RUN=0, exit 0
#   3. dev fails: exit 1, prd never called (dev leads prd)
#   4. a worktree path is refused (exit 2) unless TAX_SYNC_ALLOW_WORKTREE=1
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

ORC="$T/orc"
mkdir -p "$ORC/src/bash/scripts" "$T/data/2026"
cp "$PROJ_ROOT/src/bash/scripts/tax-sync-cron.sh" "$ORC/src/bash/scripts/"
cat >"$ORC/run" <<'STUB'
#!/usr/bin/env bash
echo "$ENV $TAX_INDEX_FILE $DRY_RUN $*" >>"$CALLS"
[[ "$ENV" == "${STUB_FAIL_ENV:-none}" ]] && { echo "FATAL stub refusal"; exit 1; }
echo "OK filed tax snapshot s-$ENV: 1 document(s)"
STUB
chmod +x "$ORC/run"

cron() { : >"$T/calls"; env CALLS="$T/calls" TAX_SYNC_DATA_DIR="$T/data" TAX_SYNC_YEAR=2026 "$@" bash "$ORC/src/bash/scripts/tax-sync-cron.sh" >"$T/o" 2>&1; }

# --- 1. no index ---------------------------------------------------------------
cron; rc=$?
[[ $rc -eq 0 ]] && grep -q "SKIP no readable tax index for 2026" "$T/o" && [[ ! -s "$T/calls" ]] \
  && pass "1. no index: SKIP, exit 0, nothing run" || fail "1. no index: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 2. dev then prd -------------------------------------------------------------
: >"$T/data/2026/index.tsv"
cron; rc=$?
want="dev $T/data/2026/index.tsv 0 -a do_spl_tax_sync
prd $T/data/2026/index.tsv 0 -a do_spl_tax_sync"
[[ $rc -eq 0 && "$(cat "$T/calls")" == "$want" ]] && grep -q "prd OK filed tax snapshot s-prd" "$T/o" \
  && pass "2. dev then prd, DRY_RUN=0, the year's index" || fail "2. sync: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 3. dev fails: prd not run --------------------------------------------------
cron STUB_FAIL_ENV=dev; rc=$?
[[ $rc -eq 1 && "$(cat "$T/calls")" == "dev $T/data/2026/index.tsv 0 -a do_spl_tax_sync" ]] \
  && grep -q "WARN do_spl_tax_sync failed in dev" "$T/o" \
  && pass "3. a failed dev stops prd" || fail "3. dev fail: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 4. worktree refusal ---------------------------------------------------------
WT="$T/x-wt/c-000/csi-spl-orc"
mkdir -p "$WT/src/bash/scripts" && cp "$ORC/run" "$WT/run" && cp "$ORC/src/bash/scripts/tax-sync-cron.sh" "$WT/src/bash/scripts/"
: >"$T/calls"; env CALLS="$T/calls" TAX_SYNC_DATA_DIR="$T/data" TAX_SYNC_YEAR=2026 bash "$WT/src/bash/scripts/tax-sync-cron.sh" >"$T/o" 2>&1; rc=$?
: >"$T/calls2"; env CALLS="$T/calls2" TAX_SYNC_DATA_DIR="$T/data" TAX_SYNC_YEAR=2026 TAX_SYNC_ALLOW_WORKTREE=1 bash "$WT/src/bash/scripts/tax-sync-cron.sh" >/dev/null 2>&1; rc2=$?
[[ $rc -eq 2 && ! -s "$T/calls" && $rc2 -eq 0 && -s "$T/calls2" ]] && grep -q "FATAL .* is in an agent worktree" "$T/o" \
  && pass "4. a worktree is refused unless allowed" || fail "4. worktree: rc=$rc rc2=$rc2 $(cat "$T/o")"

(( fails == 0 )) && echo "ALL PASS: tax-sync-cron" || { echo "FAILED: $fails"; exit 1; }
