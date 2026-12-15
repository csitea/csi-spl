#!/bin/bash
#------------------------------------------------------------------------------
# Which boxes are benched now, and since when: the ONE bench detection that
# every reader of the bench state calls (SPL-8042, t1 382888cb; the owner page
# do_spl_bench_page and the GCP VM auto-reset lane, task
# dispatch-bench-auto-reset).
# The lease loop's bench tick (spl_fleet_bench_tick, spl-dispatch-lease.func.sh)
# writes <lease dir>/fleet.bench.sent.<box> when a box is benched (degraded or
# recovering on the hub's beats) and removes it when the box is back after the
# hold; <lease dir>/fleet.bench holds every judged box's last state
# (ok|benched). The record, not the live verdicts, is the source: a box silent
# for longer than the health read (hold + window, 41 min) drops out of the
# verdicts (spl_box_health_verdicts: "a box with no beat in the whole read is
# not judged"), and on 2026-12-14/15 that hid sat's 10 h bench from the 60 min
# escalation until it beat again. The record stays until the box is back.
#------------------------------------------------------------------------------

# spl_box_benched DIR NOW: one line per benched box, "<box> <since_epoch>
# <benched_s>", in the glob order of the record files. A record whose box
# fleet.bench reads "ok" (a back the tick has not cleared yet) or that does
# not parse is skipped.
spl_box_benched() {
  local dir="$1" now="$2" r box since e ok='{}'
  [[ -s "$dir/fleet.bench" ]] && ok="$(jq -c 'if type == "object" then . else {} end' "$dir/fleet.bench" 2>/dev/null || echo '{}')"
  for r in "$dir"/fleet.bench.sent.*; do
    [[ -s "$r" && "$r" != *.tmp.* ]] || continue
    box="${r##*/fleet.bench.sent.}"
    [[ "$box" =~ ^[a-z0-9][a-z0-9-]*$ ]] || continue
    [[ "$(jq -r --arg b "$box" '.[$b] // ""' <<<"$ok")" == ok ]] && continue
    read -r since _ <"$r" || continue
    e="$(date -u -d "$since" +%s 2>/dev/null)" || continue
    printf '%s %s %s\n' "$box" "$e" $(( now - e ))
  done
  return 0
}
