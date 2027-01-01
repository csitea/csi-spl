#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: archived-seats-tick-cron.sh (SPL-9614) runs do_spl_archived_seats_free
# every 10 s, and archived-seats-free-cron.sh only where no tick ended clean. A
# stubbed clock: $T/clk holds the seconds, the sleep stub adds to it, the ./run
# stub logs its start and adds the tick's length ($T/len, one per tick, else 1).
# The stub logs the lanes pass (ARCHIVED_PARK_ONLY=lanes, SPL-9613) to $T/lanes, no tick of its own.
# No case waits. RED CONTROL: without the script every case fails; without
# `end + 60` c stops at 50 s; without the flock e ticks; without the 10 min limit h and j never end
# (the ./run stub kills a loop at its 100th tick, rc 143).
# Cases k to p (SPL-10329): a tick with nothing to close starts no action. $T/ans, when it is there, makes the ./run stub
# leave the script of the hub reads, which logs its second to $T/asks and runs $T/ans. RED CONTROL: on 372a43c97e k starts
# 12 actions, not 2, and p 14; a script that takes any answer for an empty one fails l and m.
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
[ ! -e "$T/ans" ] || printf 'cat %q >>%q; . %q\n' "$T/clk" "$T/asks" "$T/ans" >"\${ARCHIVED_SEATS_ASK_FILE:-/dev/null}"
c=\$(cat "$T/clk"); echo "\$c" >>"$T/ticks"; echo "\$2" >>"$T/acts"
n=\$(wc -l <"$T/ticks"); (( n < 100 )) || kill "\$(cat "$T/pid")"
l=\$(sed -n "\${n}p" "$T/len" 2>/dev/null); echo \$((c + \${l:-1})) >"$T/clk"
echo "the same line"
[ "\$n" != "\${FAIL_AT:-0}" ]
EOF
chmod +x "$TK/run" "$T/bin/clock" "$T/bin/nap"
tick() { # <tick lengths> [env...]: a loop from second 0, its output in $out, its starts in $starts
  printf '%s\n' $1 >"$T/len"; shift; echo 0 >"$T/clk"; : >"$T/ticks"; : >"$T/acts"; : >"$T/lanes"; : >"$T/asks"
  out="$(env ARCHIVED_SEATS_CLOCK_CMD="$T/bin/clock" ARCHIVED_SEATS_SLEEP_CMD="$T/bin/nap" ARCHIVED_SEATS_TICK_LOCK="$T/tick.lock" \
    "$@" bash -c 'echo $$ >"$1"; exec bash "$2"' _ "$T/pid" "$TK/src/bash/scripts/archived-seats-tick-cron.sh" 2>&1)"; rc=$?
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
# the limit (SPL-10064): a run that is 10 min old ends with its minute, before cron's start at 660 s
all() { for _ in $(seq 100); do echo "$1"; done; }
for l in 7 8 12 20; do
  tick "$(all $l)"; e="$(cat "$T/clk")"
  [[ $rc -eq 0 && $e -ge 600 && $e -lt 660 && "$out" == *"STOP archived-seats-tick"* ]] &&
    pass "h ticks of $l s: the run ends at $e s" || fail "h ticks of $l s: rc=$rc, clock $e s after $(wc -l <"$T/ticks") ticks"
done
tick "$(all 3)"
[[ $rc -eq 0 && "$starts" == "0 10 20 30 40 50" ]] && pass "h2 ticks of 3 s end in their first minute, as before" || fail "h2 rc=$rc starts '$starts'"
tick "900"
[[ $rc -eq 0 && "$starts" == "0 900 910 920 930 940 950" ]] && pass "i one tick of 15 min: the minute it ends in is still covered" || fail "i rc=$rc starts '$starts'"
tick "$(all 8)" FAIL_AT=70; f1=$rc; tick "$(all 8)" FAIL_AT=3
[[ $f1 -eq 0 && $rc -eq 1 && "$(cat "$T/clk")" -lt 660 && "$out" == *"failed=1 "* ]] && pass "j a failed tick in a long run: it ends at the limit, exit 1" || fail "j rc=$f1/$rc, clock $(cat "$T/clk")"

none='{"fleet":"main","lanes":[]}' one='{"fleet":"main","lanes":[{"agent_id":"c-701"}]}'
ans() { printf '%s\n' "$1" >"$T/ans"; } # the hub's two answers, as a script
asks() { paste -sd' ' "$T/asks"; }
acts() { cat "$T/acts" "$T/lanes" | wc -l; }
ans "echo '$none'; echo '$none'"; rm -f "$T/tick.ok"; tick ""
[[ $rc -eq 0 && "$(acts)" == 2 && "$starts" == 0 && "$(wc -l <"$T/asks")" == 5 && -e "$T/tick.ok" && "$out" == *"ticks=6 failed=0"* ]] &&
  pass "k no lane to close: one full tick a minute (2 actions), then 5 asks" || fail "k rc=$rc $(acts) actions, starts '$starts', asks '$(asks)': $out"
touch -d '-20 min' "$T/tick.ok"; tick "1 1"; [[ -n "$(find "$T/tick.ok" -mmin -1)" ]] && pass "k2 the clean mark is fresh" || fail "k2"
# the answer changes at second 30: the same tick starts both actions, and each later one while a lane is named
for w in "echo '$one'; echo '$none'" "echo '$none'; echo '$one'"; do
  ans "if [ \$(cat '$T/clk') -ge 30 ]; then $w; else echo '$none'; echo '$none'; fi"; tick ""
  [[ $rc -eq 0 && "$starts" == "0 30 40 50" && "$(wc -l <"$T/lanes")" == 4 ]] && pass "l a lane in the answer: both actions in the same tick" || fail "l ($w) rc=$rc starts '$starts'"
done
# an answer that is not two empty lists: the full tick, as before
for w in ":" "echo '$none'" "echo '$none'; echo '{}'" "echo '$none'; echo '{\"lanes\":null}'" "echo '$none'; echo nonsense" "echo '$none'; echo '$none'; exit 1" "echo '$none'; echo '$none'; echo '$none'"; do
  ans "$w"; tick ""
  [[ $rc -eq 0 && "$starts" == "0 10 20 30 40 50" ]] && pass "m answer [$w]: the full tick" || fail "m [$w] rc=$rc starts '$starts'"
done
ans "echo '$none'; echo '$none'"
tick "" FAIL_AT=1; [[ $rc -eq 1 && "$starts" == "0 10" ]] && pass "n after a failed full tick the next one is full" || fail "n rc=$rc starts '$starts'"
tick "" LANES_RC=1; [[ $rc -eq 1 && "$starts" == "0 10 20 30 40 50" ]] && pass "n2 the same for a failed lanes pass" || fail "n2 rc=$rc starts '$starts'"
tick "65"; [[ $rc -eq 0 && "$starts" == "0 115" && "$(wc -l <"$T/asks")" == 5 ]] && pass "p a long run: full again after 5 asks" || fail "p rc=$rc starts '$starts' asks '$(asks)'"
rm -f "$T/ans"

echo "archived-seats-tick-cron: $fails failure(s)"
[[ $fails -eq 0 ]]
