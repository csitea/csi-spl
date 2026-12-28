#!/usr/bin/env bash
# SPL-9735: spawn-remote.sh --preempt, the way a priority 1 job's pause reaches
# a lane on ANOTHER box. Two spool roots as in test-spawn-remote-restore.sh: B
# (box sat) asks, A (box home) serves. do_spl_lane_preempt itself is a stub
# here (its own rules: spl-lane-preempt.tst.sh case 11).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SR="$T_SCRIPTS/spawn-remote.sh" A="$T_TMP/a" B="$T_TMP/b" ASK=1a2b3c4d-0000-4000-8000-000000000001
for r in "$A" "$B"; do mkdir -p "$r/c-001/inbox" "$r/dispatch"; printf 'LEASE_ORCH=c-001\n' >"$r/dispatch/lease.conf"; done
printf 'SPOOL_DESK_BOX=home\n' >"$A/box.env"; printf 'SPOOL_DESK_BOX=sat\n' >"$B/box.env"
lease() { printf '%s 1790995313\n' "$1" >"$A/dispatch/lease.orch"; }
lease c-001@sat
cat >"$T_TMP/hub" <<EOF
#!/usr/bin/env bash
while [ "\$#" -gt 0 ]; do case "\$1" in --from) f="\$2" ;; --to) t="\$2" ;; --kind) k="\$2" ;; --body) b="\$2" ;; --task) i="\$2" ;; --to-box) x="\$2" ;; esac; shift 2; done
case "\$x" in home) root="$A" ;; sat) root="$B" ;; *) exit 3 ;; esac
m="\$(python3 -c 'import uuid; print(uuid.uuid4())')"
jq -n --arg m "\$m" --arg t "\$i" --arg f "\$f@\$FAKE_FROM_BOX" --arg to "\$t" --arg k "\$k" --arg b "\$b" '{v:1, msg_id:\$m, task_id:\$t, ts:"x", from:\$f, to:\$to, kind:\$k, body:\$b, files:[]}' >"\$root/\$t/inbox/\$m.json"
echo '{"delivery":"sent","msg_id":"m","task_id":"t","ts":"x"}'
EOF
cat >"$T_TMP/run" <<EOF
#!/usr/bin/env bash
echo "\$2 facts=\${PREEMPT_FACTS:-} ask=\${PREEMPT_ASK:-} lane=\${PREEMPT_LANE:-} topic=\${PREEMPT_TOPIC:-} dry=\${DRY_RUN:-}" >>"$T_TMP/ran"
cat "$T_TMP/says"
EOF
chmod +x "$T_TMP/hub" "$T_TMP/run"
mkdir "$T_TMP/proc"  # no process: a real c-101 of this box, mid-push, is not the lane of case 8
on() { env SPOOL_ROOT="$1" FAKE_FROM_BOX="$2" LEASE_PROC_ROOT="$T_TMP/proc" SPOOL_FLEET_RELAY_CMD="$T_TMP/hub" SPAWN_REMOTE_PREEMPT_RUN="${RUN-$T_TMP/run}" "${@:3}"; }
# asked ARGS...: B sends, A serves once, OUT is what B then reads.
asked() {
  rm -f "$T_TMP/ran"; local t; t="$(on "$B" sat bash "$SR" --preempt --box home --wait 0 "$@")"; t="${t#task }"
  on "$B" sat bash "$SR" --preempt-reply --task "$t" >/dev/null; EARLY=$?
  on "$A" home bash "$SR" --serve 2>/dev/null
  OUT="$(on "$B" sat bash "$SR" --preempt-reply --task "$t")"
}
ran() { cat "$T_TMP/ran" 2>/dev/null; }

printf 'INFO x\npreempt-facts\t{"c-101@home":{"protect":""}}\n' >"$T_TMP/says"
asked facts c-101 c-102
eq "1. no answer before the box's tick: exit 5" 5 "$EARLY"
has "1. the facts come back" 'facts: {"c-101@home":{"protect":""}}' "$OUT"
eq "1. ... read by the box's own action" "do_spl_lane_preempt facts=c-101 c-102 ask= lane= topic= dry=" "$(ran)"
printf 'preempt-paused\tc-101@home (priority 5)\n' >"$T_TMP/says"
asked pause "$ASK" c-101 feedbeef
has "2. a pause: ok, naming the lane" "paused: c-101@home (priority 5)" "$OUT"
eq "2. ... one lane, one ask, live" "do_spl_lane_preempt facts= ask=$ASK lane=c-101 topic=feedbeef dry=0" "$(ran)"
on "$A" home bash "$SR" --serve 2>/dev/null
eq "2. ... once: a second tick runs nothing" 1 "$(ran | wc -l)"
printf 'FATAL c-109 is no live lane of home\n' >"$T_TMP/says"
asked pause "$ASK" c-109
has "3. the box refuses (not its lane, or no queued priority 1 ask): the reason comes back" "reason: FATAL c-109 is no live lane of home" "$OUT"
has "3. ... as refused" "status: refused" "$OUT"
printf 'preempt-paused\tc-101@home\n' >"$T_TMP/says"
SPAWN_REMOTE_PREEMPT_START_S=-5 asked pause "$ASK" c-101
has "4. a late request pauses nothing" "expired" "$OUT"; eq "4. ... nothing ran" "" "$(ran)"
lease c-001@boxb; asked pause "$ASK" c-101
has "5. only the orch lease holder may ask" "only the orch lease holder (c-001@boxb)" "$OUT"; eq "5. ... nothing ran" "" "$(ran)"
lease c-001@sat
for bad in "op: pause|ids: c-101|ask: " "op: pause|ids: c-101 c-102|ask: $ASK" "op: pause|ids: ../x|ask: $ASK" "op: stop|ids: c-101|ask: $ASK"; do
  rm -f "$T_TMP/ran"
  on "$B" sat bash "$T_SCRIPTS/spool-send.sh" --from c-001 --to c-001@home --kind task --no-ask --no-poke \
    --body "$(printf 'preempt-request v1\n%s\nexpires: %s\n---\n' "${bad//|/$'\n'}" "$(( $(date +%s) + 60 ))")" >/dev/null 2>&1
  on "$A" home bash "$SR" --serve 2>/dev/null
  eq "6. '$bad': nothing ran" "" "$(ran)"; has "6. ... REJECTED" "REJECTED" "$(tail -1 "$A/spawn-remote/serve.log")"
done
on "$B" sat bash "$SR" --preempt --box home --wait 0 pause "" c-101 >/dev/null 2>&1; eq "7. a pause that names no ask does not leave: exit 2" 2 "$?"
RUN="" asked facts c-101 c-102
has "8. the real ./run answers, as the tick calls it" 'facts: {"c-101@home":{"protect":"","idle":false,"was":null,"slug":"","ci":false},"c-102@home":' "$OUT"
RUN="" asked pause "$ASK" c-101
has "8. ... and refuses a pause it cannot check (no hub here), saying why" "reason: FATAL no fleet hub" "$OUT"
t_done
