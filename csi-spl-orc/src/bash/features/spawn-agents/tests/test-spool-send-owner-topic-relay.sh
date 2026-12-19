#!/usr/bin/env bash
# SPL-8521: a cross-box relay on an owner topic uuid writes no row in that
# topic. On 2026-12-18 a lane on another box relayed 9 rows to the dispatch
# seats on owner topic 8f048051: its box's hub view (hub-tail, box-scoped)
# held no owner row, only the lane's own relays, so spool-topic-kind.sh read
# "agent" and spool-send.sh sent every one with no WARN.
# Now the probe skips the rows this box relayed itself ("from_agent:
# <ID>@<this box>"): a topic with nothing else reads "unknown", and a send
# through the hub on such a uuid goes on --task dispatch-<topic8>. A FAKE desk
# sidecar and hub-tail, a relay stub that records the --task the hub would
# store the row under. Red controls (the fix taken out by sed): the probe
# reads that topic "agent", and spool-send.sh relays the row on its uuid.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_FEAT/../../tests/wait-event.inc.sh"
t_sandbox
# The local send runs the spool binary: CI has none on PATH (`spool send`
# not found = exit 10 + 127, 137).
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
SS="$T_SCRIPTS/spool-send.sh"
K="$T_SCRIPTS/spool-topic-kind.sh"
mkdir -p "$SPOOL_ROOT/c-368/inbox" "$SPOOL_ROOT/c-777/inbox"

O=8f048051-11e5-48ca-9b2c-17b76ad0c212   # owner topic; this box sees only its own relays
A=11111111-2222-4333-8444-555555555555   # agent topic; another box's row too
F=22222222-3333-5444-8555-666666666666   # v5: a hashed task name, own relays only
st="$T_TMP/state"
fake="$T_TMP/fake-spool"
cat >"$fake" <<FAKE
#!/usr/bin/env bash
own='{"from":"c-368","to":"c-001","kind":"result","body":"from_agent: c-368@box-x\nREADY"}'
case "\$3" in
  $O) echo "\$own"; echo "\${own/c-001/c-003}" ;;
  $A) echo "\$own"; echo '{"from":"c-001","to":"c-368","kind":"note","body":"from_agent: c-001@box-far\nok"}' ;;
  $F) echo "\$own" ;;
  *) exit 0 ;;
esac
FAKE
chmod +x "$fake"
mkdir -p "$st/prd/desk/t9/box-x/spool/.hub"
env SPOOL_ROOT=/x SPOOL_KEYS_DIR=/x SPOOL_PINS_DIR=/x SPOOL_BOX_ID=box-x SPOOL_HUB_URL=http://127.0.0.1:9 SPOOL_TENANT=t9 \
  bash -c 'exec -a "spool hub-run" sleep 120' & sc=$!
is_sidecar() { tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null | grep ' hub-run' >/dev/null; }
wait_event 10 is_sidecar "$sc"
echo "$sc" >"$st/prd/desk/t9/box-x/spool/.hub/hub-run.pid"
kenv=(SPOOL_FLEET_ENV=prd SPOOL_FLEET_TENANT=t9 SPOOL_DESK_BOX=box-x SPOOL_FLEET_STATE_ROOT="$st" SPOOL_FLEET_BIN="$fake")

# ---- the probe ---------------------------------------------------------------
out="$(env "${kenv[@]}" bash "$K" "$O")"; rc=$?
eq "kind: only this box's own relays -> unknown" unknown "$out"
eq "…exit 3 (cannot tell)" 3 "$rc"
eq "kind: another box's row beside them -> agent" agent "$(env "${kenv[@]}" bash "$K" "$A")"
# the control: the same probe with the own-relay skip taken out (any row reads agent)
mkdir -p "$T_TMP/old/scripts"; ln -s "$T_FEAT/lib" "$T_TMP/old/lib"
OLDK="$T_TMP/old/scripts/spool-topic-kind.sh"
sed 's/any(.\[\]; own | not)/any(.[]; true)/' "$K" >"$OLDK"
hasnt "the control probe has no own-relay skip" "own | not" "$(cat "$OLDK")"
eq "RED control: without it that owner topic reads agent" agent "$(env "${kenv[@]}" bash "$OLDK" "$O")"

# ---- the send: a relay stub records the task the hub would store -------------
relay="$T_TMP/relay"
cat >"$relay" <<SH
#!/usr/bin/env bash
t=""; while [ "\$#" -gt 0 ]; do [ "\$1" = --task ] && t="\$2"; shift; done
echo "\$t" >>"$T_TMP/relayed.tasks"
echo '{"delivery":"sent","msg_id":"5b6c7d8e-9f0a-4b1c-8d2e-3f4a5b6c7d8e","task_id":"6c7d8e9f-0a1b-4c2d-9e3f-4a5b6c7d8e9f","ts":"2026-12-18T11:59:00Z"}'
SH
chmod +x "$relay"
send() {  # SS TASK TO: stderr in $T_TMP/err, the relayed --task as the last line of relayed.tasks
  : >"$T_TMP/relayed.tasks"
  env "${kenv[@]}" SPOOL_OWNER_TOPIC_CMD="bash $K" SPOOL_TOPIC_KIND_INDEX=0 SPOOL_FLEET_RELAY_CMD="$relay" \
    bash "$1" --from c-368 --to "$3" --kind result --task "$2" --body READY --no-poke >/dev/null 2>"$T_TMP/err"
}
send "$SS" "$O" c-001@box-far; rc=$?
eq "cross-box relay on that owner topic: delivered, exit 0" 0 "$rc"
eq "…the hub row is on dispatch-<topic8>" "dispatch-${O:0:8}" "$(cat "$T_TMP/relayed.tasks")"
hasnt "…no row on the owner topic uuid" "$O" "$(cat "$T_TMP/relayed.tasks")"
has "…with the WARN naming the move" "sent on --task dispatch-${O:0:8} instead" "$(cat "$T_TMP/err")"
send "$SS" "$A" c-001@box-far
eq "an agent topic relays unchanged" "$A" "$(cat "$T_TMP/relayed.tasks")"
hasnt "…without a WARN" "WARN" "$(cat "$T_TMP/err")"
send "$SS" "$F" c-001@box-far
eq "a v5 uuid (a hashed task name) is never moved" "$F" "$(cat "$T_TMP/relayed.tasks")"
has "…it keeps the old WARN" "cannot tell whether ${F} is an owner topic (unknown); sent anyway" "$(cat "$T_TMP/err")"
send "$SS" "$O" c-777; rc=$?
eq "a local send (no hub leg) keeps WARN-and-send, exit 0" 0 "$rc"
eq "…nothing relayed" "" "$(cat "$T_TMP/relayed.tasks")"
eq "…in the local inbox" 1 "$(find "$SPOOL_ROOT/c-777/inbox" -name '*.json' | wc -l)"
# the control: spool-send.sh without the move, with the old probe
sed 's/elif \[ "\$_tk" = unknown \] \&\& /elif false \&\& /' "$SS" >"$T_TMP/old/scripts/spool-send.sh"
hasnt "the control send has no move" '[ "$_tk" = unknown ] &&' "$(cat "$T_TMP/old/scripts/spool-send.sh")"
for f in "$T_SCRIPTS"/*; do [ -e "$T_TMP/old/scripts/${f##*/}" ] || ln -s "$f" "$T_TMP/old/scripts/${f##*/}"; done
K="$OLDK" send "$T_TMP/old/scripts/spool-send.sh" "$O" c-001@box-far
eq "RED control: without both, the row is relayed on the owner topic uuid" "$O" "$(cat "$T_TMP/relayed.tasks")"
kill "$sc" 2>/dev/null

t_done
