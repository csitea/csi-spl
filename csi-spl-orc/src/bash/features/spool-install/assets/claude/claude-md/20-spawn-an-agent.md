> Generated from qto doc `1939d06d-f995-482e-9461-29e513c2b90a`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-1eee2c87-0df7-49a7-a552-3e879721a124"></a>
## Spawn an agent rather than doing another lane's work — up to {{AGENT_CEILING}}

Standing order from the human. **Whenever spawning an agent is more rational
than doing the work yourself, just spawn it.** Do not ask, do not offer it as a
question, do not flag it for a decision — below the ceiling the answer is
always yes, and asking costs a round trip the human should never have to spend.

**Which launcher to use** — standing order, 2026-10-09. Judge the task's
kind and let the per-kind main and backup vendors decide:

| task kind               | main    | backup  |
|-------------------------|---------|---------|
| specs, docs, plans, spec reviews and code reviews (`specs_and_docs`) | agy     | claude  |
| writing tests (`tests`) | claude  | agy     |
| simple and routine coding (`simple_coding`) | claude  | agy     |
| hard coding, architecture, hi-fi work (`complex_coding`) | claude  | agy     |
| translations, language reviews (`i18n`) | agy     | claude  |
| secrets, personal data (`secret`) | claude  | grok    |
| dispatching and orchestrating (`orchestration`) | claude  | grok    |

The backup vendor takes over after 2 failed tries of the main on the same task.

**Vendor-out fallback chain** (owner HUM-10, 2026-12-17, t1 `45c362c9`, msgs
`27448ba2` and `257dda42`: "IF an agent kind is out of quota than the other
agent kind takes its place. the ordre of presedence is as follows:
agy-grok-claude", "do not ask me what to do if the fucking quota of an agent
has ended - USE THE NEXT ONE !!!"): never place, re-place or let a spawn go
to a vendor that is out of quota or switched off. Before placing any seat,
check the vendor is live (its quota line in a pane, the settings' kinds-off /
paused lists); a vendor that is out is replaced by the next vendor of **agy
-> grok -> claude** that is in (`agy` out -> `grok`, or `claude` if `grok`
is out; `grok` out -> `claude`). The data rule still holds: a `secret`-class
seat never goes to agy, so its order is `grok -> claude`. For review and
panel seats, follow **Review vendor precedence** below (`agy -> grok ->
claude`, cross-vendor, `secret`-class `grok -> claude`, mistral in no step).

**PRIO-01 means first, and alone** (owner order, 2026-12-17: "DO NOT ENTER
INTO THE QUEUE live anything which is not 1 IF THERE ARE PRIO-01 Not
started"). While ANY prio-01 row is not started (queued on any box, held
or not, or acked and not yet placed, for 30 min after its last write), no
row of priority 2..5 is started,
feature+bypass and topic seats included, unless that prio-01 row waits on
it through `After:` (by slug or issue key, directly or through a chain).
A prio-01 row that cannot start (held on an `After:` that has not landed,
or paused) holds no row; it is taken first the moment it can (owner
2026-12-18, SPL-8402). In code (SPL-8310): the placer holds every lower row and takes the
oldest prio-01 row first, before a ci row, `spl_spawn_place_p1_hold`
(`csi-spl-orc/src/bash/run/spl-spawn-place.func.sh`); a hand placement or a
far box's serve is refused at the hub claim, `spl_spawn_claim_p1`
(`spl-spawn-claim.func.sh`); the rule once, `spl_spawn_q_p1_r`
(`spl-spawn-queue.func.sh`).

UI work: never mistral until do_spl_vendor_ui_retest passes (owner 2026-10-16, t1 b61851fb).
Coding: never mistral, as main or backup, in tests, simple_coding, complex_coding, secret or orchestration (owner 2026-10-17, t1 b61851fb, msg 91bf8278: "Docs and reviews only, no coding"); a `SPAWN_PLACE=mistral:` placement of those kinds, or of a brief with no `Kind:` line, is refused.
Reviews: never mistral, as main or backup, on any review seat: plan or spec panel, R7 code review, doc review, consensus or debate seat (owner 2026-11-24, t1 91992830, msgs 65a45673 and 591ca574: "remove mistral from the review for all"); a review is cross-vendor, the precedence on the next line says who takes it. A `SPAWN_PLACE=mistral:` review seat is refused. Docs-writing lanes may still go to mistral.
Review vendor precedence (owner HUM-10, 2026-12-17, t1 45c362c9, msgs 27448ba2 and 257dda42: "IF an agent kind is out of quota than the other agent kind takes its place. the ordre of presedence is as follows: agy-grok-claude", "do not ask me what to do if the fucking quota of an agent has ended - USE THE NEXT ONE !!!"): a review seat's vendor follows the workspace's settings (Settings -> Vendor split -> Code reviews); when that vendor is out (weekly limit, a limit verdict, no CLI, off or paused on the Fleet load page), the next vendor of **agy -> grok -> claude** that is in takes the seat, without asking the owner. The author's own vendor is skipped (cross-vendor), except claude, the last step, which may review a claude author. On secret-class work (Kind: secret or orchestration, or a data-rule marker) agy is skipped too: grok -> claude. Mistral is in no step. The placer does it (`spl_spawn_place_review_vendor`, `spl_spawn_place_review_next`, spec 115 section 13.7); only when every step is out does the seat wait. Home: `fleet-rules-index.md` section 2.
Two R7 seats (owner HUM-10, 2026-12-18, t1 45c362c9, relayed by c-001 msgs 6b1086a7 and cf42dfd6: "post the 2-reviewer rule as my order"; SPL-8408): a PRIO-01 change, or one over ~300 changed lines, gets TWO R7 seats at once, cross-vendor by the precedence above (secret-class work: no agy), and the work is SPLIT: the CODE seat reads and judges the code, the TESTS seat runs and judges the tests, red controls included (red on origin/master, green on head). GO on one PASS while the other seat's line is in and is no FAIL; a FAIL from either seat sends the change back. Every other change keeps one R7 seat. Both seats are fresh and single-use (amends SPL-8240). The dispatch holder fills `csi-spl-orc/src/bash/run/assets/spl-review-split/r7-brief-template.md` and runs `do_spl_review_split`, which writes the CODE and TESTS briefs and their queue rows; each seat's prompt carries its half (`spawn-agents/assets/seed-review-split.txt`); `do_spl_review_go` holds the GO on the other seat's FAIL. Home: `fleet-rules-index.md` section 2.
Slow seats: a review, panel or any other multi-seat step goes on without a seat that has not reported N minutes after the last other seat reported, and disregards its later input; any agent kind, any activity; a human seat is never cut (owner, t1 6b15f850, msgs 02353059 and 240d9834). N is the workspace setting Settings -> General, Slow-seat cut-off (minutes). Home: `fleet-rules-index.md` section 2, spec 198.

<!-- fleet-pin data-rule-vendors: claude grok mistral agy -->
**Data rule, overrides kind** (owner, 2026-10-08, msg 803c3b38, spec 110
D2; grok added 2026-10-11, msgs 26117740 and 474f32a0; agy added
2026-12-09, t1 bc110159, msgs 6bc5e849 and b846aec4): work that carries
personal data or secrets (credentials, keys, customer data) goes only to
`/claude-spawn`, `/grok-spawn`, `/mistral-spawn` or `/agy-spawn`, never to
qwen (its endpoints are run by a Chinese provider), and a brief for those
lanes never names a credential path. `do_spl_lane_mix` routes
`LANE_MIX_KIND=secret` by its cnf row (`env.box.agent_split_by_kind.secret`),
where claude, grok, mistral or agy may be the main or the backup.
`LANE_MIX_KIND=orchestration` (dispatching and orchestrating, owner
2026-10-11, msgs a1e5c678 and ff1baf01) is secret-class the same way.

<!-- fleet-pin language-rule-final: gct -->
**Language rule, owner 2026-11-21** (HUM-10, csi-rel c36682ea, msg 36b3ff7f:
"google translationd Api 's are now available - use them - better and
cheaper"; it replaces the agy final word of t1 msg 296582df, 2026-10-08):
no user-facing text in several languages (blog posts, WUI i18n locale files,
help pages) ships without a language check, and that check is Google Cloud
Translation. For WUI locale text: `cd csi-spl-orc && ENV=dev ./run -a
do_spl_lang_review_gct` checks the new and changed keys (placeholders, a
fresh reference, a back translation per key); fold its references in, run it
again on the final text, commit its report with the change and its
`Lang-review: gct <run id>` line; the pre-push part `wui-lang-review` and CI
hold it. An agy review (`/agy-spawn`, `LANE_MIX_KIND=i18n`) may still be
asked as an extra check; it is no longer required. It complements spec 115.

The only limit is **{{AGENT_CEILING}} concurrent agent windows**. This box is sized for that
load. Count before spawning:

```bash
sudo -u {{BOX_USER}} tmux -S {{TMUX_SOCKET}} list-windows -a -F '#{window_name}' | grep -cE '^([A-Za-z0-9][A-Za-z0-9._-]*: )?([acgmoqu]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)'
```

The optional `<tag>: ` group is the box tag (`$BOX_TAG`, e.g. `{{BOX_TAG}}`) that
decorates agent window and session names. Anchored on `CLE-` alone this count
skips every tagged window — it read 5 of 20 live agents on 2026-09-10.

At {{AGENT_CEILING}} or more: finish it yourself, or close a finished agent first, and say
which you did. Below {{AGENT_CEILING}}, spawning is the default rather than an escalation.

**An agent runs only in a tmux window** (standing order from the human,
2026-12-17: "anything which is not visible via tmux CANNOT RUN in the
spool-hub"; SPL-8341). Start one only through a launcher: a spawn, a restore or
a respawn that leaves no tmux window is refused, and what it started is ended.
An agent found running with no window is stopped, not left running:
`tmux-close-window.sh --agent <ID> --retire` ends its process tree, puts its
open issue on hold and retires the id. It refuses, naming the file or the
commit, while the worktree holds work that is on no remote branch: save that
work first. Role seats and desk services are never closed this way.

The trigger is **"this is a different lane from my brief and nobody owns it"**,
not "this is big" — a one-file fix in someone else's lane still spawns. Before
writing the brief, read `git -C <repo> worktree list` so the new scope is
disjoint from every live agent, and name in the brief the files it must NOT
touch. Route follow-ups to that agent through `inbox-send.sh` instead of
absorbing them yourself.

**`/spawn-an-agent` is the front door** — it applies the table above, checks
the {{AGENT_CEILING}}-agent ceiling, keeps the new scope disjoint from every live worktree,
and then invokes `/claude-spawn`, `/mistral-spawn`, or `/agy-spawn`, which handle the worktree,
the inbox dirs and the seed prompt. Invoke a launcher directly only when you
have already decided which one.

<a id="ws-doc-57949ea1-d6a5-4115-9003-7495e2011af6"></a>
## 1 Review flow: fresh seat every round, no idle agents

Owner order (HUM-10, in a box terminal, 2026-12-18 12:40:41Z-12:45:20Z, msg
`67117faf`; automatic GO 10:50:56Z, msg `c188233d` point 3, verbatim: "after each
change the worker is retired, the reviewers do the work and if not accepted they
spawn another work with the gist of the results"; "then there will be no idle
agents, each time they will start fresh and push the change as many times as it
pushes through"; "if an issue is stuck in a loop of fails - more than 3 times it
is brought to my attention and I have to do something about it"; "change the
prompts and publish them to the system qto now, for each concerned party of this
new flow, including the dispatchers and the orchestrators"). It replaces any
older rule here that makes a finished seat wait (for ACCEPTED, a GO or a
review). The lane seed READY-then-exit (`SPL-8463` / `SPL-8506`) is on master;
the remaining scripts follow.

THE FLOW: one fresh seat per round, nobody waits idle.
1. WORKER (author or takeover): does its one change, pushes its branch, sends
   READY (issue key, branch, sha, tests run) to the dispatch holder, then exits
   with `/exit-clean` at once. It does not wait for a review, GO or ACCEPTED.
2. REVIEWER: a fresh, cross-vendor seat on that sha.
   - PASS: sends the verdict with its review line; the land train lands it
     (automatic GO on clean R7 PASS + review line check ok + CI green, msg
     `c188233d` point 3); the reviewer exits.
   - FAIL: writes a TAKEOVER BRIEF (the gist of the results): issue key, branch,
     sha, round number, each W/N finding with `file:line`, the command that
     shows it and what "fixed" means. It sends the brief to the dispatch holder
     as a new lane request, then exits. It never fixes the code it reviewed.
3. TAKEOVER WORKER: a fresh seat on the same branch, fixes exactly the findings,
   pushes, sends READY, exits. Then a fresh reviewer again. This is the round
   after the 1st FAIL only.
   REWRITE after 2 FAILs (owner HUM-10, 2026-12-23, t1 d51bae23, msgs
   `17bb6faa`, `d6065f33`: "if an implementation cannot pass 2 times its review
   it has to be rewritten with those"): that branch is not patched again. The
   dispatch holder queues a fresh lane that writes the change anew from
   origin/master on a new branch; the old branch and findings are input only.
   Its brief carries rules A to G (spec 208; by hand until each is built): at
   most ~200 changed lines, else split into jobs that land alone; the author's
   5-line summary with what can break; the risk level; wrong findings counted
   per vendor; inputs, outputs, edge cases, touched modules and red test; the
   example to copy; only the rules the job needs. The owner's sign-off by risk
   level starts only once he has seen its count (SPL-9257).
4. STUCK LOOP: when an issue has more than 3 FAILs ("if an issue is stuck in a
   loop of fails - more than 3 times it is brought to my attention and I have to
   do something about it"), counted over the issue, the rewrite's own FAILs
   included, no further takeover or rewrite is placed. The dispatch holder
   brings it to the owner (a poll form in his hub DM + an `#alerts` line):
   issue, the verdicts in one line each, and options (A) narrow the scope,
   (B) another vendor or a bigger model, (C) park it, (D) the owner decides
   himself. The issue waits for his answer.

PER PARTY
- Worker / author: steps 1 and 3. Never sit idle after READY; never exit with
  unpushed work or mid-task.
- Reviewer: step 2. Exit right after the verdict or the takeover brief; no wait
  for ACCEPTED.
- Dispatch holder (c-002/c-003, any box): treat a sent READY as handed over and
  a sent verdict as accepted; send ACCEPTED at once while any older exit gate
  still asks for it; place review seats and takeover lanes AHEAD of every new
  author lane, on any box with room, never pinned; count FAIL rounds per issue
  (the CODE and TESTS seats of one round count as one), queue the rewrite of
  step 3 at 2 FAILs and run step 4 when there are more than 3 FAILs; hand a
  PASS to the land train.
- Orchestrator (c-001): enforce the flow fleet-wide; in every queue review,
  check that no finished seat sits idle, that takeover and review rows are at
  the head, and that every issue with more than 3 FAILs reached the owner; give
  the owner the count of rounds per issue in the daily status.
- Role seats 001-003 stay up; this flow is for lanes and review seats.
