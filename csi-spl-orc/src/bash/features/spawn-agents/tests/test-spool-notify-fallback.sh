#!/usr/bin/env bash
# spool-notify.sh: the fallback responder's line (SPL-997,
# hubclient.FallbackPoke: "unanswered post in <where> (<why>): <excerpt>")
# is typed only into the post's own topic seat or the box's dispatch lease
# holder (SPL-7141). Into any other seat it is not typed: it is shown in the
# notice strip, stays in the inbox, and goes to the holder's spool inbox. A
# probe post's line is never typed at all (SPL-1575), not even to the holder.
#
# Why: on one box 2026-12-02 the probe login's "[spool-probe] L1 ..." post in
# #probe was typed into two lane panes, the probe mark hidden behind the
# "unanswered post in" prefix; on another box the same night 27 owner posts of other
# topics were typed into one lane's pane (a-971, lane of one topic).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$(dirname "${BASH_SOURCE[0]}")/../../../tests/wait-event.inc.sh"
t_sandbox
SN="$T_SCRIPTS/spool-notify.sh"

. "$T_FEAT/lib/spool-env.inc.sh"
. "$T_FEAT/lib/spool-notify.inc.sh"
spool_env_resolve

TA="aaaaaaaa-1111-4111-8111-111111111111"   # c-507's topic
TB="bbbbbbbb-2222-4222-8222-222222222222"   # an owner topic with no seat
TP="dddddddd-4444-4444-8444-444444444444"   # the #probe topic

export SPOOL_BOX_ID=tbox
mkdir -p "$SPOOL_ROOT/dispatch"
lease() { printf '%s 1700000000\n' "$1" >"$SPOOL_ROOT/dispatch/lease"; }
lease c-602@tbox

# The forward is detached: the stub records its argv, one line per word.
SENT="$T_TMP/sent"
STUB="$T_TMP/send-stub.sh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >>"%s"\n' "$SENT" >"$STUB"
chmod +x "$STUB"
export SPOOL_FALLBACK_SEND="$STUB"

seat_brief() {  # ID HEADING
  mkdir -p "$SPOOL_ROOT/$1/lifetime"
  printf '%s\n\nAnswer the owner in this one topic.\n' "$2" >"$SPOOL_ROOT/$1/lifetime/brief.md"
}
seat_brief c-507 "# Seat brief: acme #ops topic aaaaaaaa - one topic"
seat_brief a-769 "# Lane brief: bug - a lane of another topic"

fb() {  # WHERE BODY -> the fallback line as hubclient.FallbackPoke rings it
  printf 'unanswered post in %s (no member agent online): %s' "$1" "$2"
}

# ---- the probe mark behind the fallback prefix ----------------------------
spool_notify_is_probe "$(fb '#probe' '[spool-probe] L1 t mx65f420')" \
  && ok "a probe post's fallback line is a probe line" || nok "a probe post's fallback line is a probe line"
spool_notify_is_probe "unanswered post in DM to c-004 (agent offline): [spool-probe] x" \
  && ok "...and a DM's" || nok "...and a DM's"
spool_notify_is_probe "$(fb '#ops' 'see [spool-probe] later')" \
  && nok "CONTROL: a mark that is not the post's first word is no probe" || ok "CONTROL: a mark that is not the post's first word is no probe"
spool_notify_is_fallback "$(fb '#ops' 'hi')" && ok "the fallback line is recognised" || nok "the fallback line is recognised"
spool_notify_is_fallback "please look: unanswered post in #ops (no member agent online): x" \
  && nok "CONTROL: the words later in a body are no fallback line" || ok "CONTROL: the words later in a body are no fallback line"

# ---- live, against a private tmux server -----------------------------------
# The verdict is the notifier's own `poke:` line: a typed poke names the pane
# ("poke: %N (ID)"). The screen is not read: a poke line is wider than the
# window, and tmux wraps it mid-word. Each typed control gets a fresh pane, so
# no earlier line sits there as unsent text.
t_tmux
tui() {  # ID -> pane on the alternate screen (the agent-TUI shape)
  local p
  p="$(t_window "$1" "sh -c 'printf \"\033[?1049h\"; sleep 600'")"
  printf '%s\tclaude\t%s\t/x\t20260101T000000Z\n' "$1" "$p" >>"$SPOOL_ROOT/registry.tsv"
  printf '%s' "$p"
}
fresh() {  # ID -> a fresh live pane for ID (the old window is killed)
  tmux -S "$SPOOL_TMUX_SOCKET" kill-window -t "t:$1" 2>/dev/null
  sed -i "/^$1\t/d" "$SPOOL_ROOT/registry.tsv" 2>/dev/null
  tui "$1"
  sleep 0.4
}
msg() {  # TO-INBOX MSGID8 TASK BODY: the post as the fallback writes it
  mkdir -p "$SPOOL_ROOT/$1/inbox"
  printf '{"body":"%s","from":"HUM-51","kind":"task","msg_id":"%s-0000-0000-0000-000000000000","task_id":"%s","to":"ALL-0","v":1}' \
    "$4" "$2" "$3" >"$SPOOL_ROOT/$1/inbox/20260101T000000Z--HUM-51--x-$2.json"
}
notify() {  # TO MSGID8 TASK BODY
  bash "$SN" --to "$1" --from HUM-51 --kind task --task "$3" --msg-id "$2-0000-0000-0000-000000000000" --body "$4"
}
sent_has() { [ -s "$SENT" ] && grep -qF -- "$1" "$SENT"; }

# 1. The probe case: a probe post's fallback line to a lane. Shown, never typed,
#    and not forwarded either (nobody answers a probe).
PL="$(fresh a-769)"
msg a-769 f0000001 "$TP" '[spool-probe] L1 t mx65f420'
out="$(notify a-769 f0000001 "$TP" "$(fb '#probe' '[spool-probe] L1 t mx65f420')")"
eq "a probe's fallback line: exit 0" 0 "$?"
has "...the notifier says it is a probe line, not typed" "poke: probe line" "$out"
hasnt "...it is NOT typed into the lane's pane" "poke: $PL" "$out"
check "...it is still in the lane's inbox" test -s "$SPOOL_ROOT/a-769/inbox/20260101T000000Z--HUM-51--x-f0000001.json"
check "...and nothing is forwarded" test ! -e "$SENT"

# 2. The owner-post case: an owner post of another topic falls back to a lane. Not
#    typed; it goes to the dispatch holder's inbox.
msg a-769 b0000002 "$TB" 'Check report status zz02'
out="$(notify a-769 b0000002 "$TB" "$(fb '#ops' 'Check report status zz02')")"
eq "an owner post's fallback line to a lane of another topic: exit 0" 0 "$?"
has "...the notifier says it was held for the holder" "poke: fallback held - a-769" "$out"
hasnt "...it is NOT typed into the lane's pane" "poke: $PL" "$out"
wait_event 10 sent_has "zz02" || nok "...the forward never ran"
has "...it is sent to the dispatch holder" "c-602@tbox" "$(cat "$SENT" 2>/dev/null)"
has "...from the seat it was held from" "a-769" "$(cat "$SENT" 2>/dev/null)"
has "...naming the post's topic in full" "$TB" "$(cat "$SENT" 2>/dev/null)"
hasnt "...on no owner topic (no --task: the relay stays out of the owner's thread)" "--task" "$(cat "$SENT" 2>/dev/null)"
rm -f "$SENT"

# 3. CONTROLS: the post's own topic seat and the holder are typed it.
PS="$(fresh c-507)"
msg c-507 a0000003 "$TA" 'own topic zz03'
out="$(notify c-507 a0000003 "$TA" "$(fb '#ops' 'own topic zz03')")"
has "CONTROL: the post's own topic seat IS typed its fallback line" "poke: $PS (c-507)" "$out"
PH="$(fresh c-602)"
msg c-602 b0000004 "$TB" 'holder sees zz04'
out="$(notify c-602 b0000004 "$TB" "$(fb '#ops' 'holder sees zz04')")"
has "CONTROL: the dispatch holder IS typed the fallback line" "poke: $PH (c-602)" "$out"
check "...and nothing is forwarded" test ! -e "$SENT"

# 4. The probe is not typed into the holder either.
PH="$(fresh c-602)"
msg c-602 f0000005 "$TP" '[spool-probe] L2 t zz05'
out="$(notify c-602 f0000005 "$TP" "$(fb '#probe' '[spool-probe] L2 t zz05')")"
has "a probe's fallback line is NOT typed into the holder" "poke: probe line" "$out"
hasnt "...no pane named" "poke: $PH" "$out"

# 5. The holder is the same id on another box: this one is a lane here.
lease c-602@otherbox
msg c-602 b0000006 "$TB" 'other box zz06'
out="$(notify c-602 b0000006 "$TB" "$(fb '#ops' 'other box zz06')")"
has "the holder's id on ANOTHER box: held here" "poke: fallback held - c-602" "$out"
hasnt "...not typed" "poke: $PH" "$out"
wait_event 10 sent_has "zz06" || nok "...the forward never ran"
has "...sent to the holder on its box" "c-602@otherbox" "$(cat "$SENT" 2>/dev/null)"
rm -f "$SENT"

# 6. CONTROL: no dispatch lease (a bare box): nobody to hand it to, so typed.
rm -f "$SPOOL_ROOT/dispatch/lease"
PL="$(fresh a-769)"
msg a-769 b0000007 "$TB" 'bare box zz07'
out="$(notify a-769 b0000007 "$TB" "$(fb '#ops' 'bare box zz07')")"
has "CONTROL: with no dispatch lease the fallback line IS typed" "poke: $PL (a-769)" "$out"

# 7. CONTROL: an ordinary channel post (no fallback prefix) to the lane is
#    typed as before.
lease c-602@tbox
PL="$(fresh a-769)"
msg a-769 b0000008 "$TB" 'plain post zz08'
out="$(notify a-769 b0000008 "$TB" 'plain post zz08')"
has "CONTROL: an ordinary channel post IS typed into the lane" "poke: $PL (a-769)" "$out"
check "...and nothing is forwarded" test ! -e "$SENT"

t_done
