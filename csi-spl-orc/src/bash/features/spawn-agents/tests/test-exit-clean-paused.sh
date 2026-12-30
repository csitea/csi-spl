#!/usr/bin/env bash
# test-exit-clean-paused.sh — spec 179 3.3.2 step 4 (row B5): a lane whose
# discussion was paused exits cleanly with no ACCEPTED, and its exit is never
# counted as a vendor failure.
#   - kill-your-self-report.sh --gate passes on a PAUSED note from the senders
#     an ACCEPTED counts from (a role seat) once lifetime/issue-end records onhold and the lane's
#     push is not RUNNING; it refuses (exit 3, one line) a PAUSED with no
#     onhold end, one while the push runs, and one from a peer lane;
#   - tmux-close-window.sh's tcw_f3_outcome / tcw_journal_f3 write `paused`
#     (never fail:F3) into <spool root>/dispatch/attempts.tsv for a lane whose
#     issue-end is "onhold<TAB>discussion paused by ...".
# RED CONTROL (in the test, 3b): tcw_f3_outcome with its paused check spliced
# out writes fail:F3 for the same lane; KSR_SCRIPT=<master's
# kill-your-self-report.sh> runs case 1 on the old gate, which refuses.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="${KSR_SCRIPT:-$T_SCRIPTS/kill-your-self-report.sh}"
TCW="${TCW_SCRIPT:-$T_SCRIPTS/tmux-close-window.sh}"
W="$T_TMP/wt"
mkdir -p "$W"

N=0
msg() {  # ID TS FROM KIND BODY
  N=$((N + 1))
  local d="$SPOOL_ROOT/$1/archive"
  mkdir -p "$d"
  jq -n --arg ts "$2" --arg from "$3" --arg kind "$4" --arg body "$5" --arg id "$(printf 'p%07d-0000-4000-8000-000000000000' "$N")" \
    '{v: 1, msg_id: $id, ts: $ts, from: $from, to: "x", kind: $kind, task_id: "dispatch-aaaaaaaa", body: $body, files: []}' >"$d/$2--$N.json"
}
life() {  # ID [ISSUE-END STATUS]
  mkdir -p "$SPOOL_ROOT/$1/lifetime"
  printf '# Brief\n\nSpawner: c-928\nAsk-Topic: aaaaaaaa-0000-4000-8000-000000000001\n' >"$SPOOL_ROOT/$1/lifetime/brief.md"
  [ -z "${2:-}" ] || printf '%s\tdiscussion paused by HUM-10 at 2026-12-01T10:00:00Z\t2026-12-01T10:05:00Z\n' "$2" >"$SPOOL_ROOT/$1/lifetime/issue-end"
}
gate() {  # ID -> "rc|stderr"
  local e rc
  e="$(SPOOL_AGENT_ID="$1" bash "$R" --gate "$W" 2>&1 >/dev/null)"; rc=$?
  printf '%s|%s' "$rc" "$e"
}
PAUSED_BODY="PAUSED: discussion aaaaaaaa-0000-4000-8000-000000000001 was paused by HUM-10 at 2026-12-01T10:00:00Z. Do not post in the topic."

# 1. PAUSED from the orch role seat, issue ended onhold, no push: runs
life c-951 onhold
msg c-951 2026-12-01T10:01:00Z c-001@sat note "$PAUSED_BODY"
g="$(gate c-951)"
eq "1. PAUSED from a role seat + issue-end onhold: runs" 0 "${g%%|*}"
has "1. the line names the PAUSED" "exit gate: PAUSED p0000001 from c-001@sat" "$g"

# 2. PAUSED but the issue is not ended onhold: refused, says why
life c-952
msg c-952 2026-12-01T10:01:00Z c-001@sat note "$PAUSED_BODY"
g="$(gate c-952)"
eq "2. PAUSED, no issue-end: refused" 3 "${g%%|*}"
has "2. the line says the issue is not ended onhold" "its issue is not ended onhold" "$g"
eq "2. a refusal is one line" 1 "$(printf '%s\n' "${g#*|}" | wc -l)"
life c-953 "done"
msg c-953 2026-12-01T10:01:00Z c-001@sat note "$PAUSED_BODY"
eq "2b. PAUSED, issue-end done (not onhold): refused" 3 "$(gate c-953 | cut -d'|' -f1)"

# 3. PAUSED, onhold, but the push is RUNNING: refused
life c-954 onhold
msg c-954 2026-12-01T10:01:00Z c-001@sat note "$PAUSED_BODY"
mkdir -p "$SPOOL_ROOT/c-954/lifetime/push-master" && printf 'RUNNING\nsince=2026-12-01T10:02:00Z\n' >"$SPOOL_ROOT/c-954/lifetime/push-master/status"
g="$(gate c-954)"
eq "3. PAUSED while the push is RUNNING: refused" 3 "${g%%|*}"
has "3. the line names the running push" "its push is RUNNING" "$g"

# 4. PAUSED from a peer lane never counts
life c-955 onhold
msg c-955 2026-12-01T10:01:00Z c-777 note "$PAUSED_BODY"
g="$(gate c-955)"
eq "4. PAUSED from a peer lane: refused" 3 "${g%%|*}"
has "4. ... as a missing ACCEPTED" "refused: no ACCEPTED" "$g"

# 5. an ACCEPTED still works next to a PAUSED whose issue is not onhold
life c-956
msg c-956 2026-12-01T10:01:00Z c-001@sat note "$PAUSED_BODY"
msg c-956 2026-12-01T10:30:00Z c-928 result "ACCEPTED: landed"
eq "5. ACCEPTED with a PAUSED whose end is missing: runs on the ACCEPTED" 0 "$(gate c-956 | cut -d'|' -f1)"

# 5b. a lane with an issue key: after the PAUSED the issue gate (li_gate)
# reads the onhold end as "ended without landing" and lets it go
life c-959 onhold
echo SPL-9201 >"$SPOOL_ROOT/c-959/lifetime/issue"
msg c-959 2026-12-01T10:01:00Z c-001@sat note "$PAUSED_BODY"
g="$(gate c-959)"
eq "5b. PAUSED + an issue ended onhold: runs through the issue gate" 0 "${g%%|*}"
has "5b. the issue gate names the onhold end" "SPL-9201 ended without landing: onhold" "$g"

# 5c. SPL-7824 W3: a shared brief with no Author: line. The sole holder is
# asked for its onhold end (the end takes it, the same li_share_owner); with a
# holder on another box, a silent fleet read or no registry the end is refused,
# so the lane exits with none. A LAND lane is such a brief too.
sgate() {  # ID HUB OTHER-KEY [BRIEF LINE] -> gate, box-b's c-700 on OTHER-KEY
  life "$1"; echo SPL-9202 | tee "$SPOOL_ROOT/$1/lifetime/issue" >"$SPOOL_ROOT/$1/lifetime/origin-issue"
  printf 'Issue-Role: shared\n%s\n' "${4:-}" >>"$SPOOL_ROOT/$1/lifetime/brief.md"
  msg "$1" 2026-12-01T10:01:00Z c-001@sat note "$PAUSED_BODY"
  jq -cn --arg h "$2" --arg k "$3" '{hub: $h, load: [{box: "box-a", here: true}], lanes: [{agent_id: "c-700", agent_box: "box-b", issue_key: $k, state: "live"}]}' >"$T_TMP/fleet.json"
  LANE_ISSUE_LANES_CMD="cat '$T_TMP/fleet.json'" gate "$1"
}
cp "$SPOOL_ROOT/registry.tsv" "$T_TMP/reg.bak" 2>/dev/null
printf 'c-964\tclaude\t%%1\t/wt/c-964\t20261201T000000Z\tc-001\n' >"$SPOOL_ROOT/registry.tsv"
g="$(sgate c-964 ok SPL-1)"
eq "5c. PAUSED, the sole holder of a shared key, no end: refused" 3 "${g%%|*}"
has "5c. ... asked for its onhold end" "its issue is not ended onhold" "$g"
printf 'onhold\tdiscussion paused by HUM-10\tx\n' >"$SPOOL_ROOT/c-964/lifetime/issue-end"
eq "5c. ... and with that end it exits" 0 "$(gate c-964 | sed -n '1s/|.*//p')"
g="$(sgate c-965 ok SPL-9202)"
eq "5c. a lane of another box holds the key: exits with no end" 0 "${g%%|*}"
has "5c. ... naming the holder" "the issue is c-700@box-b's, this lane shares it" "$g"
g="$(sgate c-966 unreachable SPL-1)"
eq "5c. the fleet read is silent: exits with no end" 0 "${g%%|*}"
has "5c. ... saying why" "its holder was not read: the fleet lane map did not answer" "$g"
eq "5c. an Author: line naming another lane: exits with no end, as before" 0 "$(sgate c-967 ok SPL-1 'Author: c-700@box-b' | sed -n '1s/|.*//p')"
rm -f "$SPOOL_ROOT/registry.tsv"
eq "5c. no registry.tsv: exits with no end" 0 "$(sgate c-968 ok SPL-1 | sed -n '1s/|.*//p')"
[ ! -e "$T_TMP/reg.bak" ] || mv "$T_TMP/reg.bak" "$SPOOL_ROOT/registry.tsv"

# 6. tcw_f3_outcome / tcw_journal_f3 of the real tmux-close-window.sh: a
# paused onhold end writes `paused`, never fail:F3. The functions are read
# from the script (its top level closes windows), tcw_lane_worktree stubbed
# to "no worktree", which alone is fail:F3.
f3() {  # SCRIPT ID -> the attempts.tsv outcome of ID
  local fns
  fns="$(sed -n '/^tcw_f3_outcome() {/,/^}/p; /^tcw_journal_f3() {/,/^}/p' "$1")"
  ( tcw_lane_worktree() { :; }
    export TCW_SELF="$1" AGENT_ID="$2"
    eval "$fns"
    tcw_journal_f3 >/dev/null 2>&1 )
  awk -F'\t' -v id="$2" '$4 == id { o = $6 " " $7 } END { print o }' "$SPOOL_ROOT/dispatch/attempts.tsv"
}
mkdir -p "$SPOOL_ROOT/dispatch"
printf 'T-c-951\tcomplex_coding\tclaude\tc-951\t1791600000\trun\tspawn-window\n' >>"$SPOOL_ROOT/dispatch/attempts.tsv"
eq "6. a paused onhold end: attempts.tsv says paused, source exit-clean" "paused exit-clean" "$(f3 "$TCW" c-951)"
life c-957 onhold
sed -i 's/discussion paused by/the owner parked it, by/' "$SPOOL_ROOT/c-957/lifetime/issue-end"
eq "6b. an onhold end that is no pause stays fail:F3 (no worktree)" "fail:F3 exit-clean" "$(f3 "$TCW" c-957)"
# RED CONTROL: the paused check spliced out -> fail:F3 for the paused lane
sed '/^tcw_f3_outcome() {/,/^}/{/discussion paused/,/^  fi$/d}' "$TCW" >"$T_TMP/tcw-red.sh"
hasnt "6c. control: the paused check is spliced out" "discussion paused" "$(sed -n '/^tcw_f3_outcome() {/,/^}/p' "$T_TMP/tcw-red.sh")"
life c-958 onhold
eq "6c. control: without it the paused lane is logged fail:F3" "fail:F3 exit-clean" "$(f3 "$T_TMP/tcw-red.sh" c-958)"

# 7. SPL-7068 Fix 4: when no PAUSED inbox note arrived (causes 1-3 failed),
# --gate passes if issue-end is onhold, no push is RUNNING, and the hub
# confirms the lane's bound topic is paused.
cat >"$T_TMP/hub-paused.sh" <<'EOF_HP'
#!/usr/bin/env bash
[ "$1" = "aaaaaaaa-0000-4000-8000-000000000001" ] && echo "HUM-10 2026-12-01T10:00:00Z"
EOF_HP
chmod +x "$T_TMP/hub-paused.sh"
life c-960 onhold
g="$(KSR_TOPIC_PAUSED_CMD="$T_TMP/hub-paused.sh" gate c-960)"
eq "7a. no PAUSED note + issue-end onhold + hub says paused: passes" 0 "${g%%|*}"
has "7a. exit gate names hub-paused" "exit gate: PAUSED hub-paused from HUM-10" "$g"
g="$(KSR_TOPIC_PAUSED_CMD=false gate c-960)"
eq "7b. RED CONTROL: hub says not paused, no PAUSED note: refused" 3 "${g%%|*}"
has "7b. ...refused as missing ACCEPTED" "refused: no ACCEPTED" "$g"
life c-961
g="$(KSR_TOPIC_PAUSED_CMD="$T_TMP/hub-paused.sh" gate c-961)"
eq "7c. hub says paused, no onhold issue-end: refused" 3 "${g%%|*}"
life c-962 onhold
mkdir -p "$SPOOL_ROOT/c-962/lifetime/push-master" && printf 'RUNNING\nsince=2026-12-01T10:02:00Z\n' >"$SPOOL_ROOT/c-962/lifetime/push-master/status"
g="$(KSR_TOPIC_PAUSED_CMD="$T_TMP/hub-paused.sh" gate c-962)"
eq "7d. hub says paused, push RUNNING: refused" 3 "${g%%|*}"

# 7e. SPL-9756: a version-5 Ask-Topic: (a hashed task name) gives way to the
# brief's Topic:; with no real topic the hash is asked, as before
life c-963 onhold
printf '# Brief\n\nTopic: aaaaaaaa-0000-4000-8000-000000000001 (t1)\nAsk-Topic: ec5be9d6-1cbc-5bc7-bae2-7fd51a83a879\n' >"$SPOOL_ROOT/c-963/lifetime/brief.md"
g="$(KSR_TOPIC_PAUSED_CMD="$T_TMP/hub-paused.sh" gate c-963)"
eq "7e. v5 Ask-Topic, its Topic paused: passes" 0 "${g%%|*}"
sed -i '/^Topic:/d' "$SPOOL_ROOT/c-963/lifetime/brief.md"
g="$(KSR_TOPIC_PAUSED_CMD="$T_TMP/hub-paused.sh" gate c-963)"
eq "7e. CONTROL: v5 Ask-Topic alone: refused" 3 "${g%%|*}"

t_done
