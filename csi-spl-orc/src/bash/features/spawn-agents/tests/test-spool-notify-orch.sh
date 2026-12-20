#!/usr/bin/env bash
# spool-notify.sh: the orchestrator seat's prompt is typed a human's channel
# post only when the post names it (SPEC-spool-fleet-roles 2.1). Every other
# one stays in its inbox. Dispatcher seats, DMs and messages addressed to the
# orchestrator (the 2-minute backstop, the unanswered sweep) are typed as before.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
SN="$T_SCRIPTS/spool-notify.sh"

. "$T_FEAT/lib/spool-env.inc.sh"
. "$T_FEAT/lib/spool-notify.inc.sh"
spool_env_resolve
D="$SPOOL_ROOT/dispatch"; mkdir -p "$D"

# ---- naming the seat --------------------------------------------------------
names() { spool_notify_names_seat "$1" "$2" && ok "$3" || nok "$3"; }
nnames() { spool_notify_names_seat "$1" "$2" && nok "$3" || ok "$3"; }
names  c-001 '@c-001 please look'           "@c-001 names the seat"
names  c-001 'ask c-001, it knows'          "the bare id names the seat"
names  c-001 'c-001@sat is slow'            "<id>@<box> names the seat"
names  c-001 'Hey ORCHESTRATOR: why?'       "the role word names it, any case"
nnames c-001 'the build is red'             "CONTROL: a post naming nobody does not"
nnames c-001 'ask c-0011 or xc-001'         "CONTROL: an id inside a longer word does not"
nnames c-001 'c-002 take this'              "CONTROL: another seat's id does not"
nnames c-001 'the orchestrators table'      "CONTROL: a longer word does not"

# ---- which seat is the orchestrator ----------------------------------------
spool_notify_is_orch_seat c-001 && nok "no lease.conf: no orch seat" || ok "no lease.conf: no orch seat"
printf 'LEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\nLEASE_ORCH=c-001\n' >"$D/lease.conf"
spool_notify_is_orch_seat c-001 && ok "lease.conf LEASE_ORCH is the orch seat" || nok "lease.conf LEASE_ORCH is the orch seat"
spool_notify_is_orch_seat c-002 && nok "CONTROL: the master is not" || ok "CONTROL: the master is not"
echo 'c-004@sat 1791399727' >"$D/lease.orch"
spool_notify_is_orch_seat c-004 && ok "the orch lease holder is the orch seat" || nok "the orch lease holder is the orch seat"
echo 'c-001@sat 1791399734' >"$D/lease"
spool_notify_is_orch_seat c-001 && nok "an orch seat holding the dispatch lease is a dispatcher" \
  || ok "an orch seat holding the dispatch lease is a dispatcher"
echo 'c-002@sat 1791399734' >"$D/lease"; echo 'c-001@sat 1791399727' >"$D/lease.orch"
# The desk sidecar: SPOOL_ROOT is the desk spool, dispatch/ is the box's.
FR="$T_TMP/fleet"; mkdir -p "$FR/dispatch"; cp "$D/lease.conf" "$FR/dispatch/"
mv "$D" "$T_TMP/dispatch.off"
SPOOL_FLEET_ROOT="$FR" spool_notify_is_orch_seat c-001 && ok "the desk sidecar reads lease.conf under SPOOL_FLEET_ROOT" \
  || nok "the desk sidecar reads lease.conf under SPOOL_FLEET_ROOT"
SPOOL_FLEET_ROOT="$T_TMP/none" spool_notify_is_orch_seat c-001 && nok "CONTROL: a fleet root with no dispatch/ and none here: no seat" \
  || ok "CONTROL: a fleet root with no dispatch/ and none here: no seat"
mv "$T_TMP/dispatch.off" "$D"

# ---- live, against a private tmux server -----------------------------------
t_tmux
tui() {  # ID -> pane on the alternate screen (the agent-TUI shape)
  local p
  p="$(t_window "$1" "sh -c 'printf \"\033[?1049h\"; sleep 600'")"
  printf '%s\tclaude\t%s\t/x\t20260101T000000Z\n' "$1" "$p" >>"$SPOOL_ROOT/registry.tsv"
  printf '%s' "$p"
}
P1="$(tui c-001)"; P2="$(tui c-002)"
sleep 0.4
msg() {  # TO-INBOX MSGID8 ADDRESSED-TO FROM BODY
  mkdir -p "$SPOOL_ROOT/$1/inbox"
  printf '{"body":"%s","from":"%s","kind":"msg","msg_id":"%s-0000-0000-0000-000000000000","task_id":"T-1","to":"%s","v":1}' \
    "$5" "$4" "$2" "$3" >"$SPOOL_ROOT/$1/inbox/20260101T000000Z--$4--x-$2.json"
}
notify() {  # TO FROM MSGID8 BODY
  bash "$SN" --to "$1" --from "$2" --kind msg --task T-1 --msg-id "$3-0000-0000-0000-000000000000" --body "$4"
}
screen() { sleep 0.6; tmux -S "$SPOOL_TMUX_SOCKET" capture-pane -p -t "$1" | tr -d '\n'; }

# 1. An owner post naming c-001 -> typed.
msg c-001 aaaaaaaa ALL-0 HUM-10 '@c-001 why so slow zz01'
notify c-001 HUM-10 aaaaaaaa '@c-001 why so slow zz01' >/dev/null
eq "a channel post naming the orch: exit 0" 0 "$?"
has "a channel post naming the orch is TYPED" "why so slow zz01" "$(screen "$P1")"

# 2. One not naming it -> not typed, still in the inbox.
rm -rf "$SPOOL_ROOT/c-001/.mirror/trigger"
msg c-001 bbbbbbbb ALL-0 HUM-10 'the build is red zz02'
out="$(notify c-001 HUM-10 bbbbbbbb 'the build is red zz02')"
eq "an unnamed channel post: exit 0" 0 "$?"
has "...the notifier says the orch filter held it" "poke: orch filter - c-001" "$out"
hasnt "an unnamed channel post is NOT typed into the orch pane" "zz02" "$(screen "$P1")"
check "...and it is still in the orch's inbox" test -s "$SPOOL_ROOT/c-001/inbox/20260101T000000Z--HUM-10--x-bbbbbbbb.json"
check "...and leaves no mirror trigger (nothing was typed)" test ! -e "$SPOOL_ROOT/c-001/.mirror/trigger"

# 3. The backstop / sweep escalation is a message addressed to c-001 -> typed.
msg c-001 cccccccc c-001 c-002 'unanswered 2 min: the build is red zz03'
notify c-001 c-002 cccccccc 'unanswered 2 min: the build is red zz03' >/dev/null
has "the backstop escalation (addressed to the orch) is TYPED" "zz03" "$(screen "$P1")"
# A human writing to the orch directly is not a channel post either.
msg c-001 dddddddd c-001 HUM-10 'dm to the orch zz04'
notify c-001 HUM-10 dddddddd 'dm to the orch zz04' >/dev/null
has "a human's DM to the orch is TYPED" "zz04" "$(screen "$P1")"

# 4. A dispatcher seat is typed the same unnamed post, as today.
msg c-002 bbbbbbbb ALL-0 HUM-10 'the build is red zz05'
notify c-002 HUM-10 bbbbbbbb 'the build is red zz05' >/dev/null
has "a dispatcher seat is TYPED the unnamed channel post" "zz05" "$(screen "$P2")"

# 5. CONTROL: with no orch seat named, the very same post reaches c-001 -
#    the filter, not something else, is what kept it out in 2.
rm -f "$D/lease.conf" "$D/lease.orch" "$D/lease"
msg c-001 eeeeeeee ALL-0 HUM-10 'the build is red zz06'
notify c-001 HUM-10 eeeeeeee 'the build is red zz06' >/dev/null
has "CONTROL: no lease.conf -> the unnamed post is typed (the check can fail)" "zz06" "$(screen "$P1")"


# ---- a role id another vendor holds (SPL-1692) ------------------------------
# The role seat keeps its number, not its prefix: with Grok in the orch seat a
# send to c-001 rings g-001's pane. The holder comes from the leases.
for p in $(tmux -S "$SPOOL_TMUX_SOCKET" list-panes -a -F '#{pane_id} #{window_name}' | awk '$2=="c-001"{print $1}'); do
  tmux -S "$SPOOL_TMUX_SOCKET" kill-pane -t "$p"
done
G1="$(tui g-001)"; G3="$(tui g-003)"; G4="$(tui g-004)"
sleep 0.4

# 6. CONTROL first: the leases name no seat 001 but c-001, so nothing is
#    rerouted - a live g-001 alone is no reason to ring it (no vendor guess).
printf 'LEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\nLEASE_ORCH=c-001\n' >"$D/lease.conf"
msg c-001 f0000001 c-001 c-002 'unanswered 2 min zz10'
out="$(notify c-001 c-002 f0000001 'unanswered 2 min zz10')"
eq "CONTROL: c-001 held by c-001 and no c-001 window: exit 5" 5 "$?"
hasnt "CONTROL: ...g-001 is not typed it" "zz10" "$(screen "$G1")"

# 7. Grok holds the orch (lease.orch g-001): the backstop to c-001 is TYPED into g-001.
printf 'LEASE_MASTER=g-002\nLEASE_FAILOVER=g-003\nLEASE_ORCH=g-001\n' >"$D/lease.conf"
echo 'g-001@sat 1791399727' >"$D/lease.orch"
msg c-001 f0000002 c-001 c-002 'unanswered 2 min zz11'
out="$(notify c-001 c-002 f0000002 'unanswered 2 min zz11')"
eq "a send to c-001 with g-001 holding the orch: exit 0" 0 "$?"
has "...the notifier names the role seat it rang" "poke: role seat c-001 -> g-001 (lease holder)" "$out"
has "...and the post is TYPED into g-001's pane" "zz11" "$(screen "$G1")"

# 8. lease.conf alone: c-003 (the failover) rings g-003.
rm -f "$D/lease.orch"
msg c-003 f0000003 c-003 HUM-10 'dm to the failover zz12'
out="$(notify c-003 HUM-10 f0000003 'dm to the failover zz12')"
eq "a send to c-003 with LEASE_FAILOVER=g-003: exit 0" 0 "$?"
has "...the post is TYPED into g-003's pane" "zz12" "$(screen "$G3")"

# 9. CONTROL: c-004 is no role seat; a live g-004 is not rung for it.
printf 'LEASE_ORCH=g-004\n' >>"$D/lease.conf"
msg c-004 f0000004 c-004 HUM-10 'not a role zz13'
out="$(notify c-004 HUM-10 f0000004 'not a role zz13')"
eq "CONTROL: c-004 with no window: exit 5" 5 "$?"
hasnt "CONTROL: ...g-004 is not typed it" "zz13" "$(screen "$G4")"

# ---- a role id with an inbox of its own (SPL-8642) --------------------------
# 2026-12-19: a-001 kept a real dir after c-001 took the orch back; 68 reports
# sat in a-001/inbox while their doorbells rang c-001, which reads its own.
# 10. a-001 and the holder g-001 each a real dir: nothing is rung, exit 5.
printf 'LEASE_MASTER=g-002\nLEASE_FAILOVER=g-003\nLEASE_ORCH=g-001\n' >"$D/lease.conf"
echo 'g-001@sat 1791399727' >"$D/lease.orch"
mkdir -p "$SPOOL_ROOT/g-001/inbox"
msg a-001 f0000005 a-001 c-002 'retire report zz14'
out="$(notify a-001 c-002 f0000005 'retire report zz14')"
eq "a-001 with its own inbox apart from g-001's: exit 5" 5 "$?"
has "...the poke says no window carries a-001" "poke: none - no live window carries a-001" "$out"
hasnt "...and g-001's pane is not typed it" "zz14" "$(screen "$G1")"

# 11. CONTROL: a-001 a link to the holder's dir (one inbox): g-001 is rung.
rm -rf "${SPOOL_ROOT:?}/a-001"; ln -s g-001 "$SPOOL_ROOT/a-001"
msg a-001 f0000006 a-001 c-002 'linked seat zz15'
out="$(notify a-001 c-002 f0000006 'linked seat zz15')"
eq "CONTROL: a-001 linked to g-001's dir: exit 0" 0 "$?"
has "...the post is TYPED into g-001's pane" "zz15" "$(screen "$G1")"

t_done
