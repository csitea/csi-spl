#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_report_ci_red_note sends ONE note per red job per red streak
#          (spec 131 C2). Hermetic: `gh` is stubbed with canned API JSON (its
#          --jq runs through real jq), the sender is a stub that logs each
#          send, the repo is a throwaway git tree.
#   1. a red job over three ticks -> exactly 1 send, a blocker to the holder
#      on task dispatch-ci-red, naming the first red run, the last green and
#      the signature
#   2. the range lists only the commits that touch the job's tree (orc), in
#      <last green>..<first red>, not a hub commit and not an older orc one
#   3. a gate-fail-fast stopped job is no verdict: no note for it
#   4. a second job red -> 2 sends in all
#   5. the first job green -> one `green` send, its streak closed; the second
#      job, still red, sends nothing
#   6. the holder on another box -> nothing sent
#   7. a job whose runner was lost (no steps, no log, one annotation) is a red
#      (runner-lost, an infra red like a timeout) and the annotation is its
#      signature (dispatch holder, note 9a44e278)
#   8. the lane note (spec 133 action 7): a red job whose suspect commit a
#      lane branch of this box made (here through `rebase (finish) onto`)
#      sends that lane ONE note over three ticks - job, first FAIL line, run
#      link, its commit; a lane whose commit is outside the job's tree, and a
#      lane that only fast-forwarded to master, get nothing
#   9. the holder on another box: the lane note is still sent (box-local)
#  10. the job green again, then red from a new sha: one more lane note
#  11. the newest run read, then re-run: run 963 (orc green) closes orc; 963
#      running again -> 0 sends, the state files unchanged, the OK line names
#      963 and the head 962 (the high-water mark)
#  12. the re-run ends cancelled -> 0 sends, the same OK line
#  13. the re-run finishes, orc red -> ONE orc red note (an equal id is read)
#  14. no mark file (the first tick on a box) -> read as today, the mark written
#  15. the lane path: the same re-run on the R2 lane tree -> 0 lane notes, the
#      lane state unchanged
#  16. an exited lane (a row in this box's registry.retired.tsv, not live
#      again) gets no lane note and one `skip retired <id>` line; the holder
#      gets a re-open line for it; a live lane of the same red is still told
#      (the control: the skip is per id, not per red)
#  17. every suspect lane exited -> 0 lane notes; over two ticks the holder
#      gets the red note ("Suspect lane(s) <ids> retired") and ONE re-open
#      note naming both lanes
#  18. retired 30 h ago (quarantine over) is exited all the same; retired but
#      registered on this box again -> told, no re-open line
#   CONTROL a. the state file wiped before every tick -> 3 sends for 3 ticks
#              of the same red, so check 1 FAILS without the streak key
#   CONTROL b. the annotation hidden -> "no FAIL line", so check 7 FAILS
#              without the annotation fallback
#   CONTROL c. the lane state wiped before every tick -> 3 lane notes, so
#              check 8 FAILS without its key
#   CONTROL d. the lane branch deleted -> no lane note, so the lane is found
#              from its branch, not from the commit text
#   CONTROL e. the mark wiped before every tick of case 11 -> the re-run tick
#              sends the stale red again, so check 11 FAILS without the mark
#  THE REVERT BRANCH (spec 206 F5, row R07, SPL-7815). Each case has its own
#  repo and a bare temp origin (never master); every older case runs with
#  CI_RED_REVERT=0, so its counts are unchanged.
#  19. a red job past after_min (the repo cnf's 45), its range one lane's:
#      origin gets revert/<first red sha12>, ONE commit whose parent is the
#      first red and whose tree is the last green's; the holder gets "revert
#      branch ready ... fix within 15 min" (land_min 60 - 45), the lane its
#      note; a second tick sends and pushes nothing more
#  20. red 10 min (under 45): no branch; the same red with a cnf of
#      after_min 5 / land_min 25: the branch, "fix within 20 min"
#  21. the range adds a csi-spl-rdb/ migration (S8): no branch, the holder
#      told "fix forward"
#  22. the lane's brief has a Needs-owner-go: line: no branch (owner-go range)
#  23. that brief with an Owner-go: line naming a real HUM-10
#      message (review-go's rule passes it: rc 0, checked): still no
#      branch
#  24. a commit message of the range has a Needs-owner-go: line: no branch
#  24a. the range touches a key action (cnf env.box.review_go.owner_go_paths): no
#      branch; 24b. a brief and a message that only say DRY_RUN=0: the branch
#  25. the range is two lanes': no branch, "names 2 lanes"
#  26. CI_RED_REVERT=0: no branch, the red note still sent
#  27. a fix(orc) commit on master whose run is still running: no branch
#  28. no after_min in the cnf: no branch, one WARN line
#  CONTROL f. the scope check planted away (_crn_revert_scope returns 0):
#             cases 21..24 each get a branch, so each check FAILS without it
#  29. the streak closes (row R08's addition, SPL-8186; n=1 live:
#      revert/c8654cbc31ac stayed after 4480bbd34d went green): the first
#      green run of the job deletes revert/<first red sha12> from the remote
#      and its streak row; a second job whose open streak names the same
#      branch keeps it until that job is green too; a remote that refuses the
#      delete keeps the row, and the next green tick deletes it
#  CONTROL g. the delete planted away (_crn_revert_drop returns 0): the
#             branch stays after the green, so check 29 FAILS without it
#  THE EXCERPT, THE DIFF AND THE RE-OPEN NOTE (SPL-8331)
#  30. the lane note holds the log around its first FAIL line (60 lines of a
#      500-line log, the FAIL line and both neighbours in, the first and the
#      last line out, no timestamp), the --stat and the diff of the suspect
#      commit; the diff of a 2000-line commit is cut at the cnf's 8192 bytes
#      and says so
#  31. caps of 5 lines / 200 bytes / 300 bytes hold, the FAIL line stays in
#  32. a log with no FAIL line -> its end; no caps in the cnf -> the note is
#      sent, "(no excerpt" and "(no diff" in their place
#  33. an exited lane: the holder's blocker has "Re-open: lane <id>@<box>
#      (exited), issue <key>, brief <path>" of the generation that made the
#      commit, the excerpt and the diff; the holder on another box still gets
#      it, from this box, once over two ticks
#  34. the exited lane's branch is gone: found from its pushes.log
#  35. the exited lane's branch is kept, its reflog lacks the landed sha (the
#      push rebased it elsewhere): found from its pushes.log, one line
#  CONTROL h. _crn_exited planted to 1: no re-open line, so 33 FAILS without it
#  CONTROL i. the pushes.log removed: no re-open line, so 34 and
#             35 FAIL without it
#  LIVE LANE PUSHES.LOG (SPL-8351)
#  36. a live lane whose branch reflog lacks the landed sha (a land-train or
#      rebase land wrote a new sha) is found from its live pushes.log and gets
#      its lane note (no re-open line)
#  37. the live lane's branch is gone: still found from its live pushes.log
#  38. a live lane whose landed sha is in BOTH its branch reflog and its
#      pushes.log gets ONE lane note with the commit listed once (no duplicate)
#  CONTROL j. the live lane's pushes.log removed: 0 lane notes, so 36 and 37
#             FAIL without reading live pushes.log
#  THE DRILL'S OWN MARK, A LEASE MOVE (SPL-10271)
#  39, 40. a newer wf 10 run never hides a red drill, nor the other way round
#  41. a box with the old files: no old red told, the next drill run is read
#  42, 43. a red after a green another box saw is told; the same streak is not
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
FUNC="$PROJ_ROOT/src/bash/run/report-ci-red-note.func.sh"
GATE="$PROJ_ROOT/src/bash/run/report-ci-gate.func.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }

# --- the throwaway repo: base, an orc commit (the culprit), a hub commit ----
R="$T/repo"; mkdir -p "$R/csi-spl-orc" "$R/csi-spl-api"
g() { git -c user.name=t -c user.email=t@example.com -C "$R" "$@"; }
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
g init -q
echo 0 >"$R/csi-spl-orc/a"; g add -A; g commit -qm "orc: an older change"
echo 0 >"$R/README"; g add -A; g commit -qm "base"
GREEN=$(g rev-parse HEAD)
echo 1 >"$R/csi-spl-orc/a"; g commit -qam "orc: the culprit"
echo 1 >"$R/csi-spl-api/b"; g add -A; g commit -qm "hub: an unrelated change"
RED1=$(g rev-parse HEAD)
echo 2 >"$R/README"; g commit -qam "docs"
RED2=$(g rev-parse HEAD)

mkdir -p "$T/stub" "$T/api"
cat >"$T/stub/gh" <<'STUB'
#!/usr/bin/env bash
args=("$@"); jqf=""
for ((i = 0; i < ${#args[@]}; i++)); do [[ "${args[i]}" == "--jq" ]] && jqf="${args[i+1]}"; done
src=""
case "${args[0]}" in
  run) src="$GH_STUB_DIR/runs.json" ;;
  api)
    case "${args[1]}" in
      */runs/*/jobs) src="$GH_STUB_DIR/jobs-$(sed 's|.*/runs/\([0-9]*\)/jobs|\1|' <<<"${args[1]}").json" ;;
      */actions/jobs/[0-9]*[0-9]) src="$GH_STUB_DIR/job-${args[1]##*/}.json" ;;
      */jobs/*/logs) cat "$GH_STUB_DIR/log-$(sed 's|.*/jobs/\([0-9]*\)/logs|\1|' <<<"${args[1]}").txt" 2>/dev/null; exit 0 ;;
      */check-runs/*/annotations)
        src="$GH_STUB_DIR/ann-$(sed 's|.*/check-runs/\([0-9]*\)/annotations|\1|' <<<"${args[1]}").json"
        [[ -f "$src" ]] || src="$GH_STUB_DIR/ann-none.json" ;;
    esac ;;
esac
[[ -f "$src" ]] || { echo "gh: stub has no canned $src" >&2; exit 1; }
if [[ -n "$jqf" ]]; then jq -r "$jqf" "$src"; else cat "$src"; fi
STUB
cat >"$T/stub/send" <<'STUB'
#!/usr/bin/env bash
# one line per send: from to kind task, then the body on the next lines
args=("$@"); out="$CRN_SENT"
for ((i = 0; i < ${#args[@]}; i++)); do
  case "${args[i]}" in --from) f=${args[i+1]} ;; --to) t=${args[i+1]} ;; --kind) k=${args[i+1]} ;; --task) s=${args[i+1]} ;; --body) b=${args[i+1]} ;; esac
done
{ echo "SEND from=$f to=$t kind=$k task=$s"; echo "$b"; } >>"$out"
STUB
chmod +x "$T/stub/gh" "$T/stub/send"
echo '[]' >"$T/api/ann-none.json"

# runs <json rows...> - the canned run list, newest first
runs() { printf '[%s]\n' "$(IFS=,; echo "$*")" >"$T/api/runs.json"; }
row() { printf '{"databaseId":%s,"conclusion":"%s","createdAt":"2026-01-05T10:%02d:00Z","headSha":"%s","headBranch":"master"}' "$1" "$2" "$3" "$4"; }
jobs() { local id=$1; shift; printf '{"jobs":[%s]}\n' "$(IFS=,; echo "$*")" >"$T/api/jobs-$id.json"; }
job() { printf '{"id":%s,"name":"%s","conclusion":"%s"}' "$1" "$2" "$3"; }
ORC="orc: hermetic action tests 1/2"; HUB="hub: go test"
# 960 green (GREEN), 961 orc red (RED1), 962 orc red + hub stopped by fail-fast (RED2)
jobs 960 "$(job 9600 "$ORC" success)" "$(job 9601 "$HUB" success)"
jobs 961 "$(job 9610 "$ORC" failure)" "$(job 9611 "$HUB" success)"
jobs 962 "$(job 9620 "$ORC" failure)" "$(job 9621 "$HUB" failure)"
echo '[{"message":"gate fail-fast: stopped, so the next gate run starts; red in this run: orc"}]' >"$T/api/ann-9621.json"
printf '2026-01-05T10:00:01Z PASS: 1. something FAIL (never OK)\n2026-01-05T10:00:02Z FAIL: the handoff file is missing\n' >"$T/api/log-9610.txt"
runs "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"

export CRN_SENT="$T/sent"; : >"$CRN_SENT"
mkdir -p "$T/spool"
STATE="$T/state.tsv"
tick() {
  ( cd "${TREE:-$R}" && env PATH="$T/stub:$PATH" GH_STUB_DIR="$T/api" CI_RED_NOTE_STATE="$STATE" CI_RED_NOTE_HWM="${HWM:-$T/hwm}" \
      CI_RED_NOTE_LANE_STATE="${LSTATE:-$T/lane.tsv}" CI_RED_NOTE_TO="${TO:-c-900@b1}" CI_RED_NOTE_BOX=b1 CI_RED_NOTE_SEND="$T/stub/send" \
      SPOOL_ROOT="$T/spool" SPOOL_ID_QUARANTINE_H=24 CI_RED_REVERT="${REVERT:-0}" CI_RED_REVERT_STATE="$T/revert.tsv" \
      GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com PLANT="${PLANT:-}" \
      bash -c 'do_log() { echo "$*"; }; source "'"$GATE"'"; source "'"$FUNC"'"; eval "$PLANT"; do_report_ci_red_note' ) >"$T/out" 2>&1
}
sends() { grep -c '^SEND .*kind=blocker' "$CRN_SENT"; }
lanes() { grep -c '^SEND .*kind=note' "$CRN_SENT"; }

# --- 1. the same red over three ticks -> 1 send ------------------------------
tick; tick; tick
if [[ "$(sends)" == 1 ]] && grep -qx 'SEND from=c-900 to=c-900@b1 kind=blocker task=dispatch-ci-red' "$CRN_SENT" \
   && grep -q "^## CI red on master: $ORC" "$CRN_SENT" \
   && grep -q "Red since run 961 (sha ${RED1:0:8}" "$CRN_SENT" && grep -q "Last green: run 960 (sha ${GREEN:0:8})" "$CRN_SENT" \
   && grep -q 'Signature: FAIL: the handoff file is missing' "$CRN_SENT"; then
  pass "1. three ticks of the same red orc job: 1 blocker to the holder, first red 961, last green 960, the real FAIL line"
else
  fail "1. the red was not sent exactly once ($(sends) sends)"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi
# --- 2. the range: orc commits in GREEN..RED1 only ---------------------------
if grep -q -- '- [0-9a-f]* orc: the culprit' "$CRN_SENT" && ! grep -q 'hub: an unrelated change' "$CRN_SENT" \
   && ! grep -q 'orc: an older change' "$CRN_SENT"; then
  pass "2. the suspect list is the orc commit in last green..first red, not the hub commit nor an older orc one"
else
  fail "2. the suspect range is wrong"; sed 's/^/    | /' "$CRN_SENT"
fi
# --- 3. the fail-fast stopped hub job sent nothing ----------------------------
grep -q "CI red on master: $HUB" "$CRN_SENT" && fail "3. a job stopped by gate-fail-fast got a note" \
  || pass "3. the hub job gate-fail-fast stopped is no verdict: no note"

# --- 4. a second job red -> 2 ------------------------------------------------
jobs 963 "$(job 9630 "$ORC" failure)" "$(job 9631 "$HUB" failure)"
runs "$(row 963 failure 30 "$RED2")" "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
tick; tick
[[ "$(sends)" == 2 ]] && grep -q "CI red on master: $HUB" "$CRN_SENT" \
  && pass "4. a second red job (hub) adds exactly 1 send: 2 in all" \
  || { fail "4. want 2 sends, got $(sends)"; sed 's/^/    | /' "$CRN_SENT"; }

# --- 5. orc green again -> 1 green line, hub still red -> nothing -------------
jobs 964 "$(job 9640 "$ORC" success)" "$(job 9641 "$HUB" failure)"
runs "$(row 964 failure 40 "$RED2")" "$(row 963 failure 30 "$RED2")" "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
tick; tick
if [[ "$(sends)" == 3 ]] && grep -q "^CI green again on master: $ORC (run 964)" "$CRN_SENT" \
   && ! grep -qF "$ORC" "$STATE" && grep -qF "$HUB" "$STATE"; then
  pass "5. orc green: one green line, its streak closed; hub, still red, sends nothing (3 in all)"
else
  fail "5. want 3 sends with a green line, got $(sends)"; sed 's/^/    | /' "$CRN_SENT" "$STATE"
fi

# --- 6. the holder is on another box -> nothing --------------------------------
: >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"
TO=c-900@other tick
[[ "$(sends)" == 0 ]] && grep -q 'not on this box' "$T/out" \
  && pass "6. the holder on another box: nothing sent from this one" \
  || { fail "6. sent from a box that is not the holder's ($(sends))"; sed 's/^/    | /' "$T/out"; }

# --- CONTROL a. no streak key -> one send per tick ----------------------------
: >"$CRN_SENT"
runs "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
for _ in 1 2 3; do : >"$STATE"; : >"$T/hwm"; tick; done
[[ "$(sends)" == 3 ]] \
  && pass "CONTROL a. with the state wiped every tick the same red sends 3 times, so check 1 FAILS without the streak key" \
  || { fail "CONTROL a. want 3 sends without the state, got $(sends): check 1 proves nothing"; sed 's/^/    | /' "$T/out"; }

# --- 7. a lost runner: red, the annotation is the signature -------------------
LOST="The self-hosted runner lost communication with the server. Verify the machine is running and has a healthy network connection. Anything in your workflow that terminates the runner process, starves it for CPU/Memory, or blocks its network access can cause this error."
WUI="wui: browser e2e (mock, generated) 1/3"
jobs 970 "$(job 9700 "$WUI" success)"
jobs 971 "$(job 9710 "$WUI" failure)"
jq -n --arg m "$LOST" '[{annotation_level: "failure", message: $m}]' >"$T/api/ann-9710.json"
runs "$(row 971 failure 10 "$RED1")" "$(row 970 success 0 "$GREEN")"
: >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; tick
if [[ "$(sends)" == 1 ]] && grep -qF "Signature: The self-hosted runner lost communication with the server." "$CRN_SENT"; then
  pass "7. a lost runner (no log) is a red with the annotation as its signature"
else
  fail "7. lost runner: $(sends) sends"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi
# --- CONTROL b. the annotation hidden -> no signature ---------------------------
mv "$T/api/ann-9710.json" "$T/api/ann-9710.hidden"
: >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; tick
grep -q 'Signature: (no FAIL line in the job log, no failure annotation)' "$CRN_SENT" \
  && pass "CONTROL b. with the annotation hidden the note reads 'no FAIL line', so check 7 FAILS without the fallback" \
  || { fail "CONTROL b. the signature did not depend on the annotation"; sed 's/^/    | /' "$CRN_SENT"; }

# --- 8. the lane note --------------------------------------------------------
# R2: master at base; c-777 commits an orc fix on its branch, rebases it over
# a hub commit (reflog: commit, then rebase (finish) onto master) and lands
# it; g-888 lands a README commit; c-999 only fast-forwards to master.
R2="$T/repo2"; mkdir -p "$R2/csi-spl-orc" "$R2/csi-spl-api"
g2() { git -c user.name=t -c user.email=t@example.com -C "$R2" "$@"; }
g2 init -q -b master
echo 0 >"$R2/csi-spl-orc/a"; g2 add -A; g2 commit -qm "base"
G2=$(g2 rev-parse HEAD)
g2 checkout -qb c-777-orc-fix
echo 1 >"$R2/csi-spl-orc/a"; g2 commit -qam "orc: lane culprit"
g2 checkout -q master
echo 1 >"$R2/csi-spl-api/b"; g2 add -A; g2 commit -qm "hub: landed meanwhile"
g2 checkout -q c-777-orc-fix; g2 rebase -q master; g2 checkout -q master; g2 merge -q --ff-only c-777-orc-fix
g2 checkout -qb g-888-readme; echo 1 >"$R2/README"; g2 add -A; g2 commit -qm "docs: readme"
g2 checkout -q master; g2 merge -q --ff-only g-888-readme
g2 checkout -qb c-999-idle; g2 checkout -q master
R3=$(g2 rev-parse HEAD)
jobs 980 "$(job 9800 "$ORC" success)"
jobs 981 "$(job 9810 "$ORC" failure)"
printf '2026-01-05T10:00:02Z FAIL: lane case broke\n' >"$T/api/log-9810.txt"
echo '{"html_url":"https://ci.example.org/run/981/job/9810"}' >"$T/api/job-9810.json"
runs "$(row 981 failure 10 "$R3")" "$(row 980 success 0 "$G2")"
: >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; LS="$T/lane2.tsv"; : >"$LS"
TREE="$R2" LSTATE="$LS" tick; TREE="$R2" LSTATE="$LS" tick; TREE="$R2" LSTATE="$LS" tick
if [[ "$(lanes)" == 1 ]] && grep -qx 'SEND from=c-900 to=c-777 kind=note task=dispatch-ci-red' "$CRN_SENT" \
   && grep -q -- "- Job: $ORC" "$CRN_SENT" && grep -q -- '- First FAIL line: FAIL: lane case broke' "$CRN_SENT" \
   && grep -q -- '- Run: https://ci.example.org/run/981/job/9810' "$CRN_SENT" \
   && grep -qxE -- '- Last green: (run [0-9]+ \(sha [0-9a-f]+\)|none in the window)' "$CRN_SENT" \
   && grep -q -- '- [0-9a-f]* orc: lane culprit' "$CRN_SENT" && ! grep -q 'to=g-888\|to=c-999' "$CRN_SENT"; then
  pass "8. three ticks of a red: 1 note to the lane that made the suspect commit (via rebase finish), with job, FAIL line, run link; g-888 and c-999 nothing"
else
  fail "8. lane note: $(lanes) lane sends"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi
# --- 9. the holder elsewhere: the lane note is still sent ----------------------
: >"$CRN_SENT"; : >"$LS"
TO=c-900@other TREE="$R2" LSTATE="$LS" tick
[[ "$(lanes)" == 1 && "$(sends)" == 0 ]] && grep -q 'to=c-777 ' "$CRN_SENT" \
  && pass "9. the holder on another box: no holder note here, the lane note still goes to this box's lane" \
  || { fail "9. holder elsewhere: $(sends) holder, $(lanes) lane sends"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }
# --- 10. green, then red again from a new sha -> one more ------------------------
jobs 982 "$(job 9820 "$ORC" success)"
runs "$(row 982 success 20 "$R3")" "$(row 981 failure 10 "$R3")" "$(row 980 success 0 "$G2")"
: >"$CRN_SENT"; TREE="$R2" LSTATE="$LS" tick
[[ -s "$LS" ]] && fail "10. the green run left the lane key: $(cat "$LS")"
jobs 983 "$(job 9830 "$ORC" failure)"
echo '{"html_url":"https://ci.example.org/run/983/job/9830"}' >"$T/api/job-9830.json"
runs "$(row 983 failure 30 "$R3")" "$(row 982 success 20 "$G2")" "$(row 981 failure 10 "$R3")" "$(row 980 success 0 "$G2")"
TREE="$R2" LSTATE="$LS" tick; TREE="$R2" LSTATE="$LS" tick
[[ "$(lanes)" == 1 ]] && grep -q -- '- Run: https://ci.example.org/run/983/job/9830' "$CRN_SENT" \
  && pass "10. green closes the lane key; a new red streak tells the lane once more" \
  || { fail "10. new red: $(lanes) lane sends"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }
# --- CONTROL c. no lane key -> one note per tick -------------------------------
runs "$(row 981 failure 10 "$R3")" "$(row 980 success 0 "$G2")"
: >"$CRN_SENT"
for _ in 1 2 3; do : >"$LS"; : >"$T/hwm"; TREE="$R2" LSTATE="$LS" tick; done
[[ "$(lanes)" == 3 ]] \
  && pass "CONTROL c. with the lane state wiped every tick the lane gets 3 notes, so check 8 FAILS without the key" \
  || { fail "CONTROL c. want 3 lane notes, got $(lanes): check 8 proves nothing"; sed 's/^/    | /' "$T/out"; }
# --- 11. the newest run read, then re-run: the high-water mark ------------------
# snap / same - copy the state files, then compare them after a tick
snap() { for f in "$STATE" "$1" "$T/hwm"; do cp "$f" "$f.snap"; done; }
same() { local f; for f in "$STATE" "$1" "$T/hwm"; do cmp -s "$f" "$f.snap" || return 1; done; }
OKOLD='OK ci-red-note: newest finished run 962 is older than run 963 already read; nothing sent'
rerun() {
  jobs 963 "$(job 9630 "$ORC" success)" "$(job 9631 "$HUB" success)"
  runs "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
  : >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; : >"$T/lane.tsv"; tick
  runs "$(row 963 success 30 "$RED2")" "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
  [[ -n "${1:-}" ]] && : >"$T/hwm"
  tick
  runs "$(row 963 "" 30 "$RED2")" "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
}
rerun
c11=$(sends); snap "$T/lane.tsv"; tick
if [[ "$c11" == 2 && "$(sends)" == 2 ]] && grep -q "^CI green again on master: $ORC (run 963)" "$CRN_SENT" \
   && same "$T/lane.tsv" && grep -qxF "$OKOLD" "$T/out"; then
  pass "11. 963 closed orc; 963 re-run (running): 0 sends, state files unchanged, OK line names 963 and the head 962"
else
  fail "11. re-run: $c11 then $(sends) sends"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi
# --- 12. the re-run ends cancelled ------------------------------------------------
runs "$(row 963 cancelled 30 "$RED2")" "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
tick
[[ "$(sends)" == 2 ]] && same "$T/lane.tsv" && grep -qxF "$OKOLD" "$T/out" \
  && pass "12. the re-run cancelled: 0 sends, the same OK line" \
  || { fail "12. cancelled re-run: $(sends) sends"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }
# --- 13. the re-run finishes, orc red -> one red note -----------------------------
jobs 963 "$(job 9630 "$ORC" failure)" "$(job 9631 "$HUB" success)"
runs "$(row 963 failure 30 "$RED2")" "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
tick
[[ "$(sends)" == 3 && "$(grep -c "^## CI red on master: $ORC" "$CRN_SENT")" == 2 && "$(cat "$T/hwm")" == 963 ]] \
  && pass "13. the re-run finished red: ONE orc red note (the equal id 963 is read)" \
  || { fail "13. finished re-run: $(sends) sends"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }
# --- 14. no mark file -> read as today ----------------------------------------------
runs "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
rm -f "$T/hwm"; : >"$STATE"; : >"$CRN_SENT"; tick
[[ "$(sends)" == 1 && "$(cat "$T/hwm" 2>/dev/null)" == 962 ]] && grep -q "Red since run 961" "$CRN_SENT" \
  && pass "14. no mark file: read as today (1 send), the mark then holds 962" \
  || { fail "14. no mark: $(sends) sends, mark '$(cat "$T/hwm" 2>/dev/null)'"; sed 's/^/    | /' "$T/out"; }
# --- 15. the lane path: the same re-run on R2 -----------------------------------------
jobs 984 "$(job 9840 "$ORC" success)"
runs "$(row 981 failure 10 "$R3")" "$(row 980 success 0 "$G2")"
: >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; : >"$LS"
TO=c-900@other TREE="$R2" LSTATE="$LS" tick
runs "$(row 984 success 40 "$R3")" "$(row 981 failure 10 "$R3")" "$(row 980 success 0 "$G2")"
TO=c-900@other TREE="$R2" LSTATE="$LS" tick
runs "$(row 984 "" 40 "$R3")" "$(row 981 failure 10 "$R3")" "$(row 980 success 0 "$G2")"
c15=$(lanes); snap "$LS"; TO=c-900@other TREE="$R2" LSTATE="$LS" tick
[[ "$c15" == 1 && "$(lanes)" == 1 ]] && same "$LS" \
  && grep -qxF 'OK ci-red-note: newest finished run 981 is older than run 984 already read; nothing sent' "$T/out" \
  && pass "15. the lane path: the re-run of 984 sends 0 lane notes, the lane state unchanged" \
  || { fail "15. lane re-run: $c15 then $(lanes) lane notes"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }
runs "$(row 981 failure 10 "$R3")" "$(row 980 success 0 "$G2")"
# --- CONTROL e. the mark wiped before every tick of case 11 -> the stale red again ---
rerun wipe
ce=$(sends); : >"$T/hwm"; tick
(( $(sends) - ce >= 1 )) \
  && pass "CONTROL e. with the mark wiped every tick the re-run sends $(( $(sends) - ce )) stale note(s), so check 11 FAILS without the mark" \
  || { fail "CONTROL e. the re-run sent nothing without the mark: check 11 proves nothing"; sed 's/^/    | /' "$T/out"; }
# --- CONTROL d. no lane branch -> no lane note -----------------------------------
g2 branch -qD c-777-orc-fix
: >"$CRN_SENT"; : >"$LS"; : >"$T/hwm"; TREE="$R2" LSTATE="$LS" tick
[[ "$(lanes)" == 0 ]] \
  && pass "CONTROL d. the c-777 branch deleted: no lane note, so the lane comes from its branch reflog" \
  || { fail "CONTROL d. a lane was told without its branch ($(lanes))"; sed 's/^/    | /' "$CRN_SENT"; }

# --- 16..18. retired lanes (SPL-6447) ----------------------------------------------
# R4: c-555 and c-666 each land an orc commit; both are suspects of run 991.
R4="$T/repo4"; mkdir -p "$R4/csi-spl-orc"
g4() { git -c user.name=t -c user.email=t@example.com -C "$R4" "$@"; }
g4 init -q -b master
echo 0 >"$R4/csi-spl-orc/a"; g4 add -A; g4 commit -qm "base"
G4=$(g4 rev-parse HEAD)
g4 checkout -qb c-555-old; echo 1 >"$R4/csi-spl-orc/a"; g4 commit -qam "orc: retired lane change"
g4 checkout -q master; g4 merge -q --ff-only c-555-old
g4 checkout -qb c-666-live; echo 2 >"$R4/csi-spl-orc/a"; g4 commit -qam "orc: live lane change"
g4 checkout -q master; g4 merge -q --ff-only c-666-live
H4=$(g4 rev-parse HEAD)
jobs 990 "$(job 9900 "$ORC" success)"
jobs 991 "$(job 9910 "$ORC" failure)"
printf '2026-01-05T10:00:02Z FAIL: retired case broke\n' >"$T/api/log-9910.txt"
echo '{"html_url":"https://ci.example.org/run/991/job/9910"}' >"$T/api/job-9910.json"
runs "$(row 991 failure 10 "$H4")" "$(row 990 success 0 "$G4")"
RET="$T/spool/registry.retired.tsv"
ret() { printf '%s\tclaude\t%%1\t/wt/%s\t20260101T000000Z\t%s\tc-001\n' "$1" "$1" "$(date -u -d "-$2 hours" +%Y%m%dT%H%M%SZ)" >>"$RET"; }
t4() { : >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; : >"$LS"; TREE="$R4" LSTATE="$LS" tick; }
: >"$RET"; ret c-555 1
t4
if [[ "$(lanes)" == 1 ]] && grep -q 'to=c-666 kind=note' "$CRN_SENT" && ! grep -q 'to=c-555' "$CRN_SENT" \
   && [[ "$(grep -c '^- Re-open: lane ' "$CRN_SENT")" == 1 ]] && grep -q '^- Re-open: lane c-555@b1 (exited)' "$CRN_SENT" \
   && grep -q '^skip retired c-555: ' "$T/out" && ! grep -q 'skip retired c-666' "$T/out" \
   && ! grep -q 'Suspect lane(s)' "$CRN_SENT"; then
  pass "16. c-555 retired 1 h ago: no lane note, one 'skip retired c-555' line; the holder a re-open line for it; live c-666 still told; no dead-lanes line"
else
  fail "16. retired lane: $(lanes) lane notes"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi
ret c-666 2
t4; TREE="$R4" LSTATE="$LS" tick
if [[ "$(lanes)" == 0 && "$(sends)" == 2 && "$(grep -c '^Suspect lane(s) c-555, c-666 retired' "$CRN_SENT")" == 1 \
   && "$(grep -c '^## CI red on master, its lane has exited: re-open: ' "$CRN_SENT")" == 1 \
   && "$(grep -c '^- Re-open: lane c-\(555\|666\)@b1 (exited)' "$CRN_SENT")" == 2 ]]; then
  pass "17. every suspect lane retired: 0 lane notes; over 2 ticks the holder gets 'Suspect lane(s) c-555, c-666 retired' once and one re-open note naming both"
else
  fail "17. all retired: $(lanes) lane notes, $(sends) blockers"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi
: >"$RET"; ret c-555 30; ret c-666 1
printf 'b1: c-666@b1\tclaude\n' >"$T/spool/registry.tsv"
t4
if [[ "$(lanes)" == 1 ]] && grep -q 'to=c-666 kind=note' "$CRN_SENT" && ! grep -q 'skip retired c-666\|Re-open: lane c-666' "$T/out" "$CRN_SENT" \
   && grep -q '^- Re-open: lane c-555@b1 (exited)' "$CRN_SENT"; then
  pass "18. retired 30 h ago: a re-open line, no lane note; retired but registered here again: told, no re-open line"
else
  fail "18. quarantine over / registered again: $(lanes) lane notes"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi
rm -f "$T/spool/registry.tsv"; : >"$RET"

# --- 19..28. the revert branch (spec 206 F5, row R07) ---------------------------
# mk <name> <lane> <path> <msg> [<lane> <path> <msg> ...] - repo $RV_D with a
# bare temp origin $RV_O: "base" on master is the last green ($RV_G); each lane
# commits <path> on its branch <lane>-fix and fast-forwards master; the head
# is the first red ($RV_H).
rg() { git -c user.name=t -c user.email=t@example.com -C "$RV_D" "$@"; }
mk() {
  RV_D="$T/rv-$1" RV_O="$T/rv-$1.git"; shift
  git init -q --bare "$RV_O"; mkdir -p "$RV_D/csi-spl-orc"
  rg init -q -b master; rg remote add origin "$RV_O"
  echo 0 >"$RV_D/csi-spl-orc/a"; rg add -A; rg commit -qm "base"
  RV_G=$(rg rev-parse HEAD)
  while (( $# >= 3 )); do
    rg checkout -qb "$1-fix"; mkdir -p "$(dirname "$RV_D/$2")"; echo "$1" >>"$RV_D/$2"; rg add -A; rg commit -qm "$3"
    rg checkout -q master; rg merge -q --ff-only "$1-fix"; shift 3
  done
  RV_H=$(rg rev-parse HEAD)
}
# brief <lane> <text> - the lane's lifetime brief in the test spool
brief() { mkdir -p "$T/spool/$1/lifetime"; printf '%s\n' "$2" >"$T/spool/$1/lifetime/brief.md"; }
# rvtick [<when>] - one tick with the revert on, runs 995 (red, $RV_H) / 994 (green, $RV_G)
rvtick() {
  local t="${1:-2026-01-05T10:10:00Z}"
  jobs 995 "$(job 9950 "$ORC" failure)"; jobs 994 "$(job 9940 "$ORC" success)"
  runs "${RV_RUN:+$RV_RUN,}$(row 995 failure 10 "$RV_H" | sed "s/2026-01-05T10:10:00Z/$t/")" "$(row 994 success 0 "$RV_G")"
  : >"$STATE"; : >"$T/hwm"; : >"$LS"
  REVERT="${REVERT:-1}" TREE="$RV_D" LSTATE="$LS" tick
}
rvbr() { git -C "$RV_O" rev-parse -q --verify "refs/heads/revert/${RV_H:0:12}"; }
fresh() { : >"$CRN_SENT"; : >"$T/revert.tsv"; }
LS="$T/lane-rv.tsv"
CLEAN='## Do
1. Fix the orc test.'

# 19. one lane, red long past 45 min
mk c19 c-711 csi-spl-orc/a "fix(orc, SPL-9001): lane change"; brief c-711 "$CLEAN"; fresh; rvtick
br=$(rvbr); c19=$(grep -c '^## CI red .* min: revert branch ready' "$CRN_SENT")
if [[ -n "$br" && "$(git -C "$RV_O" rev-list --count "$RV_H..$br")" == 1 && "$(git -C "$RV_O" rev-parse "$br^")" == "$RV_H" \
   && "$(git -C "$RV_O" rev-parse "$br^{tree}")" == "$(rg rev-parse "$RV_G^{tree}")" && "$c19" == 1 ]] \
   && grep -q 'fix within 15 min or this revert lands' "$CRN_SENT" \
   && grep -qx 'SEND from=c-900 to=c-711 kind=note task=dispatch-ci-red' "$CRN_SENT" \
   && grep -q 'a revert of your commits is ready' "$CRN_SENT" && grep -q 'Fix within 15 min' "$CRN_SENT" \
   && git -C "$RV_O" log -1 --format=%B "$br" | grep '^Lay-What: ' >/dev/null; then
  REVERT=1 TREE="$RV_D" LSTATE="$LS" tick
  if [[ "$(grep -c 'revert branch ready' "$CRN_SENT")" == 1 && "$(rvbr)" == "$br" ]]; then
    pass "19. one lane, red past 45 min: revert/${RV_H:0:12} = 1 commit on the first red with the last green tree; holder + lane told 'fix within 15 min'; a 2nd tick adds nothing"
  else fail "19. the second tick sent or pushed again"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; fi
else
  fail "19. no pure revert branch (br='$br', ready=$c19)"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi

# 20. under after_min, then a cnf with a lower after_min
mk c20 c-712 csi-spl-orc/a "fix(orc): young change"; brief c-712 "$CLEAN"; fresh
rvtick "$(date -u -d '-10 min' +%Y-%m-%dT%H:%M:%SZ)"
young=$(rvbr); grep -q 'red 10 min, under 45: no revert yet' "$T/out"; y=$?
printf 'env:\n  ops_alarms:\n    ci_red_revert:\n      after_min: 5\n      land_min: 25\n' >"$T/cnf-5.yaml"
fresh; CI_RED_REVERT_CNF="$T/cnf-5.yaml" rvtick "$(date -u -d '-10 min' +%Y-%m-%dT%H:%M:%SZ)"
if [[ -z "$young" && "$y" == 0 && -n "$(rvbr)" ]] && grep -q 'fix within 20 min' "$CRN_SENT"; then
  pass "20. red 10 min: no branch under the cnf's 45; a cnf of after_min 5 / land_min 25 makes it, 'fix within 20 min'"
else
  fail "20. young='$young' y=$y now='$(rvbr)'"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
fi

# refused <label> - no branch, one 'no revert branch' blocker naming <why>
refused() {
  if [[ -z "$(rvbr)" && "$(grep -c '^## CI red .* min: no revert branch' "$CRN_SENT")" == 1 ]] && grep -q -- "$2" "$CRN_SENT"; then
    pass "$1"
  else
    fail "$1: branch='$(rvbr)'"; sed 's/^/    | /' "$CRN_SENT" "$T/out"
  fi
}
mk c21 c-713 csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql "feat(rdb): a migration"; brief c-713 "$CLEAN"; fresh; rvtick
refused "21. the range adds a csi-spl-rdb/ migration: no branch, the holder told 'fix forward'" 'touches csi-spl-rdb/.*fix forward'
mk c22 c-714 csi-spl-orc/a "fix(orc): lane change"; brief c-714 $'## Do\n1. Fix it.\nNeeds-owner-go: a sign-in change'; fresh; rvtick
refused "22. the lane's brief has a Needs-owner-go: line: no branch (owner-go range)" "owner-go range: the brief of c-714 .*Needs-owner-go: a sign-in change"
MID=6b1f2c3d-0000-4000-8000-00000000abcd
mkdir -p "$T/spool/c-900/archive"
printf '{"msg_id":"%s","from":"HUM-10"}\n' "$MID" >"$T/spool/c-900/archive/x-${MID:0:8}.json"
mk c23 c-715 csi-spl-orc/a "fix(orc): lane change"; brief c-715 $'## Do\n1. Fix it.\nNeeds-owner-go: a sign-in change\nOwner-go: '"$MID"; fresh; rvtick
OGO=$(cd "$PROJ_ROOT/.." && SPOOL_ROOT="$T/spool" bash -c 'source csi-spl-orc/src/bash/run/spl-review-go.func.sh; _spl_review_go_owner_go "$1" c-900 "$2" "$3" "$4" >/dev/null; echo $?' _ "$T/spool/c-715/lifetime/brief.md" "$RV_D" "$RV_G" "$RV_H")
[[ "$OGO" == 0 ]] && pass "23a. review-go's rule passes that brief (rc 0: a valid Owner-go: HUM-10 message)" \
  || fail "23a. the rule did not pass the Owner-go brief (rc $OGO): 23 proves nothing"
refused "23. a Needs-owner-go: line with a valid Owner-go: line: still no branch" 'owner-go range: the brief of c-715'
mk c24 c-716 csi-spl-orc/a $'fix(orc): lane change\n\nNeeds-owner-go: a sign-in change'; brief c-716 "$CLEAN"; fresh; rvtick
refused "24. a commit message has a Needs-owner-go: line: no branch" "owner-go range: a commit message says 'Needs-owner-go: a sign-in change'"
mk c24a c-722 csi-spl-iac/src/bash/run/gcp-sa-key-rotate.func.sh "fix(iac): lane change"; brief c-722 "$CLEAN"; fresh; rvtick
refused "24a. the range touches a key action (the cnf path list): no branch" 'owner-go range: the change touches csi-spl-iac/src/bash/run/gcp-sa-key-rotate.func.sh'
mk c24b c-723 csi-spl-orc/a "fix(orc): run the cron with DRY_RUN=0"; brief c-723 $'## Do\n1. Run with DRY_RUN=0, then apply.'; fresh; rvtick
[[ -n "$(rvbr)" ]] && pass "24b. RED CONTROL: a brief and a commit message that only say DRY_RUN=0 / apply hold nothing: the branch" \
  || { fail "24b. words alone: no branch"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }
mk c25 c-717 csi-spl-orc/a "fix(orc): one" c-718 csi-spl-orc/b "fix(orc): two"; brief c-717 "$CLEAN"; brief c-718 "$CLEAN"; fresh; rvtick
refused "25. the range is two lanes': no branch" 'names 2 lanes (c-717,c-718)'

# 26. the undo switch
mk c26 c-719 csi-spl-orc/a "fix(orc): lane change"; brief c-719 "$CLEAN"; fresh; REVERT=0 rvtick
[[ -z "$(rvbr)" && "$(sends)" == 1 ]] && ! grep -q 'revert' "$CRN_SENT" \
  && pass "26. CI_RED_REVERT=0: no branch, the one red note still sent" \
  || { fail "26. undo switch: branch='$(rvbr)' $(sends) sends"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }

# 27. a fix on master whose run is still running
mk c27 c-720 csi-spl-orc/a "fix(orc): lane change"; brief c-720 "$CLEAN"
echo fixed >"$RV_D/csi-spl-orc/a"; rg commit -qam "fix(orc): the real fix"; FIX=$(rg rev-parse HEAD)
fresh; RV_RUN="$(row 996 "" 20 "$FIX")" rvtick
[[ -z "$(rvbr)" ]] && grep -q 'a fix on master has no finished run yet' "$T/out" && ! grep -q 'revert branch' "$CRN_SENT" \
  && pass "27. a fix(orc) commit whose run is still running holds the revert" \
  || { fail "27. pending fix: branch='$(rvbr)'"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }

# 28. no value in the cnf
mk c28 c-721 csi-spl-orc/a "fix(orc): lane change"; brief c-721 "$CLEAN"; : >"$T/cnf-none.yaml"
fresh; CI_RED_REVERT_CNF="$T/cnf-none.yaml" rvtick
[[ -z "$(rvbr)" ]] && grep -q 'WARN ci-red-revert: no after_min / land_min' "$T/out" \
  && pass "28. no after_min in the cnf: no branch, one WARN line (no default in code)" \
  || { fail "28. no cnf: branch='$(rvbr)'"; sed 's/^/    | /' "$T/out"; }

# CONTROL f. the scope check planted away: 21..24 each get a branch
cf=0
for c in c21:c-713 c22:c-714 c23:c-715 c24:c-716; do
  RV_D="$T/rv-${c%%:*}" RV_O="$T/rv-${c%%:*}.git"; RV_H=$(rg rev-parse HEAD); RV_G=$(rg rev-parse HEAD~1)
  fresh; PLANT='_crn_revert_scope() { return 0; }' rvtick
  [[ -n "$(rvbr)" ]] && cf=$((cf + 1))
done
[[ "$cf" == 4 ]] \
  && pass "CONTROL f. with _crn_revert_scope planted to 0 the migration, the two briefs and the message each get a branch (4/4), so 21..24 FAIL without it" \
  || fail "CONTROL f. only $cf of 4 got a branch without the scope check: 21..24 prove less"

# 29. the streak closes: the first green run deletes the revert branch
# gtick - one tick whose newest run (997) is green on the orc job at $RV_G
gtick() {
  jobs 997 "$(job 9970 "$ORC" success)"
  runs "$(row 997 success 30 "$RV_G")" "$(row 995 failure 10 "$RV_H")" "$(row 994 success 0 "$RV_G")"
  : >"$STATE"; : >"$T/hwm"; : >"$LS"
  REVERT=1 TREE="$RV_D" LSTATE="$LS" tick
}
mk c29 c-722 csi-spl-orc/a "fix(orc, SPL-9002): lane change"; brief c-722 "$CLEAN"; fresh; rvtick
b29=$(rvbr)
printf 'hub: go test\t%s\tprepared revert/%s\n' "$RV_H" "${RV_H:0:12}" >>"$T/revert.tsv"
gtick; shared=$(rvbr); r29=$(cut -f1 "$T/revert.tsv" | paste -sd,)
awk -F'\t' '$1 != "hub: go test"' "$T/revert.tsv" >"$T/r29" && mv "$T/r29" "$T/revert.tsv"
printf '%s\t%s\tprepared revert/%s\n' "$ORC" "$RV_H" "${RV_H:0:12}" >>"$T/revert.tsv"
gtick; gone=$(rvbr)
if [[ -n "$b29" && "$shared" == "$b29" && "$r29" == "hub: go test" && -z "$gone" && ! -s "$T/revert.tsv" ]] \
   && grep -q "OK ci-red-revert: the streak is green: revert/${RV_H:0:12} deleted from origin" "$T/out"; then
  pass "29. the job green again: revert/${RV_H:0:12} deleted from the remote and its row gone; while another job's open streak names it, it stays"
else
  fail "29. green delete: made='$b29' shared='$shared' rows='$r29' after='$gone'"; sed 's/^/    | /' "$T/out" "$T/revert.tsv"
fi
# a remote that refuses the delete keeps the row; the next green tick deletes it
mk c29b c-723 csi-spl-orc/a "fix(orc): lane change"; brief c-723 "$CLEAN"; fresh; rvtick
printf '#!/bin/sh\nwhile read -r o n r; do case "$n" in 0000000000000000000000000000000000000000) echo "no delete" >&2; exit 1;; esac; done\n' >"$RV_O/hooks/pre-receive"
chmod +x "$RV_O/hooks/pre-receive"
gtick; held=$(rvbr); kept=$(wc -l <"$T/revert.tsv"); grep -q "WARN ci-red-revert: revert/${RV_H:0:12} not deleted from origin" "$T/out"; w=$?
rm -f "$RV_O/hooks/pre-receive"; gtick
[[ -n "$held" && "$kept" == 1 && "$w" == 0 && -z "$(rvbr)" && ! -s "$T/revert.tsv" ]] \
  && pass "29. a refused delete keeps the branch and its row (one WARN); the next green tick deletes both" \
  || { fail "29. refused delete: held='$held' rows=$kept warn=$w after='$(rvbr)'"; sed 's/^/    | /' "$T/out"; }

# CONTROL g. the delete planted away: the branch stays after the green
mk c29g c-724 csi-spl-orc/a "fix(orc): lane change"; brief c-724 "$CLEAN"; fresh; rvtick
PLANT='_crn_revert_drop() { return 0; }' gtick
[[ -n "$(rvbr)" ]] \
  && pass "CONTROL g. with _crn_revert_drop planted to 0 the branch stays after the green, so 29 FAILS without the delete" \
  || fail "CONTROL g. the branch went without _crn_revert_drop: 29 proves less"

# --- 30..35. the excerpt, the diff, the re-open note (SPL-8331) --------------------
# R5: c-801 (live) lands one orc commit: a 2000-line file. Run 999 red, 998 green.
R5="$T/repo5"; mkdir -p "$R5/csi-spl-orc"
g5() { git -c user.name=t -c user.email=t@example.com -C "$R5" "$@"; }
g5 init -q -b master
echo 0 >"$R5/csi-spl-orc/a"; g5 add -A; g5 commit -qm "base"
G5=$(g5 rev-parse HEAD)
g5 checkout -qb c-801-big; seq -f 'big line %g' 2000 >"$R5/csi-spl-orc/big"; g5 add -A; g5 commit -qm "fix(orc, SPL-9100): a big change"
g5 checkout -q master; g5 merge -q --ff-only c-801-big
H5=$(g5 rev-parse HEAD)
jobs 998 "$(job 9980 "$ORC" success)"; jobs 999 "$(job 9990 "$ORC" failure)"
echo '{"html_url":"https://ci.example.org/run/999/job/9990"}' >"$T/api/job-9990.json"
log5() { seq 500 | sed -e "s/^/2026-01-05T10:00:02.1234567Z step /" -e "s/step 250\$/$1/" >"$T/api/log-9990.txt"; }
t5() {
  runs "$(row 999 failure 10 "$H5")" "$(row 998 success 0 "$G5")"
  : >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; : >"$T/lane5.tsv"; TREE="$R5" LSTATE="$T/lane5.tsv" tick
}
# block <n> <to> - the n-th fenced block (1 the log, 2 the diff) of the send to <to>
block() {
  awk -v n="$1" -v to="to=$2" '/^SEND /{ on = ($3 == to); f = 0; next }
    on && /^~~~~~~~~/{ f++; next } on && f == 2 * n - 1' "$CRN_SENT"
}
log5 'FAIL: the big case broke'
t5
block 1 c-801 >"$T/b1"; block 2 c-801 >"$T/b2"
if [[ "$(lanes)" == 1 && "$(wc -l <"$T/b1")" == 60 ]] && grep -qx 'FAIL: the big case broke' "$T/b1" \
   && grep -qx 'step 249' "$T/b1" && grep -qx 'step 251' "$T/b1" && ! grep -qxE 'step (1|500)' "$T/b1" && ! grep -q '2026-01-05T' "$T/b1" \
   && grep -qE '^ csi-spl-orc/big +\| 2000 \++$' "$T/b2" && grep -qx '+big line 1' "$T/b2" && ! grep -qx '+big line 2000' "$T/b2" \
   && grep -qE '^\[cut at 8192 of [0-9]+ bytes: git show <sha>\]$' "$T/b2" && (( $(wc -c <"$T/b2") < 8192 + 80 )); then
  pass "30. the lane note: 60 of 500 log lines around the FAIL line, the commit's --stat and its diff cut at 8192 bytes"
else
  fail "30. excerpt $(wc -l <"$T/b1") lines, diff $(wc -c <"$T/b2") bytes"; head -c 3000 "$CRN_SENT" | sed 's/^/    | /'; sed 's/^/    | /' "$T/out"
fi
export CI_RED_NOTE_EXCERPT_LINES=5 CI_RED_NOTE_DIFF_BYTES=300
t5; block 1 c-801 >"$T/b1"; block 2 c-801 >"$T/b2"; n31=$(wc -l <"$T/b1")
CI_RED_NOTE_EXCERPT_LINES=60 CI_RED_NOTE_EXCERPT_BYTES=200 t5; block 1 c-801 >"$T/b3"
unset CI_RED_NOTE_EXCERPT_LINES CI_RED_NOTE_DIFF_BYTES
if [[ "$n31" == 5 ]] && grep -qx 'FAIL: the big case broke' "$T/b1" && grep -q '^\[cut at 300 of ' "$T/b2" && (( $(wc -c <"$T/b2") < 300 + 80 )) \
   && grep -qx 'FAIL: the big case broke' "$T/b3" && (( $(wc -c <"$T/b3") <= 200 )); then
  pass "31. caps of 5 lines, 200 bytes and 300 diff bytes hold, the FAIL line stays in"
else
  fail "31. $n31 lines, $(wc -c <"$T/b3") log bytes, $(wc -c <"$T/b2") diff bytes"; sed 's/^/    | /' "$T/b1" "$T/b3" "$T/b2"
fi
log5 'step 250'
t5; block 1 c-801 >"$T/b1"
CI_RED_REVERT_CNF="$T/cnf-none.yaml" t5
if grep -qx 'step 500' "$T/b1" && [[ "$(wc -l <"$T/b1")" == 60 && "$(lanes)" == 1 ]] \
   && grep -q '^(no excerpt: cnf env.ops_alarms.ci_red_note' "$CRN_SENT" && grep -q '^(no diff: cnf env.ops_alarms.ci_red_note' "$CRN_SENT"; then
  pass "32. no FAIL line: the last 60 log lines; no caps in the cnf: the note still goes, saying there is no excerpt and no diff"
else
  fail "32. $(wc -l <"$T/b1") lines, $(lanes) lane notes"; sed 's/^/    | /' "$T/b1" "$T/out"
fi
log5 'FAIL: the big case broke'
# c-801 exits: two generations of the id, the older one made the commit
gen() { mkdir -p "$T/spool/.retired/c-801.$1/lifetime/push-master"; echo "$2" >"$T/spool/.retired/c-801.$1/lifetime/issue"; echo "# brief $2" >"$T/spool/.retired/c-801.$1/lifetime/brief.md"; }
gen 20200101T000000Z SPL-9100; gen 20990101T000000Z SPL-9999
: >"$RET"; ret c-801 1
reopen() { grep -c '^## CI red on master, its lane has exited: re-open: ' "$CRN_SENT"; }
LINE33="- Re-open: lane c-801@b1 (exited), issue SPL-9100, brief $T/spool/.retired/c-801.20200101T000000Z/lifetime/brief.md"
TO=c-900@other t5; TO=c-900@other TREE="$R5" LSTATE="$T/lane5.tsv" tick
block 1 c-900@other >"$T/b1"; block 2 c-900@other >"$T/b2"
if [[ "$(lanes)" == 0 && "$(sends)" == 1 && "$(reopen)" == 1 ]] && grep -qxF -- "$LINE33" "$CRN_SENT" \
   && grep -q 'do_spl_spawn_enqueue' "$CRN_SENT" && grep -qx 'FAIL: the big case broke' "$T/b1" && grep -qx '+big line 1' "$T/b2"; then
  pass "33. an exited lane: the holder (on another box) gets one blocker over 2 ticks: lane, issue key, the right generation's brief, the log and the diff"
else
  fail "33. $(lanes) lane notes, $(sends) blockers, $(reopen) re-open"; head -c 3000 "$CRN_SENT" | sed 's/^/    | /'; sed 's/^/    | /' "$T/out"
fi
TO=c-900@other PLANT='_crn_exited() { return 1; }' t5
[[ "$(reopen)" == 0 ]] \
  && pass "CONTROL h. with _crn_exited planted to 1 there is no re-open note, so 33 FAILS without it" \
  || fail "CONTROL h. a re-open note without _crn_exited: 33 proves less"
g5 branch -qD c-801-big
echo "2026-01-05T10:00:00Z $G5..$H5" >"$T/spool/.retired/c-801.20200101T000000Z/lifetime/push-master/pushes.log"
TO=c-900@other t5
[[ "$(reopen)" == 1 && "$(lanes)" == 0 ]] && grep -qxF -- "$LINE33" "$CRN_SENT" \
  && pass "34. the branch gone: the lane is found from its retired pushes.log, the same re-open line" \
  || { fail "34. branch gone: $(reopen) re-open"; head -c 2000 "$CRN_SENT" | sed 's/^/    | /'; sed 's/^/    | /' "$T/out"; }
g5 branch -q c-801-big "$G5"
TO=c-900@other t5
[[ "$(reopen)" == 1 && "$(lanes)" == 0 && "$(grep -cxF -- "$LINE33" "$CRN_SENT")" == 1 ]] && [[ "$(g5 log -g --format=%H c-801-big --)" != *"$H5"* ]] \
  && pass "35. the branch kept, the landed sha not in its reflog: the lane is found from its retired pushes.log, one re-open line" \
  || { fail "35. branch kept: $(reopen) re-open, $(lanes) lane notes"; head -c 2000 "$CRN_SENT" | sed 's/^/    | /'; sed 's/^/    | /' "$T/out"; }
rm "$T/spool/.retired/c-801.20200101T000000Z/lifetime/push-master/pushes.log"
TO=c-900@other t5
[[ "$(reopen)" == 0 ]] \
  && pass "CONTROL i. no pushes.log: no re-open note, so 34 and 35 FAIL without it" \
  || fail "CONTROL i. a re-open note without the pushes.log: 34 and 35 prove less"

# --- 36..38. live lane found from its pushes.log (SPL-8351) ------------------
# R6: c-802 commits on c-802-fix, then lands via rebase/land-train onto M6 as
# H6 so c-802-fix's reflog holds only the pre-rebase sha and H6 is only in
# c-802/lifetime/push-master/pushes.log. c-803 lands H7 in both reflog and log.
R6="$T/repo6"; mkdir -p "$R6/csi-spl-orc"
g6() { git -c user.name=t -c user.email=t@example.com -C "$R6" "$@"; }
g6 init -q -b master
echo 0 >"$R6/csi-spl-orc/a"; g6 add -A; g6 commit -qm "base"
G6=$(g6 rev-parse HEAD)
g6 checkout -qb c-802-fix; echo 1 >"$R6/csi-spl-orc/a"; g6 commit -qam "fix(orc, SPL-9201): train land"
P6=$(g6 rev-parse HEAD)
g6 checkout -q master; echo 1 >"$R6/README"; g6 add -A; g6 commit -qm "docs: moved master"
M6=$(g6 rev-parse HEAD)
g6 cherry-pick "$P6" >/dev/null
H6=$(g6 rev-parse HEAD)
g6 checkout -qb c-803-both; echo 1 >"$R6/csi-spl-orc/b"; g6 add -A; g6 commit -qam "fix(orc, SPL-9202): both reflog and log"
g6 checkout -q master; g6 merge -q --ff-only c-803-both
H7=$(g6 rev-parse HEAD)
jobs 1000 "$(job 10000 "$ORC" success)"
jobs 1001 "$(job 10010 "$ORC" failure)"
jobs 1002 "$(job 10020 "$ORC" failure)"
printf '2026-01-05T10:00:02Z FAIL: live pushes.log case broke\n' >"$T/api/log-10010.txt"
printf '2026-01-05T10:00:02Z FAIL: both reflog and pushes.log broke\n' >"$T/api/log-10020.txt"
echo '{"html_url":"https://ci.example.org/run/1001/job/10010"}' >"$T/api/job-10010.json"
echo '{"html_url":"https://ci.example.org/run/1002/job/10020"}' >"$T/api/job-10020.json"
: >"$RET"
printf 'b1: c-802@b1\tclaude\nb1: c-803@b1\tclaude\n' >"$T/spool/registry.tsv"
mkdir -p "$T/spool/c-802/lifetime/push-master" "$T/spool/c-803/lifetime/push-master"
echo "2026-01-05T10:00:00Z $M6..$H6" >"$T/spool/c-802/lifetime/push-master/pushes.log"
echo "2026-01-05T10:05:00Z $H6..$H7" >"$T/spool/c-803/lifetime/push-master/pushes.log"
t6() {
  runs "$(row "$1" failure 10 "$2")" "$(row 1000 success 0 "$3")"
  : >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; : >"$T/lane6.tsv"; TREE="$R6" LSTATE="$T/lane6.tsv" tick
}
t6 1001 "$H6" "$G6"
block 1 c-802 >"$T/b1"; block 2 c-802 >"$T/b2"
if [[ "$(lanes)" == 1 && "$(reopen)" == 0 ]] && grep -qx 'SEND from=c-900 to=c-802 kind=note task=dispatch-ci-red' "$CRN_SENT" \
   && [[ "$(g6 log -g --format=%H c-802-fix --)" != *"$H6"* ]] \
   && grep -q -- "- ${H6:0:7} fix(orc, SPL-9201): train land" "$CRN_SENT" \
   && grep -qx 'FAIL: live pushes.log case broke' "$T/b1" && grep -q 'csi-spl-orc/a' "$T/b2"; then
  pass "36. live lane whose branch reflog lacks the landed sha: found from its live pushes.log, gets 1 lane note and no re-open"
else
  fail "36. live pushes.log (branch kept): $(lanes) lane notes, $(reopen) re-open"; head -c 2500 "$CRN_SENT" | sed 's/^/    | /'; sed 's/^/    | /' "$T/out"
fi
g6 branch -qD c-802-fix
t6 1001 "$H6" "$G6"
if [[ "$(lanes)" == 1 && "$(reopen)" == 0 ]] && grep -qx 'SEND from=c-900 to=c-802 kind=note task=dispatch-ci-red' "$CRN_SENT" \
   && grep -q -- "- ${H6:0:7} fix(orc, SPL-9201): train land" "$CRN_SENT"; then
  pass "37. live lane whose branch is gone: still found from its live pushes.log, gets 1 lane note"
else
  fail "37. live pushes.log (branch gone): $(lanes) lane notes, $(reopen) re-open"; head -c 2000 "$CRN_SENT" | sed 's/^/    | /'; sed 's/^/    | /' "$T/out"
fi
jobs 1001 "$(job 10010 "$ORC" success)"
t6 1002 "$H7" "$H6"
awk '/^SEND .*to=c-803 /{on=1;next} /^SEND /{on=0} on{print}' "$CRN_SENT" >"$T/note38"
if [[ "$(lanes)" == 1 && "$(reopen)" == 0 ]] && grep -qx 'SEND from=c-900 to=c-803 kind=note task=dispatch-ci-red' "$CRN_SENT" \
   && [[ "$(grep -c -- "- ${H7:0:7} fix(orc, SPL-9202): both reflog and log" "$T/note38")" == 1 ]] \
   && [[ "$(grep -c -- "^${H7:0:7} fix(orc, SPL-9202): both reflog and log\$" "$T/note38")" == 1 ]]; then
  pass "38. both reflog and live pushes.log match: 1 lane note, commit listed once (no duplicate)"
else
  fail "38. both match: $(lanes) lane notes"; head -c 2500 "$CRN_SENT" | sed 's/^/    | /'; sed 's/^/    | /' "$T/out"
fi
jobs 1001 "$(job 10010 "$ORC" failure)"
rm "$T/spool/c-802/lifetime/push-master/pushes.log"
t6 1001 "$H6" "$G6"
[[ "$(lanes)" == 0 ]] \
  && pass "CONTROL j. no live pushes.log: 0 lane notes, so 36 and 37 FAIL without reading live pushes.log" \
  || { fail "CONTROL j. got $(lanes) lane notes without live pushes.log: 36 and 37 prove less"; sed 's/^/    | /' "$CRN_SENT"; }
rm -f "$T/spool/registry.tsv"

# --- 39..43: the drill's own mark, and the open row a lease move left (SPL-10271)
# cron <ci|drill> - one run through the drill's real cron script (a copy; the
# ci-red-note-cron.sh next to it is a stub that runs the action), or the
# action with its own default files, both under one XDG_STATE_HOME
CS="$T/xdg/csi-spl"; DRILL="db restore drill"; mkdir -p "$T/cron"
cp "${CRN_DRILL_CRON:-$PROJ_ROOT/../csi-spl-orc/src/bash/scripts/restore-drill-red-note-cron.sh}" "$T/cron/drill.sh"
cat >"$T/cron/ci-red-note-cron.sh" <<'STUB'
cd "$CRN_REPO" && PATH="$CRN_STUB:$PATH" bash -c 'do_log() { echo "$*"; }; source "$CRN_GATE"; source "$CRN_FUNC"; do_report_ci_red_note'
STUB
cron() {
  local s=ci-red-note-cron.sh; [[ "$1" == drill ]] && s=drill.sh
  env -u CI_RED_NOTE_STATE -u CI_RED_NOTE_HWM XDG_STATE_HOME="$T/xdg" CRN_REPO="$R" CRN_STUB="$T/stub" CRN_GATE="$GATE" CRN_FUNC="$FUNC" GH_STUB_DIR="$T/api" \
    CI_RED_NOTE_TO=c-900@b1 CI_RED_NOTE_BOX=b1 CI_RED_NOTE_SEND="$T/stub/send" CI_RED_NOTE_LANES=0 CI_RED_REVERT=0 SPOOL_ROOT="$T/spool" bash "$T/cron/$s" >"$T/out" 2>&1
}
one() { jobs "$1" "$(job "${1}0" "$2" "$3")"; runs "$(row "$1" "$3" "${4:-10}" "$RED1")"; }
wipe_xdg() { rm -rf "$T/xdg"; : >"$CRN_SENT"; }
want() { # <label> <want sends>
  [[ "$(sends)" == "$2" ]] && pass "$1: $2 blocker(s)" || { fail "$1: want $2 blocker(s), got $(sends)"; sed 's/^/    | /' "$CRN_SENT" "$T/out"; }
}
wipe_xdg; one 1100 "$DRILL" success; cron drill; one 1102 "$ORC" success; cron ci; one 1101 "$DRILL" failure; cron drill
want "39. a red drill run older than the wf 10 run already read" 1
wipe_xdg; one 1111 "$ORC" success; cron ci; one 1113 "$DRILL" success; cron drill; one 1112 "$ORC" failure; cron ci
want "40. a red wf 10 run older than the drill run already read" 1
# 41. the first run on a box with the old files: the shared mark stands for the drill
wipe_xdg; mkdir -p "$CS"; echo 1122 >"$CS/ci-red-note.hwm"; : >"$CS/restore-drill-red-note.tsv"; one 1121 "$DRILL" failure
cron drill; want "41a. the first run after the update, a red the shared mark had passed" 0
one 1123 "$DRILL" failure; cron drill; cron drill; want "41b. the next drill run still red" 1
for m in "" "not a run id"; do
  wipe_xdg; mkdir -p "$CS"; [[ -n "$m" ]] && echo "$m" >"$CS/ci-red-note.hwm"; cron drill; want "41c. shared mark '$m' (none, or text): the red is read" 1
done
# 42. box b1 opens a row, the lease goes to b2 while the job is green and red
# again (only b2 ticks as the holder), then comes back
runs "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
: >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"; tick
jobs 965 "$(job 9650 "$ORC" success)"; jobs 966 "$(job 9660 "$ORC" failure)"
runs "$(row 966 failure 30 "$RED2")" "$(row 965 success 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
TO=c-900@b2 tick; want "42a. the first red, then a tick of a box that is not the holder" 1
tick; tick; want "42b. the lease is back: the red after a newer green is told once" 2
[[ "$(cut -f3 "$STATE")" == 966 ]] && pass "42c. one open row, of run 966" || fail "42c. the state: $(cat "$STATE")"
# 43. an old row of the SAME streak: nothing, with or without a run id in it
for m in 961 "" x; do
  printf '%s\t%s\t%s\n' "$ORC" "${RED1:0:8}" "$m" >"$STATE"; : >"$T/hwm"; : >"$CRN_SENT"
  runs "$(row 962 failure 20 "$RED2")" "$(row 961 failure 10 "$RED1")" "$(row 960 success 0 "$GREEN")"
  tick; want "43. an old row (run '$m') of a red still open" 0
done

if [[ $fails -eq 0 ]]; then
  echo "PASS: all report-ci-red-note.tst.sh assertions"
else
  echo "FAIL: $fails assertion(s) in report-ci-red-note.tst.sh"
fi
[[ $fails -eq 0 ]]
