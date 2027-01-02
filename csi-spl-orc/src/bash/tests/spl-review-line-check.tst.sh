#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_line_check (refactor round 11 row 06) on fixture
# journals in a temp dir, never a real one.
#   1. red control: a journal holding only `git diff --stat` (the r10-09
#      shape; its OUTPUT lists the test file) -> MISSING, exit 3; one holding
#      the run -> OK 1 of 1, exit 0
#   2. a log on another box is refused (exit 2, names the box), never read
#   3. the three journal shapes: claude tool_use input, a vibe journal dir with
#      the command in a JSON-encoded arguments string, grok arguments;
#      go test <pkg> and pnpm run <script> are names too
#   4. a name is matched whole: `xgit-prune-...` is not `git-prune-...`
#  26. csi-web's mocha tests (SPL-8961, SPL-8930: a-681's PASS named `mocha
#      test-110.spool-embed + test-111.offerings` -> MISSING names no test).
#      Red controls (old: names no test, exit 3; SYNTAX FAIL on box-b): that
#      ran: with `npx mocha test/test-110.spool-embed.spec.js` in the log, a
#      `*.spec.js` by basename, `mocha test/` (a dir), flags and a value flag
#      -> OK; REVIEW_LINE_SYNTAX=1 on box-b -> SYNTAX OK. Controls, exit 3:
#      the same lines with no mocha call in the log, the name only in a grep
#      or an echo of mocha, another spec file run, `x.spec.js.bak`
#  28. Python unittests (SPL-10210): `test_x.py` or `python3 -m unittest
#      [flags] <test_*>` in ran:, either form in the log -> OK. Red controls
#      (old: names no test, exit 3; SYNTAX FAIL on box-b). Controls, exit 3:
#      a claim that never ran, or was only read, echoed, compiled or written
#      in a here-document; `-m unittest` with no module; `-k test_x`; another
#      *.py script; the name only in an aside
#   5. refusals: no line, no log:, a ran: naming no test (on a commit that
#      touches code), an unreadable log
#   6. a vibe store compacted after the line was written (journal file gone,
#      the run only in chunks/*.json, whole-file JSON): the session dir and the
#      gone journal file both read the store -> OK; control: chunks holding the
#      test only in tool output -> MISSING; a gone file outside a vibe store
#      is still refused
#   8b. an agy fallback seat (spec 184 section 10, SPL-6757; owner msg
#      d3d760e2): a-218, registered agy, names claude while its
#      lifetime/agy-fallback.json says effective_vendor claude -> SYNTAX OK;
#      RED CONTROLS no record, a record with no model, a record that says
#      agy, and grok on that seat -> SYNTAX FAIL; control: agy stays valid
#   7. agy transcripts: `args.CommandLine` of a `run_command` tool call, JSON-
#      quoted in transcript.jsonl, plain in transcript_full.jsonl -> OK;
#      control: the test only in tool output, or another tool -> MISSING
#   8. a log on another box with REVIEW_LINE_SYNTAX=1 (refactor round 12 row
#      02): the line's format and reviewer are checked here, rc 0 + the peer
#      query; malformed (short sha, ids differ, vendor not the id's, a
#      registry row of another vendor, ran: naming no test on a code commit,
#      no read:) -> rc 1;
#      without the flag still exit 2, now with the query to run on that box
#   9. a log not readable as this user (bug round 5 row 01): read through
#      `sudo -n -u <owner>`, the owner from the passwd home the path is under
#      -> OK; controls: sudo -n refused -> exit 1 naming the owner and the
#      command; a readable log never calls sudo
#  10. one session, the reviewer checked here (bug round 5 row 02): (a) a log:
#      dir holding 2 session dirs (the store root) -> exit 1, names the count;
#      control: one session dir of it -> OK; (b) a header reviewer that is no
#      agent id, or is not the log: owner -> SYNTAX FAIL, exit 1, on this box
#  11. the log is the reviewer's own session (bug round 8 row 01): a vibe
#      session dir or journal FILE whose meta.json names m-901, cited by m-902
#      -> FATAL belongs to agent m-901, exit 1; control m-902 -> OK; a claude
#      project slug of c-901 cited by c-902 -> FATAL; an agy brain whose seed
#      names a-901 first but says its id is a-902 (a takeover) -> OK for
#      a-902, FATAL for a-901; an agy brain mapped only by
#      last_conversations.json -> FATAL for another id, OK for its own
#  12. a WUI commit's review runs the e2e files the map selects (SPL-3438,
#      CI failures panel I11): a fixture repo whose commit restyles a component
#      that tests/e2e/foo-pane.test.mjs covers. Red control: ran: names only
#      another e2e file (the c834c655f review shape) -> MISSING e2e
#      foo-pane.test.mjs, exit 3, also with REVIEW_LINE_SYNTAX=1 -> SYNTAX
#      FAIL; ran: names it and the log ran it -> OK, the selection printed;
#      a commit that touches no WUI file asks for no e2e file; a sha that is
#      no commit in the repo is void -> FATAL exit 1, SYNTAX FAIL on box-b.
#      SPL-6978: ran: names only tests/unit/foo-pane.test.mjs (the e2e
#      file's basename) -> MISSING e2e, exit 3 (was OK); a
#      csi-spl-wui/tests/e2e/ or ./tests/e2e/ path -> OK.
#      SPL-7010 N1: a path that runs on past `.test.mjs` (`.bak`, `.mjsx`) or
#      starts mid-word (`my.tests/e2e/`) is no e2e path -> MISSING e2e, also
#      SYNTAX FAIL from box-b (was OK). N2: ran: names tests/e2e/foo-pane.test.mjs,
#      the log ran only tests/unit/foo-pane.test.mjs -> MISSING, exit 3 (was
#      OK 1 of 1); control: a bare-basename entry still matches that log.
#      SPL-9067 (SPL-8976 a-540, SPL-9005 a-963): ran: names the e2e file bare
#      as an operand of run-e2e-tests.mjs after a tests/e2e/ list, the log ran
#      it so -> OK 2 of 2, exit 0, SYNTAX OK from box-b (was MISSING e2e,
#      exit 3); controls, each MISSING exit 3: the log never ran the bare
#      name, the log ran it only as tests/unit/, the bare name sits outside the
#      runner call (`node --test foo-pane.test.mjs`)
#  13. a FAIL verdict (spec 157 Rule 1, SPL-4251; g-161 had to write `grok
#      PASS ... read: JUDGMENT FAIL W1`, msg 95d5ed90): red control: a FAIL
#      header naming W1 -> OK on this box and SYNTAX OK from box-b (was
#      SYNTAX FAIL); control: a FAIL naming no W<n> defect, or a verdict
#      that is neither PASS nor FAIL -> SYNTAX FAIL, rc 1
#  14. a `test-*.sh` suite named in ran: is a test name (g-153's SPL-4570 line:
#      its test-pre-push-review-line.sh was never looked for). Red control: the
#      log lacks test-x.sh -> MISSING, exit 3; the log ran it -> OK; controls:
#      latest-x.sh, a test-dir/ parent and a test-lib.inc.sh helper are no test
#      names; test-z.tst.sh counts once; the OK/FAIL line lists the names
#  15. the check's own command is no run (SPL-5116, c-785 N1). Red controls: a
#      repeated check, and a log whose only command is the check -> MISSING;
#      the line posted, committed or partial -> MISSING; controls: a real run
#      beside the line in one command or one bash -c -> OK; the documented
#      limit: a name inside another command (grep, cat, echo) still counts
#  16. the box-free commit-message form (SPL-5634: the commit-message sweep
#      bans a box shorthand and a /home/<user>/ path): `review: m-160 mistral
#      ... | log: m-160:~/j16.jsonl`, m-160 in this box's registry, the log
#      under HOME -> OK 1 of 1; red controls: a bare id with no registry row
#      here -> exit 2 (another box), SYNTAX OK with REVIEW_LINE_SYNTAX=1; a
#      registered id whose `~/` log is under no home here (ids are reused
#      across boxes: g-314@sat had retired rows on the other box) -> exit 2,
#      SYNTAX OK with REVIEW_LINE_SYNTAX=1, never FATAL not readable; a
#      header and log: in different forms -> SYNTAX FAIL; a log whose only
#      command is the check of the box-free line -> MISSING (its text is cut)
#  17. a docs-only sha needs no test (bug round 22 row 01, rulebook 2.7.4 asks
#      `ran: none` there). Red control (exit 3 / SYNTAX FAIL before the fix):
#      `ran: none` and a ran: of commands only, on the docs-only fixture
#      commit (a.md) -> DOCS-ONLY, OK 0 of 0, exit 0; the same from box-b
#      with REVIEW_LINE_SYNTAX=1 -> SYNTAX OK. Controls: the code commit
#      (y.sh) -> MISSING, exit 3, and SYNTAX FAIL; a review branch whose head
#      is docs but whose range from origin/master holds code -> MISSING; a
#      branch of docs commits only (*.md, csi-spl-doc/) -> OK; the same head
#      once on master is its own commit -> OK; the log is still the
#      reviewer's own (another agent's -> FATAL); a rename of code into
#      csi-spl-doc/ or to *.md (c-492 R7 W1: git diff lists only the new
#      path) -> MISSING
#  18. one sha, one e2e selection on every box (SPL-6852: b398c9e3a selected 11
#      files on one box, 5 on another whose origin/master predated the fork
#      point). A review sha on a branch off master c1; box B's origin/master is
#      c0 (stale, before c1, which restyles OtherPane), box C's is fresh. Red
#      control (the old merge-base(origin/master, sha)): B selects
#      other.test.mjs too. Now both select foo-pane.test.mjs alone, B's stale
#      ref measured from origin's tip; origin unreadable -> a NOTE, this box's
#      ref
#  19. a `run-all-tests.sh` suite in ran: is a checked test name. Red control
#      (old names): the log ran it -> MISSING ran: names no test, exit 3; now
#      OK 1 of 1; the log lacks it -> MISSING run-all-tests.sh, exit 3
#  20. a ran: action (`./run -a do_x`) or script (`*.py`, a non-test `*.sh`)
#      is checked like a test, plain git/gh reads are not (SPL-6852, g-571's
#      docs-only line printed OK 0 of 0 for ~20 commands). Red control (old
#      names): the docs-only line whose log lacks the action and the script ->
#      OK 0 of 0, exit 0; now MISSING each, exit 3; the log ran them -> OK 2 of
#      2; an action alone on a code commit still names no test -> exit 3
#  21. a review a rotation split over two sessions names both logs (SPL-6956,
#      R7 of SPL-6896). Red control (old: the first log alone was read): two
#      logs of m-159, one test run in each -> OK 2 of 2; controls: the same
#      line with one log -> MISSING, exit 3; a second log of m-160 -> SYNTAX
#      FAIL, exit 1 (also from box-b with REVIEW_LINE_SYNTAX=1); a second log
#      that is a store root of 2 sessions -> exit 1; a WUI commit's mapped e2e
#      files run one per log -> OK, one log -> MISSING e2e. Red control (R7
#      W1, old: REFUSED exit 2): a second log on box-b, of m-159 or m-160, or
#      box-free, checked on box-a -> SYNTAX FAIL, exit 1
#  22. a read of a `*.log` file is no run (SPL-6956, c-001 269b9f5a: R7 r2 of
#      SPL-6898 grep-ed prepush-r2.log of another session). Red control (old:
#      OK 1 of 1): a log whose only mention of the test is `grep ... <test>
#      prepush.log`, a `cat x.log | grep`, a `bash -c "tail x.log | grep"`, a
#      `sed ... < x.log`, a `jq x.log | sort`, a `.log` command that does not
#      parse (R7 N1, N2) -> MISSING, exit 3; controls: `bash <test> 2>&1 | tee
#      x.log` and `bash <test> > x.log; grep ok x.log` -> OK
#      SPL-10319: `go test -run 'A|B' ./x > y.log` -> OK. Red controls (old: the
#      quotes were lost, the | read as a pipe -> MISSING, exit 3)
#  23. a grok session compacted after the line was written (SPL-7949, c-003
#      353ff8c3: g-014's PASS on SPL-7877 went 6 of 6 -> 0 of 6 when its
#      commands moved from chat_history.jsonl to compaction/segment_*.md).
#      Red control (old: chat_history.jsonl alone was read): the runs only in
#      the segments, one a multi-line command with a blank line, one a
#      `monitor` command -> OK 3 of 3, for chat_history.jsonl and for the
#      session dir. Controls: a name only in the segment's summary, its
#      System or Human turn, the Assistant's prose, a Function output, or a
#      quoted turn header out of sequence inside an output -> MISSING each,
#      exit 3; a `compaction/` beside another vendor's journal is not read
#  24. the CODE seat of a two-seat review leaves the e2e files to the TESTS
#      seat (SPL-8794; a-709's PASS on SPL-8739 was held). Red controls (old:
#      MISSING e2e, exit 3): `NOT RUN tests/e2e/<f>: TESTS half, <slug>` in
#      read:, alone and in a-709's comma list, with a `Review-Half: CODE`
#      brief -> E2E-HALF, exit 0; no brief of this sha, and box-b's syntax
#      check -> exit 0 with a NOTE. Controls, all still exit 3: no NOT RUN
#      entry, no slug, a tests/unit/ path, one of two files left out, a
#      ONE-seat brief, a TESTS-half brief, a slug that is not the brief's
#      Review-Pair:; a ran: name the log lacks stays MISSING. SPL-8918: a
#      slug that is not the Review-Pair: but whose dispatch brief (<slug>.md
#      or hand-<box>-<slug>.md) is a TESTS half naming the sha (the half
#      re-placed) -> E2E-HALF, exit 0; that brief a CODE half or of another
#      sha -> MISSING, exit 3
#  27. a whole test set cited from CI (SPL-9277): `CI <run> job <id>` in ran:
#      is read from the API, every job (SPL-9652; a stub here). Red control (old: the cite is
#      not looked at): a run of another sha, a red job, a red sibling shard,
#      a missing shard, a cancelled run, a run in progress, a red run whose
#      cited job is green, a mapped job, an unknown job, no job id -> MISSING
#      CI naming the job, exit 3, SYNTAX FAIL from box-b; gh silent -> FATAL.
#      A green one -> CI-OK. A cite alone: OK for a change with no test file,
#      exit 3 when it touches one. Controls: a box test the log lacks stays
#      MISSING beside a good cite; a line that cites nothing never calls gh;
#      each suite name the check knows is a job name of wf 10
#  25. c-486's TESTS line (SPL-8944, SPL-8611): a go test claim matches a log
#      command by its -run pattern (quotes stripped) and packages, whatever
#      the other flags and their order; a name only inside a ( ... ) aside of
#      ran: is no claim. Red control (old: MISSING hub-pg.tst.sh, MISSING go
#      test AuthReplica, exit 3) -> OK 1 of 1; controls: a script named outside
#      the aside and never run, another -run pattern, a package not run ->
#      MISSING, exit 3
#      The e2e names are read after the asides are cut too (a-243's FAIL W1 on
#      3bac055d4b). Red controls: a *.tst.sh run with a tests/e2e/ path only in
#      an aside (old: MISSING foo-pane.test.mjs, exit 3) -> OK 1 of 1; a WUI
#      commit whose selected e2e file, by path or as a bare runner operand, is
#      only in an aside (old: OK, exit 0) -> MISSING e2e, exit 3
#  29. the cost of one chk call (SPL-10288): a BASH_ENV trace counts the run
#      files it sources -> at most 10 (the cost was bash reading ~880 files per
#      call, not processes: 120 against 76). CONTROL: IN_ORC_RUN empty -> over
#  30. the e2e selection of a sha is kept in a file (SPL-10462): the map runs
#      once for three checks; each input changed, a failed unpack or map, a
#      file not whole, another user's or in an open folder -> it runs again;
#      old files go; the same verdict with and without the file
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# SPL-10288: source the check's own two run files, not all ~880: each chk call
# paid for that load (cost check: section 29)
export IN_ORC_RUN="spl-review-line-check spl-review-line-shown"

# the line's sha must be a commit (SPL-3438): one commit touching no WUI file
R0="$T/repo0"; mkdir -p "$R0"; echo a >"$R0/a.md"
git -C "$R0" init -q && git -C "$R0" add a.md && git -C "$R0" -c user.name=t -c user.email=t@example.com commit -qm a
SHA="$(git -C "$R0" rev-parse HEAD)"
# the fixtures name lanes under /opt/csi/csi-spl-wt: pin the worktree root (else
# derived from this checkout, SPL-5527, which differs on a CI runner)
chk() { SNIPPET='do_spl_review_line_check' in_orc SPOOL_WT_ROOT=/opt/csi/csi-spl-wt REVIEW_LINE_BOX=box-a SPOOL_ROOT="$T" REVIEW_LINE_REPO="$R0" REVIEW_LINE_E2E_KEEP="$T/keep" "$@" 2>&1; }
line() { echo "review: m-159@${3:-box-a} mistral PASS $SHA ran: $1 | read: 9 PASS | log: m-159@${3:-box-a}:$2"; }
# a commit touching code (bug round 22 row 01): only there is a ran: naming no
# test refused; $SHA (a.md) is docs-only and accepts it
echo 'echo y' >"$R0/y.sh"; git -C "$R0" add y.sh && git -C "$R0" -c user.name=t -c user.email=t@example.com commit -qm y
CSHA="$(git -C "$R0" rev-parse HEAD)"
cline() { local l; l="$(line "$@")"; echo "${l/ PASS $SHA / PASS $CSHA }"; }
TST=csi-spl-orc/src/bash/tests/git-prune-round-branches.tst.sh

# 1. red control ---------------------------------------------------------------
J="$T/stat.jsonl"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git diff --stat origin/master"}}]}}' \
  '{"type":"user","message":{"content":[{"type":"tool_result","content":" '"$TST"' | 40 +++\n 1 file changed"}]}}' >"$J"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$J")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING git-prune-round-branches.tst.sh"* ]] \
  && pass "1. a journal with only git diff --stat -> MISSING, exit 3" || fail "1. diff-stat journal (rc $rc: $out)"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"cd /x && bash '"$TST"'"}}]}}' >>"$J"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$J")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "1. the same journal holding the run -> OK 1 of 1, exit 0" || fail "1. run journal (rc $rc: $out)"
out="$(chk REVIEW_LINE="Some subject body
$(line "bash $TST" "$J")")"; rc=$?
[[ $rc -eq 0 ]] && pass "1. the line is found inside a whole commit body" || fail "1. body (rc $rc: $out)"

# 2. another box ---------------------------------------------------------------
out="$(chk REVIEW_LINE="$(line "bash $TST" "/nonexistent/j.jsonl" box-b)")"; rc=$?
[[ $rc -eq 2 && "$out" == *"'box-b'"* && "$out" == *"'box-a'"* ]] && pass "2. a log on box-b is refused on box-a, exit 2" || fail "2. other box (rc $rc: $out)"
out="$(SNIPPET='do_spl_review_line_check' in_orc REVIEW_LINE_BOX= SPOOL_BOX_TAG=box-b REVIEW_LINE="$(line "bash $TST" "$J")" 2>&1)"; rc=$?
[[ $rc -eq 2 ]] && pass "2. this box defaults to SPOOL_BOX_TAG" || fail "2. SPOOL_BOX_TAG (rc $rc: $out)"

# 3. vibe dir, grok, go test, pnpm run -----------------------------------------
V="$T/vibe/journal"; mkdir -p "$V"
printf '%s\n' '{"parts":[{"arguments_json":"{\"command\": \"cd api && go test -count=1 ./cmd/spool/\"}","name":"bash"}]}' >"$V/0001.jsonl"
printf '%s\n' '{"call":{"arguments":{"command":"pnpm --dir csi-spl-wui run typecheck && node --test tests/unit/cleancode.test.mjs"}}}' >"$V/0002.jsonl"
out="$(chk REVIEW_LINE="$(line "go test -count=1 ./cmd/spool/; pnpm run typecheck; node --test tests/unit/cleancode.test.mjs" "$V")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 3 of 3"* ]] && pass "3. a vibe journal dir: go test, pnpm run, *.test.mjs -> OK 3 of 3" || fail "3. vibe (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(line "go test ./internal/store/; pnpm run lint" "$V")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING go test ./internal/store/"* && "$out" == *"MISSING pnpm run lint"* ]] \
  && pass "3. a package or script not run is MISSING" || fail "3. vibe missing (rc $rc: $out)"
G="$T/chat_history.jsonl"
printf '%s\n' '{"role":"assistant","tool_calls":[{"function":{"name":"run_terminal_command","arguments":"{\"command\":\"go test ./cmd/spool/ -run TestRepoEdit; cd api && go vet ./... && true\"}"}}]}' >"$G"
printf '%s\n' '{"role":"tool","content":"ok hub_repo_edit_test.go"}' >>"$G"
out="$(chk REVIEW_LINE="$(line "go test ./cmd/spool/ hub_repo_edit_test.go" "$G")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING hub_repo_edit_test.go"* && "$out" == *"1 of 2"* ]] \
  && pass "3. grok arguments: go test found, a *_test.go only in tool output MISSING" || fail "3. grok (rc $rc: $out)"

# 4. whole names ---------------------------------------------------------------
X="$T/x.jsonl"
printf '%s\n' '{"input":{"command":"bash xgit-prune-round-branches.tst.sh"}}' >"$X"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$X")")"; rc=$?
[[ $rc -eq 3 ]] && pass "4. xgit-prune-... is not git-prune-..." || fail "4. whole name (rc $rc: $out)"

# 26. csi-web mocha tests (SPL-8961) ---------------------------------------------
J26="$T/j26.jsonl"
printf '%s\n' '{"input":{"command":"cd /x/csi-web-wui && npx mocha --timeout 5000 test/test-110.spool-embed.spec.js"}}' \
  '{"input":{"command":"cd /x && node_modules/.bin/mocha -R dot test/"}}' \
  '{"input":{"command":"grep -rn mocha test/test-111.offerings.spec.js; echo mocha test/other.spec.js"}}' >"$J26"
out="$(chk REVIEW_LINE="$(cline "mocha test-110.spool-embed + test-111.offerings" "$J26")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"*"test-110.spool-embed"* ]] \
  && pass "26. RED CONTROL: a-681's ran: (mocha <stem> + ...) with npx mocha <stem>.spec.js in the log -> OK 1 of 1 (was names no test, exit 3)" || fail "26. a-681 line (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "npx mocha --timeout 5000 test/test-110.spool-embed.spec.js; mocha -R dot test/" "$J26")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 3 of 3"* && "$out" != *5000* && "$out" != *"mocha dot"* ]] \
  && pass "26. RED CONTROL: a *.spec.js by basename, a mocha file and a mocha dir, value flags skipped -> OK 3 of 3" || fail "26. spec.js (rc $rc: $out)"
out="$(chk REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(cline "mocha test-110.spool-embed" "$J26" box-b)")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "26. RED CONTROL: box-b, REVIEW_LINE_SYNTAX=1: a mocha ran: names a test -> SYNTAX OK" || fail "26. syntax (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "mocha test-110.spool-embed" "$J")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING test-110.spool-embed"* ]] \
  && pass "26. control: the same ran: with no mocha call in the log -> MISSING, exit 3" || fail "26. no call (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "mocha test/test-111.offerings.spec.js; mocha test/other.spec.js; mocha test-110.spool-embedded" "$J26")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING test/test-111.offerings.spec.js"* \
  && "$out" == *"MISSING test/other.spec.js"* && "$out" == *"MISSING test-110.spool-embedded"* ]] \
  && pass "26. control: a name only in a grep or an echo of mocha, a longer stem -> MISSING, exit 3" || fail "26. not a run (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "bash x.spec.js.bak; cat a.spec.jsx" "$J26")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"names no test"* ]] && pass "26. control: x.spec.js.bak and a.spec.jsx are no spec file -> names no test, exit 3" || fail "26. whole word (rc $rc: $out)"

# 5. refusals -----------------------------------------------------------------
out="$(chk REVIEW_LINE=)"; rc=$?
[[ $rc -eq 1 && "$out" == *FATAL* ]] && pass "5. no REVIEW_LINE -> exit 1" || fail "5. empty (rc $rc: $out)"
out="$(chk REVIEW_LINE="review: m-159@box-a mistral PASS $SHA ran: bash $TST | read: ok")"; rc=$?
[[ $rc -eq 1 && "$out" == *"log:"* ]] && pass "5. no log: -> exit 1" || fail "5. no log (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "git diff --stat" "$J")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"names no test"* ]] && pass "5. a ran: naming no test, on a code commit -> exit 3" || fail "5. no test (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$T/none.jsonl")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"not readable"* ]] && pass "5. a missing log -> exit 1" || fail "5. missing log (rc $rc: $out)"

# 6. a compacted vibe store ---------------------------------------------------
C="$T/unified/bb00"; mkdir -p "$C/journal" "$C/chunks" "$C/generations/0926"
echo '{"generation":"0926","store_format":"mistral.vibe.unified-session-store/v1"}' >"$C/CURRENT"
printf '%s\n' '{"input":{"command":"spool recv --as m-183"}}' >"$C/journal/0892.jsonl"
printf '%s' '[{"role":"user","content":[{"text":"review '"$TST"'"}]},' \
  '{"display":{"verb":"Running"},"input":{"command":"cd /x && bash '"$TST"'"},"kind":"tool"}]' >"$C/chunks/a814.json"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$C")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "6. log: names the session dir -> the run in chunks/ counts, OK 1 of 1" || fail "6. session dir (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$C/journal/0001.jsonl")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"NOTE"*"compacted"* && "$out" == *"OK 1 of 1"* ]] \
  && pass "6. log: names the journal file vibe deleted -> NOTE, the session dir is read, OK" || fail "6. gone journal file (rc $rc: $out)"
printf '%s' '[{"role":"tool","content":" '"$TST"' | 40 +++"},{"input":{"command":"git diff --stat"}}]' >"$C/chunks/a814.json"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$C/journal/0001.jsonl")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING git-prune-round-branches.tst.sh"* ]] \
  && pass "6. control: chunks holding the test only in tool output -> MISSING, exit 3" || fail "6. control (rc $rc: $out)"
mkdir -p "$T/plain/journal"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$T/plain/journal/0001.jsonl")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"not readable"* ]] && pass "6. a gone journal file outside a vibe store -> exit 1" || fail "6. plain gone (rc $rc: $out)"

# 7. agy transcripts ----------------------------------------------------------
A="$T/agy/logs"; mkdir -p "$A"
printf '%s\n' '{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"git diff --stat origin/master\"","Cwd":"\"/x\""}}]}' \
  '{"step_index":4,"source":"SYSTEM","type":"RUN_COMMAND","content":" '"$TST"' | 40 +++"}' >"$A/transcript.jsonl"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$A/transcript.jsonl")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING git-prune-round-branches.tst.sh"* ]] \
  && pass "7. control: an agy transcript holding the test only in tool output -> MISSING, exit 3" || fail "7. agy control (rc $rc: $out)"
printf '%s\n' '{"step_index":9,"source":"MODEL","type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"\"cd /x && bash '"$TST"'\"","Cwd":"\"/x\""}}]}' >>"$A/transcript.jsonl"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$A/transcript.jsonl")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "7. agy transcript.jsonl: a JSON-quoted run_command CommandLine -> OK 1 of 1" || fail "7. agy transcript (rc $rc: $out)"
printf '%s\n' '{"step_index":9,"tool_calls":[{"name":"run_command","args":{"CommandLine":"go test -count=1 ./cmd/spool/","Cwd":"/x","WaitMsBeforeAsync":2000}}]}' >"$A/transcript_full.jsonl"
rm "$A/transcript.jsonl"
out="$(chk REVIEW_LINE="$(line "go test ./cmd/spool/" "$A/transcript_full.jsonl")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "7. agy transcript_full.jsonl: a plain CommandLine -> OK 1 of 1" || fail "7. agy full (rc $rc: $out)"
printf '%s\n' '{"tool_calls":[{"name":"view_file","args":{"CommandLine":"\"bash '"$TST"'\""}}]}' >"$A/transcript_full.jsonl"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$A/transcript_full.jsonl")")"; rc=$?
[[ $rc -eq 3 ]] && pass "7. a CommandLine outside a run_command call does not count" || fail "7. agy other tool (rc $rc: $out)"

# 8. another box, syntax only -------------------------------------------------
printf 'a-218\tagy\t%%1\t/x\t20261015T000000Z\n' >"$T/registry.tsv"
printf 'c-777\tmistral\t%%2\t/x\t20261015T000000Z\t20261015T010000Z\n' >"$T/registry.retired.tsv"
syn() { chk SPOOL_ROOT="$T" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$1"; }
R="ran: bash $TST | read: 9 PASS"
out="$(chk REVIEW_LINE="$(line "bash $TST" "/r/j.jsonl" box-b)")"; rc=$?
[[ $rc -eq 2 && "$out" == *"on box-b: REVIEW_LINE='review: m-159@box-b"*"./run -a do_spl_review_line_check"* ]] \
  && pass "8. without REVIEW_LINE_SYNTAX a log on box-b is still exit 2, with the query to run there" || fail "8. query (rc $rc: $out)"
out="$(syn "review: m-159@box-b mistral PASS $SHA $R | log: m-159@box-b:/r/j.jsonl")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* && "$out" == *"on box-b: REVIEW_LINE="* ]] \
  && pass "8. REVIEW_LINE_SYNTAX=1: a well-formed line from box-b -> SYNTAX OK, rc 0, the peer query" || fail "8. syntax ok (rc $rc: $out)"
out="$(syn "review: a-218@box-b agy PASS $SHA $R | log: a-218@box-b:/r/transcript.jsonl")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "8. a reviewer registered here with the line's vendor -> rc 0" || fail "8. registered (rc $rc: $out)"
# SPL-5576: a codex (o-) reviewer is an agent id, its vendor is codex
out="$(syn "review: o-159@box-b codex PASS $SHA $R | log: o-159@box-b:/r/j.jsonl")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "8. a codex reviewer o-159 codex -> SYNTAX OK, rc 0" || fail "8. codex (rc $rc: $out)"
bad=0
for l in "review: o-159@box-b claude PASS $SHA $R | log: o-159@box-b:/r/j.jsonl" \
         "review: x-159@box-b codex PASS $SHA $R | log: x-159@box-b:/r/j.jsonl"; do
  out="$(syn "$l")"; rc=$?
  [[ $rc -eq 1 && "$out" == "SYNTAX FAIL"* ]] || { bad=1; echo "  rc $rc: $out <- $l"; }
done
[[ $bad -eq 0 ]] && pass "8. CONTROL o-159 claiming claude, and a non-agent letter x-159 -> SYNTAX FAIL, rc 1" || fail "8. codex controls"
bad=0
for l in "review: m-159@box-b mistral PASS ${SHA:0:9} $R | log: m-159@box-b:/r/j.jsonl" \
         "review: m-159@box-b mistral PASS $SHA $R | log: m-160@box-b:/r/j.jsonl" \
         "review: m-159@box-b claude PASS $SHA $R | log: m-159@box-b:/r/j.jsonl" \
         "review: a-218@box-b grok PASS $SHA $R | log: a-218@box-b:/r/j.jsonl" \
         "review: c-777@box-b claude PASS $SHA $R | log: c-777@box-b:/r/j.jsonl" \
         "review: m-159@box-b mistral PASS $CSHA ran: git diff --stat | read: ok | log: m-159@box-b:/r/j.jsonl" \
         "review: m-159@box-b mistral PASS $SHA ran: bash $TST | log: m-159@box-b:/r/j.jsonl"; do
  out="$(syn "$l")"; rc=$?
  [[ $rc -eq 1 && "$out" == "SYNTAX FAIL"* ]] || { bad=1; echo "  rc $rc: $out <- $l"; }
done
[[ $bad -eq 0 ]] && pass "8. malformed (short sha, ids differ, vendor not the id's, a retired registry row of another vendor, no test, no read:) -> SYNTAX FAIL, rc 1" || fail "8. malformed"
out="$(syn "$(line "bash $TST" "$J")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "8. a log on this box is still read with REVIEW_LINE_SYNTAX=1" || fail "8. local (rc $rc: $out)"
# 8b. an agy fallback seat names claude
L8B="review: a-218@box-b claude PASS $SHA $R | log: a-218@box-b:/r/transcript.jsonl"
out="$(syn "$L8B")"; rc=$?
[[ $rc -eq 1 && "$out" == *"vendor 'claude' is not a-218's (agy)"* ]] \
  && pass "8b. RED CONTROL: no fallback record, a-218 claude -> SYNTAX FAIL" || fail "8b. no record (rc $rc: $out)"
mkdir -p "$T/a-218/lifetime"
printf '{"model":"","effective_vendor":"agy","review":true}\n' >"$T/a-218/lifetime/agy-fallback.json"
out="$(syn "$L8B")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"* ]] && pass "8b. RED CONTROL: a record on agy's default -> SYNTAX FAIL" || fail "8b. default record (rc $rc: $out)"
printf '{"model":"gpt-oss-120b-medium","effective_vendor":"agy","review":true}\n' >"$T/a-218/lifetime/agy-fallback.json"
out="$(syn "$L8B")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"* ]] && pass "8b. RED CONTROL: a record on a non-claude alternative -> SYNTAX FAIL" || fail "8b. gpt record (rc $rc: $out)"
printf '{"model":"claude-sonnet-5-5-high","effective_vendor":"claude","review":true}\n' >"$T/a-218/lifetime/agy-fallback.json"
out="$(syn "$L8B")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "8b. a-218 on claude-sonnet-5-5-high (its record) names claude -> SYNTAX OK (owner d3d760e2)" || fail "8b. fallback (rc $rc: $out)"
out="$(syn "review: a-218@box-b grok PASS $SHA $R | log: a-218@box-b:/r/transcript.jsonl")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"* ]] && pass "8b. RED CONTROL: the same seat naming grok -> SYNTAX FAIL" || fail "8b. grok (rc $rc: $out)"
out="$(syn "review: a-218@box-b agy PASS $SHA $R | log: a-218@box-b:/r/transcript.jsonl")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "8b. control: the seat's own letter (agy) stays valid (a line written before a restart onto claude)" || fail "8b. agy on claude (rc $rc: $out)"
rm -rf "$T/a-218"

# 9. a log only its owner can read (bug round 5 row 01) -------------------------
# Stubs: getent names other-user with the locked dir as home; sudo logs its
# argv, then runs the command with the locked dir swapped for a readable twin.
L="$T/locked" W="$T/twin" S9="$T/s9"; mkdir -p "$L/s3/chunks" "$W" "$S9"
printf '%s' '[{"input":{"command":"cd /x && bash '"$TST"'"}}]' >"$L/s3/chunks/c1.json"
cp -r "$L/s3" "$W/"
printf '#!/bin/sh\necho "other-user:x:4242:4242::%s:/bin/sh"\n' "$L" >"$S9/getent"
cat >"$S9/sudo" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$SUDO_LOG"
[[ "${SUDO_RC:-0}" == 0 ]] || exit "$SUDO_RC"
[[ "$1 $2" == "-n -u" ]] || exit 9
shift 3
a=(); for x in "$@"; do a+=("${x/#"$LOCKED"/"$TWIN"}"); done
exec "${a[@]}"
EOF
chmod +x "$S9/getent" "$S9/sudo"
own() { chk PATH="$S9:$PATH" SUDO_LOG="$T/sudo.log" LOCKED="$L" TWIN="$W" "$@"; }
chmod 000 "$L"
if [[ -r "$L/s3" ]]; then
  pass "9. skipped: a chmod 000 dir is readable here (root)"
else
  out="$(own REVIEW_LINE="$(line "bash $TST" "$L/s3")")"; rc=$?
  [[ $rc -eq 0 && "$out" == *"NOTE read as other-user (sudo -n)"* && "$out" == *"OK 1 of 1"* ]] && grep -q -- '-n -u other-user' "$T/sudo.log" 2>/dev/null \
    && pass "9. a log not readable here is read through sudo -n -u <its owner> -> OK 1 of 1" || fail "9. read as owner (rc $rc: $out)"
  : >"$T/sudo.log"
  out="$(own SUDO_RC=1 REVIEW_LINE="$(line "bash $TST" "$L/s3")")"; rc=$?
  [[ $rc -eq 1 && "$out" == *"not readable"*"other-user"* && "$out" == *"sudo -u other-user env REVIEW_LINE="*"do_spl_review_line_check"* ]] \
    && pass "9. control: sudo -n refused -> exit 1, the FATAL names the owner and the command to run as it" || fail "9. sudo refused (rc $rc: $out)"
fi
: >"$T/sudo.log"
out="$(own REVIEW_LINE="$(line "bash $TST" "$W/s3")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* && "$out" != *"read as"* && ! -s "$T/sudo.log" ]] \
  && pass "9. control: a readable log never calls sudo" || fail "9. readable calls sudo (rc $rc: $out)"
chmod 700 "$L"

# 10. one session dir, the reviewer checked on this box -------------------------
U="$T/u10"
for s in s1 s2; do mkdir -p "$U/$s/chunks"; echo '{}' >"$U/$s/CURRENT"; printf '%s' '[{"input":{"command":"ls"}}]' >"$U/$s/chunks/c1.json"; done
printf '%s' '[{"input":{"command":"cd /x && bash '"$TST"'"}}]' >"$U/s2/chunks/c1.json"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$U")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"holds 2 sessions"* ]] && pass "10. log: the store root (2 session dirs) -> exit 1, names the count" || fail "10. store root (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$U/s2")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "10. control: log: one session dir of it -> OK 1 of 1" || fail "10. one session (rc $rc: $out)"
l10="review: mistral@box-a mistral PASS $SHA ran: bash $TST | read: 9 PASS | log: mistral@box-a:$U/s2"
out="$(chk REVIEW_LINE="$l10")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"* ]] && pass "10. a reviewer with no agent id -> SYNTAX FAIL, exit 1, on this box" || fail "10. no agent id (rc $rc: $out)"
l10="review: m-902@box-a mistral PASS $SHA ran: bash $TST | read: 9 PASS | log: m-901@box-a:$U/s2"
out="$(chk REVIEW_LINE="$l10")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"*"not the log: owner"* ]] && pass "10. a reviewer that is not the log: owner -> SYNTAX FAIL, exit 1, on this box" || fail "10. not the owner (rc $rc: $out)"

# 11. the log is the reviewer's own session (bug round 8 row 01) ---------------
l11() { echo "review: $1@box-a $2 PASS $SHA ran: bash $TST | read: 9 PASS | log: $1@box-a:$3"; }
U="$T/u11/s1"; mkdir -p "$U/chunks" "$U/journal"; echo '{}' >"$U/CURRENT"
printf '%s' '[{"input":{"command":"cd /x && bash '"$TST"'"}}]' >"$U/chunks/c1.json"
printf '%s\n' '{"input":{"command":"cd /x && bash '"$TST"'"}}' >"$U/journal/0001.jsonl"
echo '{"environment":{"working_directory":"/opt/csi/csi-spl-wt/m-901"},"origin_directory":"/opt/csi/csi-spl-wt/m-901"}' >"$U/meta.json"
out="$(chk REVIEW_LINE="$(l11 m-902 mistral "$U")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL log $U belongs to agent m-901, not reviewer m-902"* ]] \
  && pass "11. m-902 citing m-901's vibe session dir (meta.json) -> FATAL, exit 1" || fail "11. other seat's session (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l11 m-902 mistral "$U/journal/0001.jsonl")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"belongs to agent m-901, not reviewer m-902"* ]] \
  && pass "11. m-902 citing m-901's vibe journal FILE (meta.json two levels up) -> FATAL, exit 1" || fail "11. journal file (rc $rc: $out)"
echo '{"environment":{"working_directory":"/opt/csi/csi-spl-wt/m-902"},"origin_directory":"/opt/csi/csi-spl-wt/m-902"}' >"$U/meta.json"
out="$(chk REVIEW_LINE="$(l11 m-902 mistral "$U")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "11. control: meta.json names m-902 -> OK 1 of 1, exit 0" || fail "11. own session (rc $rc: $out)"
P="$T/home/.claude/projects/-opt-csi-csi-spl-wt-c-901-csi-spl-orc"; mkdir -p "$P"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"bash '"$TST"'"}}]}}' >"$P/s.jsonl"
out="$(chk REVIEW_LINE="$(l11 c-902 claude "$P/s.jsonl")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"belongs to agent c-901, not reviewer c-902"* ]] \
  && pass "11. c-902 citing c-901's claude project log -> FATAL, exit 1" || fail "11. claude slug (rc $rc: $out)"
H="$T/home/.gemini/antigravity-cli" B1=11111111-2222-3333-4444-555555555501 B2=11111111-2222-3333-4444-555555555502
run11='{"step_index":9,"tool_calls":[{"name":"run_command","args":{"CommandLine":"\"cd /x && bash '"$TST"'\""}}]}'
mkdir -p "$H/brain/$B1/.system_generated/logs" "$H/brain/$B2/.system_generated/logs" "$H/cache"
printf '%s\n' '{"step_index":0,"type":"USER_INPUT","content":"TAKEOVER from a-901: do not read /opt/csi/csi-spl-wt/a-901. Your spool agent id is a-902. Worktree /opt/csi/csi-spl-wt/a-902"}' \
  "$run11" >"$H/brain/$B1/.system_generated/logs/transcript.jsonl"
printf '%s\n' '{"step_index":0,"type":"USER_INPUT","content":"review the row"}' "$run11" >"$H/brain/$B2/.system_generated/logs/transcript.jsonl"
echo '{"/opt/csi/csi-spl-wt/a-902":"'"$B1"'","/opt/csi/csi-spl-wt/a-903":"'"$B2"'"}' >"$H/cache/last_conversations.json"
out="$(chk REVIEW_LINE="$(l11 a-902 agy "$H/brain/$B1/.system_generated/logs/transcript.jsonl")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "11. takeover: the seed names a-901 first, its id is a-902 -> OK for a-902, exit 0" || fail "11. takeover (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l11 a-901 agy "$H/brain/$B1")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"belongs to agent a-902, not reviewer a-901"* ]] \
  && pass "11. the takeover brain cited by a-901 -> FATAL, exit 1" || fail "11. takeover other (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l11 a-904 agy "$H/brain/$B2")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"belongs to agent a-903, not reviewer a-904"* ]] \
  && pass "11. an agy brain mapped only by last_conversations.json to a-903, cited by a-904 -> FATAL, exit 1" || fail "11. agy cache other (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l11 a-903 agy "$H/brain/$B2/.system_generated/logs/transcript.jsonl")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "11. control: the same brain cited by a-903 -> OK 1 of 1, exit 0" || fail "11. agy cache own (rc $rc: $out)"

# 12. a WUI commit's review runs the map's e2e files (SPL-3438) ---------------
R="$T/repo12"; mkdir -p "$R/csi-spl-wui/src/components" "$R/csi-spl-wui/tests/e2e" "$R/doc"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
g init -q
printf '<template><div data-testid="foo-pane-root" class="a"/></template>\n' >"$R/csi-spl-wui/src/components/FooPane.vue"
printf "await page.waitForSelector('[data-testid=\"foo-pane-root\"]')\n" >"$R/csi-spl-wui/tests/e2e/foo-pane.test.mjs"
printf "await page.waitForSelector('[data-testid=\"other-root\"]')\n" >"$R/csi-spl-wui/tests/e2e/other.test.mjs"
echo a >"$R/doc/a.md"
g add -A; g commit -qm base
sed -i 's/class="a"/class="b"/' "$R/csi-spl-wui/src/components/FooPane.vue"; g commit -qam wui
W12="$(git -C "$R" rev-parse HEAD)"
echo b >"$R/doc/a.md"; g commit -qam doc
D12="$(git -C "$R" rev-parse HEAD)"
J12="$T/j12.jsonl"
l12() { echo "review: m-159@${3:-box-a} mistral PASS $1 ran: $2 | read: 9 PASS | log: m-159@${3:-box-a}:$J12"; }
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"node src/node/test/run-e2e-tests.mjs tests/e2e/other.test.mjs tests/e2e/foo-pane.test.mjs"}}]}}' >"$J12"
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="$(l12 "$W12" "node run-e2e-tests.mjs tests/e2e/other.test.mjs")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING e2e foo-pane.test.mjs"* ]] \
  && pass "12. red control: ran: names only another e2e file -> MISSING e2e foo-pane.test.mjs, exit 3" || fail "12. red control (rc $rc: $out)"
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(l12 "$W12" "node run-e2e-tests.mjs tests/e2e/other.test.mjs" box-b)")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"*"foo-pane.test.mjs"* ]] \
  && pass "12. the same line from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX FAIL naming foo-pane.test.mjs" || fail "12. syntax red (rc $rc: $out)"
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="$(l12 "$W12" "node run-e2e-tests.mjs tests/e2e/other.test.mjs tests/e2e/foo-pane.test.mjs")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"E2E "*"foo-pane.test.mjs"* && "$out" == *"OK 2 of 2"* ]] \
  && pass "12. ran: names the selected file and the log ran it -> OK 2 of 2, the selection printed" || fail "12. green (rc $rc: $out)"
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(l12 "$W12" "node run-e2e-tests.mjs tests/e2e/foo-pane.test.mjs" box-b)")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "12. box-b, REVIEW_LINE_SYNTAX=1, the file named -> SYNTAX OK" || fail "12. syntax green (rc $rc: $out)"
J12U="$T/j12u.jsonl"
printf '%s\n' '{"input":{"command":"node --test tests/unit/foo-pane.test.mjs"}}' >"$J12U"
L12U="review: m-159@box-a mistral PASS $W12 ran: node --test tests/unit/foo-pane.test.mjs | read: 9 PASS | log: m-159@box-a:$J12U"
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="$L12U")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING e2e foo-pane.test.mjs"* ]] \
  && pass "12. RED CONTROL (SPL-6978): ran: names only tests/unit/foo-pane.test.mjs, the e2e file's basename -> MISSING e2e, exit 3" || fail "12. unit basename (rc $rc: $out)"
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="${L12U//@box-a/@box-b}")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"*"foo-pane.test.mjs"* ]] \
  && pass "12. the same from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX FAIL" || fail "12. unit basename syntax (rc $rc: $out)"
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="$(l12 "$W12" "node run-e2e-tests.mjs csi-spl-wui/tests/e2e/foo-pane.test.mjs ./tests/e2e/other.test.mjs")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 2 of 2"* ]] \
  && pass "12. ran: names it by csi-spl-wui/tests/e2e/ or ./tests/e2e/ -> OK 2 of 2" || fail "12. repo path (rc $rc: $out)"
for p12 in tests/e2e/foo-pane.test.mjs.bak tests/e2e/foo-pane.test.mjsx my.tests/e2e/foo-pane.test.mjs; do
  out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="$(l12 "$W12" "node run-e2e-tests.mjs $p12 tests/e2e/other.test.mjs")")"; rc=$?
  [[ $rc -eq 3 && "$out" == *"MISSING e2e foo-pane.test.mjs"* ]] \
    && pass "12. RED CONTROL (SPL-7010 N1): ran: names $p12 -> MISSING e2e foo-pane.test.mjs, exit 3" || fail "12. N1 $p12 (rc $rc: $out)"
  out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(l12 "$W12" "node run-e2e-tests.mjs $p12 tests/e2e/other.test.mjs" box-b)")"; rc=$?
  [[ $rc -eq 1 && "$out" == "SYNTAX FAIL"*"MISSING e2e foo-pane.test.mjs"* ]] \
    && pass "12. RED CONTROL (SPL-7010 N1): the same from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX FAIL" || fail "12. N1 syntax $p12 (rc $rc: $out)"
done
for s12 in "$W12" "$D12"; do
  out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="review: m-159@box-a mistral PASS $s12 ran: node run-e2e-tests.mjs tests/e2e/foo-pane.test.mjs | read: 9 PASS | log: m-159@box-a:$J12U")"; rc=$?
  [[ $rc -eq 3 && "$out" == *"MISSING foo-pane.test.mjs"* && "$out" == *"FAIL 0 of 1"* ]] \
    && pass "12. RED CONTROL (SPL-7010 N2): ran: names tests/e2e/foo-pane.test.mjs, the log ran only tests/unit/ (${s12:0:7}) -> MISSING, exit 3" || fail "12. N2 ${s12:0:7} (rc $rc: $out)"
done
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="review: m-159@box-a mistral PASS $D12 ran: node --test foo-pane.test.mjs | read: 9 PASS | log: m-159@box-a:$J12U")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] \
  && pass "12. control (SPL-7010 N2): a bare-basename entry keeps the basename rule -> OK 1 of 1" || fail "12. N2 basename (rc $rc: $out)"
J12B="$T/j12b.jsonl" B12="node run-e2e-tests.mjs tests/e2e/other.test.mjs foo-pane.test.mjs"
b12() { printf '{"input":{"command":"%s"}}\n' "$1" >"$J12B"; chk REVIEW_LINE_REPO="$R" REVIEW_LINE="review: m-159@${3:-box-a} mistral PASS $W12 ran: $2 | read: 9 PASS | log: m-159@${3:-box-a}:$J12B" "${@:4}"; }
out="$(b12 "node src/node/test/run-e2e-tests.mjs tests/e2e/other.test.mjs foo-pane.test.mjs" "$B12")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 2 of 2"* && "$out" != *"MISSING"* ]] \
  && pass "12. RED CONTROL (SPL-9067): ran: names foo-pane.test.mjs bare after a tests/e2e/ list of run-e2e-tests.mjs, the log ran it so -> OK 2 of 2, exit 0 (was MISSING e2e, exit 3)" || fail "12. bare runner operand (rc $rc: $out)"
out="$(b12 "node src/node/test/run-e2e-tests.mjs tests/e2e/other.test.mjs foo-pane.test.mjs" "$B12" box-b REVIEW_LINE_SYNTAX=1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "12. the same from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX OK (was SYNTAX FAIL)" || fail "12. bare syntax (rc $rc: $out)"
for c12 in "the log never ran it|node src/node/test/run-e2e-tests.mjs tests/e2e/other.test.mjs|$B12|MISSING foo-pane.test.mjs" \
           "the log ran it only as tests/unit/|node src/node/test/run-e2e-tests.mjs tests/e2e/other.test.mjs ; node --test tests/unit/foo-pane.test.mjs|$B12|MISSING foo-pane.test.mjs" \
           "the bare name is outside the runner call|node src/node/test/run-e2e-tests.mjs tests/e2e/other.test.mjs ; node --test foo-pane.test.mjs|node run-e2e-tests.mjs tests/e2e/other.test.mjs ; node --test foo-pane.test.mjs|MISSING e2e foo-pane.test.mjs"; do
  IFS='|' read -r w12 j12 r12 m12 <<<"$c12"
  out="$(b12 "$j12" "$r12")"; rc=$?
  [[ $rc -eq 3 && "$out" == *"$m12"* ]] && pass "12. control (SPL-9067): a bare e2e name, $w12 -> $m12, exit 3" || fail "12. bare $w12 (rc $rc: $out)"
done
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="$(l12 "$D12" "node run-e2e-tests.mjs tests/e2e/other.test.mjs")")"; rc=$?
[[ $rc -eq 0 && "$out" != *"MISSING"* ]] && pass "12. a commit that touches no WUI file asks for no e2e file" || fail "12. no wui (rc $rc: $out)"

N12=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="$(l12 "$N12" "node run-e2e-tests.mjs tests/e2e/other.test.mjs")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL $N12 is no commit"* && "$out" != *"OK 1 of 1"* ]] \
  && pass "12. a sha that is no commit in the repo -> FATAL, exit 1 (g-357 R7: was OK 1 of 1)" || fail "12. no commit (rc $rc: $out)"
out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(l12 "$N12" "node run-e2e-tests.mjs tests/e2e/other.test.mjs" box-b)")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL $N12 is no commit"* ]] \
  && pass "12. the same from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX FAIL, rc 1 (was SYNTAX OK)" || fail "12. no commit syntax (rc $rc: $out)"

# 13. a FAIL verdict ------------------------------------------------------------
F13="review: m-159@box-a mistral FAIL $SHA ran: bash $TST | read: 8 PASS 1 FAIL; JUDGMENT W1 a.sh:3 drops the lock | log: m-159@box-a:$J"
out="$(chk REVIEW_LINE="$F13")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "13. RED CONTROL: a FAIL header naming W1 -> OK on this box" || fail "13. fail local (rc $rc: $out)"
out="$(syn "${F13//box-a/box-b}")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "13. RED CONTROL: the same FAIL from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX OK" || fail "13. fail syntax (rc $rc: $out)"
out="$(chk REVIEW_LINE="review: m-159@box-a mistral FAIL $SHA ran: bash $TST | read: 8 PASS 1 FAIL | log: m-159@box-a:$J")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"*"W<n>"* ]] && pass "13. a FAIL naming no W<n> defect -> SYNTAX FAIL, rc 1" || fail "13. fail no W (rc $rc: $out)"
out="$(syn "review: m-159@box-b mistral FAIL $SHA ran: bash $TST | read: 1 FAIL | log: m-159@box-b:/r/j.jsonl")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"*"W<n>"* ]] && pass "13. the same from box-b -> SYNTAX FAIL, rc 1" || fail "13. fail no W syntax (rc $rc: $out)"
out="$(chk REVIEW_LINE="${F13/ FAIL $SHA/ HOLD $SHA}")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"* ]] && pass "13. a verdict neither PASS nor FAIL -> SYNTAX FAIL, rc 1" || fail "13. other verdict (rc $rc: $out)"

# 14. a test-*.sh suite is a test name ------------------------------------------
J14="$T/j14.jsonl" S14=csi-spl-orc/src/bash/features/spawn-agents/tests/test-x.sh
printf '%s\n' '{"input":{"command":"bash '"$TST"'"}}' >"$J14"
printf '%s\n' '{"role":"tool","content":"'"$S14"' | 40 +++"}' >>"$J14"
out="$(chk REVIEW_LINE="$(line "bash $TST; bash $S14" "$J14")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING test-x.sh"* && "$out" == *"FAIL 1 of 2"* ]] \
  && pass "14. RED CONTROL: ran: names test-x.sh, only tool output has it -> MISSING, exit 3" || fail "14. test-x.sh not run (rc $rc: $out)"
printf '%s\n' '{"input":{"command":"cd /x && bash '"$S14"'"}}' >>"$J14"
out="$(chk REVIEW_LINE="$(line "bash $TST; bash $S14" "$J14")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 2 of 2"* ]] && pass "14. the log ran test-x.sh -> OK 2 of 2" || fail "14. test-x.sh run (rc $rc: $out)"
[[ "$out" == *"git-prune-round-branches.tst.sh, test-x.sh"* && $(grep -c ' of 2 named' <<<"$out") -eq 1 ]] \
  && pass "14. the OK line lists the counted names, on one line" || fail "14. names listed ($out)"
out="$(chk REVIEW_LINE="$(line "bash ./test-x.sh" "$J14")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "14. a relative ./test-x.sh is the same name" || fail "14. relative (rc $rc: $out)"
printf '%s\n' '{"input":{"command":"bash xtest-y.sh"}}' >"$J14"
out="$(chk REVIEW_LINE="$(line "bash test-y.sh" "$J14")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING test-y.sh"* ]] && pass "14. xtest-y.sh in the log is not test-y.sh" || fail "14. whole name (rc $rc: $out)"
for r in "bash latest-x.sh" "bash test-dir/x.sh" "source tests/test-lib.inc.sh"; do
  out="$(chk REVIEW_LINE="$(cline "$r" "$J14")")"; rc=$?
  [[ $rc -eq 3 && "$out" == *"names no test"* ]] && pass "14. '$r' names no test" || fail "14. '$r' (rc $rc: $out)"
done
out="$(syn "review: m-159@box-b mistral PASS $SHA ran: bash $S14 | read: 9 PASS | log: m-159@box-b:/r/j.jsonl")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "14. box-b, REVIEW_LINE_SYNTAX=1: ran: naming only test-x.sh -> SYNTAX OK" || fail "14. syntax (rc $rc: $out)"
printf '%s\n' '{"input":{"command":"bash test-z.tst.sh"}}' >"$J14"
out="$(chk REVIEW_LINE="$(line "bash test-z.tst.sh" "$J14")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "14. test-z.tst.sh fits both forms and counts once" || fail "14. dedupe (rc $rc: $out)"

# 15. the check's own command is no run of a test (SPL-5116, c-785 N1) ----------
J15="$T/j15.jsonl" N15=test-never-run-by-c785.sh
cmd15() { python3 -c 'import json,sys; print(json.dumps({"input":{"command":sys.argv[1]}}))' "$1"; }
L15="$(line "bash $N15" "$J15")"
printf '%s\n' '{"input":{"command":"git diff --stat"}}' >"$J15"
out="$(chk REVIEW_LINE="$L15")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING $N15"* ]] && pass "15. the first check of a test never run -> MISSING, exit 3" || fail "15. first check (rc $rc: $out)"
cmd15 "cd csi-spl-orc && REVIEW_LINE='$L15' ./run -a do_spl_review_line_check" >>"$J15"
out="$(chk REVIEW_LINE="$L15")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING $N15"* ]] && pass "15. RED CONTROL: the same check repeated, its command now in the log -> still MISSING, exit 3" || fail "15. repeat clears itself (rc $rc: $out)"
L15T="$(line "bash $TST" "$J15")"
cmd15 "REVIEW_LINE='$L15T' ./run -a do_spl_review_line_check" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING git-prune-round-branches.tst.sh"* ]] && pass "15. RED CONTROL: a log whose only command is the check -> MISSING, exit 3" || fail "15. only the check (rc $rc: $out)"
L15K="$(line "go test ./cmd/spool/; pnpm run typecheck" "$J15")"
cmd15 "sudo -u u env REVIEW_LINE=\"$L15K\" ./run -a do_spl_review_line_check" >"$J15"
out="$(chk REVIEW_LINE="$L15K")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING go test ./cmd/spool/"* && "$out" == *"MISSING pnpm run typecheck"* ]] \
  && pass "15. go test and pnpm run named only in the check's own line -> MISSING" || fail "15. go/pnpm in the line (rc $rc: $out)"
cmd15 "spool-send.sh --kind result --body \"$L15T\"" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 3 ]] && pass "15. the review line posted as a message body is no run -> MISSING" || fail "15. posted line (rc $rc: $out)"
cmd15 "git commit -m 'subject

$L15T'" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 3 ]] && pass "15. the review line in a commit message is no run -> MISSING" || fail "15. commit message (rc $rc: $out)"
cmd15 "REVIEW_LINE='ran: bash $TST' ./run -a do_spl_review_line_check" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 3 ]] && pass "15. a partial REVIEW_LINE= value (no review: head) is no run -> MISSING" || fail "15. partial value (rc $rc: $out)"
# W1 of the R7 (c-084): every way to quote the value; the names must not survive the cut
miss15() { # <label> <command>: the log's only command is the check, in this shape
  cmd15 "$2" >"$J15"
  out="$(chk REVIEW_LINE="$3")"; rc=$?
  [[ $rc -eq 3 ]] && pass "15. RED CONTROL: $1 -> MISSING, exit 3" || fail "15. $1 (rc $rc: $out)"
}
miss15 "value in bash -c with escaped quotes" "bash -c \"REVIEW_LINE=\\\"$L15T\\\" ./run -a x\"" "$L15T"
miss15 "env with the assignment double-quoted" "env \"REVIEW_LINE=$L15T\" ./run -a x" "$L15T"
miss15 "env with the assignment single-quoted" "env 'REVIEW_LINE=$L15T' ./run -a x" "$L15T"
miss15 "ANSI-C quoted value" "REVIEW_LINE=\$'$L15T' ./run -a x" "$L15T"
miss15 "unquoted value" "REVIEW_LINE=$L15T" "$L15T"
miss15 "backslash-newline inside a double-quoted value" "REVIEW_LINE=\"${L15T/ ran:/ \\
ran:}\" ./run -a x" "$L15T"
L15Q="$(line "echo it's; bash $TST" "$J15")"
miss15 "the \${line@Q} form, a quote in ran: before the name" "REVIEW_LINE=${L15Q@Q} ./run -a x" "$L15Q"
# W2 of the R7 (c-084): the cut must not join what a refused command kept apart
for c15 in "go REVIEW_LINE=x test ./cmd/spool/ ; pnpm run typecheck" \
  "go test ./cmd/spool/ ; pnpm run REVIEW_LINE=x typecheck" \
  "go test REVIEW_LINE='a'./cmd/spool/ ; pnpm run typecheck" \
  "go test ./cmd/spool/REVIEW_LINE=x ; pnpm run typecheck" \
  "go review: m-1@b claude PASS abc ran: x | log: z test ./cmd/spool/ ; pnpm run typecheck"; do
  miss15 "the cut joins no words: $c15" "$c15" "$L15K"
done
cmd15 "bash $TST; REVIEW_LINE='$L15T' ./run -a do_spl_review_line_check" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "15. control: a real run before the check in one command -> OK 1 of 1" || fail "15. run then check (rc $rc: $out)"
cmd15 "sudo -u u bash -c 'cd /x && bash $TST && REVIEW_LINE=\"$L15T\" ./run -a do_spl_review_line_check'" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "15. control: the run and the check inside one bash -c string -> OK 1 of 1" || fail "15. bash -c (rc $rc: $out)"
cmd15 "echo 'review: m-159@box-a mistral PASS $SHA ran: x | read: y'; bash $TST" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "15. control: a line with no log: part stops at its quote, the run after it counts" || fail "15. no log: part (rc $rc: $out)"
cmd15 "REVIEW_LINE_BOX=box-a bash $TST" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 0 ]] && pass "15. control: REVIEW_LINE_BOX= before a real run is not the line" || fail "15. other var (rc $rc: $out)"
cmd15 "grep -c x $TST" >"$J15"
out="$(chk REVIEW_LINE="$L15T")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "15. documented limit: a name inside another command (grep, cat, echo) still counts" || fail "15. documented limit (rc $rc: $out)"

# 16. the box-free form ----------------------------------------------------------
H16="$T/home16"; mkdir -p "$H16"
printf 'm-160\tmistral\t%%3\t/x\t20261115T000000Z\n' >>"$T/registry.tsv"
printf '%s\n' '{"input":{"command":"cd /x && bash '"$TST"'"}}' >"$H16/j16.jsonl"
L16="review: m-160 mistral PASS $SHA ran: bash $TST | read: 9 PASS | log: m-160:~/j16.jsonl"
out="$(chk HOME="$H16" REVIEW_LINE="$L16")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* && "$out" == *"$H16/j16.jsonl"* ]] \
  && pass "16. box-free id in this box's registry, ~/ log under HOME -> OK 1 of 1" || fail "16. box-free OK (rc $rc: $out)"
out="$(chk HOME="$H16" REVIEW_LINE="${L16//m-160/m-161}")"; rc=$?
[[ $rc -eq 2 && "$out" == *"the box of m-161 (no registry row or no log of it here)"* ]] \
  && pass "16. red: a bare id with no registry row here -> exit 2 (another box)" || fail "16. unregistered (rc $rc: $out)"
out="$(chk HOME="$H16" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="${L16//m-160/m-161}")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] \
  && pass "16. the same with REVIEW_LINE_SYNTAX=1 -> SYNTAX OK" || fail "16. unregistered syntax (rc $rc: $out)"
out="$(chk HOME="$H16" REVIEW_LINE="${L16/log: m-160:/log: m-160@box-a:}")"; rc=$?
[[ $rc -eq 1 && "$out" == *"SYNTAX FAIL reviewer m-160 is not the log: owner m-160@box-a"* ]] \
  && pass "16. red: header box-free, log: with a box -> SYNTAX FAIL" || fail "16. mixed forms (rc $rc: $out)"
out="$(chk HOME="$H16" REVIEW_LINE="${L16/j16.jsonl/none16.jsonl}")"; rc=$?
[[ $rc -eq 2 && "$out" == *"the box of m-160 (no registry row or no log of it here)"* ]] \
  && pass "16. red: a registered id whose ~/ log is under no home here -> exit 2 (another box)" || fail "16. reused id (rc $rc: $out)"
out="$(chk HOME="$H16" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="${L16/j16.jsonl/none16.jsonl}")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "16. the same with REVIEW_LINE_SYNTAX=1 -> SYNTAX OK" || fail "16. reused id syntax (rc $rc: $out)"
printf '%s\n' '{"input":{"command":"REVIEW_LINE='"'$L16'"' ./run -a do_spl_review_line_check"}}' >"$H16/j16.jsonl"
out="$(chk HOME="$H16" REVIEW_LINE="$L16")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING git-prune-round-branches.tst.sh"* ]] \
  && pass "16. red: a log whose only command is the check of the box-free line -> MISSING" || fail "16. own check (rc $rc: $out)"

# 17. a docs-only sha needs no test (bug round 22 row 01) -----------------------
J17="$T/j17.jsonl"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git diff --stat HEAD^ HEAD"}}]}}' >"$J17"
l17() { echo "review: m-159@${3:-box-a} mistral PASS $1 ran: $2 | read: 9 PASS | log: m-159@${3:-box-a}:${4:-$J17}"; }
out="$(chk REVIEW_LINE="$(l17 "$SHA" none)")"; rc=$?
[[ $rc -eq 0 && "$out" == *"DOCS-ONLY ${SHA:0:12}"* && "$out" == *"OK 0 of 0"* ]] \
  && pass "17. RED CONTROL: ran: none on the docs-only commit (a.md) -> DOCS-ONLY, OK 0 of 0, exit 0 (was MISSING, exit 3)" || fail "17. docs-only none (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l17 "$SHA" "git diff --stat HEAD^ HEAD")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"DOCS-ONLY"* ]] && pass "17. RED CONTROL: a docs-only commit, ran: names commands but no test -> exit 0" || fail "17. docs-only commands (rc $rc: $out)"
out="$(chk REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(l17 "$SHA" none box-b)")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "17. RED CONTROL: the same from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX OK (was SYNTAX FAIL)" || fail "17. docs-only syntax (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l17 "$CSHA" none)")"; rc=$?
[[ $rc -eq 3 && "$out" == *"names no test"* && "$out" != *DOCS-ONLY* ]] && pass "17. control: ran: none on the code commit (y.sh) -> MISSING, exit 3" || fail "17. code commit (rc $rc: $out)"
out="$(chk REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(l17 "$CSHA" none box-b)")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL ran: names no test"* ]] && pass "17. control: the code commit from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX FAIL" || fail "17. code syntax (rc $rc: $out)"
R17="$T/repo17"; mkdir -p "$R17/csi-spl-doc/specs"
g17() { git -C "$R17" -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
g17 init -q; echo 'echo c' >"$R17/c.sh"; g17 add c.sh; g17 commit -qm base
B17="$(git -C "$R17" rev-parse HEAD)"; g17 update-ref refs/remotes/origin/master "$B17"
g17 checkout -q -b mixed; echo 'echo k' >"$R17/k.sh"; g17 add k.sh; g17 commit -qm code
echo a >"$R17/README.md"; g17 add README.md; g17 commit -qm doc
M17="$(git -C "$R17" rev-parse HEAD)"
g17 checkout -q -b docs "$B17"; echo s >"$R17/csi-spl-doc/specs/s.txt"; g17 add csi-spl-doc; g17 commit -qm spec
echo b >"$R17/NOTES.md"; g17 add NOTES.md; g17 commit -qm notes
D17="$(git -C "$R17" rev-parse HEAD)"
out="$(chk REVIEW_LINE_REPO="$R17" REVIEW_LINE="$(l17 "$M17" none)")"; rc=$?
[[ $rc -eq 3 && "$out" == *"names no test"* ]] \
  && pass "17. control: a review branch whose head is docs but whose range from origin/master holds k.sh -> MISSING, exit 3" || fail "17. mixed branch (rc $rc: $out)"
out="$(chk REVIEW_LINE_REPO="$R17" REVIEW_LINE="$(l17 "$D17" none)")"; rc=$?
[[ $rc -eq 0 && "$out" == *"DOCS-ONLY ${D17:0:12}"* ]] && pass "17. a branch of docs commits only (csi-spl-doc/, *.md) -> exit 0" || fail "17. docs branch (rc $rc: $out)"
g17 update-ref refs/remotes/origin/master "$M17"
out="$(chk REVIEW_LINE_REPO="$R17" REVIEW_LINE="$(l17 "$M17" none)")"; rc=$?
[[ $rc -eq 0 && "$out" == *"DOCS-ONLY ${M17:0:12}"* ]] && pass "17. the same docs head once on master is its own commit (README.md) -> exit 0" || fail "17. on master (rc $rc: $out)"
J17C="$T/-opt-csi-csi-spl-wt-m-901/j.jsonl"; mkdir -p "${J17C%/*}"; cp "$J17" "$J17C"
out="$(chk REVIEW_LINE="$(l17 "$SHA" none box-a "$J17C")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"belongs to agent m-901, not reviewer m-159"* ]] \
  && pass "17. control: a docs-only line whose log is another agent's session -> FATAL, exit 1" || fail "17. log owner (rc $rc: $out)"
for mv in "csi-spl-doc/c.sh" "c.md"; do
  g17 checkout -q -b "mv-${mv//\//-}" "$B17"; mkdir -p "$(dirname "$R17/$mv")"; g17 mv c.sh "$mv"; g17 commit -qm mv
  V17="$(git -C "$R17" rev-parse HEAD)"
  out="$(chk REVIEW_LINE_REPO="$R17" REVIEW_LINE="$(l17 "$V17" none)")"; rc=$?
  [[ "$V17" != "$B17" && $rc -eq 3 && "$out" == *"names no test"* && "$out" != *DOCS-ONLY* ]] \
    && pass "17. RED CONTROL (c-492 W1): git mv c.sh $mv on a review branch -> MISSING, exit 3" || fail "17. rename to $mv (rc $rc: $out)"
done

# 18. one sha, one e2e selection on every box (SPL-6852) ------------------------
O18="$T/origin18"; mkdir -p "$O18/csi-spl-wui/src/components" "$O18/csi-spl-wui/tests/e2e"
g18() { local d="$1"; shift; git -C "$d" -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
g18 "$O18" init -q -b master
printf '<template><div data-testid="foo-pane-root" class="a"/></template>\n' >"$O18/csi-spl-wui/src/components/FooPane.vue"
printf '<template><div data-testid="other-root" class="a"/></template>\n' >"$O18/csi-spl-wui/src/components/OtherPane.vue"
printf "await page.waitForSelector('[data-testid=\"foo-pane-root\"]')\n" >"$O18/csi-spl-wui/tests/e2e/foo-pane.test.mjs"
printf "await page.waitForSelector('[data-testid=\"other-root\"]')\n" >"$O18/csi-spl-wui/tests/e2e/other.test.mjs"
g18 "$O18" add -A; g18 "$O18" commit -qm c0
B18="$T/box18b"; git clone -q "$O18" "$B18" 2>/dev/null
sed -i 's/class="a"/class="b"/' "$O18/csi-spl-wui/src/components/OtherPane.vue"; g18 "$O18" commit -qam c1
g18 "$O18" checkout -q -b rev; sed -i 's/class="a"/class="b"/' "$O18/csi-spl-wui/src/components/FooPane.vue"; g18 "$O18" commit -qam rev
S18="$(git -C "$O18" rev-parse HEAD)"
g18 "$O18" checkout -q master; echo n >"$O18/n.md"; g18 "$O18" add n.md; g18 "$O18" commit -qm c2
g18 "$B18" fetch -q origin rev:refs/heads/rev
C18="$T/box18c"; git clone -q "$O18" "$C18" 2>/dev/null; g18 "$C18" fetch -q origin rev:refs/heads/rev
J18="$T/j18.jsonl"
printf '%s\n' '{"input":{"command":"node src/node/test/run-e2e-tests.mjs tests/e2e/foo-pane.test.mjs tests/e2e/other.test.mjs"}}' >"$J18"
L18="review: m-159@box-a mistral PASS $S18 ran: node run-e2e-tests.mjs tests/e2e/foo-pane.test.mjs tests/e2e/other.test.mjs | read: 9 PASS | log: m-159@box-a:$J18"
[[ "$(git -C "$B18" rev-parse origin/master)" == "$(git -C "$O18" rev-parse master~2)" ]] \
  && pass "18. fixture: box B's origin/master is c0, before the branch's fork point" || fail "18. fixture stale ref"
outb="$(chk REVIEW_LINE_REPO="$B18" REVIEW_LINE="$L18")"; rcb=$?
outc="$(chk REVIEW_LINE_REPO="$C18" REVIEW_LINE="$L18")"; rcc=$?
selb="$(grep '^E2E ' <<<"$outb")" selc="$(grep '^E2E ' <<<"$outc")"
[[ $rcb -eq 0 && $rcc -eq 0 && -n "$selb" && "$selb" == "$selc" && "$selb" == *"selects: foo-pane.test.mjs" ]] \
  && pass "18. RED CONTROL: a stale and a fresh origin/master give one selection, foo-pane.test.mjs alone (was: B adds other.test.mjs)" \
  || fail "18. one selection (B rc $rcb: $selb | C rc $rcc: $selc)"
outs="$(chk REVIEW_LINE_REPO="$B18" REVIEW_LINE_SYNTAX=1 REVIEW_LINE="${L18//box-a/box-b}")"
[[ "$(grep '^E2E ' <<<"$outs")" == "$selc" ]] && pass "18. the syntax path from box-b selects the same" || fail "18. syntax selection ($outs)"
B18N="$T/box18n"; git clone -q "$O18" "$B18N" 2>/dev/null; g18 "$B18N" fetch -q origin rev:refs/heads/rev
g18 "$B18N" update-ref refs/remotes/origin/master "$(git -C "$O18" rev-parse master~2)"; g18 "$B18N" remote set-url origin "$T/no-such-origin18"
out="$(chk REVIEW_LINE_REPO="$B18N" REVIEW_LINE="$L18")"
[[ "$out" == *"NOTE origin's master is not readable"* && "$out" == *"other.test.mjs"* ]] \
  && pass "18. origin unreadable -> a NOTE, measured from this box's ref" || fail "18. unreadable origin ($out)"

# 19. a run-all-tests.sh suite is a checked test name -------------------------
J19="$T/j19.jsonl"
printf '%s\n' '{"input":{"command":"bash csi-spl-iac/src/bash/tests/run-all-tests.sh"}}' >"$J19"
out="$(chk REVIEW_LINE="$(cline "bash csi-spl-iac/src/bash/tests/run-all-tests.sh" "$J19")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"*"run-all-tests.sh"* ]] \
  && pass "19. RED CONTROL: ran: names run-all-tests.sh, the log ran it -> OK 1 of 1 (was names no test, exit 3)" || fail "19. run-all-tests run (rc $rc: $out)"
printf '%s\n' '{"input":{"command":"git log -1"}}' >"$J19"
out="$(chk REVIEW_LINE="$(cline "bash csi-spl-iac/src/bash/tests/run-all-tests.sh" "$J19")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING run-all-tests.sh"* ]] \
  && pass "19. the log lacks run-all-tests.sh -> MISSING run-all-tests.sh, exit 3" || fail "19. run-all-tests absent (rc $rc: $out)"

# 20. actions and scripts in ran: are checked (SPL-6852) ----------------------
J20="$T/j20.jsonl" R20="git log -3; gh run view 9; cd csi-spl-iac && ./run -a do_check_pre_push; python3 tools/perf-budget.py --check"
printf '%s\n' '{"input":{"command":"git log -3"}}' '{"input":{"command":"gh run view 9"}}' >"$J20"
out="$(chk REVIEW_LINE="$(line "$R20" "$J20")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"DOCS-ONLY"* && "$out" == *"MISSING do_check_pre_push"* && "$out" == *"MISSING perf-budget.py"* && "$out" == *"FAIL 0 of 2"* ]] \
  && pass "20. RED CONTROL: a docs-only line whose log lacks the action and the script -> MISSING each, exit 3 (was OK 0 of 0, exit 0)" || fail "20. absent (rc $rc: $out)"
printf '%s\n' '{"input":{"command":"cd csi-spl-iac && ./run -a do_check_pre_push"}}' '{"input":{"command":"python3 tools/perf-budget.py --check"}}' >>"$J20"
out="$(chk REVIEW_LINE="$(line "$R20" "$J20")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 2 of 2"*"do_check_pre_push, perf-budget.py"* ]] \
  && pass "20. the log ran both -> OK 2 of 2; git and gh reads are not counted" || fail "20. present (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "cd csi-spl-iac && ./run -a do_check_pre_push" "$J20")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"names no test"* ]] \
  && pass "20. control: an action alone on a code commit still names no test -> exit 3" || fail "20. action no test (rc $rc: $out)"

# 21. one review, two sessions (SPL-6956) ----------------------------------------
J21A="$T/j21a.jsonl" J21B="$T/j21b.jsonl" S21=csi-spl-orc/src/bash/tests/other-x.tst.sh
printf '%s\n' '{"input":{"command":"cd /x && bash '"$TST"'"}}' >"$J21A"
printf '%s\n' '{"input":{"command":"cd /x && bash '"$S21"'"}}' >"$J21B"
l21() { echo "review: m-159@${2:-box-a} mistral PASS $SHA ran: bash $TST; bash $S21 | read: 9 PASS$1"; }
out="$(chk REVIEW_LINE="$(l21 " | log: m-159@box-a:$J21A | log: m-159@box-a:$J21B")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 2 of 2"*"$J21A + $J21B"* ]] \
  && pass "21. RED CONTROL: two logs of the reviewer, one test run in each -> OK 2 of 2 (was MISSING, exit 3)" || fail "21. two logs (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l21 " | log: m-159@box-a:$J21A")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING other-x.tst.sh"* ]] && pass "21. the same line with one of the logs -> MISSING other-x.tst.sh, exit 3" || fail "21. one log (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l21 " | log: m-159@box-a:$J21A | log: m-160@box-a:$J21B")")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL reviewer m-159@box-a is not the log: owner m-160@box-a"* ]] \
  && pass "21. a second log of another reviewer (m-160) -> SYNTAX FAIL, exit 1" || fail "21. other reviewer (rc $rc: $out)"
out="$(syn "$(l21 " | log: m-159@box-b:/r/a.jsonl | log: m-160@box-b:/r/b.jsonl" box-b)")"; rc=$?
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL reviewer m-159@box-b is not the log: owner m-160@box-b"* ]] \
  && pass "21. the same from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX FAIL, rc 1" || fail "21. other reviewer syntax (rc $rc: $out)"
out="$(syn "$(l21 " | log: m-159@box-b:/r/a.jsonl | log: m-159@box-b:/r/b.jsonl" box-b)")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "21. control: two logs of m-159 from box-b -> SYNTAX OK" || fail "21. two logs syntax (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(l21 " | log: m-159@box-a:$J21A | log: m-159@box-a:$T/u10")")"; rc=$?
[[ $rc -eq 1 && "$out" == *"holds 2 sessions"* ]] && pass "21. a second log that is a store root of 2 sessions -> exit 1" || fail "21. multi-session dir (rc $rc: $out)"
for l in "m-159@box-b:/r/b.jsonl" "m-160@box-b:/r/b.jsonl" "m-159:/r/b.jsonl"; do
  out="$(chk REVIEW_LINE="$(l21 " | log: m-159@box-a:$J21A | log: $l")")"; rc=$?
  [[ $rc -eq 1 && "$out" == "SYNTAX FAIL reviewer m-159@box-a is not the log: owner ${l%%:*}"* ]] \
    && pass "21. RED CONTROL: a second log ${l%%:*} checked on box-a -> SYNTAX FAIL, exit 1 (was REFUSED, exit 2)" || fail "21. second log ${l%%:*} (rc $rc: $out)"
done
J21E="$T/j21e.jsonl" J21F="$T/j21f.jsonl" R21="$T/repo12"
printf '%s\n' '{"input":{"command":"node src/node/test/run-e2e-tests.mjs tests/e2e/other.test.mjs"}}' >"$J21E"
printf '%s\n' '{"input":{"command":"node src/node/test/run-e2e-tests.mjs tests/e2e/foo-pane.test.mjs"}}' >"$J21F"
L21E="review: m-159@box-a mistral PASS $W12 ran: node run-e2e-tests.mjs tests/e2e/other.test.mjs tests/e2e/foo-pane.test.mjs | read: 9 PASS | log: m-159@box-a:$J21E"
out="$(chk REVIEW_LINE_REPO="$R21" REVIEW_LINE="$L21E | log: m-159@box-a:$J21F")"; rc=$?
[[ $rc -eq 0 && "$out" == *"E2E "*"foo-pane.test.mjs"* && "$out" == *"OK 2 of 2"* ]] \
  && pass "21. RED CONTROL: a WUI commit's mapped e2e files run one per log -> OK 2 of 2" || fail "21. e2e two logs (rc $rc: $out)"
out="$(chk REVIEW_LINE_REPO="$R21" REVIEW_LINE="$L21E")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING foo-pane.test.mjs"* ]] && pass "21. the same with the first log alone -> MISSING foo-pane.test.mjs, exit 3" || fail "21. e2e one log (rc $rc: $out)"

# 22. a read of a *.log file is no run (SPL-6956, c-001 269b9f5a) -----------------
J22="$T/j22.jsonl" L22="$(line "bash $TST" "$T/j22.jsonl")"
miss22() { # <label> <command>: the log's only mention of the test is in this command
  cmd15 "$2" >"$J22"
  out="$(chk REVIEW_LINE="$L22")"; rc=$?
  [[ $rc -eq 3 && "$out" == *"MISSING git-prune-round-branches.tst.sh"* ]] \
    && pass "22. RED CONTROL: $1 -> MISSING, exit 3 (was OK 1 of 1)" || fail "22. $1 (rc $rc: $out)"
}
miss22 "grep of the test name in another session's prepush.log" "grep -c 'PASS' $TST prepush-r2.log"
miss22 "cat x.log piped into grep" "cat /tmp/prepush-r2.log | grep -E \"$TST\" | head -3"
miss22 "tail x.log | grep inside sudo bash -c" "sudo -u u bash -c 'cd /x && tail -n 50 prepush.log | grep $TST'"
miss22 "sed reading x.log on stdin" "sed -n '/$(basename "$TST")/p' < out.log"
miss22 "jq on x.log piped into sort" "jq -r .name $TST results.log | sort | uniq -c"
miss22 "a .log command that does not parse (unbalanced quote)" "grep PASS $TST prepush.log 'unbalanced"
ok22() { # <label> <command>: a real run beside a log
  cmd15 "$2" >"$J22"
  out="$(chk REVIEW_LINE="$L22")"; rc=$?
  [[ $rc -eq 0 && "$out" == *"OK 1 of 1"* ]] && pass "22. control: $1 -> OK 1 of 1" || fail "22. $1 (rc $rc: $out)"
}
ok22 "the run piped into tee x.log" "bash $TST 2>&1 | tee prepush.log"
ok22 "the run into x.log, then a grep of it" "bash $TST > out.log; grep -c ok out.log"
go22() { # <rc> <label> <ran> <command>
  cmd15 "$4" >"$J22"
  out="$(chk REVIEW_LINE="$(cline "$3" "$J22")")"; rc=$?
  [[ $rc -eq $1 && "$out" == *"$([[ $1 -eq 0 ]] && echo "OK 1 of 1" || echo "MISSING go test")"* ]] \
    && pass "22. go test into a .log: $2 -> exit $1" || fail "22. go test: $2 (rc $rc, want $1: $out)"
}
G22="go test -run 'A|B' ./x"
go22 0 "RED CONTROL: a quoted |" "$G22 > y.log" "$G22 > y.log"
go22 0 "RED CONTROL: double quotes, 2>&1 | tee" "$G22" 'go test -run "A|B" ./x 2>&1 | tee y.log'
go22 0 "RED CONTROL: inside bash -c" "$G22" "bash -c \"cd api && $G22 > y.log\""
go22 0 "RED CONTROL: a space, a \$ and a quote in the name" "go test -run \"^A b's\$\" ./x" "go test -run \"^A b's\$\" ./x > y.log"
go22 0 "control: inside su -c, as before" "$G22" "su - u -c \"$G22\" > y.log"
go22 0 "control: the .txt form" "$G22" "$G22 > y.txt"
go22 3 "control: only a grep of the .log" "go test -run A" "grep 'go test -run A' y.log"
go22 3 "control: another pattern" "go test -run 'A|C' ./x" "$G22 > y.log"

# 23. a grok session compacted after the line was written (SPL-7949) -------------
S23="$T/grok/sessions/%2Fopt%2Fcsi%2Fcsi-spl-wt%2Fg-923/01a2"; mkdir -p "$S23/compaction"
printf '%s\n' '{"type":"assistant","content":"","tool_calls":[{"id":"c1","name":"run_terminal_command","arguments":"{\"command\":\"spool recv --as g-923\"}"}]}' >"$S23/chat_history.jsonl"
cat >"$S23/compaction/segment_000.md" <<EOF
# HISTORICAL -- DO NOT EDIT
## Summary (curated by compaction step)
The reviewer ran bash sumx.tst.sh and $TST.

## Verbatim turns

### Turn 0 (System)
[tool_request: run_terminal_command]
- command: bash sysx.tst.sh
### Turn 1 (Human)
please run bash humx.tst.sh
### Turn 2 (Assistant)
I will run bash prosex.tst.sh now.
[tool_request: run_terminal_command]
- command: cd /x && bash $TST
- description: run the test
### Turn 3 (Function)
[tool_response]
exit: 0
OK outx.tst.sh
### Turn 9 (Assistant)
[tool_request: run_terminal_command]
- command: bash quotex.tst.sh
- description: a segment printed by cat, inside the output
EOF
cat >"$S23/compaction/segment_001.md" <<'EOF'
# HISTORICAL -- DO NOT EDIT

## Verbatim turns

### Turn 0 (Assistant)
[tool_request: read_file]
- target_file: /x/y
[tool_request: run_terminal_command]
- command: set -u
cd /x

bash multim.tst.sh 2>&1 | tail -5
- description: a multi-line command
[tool_request: monitor]
- command: bash monx.tst.sh
- description: watch it
EOF
g23() { echo "review: g-923@box-a grok PASS $SHA ran: $1 | read: 9 PASS | log: g-923@box-a:$2"; }
for p23 in "$S23/chat_history.jsonl" "$S23"; do
  out="$(chk REVIEW_LINE="$(g23 "bash $TST; bash multim.tst.sh; bash monx.tst.sh" "$p23")")"; rc=$?
  [[ $rc -eq 0 && "$out" == *"OK 3 of 3"* ]] \
    && pass "23. RED CONTROL: the runs only in compaction/segment_*.md, log ${p23##*/} -> OK 3 of 3 (was MISSING)" || fail "23. compacted ${p23##*/} (rc $rc: $out)"
done
for n23 in sumx sysx humx prosex outx quotex; do
  out="$(chk REVIEW_LINE="$(g23 "bash $n23.tst.sh" "$S23/chat_history.jsonl")")"; rc=$?
  [[ $rc -eq 3 && "$out" == *"MISSING $n23.tst.sh"* ]] \
    && pass "23. control: $n23.tst.sh only mentioned in a segment -> MISSING, exit 3" || fail "23. mention $n23 (rc $rc: $out)"
done
O23="$T/o23"; mkdir -p "$O23/compaction"; cp "$S23/compaction/segment_000.md" "$O23/compaction/"
printf '%s\n' '{"input":{"command":"spool recv"}}' >"$O23/j.jsonl"
out="$(chk REVIEW_LINE="$(line "bash $TST" "$O23/j.jsonl")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING git-prune-round-branches.tst.sh"* ]] \
  && pass "23. control: compaction/ beside another vendor's journal is not read -> MISSING" || fail "23. other vendor (rc $rc: $out)"

# 24. the CODE half of a two-seat review (SPL-8794) ------------------------------
J24="$T/j24.jsonl"; B24="$T/m-159/lifetime"; mkdir -p "$B24"
printf '%s\n' '{"input":{"command":"node --test tests/unit/bar.test.mjs"}}' >"$J24"
# b24 <sha> [header lines]: the reviewer's brief; l24 <read: tail> [box] [ran:]: its line on the WUI commit
b24() { printf '# Lane brief: R7\nHead: %s (branch origin/review/x)\n%b' "$1" "${2:-}" >"$B24/brief.md"; }
l24() { echo "review: m-159@${2:-box-a} mistral PASS $W12 ran: ${3:-node --test tests/unit/bar.test.mjs} | read: 9 PASS; $1 | log: m-159@${2:-box-a}:$J24"; }
c24() { out="$(chk REVIEW_LINE_REPO="$R" "$@")"; rc=$?; }
CODE24='Review-Half: CODE\nReview-Pair: x-tests-r7\n' N24='NOT RUN tests/e2e/foo-pane.test.mjs: TESTS half, x-tests-r7'
b24 "$W12" "$CODE24"
for r24 in "$N24" "NOT RUN tests/e2e/foo-pane.test.mjs, pnpm run typecheck, red controls: TESTS half, x-tests-r7" \
           "NOT RUN bar.tst.sh: TESTS half, x-tests-r7; NOT RUN csi-spl-wui/tests/e2e/foo-pane.test.mjs: TESTS half, x-tests-r7."; do
  c24 REVIEW_LINE="$(l24 "$r24")"
  [[ $rc -eq 0 && "$out" == *"E2E-HALF foo-pane.test.mjs"*"x-tests-r7"* && "$out" == *"OK 1 of 1"* && "$out" != *MISSING* ]] \
    && pass "24. RED CONTROL: a CODE half, read: '${r24:0:60}...' -> E2E-HALF, exit 0 (was MISSING e2e, exit 3)" || fail "24. code half '$r24' (rc $rc: $out)"
done
for r24 in "no entry|clean" "no slug|NOT RUN tests/e2e/foo-pane.test.mjs: TESTS half" "another reason|NOT RUN tests/e2e/foo-pane.test.mjs: no Chrome here" \
           "a tests/unit/ path|NOT RUN tests/unit/foo-pane.test.mjs: TESTS half, x-tests-r7" "another e2e file|NOT RUN tests/e2e/other.test.mjs: TESTS half, x-tests-r7" \
           "a slug that is not the Review-Pair:|NOT RUN tests/e2e/foo-pane.test.mjs: TESTS half, y-tests-r7"; do
  c24 REVIEW_LINE="$(l24 "${r24#*|}")"
  [[ $rc -eq 3 && "$out" == *"MISSING e2e foo-pane.test.mjs"* ]] \
    && pass "24. control: a CODE half with ${r24%%|*} -> MISSING e2e, exit 3" || fail "24. ${r24%%|*} (rc $rc: $out)"
done
# SPL-8918: the TESTS half re-placed as y-tests-r7 while the CODE brief's Review-Pair: kept x-tests-r7
D24="$T/dispatch/briefs"; mkdir -p "$D24"; N24Y='NOT RUN tests/e2e/foo-pane.test.mjs: TESTS half, y-tests-r7'
for r24 in "y-tests-r7|TESTS|$W12" "hand-sat-y-tests-r7|TESTS|$W12"; do
  IFS='|' read -r n24 h24 s24 <<<"$r24"; rm -f "$D24"/*.md
  printf 'Head: %s\nReview-Half: %s\nReview-Pair: x-r7\n' "$s24" "$h24" >"$D24/$n24.md"; c24 REVIEW_LINE="$(l24 "$N24Y")"
  [[ $rc -eq 0 && "$out" == *"E2E-HALF foo-pane.test.mjs"*"y-tests-r7"* && "$out" != *MISSING* ]] \
    && pass "24. RED CONTROL: the line names the re-placed TESTS half ($n24.md) -> E2E-HALF, exit 0 (was MISSING e2e, exit 3)" || fail "24. re-placed $n24 (rc $rc: $out)"
done
for r24 in "a CODE half|CODE|$W12" "another sha|TESTS|0123456789abcdef0123"; do
  IFS='|' read -r n24 h24 s24 <<<"${r24#*|}"; rm -f "$D24"/*.md
  printf 'Head: %s\nReview-Half: %s\nReview-Pair: x-r7\n' "$s24" "$h24" >"$D24/y-tests-r7.md"; c24 REVIEW_LINE="$(l24 "$N24Y")"
  [[ $rc -eq 3 && "$out" == *"MISSING e2e foo-pane.test.mjs"* && "$out" == *"no TESTS-half brief y-tests-r7"* ]] \
    && pass "24. control: y-tests-r7.md is ${r24%%|*} -> MISSING e2e, exit 3" || fail "24. re-placed ${r24%%|*} (rc $rc: $out)"
done
rm -rf "$D24"
for r24 in "a ONE-seat brief|" "a TESTS-half brief|Review-Half: TESTS\nReview-Pair: x-tests-r7\n"; do
  b24 "$W12" "${r24#*|}"; c24 REVIEW_LINE="$(l24 "$N24")"
  [[ $rc -eq 3 && "$out" == *"MISSING e2e foo-pane.test.mjs"* && "$out" == *"'TESTS half' is refused"* ]] \
    && pass "24. control: ${r24%%|*} cannot leave an e2e file out -> MISSING e2e, exit 3" || fail "24. ${r24%%|*} (rc $rc: $out)"
done
b24 0123456789abcdef; c24 REVIEW_LINE="$(l24 "$N24")"
[[ $rc -eq 0 && "$out" == *"NOTE no brief of the reviewer naming"* && "$out" == *"E2E-HALF foo-pane.test.mjs"* ]] \
  && pass "24. RED CONTROL: the id's brief is another review's: the line's word, with a NOTE -> exit 0" || fail "24. other brief (rc $rc: $out)"
c24 REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(l24 "$N24" box-b)"
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* && "$out" == *"E2E-HALF foo-pane.test.mjs"* ]] \
  && pass "24. RED CONTROL: the same from box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX OK" || fail "24. syntax (rc $rc: $out)"
c24 REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(l24 clean box-b)"
[[ $rc -eq 1 && "$out" == "SYNTAX FAIL"*"MISSING e2e foo-pane.test.mjs"* ]] \
  && pass "24. control: box-b with no NOT RUN entry -> SYNTAX FAIL" || fail "24. syntax control (rc $rc: $out)"
b24 "$W12" "$CODE24"; c24 REVIEW_LINE="$(l24 "$N24" box-a "node --test tests/unit/bar.test.mjs; bash qux.tst.sh")"
[[ $rc -eq 3 && "$out" == *"MISSING qux.tst.sh"* ]] \
  && pass "24. control: a ran: name the CODE seat's log lacks -> MISSING, exit 3" || fail "24. false ran (rc $rc: $out)"
g checkout -qb two24 "$W12"; sed -i 's/other-root/foo-pane-root/' "$R/csi-spl-wui/tests/e2e/other.test.mjs"
sed -i 's/class="b"/class="c"/' "$R/csi-spl-wui/src/components/FooPane.vue"; g commit -qam two
S24="$(git -C "$R" rev-parse HEAD)"; b24 "$S24" "$CODE24"
L24="$(l24 "NOT RUN tests/e2e/other.test.mjs: TESTS half, x-tests-r7")"; c24 REVIEW_LINE="${L24/ $W12 / $S24 }"
[[ $rc -eq 3 && "$out" == *"E2E-HALF other.test.mjs"* && "$out" == *"MISSING e2e foo-pane.test.mjs"* ]] \
  && pass "24. control: two files selected, one entry -> the other is MISSING e2e, exit 3" || fail "24. per file (rc $rc: $out)"
rm -rf "${T:?}/m-159"

# 27. whole test sets cited from CI (SPL-9277) ----------------------------------
mkdir -p "$T/stub"; J27="$T/j27.jsonl"; printf '%s\n' '{"input":{"command":"bash '"$TST"'"}}' >"$J27"
# the stub reads a run as gh 2.23 does: 30 jobs from `run view`, all of them from the API (SPL-9652)
printf '#!/bin/bash\necho "$*" >>"%s/gh27.log"\nexec bash "%s" "%s/run27.json" "$@"\n' "$T" "$PROJ_ROOT/src/bash/tests/gh-run-stub.sh" "$T" >"$T/stub/gh"; chmod +x "$T/stub/gh"
PG27='hub: Postgres gate, pg coverage floor' ORC27='orc: hermetic action tests (stubbed gcloud/curl/docker)'
# run27 <sha> <status> <conclusion> [<job id>|<name>|<status>|<conclusion>]...: the run gh answers with
run27() { local s="$1" st="$2" c="$3"; shift 3
  printf '%s\n' "$@" | jq -Rn --arg s "$s" --arg st "$st" --arg c "$c" '{headSha: $s, status: $st, conclusion: $c,
    jobs: [inputs | split("|") | {databaseId: (.[0] | tonumber), name: .[1], status: .[2], conclusion: .[3]}]}' >"$T/run27.json"; }
GOOD27=("71|$PG27|completed|success" "81|$ORC27 1/2|completed|success" "82|$ORC27 2/2|completed|success" "91|wui: unit tests + typecheck|completed|skipped")
c27() { out="$(chk REVIEW_LINE="$(cline "$1" "$J27" "${2:-box-a}")" REVIEW_LINE_SYNTAX="${3:-0}")"; rc=$?; }
run27 "$CSHA" completed success "${GOOD27[@]}"
c27 "bash $TST; CI 1000001 job 71; CI run 1000001 job 82"
[[ $rc -eq 0 && "$out" == *"CI-OK 1000001 $PG27"* && "$out" == *"CI-OK 1000001 $ORC27"* && "$out" == *"OK 1 of 1"* ]] \
  && pass "27. a box test and two whole sets of a green run on the sha -> CI-OK each, exit 0" || fail "27. good (rc $rc: $out)"
c27 "bash other.tst.sh; CI 1000001 job 71"
[[ $rc -eq 3 && "$out" == *"MISSING other.tst.sh"* ]] && pass "27. control: a good cite excuses no box test the log lacks -> MISSING, exit 3" || fail "27. box test (rc $rc: $out)"
PAD27=(); for i in $(seq 31); do PAD27+=("$i|sec: pad $i|completed|success"); done
run27 "$CSHA" completed success "${PAD27[@]}" "${GOOD27[@]}"; c27 "bash $TST; CI 1000001 job 82"
[[ $rc -eq 0 && "$out" == *"CI-OK 1000001 $ORC27"* ]] && pass "27. a run of 35 jobs, the cited shards past the 30 of gh 2.23's run view -> CI-OK" || fail "27. 35 jobs (rc $rc: $out)"
out="$(chk GH_CUT=1 REVIEW_LINE="$(cline "bash $TST; CI 1000001 job 82" "$J27" box-a)")"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL CI 1000001 job 82"*"job list cut"* ]] && pass "27. RED CONTROL: a job list cut short -> FATAL, exit 1" || fail "27. cut (rc $rc: $out)"
run27 "$CSHA" completed success "${GOOD27[@]}"
c27 "CI 1000001 job 71"
[[ $rc -eq 0 && "$out" == *"CI-OK"* ]] && pass "27. a cite alone, the change touches no test file -> exit 0" || fail "27. alone (rc $rc: $out)"
c27 "CI 1000001 job 71" box-b 1
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "27. the same from box-b -> SYNTAX OK" || fail "27. alone syntax (rc $rc: $out)"
# bad27 <label> <text the refusal holds> <cite> : exit 3 here, SYNTAX FAIL from box-b
bad27() {
  c27 "bash $TST; $3"
  [[ $rc -eq 3 && "$out" == *"MISSING CI 1000001"*"$2"* ]] && pass "27. RED CONTROL: $1 -> MISSING CI naming it, exit 3" || fail "27. $1 (rc $rc: $out)"
  c27 "bash $TST; $3" box-b 1
  [[ $rc -eq 1 && "$out" == "SYNTAX FAIL"*"$2"* ]] && pass "27. RED CONTROL: $1, from box-b -> SYNTAX FAIL" || fail "27. $1 syntax (rc $rc: $out)"
}
bad27 "no job id" "name the job" "CI 1000001"
bad27 "a job that is not in the run" "no such job" "CI 1000001 job 5"
bad27 "a skipped job" "wui: unit tests + typecheck: skipped" "CI 1000001 job 91"
run27 "$SHA" completed success "${GOOD27[@]}"; bad27 "a run of another sha" "$PG27: the run is of ${SHA:0:12}" "CI 1000001 job 71"
run27 "$CSHA" completed failure "71|$PG27|completed|failure"; bad27 "a red job" "$PG27: failure" "CI 1000001 job 71"
run27 "$CSHA" completed failure "${GOOD27[@]:0:2}" "82|$ORC27 2/2|completed|failure"; bad27 "a red sibling shard" "$ORC27 2/2: failure" "CI 1000001 job 81"
bad27 "a green job of a red run" "$ORC27 2/2: failure" "CI 1000001 job 71"
run27 "$CSHA" completed success "${GOOD27[@]:0:2}"; bad27 "a missing shard" "$ORC27 1/2: 1 of 2 shards" "CI 1000001 job 81"
run27 "$CSHA" completed cancelled "${GOOD27[@]}"; bad27 "a cancelled run" "$PG27: the run is cancelled" "CI 1000001 job 71"
run27 "$CSHA" in_progress "" "71|$PG27|in_progress|"; bad27 "an unfinished job" "$PG27: in_progress" "CI 1000001 job 71"
run27 "$CSHA" in_progress "" "${GOOD27[@]}"; bad27 "an unfinished run" "$PG27: the run is in_progress" "CI 1000001 job 71"
run27 "$CSHA" completed success "81|orc: hermetic (mapped) action tests (stubbed gcloud/curl/docker) 1/1|completed|success"
bad27 "a mapped job" "(mapped) action tests (stubbed gcloud/curl/docker) 1/1: this job runs no whole test set" "CI 1000001 job 81"
# a run with express_base + express_full (SPL-9608): the orc suite in full, the untouched wui part skipped
FULL27=("71|$PG27|completed|success"); for k in 1 2 3 4 5; do FULL27+=("8$k|$ORC27 $k/5|completed|success"); done
run27 "$CSHA" completed success "${FULL27[@]}" "91|wui: unit tests + typecheck|completed|skipped" "92|wui: browser e2e|completed|skipped"
c27 "bash $TST; CI 1000001 job 83"
[[ $rc -eq 0 && "$out" == *"CI-OK 1000001 $ORC27"* ]] && pass "27. the full orc job of a run that skipped the wui part -> CI-OK, exit 0" || fail "27. express_full (rc $rc: $out)"
bad27 "the browser suite that run skipped" "wui: browser e2e: skipped" "CI 1000001 job 92"
run27 "$CSHA" completed success "71|$PG27|completed|success" "80|$ORC27|completed|skipped"
bad27 "an orc suite the run skipped" "$ORC27: skipped" "CI 1000001 job 71; CI 1000001 job 80"
: >"$T/run27.json"; c27 "bash $TST; CI 1000001 job 71"
[[ $rc -eq 1 && "$out" == *"FATAL CI 1000001 job 71"* ]] && pass "27. RED CONTROL: gh gives no run -> FATAL, exit 1" || fail "27. gh silent (rc $rc: $out)"
rm -f "$T/gh27.log"; c27 "bash $TST"
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* && ! -e "$T/gh27.log" ]] && pass "27. control: a line that cites no run never calls gh" || fail "27. no cite (rc $rc: $out)"
R27="$T/repo27"; cp -r "$R0" "$R27"; echo 'echo t' >"$R27/z.tst.sh"; git -C "$R27" add z.tst.sh
git -C "$R27" -c user.name=t -c user.email=t@example.com commit -qm z; S27="$(git -C "$R27" rev-parse HEAD)"
run27 "$S27" completed success "${GOOD27[@]}"; l27="$(cline "CI 1000001 job 71" "$J27")"
out="$(chk REVIEW_LINE_REPO="$R27" REVIEW_LINE="${l27/ $CSHA / $S27 }")"; rc=$?
[[ $rc -eq 3 && "$out" == *"NOTE"*"z.tst.sh"* && "$out" == *"names no test"* ]] \
  && pass "27. RED CONTROL: a cite alone on a change that touches z.tst.sh -> exit 3, naming it" || fail "27. touched test (rc $rc: $out)"
suites27="$(sed -n "s/^_SPL_RLC_CI_SUITES='\(.*\)'$/\1/p" "$PROJ_ROOT/src/bash/run/spl-review-line-check.func.sh")"
# the names of wf 10 as an unmapped run shows them: each ${{ }} with quoted words gives its last word, else nothing
wf27="$(sed -nE 's/^    name: "(.*)"$/\1/p' "$APP_ROOT/.github/workflows/10_ci-quality.yml" |
  sed -E "s/\\$\{\{[^}]*'(wui: browser e2e)' *\}\}/\1/; s/\\$\{\{[^}]*\}\}//g")"
for w27 in "hub: gofmt" "hub: Postgres gate" "hub: live tests" "wui: unit tests" "wui: browser e2e" "iac: tfvars" "orc: hermetic action" "orc: feature" "orc: delivery-graph" "rust: " "cnf: "; do
  grep -qF "$w27" <<<"$(grep -E "$suites27" <<<"$wf27")" && pass "27. '$w27' is a job of wf 10 the check knows" || fail "27. '$w27' names no job of wf 10, or not a known suite"
done
# 28. Python unittests (SPL-10210) -------------------------------------------------
j28() { python3 -c 'import json, sys; [print(json.dumps({"input": {"command": c}})) for c in sys.argv[1:]]' "$@" >"$T/j28.jsonl"; }
ok28() { # <what> <ran:> <n of n> <log command>...
  local what="$1" ran="$2" n="$3"; shift 3; j28 "$@"
  out="$(chk REVIEW_LINE="$(cline "$ran" "$T/j28.jsonl")")"; rc=$?
  [[ $rc -eq 0 && "$out" == *"OK $n of $n"* ]] && pass "28. $what -> OK $n of $n" || fail "28. $what (rc $rc: $out)"
}
no28() { # <what> <ran:> <text in the output> <log command>...
  local what="$1" ran="$2" want="$3"; shift 3; j28 "$@"
  out="$(chk REVIEW_LINE="$(cline "$ran" "$T/j28.jsonl")")"; rc=$?
  [[ $rc -eq 3 && "$out" == *"$want"* ]] && pass "28. control: $what -> $want, exit 3" || fail "28. control: $what (rc $rc: $out)"
}
ok28 "RED CONTROL: ran: names only test_beans.py" "python3 tests/test_beans.py" 1 "cd /x && python3 tests/test_beans.py"
ok28 "RED CONTROL: the claim names the file, the log the module" "test_beans.py" 1 "cd /x; PYTHONPATH=lib nice -n 19 python3 -B -m unittest -v tests.test_beans 2>&1 | tail -5"
ok28 "RED CONTROL: the claim names the module, the log the file" "python3 -m unittest -v tests.test_beans: 4 ok" 1 "sudo -u u env A=1 python3 -W error /x/tests/test_beans.py -v > /tmp/o.log 2>&1"
ok28 "both forms are one test, a class and a method name its module" "python3 -m unittest -k test_red test_beans.TestPod.test_red; test_beans.py." 1 "python3 -m unittest test_beans.TestPod.test_red -k test_red"
ok28 "two modules, bash -c, \$( ... ) and a line break" "python3 -m unittest test_beans test_peas green on head" 2 "bash -c 'cd x && python3 -m unittest test_beans > /tmp/o.txt'" 'out="$(python3 -m unittest \
  -v test_peas 2>&1)"; echo "$out"'
ok28 "discover -p <file>, pytest <file>::<class>" "test_beans.py; test_peas.py" 2 "python3 -m unittest discover -s tests -p 'test_beans.py'" "python3 -m pytest -q tests/test_peas.py::TestPod"
no28 "a claim that never ran" "test_beans.py" "MISSING test_beans.py" "python3 -m unittest test_beans_more test_peas" "python3 -m unittest"
no28 "the file is only read" "python3 -m unittest test_beans" "MISSING test_beans.py" "cat test_beans.py; sed -n 1,9p test_beans.py | head" \
  "grep -n 'python3 test_beans.py' notes.txt; git show HEAD:tests/test_beans.py" "echo python3 test_beans.py" "python3 -m py_compile test_beans.py; python3 lint.py test_beans.py" \
  "cat >brief.md <<'EOF'
python3 test_beans.py
EOF"
no28 "-m unittest with no module" "python3 -m unittest -v" "names no test" "python3 -m unittest -v"
no28 "only the value of -k" "python3 -m unittest -k test_red" "names no test" "python3 -m unittest -k test_red"
no28 "another *.py script stays a command, no test" "python3 count_beans.py" "names no test" "python3 count_beans.py"
no28 "the name only in an aside" "python3 count_beans.py (not test_beans.py)" "names no test" "python3 test_beans.py; python3 count_beans.py"
no28 "a name that runs on (.bak)" "cat test_beans.py.bak" "names no test" "cat test_beans.py.bak"
out="$(chk REVIEW_LINE_SYNTAX=1 REVIEW_LINE="$(cline "python3 -m unittest test_beans" "$T/j28.jsonl" box-b)")"; rc=$?
[[ $rc -eq 0 && "$out" == *"SYNTAX OK"* ]] && pass "28. RED CONTROL: box-b, REVIEW_LINE_SYNTAX=1 -> SYNTAX OK" || fail "28. syntax (rc $rc: $out)"
# 25. go test flag spellings and ( ... ) asides (SPL-8944, c-486's line) --------
J25="$T/j25.jsonl" H25="csi-spl-api/src/bash/tests/hub-pg.tst.sh"
printf '%s\n' '{"input":{"command":"cd api && go test -count=1 -run '\''AuthReplica'\'' ./internal/store/ ./internal/hub/ ./internal/action/"}}' \
  '{"input":{"command":"docker exec pg psql -c \"GRANT SET ON PARAMETER temp_file_limit TO hub\""}}' \
  '{"input":{"command":"sudo -u u bash -c '\''cd api && go test ./internal/wire -v -run=TestWire -p 1'\''"}}' >"$J25"
R25="go test -run AuthReplica ./internal/store/ ./internal/hub/ ./internal/action/ on head with PostgreSQL 16 (ok ok ok, 27 AuthReplica tests PASS); store 1224 tests 2 FAIL TestSQLExecutorTempSpace (my DB lacked the $H25 GRANT SET ON PARAMETER temp_file_limit; ok after the grant)"
out="$(chk REVIEW_LINE="$(cline "$R25" "$J25")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"*"go test -run AuthReplica ./internal/store/ ./internal/hub/ ./internal/action/"* && "$out" != *hub-pg* ]] \
  && pass "25. RED CONTROL: c-486's line (-count=1 and quotes in the log, hub-pg.tst.sh only in an aside) -> OK 1 of 1 (was MISSING both, exit 3)" || fail "25. c-486 line (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "go test -count=1 -run 'TestWire' ./internal/wire/; go test -run TestWire" "$J25")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 2 of 2"* ]] \
  && pass "25. flags in another order, -run=, inside bash -c, a -run alone -> OK 2 of 2" || fail "25. flag order (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "${R25%% (*}; bash $H25 (twice)" "$J25")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING hub-pg.tst.sh"* && "$out" == *"1 of 2"* ]] \
  && pass "25. control: a script named outside the aside and never run -> MISSING hub-pg.tst.sh, exit 3" || fail "25. missing script (rc $rc: $out)"
out="$(chk REVIEW_LINE="$(cline "go test -run AuthReplicaX ./internal/store/; go test -run AuthReplica ./internal/nope/; go test -run TestWire ./internal/store/" "$J25")")"; rc=$?
[[ $rc -eq 3 && "$out" == *"MISSING go test -run AuthReplicaX ./internal/store/"* && "$out" == *"MISSING go test -run AuthReplica ./internal/nope/"* \
  && "$out" == *"MISSING go test -run TestWire ./internal/store/"* && "$out" == *"0 of 3"* ]] \
  && pass "25. control: another -run pattern, a package not run, a pattern run on another package -> MISSING each, exit 3" || fail "25. missing go test (rc $rc: $out)"
A25="$T/j25a.jsonl" B25="$T/j25b.jsonl" E25=tests/e2e/foo-pane.test.mjs
printf '%s\n' '{"input":{"command":"bash csi-spl-orc/src/bash/tests/spl-review-line-check.tst.sh"}}' >"$A25"
out="$(chk REVIEW_LINE="$(cline "bash spl-review-line-check.tst.sh (not $E25, docs only)" "$A25")")"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* && "$out" != *foo-pane* ]] \
  && pass "25. RED CONTROL (W1): an e2e path only in an aside is no claim -> OK 1 of 1 (was MISSING foo-pane.test.mjs, exit 3)" || fail "25. e2e aside (rc $rc: $out)"
printf '%s\n' '{"input":{"command":"pnpm run typecheck"}}' '{"input":{"command":"sed -n 1,40p '"$E25"'; cat run-e2e-tests.mjs foo-pane.test.mjs"}}' >"$B25"
for r25 in "only read $E25, did not run" "not run-e2e-tests.mjs foo-pane.test.mjs"; do
  out="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE="review: m-159@box-a mistral PASS $W12 ran: pnpm run typecheck ($r25) | read: 9 PASS | log: m-159@box-a:$B25")"; rc=$?
  [[ $rc -eq 3 && "$out" == *"MISSING e2e foo-pane.test.mjs"* ]] \
    && pass "25. RED CONTROL (W1): a WUI commit's e2e file only in the aside ($r25) -> MISSING e2e, exit 3 (was OK, exit 0)" || fail "25. e2e map aside ($r25) (rc $rc: $out)"
done

# 29. one chk call loads the check's run files only (SPL-10288) ----------------
# shellcheck disable=SC2016
printf '%s\n' 'exec {fd29}>>"$TR29"; BASH_XTRACEFD=$fd29; set -x' >"$T/env29"
printf '%s\n' '{"input":{"command":"bash '"$TST"'"}}' >"$T/j29.jsonl"
cost29() { : >"$T/tr29"; out="$(chk BASH_ENV="$T/env29" TR29="$T/tr29" REVIEW_LINE="$(line "bash $TST" "$T/j29.jsonl")" "$@")"; rc=$?
  n="$(grep -acE '^\++ (source|\.) .*/src/bash/run/[^/]+\.func\.sh' "$T/tr29")"; }
cost29
[[ $rc -eq 0 && "$out" == *"OK 1 of 1"* && $n -gt 0 && $n -le 10 ]] && pass "29. one chk call sources $n run files (<= 10)" || fail "29. one chk call sources $n run files, want 1..10 (rc $rc: $out)"
cost29 IN_ORC_RUN=
[[ $rc -eq 0 && $n -gt 10 ]] && pass "29. CONTROL: with every run file sourced the count is over 10 ($n)" || fail "29. control: $n (rc $rc: $out)"

# 30. the e2e selection of a sha is kept (SPL-10462) ---------------------------
# A copy of the check beside a stub map: it selects what $SEL30 says and logs each call.
D30="$T/d30"; RUN30="$D30/csi-spl-orc/src/bash/run"; MAP30="$D30/csi-spl-iac/src/bash/run/check-pre-push-e2e.func.sh"
mkdir -p "$RUN30" "${MAP30%/*}"; cp "$PROJ_ROOT/src/bash/run/spl-review-line-check.func.sh" "$RUN30/"
# shellcheck disable=SC2016
printf '%s\n' '_ppe_select() { echo x >>"$N30"; [[ -z "${ERR30:-}" ]] || echo "sort: write failed: No space left on device" >&2
  printf "%b" "$SEL30"; return "${RC30:-0}"; }' >"$MAP30"
K30="$T/keep30" N30="$T/n30" S30='tests/e2e/foo-pane.test.mjs 9 30\nCUT tests/e2e/other.test.mjs 1 30 cap\n'
# sel30 [VAR=value]...: one selection in a fresh shell -> out, n (the map's calls so far)
sel30() {
  out="$(env LC_ALL=C REVIEW_LINE_REPO="$R" REVIEW_LINE_E2E_KEEP="$K30" N30="$N30" SEL30="$S30" SHA30="$W12" "$@" \
    bash -c 'source "$0"; eval "${PRE30:-}"; _spl_review_line_e2e_files "$SHA30"' "$RUN30/spl-review-line-check.func.sh" 2>"$T/err30")"
  n="$(grep -c . "$N30")"
}
fresh30() { rm -rf "$K30"; : >"$N30"; sel30 "$@"; }
is30() { [[ "$n" == "$2" && "$out" == "$3" ]] && pass "30. $1" || fail "30. $1: the map ran $n times, want $2; out '$out', want '$3'"; }
kept30() { find "$K30" -type f 2>/dev/null | grep -c .; }
F30=foo-pane.test.mjs
fresh30; sel30; sel30; is30 "RED CONTROL the map runs once for three checks of one sha" 1 "$F30"
# (1) each input is in the name: its change runs the map again
g checkout -qB k30 "$D12"; g commit -q --allow-empty -m same
sed -i 's/class="b"/class="c"/' "$R/csi-spl-wui/src/components/FooPane.vue"; g commit -qam wui2; W30="$(git -C "$R" rev-parse HEAD)"
base30() { echo "PRE30=_spl_review_line_base() { echo $(git -C "$R" rev-parse "$1"); }"; }
# changed30 <what> <first run's VAR=value> <second run's VAR=value>...
changed30() { fresh30 "$2"; sel30 "${@:3}"; is30 "RED CONTROL $1 changed -> the map runs again" 2 "$F30"; }
changed30 "the sha (same base, same files)" "$(base30 "$W12^")" "$(base30 "$W12^")" SHA30="$W30"
fresh30 SHA30="$W30"; sel30 SHA30="$W30" "$(base30 "$W30~2")"; is30 "RED CONTROL the base (same sha, same files) changed -> the map runs again" 2 "$F30"
changed30 "the count limit" A=1 PRE_PUSH_E2E_MAX=3
changed30 "the time limit" A=1 PRE_PUSH_E2E_BUDGET=9
changed30 "the locale" A=1 LC_ALL=C.UTF-8
fresh30; cp "$RUN30/spl-review-line-check.func.sh" "$T/code30"; sed -i 's/local repo map=/local newer repo map=/' "$RUN30/spl-review-line-check.func.sh"; sel30
is30 "RED CONTROL the code of the function changed -> the map runs again" 2 "$F30"; cp "$T/code30" "$RUN30/spl-review-line-check.func.sh"
fresh30; echo '# newer' >>"$MAP30"; sel30; is30 "RED CONTROL the map file changed -> the map runs again" 2 "$F30"
# (2) only a whole, good answer is kept
fresh30 RC30=1; is30 "a map that exits 1: its answer as before" 1 "$F30"; sel30; is30 "RED CONTROL a map that exits 1 is not kept" 2 "$F30"
fresh30 ERR30=1; grep -q 'No space left' "$T/err30" && pass "30. the map's error is still shown" || fail "30. error lost: $(cat "$T/err30")"
sel30; is30 "RED CONTROL a map that says a write failed, exit 0, is not kept" 2 "$F30"
fresh30 'PRE30=tar() { cat >/dev/null; return 2; }'; sel30; is30 "RED CONTROL a failed unpack is not kept" 2 "$F30"
fresh30 SEL30=; [[ "$(cat "$K30"/* 2>/dev/null)" == $'none\nend' ]] && pass "30. no test selected is kept as the word none" || fail "30. none: $(cat "$K30"/* 2>&1)"
sel30 SEL30=; is30 "no test selected, read again: nothing, the map ran once" 1 ""
for b30 in "" "$F30" "x; y.test.mjs"$'\n'end; do
  fresh30; f30="$(find "$K30" -type f)"; printf '%s' "$b30" >"$f30"; sel30
  is30 "RED CONTROL a kept file that is not whole ('${b30//$'\n'/ }') is not read" 2 "$F30"
done
# (3) only this user's file, in a closed folder of this user
wrong30() { f30="$(find "$K30" -type f)"; printf 'other.test.mjs\nend\n' >"$f30"; }
fresh30; wrong30; sel30; is30 "control: a whole file of this user is read" 1 other.test.mjs
# shellcheck disable=SC2016
sel30 'PRE30=eval "$(declare -f _spl_review_line_kept_read | sed "s,-O ..1.,-O /etc/passwd,")"'
is30 "RED CONTROL a file of another user is not read" 2 "$F30"
fresh30; wrong30; mv "$f30" "$T/else30"; ln -s "$T/else30" "$f30"; sel30; is30 "RED CONTROL a link is not read" 2 "$F30"
fresh30; wrong30; chmod 770 "$K30"; sel30; is30 "RED CONTROL a folder others can write is not used" 2 "$F30"
fresh30; [[ "$(stat -c %a "$K30")" =~ ^2?700$ && "$(stat -c %a "$K30"/*)" == 600 ]] && pass "30. the folder is 0700, the file 0600" || fail "30. modes $(stat -c '%a %n' "$K30" "$K30"/*)"
sel30 REVIEW_LINE_E2E_KEEP=/proc/none30; is30 "a folder that cannot be made: worked out as before" 2 "$F30"
# (4) old files go, at the next write
fresh30; touch -d '8 days ago' "$K30/old30"; touch -d '5 days ago' "$K30/new30"; sel30 PRE_PUSH_E2E_MAX=3
[[ ! -e "$K30/old30" && -e "$K30/new30" && "$(kept30)" == 3 ]] && pass "30. RED CONTROL a file of 8 days goes, one of 5 days stays" || fail "30. age: $(ls "$K30")"
# (5) the same verdict with and without the file, real map: PASS, the CODE half that review-go lets WAIT, invalid
H30="$(l12 "$W12" "node run-e2e-tests.mjs tests/e2e/other.test.mjs")"
for c30 in "0|PASS|$(l12 "$W12" "node run-e2e-tests.mjs tests/e2e/foo-pane.test.mjs")" "0|a CODE half (WAIT)|${H30/9 PASS/9 PASS; NOT RUN tests\/e2e\/foo-pane.test.mjs: TESTS half, x-tests-r7}" "3|invalid|$H30"; do
  IFS='|' read -r want30 w30 _ <<<"$c30"; l30="${c30#*|*|}"; rm -rf "$K30"
  a30="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE_E2E_KEEP=/proc/none30 REVIEW_LINE="$l30")"; ra=$?
  b30="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE_E2E_KEEP="$K30" REVIEW_LINE="$l30")"; rb=$?
  d30="$(chk REVIEW_LINE_REPO="$R" REVIEW_LINE_E2E_KEEP="$K30" REVIEW_LINE="$l30")"; rd=$?
  [[ "$ra $rb $rd" == "$want30 $want30 $want30" && "$a30" == "$b30" && "$b30" == "$d30" && "$(kept30)" == 1 ]] &&
    pass "30. $w30: the same words and exit $want30 with no file, as it is written and as it is read" || fail "30. $w30: rc $ra $rb $rd kept $(kept30): $a30 / $d30"
done

echo "spl-review-line-check: ${fails} failure(s)"
[ "$fails" -eq 0 ]
