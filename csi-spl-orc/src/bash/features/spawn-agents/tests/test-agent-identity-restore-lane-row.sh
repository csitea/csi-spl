#!/usr/bin/env bash
# test-agent-identity-restore-lane-row.sh — SPL-9013: a lane the restore
# brings back gets its hub lane row, and a lane with no discussion or issue is
# not brought back (owner HUM-10, t1 09da753a msg 0936b49f: "A lane without a
# discussion link or id and issue MUST NOT EXIST"). On 2026-12-22 the restore
# resumed 7 lanes on one box with a pane and no hub row; 5 of their briefs named
# a spool task id as their topic, which the hub refuses (bad_frame, rdb 0264).
#
# The hub is a stub lane-map.sh (IDENTITY_RESTORE_LANE_DIR): a put lands only
# for a topic in $FAKE_GOOD; the issue's own discussion is SPAWN_ISSUE_TOPIC_CMD;
# the orchestrator line is IDENTITY_RESTORE_SEND. A private tmux server.
#
#   1. a lane with Issue + Topic: the dry run prints the row it would put
#      (topic, issue, branch, repo) and puts nothing; the real run puts it
#   2. a lane whose Discussion: is a spool task id (version-5 uuid) the hub
#      refuses: the put is tried again with the issue's own discussion
#   3. a lane whose Topic: is only a task id (no discussion read): the row goes
#      straight to the issue's own discussion
#   4. a lane with no issue, and one with no topic whose issue has none: not
#      resumed, one REFUSE line naming each, one line each to the orchestrator
#      (none in the dry run)
#   5. a role seat: started, no put
#   6. a put the hub refuses for every topic: a FAILED line, the orchestrator
#      told, exit non-zero; the lane's pane is up
#   8. SPL-9316: a lane whose discussion is archived is refused the same way;
#      CONTROL: an archive state the hub did not answer refuses nothing
#   7. li_issue_topic reads the issue-topic line of do_spl_issue_status
#      ISSUE_STATUS_TOPIC=1 (a stub LI_HUB_STATUS_CMD)
#   9. SPL-10350: cases 1, 5 and 6 with SPOOL_ROOT unset, as the @reboot row
#      runs it: the row is put with its topic, issue and origin, no FAILED, rc 0
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset TMUX TMUX_PANE SPOOL_BOX_TAG BOX_TAG SPOOL_AGENT_ID MCP_BOT_AGENT_ID
H="$T_TMP/home"; W="$T_TMP/wt"; A="$T_TMP/adapters"; F="$T_TMP/fake"; P="$T_TMP/proc"
mkdir -p "$H/.claude/sessions" "$W" "$A" "$SPOOL_ROOT/agents" "$F/scripts" "$P"
# The restore sees only this test's own processes (SPL-9555): on a box where a
# real lane c-501 ran, it skipped the fixture c-501 as already running (deb,
# 2026-12-25: 15 failed). Its proc root holds the box's uptime and boot time,
# and each process the stub adapter starts links itself in.
cp /proc/uptime /proc/stat "$P/"
export AI_PROC_ROOT="$P" AI_TRANSCRIPT_HOME="$H" AI_OWNER_HOP=0 IDENTITY_RESTORE_ADAPTER_DIR="$A" IDENTITY_RESTORE_PAUSE=0 IDENTITY_RESTORE_SETTLE=1
export IDENTITY_RESTORE_SINCE=2026-10-01T03:00:00Z IDENTITY_RESTORE_WINDOW=15 IDENTITY_RESTORE_SESSION=t
export IDENTITY_RESTORE_LANE_ROW=1 IDENTITY_RESTORE_LANE_DIR="$F/scripts"
. "$T_FEAT/lib/agent-identity.inc.sh"

GOOD=b4b264a7-95e9-40aa-a863-529c8637c181      # a hub discussion
TASK=8a8983d1-eb0b-5577-ad9a-f04b4563feb9      # a spool task id (uuid5): no discussion
OWN=0c2d08a2-b1c1-4bb7-983d-3237203a77ec       # SPL-502's and SPL-503's own discussion

cat > "$A/restore-claude.sh" <<EOF
#!/usr/bin/env bash
echo "\$1" >> "$T_TMP/started"
ln -s /proc/\$\$ "$P/\$\$"
cd "\$2" || exit 1
export HOME="$H" SPOOL_AGENT_ID="\$1"
st=\$(sed 's/^.*) //' /proc/\$\$/stat | cut -d' ' -f20)
printf '{"pid":%s,"sessionId":"%s","cwd":"%s","procStart":"%s","name":"%s"}' \$\$ "\$3" "\$2" "\$st" "\$1" > "$H/.claude/sessions/\$\$.json"
exec -a claude sleep 600
EOF
ln -s "$T_FEAT/lib" "$F/lib"
cat > "$F/scripts/lane-map.sh" <<'EOF'
#!/usr/bin/env bash
verb="$1"; shift
[ "$verb" = list ] && { echo '{"fleet":"main","hub":"ok","lanes":[]}'; exit 0; }
if [ "$verb" = archived ]; then
  case " ${FAKE_ARCHIVED:-} " in *" $2 "*) printf '%s\t0\t2026-12-20T22:00:00Z\n' "$2" ;; *) printf '%s\t%s\t\n' "$2" "${FAKE_ARCHIVED_RC:-1}" ;; esac
  exit 0
fi
[ "$verb" = put ] || exit 0
a="" t="" i="" b="" r="" o=""
while [ $# -gt 0 ]; do
  case "$1" in --agent) a="$2" ;; --topic) t="$2" ;; --issue) i="$2" ;; --branch) b="$2" ;; --repo) r="$2" ;; --origin-issue) o="$2" ;; esac; shift
done
echo "put $a topic=$t issue=$i branch=$b repo=$r${o:+ origin=$o}" >> "$FAKE_CALLS"
case " $FAKE_GOOD " in *" ${t:-none} "*) echo "[OK] lane put"; exit 0 ;; esac
echo "[WARN] lane not written (live): bad_frame: topic $t names no single discussion (rdb 0264: a lane needs one)"; exit 2
EOF
printf '#!/usr/bin/env bash\ncase "$1" in SPL-502|SPL-503) echo %s ;; esac\n' "$OWN" > "$T_TMP/issue-topic"
printf '#!/usr/bin/env bash\necho "$*" >> %q\n' "$T_TMP/sent" > "$T_TMP/send"
chmod +x "$A/restore-claude.sh" "$F/scripts/lane-map.sh" "$T_TMP/issue-topic" "$T_TMP/send"
export FAKE_CALLS="$T_TMP/calls" FAKE_GOOD="$GOOD $OWN" SPAWN_ISSUE_TOPIC_CMD="$T_TMP/issue-topic" IDENTITY_RESTORE_SEND="$T_TMP/send"

slug() { printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g'; }
lane() {  # ID BRIEF-BODY [ISSUE]: a dead record, its transcript, its task brief
  local id="$1"
  mkdir -p "$W/$id" "$H/.claude/projects/$(slug "$W/$id")" "$SPOOL_ROOT/$id/lifetime"
  printf '{"type":"agent-name","agentName":"x"}\n' > "$H/.claude/projects/$(slug "$W/$id")/s-$id.jsonl"
  printf '# Lane brief: %s\n%b\n' "$id" "$2" > "$SPOOL_ROOT/$id/lifetime/brief.md"
  [ -z "${3:-}" ] || echo "$3" > "$SPOOL_ROOT/$id/lifetime/issue"
  python3 - "$SPOOL_ROOT/agents/$id.json" "$id" "$W/$id" <<'PY'
import json, sys
f, i, wt = sys.argv[1:4]
json.dump({"v": 1, "id": i, "kind": "claude", "session_id": "s-" + i, "worktree": wt, "title": "lane",
           "user": None, "pid": 4000000, "proc_start": "1", "tmux_session": "t", "window_id": "@9", "pane_id": "%9",
           "alive": True, "updated_at": "2026-10-01T02:00:00Z"}, open(f, "w"), indent=1, sort_keys=True)
PY
}
# c-501 lives in a real git worktree: its row names the branch and the repo
git init -q -b master "$T_TMP/csi-x" && git -C "$T_TMP/csi-x" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i
lane c-501 "Topic: $GOOD\nIssue: SPL-501"
rmdir "$W/c-501"; git -C "$T_TMP/csi-x" worktree add -q -b c-501-fix-x "$W/c-501"
lane c-502 "Discussion: $TASK\nIssue: SPL-502"
lane c-503 "Topic: $TASK" SPL-503
lane c-504 "Topic: $GOOD"
lane c-505 "Issue: SPL-505"
lane q-003 "role seat"   # a q- id: the box's own c-001..c-003 run live, and the plan skips a live id
lane c-506 "Discussion: $TASK\nIssue: SPL-506"

act() {
  : > "$FAKE_CALLS"; : > "$T_TMP/sent"; : > "$T_TMP/started"
  env PROJ_PATH="$T_REPO/csi-spl-orc" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-agent-identity-restore.func.sh"; do_spl_agent_identity_restore; rc=$?
    echo "ROOT-AFTER ${SPOOL_ROOT-unset}"; exit $rc' 2>&1
}
t_tmux

# --- dry run ------------------------------------------------------------------------
out="$(act)"
has "1. dry run: c-501's row with its topic and issue" "LANE    c-501: lane-map.sh put --agent c-501 --repo csi-x --branch c-501-fix-x" "$out"
has "1. ... topic and issue" "--topic '$GOOD' --issue 'SPL-501'" "$(grep '^LANE    c-501:' <<<"$out")"
has "3. dry run: c-503's row goes to its issue's own discussion" "--topic '$OWN' --issue 'SPL-503'" "$(grep '^LANE    c-503:' <<<"$out")"
has "4. dry run: a lane with no issue is refused, named" "REFUSE  c-504: a lane with no discussion and issue is not resumed (SPL-9013): it names no issue" "$out"
has "4. dry run: a lane with no topic and an issue with none is refused, named" "REFUSE  c-505: a lane with no discussion and issue is not resumed (SPL-9013): it names no discussion" "$out"
hasnt "5. dry run: no row for the role seat" "LANE    q-003" "$out"
eq "dry run: no put, no start, nothing sent" "0 0 0" "$(wc -l < "$FAKE_CALLS") $(wc -l < "$T_TMP/started") $(wc -l < "$T_TMP/sent")"

out="$(act FAKE_ARCHIVED="$GOOD")"
has "8. an archived discussion: c-501 is refused, named with its archived-at" "REFUSE  c-501: a lane with no discussion and issue is not resumed (SPL-9013): it works for discussion $GOOD, archived at 2026-12-20T22:00:00Z" "$out"
hasnt "8. ... no row is planned for it" "LANE    c-501" "$out"
has "8. CONTROL: a lane on a live discussion keeps its row" "LANE    c-503" "$out"
has "8. CONTROL: an unread archive state refuses nothing" "LANE    c-501" "$(act FAKE_ARCHIVED_RC=2)"

# --- real run -----------------------------------------------------------------------
out="$(act DRY_RUN=0)"; rc=$?
eq "the lanes with a discussion and an issue, and the role seat, start; c-504 and c-505 do not" \
  "c-501 c-502 c-503 c-506 q-003" "$(sort "$T_TMP/started" | tr '\n' ' ' | sed 's/ $//')"
has "1. c-501 is put with its topic, issue, branch and repo" "put c-501 topic=$GOOD issue=SPL-501 branch=c-501-fix-x repo=csi-x" "$(cat "$FAKE_CALLS")"
eq "2. c-502: its task id refused, then its issue's own discussion" \
  "put c-502 topic=$TASK issue=SPL-502 branch= repo=|put c-502 topic=$OWN issue=SPL-502 branch= repo=" "$(grep '^put c-502 ' "$FAKE_CALLS" | paste -sd'|')"
eq "3. c-503: straight to its issue's own discussion" "put c-503 topic=$OWN issue=SPL-503 branch= repo=" "$(grep '^put c-503 ' "$FAKE_CALLS")"
eq "5. no put for the role seat q-003" "0" "$(grep -c '^put q-003 ' "$FAKE_CALLS")"
eq "4. one line to the orchestrator for c-504 and one for c-505" "1 1" \
  "$(grep -c -- '--task restore-lane-row-c-504 ' "$T_TMP/sent") $(grep -c -- '--task restore-lane-row-c-505 ' "$T_TMP/sent")"
has "4. ... to the orchestrator, as a blocker" "--to orchestrator --kind blocker" "$(cat "$T_TMP/sent")"
has "6. c-506: every topic refused is a FAILED line naming it" "FAILED  c-506: its hub lane row is not written: WARN: LANE ROW REFUSED: c-506" "$out"
eq "6. ... and the orchestrator is told" "1" "$(grep -c -- '--task restore-lane-row-c-506 ' "$T_TMP/sent")"
check "6. ... and the run exits non-zero" test "$rc" -ne 0
has "6. ... its pane is up all the same" "STARTED c-506:" "$out"
hasnt "1. no FAILED line for the lanes whose row landed" "FAILED  c-50[123]" "$(grep -E '^FAILED  c-50[123]' <<<"$out")"

# --- 9 SPOOL_ROOT unset -------------------------------------------------------------
# The default root is the box's real one, so these runs take the code from a
# copy of the tree in which that literal names the sandbox; a copy that still
# names the real root anywhere is not run. The live-root guard stays on, against
# the real root: in the copy an unset SPOOL_ROOT means the sandbox to it too.
C="$T_TMP/orc"; mkdir -p "$C/src/bash/features" "$T_TMP/fake9"
cp -r "$T_REPO/csi-spl-orc/lib" "$C/"; cp -r "$T_REPO/csi-spl-orc/src/bash/run" "$C/src/bash/"; cp -r "$T_FEAT" "$C/src/bash/features/"
grep -rlZ /var/spool-hub "$C" | xargs -0 sed -i "s#/var/spool-hub#$SPOOL_ROOT#g"
sed -i "s#{SPOOL_ROOT:-\$live}#{SPOOL_ROOT:-$SPOOL_ROOT}#" "$C/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
cp -r "$F/scripts" "$T_TMP/fake9/"; ln -s "$C/src/bash/features/spawn-agents/lib" "$T_TMP/fake9/lib"
bare() { ( unset SPOOL_ROOT; act PROJ_PATH="$C" IDENTITY_RESTORE_LANE_DIR="$T_TMP/fake9/scripts" SPOOL_LIVE_ROOT=/var/spool-hub "$@" ); }
if grep -rqF /var/spool-hub "$C" "$T_TMP/fake9/"; then nok "9. the copy still names the real spool root: not run"; else
  lane c-507 "Topic: $GOOD\nIssue: SPL-507"; echo SPL-7 > "$SPOOL_ROOT/c-507/lifetime/origin-issue"
  lane c-508 "Topic: $GOOD" SPL-508
  lane c-509 "Topic: $GOOD"
  lane q-002 "role seat"
  out="$(bare IDENTITY_RESTORE_IDS="c-507 c-508 c-509 q-002")"
  has "9. dry run, root unset: the row with its issue and origin" "--topic '$GOOD' --issue 'SPL-507' --origin-issue 'SPL-7'" "$(grep '^LANE    c-507:' <<<"$out")"
  has "9. a lane with no issue is refused as with a root" "REFUSE  c-509: a lane with no discussion and issue is not resumed" "$out"
  eq "9. ... nothing is put" "0" "$(wc -l < "$FAKE_CALLS")"
  out="$(bare DRY_RUN=0 IDENTITY_RESTORE_IDS="c-507 c-508 q-002")"; rc=$?
  eq "9. real run, root unset: exit 0" "0" "$rc"
  eq "9. ... each lane's row is put, the key from the brief or lifetime/issue, none for the role seat" \
    "put c-507 topic=$GOOD issue=SPL-507 branch= repo= origin=SPL-7|put c-508 topic=$GOOD issue=SPL-508 branch= repo=" "$(sort "$FAKE_CALLS" | paste -sd'|')"
  eq "9. ... all three start" "c-507 c-508 q-002" "$(sort "$T_TMP/started" | paste -sd' ')"
  hasnt "9. ... no FAILED line" "FAILED  " "$out"
  hasnt "9. ... no unbound variable" "unbound variable" "$out"
  has "9. ... the caller's SPOOL_ROOT stays unset" "ROOT-AFTER unset" "$out"
  lane c-510 "Discussion: $TASK\nIssue: SPL-510"
  out="$(bare DRY_RUN=0 IDENTITY_RESTORE_IDS=c-510)"; rc=$?
  has "9. a put the hub refuses is still a FAILED line with the hub's words" "names no single discussion" "$(grep '^FAILED  c-510: its hub lane row is not written: WARN' <<<"$out")"
  eq "9. ... and exit 1" "1" "$rc"
fi

# --- 7 li_issue_topic: the issue's own discussion from the hub read ---------------
cat > "$T_TMP/hub-status" <<EOF
#!/usr/bin/env bash
printf 'issue-status\t%s\twip\n' "\$1"
[ "\${ISSUE_STATUS_TOPIC:-}" = 1 ] && [ "\$1" = SPL-7 ] && printf 'issue-topic\t%s\t%s\n' "\$1" "$OWN"
[ "\$1" = SPL-8 ] && printf 'issue-topic\t%s\tnot-a-uuid\n' "\$1"
exit 0
EOF
chmod +x "$T_TMP/hub-status"
got="$(LI_HUB_STATUS_CMD="$T_TMP/hub-status" bash -c '. "$1/lib/lane-issue.inc.sh"; li_issue_topic SPL-7; echo "|"; li_issue_topic SPL-8; echo "|"; li_issue_topic SPL-9' _ "$T_FEAT")"
eq "7. li_issue_topic: the issue-topic line of the read it asks with ISSUE_STATUS_TOPIC=1; nothing for a bad value or none" "$OWN | |" "$(echo $got)"
t_done
