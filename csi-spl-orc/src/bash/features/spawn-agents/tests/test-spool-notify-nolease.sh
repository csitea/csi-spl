#!/usr/bin/env bash
# spool-notify.sh: a member's post from a hub that has no dispatch lease here
# (a dev workspace, lease.conf LEASE_ENV=prd) reaches three role seats and
# exactly one is told to answer (SPL-5029, spec 158 10.7). A post from
# LEASE_ENV's own hub, or a seat that cannot be proven: nobody is told.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
SN="$T_SCRIPTS/spool-notify.sh"
FR="$T_TMP/fleet"; D="$FR/dispatch"; mkdir -p "$D"
DEV="$T_TMP/cloud/dev/desk/rdy-1/tbox/spool"; PRD="$T_TMP/cloud/prd/desk/rdy-1/tbox/spool"
# SPOOL_SHOW=0: the notice pane would resize the seat's pane mid-capture.
export SPOOL_FLEET_ROOT="$FR" SPOOL_BOX_ID=tbox SPOOL_TENANT=rdy-1 SPOOL_SHOW=0
printf 'LEASE_ENV=prd\nLEASE_ORCH=c-001\nLEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\n' >"$D/lease.conf"
printf 'c-002@tbox %(%s)T\n' -1 >"$D/lease"     # the prd holder sits on this box
echo 'c-001@tbox 1' >"$D/lease.orch"; touch "$D/take-auto.off"

t_tmux
declare -A P
for s in "$DEV" "$PRD"; do mkdir -p "$s/.hub"; done
for a in c-001 c-002 c-003; do
  P[$a]="$(t_window "$a" "sh -c 'printf \"\033[?1049h\"; sleep 600'")"
  for s in "$DEV" "$PRD"; do
    mkdir -p "$s/$a/inbox"
    printf '%s\tclaude\t%s\t/x\t20260101T000000Z\n' "$a" "${P[$a]}" >>"$s/registry.tsv"
  done
done
roster() { printf '%s' "$1" >"$DEV/.hub/roster.json"; cp "$DEV/.hub/roster.json" "$PRD/.hub/"; }
ALL='"tbox":["c-001","c-002","c-003"]'
roster "{\"box-wui\":[],$ALL}"

# post SROOT N BODY [ADDRESSED-TO] -> TOLD: the seats told to answer; OUT
post() {
  local a id="$2" to="${4:-ALL-0}" n
  printf -v n '%08d' "$id"; TOLD="" OUT=""
  TASK="${T:-$n}-1111-4111-8111-111111111111"
  for a in c-001 c-002 c-003; do
    printf '{"body":"%s","from":"HUM-7","kind":"msg","msg_id":"%s-0000-0000-0000-000000000000","task_id":"%s","to":"%s","v":1}' \
      "$3" "$n" "$TASK" "$to" >"$1/$a/inbox/20260101T000000Z--HUM-7--x-$n.json"
    OUT+="$(SPOOL_ROOT="$1" bash "$SN" --to "$a" --from HUM-7 --kind msg --task "$TASK" \
      --msg-id "$n-0000-0000-0000-000000000000" --body "$3" 2>&1)"$'\n'
  done
  sleep 0.6   # then -J: a wrapped line keeps the space it was cut at
  for a in c-001 c-002 c-003; do
    tmux -S "$SPOOL_TMUX_SOCKET" capture-pane -J -p -t "${P[$a]}" 2>/dev/null | tr -d '\n' |
      grep -F "$TASK] [channel post from HUM-7, topic $TASK, msg $n" >/dev/null && TOLD+="${TOLD:+ }$a"
  done
}
sleep 0.4

post "$DEV" 1 'hello agents'
eq "a dev post, no lease row: exactly one of three seats is told, 003" "c-003" "$TOLD"
eq "...and the pick is kept for the reply gate" "c-003" "$(cut -d' ' -f1 "$D/nolease-seat/$TASK")"
post "$PRD" 2 'hello prd'
eq "CONTROL: a post from the lease's own hub: nobody is told anything new" "" "$TOLD"
post "$DEV" 3 'dm to one' c-002
eq "CONTROL: a post addressed to a seat picks nobody" "" "$TOLD"
post "$DEV" 4 '@c-002 look'
eq "CONTROL: a post naming an agent is that agent's" "" "$TOLD"

echo 'wd S2: HIT 20s ago' >"$D/able.c-003"
post "$DEV" 5 'limit'
eq "003 is not able (a usage limit): 002 is told" "c-002" "$TOLD"
rm -f "$D/able.c-003"
T=00000005 post "$DEV" 6 'again'
eq "a later post in that topic stays with its seat" "c-002" "$TOLD"

roster "{\"abox\":[\"c-002\",\"c-003\"],$ALL}"
post "$DEV" 7 'two boxes'
eq "two boxes, the other one is first: nobody here is told" "" "$TOLD"
eq "...and the reply gate knows the other box answers" "role-seat@abox" "$(cut -d' ' -f1 "$D/nolease-seat/$TASK")"
roster "{\"abox\":[\"c-001\"],$ALL,\"zbox\":[\"c-003\"]}"
post "$DEV" 8 'two boxes, ours first'
eq "two boxes, ours is first (a 001 alone is no dispatcher box): one is told" "c-003" "$TOLD"

rm -f "$DEV/.hub/roster.json"
post "$DEV" 9 'no roster'
eq "no roster: no seat can be proven, nobody is told" "" "$TOLD"
has "...one log line says so" "no answering seat proven for $TASK" "$OUT"
eq "...and nobody may reply first" "role-seat@unproven" "$(cut -d' ' -f1 "$D/nolease-seat/$TASK")"

roster "{$ALL}"
for a in c-002 c-003; do tmux -S "$SPOOL_TMUX_SOCKET" kill-pane -t "${P[$a]}"; done
post "$DEV" 10 'only 001'
eq "001 is the only live role seat: it is told" "c-001" "$TOLD"

t_done
