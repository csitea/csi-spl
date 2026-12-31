# A "done" claim that is not in the repository (SPL-2265)

Owner HUM-10, t1 thread b61851fb (analysis msg 8b56951c, row D2 ticked in
poll answer c5c9687b): m-595 sent its result and closed itself before its
push was refused, and the result read like a landing. Plain coded checks, no
AI in the loop (t1 37349c9b, 0626b425); no language parsing beyond the hex
sha.

## 1. The check

`cd csi-spl-orc && ./run -a do_spl_done_claim_check` (DRY_RUN=1 default:
reads and fetches, sends nothing, writes no ledger). Code:
`csi-spl-orc/src/bash/run/spl-done-claim-check.func.sh`.

1. Every spool message of kind `result` from a lane (`c-`/`m-`/`a-`/`g-`/`q-`
   id above 003; 001..003 are role seats, spec 061 Q1) in the last 24 h,
   read from every `inbox/`, `archive/` and `outbox/` under the spool root,
   once per `msg_id`. Skipped: a lane of another box (`<id>@<box>`: that
   box checks it) and a result a lane sends itself (`to` = `from`, the
   lane-rotate ACK).
2. Its shas: every token of 9..12 or 40 lowercase hex with at least one
   letter a..f, UUIDs cut out first. An all-digit token is a sha only when
   `git cat-file -t` names it a commit in a checked repo (SPL-2706: c-597's
   `sha: 704617890`, a trunk commit, read as no sha); else it is a CI run id.
   13..39 hex is no git sha: a 32-hex md5 file hash (c-350, notes d60b054e
   and 48df14ac, 10-17) was read as four missing shas. A token right after
   an `md5` / `md5sum` label is skipped too (SPL-2332), and so is one right
   after a `sha1` / `sha224` / `sha256` / `sha384` / `sha512` label, with or
   without `sum` and a `-`, any case (`sha256sum`, `sha1sum=`, `SHA-256:`;
   SPL-5990: the first 12 hex of a script's `sha256sum` that a lane quotes,
   c-944's `92fd284d8549`, is no object and was read as a pre-rebase sha).
   Hash-describing words between the label and the hex keep it a file hash
   (SPL-6150): `prefix`, `first`, `last`, a count of 1..3 digits, `hex`, `chars`,
   `digits` (a longer all-digit word is the hash itself, so a git sha after
   it is still read), as in `sha256 prefix <hex>` (c-513's `da931bbcc8d4`, read as
   a pre-rebase sha) and `sha256sum first 12 hex <hex>`. Any other word ends
   the label: `sha256(git diff <sha> <sha>)` still names both git shas.
   A bare `sha` / `shas` label still names git shas (the sha line below).
   So is a relay
   run-on-box request id (SPL-2953: c-368's `gr-cmd-890b4562175b`, a
   12-hex token that is no object, read as a pre-rebase sha): the hex of
   `gr-cmd-<hex>` (also `.zip`) and a token right after a `gr-cmd`,
   `request id` or `req` label. So is the hex of a container image tag
   `src-<hex>` (SPL-6074: c-339's `spool-pdf:src-73f6cd79d049`, the 12 hex of
   a source hash that `spl_pdf_image_tag` makes, is no commit and was read
   as a pre-rebase sha). An unlabelled lettered token that is no
   object still counts as a pre-rebase sha, except in a body that names a
   run-on-box command: there every 12-hex token that is no object
   is a command id (SPL-3758: a `gr-cmd-<12 hex>` request; SPL-6934, c-752's
   results, n=3: a `job <12 hex>` that is no object, with only spaces or a
   backtick between the two (prose such as `did the job, <sha>` arms
   nothing), as in `box job
   b6a112a6ae5d exit 0`, or an old->new pair of 12-hex tokens of which
   neither is an object, as in `resent a931cff2199e->66ff40af16d7`). A commit
   after `job`, or a rebase's `<old>-><new>` (its new side is a commit),
   arms nothing, so a pre-rebase sha there is still read. It alerts unless
   it is the pre-rebase head of a trunk sha the same result names
   (SPL-7639 round 3, section 1.4): a body that marks it `<old> -> <trunk
   sha>`, or a head on `origin/review/*` that git proves is that change.
   **The claim is the sha line** (SPL-2338): when a line of the body starts
   with the word `sha` or `shas`, after list marks and bold (`sha:`,
   `- **sha**:`, `- **Sha:**`, `SHA:`, `- sha \`<sha>\``), and such a line
   holds a sha, only those lines' shas are checked. A sha quoted on any
   other line (another lane's, another repo's, a reverted one, one in a
   pasted log) is context, not a landing. With no sha line, or only
   `sha: none`, every sha of the body is checked, as before. So a lane makes
   its claim exact by writing its landing sha on a `sha:` line.
   Why this rule, not "alert only when no sha of the body is on a trunk"
   (the any-sha rule, also rejected in SPL-7639 round 3, section 1.4):
   that one clears a refused push whose result also quotes the trunk sha it
   rebased onto, m-595's failure plus one line. Measured on the satellite
   spool, 2026-10-17, DRY_RUN=1, empty ledger, one clock, repo csi-spl at
   origin/master 4ee9dfa07, n=1 run over 205 judged results: would-alert
   30 -> 28 (c-355 88580b2e, which quotes another repo's 9c741867a396; c-320
   df0edc06, which quotes another lane's stale aea648fbe); no result whose
   sha line names an unlanded sha moved to landed. The any-sha rule would
   have cleared 5.
3. 15 min after the message: `git fetch` of each repo in
   `DONE_CLAIM_REPO_DIRS` (default csi-spl), then each sha must resolve in
   one of them and be an ancestor of its `origin/master` (else
   `origin/main`), or carry a patch already on it: `git cherry <trunk> <sha>
   <sha>^` prints `- <sha>` (same patch-id under another sha, as a
   review-branch sha the rebase landed anew; c-002@sat, msg a34e2b44, n=3:
   bbaa9fe83, 5deaf8c1e, ad064cf5e). A sha of another repo is checked
   in that repo. The sender lane's own repo is one of them too (section
   1.3).
4. No sha, or a sha on no trunk: ONE note to the dispatch lease holder on
   task `done-claim-check`: lane, msg id, then what is missing. A result
   with no sha reads "names no sha (a commit sha is 9-12 or 40 hex digits,
   8-digit forms are not read)" (SPL-5841: c-369 named its shas in 8 hex,
   and the old "no sha not in the repository" read as a missing land); a
   sha on no trunk reads "sha <x> not in the repository".
   Every judged message goes to the ledger
   (`$XDG_STATE_HOME/csi-spl/done-claim-check/seen.tsv`) and is never judged
   again; a failed send stays out of it and is retried on the next run.

A repo dir that is not a clone, or a failed fetch, refuses the run: a missing
clone must not turn every sha into an alert.

### 1.1 Seat, reviewer and plan lanes, and parked shas (SPL-2313)

Those lanes never push code, so a note for them is noise (c-928's 24 h dry
run on the main box: a-586, a-592, a-738 among the 12 alerts). Both rules read only
metadata the fleet writes itself, never the message body (t1 37349c9b); the
one exception is the R7 review line of rule 1 (SPL-2916):

1. **Verdict `seat`** (ledger, no note) when the lane's slug marks it: its
   LAST word, once a trailing vendor (`claude`, `agy`, `mistral`, `grok`,
   `qwen`), `takeover` or issue key (`spl-2219`, `spl2285`) is cut, is
   `seat`, `seatN`, `review`, `reviewer`, `plan` or `planner`
   (`a-212-c002-rel03-r7-reviewer-agy`, `c-285-c002-rel-seat-claude`,
   `a-812-c001-review-spl-2219`, `a-591-c002-perf6-wui-speed-plan`). The
   first brief's "contains `-seat-` / `-reviewer-`" was measured wrong both
   ways on 241 slugs of both boxes (10-17): it matches the code lane
   `m-341-c002-done-claim-skip-seat-lanes` and misses the review lanes
   `...-i18n-review-agy` (a-738, a-168). The last-word rule marks 33 of the
   241, and none of the code lanes whose topic only mentions seats (m-341,
   m-284 `lane-map-role-seats`). Both the no-sha and the sha case are
   skipped: a reviewer cites the reviewed sha, which is by design not on
   trunk. The slug, both sources surviving the retire until the disk sweep
   removes the worktree 24 h later (the window the check reads):
   - the lane's worktree branch, `<id>-<slug>`, from `git worktree list` of
     each repo in `DONE_CLAIM_REPO_DIRS`;
   - its retired row in `$SPOOL_ROOT/workdirs.tsv` (agent, branch), written
     by `agent-id-retire.sh`;
   - SPL-2838: a lane whose worktree is a detached HEAD (an R7 reviewer
     checks the reviewed sha out detached: m-744, alerts 1ae5165f and
     b987fe29) lists no branch, and its retired row has an empty branch.
     For such a lane only, the spawn's own local branch `refs/heads/<id>-...`
     of each repo is its slug.
   SPL-2916: ids are recycled, so only the id's LATEST slug counts (the
   rule before, "every slug found must mark it", let an old code lane of the
   same id turn the R7 reviewer m-120 of the other box into 3 alerts on 10-22: f6471a6c,
   6e992de7, d0a3f930). In order: the branches of the id's live worktrees
   (every one must mark it); else, its live worktree detached, its newest
   local `<id>-...` branch by tip commit date (a spawn branches off the
   trunk of its day); else its newest `workdirs.tsv` row by `finished_at`
   (an empty branch reads the newest local branch). A lane with no slug is
   judged as before. No list of ids is kept anywhere.

   SPL-2916: a result whose first non-blank line is an R7 review line,
   `review: <id>[@<box>] [<vendor>] PASS|FAIL ...` (the format
   `do_spl_review_line_check` reads), is also `seat`, whatever the slug: it
   names the reviewed branch sha, never a landing. A rotated reviewer seat
   carries the slug `<id>-rotate`, which marks nothing; on sat's 24 h dry run
   (10-22, empty ledger) this rule moved 9 results of m-766, m-767 and m-776
   from `landed` to `seat` (114 landed, 10 seat, 17 alerts before; 105, 19,
   17 after). An R7 line below a landing claim is no exception.
2. **Verdict `pending`** (no note, no ledger, judged again on the next run)
   when every missing sha is on a remote branch `origin/<id>-...`,
   `origin/review/<id>-...` or `origin/wip/<id>-...` (`git branch -r
   --contains`) of a lane still in this box's `registry.tsv`: a plan lane
   waiting for a go. Once that lane is retired the sha alerts as before. A
   lane of another box is not in this box's registry, so its branch does not
   hold a sha back. The lane map is not read: it exits 4 whenever a lane
   recorded no files.

   SPL-7639 (c-001 msg a8136956, 12-10): at 02:40Z one run turned all
   16 `pending` results into alerts at once, among them c-845's sha on
   `origin/review/r17-03`. `agent-id-retire.sh` rewrote `registry.tsv` in
   place (truncate, then write, under `registry.tsv.lock`) at 02:40:20Z and
   02:40:37Z, and the check read the file without the lock: it saw it empty,
   so every live lane read as retired. Now the check reads `registry.tsv`
   once per run, under a shared lock on `registry.tsv.lock`, and uses that
   copy for every registry question (the live ids, the lane's worktree, its
   spawn time, the topic lanes). A lock held longer than
   `DONE_CLAIM_REG_WAIT` (30) seconds stops the run: nothing is judged, no
   note is sent, no ledger row is written, and the next run judges again. A
   result judged once stays in the ledger, so a later rotation that
   re-registers the lane never judges it again.

### 1.2 A sha that is no object in any repository (SPL-2327)

A lane that rebased in its own tree reports its pre-rebase sha; that object
never reaches this box, so `git cherry` cannot match it (c-297's dry run,
msg 6be2504d: 7 of 26 would-alerts, e.g. c-298's b9a10361 landed as
41b89d255). When every missing sha of a result is no object in any repo
(`git cat-file -e`), the check looks for its landing by the issue key:

- **Verdict `rewritten`** (ledger, no note, counted apart in the OK line)
  when EXACTLY one trunk commit carries an `SPL-<n>` key of the result body
  in its subject (`SPL-9001` does not match `SPL-90011`), committed at or
  after the lane's spawn (`registry.tsv` column 5), else within the last
  48 h.
- Zero or several such commits: the note as before, the sha marked "not an
  object in any repository (a pre-rebase sha?)". A sha that IS an object
  but on no trunk (an unpushed commit) keeps "not in the repository".

Not covered (report only): a sha that exists here but whose work landed
under a rewritten patch (`git cherry` `+`, a different patch-id).

### 1.3 The lane's own repository (SPL-2930)

A lane that lands outside csi-spl alerted "not in the repository" (c-001
msgs 6e7246a7 + 0bf0a44f, 2026-10-22, on the second box: c-179's sha
a486355b0 was an ancestor of that repo's `origin/master`; c-189 lands in its
own customer repo). The check read only the tree holding it plus cnf
`env.box.landed_repos`.

A `landed_repos` row with `github: <owner>/<repo>` in place of `src_dir`
(SPL-4471: a live service runs from that clone, so no git command may run
there) has no clone to read: `do_spl_lane_issue` (end done), the **Live**
proof (`LIVE_REPO`) and this check read its sha on GitHub instead (`gh api`
commits and compare, "behind" or "identical" = on the trunk), from any box. A repo whose name must stay out of this tree is such a
row in the box-side `$SPOOL_ROOT/landed-repos.yaml` (`SPOOL_LANDED_REPOS_FILE`,
never in git, the cnf's `env.box.landed_repos` shape), read after the cnf.
Its GitHub-only rows count, and since SPL-10300 a row with a `src_dir` (a
clone on this box, for a git host that is not GitHub), read by this check as
a cnf clone on its trunk only; and only when the file is owned by root or
by the spool root's owner and is neither group- nor other-writable (the
spool root is group-writable for every agent); else one WARN and no rows. A
row of it never takes a name the cnf or the workspace box map already has
(one WARN, row dropped), so no lane can point a known repo at a fork.

That file's one writer is `cd csi-spl-orc && LANDED_REPO_NAME=<name>
LANDED_REPO_GITHUB=<owner>/<repo> LANDED_REPO_TRUNK=<trunk>
LANDED_REPO_BOX=<box> DRY_RUN=0 ./run -a do_spl_landed_repo_put` (SPL-5083; a
dry run unless `DRY_RUN=0`): it adds one GitHub-only row as the spool root's
owner, mode 0644, by a temp file and `mv`. A re-run is a no-op, and it refuses
a name a cnf or workspace map row has, the file's name with other values, and
a file the check above would not trust or `yq` cannot parse. All four values
are required, and it prints none of them.

The refusals of `spl_landed_repo` and the GitHub checks, and the reason and
issue text of `do_spl_lane_issue` (end done), call such a row `a workspace
repo`. The name still sits in the lane's own `lifetime/issue-end` file, and
the **Live** proof's missing-line repeats the `LIVE_REPO` its caller gave.

**GitHub-only rows in this check (SPL-5248).** c-865's sha
cd0d7dfc9 alerted "not an object in any repository" twice (c-001 notes
db70d60e and 2207c5fb, 2026-11-10, n=1), though `git ls-remote` named it
the trunk of a box-side GitHub-only repo: the box-local list (section 1.5)
named the box's clone, which is never fetched, so its `origin/master` was
4 days behind.

- A sha on no local trunk is read on GitHub, on the trunk of each
  GitHub-only row, by the same calls as `do_spl_lane_issue`
  (`spl_landed_repo_gh_trunk`, `spl_landed_repo_gh_commit`, the compare of
  `spl_landed_repo_gh_on`): on it, the sha is `landed`. A sha GitHub does
  not know still alerts as before.
- The clone of such a row is never read: a `done-claim-local-repos.txt` line
  or a path in the body whose basename is the row's name or repo name
  (`/opt/<org>/<repo>`) runs no git command (a WARN for the list line).
- gh failing (the repo, the commit lookup or the compare does not answer)
  makes every sha known nowhere else `unchecked`, "not checked (<repo> not
  read (gh failed))" in the row, never an alert; a box-side row is named
  `a workspace repo` there.
- A clone of the workspace box map or a box-side row is `a workspace repo` (`spl_landed_repo_shown`) wherever text leaves the check: the note's `on:` line, the rows, the WARNs and a lane's own repo (SPL-10019); its path stays in the check's own repos file.

**A sha GitHub knows off the trunk (SPL-6460).** c-114's sha 97172761de60
alerted "not an object in any repository" (c-001 alert 0d040018,
2026-11-25, n=1): `git ls-remote` named it the head of a `review/*` branch
of a repo the tree must not name, read on GitHub only. A GitHub-only row
for it belongs in the box-side file above (SPL-5083), never in the cnf.

- A sha GitHub knows but that is not on the row's trunk (compare "ahead"
  or "diverged") alerts with its repo named: "sha <sha> in <name> on GitHub
  (<owner>/<repo>), on review/<branch>, not on <trunk>"; for a box-side row
  "in a workspace repo on GitHub". The branch is the first `review/*`
  branch whose head is that commit (`commits/<sha>/branches-where-head`);
  with none, the ", on ..." part is left out.
- It is never "not an object in any repository", which stays for a sha no
  repo and no GitHub-only row knows.

- The repos read for a result also include the sender lane's OWN repo:
  its worktree from `registry.tsv` (column 4), else its newest
  `workdirs.tsv` worktree row that still exists, then
  `git rev-parse --git-common-dir`. A repo already read (same common dir,
  e.g. a csi-spl worktree) is not read twice. No cnf list to keep, and no
  repo name in this tree.
- Its fetch runs with no terminal prompt and a 60 s limit. When it fails (an
  https origin with no credential), the sha is judged on that repo's last
  fetched trunk: the printed row gets a fifth column "own repo <dir> not
  fetched, judged on its last fetched origin/master", and an alert note a
  line saying so. The sha is an object there, so it is never "not an
  object in any repository".
- A lane whose worktree is gone (swept after 24 h) is judged as before.

### 1.4 A sha on a review branch (SPL-3673)

Three false alarms of one class on SPL-3481 (alarms 166d17f7, c4933166,
bb60fd55): c-271's results 68039e73 ("on a review branch, not on master",
9286598f6), 0195b188 (a80eb4de5) and 8dd71e81 (8cf3fef52) read "not in the
repository", while `git branch -r --contains 8cf3fef52` ->
`origin/review/grok-dispatch-grade`. The lane was no longer in the registry,
so the `pending` rule of section 1.1 did not hold them.

- A sha on no trunk that `git branch -r --contains` finds on an
  `origin/review/*` branch is reported as "on review branch <name>, not on
  master" (the repo's trunk name), in the printed row and in a note, never
  as "not in the repository".
- **Verdict `review`** (ledger, no note, counted apart in the OK line) when
  every such sha of the result is on one AND the body says it is not landed:
  "not (yet) on|in master|main|trunk", "not (yet) landed", "unlanded" or
  "on a|the review branch". A bare "review" is not one: a "review request"
  names no state, and still alerts once its lane is retired.
- A result that claims the review-branch sha landed alerts, with that
  wording. A sha on no branch at all alerts exactly as before.
- SPL-7639 round 2 (c-001@sat notes 12d48a86, d6b09602 on c-845's results
  1852e275 and 87d5fe92, 12-18; c-845 was retired at 02:26Z, the notes came
  at 02:30Z):
  - A result whose first line starts with the word `READY` is a review
    request, and its head is by definition not on the trunk: it counts as a
    body that says "not landed", so a READY whose shas are all on
    `origin/review/*` is verdict `review`, also after its lane retired. A
    READY whose head is on no branch still alerts.
  - c-845's LANDED named its landed sha 04156a4da0 and its pre-rebase
    review head 805faae2b0, and noted on the review head. Round 2 cleared
    any result that names one trunk sha; its R7 (a-336@sat FAIL 82a6518a,
    W1) showed that hides a real missed land ("rebased onto <trunk sha>,
    landed <unlanded sha>"), the m-595 shape section 1 item 2 rejected the
    any-sha rule for. Round 3 keeps only the narrow rule below.
  - **The one rule** (SPL-7639 round 3): a sha on no trunk is dropped from
    the judged set only when it is the pre-rebase head of a trunk sha the
    same result names, proven either way:
    - git: it is on an `origin/review/*` branch, and a trunk sha of the
      result has its stable patch-id, or its subject and the same changed
      paths. c-845's pair has the second shape: `git log -1 --format=%s`
      equal, `git diff-tree --name-only -r` the same 5 paths, `git show
      <sha> | git patch-id --stable` -> 58374e651c1e for 805faae2b0 and
      a80384997985 for 04156a4da0 (a rebase changed a hunk's context), so
      `git cherry` does not match it;
    - the body marks it `<old> -> <trunk sha>` (`<old>-><trunk sha>`).

    A body with a claim line (`landed:`, `trunk sha:` or `sha:`) keeps its
    rule: every sha on it must be on a trunk, none is dropped. Every other
    sha on no trunk still alerts, a trunk sha quoted beside it or not: a
    `job <trunk sha>, old <sha>`, a head of another change on a review
    branch, a sha on no branch.

### 1.5 Box-local clones and patch-ids (SPL-4085)

- **Box-local clones.** A clone that no list names was never read (alert
  9c8aa4c2, n=1: a lane on a csi-spl worktree committed, by its brief, on a
  work branch of a box-local customer clone marked
  `spool.landedOnAnyBranch`). The box-local file
  `$SPOOL_ROOT/done-claim-local-repos.txt` (`DONE_CLAIM_LOCAL_REPOS`), one
  absolute path per line, `#` a comment, lists such clones; a listed clone
  is read for every message when it sets `spool.landedOnAnyBranch` or
  `spool.localTrunk`, else it is skipped with a WARN. It is read as it is,
  never fetched. A line naming the clone of a GitHub-only landed repo is
  skipped with a WARN and no git command: that repo is read on GitHub
  (section 1.3, SPL-5248). Notes, WARNs and rows print the path as the line
  gives it, never the one a link resolves to (SPL-10019): list a clone whose
  path must not be shown through a link with a neutral name. The list lives on the box, never in git: this repo names no
  customer repo or path. Neither the lane's brief nor its workdir names the
  clone, so neither could be the source.
- **Unfetched clones (SPL-7009).** A sha that is no object in any repo,
  while a listed clone or a clone the body names was read (unfetched by
  design), is `unchecked`, "not checked (<clone> cannot be fetched here)":
  no note, no ledger. The lane may have landed it on that clone's remote,
  which this box cannot fetch (notes 4bfec276, 61e3fb77, n=2 on 2026-12-01:
  a seat's shas, all commits on its remote's master). A sha that is an
  object somewhere keeps its verdict; with no such clone it alerts as before.
- **Patch-ids** (c-002 msg 60b5dc28, n=3 on 2026-10-28: c-441, c-522,
  c-533). A hex token that is no object in any repo is no sha when it
  stands after a `patch-id` / `patch-ids` label on its line, or in a
  markdown table column headed `patch-id`. Those tokens had kept two live
  lanes' review requests from being `pending` (section 1.1).
- **Amended shas.** A sha on no branch whose `git patch-id --stable` equals
  that of a parked or review-branch sha of the same message (the sha before
  an amend of the message only) goes with it: `pending`, or on the review
  branch "(same patch as <sha>)".

### 1.6 Jobs that commit nothing, and the question to the lane (SPL-9988)

467 of 523 notes to the dispatch holder in 48 h only said "names no sha"
(owner HUM-10, t1 75e345ae), also for jobs that commit nothing. With
the switch on, a result that would become a note is first judged by the brief
of the lane that sent it: `lifetime/brief.md` of the generation of that id
which was running at the message's time (`registry.tsv` column 5, else
`$SPOOL_ROOT/.retired/<id>.<spawned-utc>`), since ids are reused.

| the result | verdict | who hears of it |
|---|---|---|
| a review seat's brief (`spl_is_review_seat`), sha or not | `no-code` | nobody, one ledger line |
| no sha, first word a review verdict (`PASS`, `FAIL`, `review: ... PASS`) | `no-code` | nobody, one ledger line |
| no sha, a `Kind:` outside cnf `env.box.brief_contract.kinds` | `no-code` | nobody, one ledger line |
| no sha, a coding `Kind:`, the lane is still registered | `asked` | the lane, one note on its own task |
| the same on the next run, answered | `answered` | nobody, one ledger line |
| the same on the next run, not answered | `alert` | the holder |
| no sha, a coding lane that left, or a `BLOCKED` result | `alert` | the holder at once |
| no brief, or no known `Kind:` | `alert` | the holder, and one WARN names the lane or file |
| a sha on no trunk, any other lane | as sections 1 to 1.5 | the holder |

- **An answer** is a `result` of the lane on the same task, sent after the
  question, that names a sha or has a line starting `no commit` (`no commit:
  <why>`). Its sha is judged like any other.
- The question is recorded in `asked.tsv` (beside `seen.tsv`) before it is
  sent, so a lane is asked once per task; when the send fails, the holder gets
  the note on the next run. A second result on the task in the same run shares
  the question.
- The brief's `Class:` line decides nothing: every class has coding lanes.
- **The cost:** a `secret`, `specs_and_docs` or `orchestration` lane that
  committed something and names no sha is `no-code`. One that names a sha which
  is on no trunk is still a note.
- **The switch**, off by default: `SPOOL_DONE_CLAIM_QUIET=on` in the box's
  `box.env`, else cnf `env.box.done_claim_quiet.enabled` for every box. `off`
  in `box.env` beats the cnf. A value that is neither, or a cnf that cannot be
  read, is one WARN and every note goes to the holder as before.

Measured 2026-12-29 on one box, 48 h, dry run, empty ledger, n=1: 23 results
with no sha would have alerted; 21 came from `secret` (5) and
`orchestration` (16) lanes, 2 from coding lanes.

## 2. Standing

The box cron `done-claim-check`, every 5 min (row in
`csi-spl-orc/cnf/box-crons/box-crons.manifest`, script
`csi-spl-orc/src/bash/scripts/done-claim-check-cron.sh`), installed with
`./run -a do_install_box_crons`.

## 3. Tests

`csi-spl-orc/src/bash/tests/spl-done-claim-check.tst.sh`: m-595's shape (no
sha) alerts after 15 min and not before; a landed full sha and a 9-hex short
sha do not, nor a rebased sha whose patch is on the trunk; a sha of a second repo is checked in that repo; an unpushed sha
alerts; one note per message; a failed send is retried; a missing clone
refuses. SPL-2313: a reviewer slug from a live worktree and a seat and a
plan slug from retired `workdirs.tsv` rows are `seat`, with a sha or none; a
code slug and no slug alert; a sha on a live lane's `review/` branch is
`pending` and alerts once the lane leaves the registry; a gone lane's `wip/`
sha alerts. SPL-2838: a detached-HEAD reviewer, live or retired with an
empty branch, is `seat` by its spawn branch; a detached code lane and a
detached one with no branch alert. SPL-2916: a recycled id is judged by its
latest slug (a live reviewer worktree, on a branch or detached, or the newest
retired reviewer row beats an older code slug), a first-line R7 review line
is `seat` from a lane with no slug, and a newest code slug still alerts. SPL-2327: a no-object sha is `rewritten` with one trunk commit
of its key after the spawn, alerts with none, with two, with one older than
48 h or older than the lane's spawn. SPL-2332: md5 tokens are no shas.
SPL-2953: run-on-box request ids (`gr-cmd-<hex>`, `.zip`, a labelled one) beside
a landed sha are no shas: landed.
SPL-6934: c-752's three run-on-box bodies (`box job <id> exit 0`, `VERIFIED (job
<id>)`, a bare `<id>-><id>` resend list) name no sha; a pre-rebase sha beside a
`job <commit>` or a rebase's `<old>-><new>` is still read (since SPL-7639
round 3 `<old>-><trunk sha>` is landed, the one beside `job <commit>` still
alerts); a
commit after `job` is still read; `job` in prose (`did the job, <sha>`)
arms nothing (red on the code before: the command ids
alerted "not an object in any repository").
SPL-2338: a landed sha on the sha line plus a quoted unknown sha on another
line is landed; an unlanded sha on the sha line alerts though a landed sha
is quoted elsewhere; `sha: none` and a body with no sha line read every sha.
SPL-2930: a sha on the trunk of the lane's own repo (a clone of a repo that is
neither csi-spl nor in `landed_repos`) alerts with the worktree unknown (red
control) and is landed once `registry.tsv` names it; a retired lane's repo
whose fetch fails is judged on its last fetched trunk (pushed sha landed,
unpushed sha one "not in the repository" note, never "not an object").
SPL-3673: a retired lane's sha on `origin/review/grok-dispatch-grade` with
"not on master" or "not landed" is `review`, no note (red on the code before:
both would alert); the same sha claimed landed alerts "on review branch
origin/review/grok-dispatch-grade, not on master"; a sha on no branch with
"not on master" alerts "not in the repository".
SPL-5248: a sha on the GitHub trunk of a GitHub-only box-side row (stubbed
`gh`, compare "behind") is `landed`, also with the clone's path in the body,
while that clone, listed in `done-claim-local-repos.txt` and never fetched,
lacks it; an unknown sha still alerts; a PATH-stubbed `git` logs 0 calls in
that clone; gh failing makes them `unchecked` with the reason, never an
alert (red on the code before: all three would alert, 32 git calls in the
clone).
SPL-6460: with a GitHub-only row (stubbed `gh`), a sha on its trunk is
`landed`; a sha only on a `review/*` head ("ahead") alerts "in <name> on
GitHub (<owner>/<repo>), on review/<branch>, not on master", and for a
box-side row "in a workspace repo on GitHub" with no repo name; a sha in no
repo still alerts "not an object in any repository" (red on the code
before: the review-head sha alerted "not an object in any repository").
SPL-7639 (case 31): a live lane re-registered by a rotation after its result,
and a live lane's sha on `review/<topic>` with no id, are `pending`;
`registry.tsv` truncated while a test holds its lock (the 02:40Z shape)
judges nothing, with no note and no ledger row (red on the code before: all
four results alerted, the two live lanes' too); after a real run a rotation
re-registers the lanes and the judged results are not judged again; a sha on
no branch and a finished lane's review sha still alert.
SPL-7639 round 2 (case 32): a retired lane's READY naming its review-branch
head is `review`, its LANDED naming its trunk sha and its pre-rebase review
head (a rebase that changed the patch) is `landed`, neither notes; a LANDED
whose only sha is on no trunk and a READY whose head is on no branch still
note (red on the code before: r32 and l32 alerted).
SPL-7639 round 3 (case 32, and cases 9, 23 and 29 back to their strict
verdicts): the fixture's review head and its landed rebase share subject and
paths, not the patch-id (`git cherry` no match), as c-845's pair did; a
trunk sha beside a sha on no branch in prose (w1a) or on a sha line (w1b),
beside another change's review head (w1c), and a sha line with a pre-rebase
head (w1d) all note (red on round 2's code: all four were landed).
SPL-9988 (case 33): a docs lane, a `PASS`, a review seat naming the sha it
judged and an id's older mail job are `no-code`, with no note; a live coding
lane is asked once on its own task and the holder is not told; the next run
closes an answered question and tells the holder of a silent one; a sha on no
trunk, no brief, no known `Kind:`, a blocker and a lane that left reach the
holder; switched off, every one does (red on the code before: 33a, 33b, 33c
and 33e).
