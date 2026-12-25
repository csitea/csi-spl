#!/usr/bin/env bash
# test-kill-your-self-gate.sh — /exit-clean refuses without an ACCEPTED.
#   m-930 ran /exit-clean after c-928's REJECT b26ebbb9 (2026-10-10, attempts
#   `fail:F3 exit-clean`); the rule was prose only. kill-your-self-report.sh
#   --gate (and --reporter, which every exit skill's report send calls) exits
#   0 only on an ACCEPTED from the dispatch holder or the spawner that is newer
#   than every review REJECT / SEND-BACK from those same senders; else one line
#   on stderr and exit 3. A retired-recipient bounce (kind=reject, body
#   "<id> retired at <ts>. Your <kind> (msg <id>) was not delivered and does
#   not queue") never counts: c-376 was locked out by a-380's bounce f95f26fd
#   after an ACCEPTED. Ways out with no ACCEPTED: a role seat (the rotation),
#   a human's logged override, and a READY that li_ready_pushed accepts
#   (SPL-8535, owner 67117faf).
# Control: KSR_SCRIPT=<master's kill-your-self-report.sh> runs these checks on
# the old script; the REJECT-only --reporter case lets the report through.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="${KSR_SCRIPT:-$T_SCRIPTS/kill-your-self-report.sh}"
W="$T_TMP/wt"
mkdir -p "$W"

N=0
msg() {  # ID TS FROM KIND BODY [DIR]
  N=$((N + 1))
  local d="$SPOOL_ROOT/$1/${6:-archive}"
  mkdir -p "$d"
  jq -n --arg ts "$2" --arg from "$3" --arg kind "$4" --arg body "$5" --arg id "$(printf 'b%07d-0000-4000-8000-000000000000' "$N")" \
    '{v: 1, msg_id: $id, ts: $ts, from: $from, to: "x", kind: $kind, task_id: "dispatch-t", body: $body, files: []}' >"$d/$2--$N.json"
}
life() {  # ID SPAWNER
  mkdir -p "$SPOOL_ROOT/$1/lifetime"
  printf '# Brief\n\nSpawner: %s\n' "$2" >"$SPOOL_ROOT/$1/lifetime/brief.md"
}
gate() {  # ID -> "rc|stderr"
  local e rc
  e="$(SPOOL_AGENT_ID="$1" bash "$R" --gate "$W" 2>&1 >/dev/null)"; rc=$?
  printf '%s|%s' "$rc" "$e"
}

# nothing at all
life m-901 c-928
g="$(gate m-901)"
eq "nothing: refused, exit 3" 3 "${g%%|*}"
has "nothing: the line names the missing ACCEPTED" "refused: no ACCEPTED" "$g"
eq "a refusal is one line" 1 "$(printf '%s\n' "${g#*|}" | wc -l)"

# REJECT only: m-930's shape
life m-930 c-928
msg m-930 2026-10-10T20:59:12Z c-928 msg "REJECT: not landed, the review is only on a branch"
g="$(gate m-930)"
eq "REJECT only: refused" 3 "${g%%|*}"
has "REJECT only: the line names the REJECT" "REJECT b0000001 from c-928 at 2026-10-10T20:59:12Z" "$g"
out="$(SPOOL_AGENT_ID=m-930 bash "$R" --reporter "$W" 2>/dev/null)"; rc=$?
eq "REJECT only: --reporter refuses (exit 3), so the report send has no recipient" "3|" "$rc|$out"

# ACCEPTED from the spawner
life m-902 c-928@box2
msg m-902 2026-10-10T21:00:00Z c-928@box2 result "ACCEPTED: on master at abc1234"
g="$(gate m-902)"
eq "ACCEPTED from the spawner: runs" 0 "${g%%|*}"
has "ACCEPTED: the line names it" "ACCEPTED b0000002 at 2026-10-10T21:00:00Z on task dispatch-t" "$g"
eq "ACCEPTED: --reporter prints the spawner" "c-928@box2" "$(SPOOL_AGENT_ID=m-902 bash "$R" --reporter "$W" 2>/dev/null)"

# A peer REJECT after ACCEPTED does not count: c-929 is neither the dispatch
# holder nor the spawner. The gate used to refuse on every kind=reject.
life m-903 c-928
msg m-903 2026-10-10T21:00:00Z c-001@sat note "ACCEPTED"
msg m-903 2026-10-10T21:05:00Z c-929 reject "the control is missing"
eq "a peer REJECT after ACCEPTED: runs" 0 "$(gate m-903 | cut -d'|' -f1)"

# Control: a real holder REJECT after an ACCEPTED still blocks.
life m-908 c-928
msg m-908 2026-10-10T21:00:00Z c-001@sat note "ACCEPTED"
msg m-908 2026-10-10T21:05:00Z c-001@sat reject "the control is missing"
g="$(gate m-908)"
eq "holder REJECT after ACCEPTED: refused" 3 "${g%%|*}"
has "holder REJECT after ACCEPTED: names the newer REJECT" "REJECT" "$g"
has "holder REJECT after ACCEPTED: names the holder" "from c-001@sat" "$g"

# Retired-recipient bounce after an ACCEPTED from the dispatch holder
# (c-376 archive f95f26fd, from a-380). BounceRetired's body, with a real
# version-4 msg id so the gate's 120-character read still sees the shape.
# The bounce is not a review, so the gate runs (exit 0).
life m-909 c-928
msg m-909 2026-10-10T21:00:00Z c-001@sat note "ACCEPTED"
msg m-909 2026-10-13T10:26:56Z a-380 reject "a-380 retired at 2026-10-13T09:00:00Z. Your note (msg 82ceab6f-1111-4222-8333-000000000001) was not delivered and does not queue: a-380 is quarantined until 2026-10-14T09:00:00Z, then the number may name a new agent."
eq "retired-recipient bounce after ACCEPTED: runs" 0 "$(gate m-909 | cut -d'|' -f1)"

# The same bounce from the spawner. The sender filter alone would count it;
# a delivery bounce never counts.
life m-911 c-928
msg m-911 2026-10-10T21:00:00Z c-928 note "ACCEPTED: landed"
msg m-911 2026-10-13T10:30:00Z c-928 reject "c-928 retired at 2026-10-13T10:00:00Z. Your note (msg 82ceab6f-1111-4222-8333-000000000002) was not delivered and does not queue: c-928 is quarantined until 2026-10-14T10:00:00Z, then the number may name a new agent."
eq "bounce from the spawner after ACCEPTED: runs" 0 "$(gate m-911 | cut -d'|' -f1)"

# A bounce and no ACCEPTED is still a missing ACCEPTED, not a review REJECT.
life m-912 c-928
msg m-912 2026-10-13T10:26:56Z a-380 reject "a-380 retired at 2026-10-13T09:00:00Z. Your note (msg 82ceab6f-1111-4222-8333-000000000003) was not delivered and does not queue: a-380 is quarantined until 2026-10-14T09:00:00Z, then the number may name a new agent."
g="$(gate m-912)"
eq "bounce alone: refused" 3 "${g%%|*}"
has "bounce alone: the line names the missing ACCEPTED" "refused: no ACCEPTED" "$g"
hasnt "bounce alone: not named as a REJECT" "REJECT" "$g"

# a SEND-BACK body after an ACCEPTED, unread in the inbox
life m-904 c-928
msg m-904 2026-10-10T21:00:00Z c-002 note "**ACCEPTED** landed"
msg m-904 2026-10-10T21:06:00Z c-002 note "SEND-BACK: CI is red on your sha" inbox
eq "SEND-BACK in the inbox after ACCEPTED: refused" 3 "$(gate m-904 | cut -d'|' -f1)"

# REJECT, fixed, then ACCEPTED
life m-905 c-928
msg m-905 2026-10-10T21:00:00Z c-928 msg "REJECT: not landed"
msg m-905 2026-10-10T21:30:00Z c-928 msg "ACCEPTED: landed at def5678"
eq "ACCEPTED newer than the REJECT: runs" 0 "$(gate m-905 | cut -d'|' -f1)"

# an ACCEPTED from someone who is neither the dispatch holder nor the spawner
life m-906 c-928
msg m-906 2026-10-10T21:00:00Z c-777 msg "ACCEPTED, looks good to me"
eq "ACCEPTED from a peer lane: refused" 3 "$(gate m-906 | cut -d'|' -f1)"
mkdir -p "$SPOOL_ROOT/dispatch" && printf 'LEASE_MASTER=c-777\n' >"$SPOOL_ROOT/dispatch/lease.conf"
eq "the same id as the lease.conf dispatch holder: runs" 0 "$(gate m-906 | cut -d'|' -f1)"
rm -f "$SPOOL_ROOT/dispatch/lease.conf"

# a body that only mentions ACCEPTED
life m-907 c-928
msg m-907 2026-10-10T21:00:00Z c-928 msg "not ACCEPTED yet: rebase first"
eq "a body that does not start with ACCEPTED: refused" 3 "$(gate m-907 | cut -d'|' -f1)"

# the rotation: a role seat, REJECT or not
msg c-002 2026-10-10T21:00:00Z c-001 msg "REJECT: stale"
eq "the rotation retires a role seat: runs" 0 "$(gate c-002 | cut -d'|' -f1)"

# one copy: the role-seat check lives in send_role_seat of spool-caller.inc.sh
own="$(grep -nE 'ksr_is_seat|LEASE_\(MASTER\|FAILOVER\|ORCH\)' "$R" | tr '\n' ' ')"
calls="$(grep -vE '^[[:space:]]*#' "$R" | grep -c 'send_role_seat ')"
eq "one copy: kill-your-self-report.sh keeps no ksr_is_seat and calls send_role_seat twice" "|2" "$own|$calls"

# a human's override: logged, and needs a reason
eq "EXIT_CLEAN_BY=human with no reason: refused" 3 "$(EXIT_CLEAN_BY=human SPOOL_AGENT_ID=m-930 bash "$R" --gate "$W" >/dev/null 2>&1; echo $?)"
eq "EXIT_CLEAN_BY=human with a reason: runs" 0 "$(EXIT_CLEAN_BY=human EXIT_CLEAN_REASON='owner typed /exit-clean' SPOOL_AGENT_ID=m-930 bash "$R" --gate "$W" >/dev/null 2>&1; echo $?)"
has "the override is logged" "m-930	human	owner typed /exit-clean" "$(cat "$SPOOL_ROOT/exit-override.log" 2>/dev/null)"
hasnt "a refusal never names the override" "EXIT_CLEAN_BY" "$(gate m-930)"

# no id
eq "no agent id: refused" 3 "$(bash "$R" --gate "$W" >/dev/null 2>&1; echo $?)"

# --rebirth and report-only close and retire nothing: --no-gate
eq "--reporter --no-gate: the report still has a recipient" "c-928" "$(SPOOL_AGENT_ID=m-930 bash "$R" --reporter --no-gate "$W" 2>/dev/null)"

# Every vendor renders these two skills: the gate is the first command, and
# a refusal stops the flow before anything is landed, reported or closed.
for s in exit-clean kill-your-self; do
  f="$T_FEAT/assets/skills/$s/SKILL.md"
  gl="$(grep -nF 'kill-your-self-report.sh --gate' "$f" | sed -n 1p | cut -d: -f1)"
  fl="$(grep -nF 'tmux-close-window.sh --agent' "$f" | sed -n 1p | cut -d: -f1)"
  sl="$(grep -nF -- '--kind result' "$f" | sed -n 1p | cut -d: -f1)"
  order=no; [ -n "$gl" ] && [ "$gl" -lt "${sl:-0}" ] && [ "$gl" -lt "${fl:-0}" ] && order=yes
  eq "$s: the gate runs before the report and the close" yes "$order"
  has "$s: a refusal stops the flow" "exits 3: stop" "$(cat "$f")"
  has "$s: --rebirth reports with --no-gate" "--reporter --no-gate" "$(cat "$f")"
done

# SPL-8535: ksr_gate runs before li_gate and used to refuse a worker that
# pushed its review/ branch and sent READY, for want of an ACCEPTED (owner
# 67117faf). A READY that li_ready_pushed accepts now counts in its place.
# The dummy $W above is not a git repo; these cases need a clone+push fixture
# (the same shape as test-lane-issue.sh section Y) and no ACCEPTED planted.
git init -q --bare "$T_TMP/origin.git"
YW="$T_TMP/yw"
git init -q -b master "$YW"
yg() { git -C "$YW" -c user.name='FirstName LastName' -c user.email=dev@example.com "$@"; }
yg commit -q --allow-empty -m init
yg remote add origin "$T_TMP/origin.git"
yg push -q origin master 2>/dev/null
yg checkout -q -b review/m-920-ready-exit
echo y1 >"$YW/y1.txt"; yg add y1.txt && yg commit -q -m 'fix(orc, SPL-8535): the thing'
yg push -q origin review/m-920-ready-exit 2>/dev/null
YSHA="$(yg rev-parse HEAD)"
READY_BODY="READY SPL-8535 (review result: none).

- Branch: review/m-920-ready-exit, head ${YSHA:0:10}"
ready() {  # ID TO KIND BODY: one message in ID's outbox (to is real)
  N=$((N + 1))
  mkdir -p "$SPOOL_ROOT/$1/outbox"
  jq -n --arg id "$(printf 'd%07d-0000-4000-8000-000000000000' "$N")" \
    --arg ts "2026-12-19T03:00:00Z" --arg from "$1" --arg to "$2" --arg k "$3" --arg b "$4" \
    '{v: 1, msg_id: $id, ts: $ts, from: $from, to: $to, kind: $k, task_id: "t", body: $b, files: []}' \
    >"$SPOOL_ROOT/$1/outbox/r-$N.json"
}
gatew() {  # ID [SCRIPT] -> "rc|stderr" (the worker's worktree)
  local e rc script="${2:-$R}"
  e="$(SPOOL_AGENT_ID="$1" bash "$script" --gate "$YW" 2>&1 >/dev/null)"; rc=$?
  printf '%s|%s' "$rc" "$e"
}
CTL_KSR="$T_TMP/ctl-ksr/spawn-agents"
mkdir -p "$CTL_KSR"
cp -r "$T_FEAT/scripts" "$T_FEAT/lib" "$CTL_KSR/"
sed -i '/^[[:space:]]*li_ready_pushed /d' "$CTL_KSR/scripts/kill-your-self-report.sh"
check "control: the copy has no READY step" sh -c "! grep -qE '^[[:space:]]*li_ready_pushed ' '$CTL_KSR/scripts/kill-your-self-report.sh'"

life m-920 c-928
ready m-920 c-003@sat result "$READY_BODY"
g="$(gatew m-920)"
eq "K1 READY to the holder, branch sha on origin, tree clean, nothing unpushed, no ACCEPTED: runs" 0 "${g%%|*}"
has "K1 ... the line names READY" "exit gate: READY d" "$g"
has "K1 ... ts, branch and sha12" "at 2026-12-19T03:00:00Z on review/m-920-ready-exit@${YSHA:0:12}" "$g"
has "K1 ... no ACCEPTED needed (67117faf)" "no ACCEPTED needed (67117faf)" "$g"
g="$(gatew m-920 "$CTL_KSR/scripts/kill-your-self-report.sh")"
eq "K1 control (no READY step, as on origin/master before SPL-8535): refused" 3 "${g%%|*}"
has "K1 control ... missing ACCEPTED" "refused: no ACCEPTED" "$g"

life m-921 c-928
ready m-921 c-555 result "$READY_BODY"
eq "K2 READY to a peer that is neither a role seat nor the reporter: refused" 3 "$(gatew m-921 | cut -d'|' -f1)"

life m-922 c-928
ready m-922 c-003@sat note "$READY_BODY"
eq "K3 a READY sent as kind note, not result: refused" 3 "$(gatew m-922 | cut -d'|' -f1)"

life m-923 c-928
ready m-923 c-003@sat result "READY SPL-8535. Branch: review/m-920-no-such-branch, head ${YSHA:0:10}"
eq "K4 READY names a branch origin does not have: refused" 3 "$(gatew m-923 | cut -d'|' -f1)"

life m-924 c-928
ready m-924 c-003@sat result "$READY_BODY"
echo dirty >"$YW/y1.txt"
eq "K5 the same READY, a dirty tree: refused" 3 "$(gatew m-924 | cut -d'|' -f1)"
yg checkout -q -- y1.txt

life m-925 c-928
ready m-925 c-003@sat result "$READY_BODY"
echo y5 >"$YW/y5.txt"; yg add y5.txt && yg commit -q -m 'fix(orc, SPL-8535): more, not pushed'
eq "K6 the same READY, an unpushed commit on top: refused" 3 "$(gatew m-925 | cut -d'|' -f1)"
yg reset -q --hard "$YSHA"

life m-926 c-928
ready m-926 c-003@sat result "$READY_BODY"
msg m-926 2026-12-19T04:00:00Z c-928 msg "REJECT: not landed, send it again"
g="$(gatew m-926)"
eq "K7 REJECT newer than the READY, no ACCEPTED: refused" 3 "${g%%|*}"
has "K7 ... names the REJECT" "REJECT" "$g"
hasnt "K7 ... does not take the READY path" "no ACCEPTED needed" "$g"

# SPL-8241: read-only PASS R7 review lane exits clean once its reviewed sha
# lands on origin/master (or its review/ branch is deleted and Issue: landed),
# unless a newer REJECT / SEND-BACK exists.
git init -q --bare "$T_TMP/rev-origin.git"
git init -q "$T_TMP/rev-src"
git -C "$T_TMP/rev-src" checkout -q -b master
echo a >"$T_TMP/rev-src/f"
git -C "$T_TMP/rev-src" add f
git -C "$T_TMP/rev-src" -c user.name='FirstName LastName' -c user.email='dev@example.com' commit -q -m "feat(orc, SPL-77): landed change"
SHA_LANDED="$(git -C "$T_TMP/rev-src" rev-parse HEAD)"
git -C "$T_TMP/rev-src" remote add origin "$T_TMP/rev-origin.git"
git -C "$T_TMP/rev-src" push -q origin master 2>/dev/null
git -C "$T_TMP/rev-src" checkout -q -b review/c-975-p2
echo b >"$T_TMP/rev-src/f"
git -C "$T_TMP/rev-src" add f
git -C "$T_TMP/rev-src" -c user.name='FirstName LastName' -c user.email='dev@example.com' commit -q -m "feat(orc, SPL-77): unlanded branch"
SHA_UNLANDED="$(git -C "$T_TMP/rev-src" rev-parse HEAD)"
git -C "$T_TMP/rev-src" push -q origin review/c-975-p2 2>/dev/null
W_REV="$T_TMP/wt-rev"
# -b master: the bare origin's HEAD follows the runner's init.defaultBranch
# (main for some users), so a plain clone would check out the review branch.
git clone -q -b master "$T_TMP/rev-origin.git" "$W_REV" 2>/dev/null

rev_lane() {  # ID TS SHA [BRANCH]
  local id="$1" ts="$2" sha="$3" br="${4:-review/c-975-p2}"
  mkdir -p "$SPOOL_ROOT/$id/lifetime" "$SPOOL_ROOT/$id/outbox"
  printf '# Lane brief: R7 REVIEW of SPL-77\n\nIssue: SPL-77\nAuthor: c-975@box2\nBranch: %s\nRead-only: no commits, no pushes.\n' "$br" >"$SPOOL_ROOT/$id/lifetime/brief.md"
  printf 'SPL-77\n' >"$SPOOL_ROOT/$id/lifetime/origin-issue"
  jq -n --arg ts "$ts" --arg id "$id" --arg sha "$sha" \
    '{v: 1, msg_id: "a1111111-0000-4000-8000-000000000001", ts: $ts, from: $id, to: "c-003@sat", kind: "result", task_id: "dispatch-r7", body: ("review: " + $id + "@box1 agy PASS " + $sha + " ran: go test ./x | read: ok | log: " + $id + "@box1:/tmp/t.jsonl"), files: []}' \
    >"$SPOOL_ROOT/$id/outbox/$ts--pass.json"
}
gate_rev() {  # ID -> "rc|stderr"
  local e rc
  e="$(SPOOL_AGENT_ID="$1" bash "$R" --gate "$W_REV" 2>&1 >/dev/null)"; rc=$?
  printf '%s|%s' "$rc" "$e"
}

rev_lane a-901 2026-12-16T10:00:00Z "$SHA_LANDED"
g="$(gate_rev a-901)"
eq "SPL-8241: read-only PASS review whose sha is on origin/master exits 0 without ACCEPTED" 0 "${g%%|*}"
has "SPL-8241: gate explains landed PASS review" "read-only PASS review" "$g"
disc_out="$(SPOOL_AGENT_ID=a-901 bash "$R" "$W_REV" 2>/dev/null)"
has "SPL-8241: discovery skips tasks.md scan for read-only review lane" "(skipped: read-only review lane)" "$disc_out"

rev_lane a-902 2026-12-16T10:00:00Z "$SHA_UNLANDED" review/c-975-p2
g="$(gate_rev a-902)"
eq "SPL-8241 control: unlanded review sha with open review/ branch is still refused" 3 "${g%%|*}"

# Rebased/landed case: review branch deleted on origin and origin/master cites SPL-77
rev_lane a-903 2026-12-16T10:00:00Z "$SHA_UNLANDED" review/c-975-p2
git -C "$T_TMP/rev-src" push -q origin :review/c-975-p2 2>/dev/null
g="$(gate_rev a-903)"
eq "SPL-8241: deleted review/ branch with SPL-77 landed on origin/master exits 0" 0 "${g%%|*}"

# Newer REJECT still blocks even if reviewed sha landed; older REJECT superseded by newer PASS passes
msg a-901 2026-12-16T10:30:00Z c-001@sat reject "REJECT: missing test"
g="$(gate_rev a-901)"
eq "SPL-8241 control: REJECT newer than outbox PASS still blocks" 3 "${g%%|*}"
rev_lane a-904 2026-12-16T10:30:00Z "$SHA_LANDED"
msg a-904 2026-12-16T10:00:00Z c-001@sat reject "REJECT: missing test"
g="$(gate_rev a-904)"
eq "SPL-8241: outbox PASS newer than earlier REJECT passes once sha landed" 0 "${g%%|*}"

# SPL-8241 part B (bug 083f253b): an R7 seat whose brief says "ACCEPTED IN
# ADVANCE (owner order, SPL-8240)" exits once its one verdict line is in its
# outbox, PASS or FAIL, sent to another agent; no hand ACCEPTED (n=6 seats
# waited for one on 2026-12-17). A coding lane with the same line does not.
ADV='ACCEPTED IN ADVANCE (owner order, SPL-8240): this seat is used once. Once you have sent your one verdict line, you are done: run /exit-clean.'
adv_lane() {  # ID HEADING [EXTRA_BRIEF_LINE]
  mkdir -p "$SPOOL_ROOT/$1/lifetime" "$SPOOL_ROOT/$1/outbox"
  printf '%s\n\nIssue: SPL-78\nIssue-Role: shared\nAuthor: c-975@box2 (claude)\nBranch: review/c-975-p3\n\n%s\n%s\n' "$2" "$ADV" "${3:-}" >"$SPOOL_ROOT/$1/lifetime/brief.md"
  printf 'SPL-78\n' >"$SPOOL_ROOT/$1/lifetime/origin-issue"
}
verdict() {  # ID TS TO VERDICT SHA [ID_IN_LINE]
  jq -n --arg ts "$2" --arg from "$1" --arg to "$3" --arg body "review: ${6:-$1}@box1 claude $4 $5 ran: bash t.sh | read: ok | log: $1@box1:~/s.jsonl" \
    '{v: 1, msg_id: "a2222222-0000-4000-8000-000000000002", ts: $ts, from: $from, to: $to, kind: "result", task_id: "dispatch-r7b", body: $body, files: []}' \
    >"$SPOOL_ROOT/$1/outbox/$2--verdict.json"
}
SHA40=0123456789abcdef0123456789abcdef01234567

# (a) review seat + the line + its sent verdict: exits 0 (PASS and FAIL alike)
adv_lane c-911 '# Lane brief: R7 REVIEW r3 (claude seat) of SPL-78'
verdict c-911 2026-12-17T10:00:00Z c-003@sat PASS "$SHA40"
g="$(gate c-911)"
eq "B(a): ACCEPTED IN ADVANCE review seat with its PASS sent exits 0" 0 "${g%%|*}"
has "B(a): the line names the advance rule and the verdict" "ACCEPTED IN ADVANCE review seat sent its PASS 0123456789ab" "$g"
adv_lane c-912 '# Lane brief: R7 REVIEW r3 (claude seat) of SPL-78'
verdict c-912 2026-12-17T10:00:00Z c-003@sat FAIL "$SHA40"
g="$(gate c-912)"
eq "B(a): a FAIL verdict sent also exits 0" 0 "${g%%|*}"
has "B(a): the line names the FAIL" "sent its FAIL" "$g"

# (b) the same seat with no verdict sent: refused
adv_lane c-913 '# Lane brief: R7 REVIEW r3 (claude seat) of SPL-78'
g="$(gate c-913)"
eq "B(b): ACCEPTED IN ADVANCE seat with no verdict sent: refused" 3 "${g%%|*}"
has "B(b): the refusal names the missing ACCEPTED" "refused: no ACCEPTED" "$g"
adv_lane c-914 '# Lane brief: R7 REVIEW r3 (claude seat) of SPL-78'
verdict c-914 2026-12-17T10:00:00Z c-914 PASS "$SHA40"
eq "B(b): a verdict addressed to itself is not sent: refused" 3 "$(gate c-914 | cut -d'|' -f1)"
adv_lane c-915 '# Lane brief: R7 REVIEW r3 (claude seat) of SPL-78'
verdict c-915 2026-12-17T10:00:00Z c-003@sat PASS "$SHA40" c-999
eq "B(b): a relayed verdict naming another reviewer id: refused" 3 "$(gate c-915 | cut -d'|' -f1)"
adv_lane c-916 '# Lane brief: R7 REVIEW r3 (claude seat) of SPL-78'
verdict c-916 2026-12-17T10:00:00Z c-003@sat PASS 0123456
eq "B(b): a short sha is no verdict line: refused" 3 "$(gate c-916 | cut -d'|' -f1)"
adv_lane c-917 '# Lane brief: R7 REVIEW r3 (claude seat) of SPL-78'
verdict c-917 2026-12-17T10:00:00Z c-003@sat PASS "$SHA40"
msg c-917 2026-12-17T10:30:00Z c-001@sat reject "REJECT: the verdict line has no log"
eq "B(b): a holder REJECT newer than the verdict: refused" 3 "$(gate c-917 | cut -d'|' -f1)"

# (c) a coding lane whose brief carries the line (quoted or at line start) but
# no ACCEPTED: refused, whatever it sent
mkdir -p "$SPOOL_ROOT/c-918/lifetime" "$SPOOL_ROOT/c-918/outbox"
printf '# Lane brief: fix the exit gate\n\nIssue: SPL-78\n\n%s\nEvery R7 seat brief says "%s"\n' "$ADV" "$ADV" >"$SPOOL_ROOT/c-918/lifetime/brief.md"
printf 'SPL-78\n' >"$SPOOL_ROOT/c-918/lifetime/origin-issue"
verdict c-918 2026-12-17T10:00:00Z c-003@sat PASS "$SHA40"
g="$(gate c-918)"
eq "B(c): a coding lane with the line and a verdict-shaped result but no ACCEPTED: refused" 3 "${g%%|*}"
has "B(c): the refusal names the missing ACCEPTED" "refused: no ACCEPTED" "$g"
# a review seat whose brief only quotes the words mid-line has no advance line
mkdir -p "$SPOOL_ROOT/c-919/lifetime" "$SPOOL_ROOT/c-919/outbox"
printf '# Lane brief: R7 REVIEW of SPL-78\n\nIssue: SPL-78\nAuthor: c-975@box2\n\nThe seats say "%s"\n' "$ADV" >"$SPOOL_ROOT/c-919/lifetime/brief.md"
printf 'SPL-78\n' >"$SPOOL_ROOT/c-919/lifetime/origin-issue"
verdict c-919 2026-12-17T10:00:00Z c-003@sat PASS "$SHA40"
eq "B(c): the words quoted mid-line are no advance line: refused" 3 "$(gate c-919 | cut -d'|' -f1)"
# (d) SPL-9102: the words after a sentence end mid-line count too (a-997 and
# c-009 idled after their verdict on 2026-12-22); a negation or a quote of
# them does not. The line-start form is (a) above.
mid_lane() {  # ID BRIEF_LINE -> "rc|stderr" of a review seat with its PASS sent
  ADV="$2" adv_lane "$1" '# Lane brief: R7 REVIEW r4 (claude seat) of SPL-78'
  verdict "$1" 2026-12-17T10:00:00Z c-003@sat PASS "$SHA40"
  gate "$1"
}
g="$(mid_lane c-920 'Send the verdict to the dispatch lease holder. ACCEPTED IN ADVANCE: then /exit-clean.')"
eq "B(d): the words after a full stop mid-line exit 0" 0 "${g%%|*}"
has "B(d): the line names the advance rule and the verdict" "ACCEPTED IN ADVANCE review seat sent its PASS 0123456789ab" "$g"
g="$(mid_lane c-921 'Then exit (/exit-clean); **accepted in advance**.')"
eq "B(d): after a semicolon, bold and lower case, exit 0" 0 "${g%%|*}"
g="$(mid_lane c-922 'Send the verdict. This seat is not ACCEPTED IN ADVANCE: wait for the holder.')"
eq "B(d): a negation mid-line is no advance line: refused" 3 "${g%%|*}"
g="$(mid_lane c-923 'Stay idle after the verdict. `ACCEPTED IN ADVANCE` is for other seats, this one waits.')"
eq "B(d): the words in backticks after a full stop are no advance line: refused" 3 "${g%%|*}"
# (e) SPL-9102 review round 1, W1: text that only talks about the words is no
# grant: a ":" before them, or a sentence end inside an open quote
no_grant() {  # ID WHAT BRIEF_LINE
  g="$(mid_lane "$1" "$3")"
  eq "B(e): $2 is no advance line: refused" 3 "${g%%|*}"
}
no_grant c-924 'a "never write:" rule' 'never write: ACCEPTED IN ADVANCE'
no_grant c-925 'a "Rule:" line' 'Rule: ACCEPTED IN ADVANCE means x'
no_grant c-926 'a sentence end inside double quotes' 'He wrote "Done. ACCEPTED IN ADVANCE"'
no_grant c-927 'a sentence end inside backticks' 'The seats say `Send it. ACCEPTED IN ADVANCE: exit.` in their brief.'
no_grant c-928 'a sentence end inside single quotes' "He wrote 'Don't wait. ACCEPTED IN ADVANCE' there."
no_grant c-929 'a sentence end inside curly quotes' 'He wrote “Done. ACCEPTED IN ADVANCE” there.'
no_grant c-930 'a quote opened on the line before' $'He wrote "All is\nDone. ACCEPTED IN ADVANCE" there.'
# closed quotes, an apostrophe and an unclosed quote in an earlier list item
# do not hide a real grant
g="$(mid_lane c-931 $'- a stray " here\n- Don\'t fix it; say what "fixed" means and run `x`. ACCEPTED IN ADVANCE: then /exit-clean.')"
eq "B(e): a grant after closed quotes and an apostrophe exits 0" 0 "${g%%|*}"
# (f) SPL-9267: the words in brackets, or after a colon, right behind an exit
# instruction are a grant: "Then /exit-clean at once (ACCEPTED IN ADVANCE)."
# (c-117 idled on it, 2026-12-23). Each accepted form is one real briefs use.
n=940
grant() {  # WHAT BRIEF_LINE
  n=$((n + 1)); g="$(mid_lane "c-$n" "$2")"
  eq "B(f): $1 exits 0" 0 "${g%%|*}"
}
no_bracket() {  # WHAT BRIEF_LINE
  n=$((n + 1)); g="$(mid_lane "c-$n" "$2")"
  eq "B(f): $1: refused" 3 "${g%%|*}"
}
grant 'the bracket form of c-117' 'Send it, kind result. Then /exit-clean at once (ACCEPTED IN ADVANCE).'
grant 'the bracket form after a comma' "Result with the script's output, then /exit-clean at once (ACCEPTED IN ADVANCE)."
grant 'the bracket form with a "once sent" tail' 'The author has exited. Then exit (ACCEPTED IN ADVANCE once the verdict is sent).'
grant 'the bracket form with a colon tail' 'It releases the lander. Then exit (ACCEPTED IN ADVANCE: /exit-clean right after the verdict).'
grant 'the bracket form at a line start, bold, command in backticks' 'Then run `/exit-clean` (**ACCEPTED IN ADVANCE**).'
grant 'the words after "exit-clean at once:"' 'Check the line. Then /exit-clean at once: ACCEPTED IN ADVANCE for this seat.'
no_bracket 'a negated exit' 'Send the verdict. Do not exit (ACCEPTED IN ADVANCE).'
no_bracket 'a negation earlier in the sentence' 'Never send the verdict, then exit (ACCEPTED IN ADVANCE).'
no_bracket 'a negation on the line before' $'Send the verdict, but do not\nexit (ACCEPTED IN ADVANCE).'
no_bracket 'a condition' 'If the holder agrees, then exit (ACCEPTED IN ADVANCE).'
no_bracket 'the negated words in brackets' 'Send the verdict. Then exit (not ACCEPTED IN ADVANCE).'
no_bracket 'a negating tail' 'Send the verdict. Then exit (ACCEPTED IN ADVANCE: not for this seat).'
no_bracket 'a tail with another condition' 'Send the verdict. Then exit (ACCEPTED IN ADVANCE once the holder says so).'
no_bracket 'brackets behind no exit instruction' 'The gate takes the words (ACCEPTED IN ADVANCE) at a line start.'
no_bracket 'a discussion of the form' 'Its brief says then exit (ACCEPTED IN ADVANCE) and the gate refuses.'
no_bracket 'the bracket form in quotes' 'Its brief says "Send it. Then exit (ACCEPTED IN ADVANCE)"; the gate refuses.'
no_bracket 'the bracket form in backticks' 'Briefs carry `Send it. Then exit (ACCEPTED IN ADVANCE).` at the end.'
# the same instruction frees neither a coding lane nor a seat with no verdict
BR='Send it, kind result. Then /exit-clean at once (ACCEPTED IN ADVANCE).'
ADV="$BR" adv_lane c-938 '# Lane brief: fix the exit gate'
sed -i '/^Issue-Role:/d; /^Author:/d' "$SPOOL_ROOT/c-938/lifetime/brief.md"
verdict c-938 2026-12-17T10:00:00Z c-003@sat PASS "$SHA40"
eq "B(f): a coding lane with the bracket form: refused" 3 "$(gate c-938 | cut -d'|' -f1)"
ADV="$BR" adv_lane c-939 '# Lane brief: R7 REVIEW r4 (claude seat) of SPL-78'
eq "B(f): the bracket form with no verdict sent: refused" 3 "$(gate c-939 | cut -d'|' -f1)"
t_done
