#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_archived_seats_free (SPL-3983; owner HUM-10, 2026-10-27:
# "the discusoin has been archieved -> the agents should be killed / freed").
# Hermetic: the hub read (LANE_HUB_CMD), the tmux read (LANE_PANES_CMD), the
# close+retire (ARCHIVED_SEATS_CLOSE_CMD), the issue end and the sender are
# stubs that log; the registry and the briefs live in a temp spool root; the
# worktrees are throwaway git repos. The hub answers only archived lanes, so a
# lane on a live topic is absent from it; c-706 is the lane row that names
# the archived topic while its brief binds it to another one.
#   c-701 seat, `Task: dispatch-<topic8>`, issue open    -> freed, issue on hold
#   c-720 `Ask-Topic:` line, the topic only in prose     -> freed (SPL-4955)
#   c-721 bound by `Discussion:`                         -> freed (SPL-4955)
#   c-722 bound, seated on 2 workspaces' desks           -> skipped (SPL-4955)
#   c-723 bound, seated on another desk box              -> skipped (SPL-4955)
#   c-725 bound, brief heading "standing seat"           -> skipped (SPL-4955)
#   c-724 bound, one desk dir on this box's own desk     -> freed: the red control of c-722/c-723
#   c-708 lane, `Topic: prd t1 <uuid>`, clean worktree  -> freed, no issue
#   c-702 lane on a live topic (not in the hub answer)  -> untouched
#   c-703 bound, uncommitted file the scan refuses      -> kept, "1 changed"
#   c-710 bound, a commit on no remote branch           -> saved to wip/, freed (SPL-9613)
#   c-001 role seat                                     -> skipped, never closed
#   c-705 names the topic in prose only                 -> skipped (SPL-4092)
#   c-706 `Task:` line names another topic              -> skipped (SPL-4092)
#   c-709 brief written after the archive               -> kept
#   c-707 lane row live, no window here                 -> skipped silently
#   c-750 bound, archived 29 s ago (settle 30 s)        -> skipped, not freed (SPL-5324, SPL-9614)
# A skipped lane is neither freed nor named in the blocker: the hub row names
# its topic only because the spawn stores the first topic a brief mentions
# (SPL-4092: n=3 blockers in 1.5 h, each answered "leave"). It is only a
# `skip` line of the run's own output. Then: a second run frees nothing and
# sends no second blocker; a new kept lane sends it again; a dry run calls
# nothing. RED CONTROL: without the action file every case fails
# (`do_spl_archived_seats_free: command not found`). SPL-4955, without the desk
# check c-722 and c-723 are closed, without the heading check c-725; without the Ask-Topic read c-720 is skipped.
# SPL-5324: without the settle check (case 8) c-750, archived 29 s ago, is freed.
# SPL-9614, RED CONTROL on 1e7563a49: c-751, archived 31 s ago, waits 10 min (8b);
# without the stamp check a lane with no archive stamp is freed (8f).
# SPL-6971 (case 9): a lane started after the archive that the GC reported
# done and idle, with no post and no heartbeat since, is freed (c-760); posted
# since (c-761) or heartbeat moved since (c-762) -> kept. RED CONTROL: without
# the GC read c-760 is kept. R7 W1/N1: a stamp older than the brief (an earlier
# lane of the id, c-763) or a message since (c-764) -> kept; RED CONTROL: without
# the brief check c-763 is freed, without the message check c-764. Case 10: a keep 24 h or more is asked about again
# once a day per lane, not per run. RED CONTROL: without the re-ask 10c sends none.
# SPL-7970 (case 15): a lane mid-rotation is a skip line. RED CONTROL: on
# origin/master 15a, 15b and 15e read `free`. Case 16: the close mark
# lane-rotate/closed.<id>. RED CONTROL: on 521795aeb6 16a and 16b fail.
# SPL-8069 (case 18): a lane about to be freed whose open issue links a live
# discussion other than the archived one is a skip line; a read that fails
# frees nothing (WARN); done, diss or archived issues and a shared issue still
# linked to the archived topic free it. RED CONTROL: on origin/master
# ddb3dc2a39 18a, 18b, 18d, 18g and 18h fail (the lanes are freed), 18k (no read).
# SPL-10288 (case 19): the cost, counted in processes: a run loads only the run
# files of IN_ORC_RUN and none it needs is missing. CONTROL: every run file (RED).
# SPL-10393 (case 20): the action loads the role seat check itself, and frees
# nothing without it. RED CONTROL: on origin/master 20a and 20c close c-001.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# Only the run files the action reaches, in every in_orc shell: all of them cost
# about 1 s per shell (SPL-10288). IN_ORC_RUN="" = every run file. A function
# none of them has is written to $MISSING (case 19). spl-desk-check-mutes sources
# spool-env.inc.sh at load (spl_is_role_seat), as many run files do under ./run.
export IN_ORC_RUN="spl-archived-seats-free spl-lane-map spl-archived-queue-park spl-desk-check-mutes" MISSING="$T/missing"
command_not_found_handle() { [[ "$1" != @(_spl|spl|spool|do|li|wr)_* ]] || echo "$1" >>"$MISSING"; return 127; }
export -f command_not_found_handle

SP="$T/spool"
LOG="$T/calls.log"
ARCH="aaaaaaaa-0000-4000-8000-000000000001"
AT="$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)"
mkdir -p "$SP" "$T/bin"
: >"$LOG"

# brief <id> <text>: the lane's lifetime brief, written a day before the archive.
brief() {
  mkdir -p "$SP/$1/lifetime"
  printf '%s\n' "$2" >"$SP/$1/lifetime/brief.md"
  touch -d '-1 day' "$SP/$1/lifetime/brief.md"
}
# wt <id>: a linked worktree of a repo with a bare origin, its branch pushed.
git init -q --bare -b master "$T/origin.git"
git clone -q "$T/origin.git" "$T/repo" 2>/dev/null
gr() { git -C "$1" -c user.name=t -c user.email=t@example.com "${@:2}"; }
: >"$T/repo/.gitleaks.toml" # do_sec_scan refuses a tree without its config
gr "$T/repo" add .gitleaks.toml && gr "$T/repo" commit -q -m base && gr "$T/repo" push -q origin HEAD:master
wt() {
  gr "$T/repo" worktree add -q -b "$1-br" "$T/wt/$1" master
  gr "$T/wt/$1" push -q origin "$1-br"
}

brief c-701 $'# Seat brief\n\nTask: dispatch-aaaaaaaa\nKind: secret'
echo SPL-9001 >"$SP/c-701/lifetime/issue"
brief c-708 $'# Lane brief\n\nTopic: prd t1 '"$ARCH"
wt c-708
brief c-702 $'# Lane brief\n\nTask: dispatch-bbbbbbbb'
brief c-703 $'# Lane\n\nTask: dispatch-aaaaaaaa'
wt c-703 && echo PLANTED-SECRET >"$T/wt/c-703/wip.txt"
brief c-710 $'# Lane\n\nTask: dispatch-aaaaaaaa'
wt c-710 && gr "$T/wt/c-710" commit -q --allow-empty -m "not pushed"
brief c-001 $'# Orchestrator\n\nTask: dispatch-aaaaaaaa'
brief c-705 $'# Lane brief\n\nThe case: the seats of task dispatch-aaaaaaaa kept running.'
brief c-706 $'# Lane\n\nTask: dispatch-cccccccc'
brief c-709 $'# Lane\n\nTask: dispatch-aaaaaaaa'
touch "$SP/c-709/lifetime/brief.md"
brief c-707 $'Task: dispatch-aaaaaaaa'

brief c-720 $'# Lane\n\nThe owner decided (t1 topic aaaaaaaa, msg 1).\n\nAsk-Topic: '"$ARCH"
brief c-721 $'# Lane\n\nDiscussion: '"$ARCH"
brief c-722 $'# Seat\n\nTask: dispatch-aaaaaaaa'
brief c-723 $'# Seat\n\nTask: dispatch-aaaaaaaa'
brief c-724 $'# Lane\n\nTask: dispatch-aaaaaaaa'
brief c-725 $'# Seat brief: a workspace, channel #alerts - answer the posts there (standing seat, runs here)\n\nTask: dispatch-aaaaaaaa'

{
  for id in c-701 c-702 c-705 c-706 c-709 c-707 c-001 c-720 c-721 c-722 c-723 c-724 c-725; do printf '%s\tclaude\t%%1\t/opt\t20261026T000000Z\n' "$id"; done
  for id in c-703 c-708 c-710; do printf '%s\tclaude\t%%1\t%s\t20261026T000000Z\n' "$id" "$T/wt/$id"; done
} >"$SP/registry.tsv"

# The hub answers the archived lanes of box-a; c-702's live topic is absent.
printf '%s\n' c-701 c-708 c-703 c-710 c-001 c-705 c-706 c-709 c-707 c-720 c-721 c-722 c-723 c-724 c-725 >"$T/archived.ids"
printf '%s\n' c-701 c-702 c-708 c-703 c-710 c-001 c-705 c-706 c-709 c-720 c-721 c-722 c-723 c-724 c-725 >"$T/windows"
cat >"$T/bin/hub" <<EOF
#!/usr/bin/env bash
echo "hub \$*" >>"$LOG"
jq -R -s -c --arg t "$ARCH" --arg at "$AT" '{fleet: "main", lanes: [split("\n")[] | select(length > 0)
  | {agent_id: ., agent_box: "box-a", topic: \$t, state: "live", topic_archived_at: \$at}]}' "$T/archived.ids"
EOF
cat >"$T/bin/panes" <<EOF
#!/usr/bin/env bash
sed 's/^/0 /' "$T/windows"
EOF
# the close+retire: its window gone, its lane row done (out of the hub answer)
cat >"$T/bin/close" <<EOF
#!/usr/bin/env bash
echo "close \$*" >>"$LOG"
exec 7>>"$T/close.lock"; flock 7   # the lanes of one run are closed side by side
grep -vx "\$2" "$T/windows" >"$T/w.tmp"; mv "$T/w.tmp" "$T/windows"
grep -vx "\$2" "$T/archived.ids" >"$T/a.tmp"; mv "$T/a.tmp" "$T/archived.ids"
EOF
cat >"$T/bin/issue" <<EOF
#!/usr/bin/env bash
echo "issue \$AGENT_ID \$LANE_ISSUE_OP \$LANE_ISSUE_STATUS \$LANE_ISSUE_REASON" >>"$LOG"
EOF
# the sender: one log line without the body, the body kept in last-body
cat >"$T/bin/send" <<EOF
#!/usr/bin/env bash
a=(); while [ \$# -gt 0 ]; do case "\$1" in --body) printf '%s\\n' "\$2" >"$T/last-body"; shift 2 ;; *) a+=("\$1"); shift ;; esac; done
echo "send \${a[*]}" >>"$LOG"
EOF
# the desks: c-722 on two workspaces, c-723 on a responder box, c-724 one plain dir
cat >"$T/bin/desks" <<EOF
#!/usr/bin/env bash
case "\$1" in
  c-722) printf 't1/box-a\\nws2/box-a\\n' ;;
  c-723) echo t1/box-rsp ;;
  c-724) echo t1/box-a ;;
esac
EOF
# gitleaks: do_sec_scan's control finds a leak; a scan finds PLANTED-SECRET in its range
cat >"$T/bin/gitleaks" <<'EOS'
#!/usr/bin/env bash
[ "$SEC_SCAN_PHASE" = control ] && { echo "leaks found: 1"; exit 1; }
while [ $# -gt 0 ]; do case "$1" in --source) d="$2"; shift ;; --log-opts=*) o="${1#*=}" ;; esac; shift; done
! git -C "$d" log -p $o | grep -c PLANTED-SECRET >/dev/null || { echo "leaks found: 1"; exit 1; }
EOS
# the issue read (li_hub_read): $T/iss/<key> when there is one, else an open
# issue linked to the archived topic alone
mkdir -p "$T/iss"
cat >"$T/bin/istatus" <<EOF
#!/usr/bin/env bash
echo "istatus \$1 \${ISSUE_STATUS_LINKS:-}" >>"$LOG"
[ -f "$T/iss/\$1" ] && exec cat "$T/iss/\$1"
printf 'issue-status\\t%s\\twip\\nissue-links\\t%s\\t1\\nissue-link\\t%s\\t%s\\tarchived\\n' "\$1" "\$1" "\$1" "$ARCH"
EOF
chmod +x "$T/bin/"*
wipref() { git --git-dir="$T/origin.git" rev-parse -q --verify "refs/heads/wip/$1"; }

run() {
  SNIPPET="${SNIPPET:-do_spl_archived_seats_free}" in_orc SPOOL_ROOT="$SP" LANE_FLEET=main LANE_BOX=box-a \
    LANE_HUB_CMD="$T/bin/hub" LANE_PANES_CMD="$T/bin/panes" ARCHIVED_SEATS_CLOSE_CMD="$T/bin/close" \
    ARCHIVED_SEATS_DESKS_CMD="$T/bin/desks" ARCHIVED_SEATS_ISSUE_CMD="$T/bin/issue" ARCHIVED_SEATS_SEND="$T/bin/send" ARCHIVED_SEATS_FROM=c-001 \
    ARCHIVED_SEATS_STATE_DIR="$T/state" ARCHIVED_SEATS_SAVE_USER="$(id -un)" LI_HUB_STATUS_CMD="$T/bin/istatus" \
    ARCHIVED_PARK_FLEET_TENANT=t1 ARCHIVED_PARK_FLEET_PREFIX=SPL SEC_SCAN_GITLEAKS_BIN="$T/bin/gitleaks" "$@" 2>&1
}
closed() { grep -c "^close --agent $1 --retire$" "$LOG"; }
blocker() { grep '^send ' "$LOG" | tail -1; cat "$T/last-body" 2>/dev/null; }

# 1. a dry run reads the hub, prints its plan, and calls nothing
out="$(run DRY_RUN=1)"; rc=$?
if [[ $rc -eq 0 && "$out" == *"WOULD free c-701"* && "$out" == *"WOULD send the orchestrator"* ]] &&
  ! grep -qE '^(close|issue|send) ' "$LOG"; then pass "1 dry run: the plan printed, nothing closed, ended or sent"
else fail "1 dry run (rc $rc): $out // $(cat "$LOG")"; fi
grep -q '^hub lane --fleet main --archived --box box-a$' "$LOG" && pass "1b the hub read is lane --archived --box box-a" ||
  fail "1b the hub read: $(grep '^hub' "$LOG")"
# skipped <out> <case>: the role seat and the unbound lanes are skip lines of
# the output, never KEEP lines and never in the blocker the run prints.
skipped() {
  local id
  for id in c-001 c-705 c-706; do
    if grep -qE "INFO $id: " <<<"$1" && ! grep -qE "KEEP $id |- $id," <<<"$1"; then pass "$2 $id is a skip line only"
    else fail "$2 $id not a skip line only: $(grep -- "$id" <<<"$1")"; fi
  done
}
skipped "$out" "1c dry run:"

# 2. the live run
out="$(run DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && pass "2 rc 0" || fail "2 rc $rc: $out"
skipped "$out" "2i live run:"
[[ "$(closed c-701)" == 1 ]] && pass "2a archived topic, Task: line -> c-701 freed" || fail "2a c-701 closed $(closed c-701)x: $out"
grep -q '^issue c-701 end onhold discussion archived by the owner' "$LOG" && pass "2b c-701's open issue on hold with the reason, never diss (SPL-4955)" ||
  fail "2b issue end: $(grep '^issue' "$LOG")"
[[ "$(closed c-708)" == 1 ]] && ! grep -q '^issue c-708' "$LOG" && pass "2c Topic: line, clean pushed worktree -> c-708 freed, no issue to end" ||
  fail "2c c-708: $(closed c-708) // $(grep c-708 "$LOG")"
for id in c-720 c-721 c-724; do
  [[ "$(closed "$id")" == 1 ]] && pass "2c2 $id bound and no workspace seat -> freed" || fail "2c2 $id closed $(closed "$id")x: $out"
done
for id in c-722 c-723 c-725; do
  if [[ "$(closed "$id")" == 0 ]] && grep -qE "INFO $id: (it answers a whole workspace|its brief makes it a standing seat)" <<<"$out"; then pass "2c3 $id a whole-workspace seat: a skip line, not closed"
  else fail "2c3 $id closed $(closed "$id")x: $(grep -- "$id" <<<"$out")"; fi
done
[[ "$(closed c-702)" == 0 ]] && pass "2d a live topic -> c-702 untouched" || fail "2d c-702 closed"
for id in c-703 c-001 c-705 c-706 c-709 c-707; do
  [[ "$(closed "$id")" == 0 ]] || fail "2e $id was closed"
done
[[ -d "$T/wt/c-703" && -f "$T/wt/c-703/wip.txt" ]] && pass "2e no kept lane closed; the dirty worktree is kept" || fail "2e worktree gone"
b="$(blocker)"
if [[ "$(grep -c '^send ' "$LOG")" == 1 && "$b" == *"--to orchestrator --kind blocker --task archived-seats-free"* ]]; then
  pass "2f one blocker to the orchestrator"
else fail "2f sends: $(grep '^send' "$LOG")"; fi
declare -A want=(
  [c-703]="1 changed, 0 unpushed; not saved: the secret scan found something" [c-709]="written after the archive")
for id in "${!want[@]}"; do
  if grep -q -- "- $id, topic $ARCH: .*${want[$id]}" <<<"$b"; then pass "2g blocker names $id: ${want[$id]}"
  else fail "2g blocker lacks $id (${want[$id]}): $b"; fi
done
named=""
for id in c-707 c-701 c-708 c-702 c-001 c-705 c-706 c-722 c-723 c-725; do grep -q -- "- $id," <<<"$b" && named+=" $id"; done
[[ -z "$named" && "$b" == *"- c-703,"* ]] && pass "2h the blocker names no freed, live-topic, absent, role or unbound lane" ||
  fail "2h blocker names:${named:- (no blocker)}"

# 3. a second run frees nothing more and sends no second blocker
n_close="$(grep -c '^close ' "$LOG")" n_send="$(grep -c '^send ' "$LOG")"
out="$(run DRY_RUN=0)"; rc=$?
if [[ $rc -eq 0 && "$(grep -c '^close ' "$LOG")" == "$n_close" && "$(grep -c '^send ' "$LOG")" == "$n_send" ]]; then
  pass "3 second run: nothing more freed, no second blocker"
else fail "3 second run (rc $rc): $out"; fi

# 4. a new unbound lane sends no blocker; a new kept lane sends it again
echo c-712 >>"$T/archived.ids" && echo c-712 >>"$T/windows"
brief c-712 $'# Lane\n\nNo binding here, only dispatch-aaaaaaaa in passing.'
out="$(run DRY_RUN=0)"
[[ "$(grep -c '^send ' "$LOG")" == "$n_send" && "$(closed c-712)" == 0 && "$out" == *"INFO c-712: "* ]] &&
  pass "4a a new unbound lane: a skip line, no blocker, not freed" || fail "4a c-712: $out"
echo c-711 >>"$T/archived.ids" && echo c-711 >>"$T/windows"
brief c-711 $'# Lane\n\nTask: dispatch-aaaaaaaa'
wt c-711 && echo PLANTED-SECRET >"$T/wt/c-711/wip.txt"
printf 'c-711\tclaude\t%%1\t%s\t20261026T000000Z\n' "$T/wt/c-711" >>"$SP/registry.tsv"
out="$(run DRY_RUN=0)"
[[ "$(grep -c '^send ' "$LOG")" == $((n_send + 1)) && "$(blocker)" == *"- c-711,"* && "$(blocker)" != *"- c-712,"* ]] &&
  pass "4b a new kept lane sends the blocker again" || fail "4b resend: $out"

# 5. the hub read fails -> rc 1, nothing freed
n_close="$(grep -c '^close ' "$LOG")"
out="$(run DRY_RUN=0 LANE_HUB_CMD=false)"; rc=$?
[[ $rc -eq 1 && "$(grep -c '^close ' "$LOG")" == "$n_close" && "$out" == *FATAL* ]] &&
  pass "5 a failed hub read frees nothing, rc 1" || fail "5 hub down (rc $rc): $out"

# 6. a workspace seat whose desks are only under another user's 0700 root: the
# real desk walk, no desks stub. RED CONTROL: without spl_archived_seat_desks_closed
# 6a frees it.
mkdir -p "$T/closed/desk/w1/box-a/spool/c-730" "$T/closed/desk/w2/box-a/spool/c-730"
chmod 000 "$T/closed/desk"
cat >"$T/bin/as" <<EOF
#!/usr/bin/env bash
shift; [[ "\$1" == "--" ]] && shift
chmod 755 "$T/closed/desk"; "\$@"; rc=\$?; chmod 000 "$T/closed/desk"; exit \$rc
EOF
chmod +x "$T/bin/as"
echo c-730 >>"$T/archived.ids" && echo c-730 >>"$T/windows"
brief c-730 $'# Lane\n\nAsk-Topic: aaaaaaaa'
real_walk() {
  SNIPPET="spl_desk_roots() { printf '%s\t%s\n' \"\$(id -un)\" \"\$SPL_STATE_DIR\"; printf 'desk-u\t%s\n' '$T/closed'; }; do_spl_archived_seats_free" run ARCHIVED_SEATS_DESKS_CMD= "$@"
}
out="$(real_walk SPL_DESK_AS_CMD="$T/bin/as" DRY_RUN=0)"
[[ "$(closed c-730)" == 0 && "$out" == *"c-730: it answers a whole workspace (w1/box-a w2/box-a)"* ]] &&
  pass "6a a seat on 2 workspaces under another user's closed root is not freed" || fail "6a: $out"
out="$(real_walk SPL_DESK_AS_CMD=false DRY_RUN=1)"
[[ "$out" == *"WARN c-730: cannot read desk-u's desks"* && "$out" == *"WOULD free c-730"* ]] &&
  pass "6b CONTROL: a root it cannot read warns, and the guard alone would not hold" || fail "6b: $out"
chmod 755 "$T/closed/desk"

# 7. SPL-5266: a binding line whose value starts with `none` (any case, optional
# markdown bold) binds to NO topic, even when it quotes a topic8 later in the
# line ("Topic: none live (owner topic 476aff8f archived 11-05)" raised two
# blockers). RED CONTROL: without the none check 7a binds aaaaaaaa, and c-740
# (dirty worktree) is KEPT and named in a blocker.
bind() { SNIPPET="spl_archived_seat_binding $(printf '%q' "$1")" run; }
for l in 'Topic: none live (owner topic aaaaaaaa archived 11-05)' \
  '**Topic:** None, the owner topic aaaaaaaa is archived' 'Task: NONE (dispatch-aaaaaaaa archived)' \
  "Ask-Topic: none (was $ARCH)" 'Topic: none'; do
  b="$(bind "$l")"
  [[ -z "$b" ]] && pass "7a '$l' binds no topic" || fail "7a '$l' binds '$b'"
done
declare -A ctl=(
  ["Topic: $ARCH"]="$ARCH" ["Topic: [prd t1] $ARCH"]="$ARCH" ['Task: dispatch-aaaaaaaa']=aaaaaaaa
  ["Ask-Topic: $ARCH"]="$ARCH" ['**Topic:** aaaaaaaa']=aaaaaaaa ['Topic: nonesuch aaaaaaaa']=aaaaaaaa)
for l in "${!ctl[@]}"; do
  b="$(bind "$l")"
  [[ "$b" == "${ctl[$l]}" ]] && pass "7b CONTROL '$l' still binds ${ctl[$l]}" || fail "7b '$l' binds '$b'"
done
# 7d. SPL-5273: the same for a value that starts with `n/a`, `na` or `no topic`
# ("Topic: n/a (was <t8>)", "Topic: no topic, <t8> archived"). RED CONTROL: on
# dd8324929 each one that quotes a topic binds it. A value with "no" or "na"
# inside a word keeps today's result (a hyphen-joined `notes-<t8>` binds none, as before).
for l in 'Topic: n/a (was aaaaaaaa)' 'Topic: N/A, owner topic aaaaaaaa archived' "**Topic:** na (was $ARCH)" \
  'Topic: no topic, aaaaaaaa archived' '**Discussion:** No Topic (aaaaaaaa archived)' "Ask-Topic: NA $ARCH" \
  'Topic: n/a' 'Topic: no topic'; do
  b="$(bind "$l")"
  [[ -z "$b" ]] && pass "7d '$l' binds no topic" || fail "7d '$l' binds '$b'"
done
declare -A ctl2=(
  ['Topic: nominal 1234abcd']=1234abcd ['Topic: notes-aaaaaaaa']='' ['Topic: notes aaaaaaaa']=aaaaaaaa ['Topic: name aaaaaaaa']=aaaaaaaa
  ['Topic: no-topic-aaaaaaaa']='' ['Topic: nobody aaaaaaaa']=aaaaaaaa ['Topic: nature aaaaaaaa']=aaaaaaaa)
for l in "${!ctl2[@]}"; do
  b="$(bind "$l")"
  [[ "$b" == "${ctl2[$l]}" ]] && pass "7e CONTROL '$l' still binds ${ctl2[$l]}" || fail "7e '$l' binds '$b'"
done
echo c-740 >>"$T/archived.ids" && echo c-740 >>"$T/windows"
brief c-740 $'# Lane\n\nTopic: none live (owner topic aaaaaaaa archived 11-05), report to the dispatch holder'
wt c-740 && echo wip >"$T/wt/c-740/wip.txt"
printf 'c-740\tclaude\t%%1\t%s\t20261026T000000Z\n' "$T/wt/c-740" >>"$SP/registry.tsv"
n_send="$(grep -c '^send ' "$LOG")"
out="$(run DRY_RUN=0)"
if [[ "$(closed c-740)" == 0 && "$(grep -c '^send ' "$LOG")" == "$n_send" ]] && grep -q "INFO c-740: " <<<"$out" &&
  ! grep -qE "KEEP c-740 |- c-740," <<<"$out"; then pass "7c a 'Topic: none ...' lane: a skip line, neither freed nor in a blocker"
else fail "7c c-740: closed $(closed c-740)x, sends $(grep -c '^send ' "$LOG") (was $n_send): $(grep -- c-740 <<<"$out")"; fi

# 8. SPL-5324, SPL-9614: an archive frees a lane only once it has held
# ARCHIVED_SEATS_SETTLE_SEC seconds (default 30): on 2026-11-10 a topic was
# archived and put back 23 s later. The clock is ARCHIVED_SEATS_NOW: c-750's
# topic was archived 29 s before it, c-751's 31 s; both are bound and clean.
# RED CONTROL: without the settle check 8a frees c-750.
for id in c-750 c-751 c-754; do brief "$id" $'# Lane\n\nTask: dispatch-aaaaaaaa' && echo "$id" >>"$T/windows"; done
N8="$(date +%s)"
# hub8: `<id> <archived_at>` lines of $T/rows8, one lane each (no stamp: the field left out)
cat >"$T/bin/hub8" <<EOF
#!/usr/bin/env bash
jq -R -s -c --arg t "$ARCH" '{fleet: "main", lanes: [split("\n")[] | select(length > 0) | split(" ")
  | {agent_id: .[0], agent_box: "box-a", topic: \$t, state: "live"} + (if .[1] then {topic_archived_at: .[1]} else {} end)]}' "$T/rows8"
EOF
chmod +x "$T/bin/hub8"
ago() { date -u -d "@$((N8 - $1))" +%Y-%m-%dT%H:%M:%SZ; }
printf 'c-750 %s\nc-751 %s\n' "$(ago 29)" "$(ago 31)" >"$T/rows8"
n_send="$(grep -c '^send ' "$LOG")"
out="$(run DRY_RUN=0 LANE_HUB_CMD="$T/bin/hub8" ARCHIVED_SEATS_NOW="$N8")"; rc=$?
if [[ $rc -eq 0 && "$(closed c-750)" == 0 && "$out" == *"INFO c-750: its topic was archived"*"under 30 s ago (ARCHIVED_SEATS_SETTLE_SEC)"* ]] &&
  ! grep -qE "KEEP c-750 |- c-750," <<<"$out"; then pass "8a archived 29 s ago, default settle 30 s -> c-750 a skip line, not freed"
else fail "8a c-750 (rc $rc) closed $(closed c-750)x: $(grep -- c-750 <<<"$out")"; fi
[[ "$(closed c-751)" == 1 ]] && pass "8b archived 31 s ago -> c-751 freed" || fail "8b c-751 closed $(closed c-751)x: $out"
[[ "$(grep -c '^send ' "$LOG")" == "$n_send" ]] && pass "8c an unsettled archive sends no blocker" || fail "8c a blocker was sent"
# put back: the hub no longer answers c-750's topic; c-754's, archived with it, held
printf 'c-754 %s\n' "$(ago 29)" >"$T/rows8"
out="$(run DRY_RUN=0 LANE_HUB_CMD="$T/bin/hub8" ARCHIVED_SEATS_NOW="$((N8 + 2))")"
[[ "$(closed c-750)" == 0 && "$(closed c-754)" == 1 ]] && pass "8d put back inside 30 s -> c-750 not freed at 31 s, c-754 (still archived) freed" ||
  fail "8d closed c-750 $(closed c-750)x, c-754 $(closed c-754)x: $out"
printf 'c-750 %s\n' "$(ago 29)" >"$T/rows8"
for v in abc -1 86401; do
  n_close="$(grep -c '^close ' "$LOG")"
  out="$(run DRY_RUN=0 LANE_HUB_CMD="$T/bin/hub8" ARCHIVED_SEATS_SETTLE_SEC="$v")"; rc=$?
  [[ $rc -eq 1 && "$out" == *"FATAL ARCHIVED_SEATS_SETTLE_SEC must be 0..86400"* && "$(grep -c '^close ' "$LOG")" == "$n_close" ]] &&
    pass "8e ARCHIVED_SEATS_SETTLE_SEC=$v refused, rc 1, nothing freed" || fail "8e $v (rc $rc): $out"
done
printf 'c-750\n' >"$T/rows8"; o1="$(run DRY_RUN=0 LANE_HUB_CMD="$T/bin/hub8")"
printf 'c-750 not-a-time\n' >"$T/rows8"; o2="$(run DRY_RUN=0 LANE_HUB_CMD="$T/bin/hub8")"
[[ "$(closed c-750)" == 0 && "$o1" == *"INFO c-750: "*"no readable archive stamp ('')"* && "$o2" == *"no readable archive stamp ('not-a-time')"* ]] &&
  pass "8f an empty and an unreadable archive stamp free nothing" || fail "8f closed $(closed c-750)x: $o1 // $o2"
printf 'c-750 %s\n' "$(ago 29)" >"$T/rows8"
out="$(run DRY_RUN=1 LANE_HUB_CMD="$T/bin/hub8" ARCHIVED_SEATS_NOW="$N8" ARCHIVED_FOLLOWUP_SETTLE_MIN=0)"
[[ "$out" != *"WOULD free c-750"* ]] && pass "8g the follow-up's knob no longer moves this wait" || fail "8g: $out"

# ./run keeps two log tees (process substitutions) open around the action: a
# bare `wait` for the closes waits for them too, for ever (seen live, SPL-9614)
printf 'c-750 %s\n' "$(ago 31)" >"$T/rows8"
SNIPPET='exec {tee}> >(cat >/dev/null); do_spl_archived_seats_free' run DRY_RUN=0 LANE_HUB_CMD="$T/bin/hub8" ARCHIVED_SEATS_NOW="$N8" >"$T/tee.out" & p8=$!
if wait_event 30 pid_gone "$p8" && [[ "$(closed c-750)" == 1 ]]; then pass "8h the action returns while ./run's log tees are open"
else fail "8h closed $(closed c-750)x, still running or not freed: $(cat "$T/tee.out")"; pkill -P "$p8"; kill "$p8" 2>/dev/null; fi

# 9. SPL-6971: c-760..c-764 were placed after the archive (brief written 45
# min ago, the archive 1 h ago); the GC close-asked each 30 min ago
# (<spool root>/dispatch/gc/<id>.closeask, the default the action reads).
# c-760 did nothing since, c-761 posted since, c-762's heartbeat moved since,
# c-763's brief is newer than the stamp (the id reused), c-764 got a message
# since. None has a worktree.
mkdir -p "$SP/dispatch/gc"
for id in c-760 c-761 c-762 c-763 c-764; do
  brief "$id" $'# Lane\n\nTask: dispatch-aaaaaaaa' && touch -d '-45 min' "$SP/$id/lifetime/brief.md" && echo "$id" >>"$T/windows"
  date -d '-30 min' +%s >"$SP/dispatch/gc/$id.closeask"
done
touch "$SP/c-763/lifetime/brief.md"
mkdir -p "$SP/c-764/inbox" && echo '{}' >"$SP/c-764/inbox/m1.json"
mkdir -p "$SP/c-761/outbox" && echo '{}' >"$SP/c-761/outbox/m1.json"
jq -n --arg p "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{state: "in-tool", progress_ts: $p}' >"$SP/c-762/heartbeat.json"
cat >"$T/bin/hub9" <<EOF
#!/usr/bin/env bash
jq -n -c --arg t "$ARCH" --arg at "$AT" '{fleet: "main", lanes: [("c-760", "c-761", "c-762", "c-763", "c-764")
  | {agent_id: ., agent_box: "box-a", topic: \$t, state: "live", topic_archived_at: \$at}]}'
EOF
chmod +x "$T/bin/hub9"
out="$(run DRY_RUN=0 LANE_HUB_CMD="$T/bin/hub9" ARCHIVED_SEATS_STATE_DIR="$T/state9")"; rc=$?
[[ $rc -eq 0 && "$(closed c-760)" == 1 ]] && pass "9a after the archive, GC done and idle, nothing since -> c-760 freed" ||
  fail "9a c-760 (rc $rc) closed $(closed c-760)x: $(grep -- c-760 <<<"$out")"
[[ "$(closed c-761)" == 0 && "$out" == *"KEEP c-761 "*"on purpose? (the GC reported it done and idle, but it posted since)"* ]] &&
  pass "9b CONTROL the same lane, posted since the close-ask -> c-761 kept" || fail "9b c-761 closed $(closed c-761)x: $(grep -- c-761 <<<"$out")"
[[ "$(closed c-762)" == 0 && "$out" == *"KEEP c-762 "*"but its heartbeat moved since)"* ]] &&
  pass "9c CONTROL the same lane, heartbeat moved since the close-ask -> c-762 kept" || fail "9c c-762 closed $(closed c-762)x: $(grep -- c-762 <<<"$out")"
[[ "$(closed c-763)" == 0 && "$out" == *"KEEP c-763 "*"(the GC close-ask predates its brief: an earlier lane of the same id)"* ]] &&
  pass "9e a close-ask older than the brief (an earlier lane of the id) -> c-763 kept" || fail "9e c-763 closed $(closed c-763)x: $(grep -- c-763 <<<"$out")"
[[ "$(closed c-764)" == 0 && "$out" == *"KEEP c-764 "*"but it got a message since)"* ]] &&
  pass "9f a message since the close-ask -> c-764 kept" || fail "9f c-764 closed $(closed c-764)x: $(grep -- c-764 <<<"$out")"
out="$(run DRY_RUN=1)"
grep -q "KEEP c-709 .*on purpose? (the GC has not reported it done and idle)" <<<"$out" &&
  pass "9d no close-ask from the GC -> c-709 still kept, the reason says so" || fail "9d c-709: $(grep -- c-709 <<<"$out")"

# 10. SPL-6971: a keep 24 h or more is asked about again, once a day per lane.
# A fresh state dir; the hub's kept lanes are c-703, c-709, c-711.
asks() { grep -c '^send ' "$LOG"; }
now="$(date +%s)"
re() { run DRY_RUN=0 ARCHIVED_SEATS_STATE_DIR="$T/state10" ARCHIVED_SEATS_NOW="$((now + $1 * 3600))"; }
n="$(asks)"; re 0 >/dev/null
[[ "$(asks)" == $((n + 1)) && "$(cat "$T/last-body")" == "**BLOCKER**"* ]] && pass "10a first sight: one blocker" || fail "10a sends $(( $(asks) - n ))"
n="$(asks)"; out="$(re 23)"
[[ "$(asks)" == "$n" ]] && pass "10b kept 23 h: no ask" || fail "10b kept 23 h sent: $out"
n="$(asks)"; out="$(re 25)"
b="$(cat "$T/last-body")"
if [[ "$(asks)" == $((n + 1)) && "$b" == "**ASK**"*"24 h or more"* ]] && grep -q -- "- c-703, topic $ARCH: .*1 changed" <<<"$b" &&
  grep -q -- "- c-709," <<<"$b"; then pass "10c kept 25 h: asked again once, naming the kept lanes"
else fail "10c kept 25 h: sends $(( $(asks) - n )): $out // $b"; fi
n="$(asks)"; re 26 >/dev/null; re 30 >/dev/null
[[ "$(asks)" == "$n" ]] && pass "10d later runs the same day: no ask" || fail "10d sends $(( $(asks) - n ))"
n="$(asks)"; re 49 >/dev/null
[[ "$(asks)" == $((n + 1)) ]] && pass "10e the next day: asked once more" || fail "10e sends $(( $(asks) - n ))"
n="$(asks)"; out="$(run DRY_RUN=1 ARCHIVED_SEATS_STATE_DIR="$T/state10" ARCHIVED_SEATS_NOW="$((now + 80 * 3600))")"
[[ "$(asks)" == "$n" && "$out" == *"WOULD send the orchestrator"*"**ASK**"* ]] && pass "10f a dry run prints the ask, sends nothing" ||
  fail "10f: sends $(( $(asks) - n )): $out"

# 11. SPL-7169: spl_archived_seat_topics reads every Ask-Topic:, Task:,
# Topic: and Discussion: line (an R7 seat: Ask-Topic: <its review ask>,
# Topic: <the reviewed topic>), deduplicated, Ask-Topic: first. RED CONTROL:
# the old reading (Ask-Topic:, else the first other line) gives only bbbbbbbb.
printf '# R7\n\nTopic: %s\nDiscussion: %s\n**Task:** dispatch-cccccccc\nAsk-Topic: bbbbbbbb-0000-4000-8000-000000000011\nTopic: none\nTask: dispatch-aaaaaaaa\n' \
  "$ARCH" "$ARCH" >"$T/r7-brief.md"
b="$(SNIPPET="spl_archived_seat_topics $(printf '%q' "$T/r7-brief.md")" run)"
[[ "$b" == "bbbbbbbb-0000-4000-8000-000000000011"$'\n'"$ARCH"$'\n'cccccccc ]] &&
  pass "11a every binding line is read, Ask-Topic: first, no duplicate (an 8-hex id of a listed uuid too, N3), a none line adds nothing" || fail "11a: $b"

# 12. SPL-7169 R7 a-285 W1: a `**Topic**:` line (colon outside the bold) whose
# value is none / n/a binds no topic, as `**Topic:**` does. RED CONTROL: on
# c12cad82b3 both lines bind their quoted uuid.
for l in "**Topic**: none live (was $ARCH)" '**Discussion**: n/a (bbbbbbbb-0000-4000-8000-000000000014 archived)' '**Task**: no topic'; do
  b="$(bind "$l")"
  [[ -z "$b" ]] && pass "12a '$l' binds no topic" || fail "12a '$l' binds '$b'"
done
printf '# R7\n\n**Topic**: none live (was %s)\nAsk-Topic: bbbbbbbb-0000-4000-8000-000000000012\n' "$ARCH" >"$T/w1-brief.md"
b="$(SNIPPET="spl_archived_seat_topics $(printf '%q' "$T/w1-brief.md")" run)"
[[ "$b" == bbbbbbbb-0000-4000-8000-000000000012 ]] && pass "12b a none **Topic**: line adds no topic to the list" || fail "12b: $b"

# 13. SPL-7169 R7 a-285 W2: spl_archived_seat_verdict on the multi-line
# reading, one matcher shared with the pause (full uuid = full uuid, else the
# 8 hex). RED CONTROL: on c12cad82b3 13d (same 8 hex, another full uuid) reads
# `free`.
O13="bbbbbbbb-0000-4000-8000-000000000013"
brief c-750 $'# R7\n\nTopic: '"$ARCH"$'\nDiscussion: '"$ARCH"$'\nAsk-Topic: '"$O13"
brief c-751 $'# R7\n\nTopic: cccccccc-0000-4000-8000-000000000013\nAsk-Topic: '"$O13"
brief c-752 $'# Lane\n\nThe reviewed topic is '"$ARCH"$' (prose only).\n\nAsk-Topic: '"$O13"
brief c-753 $'# Lane\n\nTopic: aaaaaaaa-ffff-4000-8000-000000000009\nAsk-Topic: '"$O13"
verdict13() { SNIPPET="spl_archived_seat_verdict $(printf '%q' "$SP") $1 $ARCH $AT '[\"c-750\",\"c-751\",\"c-752\",\"c-753\"]'" run; }
v="$(verdict13 c-750)"; [[ "$v" == free ]] && pass "13a R7 brief, Ask-Topic: <other>, Topic: <archived>: free" || fail "13a: $v"
v="$(verdict13 c-751)"; [[ "$v" == skip*"not to the archived topic" ]] && pass "13b no line names the archived topic: skip" || fail "13b: $v"
v="$(verdict13 c-752)"; [[ "$v" == skip*"not to the archived topic" ]] && pass "13c the archived topic in prose only: skip" || fail "13c: $v"
v="$(verdict13 c-753)"; [[ "$v" == skip*"not to the archived topic" ]] && pass "13d same first 8 hex, another full uuid: skip" || fail "13d: $v"
o="$(SNIPPET='spl_archived_seat_same_topic AAAAAAAA aaaaaaaa-0000-4000-8000-000000000001 && echo same' run)"
[[ "$o" == same ]] && pass "13e an 8-hex id matches in any case (N4)" || fail "13e: $o"

# 14. SPL-9613: unsaved work goes to wip/<id>-<key or topic8> on origin, proven, then the lane is closed; a failed
# save keeps it open. RED CONTROL: on 0dea8a29b every case but 14b and 14f fails (14k not run); without `timeout 300` 14l fails.
[[ "$(closed c-710)" == 1 && "$(wipref c-710-aaaaaaaa)" == "$(git -C "$T/wt/c-710" rev-parse HEAD)" ]] &&
  pass "14a an unpushed commit -> on wip/c-710-aaaaaaaa, then c-710 freed" || fail "14a c-710 closed $(closed c-710)x, wip '$(wipref c-710-aaaaaaaa)'"
[[ -z "$(wipref c-703-aaaaaaaa)" ]] && pass "14b a planted secret -> nothing pushed, c-703 kept" || fail "14b c-703 reached origin"
echo >"$T/archived.ids" # only this case's lanes
lane14() {  # ID [ISSUE]: a bound lane with an uncommitted file, in the hub's answer
  brief "$1" $'# Lane\n\nTask: dispatch-aaaaaaaa'
  [[ -z "${2:-}" ]] || echo "$2" >"$SP/$1/lifetime/issue"
  wt "$1" && echo w >"$T/wt/$1/w.txt" && echo "$1" >>"$T/archived.ids" && echo "$1" >>"$T/windows"
  printf '%s\tclaude\t%%1\t%s\t20261026T000000Z\n' "$1" "$T/wt/$1" >>"$SP/registry.tsv"
}
# the close records the wip refs origin has: the save came BEFORE the close
printf '#!/usr/bin/env bash\ngit --git-dir="%s" for-each-ref --format="at-close %%(refname)" "refs/heads/wip/$2-*" >>"%s"\nexec bash "%s" "$@"\n' \
  "$T/origin.git" "$LOG" "$T/bin/close" >"$T/bin/close14"
lane14 c-770 SPL-9002; out="$(run DRY_RUN=1)"
[[ -z "$(wipref c-770-SPL-9002)" && "$out" == *"WOULD save c-770's work first (1 changed, 0 unpushed) to wip/c-770-SPL-9002"*"WOULD free c-770"* ]] &&
  pass "14c dry run: names the save and the free, pushes nothing" || fail "14c: $(grep c-770 <<<"$out")"
out="$(run DRY_RUN=0 ARCHIVED_SEATS_CLOSE_CMD="$T/bin/close14")"
[[ "$(closed c-770)" == 1 && "$out" == *"1 lane(s) freed, 0 kept"* ]] && grep -qx 'at-close refs/heads/wip/c-770-SPL-9002' "$LOG" &&
  pass "14d uncommitted work is on wip/<id>-<issue key> before the close" || fail "14d closed $(closed c-770)x: $out"
# a failed save, beside a clean one of the same run (a hook refuses c-771 only)
mkdir -p "$T/hooks14"; printf '#!/bin/sh\n! grep -q wip/c-771\n' >"$T/hooks14/pre-push"; chmod +x "$T/hooks14/pre-push"
lane14 c-771 SPL-9003; lane14 c-772; gr "$T/repo" config core.hooksPath "$T/hooks14"
n="$(asks)"; out="$(run DRY_RUN=0)"
[[ "$(closed c-771)" == 0 && "$(closed c-772)" == 1 && "$(asks)" == $((n + 1)) && "$out" == *"1 lane(s) freed, 1 kept"* ]] && ! grep -q '^issue c-771' "$LOG" &&
  grep -q -- "- c-771, topic $ARCH: .*1 changed, 0 unpushed; not saved: the push to origin .* failed" "$T/last-body" &&
  pass "14e a failed push keeps c-771 open, its issue not on hold, named with the reason; c-772 is freed" || fail "14e closed $(closed c-771)x $(closed c-772)x: $out"
gr "$T/repo" config --unset core.hooksPath; out="$(run DRY_RUN=0)"
[[ "$(closed c-771)" == 0 && "$out" == *"KEEP c-771 "* ]] && pass "14f a failed save is not tried again within 5 min" || fail "14f: $out"
touch -d '-6 min' "$T/state/save-failed.c-771"; out="$(run DRY_RUN=0)"
[[ "$(closed c-771)" == 1 && -n "$(wipref c-771-SPL-9003)" ]] && pass "14g the next try, the push taken: saved and freed" || fail "14g: $out"
# another OS user saves (a sudo stub that answers OK for c-773, nothing for c-774); c-775's save runs past its limit (only that `timeout` is a stub)
mkdir -p "$T/su"; printf '#!/usr/bin/env bash\necho "sudo $*" >>"%s"\ncase "$*" in *" ID=c-773 "*) echo "OK SAVE-WIP c-773: stub" ;; esac\n' "$LOG" >"$T/su/sudo"
printf '#!/usr/bin/env bash\ncase "$*" in "300 "*" ID=c-775 "*) exit 124 ;; esac\nexec "%s" "$@"\n' "$(command -v timeout)" >"$T/su/timeout"; chmod +x "$T/su/"*
lane14 c-773; lane14 c-774; lane14 c-775 SPL-9004; out="$(run DRY_RUN=0 ARCHIVED_SEATS_SAVE_USER=root PATH="$T/su:$PATH")"
grep -q '^sudo -n -u root env HOME=.* ID=c-773 SAVE_NAME=aaaaaaaa .*DRY_RUN=0 ./run -a do_spl_lane_save_wip$' "$LOG" && [[ "$(closed c-773)" == 1 ]] &&
  pass "14h the save runs as the agent user" || fail "14h: $(grep '^sudo' "$LOG") // $out"
[[ "$(closed c-774)" == 0 && "$out" == *"KEEP c-774 "*"not saved: it did not say OK"* ]] && pass "14i exit 0 without the OK line closes nothing" || fail "14i: $out"
[[ "$(closed c-775)" == 0 ]] && ! grep -q '^issue c-775 ' "$LOG" && grep -q -- "- c-775, topic $ARCH: .*not saved: the save did not run or did not end in 300 s" "$T/last-body" &&
  pass "14l a save past its 300 s keeps c-775 open, its issue not on hold, named with the reason" || fail "14l closed $(closed c-775)x: $out"
touch -d '-6 min' "$T/state/save-failed.c-775"; out="$(run DRY_RUN=0)"
[[ "$(closed c-775)" == 1 && -n "$(wipref c-775-SPL-9004)" ]] && grep -q '^issue c-775 ' "$LOG" && pass "14m tried again after 5 min: saved and freed" || fail "14m: $out"
# the ninth lane starts when one of eight ends: c-780's close waits for c-788's (30 s at most)
for i in 0 1 2 3 4 5 6 7 8; do brief "c-78$i" $'# Lane\n\nTask: dispatch-aaaaaaaa'; echo "c-78$i" | tee -a "$T/windows"; done >"$T/archived.ids"
printf '#!/usr/bin/env bash\nif [ "$2" = c-780 ]; then source "%s"; wait_event 30 grep -q "agent c-788 " "%s" || exit 1; fi\nexec bash "%s" "$@"\n' \
  "$TEST_DIR/wait-event.inc.sh" "$LOG" "$T/bin/close" >"$T/bin/close9"
out="$(run DRY_RUN=0 ARCHIVED_SEATS_CLOSE_CMD="$T/bin/close9")"
[[ "$(closed c-780)" == 1 && "$out" == *"FREED c-780 "* ]] && pass "14j one slow lane of eight does not hold up the ninth" || fail "14j: $out"
brief c-790 $'# Lane\n\nTask: dispatch-aaaaaaaa'; echo c-790 | tee -a "$T/windows" >"$T/archived.ids"; out="$(run DRY_RUN=0 ARCHIVED_SEATS_CLOSE_CMD=)"
[[ "$out" == *"no ARCHIVED_SEATS_CLOSE_CMD: c-790 is not closed"* ]] && pass "14k a test without its own close command closes no real window" || fail "14k: $out"

# 15. SPL-7970: c-701 was freed 4 min into its lane rotation (RETIRE WAIT) and
# lost unseen. An unfinished rotate.lane.ctx younger than
# ARCHIVED_SEATS_ROTATE_MAX_S is a skip line; DONE, FAIL, ABORT, an old ctx or
# none frees it. RED CONTROL: on origin/master 15a, 15b and 15e read `free`.
ctx15() { printf 'ROTATE_RID=20261214T0506Z-lane-c-795\nROTATE_PHASE=%s\n' "$1" >"$SP/c-795/lifetime/rotate.lane.ctx"; }
brief c-795 $'# Lane\n\nAsk-Topic: '"$ARCH"
verdict15() { SNIPPET="spl_archived_seat_verdict $(printf '%q' "$SP") c-795 $ARCH $AT '[\"c-795\"]'" run "$@"; }
ctx15 RETIRE; v="$(verdict15)"
[[ "$v" == skip*"a lane rotation is in flight (phase RETIRE, ctx "*"s old)"* ]] && pass "15a rotation at RETIRE: skip, never freed mid-rotation" || fail "15a: $v"
ctx15 SPAWN; v="$(verdict15)"; [[ "$v" == skip*"in flight (phase SPAWN"* ]] && pass "15b rotation at SPAWN: skip" || fail "15b: $v"
for ph in DONE FAIL ABORT; do
  ctx15 "$ph"; v="$(verdict15)"; [[ "$v" == free ]] && pass "15c control: a finished rotation ($ph) frees it" || fail "15c $ph: $v"
done
ctx15 ACK; touch -d '-2 hours' "$SP/c-795/lifetime/rotate.lane.ctx"
v="$(verdict15)"; [[ "$v" == free ]] && pass "15d control: an unfinished ctx 2 h old (a dead worker) frees it" || fail "15d: $v"
v="$(verdict15 ARCHIVED_SEATS_ROTATE_MAX_S=86400)"; [[ "$v" == skip*"in flight (phase ACK"* ]] && pass "15e ARCHIVED_SEATS_ROTATE_MAX_S widens it" || fail "15e: $v"
rm -f "$SP/c-795/lifetime/rotate.lane.ctx"
v="$(verdict15)"; [[ "$v" == free ]] && pass "15f control: no ctx frees it" || fail "15f: $v"

# 16. SPL-7970: the close mark do_spl_lane_rotate reads, so a freed lane is never LOST
lr16="$SP/dispatch/lane-rotate"; mkdir -p "$lr16" "$SP/agents"
for i in 796 797 798; do brief "c-$i" $'# Lane\n\nTask: dispatch-aaaaaaaa'; echo '{}' >"$SP/agents/c-$i.json"; echo "c-$i" | tee -a "$T/windows"; done >"$T/archived.ids"
rm -f "$SP/c-796/lifetime/issue"; echo SPL-9005 >"$SP/c-797/lifetime/issue"; printf 'blocked\tx\n' >"$SP/c-797/lifetime/issue-end"
printf '#!/usr/bin/env bash\n[ "$2" = c-798 ] && exit 1\nrm -f "%s/agents/$2.json"\nexec bash "%s" "$@"\n' "$SP" "$T/bin/close" >"$T/bin/close16"
out="$(run DRY_RUN=1)"; ls "$lr16"/closed.* >/dev/null 2>&1 && fail "16 a dry run wrote a mark: $out" || pass "16 a dry run writes no mark"
out="$(run DRY_RUN=0 ARCHIVED_SEATS_CLOSE_CMD="$T/bin/close16")"
[[ "$(closed c-796)" == 1 && -s "$lr16/closed.c-796" ]] && pass "16a a close with no lifetime/issue leaves its mark" || fail "16a: $out"
[[ "$(closed c-797)" == 1 && -s "$lr16/closed.c-797" ]] && pass "16b a close with an issue-end from before leaves its mark" || fail "16b: $out"
[[ ! -e "$lr16/closed.c-798" && "$out" == *"c-798: tmux-close-window.sh"*"failed"* ]] && pass "16c a failed close leaves no mark, and is told" || fail "16c: $out"

# 17. SPL-10329: the script of the tick's two hub reads, run on its own (no ./run, a clean environment)
: >"$T/archived.ids"; : >"$LOG"
out="$(run DRY_RUN=0 ARCHIVED_SEATS_ASK_FILE="$T/ask")"; : >"$LOG"
got="$(env -i PATH="$PATH" bash "$T/ask" | jq -c .lanes | paste -sd' ')"
[[ "$got" == "[] []" && "$(cat "$LOG")" == $'hub lane --fleet main --archived --box box-a\nhub lane --fleet main --archived-issues --box box-a' ]] &&
  pass "17a the script makes the two reads of the two actions" || fail "17a '$got': $(cat "$LOG") // $out"
printf '#!/usr/bin/env bash\necho "$SPOOL_ROOT $SPOOL_KEYS_DIR $SPOOL_BOX_ID $SPOOL_HUB_URL $SPOOL_TENANT $*"\n' >"$T/bin/fspool"; chmod +x "$T/bin/fspool"
SNIPPET="unset LANE_HUB_CMD; LANE_DESK_AS=(env A=1) LANE_DESK_DIR='$T/a desk' LANE_DESK_BOX=box-d LANE_TENANT=t1 SPL_HUB_URL=https://hub.invalid SPL_SPOOL='$T/bin/fspool'
  declare -F spl_lane_hub >/dev/null || source src/bash/run/spl-lane-map.func.sh; spl_archived_seats_ask >'$T/ask2'; spl_lane_hub --fleet main --archived --box box-a" run >"$T/direct"
got="$(env -i PATH="$PATH" bash "$T/ask2")"
[[ "$(sed -n 1p <<<"$got")" == "$(tail -n 1 "$T/direct")" && "$got" == "$T/a desk/spool $T/a desk/keys box-d https://hub.invalid t1 lane --fleet main --archived --box box-a"$'\n'*" --archived-issues --box box-a" ]] &&
  pass "17b without the stub: the desk's own spool call, byte for byte" || fail "17b '$got' // $(cat "$T/direct")"

# 18. SPL-8069: the issue of a lane bound to the archived topic moved to a live one
LIVE="bbbbbbbb-0000-4000-8000-000000000002" OTHER="cccccccc-0000-4000-8000-000000000003"
# lane18 <id> <key> <status line fields> <links...> [-- <brief line>]: a bound lane, its issue as the hub reads it
lane18() {
  local id="$1" key="$2" st="$3" b=$'# Lane\n\nTopic: '"$ARCH"; shift 3
  [[ "${*: -2:1}" == "--" ]] && { b+=$'\n'"${*: -1}"; set -- "${@:1:$#-2}"; }
  brief "$id" "$b"; echo "$id" >>"$T/archived.ids"; echo "$id" >>"$T/windows"
  [[ -n "$key" ]] || return 0
  echo "$key" >"$SP/$id/lifetime/issue"
  { printf 'issue-status\t%s\t%s\n' "$key" "$st"; printf 'issue-links\t%s\t%s\n' "$key" "$#"
    for l in "$@"; do printf 'issue-link\t%s\t%s\t%s\n' "$key" "${l%=*}" "${l#*=}"; done; } >"$T/iss/$key"
}
: >"$T/archived.ids"; : >"$T/windows"; : >"$LOG"
lane18 c-800 SPL-9100 wip "$ARCH=archived" "$LIVE=live"
lane18 c-801 SPL-9101 wip "$LIVE=live"
lane18 c-802 SPL-9102 wip "$ARCH=archived" "$OTHER=gone"
lane18 c-803 SPL-9103 wip
echo "FATAL spool issue get: hub unreachable" >"$T/iss/SPL-9103"
lane18 c-804 SPL-9104 "done" "$LIVE=live"
lane18 c-805 SPL-9105 $'wip\tarchived\t2026-12-30T00:00:00Z' "$LIVE=live"
lane18 c-806 SPL-9106 wip "$ARCH=archived" "$LIVE=live" -- "Issue-Role: shared"
lane18 c-807 SPL-9107 wip "$LIVE=live" -- "Issue-Role: shared"
lane18 c-808 SPL-9108 wip
lane18 c-809 "" ""
brief c-810 $'# Lane\n\nTopic: '"$OTHER"; echo SPL-9110 >"$SP/c-810/lifetime/issue"; echo c-810 | tee -a "$T/windows" >>"$T/archived.ids"
out="$(run DRY_RUN=0)"
for c in "a c-800 links archived A and live B" "b c-801 links live B only"; do
  set -- $c
  [[ "$(closed "$2")" == 0 && "$out" == *"INFO $2: its issue SPL-91${2#c-8} links the live discussion bbbbbbbb: its work goes on there (SPL-8069)"* ]] &&
    ! grep -q -- "- $2," "$T/last-body" 2>/dev/null && pass "18$1 ${*:3}: a skip line naming the issue and the discussion" || fail "18$1 closed $(closed "$2")x: $(grep -- "$2" <<<"$out")"
done
for c in "c c-802 archived and gone links only" "f c-804 a done issue" "f2 c-805 an archived issue" "i c-806 a shared issue still linked to A" "j c-809 no issue"; do
  set -- $c; [[ "$(closed "$2")" == 1 ]] && pass "18$1 ${*:3}: freed as before" || fail "18$1 $2 closed $(closed "$2")x: $(grep -- "$2" <<<"$out")"
done
[[ "$(closed c-807)" == 0 && "$out" == *"INFO c-807: its issue SPL-9107 links the live discussion bbbbbbbb"* ]] &&
  pass "18g a shared issue no longer linked to A: kept alive" || fail "18g closed $(closed c-807)x: $(grep c-807 <<<"$out")"
for c in "d c-803 the hub read of its issue SPL-9103 failed" "h c-808 the hub answered no discussion of its issue SPL-9108"; do
  set -- $c; [[ "$(closed "$2")" == 0 && "$out" == *"WARN $2: ${*:3}: a later run decides"* ]] && ! grep -q -- "- $2," "$T/last-body" 2>/dev/null &&
    pass "18$1 ${*:3}: not freed, one WARN, not in a blocker" || fail "18$1 closed $(closed "$2")x: $(grep -- "$2" <<<"$out")"
done
[[ "$(grep -c "^istatus " "$LOG")" == 9 ]] && grep -q '^istatus SPL-9100 1$' "$LOG" && ! grep -q '^istatus SPL-9110 ' "$LOG" &&
  pass "18k one links read per lane about to be freed, none for a lane bound elsewhere" || fail "18k reads: $(grep '^istatus' "$LOG")"
: >"$T/iss/SPL-9103"; cp "$T/iss/SPL-9102" "$T/iss/SPL-9103"; sed -i 's/9102/9103/' "$T/iss/SPL-9103"
out="$(run DRY_RUN=0)"; [[ "$(closed c-803)" == 1 ]] && pass "18e a later run with the read back frees it" || fail "18e: $(grep c-803 <<<"$out")"

# 19. SPL-10288: the cost, counted in processes, never seconds
[[ ! -s "$MISSING" ]] && pass "19a no function is missing from IN_ORC_RUN" || fail "19a add the run file of: $(sort -u "$MISSING" | xargs)"
# a run file forks dirname at load: a shim counts the starts of one dry run with no lane to read
: >"$T/archived.ids"
mkdir -p "$T/shim"
printf '#!/bin/sh\necho dirname >>"%s/starts"\nexec "%s" "$@"\n' "$T" "$(command -v dirname)" >"$T/shim/dirname"; chmod +x "$T/shim/dirname"
cost() { : >"$T/starts"; out="$(run DRY_RUN=1 PATH="$T/shim:$PATH")"; rc=$?; n="$(grep -c . "$T/starts")"; }
cost; ((rc == 0 && n <= 10)) && pass "19b one run starts $n dirname (at most 10)" || fail "19b rc $rc, $n dirname (at most 10): are all run files loaded again? $out"
IN_ORC_RUN="" cost
((rc == 0 && n > 10)) && pass "19c CONTROL: every run file loaded -> $n dirname (red)" || fail "19c CONTROL rc $rc, $n dirname: $out"

# 20. SPL-10393: only the action's own run files, none of which loads spl_is_role_seat
own() { : >"$LOG"; IN_ORC_RUN="spl-archived-seats-free spl-lane-map spl-archived-queue-park" run DRY_RUN=0; }
brief c-770 $'# Lane\n\nTask: dispatch-aaaaaaaa'
printf '%s\n' c-001 c-770 | tee "$T/archived.ids" >"$T/windows"
out="$(own)"; rc=$?
[[ $rc -eq 0 && "$(closed c-001)" == 0 && "$(closed c-770)" == 1 && "$out" == *"INFO c-001: a role seat"* ]] &&
  pass "20a only its own run files: c-001 skipped, the lane c-770 freed" || fail "20a rc $rc: $out // $(cat "$LOG")"
out="$(SNIPPET="spl_archived_seats_role_check; for i in g-001 c-003@box-a CLE-001; do spl_archived_seat_verdict '$SP' \$i $ARCH $AT \"[\\\"\$i\\\"]\"; done" own)"
[[ "$(grep -c $'^skip\ta role seat' <<<"$out")" == 3 ]] && pass "20b g-001, c-003@box-a and CLE-001 are role seats too" || fail "20b: $out"
# a copy of the action beside a lib it cannot read (as root: an empty one)
mkdir -p "$T/x/run" "$T/x/features/spawn-agents/lib"
cp "$PROJ_ROOT/src/bash/run/spl-archived-seats-free.func.sh" "$T/x/run/"
: >"$T/x/features/spawn-agents/lib/spool-env.inc.sh"; chmod 000 "$T/x/features/spawn-agents/lib/spool-env.inc.sh"
printf '%s\n' c-001 c-770 | tee "$T/archived.ids" >"$T/windows"
copy="source '$T/x/run/spl-archived-seats-free.func.sh'; do_spl_archived_seats_free"
out="$(SNIPPET="$copy" own)"; rc=$?
[[ $rc -eq 1 && "$(grep -c '^FATAL the role seat check' <<<"$out")" == 1 ]] && ! grep -qE '^(close|issue|send) ' "$LOG" &&
  pass "20c the lib unreadable: one FATAL, rc 1, nothing closed" || fail "20c rc $rc: $out // $(cat "$LOG")"
printf '%s\n' c-001 c-770 | tee "$T/archived.ids" >"$T/windows"
out="$(SNIPPET="spl_is_role_seat() { [[ \$1 == c-001 ]]; }; $copy" own)"; rc=$?
[[ $rc -eq 0 && "$(closed c-001)" == 0 && "$(closed c-770)" == 1 ]] &&
  pass "20d the check already loaded: the lib is not read again" || fail "20d rc $rc: $out // $(cat "$LOG")"

echo "spl-archived-seats-free: $fails failure(s)"
[[ $fails -eq 0 ]]
