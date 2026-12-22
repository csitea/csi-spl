#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_go (spec 157 Rule 1, row B4, SPL-4101) sends GO <sha>
#          to the author only for a verified cross-vendor review PASS. A
#          sandbox: its own SPOOL_ROOT (lease, lease.conf, briefs, spools), a
#          bare origin with the review branch, a reviewer session log; the
#          sender is a stub that logs its args. do_spl_review_line_check runs
#          for real. No network, no hub, no live spool. run() pins
#          REVIEW_GO_LANDER=0: the lander of a GO (SPL-8655) is counted in
#          spl-review-go-lander.tst.sh.
#     1. RED CONTROL a FAIL verdict -> rc 1, no GO, one hold note, refused
#     2. RED CONTROL reviewer and author share the vendor -> rc 2, no GO
#        (SPL-8960, case 72: a claude reviewer of a claude author whose
#        seat the placer recorded as the precedence fall-through, no
#        earlier than the seat's start -> GO; an older row or an unknown
#        start -> rc 2)
#     3. RED CONTROL the reviewer's brief does not assign the author -> rc 3
#     4. RED CONTROL the author brief names owner-go keywords (APPLY,
#        do-provision, ENV=prd) with no Owner-go line -> rc 4; an Owner-go
#        id that is no HUM message -> rc 4; one that is -> GO
#     5. RED CONTROL the branch moved past the reviewed sha -> rc 5
#     6. RED CONTROL the reviewer's log is on another box -> rc 6
#     7. the author brief is not on this box -> rc 7
#     8. a docs-only line (no test in ran:), a test not in the log -> rc 8
#     9. GREEN a valid PASS -> rc 0, GO <sha> to the author on the row's
#        task from the holder, the PASS line in automation.log; a failed send
#        (rc 1) logs nothing, queues no lander and is retried. RED CONTROL
#        (SPL-9069) the sender's exit 14 (author retired on this machine) and
#        exit 8 (author not live on its box): 3 cron ticks -> one GO try, the
#        PASS recorded, one lander carrying the GO, one WARN, no hold, no retry
#    10. the cron scan: the holder's spool, once per message, only from the
#        reviewer the line names, only within REVIEW_GO_MAX_AGE (a wider
#        window reads the older copy, deduplicated as in case 33)
#    11. the lease held elsewhere, stale, none -> nothing; never written
#    12. the dry run prints PLAN, sends and logs nothing
#    13. the install cron: dry run, one exact line, idempotent, check, remove;
#        RED CONTROL the installed line run as cron runs it, SPOOL_ROOT unset,
#        under run.sh's set -u: on the default spool root, no unbound
#        variable (both live ticks died on line 96, SPL-4316)
#    14. a retired reviewer: its brief is dispatch/briefs/<title of its newest
#        retired identity record>.md, the author in prose (one author, the
#        sha or task named), the author brief from its Author brief: line
#        (dispatch/briefs only) -> GO; RED CONTROLS two authors, no sha/task
#        -> rc 3, an Author brief: elsewhere -> rc 7; RED CONTROL (b23-01) a
#        line-start Author: line wins over another lane's author in the prose
#        -> GO, and the rc 3 reason reads it too; two Author: lines -> rc 3
#    15. RED CONTROL a PASS header whose read: says FAIL (g-161's `grok PASS
#        ... read: JUDGMENT FAIL W1`, msg 95d5ed90) -> rc 1, no GO; control: a
#        red control's FAIL count in read: -> GO (SPL-4251)
#        a count labelled R<n> or control right before a W<n> label -> GO; bare
#        and labelled FAIL W<n> and a count with no such label stay held
#        (SPL-5148)
#        SPL-9450: cases 1, 9 and 15 check the VERDICT row of each verdict in
#        dispatch/verdicts.log (FAIL header / read / open-w, PASS pass)
#        planted red controls' `-> FAIL 3,19` / `-> 0 failed` results and
#        their `W<n> plants:` labels -> GO; a JUDGMENT FAIL W1, a FAIL W2 or an
#        open W2 beside them stay held (SPL-8943)
#    16. a second review seat (spec 155 B5: grok R7 + agy strings, SPL-4251):
#        RED CONTROL the grok PASS while another placed brief names the same
#        author and sha -> rc 10, no GO, WAIT in automation.log; the agy PASS
#        then -> one GO, one PASS line; both in one tick -> one GO; controls:
#        a sibling brief of another sha or another author holds nothing
#    17. a re-placed seat (SPL-4316, m-874 -> g-636): RED CONTROL the sibling
#        seat retired with no review line for the sha -> GO (was rc 10 WAIT
#        forever); controls: a sibling placed but not yet spawned, live, or
#        retired with its PASS or FAIL in the holder's spool still holds (rc
#        10); the retired seat's PASS in one tick -> one GO
#    18. a seat placed on another box (SPL-4427), the lane map read through a
#        hub stub: RED CONTROLS a reviewer on boxb with no records here -> its
#        brief by the lane row's branch slug, or (rotated) its scope -> GO;
#        the same id here as another seat -> not judged on it (rc 3, or GO
#        on boxb's own brief); an author on boxb -> its lane map brief, not
#        the same id's here; a scope matching two different briefs -> rc 7;
#        no brief anywhere -> rc 3 / rc 7 naming the boxes; the real line
#        (log on boxb) -> [6]
#        RED CONTROL (R7 c-972 N1) a rotated author whose current lane brief
#        names neither the review branch nor the sha -> rc 7, nor when it
#        names only the shared task (W1); controls: it names the branch,
#        the sha -> GO
#        RED CONTROL (SPL-5793) an author on boxb whose one lane row is
#        c-222-<slug> of the reviewer brief's Issue: its own
#        dispatch/briefs/<slug>.md, untied -> GO; an `Author's brief:` line,
#        backticked or not -> GO; RED CONTROL (R7 c-996 W1) ONE row of a new
#        lane of another issue -> rc 7; controls: no issue key, no Issue:
#        line, a rotated branch, the row on boxc -> rc 7
#    19. the desk pinned under another user than the cron's (SPL-4563, sat:
#        the agent user runs the cron, the box user holds the t1 pin): RED
#        CONTROL the lane map read as the pin's user (sudo stub) -> GO; no
#        pin under any user -> rc 3 / rc 7 saying "lane map unreadable" with
#        the init's FATAL, not "names no copy"; the pin user's hub read
#        failing -> rc 3 naming that user
#    20. a delta re-review (SPL-5128): RED CONTROLS a brief with one author and
#        a PASS on a sha and task it does not name -> rc 3 saying so and
#        naming the author, not "author not assigned"; the sha only outside
#        the table -> "in no author row"; control: no author -> the old reason
#    21. the prose branch (SPL-5612): RED CONTROLS a brief naming
#        `origin/wip/<x>`, only `origin/<branch>`, or Branch `origin/review/<x>`
#        at the reviewed sha -> GO; a brief naming no branch (with or without
#        an author box) -> rc 5 on branch 'none', never the task id as the
#        branch; control: `origin/master` is never the review branch
#    22. a hand-placed retired reviewer (SPL-5645, g-257: title
#        `c002-spl5612-review-go-grok-reviewer`, brief
#        `hand-sat-c002-spl5612-review-go-grok-reviewer.md`): RED CONTROL its
#        only brief is hand-<box>-<title>.md -> found, GO; controls: two
#        hand-*-<title>.md -> no guess (rc 3 on <title>.md); a longer
#        hand-<box>-<x>-<title>.md is not the title's
#    23. a reviewed sha off the row's branch (SPL-5670): RED CONTROLS the branch
#        not on origin, the sha on the local branch of that name or in the
#        HEAD of a worktree named for the author -> GO saying 'found locally
#        only'; the sha the tip of `<branch>-r2` / `<branch>-n2` while the
#        branch points elsewhere, or of the author's <author>-* -> GO naming
#        that ref; controls: a box commit on no branch or worktree, a
#        local-only sha while the branch is on origin, a sha on no origin ref,
#        only on a tag, another lane's branch or <branch>y, a failed ls-remote
#        -> rc 5; a sha nowhere -> rc 8. Every GO here leaves a PASS record
#        that holds the bare msg id: the stub do_log writes the globals the
#        real one does (msg, action, type_of_msg, rest_of_msg), so a msg id
#        kept in one of them is caught (b27-01: GO re-sent every minute).
#        (b) RED CONTROL (b27-01) the branch not on origin, the sha on
#        origin's master -> GO saying 'on origin/master', never 'found
#        locally only'; the next cron tick sends nothing
#    24. owner-go keywords in quoted text (SPL-5670): RED CONTROLS a keyword
#        only in a What happened / Why section (and its subheadings), a `>`
#        quote, a fenced block in a What happened section (b54-02), a
#        negated `does not apply` -> GO; controls: a
#        backticked prd step, an APPLY step after a symptom section, an
#        apply not negated, a prd step under Context -> rc 4
#    25. one review seat named with and without hand-<box>- (SPL-5670): RED
#        CONTROL the only seat (title <slug>, brief hand-sat-<slug>.md) ->
#        GO, no WAIT; controls: a real second seat that has not answered ->
#        rc 10 for it alone; a hand-sat-<slug> sibling logged WAIT as <slug>
#        has answered -> GO
#    26. a section quoted verbatim (SPL-5696): RED CONTROL the r59-06 brief
#        (ENV=prd only in plan section 5, quoted under a `verbatim` heading
#        and the plan's own same-level heading, a `cmd` -> result
#        measurement) -> GO; controls: the step in a task section, a command
#        in a plan row quoted verbatim, a section after the quote at the same
#        level, a deeper `verbatim` heading, a prd step under Context -> rc 4
#    27. a keyword inside a longer name (SPL-5798): RED CONTROL line 19 of
#        c-710's brief, `apply-gh-runner-cpu-budget` in a list of tests -> GO;
#        apply / IAM / billing joined by -, _, . or / -> GO; controls: a
#        `terraform apply` step, `then apply.`, a bare IAM or billing,
#        do-tf-apply -> rc 4 (each test 4 keyword alone: section 4)
#    28. a prohibition section (SPL-5915): RED CONTROLS a keyword only under
#        a Never / Don't / Do not / Out of scope heading (and its
#        subheadings) -> GO; controls: the keyword in a Steps section, a
#        Steps section after the Never section -> rc 4
#    29. a prohibition in a step (b44-01): RED CONTROLS "no terraform
#        apply" under Do and "Run NO terraform plan or apply" under Steps
#        -> GO; controls: "then apply", "apply the migration to prd",
#        "do not skip, apply step 053", "no conflicts and apply", "no prd
#        write" on one line and "apply" on the next -> rc 4
#    30. a conditional apply step (b45-01): RED CONTROLS "If no errors
#        apply the migration to prd." under Do and "When the plan shows no
#        drift apply step 053." under Steps -> rc 4 (on b44-01's tree: GO);
#        controls: case 29's prohibitions, "if it does not apply", "If
#        green, no terraform apply", "No prd write. If green, report" -> GO
#    31. a prohibition after a conditional line (b46-03): RED CONTROLS
#        column-0 "No terraform apply." after "3. Check if green" and "no
#        terraform apply." after "3. Run when ready" -> GO (on b45-01's tree,
#        the `$` of cond crossed the newline: rc 4); controls: the same-line
#        "If no errors apply ..." under Do and Steps -> rc 4
#    32. a seat whose title is no slug (SPL-6505, a-565: a human /rename
#        "review human-order actor"), a lifetime brief: RED CONTROL its own
#        dispatch/briefs/<slug>.md, the slug of its worktree branch
#        <id>-<slug>, is not a sibling -> GO (was rc 10, WAIT on itself);
#        controls: a real second seat still waits (rc 10, WAIT names it,
#        not the reviewer); a record with no worktree takes the Placement
#        slug of its lifetime brief -> GO (SPL-8981), without that line too
#        it keeps today's rc 10
#    33. one PASS under two msg ids (b48-01, a result and a note across a
#        lease handoff): RED CONTROLS both copies in one tick -> one GO, no
#        hold, one PASS row, one action=dedup line, `1 GO(s) sent`; the next
#        tick sends and writes nothing; a third copy by REVIEW_GO_MSG -> rc 0,
#        no GO; a fourth copy on a dry run -> PLAN SKIP, no PLAN GO, the log
#        unchanged; control: a PASS on a new sha for the same author -> GO
#    34. a verbatim code hunk and a DRY_RUN=0 test description (b50-01):
#        RED CONTROLS the r03..r05 brief lines "Apply section 1.3's verbatim
#        hunks ..." and `DRY_RUN=0` before `ORDERED_BY` / install `ok_msg` /
#        install/check/remove lifecycle + check, a 4-column table row among
#        them -> GO (was rc 4); controls: the 42 HOLD probes of rc01-b50.sh
#        (a target word on the hunk line, a command on the line, its cell or
#        the next line, any other words before check / test) -> rc 4
#    35. the owner-go actions by their `./run -a` names (b51-03, panel N5):
#        RED CONTROLS do_spl_desk_up, do_spl_desk_up_all, do_provision,
#        do_provision_firebase_dns, do_tf_apply, do_tf_apply_target in a Do
#        step with no Owner-go line -> rc 4 (was GO); controls: the six with
#        an Owner-go line naming a HUM-10 message -> GO; the six only under
#        Never, under Why or in a fenced block under Evidence -> GO
#    36. the author brief's tests in ran: (b52-02, rulebook C4, c-001
#        ee10c09a): RED CONTROLS ran: with do_check_pre_push_lint only (a-099),
#        without PRE_PUSH_TIER=full (a-113), without a named *.tst.sh /
#        rc*.sh / shellcheck / test-*.sh (round row), the item only mentioned
#        in read: or as `NOT RUN <item>` with no why, another round's
#        rc01-b51.sh on a b52-02 brief (panel N6) -> rc 12 naming them;
#        controls: all present, `NOT RUN <item>: <why>` in read:, a sibling
#        row's rc02-b52.sh on a b52-01 brief, a name after NOT, under Never
#        or Files you must NOT touch, an If line's PRE_PUSH_TIER=full, a
#        DOCS-ONLY sha -> GO
#    37. owner-go false holds and C4 (b53-01, rc01-b53.sh's probes): RED
#        CONTROLS a keyword only under At brief time / At queue time, a
#        verbatim-hunk Apply whose only target word is a negated `live tmux`,
#        `DRY_RUN=0 ./run -a do_rdb_migration_next`, a keyword under Files NOT
#        to touch / NOT your files / Not yours (...) -> rc 0; C4 skips tests
#        under those headings and requires rc01-p19.sh / rc01-foo.sh;
#        controls: a real DRY_RUN=0 step, the rdb claim chained to ENV=prd, a
#        live prd target in the same or a later sentence or after e.g., a
#        positive live tmux, prd or prod db between the negator and live
#        tmux, Not yours to skip / Not yours: headings -> rc 1; a same-round
#        sibling rc01-b52.sh and a bare rc01.sh -> C4 rc 0
#    38. an agy seat that fell back to a claude-* model (spec 184 section
#        10, SPL-6757; owner HUM-10, t1 6a27166d, msg d3d760e2 "ANY") reviews
#        a claude author: its line names the model's vendor (claude), its
#        record says so -> GO; check [2] reads the id letter (a- vs c-), so a
#        plain claude seat on that row is still refused (case 2)
#    39. a NOT list after its object (SPL-6838, p21-01 brief line 18):
#        `NOT row 02's files (`a.test.mjs`, ...)`, a NOT object's colon list
#        and a NOT name run -> C4 rc 0; controls: the same line without NOT,
#        `not only lint (...)`, a name in the next sentence and a negated
#        verb (R7 g-519 W1/W2: `Do not skip the tests (...)`, `Never merge
#        without (...)`, `Except when ... (...)`, `Do not edit a.sh: ...`)
#        -> named, rc 1; `Do not touch row 02's files (...)` -> rc 0
#    40. a conditional parenthetical (SPL-6843, s162 brief line 21):
#        `(PRE_PUSH_TIER=full if it touches the store)` and `(x.tst.sh only
#        when ...)` -> C4 rc 0; controls: the same names unconditional, in
#        ( ) or bare, a condition outside the ( ), and an unconditional
#        sentence beside a conditional one in the same ( ) (R7 g-588 N3)
#        -> named, rc 1
#    41. a fenced step and the rdb strip's N4 (b54-02, rc02-b54.sh's
#        probes): RED CONTROLS a fenced `ENV=prd ... do_spl_desk_up` under
#        Do, a `~~~` fenced make do-tf-apply under Steps, a fence before any
#        heading, `do_rdb_migration_next, -a` / `. -a` / `, --actions` ->
#        rc 1 (was 0); controls: a fence under Evidence / Never / a verbatim
#        heading, a fenced test run, a fenced plain rdb claim, the rdb claim
#        at a sentence end or before prose -> rc 0; a backticked desk_up -> 1
#    42. a test name before sentence punctuation and a hyphenated if /
#        when (SPL-6857, c-578 msgs e99fe925 / a7b15e9d): `Run bash
#        x.tst.sh.` with ran: lacking it -> rc 1, named (was 0); ran: holding
#        it, also as `x.tst.sh.` -> rc 0; `(... the when-ready gate)` and
#        `(run ... --only-if-changed)` -> rc 1 (were 0); controls: `,` `;`
#        `:` `)` after the name -> named; `x.tst.sh.bak`, `x.tst.sh./y` and
#        a ran: `x.tst.sh.bak` are not the name; case 40's standalone if /
#        when still drop the test
#    43. a docs-only land request (SPL-6924, rounds-rulebook 2.7.3; owner
#        HUM-10, t1 d14b7820, poll c31f5a38): GREEN `docs-only: c-222@boxa
#        <sha> review/<slug>` from its author on a sha touching only *.md and
#        csi-spl-doc/ -> GO with no PASS, a POSTLAND row due 1 h later with
#        n=1, no note to the holder yet, no PASS row; the same message again -> nothing;
#        the post-land R7 PASS on it -> the PASS row, no second GO; its FAIL
#        -> the hold says revert; RED CONTROLS a sha that also touches a .sh,
#        a .go or a .vue -> rc 13; a .sh under csi-spl-doc/, a symlink .md
#        -> rc 13; a feat( subject -> rc 15 (R7 c-032 W1, W2, N5); a v1.0 / signs subject or a diff adding a
#        v1.0 line -> rc 14; a line with no branch -> rc 1; a line from
#        another agent than the one it names -> not read; controls: a v1.1
#        line and a `design` subject -> GO; the dry run -> PLAN GO only;
#        SPL-6947: RED CONTROLS `docs(SPL-1): ` (no area) -> rc 15 (c-032
#        N2); a sha that is no commit here -> rc 16, not 13 (c-006 N4); a
#        v2.0 subject, a diff adding a v2.0 line, or a Status line saying
#        Accepted / APPROVED / decided / Adopted / signed -> rc 14 (c-006 N1);
#        controls: `Status: Draft v0.3` and an `accepted` that is no Status
#        line -> GO
#    44. the post-land R7 seat reviews what landed on master (SPL-6947,
#        c-006 N2): a two-commit docs-only GO (POSTLAND n=2); a cron tick
#        before the land, or with one of the two rebased onto master -> no
#        LANDED row, no note; both rebased onto master with a code lane's
#        commit between them -> one `LANDED ... <m1>,<m2>` row and one note
#        to the holder naming those two master commits, never the code
#        lane's (R7 c-134 N5), the next tick -> none again; the seat's PASS
#        on <m2> (the review branch still at the review sha) -> the PASS
#        row, no second GO (RED CONTROL: without the LANDED row it is
#        refused rc 5)
#    45. the post-land seat when the patch-id moved or nothing matched
#        (SPL-6947, R7 c-134 W1, N3, N4, N6, N8): a docs-only GO of an
#        empty commit plus a line edit (n=2); a tick before its due -> no
#        row, no note; after its due with a failing send -> no row, the
#        next run tries again (N3); after its due -> one `UNMATCHED` row
#        and one note to place the seat by hand, the next tick -> none
#        again; both land rebased under another lane's edit 2 lines up
#        (the patch-id changes, RED CONTROL in the test) -> matched by
#        subject and files, one LANDED row, its note due by the land + 1 h
#        (N4), a send rc 5 counts as delivered; a POSTLAND row older than
#        24 h -> no row, no note
#    46. the post-land verdict is due by the land + 1 h (SPL-7012): a
#        LANDED row with no verdict -> before its due no note; past it a
#        failed send writes no row; the dry run prints PLAN OVERDUE; then
#        one `OVERDUE` row and one note to the holder naming the newest
#        master sha, two later ticks -> none again (raised once); a PASS on
#        the newest or the review sha, or a FAIL hold naming POSTLAND, in
#        time -> nothing; RED CONTROLS a PASS for another author or another
#        sha, an rc 1 hold naming no POSTLAND, an rc 3 hold -> raised; a
#        LANDED row older than 24 h -> nothing
#    47. REVIEW_GO_REPORT=postland (SPL-7012): one ROW per LANDED row of the
#        last 7 days and the POSTLAND-WEEK line (in_time / late / none /
#        open / fail), an 8-day-old land not counted, a stale lease is no
#        bar, nothing sent; RED CONTROL an unknown mode -> rc 1; an empty
#        log -> all 0
#    48. the R7 notes of SPL-7012 (SPL-7020): N3 a LANDED row whose OVERDUE
#        sends all failed leaves the 24 h window -> one WARN and one
#        `UNRAISED` row, the dry run writes none, a later tick none again;
#        RED CONTROLS an OVERDUE row or a verdict -> no UNRAISED; N4 an rc 1
#        line naming POSTLAND whose action is not `refused` -> no verdict;
#        N2 a FAIL hold binds by sha12 to its one land: the other author's
#        land is still raised
#    49. C4 reads a fenced test outside a dropped section (b55-02): a test
#        named only in a fenced block under Do / Test / a verbatim plan
#        row, and a fenced do_check_pre_push -> rc 1 naming it; CONTROLS a
#        fence under Evidence or Never -> dropped with its section, a fenced
#        test in ran: or read: NOT RUN -> covered, a sibling row's
#        rc<NN>-<round>.sh in a fence -> skipped, an inline test -> rc 1
#    50. a round row brief's C4 reads only its own plan row's test or red
#        control cell and `## Files: ONLY` (SPL-7948): RED CONTROLS a
#        NOT-list test, the author's do_check_pre_push, another row's test
#        -> rc 0; CONTROLS a test in the own row, in Files: ONLY or a
#        do_check_pre_push in the cell that ran: misses -> rc 1
#    51. a sibling seat never placed (SPL-8024): no identity record, no
#        lane branch, its spawn ask(s) on the hub (placement
#        <vendor>:[hand-<box>-]<slug>) declined or dead -> rc 0, one GO
#        (was rc 10, WAIT); controls (rc 10): an open queue row, a declined
#        ask re-queued, an ask open / acked / paused, one placed (done), no
#        ask for the slug (a hand placement), the hub unread
#    52. a keyword that names no step of the task is no owner go (SPL-8117):
#        RED CONTROLS the 3 false-hold brief lines -> GO; controls owner-gated
#        steps (and g-761 W1-W4) -> rc 4
#    53. the review-verified note of the other box (spec 206 F2, row R06,
#        SPL-7833; run() pins REVIEW_GO_REMOTE_VERIFY=0 for cases 1-52, which
#        test the holds as before; case 53 runs the default): GREEN rc 6 /
#        rc 7 / cross-box rc 3 accepted from role seat 1 of box B (c-001@B,
#        g-001@B); RED CONTROLS a forged line=ok from another agent of B
#        (c-513@boxb), seat 2 of B, a bare c-001, and seat 1 of another box
#        naming B in its text -> waits, then held, never GO; a note for
#        another msg or sha; line=rc1 -> rc 8; the carried brief: ENV=prd ->
#        rc 4, a test it names missing from ran: -> rc 12, a text that is not
#        the hashed one or author-brief=none -> rc 7; no note yet -> nothing
#        logged, the next tick checks again, past REVIEW_GO_VERIFY_WAIT -> the
#        hold as before; REVIEW_GO_REMOTE_VERIFY=0 -> rc 6 at once; rc 13:
#        RED CONTROL a PASS whose read: names an open W1, W 1 or w1 -> held;
#        (also W  1, W<TAB>1, W<NBSP>1, W1 isn't closed, W1 open, W2 closed);
#        W1-W3 closed, W1-W4 folded, w1 closed, W1 W2 N1 resolved -> GO;
#        a W1 inside free text (`3 fail (the W1 cases)`, SPL-8492) -> GO
#    54. a revert land request (spec 206 F5, row R08, SPL-8186): GREEN
#        `revert: c-222@boxa <sha> revert/<end12> <last green>..<end>` from
#        its author, the sha ONE commit on the range end (on origin/master)
#        with the tree of <range start>^ -> GO with no PASS, POSTLAND due 1 h
#        later (n=1), the same message again -> nothing, the dry run -> PLAN
#        GO only; RED CONTROLS (each GO with the purity check planted to 0,
#        control h) rc 17: a revert that also adds a line, a second commit
#        under a byte-equal tip (a linear one and a merge whose first parent
#        is the range end, and one whose second parent is in the range), a
#        parent that is not the range end, a range not on origin/master, a
#        range end that a later commit on master left behind, a range with a
#        merge; rc 18: a range touching csi-spl-rdb/, csi-spl-cnf/ or a .tf,
#        one renaming a migration out of csi-spl-rdb/, one adding a .TF
#        (upper case); rc 4: a range commit message
#        naming DRY_RUN=0 (even with an Owner-go: line); rc 1: no range;
#        a line from another agent than its author -> not read
#    55. review depth by file type (spec 206 F12, SPL-8334; run() pins
#        REVIEW_DEPTH_DOCS=full, today's rule, for cases 1-54): a docs-only
#        request of an author on box boxb, no brief here: RED CONTROL full
#        -> rc 7 at once (today); short -> waits for the review-verified
#        note, then GO + POSTLAND on the brief c-001@boxb carries; the
#        carried brief naming ENV=prd -> rc 4; a note from c-513@boxb (not
#        role seat 1) -> waits, then rc 7. The LANDED note: short and only
#        non-spec *.md landed -> a SHORT docs check seat (diff only, no
#        test, under 5 min); short and a csi-spl-doc/specs/ file landed ->
#        the cross-vendor R7 seat; short and a landed code file (a code
#        revert, SPL-8186), docs plus code, a non-ASCII spec path, a *.md
#        symlink or an unreadable sha -> the R7 seat (R7 c-272 W1, N1);
#        full -> the note byte-identical to today's; the cnf key docs_only short / full / missing via
#        REVIEW_DEPTH_CNF
#    56. two seats, one change (SPL-8408): the reviewer's brief has a
#        `Review-Half:` line. RED CONTROL PASS + the other seat's FAIL on
#        the sha (its brief on another box, so no sibling) -> rc 10, no GO,
#        a WAIT naming the FAIL (master: GO); PASS + none from a live
#        second seat -> rc 10; the other seat's newest line PASS (an older
#        FAIL) -> GO; the FAIL seat's later PASS on the sha -> GO; controls:
#        a one-seat brief (no Review-Half:) with another seat's FAIL -> GO,
#        today's rule; a FAIL on another sha holds nothing
#    56c. a re-placed half (SPL-8918): the CODE brief's Review-Pair: names the
#        first TESTS slug (its seat silent), the TESTS half re-placed under a
#        new slug: RED CONTROL the CODE PASS after the re-placed seat's PASS
#        -> GO (master: rc 10 on the old slug); the re-placed seat's PASS
#        waits for the CODE seat only; controls: no re-placed seat, or one
#        with no PASS yet -> rc 10; a FAIL from any seat still holds
#    56b. the pair TOGETHER ran every selected e2e file (SPL-8794), on a WUI
#        sha: RED CONTROL the CODE half leaving the file to the TESTS seat,
#        after that seat's verified PASS that ran it -> GO (master: rc 8);
#        CODE first -> rc 10 and an E2E-HALF row (master: rc 8), the TESTS
#        PASS then GOes; two CODE halves never prove each other -> rc 10;
#        a TESTS half or a ONE-seat review missing the file -> rc 8
#    57. cross-box reviewer's own slug (SPL-8592): a reviewer on another box
#        (no local lifetime brief, identity or worktree) whose PASS is for a
#        one-seat brief in dispatch/briefs/: RED CONTROL (rc 10 naming its
#        own slug on origin/master) via asks journal, hub asks, lane map
#        (<id>@<box> <id>-<slug>), standing table, or review-<slug> task ->
#        GO; local identity of the same id is never read for another box;
#        controls: a real two-seat pair (Review-Pair: / Review-Half:) still
#        waits at rc 10 for the other seat (and catches its FAIL), and the
#        WAIT line carries the cross-box reviewer's own slug so the second
#        seat's PASS sends the one GO.
#    58. a land brief is no review seat (SPL-8617): RED CONTROL the grok
#        PASS while a live LAND brief names the author and sha (written
#        before the PASS, it carries the GO condition) -> GO (was rc 10,
#        WAIT on the lander); control: a real second seat (-reviewer) with
#        that land brief still waits at rc 10, for the seat alone.
#    59. a keyword a brief only reports or forbids (SPL-8595): RED CONTROL
#        Defect / measured / quoted-advice / Do NOT shapes pass the owner-go
#        scan; controls: a step that runs it holds, also a quote after
#        "then run" or a clause break, and a `# Defect` comment in a fence;
#        C4 reads the holder's `Scope as narrowed` section.
#    60. C4 ignores a `(NOT|not) in scope` / `out-of-scope` / `out of scope`
#        label (SPL-8619): RED CONTROL the c003-bug-tmux-reap-check4-load
#        line `- NOT in scope: test-spawn-window-dead-tmux.sh 'took 11 s'.`
#        and the other label / heading forms -> GO (0 C4 miss); controls:
#        a real test-column or Do test in the same brief missing from
#        ran:/read: -> rc 12, and a test after the sentence's `. ` or `; `
#        or beside a parenthesized `(out-of-scope: ...)` -> rc 12.
#    61. the pre-push gate is the author's step (SPL-8797; owner SPL-8240:
#        reviewers never run it): RED CONTROL the SPL-8627 brief's gate item
#        (`PRE_PUSH_TIER=full ./run -a do_check_pre_push`), the author's
#        self-check line on the sha, a review line without it -> GO (was rc
#        12); controls: a real test on the gate's own line, or in its test
#        column cell, missing from ran: -> rc 12 naming only it; the
#        author's `self-check:` probe (do_spl_review_ready's C4 list) still
#        lists the gate and its tier.
#    62. a held message is checked again until its condition clears
#        (SPL-8755; SPL-8655's GO went by hand): RED CONTROLS rc 6 held past
#        REVIEW_GO_VERIFY_WAIT, then the review-verified note -> the next
#        tick sends the one GO; rc 10 (WAIT), then the awaited seat retires
#        with no line -> the one GO; the SPL-8655 pair (CODE rc 6, TESTS rc
#        10), then CODE's note -> one GO, TESTS deduplicated; a re-check
#        that still holds sends no second note and logs no second line;
#        controls: rc 8, rc 6 under REVIEW_GO_REMOTE_VERIFY=0 and a FAIL
#        stay seen
#    63. a split R7 GOes on BOTH halves' PASS (SPL-8929; SPL-8868's CODE
#        PASS sent the GO and queued its lander alone): RED CONTROL CODE
#        PASS + no TESTS line -> rc 10, no GO, no lander, one INFO naming
#        the TESTS half; TESTS PASS + no CODE line -> rc 10; both PASS ->
#        the one GO and one lander; one FAIL -> no GO; control: an unsplit
#        brief GOes on its one PASS as before; SPL-9450: a FAIL of either
#        seat stands in both orders, only that seat's newer PASS clears it
#    71. SPL-9450: the VERDICT rows the land queue reads (case 63 has the
#        two-seat orders). RED CONTROLS a PASS review-go refuses (unplaced,
#        same vendor, the line check, an owner-go scope) writes no row and the
#        FAIL before it stands; an older PASS verified late or read again
#        after a newer FAIL does not clear it; a FAIL whose row cannot be
#        written is not logged as seen, the next tick writes it
#    64. an N<n> note never holds a land (spec 208 Part 5, SPL-8345): a PASS
#        whose read: names open N1, N2 -> rc 0, the one GO, both notes open
#        in dispatch/n-notes-queue.tsv (task, reviewer, sha, clause); the
#        same message again adds no row; a closed N3 is not queued; the dry
#        run prints PLAN N-NOTE and writes no queue. RED CONTROL the hook cut
#        from the action (REVIEW_GO_FUNC) -> no row; an N1 made blocking ->
#        rc 13
#    65. the review-verified note went to the previous lease holder
#        (SPL-8919): RED CONTROL rc 6 with the note in the archive of the
#        other dispatch seat (LEASE_MASTER c-003) -> GO; role seat 3 of
#        another vendor (g-003) and a LEASE_MASTER c-004 -> GO; controls
#        the note only in a non-dispatch agent's spool (c-513), no note at
#        all, a forged sender in the old holder's archive -> held rc 6
#    66. a reviewer whose title is no slug (SPL-8981, a-398@sat, title `R7
#        SPL-8919`): RED CONTROLS its spool dir retired, the brief only in
#        .retired/<id>.<gen>/lifetime/brief.md -> GO (was rc 3 on the gone
#        lifetime path; DRY_RUN=1 plans it); its dir live -> GO (was rc 10
#        on its own slug read as another seat); controls: no brief anywhere -> rc 3; a retired
#        brief of another slug, of a slug whose dispatch brief names another
#        author, of a slug that is not the seat's title -> rc 3; a live dir
#        with a slug title -> GO as before
#    67. a cross-box PASS whose author retired on a third box (SPL-8969,
#        SPL-8931: reviewer on boxb verified by c-001@boxb, author c-222@boxc
#        with no brief here, the holder on boxa): RED CONTROL the reviewer's
#        placed brief here (dispatch/briefs/<slug>.md, slug from the asks
#        journal) names the author brief on its `Author brief:` line and that
#        file's sha256 is the note's author-brief= -> PLAN GO (DRY_RUN=1; rc
#        7 before the fix) and one GO; controls: a sha256 mismatch, no
#        Author brief: line, author-brief=none, the row naming another
#        author box -> rc 7; a local reviewer with the same line -> GO
#        (today's path, no note)
#    69. the note names another copy of the verdict (SPL-9193; SPL-9085,
#        SPL-9319): RED CONTROLS the note of copy A with the sha256 of the
#        same review line, the message copy B -> GO (was the rc 6 / rc 3
#        wait); copy A's rc1 -> rc 8, also a rc1 note of this very msg under
#        a newer ok of copy A; controls: a review line of another sha,
#        verdict, reviewer or test, a sender that is not role seat 1 -> waits
#    67. the review lies with the other dispatch seat (SPL-9349): RED
#        CONTROLS the PASS with one seat, its note with the other, the lease
#        moved -> one GO, from the holder; one GO also when both mailboxes
#        hold the PASS (one id, two ids, cross-box) or the lease moves
#        between ticks; a FAIL in either mailbox (the pair's, a retired
#        sibling's) -> no GO; the two halves in two mailboxes -> one GO; the
#        note wait counts from the PASS over a move; controls: 61 min old, a
#        non-dispatch agent's mailbox, the lease on another box, an
#        Owner-go id sent by an agent
#    70. the owner's sign-off, asked only when the author brief says
#        `Availability-Risk: serious (<why>)` (SPL-9655): medium -> GO; RED
#        CONTROL high with no sign-off -> GO, also one held for its tier
#        before; the line with no sign-off -> held rc 19, the why quoted, the
#        holder told once, a second run adds nothing; REVIEW_GO_SIGNOFF = a
#        HUM-10 message on the task -> the held one GOes; an id that is no
#        human's message -> held; the author brief's Owner-go: id -> GO; the
#        line in a code fence -> not read; with no why -> held;
#        REVIEW_GO_SIGNOFF with no REVIEW_GO_MSG -> FATAL
#    70b. (W2) a stale origin/master: a high commit landed on master and the
#        reviewed medium head is rebased onto it -> medium, GO; also when only
#        the head is not here yet; origin master fetched once per run
#    70c. (W3) RED CONTROLS an unread tier (the fetch; no yq; no table) -> GO,
#        the reason logged
#    70d. (W4) a fenced Owner-go: line, an owner message of another task that
#        names neither the issue key nor the sha (a longer key, SPL-12 for
#        SPL-1, is another issue) -> held, the line says why, from the brief
#        and from REVIEW_GO_SIGNOFF; the change's Discussion:, Task:, issue
#        key or sha -> GO
#    70e. (W5) two PASSes on one held sha: one hold note, a second run none,
#        a valid sign-off exactly one GO
#   REVIEW_GO_FUNC points the test at another copy of the action: the red
#   controls run it against a mutant (see the commit that added this file).
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=spl-review-go.inc.sh
source "$TEST_DIR/spl-review-go.inc.sh"
fails=0
FUNC="${REVIEW_GO_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-go.func.sh}"

NOW=2026-10-28T12:00:00Z
TASK=1c120227-ce10-5ffd-895a-2168872fce83
S="$T/s/spool"
LOG="$S/dispatch/automation.log"
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)

# the sender stub logs its args
# shellcheck disable=SC2016 # the stub expands its own args at run time
printf '#!/bin/sh\necho "SEND $*" >>"$SEND_LOG"\nexit "${SEND_RC:-0}"\n' >"$T/send.sh"

# the repo: a bare origin, a clone, the review branch two commits deep
"${G[@]}" init -q --bare "$T/origin.git"
"${G[@]}" clone -q "$T/origin.git" "$T/repo" 2>/dev/null
echo a >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" add a.txt && "${G[@]}" -C "$T/repo" commit -qm base
"${G[@]}" -C "$T/repo" push -q origin HEAD:master
echo b >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" commit -qam change
SHA=$("${G[@]}" -C "$T/repo" rev-parse HEAD)
"${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/review/c002-x

# reset [holder [age]]: a fresh spool; lease held by <holder> (default c-002@boxa)
reset() {
  rm -rf "$T/s" && mkdir -p "$S/dispatch" "$S/c-002/inbox" "$S/c-002/archive" "$T/s/logs"
  printf '%s %s\n' "${1:-c-002@boxa}" "$(( $(date +%s) - ${2:-5} ))" >"$S/dispatch/lease"
  printf 'LEASE_ORCH=c-001\nLEASE_MACHINE=boxa\nLEASE_ENV=prd\n' >"$S/dispatch/lease.conf"
  : >"$T/s/sent.log"
  rbrief g-111 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"
  abrief c-222 "Do: a small orc fix. Tests green. Push only with do_spl_push_master."
  rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
}
# rbrief <reviewer> <author cell> <sha cell> [task]: the reviewer's placed brief
rbrief() {
  mkdir -p "$S/$1/lifetime"
  printf '# Lane brief: review\n\n## The row\n| author | review branch | sha | base | task |\n|---|---|---|---|---|\n| %s | review/c002-x | %s | origin/master | %s |\n\nSend the verdict.\n' \
    "$2" "$3" "${4:-$TASK}" >"$S/$1/lifetime/brief.md"
}
# abrief <author> <text>: the author's brief
abrief() { mkdir -p "$S/$1/lifetime"; printf '# Lane brief\n\n%s\n' "$2" >"$S/$1/lifetime/brief.md"; }
# rlog <reviewer> <command>: the reviewer's session log, one command in it
rlog() {
  mkdir -p "$T/s/logs/-opt-csi-csi-spl-wt-$1"
  python3 -c 'import json,sys; print(json.dumps({"type":"assistant","input":{"command":sys.argv[1]}}))' "$2" \
    >"$T/s/logs/-opt-csi-csi-spl-wt-$1/s.jsonl"
}
# line <reviewer> <vendor> <verdict> [ran] [log box]: an R7 review line
line() {
  printf 'review: %s@boxa %s %s %s ran: %s | read: 1 PASS 0 failures | log: %s@%s:%s' "$1" "$2" "$3" "$SHA" \
    "${4:-bash csi-spl-orc/src/bash/tests/foo.tst.sh}" "$1" "${5:-boxa}" "$T/s/logs/-opt-csi-csi-spl-wt-$1/s.jsonl"
}
# msg <file-ts> <from> <body> <msg id> [kind] [dir]: one message in the holder's spool; prints its path
msg() {
  local f="$S/c-002/${6:-inbox}/$1--$2--review-${4:0:8}.json"
  python3 -c 'import json,sys; print(json.dumps({"body":sys.argv[1],"files":[],"from":sys.argv[2],"kind":sys.argv[5],
    "msg_id":sys.argv[3],"task_id":sys.argv[4],"to":"c-002","ts":sys.argv[6],"v":1}))' \
    "$3" "$2" "$4" "$TASK" "${5:-result}" "${1:0:4}-${1:4:2}-${1:6:2}T${1:9:2}:${1:11:2}:${1:13:2}Z" >"$f"
  echo "$f"
}
# run [VAR=value]...: the action in a fresh bash; output in $T/out, rc returned
run() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$S" SPL_STATE_DIR="$T/s/state" \
    REVIEW_GO_NOW="$NOW" REVIEW_GO_SEND="$T/send.sh" SEND_LOG="$T/s/sent.log" REVIEW_GO_REPO="$T/repo" \
    REVIEW_LINE_BOX=boxa DRY_RUN=0 REVIEW_GO_REMOTE_VERIFY=0 REVIEW_DEPTH_DOCS=full REVIEW_GO_LANDER=0 \
    RG_SOURCES="$RG_SOURCES" RG_UNLISTED="$T/unlisted" "$@" bash -c '
    set -uo pipefail
    # the real do_log (run.sh) writes these globals; a caller local of the same name takes the write (b27-01)
    do_log() { read -r type_of_msg action rest_of_msg <<<"$*"; msg=" [$type_of_msg] $*"; echo "$*"; }
    do_require_bin() { return 0; }
    for f in $RG_SOURCES; do source "$PROJ_PATH/$f.func.sh" || { echo "FATAL cannot source $f"; exit 97; }; done
    command_not_found_handle() { echo "$1" >>"$RG_UNLISTED"; echo "bash: $1: command not found" >&2; return 127; }
    source "$0" || { echo "FATAL cannot source $0"; exit 97; }
    eval "${RUN_PRE:-}"
    do_spl_review_go' "$FUNC" >"$T/out" 2>&1
}
count() { local n; n=$(grep -c -- "${2:-.}" "$1" 2>/dev/null); echo "${n:-0}"; }
gos() { count "$T/s/sent.log" ' --kind task '; }
holds() { count "$T/s/sent.log" ' --to c-002 --kind note --task review-go '; }
# refused <case> <rc> <want rc> <log grep>: rc, no GO, one hold note, one refused log line
refused() {
  if (( $2 == $3 )) && [[ $(gos) == 0 && $(holds) == 1 && $(count "$LOG" "review-go .* action=refused rc=$3 ") == 1 ]] &&
    ! grep -q '^PASS ' "$LOG" && grep -q -- "$4" "$LOG"; then
    pass "$1: rc $3, no GO, the holder told once, logged refused"
  else fail "$1: rc=$2 (want $3) gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
}

# --- 1. RED CONTROL: FAIL verdict ----------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" 01000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; refused "1. RED CONTROL: a FAIL verdict escalates" $? 1 "REVIEW FAIL from g-111@boxa"
grep -qE "^VERDICT [^ ]+ 01000000-0000-4000-8000-000000000001 [^ ]+ g-111@boxa FAIL $SHA header$" "$S/dispatch/verdicts.log" && pass "1. SPL-9450: its VERDICT row says FAIL (header)" || fail "1. SPL-9450: its VERDICT row says FAIL (header): $(cat "$S/dispatch/verdicts.log" 2>&1)"
grep -q 'REJECT' "$T/s/sent.log" && fail "1. a REJECT was sent" || pass "1. no automated REJECT or send-back"

# --- 2. RED CONTROL: same vendor ------------------------------------------------------
reset
rbrief c-333 "c-222@boxa (claude)" "${SHA:0:12}"; rlog c-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
f=$(msg 20261028T115900Z c-333@boxa "$(line c-333 claude PASS)" 02000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "2. RED CONTROL: same vendor (claude reviews claude) refused" $? 2 "shares the vendor of author c-222"

# --- 3. RED CONTROL: unassigned reviewer ----------------------------------------------
reset
rbrief g-111 "c-999@boxa" "0123456789ab" 99999999-0000-4000-8000-000000000000
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 03000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "3. RED CONTROL: a brief whose row is neither the sha nor the task refused" $? 3 "are not in $S/g-111/lifetime/brief.md; its author is c-999"
reset
rm -rf "$S/g-111/lifetime"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 03000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "3. an unplaced reviewer (no lifetime brief) refused" $? 3 "unplaced reviewer"

# --- 4. RED CONTROL: owner-go keywords --------------------------------------------------
reset
abrief c-222 "terraform step 030-cloud-run-hub APPLY, dev then prd: make do-provision ENV=prd"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "4. RED CONTROL: an APPLY / do-provision / ENV=prd brief with no Owner-go line refused" $? 4 "owner-go keyword 'APPLY'"
reset
abrief c-222 $'Rotate the IAM binding.\nOwner-go: 4b8ef139-0000-4000-8000-000000000000'
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; refused "4. an Owner-go id that is no HUM message here refused" $? 4 "is no HUM-<n> message"
reset
abrief c-222 $'Rotate the IAM binding.\nOwner-go: 4b8ef139-0000-4000-8000-000000000000'
msg 20261028T110000Z HUM-10 "go for the IAM change" 4b8ef139-0000-4000-8000-000000000000 note archive >/dev/null
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "4. control: an Owner-go id that is a HUM-10 message lets the GO through" || fail "4. owner-go ok rc=$rc out=$(tail -3 "$T/out")"
for kw in 'DRY_RUN=0' 'PROBE_PRD_GO' 'billing' 'service account key' '/etc/hosts' 'do-tf-apply'; do
  reset; abrief c-222 "run it with $kw here"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000007)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 4 )) && [[ $(gos) == 0 ]] || fail "4. keyword '$kw' not refused (rc $rc)"
done
pass "4. each keyword (DRY_RUN=0, PROBE_PRD_GO, billing, service account key, /etc/, do-tf-apply) refused alone"
reset; abrief c-222 "deployed dev AND prd; cite the issue key; appliance names stay"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 04000000-0000-4000-8000-000000000008)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && pass "4. bare prd, key and 'appliance' are no owner-go keywords" || fail "4. false positive rc=$rc out=$(tail -2 "$T/out")"

# --- 5. RED CONTROL: branch moved ---------------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 05000000-0000-4000-8000-000000000005)
echo c >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" commit -qam more && "${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/review/c002-x
run REVIEW_GO_MSG="$f"; refused "5. RED CONTROL: the branch moved past the reviewed sha refused" $? 5 "branch 'review/c002-x' on origin is"
"${G[@]}" -C "$T/repo" push -q -f origin "$SHA:refs/heads/review/c002-x"

# --- 6. RED CONTROL: remote log --------------------------------------------------------------
reset
rm -rf "$T/s/logs"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh' boxb | sed 's/@boxa /@boxb /')" 06000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; refused "6. RED CONTROL: a log on box boxb refused (never fetched)" $? 6 "log is on box"

# --- 7. the author brief is not here -----------------------------------------------------------
reset
rm -rf "$S/c-222"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 07000000-0000-4000-8000-000000000007)
run REVIEW_GO_MSG="$f"; refused "7. an author brief not on this box refused (not verified)" $? 7 "has no brief on this box"

# --- 8. the review line check ---------------------------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS 'git diff --stat; do_check_dist_hygiene')" 08000000-0000-4000-8000-000000000008)
run REVIEW_GO_MSG="$f"; refused "8. a docs-only line (no test in ran:) refused" $? 8 "ran: names no test"
reset
rlog g-111 "git status"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 08000000-0000-4000-8000-000000000009)
run REVIEW_GO_MSG="$f"; refused "8. a test ran: names but the log never ran refused" $? 8 "MISSING foo.tst.sh"

# --- 9. GREEN ------------------------------------------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)"$'\n\nW1 none.' 09000000-0000-4000-8000-000000000009)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log"; then
  pass "9. GREEN: GO <sha> to c-222@boxa on the row's task, from the holder"
else fail "9. rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -4 "$T/out")"; fi
if [[ $(count "$LOG") == 1 ]] && grep -qE "^PASS 20[0-9-]+T[0-9:]+Z 09000000-0000-4000-8000-000000000009 $TASK c-222 g-111 $SHA$" "$LOG"; then
  pass "9. automation.log: PASS <ts> <msg_id> <task_id> <author_id> <reviewer_id> <sha>"
else fail "9. log=$(cat "$LOG" 2>/dev/null)"; fi
grep -qE "^VERDICT [^ ]+ 09000000-0000-4000-8000-000000000009 [^ ]+ g-111@boxa PASS $SHA pass$" "$S/dispatch/verdicts.log" && pass "9. SPL-9450: its VERDICT row says PASS" || fail "9. SPL-9450: its VERDICT row says PASS: $(cat "$S/dispatch/verdicts.log" 2>&1)"
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "9. the same message again sends no second GO" || fail "9. resent rc=$rc gos=$(gos)"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 09000000-0000-4000-8000-00000000000a)
run REVIEW_GO_MSG="$f" SEND_RC=1; rc=$?
(( rc == 9 )) && [[ ! -s "$LOG" ]] && pass "9. a failed GO send logs nothing (the next run tries again)" || fail "9. send fail rc=$rc log=$(cat "$LOG")"
# SPL-9069: the author exited after its READY (owner 67117faf): spool-send
# exits 14 (retired on this machine) or 8 (the box guard: the id is not live on
# its box). The PASS is recorded and the lander queued as on a delivered GO
# (the lander stubbed: it records the sha and the rc it carries), one WARN
# names the rc; never tried again (was: rc 9, no PASS, no lander, b20-01).
lander9() { count "$T/lander9" "^LANDER $SHA gone=$1\$"; }
for src in 8 14; do
  reset; : >"$T/lander9"
  id="b2000000-0000-4000-8000-$(printf %012d "$src")"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$id")
  run REVIEW_GO_MSG="$f" SEND_RC=$src REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7 gone=\${_spl_review_go_gone:-}\" >>'$T/lander9'; }"; rc=$?
  for _ in 1 2; do run SEND_RC=$src REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7 gone=\${_spl_review_go_gone:-}\" >>'$T/lander9'; }"; done
  if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 && $(lander9 "$src") == 1 && $(count "$LOG") == 1 ]] &&
    grep -qE "^PASS 20[0-9-]+T[0-9:]+Z $id $TASK c-222 g-111 $SHA$" "$LOG"; then
    pass "9. SPL-9069: an exited author (send rc $src) -> rc 0, the PASS recorded, one lander carrying the GO, no hold, no retry in 3 ticks"
  else fail "9. SPL-9069: send rc $src -> rc=$rc gos=$(gos) holds=$(holds) landers=$(count "$T/lander9") log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
  reset; : >"$T/lander9"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$id")
  run REVIEW_GO_MSG="$f" SEND_RC=$src
  [[ $(count "$T/out" "^WARN msg $id: GO to c-222@boxa not delivered (spool-send rc $src): author exited: GO carried by the lander$") == 1 ]] &&
    pass "9. SPL-9069: send rc $src logs one WARN naming the rc and 'author exited: GO carried by the lander'" ||
    fail "9. SPL-9069: rc $src WARN out=$(tail -3 "$T/out")"
done
reset; : >"$T/lander9"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" b2000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f" SEND_RC=1 REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7\" >>'$T/lander9'; }"; rc=$?
run SEND_RC=1 REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7\" >>'$T/lander9'; }"
(( rc == 9 )) && [[ $(gos) == 2 && $(holds) == 0 && ! -s "$LOG" && ! -s "$T/lander9" ]] &&
  pass "9. control: a transient send failure (rc 1) -> rc 9, retried, no PASS, no lander" ||
  fail "9. control: rc 1 -> rc=$rc $(gos) sends, $(holds) hold note(s), log $(count "$LOG"), landers $(count "$T/lander9")"
reset; : >"$T/lander9"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" b2000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f" REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7 gone=\${_spl_review_go_gone:-}\" >>'$T/lander9'; }"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(lander9 '') == 1 ]] && ! grep -q 'author exited' "$T/out" &&
  pass "9. control: a delivered GO (rc 0) -> one lander, no gone rc, no 'author exited' WARN" ||
  fail "9. control: rc 0 -> rc=$rc gos=$(gos) landers=$(cat "$T/lander9") out=$(tail -3 "$T/out")"
# b21-01: spool-send.sh exits 5, 6 and 7 AFTER it delivered the message (no
# live window, the pane holds typed text, the agent exited: its header). The
# GO is recorded once with a WARN naming the rc, never sent again.
for src in 5 6 7; do
  reset
  id="b2100000-0000-4000-8000-00000000000$src"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$id")
  for _ in 1 2 3; do run SEND_RC=$src; done
  if [[ $(gos) == 1 && $(holds) == 0 && $(count "$LOG") == 1 ]] &&
    grep -qE "^PASS 20[0-9-]+T[0-9:]+Z $id $TASK c-222 g-111 $SHA$" "$LOG"; then
    pass "9. b21-01: send rc $src (delivered, pane not rung): one GO, the PASS recorded, no resend"
  else fail "9. b21-01: send rc $src (delivered) -> $(gos) GO(s) in 3 ticks; automation.log PASS lines: $(count "$LOG" '^PASS '); $(grep -c 'tries again' "$T/out") 'tries again' in the last tick"; fi
  reset
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$id")
  run REVIEW_GO_MSG="$f" SEND_RC=$src; rc=$?
  (( rc == 0 )) && grep -q "delivered but its pane was not rung (spool-send rc $src)" "$T/out" &&
    pass "9. b21-01: send rc $src returns 0 and WARNs with the rc" || fail "9. b21-01: rc $src -> rc=$rc out=$(tail -2 "$T/out")"
done

# --- 10. the cron scan -----------------------------------------------------------------------------
reset
msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" 10000001-0000-4000-8000-000000000001 result archive >/dev/null
msg 20261028T115900Z c-002 "fwd: $(line g-111 grok PASS)"$'\n'"$(line g-111 grok PASS)" 10000002-0000-4000-8000-000000000002 >/dev/null
msg 20261028T100000Z g-111@boxa "$(line g-111 grok PASS)" 10000003-0000-4000-8000-000000000003 >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 10000004-0000-4000-8000-000000000004 task >/dev/null
run; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -q "^PASS .* 10000001-0000-4000-8000-000000000001 " "$LOG" && [[ $(count "$LOG") == 1 ]]; then
  pass "10. one GO: a relayed copy, an hour-old message and a kind task message are not read"
else fail "10. rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
run; [[ $(gos) == 1 && $(count "$LOG") == 1 ]] && pass "10. the next tick sends nothing again" || fail "10. retick gos=$(gos)"
# the older message is the same PASS (author, sha): read, then deduplicated, no second GO (b48-01)
run REVIEW_GO_MAX_AGE=180; [[ $(gos) == 1 && $(count "$LOG" '^[^ ]* review-go 10000003-0000-4000-8000-000000000003 action=dedup ') == 1 ]] &&
  pass "10. control: a wider window reads the older message (a duplicate PASS: dedup, no second GO)" || fail "10. window gos=$(gos) log=$(cat "$LOG")"
# spec 033 K.3 (T024): a kind that routes as a note (SPOOL_NOTE_KINDS) is read like a note
reset
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 10000005-0000-4000-8000-000000000005 docs >/dev/null
run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && grep -q "^PASS .* 10000005-0000-4000-8000-000000000005 " "$LOG" &&
  pass "10. a review line in a docs message is read: one GO" || fail "10. docs rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset
msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" 10000005-0000-4000-8000-000000000005 >/dev/null
run; run; [[ $(holds) == 1 && $(gos) == 0 ]] && pass "10. a refusal is told to the holder once, not every tick" || fail "10. holds=$(holds)"
run REVIEW_GO_MAX_AGE=x; (( $? == 1 )) && grep -q 'FATAL REVIEW_GO_MAX_AGE' "$T/out" && pass "10. a bad REVIEW_GO_MAX_AGE is refused" || fail "10. bad max"

# --- 11. the lease -----------------------------------------------------------------------------------
for lease in "c-002@sat 5" "c-002@boxa 999" "none 0"; do
  # shellcheck disable=SC2086 # holder and age, split on purpose
  reset $lease
  msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 11000000-0000-4000-8000-000000000001 >/dev/null
  [[ "$lease" == none* ]] && rm -f "$S/dispatch/lease"
  run; rc=$?
  if (( rc == 0 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && grep -qE 'another machine|no live dispatch lease holder' "$T/out"; then
    pass "11. lease '$lease': nothing sent on this machine"
  else fail "11. lease '$lease' rc=$rc out=$(tail -3 "$T/out")"; fi
done
reset
cp -p "$S/dispatch/lease" "$T/lease.before"
run; cmp -s "$T/lease.before" "$S/dispatch/lease" && [[ ! -e "$S/dispatch/lease.log" ]] &&
  pass "11. the lease is read, never written" || fail "11. the lease changed"

# --- 12. dry run ----------------------------------------------------------------------------------------
reset
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 12000000-0000-4000-8000-000000000001 >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" 12000002-0000-4000-8000-000000000002 >/dev/null
run DRY_RUN=1; rc=$?
if (( rc == 0 )) && grep -q "^PLAN GO $SHA to c-222@boxa on task $TASK" "$T/out" && grep -q '^PLAN HOLD msg 12000002-0000-4000-8000-000000000002 (rc 1)' "$T/out" &&
  [[ ! -s "$T/s/sent.log" && ! -e "$LOG" ]]; then
  pass "12. the dry run prints PLAN GO and PLAN HOLD, sends and logs nothing"
else fail "12. rc=$rc out=$(tail -4 "$T/out")"; fi

# --- 13. the install cron ---------------------------------------------------------------------------------
mkdir -p "$T/bin"
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi
cp "$1" "$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
SRC="$T/shared"; mkdir -p "$SRC/csi-spl-orc"
# the shared checkout's ./run: run.sh's set -u, the action under test, the
# lease and the spool read stubbed (it never reads the live root it defaults to)
cat >"$SRC/csi-spl-orc/run" <<'EOF'
#!/bin/bash
set -u -o pipefail
do_log() { echo "$*"; }
do_require_bin() { return 0; }
for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
source "$STUB_FUNC"
spl_lease_init() { LEASE_DIR="$STUB_DIR"; LEASE_STALE=180; }
spl_lease_conf() { :; }
_spl_review_go_holder() { echo c-002; }
_spl_review_go_scan() { echo "SCAN $2" >>"$STUB_DIR/scan.log"; }
"$2"
EOF
chmod +x "$SRC/csi-spl-orc/run"
printf '*/3 * * * * other job # csi-spl:desk-reconcile\n* * * * * x # csi-spl:review-go-not-this\n' >"$T/crontab"
cron() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PATH="$T/bin:$PATH" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" FAKE_CRONTAB="$T/crontab" DESK_CRON_SRC="$SRC" \
    REVIEW_GO_CRON_LOG_DIR="$T/log" "$@" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_spl_review_go_install_cron' >"$T/o" 2>&1
}
before="$(md5sum <"$T/crontab")"
cron; rc=$?
[[ $rc -eq 0 && "$(md5sum <"$T/crontab")" == "$before" ]] && grep -q 'do_spl_review_go >> .*/cron.out 2>&1 # csi-spl:review-go$' "$T/o" &&
  pass "13. dry run: the diff, nothing written" || fail "13. dry rc=$rc $(cat "$T/o")"
# --- 13a. no override: the log dir derives from SPL_VAR_APP_DIR (r75-01) ----------
cron REVIEW_GO_CRON_LOG_DIR= SPL_VAR_APP_DIR="$T/var" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -qF "flock -n $T/var/review-go/review-go.cron.lock " "$T/o" && grep -qF ">> $T/var/review-go/cron.out 2>&1" "$T/o" && [[ ! -e "$T/var" ]] &&
  pass "13a. no override: the lock and cron.out sit under \$SPL_VAR_APP_DIR/review-go, a dry run creates nothing" || fail "13a. derived log dir rc=$rc $(cat "$T/o")"
cron REVIEW_GO_CRON_ACTION=check && fail "13. check passed with no line" || pass "13. check fails while not installed"
cron DRY_RUN=0; rc=$?
# shellcheck disable=SC2016 # $HOME stays literal in the line
want="* * * * * cd $SRC/csi-spl-orc && PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:\$HOME/.local/bin flock -n $T/log/review-go.cron.lock env DRY_RUN=0 ./run -a do_spl_review_go >> $T/log/cron.out 2>&1 # csi-spl:review-go"
[[ $rc -eq 0 ]] && grep -qxF "$want" "$T/crontab" && grep -q 'desk-reconcile$' "$T/crontab" && grep -q 'review-go-not-this$' "$T/crontab" &&
  pass "13. DRY_RUN=0: one exact every-minute line, the other lines kept" || fail "13. install rc=$rc: $(cat "$T/crontab") $(cat "$T/o")"
mkdir -p "$T/stub"
# shellcheck disable=SC2016 # the line is run by a fresh shell, as cron does
env -u SPOOL_ROOT PROJ_PATH="$PROJ_ROOT" STUB_FUNC="$FUNC" STUB_DIR="$T/stub" bash -c "$(grep '# csi-spl:review-go$' "$T/crontab" | cut -d' ' -f6-)"; rc=$?
if (( rc == 0 )) && grep -qxF 'SCAN /var/spool-hub/c-002' "$T/stub/scan.log" && ! grep -q 'unbound variable' "$T/log/cron.out"; then
  pass "13. RED CONTROL: the installed line, SPOOL_ROOT unset, set -u: reads the default spool root"
else fail "13. installed line rc=$rc scan=$(cat "$T/stub/scan.log" 2>/dev/null) out=$(tail -3 "$T/log/cron.out" 2>/dev/null)"; fi
cp "$T/crontab" "$T/ct.1"; cron DRY_RUN=0
cmp -s "$T/crontab" "$T/ct.1" && [[ $(grep -c '# csi-spl:review-go$' "$T/crontab") == 1 ]] && pass "13. a second install changes nothing" || fail "13. idempotent: $(cat "$T/crontab")"
cron REVIEW_GO_CRON_ACTION=check && grep -q 'OK the review GO is installed' "$T/o" && pass "13. check passes once installed" || fail "13. check: $(cat "$T/o")"
cron DRY_RUN=0 REVIEW_GO_CRON_ACTION=remove
! grep -q '# csi-spl:review-go$' "$T/crontab" && grep -q 'desk-reconcile$' "$T/crontab" && grep -q 'review-go-not-this$' "$T/crontab" &&
  pass "13. remove takes only its line" || fail "13. remove: $(cat "$T/crontab")"
cron REVIEW_GO_CRON_ACTION=bogus; rc=$?
(( rc == 1 )) && grep -q 'FATAL REVIEW_GO_CRON_ACTION' "$T/o" && pass "13. a bad action is refused" || fail "13. bad action rc=$rc"

# --- 14. a retired reviewer, a prose brief, an author on another box ------------------------------------------
# pbrief <slug> <text>: a placement brief in dispatch/briefs (the prose form)
# shellcheck disable=SC2016 # the backticks are markdown, not an expansion
pbrief() { printf '# Lane brief: review\n\nPlacement slug `%s`. %s\n' "$1" "$2" >"$S/dispatch/briefs/$1.md"; }
# retire <reviewer> <spawned> <slug>: the seat is gone; its retired identity record keeps the slug as title
retire() {
  rm -rf "${S:?}/$1" && mkdir -p "$S/agents/retired" "$S/dispatch/briefs"
  printf '{"id":"%s","title":"%s","v":1}\n' "$1" "$3" >"$S/agents/retired/$1.$2.json"
}
prose() { echo "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`$SHA\`. Author brief: $S/dispatch/briefs/c002-x.md;"; }
reset14() {
  reset; retire g-111 20261028T100000Z c002-x-grok-reviewer; rm -rf "${S:?}/c-222"
  pbrief c002-x-grok-reviewer "$(prose)"; pbrief c002-x "Do: a small orc fix. Tests green."
}
reset14
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  grep -qE "^PASS [^ ]+ 14000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "14. GREEN: retired reviewer (dispatch/briefs/<title>.md), prose author, author brief from its Author brief: line" ||
  fail "14. green rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset14; printf '{"id":"g-111","title":"other-slug","v":1}\n' >"$S/agents/retired/g-111.20261027T100000Z.json"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; (( $? == 0 && $(gos) == 1 )) && pass "14. the newest retired record of the id is read" || fail "14. newest: $(tail -3 "$T/out")"
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude), with author c-333@boxa. Branch \`review/c002-x\` at \`$SHA\`."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "14. RED CONTROL: a prose brief naming two authors" $? 3 "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"
# b23-01: a line-start `Author:` line names the author; another lane's author in the prose is context
# lined <sha in the brief>: the Author: line, then prose naming two other authors
lined() { printf 'Review only.\nAuthor: c-222@boxa (claude)\nAuthor brief: %s\nBranch `review/c002-x` at `%s`. The T082 lane (author c-414@boxa) touched the same file; never the author c-333.' "$S/dispatch/briefs/c002-x.md" "$1"; }
reset14; pbrief c002-x-grok-reviewer "$(lined "$SHA")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000008)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  pass "14. b23-01 RED CONTROL: an Author: c-222 line wins over the prose 'author c-414' and 'author c-333' -> GO c-222" ||
  fail "14. b23-01 rc=$rc sent=$(cat "$T/s/sent.log" 2>/dev/null) out=$(tail -3 "$T/out")"
reset14; pbrief c002-x-grok-reviewer "$(lined 0123456789abcdef)"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000009)
run REVIEW_GO_MSG="$f"; refused "14. b23-01: the hold reason reads the Author: line too (no sha, no task)" $? 3 "are not in $S/dispatch/briefs/c002-x-grok-reviewer.md; its author is c-222"
reset14; pbrief c002-x-grok-reviewer "$(printf '\nAuthor: c-222@boxa\nAuthor: c-333@boxa\nBranch `review/c002-x` at `%s`.' "$SHA")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000010)
run REVIEW_GO_MSG="$f"; refused "14. b23-01 control: two Author: lines with two ids stay not one author" $? 3 "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`0123456789abcdef\`, task 0f0f0f0f."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "14. RED CONTROL: a prose brief naming neither the sha nor the task (an id reused for another seat)" $? 3 "are not in $S/dispatch/briefs/c002-x-grok-reviewer.md; its author is c-222"
reset14; rm -f "$S/agents/retired/"*.json
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; refused "14. a retired reviewer with no identity record" $? 3 "author not assigned in $S/g-111/lifetime/brief.md"
reset14; mkdir -p "$T/elsewhere" && echo 'Do: it.' >"$T/elsewhere/c002-x.md"
pbrief c002-x-grok-reviewer "$(prose | sed "s|$S/dispatch/briefs/c002-x.md|$T/elsewhere/c002-x.md|")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; refused "14. RED CONTROL: an Author brief: outside dispatch/briefs is not read" $? 7 "author c-222 has no brief on this box"
reset14; pbrief c002-x "Do: then ENV=prd ./run -a do_x."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 14000000-0000-4000-8000-000000000007)
run REVIEW_GO_MSG="$f"; refused "14. the owner-go scan reads the Author brief: copy" $? 4 "owner-go keyword 'ENV=prd'"

# --- 15. a PASS header whose read: says FAIL -------------------------------------------------------------------
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS; JUDGMENT FAIL W1 a.sh:3 drops the lock/')" 15000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: a PASS header whose read: says JUDGMENT FAIL W1" $? 1 "read: says FAIL"
grep -qE "^VERDICT [^ ]+ 15000000-0000-4000-8000-000000000001 [^ ]+ g-111@boxa FAIL $SHA read$" "$S/dispatch/verdicts.log" && pass "15. SPL-9450 (review r2 W1): its VERDICT row says FAIL (read)" || fail "15. SPL-9450 (review r2 W1): its VERDICT row says FAIL (read): $(cat "$S/dispatch/verdicts.log" 2>&1)"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS, red control 2 FAIL, restored 9 PASS/')" 15000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "15. control: a red control's FAIL count in read: still GOes" || fail "15. red-control count rc=$rc out=$(tail -3 "$T/out")"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS, R1 14 FAILED, R2 8 FAILED, R3 2 FAILED; W1 of 3ff77bed closed: page and clear hop/')" 15000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "15. a red control's FAIL count right before a W<n> label still GOes" || fail "15. count before W<n> rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS; FAIL W1 a.sh:3 drops the lock/')" 15000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: a bare FAIL W1 at a clause start" $? 1 "read: says FAIL"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS; R1 FAIL W1 a.sh:3 drops the lock/')" 15000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: a label R1 is no count, R1 FAIL W1 is held" $? 1 "read: says FAIL"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed 's/read: 1 PASS 0 failures/read: 9 PASS, red control 2 FAILED; W1 of 3ff77bed closed/')" 15000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "15. a count labelled control right before a W<n> label still GOes" || fail "15. control count before W<n> rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
i=0
for shape in '3 FAILED: W1 a.sh:3 drops the lock' '1 FAIL W1 a.sh:3 drops the lock' 'JUDGMENT: 3 FAILED, W1 open' 'case 3 FAIL W1' '#4 FAIL W1' 'R-1 FAIL W1' 'R 1 FAIL W1' '| 3 FAILED | W1 |'; do
  i=$((i + 1)); reset
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed "s/read: 1 PASS 0 failures/read: 9 PASS; $shape/")" "15000000-0000-4000-8000-00000000001$i")
  run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: a count with no red-control label is held: $shape" $? 1 "read: says FAIL"
done
# SPL-8943: c-854's SPL-8843 PASS (msg 733ee894) reported its planted red controls as
# `W1 plants: ... -> FAIL 3,19` and `-> 0 failed; W3 plants:`; c-003 had to GO by hand
plants='head usage 0 failed; origin/master tree 23 failed (no usage op, rc 2) both runs; W1 plants: 401 same-bytes cat-back -> FAIL 3,19; 401 cp -p+mv (inode only, mtime kept) -> FAIL 3,19; 200 same-bytes cat-back -> FAIL 1,3,19; previous test file (a60ea5a2b) vs the 401 plants -> 0 failed, so the new bytes+inode+mtime snap is what catches them; W2 plants: 403 jq expiresAt rewrite -> FAIL 19; 403 touch only -> FAIL 19; previous tests vs both -> 0 failed; W3 plants: no token -> request sent anyway -> FAIL 4b (grew 1), 5; unreadable -> other FATAL line -> FAIL 4b only; head green after each plant removed. Module suites on head 04e389a4f in a git worktree: agy-login-forms 32/0, spl-agent-cred-sync 62/0, spl-agent-login-check 74/0, spl-agent-login-proof 16/0, spl-agent-login-usage 24/0, spl-agent-login2-sync 31/0, spl-auth-replica-heal 5/0, spl-auth-replica-newest 19/0, spl-auth-replica 67/0, spl-laptop-box-login 11/0, ws-login-copy 35/0 (pass/fail). My error, reported: first run of spl-auth-replica and -newest from a git-archive export (no .git) was red 6 and 9 on head AND on origin/master alike; in git worktrees (origin/master 0300b45cb and head) both 0 failed. No WUI change, no e2e selected. Live usage endpoint not called; no token printed. NOT RUN CODE review of agent-login-cred.sh/func/spec: CODE half, c003-spl8843-r3-reviewer. N1: snap() covers the 5 known files only; a plant that writes a NEW sibling (cp -p $LC_FILE $LC_FILE.bak-cred-x on 401) stays green (0 failed); a dir listing in snap() would catch it; not a W, the code writes no such file. N2 (the known one, agent-login-cred.sh:498): a mode-000 login says "login has no access token", the wrong cause, and case 4b now pins that exact text, so a later message fix must change the test too; fails closed (rc 1, no request, no token out), so it should NOT block; file it as its own small fix. N3: case 4b counts as PASS when run as root (skip printed as pass); as non-root here it really ran.'
pline() { local l; l="$(line g-111 grok PASS)"; echo "${l/read: 1 PASS 0 failures/read: $1}"; }
reset
f=$(msg 20261028T115900Z g-111@boxa "$(pline "$plants")" 15000000-0000-4000-8000-000000000021)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "15. planted red controls' -> FAIL results and W<n> plants: labels in read: still GO (SPL-8943)" || fail "15. plants rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(pline "$plants; JUDGMENT FAIL W1 a.sh:3 drops the lock")" 15000000-0000-4000-8000-000000000022)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: plants in read: and a JUDGMENT FAIL W1 is held" $? 1 "read: says FAIL"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(pline "$plants; FAIL W2 a.sh:3 drops the lock")" 15000000-0000-4000-8000-000000000023)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: plants in read: and a bare FAIL W2 is held" $? 1 "read: says FAIL"
reset
f=$(msg 20261028T115900Z g-111@boxa "$(pline "$plants; W2 a.sh:3 drops the lock")" 15000000-0000-4000-8000-000000000024)
run REVIEW_GO_MSG="$f"; refused "15. RED CONTROL: plants in read: and an open W2 finding is held" $? 13 "open blocking finding(s) in read: (W2)"
grep -qE "^VERDICT [^ ]+ 15000000-0000-4000-8000-000000000024 [^ ]+ g-111@boxa FAIL $SHA open-w$" "$S/dispatch/verdicts.log" && pass "15. SPL-9450: an open W finding's VERDICT row says FAIL (open-w)" || fail "15. open-w VERDICT: $(cat "$S/dispatch/verdicts.log" 2>&1)"

# --- 16. a second review seat for the same author and sha ----------------------------------------------------------
waits() { count "$LOG" '^WAIT '; }
reset16() {
  reset14; retire a-333 20261028T100000Z c002-x-agy-strings; rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
  pbrief c002-x-agy-strings "Author c-222@boxa (claude). Author brief: $S/dispatch/briefs/c002-x.md; Branch \`review/c002-x\` at \`${SHA:0:12}\`. Strings only."
}
# live <id> <slug>: the seat is up; its live identity record has the slug as title
live() { mkdir -p "$S/agents"; printf '{"id":"%s","title":"%s","v":1}\n' "$1" "$2" >"$S/agents/$1.json"; }
reset16; live a-333 c002-x-agy-strings
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 16000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 10 )) && [[ $(gos) == 0 && $(holds) == 1 && $(waits) == 1 ]] && ! grep -q '^PASS ' "$LOG" &&
  grep -qE "^WAIT [^ ]+ 16000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA c002-x-grok-reviewer$" "$LOG" &&
  grep -q 'c002-x-agy-strings' "$T/s/sent.log"; then
  pass "16. RED CONTROL: the grok PASS waits for the live agy seat of the same author and sha (rc 10, no GO, WAIT logged, holder told)"
else fail "16. wait rc=$rc gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_MSG="$f"; [[ $(gos) == 0 && $(holds) == 1 ]] && pass "16. the waiting message is not checked again" || fail "16. rechecked holds=$(holds)"
f=$(msg 20261028T115930Z a-333@boxa "$(line a-333 agy PASS)" 16000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  [[ $(count "$LOG" '^PASS ') == 1 ]] && grep -qE "^PASS [^ ]+ 16000000-0000-4000-8000-000000000002 $TASK c-222 a-333 $SHA$" "$LOG"; then
  pass "16. the agy PASS then sends the one GO and the one PASS line"
else fail "16. second rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
reset16
msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 16000000-0000-4000-8000-000000000003 >/dev/null
msg 20261028T115930Z g-111@boxa "$(line g-111 grok PASS)" 16000000-0000-4000-8000-000000000004 >/dev/null
run; run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(waits) == 1 && $(count "$LOG" '^PASS ') == 1 ]] && grep -q "^PASS .* 16000000-0000-4000-8000-000000000004 " "$LOG" &&
  pass "16. both PASS in one tick (agy first): one WAIT, one GO, the next tick nothing" || fail "16. one tick gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"
reset16; live a-333 c002-x-agy-strings
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 16000000-0000-4000-8000-000000000005 >/dev/null
run DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -q '^PLAN WAIT msg 16000000-0000-4000-8000-000000000005 (rc 10): .*c002-x-agy-strings' "$T/out" && [[ ! -s "$T/s/sent.log" && ! -e "$LOG" ]] &&
  pass "16. the dry run prints PLAN WAIT, sends and logs nothing" || fail "16. dry rc=$rc out=$(tail -3 "$T/out")"
for other in "another sha|Author c-222@boxa (claude). Branch \`review/c002-x\` at \`0123456789abcdef\`." \
             "another author|Author c-444@boxa (claude). Branch \`review/c002-y\` at \`${SHA:0:12}\`."; do
  reset16; pbrief c002-x-agy-strings "${other#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 16000000-0000-4000-8000-000000000006)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && pass "16. control: a brief of ${other%%|*} holds nothing" || fail "16. ${other%%|*} rc=$rc out=$(tail -3 "$T/out")"
done

# --- 17. a re-placed seat: the sibling retired with no review line -----------------------------------------
# the sat case (msg 7f1bd557): m-874 (c002-x-mistral-reviewer) failed 2 tries, retired, re-placed by g-111
reset17() {
  reset16; rm -f "$S/dispatch/briefs/c002-x-agy-strings.md"; retire m-874 20261028T090000Z c002-x-mistral-reviewer
  pbrief c002-x-mistral-reviewer "Author c-222@boxa (claude). Author brief: $S/dispatch/briefs/c002-x.md; Branch \`review/c002-x\` at \`${SHA:0:12}\`."
}
reset17
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(waits) == 0 ]] && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  grep -qE "^PASS [^ ]+ 17000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  grep -q 'review seat c002-x-mistral-reviewer (m-874) retired with no review line' "$T/out"; then
  pass "17. RED CONTROL: a sibling seat retired with no review line (re-placed) holds nothing: rc 0, one GO"
else fail "17. re-placed rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
for held in "placed, not yet spawned|rm -f $S/agents/retired/m-874.*.json" \
            "live again under the same slug|live m-875 c002-x-mistral-reviewer" \
            "retired, its PASS in the holder's spool|msg 20261028T115800Z m-874@boxa \"\$(line m-874 mistral PASS)\" 17000000-0000-4000-8000-000000000010 result archive" \
            "retired, its FAIL in the holder's spool|msg 20261028T115800Z m-874@boxa \"\$(line m-874 mistral FAIL)\" 17000000-0000-4000-8000-000000000011 result archive"; do
  reset17; eval "${held#*|}" >/dev/null
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'c002-x-mistral-reviewer' "$T/s/sent.log" &&
    pass "17. control: a sibling seat ${held%%|*} still holds the GO (rc 10)" || fail "17. ${held%%|*} rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done
reset17
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000003 >/dev/null
msg 20261028T115930Z m-874@boxa "$(line m-874 mistral PASS)" 17000000-0000-4000-8000-000000000004 >/dev/null
rlog m-874 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(waits) == 1 && $(count "$LOG" '^PASS ') == 1 ]] && grep -q "^PASS .* 17000000-0000-4000-8000-000000000004 " "$LOG" &&
  pass "17. the retired seat's PASS in the same tick (grok first): one WAIT, one GO" || fail "17. one tick rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
# SPL-6810 (c-110@sat, a-916): a claude or agy record's title is "" (the session name is the bare id), so
# the seat is found by its lane branch <id>-<slug>, made by the spawn for every vendor; a record older than
# the branch is an earlier lane of the id (this one still spawning)
# reset17e <id> <kind> <branch slug> [gen]: the sibling seat c002-x-sib-reviewer placed on <id>, retired, title ""
reset17e() {
  local br
  reset16; rm -f "$S/dispatch/briefs/c002-x-agy-strings.md"
  while read -r br; do "${G[@]}" -C "$T/repo" branch -qD "$br"; done < <("${G[@]}" -C "$T/repo" for-each-ref --format='%(refname:short)' 'refs/heads/[ac]-44*')
  "${G[@]}" -C "$T/repo" branch -q "$1-$3" master
  retire "$1" "${4:-$(date -u +%Y%m%dT%H%M%SZ)}" "" && sed -i "s/\"title\"/\"kind\":\"$2\",\"title\"/" "$S/agents/retired/$1".*.json
  pbrief c002-x-sib-reviewer "Author c-222@boxa (claude). Author brief: $S/dispatch/briefs/c002-x.md; Branch \`review/c002-x\` at \`${SHA:0:12}\`."
}
for seat in "c-444 claude c002-x-sib-reviewer" "a-445 agy c002-x-sib-reviewer" "c-446 claude hand-boxa-c002-x-sib-reviewer-2"; do
  read -r sid skind sbr <<<"$seat"; reset17e "$sid" "$skind" "$sbr"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000020)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -q "review seat c002-x-sib-reviewer ($sid) retired with no review line" "$T/out" &&
    pass "17. RED CONTROL (SPL-6810): a retired $skind seat with title \"\", its branch $sid-$sbr -> gone, one GO" ||
    fail "17. SPL-6810 $skind $sbr rc=$rc gos=$(gos) waits=$(waits) out=$(tail -3 "$T/out")"
done
for held in "live (its record title \"\")|printf '{\"id\":\"c-444\",\"kind\":\"claude\",\"title\":\"\",\"v\":1}\n' >$S/agents/c-444.json" \
            "whose only record is older than its branch (still spawning)|rm -f $S/agents/retired/c-444.*.json && retire c-444 20261028T090000Z ''" \
            "retired, its PASS in the holder's spool|msg 20261028T115800Z c-444@boxa \"\$(line c-444 claude PASS)\" 17000000-0000-4000-8000-000000000021 result archive" \
            "with no branch of its slug|${G[*]} -C $T/repo branch -qD c-444-c002-x-sib-reviewer"; do
  reset17e c-444 claude c002-x-sib-reviewer; eval "${held#*|}" >/dev/null
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 17000000-0000-4000-8000-000000000022)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'c002-x-sib-reviewer' "$T/s/sent.log" &&
    pass "17. control (SPL-6810): a title-\"\" seat ${held%%|*} still holds the GO (rc 10)" || fail "17. SPL-6810 ${held%%|*} rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done

# --- 18. a seat placed on another box (SPL-4427) ----------------------------------------------------------
# the hub stub prints the lane map rows of $LANES_JSON; the lane read is do_spl_lane_map's (spl_lane_hub_read);
# a list with --state answers that state's rows only, as the hub (SPL-4630): the rows below are done, so a
# live-only read finds no reviewer (RED without LANE_ALL=1 on the cron's read, W1)
cat >"$T/hub.sh" <<'HUB'
#!/bin/sh
st=""; while [ $# -gt 0 ]; do [ "$1" = --state ] && st="$2"; shift; done
jq -c --arg st "$st" '{lanes: [.lanes[] | select($st == "" or .state == $st)]}' "$LANES_JSON"
HUB
chmod +x "$T/hub.sh"
# lanes <id@box|branch|scope>...: the lane map's rows
lanes() {
  local r rows=() id box br sc ik
  for r in "$@"; do
    IFS='|' read -r id br sc ik <<<"$r"; box="${id#*@}" id="${id%@*}"
    rows+=("$(jq -cn --arg i "$id" --arg b "$box" --arg br "$br" --arg s "$sc" --arg k "$ik" \
      '{agent_id: $i, agent_box: $b, branch: $br, scope: $s, issue_key: $k, state: "done", updated_at: "2026-10-28T11:00:00Z"}')")
  done
  printf '{"lanes":[%s]}\n' "$(IFS=,; echo "${rows[*]}")" >"$T/s/lanes.json"
}
# dbrief <slug> <author cell> <heading>: a reviewer brief (the table row) in dispatch/briefs
dbrief() {
  mkdir -p "$S/dispatch/briefs"
  printf '# %s\n\n| author | review branch | sha | base | task |\n|---|---|---|---|---|\n| %s | review/c002-x | %s | origin/master | %s |\n' \
    "$3" "$2" "${SHA:0:12}" "$TASK" >"$S/dispatch/briefs/$1.md"
}
# reset18: the reviewer g-111 runs on boxb: no lifetime dir, no identity record here
reset18() {
  reset; rm -rf "${S:?}/g-111"; : >"$T/s/lanes.json"
  dbrief c002-x-grok-reviewer "c-222@boxa (claude)" "Seat brief: R7 review of the c002-x orc fix"
}
run18() { run LANE_FLEET=main LANE_BOX=boxa LANE_HUB_CMD="$T/hub.sh" LANES_JSON="$T/s/lanes.json" "$@"; }
# go18 <case> <msg id> <rc>: a GO to c-222@<box> and its PASS line
go18() {
  (( $3 == 0 )) && grep -qxF "SEND --from c-002 --to c-222@${4:-boxa} --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
    grep -qE "^PASS [^ ]+ $2 $TASK c-222 g-111 $SHA$" "$LOG" && pass "$1" ||
    fail "$1: rc=$3 sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
}
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000001)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL: a reviewer on boxb (no lifetime dir, no identity record here): its brief from the lane map's branch slug -> GO" 18000000-0000-4000-8000-000000000001 $?
reset18; lanes "g-111@boxb|g-111-rotate|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000002)
run18 REVIEW_GO_MSG="$f"; go18 "18. a rotated reviewer (branch g-111-rotate): its brief by the lane row's scope = the brief's heading -> GO" 18000000-0000-4000-8000-000000000002 $?
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS "" boxb | sed 's/@boxa /@boxb /')" 18000000-0000-4000-8000-000000000003)
run18 REVIEW_GO_MSG="$f"; refused "18. the real cross-box line (log on boxb): [3] and [7] pass, the hold is [6]" $? 6 "log is on box boxb"
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "18. no fleet (no lane map): a reviewer on boxb holds, both boxes named" $? 3 "reviewer g-111@boxb runs on box boxb: no brief for it on this box boxa"
reset18; lanes "g-111@boxc|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000005)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL: a brief nowhere (the lane row is g-111@boxc's) holds, both boxes named" $? 3 "brief on another box, not judged"
reset; lanes
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000006)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL: g-111 here is another seat (its brief assigns c-222): g-111@boxb is not judged on it" $? 3 "reviewer g-111@boxb runs on box boxb"
reset18; rbrief g-111 "c-333@boxa (claude)" 0123456789ab 0f0f0f0f-0000-4000-8000-000000000000
lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000007)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL: g-111 here is another seat (one id, two seats on two boxes): g-111@boxb's own brief -> GO" 18000000-0000-4000-8000-000000000007 $?
# the author on boxb: c-222 here is another seat whose brief needs an owner go
reset18; dbrief c002-x-grok-reviewer "c-222@boxb (claude)" "Seat brief: R7 review of the c002-x orc fix"
abrief c-222 "Do: then ENV=prd ./run -a do_x."; printf '# Lane brief: the c002-x orc fix\n\nDo: a small orc fix.\n' >"$S/dispatch/briefs/c002-x.md"
lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix" "c-222@boxb|c-222-c002-x|Lane brief: the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000008)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL: the author on boxb: its brief from the lane map, not c-222's here (ENV=prd) -> GO" 18000000-0000-4000-8000-000000000008 $? boxb
lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix" "c-222@boxb|c-222-rotate|Lane brief: the c002-x orc fix"
cp "$S/dispatch/briefs/c002-x.md" "$S/dispatch/briefs/c002-x-2.md"; : >"$T/s/sent.log"; : >"$LOG"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000009)
run18 REVIEW_GO_MSG="$f"; go18 "18. the author by its scope: two copies of one brief (a re-placement) count as one" 18000000-0000-4000-8000-000000000009 $? boxb
printf '# Lane brief: the c002-x orc fix\n\nDo: then ENV=prd ./run -a do_x.\n' >"$S/dispatch/briefs/c002-x-2.md"; : >"$T/s/sent.log"; : >"$LOG"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000a)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL: the author's scope matches two different briefs: none is read" $? 7 "author box boxb"
lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"; : >"$T/s/sent.log"; : >"$LOG"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000b)
run18 REVIEW_GO_MSG="$f"; refused "18. the author on boxb with no brief here holds, its box named" $? 7 "author c-222 has no brief on this box boxa (author box boxb"
# the author re-tasked or rotated (R7 c-972 N1): its current lane brief must be tied to the reviewed work
# reset18n1 <text>: the author c-222 on boxb, rotated (branch c-222-rotate), its current lane's brief holds <text>
reset18n1() {
  reset18; rm -rf "${S:?}/c-222"; dbrief c002-x-grok-reviewer "c-222@boxb (claude)" "Seat brief: R7 review of the c002-x orc fix"
  printf '# Lane brief: a later c-222 task\n\n%s\n' "$1" >"$S/dispatch/briefs/c222-later.md"
  lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix" "c-222@boxb|c-222-rotate|Lane brief: a later c-222 task"
}
reset18n1 "Do: another fix."
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000c)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL (N1): a rotated author whose lane brief names neither the branch, the sha nor the task holds" $? 7 "author box boxb"
reset18n1 "Do: another fix, after review/c002-x."
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000d)
run18 REVIEW_GO_MSG="$f"; go18 "18. control (N1): the rotated author's lane brief names the review branch -> GO" 18000000-0000-4000-8000-00000000000d $? boxb
reset18n1 "Do: another fix on top of ${SHA:0:9}."
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000e)
run18 REVIEW_GO_MSG="$f"; go18 "18. control (N1): the rotated author's lane brief names the sha -> GO" 18000000-0000-4000-8000-00000000000e $? boxb
reset18n1 "Do: another fix in topic $TASK."
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-00000000000f)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL (R7 c-972 W1): the rotated author's new brief names only the shared task holds" $? 7 "author box boxb"
# the author's OWN placement brief on another box (SPL-5793, b11-01): the lane map's one row of c-222@boxb is
# branch c-222-<slug> of the reviewer brief's issue, dispatch/briefs/<slug>.md names neither the review branch
# nor the sha (d3a83a98's shape). The hub keeps ONE row per id@box (rdb 0102, an upsert), so a re-tasked seat
# is one row of its new lane and its new issue (R7 c-996 W1).
# reset18own <rows...>: the reviewer brief says `Author: c-222@boxb (claude)`, `Issue: SPL-9001` and no
# Author brief: line
reset18own() {
  reset18; rm -rf "${S:?}/c-222"; dbrief c002-x-grok-reviewer "c-222@boxb (claude)" "Seat brief: R7 review of the c002-x orc fix"
  printf '\nIssue: SPL-9001\n' >>"$S/dispatch/briefs/c002-x-grok-reviewer.md"
  printf '# Lane brief: the shared client fold\n\nDo: fold the pairs.\n' >"$S/dispatch/briefs/hand-boxb-c002-fold.md"
  printf '# Lane brief: a later c-222 task\n\nDo: another fix.\n' >"$S/dispatch/briefs/c222-later.md"
  lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix" "$@"
}
reset18own "c-222@boxb|c-222-hand-boxb-c002-fold|Lane brief: the shared client fold|SPL-9001"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000010)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL (SPL-5793): the author on boxb, its own lane's placement brief (untied, same issue) -> GO" 18000000-0000-4000-8000-000000000010 $? boxb
reset18own "c-222@boxb|c-222-c222-later|Lane brief: a later c-222 task|SPL-9002"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000011)
run18 REVIEW_GO_MSG="$f"; refused "18. RED CONTROL (SPL-5793, R7 c-996 W1): a re-tasked author (ONE row of c-222@boxb, a new lane of another issue, untied) holds" $? 7 "author box boxb"
reset18own "c-222@boxb|c-222-hand-boxb-c002-fold|Lane brief: the shared client fold"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000015)
run18 REVIEW_GO_MSG="$f"; refused "18. control (SPL-5793, W1): the own lane row with no issue key holds" $? 7 "author box boxb"
reset18own "c-222@boxb|c-222-hand-boxb-c002-fold|Lane brief: the shared client fold|SPL-9001"
sed -i '/^Issue: /d' "$S/dispatch/briefs/c002-x-grok-reviewer.md"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000016)
run18 REVIEW_GO_MSG="$f"; refused "18. control (SPL-5793, W1): a reviewer brief with no Issue: line holds" $? 7 "Author's brief: line in"
reset18own "c-222@boxb|c-222-rotate|Lane brief: a later c-222 task|SPL-9001"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000012)
run18 REVIEW_GO_MSG="$f"; refused "18. control (SPL-5793, N1): a rotated author (branch c-222-rotate, its scope brief untied) holds" $? 7 "author box boxb"
reset18own "c-222@boxc|c-222-hand-boxb-c002-fold|Lane brief: the shared client fold|SPL-9001"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000013)
run18 REVIEW_GO_MSG="$f"; refused "18. control (SPL-5793): the own lane of c-222 on another box (boxc) is not boxb's" $? 7 "author box boxb"
# d3a83a98's reviewer brief spells the line `Author's brief: <path>` (77 briefs in dispatch/briefs on 2026-11-17)
reset18own "c-222@boxb|c-222-rotate|Lane brief: a later c-222 task"
printf "Author's brief: %s.\n" "$S/dispatch/briefs/hand-boxb-c002-fold.md" >>"$S/dispatch/briefs/c002-x-grok-reviewer.md"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000014)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL (SPL-5793): a rotated author named by an Author's brief: line -> GO" 18000000-0000-4000-8000-000000000014 $? boxb
# 43 reviewer briefs on one box backtick the path: `` Author's brief: `/var/...` `` (R7 c-996 N1)
reset18own "c-222@boxb|c-222-rotate|Lane brief: a later c-222 task"
printf "Author's brief: \`%s\`.\n" "$S/dispatch/briefs/hand-boxb-c002-fold.md" >>"$S/dispatch/briefs/c002-x-grok-reviewer.md"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 18000000-0000-4000-8000-000000000017)
run18 REVIEW_GO_MSG="$f"; go18 "18. RED CONTROL (SPL-5793, R7 c-996 N1): a backticked Author's brief: path -> GO" 18000000-0000-4000-8000-000000000017 $? boxb

# --- 19. the desk pinned under another user than the cron's (SPL-4563) ----------------------------------
# spl_lane_init refuses as it does for the cron user on sat; the sudo stub: `test` is true for $PIN_USERS,
# the lane map read prints $LANES_JSON with hub $SUDO_HUB; every call logged
# shellcheck disable=SC2016 # the init runs in the action's shell
INIT19='spl_lane_init() { LANE_MODE=hub LANE_FLEET=main LANE_ENV=prd LANE_TENANT=t1 LANE_DESK_BOX=boxa LANE_BOX=boxa
  do_log "FATAL boxa is not pinned in t1 (/x/desk/t1/boxa): seat a desk there first (do_spl_desk_up)"; return 1; }'
cat >"$T/sudo.sh" <<'EOF_SUDO'
#!/bin/bash
[[ "$1" == -u ]] || exit 9
u="$2"; shift 2; echo "SUDO $u $*" >>"$SUDO_LOG"
if [[ "$1" == test ]]; then [[ " $PIN_USERS " == *" $u "* && "$3" == */desk/t1/boxa/pinned ]]; exit; fi
echo "INFO a log line"; jq -c --arg h "$SUDO_HUB" '{fleet: "main", hub: $h, lanes: .lanes}' "$LANES_JSON"
EOF_SUDO
chmod +x "$T/sudo.sh"; printf 'SPOOL_AGENT_USER=nobody\n' >"$T/box.env"
run19() {
  : >"$T/s/sudo.log"
  run RUN_PRE="$INIT19" REVIEW_GO_SUDO="$T/sudo.sh" SUDO_LOG="$T/s/sudo.log" SPOOL_BOX_ENV="$T/box.env" SPOOL_BOX_USER=nobody \
    LANES_JSON="$T/s/lanes.json" "$@"
}
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 19000000-0000-4000-8000-000000000001)
run19 PIN_USERS=nobody SUDO_HUB=ok REVIEW_GO_MSG="$f"; rc=$?
go18 "19. RED CONTROL: the t1 pin under another user: the lane map read as that user -> GO" 19000000-0000-4000-8000-000000000001 $rc
grep -q '^SUDO nobody env HOME=.* LANE_TENANT=t1 LANE_DESK_BOX=boxa .*LANE_FORMAT=json LANE_ALL=1 bash .*/run -a do_spl_lane_map$' "$T/s/sudo.log" &&
  pass "19. the read runs do_spl_lane_map (json, all rows) as the pin's user" || fail "19. sudo calls: $(cat "$T/s/sudo.log")"
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 19000000-0000-4000-8000-000000000002)
run19 PIN_USERS= SUDO_HUB=ok REVIEW_GO_MSG="$f"
refused "19. RED CONTROL: no pin under any user: the hold says the lane map is unreadable and why" $? 3 \
  "no brief for it on this box boxa, and the lane map unreadable: FATAL boxa is not pinned in t1 (/x/desk/t1/boxa): seat a desk there first (do_spl_desk_up) (no pin under nobody either): not judged"
! grep -q 'names no dispatch/briefs copy' "$LOG" && ! grep -q 'do_spl_lane_map' "$T/s/sudo.log" &&
  pass "19. no pin: not 'names no copy', no lane map read" || fail "19. no pin: log=$(cat "$LOG") sudo=$(cat "$T/s/sudo.log")"
reset18; lanes "g-111@boxb|g-111-c002-x-grok-reviewer|Seat brief: R7 review of the c002-x orc fix"
f=$(msg 20261028T115900Z g-111@boxb "$(line g-111 grok PASS)" 19000000-0000-4000-8000-000000000003)
run19 PIN_USERS=nobody SUDO_HUB=unreachable REVIEW_GO_MSG="$f"
refused "19. the pin user's hub read fails: lane map unreadable, read as that user" $? 3 "lane map unreadable: .*read as nobody, who holds the pin: hub unreachable: not judged"
reset; rbrief g-111 "c-222@boxb (claude)" "${SHA:0:12}"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 19000000-0000-4000-8000-000000000004)
run19 PIN_USERS= SUDO_HUB=ok REVIEW_GO_MSG="$f"
refused "19. RED CONTROL: the author on boxb, no pin: rc 7 says the lane map is unreadable" $? 7 \
  "author c-222 has no brief on this box boxa (author box boxb), and the lane map unreadable: FATAL boxa is not pinned in t1"

# --- 20. the hold says why: the brief has an author, the PASS is on another sha (SPL-5128) --------------------
# the delta re-review of msgs f1872749, f5b74f0e: the brief names the first sha, the PASS is on a later one
# nonamed <where> <brief>: the true reason
nonamed() { printf 'reviewed sha %s and task %s are %s %s; its author is c-222' "${SHA:0:12}" "$TASK" "$1" "$2"; }
# hold20 <case> <rc> <reason>: refused on that reason, and not on the old one
hold20() {
  refused "$1" "$2" 3 "$3"
  grep -q 'author not assigned' "$LOG" && fail "$1: still says author not assigned: $(cat "$LOG")" || pass "$1: not 'author not assigned'"
}
reset14; pbrief c002-x-grok-reviewer "Author: c-222@boxa (claude). Branch \`review/c002-x\` at \`0123456789abcdef\`."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 20000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; hold20 "20. RED CONTROL: Author: line, PASS on a sha and task the brief does not name" $? \
  "$(nonamed 'not in' "$S/dispatch/briefs/c002-x-grok-reviewer.md")"
reset; rbrief g-111 "c-222@boxa (claude)" "0123456789ab" 99999999-0000-4000-8000-000000000000
echo "An earlier delta was ${SHA:0:12}." >>"$S/g-111/lifetime/brief.md"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 20000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; hold20 "20. RED CONTROL: the table's one author, the sha only in the text: no row, and it says so" $? \
  "$(nonamed 'in no author row of' "$S/g-111/lifetime/brief.md")"
reset14; pbrief c002-x-grok-reviewer "Branch \`review/c002-x\` at \`0123456789abcdef\`."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 20000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "20. control: a brief with no author keeps the old reason" $? 3 \
  "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"

# --- 21. the prose branch: origin/<branch>, wip/..., none (SPL-5612) ---------------------------------------
# g-831's PASS 12fe2be4 held rc 5 on the TASK id: the brief named `origin/wip/<x>`, no prose regex matched, the
# empty branch field collapsed under IFS tab and the task was read as the branch; msg 998dca8c the same with
# `origin/<x>`; PASS fd236740 asked origin for refs/heads/origin/review/<x>.
# go21 <case> <msg id> <rc>: one GO to c-222 and the PASS record
go21() {
  (( $3 == 0 )) && [[ $(gos) == 1 ]] && grep -qE "^PASS [^ ]+ $2 $TASK c-222 g-111 $SHA$" "$LOG" &&
    pass "$1" || fail "$1: rc=$3 sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
}
"${G[@]}" -C "$T/repo" push -q origin "$SHA:refs/heads/wip/c-222-x" "$SHA:refs/heads/c-222-plain"
ab21="Author brief: $S/dispatch/briefs/c002-x.md;"
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude). Review \`origin/wip/c-222-x\` at \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; go21 "21. RED CONTROL: a brief naming \`origin/wip/<x>\` at its tip passes [5] -> GO" 21000000-0000-4000-8000-000000000001 $?
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude). Head \`origin/c-222-plain\` = \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; go21 "21. RED CONTROL: a brief naming only \`origin/<branch>\` (msg 998dca8c) -> GO" 21000000-0000-4000-8000-000000000002 $?
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude). Branch \`origin/review/c002-x\` at \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; go21 "21. RED CONTROL: Branch \`origin/review/<x>\` resolves to review/<x> (PASS fd236740) -> GO" 21000000-0000-4000-8000-000000000003 $?
# nobranch21 <case> <rc>: rc 5 naming no branch, never the task id as one
nobranch21() {
  refused "$1" "$2" 5 "branch 'none' on origin is missing"
  grep -q "branch '$TASK'" "$LOG" && fail "$1: the task id read as the branch: $(cat "$LOG")" || pass "$1: the task id is not read as the branch"
}
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude) at \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; nobranch21 "21. RED CONTROL: a brief naming no branch holds on the missing branch" $?
reset14; pbrief c002-x-grok-reviewer "Author c-222 (claude) at \`$SHA\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; nobranch21 "21. no author box and no branch: neither empty field takes the task" $?
reset14; pbrief c002-x-grok-reviewer "Author c-222@boxa (claude) at \`$SHA\`, rebased on \`origin/master\`. $ab21"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 21000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; nobranch21 "21. control: \`origin/master\` is never read as the review branch" $?

# --- 22. a hand-placed retired reviewer: hand-<box>-<title>.md ------------------------------------------------
reset22() { reset14; rm -f "$S/dispatch/briefs/c002-x-grok-reviewer.md"; pbrief hand-sat-c002-x-grok-reviewer "$(prose)"; }
reset22
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 22000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log" &&
  grep -qE "^PASS [^ ]+ 22000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "22. RED CONTROL: a retired reviewer whose only brief is hand-sat-<title>.md -> found, [3] passes, GO" ||
  fail "22. hand brief rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset22; pbrief hand-boxb-c002-x-grok-reviewer "$(prose)"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 22000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "22. two hand-*-<title>.md: no guess, today's <title>.md path" $? 3 "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"
reset22; rm -f "$S/dispatch/briefs/hand-sat-c002-x-grok-reviewer.md"; pbrief hand-sat-y-c002-x-grok-reviewer "$(prose)"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 22000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "22. hand-<box>-<x>-<title>.md is another slug's brief" $? 3 "unplaced reviewer or author not assigned in $S/dispatch/briefs/c002-x-grok-reviewer.md"

# --- 23. a reviewed sha off the row's branch: local only, another origin ref (SPL-5670) ----------------------
# (a) SPL-5649: the reviewed 381da2e8c was a commit of the box's repo on a branch never pushed. (c) SPL-5651 /
# SPL-5646: the author pushed the reviewed fix on a new ref (`<branch>-r2`, `<branch>-n2`).
# c23 <branch> <message>: a commit on top of $SHA under refs/heads/<branch> of the clone, HEAD unmoved; its sha
c23() {
  local s; s=$("${G[@]}" -C "$T/repo" commit-tree "$SHA^{tree}" -p "$SHA" -m "$2")
  "${G[@]}" -C "$T/repo" update-ref "refs/heads/$1" "$s"; echo "$s"
}
# brief23 <branch> <sha>: g-111's brief, its row on <branch> at <sha>
brief23() {
  printf '# Lane brief: review\n\n| author | review branch | sha | base | task |\n|---|---|---|---|---|\n| c-222@boxa (claude) | %s | %s | origin/master | %s |\n' \
    "$1" "${2:0:12}" "$TASK" >"$S/g-111/lifetime/brief.md"
}
# run23 <case> <branch> <sha> <msg id>: g-111's PASS on <sha>, the row on <branch>; rc in $rc
run23() {
  reset; brief23 "$2" "$3"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed "s/$SHA/$3/")" "$4")
  run REVIEW_GO_MSG="$f"; rc=$?
}
# go23 <case> <sha> <msg id> <where>: one GO <sha> to c-222 that says <where>, the PASS record
go23() {
  (( rc == 0 )) && [[ $(gos) == 1 ]] && grep -q -- "--body GO $2 (the reviewed sha .*$4" "$T/s/sent.log" &&
    grep -qE "^PASS [^ ]+ $3 $TASK c-222 g-111 $2$" "$LOG" && pass "$1" ||
    fail "$1: rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
}
LSHA=$(c23 c-346-local-only "local only")
run23 "23a" c-346-local-only "$LSHA" 23000000-0000-4000-8000-000000000001
go23 "23a. RED CONTROL: the row's branch is not on origin, the sha is on the local branch of that name -> GO, 'found locally only'" "$LSHA" 23000000-0000-4000-8000-000000000001 "found locally only"
WSHA=$("${G[@]}" -C "$T/repo" commit-tree "$SHA^{tree}" -p "$SHA" -m "worktree only")
"${G[@]}" -C "$T/repo" worktree add -q --detach "$T/wt/c-222" "$WSHA" 2>/dev/null
run23 "23a" c-222-never-pushed "$WSHA" 23000000-0000-4000-8000-000000000002
go23 "23a. the sha in the HEAD of a worktree named for the author (branch nowhere) -> GO, 'found locally only'" "$WSHA" 23000000-0000-4000-8000-000000000002 "worktree $T/wt/c-222 only"
"${G[@]}" -C "$T/repo" worktree remove --force "$T/wt/c-222"
DSHA=$(c23 c-346-dropped "dangling"); "${G[@]}" -C "$T/repo" update-ref -d refs/heads/c-346-dropped
run23 "23a" c-346-dropped "$DSHA" 23000000-0000-4000-8000-000000000003
refused "23a. RED CONTROL: a commit of the box on no origin ref, no local branch, no worktree -> rc 5" $rc 5 "branch 'c-346-dropped' on origin is missing, not the reviewed ${DSHA:0:12}"
run23 "23a" c-346-dropped 0123456789abcdef0123456789abcdef01234567 23000000-0000-4000-8000-000000000004
refused "23a. a sha absent from origin and from this box is held (the line check, rc 8)" $rc 8 "is no commit in"
run23 "23a" review/c002-x "$LSHA" 23000000-0000-4000-8000-000000000005
refused "23a. RED CONTROL: the row's branch on origin points elsewhere, the sha only local -> rc 5" $rc 5 "branch 'review/c002-x' on origin is $SHA, not the reviewed ${LSHA:0:12}"
for sfx in r2 n2; do
  RSHA=$(c23 "c002-x-$sfx" "re-pushed $sfx"); "${G[@]}" -C "$T/repo" push -q origin "$RSHA:refs/heads/review/c002-x-$sfx"
  "${G[@]}" -C "$T/repo" update-ref -d "refs/heads/c002-x-$sfx"
  run23 "23c" review/c002-x "$RSHA" "23000000-0000-4000-8000-0000000000c${sfx:1}"
  go23 "23c. RED CONTROL: the row's branch on origin points elsewhere, the sha is the tip of review/c002-x-$sfx -> GO naming that ref" \
    "$RSHA" "23000000-0000-4000-8000-0000000000c${sfx:1}" "origin ref refs/heads/review/c002-x-$sfx"
done
"${G[@]}" -C "$T/repo" push -q origin ":refs/heads/review/c002-x-r2" ":refs/heads/review/c002-x-n2"
run23 "23c" review/c002-x "$RSHA" 23000000-0000-4000-8000-0000000000c9
refused "23c. RED CONTROL: the reviewed sha on no origin ref at all -> rc 5" $rc 5 "branch 'review/c002-x' on origin is $SHA, not the reviewed ${RSHA:0:12}"
# W1 (g-416, d9f99d24): only a related branch carries it, never a tag or another lane's branch
RSHA=$(c23 c-222-retry "author re-push"); "${G[@]}" -C "$T/repo" push -q origin "$RSHA:refs/heads/c-222-retry"
run23 "23c" review/c002-x "$RSHA" 23000000-0000-4000-8000-0000000000ca
go23 "23c. RED CONTROL: the sha is the tip of the author's c-222-retry -> GO naming that ref" \
  "$RSHA" 23000000-0000-4000-8000-0000000000ca "origin ref refs/heads/c-222-retry"
"${G[@]}" -C "$T/repo" push -q origin ":refs/heads/c-222-retry"
for ref in refs/tags/hold-me refs/heads/other-lane refs/heads/review/c002-xy; do
  "${G[@]}" -C "$T/repo" push -q origin "$RSHA:$ref"
  run23 "23c" review/c002-x "$RSHA" 23000000-0000-4000-8000-0000000000cb
  refused "23c. RED CONTROL: the sha only on the unrelated $ref -> rc 5" $rc 5 "branch 'review/c002-x' on origin is $SHA, not the reviewed ${RSHA:0:12}"
  "${G[@]}" -C "$T/repo" push -q origin ":$ref"
done
# (b) b27-01: the sha landed on origin's master, the row's branch deleted there; a local branch and an author
# worktree still hold it (the live case: c-247's worktree) -> 'on origin/master', and one GO only
OMASTER=$("${G[@]}" -C "$T/repo" ls-remote origin refs/heads/master | awk '{print $1}')
BSHA=$(c23 c-222-landed "landed on master"); "${G[@]}" -C "$T/repo" push -q origin "$BSHA:refs/heads/master"
"${G[@]}" -C "$T/repo" worktree add -q --detach "$T/wt/c-222" "$BSHA" 2>/dev/null
run23 "23b" review/c002-landed "$BSHA" 23000000-0000-4000-8000-0000000000b1
go23 "23b. RED CONTROL: the row's branch is not on origin, the sha is on origin's master -> GO, 'on origin/master'" \
  "$BSHA" 23000000-0000-4000-8000-0000000000b1 "on origin/master (it landed"
if grep -q 'found locally only' "$T/s/sent.log" "$LOG" "$T/out"; then
  fail "23b. a landed sha is called 'found locally only': $(grep -h 'found locally only' "$T/s/sent.log" "$T/out")"
else pass "23b. a landed sha is never called 'found locally only'"; fi
run
if [[ $(gos) == 1 && $(count "$LOG" '^PASS ') == 1 ]]; then pass "23b. RED CONTROL: the next cron tick sends nothing again"
else fail "23b. retick gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
"${G[@]}" -C "$T/repo" worktree remove --force "$T/wt/c-222"
"${G[@]}" -C "$T/repo" push -q -f origin "$OMASTER:refs/heads/master"; "${G[@]}" -C "$T/repo" update-ref -d refs/heads/c-222-landed
# W3 (g-416): origin unreadable while the row's branch there points elsewhere: no local-only GO
XSHA=$(c23 review/c002-w3 "local tip of the row's branch"); "${G[@]}" -C "$T/repo" push -q origin "$SHA:refs/heads/review/c002-w3"
OURL=$("${G[@]}" -C "$T/repo" remote get-url origin)
"${G[@]}" -C "$T/repo" remote set-url origin "$T/no-such-origin.git"
run23 "23a" review/c002-w3 "$XSHA" 23000000-0000-4000-8000-0000000000a6
"${G[@]}" -C "$T/repo" remote set-url origin "$OURL"
refused "23a. RED CONTROL: git ls-remote origin fails -> rc 5 saying so, never 'found locally only'" $rc 5 "git ls-remote origin failed"

# --- 24. owner-go keywords in quoted text: the instruction text is scanned (SPL-5670) -------------------------
# real lines: SPL-5644's brief lines 13-14 (ENV=prd in its symptom), SPL-5647's brief line 41 ("does not
# apply"), SPL-5670's own brief: its Why quotes the held keywords
# shellcheck disable=SC2016 # the backticks are markdown
for fx in 'SPL-5644 symptom|## What happened (measured by c-003@sat and c-002@sat, 2026-11-15 17:4x-17:52Z, n=2 seats)
- `do_spl_desk_reply` from c-003@sat and then c-002@sat (both claude desks), ENV=prd TENANT_ID=csitea, exited 1 with:
  `spool: hub refused: vendor_cap_exceeded (refused: grok agent cap reached)`

## Do
Fix the exit code; tests green.' \
          'SPL-5647 negated apply|## R7 review (current rule, replaces the round 31 plan'"'"'s waiver text)
Grok is on (round 33 and perf round 10 rows tonight had fresh grok R7 seats), so waiver 1a7c70da does not apply: the holder queues a FRESH cross-vendor reviewer.' \
          'SPL-5670 Why, subheading|## Why
- (b) rc 4: "the author brief names owner-go keyword '"'"'ENV=prd'"'"' and has no Owner-go: line".
### Fixture
- rc 4 on DRY_RUN=0 too.

## What to build
Do not count keywords in quoted text.' \
          'quote and fence|## Do
> the owner: ENV=prd stays mine
Fix the parser.

## What happened
```
ENV=prd DRY_RUN=0 ./run -a do_x
```'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 24000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "24. RED CONTROL: a keyword only in quoted text (${fx%%|*}) passes [4] -> GO" ||
    fail "24. ${fx%%|*} rc=$rc out=$(tail -2 "$T/out")"
done
# shellcheck disable=SC2016 # the backticks are markdown
for fx in 'a backticked prd step|## What happened
ENV=prd failed.

## Do
1. Run `ENV=prd DRY_RUN=0 ./run -a do_x` once.|ENV=prd' \
          'a section after the symptom|## Symptom
none

## Steps
terraform step 030 APPLY, dev then prd|APPLY' \
          'an apply that is not negated|## Do
apply the migration to prd.|apply' \
          'a prd step under Context (W2, SPL-4812 reviewer brief)|## Context
Read the rows with `ENV=prd ./run -a do_spl_db_query` first.

## Steps
Review the diff.|ENV=prd'; do
  reset; IFS='|' read -r name text kw <<<"${fx//$'\n'/$'\037'}"
  abrief c-222 "${text//$'\037'/$'\n'}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 24000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "24. RED CONTROL: an instruction step ($name) still holds" $? 4 "owner-go keyword '$kw'"
done

# --- 25. one review seat, named with and without hand-<box>- (SPL-5670) ----------------------------------------
# SPL-5606/5607/5657/5658: g-374, g-376, g-386, g-388 logged `WAIT ... c002-spl5606-ci50-02-grok-reviewer` (the
# window title) and waited for `hand-sat-c002-spl5606-ci50-02-grok-reviewer`, their own placed brief
reset25() { reset; mkdir -p "$S/dispatch/briefs"; live g-111 c002-x-grok-reviewer; pbrief hand-sat-c002-x-grok-reviewer "$(prose)"; }
reset25
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 25000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(waits) == 0 ]] && grep -qE "^PASS [^ ]+ 25000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "25. RED CONTROL: the only seat (title c002-x-grok-reviewer, brief hand-sat-c002-x-grok-reviewer.md) -> GO, no WAIT" ||
  fail "25. one seat rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset25; live a-333 c002-x-agy-strings
pbrief c002-x-agy-strings "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`${SHA:0:12}\`. Strings only."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 25000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'review seat(s): c002-x-agy-strings\.' "$T/s/sent.log" &&
  pass "25. RED CONTROL: a real second seat that has not answered still WAITs rc 10, for it alone" ||
  fail "25. second seat rc=$rc gos=$(gos) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset25; live a-333 c002-x-agy-strings
pbrief hand-sat-c002-x-agy-strings "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`${SHA:0:12}\`. Strings only."
echo "WAIT 2026-10-28T11:58:00Z 25000000-0000-4000-8000-0000000000aa $TASK c-222 a-333 $SHA c002-x-agy-strings" >>"$LOG"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 25000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "25. a hand-sat-<slug> seat whose PASS is logged WAIT under <slug> has answered -> GO" ||
  fail "25. hand sibling WAIT rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"


# --- 26. a section quoted verbatim from another document (SPL-5696) ------------------------------------------
# real lines: the r59-06 author brief (SPL-5689) lines 37-50 and 61-62 (line 63 shortened); its only keyword is line 45, a read-only
# measurement inside the plan's section 5, quoted under `## R7 review (plan section 5, verbatim)` and the plan's
# own `## 5. Panel ...` heading at the same level: held rc 4 on 2026-11-16 07:20:13Z (HOLD 3517a6bf)
fx26_verbatim=$(cat <<'EOF_FX'
## R7 review (plan section 5, verbatim)

## 5. Panel and reviewers (R7)

- Editor: c-615 (claude, this box). Both seats sign the plan sha (rulebook 3.2).
- **Panel seat:** one seat of another vendor, as rulebook 3.2 asks ("a cross-vendor
  panel"; it names no vendor). agy is the `specs_and_docs` main, but sat has no agy and
  agy is at quota on this box until about 2026-11-13T23:43Z (the brief). Re-read here, n=1:
  `ENV=prd ./run -a do_spl_hub_agent_kinds` -> `prd instance agent kinds: off [qwen],
  paused []` (2026-11-12T23:10:46Z), and the queue places a grok R7 seat tonight
  (`c002-r58-05-grok-reviewer`, `placing`). So the request is a **grok** panel seat,
  either box, now (queued by the holder: ask 4b41e69f); if the holder rules grok out, the plan **waits for agy** after its
  quota resets, and no row starts before. Asked of the dispatch holder on task
  `dispatch-refactor-r33`. The panel seat reviews this plan only, never a row.
Push `review/r59-06-drop-gate-lines-of-r59` first and send the holder that sha; the holder names your reviewer (a fresh grok seat while grok is on; the holder confirms the vendor). Your landing commit carries the review line exactly: `review: <id>@<box> <vendor> PASS <40-char sha> ran: <commands> | read: <output> | log: <id>@<box>:<path>`. Land only on the holder's GO.
## Report
To the dispatch lease holder, kind result: the sha and the review line.
EOF_FX
)
reset; abrief c-222 "$fx26_verbatim"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 26000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "26. RED CONTROL: ENV=prd only in a plan section quoted verbatim (r59-06 brief line 45) passes [4] -> GO" ||
  fail "26. verbatim rc=$rc out=$(tail -2 "$T/out")"
# shellcheck disable=SC2016 # the backticks are markdown
for fx in 'the same step in a task section|## Steps
1. `ENV=prd ./run -a do_spl_hub_agent_kinds` -> read the kinds.' \
          'a section after the quote, same level|## R7 review (plan section 5, verbatim)

## 5. Panel and reviewers (R7)
- the plan text

## Steps
1. `ENV=prd ./run -a do_spl_hub_agent_kinds` -> read the kinds.' \
          'a command in a plan row quoted verbatim (rel-10 brief)|## Your row - plan section 4, verbatim
- **Command:** `cd csi-spl-utl && ENV=prd ./run -a do_cloud_sql_backup_verify`' \
          'a deeper quote ends at the outer level|### Row (verbatim)
- the plan text
## Steps
1. `ENV=prd ./run -a do_spl_hub_agent_kinds` -> read the kinds.' \
          'a prd step under Context, no verbatim heading|## Context
Read the rows with `ENV=prd ./run -a do_spl_db_query` first.

## Steps
Review the diff.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 26000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "26. RED CONTROL: ENV=prd as an instruction step (${fx%%|*}) still holds" $? 4 "owner-go keyword 'ENV=prd'"
done

# --- 27. an owner-go keyword inside a longer name (SPL-5798) --------------------------------------
# line 19 of c-710's r58-07 brief (swept from dispatch/briefs; copied here)
reset; abrief c-222 $'## Do\n\n- Run the orc tests: `spl-spawn-queue`, `apply-gh-runner-cpu-budget`, `spl-lane-map`.'
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 27000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "27. RED CONTROL: \`apply-gh-runner-cpu-budget\` in a list of tests is no keyword -> GO" || fail "27. c-710 line rc=$rc out=$(tail -2 "$T/out")"
reset; abrief c-222 $'## Do\n\nNames only: `apply.sh`, `spl-billing-sa.tst.sh`, `IAM_ROLE`, `x/billing`, `apply_x`, `reapply`.'
# the brief names spl-billing-sa.tst.sh, so ran: names it too (check [12], b52-02)
rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh; bash spl-billing-sa.tst.sh"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh; bash spl-billing-sa.tst.sh')" 27000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "27. apply, IAM, billing joined by -, _, . or / are names -> GO" || fail "27. joined names rc=$rc out=$(tail -2 "$T/out")"
for fx in 'apply|run `terraform apply` for step 016' 'apply|terraform plan, then apply.' 'IAM|Rotate the IAM binding.' \
          'billing|the billing.' 'do-tf-apply|make do-tf-apply'; do
  reset; abrief c-222 $'## Do\n\n'"${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 27000000-0000-4000-8000-000000000003)
  run REVIEW_GO_MSG="$f"; refused "27. control: '${fx#*|}' still holds" $? 4 "owner-go keyword '${fx%%|*}'"
done
# SPL-5820 (bug round 12 row 01): a `/` between two bare words in prose joins no name
for fx in 'IAM|This is an IAM/billing change.' 'apply|Run plan/apply on prd for step 016.' \
          'apply|Run init/plan/apply on prd for step 016.' 'IAM|This is an IAM/billing/SA change.' \
          'apply|Run plan/apply/destroy on prd.'; do
  reset; abrief c-222 $'## Do\n\n1. '"${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 27000000-0000-4000-8000-000000000004)
  run REVIEW_GO_MSG="$f"; refused "27. RED CONTROL: '${fx#*|}' in prose holds" $? 4 "owner-go keyword '${fx%%|*}'"
done
reset; abrief c-222 $'## Do\n\nNames in prose: x/apply.sh, /opt/x/billing, IAM/v1.2.'
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 27000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "27. a path token in prose (leading /, or a . in its last segment) is a name -> GO" || fail "27. prose path rc=$rc out=$(tail -2 "$T/out")"

# --- 28. an owner-go keyword in a prohibition section (SPL-5915) ----------------------------------------
# the SPL-5882 author brief held as rc 4 (hold 77391fda): its one keyword sits under `## Never`
# shellcheck disable=SC2016 # the backticks are markdown
for fx in 'Never|## Never
No terraform, no gcloud IAM write.' \
          'Never, subheading|## Never
### Infra
No terraform, no gcloud IAM write.' \
          "Don't|## Don't
Run \`ENV=prd terraform apply\`." \
          'Do not|## Do not touch
ENV=prd DRY_RUN=0 stays the owner'"'"'s.' \
          'Out of scope|## Out of scope
- the billing export.'; do
  reset; abrief c-222 $'## Do\n\nFix the parser.\n\n'"${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 28000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "28. RED CONTROL: a keyword only in a ${fx%%|*} section passes [4] -> GO" ||
    fail "28. ${fx%%|*} rc=$rc out=$(tail -2 "$T/out")"
done
for fx in 'a Steps section|## Steps
Run ENV=prd terraform apply|apply' \
          'Steps after Never|## Never
No terraform.

## Steps
ENV=prd DRY_RUN=0 ./run -a do_x|ENV=prd' \
          'a higher heading after Never|## Never
No terraform.

# Steps
ENV=prd DRY_RUN=0 ./run -a do_x|ENV=prd'; do
  reset; IFS='|' read -r name text kw <<<"${fx//$'\n'/$'\037'}"
  abrief c-222 "${text//$'\037'/$'\n'}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 28000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "28. control: an instruction step ($name) still holds" $? 4 "owner-go keyword '$kw'"
done

# --- 29. a prohibition in a step is no instruction (b44-01) --------------------------------------------
# spec 181 B7's brief line 32 (under `## Do`) and an R7 reviewer brief's numbered step; copied here
for fx in 'Do|## Do
3. Gates for the trees you touch. No GCP mutation, no prd write, no terraform apply.' \
          'Steps|## Steps
5. Hygiene. Run NO terraform plan or apply, nothing against dev, prd or GCP.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 29000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "29. RED CONTROL: a prohibition in a ${fx%%|*} step passes [4] -> GO" ||
    fail "29. ${fx%%|*} rc=$rc out=$(tail -2 "$T/out")"
done
for fx in '3. Then apply the migration to prd.' '3. apply the migration to prd' '3. do not skip, apply step 053' \
          '3. Check there are no conflicts and apply the migration.' '3. No prd write.
4. apply step 053.'; do
  reset; abrief c-222 $'## Do\n\n'"$fx"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 29000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "29. control: '${fx//$'\n'/ \/ }' still holds" $? 4 "owner-go keyword 'apply'"
done

# --- 30. a conditional apply step still holds (b45-01) -----------------------------------------------
# g-750 N2 on b44-01: `no` + up to three words before `apply` also matched a
# condition written without a comma; a condition word earlier in the clause
# keeps it a keyword
for fx in 'Do|## Do
3. If no errors apply the migration to prd.' \
          'Steps|## Steps
4. When the plan shows no drift apply step 053.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 30000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; refused "30. RED CONTROL: a conditional apply in a ${fx%%|*} step still holds" $? 4 "owner-go keyword 'apply'"
done
for fx in '3. Gates for the trees you touch. No GCP mutation, no prd write, no terraform apply.' \
          '5. Hygiene. Run NO terraform plan or apply, nothing against dev, prd or GCP.' \
          '3. Re-make the change if it does not apply cleanly.' \
          '3. If green, no terraform apply.' '3. No prd write. If green, report.'; do
  reset; abrief c-222 $'## Do\n\n'"$fx"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 30000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "30. control: '$fx' passes [4] -> GO" ||
    fail "30. control '$fx' rc=$rc out=$(tail -2 "$T/out")"
done

# --- 31. a prohibition after a conditional line is no instruction (b46-03) ---------------------------
# a-374 N1 on b45-01: cond ended in `$`, which also matches before a trailing
# newline, so a condition word on the line above reached a column-0 `No`
for fx in 'Do|## Do
3. Check if green
No terraform apply.' \
          'Steps|## Steps
3. Run when ready
no terraform apply.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 31000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "31. RED CONTROL: a prohibition after a conditional ${fx%%|*} line passes [4] -> GO" ||
    fail "31. ${fx%%|*} rc=$rc out=$(tail -2 "$T/out")"
done
for fx in 'Do|## Do
3. If no errors apply the migration to prd.' \
          'Steps|## Steps
4. When the plan shows no drift apply step 053.'; do
  reset; abrief c-222 "${fx#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 31000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "31. control: a same-line conditional apply in a ${fx%%|*} step still holds" $? 4 "owner-go keyword 'apply'"
done

# --- 32. a seat whose title is no slug: its own slug from its worktree branch (SPL-6505) ----------------
# a-565 on sat: title "review human-order actor", branch a-565-c002-r99-01-orc-human-order-actor-agy-reviewer,
# its lifetime brief the placed brief plus the owner orders the spawn appends (so no byte match either)
reset32() {
  reset; rm -rf "${S:?}/g-111"; mkdir -p "$S/agents" "$S/dispatch/briefs" "$S/a-333/lifetime"
  "${G[@]}" -C "$T/repo" worktree remove --force "$T/wt/a-333" 2>/dev/null
  "${G[@]}" -C "$T/repo" branch -qD a-333-c002-x-agy-reviewer 2>/dev/null
  "${G[@]}" -C "$T/repo" worktree add -q -b a-333-c002-x-agy-reviewer "$T/wt/a-333" "$SHA" 2>/dev/null
  printf '{"id":"a-333","title":"review x actor","worktree":"%s","v":1}\n' "${1-$T/wt/a-333}" >"$S/agents/a-333.json"
  pbrief c002-x-agy-reviewer "$(prose)"
  { cat "$S/dispatch/briefs/c002-x-agy-reviewer.md"; printf '\n## Owner orders on these paths\n\n- none\n'; } >"$S/a-333/lifetime/brief.md"
  rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
}
reset32
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 32000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -qE "^PASS [^ ]+ 32000000-0000-4000-8000-000000000001 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "32. RED CONTROL: a seat titled 'review x actor' on branch a-333-c002-x-agy-reviewer is not its own sibling -> GO" ||
  fail "32. own seat rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset32; live g-111 c002-x-grok-reviewer; pbrief c002-x-grok-reviewer "$(prose)"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 32000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) &&
  grep -qE "^WAIT [^ ]+ 32000000-0000-4000-8000-000000000002 $TASK c-222 a-333 $SHA c002-x-agy-reviewer$" "$LOG" &&
  grep -q 'other review seat(s): c002-x-grok-reviewer\.' "$T/s/sent.log" && ! grep -q 'seat(s):.*c002-x-agy-reviewer' "$T/s/sent.log" &&
  pass "32. control: a real second seat still waits (rc 10), the WAIT names it, the reviewer's own slug on the line" ||
  fail "32. second seat rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) sent=$(cat "$T/s/sent.log")"
reset32 ""
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 32000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && pass "32. a record with no worktree: the Placement slug of its lifetime brief is its own (SPL-8981) -> GO" ||
  fail "32. no worktree rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset32 ""; sed -i 's/Placement slug `c002-x-agy-reviewer`\. //' "$S/a-333/lifetime/brief.md"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 32000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 )) && pass "32. control: no worktree and no Placement slug line keeps today's path (rc 10)" ||
  fail "32. no worktree, no slug line rc=$rc out=$(tail -3 "$T/out")"
"${G[@]}" -C "$T/repo" worktree remove --force "$T/wt/a-333" 2>/dev/null

# --- 33. one PASS under two msg ids sends one GO (b48-01) -----------------------------------------------
# a reviewer sent its PASS to the old holder as a result and to the new one as a note: two GOs, two PASS rows
reset
msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" 33000000-0000-4000-8000-000000000001 result >/dev/null
msg 20261028T115810Z g-111@boxa "$(line g-111 grok PASS)" 33000000-0000-4000-8000-000000000002 note >/dev/null
run; rc=$?
(( rc == 0 && $(gos) == 1 && $(holds) == 0 && $(count "$LOG" '^PASS ') == 1 && $(count "$LOG" " action=dedup author=c-222 sha=$SHA$") == 1 )) &&
  grep -q '1 GO(s) sent' "$T/out" &&
  pass "33. RED CONTROL: two copies of one PASS in one tick -> one GO, no hold, one PASS row, one dedup line" ||
  fail "33. one tick rc=$rc gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
n=$(wc -l <"$LOG")
run; rc=$?
(( rc == 0 && $(gos) == 1 && $(wc -l <"$LOG") == n )) && grep -q '0 GO(s) sent' "$T/out" &&
  pass "33. the next tick sends nothing and writes nothing" ||
  fail "33. second tick rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"
f=$(msg 20261028T115820Z g-111@boxa "$(line g-111 grok PASS)" 33000000-0000-4000-8000-000000000003 note)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(holds) == 0 && $(count "$LOG" '^PASS ') == 1 )) &&
  pass "33. RED CONTROL: a third copy by REVIEW_GO_MSG -> rc 0, no GO, no hold" ||
  fail "33. REVIEW_GO_MSG copy rc=$rc gos=$(gos) holds=$(holds) log=$(cat "$LOG") out=$(tail -3 "$T/out")"
f=$(msg 20261028T115825Z g-111@boxa "$(line g-111 grok PASS)" 33000000-0000-4000-8000-000000000004 note)
n=$(wc -l <"$LOG")
run DRY_RUN=1 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(wc -l <"$LOG") == n )) && ! grep -q '^PLAN GO ' "$T/out" &&
  grep -q '^PLAN SKIP msg 33000000-0000-4000-8000-000000000004 (duplicate PASS for c-222 ' "$T/out" &&
  pass "33. RED CONTROL: a dry run on a fourth copy -> PLAN SKIP, no PLAN GO, the log unchanged" ||
  fail "33. dry run rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
echo d >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" commit -qam sha2 && "${G[@]}" -C "$T/repo" push -q -f origin HEAD:refs/heads/review/c002-x
SHA2=$("${G[@]}" -C "$T/repo" rev-parse HEAD)
rbrief g-111 "c-222@boxa (claude), SPL-1" "${SHA2:0:12}"
f=$(msg 20261028T115830Z g-111@boxa "$(SHA=$SHA2 line g-111 grok PASS)" 33000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 2 && $(count "$LOG" '^PASS ') == 2 )) && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA2" "$T/s/sent.log" &&
  pass "33. control: a PASS on a new sha for the same author -> GO" ||
  fail "33. new sha rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"
"${G[@]}" -C "$T/repo" push -q -f origin "$SHA:refs/heads/review/c002-x"

# --- 34. a verbatim code hunk and a DRY_RUN=0 test description are no owner go (b50-01) ---------------
# r03..r05 refactor briefs held rc 4 on "Apply section 1.3's verbatim hunks"
# and on `DRY_RUN=0` naming a check (7 live false holds). The probes are
# rc01-b50.sh's (bug-round-50-plan.md section 4.1): a name control and the 6
# brief lines (want 0), the 42 panel HOLD controls (want 1), all scanned by
# _spl_review_go_owner_go in one shell; the 6 lines and 2 controls also run
# the whole action.
B34="$T/b34" && rm -rf "$B34" && mkdir -p "$B34"
# b34 <label> <want rc> <brief body>: one probe brief, $B34/<want>-<label>.md
b34() { printf '%s\n' "$3" >"$B34/$2-$1.md"; }
b34 ctrl_ident_slug 0 $'## Do\n1. Call `_spl_simple_cron_apply` and `_spl_run_cron_apply` on branch `r05-02-orc-run-cron-apply-wave1`.'
b34 red_r05_01 0 $'## Do\n2. Apply section 1.3'\''s verbatim hunks to ONLY the row'\''s files.\n4. Run standalone `DRY_RUN=0` install/check/remove lifecycle check.'
b34 red_r05_02 0 $'## Do\n2. Apply section 1.4'\''s verbatim hunks to ONLY the row'\''s files.\n4. Run standalone lazy-load `check`-missing and `DRY_RUN=0` install `ok_msg` checks.'
b34 red_r04_01 0 $'## Do\n2. Apply 1.3'\''s verbatim helper, caller, and test hunks to ONLY those 4 files.'
b34 red_r04_02 0 $'## Do\n2. Apply 1.4'\''s verbatim helper, caller, and test hunks to ONLY those 5 files.'
b34 red_r03_01 0 $'## Row\n| 01 | one copy | `DRY_RUN=1` preview log, and `DRY_RUN=0` `ORDERED_BY` check differing in 1 line only | `cd csi-spl-iac && ./run -a do_check_pre_push` |'
b34 red_r03_02 0 $'## Do\n3. standalone `DRY_RUN=0` install `ok_msg` checks covering all three installers.'
b34 ctrl_case24_prd_cmd 1 $'## Do\n1. Run `ENV=prd DRY_RUN=0 ./run -a do_x` once.'
b34 ctrl_backtick_dry_cmd 1 $'## Do\n1. Run `DRY_RUN=0 ./run -a do_spl_issue_update` once.'
b34 ctrl_split_dry_cmd 1 $'## Do\n1. Run `DRY_RUN=0` `./run -a do_x` once.'
b34 ctrl_bare_dry 1 $'## Do\n1. Run with DRY_RUN=0.'
b34 ctrl_tf_apply 1 $'## Do\n1. Run `terraform apply` for step 016.'
b34 ctrl_mig_apply 1 $'## Do\n1. apply the migration to prd.'
b34 ctrl_tf_hunks 1 $'## Do\n1. Apply terraform hunks to step 016.'
b34 ctrl_mig_patch 1 $'## Do\n1. Apply the migration patch now.'
b34 ctrl_patch_to_prd 1 $'## Do\n1. Apply the patch to prd.'
b34 ctrl_w1_cd_run 1 $'## Do\n1. `DRY_RUN=0` `cd csi-spl-iac && ./run -a do_provision`'
b34 ctrl_w1_set_and_run 1 $'## Do\n1. Set `DRY_RUN=0` and run `./run -a do_spl_desk_up`'
b34 ctrl_w1_next_line 1 $'## Do\n1. With `DRY_RUN=0`:\n   `./run -a do_spl_desk_up`'
b34 ctrl_w1_next_blank 1 $'## Do\n1. With `DRY_RUN=0`:\n\n   `cd csi-spl-iac && ./run -a do_provision`'
b34 ctrl_w1_sudo 1 $'## Do\n1. `DRY_RUN=0` `sudo -u x ./run -a do_x`'
b34 ctrl_w1_python_prd 1 $'## Do\n1. `DRY_RUN=0` `python3 x.py --prd`'
b34 ctrl_w1_patch_dev_prd 1 $'## Do\n1. Apply the patch on dev and prd.'
b34 ctrl_w1_tfvars_patch 1 $'## Do\n1. Apply the tfvars patch for step 016.'
b34 ctrl_w1_sql_hunks 1 $'## Do\n1. Apply the SQL hunks to the live database.'
b34 ctrl_w1_schema_patch 1 $'## Do\n1. Apply the schema patch to the hub database.'
b34 ctrl_w1_2col_table 1 $'## Do\n| `DRY_RUN=0` | `cd csi-spl-iac && ./run -a do_provision` |'
b34 ctrl_w2_4col_next_cell 1 $'## Do\n| 01 | prd write | `DRY_RUN=0` | `cd csi-spl-iac && ./run -a do_spl_desk_up` |'
b34 ctrl_w2_prev_line_cmd 1 $'## Do\n1. Run `cd csi-spl-orc && ./run -a do_spl_desk_up` once as a dry run.\n2. Then run it again with `DRY_RUN=0`.'
b34 ctrl_w2_direct_script 1 $'## Do\n1. `DRY_RUN=0` `csi-spl-orc/src/bash/scripts/box-disk-sweep.sh`'
b34 ctrl_w2_prose_write 1 $'## Do\n1. Re-run the same action with `DRY_RUN=0` to write the hub.'
b34 ctrl_w3_and_test 1 $'## Do\n1. Re-run the same action with `DRY_RUN=0` and test the hub.'
b34 ctrl_w3_so_check 1 $'## Do\n1. Re-run it with `DRY_RUN=0` so the check passes.'
b34 ctrl_w3_for_cases 1 $'## Do\n1. Write the prd rows with `DRY_RUN=0` for all cases.'
b34 ctrl_w3_repeat_test 1 $'## Do\n1. Run `cd csi-spl-orc && ./run -a do_spl_desk_up` as a dry run.\n2. Then repeat with `DRY_RUN=0` and test it.'
b34 ctrl_w4_when_tests 1 $'## Do\n1. Re-run the action with `DRY_RUN=0` when tests pass.'
b34 ctrl_w4_after_checks 1 $'## Do\n1. Re-run the action with `DRY_RUN=0` after checks pass.'
b34 ctrl_w4_before_check 1 $'## Do\n1. Write the hub with `DRY_RUN=0` before every check.'
b34 ctrl_w5_do_action 1 $'## Do\n1. Run it with `DRY_RUN=0` `do_spl_lane_issue` test.'
b34 ctrl_w5_env_dev 1 $'## Do\n1. Re-run with `DRY_RUN=0` `ENV=dev` check.'
b34 ctrl_w5_install_test 1 $'## Do\n1. Re-run the cron install with `DRY_RUN=0` install test.'
b34 ctrl_w5_dev_prd 1 $'## Do\n1. Write the rows with `DRY_RUN=0` dev/prd check.'
b34 ctrl_w5_script_path 1 $'## Do\n1. Run `DRY_RUN=0` `bin/sweep.sh` check on the box.'
b34 ctrl_w6_psql 1 $'## Do\n1. Run it with `DRY_RUN=0` `psql` check.'
b34 ctrl_w6_make 1 $'## Do\n1. Re-run with `DRY_RUN=0` `make` test.'
b34 ctrl_w6_sudo 1 $'## Do\n1. Re-run with `DRY_RUN=0` `sudo` check.'
b34 ctrl_w6_prd 1 $'## Do\n1. Write it with `DRY_RUN=0` `PRD` check.'
b34 ctrl_w6_live_hub 1 $'## Do\n1. Write it with `DRY_RUN=0` `live_hub` check.'
b34 ctrl_w6_lifecycle 1 $'## Do\n1. Run the cron with `DRY_RUN=0` lifecycle test.'
# shellcheck disable=SC2016 # the script is single-quoted on purpose
env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97
  for b in "$2"/*.md; do _spl_review_go_owner_go "$b" c-002 >/dev/null; r=$?; echo "$(basename "$b" .md) $r"; done' _ "$FUNC" "$B34" >"$T/b34.out" 2>&1
bad=$(awk '{ split($1, w, "-"); if (w[1] != $2) print }' "$T/b34.out")
n=$(wc -l <"$T/b34.out")
[[ -z "$bad" && $n == 49 ]] &&
  pass "34. RED CONTROL: the 6 brief lines and the name control pass the owner-go scan, the 42 HOLD controls hold" ||
  fail "34. scan n=$n (want 49), wrong: ${bad:-none} out=$(head -c 600 "$T/b34.out")"
for p in red_r05_01 red_r05_02 red_r04_01 red_r04_02 red_r03_01 red_r03_02; do
  reset; abrief c-222 "$(cat "$B34/0-$p.md")"
  # red_r03_01's row names do_check_pre_push, so ran: names it too (check [12], b52-02)
  rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh; ./run -a do_check_pre_push"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh; ./run -a do_check_pre_push')" 34000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "34. RED CONTROL: the $p brief line passes [4] -> GO" ||
    fail "34. $p rc=$rc out=$(tail -2 "$T/out")"
done
for p in 'Apply|ctrl_w1_sql_hunks' 'DRY_RUN=0|ctrl_w2_4col_next_cell'; do
  reset; abrief c-222 "$(cat "$B34/1-${p#*|}.md")"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 34000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "34. control: ${p#*|} still holds" $? 4 "owner-go keyword '${p%%|*}'"
done

# --- 35. the owner-go actions by their ./run -a names (b51-03) ------------------------------------------
# The fixed list named the make targets do-provision / do-tf-apply only, so a
# Do step running `./run -a do_provision`, `do_tf_apply` or `do_spl_desk_up`
# (each with its prefix family, panel N5) passed with no Owner-go line.
# The probes are rc03-b51.sh's (bug-round-51-plan.md section 4.3).
A35='do_spl_desk_up do_spl_desk_up_all do_provision do_provision_firebase_dns do_tf_apply do_tf_apply_target'
for a in $A35; do
  kw=do_spl_desk_up; [[ $a == do_provision* ]] && kw=do_provision; [[ $a == do_tf_apply* ]] && kw=do_tf_apply
  reset; abrief c-222 $'## Do\n1. Run `cd csi-spl-orc && ./run -a '"$a"$'`.'
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 35000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; refused "35. RED CONTROL: ./run -a $a in a Do step with no Owner-go line" $? 4 "owner-go keyword '$kw'"
done
reset
abrief c-222 "## Do"$'\n'"$(for a in $A35; do printf '1. Run `./run -a %s`.\n' "$a"; done)"$'\nOwner-go: 4b8ef139-0000-4000-8000-000000000035'
msg 20261028T110000Z HUM-10 "go for the provision" 4b8ef139-0000-4000-8000-000000000035 note archive >/dev/null
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 35000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "35. control: the six actions with an Owner-go HUM-10 message -> GO" ||
  fail "35. owner-go ok rc=$rc out=$(tail -3 "$T/out")"
for c in 'Never|## Never\nNever run %s.\n## Do\n1. Fix the unit test.' \
  'Why|## Why\nObserved after %s ran.\n## Do\n1. Fix the log format.' \
  'fenced under Evidence|## Evidence\n```bash\n./run -a %s\n```\n## Do\n1. Fix the parser.'; do
  reset; body=""
  for a in $A35; do body+="$(printf "${c#*|}" "$a")"$'\n'; done
  abrief c-222 "$body"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 35000000-0000-4000-8000-000000000003)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "35. control: the six actions only in ${c%%|*} -> GO" ||
    fail "35. ${c%%|*} rc=$rc out=$(tail -3 "$T/out")"
done

# --- 36. the author brief's tests in ran: (b52-02, rulebook C4) ----------------------------------------
# GO d8bfb277 (a-099) and GO 245ec817 (a-113) went out on review lines whose
# ran: lacked the brief's do_check_pre_push / PRE_PUSH_TIER=full. The probes
# are rc02-b52.sh's (bug-round-52-plan.md section 4.2) plus panel N6.
C36_LOG='node --test foo.test.mjs; bash csi-spl-orc/src/bash/tests/foo.tst.sh; bash bar.tst.sh; bash own.tst.sh; bash test-y1.sh; bash rc01-b52.sh; bash rc02-b52.sh; bash rc01-b51.sh; shellcheck -S warning a.sh; PRE_PUSH_TIER=full ./run -a do_check_pre_push; ./run -a do_check_pre_push_lint'
C36_DO=$'## Do\n1. Run `bash own.tst.sh` and `cd csi-spl-iac && ./run -a do_check_pre_push`.\n'
# c36 <brief> <ran> [read]: case 36's review of the author brief; rc returned
c36() {
  local l
  reset; abrief c-222 "$1"; rlog g-111 "$C36_LOG"
  l="$(line g-111 grok PASS "$2")" && l="${l/| read: 1 PASS 0 failures |/| read: ${3:-1 PASS 0 failures} |}"
  f=$(msg 20261028T115900Z g-111@boxa "$l" 36000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"
}
for p in \
  "round row: rc / tst / shellcheck|rc01-b52.sh, bar.tst.sh, shellcheck|"$'## Do\n1. Run `bash rc01-b52.sh <sha>`, `foo.tst.sh`, `bar.tst.sh`, `shellcheck -S warning a.sh` and `do_check_pre_push`.'"|bash foo.tst.sh; ./run -a do_check_pre_push|" \
  "test-*.sh named, *.inc.sh not|test-y1.sh|${C36_DO}"$'2. Run `bash test-y1.sh`; it sources `spool-env.inc.sh`.'"|bash own.tst.sh; ./run -a do_check_pre_push|" \
  "a plain read: mention|own.tst.sh|${C36_DO}|bash foo.tst.sh|checked the brief naming own.tst.sh" \
  "NOT RUN with no why|own.tst.sh|${C36_DO}|bash foo.tst.sh|NOT RUN own.tst.sh" \
  "N6: another round's rc01-b51.sh on a b52-02 brief|rc01-b51.sh|"$'# Lane brief: b52-02-orc-x\n## Do\n1. Run `bash rc02-b52.sh <sha>`, the other round\'s red control `bash rc01-b51.sh <sha>` and `bash own.tst.sh`.'"|bash own.tst.sh; bash rc02-b52.sh|"; do
  rd="${p##*|}" rest="${p%|*}" ran="${rest##*|}" rest="${rest%|*}"
  lbl="${rest%%|*}" rest="${rest#*|}" miss="${rest%%|*}" brief="${rest#*|}"
  c36 "$brief" "$ran" "$rd"; refused "36. RED CONTROL: $lbl -> rc 12" $? 12 "misses brief-named test(s) (C4): $miss$"
done
for p in \
  "all present|"$'## Do\n1. Run `bash rc01-b52.sh <sha>`, `foo.tst.sh`, `bar.tst.sh`, `shellcheck -S warning a.sh` and `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.'"|bash rc01-b52.sh; bash foo.tst.sh; bash bar.tst.sh; shellcheck -S warning a.sh; PRE_PUSH_TIER=full ./run -a do_check_pre_push|" \
  "NOT RUN <item>: <why> in read:|${C36_DO}|bash foo.tst.sh|NOT RUN own.tst.sh: reviewer box lacks local pg" \
  "a-099: the author's gate, do_check_pre_push_lint only (SPL-8797)|"$'## Do\n1. Run `node --test foo.test.mjs` and `cd csi-spl-iac && ./run -a do_check_pre_push`.'"|node --test foo.test.mjs ; do_check_pre_push_lint ; do_check_dist_hygiene|" \
  "a-113: the author's gate, no PRE_PUSH_TIER=full (SPL-8797)|"$'## Do\n1. `bash own.tst.sh`.\n2. `cd csi-spl-iac && ./run -a do_check_pre_push`; this row touches the store/hub: run it with PRE_PUSH_TIER=full.'"|bash own.tst.sh; cd csi-spl-iac && ./run -a do_check_pre_push|" \
  "a sibling row's rc02-b52.sh on a b52-01 brief|"$'# Lane brief: b52-01-wui-x\n## Do\n1. Run `bash rc01-b52.sh <sha>`, `bash own.tst.sh` and `do_check_pre_push`. Plan also has b52-02 (`rc02-b52.sh`).'"|bash rc01-b52.sh; bash own.tst.sh; ./run -a do_check_pre_push|" \
  "a name after NOT|${C36_DO}"$'2. Edit a.sh, NOT `bar.tst.sh`.'"|bash own.tst.sh; ./run -a do_check_pre_push|" \
  "a name under Never|${C36_DO}"$'## Never\n- `bar.tst.sh` on the live spool root.'"|bash own.tst.sh; ./run -a do_check_pre_push|" \
  "a name under Files you must NOT touch|${C36_DO}"$'## Files you must NOT touch\n- `csi-spl-orc/src/bash/tests/bar.tst.sh`'"|bash own.tst.sh; ./run -a do_check_pre_push|" \
  "an If line's PRE_PUSH_TIER=full|${C36_DO}"$'2. If change 3 needs a migration, run it with PRE_PUSH_TIER=full.'"|bash own.tst.sh; ./run -a do_check_pre_push|"; do
  lbl="${p%%|*}" rd="${p##*|}" rest="${p%|*}" ran="${rest##*|}" brief="${rest#"$lbl|"}" brief="${brief%"|$ran"}"
  c36 "$brief" "$ran" "$rd"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "36. control: $lbl -> GO" || fail "36. $lbl rc=$rc out=$(tail -3 "$T/out")"
done
# a DOCS-ONLY sha (ran: none) needs no test: check [12] is skipped
idx="$T/c36.idx" old="$SHA"
GIT_INDEX_FILE="$idx" "${G[@]}" -C "$T/repo" read-tree origin/master
GIT_INDEX_FILE="$idx" "${G[@]}" -C "$T/repo" update-index --add --cacheinfo "100644,$(echo d | "${G[@]}" -C "$T/repo" hash-object -w --stdin),n.md"
SHA=$("${G[@]}" -C "$T/repo" commit-tree -p origin/master -m docs "$(GIT_INDEX_FILE="$idx" "${G[@]}" -C "$T/repo" write-tree)")
"${G[@]}" -C "$T/repo" push -q -f origin "$SHA:refs/heads/review/c002-x"
c36 "$C36_DO" "none"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "36. control: a DOCS-ONLY sha (ran: none), the brief naming tests -> GO" ||
  fail "36. DOCS-ONLY rc=$rc out=$(tail -3 "$T/out")"
SHA="$old" && "${G[@]}" -C "$T/repo" push -q -f origin "$SHA:refs/heads/review/c002-x"

# --- 37. owner-go false holds and C4 headings / rc suffixes (b53-01) -----------------------------------
# The probes are rc01-b53.sh's (bug-round-53-plan.md section 4.1): 7 red
# probes held (or dropped a test) on 3308d118f; the 11 controls must hold,
# and so must R7 W1's: a second `-a` after do_rdb_migration_next.
# r37 <og|c4> <name> <want rc> <body> [token]: one probe, run on the function
r37() {
  local bf="$T/c37-$2.md" out got=0
  printf '%s\n' "$4" >"$bf"
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  if [[ $1 == og ]]; then
    out="$(env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97; _spl_review_go_owner_go "$2" c-002' _ "$FUNC" "$bf" 2>&1)" || got=$?
  else
    out="$(env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97; _spl_review_go_c4_missing "$2" "$3"' _ "$FUNC" "$bf" "$L37" 2>&1)" || got=$?
  fi
  [[ $got == "$3" && $out == *"${5:-}"* ]] && pass "${R37_CASE:-37}. $2 ($1) -> rc $3" ||
    fail "${R37_CASE:-37}. $2 ($1) rc=$got (want $3) out=$(head -c 300 <<<"$out")"
}
L37='review: a-537@sat agy PASS 0123456789abcdef0123456789abcdef01234567 ran: bash own.tst.sh | read: ok | log: a-537@sat:/tmp/x'
reset
r37 og red_at_brief_time 0 $'# Lane brief: b51-01\n## Do\n1. Fix the bug.\n## At brief time (2026-11-26)\n- b51-03 must land before the round-52 `DRY_RUN=0` item.'
r37 og red_at_queue_time 0 $'# Lane brief: x\n## Do\n1. Fix the bug.\n## At queue time\n- Note: unrelated `DRY_RUN=0` item queued.'
r37 og red_lane_map_clearance 0 $'# Lane brief: x\n## Do\n1. Fix the bug.\n## Lane-map clearance\n- `ENV=prd` lane c-1 is off these files.'
r37 og red_hunk_unrelated_live 0 $'# Lane brief: r08-01\n## Do\n2. Apply the plan\'s verbatim hunks to ONLY the row\'s files. Any control that drives tmux uses a scratch socket only, never the box\'s live tmux server.'
r37 og red_rdb_migration_next 0 $'# Lane brief: s187-s1\n## Do\n1. Claim the migration number with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`.'
r37 og red_n1_og_not_yours 0 $'# Lane brief: x\n## Do\n1. Edit a.sh.\n## Files NOT to touch\n- `DRY_RUN=0` in b.sh\n## NOT your files\n- apply in c.sh\n## Not yours (b52)\n- `ENV=prd` in d.sh'
r37 c4 red_n1_c4_never_headings 0 $'# Lane brief: b53-01\n## Do\n1. Run `bash own.tst.sh`.\n## Files NOT to touch\n- `bad1.tst.sh`\n## NOT your files\n- `bad2.tst.sh`\n## Not yours (sibling)\n- `bad3.tst.sh`'
r37 c4 red_n2_c4_non_br_rc_suffix 1 $'# Lane brief: b52-02-orc-x\n## Do\n1. Run `bash own.tst.sh`, `bash rc01-p19.sh <sha>`, and `bash rc01-foo.sh <sha>`.' "rc01-p19.sh, rc01-foo.sh"
r37 og ctrl_real_dry_run_holds 1 $'# Lane brief: x\n## Do\n1. Run `DRY_RUN=0 ./run -a do_spl_desk_up`.' "'DRY_RUN=0'"
r37 og ctrl_rdb_plus_prd_holds 1 $'# Lane brief: x\n## Do\n1. Run `DRY_RUN=0 ./run -a do_rdb_migration_next && ENV=prd ./run -a do_tf_apply`.' "'ENV=prd'"
r37 og ctrl_rdb_multi_action_holds 1 $'# Lane brief: x\n## Do\n1. Run `cd csi-spl-orc && IDENTITY_RESTORE_IDS=c-123 DRY_RUN=0 ./run -a do_rdb_migration_next -a do_spl_agent_identity_restore`.' "'DRY_RUN=0'"
r37 og ctrl_rdb_extra_arg_holds 1 $'# Lane brief: x\n## Do\n1. Run `DRY_RUN=0 ./run -a do_rdb_migration_next --actions do_gcp_project_delete`.' "'DRY_RUN=0'"
r37 og red_rdb_migration_next_eol 0 $'# Lane brief: x\n## Do\n1. Claim the number: DRY_RUN=0 ./run -a do_rdb_migration_next'
r37 og ctrl_hunk_live_same_sentence_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks to the live prd database.'
r37 og ctrl_hunk_later_sentence_live_prd_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks. Then roll them out on the live prd database.'
r37 og ctrl_hunk_eg_live_prd_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks to e.g. the live prd database.'
r37 og ctrl_hunk_positive_live_tmux_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks to the live tmux server.'
r37 og ctrl_hunk_not_then_prd_live_tmux_holds 1 $'# Lane brief: x\n## Do\n1. Apply the verbatim hunks, do not wait, then run on prd in the live tmux pane.'
r37 og ctrl_hunk_no_delay_prod_db_live_tmux_holds 1 $'# Lane brief: x\n## Do\n1. Apply the plan\'s verbatim hunks with no delay to the prod db via the live tmux.'
r37 og ctrl_not_yours_to_skip_holds 1 $'# Lane brief: x\n## Not yours to skip: do these\n1. Run `DRY_RUN=0 ./run -a do_spl_desk_up`.'
r37 og ctrl_not_yours_colon_holds 1 $'# Lane brief: x\n## Not yours: do these\n1. Run `DRY_RUN=0 ./run -a do_spl_desk_up`.'
r37 c4 ctrl_same_round_sibling_rc_ok 0 $'# Lane brief: b52-02-orc-x\n## Do\n1. Run `bash own.tst.sh`. Note: row 01 uses `rc01-b52.sh` and `rc01.sh`.'

# --- 38. an agy fallback review seat on a claude-* model, claude author (SPL-6757) ---------------------
reset
rbrief a-444 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; rlog a-444 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
printf '{"at":"%s","model":"claude-sonnet-5-5-high","effective_vendor":"claude","review":true,"why":"a review seat (owner d3d760e2): x"}\n' "$NOW" \
  >"$S/a-444/lifetime/agy-fallback.json"
f=$(msg 20261028T115900Z a-444@boxa "$(line a-444 claude PASS)" 38000000-0000-4000-8000-000000000038)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log"; then
  pass "38. an agy fallback seat's claude-model PASS on a claude author's row: GO (owner d3d760e2)"
else fail "38. rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -4 "$T/out")"; fi

# --- 39. a NOT list after its object (SPL-6838) ---------------------------------------------------------
# REVIEW-GO HOLD rc 12 ee173654: the p21-01 brief's Files line named row 02's
# tests only inside `NOT row 02's files (...)`; C4 read them as brief tests.
L39='- Files: `spool-client.mjs`, `own.tst.sh`. NOT row 02'"'"'s files (`error-journal-format.mjs`, `error-journal.mjs`, `error-journal.test.mjs`, `display-version.test.mjs`, `error-journal-view-lazy.test.mjs`).'
B39=$'# Lane brief: p21-01-wui-x\n## Do\n1. Run `bash own.tst.sh`.\n'
R37_CASE=39
r37 c4 red_not_object_paren_list 0 "$B39$L39"
r37 c4 red_not_touch_object_paren_list 0 "$B39"$'- Do not touch row 02\'s files (`x.test.mjs`).'
r37 c4 red_not_object_colon_list 0 "$B39"$'- NOT row 02 files: `a.mjs`, `x.test.mjs` and `y.test.mjs`.'
r37 c4 red_not_name_run 0 "$B39"$'- Edit a.sh, NOT `a.mjs`, `x.test.mjs`.'
r37 c4 ctrl_same_line_without_not 1 "$B39${L39/NOT /}" "error-journal.test.mjs, display-version.test.mjs, error-journal-view-lazy.test.mjs"
r37 c4 ctrl_not_only_paren 1 "$B39"$'- Run not only lint (`x.test.mjs`).' "x.test.mjs"
r37 c4 ctrl_not_then_next_sentence 1 "$B39"$'- Edit a.sh, NOT `a.sh`. Run (`x.test.mjs`).' "x.test.mjs"
r37 c4 ctrl_w1_not_skip_paren 1 "$B39"$'- Do not skip the tests (`x.test.mjs`).' "x.test.mjs"
r37 c4 ctrl_w1_never_merge_without_paren 1 "$B39"$'- Never merge without (`y.tst.sh`).' "y.tst.sh"
r37 c4 ctrl_w1_except_when_paren 1 "$B39"$'- Except when the suite fails (`x.test.mjs`).' "x.test.mjs"
r37 c4 ctrl_w2_not_edit_colon 1 "$B39"$'- Do not edit a.sh: `x.test.mjs` is the one.' "x.test.mjs"

# --- 40. a conditional parenthetical names no required test (SPL-6843) ----------------------------------
# REVIEW-GO HOLD rc 12 6b9cb289: the s162 brief's Gates line put
# `(PRE_PUSH_TIER=full if it touches the store)` after the suite; C4 required it.
L40='5. Gates: `bash csi-spl-api/src/bash/tests/run-all-tests.sh` (PRE_PUSH_TIER=full if it touches the store); `bash own.tst.sh`.'
R37_CASE=40
r37 c4 red_cond_paren_pre_push_tier 0 "$B39$L40"
r37 c4 red_cond_paren_only_when_test 0 "$B39"$'- Gates: `bash own.tst.sh` (`bash x.tst.sh` only when it touches the store).'
r37 c4 ctrl_paren_pre_push_tier_is_the_authors 0 "$B39${L40/ if it touches the store/}"
r37 c4 ctrl_same_test_unconditional_paren 1 "$B39"$'- Gates: `bash own.tst.sh` (`bash x.tst.sh` for the store).' "x.tst.sh"
r37 c4 ctrl_same_test_unconditional_bare 1 "$B39"$'- Gates: `bash own.tst.sh`, `bash x.tst.sh`.' "x.tst.sh"
r37 c4 ctrl_condition_outside_paren 1 "$B39"$'- If it touches the store, run (`bash x.tst.sh`).' "x.tst.sh"
r37 c4 ctrl_unconditional_sentence_beside_cond_paren 1 "$B39"$'- Gates: `bash own.tst.sh` (Run `bash x.tst.sh`. If the store changes, also note it.)' "x.tst.sh"
r37 c4 red_cond_sentence_beside_unconditional_paren 0 "$B39"$'- Gates: `bash own.tst.sh` (Run `bash own.tst.sh`; `bash y.tst.sh` if the store changes.)'

# --- 41. a fenced step is scanned, the rdb strip stops at a second action (b54-02) ----------------------
# The probes are rc02-b54.sh's (bug-round-54-plan.md section 4.2): a fenced
# `ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up` under Do was rc 0, a GO with no
# owner go; `do_rdb_migration_next, -a do_x` stripped DRY_RUN=0 while ./run
# ran do_x under it (c-887@sat N4).
R37_CASE=41
r37 og red_fence_desk_up 1 $'# Lane brief\n## Do\n1. Run this:\n```bash\ncd csi-spl-orc && ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up\n```' "'ENV=prd'"
r37 og red_tilde_tf_apply 1 $'# Lane brief\n## Steps\n~~~\ncd csi-spl-orc && ENV=dev STEP=020 make do-tf-apply\n~~~' "'do-tf-apply'"
r37 og red_fence_bare 1 $'# Lane brief\n```\nENV=prd ./run -a do_gcp_project_delete\n```' "'ENV=prd'"
r37 og red_n4_comma 1 $'# Lane brief\n## Do\n1. `DRY_RUN=0 ./run -a do_rdb_migration_next, -a do_gcp_project_delete`' "'DRY_RUN=0'"
r37 og red_n4_dot 1 $'# Lane brief\n## Do\n1. `DRY_RUN=0 ./run -a do_rdb_migration_next. -a do_gcp_project_delete`' "'DRY_RUN=0'"
r37 og red_n4_comma_actions 1 $'# Lane brief\n## Do\n1. DRY_RUN=0 ./run -a do_rdb_migration_next, --actions do_x' "'DRY_RUN=0'"
r37 og ctrl_fence_in_evidence 0 $'# Lane brief\n## Evidence\n```\nENV=prd DRY_RUN=0 ./run -a do_spl_desk_up -> rc 4\n```\n## Do\n1. Fix the file.'
r37 og ctrl_fence_in_never 0 $'# Lane brief\n## Never\n```\nENV=prd terraform apply\n```\n## Do\n1. Fix the file.'
r37 og ctrl_fence_in_verbatim 0 $'# Lane brief\n## Plan row (verbatim)\n```\nmake do-tf-apply\n```\n## Report\nsay done'
r37 og ctrl_fence_test_run 0 $'# Lane brief\n## Do\n```bash\nbash csi-spl-orc/src/bash/tests/spl-review-go.tst.sh\n```'
r37 og ctrl_fence_rdb_claim 0 $'# Lane brief\n## Do\n```\ncd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next\n```'
r37 og ctrl_rdb_sentence_end 0 $'# Lane brief\n## Do\n1. Take the number: DRY_RUN=0 ./run -a do_rdb_migration_next.'
r37 og ctrl_rdb_comma_prose 0 $'# Lane brief\n## Do\n1. Take it with DRY_RUN=0 ./run -a do_rdb_migration_next, then write the file.'
r37 og ctrl_inline_desk_up_holds 1 $'# Lane brief\n## Do\n1. Run `ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up`' "'ENV=prd'"

# --- 42. a name before sentence punctuation, a hyphenated if / when (SPL-6857) -------------------------
# c-578: `Run bash x.tst.sh.` (no backticks, the full stop after it) and a
# ( ) holding `when-ready` / `--only-if-changed` let a ran: without x.tst.sh
# pass C4 (rc 0, a false PASS).
R37_CASE=42 L42="$L37"
r37 c4 red_name_before_full_stop 1 "$B39"$'- Run bash x.tst.sh.' "x.tst.sh"
r37 c4 red_when_ready_paren 1 "$B39"$'- Gates: (`bash x.tst.sh`, the when-ready gate)' "x.tst.sh"
r37 c4 red_only_if_changed_paren 1 "$B39"$'- Gates: (run `bash x.tst.sh --only-if-changed`)' "x.tst.sh"
r37 c4 ctrl_name_before_comma_semicolon_colon_paren 1 "$B39"$'- Run bash a.tst.sh, b.tst.sh; then c.tst.sh: and (d.tst.sh).' "a.tst.sh, b.tst.sh, c.tst.sh, d.tst.sh"
r37 c4 ctrl_longer_token_is_no_name 0 "$B39"$'- Keep x.tst.sh.bak and dir/x.tst.sh./y as they are.'
r37 c4 ctrl_cond_underscore_word_is_no_cond 1 "$B39"$'- Gates: (`bash x.tst.sh` for the only_if_changed run)' "x.tst.sh"
L37="${L42/ran: bash own.tst.sh/ran: bash own.tst.sh, bash x.tst.sh}"
r37 c4 ctrl_ran_holds_it 0 "$B39"$'- Run bash x.tst.sh.'
L37="${L42/ran: bash own.tst.sh/ran: bash own.tst.sh, bash x.tst.sh.}"
r37 c4 ctrl_ran_holds_it_before_full_stop 0 "$B39"$'- Run bash x.tst.sh.'
L37="${L42/ran: bash own.tst.sh/ran: bash own.tst.sh, bash x.tst.sh.bak}"
r37 c4 ctrl_ran_longer_token_misses 1 "$B39"$'- Run bash x.tst.sh.' "x.tst.sh"
L37="$L42"
unset R37_CASE

# --- 43. a docs-only land request: GO without PASS, R7 after the land (SPL-6924) ---------------------------
BASE43=$("${G[@]}" -C "$T/repo" rev-parse "$SHA^")
"${G[@]}" clone -q "$T/origin.git" "$T/repo2" 2>/dev/null
# dcommit <branch> <subject> <path=line>...: one commit on the base in a second
# clone, pushed to origin as <branch> (review-go fetches it); prints its sha
dcommit() {
  local b="$1" m="$2" kv
  shift 2
  "${G[@]}" -C "$T/repo2" checkout -q --detach "$BASE43"
  for kv in "$@"; do
    mkdir -p "$(dirname "$T/repo2/${kv%%=*}")" && printf '%s\n' "${kv#*=}" >"$T/repo2/${kv%%=*}"
    "${G[@]}" -C "$T/repo2" add "${kv%%=*}"
  done
  "${G[@]}" -C "$T/repo2" commit -qm "$m" && "${G[@]}" -C "$T/repo2" push -q origin "HEAD:refs/heads/$b"
  "${G[@]}" -C "$T/repo2" rev-parse HEAD
}
D43=$(dcommit review/c222-docs "docs(orc, SPL-1): the runbook says why" csi-spl-doc/doc/md/x.md="a fix" README.md="b fix")
# dmsg <id> <sha> <branch> [from] [line]: the author's docs-only request; prints its path
dmsg() { msg 20261028T115900Z "${4:-c-222@boxa}" "${5:-docs-only: c-222@boxa $2 $3}" "$1"; }
reset
f=$(dmsg 43000000-0000-4000-8000-000000000001 "$D43" review/c222-docs)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 ]] && ! grep -q '^PASS ' "$LOG" &&
  grep -qF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $D43 (docs-only" "$T/s/sent.log" &&
  grep -qxE "POSTLAND 20[0-9-]+T[0-9:]+Z 43000000-0000-4000-8000-000000000001 $TASK c-222 $D43 due=2026-10-28T13:00:00Z n=1" "$LOG" &&
  [[ $(holds) == 0 ]]; then
  pass "43. GREEN: a docs-only sha -> GO without PASS, POSTLAND due 1 h later (n=1), the seat placed after the land (case 44)"
else fail "43. docs-only GO rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(count "$LOG") == 1 ]] && pass "43. the cron tick reads the request once: no second GO" ||
  fail "43. resent rc=$rc gos=$(gos) log=$(cat "$LOG")"
rbrief g-111 "c-222@boxa (claude), SPL-1" "${D43:0:12}"
sed -i 's#review/c002-x#review/c222-docs#' "$S/g-111/lifetime/brief.md"
SHA0=$SHA SHA=$D43
f=$(msg 20261028T115930Z g-111@boxa "$(line g-111 grok PASS)" 43000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qE "^PASS [^ ]+ 43000000-0000-4000-8000-000000000002 $TASK c-222 g-111 $D43$" "$LOG" &&
  grep -q 'no second GO' "$T/out"; then
  pass "43. the post-land R7 PASS -> the PASS row (accepted-close reads it), no second GO"
else fail "43. post-land PASS rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
f=$(msg 20261028T115940Z g-111@boxa "$(line g-111 grok FAIL)" 43000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && grep -qE "review-go 43000000-0000-4000-8000-000000000003 action=refused rc=1 .*POSTLAND\): revert it" "$LOG" &&
  pass "43. the post-land R7 FAIL -> held, the note says revert (the weekly count greps it)" ||
  fail "43. post-land FAIL rc=$rc log=$(cat "$LOG")"
SHA=$SHA0
n=2
for ext in sh go vue; do
  n=$((n + 1))
  d=$(dcommit "review/c222-code-$ext" "docs(orc, SPL-1): text" csi-spl-doc/doc/md/x.md="a" "csi-spl-orc/x.$ext"="b")
  reset; f=$(dmsg "43000000-0000-4000-8000-00000000001$n" "$d" "review/c222-code-$ext")
  run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a docs-only request on a sha that also touches a .$ext needs its PASS" $? 13 "outside \*.md and csi-spl-doc/"
done
d=$(dcommit review/c222-doc-sh "docs(orc, SPL-1): text" csi-spl-doc/doc/md/x.md="a" csi-spl-doc/src/bash/tests/x.tst.sh="b")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000016 "$d" review/c222-doc-sh)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a .sh under csi-spl-doc/ needs its PASS (R7 c-032 W1)" $? 13 "touches csi-spl-doc/src/bash/tests/x.tst.sh (mode"
"${G[@]}" -C "$T/repo2" checkout -q --detach "$BASE43"
ln -s ../csi-spl-orc/x.sh "$T/repo2/link.md" && "${G[@]}" -C "$T/repo2" add link.md
"${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): a link" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:refs/heads/review/c222-link
d=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
reset; f=$(dmsg 43000000-0000-4000-8000-000000000017 "$d" review/c222-link)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a symlink named .md needs its PASS (R7 c-032 N5)" $? 13 "touches link.md (mode 000000 -> 120000)"
d=$(dcommit review/c222-feat "feat(orc, SPL-1): text" csi-spl-doc/doc/md/x.md="a")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000018 "$d" review/c222-feat)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a feat( subject on a docs-only sha needs its PASS (R7 c-032 W2)" $? 15 "no docs(<area>, SPL-<n>): feat(orc, SPL-1): text"
d=$(dcommit review/c222-sign "docs(s1, SPL-1): spec 1 v1.0, signed by the panel" csi-spl-doc/specs/1/spec.md="text")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000021 "$d" review/c222-sign)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a v1.0 / signed subject (a sign-off) needs its PASS" $? 14 "is a sign-off (a commit subject signs"
d=$(dcommit review/c222-sign2 "docs(s1, SPL-1): status" csi-spl-doc/specs/1/spec.md="**Status**: v1.0 (panel fold)")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000022 "$d" review/c222-sign2)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a diff adding a v1.0 line (a sign-off) needs its PASS" $? 14 "adds 1 sign-off line(s)"
d=$(dcommit review/c222-v11 "docs(s1, SPL-1): the design note" csi-spl-doc/specs/1/spec.md="**Status**: v1.1 (one fix)")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000023 "$d" review/c222-v11)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && pass "43. control: a v1.1 line under a 'design' subject is no sign-off -> GO" || fail "43. v1.1 rc=$rc out=$(tail -3 "$T/out")"
reset; f=$(dmsg 43000000-0000-4000-8000-000000000031 "$D43" "" c-222@boxa "docs-only: c-222@boxa $D43")
run REVIEW_GO_MSG="$f"; refused "43. a docs-only line with no review/ branch is refused" $? 1 "not a docs-only line"
reset; f=$(dmsg 43000000-0000-4000-8000-000000000032 "$D43" review/c222-docs g-111@boxa)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && pass "43. a docs-only line sent by another agent than its author is not read" ||
  fail "43. foreign sender rc=$rc gos=$(gos) log=$(cat "$LOG")"
reset; f=$(dmsg 43000000-0000-4000-8000-000000000033 "$D43" review/c222-docs)
run REVIEW_GO_MSG="$f" DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && grep -q "PLAN GO $D43 to c-222@boxa .*docs-only" "$T/out" &&
  pass "43. the dry run prints PLAN GO, sends and logs nothing" || fail "43. dry rc=$rc out=$(tail -3 "$T/out")"
# SPL-6947: an area before the key (c-032 N2), no commit is its own rc (c-006 N4)
d=$(dcommit review/c222-noarea "docs(SPL-1): text" csi-spl-doc/doc/md/x.md="a")
reset; f=$(dmsg 43000000-0000-4000-8000-000000000041 "$d" review/c222-noarea)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: docs(SPL-1): names no area, needs its PASS (c-032 N2)" $? 15 "no docs(<area>, SPL-<n>): docs(SPL-1): text"
reset; f=$(dmsg 43000000-0000-4000-8000-000000000042 "$(printf 'e%.0s' {1..40})" review/c222-docs)
run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a sha that is no commit here is rc 16, not the path refusal rc 13 (c-006 N4)" $? 16 "is no commit here"
# SPL-6947: the sign-off forms of the spec folders (c-006 N1), one row each
n=50
for kv in "v2.0 subject|docs(s1, SPL-1): spec 1 v2.0 for the panel|**Status**: v1.9 (draft)" \
  "v2.0 line|docs(s1, SPL-1): status|**Status**: v2.0 (panel fold)" \
  "Status Accepted|docs(s1, SPL-1): status|Version: v0.8. Status: **Accepted** (R7 PASS)" \
  "Status APPROVED|docs(s1, SPL-1): status|Status: **Q1..Q4 APPROVED by the owner**" \
  "Status decided|docs(s1, SPL-1): status|Status: **decided** (section 8)" \
  "Status Adopted|docs(s1, SPL-1): status|**Status:** Adopted" \
  "Status signed|docs(s1, SPL-1): status|Status: **v0.9, signed** by all four seats" \
  "Status v0.1 signed|docs(s1, SPL-1): status|Status: v0.1 signed" \
  "a v1.1 re-sign in parentheses (spec 118, R7 c-134 round 3 W1)|docs(s118, SPL-1): status|**Status**: v1.1 (panel consensus of four seats; signed, section 11.4; v1.1 folds the owner's answer to Q1..Q10)"; do
  IFS='|' read -r form subj text <<<"$kv"
  n=$((n + 1))
  d=$(dcommit "review/c222-so$n" "$subj" csi-spl-doc/specs/1/spec.md="$text")
  reset; f=$(dmsg "43000000-0000-4000-8000-0000000000$n" "$d" "review/c222-so$n")
  run REVIEW_GO_MSG="$f"; refused "43. RED CONTROL: a sign-off ($form) needs its PASS (c-006 N1)" $? 14 "is a sign-off"
done
# R7 c-134 N1, N2: a sign-off word past the Status value, after `not`, in a
# prose `status:`, and a v10.0.3 / v1.0.2 release are no sign-off
for kv in "Status Draft v0.3|**Status**: **Draft v0.3** (section 2)" "accepted outside a Status line|The panel accepted the fold of section 2." \
  "a closed Status, signed later in the line|**Status: closed 2026-11-30**: the plan v0.2 was signed by the panel" \
  "a Status not signed|Status: **v1.1-draft plan, not built, not signed.**" \
  "a lane status in prose|The lane status: not yet accepted by the holder." \
  "a v10.0.3 release|- v10.0.3: the footer shows the version" \
  "a v1.0.2 release|- v1.0.2: the footer shows the version"; do
  IFS='|' read -r form text <<<"$kv"
  n=$((n + 1))
  d=$(dcommit "review/c222-so$n" "docs(s1, SPL-1): text" csi-spl-doc/specs/1/spec.md="$text")
  reset; f=$(dmsg "43000000-0000-4000-8000-0000000000$n" "$d" "review/c222-so$n")
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 )) && [[ $(gos) == 1 ]] && pass "43. control: $form is no sign-off -> GO" || fail "43. $form rc=$rc out=$(tail -3 "$T/out")"
done

# --- 44. the post-land R7 seat reviews what landed on master (SPL-6947) -------------------------------------
"${G[@]}" -C "$T/repo2" checkout -q --detach "$BASE43"
printf 'one\n' >"$T/repo2/one.md" && "${G[@]}" -C "$T/repo2" add one.md && "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): one"
P1=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
printf 'two\n' >"$T/repo2/two.md" && "${G[@]}" -C "$T/repo2" add two.md && "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): two"
D44=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:refs/heads/review/c222-two
landed() { count "$LOG" "^LANDED "; }
reset
f=$(dmsg 44000000-0000-4000-8000-000000000001 "$D44" review/c222-two)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qE "^POSTLAND .* $D44 due=[^ ]+ n=2$" "$LOG" &&
  pass "44. a two-commit docs-only GO logs POSTLAND n=2" || fail "44. GO rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
run; rc=$?
(( rc == 0 )) && [[ $(landed) == 0 && $(holds) == 0 ]] && pass "44. a tick before the land: no LANDED row, no note" ||
  fail "44. before land rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
# the land: master moves on, then the author rebases the two commits onto it
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
printf 'other\n' >"$T/repo2/other.txt" && "${G[@]}" -C "$T/repo2" add other.txt && "${G[@]}" -C "$T/repo2" commit -qm "fix(x, SPL-2): other lane"
"${G[@]}" -C "$T/repo2" cherry-pick "$P1" >/dev/null && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
M1=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
run; rc=$?
(( rc == 0 )) && [[ $(landed) == 0 && $(holds) == 0 ]] && pass "44. one of the two commits on master: no LANDED row, no note" ||
  fail "44. half land rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
# a code lane lands between the two (the push-every-commit rule): the note never names it (R7 c-134 N5)
printf 'code\n' >"$T/repo2/code.sh" && "${G[@]}" -C "$T/repo2" add code.sh && "${G[@]}" -C "$T/repo2" commit -qm "fix(x, SPL-3): code lane"
MX=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" cherry-pick "$D44" >/dev/null && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
M2=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
run; rc=$?
if (( rc == 0 )) && grep -qxE "LANDED [^ ]+ 44000000-0000-4000-8000-000000000001 $TASK c-222 $D44 $M1,$M2" "$LOG" &&
  [[ $(holds) == 1 ]] && grep -qF "landed on master as $M1,$M2 (oldest first). Place a cross-vendor R7 seat on those master commit(s), its R7 line on $M2, by 2026-10-28T13:00:00Z" "$T/s/sent.log" &&
  ! grep -q "$MX" "$T/s/sent.log" "$LOG" && ! grep -qF "Skip this if" "$T/s/sent.log"; then
  pass "44. both on master: one LANDED row and one note naming the two master commits $M1,$M2, not the code lane's between them (N5) nor the review sha"
else fail "44. land rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
run; rc=$?
(( rc == 0 )) && [[ $(landed) == 1 && $(holds) == 1 ]] && pass "44. the next tick: no second LANDED row or note" ||
  fail "44. second tick rc=$rc log=$(cat "$LOG")"
run DRY_RUN=1 RUN_PRE="sed -i '/^LANDED /d' '$LOG'"; rc=$?
(( rc == 0 )) && grep -qF "PLAN LANDED msg 44000000-0000-4000-8000-000000000001 (c-222 ${D44:0:12}) $M1,$M2: the holder is told it landed on master as $M1,$M2 (oldest first)" "$T/out" &&
  [[ $(holds) == 1 ]] && pass "44. the dry run prints PLAN LANDED, sends nothing" || fail "44. dry rc=$rc out=$(tail -3 "$T/out")"
rbrief g-111 "c-222@boxa (claude), SPL-1" "${M2:0:12}"
sed -i 's#review/c002-x#review/c222-two#' "$S/g-111/lifetime/brief.md"
SHA0=$SHA SHA=$M2
: >"$T/s/sent.log"
f=$(msg 20261028T115945Z g-111@boxa "$(line g-111 grok PASS)" 44000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "44. RED CONTROL: the PASS on the master sha with no LANDED row (the review branch is elsewhere)" $? 5 "not the reviewed ${M2:0:12}"
printf 'LANDED 2026-10-28T12:30:00Z 44000000-0000-4000-8000-000000000001 %s c-222 %s %s,%s\n' "$TASK" "$D44" "$M1" "$M2" >>"$LOG"
: >"$T/s/sent.log"
f=$(msg 20261028T115950Z g-111@boxa "$(line g-111 grok PASS)" 44000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 0 ]] && grep -qE "^PASS [^ ]+ 44000000-0000-4000-8000-000000000002 $TASK c-222 g-111 $M2$" "$LOG" &&
  grep -q 'no second GO' "$T/out"; then
  pass "44. the post-land R7 PASS on the landed master sha -> the PASS row, no second GO"
else fail "44. post-land PASS on master rc=$rc gos=$(gos) log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
SHA=$SHA0

# --- 45. the post-land seat when the patch-id moved or nothing matched (SPL-6947, R7 c-134 W1, N3, N4, N6, N8) ---
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
printf 'l1\nl2\nl3\nl4\nl5\n' >"$T/repo2/five.md" && "${G[@]}" -C "$T/repo2" add five.md &&
  "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-2): five" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
B45=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" commit -q --allow-empty -m "docs(orc, SPL-1): an empty note"
P45=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
sed -i 's/^l4$/l4 fixed/' "$T/repo2/five.md" && "${G[@]}" -C "$T/repo2" commit -qam "docs(orc, SPL-1): line 4"
D45=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:refs/heads/review/c222-five
unmatched() { count "$LOG" "^UNMATCHED "; }
reset
f=$(dmsg 45000000-0000-4000-8000-000000000001 "$D45" review/c222-five)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qE "^POSTLAND .* $D45 due=2026-10-28T13:00:00Z n=2$" "$LOG" &&
  pass "45. an empty commit plus a line edit: docs-only GO, POSTLAND n=2 due 13:00Z" || fail "45. GO rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
run; rc=$?
(( rc == 0 )) && [[ $(landed) == 0 && $(unmatched) == 0 && $(holds) == 0 ]] && pass "45. a tick before its due: no row, no note" ||
  fail "45. before due rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
run REVIEW_GO_NOW=2026-10-28T13:30:00Z SEND_RC=1; rc=$?
(( rc == 0 )) && [[ $(unmatched) == 0 ]] && grep -qE "POSTLAND UNMATCHED note to c-002(@boxa)? failed \(rc 1\); the next run tries again" "$T/out" &&
  pass "45. past its due, the send fails: no UNMATCHED row, the next run tries again (N3)" ||
  fail "45. failed send rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-28T13:30:00Z; rc=$?
if (( rc == 0 )) && grep -qxE "UNMATCHED [^ ]+ 45000000-0000-4000-8000-000000000001 $TASK c-222 $D45 -" "$LOG" && [[ $(holds) == 1 ]] &&
  grep -qF "is not found on master by its due 2026-10-28T13:00:00Z" "$T/s/sent.log"; then
  pass "45. not on master past its due: one UNMATCHED row, the holder told once to place the seat by hand (W1)"
else fail "45. unmatched rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_NOW=2026-10-28T13:40:00Z; rc=$?
(( rc == 0 )) && [[ $(unmatched) == 1 && $(holds) == 1 ]] && pass "45. the next tick: no second UNMATCHED row or note" ||
  fail "45. second unmatched tick rc=$rc log=$(cat "$LOG")"
# the land: another lane edits line 2 first, a context line of line 4's hunk, then both are rebased onto it
"${G[@]}" -C "$T/repo2" checkout -q --detach "$B45"
sed -i 's/^l2$/l2 other lane/' "$T/repo2/five.md" && "${G[@]}" -C "$T/repo2" commit -qam "docs(x, SPL-3): other lane, line 2"
"${G[@]}" -C "$T/repo2" cherry-pick --allow-empty "$P45" >/dev/null && M45A=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" cherry-pick "$D45" >/dev/null && M45B=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:master
pid() { "${G[@]}" -C "$T/repo2" show "$1" | git patch-id --stable | cut -d' ' -f1; }
[[ -n "$(pid "$D45")" && "$(pid "$D45")" != "$(pid "$M45B")" ]] &&
  pass "45. RED CONTROL: the rebased line 4 commit has another patch-id than the reviewed one" ||
  fail "45. the patch-id did not move: $(pid "$D45") $(pid "$M45B")"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-28T14:00:00Z SEND_RC=5; rc=$?
if (( rc == 0 )) && grep -qxE "LANDED [^ ]+ 45000000-0000-4000-8000-000000000001 $TASK c-222 $D45 $M45A,$M45B" "$LOG" && [[ $(holds) == 1 ]] &&
  grep -qF "landed on master as $M45A,$M45B (oldest first). Place a cross-vendor R7 seat on those master commit(s), its R7 line on $M45B, by 2026-10-28T15:00:00Z" "$T/s/sent.log" &&
  grep -qF "Skip this if you placed that seat by hand after the UNMATCHED note." "$T/s/sent.log"; then
  pass "45. landed with a moved patch-id and an empty commit: matched by subject and files, one LANDED row, due by the land + 1 h, the note says skip it after a by-hand seat (W1, N4, N6, round 3 N1)"
else fail "45. moved patch-id rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
printf 'POSTLAND 2026-10-27T13:59:00Z 45000000-0000-4000-8000-000000000009 %s c-222 %s due=2026-10-27T14:59:00Z n=1\n' "$TASK" "$D45" >>"$LOG"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-28T14:00:00Z; rc=$?
(( rc == 0 )) && [[ $(holds) == 0 ]] && ! grep -qE "^(LANDED|UNMATCHED) .* 45000000-0000-4000-8000-000000000009 " "$LOG" &&
  pass "45. a POSTLAND row older than 24 h: no row, no note (N8)" || fail "45. old row rc=$rc log=$(cat "$LOG")"

lmatch() { bash -c 'source "$0" && _spl_review_go_landed_match "$@"' "$FUNC" "$@"; }
# R7 c-134 round 3 N3: a review branch that merged a newer master commit;
# only its first-parent commits are the lane's, so nothing matches yet
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
printf 'n3\n' >"$T/repo2/n3.md" && "${G[@]}" -C "$T/repo2" add n3.md && "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): n3"
D45M=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
printf 'o\n' >"$T/repo2/o.md" && "${G[@]}" -C "$T/repo2" add o.md &&
  GIT_COMMITTER_DATE="2099-01-01T00:00:00Z" "${G[@]}" -C "$T/repo2" commit -qm "fix(orc, SPL-2): other lane, newest by date" &&
  "${G[@]}" -C "$T/repo2" push -q origin HEAD:master && "${G[@]}" -C "$T/repo2" fetch -q origin master
"${G[@]}" -C "$T/repo2" checkout -q --detach "$D45M" && "${G[@]}" -C "$T/repo2" merge -q --no-edit origin/master >/dev/null
M45M=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
got=$(lmatch "$T/repo2" "$M45M" 1); rc=$?
(( rc == 1 )) && [[ -z "$got" ]] && pass "45. a review branch that merged master: the merged-in commit is not the lane's, no match (round 3 N3)" ||
  fail "45. merged master rc=$rc got=$got"
# round 3 N2: the master side is read once per run into the cache, then reused
C45="$T/landed.cache"; : >"$C45"
got=$(lmatch "$T/repo2" "$M45B" 1 "$C45"); rc=$?
(( rc == 0 )) && [[ "$got" == "$M45B" && -s "$C45" ]] && pass "45. the first row reads master and fills the cache (round 3 N2)" ||
  fail "45. cache fill rc=$rc got=$got"
printf '[[], {}]' >"$C45"
got=$(lmatch "$T/repo2" "$M45B" 1 "$C45"); rc=$?
(( rc == 1 )) && pass "45. RED CONTROL: the next row reads the cache, not master (an empty cache matches nothing)" ||
  fail "45. cache not read rc=$rc got=$got"

# --- 46. the post-land verdict is due by the land + 1 h: the holder is told once (SPL-7012) -------------------
D46=$(printf '46%038d' 1) M46=$(printf 'e6%038d' 1) X46=$(printf '46%038d' 9)
overdue() { count "$LOG" "^OVERDUE "; }
# land46: a POSTLAND and its LANDED row at 12:30Z (its verdict due 13:30Z), the newest master sha M46
land46() {
  printf 'POSTLAND 2026-10-28T12:00:00Z 46000000-0000-4000-8000-000000000001 %s c-222 %s due=2026-10-28T13:00:00Z n=1\n' "$TASK" "$D46" >>"$LOG"
  printf 'LANDED 2026-10-28T12:30:00Z 46000000-0000-4000-8000-000000000001 %s c-222 %s %s\n' "$TASK" "$D46" "$M46" >>"$LOG"
}
reset; land46
run REVIEW_GO_NOW=2026-10-28T13:29:00Z; rc=$?
(( rc == 0 )) && [[ $(overdue) == 0 && $(holds) == 0 ]] && pass "46. no verdict, before its due (13:30Z): no OVERDUE row, no note" ||
  fail "46. before due rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z SEND_RC=1; rc=$?
(( rc == 0 )) && [[ $(overdue) == 0 ]] && grep -qE "POSTLAND OVERDUE note to c-002(@boxa)? failed \(rc 1\); the next run tries again" "$T/out" &&
  pass "46. past its due, the send fails: no OVERDUE row, the next run tries again" || fail "46. failed send rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ $(overdue) == 0 && $(holds) == 0 ]] && grep -qF "PLAN OVERDUE msg 46000000-0000-4000-8000-000000000001 (c-222 ${D46:0:12}) $M46: the holder is told it has no post-land R7 verdict by its due 2026-10-28T13:30:00Z (the land + 1 h)" "$T/out" &&
  pass "46. the dry run prints PLAN OVERDUE, sends and writes nothing" || fail "46. dry rc=$rc out=$(tail -3 "$T/out")"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
if (( rc == 0 )) && grep -qxE "OVERDUE [^ ]+ 46000000-0000-4000-8000-000000000001 $TASK c-222 $D46 $M46" "$LOG" && [[ $(holds) == 1 ]] &&
  grep -qF "REVIEW-GO POSTLAND OVERDUE (rounds-rulebook 2.7.3, SPL-6924): docs-only msg 46000000-0000-4000-8000-000000000001 on task $TASK: c-222's ${D46:0:12} has no post-land R7 verdict by its due 2026-10-28T13:30:00Z (the land + 1 h). Place or chase the cross-vendor R7 seat on $M46 now" "$T/s/sent.log"; then
  pass "46. no verdict past its due: one OVERDUE row, the holder told once to place or chase the seat on the newest master sha"
else fail "46. overdue rc=$rc log=$(cat "$LOG") sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_NOW=2026-10-28T13:45:00Z; rc=$?
run REVIEW_GO_NOW=2026-10-28T14:30:00Z; rc2=$?
(( rc == 0 && rc2 == 0 )) && [[ $(overdue) == 1 && $(holds) == 1 ]] && pass "46. two later ticks: no second OVERDUE row or note (raised once)" ||
  fail "46. raised again rc=$rc/$rc2 log=$(cat "$LOG") sent=$(cat "$T/s/sent.log")"
# a verdict in time: nothing; each verdict form, and RED CONTROLS that are no verdict for this land
for kv in "a PASS on the newest master sha|0|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-222 g-111 $M46" \
  "a PASS on the review sha|0|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-222 g-111 $D46" \
  "a FAIL hold naming POSTLAND|0|2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=refused rc=1 task=$TASK holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for ${M46:0:12}; it landed docs-only before its R7 (POSTLAND): revert it and place a fix lane" \
  "RED CONTROL a PASS for another author|1|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-333 g-111 $M46" \
  "RED CONTROL a PASS on another sha|1|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-222 g-111 $X46" \
  "RED CONTROL an rc 1 hold that names no POSTLAND|1|2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=refused rc=1 task=$TASK holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for ${M46:0:12}" \
  "RED CONTROL an rc 3 hold naming POSTLAND|1|2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=refused rc=3 task=$TASK holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for ${M46:0:12} (POSTLAND)"; do
  IFS='|' read -r form want row <<<"$kv"
  reset; land46; printf '%s\n' "$row" >>"$LOG"
  run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
  (( rc == 0 )) && [[ $(overdue) == "$want" && $(holds) == "$want" ]] && pass "46. $form -> $want OVERDUE note(s)" ||
    fail "46. $form rc=$rc want=$want overdue=$(overdue) log=$(cat "$LOG")"
done
reset
printf 'LANDED 2026-10-27T11:00:00Z 46000000-0000-4000-8000-000000000002 %s c-222 %s %s\n' "$TASK" "$D46" "$M46" >>"$LOG"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
(( rc == 0 )) && [[ $(overdue) == 0 && $(holds) == 0 ]] && pass "46. a LANDED row older than 24 h: no OVERDUE note" || fail "46. old LANDED rc=$rc log=$(cat "$LOG")"

# --- 47. REVIEW_GO_REPORT=postland: the weekly count of post-land verdicts (SPL-7012) -------------------------
reset c-002@boxa 999999
for i in 1 2 3 4 5; do
  printf 'LANDED %s 47000000-0000-4000-8000-00000000000%s %s c-222 %s %s\n' \
    "$(cut -d' ' -f"$i" <<<'2026-10-28T08:00:00Z 2026-10-28T09:00:00Z 2026-10-28T10:00:00Z 2026-10-28T11:30:00Z 2026-10-20T11:00:00Z')" "$i" "$TASK" "$(printf '47%s%037d' "$i" 0)" "$(printf 'e7%s%037d' "$i" 0)" >>"$LOG"
done
printf 'PASS 2026-10-28T08:40:00Z 47000000-0000-4000-8000-0000000000a1 %s c-222 g-111 %s\n' "$TASK" "$(printf 'e7%s%037d' 1 0)" >>"$LOG"
printf '2026-10-28T10:30:00Z review-go 47000000-0000-4000-8000-0000000000a2 action=refused rc=1 task=%s holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for %s; it landed docs-only before its R7 (POSTLAND): revert it\n' "$TASK" "$(printf '47%s%037d' 2 0 | cut -c1-12)" >>"$LOG"
printf 'PASS 2026-10-28T11:00:00Z 47000000-0000-4000-8000-0000000000a3 %s c-222 g-111 %s\n' "$TASK" "$(printf '47%s%037d' 5 0)" >>"$LOG"
run REVIEW_GO_REPORT=postland; rc=$?
if (( rc == 0 )) && grep -qxF "POSTLAND-WEEK since=2026-10-21T12:00:00Z lands=4 in_time=1 late=1 none=1 open=1 fail=1" "$T/out" &&
  grep -qxF "ROW 47000000-0000-4000-8000-000000000001 c-222 471000000000 landed=2026-10-28T08:00:00Z verdict=PASS at=2026-10-28T08:40:00Z class=in_time" "$T/out" &&
  grep -qxF "ROW 47000000-0000-4000-8000-000000000002 c-222 472000000000 landed=2026-10-28T09:00:00Z verdict=FAIL at=2026-10-28T10:30:00Z class=late" "$T/out" &&
  grep -qxF "ROW 47000000-0000-4000-8000-000000000003 c-222 473000000000 landed=2026-10-28T10:00:00Z verdict=- at=- class=none" "$T/out" &&
  grep -qxF "ROW 47000000-0000-4000-8000-000000000004 c-222 474000000000 landed=2026-10-28T11:30:00Z verdict=- at=- class=open" "$T/out" &&
  ! grep -q '47000000-0000-4000-8000-000000000005' "$T/out" && [[ ! -s "$T/s/sent.log" && $(overdue) == 0 ]]; then
  pass "47. the weekly report: 4 lands of the week, one each in time, late (a FAIL), none, open; the 8-day-old land not counted; no lease holder needed, nothing sent"
else fail "47. report rc=$rc out=$(cat "$T/out") sent=$(cat "$T/s/sent.log")"; fi
run REVIEW_GO_REPORT=weekly; rc=$?
(( rc == 1 )) && grep -qF "FATAL REVIEW_GO_REPORT must be postland, got: 'weekly'" "$T/out" && pass "47. RED CONTROL: an unknown report mode -> rc 1, FATAL" ||
  fail "47. bad mode rc=$rc out=$(tail -2 "$T/out")"
reset; : >"$LOG"
run REVIEW_GO_REPORT=postland; rc=$?
(( rc == 0 )) && grep -qxF "POSTLAND-WEEK since=2026-10-21T12:00:00Z lands=0 in_time=0 late=0 none=0 open=0 fail=0" "$T/out" &&
  pass "47. an empty log: all counts 0" || fail "47. empty rc=$rc out=$(cat "$T/out")"

# --- 48. the R7 notes N2, N3, N4 of SPL-7012 (SPL-7020) ------------------------------------------------------
unraised() { count "$LOG" "^UNRAISED "; }
# N3: every OVERDUE send fails until the row leaves the 24 h window (landed 12:30Z, the window ends 10-29 12:30Z)
reset; land46
run REVIEW_GO_NOW=2026-10-28T13:31:00Z SEND_RC=1; rc=$?
run REVIEW_GO_NOW=2026-10-29T12:29:00Z SEND_RC=1; rc2=$?
(( rc == 0 && rc2 == 0 )) && [[ $(overdue) == 0 && $(unraised) == 0 ]] && pass "48. N3 sends fail inside the window: no OVERDUE, no UNRAISED row yet" ||
  fail "48. N3 inside rc=$rc/$rc2 log=$(cat "$LOG")"
run REVIEW_GO_NOW=2026-10-29T12:31:00Z SEND_RC=1 DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ $(unraised) == 0 ]] && grep -qF "PLAN UNRAISED msg 46000000-0000-4000-8000-000000000001 (c-222 ${D46:0:12}): left the 24 h OVERDUE window" "$T/out" &&
  pass "48. N3 the dry run prints PLAN UNRAISED and writes nothing" || fail "48. N3 dry rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
: >"$T/s/sent.log"
run REVIEW_GO_NOW=2026-10-29T12:31:00Z SEND_RC=1; rc=$?
if (( rc == 0 )) && [[ $(overdue) == 0 && $(unraised) == 1 && $(holds) == 0 ]] &&
  grep -qxE "UNRAISED [^ ]+ 46000000-0000-4000-8000-000000000001 $TASK c-222 $D46 $M46" "$LOG" &&
  grep -qF "WARN msg 46000000-0000-4000-8000-000000000001: docs-only land c-222 ${D46:0:12} left the 24 h OVERDUE window with no post-land R7 verdict and no OVERDUE raised" "$T/out"; then
  pass "48. N3 the row left the window unraised: one WARN, one UNRAISED row, no note"
else fail "48. N3 unraised rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_NOW=2026-10-29T12:45:00Z; rc=$?
(( rc == 0 )) && [[ $(unraised) == 1 ]] && ! grep -qF "WARN msg 46000000-0000-4000-8000-000000000001: docs-only land" "$T/out" &&
  pass "48. N3 a later tick: no second WARN or UNRAISED row (once per row)" || fail "48. N3 again rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
for kv in "RED CONTROL an OVERDUE row|OVERDUE 2026-10-28T13:31:00Z 46000000-0000-4000-8000-000000000001 $TASK c-222 $D46 $M46" \
  "RED CONTROL a PASS in time|PASS 2026-10-28T13:10:00Z 46000000-0000-4000-8000-0000000000a1 $TASK c-222 g-111 $M46"; do
  IFS='|' read -r form row <<<"$kv"
  reset; land46; printf '%s\n' "$row" >>"$LOG"
  run REVIEW_GO_NOW=2026-10-29T12:31:00Z; rc=$?
  (( rc == 0 )) && [[ $(unraised) == 0 && $(holds) == 0 ]] && pass "48. N3 $form, out of the window -> no UNRAISED row" ||
    fail "48. N3 $form rc=$rc log=$(cat "$LOG")"
done
# N4: an rc 1 line naming POSTLAND and the REVIEW FAIL text is a verdict only with action=refused
reset; land46
printf '2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=dedup rc=1 task=%s holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for %s; it landed docs-only before its R7 (POSTLAND)\n' "$TASK" "${M46:0:12}" >>"$LOG"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
(( rc == 0 )) && [[ $(overdue) == 1 && $(holds) == 1 ]] && pass "48. N4 RED CONTROL an rc 1 POSTLAND line whose action is not refused -> no verdict, raised" ||
  fail "48. N4 rc=$rc overdue=$(overdue) log=$(cat "$LOG")"
# N2: a FAIL hold carries no author; its sha12 binds it to the one land of that commit
D48=$(printf '48%038d' 1) M48=$(printf 'e8%038d' 1)
reset; land46
printf 'LANDED 2026-10-28T12:30:00Z 48000000-0000-4000-8000-000000000001 %s c-333 %s %s\n' "$TASK" "$D48" "$M48" >>"$LOG"
printf '2026-10-28T13:10:00Z review-go 46000000-0000-4000-8000-0000000000a1 action=refused rc=1 task=%s holder=c-002 note_rc=0 why=REVIEW FAIL from g-111@boxa for %s; it landed docs-only before its R7 (POSTLAND): revert it and place a fix lane\n' "$TASK" "${M46:0:12}" >>"$LOG"
run REVIEW_GO_NOW=2026-10-28T13:31:00Z; rc=$?
if (( rc == 0 )) && [[ $(overdue) == 1 && $(holds) == 1 ]] && grep -qxE "OVERDUE [^ ]+ 48000000-0000-4000-8000-000000000001 $TASK c-333 $D48 $M48" "$LOG"; then
  pass "48. N2 a FAIL hold for c-222's sha12: c-222's land has its verdict, c-333's other land is still raised"
else fail "48. N2 rc=$rc overdue=$(overdue) log=$(cat "$LOG")"; fi

# --- 49. C4 reads a fenced test outside a dropped section (b55-02) -----------------------------------------
# The probes are rc02-b55.sh's (bug-round-55-plan.md section 4.2): a test the
# brief names only in a fenced block under Do / Test / a verbatim plan row,
# and a fenced do_check_pre_push, gave rc 0 on 05da63571b (never required,
# so a review line that skipped it got its GO); the 6 controls keep their rc.
# c49 <name> <want rc> <ran:> <read:> <brief body> [token]: r37 c4 with its own line
c49() {
  L37="review: a-000@x agy PASS 0123456789abcdef0123456789abcdef01234567 ran: $3 | read: $4 | log: a-000@x:/nonexistent"
  r37 c4 "$1" "$2" $'# Lane brief: b55-02-orc-x\n\n'"$5" "${6:-}"
}
R37_CASE=49
c49 red_fence_do 1 'bash own.tst.sh' ok $'## Do\n1. Run the tests:\n```bash\nbash csi-spl-orc/src/bash/tests/foo.tst.sh\n```' foo.tst.sh
c49 red_tilde_test 1 'bash own.tst.sh' ok $'## Test\n~~~\nnode --test csi-spl-wui/tests/unit/bar.test.mjs\n~~~' bar.test.mjs
c49 ctrl_fence_pre_push_is_the_authors 0 'bash own.tst.sh' ok $'## Do\n```\ncd csi-spl-iac && ./run -a do_check_pre_push\n```'
c49 red_fence_plan_row 1 'bash own.tst.sh' ok $'## Plan row (verbatim)\n```\n| 02 | b55-02 | ... | `bash csi-spl-orc/src/bash/tests/foo.tst.sh` | ... |\n```' foo.tst.sh
c49 ctrl_fence_in_evidence 0 'bash own.tst.sh' ok $'## Evidence\n```\nbash foo.tst.sh -> 3 FAIL\n```\n## Do\n1. Run `bash own.tst.sh`.'
c49 ctrl_fence_in_never 0 'bash own.tst.sh' ok $'## Never\n```\nbash foo.tst.sh on the live spool root\n```\n## Do\n1. Run `bash own.tst.sh`.'
c49 ctrl_fence_in_ran 0 'bash own.tst.sh' ok $'## Do\n```\nbash csi-spl-orc/src/bash/tests/own.tst.sh\n```'
c49 ctrl_fence_not_run 0 'bash own.tst.sh' 'NOT RUN foo.tst.sh: needs the hub' $'## Do\n```\nbash foo.tst.sh\n```'
c49 ctrl_fence_sibling_rc 0 'bash own.tst.sh; bash rc02-b55.sh <sha>' ok $'## Do\n```\nbash rc02-b55.sh <sha>\nbash rc01-b55.sh <sha>\n```'
c49 ctrl_inline_holds 1 'bash own.tst.sh' ok $'## Do\n1. Run `bash foo.tst.sh`.' foo.tst.sh

# --- 50. a round row brief's C4 reads its own row's test column and Files: ONLY (SPL-7948) ----------------
# review_go held r20-05 (a-790's PASS 6ed4a6db) rc 12 for the tests its brief
# names under `Other open rows (do NOT touch their files)` and for the
# author's own do_check_pre_push; on 091321769 the 3 red probes gave rc 1.
# The controls: a test in the own row's cell or in `## Files: ONLY` that
# ran: misses still holds.
B50=$'# Lane brief: refactor round 20, row 05 - `refactor(r20-05-api-x)`\n\n## Your row\n| # | practice | why | sites | n | test or red control | kind |\n|---|---|---|---|---|---|---|\n| 05 `refactor(r20-05-api-x)` | split | a \\| b | `a.go` | 1 | `bash own.tst.sh`; red control C | complex_coding |\n\n## Binding\n- Before the push: `cd csi-spl-iac && ./run -a do_check_pre_push`.\n\n## Other open rows (do NOT touch their files)\n- r20-01: `csi-spl-wui/tests/unit/x.test.mjs`\n- r20-06: `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`'
B50M=$'# Row brief r18-03: r18-03-orc-x\n\n## The plan row, verbatim (R4)\n| # | row | F | sites | test or red control (R2) | kind |\n|---|---|---|---|---|---|\n| 02 | `refactor(r18-02-orc-y)` | F3 | `b.sh` | `other.tst.sh` | simple |\n| 03 | `refactor(r18-03-orc-x)` | F3 | `a.sh` | `own.tst.sh` | simple |\n\n## Do\n- Also `cpu-guard.tst.sh` is near; leave it.'
# c50 <name> <want rc> <ran:> <brief body> [token]: r37 c4 with its own line
c50() {
  L37="review: a-790@sat agy PASS 0123456789abcdef0123456789abcdef01234567 ran: $3 | read: ok | log: a-790@sat:/nonexistent"
  r37 c4 "$1" "$2" "$4" "${5:-}"
}
R37_CASE=50
c50 red_r20_05_not_list_and_gate 0 'bash own.tst.sh' "$B50"
c50 red_own_row_of_many 0 'bash own.tst.sh' "$B50M"
c50 red_files_only_beside_never 0 'bash own.tst.sh' "$B50"$'\n## Files: ONLY\n- `a.go`'
c50 ctrl_test_column_missing 1 'go test ./...' "$B50" own.tst.sh
c50 ctrl_own_row_missing 1 'bash other.tst.sh' "$B50M" own.tst.sh
c50 ctrl_files_only_test_missing 1 'bash own.tst.sh' "$B50"$'\n## Files: ONLY\n- `csi-spl-orc/src/bash/tests/f.tst.sh` (new)' f.tst.sh
c50 ctrl_pre_push_in_column_is_the_authors 0 'bash own.tst.sh' "${B50/red control C/\`do_check_pre_push\`}"
# R7 W1 (a-062, 0a92fb5ba): a blank own cell, a short row and a table with no
# rows printed nothing, so `## Do`'s test was dropped (rc 0); now the brief is
# read whole. An unreadable brief held nothing (rc 0); now it holds. N1: a
# fenced `# x` under `## Files: ONLY` ended it; N2: a `r18-03` first cell.
B50D=$'\n## Do\n- Run `bash own.tst.sh`.'
c50 red_w1_blank_own_cell 1 'bash a.tst.sh' "${B50M/\`own.tst.sh\`/ }$B50D" own.tst.sh
c50 red_w1_short_row 1 'bash a.tst.sh' $'# Row brief r18-03\n| # | row | test or red control |\n|---|---|---|\n| 03 | x |'"$B50D" own.tst.sh
c50 red_w1_no_rows 1 'bash a.tst.sh' $'# Row brief r18-03\n| # | row | test or red control |\n|---|---|---|'"$B50D" own.tst.sh
c50 red_n1_fenced_comment_in_files_only 1 'bash own.tst.sh' "$B50M"$'\n## Files: ONLY\n```\n# a comment\n```\n- `f.tst.sh`' f.tst.sh
c50 red_n2_full_id_first_cell 0 'bash own.tst.sh' "${B50M//| 03 |/| \`r18-03\` |}"
c50 ctrl_n2_full_id_own_missing 1 'bash other.tst.sh' "${B50M//| 03 |/| r18-03 |}" own.tst.sh
got=0
# shellcheck disable=SC2016 # the script is single-quoted on purpose
out="$(env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97; _spl_review_go_c4_missing "$2" "$3"' _ "$FUNC" "$T/c50-none.md" "$L37" 2>&1)" || got=$?
[[ $got == 1 && $out == *unreadable* ]] && pass "50. red_w1_unreadable_brief (c4) -> rc 1" ||
  fail "50. red_w1_unreadable_brief (c4) rc=$got (want 1) out=$(head -c 300 <<<"$out")"

# --- 51. a sibling seat never placed: its spawn ask declined, no record (SPL-8024) ----------------------------
# SPL-7994 g-222 PASS ae538087 and SPL-8012 g-226 PASS c313a8f5 each WAITed rc 10 on an agy seat whose ask
# (e19dfcc5, f53033e7) was declined when the R7 moved to grok: no identity record, no lane branch, the
# brief left in dispatch/briefs. The hub stub answers `ask list` with $ASKS_JSON and logs its args.
cat >"$T/asks.sh" <<'HUB'
#!/bin/sh
echo "$*" >>"$ASKS_LOG"
[ "$1" = ask ] && [ "$2" = list ] && [ -z "${ASKS_STUB_FAIL:-}" ] || exit 1
cat "$ASKS_JSON"
HUB
chmod +x "$T/asks.sh"
run51() { run ASKS_FLEET=main LANE_BOX=boxa ASKS_HUB_CMD="$T/asks.sh" ASKS_JSON="$T/s/asks.json" ASKS_LOG="$T/s/asks.log" "$@"; }
# reset51 <state>:<placement>...: reset17 without m-874's record (the seat never spawned), one ask per arg
reset51() {
  local a n=0 rows=()
  reset17; rm -f "$S/agents/retired/m-874."*.json
  for a in "$@"; do
    n=$((n + 1)); rows+=("{\"ask_id\":\"5100000$n-0000-4000-8000-000000000000\",\"state\":\"${a%%:*}\",\"placement\":\"${a#*:}\"}")
  done
  local IFS=,; printf '{"asks":[%s]}\n' "${rows[*]}" >"$T/s/asks.json"
}
for gone in "declined:agy:hand-boxa-c002-x-mistral-reviewer|declined" "dead:mistral:c002-x-mistral-reviewer|dead" \
            "declined:agy:c002-x-mistral-reviewer declined:grok:c002-x-mistral-reviewer|declined"; do
  read -r -a a51 <<<"${gone%%|*}"; reset51 "${a51[@]}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 51000000-0000-4000-8000-000000000001)
  run51 REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -qE "^PASS [^ ]+ 51000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
    grep -q "review seat c002-x-mistral-reviewer was never placed (ask 51000001 ${gone#*|}, no identity record)" "$T/out" &&
    grep -q '^ask list --fleet main --role orch --all$' "$T/s/asks.log" &&
    pass "51. RED CONTROL: a sibling seat with no record whose ask(s) ${gone%%|*} -> never placed, rc 0, one GO" ||
    fail "51. unplaced ${gone%%|*} rc=$rc gos=$(gos) waits=$(waits) out=$(tail -3 "$T/out")"
done
for held in "an open queue row|queued:agy:c002-x-mistral-reviewer" \
            "a declined ask re-queued|declined:agy:c002-x-mistral-reviewer queued:grok:c002-x-mistral-reviewer" \
            "an ask open, acked or paused|open:agy:c002-x-mistral-reviewer acked:agy:c002-x-mistral-reviewer paused:agy:c002-x-mistral-reviewer" \
            "a declined ask and one placed (done)|declined:agy:c002-x-mistral-reviewer done:grok:c002-x-mistral-reviewer" \
            "no ask for its slug (a hand placement)|declined:agy:c002-x-other-reviewer declined:agy:c002-x-mistral-reviewer-2" \
            "the hub unread|declined:agy:c002-x-mistral-reviewer|ASKS_STUB_FAIL=1"; do
  IFS='|' read -r h51 a51s e51 <<<"$held"; read -r -a a51 <<<"$a51s"; reset51 "${a51[@]}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 51000000-0000-4000-8000-000000000002)
  run51 REVIEW_GO_MSG="$f" ${e51:+"$e51"}; rc=$?
  (( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'c002-x-mistral-reviewer' "$T/s/sent.log" &&
    pass "51. control: a sibling seat with no record and $h51 still holds the GO (rc 10)" || fail "51. $h51 rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done

# --- 52. a keyword that names no step of the task is no owner go (SPL-8117) -----------------------------
# 3 of 3 R7 GOs in one hour held rc 4 (reviews 82bcc8e6, 495288f8, 654411ca):
# a DRY_RUN=0 the lane defers to the owner's GO form, `apply` in "the rule you
# apply" and `ENV=prd` beside a do_tpl_gen render. The 3 lines are the briefs'
# own (want 0); the controls are owner-gated steps (want 1).
B52="$T/b52" && rm -rf "$B52" && mkdir -p "$B52"
b52() { printf '%s\n' "$3" >"$B52/$2-$1.md"; }
b52 red_8002_go_form 0 $'## Do\n4. Dry run on deb: paste its output in your READY. The real apply (a root change on a box) runs ONLY after the owner\'s GO form; the holder raises the form, you never run DRY_RUN=0 yourself.'
b52 red_8085_rule 0 $'## Do\n   A manual priority set on a lane or issue (prio_lock / an explicit override) is kept: name the rule you apply in the note, and ask the holder before choosing if spec 153 3.31/3.34 does not settle it.'
b52 red_8083_render 0 $'## Do\n2. Re-render: `cd csi-spl-iac && ENV=dev ./run -a do_tpl_gen` and `ENV=prd`, then `git diff --exit-code` on the rendered files only after committing them.'
b52 ctrl_provision 1 $'## Do\n1. Run `make do-provision` for step 019.'
b52 ctrl_toolchain 1 $'## Do\n1. run do_box_toolchain_install DRY_RUN=0 on deb.'
b52 ctrl_after_owner_go 1 $'## Do\n1. Apply step 019 only after the owner\'s GO.'
b52 ctrl_go_form_opens_apply 1 $'## Do\n1. Apply step 019 now, the rerun waits for the owner\'s GO, you never run it yourself.'
b52 ctrl_go_form_cmd 1 $'## Do\n1. After the owner\'s GO run `DRY_RUN=0 ./run -a do_x`; you never run it yourself.'
b52 ctrl_go_form_next 1 $'## Do\n1. The owner\'s GO form is raised, you never run it yourself. Then run with DRY_RUN=0.'
b52 ctrl_rule_to_prd 1 $'## Do\n1. Name the rule you apply to prd.'
b52 ctrl_render_and_up 1 $'## Do\n1. Run `ENV=prd ./run -a do_tpl_gen` and `ENV=prd ./run -a do_spl_desk_up`.'
b52 ctrl_prd_plain 1 $'## Do\n1. Run `ENV=prd ./run -a do_x` once.'
b52 ctrl_render_dry 1 $'## Do\n1. Run `ENV=prd DRY_RUN=0 ./run -a do_tpl_gen`.'
# g-761 W1-W3 (R7 6c370336 on ee8e458145): a step after the deferral, a
# sentence end with no space, a gerund applying beside a render
b52 ctrl_w1_then_apply 1 $'## Do\n1. The owner\'s GO is the gate, you never run it yourself, then apply step 019.'
b52 ctrl_w1_then_bare_do 1 $'## Do\n1. The owner\'s GO is the gate, you never run it yourself, then do_x with DRY_RUN=0.'
b52 ctrl_w2_no_space 1 $'## Do\n1. The owner\'s GO form is raised, you never run it yourself.Then ENV=prd apply step 019.'
b52 ctrl_w3_applying 1 $'## Do\n1. ENV=prd ./run -a do_tpl_gen then applying to production.'
b52 ctrl_w2_bang_apply 1 $'## Do\n1. The owner\'s GO is the gate, you never run it yourself!Apply step 019.'
# g-761 W4 (R7 951cc0ef on ea27a95f3d): a render beside any second command
# holds; the prose after a render is a closed word list, not a ban list
b52 ctrl_w4_helm 1 $'## Do\n1. ENV=prd ./run -a do_tpl_gen then helm upgrade x.'
b52 ctrl_w4_aws 1 $'## Do\n1. Run `ENV=prd ./run -a do_tpl_gen` and `aws s3 sync out s3://b`.'
b52 ctrl_w4_gh 1 $'## Do\n- `ENV=prd ./run -a do_tpl_gen`, then `gh workflow run deploy.yml`.'
b52 ctrl_w4_git_push 1 $'## Do\n2. Re-render: `cd csi-spl-iac && ENV=dev ./run -a do_tpl_gen` and `ENV=prd`, then `git push origin master`.'
b52 ctrl_w4_make_other 1 $'## Do\n1. `ENV=prd make do-tf-plan` then `ENV=prd make do-x`.'
# shellcheck disable=SC2016 # the script is single-quoted on purpose
env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97
  for b in "$2"/*.md; do _spl_review_go_owner_go "$b" c-002 >/dev/null; r=$?; echo "$(basename "$b" .md) $r"; done' _ "$FUNC" "$B52" >"$T/b52.out" 2>&1
bad=$(awk '{ split($1, w, "-"); if (w[1] != $2) print }' "$T/b52.out")
n=$(wc -l <"$T/b52.out")
[[ -z "$bad" && $n == 23 ]] &&
  pass "52. RED CONTROL: the 3 false-hold lines pass the owner-go scan, the 20 owner-gated controls hold" ||
  fail "52. scan n=$n (want 23), wrong: ${bad:-none} out=$(head -c 600 "$T/b52.out")"
for p in red_8002_go_form red_8085_rule red_8083_render; do
  reset; abrief c-222 "$(cat "$B52/0-$p.md")"
  rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 52000000-0000-4000-8000-000000000001)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "52. RED CONTROL: the $p brief line passes [4] -> GO" ||
    fail "52. $p rc=$rc out=$(tail -2 "$T/out")"
done
for p in 'do-provision|ctrl_provision' 'DRY_RUN=0|ctrl_toolchain'; do
  reset; abrief c-222 "$(cat "$B52/1-${p#*|}.md")"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 52000000-0000-4000-8000-000000000002)
  run REVIEW_GO_MSG="$f"; refused "52. control: ${p#*|} still holds" $? 4 "owner-go keyword '${p%%|*}'"
done
# --- 59. a keyword that a brief only reports or forbids; C4 as the holder narrowed it (SPL-8595) -------------
# rc 4 held SPL-8471 (a-099's PASS b0a78a61): its brief names DRY_RUN=0 only
# in its Defect text, a check's quoted Advice and a Do NOT line; and SPL-8507
# (review 926ee0e0): ENV=prd only in its measurement line. rc 12 held
# SPL-8501 (a-110's PASS e3bb746b) on a brief-named test the holder had taken
# out of the lane (c-003 3d17abda). Each was ruled a false hold by hand. The
# red lines are those briefs' shapes (want 0); the controls run the keyword.
B58="$T/b58" && rm -rf "$B58" && mkdir -p "$B58"
b58() { printf '%s\n' "$3" >"$B58/$2-$1.md"; }
b58 red_8471_defect 0 $'## Defect (measured, n=1, sat, origin/master c4f23e0c19)\ndo_install_box_crons drops the paused marker: the next DRY_RUN=0 run of the installer re-enables the line.\n\n## Do\n1. Keep a paused line paused.'
b58 red_8471_defect_label 0 $'## Do\n1. Keep a paused line paused.\n\nDefect (n=1): the next DRY_RUN=0 run re-enables a paused line.'
b58 red_8471_advice 0 $'## Do\n1. Keep a paused line paused; the daily check prints Advice: "run DRY_RUN=0 ./run -a do_install_box_crons to re-install".'
b58 red_8471_donot_label 0 $'## Do\n1. Keep a paused line paused.\n\nDo NOT: Run do_install_box_crons with DRY_RUN=0 on any box.'
b58 red_8471_donot_items 0 $'## Do\n1. Keep a paused line paused.\n\n**Do NOT:**\n- Run do_install_box_crons with DRY_RUN=0 on any box.\n- Post in any topic.'
b58 red_8471_never 0 $'## Do\n1. Keep a paused line paused. Never run do_install_box_crons with DRY_RUN=0 on a live box.'
b58 red_8507_measured 0 $'## Do\n1. Fix the od-not-run rows. Measured n=1: `ENV=prd ./run -a do_spl_dispatch_check` on sat: 9 rows say od-not-run.'
b58 red_8507_label 0 $'Measured (sat): `ENV=prd ./run -a do_spl_dispatch_check` -> 9 rows.\n\n## Do\n1. Fix the od-not-run rows.'
b58 ctrl_do_step 1 $'## Defect\nthe next DRY_RUN=0 run re-enables it.\n\n## Do\n1. Then run `DRY_RUN=0 ./run -a do_install_box_crons` on deb.'
b58 ctrl_prd_apply 1 $'## Do\n1. `ENV=prd make do-provision STEP=019`, then apply.'
b58 ctrl_never_then 1 $'## Do\n- Never skip the plan; then run `DRY_RUN=0 ./run -a do_x`.'
b58 ctrl_never_comma 1 $'## Do\nNever wait, run `DRY_RUN=0 ./run -a do_x`.'
b58 ctrl_after_donot_items 1 $'**Do NOT:**\n- post in a topic\n\nRun `DRY_RUN=0 ./run -a do_x`.'
b58 ctrl_quoted_step 1 $'## Do\nRun "DRY_RUN=0 ./run -a do_x".'
b58 ctrl_measured_then_run 1 $'## Do\nAfter it is measured, run `DRY_RUN=0 ./run -a do_x` -> 0 rows.'
b58 ctrl_result_no_measure 1 $'## Do\n- `ENV=prd ./run -a do_spl_dispatch_check` on sat: fix what it prints.'
b58 ctrl_defect_word_step 1 $'## Do\n1. Fix the defect, then run `ENV=prd ./run -a do_x`.'
b58 ctrl_quote_after_then 1 $'## Do\n1. Check the output, then run "DRY_RUN=0 ./run -a do_x".'
b58 ctrl_quote_after_comma 1 $'## Do\n1. Read the message; "DRY_RUN=0 ./run -a do_x" applies it.'
b58 ctrl_fence_defect_comment 1 $'## Do\n```bash\n# Defect fix:\nDRY_RUN=0 ./run -a do_x\n```'
b58 ctrl_fence_tilde_measurement 1 $'## Do\n~~~\n# Measurements\n~~~\nRun `DRY_RUN=0 ./run -a do_x`.'
# shellcheck disable=SC2016 # the script is single-quoted on purpose
env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97
  for b in "$2"/*.md; do _spl_review_go_owner_go "$b" c-002 >/dev/null; r=$?; echo "$(basename "$b" .md) $r"; done' _ "$FUNC" "$B58" >"$T/b58.out" 2>&1
bad=$(awk '{ split($1, w, "-"); if (w[1] != $2) print }' "$T/b58.out")
n=$(wc -l <"$T/b58.out")
[[ -z "$bad" && $n == 21 ]] &&
  pass "59. RED CONTROL: the 8 report / prohibition shapes pass the owner-go scan, the 13 keyword steps hold" ||
  fail "59. scan n=$n (want 21), wrong: ${bad:-none} out=$(head -c 600 "$T/b58.out")"
reset; abrief c-222 "$(cat "$B58/0-red_8471_donot_items.md")"$'\n\n'"$(cat "$B58/0-red_8471_defect.md")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "59. RED CONTROL: the SPL-8471 brief shape passes [4] -> GO" ||
  fail "59. 8471 shape rc=$rc out=$(tail -2 "$T/out")"
reset; abrief c-222 "$(cat "$B58/1-ctrl_do_step.md")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "59. control: a Do step that runs DRY_RUN=0 still holds" $? 4 "owner-go keyword 'DRY_RUN=0'"
# C4: the reviewer brief's `Scope as narrowed` section names the tests C4 reads
narrow() { printf '\n## Scope as narrowed (c-003 3d17abda)\n%s\n\n## Report\nSend the verdict.\n' "$1" >>"$S/g-111/lifetime/brief.md"; }
c4brief=$'## Do\n1. Fix the pool.\n2. Tests: `bash csi-spl-orc/src/bash/tests/foo.tst.sh` and `bash csi-spl-orc/src/bash/features/spawn-agents/tests/test-tmux-close-window-windowless.sh`.'
reset; abrief c-222 "$c4brief"; narrow "Only foo.tst.sh: the windowless test is out of this lane."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "59. RED CONTROL: a brief-named test the holder narrowed out, not in ran: -> GO" ||
  fail "59. narrowed rc=$rc out=$(tail -2 "$T/out")"
reset; abrief c-222 "$c4brief"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "59. control: no Scope as narrowed, the brief-named test missing from ran:" $? 12 "test-tmux-close-window-windowless.sh"
reset; abrief c-222 "$c4brief"; narrow "Only the windowless test: test-tmux-close-window-windowless.sh."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; refused "59. control: a narrowed-in brief-named test missing from ran:" $? 12 "test-tmux-close-window-windowless.sh"
reset; abrief c-222 "$c4brief"; narrow "Nothing named here, the lane is smaller."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000006)
run REVIEW_GO_MSG="$f"; refused "59. control: a Scope as narrowed that names no test changes nothing" $? 12 "test-tmux-close-window-windowless.sh"
reset; abrief c-222 "## Do"$'\n'"1. Fix it. Tests: \`bash csi-spl-orc/src/bash/tests/foo.tst.sh\`."; narrow "foo.tst.sh and bar.tst.sh."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000007)
run REVIEW_GO_MSG="$f"; refused "59. control: a test the narrowed scope adds is required" $? 12 "bar.tst.sh"

# --- 53. the review-verified note of the other box (spec 206 F2, row R06, SPL-7833) -----------------------
# vnote <file-ts> <from> <msg id> <line state> [brief text|-] [extra header tokens] [sha]: one
# review-verified note in the holder's spool, as do_spl_review_verify sends it (the brief's text
# after its separator line, its trailing newline cut by the sender's $(cat); hash of the file)
vnote() {
  local h=none body
  [[ "${5:--}" != - ]] && h=$(printf '%s\n' "$5" | sha256sum | cut -d' ' -f1)
  body="review-verified: $3 ${7:-$SHA} line=$4 author-brief=$h${6:+ $6}"
  [[ "${5:--}" != - ]] && body+=$'\n\n'"--- author brief (sha256 $h) ---"$'\n'"$5"
  msg "$1" "$2" "$body" "5$(printf '%07d' "$RANDOM")-0000-4000-8000-${3: -12}" note >/dev/null
}
# run50: the action with the default REVIEW_GO_REMOTE_VERIFY (1; run() pins 0 for cases 1-52)
run50() { run REVIEW_GO_REMOTE_VERIFY= "$@"; }
# xline: the R7 line of g-111, its log on boxb (the reviewer's box)
xline() { line g-111 grok PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh' boxb | sed 's/^review: g-111@boxa /review: g-111@boxb /'; }
# waited <case> <rc>: the message waits: rc 0 (REVIEW_GO_MSG), no GO, no note, nothing logged
waited() {
  if (( $2 == 0 )) && [[ $(gos) == 0 && $(holds) == 0 && ! -s "$LOG" ]] && grep -q 'waits for a review-verified note from role seat 1 of boxb' "$T/out"; then
    pass "$1: waits, nothing sent or logged"
  else fail "$1: rc=$2 gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
}
goed() {
  if (( $2 == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -qE "^PASS [^ ]+ $3 $TASK c-222 g-111 $SHA$" "$LOG"; then pass "$1: GO, one PASS row"
  else fail "$1: rc=$2 gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
}
LATE=2026-10-28T12:25:00Z
# rc 6: the reviewer's log on boxb
M=50000000-0000-4000-8000-000000000001
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
run50 REVIEW_GO_MSG="$f"; waited "53. rc 6 with no note yet, 1 min old" $?
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. rc 6 with no note past REVIEW_GO_VERIFY_WAIT -> the hold as before" $? 6 "no review-verified note for this msg and sha from role seat 1 of boxb"
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
run50 REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY=0; refused "53. REVIEW_GO_REMOTE_VERIFY=0 (the undo): rc 6 at once" $? 6 "log is on box boxb: run the check there"
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN rc 6: line=ok from c-001@boxb (role seat 1 of the reviewer's box)" $? $M
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote 20261028T120100Z g-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN rc 6: seat 1 of boxb under another vendor letter (g-001@boxb)" $? $M
for bad in c-513@boxb c-001@boxc c-001 c-002@boxb; do
  reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
  vnote 20261028T120100Z "$bad" $M ok "review-verified on boxb by role seat 1 c-001@boxb" "author=c-222@boxa branch=review/c002-x"
  run50 REVIEW_GO_MSG="$f"; waited "53. RED CONTROL a forged line=ok from $bad (not role seat 1 of boxb) is ignored" $?
  run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL ... and after the wait it is held, never GO ($bad)" $? 6 "no review-verified note"
done
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote 20261028T120100Z c-001@boxb 50000000-0000-4000-8000-0000000000ff ok
vnote 20261028T120100Z c-001@boxb $M ok "" 0123456789abcdef0123456789abcdef01234567
run50 REVIEW_GO_MSG="$f"; waited "53. RED CONTROL a note for another msg, or for another sha, is not this one's" $?
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote 20261028T120100Z c-001@boxb $M rc1
run50 REVIEW_GO_MSG="$f"; refused "53. line=rc1 from boxb -> rc 8" $? 8 "review line check failed on box boxb (line=rc1"
# rc 7: the author on boxb
M=50000000-0000-4000-8000-000000000002
reset7() { reset; rbrief g-111 "c-222@boxb (claude), SPL-1" "${SHA:0:12}"; rm -rf "${S:?}/c-222"; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" $M); }
reset7; run50 REVIEW_GO_MSG="$f"; waited "53. rc 7 with no note yet" $?
reset7; vnote 20261028T120100Z c-001@boxb $M rc2 "Do: a small orc fix. Tests green."
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN rc 7: the author brief from c-001@boxb, its hash checks (line=rc2 there: the log is here)" $? $M
reset7; vnote 20261028T120100Z c-001@boxb $M rc2 $'Do: a small orc fix.\nThen ENV=prd ./run -a do_x.'
run50 REVIEW_GO_MSG="$f"; refused "53. RED CONTROL the carried brief names ENV=prd -> rc 4 (owner-go on the carried text)" $? 4 "owner-go keyword 'ENV=prd'"
reset7; vnote 20261028T120100Z c-001@boxb $M rc2 "Do: a small orc fix. Run bash csi-spl-orc/src/bash/tests/bar.tst.sh."
run50 REVIEW_GO_MSG="$f"; refused "53. RED CONTROL C4 reads the carried brief: bar.tst.sh not in ran: -> rc 12" $? 12 "bar.tst.sh"
reset7; vnote 20261028T120100Z c-001@boxb $M rc2 "Do: a small orc fix."
p=$(grep -l 'review-verified' "$S/c-002/inbox/"*.json) &&
  python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); m["body"]=m["body"].replace("small","ENV=prd"); json.dump(m,open(sys.argv[1],"w"))' "$p"
run50 REVIEW_GO_MSG="$f"; refused "53. RED CONTROL a carried text that is not the hashed brief -> rc 7" $? 7 "carries mismatch author brief"
reset7; vnote 20261028T120100Z c-001@boxb $M rc2
run50 REVIEW_GO_MSG="$f"; refused "53. author-brief=none -> rc 7" $? 7 "carries none author brief"
reset7; vnote 20261028T120100Z c-222@boxb $M rc2 "Do: a small orc fix."
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL the author itself on boxb is not role seat 1 -> rc 7 after the wait" $? 7 "no review-verified note"
# cross-box rc 3: the reviewer on boxb, no brief for it here
M=50000000-0000-4000-8000-000000000003
reset3() { reset; rm -rf "${S:?}/g-111" "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxb "$(xline)" $M); }
reset3; run50 REVIEW_GO_MSG="$f"; waited "53. cross-box rc 3 with no note yet" $?
reset3; vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN cross-box rc 3 (and rc 6): the author row and line=ok from c-001@boxb" $? $M
reset3; vnote 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; refused "53. a note with no author= -> rc 3" $? 3 "names no author=<id>@<box>"
reset3; vnote 20261028T120100Z c-001@boxb $M ok - "author=g-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; refused "53. the note's author is still checked: same vendor -> rc 2" $? 2 "shares the vendor of author g-222"
reset3; vnote 20261028T120100Z c-001@boxa $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL seat 1 of this box (boxa) for a boxb reviewer -> rc 3" $? 3 "no review-verified note"
# the note is for the review message's own task: task= in its header, else its spool task_id
# is the review task or review-verify (the verifier's task, no task= written yet)
reset3; TASK=other-task vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL a note on another task, no task= -> rc 3" $? 3 "no review-verified note"
reset3; TASK=review-verify vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN the verifier's note on task review-verify, no task=" $? $M
reset3; TASK=review-verify vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=other-task"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL a note whose task= names another task -> rc 3" $? 3 "no review-verified note"
reset3; vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=other-task"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL task= beats a matching spool task_id -> rc 3" $? 3 "no review-verified note"
RT=$TASK; reset3; TASK=review-verify vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$RT"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN a note on task review-verify whose task= names the review task" $? $M
RV_UUID=c0214d07-fc22-5ff7-bf61-571ddd64586a
reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN a note on relayed review-verify uuid5 task_id, no task=" $? $M
reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=other-task"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL a note on relayed review-verify uuid5 whose task= names another task -> rc 3" $? 3 "no review-verified note"
reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$RT"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN a note on relayed review-verify uuid5 whose task= names the review task" $? $M
NT="review-c-123"
NT_UUID="$(python3 -c 'import sys,uuid; print(uuid.uuid5(uuid.NAMESPACE_URL,"spool-task:"+sys.argv[1]))' "$NT")"
OLD_TASK="$TASK"
TASK="$NT_UUID"; reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$NT"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN a named review task relayed to uuid5 matched by note task=<local name>" $? $M
TASK="$NT"; reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$NT_UUID"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN reverse case: local named review task matched by note task=<relayed uuid5>" $? $M
TASK="$NT"; reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=$NT"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN local named review task matched by note task=<local name>" $? $M
TASK="$NT_UUID"; reset3; TASK="$NT" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x"
run50 REVIEW_GO_MSG="$f"; goed "53. GREEN relayed named review task matched by note spool task_id=<local name> without task=" $? $M
TASK="$NT_UUID"; reset3; TASK="$RV_UUID" vnote 20261028T120100Z c-001@boxb $M ok - "author=c-222@boxa branch=review/c002-x task=other-name"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. RED CONTROL relayed named review task whose task= names another name -> rc 3" $? 3 "no review-verified note"
# SPL-8493: the SPL-8395 row 2 fields (sat's c-003 held rc 6 VERIFY-WAIT on 2026-12-18): the review
# on its own uuid task, the reviewer's log on boxb; boxb's role seat 1 answers on the relayed
# review-verify uuid5 task_id with no task= (the note as the sender wrote it then), and with
# task=<the review task> (as it writes it since 2d3c7a33e); the note in the holder's archive/
M=50000000-0000-4000-8000-000000008493
TASK=403ec93e-0000-4000-8000-000000008493
vrc6() { TASK="$RV_UUID" msg 20261028T120100Z c-001@boxb "review-verified: $M $SHA line=ok author-brief=none$1" "5$(printf '%07d' "$RANDOM")-0000-4000-8000-000000008493" note archive >/dev/null; }
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
run50 REVIEW_GO_MSG="$f"; waited "53. SPL-8493 rc 6 on a uuid review task, no note yet" $?
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M); vrc6 ""
run50 REVIEW_GO_MSG="$f"; goed "53. SPL-8493 RED CONTROL rc 6: an archived note on the relayed review-verify uuid5, no task= -> GO" $? $M
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M); vrc6 " author=c-222@boxa branch=review/c002-x task=$TASK"
run50 REVIEW_GO_MSG="$f"; goed "53. SPL-8493 rc 6: the note as the sender writes it now (task=<review task>) -> GO" $? $M
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M); vrc6 " task=665f4b9c-787d-5511-bf62-54f5ec000000"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "53. SPL-8493 control rc 6: task= names another review task -> held" $? 6 "no review-verified note"
TASK="$OLD_TASK"
# the cron scan: a waiting message is checked again; the note arrives -> one GO
M=50000000-0000-4000-8000-000000000004
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" $M >/dev/null
run50; [[ $(gos) == 0 && ! -s "$LOG" ]] && pass "53. cron tick 1: waits, the message not marked seen" || fail "53. tick 1: gos=$(gos) log=$(cat "$LOG")"
vnote 20261028T120300Z c-001@boxb $M ok
run50; run50; [[ $(gos) == 1 && $(count "$LOG" "^PASS .* $M ") == 1 ]] && pass "53. ticks 2-3: the note arrived -> one GO" || fail "53. ticks: gos=$(gos) log=$(cat "$LOG")"
reset; run50 REVIEW_GO_VERIFY_WAIT=60; (( $? == 1 )) && grep -q 'FATAL REVIEW_GO_VERIFY_WAIT' "$T/out" && pass "53. a wait not below REVIEW_GO_MAX_AGE is refused" || fail "53. wait 60: $(tail -2 "$T/out")"
# rc 13: an open W in a PASS
M=50000000-0000-4000-8000-000000000005
r13() {
  reset; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed "s#| read: 1 PASS 0 failures |#| read: $2 |#")" $M)
  run50 REVIEW_GO_MSG="$f"; rc=$?
  if [[ "$3" == 13 ]]; then refused "53. rc 13: $1" $rc 13 "open blocking finding"; else goed "53. rc 13 control: $1" $rc $M; fi
}
r13 "RED CONTROL an open W1 with a file:line" 'W1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "W1..W5 blocking" '33/33 PASS; W1..W5 blocking' 13
r13 "W1 not fixed" 'W1 not fixed; 3 PASS' 13
r13 "W1 fixed. W2 a race" 'W1 fixed. W2 a race in x.sh' 13
r13 "RED CONTROL a space between W and the digits" 'W 1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "RED CONTROL the lower-case form" 'w1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "w1 and W 2 closed" 'w1 closed; W 2 fixed; 5 PASS' 0
r13 "RED CONTROL two spaces between W and the digits" 'W  1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
# a tab in the line: _spl_review_go_scan drops any review line holding a tab
# (since SPL-4101), so it never reaches a GO, before and after R06: rc 1
reset; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed "s#| read: 1 PASS 0 failures |#| read: W\t1 x.sh:12 drops the lock; 5 PASS |#")" $M)
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && [[ $(gos) == 0 ]] && grep -q "holds no review line" "$T/out" &&
  pass "53. rc 13: a tab between W and the digits: the scan drops the line, no GO (rc 1)" || fail "53. tab line rc=$rc gos=$(gos) out=$(cat "$T/out")"
# the reader itself, called directly: every whitespace run between W and the
# digits reads W1 (RED on 670ffbe41b: two spaces, tab, no-break space)
ow() { bash -c 'source "$0" && _spl_review_go_open_w "$1"' "$FUNC" "review: g-111@boxa grok PASS abc ran: x | read: $1 | log: y"; }
for v in 'W  1 x' $'W\t1 x' $'W\xc2\xa01 x' $'w \t 1 x'; do
  got=$(ow "$v"); rc=$?
  (( rc == 0 )) && [[ "$got" == W1 ]] && pass "53. rc 13 reader: $(printf %q "$v") reads an open W1" || fail "53. reader $(printf %q "$v") rc=$rc got=$got"
done
r13 "RED CONTROL a no-break space between W and the digits" $'W 1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "RED CONTROL a negated close: isn't closed" "W1 isn't closed; 5 PASS" 13
r13 "RED CONTROL a negated close: cannot be closed" 'W1 cannot be closed; 5 PASS' 13
r13 "RED CONTROL a comma splits clauses: W1 open, W2 closed" 'W1 open, W2 closed; 5 PASS' 13
r13 "RED CONTROL the close word follows another ref: W1 open, W2 and N1 closed" 'W1 open, W2 and N1 closed; 5 PASS' 13
r13 "W1, W2 and N1-N4 verified fixed" 'W1, W2 and N1-N4 verified fixed; 5 PASS' 0
r13 "W1 W2 N1 resolved" 'W1 W2 N1 resolved; 5 PASS' 0
r13 "W1 at a file:line fixed" 'W1 csi-spl-orc/x.sh:43 fixed; 5 PASS' 0
r13 "a code-span W1 stays held" '`W1` csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "W1-W3 closed" '0 W, 0 N; W1-W3 and N1-N3 closed on the delta; 9 PASS' 0
r13 "W1 and W2 closed in one clause" 'W1 closed (a) and W2 closed (b); unit 18/18' 0
r13 "W1-W4 folded" 'W1-W4 folded cleanly; hygiene rc 0' 0
r13 "no W at all" '5 PASS, 0 failures' 0
# SPL-8492: a W<n> inside free text of read: (a red-control count) is no
# finding; only a W<n> where a finding line starts is (RED on 60a28ae19)
r13 "RED CONTROL SPL-8492 a W1 inside a test-count phrase GOs" 'section 53 alone 0 fail head, 4 fail with origin/master funcs, 3 fail (the W1 cases) with b674dce8 funcs' 0
r13 "SPL-8492 an open W1 after a count still holds" 'section 53 alone 0 fail head, W1 csi-spl-orc/x.sh:12 drops the lock' 13
r13 "SPL-8492 an open bold W1 after a label still holds" 'blocking: **W1** x.sh:12 drops the lock; 5 PASS' 13

# --- 63. a test sentence's keyword is no owner go; a W<n> a red control proved fixed is closed (SPL-8911) -----
# rc 4 held SPL-8862 r2 (hold 4700b24d): its takeover brief names DRY_RUN=0 in
# a RED-first test case only; rc 13 held it too (hold 9170f847): c-143's PASS
# cd7590ef reads `W1 control: ... green on head`. Both lines are verbatim.
B63="$T/b63" && rm -rf "$B63" && mkdir -p "$B63"
b63() { printf '%s\n' "$3" >"$B63/$2-$1.md"; }
b63 red_8862_test_case 0 $'## Do\n2. RED first: a case in `spl-auth-replica-resume.tst.sh` with one seat on a live gate and another whose restore exits 1, AUTH_REPLICA_CHANGED=1 DRY_RUN=0: expect rc 76 and resume.pending kept.'
b63 red_tests_dir 0 $'## Do\n1. Add a case to csi-spl-orc/src/bash/tests/x.tst.sh run with ENV=prd.'
b63 ctrl_prd_run 1 $'## Do\n1. run `ENV=prd DRY_RUN=0 ./run -a do_x`'
b63 ctrl_test_then_run 1 $'## Do\n1. Add the case in x.tst.sh. Then run `DRY_RUN=0 ./run -a do_x` on deb.'
# shellcheck disable=SC2016 # the script is single-quoted on purpose
env SPOOL_ROOT="$S" bash -c 'source "$1" || exit 97
  for b in "$2"/*.md; do _spl_review_go_owner_go "$b" c-002 >/dev/null; r=$?; echo "$(basename "$b" .md) $r"; done' _ "$FUNC" "$B63" >"$T/b63.out" 2>&1
bad=$(awk '{ split($1, w, "-"); if (w[1] != $2) print }' "$T/b63.out")
n=$(wc -l <"$T/b63.out")
[[ -z "$bad" && $n == 4 ]] &&
  pass "63. RED CONTROL: the 2 test-sentence keywords pass the owner-go scan, the 2 run steps hold" ||
  fail "63. scan n=$n (want 4), wrong: ${bad:-none} out=$(head -c 600 "$T/b63.out")"
t63="bash csi-spl-orc/src/bash/tests/spl-auth-replica-resume.tst.sh"
reset; abrief c-222 "$(cat "$B63/0-red_8862_test_case.md")"; rlog g-111 "$t63"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "$t63")" 63000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "63. RED CONTROL: the SPL-8862 test-case line passes [4] -> GO" ||
  fail "63. 8862 test case rc=$rc out=$(tail -2 "$T/out")"
reset; abrief c-222 "$(cat "$B63/1-ctrl_prd_run.md")"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 63000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "63. control: a run step with ENV=prd and no test word still holds" $? 4 "owner-go keyword 'ENV=prd'"
M=63000000-0000-4000-8000-000000000003
r13 "RED CONTROL SPL-8911 c-143's W1 control green on head is closed" 'W1 control: head with the 76e9e4647 spl-auth-replica-resume.func.sh: 1 failure (15 gated+failed rc=1 pending=gone), green on head.' 0
r13 "SPL-8911 W1 open stays open" 'W1 open; 5 PASS' 13
r13 "SPL-8911 W1 at a file:line stays open" 'W1 csi-spl-orc/x.sh:12 drops the lock; 5 PASS' 13
r13 "SPL-8911 a control not green on head stays open" 'W1 control: red on base, not green on head; 5 PASS' 13
r13 "SPL-8911 green on head in the next clause closes nothing" 'W1 control: red on base; green on head; 5 PASS' 13

# --- 54. a revert land request: a pure inverse GOs without an R7 (spec 206 F5, row R08) ---------------
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
G54=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
# c54 <subject> <path=line>...: one commit on repo2's HEAD; prints its sha
c54() {
  local m="$1" kv
  shift
  for kv in "$@"; do
    mkdir -p "$(dirname "$T/repo2/${kv%%=*}")" && printf '%s\n' "${kv#*=}" >"$T/repo2/${kv%%=*}"
    "${G[@]}" -C "$T/repo2" add "${kv%%=*}"
  done
  "${G[@]}" -C "$T/repo2" commit -qm "$m" && "${G[@]}" -C "$T/repo2" rev-parse HEAD
}
S54=$(c54 "fix(orc, SPL-2): the lane's first change" csi-spl-orc/rv.sh="one")
E54=$(c54 "fix(orc, SPL-2): the lane's second change" csi-spl-orc/rv.txt="two")
"${G[@]}" -C "$T/repo2" push -q origin HEAD:master
# rv54 <tree-ish> <branch> <parent>...: a commit with that tree on those parents, pushed as <branch>; prints its sha
rv54() {
  local t="$1" b="$2" c ps=()
  shift 2
  for c in "$@"; do ps+=(-p "$c"); done
  c=$("${G[@]}" -C "$T/repo2" commit-tree "$t^{tree}" "${ps[@]}" -m "revert(orc, SPL-2): undo the lane") &&
    "${G[@]}" -C "$T/repo2" push -q origin "$c:refs/heads/$b" && echo "$c"
}
# rmsg <id> <sha> <branch> <range> [from]: the revert request; prints its path
rmsg() { msg 20261028T115900Z "${5:-c-222@boxa}" "revert: c-222@boxa $2 $3${4:+ $4}" "$1"; }
P54=$(rv54 "$G54" "revert/${E54:0:12}" "$E54")
reset; f=$(rmsg 54000000-0000-4000-8000-000000000001 "$P54" "revert/${E54:0:12}" "$G54..$E54")
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && ! grep -q '^PASS ' "$LOG" &&
  grep -qF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $P54 (revert: a pure inverse of ${G54:0:12}..${E54:0:12}" "$T/s/sent.log" &&
  grep -qxE "POSTLAND 20[0-9-]+T[0-9:]+Z 54000000-0000-4000-8000-000000000001 $TASK c-222 $P54 due=2026-10-28T13:00:00Z n=1" "$LOG"; then
  pass "54. GREEN: a pure revert (one commit on the range end, the tree of <range start>^) -> GO without PASS, POSTLAND due 1 h later (n=1)"
else fail "54. revert GO rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
run; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(count "$LOG") == 1 ]] && pass "54. the cron tick reads the revert request once: no second GO" ||
  fail "54. resent rc=$rc gos=$(gos) log=$(cat "$LOG")"
reset; f=$(rmsg 54000000-0000-4000-8000-000000000002 "$P54" "revert/${E54:0:12}" "$G54..$E54")
run REVIEW_GO_MSG="$f" DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && grep -q "PLAN GO $P54 to c-222@boxa .*revert" "$T/out" &&
  pass "54. the dry run prints PLAN GO, sends and logs nothing" || fail "54. dry rc=$rc out=$(tail -3 "$T/out")"
# the impure ones: n54 <id> <label> <sha> <branch> <range> <rc> <log grep>; each rc 17 one GOs with the purity check planted to 0 (control h)
H54=0
n54() {
  reset; f=$(rmsg "54000000-0000-4000-8000-0000000000$1" "$3" "$4" "$5")
  run REVIEW_GO_MSG="$f"; refused "54. RED CONTROL: $2" $? "$6" "$7"
  if [[ "$6" == 17 ]]; then
    reset; f=$(rmsg "54000000-0000-4000-8000-0000000000$1" "$3" "$4" "$5")
    run REVIEW_GO_MSG="$f" RUN_PRE='_spl_review_go_revert_pure() { return 0; }'
    [[ $(gos) == 1 ]] && H54=$((H54 + 1))
  fi
}
"${G[@]}" -C "$T/repo2" checkout -q --detach "$G54"
X54=$(c54 "tmp" csi-spl-orc/extra.sh="added")
n54 11 "a revert that also adds a line" "$(rv54 "$X54" revert/x-add "$E54")" revert/x-add "$G54..$E54" 17 "not a pure inverse: its tree is not the tree of ${S54:0:12}^"
Q1=$(rv54 "$X54" revert/x-two "$E54"); Q2=$(rv54 "$G54" revert/x-two "$Q1")
n54 12 "a second commit on the revert branch under a byte-equal tip" "$Q2" revert/x-two "$G54..$E54" 17 "not a pure inverse: .* 2 commits on the range end"
n54 13 "a merge revert under a byte-equal tip (first parent the range end)" "$(rv54 "$G54" revert/x-merge "$E54" "$X54")" revert/x-merge "$G54..$E54" 17 "not a pure inverse: .* 2 commits on the range end"
n54 14 "a revert whose parent is not the range end" "$(rv54 "$G54" revert/x-parent "$S54")" revert/x-parent "$G54..$E54" 17 "not a pure inverse: its parent is not the range end ${E54:0:12}"
"${G[@]}" -C "$T/repo2" checkout -q --detach "$E54"
O54=$(c54 "fix(orc, SPL-2): off master" csi-spl-orc/rv.txt="three")
n54 15 "a range that is not on origin/master" "$(rv54 "$G54" revert/x-off "$O54")" revert/x-off "$G54..$O54" 17 "not a pure inverse: the range end ${O54:0:12} is not on origin/master"
n54 16 "a range with a merge commit" "$(rv54 "$G54" revert/x-mrange "$E54")" revert/x-mrange "$X54..$E54" 17 "not a pure inverse: ${X54:0:12}..${E54:0:12} is no linear range"
n54 17 "a merge revert whose second parent is in the range (one commit on the range end)" "$(rv54 "$G54" revert/x-merge2 "$E54" "$S54")" revert/x-merge2 "$G54..$E54" 17 "not a pure inverse: it is a merge commit"
"${G[@]}" -C "$T/repo2" checkout -q --detach "$E54"
c54 "fix(orc, SPL-3): a later lane" csi-spl-orc/later.txt="later" >/dev/null && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
n54 18 "a range end that is no longer the head of origin/master" "$P54" "revert/${E54:0:12}" "$G54..$E54" 17 "not a pure inverse: the range end ${E54:0:12} is not the head of origin/master"
# the scope of the range: rdb (S8), cnf, terraform; an owner-go commit message
for k in rdb=csi-spl-rdb/src/sql/postgres/spool-hub/0999_x.sql cnf=csi-spl-cnf/csi-spl/all.env.yaml tf=csi-spl-iac/src/terraform/x/main.tf; do
  "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
  e=$(c54 "fix(orc, SPL-2): touches ${k%%=*}" "${k#*=}=x") && b=$("${G[@]}" -C "$T/repo2" rev-parse HEAD~1)
  "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
  reset; f=$(rmsg 54000000-0000-4000-8000-0000000000"$((20 + ${#k}))" "$(rv54 "$b" "revert/x-${k%%=*}" "$e")" "revert/x-${k%%=*}" "$b..$e")
  run REVIEW_GO_MSG="$f"; refused "54. RED CONTROL: a range touching ${k#*=} is no auto-revert" $? 18 "touches ${k#*=} .*fix forward or ask the owner"
done
# a rename out of csi-spl-rdb/ (git diff names only the target unless --no-renames), and a .TF spelled upper case
"${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
b=$(c54 "fix(rdb, SPL-2): a migration" csi-spl-rdb/src/sql/postgres/spool-hub/0998_y.sql="create table y (i int);")
"${G[@]}" -C "$T/repo2" mv csi-spl-rdb/src/sql/postgres/spool-hub/0998_y.sql tmp-0998_y.sql &&
  "${G[@]}" -C "$T/repo2" commit -qm "fix(orc, SPL-2): move it out" && e=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:master
reset; f=$(rmsg 54000000-0000-4000-8000-000000000027 "$(rv54 "$b" revert/x-mv "$e")" revert/x-mv "$b..$e")
run REVIEW_GO_MSG="$f"; refused "54. RED CONTROL: a range that renames a migration out of csi-spl-rdb/ is no auto-revert" $? 18 "touches csi-spl-rdb/src/sql/postgres/spool-hub/0998_y.sql "
e=$(c54 "fix(orc, SPL-2): an upper-case tf" csi-spl-orc/x/MAIN.TF="x") && b=$("${G[@]}" -C "$T/repo2" rev-parse HEAD~1)
"${G[@]}" -C "$T/repo2" push -q origin HEAD:master
reset; f=$(rmsg 54000000-0000-4000-8000-000000000028 "$(rv54 "$b" revert/x-uptf "$e")" revert/x-uptf "$b..$e")
run REVIEW_GO_MSG="$f"; refused "54. RED CONTROL: a range touching an upper-case .TF is no auto-revert" $? 18 "touches csi-spl-orc/x/MAIN.TF "
MID54=6b1f2c3d-0000-4000-8000-00000000abcd
for m in "DRY_RUN=0" $'DRY_RUN=0\n\nOwner-go: '"$MID54"; do
  "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
  e=$(c54 "fix(orc, SPL-2): run the cron with $m" csi-spl-orc/og.sh="${#m}") && b=$("${G[@]}" -C "$T/repo2" rev-parse HEAD~1)
  "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
  reset; printf '{"msg_id":"%s","from":"HUM-10"}\n' "$MID54" >"$S/c-002/archive/x-${MID54:0:8}.json"
  f=$(rmsg 54000000-0000-4000-8000-0000000000"$((30 + ${#m}))" "$(rv54 "$b" "revert/x-og${#m}" "$e")" "revert/x-og${#m}" "$b..$e")
  run REVIEW_GO_MSG="$f"; rc=$?
  refused "54. RED CONTROL: a range commit message naming DRY_RUN=0$([[ $m == *Owner-go* ]] && echo ' with an Owner-go: line')" "$rc" 4 "owner-go range: a commit message of it names an owner-go keyword"
done
reset; f=$(rmsg 54000000-0000-4000-8000-000000000041 "$P54" "revert/${E54:0:12}" "")
run REVIEW_GO_MSG="$f"; refused "54. a revert line with no range is refused" $? 1 "not a revert line"
reset; f=$(rmsg 54000000-0000-4000-8000-000000000042 "$P54" "revert/${E54:0:12}" "$G54..$E54" g-111@boxa)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && pass "54. a revert line sent by another agent than its author is not read" ||
  fail "54. foreign sender rc=$rc gos=$(gos) log=$(cat "$LOG")"
[[ "$H54" == 8 ]] && pass "54. CONTROL h: with the purity check planted to 0 the 8 impure reverts each GO, so the rc 17 checks FAIL without it" ||
  fail "54. CONTROL h: only $H54 of 8 impure reverts GO without the purity check: the rc 17 checks prove less"

# --- 55. review depth by file type: docs-only (spec 206 F12, SPL-8334) --------------------------------------
D55=$(dcommit review/c222-depth "docs(orc, SPL-1): the guide says why" csi-spl-doc/doc/md/guide.md="a fix")
M55=55000000-0000-4000-8000-000000000001
reset55() { reset; rm -rf "${S:?}/c-222"; f=$(dmsg $M55 "$D55" review/c222-depth c-222@boxb "docs-only: c-222@boxb $D55 review/c222-depth"); }
reset55; run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY=; refused "55. RED CONTROL depth full (today): a docs-only author on boxb with no brief here -> rc 7 at once" $? 7 "docs-only author c-222@boxb has no brief on this box"
reset55; run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short; rc=$?
(( rc == 0 )) && [[ $(gos) == 0 && $(holds) == 0 && ! -s "$LOG" ]] && grep -q 'waits for a review-verified note from role seat 1 of boxb' "$T/out" &&
  pass "55. depth short, no note yet: waits, nothing sent or logged" || fail "55. short wait rc=$rc log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset55; vnote 20261028T120100Z c-001@boxb $M55 ok "Do: a docs fix of the guide." "" "$D55"
run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short; rc=$?
if (( rc == 0 )) && [[ $(gos) == 1 ]] && grep -qF -- "--to c-222@boxb --kind task --task $TASK --body GO $D55 (docs-only" "$T/s/sent.log" &&
  grep -qE "^POSTLAND [^ ]+ $M55 $TASK c-222 $D55 due=2026-10-28T13:00:00Z n=1$" "$LOG"; then
  pass "55. depth short: the author brief from c-001@boxb -> GO without PASS, POSTLAND"
else fail "55. short GO rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
reset55; vnote 20261028T120100Z c-001@boxb $M55 ok $'Do: a docs fix.\nThen ENV=prd ./run -a do_x.' "" "$D55"
run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short; refused "55. RED CONTROL depth short: the carried brief names ENV=prd -> rc 4" $? 4 "owner-go keyword 'ENV=prd'"
reset55; vnote 20261028T120100Z c-513@boxb $M55 ok "Do: a docs fix of the guide." "" "$D55"
run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short; rc=$?
(( rc == 0 )) && [[ $(gos) == 0 && ! -s "$LOG" ]] && pass "55. RED CONTROL a note from c-513@boxb (not role seat 1): waits" || fail "55. forged rc=$rc gos=$(gos)"
run REVIEW_GO_MSG="$f" REVIEW_GO_REMOTE_VERIFY= REVIEW_DEPTH_DOCS=short REVIEW_GO_NOW=$LATE; refused "55. ... past the wait it is held rc 7, never GO" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxb"
# land55 <subject> <path=line>: one commit on origin/master; its POSTLAND row (11:30Z, due 12:30Z); prints the sha
land55() {
  local m="$1" kv
  shift
  "${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master
  for kv in "$@"; do
    mkdir -p "$(dirname "$T/repo2/${kv%%=*}")" && printf '%s\n' "${kv#*=}" >"$T/repo2/${kv%%=*}" && "${G[@]}" -C "$T/repo2" add "${kv%%=*}"
  done
  "${G[@]}" -C "$T/repo2" commit -qm "$m" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
  "${G[@]}" -C "$T/repo2" rev-parse HEAD
}
L55=$(land55 "docs(orc, SPL-1): the help page" csi-spl-doc/doc/help/h55.md="help")
S55=$(land55 "docs(s1, SPL-1): the design note" csi-spl-doc/specs/1-x/spec.md="design")
row55() { reset; printf 'POSTLAND 2026-10-28T11:30:00Z %s %s c-222 %s due=2026-10-28T12:30:00Z n=1\n' "$1" "$TASK" "$2" >"$LOG"; }
body55() { printf -- '--body REVIEW-GO POSTLAND LANDED (rounds-rulebook 2.7.3, SPL-6924): docs-only msg %s on task %s: c-222'"'"'s %s landed on master as %s (oldest first). %s on those master commit(s), its R7 line on %s, by 2026-10-28T13:00:00Z; a FAIL is a revert plus a fix lane.' \
  "$1" "$TASK" "${2:0:12}" "$2" "$3" "$2"; }
SHORT55="Place a SHORT docs check seat (rounds-rulebook 2.7.3, review depth short: of any vendor but the author's, it reads only the diff (git show), runs no test, under 5 min)"
row55 $M55 "$L55"; run REVIEW_DEPTH_DOCS=short; rc=$?
(( rc == 0 )) && [[ $(holds) == 1 ]] && grep -qF -- "$(body55 $M55 "$L55" "$SHORT55")" "$T/s/sent.log" &&
  pass "55. depth short, a help page landed: the LANDED note asks for a SHORT docs check seat" || fail "55. short LANDED rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
row55 $M55 "$S55"; run REVIEW_DEPTH_DOCS=short; rc=$?
(( rc == 0 )) && [[ $(holds) == 1 ]] && grep -qF -- "$(body55 $M55 "$S55" "Place a cross-vendor R7 seat")" "$T/s/sent.log" && ! grep -q SHORT "$T/s/sent.log" &&
  pass "55. RED CONTROL depth short, a spec file landed: the full cross-vendor R7 seat" || fail "55. spec LANDED sent=$(cat "$T/s/sent.log")"
C55=$(land55 "revert(orc, SPL-1): back out p-short" csi-spl-orc/src/bash/run/p-short.func.sh="echo x")
X55=$(land55 "docs(orc, SPL-1): docs and code" csi-spl-doc/doc/md/x55.md="x" csi-spl-orc/src/bash/run/x55.func.sh="echo x")
U55=$(land55 "docs(s1, SPL-1): a non-ASCII spec" "csi-spl-doc/specs/1-x/$(printf '\xc3\xa9').md=design")
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master &&
  ln -s ../../../csi-spl-orc/run "$T/repo2/csi-spl-doc/doc/md/l55.md" && "${G[@]}" -C "$T/repo2" add csi-spl-doc/doc/md/l55.md &&
  "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): a link" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
K55=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
# R7 c-835 W1: a *.md that drives code or agents is not docs
F55=$(land55 "docs(orc, SPL-1): a test fixture" csi-spl-orc/src/bash/tests/fixtures/f55/spec.md="fixture")
E55=$(land55 "docs(orc, SPL-1): a fixture file" csi-spl-orc/src/bash/features/f55/tests/today.fixture.md="fixture")
D55=$(land55 "docs(orc, SPL-1): a doc-tree test fixture" csi-spl-doc/doc/md/tests/f55.md="fixture")
SK55=$(land55 "docs(orc, SPL-1): a skill" csi-spl-orc/src/bash/features/f55/assets/skills/s55/SKILL.md="skill")
CM55=$(land55 "docs(orc, SPL-1): a claude-md part" csi-spl-orc/src/bash/features/f55/assets/claude/claude-md/55-x.md="rule")
GH55=$(land55 "docs(ci, SPL-1): a PR template" .github/pull_request_template.md="tpl")
AG55=$(land55 "docs(orc, SPL-1): the agents file" AGENTS.md="agents")
# R7 c-304 W1: agent-steering *.md under csi-spl-doc/ is not docs either
SP55=$(land55 "docs(orc, SPL-1): a spec-kit prompt" csi-spl-doc/.specify/extensions/git/commands/speckit.git.commit.md="git add .")
ST55=$(land55 "docs(orc, SPL-1): a spec-kit template" csi-spl-doc/.specify/templates/plan-template.md="tpl")
SM55=$(land55 "docs(orc, SPL-1): the spec-kit constitution" csi-spl-doc/.specify/memory/constitution.md="law")
DC55=$(land55 "docs(orc, SPL-1): a nested CLAUDE.md" csi-spl-doc/CLAUDE.md="rules")
DA55=$(land55 "docs(orc, SPL-1): a nested AGENTS.md" csi-spl-doc/doc/md/AGENTS.md="agents")
DG55=$(land55 "docs(orc, SPL-1): a nested GEMINI.md" csi-spl-doc/doc/md/GEMINI.md="agents")
DS55=$(land55 "docs(orc, SPL-1): a doc-tree SKILL.md" csi-spl-doc/doc/md/s55/SKILL.md="skill")
DL5C=$(land55 "docs(orc, SPL-1): a .claude command" csi-spl-doc/.claude/commands/c55.md="cmd")
# R7 c-865 W1: every dot-dir and the qwen and claude-local instruction files; N1: a gitlink
DQ55=$(land55 "docs(orc, SPL-1): a doc-tree QWEN.md" csi-spl-doc/QWEN.md="agents")
DCL55=$(land55 "docs(orc, SPL-1): a CLAUDE.local.md" csi-spl-doc/CLAUDE.local.md="rules")
DAW55=$(land55 "docs(orc, SPL-1): an .agent workflow" csi-spl-doc/.agent/workflows/x55.md="wf")
DGC55=$(land55 "docs(orc, SPL-1): a .gemini command" csi-spl-doc/.gemini/commands/x55.md="cmd")
DCX55=$(land55 "docs(orc, SPL-1): a nested .codex prompt" csi-spl-doc/doc/.codex/prompts/x55.md="cmd")
# R7 c-882 W1: grok loads Agents.md, AGENT.md, Claude.md; codex AGENTS.override.md
DAm55=$(land55 "docs(orc, SPL-1): a doc-tree Agents.md" csi-spl-doc/Agents.md="agents")
DAs55=$(land55 "docs(orc, SPL-1): a doc-tree AGENT.md" csi-spl-doc/AGENT.md="agents")
DCm55=$(land55 "docs(orc, SPL-1): a doc-tree Claude.md" csi-spl-doc/Claude.md="rules")
DAo55=$(land55 "docs(orc, SPL-1): a doc-tree AGENTS.override.md" csi-spl-doc/AGENTS.override.md="agents")
DAn55=$(land55 "docs(orc, SPL-1): a nested AGENT.md" csi-spl-doc/doc/md/AGENT.md="agents")
"${G[@]}" -C "$T/repo2" fetch -q origin master && "${G[@]}" -C "$T/repo2" checkout -q --detach origin/master &&
  "${G[@]}" -C "$T/repo2" update-index --add --cacheinfo 160000,"$L55",csi-spl-doc/doc/md/g55.md &&
  "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): a gitlink" && "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
GL55=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
"${G[@]}" -C "$T/repo2" rm -q csi-spl-orc/src/bash/run/p-short.func.sh && "${G[@]}" -C "$T/repo2" commit -qm "docs(orc, SPL-1): drop p-short" &&
  "${G[@]}" -C "$T/repo2" push -q origin HEAD:master
DL55=$("${G[@]}" -C "$T/repo2" rev-parse HEAD)
R55=$(land55 "docs(orc, SPL-1): the readmes" README.md="top" csi-spl-orc/README.md="orc")
ok55=1
for kv in "a landed code revert:$C55" "docs plus code:$X55" "a non-ASCII spec path:$U55" "a *.md symlink:$K55" \
  "a tests/fixtures *.md:$F55" "a *.fixture.md under tests/:$E55" "a tests/ *.md under csi-spl-doc:$D55" "a SKILL.md:$SK55" \
  "a claude-md part:$CM55" "a .github *.md:$GH55" "AGENTS.md:$AG55" "a deleted code file:$DL55" \
  "a .specify prompt:$SP55" "a .specify template:$ST55" "the .specify constitution:$SM55" "csi-spl-doc/CLAUDE.md:$DC55" \
  "a doc-tree AGENTS.md:$DA55" "a doc-tree GEMINI.md:$DG55" "a doc-tree SKILL.md:$DS55" "a .claude/ *.md:$DL5C" \
  "a doc-tree QWEN.md:$DQ55" "a CLAUDE.local.md:$DCL55" "an .agent/workflows *.md:$DAW55" "a .gemini/ *.md:$DGC55" \
  "a nested .codex/ *.md:$DCX55" "a *.md gitlink:$GL55" "a doc-tree Agents.md:$DAm55" "a doc-tree AGENT.md:$DAs55" \
  "a doc-tree Claude.md:$DCm55" "a doc-tree AGENTS.override.md:$DAo55" "a nested AGENT.md:$DAn55"; do
  row55 $M55 "${kv#*:}"; run REVIEW_DEPTH_DOCS=short
  grep -qF -- "$(body55 $M55 "${kv#*:}" "Place a cross-vendor R7 seat")" "$T/s/sent.log" && ! grep -q SHORT "$T/s/sent.log" ||
    { ok55=0; fail "55. depth short, ${kv%%:*}: want the R7 seat, sent=$(cat "$T/s/sent.log")"; }
done
for kv in "an unreadable sha:0000000000000000000000000000000000000055" "no sha:" "the help page (GREEN):$L55" "the top and a module README.md (GREEN):$R55"; do
  got=$(REVIEW_DEPTH_DOCS=short bash -c 'source "$1"; _spl_review_go_seat_text "$2" "$3" 2>/dev/null' _ "$FUNC" "$T/repo2" "${kv#*:}")
  [[ "$got" == "$([[ ${kv%%:*} == *GREEN* ]] && echo "$SHORT55" || echo "Place a cross-vendor R7 seat")" ]] || { ok55=0; fail "55. depth short, ${kv%%:*}: got '$got'"; }
done
(( ok55 )) && pass "55. RED CONTROL depth short: a landed code revert, docs plus code, a non-ASCII spec path, a *.md symlink, a test fixture, a skill, a claude-md part, a .github or AGENTS.md file, a deleted code file, a *.md under any dot-dir (.specify, .claude, .agent, .gemini, .codex), a *.md gitlink, a CLAUDE.md, CLAUDE.local.md, AGENTS.md, GEMINI.md, QWEN.md or SKILL.md under csi-spl-doc/, an Agents.md, AGENT.md, Claude.md or AGENTS.override.md in any case, an unreadable or no sha -> the R7 seat, never SHORT; a README.md -> SHORT"
row55 $M55 "$L55"; run; rc=$?
want="$(body55 $M55 "$L55" "Place a cross-vendor R7 seat")"
(( rc == 0 )) && [[ $(holds) == 1 && "$(sed -n 's/^SEND .* --body /--body /p' "$T/s/sent.log")" == "$want" ]] &&
  pass "55. RED CONTROL depth full: the LANDED note is today's, byte-identical" || fail "55. full LANDED got=$(cat "$T/s/sent.log") want=$want"
ok55=1
for kv in "short:SHORT docs check" "full:cross-vendor R7 seat" "missing:cross-vendor R7 seat" "SHORT:cross-vendor R7 seat" \
  "bogus:cross-vendor R7 seat" "nofile:cross-vendor R7 seat" "badyaml:cross-vendor R7 seat" "noyq:cross-vendor R7 seat"; do
  pre=""
  case "${kv%%:*}" in
    missing) printf 'env:\n  box: {}\n' >"$T/cnf55.yaml" ;;
    nofile) rm -f "$T/cnf55.yaml" ;;
    badyaml) printf 'env: [\n' >"$T/cnf55.yaml" ;;
    noyq) printf 'env:\n  box:\n    review_depth:\n      docs_only: short\n' >"$T/cnf55.yaml"; pre='yq() { return 127; }' ;;
    *) printf 'env:\n  box:\n    review_depth:\n      docs_only: %s\n' "${kv%%:*}" >"$T/cnf55.yaml" ;;
  esac
  row55 $M55 "$L55"; run REVIEW_DEPTH_DOCS= REVIEW_DEPTH_CNF="$T/cnf55.yaml" RUN_PRE="$pre"
  grep -qF "${kv#*:}" "$T/s/sent.log" || { ok55=0; fail "55. cnf docs_only ${kv%%:*}: want '${kv#*:}', sent=$(cat "$T/s/sent.log")"; }
done
(( ok55 )) && pass "55. the cnf key docs_only: short -> the short seat; full, a missing key, an upper-case or unknown value, no or a malformed cnf file, no yq -> the R7 seat"
[[ "$(yq -r '.env.box.review_depth.docs_only' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" =~ ^(short|full)$ ]] &&
  pass "55. the cnf names the review depth (short or full)" || fail "55. all.env.yaml has no env.box.review_depth.docs_only"

# --- 56. two seats, one change: a FAIL from either holds the GO (SPL-8408) ------------------------------------
# half <reviewer> <CODE|TESTS> <other slug>: the reviewer's placed brief is one seat of a two-seat review
half() { printf 'Review-Half: %s\nReview-Pair: %s\n' "$2" "$3" >>"$S/$1/lifetime/brief.md"; }
# other <file-ts> <verdict> <msg id> [sha]: a-333@boxb's line in the holder's archive (its brief is on boxb)
other() { msg "$1" a-333@boxb "$(line a-333 agy "$2" | sed "s/^review: a-333@boxa/review: a-333@boxb/; s/ $SHA / ${4:-$SHA} /")" "$3" result archive >/dev/null; }
reset; half g-111 TESTS c002-x-code-r7; other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f1
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 10 )) && [[ $(gos) == 0 && $(holds) == 1 ]] && ! grep -q '^PASS ' "$LOG" &&
  grep -qE "^WAIT [^ ]+ 56000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA " "$LOG" &&
  grep -q 'FAIL from a-333@boxb on this sha: a FAIL from either seat' "$T/s/sent.log"; then
  pass "56. RED CONTROL: a two-seat PASS while the other seat's FAIL stands -> rc 10, no GO, WAIT naming the FAIL"
else fail "56. PASS+FAIL rc=$rc gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
reset16; live a-333 c002-x-agy-strings; printf 'Review-Half: TESTS\nReview-Pair: c002-x-agy-strings\n' >>"$S/dispatch/briefs/c002-x-grok-reviewer.md"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && pass "56. PASS + none from the live second seat -> rc 10, no GO" ||
  fail "56. PASS+none rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
# paired: the CODE seat's PASS verified on its box and logged (its WAIT row), SPL-8929: a half never GOes alone
paired() { printf 'WAIT 2026-10-28T11:55:30Z %s %s c-222 a-333 %s c002-x-code-r7\n' "$1" "$TASK" "${2:-$SHA}" >>"$LOG"; }
reset; half g-111 TESTS c002-x-code-r7
other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f2; other 20261028T115500Z PASS 56000000-0000-4000-8000-0000000000f3; paired 56000000-0000-4000-8000-0000000000f3
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 1 )) && pass "56. PASS + PASS (the other seat's newest line, after its FAIL, verified) -> GO" ||
  fail "56. PASS+PASS rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; half g-111 TESTS c002-x-code-r7; other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f4
f=$(msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"
mv "$f" "$S/c-002/archive/"
rbrief a-333 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; half a-333 CODE c002-x-grok-r7; rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56000000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 1 )) && grep -qE "^PASS [^ ]+ 56000000-0000-4000-8000-000000000005 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "56. the FAIL seat's later PASS on the sha, the other seat's WAIT logged -> the one GO" ||
  fail "56. later PASS rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
for c in "a one-seat brief (no Review-Half:), today's rule|reset; other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f6" \
         "a FAIL on another sha|reset; half g-111 TESTS c002-x-code-r7; other 20261028T115000Z FAIL 56000000-0000-4000-8000-0000000000f7 0123456789abcdef0123456789abcdef01234567; paired 56000000-0000-4000-8000-0000000000f8"; do
  eval "${c#*|}"
  f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 56000000-0000-4000-8000-000000000006)
  run REVIEW_GO_MSG="$f"; rc=$?
  (( rc == 0 && $(gos) == 1 )) && pass "56. control: ${c%%|*} with another seat's FAIL -> GO" || fail "56. ${c%%|*} rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done

# --- 56c. a re-placed half: its PASS counts for that half (SPL-8918) ------------------------------------------
# The SPL-8827 case: the CODE brief's Review-Pair: names the first TESTS slug, whose seat (c-555) never answers;
# the TESTS half was re-placed as c003-x-r2b-grok-tests-reviewer (g-111). All three seats are live, read by title.
# split56c <slug> <HALF> <pair slug>: a placed half in dispatch/briefs (prose row, as a hand placement writes it)
split56c() { pbrief "$1" "$(prose)"; printf 'Review-Half: %s\nReview-Pair: %s\n' "$2" "$3" >>"$S/dispatch/briefs/$1.md"; }
# reset56c [no-replacement]: CODE a-333 + the first TESTS seat c-555 (+ the re-placed TESTS seat g-111)
reset56c() {
  reset; rm -rf "${S:?}/g-111" "${S:?}/c-222"; mkdir -p "$S/dispatch/briefs"
  pbrief c002-x "Do: a small orc fix. Tests green."
  split56c hand-sat-c003-x-r2-reviewer CODE hand-sat-c003-x-r2-tests-reviewer; live a-333 c003-x-r2-reviewer
  split56c hand-sat-c003-x-r2-tests-reviewer TESTS hand-sat-c003-x-r2-reviewer; live c-555 c003-x-r2-tests-reviewer
  rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
  [[ -n "${1:-}" ]] && return 0
  split56c c003-x-r2b-grok-tests-reviewer TESTS hand-sat-c003-x-r2-reviewer; live g-111 c003-x-r2b-grok-tests-reviewer
}
reset56c
f=$(msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" 56c00000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) &&
  grep -qE "^WAIT [^ ]+ 56c00000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA c003-x-r2b-grok-tests-reviewer$" "$LOG" &&
  grep -q 'hand-sat-c003-x-r2-reviewer' "$T/s/sent.log" && ! grep -q 'r2-tests-reviewer' "$T/s/sent.log" &&
  pass "56c. the re-placed TESTS seat's PASS waits for the CODE seat only, not for the half it replaced" ||
  fail "56c. tests first rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
mv "$f" "$S/c-002/archive/"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56c00000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && grep -qE "^PASS [^ ]+ 56c00000-0000-4000-8000-000000000002 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "56c. RED CONTROL: the CODE PASS after the re-placed TESTS seat's PASS -> the one GO (was rc 10 on the old Review-Pair: slug)" ||
  fail "56c. code second rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset56c no-replacement
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56c00000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 )) && grep -q 'hand-sat-c003-x-r2-tests-reviewer' "$T/s/sent.log" &&
  pass "56c. control: the TESTS half truly missing (no re-placed seat) -> rc 10, no GO" ||
  fail "56c. missing half rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset56c
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56c00000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 )) && grep -q 'hand-sat-c003-x-r2-tests-reviewer' "$T/s/sent.log" && grep -q 'c003-x-r2b-grok-tests-reviewer' "$T/s/sent.log" &&
  pass "56c. control: the re-placed TESTS seat with no PASS yet covers nothing -> rc 10, both TESTS seats waited for" ||
  fail "56c. no tests pass rc=$rc gos=$(gos) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset56c
msg 20261028T115700Z g-444@boxb "$(line g-444 grok FAIL | sed 's/^review: g-444@boxa/review: g-444@boxb/')" 56c00000-0000-4000-8000-0000000000f1 result archive >/dev/null
printf 'WAIT 2026-10-28T11:58:00Z 56c00000-0000-4000-8000-0000000000f9 %s c-222 g-111 %s c003-x-r2b-grok-tests-reviewer\n' "$TASK" "$SHA" >>"$LOG"
f=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" 56c00000-0000-4000-8000-000000000005)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 )) && grep -q 'FAIL from g-444@boxb on this sha' "$T/s/sent.log" &&
  pass "56c. control: a re-placed half covered, another seat's FAIL on the sha still holds -> rc 10" ||
  fail "56c. fail holds rc=$rc gos=$(gos) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"

# --- 56b. the pair together ran every selected e2e file (SPL-8794) ------------------------------------------
W56="$T/w56"; "${G[@]}" clone -q "$T/origin.git" "$W56" 2>/dev/null
mkdir -p "$W56/csi-spl-wui/src/components" "$W56/csi-spl-wui/tests/e2e"
printf '<template><div data-testid="foo-pane-root"/></template>\n' >"$W56/csi-spl-wui/src/components/FooPane.vue"
printf "await page.waitForSelector('[data-testid=\"foo-pane-root\"]')\n" >"$W56/csi-spl-wui/tests/e2e/foo-pane.test.mjs"
"${G[@]}" -C "$W56" add csi-spl-wui; "${G[@]}" -C "$W56" commit -qm wui
"${G[@]}" -C "$W56" push -q origin HEAD:refs/heads/review/w56
SHA0="$SHA"; SHA="$("${G[@]}" -C "$W56" rev-parse HEAD)"
E56="node run-e2e-tests.mjs tests/e2e/foo-pane.test.mjs" U56="bash csi-spl-orc/src/bash/tests/foo.tst.sh"
# seat56 <id> <HALF or -> <pair slug> <command>: a placed seat of the WUI sha and its log
seat56() {
  rbrief "$1" "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; sed -i 's#review/c002-x#review/w56#' "$S/$1/lifetime/brief.md"
  [[ "$2" == - ]] || half "$1" "$2" "$3"
  rlog "$1" "$4"
}
code56() { line "$1" "$2" PASS "$U56" | sed 's#0 failures |#0 failures; NOT RUN tests/e2e/foo-pane.test.mjs: TESTS half, c003-x-tests-r7 |#'; }
go56() { f=$(msg "$1" "$2@boxa" "$3" "$4"); run REVIEW_GO_MSG="$f" REVIEW_GO_REPO="$W56"; rc=$?; }
reset; seat56 g-111 CODE c003-x-tests-r7 "$U56"; seat56 a-333 TESTS c003-x-r7 "$E56"
go56 20261028T115800Z g-111 "$(code56 g-111 grok)" 56b00000-0000-4000-8000-000000000001
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q "^E2E-HALF [^ ]* 56b00000-0000-4000-8000-000000000001 $SHA$" "$LOG" &&
  grep -q 'no verified PASS that ran them is in' "$T/s/sent.log" &&
  pass "56b. RED CONTROL: the CODE half first, nobody ran the e2e yet -> rc 10, no GO (was rc 8)" ||
  fail "56b. code first rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
go56 20261028T115900Z a-333 "$(line a-333 agy PASS "$E56")" 56b00000-0000-4000-8000-000000000002
(( rc == 0 && $(gos) == 1 )) && pass "56b. then the TESTS half's PASS that ran the file -> the one GO" ||
  fail "56b. tests second rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; seat56 g-111 CODE c003-x-tests-r7 "$U56"
printf 'WAIT 2026-10-28T11:58:00Z 56b00000-0000-4000-8000-000000000003 %s c-222 a-333 %s c003-x-tests-r7\n' "$TASK" "$SHA" >>"$LOG"
go56 20261028T115900Z g-111 "$(code56 g-111 grok)" 56b00000-0000-4000-8000-000000000004
(( rc == 0 && $(gos) == 1 )) && pass "56b. RED CONTROL: the CODE half after the TESTS seat's verified PASS -> GO (was rc 8)" ||
  fail "56b. code second rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; seat56 g-111 CODE c003-x-tests-r7 "$U56"; seat56 a-333 CODE c003-x-tests-r7 "$U56"
go56 20261028T115800Z g-111 "$(code56 g-111 grok)" 56b00000-0000-4000-8000-000000000005
go56 20261028T115900Z a-333 "$(code56 a-333 agy)" 56b00000-0000-4000-8000-000000000006
(( rc == 10 && $(gos) == 0 && $(waits) == 2 )) && pass "56b. RED CONTROL: two halves that both left the file out never prove each other -> rc 10, no GO" ||
  fail "56b. two code rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
for c in "a TESTS half|TESTS" "a ONE-seat review|-"; do
  reset; seat56 g-111 "${c#*|}" c003-x-r7 "$U56"
  go56 20261028T115900Z g-111 "$(code56 g-111 grok)" 56b00000-0000-4000-8000-000000000007
  (( rc == 8 && $(gos) == 0 )) && pass "56b. control: ${c%%|*} missing the e2e file -> rc 8, no GO" ||
    fail "56b. ${c%%|*} rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
done
SHA="$SHA0"

# --- 57. cross-box reviewer's own slug: its own brief is never its sibling (SPL-8592) --------------------
# a-333@boxb reviewed $SHA for c-222@boxa; boxa holds dispatch/briefs/a003-spl8475-agy-reviewer.md,
# no $S/a-333, no local identity for boxb's a-333, no local worktree.
cat >"$T/hub57.sh" <<'HUB57'
#!/bin/sh
if [ "$1" = ask ]; then cat "$ASKS_JSON"; exit 0; fi
st=""; while [ $# -gt 0 ]; do [ "$1" = --state ] && st="$2"; shift; done
jq -c --arg st "$st" '{lanes: [.lanes[] | select($st == "" or .state == $st)]}' "$LANES_JSON"
HUB57
chmod +x "$T/hub57.sh"
M57=57000000-0000-4000-8000-000000000001
# reset57 [extra-brief-lines] [task-id]: cross-box reviewer a-333@boxb verified via review-verified note
reset57() {
  reset; rm -rf "${S:?}/a-333" "$S/agents"
  dbrief a003-spl8475-agy-reviewer "c-222@boxa (claude)" "Seat brief: R7 review of spl8475"
  [[ -z "${1:-}" ]] || printf '%s\n' "$1" >>"$S/dispatch/briefs/a003-spl8475-agy-reviewer.md"
  : >"$T/s/lanes.json"
  printf '{"asks":[]}\n' >"$T/s/asks.json"
  local t="${2:-$TASK}"
  f=$(TASK="$t" msg 20261028T115900Z a-333@boxb "$(line a-333 agy PASS "" boxb | sed 's/^review: a-333@boxa /review: a-333@boxb /')" $M57)
  TASK="$t" vnote 20261028T120100Z c-001@boxb $M57 ok - "author=c-222@boxa branch=review/c002-x"
}
ask57() {
  mkdir -p "$S/asks"
  jq -cn --arg id "$1" --arg r "$2" --arg p "$3" --arg u "$4" \
    '{ask_id:$id,state:"done",reason:$r,placement:$p,updated_at:$u}' >"$S/asks/$1.json"
}

# 1. Local asks journal placement record (no hub/lane-map needed) + local id collision control
reset57
ask57 57000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:a003-spl8475-agy-reviewer" "2026-10-28T11:50:00Z"
live a-333 c002-other-local
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -qE "^PASS [^ ]+ $M57 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "57. RED CONTROL: cross-box one-seat PASS (placed via asks journal, ignoring local a-333 title) -> GO, no rc 10" ||
  fail "57. asks journal rc=$rc gos=$(gos) waits=$(waits) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

# 2. Stale ask vs newer matching ask for reused cross-box id
reset57
ask57 57000000-0000-4000-8000-0000000000a0 "placed: a-333@boxb" "agy:c002-stale-other" "2026-10-28T10:00:00Z"
ask57 57000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:a003-spl8475-agy-reviewer" "2026-10-28T11:50:00Z"
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. newer matching ask wins over older ask for reused cross-box id -> GO" ||
  fail "57. stale ask rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 3. Hub asks book (no local asks journal, no lane row)
reset57
printf '{"asks":[{"ask_id":"57000000-0000-4000-8000-0000000000a2","state":"done","reason":"placed: a-333@boxb","placement":"agy:a003-spl8475-agy-reviewer","updated_at":"2026-10-28T11:50:00Z"}]}\n' >"$T/s/asks.json"
run50 LANE_FLEET=main LANE_BOX=boxa LANE_HUB_CMD="$T/hub57.sh" ASKS_HUB_CMD="$T/hub57.sh" \
  LANES_JSON="$T/s/lanes.json" ASKS_JSON="$T/s/asks.json" REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. RED CONTROL: cross-box one-seat PASS (placed via hub asks book) -> GO" ||
  fail "57. hub asks rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 4. Lane map branch <id>-hand-<box>-<slug> when brief file has bare <slug>.md (review-verified rc 3 -> brief="")
reset57
lanes "a-333@boxb|a-333-hand-boxb-a003-spl8475-agy-reviewer|unrelated scope"
run50 LANE_FLEET=main LANE_BOX=boxa LANE_HUB_CMD="$T/hub57.sh" ASKS_HUB_CMD="$T/hub57.sh" \
  LANES_JSON="$T/s/lanes.json" ASKS_JSON="$T/s/asks.json" REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. RED CONTROL: cross-box lane map branch a-333-hand-boxb-<slug> with bare <slug>.md brief -> GO" ||
  fail "57. lane hand branch rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 5. Standing seat table (review-standing.tsv) when brief was resolved via review-verified (brief="")
reset57
printf '1730116000\ta-333@boxb\tc-222\t%s\ta003-spl8475-agy-reviewer\t%s/none.md\tbusy\tc-002@boxa\n' "${SHA:0:12}" "$T/s" >"$S/dispatch/review-standing.tsv"
run50 REVIEW_STANDING_TSV="$S/dispatch/review-standing.tsv" REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. RED CONTROL: cross-box standing seat in review-standing.tsv -> GO" ||
  fail "57. standing tsv rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 6. Review message task_id review-<slug> (no asks, no lane map, no standing tsv)
reset57 "" "review-a003-spl8475-agy-reviewer"
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) &&
  pass "57. RED CONTROL: cross-box message on task review-<slug> -> GO" ||
  fail "57. task review-slug rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"

# 7. Real two-seat pair (Review-Pair: / Review-Half:) still waits at rc 10 for the other seat, and logs its own slug on WAIT
reset57 $'Review-Half: CODE\nReview-Pair: a003-spl8475-grok-r7'
dbrief a003-spl8475-grok-r7 "c-222@boxa (claude)" "Seat brief: R7 tests of spl8475"
printf 'Review-Half: TESTS\nReview-Pair: a003-spl8475-agy-reviewer\n' >>"$S/dispatch/briefs/a003-spl8475-grok-r7.md"
ask57 57000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:a003-spl8475-agy-reviewer" "2026-10-28T11:50:00Z"
live g-111 a003-spl8475-grok-r7
run50 REVIEW_GO_MSG="$f"; rc=$?
if (( rc == 10 && $(gos) == 0 && $(waits) == 1 )) &&
  grep -qE "^WAIT [^ ]+ $M57 $TASK c-222 a-333 $SHA a003-spl8475-agy-reviewer$" "$LOG" &&
  grep -qE 'other review seat\(s\): a003-spl8475-grok-r7[.;]' "$T/s/sent.log" &&
  ! grep -q 'seat(s):.*a003-spl8475-agy-reviewer' "$T/s/sent.log"; then
  pass "57. two-seat pair: cross-box seat waits rc 10 for the other seat only, WAIT records its own slug"
else fail "57. pair wait rc=$rc gos=$(gos) waits=$(waits) log=$(cat "$LOG" 2>/dev/null) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
# Second seat's PASS sees the WAIT line and sends the one GO
rbrief g-111 "c-222@boxa (claude)" "${SHA:0:12}"
rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
M57_2=57000000-0000-4000-8000-000000000002
f2=$(msg 20261028T115930Z g-111@boxa "$(line g-111 grok PASS)" $M57_2)
run50 REVIEW_GO_MSG="$f2"; rc=$?
(( rc == 0 && $(gos) == 1 )) && grep -qE "^PASS [^ ]+ $M57_2 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "57. two-seat pair: second seat's PASS matches cross-box WAIT -> GO" ||
  fail "57. pair second rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

# 8. Two-seat cross-box PASS resolved via review-verified (brief="") still catches other seat's FAIL
reset57 $'Review-Half: CODE\nReview-Pair: a003-spl8475-grok-r7'
ask57 57000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:a003-spl8475-agy-reviewer" "2026-10-28T11:50:00Z"
msg 20261028T115000Z g-111@boxb "$(line g-111 grok FAIL | sed 's/^review: g-111@boxa/review: g-111@boxb/')" 57000000-0000-4000-8000-0000000000f1 result archive >/dev/null
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'FAIL from g-111@boxb on this sha' "$T/s/sent.log" &&
  pass "57. two-seat pair: cross-box seat resolved via review-verified still holds on other seat's FAIL" ||
  fail "57. pair fail rc=$rc gos=$(gos) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"

# --- 58. a land brief naming the reviewed sha is no review seat (SPL-8617) ---------------------------------
# lbrief <slug>: a LAND brief that names the author and the sha (the holder's GO condition)
# shellcheck disable=SC2016 # the backticks are markdown, not an expansion
lbrief() { printf '# Lane brief: LAND SPL-1 (a small orc fix), grok R7 PASS + line ok\n\nAuthor c-222@boxa (claude). Branch `review/c002-x` at `%s`. Land it once the GO is sent.\n' "${SHA:0:12}" >"$S/dispatch/briefs/$1.md"; }
reset14; lbrief c003-x-land; live c-555 c003-x-land
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(waits) == 0 )) && grep -qE "^PASS [^ ]+ 58000000-0000-4000-8000-000000000001 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "58. RED CONTROL: a live LAND brief naming the author and sha is no review seat -> GO, no rc 10" ||
  fail "58. land brief rc=$rc gos=$(gos) waits=$(waits) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"
reset14; lbrief c003-x-land; live c-555 c003-x-land
pbrief c002-x-agy-reviewer "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`${SHA:0:12}\`."; live a-333 c002-x-agy-reviewer
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 58000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 10 && $(gos) == 0 && $(waits) == 1 )) && grep -q 'other review seat(s): c002-x-agy-reviewer\.' "$T/s/sent.log" &&
  ! grep -q 'c003-x-land' "$T/s/sent.log" &&
  pass "58. control: a real second seat still waits at rc 10 for the seat alone, never the land brief" ||
  fail "58. pair rc=$rc gos=$(gos) waits=$(waits) sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"

# --- 60. C4 ignores a (NOT|not) in scope / out-of-scope label (SPL-8619) --------------------------------
L60='- NOT in scope: test-spawn-window-dead-tmux.sh '\''took 11 s'\''. On origin/master its "< 10 s" bound is already replaced by a poll count (SPL-8400, ~:87-103); the fails were on a stale tree.'
B60=$'## The finding\n'"$L60"$'\n\n## Do\n1. Run `bash csi-spl-orc/src/bash/tests/test-tmux-server-reap.sh`.'
reset
abrief c-222 "$B60"
rlog g-111 "bash csi-spl-orc/src/bash/tests/test-tmux-server-reap.sh"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "bash csi-spl-orc/src/bash/tests/test-tmux-server-reap.sh")" 60000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) &&
  pass "60. RED CONTROL: exact NOT in scope brief line -> no C4 miss, GO" ||
  fail "60. exact brief line rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

reset
abrief c-222 "$B60"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "bash csi-spl-orc/src/bash/tests/foo.tst.sh")" 60000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; refused "60. control: same brief missing real Do test -> rc 12" $? 12 "misses brief-named test(s) (C4): test-tmux-server-reap.sh$"

B60_TBL=$'# Lane brief: b60-01-orc-x\n\n| row | scope | test or red control |\n|---|---|---|\n| 01 | fix | `bash real-col.tst.sh` |\n\n## Files: ONLY\n'"$L60"
reset
abrief c-222 "$B60_TBL"
rlog g-111 "bash real-col.tst.sh"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "bash real-col.tst.sh")" 60000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) &&
  pass "60. RED CONTROL: round-row brief with test-column + NOT in scope line -> GO" ||
  fail "60. round-row rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

reset
abrief c-222 "$B60_TBL"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "bash csi-spl-orc/src/bash/tests/foo.tst.sh")" 60000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; refused "60. control: round-row brief missing real test-column item -> rc 12" $? 12 "misses brief-named test(s) (C4): real-col.tst.sh$"

R37_CASE=60
L60_SAVED="$L37"
L37="$L42"
r37 c4 red_not_in_scope_exact 0 "$B39$L60"
r37 c4 red_not_in_scope_lower 0 "$B39"$'- not in scope: `skip.tst.sh` (took 11 s).'
r37 c4 red_out_of_scope_hyphen 0 "$B39"$'- out-of-scope: `skip.tst.sh`, `skip2.test.mjs`.'
r37 c4 red_out_of_scope_label 0 "$B39"$'- Out of scope: `skip.tst.sh`.'
r37 c4 red_out_of_scope_note_label 0 "$B39"$'- Out of scope, note only: `skip.tst.sh`.'
r37 c4 red_not_in_scope_paren 0 "$B39"$'- NOT in scope (`skip.tst.sh`).'
r37 c4 red_heading_not_in_scope 0 "$B39"$'## NOT in scope\n- `skip.tst.sh`'
r37 c4 red_heading_out_of_scope_hyphen 0 "$B39"$'## Out-of-scope\n- `skip.tst.sh`'
# shellcheck disable=SC2016 # backticks in single quotes are literal markdown
r37 c4 ctrl_after_sentence_dot_holds 1 "$B39"$'- NOT in scope: test-spawn-window-dead-tmux.sh '\''took 11 s'\''. Run `real.tst.sh`.' "real.tst.sh"
r37 c4 ctrl_after_semicolon_holds 1 "$B39"$'- Out-of-scope: skip.tst.sh; run `real.tst.sh`.' "real.tst.sh"
r37 c4 ctrl_paren_beside_real_holds 1 "$B39"$'- Run `real.tst.sh` (out-of-scope: skip.tst.sh).' "real.tst.sh"
r37 c4 ctrl_paren_and_after_holds 1 "$B39"$'- Check A (out-of-scope: skip.tst.sh) and run `real.tst.sh`.' "real.tst.sh"
r37 c4 ctrl_out_of_scope_adj_no_colon_holds 1 "$B39"$'- Do not skip out-of-scope checks; run `real.tst.sh`.' "real.tst.sh"

# --- 61. the pre-push gate is the author's step, never a reviewer's C4 item (SPL-8797) -------------------
# a-424's PASS 26bd2deb (SPL-8627) held at rc 12 on the author brief's gate item.
# shellcheck disable=SC2016 # backticks in single quotes are literal markdown
L61='3. Gate: `cd csi-spl-iac && ./run -a do_check_pre_push_lint`. A store or migration change: `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.'
B61=$'## Do\n1. Fix it.\n2. Run `bash csi-spl-orc/src/bash/tests/foo.tst.sh`.\n'"$L61"
F61="bash csi-spl-orc/src/bash/tests/foo.tst.sh"
reset; abrief c-222 "$B61"
msg 20261028T115800Z c-222@boxa "self-check: $SHA PASS ran: do_check_pre_push PRE_PUSH_TIER=full parts=hygiene,orc | read: gate tier=full rc 0 | log: ~/x.log" 61000000-0000-4000-8000-000000000001 >/dev/null
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "$F61")" 61000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 )) && pass "61. RED CONTROL: the author's own gate step -> no C4 miss, GO" ||
  fail "61. gate step rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset; abrief c-222 "$B61 Then \`bash real.tst.sh\`."
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS "$F61")" 61000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; refused "61. control: a real test on the gate's own line -> rc 12, naming only it" $? 12 "misses brief-named test(s) (C4): real.tst.sh$"
R37_CASE=61
for g in './run -a do_check_pre_push' 'PRE_PUSH_TIER=full ./run -a do_check_pre_push' 'PRE_PUSH_TIER=fast ./run -a do_check_pre_push' './run -a do_check_pre_push_lint'; do
  n="${g//[^A-Za-z_=]/_}"
  r37 c4 "gate_alone_$n" 0 "$B39- Gate: \`$g\`."
  r37 c4 "ctrl_test_before_$n" 1 "$B39- Gate: \`bash real.tst.sh\` and \`$g\`." "real.tst.sh"
  r37 c4 "ctrl_test_after_$n" 1 "$B39- Gate: \`$g && bash real.tst.sh\`." "real.tst.sh"
done
c50 ctrl_gate_and_test_in_column 1 'bash own.tst.sh' "${B50/red control C/\`PRE_PUSH_TIER=full ./run -a do_check_pre_push\`, \`bash real.tst.sh\`}" real.tst.sh
L37="self-check: - ran: none | log: -"
r37 c4 ctrl_self_check_probe_lists_gate 1 "$B61" "foo.tst.sh, do_check_pre_push, pg-tests"
# SPL-9248: the new form and an older READY line with full both hold it; a fast line that says neither does not
for g in 'PRE_PUSH_TIER=fast parts=api,api-pg pg-tests=run' 'PRE_PUSH_TIER=fast parts=api pg-tests=none' 'PRE_PUSH_TIER=full parts=api'; do
  L37="self-check: - ran: $F61 ; do_check_pre_push $g | log: -"
  r37 c4 "pg_tests_${g//[^A-Za-z_=]/_}" 0 "$B61"
done
L37="self-check: - ran: $F61 ; do_check_pre_push PRE_PUSH_TIER=fast parts=api | log: -"
r37 c4 ctrl_pg_tests_not_said 1 "$B61" "pg-tests"
L37="$L60_SAVED"
unset R37_CASE

# --- 62. a held message is checked again until its condition clears (SPL-8755) ------------------------------
# sixtytwo <case> <rc> <gos> <holds> [extra test]: the tick's rc 0, the GO count and the holder's note count
sixtytwo() {
  if (( $2 == 0 )) && [[ $(gos) == "$3" && $(holds) == "$4" ]] && eval "${5:-true}"; then pass "$1"
  else fail "$1: rc=$2 gos=$(gos) (want $3) holds=$(holds) (want $4) log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
}
# (a) rc 6: the review-verified note of boxb arrives after the hold (SPL-8655 CODE msg 0cf30b87)
M=62000000-0000-4000-8000-000000000001
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" $M >/dev/null
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. rc 6 held past the verify wait, a later tick still held: the holder told once, one refused line" $? 0 1 \
  '[[ $(count "$LOG" "review-go $M action=refused rc=6 ") == 1 ]]'
vnote 20261028T122000Z c-001@boxb $M ok
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. RED CONTROL the note arrives after the rc 6 hold -> the next tick sends the one GO, the tick after it nothing" $? 1 1 \
  '[[ $(count "$LOG" "^PASS ") == 1 ]] && grep -qE "^PASS [^ ]+ $M $TASK c-222 g-111 $SHA$" "$LOG"'
# (b) rc 10: the seat it waits for retires with no review line (re-placed, case 17) after the WAIT
M=62000000-0000-4000-8000-000000000002
reset16; live a-333 c002-x-agy-strings
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" $M >/dev/null
run; run
sixtytwo "62. rc 10 WAIT, a later tick still waits: one WAIT line, the holder told once" $? 0 1 '[[ $(waits) == 1 ]]'
rm -f "$S/agents/a-333.json"
run; run
sixtytwo "62. RED CONTROL the awaited seat retires with no line after the WAIT -> the next tick sends the one GO" $? 1 1 \
  'grep -qE "^PASS [^ ]+ $M $TASK c-222 g-111 $SHA$" "$LOG" && [[ $(waits) == 1 ]]'
# (c) the SPL-8655 pair: CODE held rc 6 (its log on boxb), TESTS then rc 10 waiting for CODE; the note comes
M1=62000000-0000-4000-8000-000000000003 M2=62000000-0000-4000-8000-000000000004
reset16; live a-333 c002-x-agy-strings
msg 20261028T115800Z a-333@boxa "$(line a-333 agy PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh' boxb | sed 's/^review: a-333@boxa /review: a-333@boxb /')" $M1 >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" $M2 >/dev/null
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. the pair: CODE held rc 6, TESTS rc 10, a later tick: no GO, each told once" $? 0 2 \
  '[[ $(count "$LOG" "review-go $M1 action=refused rc=6 ") == 1 && $(waits) == 1 ]]'
vnote 20261028T122000Z c-001@boxb $M1 ok
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. RED CONTROL the pair: CODE's note arrives -> one GO, one PASS row, TESTS deduplicated" $? 1 2 \
  '[[ $(count "$LOG" "^PASS ") == 1 && $(count "$LOG" "review-go $M2 action=dedup ") == 1 ]]'
# (d) controls: a final verdict stays seen
M=62000000-0000-4000-8000-000000000005
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" $M >/dev/null
vnote 20261028T120100Z c-001@boxb $M rc1
run50 REVIEW_GO_NOW=$LATE; vnote 20261028T122000Z c-001@boxb $M ok; run50 REVIEW_GO_NOW=$LATE
sixtytwo "62. control: rc 8 (line=rc1 from boxb) is final: a later line=ok note sends no GO" $? 0 1 \
  '[[ $(count "$LOG" "review-go $M action=refused rc=8 ") == 1 ]]'
M=62000000-0000-4000-8000-000000000006
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" $M >/dev/null
run50 REVIEW_GO_REMOTE_VERIFY=0; vnote 20261028T120100Z c-001@boxb $M ok; run50
sixtytwo "62. control: REVIEW_GO_REMOTE_VERIFY=0 holds rc 6 as before, never checked again" $? 0 1 \
  '[[ $(count "$LOG" "review-go $M action=refused rc=6 ") == 1 ]]'
M=62000000-0000-4000-8000-000000000007
reset; msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" $M >/dev/null
run; run
sixtytwo "62. control: a FAIL (rc 1) is final: one hold note over two ticks" $? 0 1

# --- 63. a split R7 GOes on BOTH halves' PASS (SPL-8929) ----------------------------------------------------
# seat63 <id> <HALF or -> <pair slug>: a placed seat of the sha (its lifetime brief) and its log
seat63() { rbrief "$1" "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; [[ "$2" == - ]] || half "$1" "$2" "$3"; rlog "$1" "bash csi-spl-orc/src/bash/tests/foo.tst.sh"; }
# go63 <file-ts> <reviewer> <vendor> <verdict> <msg id>: run its one message; the lander stubbed to a count
go63() {
  f=$(msg "$1" "$2@boxa" "$(line "$2" "$3" "$4")" "$5")
  run REVIEW_GO_MSG="$f" REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7\" >>'$T/lander63'; }"; rc=$?
  mv "$f" "$S/c-002/archive/"
}
landers() { count "$T/lander63" '^LANDER '; }
reset63() { reset; : >"$T/lander63"; seat63 g-111 CODE c003-x-tests-r7; seat63 a-333 TESTS c003-x-r7; }
reset63; go63 20261028T115800Z g-111 grok PASS 63000000-0000-4000-8000-000000000001
(( rc == 10 && $(gos) == 0 && $(landers) == 0 && $(waits) == 1 )) &&
  grep -q 'INFO the CODE half.s PASS on .* waits for the TESTS half (c003-x-tests-r7)' "$T/out" &&
  grep -q 'the TESTS half (c003-x-tests-r7) has no verified PASS on this sha' "$T/s/sent.log" &&
  pass "63. RED CONTROL: CODE PASS, no TESTS line -> rc 10, no GO, no lander, one INFO names the TESTS half" ||
  fail "63. CODE alone rc=$rc gos=$(gos) landers=$(landers) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset63; go63 20261028T115800Z a-333 agy PASS 63000000-0000-4000-8000-000000000002
(( rc == 10 && $(gos) == 0 && $(landers) == 0 )) && grep -q 'waits for the CODE half (c003-x-r7)' "$T/out" &&
  pass "63. TESTS PASS, no CODE line -> rc 10, no GO, no lander" ||
  fail "63. TESTS alone rc=$rc gos=$(gos) landers=$(landers) out=$(tail -3 "$T/out")"
reset63; go63 20261028T115800Z g-111 grok PASS 63000000-0000-4000-8000-000000000003
go63 20261028T115900Z a-333 agy PASS 63000000-0000-4000-8000-000000000004
r2=$rc; run REVIEW_GO_LANDER=1 RUN_PRE="spl_review_go_lander() { echo \"LANDER \$7\" >>'$T/lander63'; }"
(( r2 == 0 && $(gos) == 1 && $(landers) == 1 && $(count "$LOG" '^PASS ') == 1 )) &&
  pass "63. CODE PASS then TESTS PASS -> the one GO and one lander, a later tick sends no second" ||
  fail "63. both rc=$r2 gos=$(gos) landers=$(landers) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset63; go63 20261028T115800Z a-333 agy FAIL 63000000-0000-4000-8000-000000000005
go63 20261028T115900Z g-111 grok PASS 63000000-0000-4000-8000-000000000006
(( rc == 10 && $(gos) == 0 && $(landers) == 0 )) && grep -q 'FAIL from a-333@boxa on this sha' "$T/s/sent.log" &&
  pass "63. TESTS FAIL, CODE PASS -> rc 10, no GO, no lander" ||
  fail "63. one FAIL rc=$rc gos=$(gos) landers=$(landers) out=$(tail -3 "$T/out")"
reset63; seat63 g-111 - -; go63 20261028T115800Z g-111 grok PASS 63000000-0000-4000-8000-000000000007
(( rc == 0 && $(gos) == 1 && $(landers) == 1 )) && ! grep -q 'SPL-8929' "$T/out" &&
  pass "63. control: an unsplit brief GOes on its one PASS, its lander queued, as before" ||
  fail "63. unsplit rc=$rc gos=$(gos) landers=$(landers) out=$(tail -3 "$T/out")"

# SPL-9450: what the land queue reads of it (spl_review_verdict_newest), in both orders
V63="$S/dispatch/verdicts.log"
stands() { bash -c 'source "$1"; spl_review_verdict_newest "$2" "$3"' _ "$PROJ_ROOT/src/bash/run/spl-review-verdict.func.sh" "$LOG" "$SHA"; }
says63() {  # <label> <the reader's answer>
  local got; got="$(stands)"
  [[ "$got" == "$2" ]] && pass "$1" || fail "$1: '$got' (want '$2') rows=$(cat "$V63" 2>&1) out=$(tail -3 "$T/out")"
}
u63() { echo "63000000-0000-4000-8000-0000000000$1"; }
reset63; go63 20261028T115800Z a-333 agy FAIL "$(u63 11)"; go63 20261028T115900Z g-111 grok PASS "$(u63 12)"
says63 "63. SPL-9450 RED CONTROL: TESTS FAIL then CODE PASS -> the FAIL stands" "FAIL $(u63 11) a-333@boxa header"
grep -q " $(u63 12) .* g-111@boxa PASS $SHA pass$" "$V63" && pass "63. SPL-9450: the verified CODE PASS that waits has its row" || fail "63. no row of the waiting PASS: $(cat "$V63")"
reset63; go63 20261028T115800Z g-111 grok PASS "$(u63 13)"; go63 20261028T115900Z a-333 agy FAIL "$(u63 14)"
says63 "63. SPL-9450: CODE PASS then TESTS FAIL -> the FAIL stands" "FAIL $(u63 14) a-333@boxa header"
go63 20261028T115930Z a-333 agy PASS "$(u63 15)"
says63 "63. SPL-9450: the TESTS seat's newer PASS clears its own FAIL" "PASS $(u63 15) a-333@boxa pass"
(( rc == 0 && $(gos) == 1 )) && pass "63. SPL-9450: and the pair GOes" || fail "63. cleared pair rc=$rc gos=$(gos)"
# the GO is out, then one seat FAILs, then PASSes again: no second GO, its FAIL cleared
go63 20261028T115940Z a-333 agy FAIL "$(u63 16)"
says63 "63. SPL-9450: a FAIL after the GO stands" "FAIL $(u63 16) a-333@boxa header"
go63 20261028T115945Z g-111 grok PASS "$(u63 17)"
says63 "63. SPL-9450 RED CONTROL: the other seat's new PASS after the GO clears nothing" "FAIL $(u63 16) a-333@boxa header"
go63 20261028T115950Z a-333 agy PASS "$(u63 18)"
says63 "63. SPL-9450: the FAILing seat's newer PASS after the GO clears it" "PASS $(u63 18) a-333@boxa pass"
[[ $(gos) == 1 && $(landers) == 1 && $(count "$LOG" "review-go $(u63 18) action=dedup ") == 1 ]] && pass "63. SPL-9450: still one GO and one lander, that PASS logged as a duplicate" || fail "63. after the GO gos=$(gos) landers=$(landers) log=$(cat "$LOG")"

# --- 71. SPL-9450: a PASS review-go refuses never clears a FAIL ---------------------------------------------
# after71 <label> <rc> <message file>: that message is refused with rc and the FAIL still stands
after71() {
  run REVIEW_GO_MSG="$3"; rc=$?
  (( rc == $2 )) && ! grep -q ' PASS ' "$V63" && [[ "$(stands)" == "FAIL $(u63 20) "* ]] && pass "71. RED CONTROL: $1 (rc $2) after a FAIL has no row, the FAIL stands" ||
    fail "71. $1: rc=$rc (want $2) stands='$(stands)' rows=$(cat "$V63") out=$(tail -3 "$T/out")"
}
fail71() { reset; run REVIEW_GO_MSG="$(msg 20261028T115800Z g-111@boxa "$(line g-111 grok FAIL)" "$(u63 20)")"; }
fail71; after71 "an unplaced reviewer's PASS" 3 "$(msg 20261028T115900Z g-999@boxa "$(line g-999 grok PASS)" "$(u63 21)")"
fail71; rbrief c-333 "c-222@boxa (claude)" "${SHA:0:12}"; rlog c-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
after71 "a same-vendor PASS" 2 "$(msg 20261028T115900Z c-333@boxa "$(line c-333 claude PASS)" "$(u63 22)")"
fail71; rlog g-111 "git status"
after71 "the same reviewer's PASS that fails the line check" 8 "$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$(u63 23)")"
fail71; abrief c-222 "Do: turn on the billing (terraform apply) on prd."
after71 "the same reviewer's PASS on an owner-go scope" 4 "$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$(u63 24)")"
fail71; run REVIEW_GO_MSG="$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" "$(u63 25)")" DRY_RUN=1
[[ "$(stands)" == "FAIL $(u63 20) "* ]] && pass "71. a dry run writes no row" || fail "71. the dry run wrote: $(cat "$V63")"
# an older PASS read (again) after the newer FAIL: first held for another box's check, then verified
reset; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" "$(u63 26)" >/dev/null
run50 REVIEW_GO_NOW=$LATE
[[ ! -s "$V63" ]] && pass "71. a PASS that waits for its check has no row" || fail "71. a held PASS has a row: $(cat "$V63")"
msg 20261028T115930Z g-111@boxa "$(line g-111 grok FAIL | sed 's/^review: g-111@boxa /review: g-111@boxb /')" "$(u63 27)" >/dev/null
vnote 20261028T122000Z c-001@boxb "$(u63 26)" ok
run50 REVIEW_GO_NOW=$LATE; run50 REVIEW_GO_NOW=$LATE
grep -q "^VERDICT 2026-10-28T11:59:00Z $(u63 26) .* PASS " "$V63" && pass "71. setup: the older PASS got its row, with the time it was sent" || fail "71. setup: $(cat "$V63") out=$(tail -3 "$T/out")"
says63 "71. RED CONTROL: an older PASS verified after a newer FAIL -> the FAIL stands" "FAIL $(u63 27) g-111@boxb header"
reset; f="$(msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" "$(u63 28)")"; run REVIEW_GO_MSG="$f"
run REVIEW_GO_MSG="$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" "$(u63 29)")"; run REVIEW_GO_MSG="$f"; run
says63 "71. an older PASS read again after a newer FAIL -> the FAIL stands" "FAIL $(u63 29) g-111@boxa header"
# a FAIL whose row cannot be written is not logged as seen: the next tick writes it
reset; mkdir "$V63"; f="$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok FAIL)" "$(u63 30)")"
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 1 )) && [[ ! -s "$LOG" && $(holds) == 0 ]] && grep -q 'ERROR .*cannot be written' "$T/out" && pass "71. RED CONTROL: a FAIL row that cannot be written: an ERROR, not logged as seen" || fail "71. unwritable rc=$rc log=$(cat "$LOG") out=$(tail -3 "$T/out")"
rmdir "$V63"; run REVIEW_GO_MSG="$f"; refused "71. the next tick reads that FAIL again" $? 1 "REVIEW FAIL from g-111@boxa"
says63 "71. and its row is there" "FAIL $(u63 30) g-111@boxa header"

# --- 64. an N<n> note never holds a land; it goes to the cleanup queue (spec 208 Part 5, SPL-8345) ---
NQ="$S/dispatch/n-notes-queue.tsv"
nline() { line g-111 grok PASS | sed 's/ | read: 1 PASS 0 failures | / | read: 1 PASS 0 failures; N1 rename the helper; N2 the comment at foo.sh:12 is stale; N3 closed | /'; }
reset; f=$(msg 20261028T115900Z g-111@boxa "$(nline)" 64000000-0000-4000-8000-000000000001)
run REVIEW_GO_MSG="$f"; rc=$?
goed "64. a PASS with open N1, N2 in read:" $rc 64000000-0000-4000-8000-000000000001
if [[ $(count "$NQ") == 2 ]] && grep -qxF "${SHA:0:12}-N1	open	$(awk -F'\t' 'NR == 1 { print $3 }' "$NQ")	$TASK	g-111@boxa	$SHA	N1	-	N1 rename the helper" "$NQ" &&
  grep -q "^${SHA:0:12}-N2	open	.*	N2	-	N2 the comment at foo.sh:12 is stale$" "$NQ" && ! grep -q -- '-N3	' "$NQ"; then
  pass "64. N1, N2 open in n-notes-queue.tsv (task, reviewer, sha, clause); the closed N3 is not queued"
else fail "64. queue=$(cat "$NQ" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
run REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 )) && [[ $(gos) == 1 && $(count "$NQ") == 2 ]] && pass "64. the same message again: no second GO, no second row" ||
  fail "64. again rc=$rc gos=$(gos) rows=$(count "$NQ")"
reset; f=$(msg 20261028T115900Z g-111@boxa "$(nline)" 64000000-0000-4000-8000-000000000002)
run REVIEW_GO_MSG="$f" DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ ! -e "$NQ" && $(gos) == 0 ]] && grep -q "^PLAN N-NOTE N1 ${SHA:0:12} g-111@boxa: N1 rename the helper$" "$T/out" &&
  pass "64. the dry run prints PLAN N-NOTE, writes no queue" || fail "64. dry rc=$rc queue=$(cat "$NQ" 2>/dev/null) out=$(tail -3 "$T/out")"
# mutant <out> <from> <to>: a copy of the action with one text replaced (it must be there)
mutant() { python3 -c 'import sys; s=open(sys.argv[1]).read(); assert sys.argv[3] in s; open(sys.argv[2],"w").write(s.replace(sys.argv[3],sys.argv[4]))' "$FUNC" "$@"; }
mutant "$T/nohook.func.sh" 'spl_n_notes_enqueue "$line"' ': "$line"'
mutant "$T/nblock.func.sh" 'W = re.compile(r"\bw ?([0-9]+)\b")' 'W = re.compile(r"\b[wn] ?([0-9]+)\b")'
FUNC0="$FUNC"; FUNC="$T/nohook.func.sh"; reset; f=$(msg 20261028T115900Z g-111@boxa "$(nline)" 64000000-0000-4000-8000-000000000003)
run REVIEW_GO_MSG="$f"; rc=$?; FUNC="$FUNC0"
(( rc == 0 )) && [[ ! -s "$NQ" ]] && pass "64. RED CONTROL the hook cut: GO, but no row (the queue assertion above sees it)" ||
  fail "64. RED CONTROL no hook rc=$rc rows=$(count "$NQ")"
FUNC0="$FUNC"; FUNC="$T/nblock.func.sh"; reset; f=$(msg 20261028T115900Z g-111@boxa "$(nline)" 64000000-0000-4000-8000-000000000004)
run REVIEW_GO_MSG="$f"; rc=$?; FUNC="$FUNC0"
(( rc == 13 && $(gos) == 0 )) && pass "64. RED CONTROL an N1 made blocking: rc 13, no GO (the GO assertion above sees it)" ||
  fail "64. RED CONTROL N blocks rc=$rc gos=$(gos)"

# --- 65. the review-verified note went to the previous dispatch lease holder (SPL-8919) -------------------
# The verifier sends the note to the holder of the moment; the lease then moves between the dispatch
# seats (c-003 -> c-002 on sat, n=3, c-001 msg cf66bde2). The note is read in every dispatch seat's
# spool: the holder, LEASE_MASTER and LEASE_FAILOVER of lease.conf, and role seats 2 and 3 of any
# vendor; never in another agent's spool.
# vnote_at <seat> <vnote args...>: the note, moved from the holder's inbox to <seat>'s archive/
vnote_at() {
  local seat="$1" p; shift
  vnote "$@"; mkdir -p "$S/$seat/archive"
  for p in "$S"/c-002/inbox/*.json; do grep -q 'review-verified: ' "$p" && mv "$p" "$S/$seat/archive/"; done
}
seats() { printf 'LEASE_MASTER=c-003\nLEASE_FAILOVER=c-002\n' >>"$S/dispatch/lease.conf"; }
M=65000000-0000-4000-8000-000000000001
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote_at c-003 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "65. RED CONTROL rc 6: the note in the previous holder's archive (LEASE_MASTER c-003) -> GO" $? $M
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote_at g-003 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "65. rc 6: the note with role seat 3 under another vendor (g-003, not in lease.conf) -> GO" $? $M
reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
printf 'LEASE_MASTER=c-004\nLEASE_FAILOVER=c-002\n' >>"$S/dispatch/lease.conf"
vnote_at c-004 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f"; goed "65. rc 6: the note in the spool of LEASE_MASTER c-004 of lease.conf -> GO" $? $M
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote_at c-513 20261028T120100Z c-001@boxb $M ok
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "65. control: the note only in a non-dispatch agent's archive (c-513) -> held rc 6" $? 6 "no review-verified note for this msg and sha"
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "65. control: no review-verified note in any seat -> held rc 6" $? 6 "no review-verified note for this msg and sha"
reset; seats; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M)
vnote_at c-003 20261028T120100Z c-513@boxb $M ok
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "65. control: a forged note (c-513@boxb) in the previous holder's archive -> held rc 6" $? 6 "no review-verified note"

# --- 66. a reviewer whose title is no slug: its own brief names the slug (SPL-8981) ----------------------
# a-398@sat (title `R7 SPL-8919`) sent its PASS, then /exit-clean moved its spool dir to
# .retired/a-398.<spawned>/ a minute later; the GO run read the gone lifetime path (rc 3) and, while
# the dir was live, read its own dispatch brief as another seat's (rc 10).
# reset66 <title> [slug]: g-111 retired, its brief (Placement slug <slug>) only in .retired/, with the
# section the spawn appends to the lifetime copy (so it is not byte-equal to the dispatch brief)
reset66() {
  reset14; printf '{"id":"g-111","title":"%s","v":1}\n' "$1" >"$S/agents/retired/g-111.20261028T100000Z.json"
  mkdir -p "$S/.retired/g-111.20261028T100000Z/lifetime"
  cp "$S/dispatch/briefs/c002-x-grok-reviewer.md" "$S/.retired/g-111.20261028T100000Z/lifetime/brief.md"
  [[ -z "${2:-}" ]] || sed -i "s/c002-x-grok-reviewer/$2/" "$S/.retired/g-111.20261028T100000Z/lifetime/brief.md"
  printf '\n## Owner orders on these paths\n\n- none\n' >>"$S/.retired/g-111.20261028T100000Z/lifetime/brief.md"
}
# live66 <title>: the retired dir and record moved back live (the seat still runs)
live66() {
  mv "$S/.retired/g-111.20261028T100000Z" "$S/g-111" && rm -f "$S/agents/retired/"*.json
  printf '{"id":"g-111","title":"%s","v":1}\n' "$1" >"$S/agents/g-111.json"
}
# go66 <case> <rc> <msg id>: one GO to c-222, its PASS line, no WAIT
go66() {
  if (( $2 == 0 && $(gos) == 1 )) && grep -qE "^PASS [^ ]+ $3 $TASK c-222 g-111 $SHA$" "$LOG" && ! grep -q WAIT "$LOG"; then
    pass "$1: one GO, no WAIT"
  else fail "$1: rc=$2 gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
}
M=66000000-0000-4000-8000-0000000000
reset66 "R7 SPL-1"; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}01)
run REVIEW_GO_MSG="$f"; go66 "66. RED CONTROL the spool dir retired, the brief only in .retired/ (title 'R7 SPL-1')" $? ${M}01
reset66 "R7 SPL-1"; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}08)
run REVIEW_GO_MSG="$f" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -q "^PLAN GO $SHA to c-222@boxa on task $TASK" "$T/out" && [[ ! -s "$T/s/sent.log" && ! -e "$LOG" ]] &&
  pass "66. the same, DRY_RUN=1: GO planned, nothing sent or logged" || fail "66. dry run rc=$rc out=$(tail -3 "$T/out")"
reset66 "R7 SPL-1"; live66 "R7 SPL-1"; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}02)
run REVIEW_GO_MSG="$f"; go66 "66. RED CONTROL the dir live, title 'R7 SPL-1': its own dispatch brief is not another seat" $? ${M}02
reset66 "R7 SPL-1"; rm -f "$S/.retired/g-111.20261028T100000Z/lifetime/brief.md"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}03)
run REVIEW_GO_MSG="$f"; refused "66. control: no brief anywhere" $? 3 "author not assigned in $S/g-111/lifetime/brief.md"
reset66 "R7 SPL-1" c002-y-grok-reviewer; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}04)
run REVIEW_GO_MSG="$f"; refused "66. control: a retired brief of another slug (no dispatch brief of it)" $? 3 "author not assigned in $S/g-111/lifetime/brief.md"
reset66 "R7 SPL-1" c002-y-grok-reviewer; pbrief c002-y-grok-reviewer "$(prose | sed 's/c-222@boxa/c-333@boxa/')"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}05)
run REVIEW_GO_MSG="$f"; refused "66. control: a retired brief whose slug's dispatch brief names another author" $? 3 "author not assigned in $S/g-111/lifetime/brief.md"
reset66 c002-z-grok-reviewer; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}06)
run REVIEW_GO_MSG="$f"; refused "66. control: a retired brief whose slug is not the seat's title" $? 3 "author not assigned in $S/dispatch/briefs/c002-z-grok-reviewer.md"
reset66 c002-x-grok-reviewer; live66 c002-x-grok-reviewer; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}07)
run REVIEW_GO_MSG="$f"; go66 "66. control: a live dir with a slug title -> GO as before" $? ${M}07

# --- 67. a cross-box PASS whose author retired on a third box (SPL-8969) ---------------------------------
# a-333@boxb reviewed $SHA for c-222@boxc (retired, no $S/c-222 here); boxa holds the reviewer's placed
# brief dispatch/briefs/c003-spl8969-r7.md (its slug from the asks journal) and the author's
# dispatch/briefs/c003-spl8969-author.md; c-001@boxb's note carries author-brief=<sha256 of that file>.
M67=67000000-0000-4000-8000-000000000001
AB67="Do: a small orc fix. Tests green."
# reset67 [line|-|none] [author cell] [author brief text]: the fixture above (- the default Author brief: line, none: no line)
reset67() {
  reset; rm -rf "${S:?}/a-333" "$S/agents" "$S/c-222" "$S/asks"
  dbrief c003-spl8969-r7 "${2:-c-222@boxc (claude)}" "Seat brief: R7 review of spl8969"
  local l="${1:--}"
  [[ "$l" == - ]] && l="Author brief: \`$S/dispatch/briefs/c003-spl8969-author.md\`"
  [[ "$l" == none ]] || printf '%s\n' "$l" >>"$S/dispatch/briefs/c003-spl8969-r7.md"
  printf '%s\n' "${3:-$AB67}" >"$S/dispatch/briefs/c003-spl8969-author.md"
  : >"$T/s/lanes.json"
  ask57 67000000-0000-4000-8000-0000000000a1 "placed: a-333@boxb" "agy:c003-spl8969-r7" "2026-10-28T11:50:00Z"
  f=$(msg 20261028T115900Z a-333@boxb "$(line a-333 agy PASS "" boxb | sed 's/^review: a-333@boxa /review: a-333@boxb /')" $M67)
  vnote 20261028T120100Z c-001@boxb $M67 ok "$AB67" "author=c-222@boxc branch=review/c002-x"
}
reset67
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE DRY_RUN=1; rc=$?
(( rc == 0 && $(gos) == 0 && $(holds) == 0 )) && grep -q "^PLAN GO $SHA to c-222@boxc on task $TASK" "$T/out" && ! grep -q '^PLAN HOLD' "$T/out" &&
  pass "67. RED CONTROL: cross-box reviewer, author retired on boxc, the reviewer brief's Author brief: hashes to the note's author-brief= -> PLAN GO (dry run)" ||
  fail "67. dry rc=$rc gos=$(gos) out=$(tail -3 "$T/out")"
reset67
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; rc=$?
(( rc == 0 && $(gos) == 1 && $(holds) == 0 )) && grep -qE "^PASS [^ ]+ $M67 $TASK c-222 a-333 $SHA$" "$LOG" &&
  pass "67. the same, sent -> one GO, one PASS row" || fail "67. go rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"
reset67 - "" "Do: a small orc fix. Tests green. Then more."
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "67. control: the named file's sha256 is not the note's author-brief= -> rc 7" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxc"
reset67 none
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "67. control: the reviewer brief has no Author brief: line -> rc 7" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxc"
reset67; rm -f "$S"/c-002/inbox/*review-5*.json
vnote 20261028T120100Z c-001@boxb $M67 ok - "author=c-222@boxc branch=review/c002-x"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "67. control: the note's author-brief=none -> rc 7" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxc"
reset67 - "c-222@boxd (claude)"
run50 REVIEW_GO_MSG="$f" REVIEW_GO_NOW=$LATE; refused "67. control: the reviewer brief's row names another author box -> rc 7" $? 7 "no review-verified note for this msg and sha from role seat 1 of boxc"
reset67; rm -rf "${S:?}/c-222"; rbrief g-111 "c-222@boxc (claude), SPL-1" "${SHA:0:12}"
printf 'Author brief: %s\n' "$S/dispatch/briefs/c003-spl8969-author.md" >>"$S/g-111/lifetime/brief.md"
f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" 67000000-0000-4000-8000-000000000002)
run50 REVIEW_GO_MSG="$f"; rc=$?
(( rc == 0 && $(gos) == 1 && $(holds) == 0 )) && grep -qE "^PASS [^ ]+ 67000000-0000-4000-8000-000000000002 $TASK c-222 g-111 $SHA$" "$LOG" &&
  pass "67. control: a local reviewer whose brief names the Author brief: -> GO, no note needed (today's path)" ||
  fail "67. local rc=$rc gos=$(gos) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"

# --- 69. the note names another copy of the verdict (SPL-9193) -------------------------------------------
# A reviewer sends one verdict to several seats, one msg_id each; the verifier notes one copy (A) and
# logs the rest dup-of, while review-go here received copy B (SPL-9085 01cffce3, SPL-9319 6d42e5eb).
# cnote <file-ts> <msg id> <line state> <review line>: the note of copy <msg id>, with its second line
cnote() {
  msg "$1" c-001@boxb "review-verified: $2 $SHA line=$3 author-brief=none author=c-222@boxa branch=review/c002-x task=$TASK
review-line-sha256: $(printf '%s' "$4" | sha256sum | cut -d' ' -f1)" "6$(printf '%07d' "$RANDOM")-0000-4000-8000-000000000069" note >/dev/null
}
A=69000000-0000-4000-8000-00000000000a M=69000000-0000-4000-8000-00000000000b
reset69() { reset; rm -rf "$T/s/logs"; f=$(msg 20261028T115900Z g-111@boxa "$(xline)" $M); }
reset69; cnote 20261028T120100Z $A ok "$(xline)"
run50 REVIEW_GO_MSG="$f"; goed "69. RED CONTROL rc 6: the note names copy A, the message is copy B, one review line" $? $M
reset3; cnote 20261028T120100Z $A ok "$(xline)"
run50 REVIEW_GO_MSG="$f"; goed "69. cross-box rc 3 (and rc 6): copy A's note carries author= and line=ok to copy B" $? $M
reset69; cnote 20261028T120100Z $A rc1 "$(xline)"
run50 REVIEW_GO_MSG="$f"; refused "69. copy A's line=rc1 is carried over, never upgraded -> rc 8" $? 8 "review line check failed on box boxb (line=rc1"
reset69; cnote 20261028T120100Z $M rc1 "$(xline)"; cnote 20261028T120130Z $A ok "$(xline)"
run50 REVIEW_GO_MSG="$f"; refused "69. a note for this very msg (rc1) goes before a newer ok of copy A -> rc 8" $? 8 "review line check failed on box boxb (line=rc1"
for c in "another sha:s/ $SHA / 0123456789abcdef0123456789abcdef01234567 /" "another verdict:s/ PASS / FAIL /" "another reviewer:s/g-111/g-112/g" "another test in ran:s/foo.tst.sh/bar.tst.sh/"; do
  reset69; cnote 20261028T120100Z $A ok "$(xline | sed "${c##*:}")"
  run50 REVIEW_GO_MSG="$f"; waited "69. control: copy A's review line has ${c%%:*}" $?
done
reset69; cnote 20261028T120100Z $A ok "$(xline)"
p=$(grep -l 'review-line-sha256' "$S/c-002/inbox/"*.json) && sed -i 's/c-001@boxb/c-513@boxb/' "$p"
run50 REVIEW_GO_MSG="$f"; waited "69. control: copy A's note from an agent that is not role seat 1 of boxb" $?

# --- 67. the review lies with the other dispatch seat (SPL-9349) ------------------------------------------
# The lease moves between c-003 and c-002; the tick read only the holder's mailbox, so a PASS that waited
# for its review-verified note when the lease moved was never read again (sat, n=2: SPL-9339 PASS cc0366ca,
# SPL-8944 lost 33 h). Now each tick reads every dispatch seat's mailbox; only the holder sends.
C3=../c-003/inbox
reset67b() { reset "$@"; seats; mkdir -p "$S/c-003/inbox" "$S/c-003/archive"; }
# lease_to <seat[@box]>: the dispatch lease moves
lease_to() { printf '%s %s\n' "$1" "$(( $(date +%s) - 5 ))" >"$S/dispatch/lease"; }
# notes: every hold / wait note, whoever the holder is (holds() counts c-002's only)
notes() { count "$T/s/sent.log" ' --kind note --task review-go '; }
# went <case> <rc> <gos> <notes> [extra test]
went() {
  if (( $2 == 0 )) && [[ $(gos) == "$3" && $(notes) == "$4" ]] && eval "${5:-true}"; then pass "$1"
  else fail "$1: rc=$2 gos=$(gos) (want $3) notes=$(notes) (want $4) log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
}
ONE='[[ $(count "$LOG" "^PASS ") == 1 ]]'
M=67000000-0000-4000-8000-0000000000
# (a) SPL-9339: the PASS with c-003, a tick waits for the note, the lease moves, the note reaches c-002
reset67b c-003@boxa; rm -rf "$T/s/logs"
msg 20261028T115900Z g-111@boxa "$(xline)" ${M}01 result $C3 >/dev/null
run50; went "67. the PASS with holder c-003, no note yet: waits, nothing sent or logged" $? 0 0 '[[ ! -s "$LOG" ]]'
lease_to c-002@boxa; vnote 20261028T120100Z c-001@boxb ${M}01 ok
run50; went "67. RED CONTROL the lease moved to c-002, the PASS in c-003's mailbox, its note in c-002's -> one GO, from the holder c-002" $? 1 0 \
  "$ONE"' && grep -qxF "SEND --from c-002 --to c-222@boxa --kind task --task $TASK --body GO $SHA" "$T/s/sent.log"'
lease_to c-003@boxa; run50; lease_to c-002@boxa; run50
went "67. the lease moves back and again: no second GO" $? 1 0 "$ONE"
# (b) SPL-8944: the PASS (and its note) with c-002, the lease with c-003
reset67b c-003@boxa; rm -rf "$T/s/logs"
msg 20261028T115900Z g-111@boxa "$(xline)" ${M}02 result archive >/dev/null; vnote_at c-003 20261028T120100Z c-001@boxb ${M}02 ok
run50; went "67. RED CONTROL the PASS in c-002's archive, its note in c-003's, holder c-003 -> one GO from c-003" $? 1 0 \
  "$ONE"' && grep -q "^SEND --from c-003 --to c-222@boxa " "$T/s/sent.log"'
# (c) one GO per sha: the same message in both mailboxes; two copies under two ids
reset67b; for d in inbox $C3; do msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}03 result $d >/dev/null; done
run DRY_RUN=1; went "67. the same message in both mailboxes, dry run: one PLAN GO" $? 0 0 '[[ $(count "$T/out" "^PLAN GO ") == 1 ]]'
run; lease_to c-003@boxa; run
went "67. the same message in both mailboxes, the lease moved between two ticks -> one GO" $? 1 0 "$ONE"
reset67b; msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" ${M}04 result $C3 >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}05 >/dev/null
run; lease_to c-003@boxa; run
went "67. one PASS sent to both seats under two ids -> one GO, one dedup, no hold" $? 1 0 "$ONE"' && [[ $(count "$LOG" "action=dedup") == 1 ]]'
# the reviewer on boxb (no brief here): only the copy the note names GOes, the other is a duplicate, no hold
reset67b; rm -rf "${S:?}/g-111" "$T/s/logs"
msg 20261028T115800Z g-111@boxb "$(xline)" ${M}06 result $C3 >/dev/null; msg 20261028T115900Z g-111@boxb "$(xline)" ${M}07 >/dev/null
vnote 20261028T120100Z c-001@boxb ${M}07 ok "" "author=c-222@boxa branch=review/c002-x task=$TASK"
run50; run50 REVIEW_GO_NOW=$LATE
went "67. a cross-box PASS sent to both seats, the note names one copy -> one GO, the other copy a dedup, never a hold" $? 1 0 \
  "$ONE"' && [[ $(count "$LOG" "review-go ${M}06 action=dedup author=c-222 ") == 1 ]]'
# (d) a FAIL in either mailbox stops the GO
for d in "$C3|inbox" "inbox|$C3"; do
  reset67b; half g-111 TESTS c002-x-code-r7; paired ${M}08
  msg 20261028T115000Z a-333@boxb "$(line a-333 agy FAIL | sed 's/^review: a-333@boxa/review: a-333@boxb/')" ${M}08 result "${d%|*}" >/dev/null
  msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}09 result "${d#*|}" >/dev/null
  run; run; went "67. RED CONTROL two seats, the FAIL in ${d%|*}, the PASS in ${d#*|} -> no GO, the WAIT names the FAIL" $? 0 2 \
    '! grep -q "^PASS " "$LOG" && grep -q "FAIL from a-333@boxb on this sha" "$T/s/sent.log"'
done
reset17; seats; mkdir -p "$S/c-003/archive"
msg 20261028T100000Z m-874@boxa "$(line m-874 mistral FAIL)" ${M}10 result ../c-003/archive >/dev/null
msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}11 >/dev/null
run; went "67. RED CONTROL a retired sibling seat's FAIL (2 h old) in the other mailbox still holds the GO" $? 0 1 '[[ $(waits) == 1 ]]'
# (e) the two-seat rule over two mailboxes, the lease moving between the halves
reset67b c-003@boxa; seat63 g-111 CODE c003-x-tests-r7; seat63 a-333 TESTS c003-x-r7
msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" ${M}12 result $C3 >/dev/null
run; went "67. the CODE half's PASS with c-003: WAIT, no GO" $? 0 1 '[[ $(waits) == 1 ]]'
lease_to c-002@boxa; msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}13 >/dev/null
run; run; went "67. the TESTS half's PASS with c-002 after the move -> the one GO" $? 1 1 "$ONE"
reset67b; seat63 g-111 CODE c003-x-tests-r7; seat63 a-333 TESTS c003-x-r7
msg 20261028T115800Z g-111@boxa "$(line g-111 grok PASS)" ${M}14 result $C3 >/dev/null; msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}15 >/dev/null
run; run; went "67. RED CONTROL both halves in one tick, one in each mailbox -> one GO" $? 1 1 "$ONE"
# (f) the wait for a note counts from the PASS (11:59, 20 min): the move at 12:10 does not restart it
reset67b c-003@boxa; rm -rf "$T/s/logs"; msg 20261028T115900Z g-111@boxa "$(xline)" ${M}16 result $C3 >/dev/null
run50 REVIEW_GO_NOW=2026-10-28T12:10:00Z; lease_to c-002@boxa; run50 REVIEW_GO_NOW=2026-10-28T12:18:00Z
went "67. 19 min after the PASS, the lease moved at 11 min: still waits" $? 0 0 '[[ ! -s "$LOG" ]] && grep -q "(19 of 20 min)" "$T/out"'
run50 REVIEW_GO_NOW=2026-10-28T12:19:00Z; run50 REVIEW_GO_NOW=2026-10-28T12:20:00Z
went "67. RED CONTROL 20 min after the PASS: held rc 6, the holder c-002 told once" $? 0 1 \
  '[[ $(holds) == 1 && $(count "$LOG" "review-go ${M}16 action=refused rc=6 ") == 1 ]]'
# (g) controls: the age limit, a non-dispatch agent's mailbox, the lease on another box
reset67b; msg 20261028T105900Z g-111@boxa "$(line g-111 grok PASS)" ${M}17 result $C3 >/dev/null
run; went "67. control: a PASS 61 min old in the other mailbox is not read" $? 0 0 '[[ ! -s "$LOG" ]]'
reset67b; mkdir -p "$S/c-513/inbox"; msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}18 result ../c-513/inbox >/dev/null
run; went "67. control: a PASS in a non-dispatch agent's mailbox (c-513) is not read" $? 0 0 '[[ ! -s "$LOG" ]]'
reset67b c-002@boxb; msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}19 result $C3 >/dev/null
run; went "67. control: the lease held on another box: nothing sent here" $? 0 0 '[[ ! -s "$LOG" ]]'
# (h) the owner's go with the other seat; the same words from an agent are none
for w in "HUM-10|1|0|RED CONTROL an Owner-go message in the other mailbox lets the GO through" "c-513|0|1|control: an Owner-go id sent by an agent (c-513) is no owner go"; do
  IFS='|' read -r who g h what <<<"$w"
  reset67b; abrief c-222 $'Rotate the IAM binding.\nOwner-go: 4b8ef139-0000-4000-8000-000000000000'
  msg 20261028T110000Z "$who" "go for the IAM change" 4b8ef139-0000-4000-8000-000000000000 note $C3 >/dev/null
  msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS)" ${M}20 >/dev/null
  run; went "67. $what" $? "$g" "$h"
done

# --- 70. the owner's sign-off, only at serious availability risk (SPL-9655) -------------------------------------------------------
HI="RISK_TIERS_CNF=$T/tiers.yaml" M=70000000-0000-4000-8000-0000000000 OK70=4b8ef139-0000-4000-8000-000000000070
AV70='Availability-Risk: serious (it locks the messages table)'
printf 'high:\n  - "a.txt"\nlow:\n  - "**/*.md"\npair:\n  - "b/**"\n' >"$T/tiers.yaml"
# pass70 <nn> [file-ts]: the PASS of g-111 as message ${M}<nn>; its file in $f
pass70() { f=$(msg "${2:-20261028T115900Z}" g-111@boxa "$(line g-111 grok PASS)" "$M$1"); }
# owner70 <task> <text> [from]: the message $OK70, of HUM-10, on that task, in the holder's archive
owner70() {
  local TASK="$1"
  rm -f "$S/c-002/archive/"*4b8ef139*; msg 20261028T110000Z "${3:-HUM-10}" "$2" $OK70 note archive >/dev/null
}
# go70 / held70 <case> <rc> [grep in the output]: one GO, no hold; or rc 19 and no GO
go70() { if (( $2 == 0 )) && [[ $(gos) == 1 ]] && grep -q -- "${3:-.}" "$T/out"; then pass "$1"; else fail "$1: rc=$2 gos=$(gos) out=$(tail -3 "$T/out")"; fi; }
held70() { if (( $2 == 19 )) && [[ $(gos) == 0 ]] && grep -q -- "${3:-.}" "$T/out"; then pass "$1"; else fail "$1: rc=$2 gos=$(gos) out=$(tail -3 "$T/out")"; fi; }
reset; pass70 01; run REVIEW_GO_MSG="$f"; go70 "70. medium: one GO, no sign-off asked" $? "${SHA:0:12} is risk tier medium$"
reset; pass70 02; run REVIEW_GO_MSG="$f" "$HI"; go70 "70. RED CONTROL: high with no sign-off: GO" $? "is risk tier high$"
reset; pass70 02; echo "2026-10-28T11:59:30Z review-go ${M}02 action=refused rc=19 task=$TASK holder=c-002 note_rc=0 why=c-222 ${SHA:0:12} is risk tier high and has no sign-off of the owner" >"$LOG"
run "$HI"; go70 "70. RED CONTROL: a review held for its high tier before: the next run GOes" $?
reset; abrief c-222 $'A small fix.\n```\n'"$AV70"$'\n```'; pass70 02
run REVIEW_GO_MSG="$f" "$HI"; go70 "70. the Availability-Risk line inside a fence is not read: GO" $?
reset; abrief c-222 'Availability-Risk: serious'; pass70 02
run REVIEW_GO_MSG="$f"; refused "70. the line with no why, medium: held" $? 19 "says Availability-Risk: serious and has no sign-off"
reset; abrief c-222 "$AV70"; pass70 03
run REVIEW_GO_MSG="$f" "$HI"; refused "70. RED CONTROL: Availability-Risk: serious with no sign-off id" $? 19 "says Availability-Risk: serious (it locks the messages table) and has no sign-off of the owner"
run "$HI"
[[ $(gos) == 0 && $(holds) == 1 && $(count "$LOG" 'rc=19') == 1 ]] && pass "70. the next run: still held, no second note" ||
  fail "70. next run: gos=$(gos) holds=$(holds) log=$(cat "$LOG")"
run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; held70 "70. RED CONTROL: a sign-off id that is no message here: held" $? "its sign-off $OK70 is no HUM-<n> message"
owner70 $TASK go c-001
run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; held70 "70. RED CONTROL: an agent's message is no sign-off: held" $?
owner70 $TASK go
run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; go70 "70. the owner's message id: the held review GOes, once" $?
grep -qE "^PASS [^ ]+ ${M}03 " "$LOG" || fail "70. sign-off: no PASS row"
reset; abrief c-222 $'A small fix.\n'"$AV70"$'\nOwner-go: '$OK70; owner70 $TASK go; pass70 04
run REVIEW_GO_MSG="$f" "$HI"; go70 "70. the author brief's Owner-go: id signs off" $?
reset; run REVIEW_GO_SIGNOFF=$OK70; rc=$?
(( rc == 1 )) && grep -q "FATAL REVIEW_GO_SIGNOFF" "$T/out" && pass "70. REVIEW_GO_SIGNOFF with no REVIEW_GO_MSG: FATAL" || fail "70. no msg: rc=$rc"

# --- 70b. W2: a stale origin/master -----------------------------------------------------------------------------
# A high commit (h.sql) lands on master from another clone; the medium change (m.txt) is rebased onto it. This
# box's clone still has the old origin/master. have: the head is here; gone: neither is.
printf 'high:\n  - "h.sql"\nlow:\n  - "**/*.md"\npair:\n  - "b/**"\n' >"$T/tiers70b.yaml"
B70="RISK_TIERS_CNF=$T/tiers70b.yaml" SHA0=$SHA
OLDM=$("${G[@]}" -C "$T/repo" rev-parse refs/remotes/origin/master)
"${G[@]}" clone -q "$T/origin.git" "$T/other" 2>/dev/null
echo x >"$T/other/h.sql"; "${G[@]}" -C "$T/other" add h.sql; "${G[@]}" -C "$T/other" commit -qm high
"${G[@]}" -C "$T/other" push -q origin HEAD:master
echo m >"$T/other/m.txt"; "${G[@]}" -C "$T/other" add m.txt; "${G[@]}" -C "$T/other" commit -qm medium
"${G[@]}" -C "$T/other" push -q -f origin HEAD:refs/heads/review/c002-x
SHA=$("${G[@]}" -C "$T/other" rev-parse HEAD)
stale70() { "${G[@]}" -C "$T/repo" update-ref refs/remotes/origin/master "$OLDM"; }
git -C "$T/repo" cat-file -e "$SHA" 2>/dev/null && fail "70b. fixture: the head is here already"
# (the line check itself needs the head; it is done on the reviewer's box when the log is there)
reset; stale70; pass70 11; run REVIEW_GO_MSG="$f" "$B70" RUN_PRE='do_spl_review_line_check() { echo "OK DOCS-ONLY "; }'
go70 "70b. RED CONTROL: a stale origin/master, the head not here: medium, GO" $? "is risk tier medium$"
git -C "$T/repo" cat-file -e "$SHA" 2>/dev/null || "${G[@]}" -C "$T/repo" fetch -q origin "$SHA"
reset; stale70; pass70 12; run REVIEW_GO_MSG="$f" "$B70"
go70 "70b. RED CONTROL: a stale origin/master, the head here: medium, GO" $? "is risk tier medium$"
# the fetches of one run over two reviews (the second a duplicate PASS from another seat, held too), from a git shim
mkdir -p "$T/shim"; printf '#!/bin/bash\n[[ " $* " == *" fetch "*"heads/master:"* ]] && echo F >>"%s"\n[[ -n "${GIT_FETCH_RC:-}" && " $* " == *" fetch "* ]] && { echo "fatal: no route to https://u:sekret@h.example" >&2; exit "$GIT_FETCH_RC"; }\nexec %s "$@"\n' "$T/fetches" "$(command -v git)" >"$T/shim/git"; chmod +x "$T/shim/git"
printf 'high:\n  - "m.txt"\nlow:\n  - "**/*.md"\npair:\n  - "b/**"\n' >"$T/tiers70f.yaml"
reset; abrief c-222 "$AV70"; : >"$T/fetches"; rbrief a-333 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
pass70 13 20261028T115800Z; msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}14 >/dev/null
run RISK_TIERS_CNF="$T/tiers70f.yaml" PATH="$T/shim:$PATH"
[[ $(count "$T/out" 'is risk tier high$') == 2 && $(count "$T/fetches") == 1 ]] && pass "70b. two tiers read in one run: one fetch of origin master" ||
  fail "70b. fetches=$(count "$T/fetches") tiers=$(count "$T/out" 'is risk tier') out=$(tail -4 "$T/out")"
reset; pass70 15
run REVIEW_GO_MSG="$f" "$B70" PATH="$T/shim:$PATH" GIT_FETCH_RC=128
go70 "70b. RED CONTROL: the fetch of origin master failed: GO, the reason logged" $? "is risk tier unread: the fetch of origin master failed (rc 128)"
grep -q sekret "$T/out" "$LOG" "$T/s/sent.log" && fail "70b. the fetch error put a credential in the log" || pass "70b. the log carries no credential of the remote's url"
"${G[@]}" -C "$T/repo" push -q -f origin "$SHA0:refs/heads/review/c002-x"; SHA=$SHA0

# --- 70c. W3: an unread tier says why and holds nothing --------------------------------------------------------
reset; pass70 21; run REVIEW_GO_MSG="$f" RUN_PRE='yq() { return 127; }'
go70 "70c. RED CONTROL: no yq: GO, the reason logged" $? "is risk tier unread: .*yq is not installed"
reset; pass70 22; run REVIEW_GO_MSG="$f" RISK_TIERS_CNF="$T/none.yaml"
go70 "70c. RED CONTROL: a table that cannot be read: GO, the reason logged" $? "is risk tier unread: .*none.yaml"

# --- 70d. W4: which owner message counts ------------------------------------------------------------------------
OTHER=99999999-0000-4000-8000-000000000070 DISC=5749eb85-0000-4000-8000-000000000070
HDR=$'Issue: SPL-1\nTask: dispatch-x\nDiscussion: '$DISC$'\n'"$AV70"$'\n'
reset; abrief c-222 "$HDR"$'The form:\n```\nOwner-go: '$OK70$'\n```'; owner70 $TASK go; pass70 31
run REVIEW_GO_MSG="$f" "$HI"; refused "70d. RED CONTROL: an Owner-go: line inside a fence" $? 19 "has no sign-off of the owner"
reset; abrief c-222 "$HDR"$'~~~~\n```\n~~~\nOwner-go: '$OK70$'\n~~~~'; owner70 $TASK go; pass70 31
run REVIEW_GO_MSG="$f" "$HI"; refused "70d. a longer fence holds shorter ones: still inside" $? 19 "has no sign-off of the owner"
reset; abrief c-222 "$HDR"$'```\nx\n```\nOwner-go: '$OK70; owner70 $OTHER "apply it on prd, SPL-12"; pass70 32
run REVIEW_GO_MSG="$f" "$HI"; refused "70d. RED CONTROL: Owner-go: names an owner message of another task" $? 19 "its sign-off $OK70 is an owner message of another task"
run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; held70 "70d. RED CONTROL: REVIEW_GO_SIGNOFF passes the same check" $? "its sign-off $OK70 is an owner message of another task"
n=40
for c in "the change's Discussion:|$DISC|go" "the change's Task:|dispatch-x|go" "its issue key|$OTHER|SPL-1: go" "its sha|$OTHER|go for ${SHA:0:9}"; do
  IFS='|' read -r what t70 text <<<"$c"; n=$((n + 1))
  reset; abrief c-222 "$HDR"; owner70 "$t70" "$text"; pass70 $n
  run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; go70 "70d. an owner message on/with $what signs off" $?
done

# --- 70e. W5: two seats, one held change ------------------------------------------------------------------------
# F12 pair: both briefs in dispatch/briefs carry the Pair: section
reset16; live a-333 c002-x-agy-strings; printf '\n%s\n' "$AV70" >>"$S/dispatch/briefs/c002-x.md"
for b in c002-x-grok-reviewer c002-x-agy-strings; do printf '\nPair: c002-x-grok-reviewer + c002-x-agy-strings on %s\n' "$SHA" >>"$S/dispatch/briefs/$b.md"; done
pass70 51 20261028T115800Z; f2=$(msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}52)
run "$HI"; run "$HI"
n19() { count "$T/s/sent.log" 'rc 19'; }
[[ $(gos) == 0 && $(n19) == 1 ]] && pass "70e. two Pair: PASSes on a held sha: one hold note after two runs" ||
  fail "70e. pair: gos=$(gos) rc-19 notes=$(n19) log=$(cat "$LOG")"
owner70 $TASK go; run REVIEW_GO_MSG="$f2" "$HI" REVIEW_GO_SIGNOFF=$OK70; run "$HI"; run "$HI"
[[ $(gos) == 1 && $(n19) == 1 ]] && pass "70e. the sign-off releases exactly one GO" || fail "70e. release: gos=$(gos) notes=$(n19) out=$(tail -3 "$T/out") log=$(cat "$LOG")"
# two independent PASSes that each reach the check in one run
reset; abrief c-222 "$AV70"; rbrief a-333 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
pass70 53 20261028T115800Z; msg 20261028T115900Z a-333@boxa "$(line a-333 agy PASS)" ${M}54 >/dev/null
run "$HI"; n=$(n19); run "$HI"
[[ $(gos) == 0 && $n == 1 && $(n19) == 1 && $(count "$LOG" 'rc=19') == 2 ]] && pass "70e. RED CONTROL: two PASSes in one run: one hold note, both messages logged; the next run none" ||
  fail "70e. two in one run: gos=$(gos) notes=$n then $(n19) log=$(cat "$LOG")"
owner70 $TASK go; run REVIEW_GO_MSG="$f" "$HI" REVIEW_GO_SIGNOFF=$OK70; run "$HI"
[[ $(gos) == 1 ]] && pass "70e. and one GO on the sign-off" || fail "70e. one GO: gos=$(gos)"

# --- 72. SPL-8960: claude, the last step of the review precedence -------------------
# The owner's precedence agy -> grok -> claude lets claude review a claude
# author when every earlier step was out at placement; the placer records that
# seat in dispatch/review-fallthrough.tsv (spl_spawn_place_review_fallthrough).
# GREEN a claude reviewer of a claude author with its row -> GO (RED on
# origin/master a7aa33766e: rc 2, the SPL-8884 hold). RED CONTROLS -> rc 2: no
# row, a row of another seat, a row naming another author, grok/grok and
# agy/agy with a row. The row's time counts (R7 c-938 W1): ids are reused and
# the file is never pruned, so a row older than the seat's start (this box's
# registry, live or retired) is an earlier seat's -> rc 2 (RED on 56cc1f892b:
# GO); so is an unknown start.
FT="$S/dispatch/review-fallthrough.tsv"
# reg72 <file> <id> <spawned-utc> [retired-utc]: one registry row
reg72() { printf '%s\tclaude\t%%1\t/wt/%s\t%s\t%s\n' "$2" "$2" "$3" "${4:-c-002}" >>"$S/$1"; }
# go72 <case> <rc>: the PASS got its GO
go72() {
  if (( $2 == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -q "^PASS .* c-222 c-333 $SHA$" "$LOG"; then pass "$1: GO, no rc 2"
  else fail "$1: rc=$2 gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
}
same72() {  # REVIEWER VENDOR AUTHOR ROW_SEAT ROW_AUTHORS MSG_N [START]: a same-vendor review, the row of 11:00:00Z given (- none), the seat's live registry start (default 10:59:58Z, - no row); runs it
  local st="${7:-20261028T105958Z}"
  reset; rbrief "$1" "$3@boxa ($2)" "${SHA:0:12}"; abrief "$3" "Do: a small orc fix. Tests green. Push only with do_spl_push_master."
  rlog "$1" "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
  [[ "$4" == - ]] || printf '2026-10-28T11:00:00Z\t%s\tc003-x-reviewer\t%s\tagy is no step on secret-class work; grok out: the launcher'"'"'s answer\n' "$4" "$5" >"$FT"
  [[ "$st" == - ]] || reg72 registry.tsv "$1" "$st"
  eval "${PRE72:-}"
  f=$(msg 20261028T115900Z "$1@boxa" "$(line "$1" "$2" PASS)" "$(printf '72%06d-0000-4000-8000-000000000072' "$6")")
  run REVIEW_GO_MSG="$f"
}
same72 c-333 claude c-222 c-333@boxa c-222 1
go72 "72. GREEN a claude reviewer of a claude author with its recorded fall-through" $?
same72 c-333 claude c-222 - - 2
refused "72. RED CONTROL claude on claude with no record" $? 2 "shares the vendor of author c-222"
same72 c-333 claude c-222 c-334@boxa c-222 3
refused "72. RED CONTROL the record is another seat's" $? 2 "shares the vendor of author c-222"
same72 c-333 claude c-222 c-333@boxa c-999,c-2220 4
refused "72. RED CONTROL the seat's record names another author" $? 2 "shares the vendor of author c-222"
same72 g-111 grok g-222 g-111@boxa g-222 5
refused "72. RED CONTROL grok on grok with a row: no exception" $? 2 "shares the vendor of author g-222"
same72 a-111 agy a-222 a-111@boxa a-222 6
refused "72. RED CONTROL agy on agy with a row: no exception" $? 2 "shares the vendor of author a-222"
same72 c-333 claude c-222 c-333@boxa c-222 7 20261028T110001Z
refused "72. RED CONTROL row older than the seat (a reused id)" $? 2 "shares the vendor of author c-222"
same72 c-333 claude c-222 c-333@boxa c-222 8 20261028T110000Z
go72 "72. the row in the second the seat started" $?
PRE72='reg72 registry.retired.tsv c-333 20261020T100000Z 20261020T110000Z'
same72 c-333 claude c-222 c-333@boxa c-222 9 20261028T110001Z
refused "72. RED CONTROL the live seat's start counts, not its id's retired one" $? 2 "shares the vendor of author c-222"
same72 c-333 claude c-222 c-333@boxa c-222 10 -
refused "72. RED CONTROL a live seat with no live registry row: start unknown" $? 2 "shares the vendor of author c-222"
PRE72=""
same72 c-333 claude c-222 c-333@boxa c-222 11 -
refused "72. RED CONTROL no registry row at all: start unknown" $? 2 "shares the vendor of author c-222"
same72 c-333 claude c-222 c-333@boxa c-222 12 yesterday
refused "72. RED CONTROL a start that is no time: unknown" $? 2 "shares the vendor of author c-222"
PRE72='sed -i "s/^2026-10-28T11:00:00Z/soon/" "$FT"'
same72 c-333 claude c-222 c-333@boxa c-222 13
refused "72. RED CONTROL a row whose time is no time" $? 2 "shares the vendor of author c-222"
# the usual case: the reviewer exited after its verdict, so its rows are retired
GONE72='retire c-333 20261028T105958Z c002-x-claude-reviewer; pbrief c002-x-claude-reviewer "$(prose)"; pbrief c002-x "Do: a small orc fix."
  reg72 registry.retired.tsv c-333 20261020T100000Z 20261020T110000Z; reg72 registry.retired.tsv c-333'
PRE72="$GONE72 20261028T105958Z 20261028T115930Z"; same72 c-333 claude c-222 c-333@boxa c-222 14 -
go72 "72. GREEN a retired reviewer: the start is its last retired row" $?
PRE72="$GONE72 20261028T110001Z 20261028T115930Z"; same72 c-333 claude c-222 c-333@boxa c-222 15 -
refused "72. RED CONTROL a retired reviewer started after the row" $? 2 "shares the vendor of author c-222"
PRE72=""
# a seat of another box: this box's row of the id is another seat's, so its start is unknown
same72 c-333 claude c-222 c-333@boxb c-222 16
for b72 in boxa:0 boxb:1; do
  printf '2026-10-28T11:00:00Z\tc-333@boxa\tx\tc-222\ty\n' >>"$FT"
  LEASE_MACHINE=boxa RUN_PRE="_spl_review_go_fallthrough c-333@${b72%:*} c-222; echo FT=\$?; exit 0" run
  grep -qx "FT=${b72#*:}" "$T/out" && pass "72. a fall-through row of a seat on ${b72%:*}, read on boxa: ${b72#*:}" || fail "72. ${b72%:*} on boxa: $(tail -3 "$T/out")"
done

rg_unlisted
echo "spl-review-go: ${fails} failure(s)"
[ "$fails" -eq 0 ]
