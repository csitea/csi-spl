#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 199 3.2 (row B1b, SPL-7152) -- cnf cluster_share reaches the
#          hub as SPOOL_HUB_CLUSTER_SHARE_*: the name in the 030 tfvars is the
#          one config.go reads, the value is the cnf's. A name that differs
#          would leave the gate off with nobody told.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
CNF="$APP_ROOT/csi-spl-cnf/csi-spl"
while read -r name key; do
  name="SPOOL_HUB_CLUSTER_SHARE_$name"
  grep -qF "env:\"$name\"" "$APP_ROOT/csi-spl-api/src/go/spool-hub-api/internal/config/config.go" \
    && pass "the hub reads $name" || fail "config.go does not name $name"
  for env in dev prd; do
    want=$(jq -r ".env.cluster_share.$key" "$CNF/$env.env.json")
    grep -E '^environment_variables ' "$CNF/$env/tf/030-cloud-run-hub.vars.tfvars" | grep -F "\"$name\": \"$want\"" >/dev/null \
      && pass "$env 030 carries $name=$want" || fail "$env 030 lacks $name=$want (cluster_share.$key)"
  done
done <<'KEYS'
ENABLED enabled
SAMPLE_MAX_AGE_S sample_max_age_s
WAITING_MAX_AGE_S waiting_max_age_s
LANE_CPU_CORES lane_estimate.cpu_cores
LANE_RAM_MB lane_estimate.ram_mb
KEYS

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
