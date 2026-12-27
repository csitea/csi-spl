#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: archived-seats-tick-cron.sh (SPL-9614) runs do_spl_archived_seats_free
# every 10 s, and archived-seats-free-cron.sh only where no tick ended clean. A
# stubbed clock: $T/clk holds the seconds, the sleep stub adds to it, the ./run
# stub logs its start and adds the tick's length ($T/len, one per tick, else 1).
# The stub logs the lanes pass (ARCHIVED_PARK_ONLY=lanes, SPL-9613) to $T/lanes, no tick of its own.
# No case waits. RED CONTROL: without the script every case fails; without
# `end + 60` c stops at 50 s; without the flock e ticks.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

TK="$T/orc"; mkdir -p "$TK/src/bash/scripts" "$T/bin"
cp "$PROJ_ROOT/src/bash/scripts/archived-seats-tick-cron.sh" "$PROJ_ROOT/src/bash/scripts/archived-seats-free-cron.sh" "$TK/src/bash/scripts/"
printf '#!/bin/sh\ncat %q\n' "$T/clk" >"$T/bin/clock"
printf '#!/bin/sh\necho $(($(cat %q) + $1)) >%q\n' "$T/clk" "$T/clk" >"$T/bin/nap"
cat >"$TK/run" <<EOF
#!/usr/bin/env bash
[ "\${ARCHIVED_PARK_ONLY:-}" != lanes ] || { echo "\$2 after \$(wc -l <"$T/ticks")" >>"$T/lanes"; exit "\${LANES_RC:-0}"; }
c=\$(cat "$T/clk"); echo "\$c" >>"$T/ticks"; echo "\$2" >>"$T/acts"
n=\$(wc -l <"$T/ticks"); l=\$(sed -n "\${n}p" "$T/len" 2>/dev/null); echo \$((c + \${l:-1})) >"$T/clk"
echo "the same line"
[ "\$n" != "\${FAIL_AT:-0}" ]
EOF
chmod +x "$TK/run" "$T/bin/clock" "$T/bin/nap"
tick() { # <tick lengths> [env...]: a loop from second 0, its output in $out, its starts in $starts
  printf '%s\n' $1 >"$T/len"; shift; echo 0 >"$T/clk"; : >"$T/ticks"; : >"$T/acts"; : >"$T/lanes"
  out="$(env ARCHIVED_SEATS_CLOCK_CMD="$T/bin/clock" ARCHIVED_SEATS_SLEEP_CMD="$T/bin/nap" ARCHIVED_SEATS_TICK_LOCK="$T/tick.lock" \
    "$@" bash "$TK/src/bash/scripts/archived-seats-tick-cron.sh" 2>&1)"; rc=$?
  starts="$(paste -sd' ' "$T/ticks")"
}
slow() { : >"$T/acts"; env ARCHIVED_SEATS_LOCK="$T/slow.lock" ARCHIVED_SEATS_TICK_LOCK="$T/tick.lock" bash "$TK/src/bash/scripts/archived-seats-free-cron.sh" 2>&1; }
slow >"$T/slow.out"
[[ "$(paste -sd' ' "$T/acts")" == "do_spl_archived_seats_free do_spl_archived_followup do_spl_archived_queue_park" ]] && grep -q "WARN no archived-seats-tick" "$T/slow.out" &&
  pass "a no clean tick in 10 min (row not installed): the slow job frees the lanes itself, with a WARN" || fail "a: $(cat "$T/acts" "$T/slow.out")"
tick ""
[[ $rc -eq 0 && "$starts" == "0 10 20 30 40 50" && "$(cat "$T/clk")" -lt 60 && "$(sort -u "$T/acts")" == do_spl_archived_seats_free && "$(grep -c 'the same line' <<<"$out")" == 1 ]] &&
  pass "b a tick every 10 s, done before the next start, a repeated output printed once" || fail "b rc=$rc starts '$starts' end $(cat "$T/clk"): $out"
slow >/dev/null
[[ "$(paste -sd' ' "$T/acts")" == "do_spl_archived_followup do_spl_archived_queue_park" ]] && pass "b2 with a clean tick the slow job keeps its two steps only" || fail "b2: $(cat "$T/acts")"
tick "1 1 1 1 1 20"
[[ $rc -eq 0 && "$starts" == "0 10 20 30 40 50 70 80 90 100 110" ]] && pass "c a tick past its minute: the loop covers the minute whose start was skipped" || fail "c rc=$rc starts '$starts'"
[[ "$(cat "$T/lanes")" == "$(for i in $(seq 11); do echo "do_spl_archived_queue_park after $i"; done)" ]] && pass "c2 each tick runs the issues' lanes pass, after the discussions' step" || fail "c2: $(cat "$T/lanes")"
rm -f "$T/tick.ok"; tick "" LANES_RC=1
[[ $rc -eq 1 && "$starts" == "0 10 20 30 40 50" && "$out" == *"rc=0 (discussions) rc=1 (issues)"* && -e "$T/tick.ok" ]] &&
  pass "c3 a failed lanes pass is logged, the loop goes on, the slow job need not free the discussions' lanes" || fail "c3 rc=$rc starts '$starts': $out"
tick "" FAIL_AT=2
[[ $rc -eq 1 && "$starts" == "0 10 20 30 40 50" && "$out" == *"WARN archived-seats-tick: a tick failed rc=1"* && "$out" == *"ticks=6 failed=1"* ]] &&
  pass "d a failed tick is logged, the loop goes on, exit 1" || fail "d rc=$rc starts '$starts': $out"
exec 6>"$T/tick.lock"; flock -n 6; tick ""; exec 6>&-
[[ $rc -eq 0 && -z "$starts" && "$out" == *"another archived-seats-tick run holds"* ]] && pass "e a second loop runs no tick" || fail "e rc=$rc starts '$starts': $out"
tick "" ARCHIVED_SEATS_TICK_S=0
[[ $rc -eq 2 && -z "$starts" ]] && pass "f ARCHIVED_SEATS_TICK_S=0 refused, exit 2" || fail "f rc=$rc: $out"
# the bound: the latest close start of an archive made at any second of the
# loop is the first tick start 30 s or more after it: at most 40 s, 45 allowed
tick "5 5 5 5 5 5"; worst=0
for a in $(seq 0 20); do for t in $starts; do (( t - a >= 30 )) && { (( t - a > worst )) && worst=$((t - a)); break; }; done; done
(( worst >= 30 && worst <= 45 )) && pass "g ticks of 5 s: a close starts at most $worst s after the archive" || fail "g worst $worst s, starts '$starts'"

echo "archived-seats-tick-cron: $fails failure(s)"
[[ $fails -eq 0 ]]
