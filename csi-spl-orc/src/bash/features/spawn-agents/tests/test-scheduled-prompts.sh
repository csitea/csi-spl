#!/usr/bin/env bash
# test-scheduled-prompts.sh — the scheduled prompts of a box's running agents
#   (SPL-9915), with the REAL spool-send.sh and spool binary on a throwaway
#   spool root and a private tmux server:
#   1. the rebase prompt of the real list reaches each agent with unlanded
#      commits, names the numbers, and comes AGAIN after 5 minutes (red on
#      origin/master through lane-behind-report.sh --nudge: held for 60)
#   2. an unread copy gets no second one, its count is shown
#   3. a second prompt, added as one line, comes on its own interval, to every
#      agent; role seats only with +seats; roles pick the box
#   4. no prompt: a review seat, a role seat, landed work, a rebase in
#      progress, a starting, an exited and a leaving agent, a lane its work
#      window closed (SPL-10339: its pane runs a sleep, nobody reads it)
#   5. an agent whose last test or push runs is asked by the next run after it
#   6. a broken line or an interval under 5 is skipped and reported once, the
#      others run; every send failing exits 1 and tells the orchestrator once
#   7. two runs at once ask once; PROMPTS_WAKE_MAX spreads the sends
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
P="$T_SCRIPTS/scheduled-prompts.sh"; OLD="$T_SCRIPTS/lane-behind-report.sh"
# shellcheck source=../../../../../../csi-spl-iac/lib/bash/funcs/tree-busy.func.sh
. "$T_REPO/csi-spl-iac/lib/bash/funcs/tree-busy.func.sh"
export PROMPTS_FROM=c-001 SPOOL_ORCHESTRATOR_ID=c-001 BOX_CRONS_ROLES="" SPOOL_RECORD_CMD=true
export GIT_CONFIG_GLOBAL="$T_TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
g() { git -c user.name=FirstName\ LastName -c user.email=dev@example.com "$@"; }
O="$T_TMP/origin.git"; M="$T_TMP/main"; W="$T_TMP/wt"; now="$(date +%s)"
git init -q --bare "$O"; git init -q "$M"; g -C "$M" commit -q --allow-empty -m m1; git -C "$M" branch -M master
git -C "$M" remote add origin "$O"; git -C "$M" push -q origin master
t_tmux
agent() {  # ID KIND [WINDOW-CMD] [REGISTERED-EPOCH] : a clone with one commit of its own, a window, a row
  git clone -q -b master "$O" "$W/$1"; git -C "$W/$1" checkout -q -b "$1-work"
  echo "$1" >"$W/$1/$1.txt"; git -C "$W/$1" add "$1.txt"; g -C "$W/$1" commit -qm "$1"
  mkdir -p "$SPOOL_ROOT/$1/lifetime" "$SPOOL_ROOT/$1/inbox"
  printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$(t_window "$1" "${3:-sleep 600}")" "$W/$1" \
    "$(date -u -d "@${4:-$((now - 7200))}" +%Y%m%dT%H%M%SZ)" >>"$SPOOL_ROOT/registry.tsv"
}
run() { PROMPTS_NOW="$1" bash "$P" 2>&1; }                 # EPOCH
box() { grep -lE "\"task_id\": ?\"prompt-$2\"" "$SPOOL_ROOT/$1/inbox/"*.json 2>/dev/null | wc -l; }  # ID PROMPT
read_all() { local i; for i in "$@"; do SPOOL_ROOT="$SPOOL_ROOT" "$SPOOL_BIN" recv --as "$i" --ack >/dev/null; done; }
agent c-050 claude; agent g-051 grok; agent c-001 claude
trunk() { g -C "$M" commit -q --allow-empty -m "$1" && git -C "$M" push -q origin master; }
trunk m2; trunk m3; for i in c-050 g-051 c-001; do git -C "$W/$i" fetch -q; done

# 1, 2: the real list
out="$(run "$now")"; eq "1. the run exits 0" 0 "$?"
has "1. its last line counts" "prompt=rebase asked=2 unread=0 failed=0" "$out"
eq "1. claude and grok each hold one prompt, the role seat none" "1 1 0" "$(box c-050 rebase) $(box g-051 rebase) $(box c-001 rebase)"
body="$(jq -r .body "$SPOOL_ROOT/c-050/inbox/"*.json)"
has "1. it asks the owner's question" "HUM-10's order: did you rebase during the last 5 minutes? If not, rebase now." "$body"
has "1. it says how far behind" "Your branch c-050-work is 2 commits behind origin/master and holds 1 not on it." "$body"
has "1. it says what to do on a conflict" "git rebase --abort, post BLOCKED BY rebase conflict" "$body"
eq "1. it is sent by the orchestrator, never as the owner" c-001 "$(jq -r .from "$SPOOL_ROOT/c-050/inbox/"*.json)"
read_all c-050
has "1. a minute later nobody is due" "asked=0 unread=0" "$(run $((now + 60)))"
out="$(run $((now + 300)))"
eq "1. after 5 minutes the prompt comes again" 1 "$(box c-050 rebase)"
has "2. the agent that has not read it gets no second copy, its count is shown" "UNREAD g-051 rebase: its unread copy stands for 2 asks" "$out"
eq "2. ...one copy in its inbox" 1 "$(box g-051 rebase)"
read_all c-050 g-051
PROMPTS_NOW=$((now + 600)) bash "$OLD" --nudge >/dev/null 2>&1; run $((now + 600)) >/dev/null
eq "1. the older cron line sends the same prompt, both lines ask once" "1 1" "$(box c-050 rebase) $(box g-051 rebase)"
read_all c-050 g-051

# 3: one more line
L="$T_TMP/list"; cp "$T_REPO/csi-spl-orc/cnf/box-crons/scheduled-prompts.list" "$L"; export PROMPTS_LIST="$L"
echo 'hello | 10 | all+seats | all | say a | b' >>"$L"; echo 'away | 5 | all | finance | not here' >>"$L"
t0=$((now + 900)); run "$t0" >/dev/null
eq "3. the added prompt reaches every agent, the seat too" "1 1 1" "$(box c-050 hello) $(box g-051 hello) $(box c-001 hello)"
has "3. ...with its text whole" "say a | b" "$(cat "$SPOOL_ROOT/c-001/inbox/"*.json)"
eq "3. a line for another box's role is not sent here" 0 "$(box c-050 away)"
read_all c-050 g-051 c-001; run $((t0 + 300)) >/dev/null
eq "3. after 5 minutes only the rebase prompt is due" "1 0" "$(box c-050 rebase) $(box c-050 hello)"
read_all c-050 g-051; BOX_CRONS_ROLES=finance run $((t0 + 600)) >/dev/null
eq "3. after 10 minutes the added one is too; the role's box gets its line" "1 1 1" "$(box c-050 rebase) $(box c-050 hello) $(box c-050 away)"
read_all c-050 g-051 c-001; unset PROMPTS_LIST

# 4: who gets no rebase prompt
agent c-060 claude; printf '# Lane brief: R7 of SPL-1 (P2): x\n\nKind: secret\n' >"$SPOOL_ROOT/c-060/lifetime/brief.md"
agent a-059 agy; git -C "$W/a-059" branch -m a-059-spl1-r2-reviewer
agent c-061 claude; printf '# Lane brief: LAND SPL-1, both R7 halves PASS\n\nKind: simple_coding\n' >"$SPOOL_ROOT/c-061/lifetime/brief.md"
agent c-062 claude; git -C "$W/c-062" push -q origin c-062-work:refs/heads/tmp; g -C "$M" fetch -q; g -C "$M" cherry-pick origin/tmp >/dev/null
g -C "$M" commit -q --amend -m "landed under another sha"; git -C "$M" push -q origin master; git -C "$W/c-062" fetch -q
agent c-063 claude; git -C "$W/c-063" checkout -q --detach
agent c-064 claude 'sleep 600' $((t0 + 800))
agent c-065 claude 'bash --norc'
agent c-066 claude; tmux -S "$SPOOL_TMUX_SOCKET" rename-window -t t:c-066 c-066-1200Z-retiring
held() { mkdir -p "$SPOOL_ROOT/$1/lifetime"; echo class=refactor >"$SPOOL_ROOT/$1/lifetime/work-window-held"; }
agent c-067 claude; held c-067; agent c-068 claude; held c-068@tbox
t1=$((t0 + 900)); run "$t1" >/dev/null
eq "4. a landing lane whose title names an R7 is asked" 1 "$(box c-061 rebase)"
for c in "c-060 a review seat (its brief)" "a-059 a review seat (its slug)" "c-062 work that landed under another sha" "c-063 a rebase in progress (no branch)" \
         "c-064 an agent started under 5 minutes ago" "c-065 an agent back at its shell" "c-066 a leaving agent" \
         "c-067 a lane its work window closed" "c-068 the same, the mark under <id>@<box>"; do
  eq "4. no prompt: ${c#* }" 0 "$(box "${c%% *}" rebase)"
done
printf 'hello | 10 | all+seats | all | hi\n' >"$L"; PROMPTS_LIST="$L" run "$t1" >/dev/null
eq "4. ...nor any other prompt; the same pane with no mark gets it" "0 0 1" "$(box c-067 hello) $(box c-068 hello) $(box c-062 hello)"
read_all c-050 g-051 c-001 c-060 a-059 c-061 c-062 c-063
run $((t0 + 1110)) >/dev/null; eq "4. ...the started one is asked 5 minutes after its start" 1 "$(box c-064 rebase)"

# 5: the last test, the push
read_all c-050 g-051 c-061 c-064; t2=$((t1 + 600)); S1="$SPOOL_ROOT/g-051/lifetime/push-master"; mkdir -p "$S1"; echo RUNNING >"$S1/status"
exec 7>"$S1/lock"; flock 7; tree_busy_mark "$W/c-050" "review-ready self-check"
out="$(run "$t2" 7>&-)"
has "5. a self-check runs: the prompt waits" "LATER c-050 rebase: its review-ready self-check runs" "$out"
has "5. a push runs: the prompt waits" "LATER g-051 rebase: its push runs" "$out"
tree_busy_drop "$W/c-050"; exec 7>&-; run $((t2 + 60)) >/dev/null
eq "5. the next run after the test asks both" "1 1" "$(box c-050 rebase) $(box g-051 rebase)"

# 6: broken lines, every send failing
read_all c-050 g-051 c-061 c-064 c-001; t3=$((t2 + 900))
{ echo 'fast | 4 | all | all | x'; echo 'no-text | 5 | all | all |'; echo 'who | 5 | everyone | all | x'
  echo 'Bad Name | 5 | all | all | x'; echo 'good | 5 | all | all | y'; echo 'good | 5 | all | all | z'; echo 'nums | 5 | all | all | {behind}'; } >"$L"
out="$(PROMPTS_LIST="$L" run "$t3")"; eq "6. broken lines: exit 0" 0 "$?"
has "6. an interval under 5 is skipped" "BAD line 1 skipped: fast: every must be 5..10080 minutes" "$out"
has "6. six broken lines, the good one ran" "bad=6" "$out"; eq "6. ...it arrived" 1 "$(box c-050 good)"
PROMPTS_LIST="$L" run $((t3 + 60)) >/dev/null
eq "6. the orchestrator is told once" 1 "$(grep -l 'list line 1 skipped' "$SPOOL_ROOT/c-001/inbox/"*.json | wc -l)"
for i in c-050 g-051 c-061 c-064; do read_all "$i"; rm -rf "${SPOOL_ROOT:?}/$i/inbox"; : >"$SPOOL_ROOT/$i/inbox"; done
out="$(run $((t3 + 900)))"; eq "6. every send fails: exit 1" 1 "$?"
has "6. ...and the line says so" "asked=0 unread=0 failed=4" "$out"; run $((t3 + 960)) >/dev/null
eq "6. ...the orchestrator is told once" 1 "$(grep -l 'every send failed' "$SPOOL_ROOT/c-001/inbox/"*.json | wc -l)"
for i in c-050 g-051 c-061 c-064; do rm -f "$SPOOL_ROOT/$i/inbox"; mkdir "$SPOOL_ROOT/$i/inbox"; done

# 7: two at once, the wake limit
t4=$((t3 + 1800)); run "$t4" >/dev/null & run "$t4" >/dev/null & wait %1 %2 2>/dev/null; run "$t4" >/dev/null
eq "7. two runs at once ask each agent once" "1 1 1 1" "$(box c-050 rebase) $(box g-051 rebase) $(box c-061 rebase) $(box c-064 rebase)"
read_all c-050 g-051 c-061 c-064
has "7. at most PROMPTS_WAKE_MAX agents a run" "asked=3" "$(PROMPTS_WAKE_MAX=3 run $((t4 + 300)))"
has "7. ...the rest in the next" "asked=1" "$(PROMPTS_WAKE_MAX=3 run $((t4 + 360)))"
t_done
