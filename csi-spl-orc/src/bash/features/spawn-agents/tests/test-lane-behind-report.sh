#!/usr/bin/env bash
# test-lane-behind-report.sh — the rebase-often count (SPL-8224, seed
#   INTEGRATION (3b)): per live lane with unlanded work, how many commits it is
#   behind origin/master and for how long; DUE at 10 behind or 5 min behind;
#   the summary median and max; lanes with no work, role seats and torn-down
#   worktrees left out; --nudge sends one note per DUE lane and holds it for an
#   hour. Red on the parent: the script does not exist there.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="$T_SCRIPTS/lane-behind-report.sh"
check "the script exists (parent: missing -> FAIL)" test -f "$R"
now="$(date -u -d '2026-12-16 12:00:00' +%s)"
G=(git -c user.name=FirstName\ LastName -c user.email=dev@example.com)
O="$T_TMP/origin.git"; M="$T_TMP/main"; W="$T_TMP/wt"
git init -q --bare "$O"; git init -q "$M"; git -C "$M" branch -M master 2>/dev/null
for i in $(seq 1 20); do
  d="2026-12-16T10:00:00Z"; [ "$i" -ge 18 ] && d="2026-12-16T11:55:00Z"
  GIT_COMMITTER_DATE="$d" "${G[@]}" -C "$M" commit -q --allow-empty -m "m$i"
done
git -C "$M" branch -M master; git -C "$M" remote add origin "$O"; git -C "$M" push -q origin master
lane() {  # ID BASE(1..20) AHEAD
  git clone -q "$O" "$W/$1"
  git -C "$W/$1" reset -q --hard "$(git -C "$M" rev-list --reverse master | sed -n "${2}p")"
  for j in $(seq 1 "$3"); do "${G[@]}" -C "$W/$1" commit -q --allow-empty -m "w$j"; done
}
lane c-050 5 1; lane c-051 16 1; lane c-052 18 2; lane c-053 20 1; lane c-054 10 0; lane c-002 1 1
mkdir -p "$W/c-055"
printf '%s\t%s\t%s\t%s\t%s\n' \
  c-050 claude %1 "$W/c-050" 20261216T090000Z c-051 claude %2 "$W/c-051" 20261216T090000Z \
  c-052 claude %3 "$W/c-052" 20261216T090000Z c-053 claude %4 "$W/c-053" 20261216T090000Z \
  c-054 claude %5 "$W/c-054" 20261216T090000Z c-002 claude %6 "$W/c-002" 20261216T090000Z \
  c-055 claude %7 "$W/c-055" 20261216T090000Z c-056 claude %8 "$W/gone" 20261216T090000Z \
  >"$SPOOL_ROOT/registry.tsv"

out="$(LANE_BEHIND_NOW="$now" bash "$R" 2>&1)"; rc=$?
eq "exits 0" 0 "$rc"
eq "lanes with work, most behind first; DUE at 10 behind or 5 min behind" "c-050 ahead=1 behind=15 behind_min=120 DUE
c-051 ahead=1 behind=4 behind_min=120 DUE
c-052 ahead=2 behind=2 behind_min=5 DUE
c-053 ahead=1 behind=0 behind_min=- ok
lanes=4 due=3 median_behind=3 max_behind=15" "$out"
hasnt "a lane with no unlanded commit is left out" "c-054" "$out"
hasnt "a role seat is left out" "c-002" "$out"
hasnt "a rundir that is no git tree is left out" "c-055" "$out"
eq "the thresholds are settable" "c-052 ahead=2 behind=2 behind_min=5 ok" \
  "$(LANE_BEHIND_NOW="$now" LANE_BEHIND_MIN=60 bash "$R" | grep c-052)"
eq "a bad threshold is refused" 64 "$(LANE_BEHIND_MAX=x bash "$R" >/dev/null 2>&1; echo $?)"
eq "an unknown argument is refused" 64 "$(bash "$R" --nope >/dev/null 2>&1; echo $?)"

# --nudge: a stub sender records each call. The nudge cases pin
# LANE_BEHIND_MIN=60 so c-052 (5 min behind) stays the ok lane.
cat >"$T_TMP/send" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${0%/*}/sent.log"
SH
chmod +x "$T_TMP/send"
nud() { LANE_BEHIND_NOW="$1" LANE_BEHIND_MIN=60 LANE_BEHIND_SEND="$T_TMP/send" LANE_BEHIND_FROM=c-001 bash "$R" --nudge 2>&1; }
o1="$(nud "$now")"
eq "nudge: one note to each DUE lane" "2" "$(grep -c . "$T_TMP/sent.log")"
has "nudge: the note goes to c-050 from the orchestrator" "--from c-001 --to c-050 --kind note --no-ask --body REBASE-DUE: your branch is 15 commits behind origin/master" "$(cat "$T_TMP/sent.log")"
has "nudge: c-051 too" "--to c-051 " "$(cat "$T_TMP/sent.log")"
hasnt "nudge: an ok lane gets none" "--to c-052 " "$(cat "$T_TMP/sent.log")"
has "nudge: says whom it nudged" "NUDGED c-050" "$o1"
eq "nudge: the stamp holds the time" "$now" "$(cat "$SPOOL_ROOT/c-050/lifetime/rebase-due")"
o2="$(nud "$((now + 600))")"
eq "nudge: held within the hour" "2" "$(grep -c . "$T_TMP/sent.log")"
has "nudge: says it held" "HELD c-050 nudged 10 min ago" "$o2"
nud "$((now + 3700))" >/dev/null
eq "nudge: again after the hour, and c-052 now 66 min behind is due too" "5" "$(grep -c . "$T_TMP/sent.log")"
# Two --nudge runs at once send one note per DUE lane, not two: a slow stub
# sender keeps the first run inside its send while the second starts.
cat >"$T_TMP/slow" <<'SH'
#!/usr/bin/env bash
sleep 1; printf '%s\n' "$*" >>"${0%/*}/slow.log"
SH
chmod +x "$T_TMP/slow"
slow() { LANE_BEHIND_NOW="$((now + 7400))" LANE_BEHIND_MIN=60 LANE_BEHIND_SEND="$T_TMP/slow" LANE_BEHIND_FROM=c-001 bash "$R" --nudge >/dev/null 2>&1; }
slow & slow & wait
eq "nudge: two runs at once send each DUE lane one note (parent: 6)" "3" "$(grep -c . "$T_TMP/slow.log")"
# spool-send.sh exits 5, 6 or 7 AFTER delivering (no window, unsent text at
# the prompt, agent exited): that note counts and is held for the hour; any
# other failure is not stamped.
cat >"$T_TMP/rc" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${0%/*}/rc.log"; exit "${STUB_RC:-6}"
SH
chmod +x "$T_TMP/rc"
rcn() { STUB_RC="$2" LANE_BEHIND_NOW="$1" LANE_BEHIND_MIN=60 LANE_BEHIND_SEND="$T_TMP/rc" LANE_BEHIND_FROM=c-001 bash "$R" --nudge 2>&1; }
o6="$(rcn "$((now + 11200))" 6)"
has "nudge: exit 6 (delivered, pane not poked) counts as sent" "NUDGED c-050" "$o6"
rcn "$((now + 11800))" 6 >/dev/null
eq "nudge: exit 6 is held for the hour, not re-sent (parent: 6)" "3" "$(grep -c . "$T_TMP/rc.log")"
o1="$(rcn "$((now + 15000))" 1)"
has "nudge: exit 1 (nothing sent) warns" "WARN nudge to c-050 failed (rc 1)" "$o1"
rcn "$((now + 15060))" 1 >/dev/null
eq "nudge: exit 1 is not stamped, so the next run tries again" "9" "$(grep -c . "$T_TMP/rc.log")"
check "a report without --nudge sends nothing" sh -c "LANE_BEHIND_NOW=$((now + 9000)) LANE_BEHIND_MIN=60 LANE_BEHIND_SEND='$T_TMP/send' bash '$R' >/dev/null; [ \$(grep -c . '$T_TMP/sent.log') -eq 5 ]"

# LANE_BEHIND_FETCH=1: a commit that reached origin after the clones counts.
"${G[@]}" -C "$M" commit -q --allow-empty -m m21 && git -C "$M" push -q origin master
eq "without a fetch the refs on disk are used" "c-052 ahead=2 behind=2 behind_min=5 ok" \
  "$(LANE_BEHIND_NOW="$now" LANE_BEHIND_MIN=60 bash "$R" | grep c-052)"
has "with LANE_BEHIND_FETCH=1 the new trunk commit counts" "c-052 ahead=2 behind=3 " \
  "$(LANE_BEHIND_NOW="$now" LANE_BEHIND_FETCH=1 bash "$R" | grep c-052)"
t_done
