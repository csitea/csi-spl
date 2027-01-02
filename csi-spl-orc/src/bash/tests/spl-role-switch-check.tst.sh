#!/usr/bin/env bash
# SPL-10486: do_spl_role_switch_check, and the cron script that runs it.
set -uo pipefail
PROJ_PATH=$(cd "$(dirname "$0")/../../.." && pwd); export PROJ_PATH
fails=0
ok() { local w="$1"; shift; if "$@"; then echo "PASS: $w"; else echo "FAIL: $w: $out"; fails=$((fails + 1)); fi; }
T=$(mktemp -d); trap 'chmod -R u+rwx "$T"; rm -rf "$T"' EXIT
export SPOOL_TEST=1 SPOOL_ROOT="$T/spool" DESK_STATE_ROOT="$T/desks" SPOOL_DESK_BOX=box-a HOME="$T"
do_log() { echo "$*"; }
# shellcheck source=../run/spl-role-switch-check.func.sh
source "$PROJ_PATH/src/bash/run/spl-role-switch-check.func.sh"
run() { out="$(do_spl_role_switch_check 2>&1)"; rc=$?; }
has() { [[ "$out" == *"$1"* ]]; }

mkdir -p "$SPOOL_ROOT"/{dispatch,c-001/inbox,g-003/inbox} "$DESK_STATE_ROOT/prd/desk/t1/box-a/spool/c-001"
run; ok "1. no lease loop: 0, no seat is looked at" test "$rc" = 0 -a -z "${out##*no fleet lease loop*}"
: >"$SPOOL_ROOT/dispatch/fleet.run"; before="$(find "$T" | sort)"
run; ok "2. two seats that can switch: 0" test "$rc" = 0
ok "2. a Claude seat goes to grok" has "OK the switch c-001 -> g-001 would work"
ok "2. a grok seat goes back" has "OK the switch g-003 -> c-003 would work"
ok "2. a seat that is not here is skipped" test "$(grep -c 'the switch' <<<"$out")" = 2
ok "2. nothing moved" test "$before" = "$(find "$T" | sort)"
chmod 000 "$DESK_STATE_ROOT/prd/desk"
run; ok "3. a closed desk folder: 1" test "$rc" = 1
ok "3. the FAIL line names it" has "$DESK_STATE_ROOT/prd/desk cannot be entered"
chmod 700 "$DESK_STATE_ROOT/prd/desk"
printf '#!/bin/bash\necho "$1" >>"%s/as"; shift; exec "$@"\n' "$T" >"$T/as-user"; chmod +x "$T/as-user"
me="$(id -un)"
id() { if [[ "$*" == -un ]]; then echo other-user; else command id "$@"; fi; }
SPL_DESK_AS_CMD="$T/as-user" run; unset -f id
ok "4. another user's loop: planned as that user" test "$rc $(sort -u "$T/as" 2>/dev/null)" = "0 $me"

F="$T/orc"; mkdir -p "$F/src/bash/scripts"; cp "$PROJ_PATH/src/bash/scripts/fleet-stopped-alarm-cron.sh" "$F/src/bash/scripts/"
printf '#!/bin/bash\n[ "$2" != do_spl_role_switch_check ]\n' >"$F/run"; chmod +x "$F/run"
printf 'echo "$*" >>"%s/streak"\n' "$T" >"$F/src/bash/scripts/cron-fail-streak.sh"
out="$(FLEET_STOPPED_LOCK="$T/l" bash "$F/src/bash/scripts/fleet-stopped-alarm-cron.sh" 2>&1)"; rc=$?
ok "5. the cron script hands the failure over, its own result stays 0" test "$rc $(cat "$T/streak" 2>/dev/null)" = "0 role-switch-check 1"
if (( fails == 0 )); then echo "OK spl-role-switch-check"; else echo "FAILED: $fails"; exit 1; fi
