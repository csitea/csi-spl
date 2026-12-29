#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the asks tick never dead-letters a queued ask (SPL-9996, spec 157).
#   1. CONTROL: an open ask raised 5 times is dead-lettered
#   2. an ask already queued when the tick reads the book is left alone
#   3. an ask queued AFTER that read, before the fallback, is left alone too
#      (red before SPL-9996: the fallback judged the book read at the start)
#------------------------------------------------------------------------------
set -uo pipefail
PROJ_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
export SPOOL_TEST=1 SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/box.env" SPOOL_DESK_BOX=boxa T PROJ_PATH="$PROJ_ROOT" \
  ASKS_FLEET=main ASKS_HUB_CMD="$T/hub" ASKS_SEND="$T/send" ASKS_SEATS_CMD="$T/seats" ASKS_ALERT_CMD=true \
  ASKS_HOLDER=c-001@boxa ASKS_HUB_BACKOFF=0 ASKS_MAX_RAISES=4
mkdir -p "$SPOOL_ROOT/dispatch" "$SPOOL_ROOT/asks"
echo c-001@boxa >"$SPOOL_ROOT/asks/.holder"  # no handover this tick
printf '#!/usr/bin/env bash\n[ "$2" = list ] && exec cat "$T/book"\necho "$*" >>"$T/ops"; echo "{}"\n' >"$T/hub"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/send"
# the seat lookup runs between the book read and the fallback: $T/late is the book from then on
printf '#!/usr/bin/env bash\n[ -f "$T/late" ] && cp "$T/late" "$T/book"\necho c-002@boxa\n' >"$T/seats"
chmod +x "$T/hub" "$T/send" "$T/seats"
book() {  # STATE
  jq -nc --arg s "$1" '{asks: [{ask_id: "99960001-0000-4000-8000-000000000001", role: "orch", kind: "task", from: "c-009@boxa",
    topic: "t-1", summary: "place it", state: $s, raised_n: 5, age_s: 7200, quiet_s: 7200,
    created_at: "2026-12-29T08:00:00Z", updated_at: "2026-12-29T08:00:00Z"}]}'
}
check() {  # WHAT WANT-DEAD(0|1) BOOK [LATE]
  local n
  rm -f "$T/ops" "$T/late" "$SPOOL_ROOT"/asks/*.json
  printf '%s' "$3" >"$T/book"; [[ -z "${4:-}" ]] || printf '%s' "$4" >"$T/late"
  bash -c 'do_log() { echo "$*"; }
    for f in spl-lane-map spl-asks-open spl-asks-tick; do source "$PROJ_PATH/src/bash/run/$f.func.sh"; done
    do_spl_asks_tick' >"$T/out" 2>&1
  n="$(grep -c '^ask dead ' "$T/ops" 2>/dev/null)"
  if [[ "${n:-0}" == "$2" ]] && grep -q 'asks tick: holder' "$T/out"; then echo "PASS: $1"
  else echo "FAIL: $1: dead ops ${n:-0}, want $2: $(cat "$T/out")"; fails=$((fails + 1)); fi
}
check "1. control: an open ask raised 5 times is dead-lettered" 1 "$(book open)"
check "2. a queued ask raised 5 times is not dead-lettered" 0 "$(book queued)"
check "3. an ask queued after the tick read its book is not dead-lettered" 0 "$(book open)" "$(book queued)"
echo "$fails failed"
exit $((fails > 0))
