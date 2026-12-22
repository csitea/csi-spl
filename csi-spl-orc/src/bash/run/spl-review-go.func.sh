#!/bin/bash
#------------------------------------------------------------------------------
# @description A verified cross-vendor review PASS sends the author its GO at
# @description once (spec 157 Rule 1, row B4, SPL-4101; owner HUM-10, t1
# @description 99ffa592 msg a99676b7: "What could be automated to be done
# @description without any intelligence?"). On the machine that holds the
# @description dispatch lease it reads the spool of every dispatch seat of the
# @description box ($SPOOL_ROOT/<seat>/{inbox,archive}, newer than
# @description REVIEW_GO_MAX_AGE minutes; the holder, LEASE_MASTER,
# @description LEASE_FAILOVER and role seats 2 and 3, _spl_review_go_vseats:
# @description the lease moves between them, SPL-9349; only the holder sends) for
# @description result / note messages holding an R7 line (`review: <id>@<box>
# @description <vendor> PASS|FAIL <sha> ran: ... | read: ... | log: ...`) sent
# @description by that reviewer, and checks each one, in this order (exit code
# @description of the check in brackets; REVIEW_GO_MSG runs one message file
# @description and returns it):
# @description   [1] the verdict is PASS (a FAIL is never checked further),
# @description       and the read: part does not say FAIL as a verdict
# @description       (`JUDGMENT|VERDICT|OVERALL|REVIEW FAIL`, `FAIL W<n>`;
# @description       a count such as `red control 2 FAIL` is no verdict)
# @description  [13] the read: part names no open blocking finding: a W<n>
# @description       whose clause (cut at `;` and `. `) does not say closed,
# @description       folded, fixed or resolved (spec 206 F2 target 4, row
# @description       R06; the docs-only path's rc 13 is its own, below)
# @description       An N<n> note never holds: once the reviewer is placed
# @description       and of another vendor, each open N<n> goes to the
# @description       cleanup queue (do_spl_n_notes_queue, spec 208 Part 5)
# @description   [3] the reviewer was placed for it: its brief has a
# @description       `| author | ... |` table row whose sha / head / commits
# @description       cell abbreviates the reviewed sha, or whose task cell is
# @description       the message's task; no such row: it names one author in
# @description       prose (`Author <id>@<box>`) and the sha or the task.
# @description       A brief with a line-start `Author: <id>` line names its
# @description       author(s) on those lines only; the prose elsewhere in it
# @description       is context ("the T082 lane (author c-414)", b23-01).
# @description       The reviewer is <id>@<box> of the message's from (a bare
# @description       from is this box: LEASE_MACHINE, else the desk box). On
# @description       this box its brief is $SPOOL_ROOT/<reviewer>/lifetime/
# @description       brief.md, else (the seat retired) the newest
# @description       $SPOOL_ROOT/.retired/<reviewer>.<gen>/lifetime/brief.md
# @description       when its row places the author for the sha or task and
# @description       its `Placement slug` is the seat's title, or (a title
# @description       that is no slug) a dispatch/briefs copy whose row names
# @description       the same author (SPL-8981), else dispatch/briefs/<title
# @description       of its identity record>.md; a seat of another box is
# @description       never judged on this box's records of the same id (one
# @description       id can be two seats, c-700@<box-a> and c-700@<box-b>, SPL-4427).
# @description       Then, either box, the fleet lane map's rows of <id>@<box>
# @description       (the hub, read as do_spl_lane_map reads it): dispatch/
# @description       briefs/<slug of the row's <id>-<slug> branch>.md, else
# @description       the briefs whose first heading the row's scope opens;
# @description       the first whose row matches. None: rc 3 naming both
# @description       boxes. A brief that has one author but neither the sha
# @description       nor the task (a delta re-review) is held on that reason
# @description   [2] the reviewer's vendor differs from the author's
# @description       (rounds-rulebook 2.7.2; the vendor is the id letter),
# @description       except a claude reviewer whose placement the placer
# @description       recorded as the review precedence's fall-through to
# @description       its last step, claude, no earlier than the seat's
# @description       start (SPL-8960, _spl_review_go_fallthrough)
# @description   [7] the author's own brief ($SPOOL_ROOT/<author>/lifetime/
# @description       brief.md when the row's author box is this box or none,
# @description       else the dispatch/briefs/<slug>.md the reviewer brief
# @description       names on its `Author brief:` line, else the lane map's
# @description       as in [3], a scope match only when it is one brief,
# @description       and only a brief tied to the work: named <slug> of the
# @description       row's review/<slug> branch, or naming that branch or
# @description       the sha; never the task, a shared topic) is
# @description       on this box (unread = not verified)
# @description   [4] that brief names no owner-go keyword (apply, do-provision,
# @description       do-tf-apply, PROBE_PRD_GO, DRY_RUN=0, ENV=prd, IAM,
# @description       billing, service account key, /etc/; spec 7.1.2) in
# @description       its instruction text (not in a Why / What happened /
# @description       Symptom / Evidence / Background / Context / History /
# @description       Trace / Observed / Measured section, a Never / Don't /
# @description       Do not / Out of scope section, SPL-5915, a `>` quote or
# @description       a negated `does not apply`, SPL-5670; a fenced block
# @description       is dropped only inside such a section, b54-02,
# @description       or a prohibition `no [w [w [w]]] apply`, b44-01,
# @description       not after a condition word in its clause: `If no
# @description       errors apply` still counts, b45-01;
# @description       not a `cmd` -> result measurement in a section whose
# @description       heading says `verbatim`, SPL-5696),
# @description       or it carries `Owner-go: <msg id>` and a message with
# @description       that id from HUM-<n> is in a dispatch seat's spool or desk
# @description       spools
# @description   [6] the reviewer's log is on this box (do_spl_review_line_check
# @description       exit 2: never fetched), [8] and that check passes: every
# @description       module test named in ran: is a command in the log (a
# @description       docs-only line names none: refused)
# @description  [12] unless that check says DOCS-ONLY, every test the author
# @description       brief's instruction text names (*.tst.sh, test-*.sh but
# @description       not *.inc.sh, *.test.mjs, rc<NN>*.sh, shellcheck; not
# @description       the author's own gate step, do_check_pre_push or
# @description       PRE_PUSH_TIER=full, SPL-8797) is in
# @description       ran:, or in read: as `NOT RUN <item>: <why>` (rulebook
# @description       C4, b52-02); not read from a Why / Never / Files you
# @description       must NOT touch / At brief time / Lane-map clearance
# @description       section (a fenced block in it too; elsewhere a fenced
# @description       block is read, b55-02), a `>` quote, a NOT / never /
# @description       except / excluding / stay off name or name run, nor
# @description       the ( ) or : list after its object (`NOT row 02's
# @description       files (`a.test.mjs`, ...)`, SPL-6838), nor a sibling row's
# @description       rc<NN>-<round>.sh (the brief's own round, another row;
# @description       another round's red control still counts)
# @description       ; a round row brief (a plan table with a `test or red
# @description       control` column) is read only in its own row's cell
# @description       of that column and its `## Files: ONLY` (SPL-7948)
# @description   [5] the row's branch on origin (git ls-remote, read only) is
# @description       still the reviewed sha; else (SPL-5670) the sha is the
# @description       tip of another origin ref (a re-push under a new name),
# @description       or the branch is not on origin and the sha is on
# @description       origin's master ("on origin/master": it landed, b27-01),
# @description       else on this box's local branch of that name or in the
# @description       HEAD of a worktree on it or named for the author ("found
# @description       locally only"); the GO and its log line say which
# @description  [10] no other review seat waits: every other dispatch/briefs/
# @description       <slug>.md naming the same one author and the reviewed
# @description       sha (an agy strings seat beside the grok R7, SPL-4251;
# @description       <slug> and hand-<box>-<slug> are one seat, SPL-5670)
# @description       has its verified PASS logged as `WAIT <ts> <msg_id>
# @description       <task_id> <author_id> <reviewer_id> <sha> <slug>`; while
# @description       one has none, this PASS is logged as such a WAIT line
# @description       (the holder told once) and the GO waits for the last
# @description       seat's PASS; a seat retired (every identity record
# @description       titled <slug> is in agents/retired/, none live) that
# @description       sent no dispatch seat a review line for the sha waits for
# @description       nothing (it was re-placed, SPL-4316); a seat with no
# @description       identity record and no lane branch whose spawn asks on
# @description       the hub (placement <vendor>:[hand-<box>-]<slug>, every
# @description       state) were all declined or dead was never placed and
# @description       waits for nothing (SPL-8024); the hub unread, or no
# @description       such ask (a hand placement), it still waits; and in a
# @description       two-seat review (the reviewer's brief has a
# @description       `Review-Half: CODE|TESTS` line, do_spl_review_split,
# @description       SPL-8408) no other reviewer's newest R7 line for the
# @description       sha in a dispatch seat's spool is a FAIL: a FAIL from either
# @description       seat sends it back, so this PASS is logged as a WAIT
# @description       naming that FAIL (its seat's later PASS on the sha
# @description       still sends the GO), and while no verified PASS of the
# @description       OTHER half is logged (a WAIT row of the Review-Pair:
# @description       seat or of a seat whose brief is the other half) this
# @description       half's PASS is a WAIT too, one INFO naming the missing
# @description       half: no GO, no lander on one half (SPL-8929); a
# @description       one-seat review: as before; and
# @description       a line that leaves e2e files to the TESTS seat (`NOT RUN
# @description       tests/e2e/<f>: TESTS half, <slug>`, SPL-8794) waits until
# @description       another verified PASS for the sha, one that left none, is
# @description       logged: that seat's line check saw every selected file run.
# @description       Such a line is logged as `E2E-HALF <ts> <msg_id> <sha>`
# @description A check held only because it is on another box B is done there
# @description (spec 206 F2, rows R05 / R06, SPL-7833): [3] when the reviewer's
# @description box (the message's from) is B, [7] when the row's author box is
# @description B, [6] when the line's reviewer box is B. The verifier of B
# @description (do_spl_review_verify) sends the holder `review-verified:
# @description <msg_id> <sha> line=ok|rc<n> author-brief=<sha256|none>
# @description [author=<id>@<box>] [branch=<b>] [task=<task>]`, a
# @description `review-line-sha256: <sha256>` line, then the author brief's
# @description text. It is read only when its spool from is role seat 1 of
# @description B (`[acgmq]-001@B`; another agent of B, or a sender of another
# @description box naming B in its text, is ignored), for the same msg_id (or
# @description another copy of the verdict with the same review line, by that
# @description sha256, SPL-9193) and sha: [3] takes its author= and branch= (none: rc 3), [7] its
# @description brief text when its sha256 is author-brief= (else rc 7), and
# @description [4] and [12] then read that text; [6] takes line=ok (line=rc<n>:
# @description rc 8). No such note yet: the message waits, nothing logged, and
# @description is checked again each run until it is REVIEW_GO_VERIFY_WAIT
# @description minutes old (its ts), then held as before.
# @description When [3] came from B's note and the author is on a third box C
# @description with no brief here (retired, SPL-8969), [7] first reads the
# @description reviewer's placed brief here (dispatch/briefs/<its placement
# @description slug>.md, its row naming that author and box): the file its
# @description `Author brief:` line names counts only when its sha256 is the
# @description note's author-brief=; else [7] waits for C's note as above.
# @description REVIEW_GO_REMOTE_VERIFY=0 reads no note (the holds as before).
# @description A docs-only land request (rounds-rulebook 2.7.3, SPL-6924;
# @description owner HUM-10, t1 d14b7820, poll c31f5a38 "A - Yes") is a line
# @description `docs-only: <author>@<box> <40-hex sha> review/<slug>` sent by
# @description that author: GO without a PASS when the author brief is here
# @description [7], names no owner-go keyword [4], the sha is a commit here
# @description (fetched from the branch once) [16], the sha's change set
# @description touches only regular *.md files, no .sh under csi-spl-doc/,
# @description no symlink or gitlink [13], every commit subject in it is
# @description docs(<area>, SPL-<n>), an area before the key [15], it signs
# @description no spec or plan [14]: no commit subject names v<N>.0 (v1.0 ..
# @description v9.0) or sign(s|ed|-off), and its diff adds no more lines
# @description naming v<N>.0, or whose Status value says signed / accepted /
# @description approved / decided / adopted (not after `not`), than it
# @description removes; and the branch is still the sha [5]. It logs
# @description `POSTLAND <ts> <msg_id> <task_id> <author_id> <sha> due=<now +
# @description 1 h> n=<commits>`. Once a later run finds each of those commits
# @description on origin/master (the same stable patch-id, else the same
# @description subject and file set; SPL-6947) it tells the holder to place
# @description the post-land R7 seat on those master commits, its R7 line on
# @description the newest, by the land + 1 h, then logs `LANDED <ts> <msg_id>
# @description <task_id> <author_id> <sha> <m1>,<m2>,...`: the commits that
# @description landed, never the review sha. Not found by its due: the holder
# @description is told once to place the seat by hand (`UNMATCHED` row). That
# @description seat's PASS (on the newest or the review sha) then logs the PASS
# @description row with no second GO; its FAIL's hold note says to revert (a
# @description weekly FAIL count: refused rc=1 lines naming POSTLAND over
# @description POSTLAND rows, target < 5 %). A LANDED row of the last 24 h
# @description with no verdict (a PASS row for its author on the review or
# @description the newest master sha, or an `action=refused rc=1` line naming
# @description POSTLAND and one of them) by the land + 1 h: the holder is told
# @description once, on the same note path as UNMATCHED (`OVERDUE <ts>
# @description <msg_id> <task_id> <author_id> <sha> <newest>`; SPL-7012).
# @description Such a row that leaves the 24 h window with no OVERDUE row
# @description (every send failed) logs one WARN and `UNRAISED <ts> <msg_id>
# @description <task_id> <author_id> <sha> <newest>`, once (SPL-7020).
# @description Review depth (spec 206 F12, SPL-8334): cnf env.box.review_depth
# @description .docs_only `short` (REVIEW_DEPTH_DOCS overrides it; anything
# @description else is `full`, today's rule, byte-identical): [7] of a
# @description docs-only request whose author is on another box reads that
# @description box's review-verified note, as for an R7 line; and the LANDED
# @description note asks for a SHORT docs check seat (any vendor but the
# @description author's, the diff only, no test, under 5 min) unless a landed
# @description commit touches csi-spl-doc/specs/, which keeps the R7 seat.
# @description A revert land request (spec 206 F5 target 2, row R08,
# @description SPL-8186) is a line `revert: <author>@<box> <40-hex sha>
# @description revert/<x> <last green>..<range end>` sent by that author (the
# @description revert branch do_report_ci_red_note prepares, row R07): GO
# @description without a PASS, as the docs-only path, when the author brief
# @description is here [7], names no owner-go keyword [4], the sha is a commit
# @description here [16] and a pure inverse of the range [17]: the range is
# @description linear and on origin's master, the sha is ONE commit whose
# @description parent is the range end (`git rev-list --count <end>..<sha>`
# @description is 1, `<sha>^` is <end>) and its tree is the tree of <range
# @description start>^ (tree equality: a second commit under a byte-equal tip,
# @description or a line the revert adds or keeps, fails); the range is no
# @description owner's: no csi-spl-rdb/ (S8), csi-spl-cnf/ or terraform path
# @description [18], no owner-go keyword in its commit messages, read without
# @description their Owner-go: lines [4]; and the branch is still the sha [5].
# @description Then the POSTLAND row (n=1) and the post-land R7, as docs-only.
# @description Not pure: held, the normal R7 path.
# @description REVIEW_GO_REPORT=postland reads automation.log only (no lease
# @description holder needed, nothing sent): per LANDED row of the last 7
# @description days its verdict and class, then `POSTLAND-WEEK ... lands=<n>
# @description in_time=<n> late=<n> none=<n> open=<n> fail=<n>` (open: no
# @description verdict, not due yet; fail: a verdict other than PASS).
# @description  [19] the author brief has no line `Availability-Risk: serious
# @description       (<why>)` outside a code fence, or the owner signed the
# @description       change off: REVIEW_GO_SIGNOFF, else an `Owner-go:` id
# @description       of the author brief (outside a code fence), is a HUM-<n>
# @description       message here, on the change's Discussion: or Task:, or
# @description       naming its issue key or sha. The line without it: held,
# @description       one note per change (author and sha) to the holder, who
# @description       asks the owner; checked again only with REVIEW_GO_SIGNOFF
# @description       set. The risk tier (spec 208 section 3.3,
# @description       do_spl_risk_tier) is read and logged and holds nothing,
# @description       high or unread (owner HUM-10, msg 27d4deff). origin
# @description       master is fetched once per run before the first tier is
# @description       read. The docs-only and revert paths are not asked
# @description All pass: `GO <sha>` goes to the author (spool-send, kind task,
# @description the row's task, from the holder), then the line (bare ids; the
# @description task_id is the review message's, the author the brief row's)
# @description `PASS <ts> <msg_id> <task_id> <author_id> <reviewer_id> <sha>`
# @description is appended to $SPOOL_ROOT/dispatch/automation.log (the record
# @description Rule 2 reads). The msg_id is kept in a name do_log never
# @description writes (do_log sets the global msg, which a local msg of the
# @description caller would take by bash's dynamic scope: the record then held
# @description a log line and the GO went out every minute, b27-01). Any refusal sends the holder one note on task
# @description review-go (no GO, no REJECT: the judgement stays the
# @description dispatcher's) and logs `<ts> review-go <msg_id> action=refused
# @description rc=<n> ...`. A message with a final line is never checked
# @description again; a waiting hold is (SPL-8755): a WAIT row (rc 10) and a
# @description hold rc 3 / 6 / 7 for a review-verified note that did not come
# @description within REVIEW_GO_VERIFY_WAIT are checked again on each run,
# @description while the message is within REVIEW_GO_MAX_AGE, until it GOes or
# @description holds for a final reason; a re-check that holds or waits again
# @description sends no second note and logs no second line. A
# @description send that exits 5, 6 or 7 delivered the GO (its pane was not
# @description rung): recorded as sent with a WARN naming the rc, never sent
# @description again. A PASS for an author and sha that already have a PASS
# @description row is a duplicate (one review delivered under a second msg_id,
# @description e.g. a result and a note across a lease handoff, b48-01): no
# @description GO, no hold note, not counted as sent; a live run logs `<ts>
# @description review-go <msg_id> action=dedup author=<id> sha=<sha>`, a dry
# @description run prints `PLAN SKIP` and writes nothing. The dedup reads this
# @description box's automation.log only: a lease handoff to another box can
# @description still send a second GO. Any other failed GO send is not logged, so the next run
# @description tries again, except to an author who exited: retired on this machine
# @description (spool-send exit 14) or not live on its box (exit 8): the PASS
# @description is recorded and the lander queued as on a delivered GO, its
# @description brief carrying the GO, with one WARN naming the rc (SPL-9069).
# @description Nothing happens (rc 0) when the dispatch lease (LEASE_CMD=show
# @description do_spl_dispatch_lease, read only) is none, stale or held on
# @description another box. Lease files (spl-dispatch-lease*) are never
# @description written. Dry run unless DRY_RUN=0: it prints PLAN lines.
# @description The cron line: do_spl_review_go_install_cron.
# @description After a GO it sent, it queues ONE lander row (SPL-8655,
# @description spec 206 section 2.17, spl-review-go-lander.func.sh): a brief
# @description <holder>-spl<n>-land-<sha8>.md from the author brief and the
# @description review, an ask put and queued (do_spl_spawn_enqueue), a LANDER
# @description row; none when the sha is on master or a lander row or brief
# @description of the issue or the patch-id is live. REVIEW_GO_LANDER=0: off.
# @param REVIEW_GO_MAX_AGE (optional) - minutes; older messages are not read, default 60
# @param REVIEW_GO_REPORT (optional) - postland: print the weekly post-land verdict count and return, nothing sent; lost: print the approved changes nobody lands (PLAN LOST lines) from this machine's records and return, nothing sent, no lease needed
# @param REVIEW_GO_HAND (optional) - why the holder gives this GO by hand: with REVIEW_GO_MSG, the GO of a PASS that a check held, its PASS row and its lander; check [10], the other review seats, still holds it (spec 206 section 2.18)
# @param REVIEW_GO_OWNER_MSG (optional) - with REVIEW_GO_HAND: the owner's message id that allows it, needed for a same-vendor review and an owner-go task
# @param REVIEW_GO_AUTHOR (optional) - with REVIEW_GO_HAND: the author, <id>@<box>, when the reviewer's brief names none
# @param REVIEW_GO_LOST (optional) - 1 (default) runs the lost GO check on the tick; 0 does not
# @param REVIEW_GO_LOST_EVERY / REVIEW_GO_LOST_HOURS / REVIEW_GO_LOST_DAYS (optional) - minutes between two checks, default 15; the age of a GO it reads, from hours (2) to days (14)
# @param REVIEW_GO_LOST_MAX (optional) - the changes one check acts on, oldest first, default 3
# @param REVIEW_GO_MSG (optional) - one message file: check it alone, return its exit code (0 when already logged)
# @param REVIEW_GO_SIGNOFF (optional) - the owner's sign-off message id for the one message of REVIEW_GO_MSG (needed with it), when its author brief carries Availability-Risk: serious
# @param REVIEW_GO_REPO (optional) - the repo whose origin holds the branch, default this checkout
# @param REVIEW_GO_FROM (optional) - the hold note's sender, default lease.conf LEASE_ORCH, else role seat 1
# @param REVIEW_GO_REMOTE_VERIFY (optional) - 1 (default) reads the review-verified notes of the other box; 0 holds rc 3 / 6 / 7 at once, as before spec 206 R06
# @param REVIEW_GO_VERIFY_WAIT (optional) - minutes a cross-box check waits for its review-verified note before the hold, default 20, below REVIEW_GO_MAX_AGE
# @param REVIEW_DEPTH_DOCS (optional) - short or full: the docs-only review depth for this run, default the cnf env.box.review_depth.docs_only, else full
# @param REVIEW_DEPTH_CNF (optional) - the cnf file read for it, default csi-spl-cnf/csi-spl/all.env.yaml (tests)
# @param REVIEW_GO_SEND (optional) - the sender script, default spawn-agents/scripts/spool-send.sh (tests)
# @param REVIEW_GO_SUDO (optional) - how the lane map is read as the user that holds the desk pin when the running user has none (SPL-4563), default `sudo -n`
# @param REVIEW_GO_LANDER (optional) - 1 (default) queues the lander row of each GO sent; 0 queues none
# @param REVIEW_GO_LANDER_VENDOR (optional) - the lander's vendor in its SPAWN_PLACE, default claude
# @param SPAWN_PLACE_BRIEF_DIR (optional) - where the lander brief is written, default <spool root>/dispatch/briefs
# @param REVIEW_FALLTHROUGH_TSV (optional) - the placer's record of claude review seats placed by the precedence fall-through, default <spool root>/dispatch/review-fallthrough.tsv
# @param SPOOL_ROOT (optional) - the spool root, default /var/spool-hub (the cron line sets none)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_review_go
# @example DRY_RUN=0 ./run -a do_spl_review_go
# @example REVIEW_GO_REPORT=postland ./run -a do_spl_review_go
# @example REVIEW_GO_REPORT=lost ./run -a do_spl_review_go
# @example DRY_RUN=0 REVIEW_GO_MSG=<file> REVIEW_GO_HAND="<why>" REVIEW_GO_OWNER_MSG=<uuid> ./run -a do_spl_review_go
# @example REVIEW_GO_MSG=/var/spool-hub/c-002/archive/<file>.json ./run -a do_spl_review_go
#------------------------------------------------------------------------------
do_spl_review_go() {
  do_require_bin python3 || return 1
  local max="${REVIEW_GO_MAX_AGE:-60}" dry="${DRY_RUN:-1}" holder log rows n=0 mid task from mts line rc
  local -a dirs
  [[ "$max" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL REVIEW_GO_MAX_AGE must be minutes (a positive integer), got: '$max'"; return 1; }
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  [[ "${REVIEW_GO_REMOTE_VERIFY:-1}" =~ ^[01]$ ]] || { do_log "FATAL REVIEW_GO_REMOTE_VERIFY must be 0 or 1"; return 1; }
  [[ "${REVIEW_GO_VERIFY_WAIT:-20}" =~ ^[1-9][0-9]*$ ]] && (( ${REVIEW_GO_VERIFY_WAIT:-20} < max )) ||
    { do_log "FATAL REVIEW_GO_VERIFY_WAIT must be minutes below REVIEW_GO_MAX_AGE ($max), got: '${REVIEW_GO_VERIFY_WAIT:-20}'"; return 1; }
  [[ -z "${REVIEW_GO_SIGNOFF:-}" || -n "${REVIEW_GO_MSG:-}" ]] || { do_log "FATAL REVIEW_GO_SIGNOFF signs off one review: set REVIEW_GO_MSG too"; return 1; }
  local RG_MASTER="" # the one fetch of origin master of this run (_spl_review_go_fetch)
  # The cron line exports no SPOOL_ROOT: spl_lease_init's default, set before
  # its first use (SPL-4316; under set -u both cron ticks died on line 96).
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  spl_lease_init ro || return 1
  spl_lease_conf
  if [[ -n "${REVIEW_GO_REPORT:-}" ]]; then
    [[ "$REVIEW_GO_REPORT" != lost ]] || { _spl_review_go_lost_lib && _spl_review_go_lost - "$LEASE_DIR/automation.log" 1; return; }
    [[ "$REVIEW_GO_REPORT" == postland ]] || { do_log "FATAL REVIEW_GO_REPORT must be postland, got: '$REVIEW_GO_REPORT' (or lost, SPL-9514)"; return 1; }
    _spl_review_go_postland_report "$LEASE_DIR/automation.log"; return
  fi
  holder="$(_spl_review_go_holder)" || return 0
  log="$LEASE_DIR/automation.log"
  if [[ "$dry" == 0 ]]; then
    if ! { mkdir -p "$LEASE_DIR" && touch "$log"; }; then do_log "FATAL cannot write $log"; return 1; fi
    exec 7>"$LEASE_DIR/review-go.lock"
    flock -n 7 || { do_log "INFO another review GO run holds $LEASE_DIR/review-go.lock - skipped"; return 0; }
  fi
  if [[ -n "${REVIEW_GO_HAND:-}${REVIEW_GO_OWNER_MSG:-}" ]]; then
    [[ -f "${REVIEW_GO_MSG:-}" ]] || { do_log "FATAL REVIEW_GO_HAND needs REVIEW_GO_MSG=<the review message file>"; return 1; }
    _spl_review_go_lost_lib && spl_review_go_hand "$holder" "$REVIEW_GO_MSG" "$log" "$dry"; return
  fi
  if [[ -n "${REVIEW_GO_MSG:-}" ]]; then
    rows="$(_spl_review_go_scan "$max" "$REVIEW_GO_MSG")" || return 1
    [[ -n "$rows" ]] || { do_log "FATAL $REVIEW_GO_MSG holds no review line from its reviewer"; return 1; }
    IFS=$'\t' read -r mid task from mts line <<<"$rows"
    _spl_review_go_seen "$mid" "$log" && { do_log "INFO msg $mid is in $log already: not checked again"; return 0; }
    VN_FILE="$(mktemp)" || return 1
    rc=0; _spl_review_go_one "$holder" "$mid" "$task" "$line" "$log" "$dry" "$from" "$mts" || rc=$?
    rm -f "$VN_FILE"
    (( rc == 11 )) && return 0
    return "$rc"
  fi
  mapfile -t dirs < <(_spl_review_go_vseats "$holder")
  dirs=("${dirs[@]/#/$SPOOL_ROOT/}")
  rows="$(_spl_review_go_scan "$max" "${dirs[@]}")" || { do_log "WARN could not read ${dirs[*]}"; return 1; }
  VN_FILE="$(mktemp)" || return 1
  while IFS=$'\t' read -r mid task from mts line; do
    [[ -n "$mid" ]] || continue
    _spl_review_go_seen "$mid" "$log" && continue
    rc=0; _spl_review_go_one "$holder" "$mid" "$task" "$line" "$log" "$dry" "$from" "$mts" || rc=$?
    (( rc == 0 )) && n=$((n + 1))
  done <<<"$rows"
  rm -f "$VN_FILE"
  _spl_review_go_landed "$holder" "$log" "$dry"
  _spl_review_go_overdue "$holder" "$log" "$dry"
  _spl_review_go_pairs "$holder" "$dry"
  _spl_review_go_lost_lib && _spl_review_go_lost "$holder" "$log" "$dry"
  do_log "OK review GO: holder $holder, $n GO(s) sent$([[ "$dry" == 1 ]] && echo ' (DRY_RUN: planned, nothing sent)')"
}

# _spl_review_go_pairs <holder> <dry>: the merged send-back of each pair of
# parallel reviewers (spec 206 F12, SPL-8329, spl_review_pair_merge). No
# pair table (the switch was never on): nothing runs.
_spl_review_go_pairs() {
  [[ -s "${REVIEW_PAIRS_TSV:-$SPOOL_ROOT/dispatch/review-pairs.tsv}" ]] || return 0
  declare -F spl_review_pair_merge >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-standing.func.sh"
  DRY_RUN="$2" spl_review_pair_merge "$1"
}

# _spl_review_go_lost_lib: the GO by hand and the lost GO check (SPL-9514)
_spl_review_go_lost_lib() {
  declare -F spl_review_go_hand >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-go-hand.func.sh"
  declare -F _spl_review_go_lost >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-go-lost.func.sh"
}

# _spl_review_go_holder: the bare id of the live dispatch lease holder on this
# machine; 1 (an INFO on stderr) when there is none, it is stale or remote.
_spl_review_go_holder() {
  local show age
  show="$(LEASE_CMD=show do_spl_dispatch_lease 2>/dev/null)" || { do_log "INFO the dispatch lease cannot be read: nothing to do" >&2; return 1; }
  read -r LH age <<<"$show"
  if [[ -z "$LH" || "$LH" == none || ! "$age" =~ ^[0-9]+$ ]] || (( age > LEASE_STALE )); then
    do_log "INFO no live dispatch lease holder (${show:-empty}): nothing to do" >&2; return 1
  fi
  spl_lease_remote && { do_log "INFO the dispatch lease is held by $LH, on another machine: its machine sends the GO" >&2; return 1; }
  spl_lease_holder_id
}

# _spl_review_go_seen <msg> <log>: 0 when automation.log holds a FINAL line
# for the message: a PASS or POSTLAND row, or a review-go line (a refusal,
# a dedup) that is no waiting hold. A waiting hold is checked again on each
# later run until it GOes, holds for a final reason or leaves the
# REVIEW_GO_MAX_AGE window (SPL-8755; SPL-8655's GO went by hand): a WAIT
# row (rc 10, the other seat) and an `action=refused` line whose why says
# no review-verified note came within REVIEW_GO_VERIFY_WAIT (rc 3, 6 or 7,
# the check of another box, _spl_review_go_xbox). A rc 19 hold is final until
# a run brings the sign-off (REVIEW_GO_SIGNOFF), but one that names no
# Availability-Risk: line (held for its risk tier, before SPL-9655) is not.
_spl_review_go_seen() {
  awk -v m="$1" -v w="$(_spl_review_go_note_wait)" -v o="${REVIEW_GO_SIGNOFF:-}" '
    ($1 == "PASS" || $1 == "POSTLAND") && $3 == m { f = 1 }
    $2 == "review-go" && $3 == m && !($4 == "action=refused" && (index($0, w) || ($5 == "rc=19" && (o != "" || !index($0, "Availability-Risk:"))))) { f = 1 }
    END { exit !f }' "$2" 2>/dev/null
}
# _spl_review_go_note_wait: the why of a hold that waits for the other
# box's review-verified note (a function: a top-level value makes the file eager)
_spl_review_go_note_wait() { printf '%s' "no review-verified note for this msg and sha"; }

# _spl_review_go_postland <author|regex> <sha> <log>: 0 when automation.log
# holds a POSTLAND row (`POSTLAND <ts> <msg_id> <task_id> <author_id> <sha>
# due=<ts> n=<k>`) for the author and the sha: the sha got its GO docs-only;
# or a LANDED row whose master commit list ends at the sha (_spl_review_go_landed).
_spl_review_go_postland() {
  grep -qE "^POSTLAND [^ ]+ [^ ]+ [^ ]+ $1 $2 " "$3" 2>/dev/null || _spl_review_go_landed_tip "$@"
}

# _spl_review_go_landed_tip <author> <sha> <log>: 0 when a LANDED row's master
# commit list ends at the sha: it is on origin/master by that row, so check [5]
# (the row's review branch still points at the review sha) does not apply.
_spl_review_go_landed_tip() {
  grep -qE "^LANDED [^ ]+ [^ ]+ [^ ]+ $1 [0-9a-f]+ ([0-9a-f]+,)*$2$" "$3" 2>/dev/null
}

# _spl_review_go_seat_start <reviewer>@<box>: the spawned-utc
# (YYYYMMDDTHHMMSSZ) of the newest seat of that id, from this box's registry:
# its last registry.tsv row, else (a retired seat) its last
# registry.retired.tsv row. 1, nothing printed, when the start is unknown: a
# seat of another box (the same id here is another seat), a seat with a spool
# dir but no live row, no row at all, a row with no valid time (SPL-8960).
_spl_review_go_seat_start() {
  local id="${1%@*}" ts awk_last='{ k = $1; sub(/@.*/, "", k) } k == i { t = $5; f = 1 } END { print t; exit !f }'
  [[ "${1#*@}" == "$(_spl_review_go_here)" ]] || return 1
  ts="$(awk -F'\t' -v i="$id" "$awk_last" "$SPOOL_ROOT/registry.tsv" 2>/dev/null)" || {
    [[ ! -e "$SPOOL_ROOT/$id" ]] || return 1
    ts="$(awk -F'\t' -v i="$id" "$awk_last" "$SPOOL_ROOT/registry.retired.tsv" 2>/dev/null)" || return 1
  }
  [[ "$ts" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] && printf '%s\n' "$ts"
}

# _spl_review_go_fallthrough <reviewer>@<box> <author>: 0 when the reviewer is
# claude, the last step of the review precedence that may review a claude
# author (owner HUM-10, t1 45c362c9, msgs 27448ba2 and 257dda42), AND the
# placer recorded its seat as the fall-through to that step for this author:
# the newest row of REVIEW_FALLTHROUGH_TSV for the seat
# (spl_spawn_place_review_fallthrough: every earlier step out at placement)
# lists the author and is not older than the seat's start: agent ids are
# reused and the file is never pruned, so an older row is an earlier seat's.
# Any other same-vendor pair, no row, or an unknown start: 1 (SPL-8960).
_spl_review_go_fallthrough() {
  local tsv="${REVIEW_FALLTHROUGH_TSV:-$SPOOL_ROOT/dispatch/review-fallthrough.tsv}" ts au start
  [[ "${1%%-*}" == c && -s "$tsv" ]] || return 1
  IFS=$'\t' read -r ts au < <(awk -F'\t' -v s="$1" '$2 == s { t = $1; a = $4 } END { print t "\t" a }' "$tsv")
  [[ -n "$au" && ",$au," == *",${2%@*},"* ]] || return 1
  [[ "$ts" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || return 1
  start="$(_spl_review_go_seat_start "$1")" || return 1
  ts="${ts//[-:]/}"
  [[ ! "$ts" < "$start" ]]
}

# _spl_review_go_seen_pass <author> <sha> <log>: 0 when automation.log already
# holds a PASS row (`PASS <ts> <msg_id> <task_id> <author> <reviewer> <sha>`)
# for the author and the sha, whatever its msg_id (b48-01).
_spl_review_go_seen_pass() {
  grep -qE "^PASS [^ ]+ [^ ]+ [^ ]+ $1 [^ ]+ $2$" "$3" 2>/dev/null
}

# _spl_review_go_pass_author <reviewer> <sha> <log>: the author of the PASS row
# of this reviewer and sha, else rc 1: another copy of that verdict (one to
# each dispatch seat, SPL-9349) has its GO, whatever its msg_id.
_spl_review_go_pass_author() {
  awk -v r="$1" -v s="$2" '$1 == "PASS" && $6 == r && $7 == s { print $5; f = 1; exit } END { exit !f }' "$3" 2>/dev/null
}

# _spl_review_go_dedup <msg> <log> <dry> <author> <sha>: a duplicate PASS, no
# GO and no hold note. A live run records `action=dedup`, so the message is
# seen on the next tick; a dry run prints PLAN SKIP and writes nothing.
# Returns 11, which no caller counts as a GO sent.
_spl_review_go_dedup() {
  if [[ "$3" == 1 ]]; then
    echo "PLAN SKIP msg $1 (duplicate PASS for $4 ${5:0:12})"
    return 11
  fi
  printf '%s review-go %s action=dedup author=%s sha=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$4" "$5" >>"$2"
  do_log "INFO msg $1: skipped duplicate PASS for $4 ${5:0:12}"
  return 11
}

# _spl_review_go_failed <line> <verdict> <log> <dry> <msg> <task> <reviewer@box>
# <sha> <sent ts>: writes the VERDICT row (spl-review-verdict.func.sh,
# SPL-9450) of a line that is a FAIL: a verdict that is no PASS (header), a
# PASS header whose read: says FAIL (read) or a PASS that names an open
# blocking finding (open-w). Nothing for a PASS (_spl_review_go_verified) and
# in a dry run. 1 when the row cannot be written: the message is then not held
# or logged as seen, so the next tick reads it again and the FAIL is not lost.
_spl_review_go_failed() {
  local form
  [[ "$4" == 1 ]] && return 0
  if [[ "$2" != PASS ]]; then form='header'
  elif _spl_review_go_read_fail "$1"; then form='read'
  elif _spl_review_go_open_w "$1" >/dev/null; then form='open-w'
  else return 0
  fi
  _spl_review_go_verdict_lib
  spl_review_verdict_write "$3" "$5" "$6" "$7" FAIL "$8" "$form" "$9" && return 0
  do_log "ERROR msg $5: the FAIL of $7 on ${8:0:12} cannot be written to $(spl_review_verdict_file "$3"): not held, read again on the next tick" >&2
  return 1
}

# _spl_review_go_verified <log> <dry> <msg> <task> <reviewer@box> <sha> <sent ts>
# <author>: the VERDICT row of a PASS, once its placement, vendor, owner go,
# line check, C4 and branch hold (SPL-9450: a PASS that is refused must not
# clear a FAIL). 11 when the sha had its GO before: this PASS came to clear
# its reviewer's own FAIL (_spl_review_go_own_fail), it sends no second GO.
_spl_review_go_verified() {
  if [[ "$2" != 1 ]]; then
    _spl_review_go_verdict_lib
    spl_review_verdict_write "$1" "$3" "$4" "$5" PASS "$6" pass "$7" || do_log "WARN msg $3: no VERDICT row written for the PASS of $5" >&2
  fi
  _spl_review_go_seen_pass "$8" "$6" "$1" || return 0
  _spl_review_go_dedup "$3" "$1" "$2" "$8" "$6"
}

# _spl_review_go_own_fail <log> <sha> <reviewer@box>: 0 when that reviewer's
# own FAIL of the sha stands, or the rows cannot be read: its PASS is then
# checked in full, not dropped as a duplicate.
_spl_review_go_own_fail() {
  _spl_review_go_verdict_lib
  [[ "$(spl_review_verdict_newest "$1" "$2" "$3")" =~ ^(FAIL|cannot)\  ]]
}

_spl_review_go_verdict_lib() {
  declare -F spl_review_verdict_write >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-verdict.func.sh"
}

# _spl_review_go_read_fail <line>: 0 when the line's read: part says FAIL as
# a verdict (g-161 had to write `grok PASS ... read: JUDGMENT FAIL W1`, msg
# 95d5ed90). A red control's count is no verdict: 1 of 242 PASS lines on a box
# matched this, 36 named FAIL for a red control (one box, since 2026-10-22).
_spl_review_go_read_fail() {
  local r="${1#* | read: }"
  r="${r%% | log: *}"
  # only a count labelled R<n> or control is blanked: `R3 2 FAILED; W1 closed`.
  # Any other `3 FAILED: W1` may be a finding: a wrong hold costs a hand-sent GO
  r="$(sed -E 's/\b(R[0-9]+|controls?)[[:space:]]+[0-9]+[[:space:]]+fail(ed)?\b/count/Ig' <<<"$r")"
  # a read: that names planted red controls reports each as `<plant> -> FAIL 3,19`
  # or `-> 0 failed`: a result arrow's FAIL is the plant's, no verdict (SPL-8943)
  grep -qiE '\bplant(s|ed)?\b' <<<"$r" && r="$(sed -E 's/->[[:space:]]*([0-9]+[[:space:]]+)?fail(ed)?\b/-> result/Ig' <<<"$r")"
  grep -qiE '\b(judgment|judgement|verdict|overall|review)\b[^a-z0-9]{0,3}fail(ed)?\b|\bfail(ed)?\b[^a-z0-9]{0,3}w[0-9]+\b' <<<"$r"
}

# _spl_review_go_scan <max minutes> <message file | spool dir...>: one TSV row per
# result message, or one of a kind that routes as a note (SPOOL_NOTE_KINDS,
# spec 033 K.3), whose body holds a `review: ` line sent by the
# reviewer it names, or a `docs-only: ` (SPL-6924) or `revert: ` (SPL-8186)
# line sent by the author it names: msg_id task_id from ts line (ts: the message's own, `-` when
# it is no UTC stamp; the review-verified wait reads it), oldest first, a
# message that lies in two spool dirs once. A spool dir is read in inbox/ and
# archive/, by the delivery time its file names open with; REVIEW_GO_NOW pins
# the clock (tests).
_spl_review_go_scan() {
  { [[ -n "${SPOOL_NOTE_KINDS:-}" ]] && declare -F spool_kind_in >/dev/null; } || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  python3 - "$1" "${REVIEW_GO_NOW:-}" "result|$SPOOL_NOTE_KINDS" "${@:2}" <<'EOF_PY'
import datetime as dt, json, os, re, sys
mins, now, srcs = int(sys.argv[1]), sys.argv[2], sys.argv[4:]
kinds = set(sys.argv[3].split("|"))
now = dt.datetime.strptime(now, "%Y-%m-%dT%H:%M:%SZ") if now else dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)
cut = (now - dt.timedelta(minutes=mins)).strftime("%Y%m%dT%H%M%SZ")
files = [f for f in srcs if os.path.isfile(f)]
for d in [os.path.join(src, sub) for src in srcs for sub in ("inbox", "archive")] if not files else ():
    try:
        files += [os.path.join(d, n) for n in os.listdir(d) if n.endswith(".json") and n[:16] >= cut]
    except OSError:
        pass
LINE = re.compile(r"^(?:review|docs-only|revert): ([acgmq]-[0-9]{3,})@\S+ ")
rows = []
for f in files:
    try:
        with open(f) as fh:
            m = json.load(fh)
    except (OSError, ValueError):
        continue
    if not isinstance(m, dict) or m.get("kind") not in kinds:
        continue
    line = next((l.strip() for l in str(m.get("body", "")).split("\n") if l.startswith(("review: ", "docs-only: ", "revert: "))), "")
    who = LINE.match(line)
    frm = str(m.get("from", ""))
    if who and frm.split("@")[0] == who.group(1) and "\t" not in line:
        rows.append((str(m.get("ts", "")), str(m.get("msg_id", "")), str(m.get("task_id", "")), frm, line))
for r in sorted(set(rows)):
    if re.fullmatch(r"[0-9a-f-]{8,36}", r[1]) and re.fullmatch(r"[A-Za-z0-9._-]+", r[2]):
        ts = r[0] if re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", r[0]) else "-"
        print("\t".join((r[1], r[2], r[3], ts, r[4])))
EOF_PY
}

# _spl_review_go_here: this box, as spl_lease_remote names it.
_spl_review_go_here() { echo "${LEASE_MACHINE:-$(spl_desk_box_default)}"; }

# _spl_review_go_brief <reviewer> <its box> <sha> <task>: the path of the
# reviewer's placed brief. On this box: its lifetime copy, else (a retired
# seat's lifetime dir is gone) its retired lifetime copy when it matches the
# review (_spl_review_go_retired_brief), else dispatch/briefs/<slug>.md, the slug being the
# title of its live identity record or of its newest retired one
# (agents/retired/<id>.<spawned>.json), or its one hand-<box>-<slug>.md
# (_spl_review_go_slug_brief). A seat of another box is never read
# from this box's records: the same id here may be another seat (SPL-4427).
# Then the lane map's briefs (_spl_review_go_lane_briefs): the first whose
# row matches the sha or task, else the first. A seat of another box with
# none: nothing printed, rc 1; the lane map unreadable: its reason printed,
# rc 2 (SPL-4563: it read as "names no copy").
_spl_review_go_brief() {
  local b="$SPOOL_ROOT/$1/lifetime/brief.md" here slug c first="" lb lrc=0
  _spl_review_go_standing_brief "$1@$2" "$3" "$4" && return 0
  here="$(_spl_review_go_here)"
  if [[ "$2" == "$here" ]]; then
    [[ -s "$b" ]] && { echo "$b"; return 0; }
    c="$(_spl_review_go_retired_brief "$1" "$3" "$4")" && { echo "$c"; return 0; }
    slug="$(_spl_review_go_title "$1")"
    [[ -n "$slug" ]] && { _spl_review_go_slug_brief "$slug"; return 0; }
  fi
  lb="$(_spl_review_go_lane_briefs "$1" "$2" all)" || lrc=$?
  (( lrc == 2 )) || while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    first="${first:-$c}"
    _spl_review_go_row "$c" "$3" "$4" >/dev/null && { echo "$c"; return 0; }
  done <<<"$lb"
  [[ -n "$first" ]] && { echo "$first"; return 0; }
  [[ "$2" == "$here" ]] || { (( lrc == 2 )) && { echo "$lb"; return 2; }; return 1; }
  echo "$b"
}

# _spl_review_go_standing_brief <reviewer>@<box> <sha> <task>: a standing
# reviewer seat (spec 206 F12, SPL-8329) reads one brief per round, handed
# to it by the placer; its lifetime brief is the seat's own. The per-round
# brief is the newest row of $SPOOL_ROOT/dispatch/review-standing.tsv for
# the seat whose brief file is here and whose row (_spl_review_go_row)
# matches the sha or the task. None (no table: the switch was never on):
# rc 1, the lookup goes on as before.
_spl_review_go_standing_brief() {
  local tsv="${REVIEW_STANDING_TSV:-$SPOOL_ROOT/dispatch/review-standing.tsv}" f
  [[ -s "$tsv" ]] || return 1
  while IFS= read -r f; do
    [[ -s "$f" ]] && _spl_review_go_row "$f" "$2" "$3" >/dev/null && { echo "$f"; return 0; }
  done < <(awk -F'\t' -v s="$1" '$2 == s { print $6 }' "$tsv" | tac | awk '!seen[$0]++')
  return 1
}

# _spl_review_go_retired_brief <reviewer> <sha> <task>: the lifetime brief of
# the reviewer's newest retired generation, $SPOOL_ROOT/.retired/<id>.<gen>
# [.<n>]/lifetime/brief.md (agent-id-retire.sh moves the whole spool dir there;
# a seat's /exit-clean after its verdict retires it before the GO run reads
# it, a-398@sat SPL-8981). Only when its row places an author for the sha or
# task (_spl_review_go_row) and its `Placement slug` is the seat's: its
# identity title (bare or hand-<box>-), or, a title that is no slug, the slug
# of a dispatch/briefs copy (_spl_review_go_slug_brief) whose row names the
# same author. Else nothing, rc 1.
_spl_review_go_retired_brief() {
  local g f slug a t
  g="$(for g in "$SPOOL_ROOT/.retired/$1".*; do [[ -s "$g/lifetime/brief.md" ]] && printf '%s\n' "${g##*/}"; done |
    LC_ALL=C sort -t. -k2,2 -k3,3n | tail -n1)"
  [[ -n "$g" ]] || return 1
  f="$SPOOL_ROOT/.retired/$g/lifetime/brief.md"
  slug="$(_spl_review_go_placement_slug "$f")"
  a="$(_spl_review_go_row "$f" "$2" "$3" | cut -f1)"
  [[ -n "$slug" && -n "$a" ]] || return 1
  t="$(_spl_review_go_title "$1")"
  if [[ -n "$t" ]]; then
    [[ "$(_spl_review_go_bare "$t")" == "$(_spl_review_go_bare "$slug")" ]] || return 1
  else
    t="$(_spl_review_go_slug_brief "$slug")"
    [[ -s "$t" && "$(_spl_review_go_row "$t" "$2" "$3" | cut -f1)" == "$a" ]] || return 1
  fi
  echo "$f"
}

# _spl_review_go_placement_slug <brief>: the slug its first `Placement slug
# `<slug>`` line names (the spawn writes it into every placement brief);
# empty when none.
_spl_review_go_placement_slug() {
  sed -nE '/Placement slug `[A-Za-z0-9._-]+`/{s/.*Placement slug `([A-Za-z0-9._-]+)`.*/\1/p;q}' "$1" 2>/dev/null
}

# _spl_review_go_pair_brief <reviewer brief> <own slug | ->: the reviewer
# brief that names the review pair: the reviewer's own brief when it has one,
# else the brief of its slug (_spl_review_go_slug_brief), else that of the
# slug without its box (_spl_review_go_bare); empty when the slug is `-`.
_spl_review_go_pair_brief() {
  local b="$1"
  if [[ -z "$b" && "$2" != - ]]; then
    b="$(_spl_review_go_slug_brief "$2")"
    [[ -r "$b" ]] || b="$(_spl_review_go_slug_brief "$(_spl_review_go_bare "$2")")"
  fi
  printf '%s' "$b"
}

# _spl_review_go_slug_brief <slug>: dispatch/briefs/<slug>.md; when it does
# not exist and EXACTLY one hand-<box>-<slug>.md does (a hand placement pins
# the box in the brief's name, the window title drops it, SPL-5645), that one.
# The box is cut by _spl_review_go_bare, so a dashed box is cut whole.
_spl_review_go_slug_brief() {
  local d="$SPOOL_ROOT/dispatch/briefs" f n hits=()
  if [[ ! -e "$d/$1.md" ]]; then
    for f in "$d"/hand-*-"$1".md; do
      n="${f##*/}"
      [[ -f "$f" && "$(_spl_review_go_bare "${n%.md}")" == "$1" ]] && hits+=("$f")
    done
    (( ${#hits[@]} == 1 )) && { echo "${hits[0]}"; return 0; }
  fi
  echo "$d/$1.md"
}

# _spl_review_go_lanes: the fleet lane map's hub rows (JSON, `.lanes`), read
# as do_spl_lane_map reads them (spl_lane_init, spl_lane_hub_read), in a
# subshell. Every row, LANE_ALL=1: a reviewer that ended has a done row only
# (SPL-4630 W1). rc 1: no fleet (no lane map). rc 2: the lane map is unreadable,
# its reason on stderr. The desk that signs the read may be pinned under
# another user (SPL-4563: on sat the cron runs as the agent user, which reads
# the reviewers' 0700 session logs, and the t1 desk is the box user's, 0700):
# then it is read as that user (_spl_review_go_lanes_as).
_spl_review_go_lanes() {
  (
    e="$(mktemp)" || exit 2
    trap 'rm -f "$e"' EXIT
    spl_lane_init >"$e" 2>&1 || { _spl_review_go_lanes_as "$(grep -m1 FATAL "$e" || tail -n1 "$e")"; exit; }
    [[ "$LANE_MODE" == hub ]] || exit 1
    LANE_ALL=1 spl_lane_hub_read >/dev/null 2>&1 || { echo "the hub did not answer (${LANE_HUB_TRIED:-0} tries)" >&2; exit 2; }
    printf '%s' "$LANE_HUB_JSON"
  )
}

# _spl_review_go_lanes_as <why>: spl_lane_init refused (<why>); the lane rows
# read as the first other user of spl_desk_roots whose state root holds the
# pin of LANE_TENANT/LANE_DESK_BOX, through `$REVIEW_GO_SUDO -u <user>`
# (default `sudo -n`), as `LANE_FORMAT=json LANE_ALL=1 do_spl_lane_map`
# (its hub must answer). None, or its read fails: rc 2, the reason on stderr.
_spl_review_go_lanes_as() {
  local me u r h out tried="" sudo
  read -r -a sudo <<<"${REVIEW_GO_SUDO:-sudo -n}"
  me="$(id -un)"
  if [[ -n "${LANE_TENANT:-}" && -n "${LANE_DESK_BOX:-}" && "${LANE_ENV:-}" =~ ^(dev|prd|self)$ ]]; then
    while IFS=$'\t' read -r u r; do
      [[ -n "$u" && "$u" != "$me" ]] || continue
      tried+=" $u"
      "${sudo[@]}" -u "$u" test -s "$r/desk/$LANE_TENANT/$LANE_DESK_BOX/pinned" 2>/dev/null || continue
      h="$(getent passwd "$u" | cut -d: -f6)"
      out="$("${sudo[@]}" -u "$u" env HOME="$h" SPOOL_ROOT="$SPOOL_ROOT" LANE_FLEET="$LANE_FLEET" LANE_ENV="$LANE_ENV" \
        LANE_TENANT="$LANE_TENANT" LANE_DESK_BOX="$LANE_DESK_BOX" LANE_BOX="$LANE_BOX" LANE_FORMAT=json LANE_ALL=1 \
        bash "$PROJ_PATH/run" -a do_spl_lane_map 2>/dev/null | grep -E '^\{' | tail -n1)"
      jq -ce 'select(.hub == "ok" and (.lanes | type) == "array") | {lanes}' <<<"$out" 2>/dev/null && return 0
      echo "$1; read as $u, who holds the pin: hub $(jq -r '.hub // "no answer"' <<<"$out" 2>/dev/null || echo 'no answer')" >&2
      return 2
    done < <(spl_desk_roots "$LANE_ENV" 2>/dev/null)
  fi
  echo "$1${tried:+ (no pin under$tried either)}" >&2
  return 2
}

# _spl_review_go_lane_briefs <id> <box> <all|one|own> [reviewer brief]: the
# dispatch/briefs/<slug>.md copies of the seat <id>@<box> by its lane map
# rows, newest row first, one per line: the slug of an <id>-<slug> branch (a rotated seat's branch is
# <id>-rotate: no brief), then the briefs whose first heading (`#`s and
# `Brief:` dropped, as the spawn writes the scope; cut to 120 or 500) the
# row's scope opens. With `one` a scope match counts only when the matches
# are one brief's content (the author check reads the one it gets). With
# `own` only the branch slug's brief, and only when every row of <id>@<box>
# names that one branch and its issue_key is the reviewer brief's first
# `Issue: <KEY>` line (no scope match; the hub keeps ONE row per id@box, so a
# re-tasked seat's row is its new lane's, with that lane's key). The lane
# map unreadable: `lane map unreadable: <reason>` printed, rc 2.
_spl_review_go_lane_briefs() {
  local f why rc=0
  f="$(mktemp)" || return 0
  why="$(_spl_review_go_lanes 2>&1 >"$f")" || rc=$?
  (( rc == 0 )) || { rm -f "$f"; (( rc == 2 )) && { echo "lane map unreadable: ${why:-no reason given}"; return 2; }; return 0; }
  python3 - "$1" "$2" "$3" "$SPOOL_ROOT/dispatch/briefs" "$f" "${4:-}" <<'EOF_PY'
import glob, json, os, re, sys
rid, box, mode, bdir, src = sys.argv[1:6]
try:
    rows = [r for r in json.load(open(src)).get("lanes", []) if isinstance(r, dict) and r.get("agent_id") == rid and r.get("agent_box") == box]
except (OSError, ValueError, AttributeError):
    sys.exit(0)
rows.sort(key=lambda r: str(r.get("updated_at", "")), reverse=True)
def own(br):
    slug = br[len(rid) + 1:] if br.startswith(rid + "-") else ""
    p = os.path.join(bdir, slug + ".md")
    return p if re.fullmatch(r"[A-Za-z0-9._-]+", slug) and os.path.isfile(p) and os.path.getsize(p) else ""
if mode == "own":
    key = ""
    try:
        with open(sys.argv[6], encoding="utf-8", errors="replace") as fh:
            for l in fh:
                m = re.match(r"\W*Issue\W*:\W*([A-Z][A-Z0-9]*-[0-9]+)\b", l)
                if m:
                    key = m.group(1)
                    break
    except (OSError, IndexError):
        pass
    brs = {str(r.get("branch") or "") for r in rows}
    keys = {str(r.get("issue_key") or "") for r in rows}
    p = own(brs.pop()) if key and len(brs) == 1 and keys == {key} else ""
    if p:
        print(p)
    sys.exit(0)
heads = None
def head(f):
    try:
        with open(f, encoding="utf-8", errors="replace") as fh:
            for l in fh:
                if re.match(r"#+ ", l):
                    return re.sub(r"^Brief: *", "", re.sub(r"^#+ +", "", l.strip()))
    except OSError:
        pass
    return ""
out = []
for r in rows:
    p = own(str(r.get("branch") or ""))
    if p:
        out.append(p)
    sc = str(r.get("scope") or "").strip()
    if len(sc) < 12:
        continue
    if heads is None:
        heads = {f: head(f) for f in sorted(glob.glob(os.path.join(bdir, "*.md")))}
    hit = [f for f, h in heads.items() if h.startswith(sc) or (len(sc) >= 120 and h.startswith(sc[:-1]))]
    if mode == "one" and len({open(f, "rb").read() for f in hit}) != 1:
        continue
    out += hit
for p in dict.fromkeys(out):
    print(p)
EOF_PY
  rm -f "$f"
}

# _spl_review_go_title <id>: the title (placement slug) of the seat's live
# identity record, else of its newest retired one; empty when none is valid.
_spl_review_go_title() {
  local rec="$SPOOL_ROOT/agents/$1.json" recs slug
  recs=("$SPOOL_ROOT/agents/retired/$1".*.json)
  [[ -s "$rec" ]] || rec="${recs[-1]}"
  slug="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("title") or "")' "$rec" 2>/dev/null)"
  [[ "$slug" =~ ^[A-Za-z0-9._-]+$ ]] && echo "$slug"
  return 0
}

# _spl_review_go_wt_slug <id>: the <slug> of the <id>-<slug> branch checked
# out in the worktree its identity record names (live, else newest retired),
# read from the worktree's HEAD file (no git call: the seat's tree may be
# another user's); empty when none (SPL-6505: a seat retitled by hand keeps
# its branch).
_spl_review_go_wt_slug() {
  local rec="$SPOOL_ROOT/agents/$1.json" recs wt gd br
  recs=("$SPOOL_ROOT/agents/retired/$1".*.json)
  [[ -s "$rec" ]] || rec="${recs[-1]}"
  wt="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("worktree") or "")' "$rec" 2>/dev/null)"
  [[ -n "$wt" && -d "$wt" ]] || return 0
  gd="$(sed -n 's/^gitdir: //p' "$wt/.git" 2>/dev/null)"
  [[ -n "$gd" ]] || gd="$wt/.git"
  [[ "$gd" == /* ]] || gd="$wt/$gd"
  br="$(sed -n 's#^ref: refs/heads/##p' "$gd/HEAD" 2>/dev/null)"
  [[ "$br" == "$1-"* && "${br#"$1"-}" =~ ^[A-Za-z0-9._-]+$ ]] && echo "${br#"$1"-}"
  return 0
}

# _spl_review_go_slug <reviewer[@box]> <its brief> [box] [author] [sha] [task]:
# the reviewer's placement slug: the brief's name when it is a
# dispatch/briefs copy, its `Placement slug` when it is a retired lifetime
# copy (_spl_review_go_retired_brief checked it); for a local seat (box empty
# or this box), its identity title, else its worktree branch's slug
# (_spl_review_go_wt_slug), else the `Placement slug` of its lifetime brief
# (SPL-8981: a title `R7 SPL-8919` read its own dispatch brief as another seat);
# for a cross-box seat, _spl_review_go_remote_slug (never local records of
# the same id); else `-` (no sibling brief is then ever matched to it).
_spl_review_go_slug() {
  local id="$1" box="${3:-}" here t
  [[ "$id" == *@* ]] && box="${id#*@}" id="${id%@*}"
  if [[ "$2" == "$SPOOL_ROOT/dispatch/briefs/"*.md ]]; then t="${2##*/}"; echo "${t%.md}"; return 0; fi
  [[ "$2" == "$SPOOL_ROOT/.retired/$id."*/lifetime/brief.md ]] && t="$(_spl_review_go_placement_slug "$2")" && [[ -n "$t" ]] && { echo "$t"; return 0; }
  here="$(_spl_review_go_here)"
  if [[ -z "$box" || "$box" == "$here" ]]; then
    t="$(_spl_review_go_title "$id")"
    [[ -n "$t" ]] || t="$(_spl_review_go_wt_slug "$id")"
    [[ -n "$t" || "$2" != "$SPOOL_ROOT/$id/lifetime/brief.md" ]] || t="$(_spl_review_go_placement_slug "$2")"
  else
    t="$(_spl_review_go_remote_slug "$id" "$box" "${4:-}" "${5:-}" "${6:-}")"
  fi
  echo "${t:--}"
}

# _spl_review_go_remote_slug <id> <box> [author] [sha] [task]: placement slug
# of a cross-box seat <id>@<box>: standing table (review-standing.tsv), lane
# map (<id>-<slug> branch or unique scope match), asks placement record
# (`placed: <id>@<box>` in asks/*.json or hub asks), or task `review-<slug>`
# when that brief exists. Empty when none resolves.
_spl_review_go_remote_slug() {
  local id="$1" box="$2" author="${3:-}" sha="${4:-}" task="${5:-}"
  local tsv="${REVIEW_STANDING_TSV:-$SPOOL_ROOT/dispatch/review-standing.tsv}" t b
  if [[ -s "$tsv" ]]; then
    t="$(awk -F'\t' -v s="$id@$box" -v sh="${sha:0:12}" '
      $2 == s && $5 ~ /^[A-Za-z0-9._-]+$/ { last = $5; if (sh != "" && index(sh, $4) == 1 && $4 != "") hit = $5 }
      END { print (hit != "" ? hit : last) }' "$tsv" 2>/dev/null)"
    [[ -n "$t" ]] && { echo "$t"; return 0; }
  fi
  t="$(_spl_review_go_lane_slug "$id" "$box")"
  [[ -n "$t" ]] && { echo "$t"; return 0; }
  t="$(_spl_review_go_asks_slug "$id" "$box" "$author" "$sha")"
  [[ -n "$t" ]] && { echo "$t"; return 0; }
  if [[ "$task" =~ ^review-([A-Za-z0-9._-]+)$ && "${BASH_REMATCH[1]}" != "$id" ]]; then
    t="${BASH_REMATCH[1]}"
    b="$(_spl_review_go_slug_brief "$t")"
    [[ -s "$b" ]] || b="$(_spl_review_go_slug_brief "$(_spl_review_go_bare "$t")")"
    [[ -s "$b" ]] && { echo "$t"; return 0; }
  fi
  return 0
}

# _spl_review_go_lane_slug <id> <box>: the slug of <id>@<box> from its newest
# hub lane map row (<id>-<slug> branch, not rotate; else a unique
# dispatch/briefs/<slug>.md heading match on its scope). Empty when unread.
_spl_review_go_lane_slug() {
  local f rc=0
  f="$(mktemp)" || return 0
  _spl_review_go_lanes >"$f" 2>/dev/null || rc=$?
  (( rc == 0 )) || { rm -f "$f"; return 0; }
  python3 - "$1" "$2" "$SPOOL_ROOT/dispatch/briefs" "$f" <<'EOF_PY'
import glob, json, os, re, sys
rid, box, bdir, src = sys.argv[1:5]
try:
    rows = [r for r in json.load(open(src)).get("lanes", []) if isinstance(r, dict) and r.get("agent_id") == rid and r.get("agent_box") == box]
except (OSError, ValueError, AttributeError):
    sys.exit(0)
rows.sort(key=lambda r: str(r.get("updated_at", "")), reverse=True)
for r in rows:
    br = str(r.get("branch") or "")
    slug = br[len(rid) + 1:] if br.startswith(rid + "-") else ""
    if re.fullmatch(r"[A-Za-z0-9._-]+", slug) and slug != "rotate":
        print(slug)
        sys.exit(0)
    sc = str(r.get("scope") or "").strip()
    if len(sc) < 12:
        continue
    hit = []
    for f in sorted(glob.glob(os.path.join(bdir, "*.md"))):
        try:
            with open(f, encoding="utf-8", errors="replace") as fh:
                h = next((re.sub(r"^Brief: *", "", re.sub(r"^#+ +", "", l.strip())) for l in fh if re.match(r"#+ ", l)), "")
        except OSError:
            continue
        if h.startswith(sc) or (len(sc) >= 120 and h.startswith(sc[:-1])):
            hit.append(os.path.basename(f)[:-3])
    if len(hit) == 1:
        print(hit[0])
        sys.exit(0)
EOF_PY
  rm -f "$f"
}

# _spl_review_go_asks_slug <id> <box> [author] [sha]: the placement slug of
# <id>@<box> from done `placed: <id>@<box>` asks (local $SPOOL_ROOT/asks/*.json
# and hub spl_asks_hub_list), newest first, preferring one whose brief in
# dispatch/briefs/ names <sha> (and <author>); a hand-<box>- slug's known box
# is cut whole, longest first (SPL-8603). Empty when none matches.
_spl_review_go_asks_slug() {
  local hf asks=""
  hf="$(mktemp)" || return 0
  declare -F spl_asks_init >/dev/null || source "${BASH_SOURCE[0]%/*}/spl-asks-open.func.sh" 2>/dev/null || true
  if declare -F spl_asks_init >/dev/null; then
    asks="$(spl_asks_init >/dev/null 2>&1 && spl_asks_hub_list 2>/dev/null)" || asks=""
  fi
  printf '%s' "${asks:-[]}" >"$hf"
  _spl_review_go_pin_lib && spl_spawn_place_boxes_load
  python3 - "$1" "$2" "$3" "$4" "$SPOOL_ROOT/asks" "$SPOOL_ROOT/dispatch/briefs" "$hf" "${SPL_SPAWN_PLACE_BOXES[*]}" <<'EOF_PY'
import glob, json, os, re, sys
rid, box, author, sha, adir, bdir, hf = sys.argv[1:8]
boxes = sys.argv[8].split()
def cut(sl):
    for b in boxes:
        if sl.startswith("hand-" + b + "-") and len(sl) > len(b) + 6:
            return sl[len(b) + 6:]
    return re.sub(r"^hand-[A-Za-z0-9._]+-", "", sl)
rows = []
for f in glob.glob(os.path.join(adir, "*.json")):
    try:
        rows.append(json.load(open(f)))
    except (OSError, ValueError):
        continue
try:
    hub = json.load(open(hf))
    if isinstance(hub, list):
        rows.extend(hub)
except (OSError, ValueError):
    pass
pat = re.compile(r"^placed:\s*" + re.escape(rid + "@" + box) + r"(?:\s|$)")
cands = []
for r in rows:
    if not isinstance(r, dict) or r.get("state") != "done" or not pat.match(str(r.get("reason") or "")):
        continue
    pl = str(r.get("placement") or "")
    m = re.fullmatch(r"[^:]+:([A-Za-z0-9._-]+)", pl)
    if m:
        cands.append((str(r.get("updated_at") or ""), m.group(1)))
cands.sort(key=lambda x: x[0], reverse=True)
if sha and len(sha) >= 7:
    for _, sl in cands:
        bare = cut(sl)
        paths = [os.path.join(bdir, sl + ".md"), os.path.join(bdir, bare + ".md")] + glob.glob(os.path.join(bdir, "hand-*-" + bare + ".md"))
        for p in paths:
            try:
                txt = open(p, encoding="utf-8", errors="replace").read()
            except OSError:
                continue
            if sha[:7] in txt and (not author or author in txt):
                print(sl)
                sys.exit(0)
if cands:
    print(cands[0][1])
EOF_PY
  rm -f "$hf"
}

# _spl_review_go_siblings <reviewer[@box]> <its brief> <author> <sha> <log> <holder> [box] [task] [own_slug]:
# the slugs of the OTHER review seats for the same author and sha still
# without a WAIT line, space-separated; nothing when none waits. A sibling is
# a dispatch/briefs/<slug>.md, not the reviewer's own (by slug or content),
# whose row (_spl_review_go_row, matched by the sha only) names the author,
# and whose seat is not gone (_spl_review_go_gone). A slug and its
# hand-<box>-<slug> are one seat (SPL-5670: the window title, so the WAIT
# line, drops the prefix the hand placement's brief name carries). Only a
# review seat's brief counts (_spl_review_go_is_seat, SPL-8617).
_spl_review_go_siblings() {
  local own f slug base gone miss=()
  own="${9:-$(_spl_review_go_slug "$1" "$2" "${7:-}" "$3" "$4" "${8:-}")}"
  own="$(_spl_review_go_bare "$own")"
  while IFS= read -r f; do
    slug="${f##*/}" && slug="${slug%.md}" && base="$(_spl_review_go_bare "$slug")"
    [[ "$base" == "$own" ]] || { [[ -n "$2" ]] && cmp -s "$f" "$2"; } && continue
    _spl_review_go_is_seat "$f" || continue
    [[ "$(_spl_review_go_row "$f" "$4" '@@no-task@@' | cut -f1)" == "$3" ]] || continue
    _spl_review_go_waited "$3" "$4" "$base" "$5" && continue
    if gone="$(_spl_review_go_half_covered "$f" "$2" "$own" "$3" "$4" "$5")"; then
      do_log "INFO review seat $slug: its half is re-placed as $gone, whose PASS counts for it (SPL-8918): not waited for" >&2
      continue
    fi
    if gone="$(_spl_review_go_gone "$base" "$4" "$6")"; then
      if [[ "$gone" == unplaced:* ]]; then do_log "INFO review seat $slug was never placed (${gone#unplaced: }, no identity record): not waited for" >&2
      else do_log "INFO review seat $slug ($gone) retired with no review line for ${4:0:12}: re-placed, not waited for" >&2; fi
      continue
    fi
    miss+=("$slug")
  done < <(grep -lF -- "${4:0:7}" "$SPOOL_ROOT"/dispatch/briefs/*.md 2>/dev/null)
  echo "${miss[*]}"
}

# _spl_review_go_half <brief>: CODE or TESTS from its `Review-Half:` line
# (SPL-8408, as do_spl_review_split writes it); nothing for a one-seat brief.
_spl_review_go_half() {
  sed -nE 's/^Review-Half:[[:space:]]*(CODE|TESTS)([^A-Za-z].*)?$/\1/p' "$1" 2>/dev/null | sed -n 1p
}

# _spl_review_go_half_covered <sibling brief> <own brief> <own slug> <author>
# <sha> <log>: 0, the covering slug on stdout, when the sibling is one half of
# a two-seat review (SPL-8408) and that half was re-placed (SPL-8918: SPL-8827's
# TESTS half re-placed as c003-spl8827-r2b-grok-tests-reviewer while the CODE
# brief's Review-Pair: still named the first slug, so review-go WAITed rc 10
# forever): the reviewer's own brief carries the same Review-Half: (its PASS is
# in hand), or another review seat's brief for the same author and sha does
# and that seat's PASS is in (its WAIT line, _spl_review_go_waited). The other
# half is never covered this way: a half with no seat of its own still waits,
# and a FAIL from any seat still holds (_spl_review_go_pair_fail).
_spl_review_go_half_covered() {
  local h oh g gs
  h="$(_spl_review_go_half "$1")"
  [[ -n "$h" ]] || return 1
  oh="$(_spl_review_go_half "$2")"
  [[ -n "$oh" || "$3" == - ]] || oh="$(_spl_review_go_half "$(_spl_review_go_slug_brief "$3")")"
  [[ "$oh" == "$h" ]] && { echo "$3"; return 0; }
  while IFS= read -r g; do
    gs="${g##*/}" && gs="$(_spl_review_go_bare "${gs%.md}")"
    [[ "$g" != "$1" && "$gs" != "$3" && "$(_spl_review_go_half "$g")" == "$h" ]] || continue
    _spl_review_go_is_seat "$g" || continue
    [[ "$(_spl_review_go_row "$g" "$5" '@@no-task@@' | cut -f1)" == "$4" ]] || continue
    _spl_review_go_waited "$4" "$5" "$gs" "$6" && { echo "$gs"; return 0; }
  done < <(grep -lF -- "${5:0:7}" "$SPOOL_ROOT"/dispatch/briefs/*.md 2>/dev/null)
  return 1
}

# _spl_review_go_is_seat <brief>: 0 when the brief places a review seat
# (SPL-8617): its slug ends -reviewer or -review (a -r<n> round allowed), its
# title is an R7 REVIEW or starts "Lane brief: review", or it carries a
# Review-Half: / Review-Pair: line. A land brief (or any other) names the sha
# only to carry the GO condition: rc 1, never a sibling.
_spl_review_go_is_seat() {
  local slug="${1##*/}" title
  slug="${slug%.md}"
  [[ "$slug" =~ -review(er)?(-r[0-9]+)?$ ]] && return 0
  grep -qE '^Review-(Half|Pair):' "$1" 2>/dev/null && return 0
  title="$(grep -m1 '^# ' "$1" 2>/dev/null)"
  [[ "$title" == *"R7 REVIEW"* || "$title" =~ ^#\ *Lane\ brief:\ *(R7\ )?([Rr]eview|REVIEW)([^A-Za-z]|$) ]]
}

# _spl_review_go_pair_fail <holder> <reviewer> <its brief> <sha>: in a
# two-seat review (SPL-8408: the brief has a `Review-Half: CODE|TESTS` line)
# the OTHER reviewers whose newest R7 line for <sha> in any dispatch seat's
# spool (_spl_review_go_vseats; inbox/, archive/, any age; sent by the
# reviewer it names, as _spl_review_go_scan reads it) is a FAIL, as <id>@<box>, space-separated. Nothing for a one-seat
# review, an unreadable brief (a seat of another box) or no such FAIL.
_spl_review_go_pair_fail() {
  local s; local -a dirs=()
  [[ -n "$3" && -r "$3" ]] && grep -qE '^Review-Half: *(CODE|TESTS)\b' "$3" || return 0
  while IFS= read -r s; do dirs+=("$SPOOL_ROOT/$s/inbox" "$SPOOL_ROOT/$s/archive"); done < <(_spl_review_go_vseats "$1")
  find "${dirs[@]}" -maxdepth 1 -name '*.json' -print0 2>/dev/null |
    xargs -0 -r grep -lF -- "$4" 2>/dev/null |
    python3 -c '
import json, re, sys
me, sha = sys.argv[1], sys.argv[2]
RX = re.compile(r"^review: ([acgmq]-[0-9]{3,})@(\S+) [a-z]+ (PASS|FAIL) " + sha + " ")
new = {}
for f in sys.stdin.read().split("\n"):
    try:
        with open(f) as fh:
            m = json.load(fh)
    except (OSError, ValueError):
        continue
    if not isinstance(m, dict):
        continue
    for l in str(m.get("body", "")).split("\n"):
        r = RX.match(l.strip())
        if r and r.group(1) != me and str(m.get("from", "")).split("@")[0] == r.group(1):
            k, ts = r.group(1) + "@" + r.group(2), str(m.get("ts", ""))
            if k not in new or ts >= new[k][0]:
                new[k] = (ts, r.group(3))
print(" ".join(sorted(k for k, v in new.items() if v[1] == "FAIL")))
' "$2" "$4"
}

# _spl_review_go_pair_missing <reviewer> <its brief> <author> <sha> <log>: in
# a two-seat review (SPL-8408) why this half's PASS cannot GO alone (SPL-8929:
# the SPL-8868 CODE PASS sent the GO and queued its lander while the TESTS
# seat had no line): no verified PASS of the OTHER half is logged, i.e. no
# WAIT row of another reviewer for the author and sha whose seat is the
# brief's Review-Pair: slug, or whose seat's brief (dispatch/briefs/<seat>.md,
# else that reviewer's lifetime brief) is the other half (a re-placed seat
# keeps its half, not its slug). Nothing for a one-seat review or when the
# other half's PASS is in; with a reason, one INFO line names the missing half.
_spl_review_go_pair_missing() {
  local half other pair rid seat f
  [[ -n "$2" && -r "$2" ]] || return 0
  half="$(grep -m1 -E '^Review-Half:' "$2" | sed -nE 's/^Review-Half: *(CODE|TESTS)\b.*/\1/p')"
  [[ -n "$half" ]] || return 0
  [[ "$half" == CODE ]] && other=TESTS || other=CODE
  pair="$(grep -m1 -E '^Review-Pair:' "$2" | sed -nE 's/^Review-Pair: *([A-Za-z0-9._-]+).*/\1/p')"
  [[ -z "$pair" ]] || pair="$(_spl_review_go_bare "$pair")"
  while read -r rid seat; do
    [[ "$rid" != "$1" ]] || continue
    f="$SPOOL_ROOT/$rid/lifetime/brief.md"
    if [[ "$seat" != - ]]; then
      seat="$(_spl_review_go_bare "$seat")"
      [[ -n "$pair" && "$seat" == "$pair" ]] && return 0
      [[ -r "$(_spl_review_go_slug_brief "$seat")" ]] && f="$(_spl_review_go_slug_brief "$seat")"
    fi
    grep -qE "^Review-Half: *$other\b" "$f" 2>/dev/null && return 0
  done < <(awk -v a="$3" -v s="$4" '$1 == "WAIT" && NF == 8 && $5 == a && $7 == s { print $6, $8 }' "$5" 2>/dev/null)
  do_log "INFO the $half half's PASS on ${4:0:12} waits for the $other half (${pair:-no Review-Pair: line}): no verified PASS of it is in (SPL-8929)" >&2
  echo "the $other half (${pair:-its seat}) has no verified PASS on this sha: a two-seat review GOes on both halves' PASS (SPL-8408)"
}

# _spl_review_go_e2e_half <msg> <line> <author> <sha> <log> <dry>: when the
# line leaves e2e files to the TESTS seat (_spl_review_line_half, SPL-8794),
# why the GO waits: no WAIT row (a PASS whose line check held, [8]) of another
# message for the author and sha that left none itself, so nobody is proven to
# have run them. Nothing when such a row exists or the line leaves none. Live,
# the line gets its own E2E-HALF row, so it never proves another one.
_spl_review_go_e2e_half() {
  local files
  files="$(_spl_review_line_half "$2" | cut -f1 | sort -u | paste -sd' ')"
  [[ -n "$files" ]] || return 0
  [[ "$6" == 1 ]] || printf 'E2E-HALF %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$4" >>"$5"
  awk -v m="$1" -v a="$3" -v s="$4" '$1 == "E2E-HALF" { half[$3] = 1 }
    $1 == "WAIT" && NF == 8 && $5 == a && $7 == s && $3 != m { row[$3] = 1 }
    END { for (i in row) if (!(i in half)) exit 0; exit 1 }' "$5" 2>/dev/null && return 0
  echo "this CODE half left e2e to the TESTS seat ($files) and no verified PASS that ran them is in (SPL-8794)"
}

# _spl_review_go_waited <author> <sha> <slug> <log>: 0 when <log> holds a
# `WAIT <4 fields> <author> <field> <sha> <seat>` line whose seat, without a
# hand-<box>- prefix (_spl_review_go_bare), is <slug>.
_spl_review_go_waited() {
  local w
  while IFS= read -r w; do
    [[ "$(_spl_review_go_bare "$w")" == "$3" ]] && return 0
  done < <(awk -v a="$1" -v s="$2" '$1 == "WAIT" && NF == 8 && $5 == a && $7 == s { print $8 }' "$4" 2>/dev/null)
  return 1
}

# _spl_review_go_bare <slug>: the slug without a hand-<box>- placement prefix.
# The box is the placer's known box, longest first (spl_spawn_place_pin_r,
# SPL-7944), so a box with a dash is cut whole (SPL-8603: hand-<a>-<b>-box-x
# was box <a>, slug <b>-box-x). A box no known list names keeps the old cut,
# no dash ([A-Za-z0-9._]+): an unknown dashed box is not invented.
_spl_review_go_bare() {
  _spl_review_go_pin_lib
  spl_spawn_place_pin_r "$1"
  if (( PIN_KNOWN )) && [[ "$1" == "hand-$REPLY-"?* ]]; then echo "$PIN_SLUG"
  elif [[ "$1" =~ ^hand-[A-Za-z0-9._]+-(.+)$ ]]; then echo "${BASH_REMATCH[1]}"
  else echo "$1"; fi
}

# _spl_review_go_pin_lib: the placer's known-box parse (spl_spawn_place_pin_r,
# spl_spawn_place_boxes_load), sourced once when ./run has not.
_spl_review_go_pin_lib() {
  declare -F spl_spawn_place_pin_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
}

# _spl_review_go_gone <slug> <sha> <holder>: 0 (the retired ids on stdout)
# when the seat placed under <slug> is gone: every identity record titled
# <slug> is a retired one (agents/retired/<id>.<spawned>.json, written by
# agent-id-retire.sh), none is live (agents/<id>.json), and none of those ids
# sent a dispatch seat (_spl_review_go_vseats; inbox/, archive/) a review line
# for <sha>. A seat not yet
# spawned (no record), live, or whose PASS or FAIL is in the spool: rc 1;
# a seat with no record and no lane branch is gone only when it was never
# placed (_spl_review_go_never_placed, `unplaced: ...` on stdout, SPL-8024).
# A claude or agy record's title is "" (SPL-6810), so a seat is also the id
# of a lane branch <id>-<slug> (`[hand-<box>-]`, `-<n>` allowed; a known box
# is cut whole, longest first, SPL-8603), which the spawn makes for every
# vendor and a rotation keeps: from the branch's reflog
# (its creation), with a retired record of that id spawned no earlier (an
# older one is an earlier lane; the id is then still spawning) and no live one.
_spl_review_go_gone() {
  local gd rc
  gd="$(git -C "$(_spl_review_go_repo)" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  _spl_review_go_pin_lib && spl_spawn_place_boxes_load
  python3 - "$SPOOL_ROOT" "$1" "$2" "$(_spl_review_go_vseats "$3")" "$gd" "${SPL_SPAWN_PLACE_BOXES[*]}" <<'EOF_PY'
import calendar, glob, json, os, re, sys, time
root, slug, sha, seats, gd = sys.argv[1:6]
boxes = sys.argv[6].split()
ID = r"[acgmq]-[0-9]{3,}"
def recs(pat):
    for f in glob.glob(os.path.join(root, "agents", pat)):
        try:
            r = json.load(open(f))
        except (OSError, ValueError):
            continue
        if isinstance(r, dict) and re.fullmatch(ID, str(r.get("id", ""))):
            yield f, r
def ids(pat):
    return {r["id"] for _, r in recs(pat) if r.get("title") == slug}
def utc(s, fmt):
    try:
        return calendar.timegm(time.strptime(s, fmt))
    except ValueError:
        return 0
def spawned(f, r):
    m = re.match(r"[^.]+\.([0-9]{8}T[0-9]{4}(?:[0-9]{2})?)Z", os.path.basename(f))
    g = utc(m.group(1), "%Y%m%dT%H%M%S" if len(m.group(1)) == 15 else "%Y%m%dT%H%M") if m else 0
    return max(g, utc(str(r.get("updated_at") or ""), "%Y-%m-%dT%H:%M:%SZ"))
def lane(name, want):
    m = re.fullmatch(r"(%s)-(.+)" % ID, name)
    if not m:
        return None
    rest = m.group(2)
    if rest.startswith("hand-"):
        b = next((b for b in boxes if rest.startswith("hand-" + b + "-")), None)
        if want.fullmatch(rest[len(b) + 6:] if b else re.sub(r"^hand-[a-z0-9]+-", "", rest)):
            return m.group(1)
    return m.group(1) if want.fullmatch(rest) else None
def branched():
    s = re.sub(r"-+", "-", re.sub(r"[^a-z0-9-]", "", re.sub(r"[ _/]", "-", slug.lower()))).strip("-")
    want = re.compile(r"%s(?:-[0-9]+)?" % re.escape(s))
    out = {}
    for f in glob.glob(os.path.join(gd, "logs", "refs", "heads", "*")) if s and gd else ():
        i = lane(os.path.basename(f), want)
        try:
            with open(f) as fh:
                ts = int(fh.readline().split("\t")[0].split()[-2])
        except (OSError, ValueError, IndexError):
            continue
        if i:
            out[i] = max(out.get(i, 0), ts)
    return out
live = {r["id"] for _, r in recs("*.json")}
br = branched()
if ids("*.json") or live & set(br):
    sys.exit(1)
gone = ids(os.path.join("retired", "*.json")) | {r["id"] for f, r in recs(os.path.join("retired", "*.json")) if r["id"] in br and spawned(f, r) >= br[r["id"]]}
if not gone:
    sys.exit(1 if br else 2)
line = re.compile(r"review: (?:%s)@\S+ [a-z]+ [A-Z]+ %s" % ("|".join(map(re.escape, sorted(gone))), sha))
for d in [os.path.join(root, s, sub) for s in seats.split() for sub in ("inbox", "archive")]:
    for f in glob.glob(os.path.join(d, "*.json")):
        try:
            with open(f) as fh:
                txt = fh.read()
            if sha in txt and line.search(str(json.loads(txt).get("body", ""))):
                sys.exit(1)
        except (OSError, ValueError, AttributeError):
            continue
print(" ".join(sorted(gone)))
EOF_PY
  rc=$?
  (( rc == 2 )) || return "$rc"
  _spl_review_go_never_placed "$1"
}

# _spl_review_go_never_placed <slug>: 0, `unplaced: ask <id8> <state>` on
# stdout, when the seat was never placed: the hub's spawn asks of every
# state (read as do_spl_asks_open reads them) hold one whose placement is
# <vendor>:[hand-<box>-]<slug>, and every such ask was declined or went dead
# (none open, acked, queued, paused, or done = placed). The hub unread or no
# such ask (a hand placement has none): rc 1, it may still be spawning.
_spl_review_go_never_placed() {
  local asks
  asks="$(spl_asks_init >/dev/null 2>&1 && spl_asks_hub_list)" || return 1
  _spl_review_go_pin_lib && spl_spawn_place_boxes_load
  jq -e -r --arg s "$1" --arg boxes "${SPL_SPAWN_PLACE_BOXES[*]}" '
    ($boxes | split(" ") | map(select(. != ""))) as $bx
    | def bare: . as $p | (first($bx[] as $c | select($p | startswith("hand-" + $c + "-")) | $c) as $b
        | $p | ltrimstr("hand-" + $b + "-")) // ($p | sub("^hand-[A-Za-z0-9._]+-"; ""));
    [.[] | select((.placement // "") | sub("^[^:]*:"; "") | bare == $s)] as $m
    | if ($m | length) > 0 and all($m[]; .state == "declined" or .state == "dead")
      then "unplaced: ask \($m[0].ask_id[0:8]) \($m[0].state)" else empty end' <<<"$asks" 2>/dev/null || return 1
}

# _spl_review_go_abrief <author> <reviewer brief> <author box> <review
# branch> <sha>: the path of the author's brief on this box: its
# lifetime copy when the author box is this box or none (another box's seat
# may share the id, SPL-4427), else the dispatch/briefs/<slug>.md the reviewer
# brief names on its `Author brief:` (or `Author's brief:`, SPL-5793) line,
# else the first of the lane map's (_spl_review_go_lane_briefs, a scope match
# only when it is one brief) tied to the reviewed work (_spl_review_go_tied),
# else, for an author on another box, its lane's OWN placement brief: the lane
# map's rows of <author>@<author box> name one branch, <author>-<slug>, with
# the issue_key of the reviewer brief's `Issue:` line, and
# dispatch/briefs/<slug>.md exists (SPL-5793). A re-tasked or rotated seat's
# new lane brief is never read for it (R7 c-972 N1, R7 c-996 W1): its row of
# another issue, a reviewer brief with no `Issue:` line, or a rotated branch
# with no such brief, still needs the tie. The `Author brief:` path may be
# backticked (R7 c-996 N1). rc 1
# when none is here; rc 2, the reason printed, when the lane map is unreadable
# (SPL-4563).
_spl_review_go_abrief() {
  local b="$SPOOL_ROOT/$1/lifetime/brief.md" here p c
  here="$(_spl_review_go_here)"
  [[ ( -z "$3" || "$3" == "$here" ) && -s "$b" ]] && { echo "$b"; return 0; }
  _spl_review_go_abrief_line "$2" && return 0
  c="$(_spl_review_go_lane_briefs "$1" "${3:-$here}" one)" || { [[ $? == 2 ]] && { echo "$c"; return 2; }; }
  while IFS= read -r p; do
    [[ -n "$p" ]] && _spl_review_go_tied "$p" "$4" "$5" && { echo "$p"; return 0; }
  done <<<"$c"
  [[ -n "$3" && "$3" != "$here" ]] || return 1
  p="$(_spl_review_go_lane_briefs "$1" "$3" own "$2")" && [[ -n "$p" ]] && { echo "$p"; return 0; }
  return 1
}

# _spl_review_go_abrief_line <reviewer brief>: the dispatch/briefs/<slug>.md
# its first `Author brief:` (or `Author's brief:`) line names, backticked or
# not, when that file is here; rc 1 else.
_spl_review_go_abrief_line() {
  local p
  p="$(sed -nE "s/.*Author('s)? brief:[[:space:]]*\`?([^[:space:];,\`]+\.md).*/\2/p" "$1" 2>/dev/null)"
  p="${p%%$'\n'*}"
  [[ "$p" == "$SPOOL_ROOT/dispatch/briefs/${p##*/}" && "${p##*/}" =~ ^[A-Za-z0-9._-]+\.md$ && -s "$p" ]] || return 1
  echo "$p"
}

# _spl_review_go_xbox_abrief <author> <author box> <reviewer> <its box> <sha>
# <task> <hash>: a reviewer of another box whose role seat 1 sent the
# review-verified note (check [3] by _spl_review_go_xbox, so no reviewer
# brief was read) and an author on a third box with no brief here (retired,
# SPL-8969): the author brief the reviewer's placed brief on this box names
# on its `Author brief:` line. That brief is dispatch/briefs/<slug>.md of the
# reviewer's placement slug (_spl_review_go_slug), its row names <author> on
# <author box> for the sha or task, and the named file's sha256 is the note's
# author-brief= <hash>. Anything else (no hash, no brief, another author, no
# line, a mismatch): rc 1, and check [7] waits for the author box's note.
_spl_review_go_xbox_abrief() {
  local slug rb a ab p
  [[ "$7" =~ ^[0-9a-f]{64}$ ]] || return 1
  slug="$(_spl_review_go_slug "$3" "" "$4" "$1" "$5" "$6")"
  [[ "$slug" != - ]] || return 1
  rb="$(_spl_review_go_slug_brief "$slug")"
  [[ -s "$rb" ]] || rb="$(_spl_review_go_slug_brief "$(_spl_review_go_bare "$slug")")"
  [[ -s "$rb" ]] || return 1
  IFS=$'\t' read -r a ab _ < <(_spl_review_go_row "$rb" "$5" "$6")
  [[ "$a" == "$1" && "$ab" == "$2" ]] || return 1
  p="$(_spl_review_go_abrief_line "$rb")" || return 1
  [[ "$(sha256sum "$p" | cut -d' ' -f1)" == "$7" ]] || return 1
  do_log "INFO the author brief of $1@$2 is $p, named by the reviewer brief $rb, sha256 = the review-verified note's author-brief=" >&2
  echo "$p"
}

# _spl_review_go_tied <brief> <review branch> <sha>: 0 when the brief is the
# review branch's own (dispatch/briefs/<slug>.md of review/<slug>) or names
# the review branch or an abbreviation (7+ hex) of the sha. Never the task:
# it is usually a shared dispatch or owner topic (one owner topic id was in 34
# briefs), so a seat re-tasked in the same topic would be tied (R7 c-972 W1).
_spl_review_go_tied() {
  local h
  [[ "$2" == review/?* && "$1" == "$SPOOL_ROOT/dispatch/briefs/${2#review/}.md" ]] && return 0
  [[ -n "$2" ]] && grep -qF -- "$2" "$1" && return 0
  while IFS= read -r h; do
    [[ -n "$h" && "$3" == "$h"* ]] && return 0
  done < <(grep -oE '\b[0-9a-f]{7,40}\b' "$1")
  return 1
}

# _spl_review_go_row <brief> <sha> <task>: author_id author_box branch task of
# the brief's `| author | ... |` table row for the review: its sha / head /
# commits cell holds an abbreviation of <sha> (7+ hex), else its task cell is
# <task>. No such row: the prose form placement briefs use (`Author
# c-805@<box> (claude)`, `Branch `review/<slug>``, else a bare review/... or
# wip/... branch, else a backticked `origin/<branch>`; one leading origin/ is
# stripped, SPL-5612), only when the brief names
# one author and holds an abbreviation of <sha> or <task>. A brief with a
# line-start `Author: <id>` line names its authors on those lines only, here
# and with the 4th argument; the prose elsewhere is context (b23-01).
# Nothing printed, rc 1, when neither matches. With a 4th argument, for a brief where neither
# matched: its one author and where the sha and task are missing from
# (_spl_review_go_unplaced); never a row, so it cannot place a reviewer.
# Fields are tab-separated and may be empty (author box, branch): a reader
# turns tabs into \037 before `IFS=... read`, since tab is IFS whitespace and
# an empty field would collapse, shifting the task into the branch (SPL-5612).
_spl_review_go_row() {
  python3 - "$1" "$2" "$3" "${4:-}" <<'EOF_PY'
import re, sys
brief, sha, task, why = sys.argv[1:5]
def cells(l):
    return [c.strip() for c in l.strip().strip("|").split("|")]
try:
    lines = open(brief, encoding="utf-8", errors="replace").read().split("\n")
except OSError:
    sys.exit(1)
rows, head = [], None
for l in lines:
    if not l.lstrip().startswith("|"):
        head = None
        continue
    c = cells(l)
    if head is None and any(x.lower() == "author" for x in c):
        head = [x.lower() for x in c]
    elif head and not re.fullmatch(r"[\s|:-]+", l):
        rows.append(dict(zip(head, c)))
def col(r, *names):
    return next((v for k, v in r.items() for n in names if k == n or k.startswith(n + " ")), "")
def hit(r):
    return any(sha.startswith(h) for h in re.findall(r"\b[0-9a-f]{7,40}\b", col(r, "sha", "head", "commits")))
for r in sorted(rows, key=lambda r: not hit(r)):
    a = re.match(r"([acgmq]-[0-9]{3,})(?:@([A-Za-z0-9._-]+))?", col(r, "author"))
    if a and (hit(r) or col(r, "task") == task):
        b = (col(r, "review branch", "branch").split() or [""])[0].strip("`")
        print("\t".join((a.group(1), a.group(2) or "", b, col(r, "task") or task)))
        sys.exit(0)
text = "\n".join(lines)
named = re.findall(r"(?i)\bauthor:?[ \t]+([acgmq]-[0-9]{3,})(?:@([A-Za-z0-9._-]+))?", text)
lined = re.findall(r"(?im)^[ \t]*author:[ \t]+([acgmq]-[0-9]{3,})(?:@([A-Za-z0-9._-]+))?", text)
named = lined or named
said = task in text or any(sha.startswith(h) for h in re.findall(r"\b[0-9a-f]{7,40}\b", text))
if why:
    table = (re.match(r"[acgmq]-[0-9]{3,}", col(r, "author")) for r in rows)
    ids = {i for i, _ in named} | {a.group(0) for a in table if a}
    if len(ids) != 1:
        sys.exit(1)
    print("\t".join((ids.pop(), "in no author row of" if said else "not in")))
    sys.exit(0)
if len({i for i, _ in named}) != 1 or not said:
    sys.exit(1)
br = (re.search(r"(?i)\bbranch[ \t]+`([A-Za-z0-9._/-]+)`", text)
      or re.search(r"\b((?:review|wip)/[A-Za-z0-9._/-]*[A-Za-z0-9_-])", text)
      or re.search(r"`origin/(?!(?:master|main|HEAD)`)([A-Za-z0-9._/-]+)`", text))
br = br.group(1) if br else ""
br = br[len("origin/"):] if br.startswith("origin/") else br
print("\t".join((named[0][0], next((b for _, b in named if b), ""), br, task)))
EOF_PY
}

# _spl_review_go_unplaced <brief> <sha> <task>: the reason of an rc 3 hold, for
# a brief no row of which matched (SPL-5128: two delta re-reviews read
# "author not assigned" though their briefs name the author).
_spl_review_go_unplaced() {
  local a where
  IFS=$'\037' read -r a where < <(_spl_review_go_row "$1" "$2" "$3" why | tr '\t' '\037')
  if [[ -n "${a:-}" ]]; then
    echo "reviewed sha ${2:0:12} and task $3 are $where $1; its author is $a"
  else
    echo "unplaced reviewer or author not assigned in $1"
  fi
}

# _spl_review_go_instr <brief>: the brief's instruction text, what the
# owner-go scan reads (SPL-5670): without the sections whose heading opens
# with Why, What happened, Symptom(s), Evidence, Background, History, Trace,
# Observed, Measured, At brief time, At queue time or Lane-map clearance
# (their subheadings too: they say what went wrong or what was true when the
# brief was written, not what to run; not Context: a brief's Context can hold
# a step to run), without the sections whose heading opens with Never, Don't,
# Do not, Out of scope, Files (you) (must) not (to) touch, Must not touch,
# Owned elsewhere, or is exactly Not yours / Not your files, optionally with a
# `(...)` after it (SPL-5915, b53-01: they forbid an action, `## Never` + "no
# terraform"; `## Not yours to skip: do these` is still scanned; their
# subheadings too, up to the next heading at their level or higher), without
# `>` quote lines, and without a negated `apply`
# (`does not apply`, `never apply`, and a prohibition: `no` and up to three
# words on its line, none of them and / then / but / so, before it: `no
# terraform apply`, `Run NO terraform plan or apply`; b44-01; unless a
# condition word, if / when / unless / once / while / after / until, stands
# before it in the same clause, since the last . ; : , ! ? or line start:
# `If no errors apply the migration` is a step, b45-01). Backticked
# spans stay: a command the lane is told to run is written in backticks.
# A fenced block is dropped only with the section it stands in (a skipped
# section above, or a verbatim quote below); elsewhere its lines are scanned
# like backticked ones (b54-02: a fenced `ENV=prd DRY_RUN=0 ./run -a
# do_spl_desk_up` under `## Do` was a GO with no owner go). A section whose heading names
# `verbatim` (any case) quotes another document (SPL-5696): in it, and only
# there, a measurement (a backticked command followed by `->`, its result)
# is dropped; the rest of the quote is still scanned, since a quoted plan row
# or request holds the steps the lane runs. The quote runs to the next
# heading at its level or higher. A heading right after it (only blank lines
# between) is the quoted document's own: it opens the quote, and the quote
# ends at the next heading at the higher of the two levels or above
# (`## R7 review (plan section 5, verbatim)` + `## 5. Panel ...` runs until
# `## Report`).
# Three narrow false holds are dropped too (b50-01, b53-01), each per line:
# `apply` whose object is a verbatim code hunk or patch (`Apply section 1.3's
# verbatim hunks to ...`: `verbatim` within 4 words after it, `hunk(s)` /
# `patch(es)` within 6 after that) when the line names no target or infra
# word (prd, dev, live, database, db, schema, sql, migration, step,
# terraform, tf, tfvars, gcp, cloud, iam, billing, infra, provision, ...),
# where a `live` right before `tmux` does not count when never / not / no
# stands 0..4 plain words (none a target word, no punctuation) before it
# (`never the box's live tmux server`); the read-only migration-number claim
# `DRY_RUN=0 ./run -a do_rdb_migration_next` as the whole `./run` (a git
# ref, no prd write; a second `-a` or any other argument still holds, also
# after a `,` or `.` (`do_rdb_migration_next, -a do_x`, `. --actions do_x`,
# b54-02: ./run skips the unknown name and runs do_x under DRY_RUN=0), as
# does a chained `&& ENV=prd ...`); and the exact backticked `DRY_RUN=0`
# when one of three literal test
# descriptions follows it, `ORDERED_BY`, install `ok_msg` or
# install/check/remove lifecycle, then check / test / case, and neither its
# line (its own cell, in a markdown table of 4 or more columns) nor the
# next non-blank line holds a command (`./run`, `&&`, `-a do_`, terraform,
# gcloud, sudo, make, cd, ...). Any other shape still holds: a new real test
# description is a false hold to clear by hand, never a false go. A fenced
# line that opens with `#` (a shell comment) comes out indented one space, so
# _spl_review_go_not_said never reads it as a Defect heading (SPL-8595 W2).
_spl_review_go_instr() {
  python3 - "$1" <<'EOF_PY'
import re, sys
NARR = re.compile(r"(?i)^(why|what happened|symptoms?|evidence|background|history|trace|observed|measured|at (?:queue|brief) time|lane-map clearance)\b")
NEVER = re.compile(r"(?i)^(?:(?:never|don['\u2019]t|do not|out of scope|files\s+(?:you\s+)?(?:must\s+)?not\s+(?:to\s+)?touch|must not touch|owned elsewhere)\b|not\s+your(?:s|\s+files)\s*(?:\(|$))")
try:
    lines = open(sys.argv[1], encoding="utf-8", errors="replace").read().split("\n")
except OSError:
    sys.exit(1)
out, quote, skip, fence, verb, lead = [], [], 0, False, 0, False
for l in lines:
    if re.match(r"\s*(```|~~~)", l):
        fence, lead = not fence, False
        continue
    h = None if fence else re.match(r"(#{1,6})\s+(.*)", l)
    if verb:
        if h and lead:
            verb, lead = min(verb, len(h.group(1))), False
            continue
        if not h or len(h.group(1)) > verb:
            lead = lead and not l.strip()
            if not fence and not re.match(r"\s*>", l):
                quote.append(l)
            continue
        verb = 0
    if h:
        if skip and len(h.group(1)) > skip:
            continue
        if re.search(r"(?i)verbatim", h.group(2)):
            verb, lead, skip = len(h.group(1)), True, 0
            continue
        t = h.group(2).strip()
        skip = len(h.group(1)) if NARR.match(t) or NEVER.match(t) else 0
    elif skip or re.match(r"\s*>", l):
        continue
    out.append(" " + l if fence and l.startswith("#") else l)
neg = r"(?i)\b(?:(?:(?:does|do|did|will|would|should|shall|may|might|can|could|must)\s+not|doesn't|don't|didn't|won't|cannot|can't|never)\s+|no(?:[^\S\n]+(?!(?:and|then|but|so)\b)\w[\w-]*){0,3}[^\S\n]+)apply\b"
out += [re.sub(r"`[^`]*`\s*->", "", "\n".join(quote))]
txt = "\n".join(out)
cond = re.compile(r"(?i)\b(?:if|when|unless|once|while|after|until)\b[^.;:,!?\n]*\Z")
def unneg(m):
    if m.group(0)[:2].lower() == "no" and cond.search(txt, 0, m.start()):
        return m.group(0)
    return ""
txt = re.sub(neg, unneg, txt)
TGT = re.compile(r"(?i)\b(?:prd|prod|production|dev|live|database|db|schema|sql|migrations?|steps?|terraform|tf|tfvars|gcp|cloud|iam|billing|infra|provision)\b")
HUNK = re.compile(r"(?i)\bapply(?=(?:[^\S\n]+[A-Za-z0-9._,'\u2019-]+){0,4}[^\S\n]+verbatim(?:[^\S\n]+[A-Za-z0-9._,'\u2019-]+){0,6}[^\S\n]+(?:hunks?|patch(?:es)?)\b)")
CMD = re.compile(r"(?i)(?:\./run|&&|-a\s+do_|--(?:prd|prod)\b|\b(?:terraform|gcloud)\b|(?<!\.)\b(?:make|sudo|python[0-9]*|bash|sh|perl|node|psql|kubectl|docker|curl|ssh|cd)\s|\bdo_(?:provision|tf_|gcp_|spl_desk_up|spl_issue_|spl_topic_|spl_private_|spl_tenant_))")
DRY = re.compile(r"(?<!`)`DRY_RUN=0`(?!`)(?=[^\S\n]+(?:`ORDERED_BY`|install[^\S\n]+`ok_msg`|install/check/remove[^\S\n]+lifecycle)[^\S\n]+(?i:checks?|tests?|cases?)\b)")
NEG_LIVE_TMUX = re.compile(r"(?i)(\b(?:never|not|no)\b(?:[^\S\n]+(?!(?:prd|prod|production|dev|live|database|db|schema|sql|migrations?|steps?|terraform|tf|tfvars|gcp|cloud|iam|billing|infra|provision)\b)[\w'\u2019-]+){0,4}?)[^\S\n]+live(?=[^\S\n]+tmux\b)")
RDB = re.compile(r"\bDRY_RUN=0(?=[^\S\n]+\./run[^\S\n]+-a[^\S\n]+do_rdb_migration_next\b[^\S\n]*(?:`|&&|\|\||;|[.,]?(?![^\S\n]*(?:-a|--actions)\b)[^\S\n]*$|[.,](?![^\S\n]*(?:-a|--actions)\b)[^\S\n]))")
ls = txt.split("\n")
for i, l in enumerate(ls):
    if HUNK.search(l) and not TGT.search(NEG_LIVE_TMUX.sub(r"\1", l)):
        l = HUNK.sub("", l)
    if RDB.search(l):
        l = RDB.sub("", l)
    if DRY.search(l):
        nxt = next((ls[j] for j in range(i + 1, len(ls)) if ls[j].strip()), "")
        if l.lstrip().startswith("|") and l.count("|") >= 5 and not CMD.search(nxt):
            l = "|".join(DRY.sub("", c) if not CMD.search(c) else c for c in l.split("|"))
        elif not CMD.search(l) and not CMD.search(nxt):
            l = DRY.sub("", l)
    ls[i] = l
print("\n".join(ls))
EOF_PY
}

# _spl_review_go_prose_slash: stdin to stdout, each `/` of a prose token made a
# space, so `IAM/billing` reads as two words. Kept as written: a backticked
# span (per line; an unclosed backtick is prose) and a path token, one that
# (less its leading `(`/quotes and trailing punctuation) starts with `/` or
# `./`, or whose last segment holds a `.` (`/etc/hosts`, `IAM/v1.2`);
# `init/plan/apply` and `x.y/apply` are prose.
_spl_review_go_prose_slash() {
  python3 -c '
import re, sys
def tok(m):
    w = m.group(0); c = w.lstrip("([{\"*").rstrip(".,;:!?)]}\"*")
    path = c.startswith(("/", "./")) or "." in c.rsplit("/", 1)[-1]
    return w if path else w.replace("/", " ")
for l in sys.stdin.read().split("\n"):
    p = l.split("`")
    print("`".join(s if i % 2 and i < len(p) - 1 else re.sub(r"\S+", tok, s) for i, s in enumerate(p)))
'
}

# _spl_review_go_not_task: stdin to stdout, each sentence (one line cut after
# a `.` `!` `?` before a space or a capital, backtick or bracket) less a
# keyword that names no step of the task (SPL-8117; 3 of 3 R7 GOs in one hour
# held rc 4 on one): (1) in a sentence that names the owner's GO and holds a
# clause that is only `you never run ... yourself`, with no command (./run,
# make, terraform, a bare do_x, ...) anywhere in it, the clauses (cut at
# `,` `;` `:`) that name the owner's GO and hold no DRY_RUN=0 / ENV=prd, and
# that `you never run ... yourself` clause, are dropped; a clause that opens
# with apply / run / set / write / install (after then / and / so / now /
# next) is kept, and so is every other clause (`..., then apply step 019`);
# (2) `apply` after a rule word and you / we / they (`the rule you apply`)
# when the sentence names no target (prd, dev, db, step, terraform, IAM, ...);
# (3) `ENV=prd` in a sentence that names a render or a plan (do_tpl_gen,
# do-generate-config-for-step, do_tf_plan / do-tf-plan) and holds nothing
# else: once its render commands (`[cd <dir> &&] [ENV=.. STEP=..] ./run -a
# <render>` or `make <render>`), bare ENV=dev / ENV=prd and `git diff
# [--flags]` are cut, every word left is on a closed list of prose words
# (and, then, re-render, the files, only after committing them, ...), so a
# second command (`then helm upgrade x`, `git push origin master`) holds.
# Any other shape still holds.
_spl_review_go_not_task() {
  python3 -c '
import re, sys
OWNER = re.compile(r"(?i)\bowner(?:\x27s|\u2019s)?\s+GO\b")
SELF = re.compile(r"(?i)^\s*(?:(?:and|but|so)\s+)?you\s+(?:never|do\s+not|don\x27t|must\s+not)\s+run\b[^.!?]*\byourself\W*$")
OPEN = re.compile(r"(?i)^[\s*>|-]*(?:[0-9]+[.)]\s*)?(?:(?:then|and|so|now|next)\s+)?`?(?:apply|run|re-run|set|write|install)\b")
CMD = re.compile(r"(?i)(?:\./run|&&|-a\s+do_|\bdo[-_][\w-]+|\b(?:terraform|gcloud|make|sudo|psql|kubectl|docker|curl|ssh)\b)")
KEY = re.compile(r"DRY_RUN=0|ENV=prd")
TGT = re.compile(r"(?i)\b(?:prd|prod|production|dev|live|database|db|schema|sql|migrations?|steps?|terraform|tf|tfvars|gcp|cloud|iam|billing|infra|provision)\b")
RULE = re.compile(r"(?i)(\b(?:rules?|criteria|criterion|heuristics?|polic(?:y|ies)|logic|conventions?)\s+(?:you|we|they)\s+)apply\b")
RENDER = r"(?:do_tpl_gen|do[-_]generate[-_]config[-_]for[-_]step|do[-_]tf[-_]plan)(?![\w-])"
SAFE = re.compile(r"(?:\bcd\s+[\w./-]+\s+&&\s+)?(?:\b(?:ENV=(?:dev|prd)|STEP=[\w-]+)\s+)*(?:\./run\s+-a\s+|\bmake\s+)" + RENDER
                  + r"|\bENV=(?:dev|prd)\b|\bgit\s+diff(?:\s+--[\w-]+)*")
WORDS = {"and", "or", "then", "re-render", "rerender", "render", "renders", "rendered", "rendering", "the", "a", "an",
         "file", "files", "only", "after", "before", "committing", "committed", "them", "it", "its", "on", "in", "of",
         "for", "both", "with", "check", "output", "-"}
def render_only(s):
    if not re.search(RENDER, s):
        return False
    rest = SAFE.sub(" ", s)
    return all(w.lower() in WORDS for w in re.findall(r"[^\s`.,;:()!?*>\d]+", rest))
def defer(c):
    if OPEN.match(c):
        return False
    return bool(SELF.match(c)) or (bool(OWNER.search(c)) and not KEY.search(c))
def one(s):
    cl = re.split(r"(?<=[,;:])(?=\s)", s)
    if OWNER.search(s) and any(SELF.match(c.rstrip(",;:")) for c in cl) and not CMD.search(s):
        s = "".join(" " if defer(c.rstrip(",;:")) else c for c in cl)
    if not TGT.search(RULE.sub(r"\1", s)):
        s = RULE.sub(r"\1", s)
    if render_only(s):
        s = s.replace("ENV=prd", "")
    return s
for l in sys.stdin.read().split("\n"):
    print("".join(one(s) for s in re.split(r"(?<=[.!?])(?=\s|[A-Z`(\[])", l)))
'
}

# _spl_review_go_not_said: stdin to stdout, the instruction text less what
# only reports or forbids a keyword (SPL-8595; rc 4 held the SPL-8471 and
# SPL-8507 GOs, each ruled a false hold by hand): (1) a section whose heading
# opens with Defect(s) or Measurement(s) (its subheadings too, up to the next
# heading at its level or higher), as Measured / Observed already are; (2) a
# line whose label, after list or quote marks and `**`, is Defect(s),
# Measured, Measurement(s), Observed, Symptom(s) or Evidence, then `:` or a
# `(...)` and `:`; (3) in a line that names measured / measurement / observed
# or `n=<digit>`, a backticked span after that word, not right after run /
# re-run / then / apply / execute / do, and followed by `->`, `→` or
# `on <box>:` (a command and its result); (4) a `"..."` or `“...”` quote after Advice,
# prints, printed, output, message, shows, warns or suggests in the same
# line (a check's text quoted, not a step), unless a `,` `;` `:` `—` or
# then / but / instead / otherwise / run / re-run / apply / execute / do sits
# between that word (and its own label colon) and the quote; (5) a
# prohibition: a sentence that opens (after marks) with Do not, Don't or Never
# loses its words up to the first `,` `;` `:` (a colon right after the
# opening word is its label), `—`, or then / but / instead / otherwise; what
# follows still counts (`Never skip the plan; then run ...`). A line that is
# only a `Do NOT:` / `Never:` label drops the list items right under it, up
# to a blank or non-item line. A `#` line inside a ``` or ~~~ fence is no
# heading (a bash comment `# Defect fix:` starts no Defect section). Any
# other shape still holds.
_spl_review_go_not_said() {
  python3 -c '
import re, sys
MARK = r"^[\s>*|-]*(?:[0-9]+[.)]\s*)?(?:\*\*)?"
HEAD = re.compile(r"(?i)^(?:defects?|measurements?)\b")
LABEL = re.compile(MARK + r"(?i:defects?|measured|measurements?|observed|symptoms?|evidence)(?:\*\*)?\s*(?:\([^)]*\))?\s*(?:\*\*)?:")
MEAS = re.compile(r"(?i)\b(?:measured|measurements?|observed)\b|\bn=[0-9]")
RES = re.compile(r"`[^`\n]*`(?=\s*(?:->|→|on\s+[\w.@-]+:))")
SAYS = r"\b(?:advice|prints?|printed|output|message|shows|warns|suggests)\b"
QUOTE = re.compile(r"(?i)(" + SAYS + r"\s*:?)((?:(?!" + SAYS + r")[^\"“\n])*)(?:\"[^\"\n]*\"|“[^”\n]*”)")
DOES = re.compile(r"(?i)[,;:—]|\b(?:then|but|instead|otherwise|run|re-run|apply|execute|do)\b")
FENCE = re.compile(r"^\s*(`{3,}|~{3,})")
NEG = re.compile(MARK + r"(?i:do\s+not|don[\x27\u2019]t|never)\b\s*(?::\s*)?")
CUT = re.compile(r"(?i)[,;:—]|\b(?:then|but|instead|otherwise)\b")
ITEM = re.compile(r"^\s*(?:[-*+]|[0-9]+[.)])\s")
STEP = re.compile(r"(?i)\b(?:run|re-run|then|apply|execute|do)\s+\Z")
def neg(s):
    m = NEG.match(s)
    if not m:
        return s
    c = CUT.search(s, m.end())
    return s[:m.start()] + (s[c.start():] if c else "")
out, skip, items, fence = [], 0, False, ""
for l in sys.stdin.read().split("\n"):
    f = FENCE.match(l)
    if f and (not fence or f.group(1)[0] == fence[0] and len(f.group(1)) >= len(fence)):
        fence = "" if fence else f.group(1)
    h = not fence and not f and re.match(r"(#{1,6})\s+(.*)", l)
    if h and not (skip and len(h.group(1)) > skip):
        skip = len(h.group(1)) if HEAD.match(h.group(2).strip()) else 0
    if skip or LABEL.match(l):
        continue
    if items and ITEM.match(l):
        continue
    items = bool(re.fullmatch(MARK + r"(?i:do\s+not|don[\x27\u2019]t|never)(?:\*\*)?\s*:?\s*(?:\*\*)?\s*", l))
    m = MEAS.search(l)
    if m:
        l = RES.sub(lambda r: r.group(0) if r.start() < m.start() or STEP.search(l, 0, r.start()) else "", l)
    l = QUOTE.sub(lambda q: q.group(0) if DOES.search(q.group(2)) else q.group(1) + q.group(2), l)
    out.append("".join(neg(s) for s in re.split(r"(?<=[.!?])(?=\s)", l)))
print("\n".join(out))
'
}

# _spl_review_go_not_test: stdin to stdout, each sentence (cut as in
# _spl_review_go_not_task) that names a test made a space (SPL-8911; rc 4 held
# SPL-8862 r2 on a RED-first test case: `a case in <name>.tst.sh ... DRY_RUN=0: expect rc
# 76`): a `*.tst.sh` or `tests/` path, `expect rc`, `RED first`, `red on` or
# `a case in`. A sentence that names no test keeps its keywords.
_spl_review_go_not_test() {
  python3 -c '
import re, sys
TEST = re.compile(r"(?i)\.tst\.sh\b|(?:^|[\s`(\x27\x22/])tests/|\bexpect(?:s|ed)?\s+rc\b|\bred\s+first\b|\bred\s+on\b|\ba\s+case\s+in\b")
for l in sys.stdin.read().split("\n"):
    print("".join(" " if TEST.search(s) else s for s in re.split(r"(?<=[.!?])(?=\s|[A-Z`(\[])", l)))
'
}

# _spl_review_go_owner_go <author brief> <holder>: 0 when the brief's
# instruction text (_spl_review_go_instr) names no owner-go keyword, or its
# `Owner-go: <msg id>` names a message from HUM-<n> found in a dispatch
# seat's spool (_spl_review_go_vseats) or its desk spools; 1 (the why on
# stdout) otherwise. A bare `apply`,
# `IAM` or `billing` counts only when it is no part of a longer name
# (SPL-5798): no letter, digit or `_` next to it, and no `-`, `.` or `/` that
# joins it to one (`apply-gh-runner-cpu-budget`, `IAM_ROLE`, `` `x/billing` ``);
# a sentence's full stop (`then apply.`) still counts. A `/` joins only inside
# a backticked span or a path token (_spl_review_go_prose_slash, SPL-5820):
# `IAM/billing` and `plan/apply` in prose still hold. The owner-go actions
# count by name as make target and `./run -a` action alike, with their
# prefix family (b51-03): do-provision / do_provision*, do-tf-apply /
# do_tf_apply* and do_spl_desk_up*, which the `_`-joined `apply` rule misses.
_spl_review_go_owner_go() {
  local kw id text b='(^|[^-_./[:alnum:]]|(^|[^_[:alnum:]])[-./])' a='([^-_./[:alnum:]]|$|[-./]([^_[:alnum:]]|$))'
  local fixed='do-provision|do_provision|do-tf-apply|do_tf_apply|do_spl_desk_up|PROBE_PRD_GO|DRY_RUN=0|ENV=prd|service account key|/etc/'
  text="$(_spl_review_go_instr "$1")" || text="$(cat "$1")"
  text="$(_spl_review_go_not_said <<<"$text" | _spl_review_go_not_test | _spl_review_go_not_task | _spl_review_go_prose_slash)"
  kw="$(grep -oiE "${b}apply${a}" <<<"$text" | grep -oiE 'apply')"
  [[ -n "$kw" ]] || kw="$(grep -oE "${fixed}|${b}(IAM|billing)${a}" <<<"$text" | grep -oE "${fixed}|IAM|billing")"
  [[ -n "$kw" ]] || return 0
  kw="${kw%%$'\n'*}"
  id="$(sed -n 's/^Owner-go:[[:space:]]*\([0-9a-f-]\{8,36\}\)[[:space:]]*$/\1/p' "$1")"
  id="${id%%$'\n'*}"
  [[ -n "$id" ]] || { echo "the author brief names owner-go keyword '$kw' and has no Owner-go: line"; return 1; }
  _spl_review_go_human_msg "$id" "$2" && return 0
  echo "the author brief names owner-go keyword '$kw'; its Owner-go: $id is no HUM-<n> message on this box"
  return 1
}

# _spl_review_go_human_msg <msg id | its first 8+> <holder> [<sha> <task>
# <brief text>]: 0 when a message with that id from a human (HUM-<n>) is in
# a dispatch seat's spool (_spl_review_go_vseats) or its desk spools; 1
# when none is. With a sha the message
# must be about that change too, else 2: it is on the review's task or the
# brief's `Discussion:` or `Task:` (a task name also as the uuid5 the relay
# gives it), or its text names the brief's `Issue:` key or the sha (7+ hex).
_spl_review_go_human_msg() {
  [[ "$1" =~ ^[0-9a-f-]{8,36}$ ]] || return 1
  python3 - "$1" "$SPOOL_ROOT" "${SPL_STATE_DIR:-/nonexistent}/desk" "$(_spl_review_go_vseats "$2")" "${3:-}" "${4:-}" "${5:-}" <<'EOF_PY'
import glob, json, os, re, sys, uuid
mid, root, desk, seats, sha, task, brief = sys.argv[1:8]
tasks = {task} | set(re.findall(r"(?m)^(?:Discussion|Task):[ \t]*(\S+)", brief))
tasks |= {str(uuid.uuid5(uuid.NAMESPACE_URL, "spool-task:" + t)) for t in tasks}
keys = re.findall(r"(?m)^Issue:[ \t]*([A-Z][A-Z0-9]*-[0-9]+)\b", brief)
def about(m):
    body = str(m.get("body", ""))
    return (str(m.get("task_id", "")) in tasks - {""}
            or any(re.search(r"(?i)(?<![A-Z0-9-])" + k + r"(?![0-9])", body) for k in keys)
            or any(sha.startswith(h) for h in re.findall(r"\b[0-9a-f]{7,40}\b", body)))
rc = 1
dirs = [d for s in seats.split() for d in [os.path.join(root, s)] + glob.glob(os.path.join(desk, "*", "*", "spool", s))]
for d in dirs:
    for f in glob.glob(os.path.join(d, "*", "*%s*.json" % mid[:8])):
        try:
            m = json.load(open(f))
        except (OSError, ValueError):
            continue
        if str(m.get("msg_id", "")).startswith(mid) and re.fullmatch(r"HUM-[0-9]+", str(m.get("from", ""))):
            if not sha or about(m):
                sys.exit(0)
            rc = 2
sys.exit(rc)
EOF_PY
}

# _spl_review_go_open_w <line>: 0, the open W<n> refs on stdout, when the
# line's read: part names a blocking finding W<n> that it does not close
# (spec 206 F2 target 4, row R06: rc 13). The read: part is normalised
# first: every Unicode whitespace run (tab, no-break space, ...) is one
# space, curly quotes are straight, the text is case-folded; then `w ?<n>`
# is W<n> (`W1`, `W  1`, `w<TAB>1`, `W<NBSP>1` all read W1). It is cut into
# clauses at `;`, a sentence's `. ` and a `,` that is not followed by a
# ref. A W<n> is closed only when a close word (closed, folded, fixed,
# resolved) follows the ref list that holds it (`W1-W3`, `W1..W4`,
# `W1/N1/N2`, `W1 W2 N1-N4`, `W1, W2 and N1`, `W1+N1`), with only `of <id>`,
# a `<file>:<line>`, `is`/`are`/`now`/`all`/`been`, `verified` or `repros`
# between, and no negation (not, no, never, cannot, nor, without, n't)
# before that word in its clause. Measured on 571 distinct PASS lines of
# sat's spool archives since 2026-12-01: `W1-W3 closed`, `W1-W4 folded
# cleanly`, `W1 W2 N1 resolved`, `W1-W3, N1-N6 closed`, `W1 <file>:<line> fixed`
# close; `W1..W5 blocking`, `W1 <file>:<line> ...`, `W1 isn't closed`,
# `W1 open, W2 closed` (W1) stay open. A W<n> is a finding only where a
# finding line starts: at the start of a clause, or after `, `, `; `, `: `
# or `. ` (markup `*`, a backtick, `>` or `-` may come first), as the first
# ref list there; a W<n> inside free text (`3 fail (the W1 cases) with
# <sha> funcs`, a red-control count) is no finding (SPL-8492). A ref list
# that leads `control:` and whose sentence (up to `;` or `. `) then says
# `green on head`, with no negation, is closed: its red control proved it
# fixed (SPL-8911). A false hold is the safe side (a hand GO). rc 1 when none
# is open.
_spl_review_go_open_w() {
  [[ "$1" == *" | read: "* ]] || return 1
  python3 - "$1" <<'EOF_PY'
import re, sys
r = sys.argv[1].split(" | read: ", 1)[1].split(" | log: ", 1)[0]
r = re.sub(r"[\s​⁠﻿]+", " ", r.replace("’", "'").replace("‘", "'")).casefold()
# `W1 plants: ...` labels the red controls planted for W1, no finding (SPL-8943)
r = re.sub(r"\bw ?[0-9]+ (?=plant(?:s|ed)?\b)", "", r)
REF = r"[a-z]{1,2} ?[0-9]+\b"
GROUP = REF + r"(?:(?: ?(?:-|\.\.|/|&|\+|,) ?| and | )" + REF + r")*"
FILL = r"(?:of [a-z0-9-]+|[^ ]+:[0-9]+|is|are|was|were|now|all|both|been|has|have|verified|repros?)"
CLOSE = re.compile(r"\b(" + GROUP + r") (?:" + FILL + r" )*(?:closed|folded|fixed|resolved)\b")
NEG = re.compile(r"\b(?:not|no|never|cannot|nor|without)\b|n't\b")
W = re.compile(r"\bw ?([0-9]+)\b")
LEAD = re.compile(r"(?:^|[,;:.] )[ *`>-]*(" + GROUP + r")")
CTL = re.compile(r"(?:^|[,;:.] )[ *`>-]*(" + GROUP + r") controls?: (?:(?!\. |;).)*?\bgreen on head\b")
done = {n for m in CTL.finditer(r) if not NEG.search(m.group(0)) for n in W.findall(m.group(1))}
out = []
for c in re.split(r";|\.(?: |$)|,(?! ?" + REF + ")", r):
    shut = set(done)
    for m in CLOSE.finditer(c):
        if not NEG.search(c[:m.end()]):
            shut.update(W.findall(m.group(1)))
    lead = [n for m in LEAD.finditer(c.strip()) for n in W.findall(m.group(1))]
    for n in lead:
        if n not in shut and "W" + n not in out:
            out.append("W" + n)
if not out:
    sys.exit(1)
print(" ".join(out))
EOF_PY
}

# _spl_review_go_placed <reviewer> <its box> <sha> <task> <here>: the
# reviewer's placed brief and its author row, into the caller's brief author
# abox branch rtask (check [3]); rc 3 with the reason in the caller's why.
_spl_review_go_placed() {
  local lrc=0
  brief="$(_spl_review_go_brief "$1" "$2" "$3" "$4")" || lrc=$?
  if (( lrc == 2 )); then why="reviewer $1@$2 runs on box $2: no brief for it on this box $5, and the $brief: not judged"; return 3; fi
  if (( lrc != 0 )); then
    why="reviewer $1@$2 runs on box $2: no brief for it on this box $5 (its records here are not read for another box's seat; the lane map names no dispatch/briefs copy): brief on another box, not judged"
    return 3
  fi
  IFS=$'\037' read -r author abox branch rtask < <(_spl_review_go_row "$brief" "$3" "$4" | tr '\t' '\037')
  [[ -n "${author:-}" ]] || { why="$(_spl_review_go_unplaced "$brief" "$3" "$4")"; return 3; }
}

# _spl_review_go_xbox <rc> <box B> <why> <holder> <msg> <task> <line> <log>
# <dry>: a check that holds rc 3 (the reviewer's brief), 7 (the author's
# brief) or 6 (the reviewer's log) because it is on box B, done on B by its
# verifier (do_spl_review_verify, spec 206 F2, row R06). It reads the
# caller's mid, sha, mts and here. Accepted only from a `review-verified:`
# note of role seat 1 of B (_spl_review_go_vnote: its spool `from` is
# <x>-001@B) for this msg and sha: rc 0, the note's fields in VN_*. With
# such a note: rc 3 needs its author=<id>@<box> (else held rc 3), rc 7 its
# author brief whose sha256 checks (else held rc 7; the text, in VN_FILE, is
# then the author brief of check [4] and [12]), rc 6 its line=ok (line=rc<n>
# is held rc 8). No note yet while the review message is younger than
# REVIEW_GO_VERIFY_WAIT minutes: nothing logged, rc 11 (not seen: the next
# run checks again); after it, or B empty or this box, or
# REVIEW_GO_REMOTE_VERIFY=0: the hold as before this row.
_spl_review_go_xbox() {
  local rc="$1" b="$2" why="$3" age wait="${REVIEW_GO_VERIFY_WAIT:-20}"
  shift 3
  if [[ "${REVIEW_GO_REMOTE_VERIFY:-1}" == 0 || -z "$b" || "$b" == "$here" ]]; then _spl_review_go_hold "$@" "$rc" "$why"; return "$rc"; fi
  if ! _spl_review_go_vnote "$1" "$mid" "$sha" "$b" "$3" "$4"; then
    age="$(_spl_review_go_age "$mts")"
    if (( age < wait )); then
      [[ "$6" == 1 ]] && echo "PLAN VERIFY-WAIT msg $mid (rc $rc): no review-verified note from role seat 1 of $b yet (${age} of ${wait} min)"
      do_log "INFO msg $mid: rc $rc waits for a review-verified note from role seat 1 of $b (${age} of ${wait} min): $why" >&2
      return 11
    fi
    _spl_review_go_hold "$@" "$rc" "$why; $(_spl_review_go_note_wait) from role seat 1 of $b (<x>-001@$b) within $wait min"
    return "$rc"
  fi
  case "$rc" in
    3) [[ -n "$VN_AUTHOR" ]] || { _spl_review_go_hold "$@" 3 "$why; the review-verified note of $VN_FROM names no author=<id>@<box>"; return 3; } ;;
    7) [[ "$VN_BRIEF" == ok ]] || { _spl_review_go_hold "$@" 7 "$why; the review-verified note of $VN_FROM carries $VN_BRIEF author brief (author-brief=$VN_HASH)"; return 7; } ;;
    6) [[ "$VN_LINE" == ok ]] || { _spl_review_go_hold "$@" 8 "review line check failed on box $b (line=$VN_LINE, review-verified by $VN_FROM)"; return 8; } ;;
  esac
  do_log "INFO msg $mid: check rc $rc done on box $b (review-verified by $VN_FROM)" >&2
}

# _spl_review_go_age <ts>: whole minutes from the UTC ts to now
# (REVIEW_GO_NOW pins it); a large number when the ts is `-` or unreadable,
# so nothing waits on a message of unknown age.
_spl_review_go_age() {
  local now t
  now="$(date -u -d "${REVIEW_GO_NOW:-now}" +%s)"
  t="$(date -u -d "$1" +%s 2>/dev/null)" || { echo 99999; return 0; }
  echo $(( (now - t) / 60 ))
}

# _spl_review_go_vnote <holder> <msg> <sha> <box B> <task> [line]: the newest
# `review-verified: <msg> <sha> line=ok|rc<n> author-brief=<sha256|none>
# [author=<id>@<box>] [branch=<branch>] [task=<task>]` note (result or note
# kind) in the inbox / archive of any dispatch seat (_spl_review_go_vseats:
# the verifier sent it to the holder of that moment, and the lease moves
# between the seats, SPL-8919), newer than REVIEW_GO_MAX_AGE, whose
# spool `from` is role seat 1 of B, `[acgmq]-001@B`: never a box named in the
# text, never another agent of B (spec 206 F2 target 2); and for the review
# message's own task: its task= field (or, without one, its spool task_id)
# matches the review task across spool-fleet-relay.sh's uuid5("spool-task:" +
# name) mapping on either side (or, without task=, literal review-verify or
# its relayed uuid5 c0214d07-fc22-5ff7-bf61-571ddd64586a). A note that names
# another msg counts too when its second line, `review-line-sha256: <sha256>`,
# is the hash of this message's own review line [line] (SPL-9193: a reviewer
# sends one verdict to several seats, one msg_id each, and the verifier notes
# one copy): the same bytes, so the same reviewer, sha, verdict, ran: and log:,
# and the note's line= result stands as it is. A copy whose line differs is
# not covered; a note for this very msg goes before any copy's. Sets VN_FROM,
# VN_LINE, VN_HASH, VN_AUTHOR, VN_BRANCH and VN_BRIEF: ok (the text after the
# note's `--- author brief (sha256 ...) ---` line hashes to author-brief=, with
# up to 3 newlines that the sender's $(cat) cut: written to VN_FILE), none, or
# mismatch. rc 1 when there is no such note.
_spl_review_go_vnote() {
  local out kinds
  VN_FROM="" VN_LINE="" VN_HASH="" VN_AUTHOR="" VN_BRANCH="" VN_BRIEF=""
  kinds="$( { [[ -n "${SPOOL_NOTE_KINDS:-}" ]] && declare -F spool_kind_in >/dev/null; } ||
    source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1; echo "${SPOOL_NOTE_KINDS:-note}")"
  out="$(python3 - "$SPOOL_ROOT" "$2" "$3" "$4" "${VN_FILE:-/dev/null}" "${REVIEW_GO_MAX_AGE:-60}" "${REVIEW_GO_NOW:-}" "result|$kinds" "${5:-}" "$(_spl_review_go_vseats "$1")" "${6:-}" <<'EOF_PY'
import datetime as dt, hashlib, json, os, re, sys, uuid
root, mid, sha, box, outf, mins, now = sys.argv[1:8]
kinds, task, seats = set(sys.argv[8].split("|")), sys.argv[9], sys.argv[10].split()
same_line = "review-line-sha256: " + hashlib.sha256(os.fsencode(sys.argv[11])).hexdigest() if sys.argv[11] else None
UUID_RE = re.compile(r"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}", re.I)
def relay_uuid(t):
    return t.lower() if UUID_RE.fullmatch(t) else str(uuid.uuid5(uuid.NAMESPACE_URL, "spool-task:" + t))
rv_uuid = relay_uuid("review-verify")
task_u = relay_uuid(task) if task else ""
now = dt.datetime.strptime(now, "%Y-%m-%dT%H:%M:%SZ") if now else dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)
cut = (now - dt.timedelta(minutes=int(mins))).strftime("%Y%m%dT%H%M%SZ")
FROM = re.compile(r"[acgmq]-001@" + re.escape(box))
HDR = re.compile(r"review-verified: (\S+) ([0-9a-f]{40}) line=(ok|rc[0-9]+) author-brief=([0-9a-f]{64}|none)((?: (?:author|branch|task)=\S+)*)")
best = None
for sub in [os.path.join(seat, x) for seat in seats for x in ("inbox", "archive")]:
    d = os.path.join(root, sub)
    try:
        names = [n for n in os.listdir(d) if n.endswith(".json") and n[:16] >= cut]
    except OSError:
        continue
    for n in names:
        try:
            with open(os.path.join(d, n)) as fh:
                m = json.load(fh)
        except (OSError, ValueError):
            continue
        if not isinstance(m, dict) or m.get("kind") not in kinds or not FROM.fullmatch(str(m.get("from", ""))):
            continue
        body = str(m.get("body", ""))
        h = HDR.fullmatch(body.split("\n", 1)[0].strip())
        ft = dict(t.split("=", 1) for t in h.group(5).split()).get("task") if h else None
        mt = str(m.get("task_id", ""))
        if not h or not task or (relay_uuid(ft) != task_u if ft is not None else mt not in ("review-verify", rv_uuid) and relay_uuid(mt) != task_u):
            continue
        own = h.group(1) == mid
        copy = same_line is not None and body.split("\n", 2)[1:2] == [same_line]
        rank = (own, str(m.get("ts", "")))
        if (own or copy) and h.group(2) == sha and (best is None or rank > best[0]):
            best = (rank, str(m.get("from")), h, body)
if best is None:
    sys.exit(1)
_, frm, h, body = best
opt = dict(t.split("=", 1) for t in h.group(5).split())
author = opt.get("author", "") if re.fullmatch(r"[acgmq]-[0-9]{3,}@[A-Za-z0-9._-]+", opt.get("author", "")) else ""
branch = opt.get("branch", "") if re.fullmatch(r"[A-Za-z0-9._/-]+", opt.get("branch", "")) else ""
state, hsh = "none", h.group(4)
if hsh != "none":
    state = "mismatch"
    parts = re.split(r"\n--- author brief \(sha256 [0-9a-f]{64}\) ---\n", body, maxsplit=1)
    for k in range(4) if len(parts) == 2 else ():
        text = parts[1] + "\n" * k
        if hashlib.sha256(text.encode()).hexdigest() == hsh:
            with open(outf, "w") as fh:
                fh.write(text)
            state = "ok"
            break
print("\037".join((frm, h.group(3), hsh, author, branch, state)))
EOF_PY
)" || return 1
  IFS=$'\037' read -r VN_FROM VN_LINE VN_HASH VN_AUTHOR VN_BRANCH VN_BRIEF <<<"$out"
}

# _spl_review_go_vseats <holder>: the dispatch seats of this box, the spool ids
# whose inbox / archive may hold a review line (SPL-9349), a review-verified
# note (SPL-8919) or an owner go: the holder, LEASE_MASTER and
# LEASE_FAILOVER (env or lease.conf), and every role seat 2 or 3 of any vendor
# with a spool dir here (a seat switched vendor in place, SPL-2544); one per
# line, each once, the holder first. Never another agent's spool.
_spl_review_go_vseats() {
  local s d
  {
    printf '%s\n' "$1" "${LEASE_MASTER:-}" "${LEASE_FAILOVER:-}"
    for d in "$SPOOL_ROOT"/[acgmq]-00[23]; do [[ -d "$d" ]] && printf '%s\n' "${d##*/}"; done
  } | while IFS= read -r s; do if [[ "$s" =~ ^[A-Za-z0-9_-]+$ ]]; then echo "$s"; fi; done | awk '!seen[$0]++'
}

# _spl_review_go_one <holder> <msg> <task> <line> <log> <dry> <from>: every
# check of one review message (<from>: its sender, <id> or <id>@<box>); GO and
# the PASS record on success, else the hold note and the refusal line.
# Returns the check's exit code (see the header). The msg id is `mid`, never
# `msg`: do_log writes the global msg, which a local msg here would take (b27-01).
_spl_review_go_one() {
  local holder="$1" mid="$2" task="$3" line="$4" log="$5" dry="$6" from="${7:-}" mts="${8:--}" rx why rc here mbox
  local rid rbox rven verdict sha author="" abox="" branch="" rtask="" brief="" abrief where="" fails xh=""
  [[ "$line" == "docs-only: "* ]] && { _spl_review_go_docs "$@"; return; }
  [[ "$line" == "revert: "* ]] && { _spl_review_go_revert "$@"; return; }
  set -- "${@:1:6}"
  here="$(_spl_review_go_here)" mbox="${from##*@}"
  [[ "$from" == *@* ]] || mbox="$here"
  rx='^review: ([acgmq]-[0-9]{3,})@([A-Za-z0-9._-]+) ([a-z]+) ([A-Z]+) ([0-9a-f]{40}) '
  [[ "$line" =~ $rx ]] || { _spl_review_go_hold "$@" 1 "not an R7 line with a 40-hex sha"; return 1; }
  rid="${BASH_REMATCH[1]}" rbox="${BASH_REMATCH[2]}" rven="${BASH_REMATCH[3]}" verdict="${BASH_REMATCH[4]}" sha="${BASH_REMATCH[5]}"
  _spl_review_go_failed "$line" "$verdict" "$5" "$6" "$mid" "$task" "$rid@$rbox" "$sha" "$mts" || return 1
  [[ "$verdict" == PASS ]] || ! _spl_review_go_placed "$rid" "$mbox" "$sha" "$task" "$here" || spl_lane_phase_set "$author" build "$abox" "$6"
  [[ "$verdict" == PASS ]] || { _spl_review_go_hold "$@" 1 "REVIEW $verdict from $rid@$rbox for ${sha:0:12}$(_spl_review_go_postland '[^ ]+' "$sha" "$log" &&
    echo '; it landed docs-only before its R7 (POSTLAND): revert it and place a fix lane')"; return 1; }
  ! _spl_review_go_read_fail "$line" || { _spl_review_go_hold "$@" 1 "PASS header but its read: says FAIL from $rid@$rbox for ${sha:0:12}"; return 1; }
  why="$(_spl_review_go_open_w "$line")" &&
    { _spl_review_go_hold "$@" 13 "PASS from $rid@$rbox for ${sha:0:12} names open blocking finding(s) in read: ($why), not marked closed or folded"; return 13; }
  _spl_review_go_placed "$rid" "$mbox" "$sha" "$task" "$here" || {
    author="$(_spl_review_go_pass_author "$rid" "$sha" "$log")" && { _spl_review_go_dedup "$mid" "$log" "$dry" "$author" "$sha"; return 11; }
    _spl_review_go_xbox 3 "$mbox" "$why" "$@" || return $?
    author="${VN_AUTHOR%@*}" abox="${VN_AUTHOR#*@}" branch="$VN_BRANCH" rtask="" brief="" xh="$VN_HASH"
  }
  _spl_review_go_seen_pass "$author" "$sha" "$log" && ! _spl_review_go_own_fail "$log" "$sha" "$rid@$rbox" && { _spl_review_go_dedup "$mid" "$log" "$dry" "$author" "$sha"; return 11; }
  [[ "${author%%-*}" != "${rid%%-*}" ]] || _spl_review_go_fallthrough "$rid@$rbox" "$author" ||
    { _spl_review_go_hold "$@" 2 "reviewer $rid ($rven) shares the vendor of author $author"; return 2; }
  # An N<n> note never holds (only an open W<n> is rc 13, above): each open
  # one goes to the cleanup queue, the GO goes on (spec 208 Part 5, SPL-8345).
  declare -F spl_n_notes_enqueue >/dev/null || source "$PROJ_PATH/src/bash/run/spl-n-notes-queue.func.sh"
  spl_n_notes_enqueue "$line" "$task" "$rid@$rbox" "$sha" "$6"
  abrief="$(_spl_review_go_abrief "$author" "${brief:-/dev/null}" "$abox" "$branch" "$sha")"; rc=$?
  if (( rc != 0 )); then
    why="author $author has no brief on this box $here (author box ${abox:-not named}), and the $abrief: not verified"
    (( rc == 2 )) || why="author $author has no brief on this box $here (author box ${abox:-not named}; not $SPOOL_ROOT/$author/lifetime/brief.md, an Author brief: or Author's brief: line in ${brief:-the review-verified note} or the lane map): not verified"
    abrief="$(_spl_review_go_xbox_abrief "$author" "$abox" "$rid" "$mbox" "$sha" "$task" "$xh")" ||
      { _spl_review_go_xbox 7 "$abox" "$why" "$@" || return $?; abrief="$VN_FILE"; }
  fi
  why="$(_spl_review_go_owner_go "$abrief" "$holder")" ||
    { _spl_review_go_hold "$@" 4 "task touches owner-go scope: $why"; return 4; }
  why="$(REVIEW_LINE="$line" REVIEW_LINE_REPO="${REVIEW_GO_REPO:-}" do_spl_review_line_check 2>&1)"; rc=$?
  if (( rc == 2 )); then
    _spl_review_go_xbox 6 "$rbox" "the reviewer's log is on box $rbox: run the check there (never fetched)" "$@" || return $?
    why="" rc=0
  fi
  (( rc == 0 )) || { _spl_review_go_hold "$@" 8 "review line check failed (rc $rc): $(tail -n2 <<<"$why" | paste -sd' ')"; return 8; }
  if [[ "$why" != *"DOCS-ONLY "* ]]; then
    why="$(_spl_review_go_c4_missing "$abrief" "$line" "$brief")" ||
      { _spl_review_go_hold "$@" 12 "review ran:/read: misses brief-named test(s) (C4): $why"; return 12; }
  fi
  why="$(_spl_review_go_tip "$branch")"
  _spl_review_go_landed_tip "$author" "$sha" "$log" && why="$sha" where="is on origin/master (a docs-only land, its LANDED row)"
  if [[ "$why" != "$sha" ]]; then
    where="$(_spl_review_go_elsewhere "$branch" "$sha" "$author" "$why")" ||
      { _spl_review_go_hold "$@" 5 "branch '${branch:-none}' on origin is ${why:-missing}, not the reviewed ${sha:0:12}: re-review${where:+ ($where)}"; return 5; }
    do_log "INFO msg $mid: the reviewed ${sha:0:12} $where" >&2
  fi
  _spl_review_go_verified "$log" "$dry" "$mid" "$task" "$rid@$rbox" "$sha" "$mts" "$author" || return $?
  local own_slug p_brief
  _spl_review_go_other_seats "$holder" "$mid" "$task" "$line" "$log" "$dry"
  [[ -z "$why" ]] || { _spl_review_go_wait "$@" "$author" "$rid" "$sha" "$own_slug" "$why"; return 10; }
  _spl_review_go_postland "$author" "$sha" "$log" && { _spl_review_go_postland_pass "$mid" "$task" "$author" "$rid" "$sha" "$log" "$dry"; return 0; }
  _spl_review_go_owner_ok "$sha" "$branch" "$abrief" "$author" "$@" || return 19
  _spl_review_go_send "$holder" "$mid" "$task" "$author" "$abox" "$rid" "$sha" "$log" "$dry" "${rtask:-$task}" "$where" || return $?
  declare -F spl_review_go_lander >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-go-lander.func.sh"
  spl_review_go_lander "$holder" "$mid" "${rtask:-$task}" "$author" "$abox" "$rid" "$sha" "$branch" "$abrief" "$log" "$dry" "$p_brief"
}

# _spl_review_go_fetch <sha> <branch>: origin master as it is now, so the
# reviewed change is no more than its own commits (a stale origin/master
# counts what landed since as part of it). Fetched once per run (RG_MASTER,
# do_spl_review_go), together with the branch when the sha is not here.
# RG_WHY: empty, else why the tier cannot be read.
_spl_review_go_fetch() {
  local repo err rc=0; local -a refs=("+refs/heads/master:refs/remotes/origin/master")
  repo="$(_spl_review_go_repo)" RG_WHY=""
  if ! git -C "$repo" cat-file -e "$1^{commit}" 2>/dev/null; then refs+=("$2")
  elif [[ -n "${RG_MASTER:-}" ]]; then [[ "$RG_MASTER" == ok ]] || RG_WHY="$RG_MASTER"; return 0; fi
  err="$(timeout 120 git -C "$repo" fetch --quiet origin "${refs[@]}" 2>&1)" || rc=$?
  if (( rc == 0 )); then RG_MASTER=ok; return 0; fi
  # the last line git said, less a credential in the remote's url
  err="$(sed -n '$p' <<<"$err" | sed -E 's,//[^/@ ]*@,//,g')"
  RG_WHY="the fetch of origin master${refs[1]:+ and $2} failed (rc $rc)${err:+: $err}"
  (( ${#refs[@]} > 1 )) || RG_MASTER="$RG_WHY"
}

# _spl_review_go_tier <sha>: after _spl_review_go_fetch, the risk tier of the
# reviewed change (high, medium or low; spec 208 section 3.3,
# spl-risk-tier.func.sh), else `unread: <why>`: the fetch failed, or the
# commit, its diff or the path table (no yq) cannot be read. That is no tier.
_spl_review_go_tier() {
  local repo files out
  [[ -z "${RG_WHY:-}" ]] || { echo "unread: $RG_WHY"; return 0; }
  repo="$(_spl_review_go_repo)"
  declare -F spl_risk_tier >/dev/null || source "$PROJ_PATH/src/bash/run/spl-risk-tier.func.sh"
  files="$(spl_risk_files "$repo" "$1")" || { echo "unread: the commit or its diff from origin/master cannot be read"; return 0; }
  out="$(spl_risk_tier <<<"$files" 2>&1 | sed -n '$p')"
  case "$out" in
    high | medium | low) echo "$out" ;;
    *) echo "unread: $(sed -E 's/\x1b\[[0-9;]*m//g; s/^.*risk tiers: //' <<<"${out:-the path table gave no tier}")" ;;
  esac
}

# _spl_review_go_unfenced <file>: its lines outside code fences (``` or ~~~;
# a fence ends at one of its own kind, at least as long; an open one runs on)
_spl_review_go_unfenced() {
  awk '{ t = $0; sub(/^ */, "", t); c = substr(t, 1, 1); n = 0
      if (c == "`" || c == "~") while (substr(t, n + 1, 1) == c) n++ }
    !len && n >= 3 { len = n; ch = c; next }
    len { if (c == ch && n >= len && substr(t, n + 1) ~ /^[ \t\r]*$/) len = 0; next }
    { print }' "$1" 2>/dev/null
}

# _spl_review_go_signed <sha> <author brief> <holder> <task>: 0, the message
# id on stdout, when the owner signed the change off: REVIEW_GO_SIGNOFF, else
# an `Owner-go:` line of the author brief outside a fence, is the id of a
# HUM-<n> message on this box about this change (_spl_review_go_human_msg).
# Else 1 and why not.
_spl_review_go_signed() {
  local text ids id rc why="has no sign-off of the owner"
  text="$(_spl_review_go_unfenced "$2")"
  ids="${REVIEW_GO_SIGNOFF:-$(sed -n 's/^Owner-go:[[:space:]]*\([0-9a-f-]\{8,36\}\)[[:space:]]*$/\1/p' <<<"$text")}"
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    rc=0; _spl_review_go_human_msg "$id" "$3" "$1" "$4" "$text" || rc=$?
    case "$rc" in
      0) echo "$id"; return 0 ;;
      2) why="its sign-off $id is an owner message of another task that names neither this change's issue key nor its sha" ;;
      *) why="its sign-off $id is no HUM-<n> message on this box" ;;
    esac
  done <<<"$ids"
  echo "$why"
  return 1
}

# _spl_review_go_availability <author brief>: 0, the rest of the line on
# stdout, when the brief says outside a code fence `Availability-Risk: serious
# (<why>)`; a line with no why counts too. Else 1.
_spl_review_go_availability() {
  _spl_review_go_unfenced "$1" | tr -d '\r' | awk '
    match($0, /^Availability-Risk:[ \t]*serious([^A-Za-z]|$)/) && !f { sub(/^Availability-Risk:[ \t]*/, ""); print; f = 1 }
    END { exit !f }'
}

# _spl_review_go_owner_ok <sha> <branch> <author brief> <author> <holder>
# <msg> <task> <line> <log> <dry>: 0 when the GO needs no sign-off of the
# owner or has it (_spl_review_go_signed). It needs one only when the author
# brief says availability is at serious risk (_spl_review_go_availability;
# owner HUM-10, form c3e0da16, msg 27d4deff: "No. Ask me only when
# availability is at serious risk."). The risk tier is logged, no more. Else
# the hold (rc 19): one line that tells the holder to ask him; nobody else is
# asked. The holder is told once per change (author and sha), whatever number
# of seats passed it.
_spl_review_go_owner_ok() {
  local sha="$1" author="$4" mid="$6" log="$9" dry="${10}" risk why head
  _spl_review_go_fetch "$1" "$2"
  do_log "INFO msg $mid: ${sha:0:12} is risk tier $(_spl_review_go_tier "$1")" >&2
  risk="$(_spl_review_go_availability "$3")" || return 0
  if why="$(_spl_review_go_signed "$sha" "$3" "$5" "$7")"; then
    do_log "INFO msg $mid: the owner signed off ${sha:0:12}, msg $why" >&2; return 0
  fi
  shift 4
  head="$author ${sha:0:12} says Availability-Risk: $risk"
  why="$head and $why: ask the owner, then run DRY_RUN=0 REVIEW_GO_MSG=<the file of msg $mid> REVIEW_GO_SIGNOFF=<his msg id> ./run -a do_spl_review_go"
  if [[ "$dry" == 0 ]] && grep -qF " why=$head" "$log" 2>/dev/null; then
    # a held message is logged (final), never told a second time
    grep -qF " why=$head" <<<"$(grep -F " review-go $mid action=refused rc=19 " "$log")" ||
      printf '%s review-go %s action=refused rc=19 task=%s holder=%s note_rc=- why=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$3" "$1" "$why" >>"$log"
    do_log "INFO msg $mid: still held (rc 19), the holder was told before: $why"; return 1
  fi
  _spl_review_go_hold "$@" 19 "$why"
  return 1
}

# _spl_review_go_other_seats <holder> <msg> <task> <line> <log> <dry>: check
# [10] of a review message and of a GO by hand (SPL-9514): why the GO waits
# for, or is refused by, another review seat, into the caller's why (empty:
# nothing waits). Reads the caller's rid, mbox, author, sha and brief; sets
# its own_slug, p_brief and fails.
_spl_review_go_other_seats() {
  own_slug="$(_spl_review_go_slug "$rid" "$brief" "$mbox" "$author" "$sha" "$3")"
  p_brief="$(_spl_review_go_pair_brief "$brief" "$own_slug")"
  why="$(_spl_review_go_siblings "$rid" "$brief" "$author" "$sha" "$5" "$1" "$mbox" "$3" "$own_slug")"
  fails="$(_spl_review_go_pair_fail "$1" "$rid" "$p_brief" "$sha")"
  [[ -z "$fails" ]] || why="${why:+$why; }FAIL from $fails on this sha: a FAIL from either seat of a two-seat review sends it back (SPL-8408)"
  fails="$(_spl_review_go_pair_missing "$rid" "$p_brief" "$author" "$sha" "$5")"
  [[ -z "$fails" ]] || why="${why:+$why; }$fails"
  fails="$(_spl_review_go_e2e_half "$2" "$4" "$author" "$sha" "$5" "$6")"
  [[ -z "$fails" ]] || why="${why:+$why; }$fails"
}

# _spl_review_go_docs <holder> <msg> <task> <line> <log> <dry> <from>: a
# docs-only land request (rounds-rulebook 2.7.3, SPL-6924), sent by its
# author: `docs-only: <author>@<box> <40-hex sha> review/<slug>`. GO without
# a PASS when the author brief is here [7] and names no owner-go keyword [4],
# the sha is a commit here [16], its change set touches only regular `*.md`
# files [13] (the review
# line check's own test, _spl_review_line_docs_only, then
# _spl_review_go_docs_paths), every commit subject in it is `docs(<area>,
# SPL-<n>)` [15] (_spl_review_go_docs_subject), it signs no spec or plan [14]
# (_spl_review_go_signoff) and the branch is still the sha [5].
# Then the POSTLAND row (its R7 due within 1 h, n=<commits of the change
# set>); _spl_review_go_landed tells the holder to place the seat once they
# are on master. Any code path keeps the PASS-before-land path. Review
# depth `short` (_spl_review_go_depth_on, SPL-8334): an author brief on
# another box is read from that box's review-verified note, as [7] of an R7
# line (_spl_review_go_xbox); `full` holds it here as before.
_spl_review_go_docs() {
  local mid="$2" log="$5" dry="$6" mts="${8:--}" here rx author abox sha branch abrief why rc repo k
  here="$(_spl_review_go_here)"
  set -- "${@:1:6}"
  rx='^docs-only: ([acgmq]-[0-9]{3,})@([A-Za-z0-9._-]+) ([0-9a-f]{40}) (review/[A-Za-z0-9._/-]+)$'
  [[ "$4" =~ $rx ]] || { _spl_review_go_hold "$@" 1 "not a docs-only line (docs-only: <id>@<box> <40-hex sha> review/<slug>)"; return 1; }
  author="${BASH_REMATCH[1]}" abox="${BASH_REMATCH[2]}" sha="${BASH_REMATCH[3]}" branch="${BASH_REMATCH[4]}"
  _spl_review_go_postland "$author" "$sha" "$log" && { _spl_review_go_dedup "$mid" "$log" "$dry" "$author" "$sha"; return 11; }
  abrief="$(_spl_review_go_abrief "$author" /dev/null "$abox" "$branch" "$sha")"; rc=$?
  if (( rc != 0 )); then
    why="docs-only author $author@$abox has no brief on this box tied to $branch or ${sha:0:12}${abrief:+ ($abrief)}: not verified"
    _spl_review_go_depth_on || { _spl_review_go_hold "$@" 7 "$why"; return 7; }
    _spl_review_go_xbox 7 "$abox" "$why" "$@" || return $?
    abrief="$VN_FILE"
  fi
  why="$(_spl_review_go_owner_go "$abrief" "$1")" || { _spl_review_go_hold "$@" 4 "task touches owner-go scope: $why"; return 4; }
  repo="$(_spl_review_go_repo)"
  git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null || timeout 120 git -C "$repo" fetch --quiet origin "$branch" >/dev/null 2>&1
  git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null ||
    { _spl_review_go_hold "$@" 16 "${sha:0:12} is no commit here (not fetched from $branch): resend once it is pushed"; return 16; }
  REVIEW_LINE_REPO="$repo" _spl_review_line_docs_only " PASS $sha " >/dev/null 2>&1 ||
    { _spl_review_go_hold "$@" 13 "${sha:0:12} has a change set that touches a path outside *.md and csi-spl-doc/: it needs its R7 PASS before the land"; return 13; }
  why="$(_spl_review_go_docs_paths "$repo" "$sha")" ||
    { _spl_review_go_hold "$@" 13 "${sha:0:12} touches $why, not a regular *.md file: it needs its R7 PASS before the land"; return 13; }
  why="$(_spl_review_go_docs_subject "$repo" "$sha")" ||
    { _spl_review_go_hold "$@" 15 "${sha:0:12} has a commit subject that is no docs(<area>, SPL-<n>): $why: it needs its R7 PASS before the land"; return 15; }
  why="$(_spl_review_go_signoff "$repo" "$sha")" && { _spl_review_go_hold "$@" 14 "${sha:0:12} is a sign-off ($why): it needs its R7 PASS before the land"; return 14; }
  why="$(_spl_review_go_tip "$branch")"
  [[ "$why" == "$sha" ]] || { _spl_review_go_hold "$@" 5 "branch '$branch' on origin is ${why:-missing}, not the docs-only ${sha:0:12}"; return 5; }
  k="$(git -C "$repo" rev-list --no-merges --count "$(_spl_review_line_base "$repo" "$sha" 2>/dev/null)..$sha" 2>/dev/null)"
  _spl_review_go_postland_send "$1" "$mid" "$3" "$author" "$abox" "$sha" "${k:-1}" "$log" "$dry"
}

# _spl_review_go_docs_paths <repo> <sha>: rc 0 when every path of the sha's
# change set (_spl_review_line_base..sha, no renames) is a regular `*.md` file
# on both sides; a `.sh` under csi-spl-doc/, a symlink or a gitlink is not
# (R7 c-032 W1, N5). Else the first such path on stdout, rc 1.
_spl_review_go_docs_paths() {
  local base raw
  base="$(_spl_review_line_base "$1" "$2" 2>/dev/null)"
  raw="$(git -C "$1" diff --no-renames --raw "$base" "$2" 2>/dev/null)"
  [[ -n "$raw" ]] || { echo "no readable change set"; return 1; }
  awk -F'\t' '{split($1, m, " "); sub(/^:/, "", m[1])}
    $2 !~ /\.md$/ || m[1] ~ /^1[26]0000$/ || m[2] ~ /^1[26]0000$/ {print $2 " (mode " m[1] " -> " m[2] ")"; f = 1; exit}
    END {exit f}' <<<"$raw"
}

# _spl_review_go_docs_subject <repo> <sha>: rc 0 when every commit subject of
# the sha's change set is `docs(<area>, SPL-<n>): ...`, an area before the key
# (rounds-rulebook 2.7.3; R7 c-032 W2, N2: `docs(SPL-1): ` names none). Else
# the first other subject on stdout, rc 1.
_spl_review_go_docs_subject() {
  local base s
  base="$(_spl_review_line_base "$1" "$2" 2>/dev/null)"
  s="$(git -C "$1" log --format=%s "$base..$2" 2>/dev/null)"
  [[ -n "$s" ]] || { echo "no commit read"; return 1; }
  awk '!/^docs\([A-Za-z0-9][^,)]*, SPL-[0-9]+[^)]*\): / || /^docs\(SPL-[0-9]/ {print; f = 1; exit} END {exit f}' <<<"$s"
}

# _spl_review_go_signoff <repo> <sha>: 0, the reason on stdout, when the
# sha's change set (_spl_review_line_base..sha) signs a spec or plan: a commit
# subject names v<N>.0 (v1.0 .. v9.0, not v1.0.2 or v10.0.3) or sign / signs /
# signed / sign-off, or the diff adds more sign-off lines than it removes (a
# Status line rewritten with its old word in it is no sign-off). A sign-off
# line names v<N>.0, or has a Status label (at the line start after + - >
# * |, or after a sentence's `. `) whose value, up to the first `**` or
# `. `, says signed, accepted, approved, decided or adopted, not after `not`
# (`not built, not signed` is none): the forms the spec folders use
# (SPL-6947, `git grep -hiE '^\**(status|version)' origin/master --
# 'csi-spl-doc/specs/*/spec.md'`: v1.0 17, signed 14, decided 12, accepted 5,
# approved 2, adopted 1; R7 c-134 N1, N2). A sign-off in parentheses counts
# (spec 118 `v1.1 (...; signed, ...)`, R7 c-134 round 3 W1); a false refusal
# is the safe side. `[.]`, not `\.`: awk -v may unescape it. Else rc 1.
_spl_review_go_signoff() {
  local base s n v='(^|[^0-9a-z.])v[1-9][.]0([^0-9.]|[.][^0-9]|[.]?$)'
  base="$(_spl_review_line_base "$1" "$2" 2>/dev/null)"
  s="$(git -C "$1" log --format=%s "$base..$2" 2>/dev/null | awk -v v="$v" 'tolower($0) ~ v || tolower($0) ~ /(^|[^a-z0-9.])sign(s|ed|-off|off)?([^a-z]|$)/ {print; exit}')"
  [[ -n "$s" ]] && { echo "a commit subject signs: $s"; return 0; }
  n="$(git -C "$1" diff --no-renames "$base" "$2" 2>/dev/null | awk -v v="$v" '/^(\+\+\+|---) / || !/^[-+]/ {next}
    {l = tolower($0); hit = l ~ v}
    !hit && match(l, /(^[-+][-> *_|]*|\. )[*_]*status[*_]*:/) {
      x = substr(l, RSTART + RLENGTH); sub(/^[ *_]+/, "", x)
      if (match(x, /\*\*|\. /)) x = substr(x, 1, RSTART - 1)
      gsub(/(^|[^a-z])not( [a-z]+)? (signed|accepted|approved|decided|adopted)/, "", x)
      hit = x ~ /(^|[^a-z])(signed|accepted|approved|decided|adopted)([^a-z]|$)/}
    hit {if (/^\+/) n++; else n--} END {print n + 0}')"
  (( n > 0 )) && { echo "its diff adds $n sign-off line(s) (v<N>.0, a signed / accepted / approved / decided / adopted Status)"; return 0; }
  return 1
}

# _spl_review_go_revert <holder> <msg> <task> <line> <log> <dry> <from>: a
# revert land request (spec 206 F5 target 2, row R08, SPL-8186), sent by its
# author: `revert: <author>@<box> <40-hex sha> revert/<x> <last green>..<range
# end>`. GO without a PASS, as the docs-only path, when the author brief is
# here [7] and names no owner-go keyword [4], the sha is a commit here [16],
# it is a pure inverse of the range [17] (_spl_review_go_revert_pure), the
# range is no owner's [18] / [4] (_spl_review_go_revert_scope) and the branch
# is still the sha [5]. Then the POSTLAND row, n=1; its post-land R7 follows
# as for docs-only. Not pure: held, the normal R7 path.
_spl_review_go_revert() {
  local mid="$2" log="$5" dry="$6" rx author abox sha branch base end abrief why rc repo
  set -- "${@:1:6}"
  rx='^revert: ([acgmq]-[0-9]{3,})@([A-Za-z0-9._-]+) ([0-9a-f]{40}) (revert/[A-Za-z0-9._/-]+) ([0-9a-f]{7,40})\.\.([0-9a-f]{7,40})$'
  [[ "$4" =~ $rx ]] || { _spl_review_go_hold "$@" 1 "not a revert line (revert: <id>@<box> <40-hex sha> revert/<x> <last green>..<range end>)"; return 1; }
  author="${BASH_REMATCH[1]}" abox="${BASH_REMATCH[2]}" sha="${BASH_REMATCH[3]}" branch="${BASH_REMATCH[4]}" base="${BASH_REMATCH[5]}" end="${BASH_REMATCH[6]}"
  _spl_review_go_postland "$author" "$sha" "$log" && { _spl_review_go_dedup "$mid" "$log" "$dry" "$author" "$sha"; return 11; }
  abrief="$(_spl_review_go_abrief "$author" /dev/null "$abox" "$branch" "$sha")"; rc=$?
  (( rc == 0 )) || { _spl_review_go_hold "$@" 7 "revert author $author@$abox has no brief on this box tied to $branch or ${sha:0:12}${abrief:+ ($abrief)}: not verified"; return 7; }
  why="$(_spl_review_go_owner_go "$abrief" "$1")" || { _spl_review_go_hold "$@" 4 "task touches owner-go scope: $why"; return 4; }
  repo="$(_spl_review_go_repo)"
  git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null || timeout 120 git -C "$repo" fetch --quiet origin "$branch" >/dev/null 2>&1
  git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null ||
    { _spl_review_go_hold "$@" 16 "${sha:0:12} is no commit here (not fetched from $branch): resend once it is pushed"; return 16; }
  why="$(_spl_review_go_revert_pure "$repo" "$sha" "$base" "$end" "$(_spl_review_line_master "$repo" 2>/dev/null)")" ||
    { _spl_review_go_hold "$@" 17 "${sha:0:12} is not a pure inverse: $why: it needs its R7 PASS before the land"; return 17; }
  read -r base end <<<"$why"
  why="$(_spl_review_go_revert_scope "$repo" "$base" "$end" "$1")"; rc=$?
  (( rc == 0 )) || { _spl_review_go_hold "$@" "$rc" "${sha:0:12} reverts ${base:0:12}..${end:0:12}: $why"; return "$rc"; }
  why="$(_spl_review_go_tip "$branch")"
  [[ "$why" == "$sha" ]] || { _spl_review_go_hold "$@" 5 "branch '$branch' on origin is ${why:-missing}, not the revert ${sha:0:12}"; return 5; }
  _spl_review_go_postland_send "$1" "$mid" "$3" "$author" "$abox" "$sha" 1 "$log" "$dry" "revert: a pure inverse of ${base:0:12}..${end:0:12}"
}

# _spl_review_go_revert_pure <repo> <sha> <base> <end> <master tip>: rc 0 and
# `<base> <end>` (full shas) on stdout when <sha> is a pure inverse of the
# range <base>..<end> (spec 206 F5 target 2): the range is on <master tip>
# and linear (no merge, its oldest commit's parent is <base>), its end is
# the head of <master tip> at check time (a later commit on master = the R7
# path), the sha is ONE commit, no merge, whose parent is the range end
# (`rev-list --count <end>..<sha>` is 1, `<sha>^` is <end>, no `<sha>^2`),
# and its tree is the tree of <range start>^. Tree
# equality, not the tip's diff: anything the revert adds or keeps fails, and
# git patch-id has no negation. Else rc 1, the first reason on stdout.
_spl_review_go_revert_pure() {
  local b e s n
  { b="$(git -C "$1" rev-parse -q --verify "$3^{commit}")" && e="$(git -C "$1" rev-parse -q --verify "$4^{commit}")"; } ||
    { echo "the range ${3:0:12}..${4:0:12} is not in this clone"; return 1; }
  git -C "$1" merge-base --is-ancestor "$e" "$5" 2>/dev/null || { echo "the range end ${e:0:12} is not on origin/master"; return 1; }
  [[ "$e" == "$(git -C "$1" rev-parse -q --verify "$5^{commit}")" ]] ||
    { echo "the range end ${e:0:12} is not the head of origin/master (a later commit landed on it)"; return 1; }
  s="$(git -C "$1" rev-list --reverse "$b..$e" | awk 'NR == 1')"
  [[ -n "$s" && "$(git -C "$1" rev-list --count --merges "$b..$e")" == 0 && "$(git -C "$1" rev-parse -q --verify "$s^")" == "$b" ]] ||
    { echo "${3:0:12}..${4:0:12} is no linear range (empty, a merge, or ${3:0:12} is not the parent of its oldest commit)"; return 1; }
  n="$(git -C "$1" rev-list --count "$e..$2")"
  [[ "$n" == 1 ]] || { echo "it is $n commits on the range end ${e:0:12}, not one"; return 1; }
  [[ "$(git -C "$1" rev-parse "$2^")" == "$e" ]] || { echo "its parent is not the range end ${e:0:12}"; return 1; }
  git -C "$1" rev-parse -q --verify "$2^2" >/dev/null && { echo "it is a merge commit, not one commit on the range end ${e:0:12}"; return 1; }
  [[ "$(git -C "$1" rev-parse "$2^{tree}")" == "$(git -C "$1" rev-parse "$s^^{tree}")" ]] ||
    { echo "its tree is not the tree of ${s:0:12}^ (the range's parent): it adds or keeps a change"; return 1; }
  echo "$b $e"
}

# _spl_review_go_revert_scope <repo> <base> <end> <holder>: rc 0 when the
# reverted range is no owner's (spec 206 F5 target 3, S2, S8): it touches no
# csi-spl-rdb/ (a migration is never reverted), csi-spl-cnf/ or terraform
# path, matched case-blind on both sides of a rename (--no-renames: a move
# out of csi-spl-rdb/ still names its source) (else rc 18), and review-go's owner-go classifier finds no keyword in
# its commit messages read without their Owner-go: lines (else rc 4: an
# owner-approved range is the owner's, so a keyword holds whatever that line
# says, as the watcher refuses it). The why on stdout.
_spl_review_go_revert_scope() {
  local p f rc=0
  p="$(git -C "$1" diff --no-renames --name-only "$2" "$3" |
    awk '{l = tolower($0)} l ~ /^(csi-spl-rdb|csi-spl-cnf)\// || l ~ /^csi-spl-iac\/src\/terraform\// || l ~ /\.tf(vars)?$/ {if (!n++) print}')"
  [[ -z "$p" ]] || { echo "the range touches $p (a migration, the cnf or a terraform step): fix forward or ask the owner"; return 18; }
  f="$(mktemp)" || return 4
  git -C "$1" log --format=%B "$2..$3" | grep -v '^Owner-go:' >"$f"
  _spl_review_go_owner_go "$f" "$4" >/dev/null 2>&1 || rc=$?
  rm -f "$f"
  (( rc == 0 )) || { echo "owner-go range: a commit message of it names an owner-go keyword: fix forward or ask the owner"; return 4; }
}

# _spl_review_go_postland_send <holder> <msg> <task> <author> <author box>
# <sha> <commits> <log> <dry> [label]: GO <sha> to the author with no PASS
# (label: docs-only, or the revert path's `revert: ...`), then the
# POSTLAND row (due = now + 1 h, REVIEW_GO_NOW pins the clock; n = the change
# set's commits). The holder is told to place the post-land R7 seat once they
# are on master (_spl_review_go_landed), not now: the seat reviews what landed.
# The send's exit codes as in _spl_review_go_send: 5..7 delivered, 14 held
# once, any other logs nothing.
_spl_review_go_postland_send() {
  local to="$4${5:+@$5}" send="${REVIEW_GO_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" src=0 now due
  local label="${10:-docs-only}"
  now="$(date -u -d "${REVIEW_GO_NOW:-now}" +%s)"
  due="$(date -u -d "@$((now + 3600))" +%Y-%m-%dT%H:%M:%SZ)"
  if [[ "$9" == 1 ]]; then
    echo "PLAN GO $6 to $to on task $3 from $1 (${label%%:*} msg $2, no PASS), then POSTLAND in automation.log, its R7 due by $due"
    return 0
  fi
  SPOOL_ROOT="$SPOOL_ROOT" bash "$send" --from "$1" --to "$to" --kind task --task "$3" \
    --body "GO $6 ($label: it lands before its R7; the post-land R7 is due by $due, a FAIL is a revert)" \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || src=$?
  if (( src == 14 )); then
    _spl_review_go_hold "$1" "$2" "$3" "" "$8" "$9" 9 "author $to is retired on this machine (spool-send rc 14, its quarantine): the GO was not delivered"
    return 9
  fi
  case "$src" in
    5 | 6 | 7) do_log "WARN msg $2: GO to $to delivered but its pane was not rung (spool-send rc $src): recorded as sent, not sent again" ;;
    0) ;;
    *) do_log "WARN msg $2: GO to $to failed (rc $src); the next run tries again"; return 9 ;;
  esac
  printf 'POSTLAND %s %s %s %s %s due=%s n=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$3" "$4" "$6" "$due" "$7" >>"$8"
  do_log "OK msg $2: GO ${6:0:12} sent to $to ${label%%:*} (no PASS); its post-land R7 is due by $due, placed once it is on master"
}

# _spl_review_go_landed <holder> <log> <dry>: every POSTLAND row of the last
# 24 h with no LANDED row (_spl_review_go_landed_pending; one fetch per run,
# only when such a row waits). When each of its commits is on origin/master
# (_spl_review_go_landed_match) the holder is told to place the post-land R7
# seat on those master commits, its R7 line on the newest, by the land time
# + 1 h (rounds-rulebook 2.7.3, SPL-6947: what landed, never the review sha),
# then `LANDED <ts> <msg_id> <task_id> <author_id> <sha> <m1>,<m2>,...`
# (oldest first) is logged. Not matched once its due has passed: the holder
# is told once to place the seat by hand (`UNMATCHED ... <sha> -`; a later
# match still sends the LANDED note; R7 c-134 W1). A row is written only
# after its note went out (rc 0, or 5..7 delivered), so a failed send is
# tried again on the next run (N3). A dry run prints PLAN LANDED / UNMATCHED.
_spl_review_go_landed() {
  local rows repo mid task author sha due k warned got now ndue cache skip
  rows="$(_spl_review_go_landed_pending "$2")"
  [[ -n "$rows" ]] || return 0
  repo="$(_spl_review_go_repo)"
  timeout 120 git -C "$repo" fetch --quiet origin master >/dev/null 2>&1
  now="$(date -u -d "${REVIEW_GO_NOW:-now}" +%s)"
  ndue="$(date -u -d "@$((now + 3600))" +%Y-%m-%dT%H:%M:%SZ)"
  cache="$(mktemp)"
  while read -r mid task author sha due k warned; do
    skip=""
    [[ "$warned" == 1 ]] && skip=" Skip this if you placed that seat by hand after the UNMATCHED note."
    if got="$(_spl_review_go_landed_match "$repo" "$sha" "$k" "$cache")"; then
      _spl_review_go_landed_note "$1" "$2" "$3" LANDED "$mid" "$task" "$author" "$sha" "$got" \
        "landed on master as $got (oldest first). $(_spl_review_go_seat_text "$repo" "$got") on those master commit(s), its R7 line on ${got##*,}, by $ndue; a FAIL is a revert plus a fix lane.$skip"
    elif [[ "$warned" == 0 ]] && (( now > $(date -u -d "${due#due=}" +%s) )); then
      _spl_review_go_landed_note "$1" "$2" "$3" UNMATCHED "$mid" "$task" "$author" "$sha" - \
        "is not found on master by its due ${due#due=} (no commit with its patch-id, or its subject and files, in the newest 500): if it landed (squashed or reworded), place the cross-vendor R7 seat by hand on what landed; else tell the author it is overdue."
    fi
  done <<<"$rows"
  rm -f "$cache"
}

# _spl_review_go_landed_note <holder> <log> <dry> <LANDED|UNMATCHED> <msg>
# <task> <author> <sha> <master shas|-> <text>: the note to the holder, then
# its row; a send that fails (not 0, 5, 6 or 7) writes no row.
_spl_review_go_landed_note() {
  local who="${REVIEW_GO_FROM:-${LEASE_ORCH:-$(spl_role_seat 1)}}" send="${REVIEW_GO_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" src=0
  if [[ "$3" == 1 ]]; then
    echo "PLAN $4 msg $5 ($7 ${8:0:12}) $9: the holder is told it ${10%%.*}"; return 0
  fi
  SPOOL_ROOT="$SPOOL_ROOT" bash "$send" --from "$who" --to "$1" --kind note --task review-go \
    --body "REVIEW-GO POSTLAND $4 (rounds-rulebook 2.7.3, SPL-6924): docs-only msg $5 on task $6: $7's ${8:0:12} ${10}" \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || src=$?
  case "$src" in
    0 | 5 | 6 | 7) ;;
    *) do_log "WARN msg $5: the POSTLAND $4 note to $1 failed (rc $src); the next run tries again"; return 1 ;;
  esac
  printf '%s %s %s %s %s %s %s\n' "$4" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$5" "$6" "$7" "$8" "$9" >>"$2"
  do_log "OK msg $5: docs-only ${8:0:12} $4 ($9); the holder $1 told"
}

# _spl_review_go_landed_pending <log>: `<msg_id> <task_id> <author> <sha>
# due=<ts> <n> <warned 0|1>` per POSTLAND row of the last 24 h (REVIEW_GO_NOW
# pins the clock) that has no LANDED row; a row from before n= counts one
# commit; warned = an UNMATCHED row was written for it.
_spl_review_go_landed_pending() {
  local since
  since="$(date -u -d "@$(($(date -u -d "${REVIEW_GO_NOW:-now}" +%s) - 86400))" +%Y-%m-%dT%H:%M:%SZ)"
  awk -v since="$since" '$1 == "LANDED" {done[$3] = 1; next} $1 == "UNMATCHED" {warn[$3] = 1; next}
    $1 == "POSTLAND" && $2 >= since {k = 1; for (i = 8; i <= NF; i++) if ($i ~ /^n=[0-9]+$/) k = substr($i, 3)
      row[$3] = $3 " " $4 " " $5 " " $6 " " $7 " " k; ord[++m] = $3}
    END {for (i = 1; i <= m; i++) if (!(ord[i] in done) && !(ord[i] in seen)) {seen[ord[i]] = 1; print row[ord[i]] " " (ord[i] in warn ? 1 : 0)}}' "$1" 2>/dev/null
}

# _spl_review_go_depth_on: rc 0 when the review depth of a docs-only
# change is `short` (spec 206 F12, SPL-8334; c-576 msg eaf754b4): the env
# REVIEW_DEPTH_DOCS, else cnf env.box.review_depth.docs_only of
# REVIEW_DEPTH_CNF (default all.env.yaml); any other value or none is
# `full`, today's rule, byte-identical.
_spl_review_go_depth_on() {
  local v="${REVIEW_DEPTH_DOCS:-}"
  [[ -n "$v" ]] || v="$(yq -r '.env.box.review_depth.docs_only // "full"' \
    "${REVIEW_DEPTH_CNF:-${APP_PATH:-}/csi-spl-cnf/csi-spl/all.env.yaml}" 2>/dev/null)"
  [[ "$v" == short ]]
}

# _spl_review_go_seat_text <repo> <m1,m2,...>: the seat the LANDED note asks
# for. Depth short and every path of every landed commit a regular `*.md`
# file on the docs allow-list, never a spec (the 4 docs-only FAILs of 2026-12-10..17
# were all spec designs, c-752 msg a28998dd): a short docs check, the diff
# only, no tests, under 5 min. Anything else, a landed code revert (SPL-8186)
# or an empty or failed read included, gets today's cross-vendor R7 seat (R7
# c-272 W1, N1).
_spl_review_go_seat_text() {
  local c raw
  if _spl_review_go_depth_on && [[ -n "$2" ]]; then
    for c in ${2//,/ }; do
      raw="$(git -C "$1" -c core.quotePath=false diff-tree --no-commit-id --no-renames -r --raw "$c")" &&
        [[ -n "$raw" ]] && _spl_review_go_seat_short_paths <<<"$raw" || { c=""; break; }
    done
    [[ -z "$c" ]] || { echo "Place a SHORT docs check seat (rounds-rulebook 2.7.3, review depth short: of any vendor but the author's, it reads only the diff (git show), runs no test, under 5 min)"; return 0; }
  fi
  echo "Place a cross-vendor R7 seat"
}

# _spl_review_go_seat_short_paths: rc 0 when every `--raw` line on stdin is a
# regular `*.md` file (no symlink or gitlink on either side) on the allow-list:
# under csi-spl-doc/ but not its specs/ or src/, or the repo's or a module's
# own README.md; never one with a tests, fixtures, skills, claude-md or rules
# segment, nor any dot-dir segment (.github, .claude, .specify, .agent,
# .gemini, .codex ...), nor an agent instructions name at any depth, in any
# case and with any dotted infix: agent, agents, claude, gemini, qwen or skill
# (AGENTS.md, Agents.md, AGENT.md, Claude.md, CLAUDE.local.md,
# AGENTS.override.md ...: grok and codex load those too; a test fixture, a
# skill, a spec-kit prompt or an agent instructions file drives code or agents,
# R7 c-835 W1, c-304 W1, c-865 W1, c-882 W1). A path git still quotes starts
# with `"`, so it is not.
_spl_review_go_seat_short_paths() {
  awk -F'\t' '{split($1, m, " "); sub(/^:/, "", m[1])}
    $2 !~ /\.md$/ || m[1] ~ /^1[26]0000$/ || m[2] ~ /^1[26]0000$/ ||
      !($2 ~ /^csi-spl-doc\// && $2 !~ /^csi-spl-doc\/(specs|src)\// || $2 ~ /^([^\/]+\/)?README\.md$/) ||
      $2 ~ /(^|\/)(tests?|fixtures?|skills|claude-md|rules|\.[^\/]+)\// ||
      tolower($2) ~ /(^|\/)(agents?|claude|gemini|qwen|skill)(\.[^\/]*)?\.md$/ {f = 1; exit}
    END {exit f}'
}

# _spl_review_go_landed_match <repo> <sha> <n> [<cache>]: the master shas
# (oldest first, comma-joined) of the n commits up to the sha (no merges,
# first parents: a merged-in master commit is not the lane's; R7 c-134 round
# 3 N3), each matched once
# among the newest 500 origin/master commits: first by the same `git patch-id
# --stable`, then by the same subject and file set (a rebase whose context
# moved, or an empty commit, keeps those; R7 c-134 W1, N6). The list names
# only those commits, never a range that holds other lanes' (N5). The cache
# file holds the master side, read once per run for every pending row (round
# 3 N2). Else rc 1.
_spl_review_go_landed_match() {
  python3 - "$@" <<'EOF_PY'
import json, subprocess, sys
repo, sha, k = sys.argv[1], sys.argv[2], int(sys.argv[3])
cache = sys.argv[4] if len(sys.argv) > 4 else ""
def run(args, data=None):
    return subprocess.run(args, input=data, capture_output=True).stdout
def commits(*rev):
    out = run(["git", "-C", repo, "log", "--no-merges", "--no-renames", "--format=%x01%H%x02%s", "--name-only", *rev]).decode("utf-8", "replace")
    res = []
    for blk in out.split("\x01")[1:]:
        head, _, rest = blk.partition("\n")
        h, _, subj = head.partition("\x02")
        res.append((h, subj, tuple(sorted(l for l in rest.splitlines() if l))))
    return res
def pids(*rev):
    out = run(["git", "patch-id", "--stable"], run(["git", "-C", repo, "log", "-p", "--no-merges", *rev])).decode()
    return {c: p for p, c in (l.split() for l in out.splitlines() if len(l.split()) == 2)}
lane = ("--first-parent", "--max-count=%d" % k, sha)
want, wp = commits(*lane), pids(*lane)
try:
    have, hp = json.load(open(cache))
    have = [(c, s, tuple(f)) for c, s, f in have]
except (OSError, ValueError):
    master = ("--max-count=500", "refs/remotes/origin/master")
    have, hp = commits(*master), pids(*master)
    if cache:
        json.dump([have, hp], open(cache, "w"))
if len(want) != k or not have:
    sys.exit(1)
used, got = set(), {}
for h, _, _ in want:
    m = next((c for c, _, _ in have if c not in used and h in wp and hp.get(c) == wp[h]), None)
    if m:
        used.add(m); got[h] = m
for h, subj, files in want:
    if h in got:
        continue
    m = next((c for c, cs, cf in have if c not in used and cs == subj and cf == files), None)
    if not m:
        sys.exit(1)
    used.add(m); got[h] = m
order = [c for c, _, _ in have]
print(",".join(sorted(got.values(), key=order.index, reverse=True)))
EOF_PY
}

# _spl_review_go_verdicts <log> <since epoch>: per LANDED row (`LANDED <ts>
# <msg_id> <task_id> <author> <sha> <m1>,...,<mk>`, the first per msg_id) at
# or after <since>: `<msg_id> <task_id> <author> <sha> <newest> <landed
# epoch> <verdict|-> <verdict epoch|-> <raised 0|1|2>`. The verdict is the
# earliest PASS row for the author on the review sha or the newest master
# sha, or an `action=refused rc=1` line naming POSTLAND and `for <sha12>` of
# either (its REVIEW <verdict> word); raised = 1 for an OVERDUE row for its
# msg_id, 2 for an UNRAISED row and no OVERDUE, else 0 (SPL-7012, SPL-7020).
_spl_review_go_verdicts() {
  python3 - "$@" <<'EOF_PY'
import re, sys
from datetime import datetime, timezone
path, since = sys.argv[1], int(sys.argv[2])
def ep(ts):
    try:
        return int(datetime.strptime(ts, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp())
    except ValueError:
        return None
rows, verdicts, raised = {}, [], {}
try:
    lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
except OSError:
    lines = []
for l in lines:
    p = l.split()
    if len(p) == 7 and p[0] == "LANDED" and p[2] not in rows and ep(p[1]) is not None:
        rows[p[2]] = (p[3], p[4], p[5], p[6].split(",")[-1], ep(p[1]))
    elif len(p) == 7 and p[0] == "PASS" and ep(p[1]) is not None:
        verdicts.append((ep(p[1]), "PASS", p[4], p[6]))
    elif len(p) > 2 and p[0] == "OVERDUE":
        raised[p[2]] = 1
    elif len(p) > 2 and p[0] == "UNRAISED":
        raised.setdefault(p[2], 2)
    elif len(p) > 4 and p[1] == "review-go" and p[3] == "action=refused" and p[4] == "rc=1" and "POSTLAND" in l and ep(p[0]) is not None:
        # No author check here, unlike a PASS row: the hold row carries none
        # (its `from` is the reviewer), and none is needed: a sha12 names one
        # commit, and the LANDED row binds that commit to its one author.
        m = re.search(r" why=REVIEW ([A-Z]+) from \S+ for ([0-9a-f]{12})", l)
        if m:
            verdicts.append((ep(p[0]), m.group(1), "", m.group(2)))
for mid, (task, author, sha, newest, at) in rows.items():
    if at < since:
        continue
    hit = sorted(v for v in verdicts if (v[2] == author and v[3] in (sha, newest)) or (not v[2] and v[3] in (sha[:12], newest[:12])))
    v, vat = (hit[0][1], hit[0][0]) if hit else ("-", "-")
    print(mid, task, author, sha, newest, at, v, vat, raised.get(mid, 0))
EOF_PY
}

# _spl_review_go_overdue <holder> <log> <dry>: every LANDED row of the last
# 24 h (REVIEW_GO_NOW pins the clock) with no post-land verdict
# (_spl_review_go_verdicts) past its land + 1 h: the holder is told once on
# the UNMATCHED note path (_spl_review_go_landed_note), then `OVERDUE <ts>
# <msg_id> <task_id> <author> <sha> <newest>`; a failed send writes no row,
# so the next run tries again. The minute cron of this action runs it: no
# new cron (SPL-7012). A dry run prints PLAN OVERDUE. A row that left the
# 24 h window (landed 24..48 h ago) with no verdict and no OVERDUE row (every
# send failed) gets one WARN and an UNRAISED row, so it is seen (SPL-7020).
_spl_review_go_overdue() {
  local now mid task author sha newest at v vat raised due
  now="$(date -u -d "${REVIEW_GO_NOW:-now}" +%s)"
  while read -r mid task author sha newest at v vat raised; do
    [[ -n "$mid" && "$v" == - && "$raised" == 0 ]] || continue
    if (( at < now - 86400 )); then
      _spl_review_go_unraised "$2" "$3" "$mid" "$task" "$author" "$sha" "$newest"; continue
    fi
    (( now > at + 3600 )) || continue
    due="$(date -u -d "@$((at + 3600))" +%Y-%m-%dT%H:%M:%SZ)"
    _spl_review_go_landed_note "$1" "$2" "$3" OVERDUE "$mid" "$task" "$author" "$sha" "$newest" \
      "has no post-land R7 verdict by its due $due (the land + 1 h). Place or chase the cross-vendor R7 seat on $newest now; a FAIL is a revert plus a fix lane."
  done < <(_spl_review_go_verdicts "$2" "$((now - 2 * 86400))")
}

# _spl_review_go_unraised <log> <dry> <msg> <task> <author> <sha> <newest>:
# the WARN for a LANDED row that left the OVERDUE window unraised, then its
# `UNRAISED <ts> <msg_id> <task_id> <author> <sha> <newest>` row, so it is
# logged once. A dry run prints PLAN UNRAISED and writes nothing (SPL-7020).
_spl_review_go_unraised() {
  local why="left the 24 h OVERDUE window with no post-land R7 verdict and no OVERDUE raised (its sends failed, or no run reached it): place or chase its R7 seat on $7 by hand"
  [[ "$2" == 1 ]] && { echo "PLAN UNRAISED msg $3 ($5 ${6:0:12}): $why"; return 0; }
  do_log "WARN msg $3: docs-only land $5 ${6:0:12} $why"
  printf 'UNRAISED %s %s %s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$3" "$4" "$5" "$6" "$7" >>"$1"
}

# _spl_review_go_iso <epoch|->: the epoch as an ISO UTC stamp, - stays -.
_spl_review_go_iso() {
  [[ "$1" == - ]] && echo - || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ
}

# _spl_review_go_postland_report <log>: REVIEW_GO_REPORT=postland. Per LANDED
# row of the last 7 days (REVIEW_GO_NOW pins the clock) `ROW <msg_id> <author>
# <sha12> landed=<ts> verdict=<PASS|FAIL|-> at=<ts|-> class=<c>`: in_time = a
# verdict by the land + 1 h, late = after it, none = no verdict and past it,
# open = no verdict, not due yet; then the POSTLAND-WEEK summary line (fail =
# the verdicts other than PASS; SPL-7012).
_spl_review_go_postland_report() {
  local now since mid task author sha newest at v vat raised c lands=0 fails=0
  local -A n=([in_time]=0 [late]=0 [none]=0 [open]=0)
  now="$(date -u -d "${REVIEW_GO_NOW:-now}" +%s)"
  since=$((now - 7 * 86400))
  while read -r mid task author sha newest at v vat raised; do
    [[ -n "$mid" ]] || continue
    if [[ "$v" != - ]]; then
      c=late; (( vat <= at + 3600 )) && c=in_time
    else
      c=open; (( now > at + 3600 )) && c=none
    fi
    [[ "$v" == - || "$v" == PASS ]] || fails=$((fails + 1))
    lands=$((lands + 1)) n[$c]=$((n[$c] + 1))
    echo "ROW $mid $author ${sha:0:12} landed=$(_spl_review_go_iso "$at") verdict=$v at=$(_spl_review_go_iso "$vat") class=$c"
  done < <(_spl_review_go_verdicts "$1" "$since")
  echo "POSTLAND-WEEK since=$(_spl_review_go_iso "$since") lands=$lands in_time=${n[in_time]} late=${n[late]} none=${n[none]} open=${n[open]} fail=$fails"
}

# _spl_review_go_postland_pass <msg> <task> <author> <reviewer> <sha> <log>
# <dry>: the post-land R7 PASS of a sha that already had its docs-only GO:
# the PASS row (what do_spl_accepted_close reads), no second GO.
_spl_review_go_postland_pass() {
  if [[ "$7" == 1 ]]; then
    echo "PLAN PASS msg $1 (post-land R7 by $4 for $3 ${5:0:12}): no second GO"
    return 0
  fi
  printf 'PASS %s %s %s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$2" "$3" "$4" "$5" >>"$6"
  do_log "OK msg $1: post-land R7 PASS by $4 for $3 ${5:0:12} recorded; no second GO (it had its docs-only GO)"
}

# _spl_review_go_c4_lines <author brief>: the lines check [12] reads, after a
# first line with the brief's own `[br]NN-MM` id (from its first 12 lines;
# empty when none); nothing and rc 1 when the brief is unreadable. A round
# row brief (a plan table with a `test or red control` column) names the
# reviewer's tests in that cell of its own row (`05`, `r20-05`, `` `05` ``;
# every row when none matches) and in `## Files: ONLY`: only those are
# printed, never its other rows' files or the author's own gate (SPL-7948).
# When that cell is blank, or the table has no well-formed row with one, the
# brief is printed whole (fails closed, R7 W1). Any other brief is printed whole.
_spl_review_go_c4_lines() {
  python3 - "$1" <<'EOF_PY'
import re, sys
try:
    lines = open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines()
except OSError:
    sys.exit(1)
own = next((m.groups() for l in lines[:12] for m in [re.search(r"\b([br]\d{2})-(\d{2})\b", l)] if m), None)
print(" ".join(own or ()))
CELL = re.compile(r"(?<!\\)\|")
TCOL = re.compile(r"(?i)\btest or red control\b")
hdr = next((i for i, l in enumerate(lines) if l.lstrip().startswith("|") and TCOL.search(l)), None)
if hdr is not None:
    col = next(i for i, c in enumerate(CELL.split(lines[hdr])) if TCOL.search(c))
    rows = []
    for l in lines[hdr + 1:]:
        if not l.lstrip().startswith("|"):
            break
        cells = CELL.split(l) + [""] * col
        if not re.fullmatch(r"[\s|:-]*", l):
            rows.append((cells[1].strip(" `*"), cells[col]))
    mine = [c for n, c in rows if own and re.match(r"(?:%s-)?%s\b" % own, n)]
    sel, files, fence = [c for c in mine or [c for _, c in rows] if c.strip()], 0, False
    for l in lines if sel else ():
        fence ^= bool(re.match(r"\s*(?:" + "`" * 3 + r"|~~~)", l))
        h = not fence and re.match(r"(#{1,6})\s+(.*)", l)
        if h and not (files and len(h.group(1)) > files):
            files = len(h.group(1)) if re.match(r"(?i)files:\s*only\b", h.group(2).strip()) else 0
        elif files:
            sel.append(l)
    lines = sel or lines
print("\n".join(lines))
EOF_PY
}

# _spl_review_go_c4_narrow <reviewer brief>: stdin (_spl_review_go_c4_lines)
# to stdout, narrowed to the holder's later scope (SPL-8595; SPL-8501 held
# rc 12 on a brief-named test the holder had taken out of the lane, then a
# GO by hand). The reviewer brief's section whose heading opens with `Scope
# as narrowed` (any case and level, its subheadings too, up to the next
# heading at its level or higher) names the tests C4 reads: a test name of
# the author brief that the section does not name is cut, and the section's
# own test names are added, so they are required. The rule is the reviewer
# brief's section, not "the reviewed range does not touch the test": a brief
# often names a test the lane must run but not edit, and that one must stay
# required. No such section, no reviewer brief (a cross-box review-verified
# note carries none), or a section that names no test: stdin unchanged
# (fails closed); no stdin (an unreadable author brief), no output. The first line (the brief's own id) is kept as it is.
_spl_review_go_c4_narrow() {
  python3 -c '
import re, sys
TEST = re.compile(r"(?<![\w/.-])(?:[A-Za-z0-9._-]+/)*([A-Za-z0-9._-]+\.(?:tst\.sh|test\.mjs)|test-[A-Za-z0-9._-]+\.sh|rc[0-9]{2}[A-Za-z0-9._-]*\.sh)(?![\w-]|\.[\w/-])")
src = sys.stdin.read()
if not src:
    sys.exit(0)
src = src.rstrip("\n").split("\n")
try:
    rev = open(sys.argv[1], encoding="utf-8", errors="replace").read().split("\n")
except OSError:
    rev = []
sec, lvl = [], 0
for l in rev:
    h = re.match(r"(#{1,6})\s+(.*)", l)
    if h and not (lvl and len(h.group(1)) > lvl):
        lvl = len(h.group(1)) if re.match(r"(?i)scope as narrowed\b", h.group(2).strip()) else 0
    elif lvl:
        sec.append(l)
keep = list(dict.fromkeys(TEST.findall("\n".join(sec))))
if not keep:
    print("\n".join(src))
    sys.exit(0)
cut = lambda m: m.group(0) if m.group(1) in keep else ""
print("\n".join(src[:1] + [TEST.sub(cut, l) for l in src[1:]] + ["Scope as narrowed: " + " ".join(keep)]))
' "${1:-/dev/null}"
}

# _spl_review_go_c4_missing <author brief> <review line> [<reviewer brief>]:
# rc 0 when every test (as the reviewer brief's `Scope as narrowed` leaves
# them, _spl_review_go_c4_narrow) the author brief's instruction text requires is named in ran: or as `NOT RUN
# <item>: <why>` in read: (check [12], rulebook C4 rounds-rulebook.md:126);
# else the missing items, comma-separated, on stdout and rc 1. A sibling row's
# rc<NN>-<round>.sh is skipped only when <round> is the brief's own round (the
# `[br]NN-MM` id in its first 12 lines) and <NN> is another row (b52 panel N6);
# any other suffix after rc<NN>- (p19, foo) is required (b53-01). A test name
# followed by sentence punctuation (`run x.tst.sh.`, `,` `;` `:` `)`) is that
# name, in the brief and in ran:; inside a longer token (`x.tst.sh.bak`,
# `x.tst.sh./y`) it is none. A ( ) sentence is conditional only on a
# standalone if / when / unless, not one inside `when-ready` or
# `--only-if-changed` (SPL-6857). The
# narrative and never sections it skips match _spl_review_go_instr's, plus
# `(not in scope | out-of-scope)` headings and inline labels (SPL-8619:
# PAREN/SCOPE_LBL strips `(...)` or `<label>[, note]: ...` up to `;`, a
# sentence-ending `.`, or `)`).
# The pre-push gate (do_check_pre_push, PRE_PUSH_TIER=full) is the author's
# step, never a reviewer's (owner SPL-8240): it is required only of a
# `self-check:` line (do_spl_review_ready reads its C4 list and its gate tier
# that way), never of a `review:` line; a test file named beside it is still
# required (SPL-8797). A brief's PRE_PUSH_TIER=full reads as the item
# `pg-tests` (SPL-9248: no lane is asked for the full tier; the gate adds the
# Postgres tests from the diff): a line with pg-tests=run|none has it, and so
# has an older one with PRE_PUSH_TIER=full.
# A fenced block is dropped only with the section it stands in; elsewhere its
# lines are read like prose (b55-02, as b54-02 made it for owner-go: a test
# the brief names only in a fenced block under `## Do` is required).
_spl_review_go_c4_missing() {
  python3 - <(_spl_review_go_c4_lines "$1" | _spl_review_go_c4_narrow "${3:-}") "$2" <<'EOF_PY'
import re, sys
path, line = sys.argv[1:3]
if " ran: " not in line:
    sys.exit(0)
ran, _, read = line.split(" ran: ", 1)[1].split(" | log: ", 1)[0].partition(" | read: ")
covered = " ; ".join([ran] + re.findall(r"(?i)\bNOT RUN\s+([^:;|]+):\s*\S", read))
lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
if not lines:
    print("the author brief (unreadable)")
    sys.exit(1)
own = tuple(lines.pop(0).split()) or None
NARR = re.compile(r"(?i)^(why|what happened|symptoms?|evidence|background|history|trace|observed|measured|at (?:queue|brief) time|lane-map clearance)\b")
NEVER = re.compile(r"(?i)^(?:(?:never|don['’]t|do not|out[\s-]+of[\s-]+scope|not\s+in\s+scope|files\s+(?:you\s+)?(?:must\s+)?not\s+(?:to\s+)?touch|must not touch|owned elsewhere)\b|not\s+your(?:s|\s+files)\s*(?:\(|$))")
# a NOT / never / except / excluding / stay off word drops the name run right
# after it, or a files / scope object (an optional touch / edit / modify /
# change, up to 3 of the / its / row / 02 / <x>'s words, then files / tests /
# paths / scripts) with the parenthesised or colon list that follows: `NOT
# row 02's files (`a.test.mjs`, ...)` names no test (SPL-6838); a negated verb
# (`Do not skip the tests (...)`, `Never merge without (...)`) still does
NAME = r"`?[A-Za-z0-9._/-]+\.[A-Za-z0-9.]*[A-Za-z0-9]`?"
RUN = NAME + r"(?:\s*,?\s*(?:(?:and|or)\s+)?" + NAME + r")*"
NEG = r"(?i)\b(?:not|never|except|excluding|stay off)\s+"
SCOPE = r"(?:(?:touch|edit|modify|change)\s+)?(?:(?:the|its|their|this|that|row|lane|sibling|other|another|\d+|[\w-]+['\u2019]s)\s+){0,3}(?:files?|tests?|paths?|scripts?)"
NOT_OBJ = re.compile(NEG + SCOPE + r"(?:\s*\([^)]*\)|:\s*" + RUN + ")")
NOT_LIST = re.compile(NEG + RUN)
SCOPE_LBL = re.compile(r"(?i)\(\s*(?:not\s+in\s+scope|out[\s-]+of[\s-]+scope)\b[^)]*\)|\b(?:not\s+in\s+scope|out[\s-]+of[\s-]+scope)\b(?:\s*\([^)]*\))?(?:\s*,[^:.;\n]*)?(?::\s*(?:\([^)]*\)|[^.;(\n]|\((?![^)]*\))|\.(?=\S))*|\s*\([^)]*\))")
# a sentence in ( ) holding if / when / unless (`(PRE_PUSH_TIER=full if it touches
# the store)`) names no required test; the ( )'s other sentences do (SPL-6843, N3);
# only a standalone word, not `when-ready` or `--only-if-changed` (SPL-6857)
IFW = r"(?i)(?<![\w-])(?:if|when|unless)(?![\w-])"
COND = lambda m: "(" + " ".join(p for p in re.split(r"(?<=[.;!?])\s+", m.group(0)[1:-1]) if not re.search(IFW, p)) + ")"
FENCE = re.compile(r"\s*(?:" + "`" * 3 + r"|~~~)")
out, skip, fence = [], 0, False
for l in lines:
    if FENCE.match(l):
        fence = not fence
        continue
    h = None if fence else re.match(r"(#{1,6})\s+(.*)", l)
    if h:
        if skip and len(h.group(1)) > skip:
            continue
        skip = len(h.group(1)) if NARR.match(h.group(2).strip()) or NEVER.match(h.group(2).strip()) else 0
        if skip:
            continue
    elif skip or re.match(r"\s*>", l):
        continue
    l = NOT_LIST.sub("", NOT_OBJ.sub("", SCOPE_LBL.sub("", re.sub(r"\([^()]*\)", COND, l))))
    out.append(re.sub(r"(?i)\b(?:sibling|other row|another row)\b[^.;\n]*\brc[0-9]{2}[A-Za-z0-9._-]*\.sh\b", "", l))
txt = "\n".join(out)
# a name ends before `.` `,` `;` `:` `)`, never in `x.tst.sh.bak` (SPL-6857)
END = r"(?![\w-]|\.[\w/-])"
req = []
for m in re.findall(r"(?<![\w/.-])(?:[A-Za-z0-9._-]+/)*([A-Za-z0-9._-]+\.(?:tst\.sh|test\.mjs)|test-[A-Za-z0-9._-]+\.sh|rc[0-9]{2}[A-Za-z0-9._-]*\.sh)" + END, txt):
    rc = re.match(r"rc(\d{2})(?:-([A-Za-z0-9._-]+))?\.sh$", m)
    if m.endswith(".inc.sh") or m in req or (rc and own and rc.group(1) != own[1] and rc.group(2) in (None, own[0])):
        continue
    req.append(m)
if line.startswith("self-check:") and re.search(r"(?<!\w)do_check_pre_push(?!\w)", txt):
    req.append("do_check_pre_push")
if line.startswith("self-check:") and any("PRE_PUSH_TIER=full" in l and not re.search(IFW + r".*PRE_PUSH_TIER=full", l) for l in out):
    req.append("pg-tests")
if re.search(r"(?<![\w.-])shellcheck(?![\w.-])", txt):
    req.append("shellcheck")
miss = []
for item in req:
    rx = r"(?<!\w)do_check_pre_push(?!\w)" if item == "do_check_pre_push" else r"(?<![\w.-])" + re.escape(item) + END
    if not (re.search(r"pg-tests=(?:run|none)\b|PRE_PUSH_TIER=full", covered) if item == "pg-tests" else re.search(rx, covered)):
        miss.append(item)
if miss:
    print(", ".join(miss))
    sys.exit(1)
EOF_PY
}

# _spl_review_go_tip <branch>: the sha origin's branch points at (read only:
# git ls-remote, nothing fetched into a shared checkout); empty when none.
_spl_review_go_tip() {
  local repo
  repo="$(_spl_review_go_repo)"
  [[ "$1" =~ ^[A-Za-z0-9._/-]+$ ]] || return 0
  git -C "$repo" ls-remote origin "refs/heads/$1" 2>/dev/null | awk 'NR == 1 {print $1}'
}

# _spl_review_go_repo: the repo whose origin and local refs check [5] reads.
_spl_review_go_repo() { echo "${REVIEW_GO_REPO:-$(git -C "${BASH_SOURCE[0]%/*}" rev-parse --show-toplevel 2>/dev/null)}"; }

# _spl_review_go_elsewhere <branch> <sha> <author> <its origin tip>: the row's
# branch on origin is not the reviewed sha (SPL-5670). 0, where it was found
# on stdout, when (c) the sha is the tip of a related origin branch (the author
# re-pushed the fix under a new name: a branch named <branch> plus any suffix
# after a - . _ or /, or <author>-*, the full sha; no suffix guessed, never a
# tag or another lane's branch), or (a) origin answers and has no such branch,
# and the sha is on origin's master (it landed: the tip ls-remote names, else
# this box's refs/remotes/origin/master, nothing fetched; b27-01), else a
# commit of this box's repo reachable from the local branch of that name or
# from the HEAD of a worktree on that branch or named for the author (local
# only: the author must still push it). Else rc 1, the why on
# stdout when origin did not answer: a failed ls-remote, a branch on origin
# that points elsewhere, a sha on no related ref, or a row that names no branch
# still holds rc 5.
_spl_review_go_elsewhere() {
  local repo refs ref wt="" head="" wbr="" mtip
  [[ "$1" =~ ^[A-Za-z0-9._/-]+$ ]] || return 1
  repo="$(_spl_review_go_repo)"
  refs="$(git -C "$repo" ls-remote origin 2>/dev/null)" || { echo "git ls-remote origin failed: origin not read"; return 1; }
  ref="$(awk -v s="$2" -v b="refs/heads/$1" -v a="refs/heads/$3-" '$1 == s && (index($2, a) == 1 ||
    (index($2, b) == 1 && substr($2, length(b) + 1, 1) ~ /[-._\/]/)) {print $2; exit}' <<<"$refs")"
  [[ -n "$ref" ]] && { echo "is the tip of origin ref $ref (not of the row's branch '$1')"; return 0; }
  [[ -z "$4" ]] && ! awk -v b="refs/heads/$1" '$2 == b {f = 1} END {exit !f}' <<<"$refs" &&
    git -C "$repo" cat-file -e "$2^{commit}" 2>/dev/null || return 1
  mtip="$(awk '$2 == "refs/heads/master" {print $1; exit}' <<<"$refs")"
  for ref in ${mtip:+"$mtip"} refs/remotes/origin/master; do
    git -C "$repo" merge-base --is-ancestor "$2" "$ref" 2>/dev/null || continue
    echo "is on origin/master (it landed; the row's branch '$1' is no longer on origin)"; return 0
  done
  if git -C "$repo" merge-base --is-ancestor "$2" "refs/heads/$1" 2>/dev/null; then
    echo "is on this box's local branch '$1' only, not on origin: found locally only, the author must still push it"; return 0
  fi
  while IFS= read -r ref; do
    case "$ref" in
      "worktree "*) wt="${ref#worktree }" head="" wbr="" ;;
      "HEAD "*) head="${ref#HEAD }" ;;
      "branch "*) wbr="${ref#branch refs/heads/}" ;;
      "")
        if [[ -n "$head" && ( "$wbr" == "$1" || "${wt##*/}" == "$3" ) ]] &&
          git -C "$repo" merge-base --is-ancestor "$2" "$head" 2>/dev/null; then
          echo "is in the HEAD of this box's worktree $wt only, not on origin: found locally only, the author must still push it"; return 0
        fi ;;
    esac
  done < <(git -C "$repo" worktree list --porcelain 2>/dev/null; echo)
  return 1
}

# _spl_review_go_send <holder> <msg> <task> <author> <author box> <reviewer>
# <sha> <log> <dry> <go task> [where]: GO <sha> to the author on <go task>
# (the brief row's task), then the PASS record with the message's own task_id
# (Rule 2 re-checks it against the message). [where]: the sha was not the
# row's branch tip on origin (_spl_review_go_elsewhere), said in the GO and
# the log line. Sender exits 5, 6 and 7 follow a delivery (no live window, the
# pane holds typed text, the agent exited: its pane was not rung): the GO is
# recorded as sent with a WARN naming the rc, never sent again (b21-01). Any
# other failed send logs nothing (the next run tries again) and returns 9;
# exit 14 (the author retired on this machine, in its quarantine:
# never deliverable) and exit 8 (the box guard: the author id is not live on
# its box) mean the author exited (READY, then /exit-clean, owner order
# 67117faf): the PASS is recorded as on a delivered GO, one WARN names the rc,
# and the caller queues the lander, whose brief carries the GO
# (_spl_review_go_gone holds the rc for it; SPL-9069, was: rc 9 and no PASS,
# so no lander and a hand GO). A relayed send to another box exits 11 for a
# retired author and a hub error alike: still retried.
_spl_review_go_send() {
  local to="$4${5:+@$5}" send="${REVIEW_GO_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" src=0
  _spl_review_go_gone=""
  _spl_review_go_not_live "$4" "$5" && _spl_review_go_gone=map
  if [[ "$9" == 1 && -n "$_spl_review_go_gone" ]]; then
    echo "PLAN GO ${7}: $to is not live in the lane map: not sent, carried by the lander, then PASS in automation.log"
    return 0
  fi
  if [[ "$9" == 1 ]]; then
    echo "PLAN GO ${7} to $to on task ${10} from $1 (review msg $2 by $6)${11:+; the sha ${11}}, then PASS in automation.log"
    return 0
  fi
  [[ -n "$_spl_review_go_gone" ]] || SPOOL_ROOT="$SPOOL_ROOT" bash "$send" --from "$1" --to "$to" --kind task --task "${10}" --body "GO $7${11:+ (the reviewed sha ${11})}" \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || src=$?
  case "$src" in
    5 | 6 | 7) do_log "WARN msg $2: GO to $to delivered but its pane was not rung (spool-send rc $src): recorded as sent, not sent again" ;;
    8 | 14)
      _spl_review_go_gone="$src"
      do_log "WARN msg $2: GO to $to not delivered (spool-send rc $src): author exited: GO carried by the lander" ;;
    0) ;;
    *) do_log "WARN msg $2: GO to $to failed (rc $src); the next run tries again"; return 9 ;;
  esac
  printf 'PASS %s %s %s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$3" "$4" "$6" "$7" >>"$8"
  spl_lane_phase_set "$4" wait-go "$5"
  if [[ "$_spl_review_go_gone" == map ]]; then
    do_log "WARN msg $2: $to is not live in the lane map: no GO sent, GO ${7:0:12} carried by the lander"; return 0
  fi
  do_log "OK msg $2: GO ${7:0:12} sent to $to (review PASS by $6)${11:+; the sha ${11}}"
}

# _spl_review_go_not_live <author> <box>: 0 when the lane map answers and has
# no live row of the author on its box, so a GO would reach nobody (SPL-9514:
# SPL-8528's GO went to an author told to exit). 1 when it is live, the map is
# not read (the GO is sent, as before) or no lander would carry the GO.
_spl_review_go_not_live() {
  [[ "${REVIEW_GO_LANDER:-1}" != 0 ]] || return 1
  local lanes; lanes="$(_spl_review_go_lanes 2>/dev/null)" || return 1
  jq -e --arg a "$1" --arg b "${2:-$(_spl_review_go_here)}" '(.lanes | type == "array") and
    (any(.lanes[]; .agent_id == $a and .agent_box == $b and .state == "live") | not)' >/dev/null 2>&1 <<<"$lanes"
}

# _spl_review_go_wait <holder> <msg> <task> <line> <log> <dry> <author>
# <reviewer> <sha> <slug> <waiting slugs>: a verified PASS while other review
# seats wait: the WAIT record (what the last seat's check reads) and one note
# to the holder; no GO.
_spl_review_go_wait() {
  local who="${REVIEW_GO_FROM:-${LEASE_ORCH:-$(spl_role_seat 1)}}" send="${REVIEW_GO_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  local why="PASS by $8 verified for $7 ${9:0:12}; the GO waits for the other review seat(s): ${11}"
  if grep -qE "^WAIT [^ ]+ $2 " "$5" 2>/dev/null; then
    do_log "INFO msg $2: still WAIT (rc 10), logged and told before: $why"; return 0
  fi
  if [[ "$6" == 1 ]]; then
    echo "PLAN WAIT msg $2 (rc 10): $why"
    return 0
  fi
  printf 'WAIT %s %s %s %s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$3" "$7" "$8" "$9" "${10}" >>"$5"
  SPOOL_ROOT="$SPOOL_ROOT" bash "$send" --from "$who" --to "$1" --kind note --task review-go \
    --body "REVIEW-GO WAIT (spec 157 rule 1, rc 10): review msg $2 on task $3: $why. No GO yet; the last seat's PASS sends it." \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || do_log "WARN msg $2: the WAIT note to $1 failed"
  do_log "INFO msg $2: WAIT (rc 10) $why"
}

# _spl_review_go_hold <holder> <msg> <task> <line> <log> <dry> <rc> <why>:
# the refusal, logged once and told to the holder; no GO, no REJECT.
_spl_review_go_hold() {
  local holder="$1" mid="$2" task="$3" log="$5" dry="$6" rc="$7" why="$8" erc=0
  local who="${REVIEW_GO_FROM:-${LEASE_ORCH:-$(spl_role_seat 1)}}" send="${REVIEW_GO_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  if [[ "$dry" == 1 ]]; then
    echo "PLAN HOLD msg $mid (rc $rc): $why"
    return 0
  fi
  # a waiting hold checked again (SPL-8755) is told and logged once
  if [[ "$why" == *"$(_spl_review_go_note_wait)"* ]] && grep -qF " review-go $mid action=refused rc=$rc " "$log" 2>/dev/null; then
    do_log "INFO msg $mid: still held (rc $rc), logged and told before: $why"; return 0
  fi
  SPOOL_ROOT="$SPOOL_ROOT" bash "$send" --from "$who" --to "$holder" --kind note --task review-go \
    --body "REVIEW-GO HOLD (spec 157 rule 1, rc $rc): review msg $mid on task $task: $why. No GO sent; the next step is yours." \
    >/dev/null 2>&1 7>&- 8>&- 9>&- || erc=$?
  printf '%s review-go %s action=refused rc=%s task=%s holder=%s note_rc=%s why=%s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$rc" "$task" "$holder" "$erc" "$why" >>"$log"
  do_log "INFO msg $mid: REFUSED (rc $rc) $why"
}
