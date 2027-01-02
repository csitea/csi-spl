#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-10441: cron-fail-streak.sh, offline, with a stubbed sender.
#   1. fail x4, ok: exactly two lines, at the third failure and at the ok
#   2. fewer than three in a row: nothing, and an ok starts the count again
#   3. rc 75 is neither a failure nor a success
#   4. a failed send is tried again at the next run, failure and recovery; a
#      failure never told is told in the recovery line
#   5. a missing or broken state file starts at 0; the helper exits 0 always
#   6. 20 runs at once: every one counted, one line
#   7. the real sender: do_spl_alerts_note, DRY_RUN=0, the kind in its env
#   8. each of the three cron scripts hands over its job's code, keeps its own
#------------------------------------------------------------------------------
set -uo pipefail
ORC=$(cd "$(dirname "$0")/../../.." && pwd)
SCR="$ORC/src/bash/scripts"; H="${CRON_FAIL_BIN:-$SCR/cron-fail-streak.sh}"
fails=0
eq() { if [[ "$2" == "$3" ]]; then echo "PASS: $1"; else echo "FAIL: $1: want '$2', got '$3'"; fails=$((fails + 1)); fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export CRON_FAIL_STATE_DIR="$T/st" CRON_FAIL_SEND_CMD="$T/send" SPOOL_DESK_BOX=box-x SENT="$T/sent" HOME="$T"
# shellcheck disable=SC2016 # expanded by the stub itself
printf '#!/usr/bin/env bash\n[ ! -e "$SENT.down" ] || exit 1\nprintf "%%s %%s\\n" "$1" "$2" >>"$SENT"\n' >"$T/send"; chmod +x "$T/send"
runs() { local r; for r in "$@"; do bash "$H" job-a "$r" >>"$T/log" 2>&1 || echo "rc $?" >>"$T/bad"; done; }
kinds() { cut -d' ' -f1 "$SENT" 2>/dev/null | paste -sd' '; }
fresh() { rm -rf "$SENT" "$SENT.down" "$T/st"; }

runs 1 2; eq "1. two failures: nothing" "" "$(kinds)"
runs 1; eq "1. the third failure: one line" failing "$(kinds)"
runs 1; eq "1. the fourth: no second line" failing "$(kinds)"
runs 0 0; eq "1. then ok, ok: exactly two lines" "failing recovered" "$(kinds)"
eq "1. the lines name the job, the box and the count" 2 "$(grep -c '`job-a`.* on box-x: .*[34] .*runs in a row' "$SENT")"

fresh; runs 1 1 0 1 1 0; eq "2. never three in a row: nothing" "" "$(kinds)"
fresh; runs 1 75 1 75; eq "3. rc 75 is no failure" "" "$(kinds)"
runs 1 75; eq "3. rc 75 is no success" failing "$(kinds)"

fresh; touch "$SENT.down"; runs 1 1 1; rm "$SENT.down"; runs 1
eq "4. a failure line not sent goes out at the next run" failing "$(kinds)"
touch "$SENT.down"; runs 0; rm "$SENT.down"; runs 0 0
eq "4. a recovery line not sent goes out at the next run, once" "failing recovered" "$(kinds)"
fresh; touch "$SENT.down"; runs 1 1 1 0 1; rm "$SENT.down"; runs 0
eq "4. a failure never told is told at the recovery" "recovered 1" "$(kinds) $(grep -c 'after 3 failed runs.*could not be sent' "$SENT")"

fresh; mkdir -p "$T/st"; echo 'n=9; rm told=x' >"$T/st/job-a"; runs 1 1; eq "5. a broken state counts from 0" "" "$(kinds)"
runs 1; eq "5. and reaches the line" failing "$(kinds)"
: >"$T/file"; CRON_FAIL_STATE_DIR="$T/file/x" runs 1; runs "" abc; bash "$H" '../x' 1 >/dev/null || echo bad >>"$T/bad"
eq "5. the helper exits 0 in every case above" "" "$(cat "$T/bad" 2>/dev/null)"

fresh; for _ in {1..20}; do runs 1 & done; wait
eq "6. 20 at once: all counted, one line" "20 failing" "$(sed -nE 's/^n=([0-9]+) .*/\1/p' "$T/st/job-a") $(kinds)"

# a tree of its own: the real scripts beside a stub ./run
F="$T/fake/x-y-orc"; mkdir -p "$F/src/bash/scripts" "$F/lib/bash/funcs" "$F/src/bash/features/spawn-agents/lib" "$T/seat/prd/desk/t1/box-x/spool/c-002"
cp "$H" "$F/src/bash/scripts/cron-fail-streak.sh"
cp "$SCR"/{topic-prio-sync,prompts-sys-export,qas-ci-accept}-cron.sh "$F/src/bash/scripts/"
cp "$ORC/lib/bash/funcs/spl-desk-box.func.sh" "$F/lib/bash/funcs/"
cp "$ORC/src/bash/features/spawn-agents/lib/spool-env.inc.sh" "$F/src/bash/features/spawn-agents/lib/"
cat >"$F/run" <<'EOF_RUN'
#!/usr/bin/env bash
case "$2" in
  do_spl_alerts_note) echo "$DESK_ALERT_KIND DRY_RUN=$DRY_RUN ${ALERTS_NOTE_BODY:0:16}" >>"$SENT" ;;
  do_spl_seed_cache_refresh) exit 0 ;;
  *) exit "$STUB_RC" ;;
esac
EOF_RUN
chmod +x "$F/run"; unset CRON_FAIL_SEND_CMD
for j in topic-prio-sync prompts-sys-export qas-ci-accept; do
  fresh; codes=""
  for r in 4 4 4 0; do
    STUB_RC=$r SPL_ROLE_VENDOR=claude LEASE_CONF="$T/none" QAS_TOOLS=sh QAS_STATE_ROOT="$T/seat" bash "$F/src/bash/scripts/$j-cron.sh" >>"$T/log" 2>&1
    codes+="$? "
  done
  eq "8. $j keeps its own exit codes" "1 1 1 0 " "$codes"
  eq "7. $j: both lines through do_spl_alerts_note" \
    "cron-failing DRY_RUN=0 **Scheduled job |recovered DRY_RUN=0 **Scheduled job |" "$(tr '\n' '|' <"$SENT" 2>/dev/null)"
done
fresh; for _ in 1 2 3; do STUB_RC=4 SPL_ROLE_VENDOR=claude LEASE_CONF="$T/none" QAS_TOOLS=sh QAS_STATE_ROOT="$T/nobody" bash "$F/src/bash/scripts/qas-ci-accept-cron.sh" >>"$T/log" 2>&1; done
eq "8. qas-ci-accept on a box without the seat counts nothing" "" "$(ls "$T/st" 2>/dev/null)"

((fails == 0)) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
