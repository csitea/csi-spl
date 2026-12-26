#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: no queue row and no lane without a live discussion and an issue
#          (spec 153 3.43, SPL-9316). The resolver and do_spl_spawn_links on a
#          stub hub; the enqueue's gate (spl_spawn_links_row) on the same.
#   1. do_spl_spawn_links: the ask's own discussion and issue, by id and by
#      slug; the brief's; "file" for an epic + spec brief
#   2. refused (exit 3), the line naming what is missing: only an archived
#      discussion, none, no issue; the issue backlog never counts
#   3. an archived first candidate falls to a live later one
#   4. the hub does not answer: exit 1, no "links" line; a named full uuid whose
#      archive state is unread is taken, one WARN
#   5. the enqueue's gate: the discussion is put on a row without one; refused
#      when the hub does not store it, when the row keeps an archived one, when
#      the row is not on the hub, and for an unplaced ask with no issue
#   7. the placer: spawn-window's exit 20 hands the row to the holder with the
#      reason, 16 leaves it, any other code is not its case
#   8. a full uuid the hub holds no message of (its 8 hex answer no topic) is
#      no discussion: refused by name, or passed over for a live one; its 8-hex
#      read unanswered: taken, one WARN. RED CONTROL: a hub that names no
#      topic at all is not judged, and the same uuid is linked
#   9. two topics share the 8 hex, which so answer none (SPL-9651): the hub's
#      messages of the id tell: one of them is linked, neither is refused, an
#      unread messages read takes it with one WARN, a version-5 id is not
#      judged. RED CONTROL: the id is linked only because its messages read
#      answers; before SPL-9651 it was refused
#   6. RED CONTROL: with the archive read answering "live" case 2 is linked,
#      so the refusal is that read's
#------------------------------------------------------------------------------
set -uo pipefail
PROJ_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/spool/asks"
LIVE=11111111-0000-4000-8000-000000000001 LIVE2=22222222-0000-4000-8000-000000000002
DEAD=dddddddd-0000-4000-8000-00000000000d BACKLOG=bbbbbbbb-0000-4000-8000-00000000000b UNREAD=eeeeeeee-0000-4000-8000-00000000000e
NONE=99999999-0000-4000-8000-000000000099 HALF=77777777-0000-4000-8000-000000000077
TWIN=d50ef410-8a06-42a2-957f-9b341dbc1ad9 TWINX=d50ef410-0000-4000-8000-0000000000ff TWINU=d50ef410-1111-4000-8000-000000000011 TWIN5=d50ef410-2222-5000-8000-000000000022
cat >"$T/bin/archived" <<STUB
#!/usr/bin/env bash
[ -z "\${ALL_LIVE:-}" ] || { echo '{"lanes":[]}'; exit 0; }
case "\$1" in
  $DEAD) echo '{"lanes":[],"topic_archived_at":"2026-12-01T00:00:00Z"}' ;;
  $UNREAD|eeeeeeee) echo 'hub: 503'; exit 2 ;;
  77777777) echo 'hub: 503'; exit 2 ;;
  *) # as the hub: a full uuid comes back as asked, 8 hex only as a topic it holds
    [ -z "\${OLD_HUB:-}" ] || { echo '{"lanes":[]}'; exit 0; }
    for t in $LIVE $LIVE2 $BACKLOG; do [ "\${t%%-*}" != "\$1" ] || { echo '{"lanes":[],"topic":"'"\$t"'"}'; exit 0; }; done
    case "\$1" in *-*) echo '{"lanes":[],"topic":"'"\$1"'"}' ;; *) echo '{"lanes":[]}' ;; esac ;;
esac
STUB
cat >"$T/bin/issue" <<STUB
#!/usr/bin/env bash
echo '{"key":"'"\$1"'","default_discussion":"$BACKLOG","discussions":[{"task_id":"$BACKLOG"}'"\$([ "\$1" != SPL-2 ] || echo ',{"task_id":"$LIVE2"}')"']}'
STUB
cat >"$T/bin/tail" <<STUB
#!/usr/bin/env bash
case "\$1" in
  $TWIN|$TWIN5) [ -n "\${TAIL_NONE:-}" ] || { echo '{"body":"x","task_id":"'"\$1"'"}'; exit 0; } ;;
  $TWINU) echo 'hub: 503'; exit 1 ;;
esac
echo "spool: topic \$1: no messages visible to box b in workspace w"; exit 1
STUB
chmod +x "$T/bin"/*
ask() { printf '{"ask_id":"%s","kind":"task","role":"orch","from":"c-002@b","topic":"%s","summary":"s","state":"queued","placement":"%s","discussion":"%s","issue_key":"%s"}' "$@"; }
A1=a1a1a1a1-0000-4000-8000-000000000001 A2=a2a2a2a2-0000-4000-8000-000000000002 A3=a3a3a3a3-0000-4000-8000-000000000003
printf '[%s,%s,%s]' "$(ask "$A1" dispatch-x claude:one "$LIVE" SPL-1)" "$(ask "$A2" dispatch-x claude:two "" "")" "$(ask "$A3" dispatch-x claude:three "$DEAD" SPL-1)" >"$T/asks.json"
on() {  # SNIPPET [VAR=..]
  local s="$1"; shift
  env -u LINKS_BRIEF -u ASK_ID PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" SPOOL_TEST=1 T="$T" \
    SPAWN_PLACE_ARCHIVED_CMD="$T/bin/archived" SPAWN_DISCUSSION_ISSUE_CMD="$T/bin/issue" SPAWN_LINKS_TAIL_CMD="$T/bin/tail" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in spl-lane-map spl-asks-open spl-spawn-queue spl-spawn-enqueue spl-spawn-claim spl-spawn-place spl-spawn-links; do source "$PROJ_PATH/src/bash/run/$f.func.sh"; done
    spl_spawn_q_init() { LANE_FLEET=main LANE_MODE=hub; }
    spl_asks_hub_list() { [[ -z "${HUB_DOWN:-}" ]] || return 1; cat "$T/asks.json"; }
    spl_asks_mirror() { :; }
    spl_asks_put_rec() { [[ -z "${PUT_FAIL:-}" ]] || { echo "hub refused: 503"; return 1; }
      echo put >>"$T/puts"; jq -c --argjson r "$1" "{asks: [.[] | select(.ask_id == \$r.ask_id) | if .discussion == \"\" then .discussion = \$r.discussion else . end]}" "$T/asks.json"; }
    '"$s" 2>&1
}
links() { out="$(on do_spl_spawn_links "$@")"; rc=$?; line="$(grep '^links ' <<<"$out")"; }
is() {  # NAME RC LINE-GLOB
  # shellcheck disable=SC2053 # a glob on purpose
  if [[ $rc == "$2" && "$line" == $3 ]]; then pass "$1"; else fail "$1: rc $rc | $out"; fi
}
ES=$'Epic: SPL-8\nSpec: csi-spl-doc/specs/153-monitoring-lanes-tab'
b() { printf '# Brief: x\n%s\n' "$2" >"$T/$1.md"; echo "$T/$1.md"; }

links ASK_ID="${A1:0:8}"; is "1. the ask's own discussion and issue, by its id" 0 "links ok discussion=$LIVE issue=SPL-1"
links CLAIM_SLUG=one; is "1. ... and by its placement slug, as a hand placement has it" 0 "links ok discussion=$LIVE issue=SPL-1"
links LINKS_BRIEF="$(b full "Issue: SPL-7"$'\n'"Topic: $LIVE")"; is "1. no ask: the brief's Topic: and Issue: lines" 0 "links ok discussion=$LIVE issue=SPL-7"
links LINKS_BRIEF="$(b file "$ES"$'\n'"Topic: $LIVE")"; is "1. an epic + spec brief: the spawn files the issue" 0 "links ok discussion=$LIVE issue=file"
links LINKS_TOPIC=11111111 LINKS_ISSUE=SPL-1; is "1. the caller's 8-hex topic resolves to its full id" 0 "links ok discussion=$LIVE issue=SPL-1"

links ASK_ID="$A3"; is "2. only an archived discussion: refused, named with its archived-at" 3 "links refused no live discussion: $DEAD (the row, archived at 2026-12-01T00:00:00Z)*"
links LINKS_BRIEF="$(b none "Issue: SPL-1")"; is "2. an issue linked only to the issue backlog has no discussion" 3 "links refused no live discussion:*"
links LINKS_BRIEF="$(b noissue "Topic: $LIVE")"; is "2. no issue, and no epic + spec to file one: refused" 3 "links refused no issue:*"
links LINKS_BRIEF="$(b nothing "")"; is "2. neither: one line names both" 3 "links refused no live discussion:*; no issue:*"
links; is "2. no brief, no ask, nothing named: refused" 3 "links refused *"

links LINKS_TOPIC="$DEAD" LINKS_BRIEF="$(b later "Issue: SPL-2")"; is "3. an archived one falls to the issue's live discussion" 0 "links ok discussion=$LIVE2 issue=SPL-2"

links ASK_ID="$A1" HUB_DOWN=1; is "4. the asks read fails: exit 1, nothing judged" 1 ""
links LINKS_TOPIC=eeeeeeee LINKS_ISSUE=SPL-1; is "4. the only name is an 8-hex the hub left unread: exit 1, nothing judged" 1 ""
links LINKS_TOPIC="$UNREAD" LINKS_ISSUE=SPL-1; is "4. a full uuid whose archive state is unread is taken" 0 "links ok discussion=$UNREAD issue=SPL-1"
grep -q "^WARN the archive state of discussion $UNREAD could not be read" <<<"$out" && pass "4. ... with one WARN" || fail "4. WARN: $out"

gate() { rm -f "$T/puts"; out="$(on 'spl_spawn_links_row "$RID" "${RB:-}" "${RP:-}" && echo "disc=$ASK_DISCUSSION key=${SPAWN_Q_ROW_KEY:-}"' "$@")"; rc=$?; line="$(grep -E '^(disc=|FATAL)' <<<"$out")"; }
BR="$T/full.md"
gate RID="$A2" RB="$BR" RP=claude:two; is "5. the brief's discussion goes onto the hub row" 0 "disc=$LIVE*"
[[ -s "$T/puts" ]] && pass "5. ... by one put" || fail "5. no put: $out"
gate RID="$A1" RB="$BR" RP=claude:one; [[ $rc == 0 && ! -e "$T/puts" ]] && pass "5. a row that has it is not put again" || fail "5. put again: rc $rc $out"
gate RID="$A2" RB="$BR" RP=claude:two PUT_FAIL=1; is "5. the hub does not store it: refused" 1 "FATAL ask a2a2a2a2 not queued: the hub did not store its live discussion $LIVE: hub refused: 503*"
gate RID="$A3" RB="$BR" RP=claude:three; is "5. the row keeps an archived discussion: refused, both named" 1 "FATAL ask a3a3a3a3 not queued: the hub did not store its live discussion $LIVE, the row keeps $DEAD*"
gate RID=99999999-0000-4000-8000-000000000009 RB="$BR" RP=claude:x; is "5. an ask the hub has no row of: refused, never put with a null id" 1 "FATAL ask 99999999 not queued: the hub did not answer with its row*"
gate RID="$A2" ASK_DISCUSSION="$LIVE"; is "5. an unplaced ask with no issue: refused" 1 "FATAL ask a2a2a2a2 not queued: no issue:*SPAWN_ISSUE=<KEY>*"
gate RID="$A2" ASK_DISCUSSION="$LIVE" SPAWN_ISSUE=SPL-4; is "5. ... with SPAWN_ISSUE it passes" 0 "disc=$LIVE key=SPL-4"

links ASK_ID="$A3" ALL_LIVE=1; is "6. RED CONTROL: the archive read answers live: the same ask is linked" 0 "links ok discussion=$DEAD issue=SPL-1"

links LINKS_TOPIC="$NONE" LINKS_ISSUE=SPL-1; is "8. a uuid the hub holds no message of: refused, by name" 3 "links refused no live discussion: no hub discussion: $NONE (the caller);*"
links LINKS_TOPIC="$NONE" LINKS_BRIEF="$(b later "Issue: SPL-2")"; is "8. ... passed over for the issue's live one" 0 "links ok discussion=$LIVE2 issue=SPL-2"
gate RID="$A2" RB="$(b unknown "Issue: SPL-1"$'\n'"Topic: $NONE")" RP=claude:two; is "8. ... and the enqueue refuses it too" 1 "FATAL ask a2a2a2a2 not queued: no live discussion: no hub discussion: $NONE*"
links LINKS_TOPIC="$HALF" LINKS_ISSUE=SPL-1; is "8. its 8-hex read unanswered: taken" 0 "links ok discussion=$HALF issue=SPL-1"
grep -q "^WARN the archive state of discussion $HALF could not be read" <<<"$out" && pass "8. ... with one WARN" || fail "8. WARN: $out"
links LINKS_TOPIC="$NONE" LINKS_ISSUE=SPL-1 OLD_HUB=1; is "8. RED CONTROL: a hub that names no topic does not judge it: linked" 0 "links ok discussion=$NONE issue=SPL-1"

links LINKS_TOPIC="$TWIN" LINKS_ISSUE=SPL-1; is "9. a live id whose 8 hex another topic shares: linked" 0 "links ok discussion=$TWIN issue=SPL-1"
links LINKS_TOPIC="$TWINX" LINKS_ISSUE=SPL-1; is "9. ... an id of those 8 hex with no message: refused" 3 "links refused no live discussion: no hub discussion: $TWINX (the caller);*"
gate RID="$A2" RB="$(b twin "Issue: SPL-1"$'\n'"Topic: $TWIN")" RP=claude:two; is "9. ... and the enqueue takes the live one" 0 "disc=$TWIN*"
links LINKS_TOPIC="$TWINU" LINKS_ISSUE=SPL-1; is "9. ... its messages read unanswered: taken" 0 "links ok discussion=$TWINU issue=SPL-1"
grep -q "^WARN the archive state of discussion $TWINU could not be read" <<<"$out" && pass "9. ... with one WARN" || fail "9. WARN: $out"
links LINKS_TOPIC="$TWIN5" LINKS_ISSUE=SPL-1 TAIL_NONE=1; is "9. a version-5 id is not judged: linked" 0 "links ok discussion=$TWIN5 issue=SPL-1"
links LINKS_TOPIC="$TWIN" LINKS_ISSUE=SPL-1 TAIL_NONE=1; is "9. RED CONTROL: its messages read answering none refuses the same id" 3 "links refused no live discussion: no hub discussion: $TWIN (the caller);*"

nl() { out="$(on 'spl_spawn_place_hand() { echo "HAND $1 $3"; }; spl_spawn_place_not_launched h@b "{\"ask_id\":\"a1a1a1a1-x\"}" "$RC" "spawn-window: REFUSED one: no issue: x; nothing was spawned"' "$@")"; rc=$?; line="$out"; }
nl RC=20; is "7. exit 20: the holder gets the row and the reason, no retry" 0 "HAND h@b lane refused, no issue: x"
nl RC=16; is "7. exit 16: another placer has it, left alone" 0 "INFO ask a1a1a1a1: not launched, no issue: x*"
nl RC=19; is "7. exit 19 goes on to the placer's own handling" 1 ""

echo; echo "spl-spawn-links: $fails failure(s)"; [[ $fails == 0 ]]
