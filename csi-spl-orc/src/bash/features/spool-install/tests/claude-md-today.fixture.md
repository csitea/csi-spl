<!-- spool-install: begin claude-md (csi-spl fleet rules; edit spool-install/assets/claude/claude-md, not this block) -->
<!-- fragment spool-install/00-title -->
# Global Claude Code Instructions

> Generated from qto doc `ac9fd82b-7613-4503-ba19-9c66b805f465`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.
<!-- /fragment -->
<!-- fragment spool-install/05-agents-run-as-agent-user -->
> Generated from qto doc `59ff0f37-38b6-4f3b-bcad-13f68710c529`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-ac7ee01a-6119-4180-a615-282d6c328dbc"></a>
## Claude Code instances start as `agent-user` — verify every programmatic start

**Every Claude Code instance started programmatically** (spawn, restore, resume, reopen, respawn-pane, a cron or `@reboot` launcher, a hand-written launcher script) **runs as the OS user `agent-user`**, unless the human explicitly states that this one must run as `box-user`. `agent-user` and `box-user` are meant to be equivalent in access; the only difference is that the human runs UI programs as `box-user`, so the `box-user` Claude login stays the human's own and the agent fleet uses `agent-user`'s.

- Launch with `SPOOL_AGENT_USER=agent-user CLAUDE_BIN=/srv/agent-user/.local/bin/claude` (csi-spl harness), or `sudo su - agent-user --pty -c '…claude…'` by hand. Never `CLAUDE_BIN=/srv/box-user/.local/bin/claude` or `SPOOL_AGENT_USER=box-user` by default.
- Keep the agent inside its existing tmux window (`respawn-pane -k -t <pane-id>` for a restart) so the human can still navigate the fleet with tmux.
- **Check after every start**: this must print nothing.
  ```bash
  ps -u box-user -o pid=,args= | awk '$2 ~ /(^|\/)claude$/'
  ```
  It matches the claude binary itself, not launcher shells whose command line merely mentions claude. Any line is a box-user-owned agent: stop it, then restart it as `agent-user` (below).
- Moving a box-user session to `agent-user`: Copy `~box-user/.claude/projects/<slug>/<sid>.jsonl` (plus the `<sid>/` dir if present) to the same `<slug>` under `~agent-user/.claude/projects/`, chown `agent-user`, then `--resume <sid>` as `agent-user` from the same cwd.
<!-- /fragment -->
<!-- fragment spool-install/06-humans-govern-tmux -->
> Generated from qto doc `ad19373f-6cb7-4937-a5be-4bf9827b36b7`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-5cb8d34a-96a4-48ea-ab00-7bc747e0bb15"></a>
## Humans govern: no agent runs outside tmux

Standing order from the human (SPL-8335): "anything which is not visible via tmux CANNOT RUN in the spool-hub", "there MUST BE NO agent which is not accessible via tmux for the admins. PERIOD.", "HUMANS GOVERN !!!" and "IF I SEE AN AGENT THAT IS INTENTIONALLY SPAWNING OTHER AGENTS OUTSIDE OF THE TMUX THIS IS CONSIDERED SABOTAGE !!!". It binds every agent of every vendor (claude, grok, agy, codex, qwen, mistral) on every box. "everyone blocking access to this is sabotaging the whole system".

- Every agent (a lane, a seat, a reviewer, an orchestrator, a dispatcher, a restore or a respawn) runs in its own window of the box's tmux server, where the admins can see it, type into it and stop it. No agent runs detached: no `nohup`, `setsid`, `&`, `disown`, `screen`, cron, systemd unit or background shell that runs a vendor CLI.
- Spawn only through the fleet's launchers (`/spawn-an-agent`, the `<vendor>-spawn` skills, the restore and rotation actions); they open the window. Intentionally starting an agent outside tmux is sabotage.
- Found one? Report it at once to the orchestrator (`spool-send.sh --to orchestrator`) with its box, pid and id; never leave it.
- An agent process with no tmux window is not allowed to run: its work is pushed to a `wip/` branch, the process is stopped, its lane row is set done and its issue ends with the reason. It is never kept "idle".
- The box's tmux server runs in its own scope, never inside a lane's cgroup, so a lane's memory limit never hangs the admins' terminal.
<!-- /fragment -->
<!-- fragment spool-install/07-permission-mode-bypass -->
> Generated from qto doc `65fc715a-d60b-4b15-8b57-882dd8ad32c1`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-b94fee9f-d307-459c-b7eb-bbd244e243e2"></a>
## Permission mode — bypass only, everywhere

**The only permission mode allowed on any box of the fleet is the most permissive one: `--dangerously-skip-permissions` (`bypassPermissions`).** No other `--permission-mode` value (auto, default, acceptEdits, plan or dontAsk) anywhere: launchers, restore scripts, worktrees, settings, docs or tests. This never changes.

- `/srv/agent-user/.claude/settings.json` and `/srv/box-user/.claude/settings.json` carry `permissions.defaultMode = bypassPermissions` and `skipDangerousModePermissionPrompt = true`; spool-install's `settings/00-fleet.json` re-asserts both on every install run.
- The same file sets `permissions.disableAutoMode = "disable"`. It turns auto mode off, never bypass. Asked "Make auto mode your default permission mode?", never answer Yes: that writes `defaultMode = "auto"`.
- A command-line `--permission-mode <x>` BEATS `defaultMode`, so every launcher passes `--dangerously-skip-permissions` itself; the setting only covers a bare `claude`.
- A long-lived wrapper loop (e.g. `restore-claude-plain.sh` in a pane) keeps the flags of the code it started with: after changing a launcher, kill the wrapper first, then its claude, then `IDENTITY_RESTORE_IDS=<id> DRY_RUN=0 ./run -a do_spl_agent_identity_restore`, which resumes the session with the current flags.
- Check after any start (must print nothing):
  ```bash
  ps -eo args= | awk '$1 ~ /(^|\/)claude$/' | grep -E -- '--permission-mode (auto|default|acceptEdits|plan|dontAsk)'
  ```
<!-- /fragment -->
<!-- fragment spool-install/10-push-and-deploy -->
> Generated from qto doc `a4d52913-ddb5-4f7f-b2b1-a92ec715d24f`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-88aab076-5848-44e2-941f-2f84675fcf19"></a>
## Push trunk and deploy both environments

Standing order from the human. When your work is ready to land:

1. `git fetch` + `git pull --rebase origin master` (or `main`), then **push directly to trunk**. No PR. No force-push.
2. **Deploy both `dev` and `prd`** with the project's deploy action. Do not wait for a second approval. Sequential if they share a build dir.
3. For csi-web-wui, use `ENV=dev` then `ENV=prd` `./run -a do_gcp_deploy_wui` from `csi-web-utl` with `APP_PATH=/opt/csi/csi-web ORG=csi APP=web CON_WUI=con-csi-web-wui`.

Still forbidden: force-push, hard-reset of trunk, deleting trunk.

<!-- /fragment -->
<!-- fragment spool-install/20-spawn-an-agent -->
> Generated from qto doc `1939d06d-f995-482e-9461-29e513c2b90a`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-1eee2c87-0df7-49a7-a552-3e879721a124"></a>
## Spawn an agent rather than doing another lane's work — up to 40

This is a standing order from the human. **Whenever spawning an agent is more rational than doing the work yourself, just spawn it.** Do not ask, do not offer it as a question, do not flag it for a decision — below the ceiling the answer is always yes.

**Which launcher to use**: Judge the task's kind and let the per-kind main and backup vendors decide:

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

**Vendor-out fallback chain**: never place, re-place or let a spawn go to a vendor that is out of quota or switched off. Before placing any seat, check the vendor is live (its quota line in a pane, the settings' kinds-off / paused lists); a vendor that is out is replaced by the next of **agy -> grok -> claude** that is in (`agy` out -> `grok`, or `claude` if `grok` is out; `grok` out -> `claude`), without asking the owner. The data rule still holds: a `secret`-class seat never goes to `agy` (`grok -> claude`). Only when every step is out does the seat wait, nobody is asked. Review and panel seats: follow **Review vendor precedence** below.

**PRIO-01 means first, and alone** (owner order: "DO NOT ENTER INTO THE QUEUE live anything which is not 1 IF THERE ARE PRIO-01 Not started"). While ANY prio-01 row is not started (queued on any box, held or not; or, for 30 min after its last write, acked and not yet placed), no row of priority 2..5 is started, feature+bypass and topic seats included, unless that prio-01 row waits on it through `After:` (by slug or issue key, directly or through a chain). A prio-01 row that cannot start (held on an `After:` that has not landed, or paused) holds no row; it is taken first the moment it can. The placer holds every lower row and takes the oldest prio-01 row first, before a ci row; a hand placement or a far box's serve is refused at the hub claim. For running work, with enough room for both nothing is paused; when a queued priority 1 job finds no room on any machine, only priority 5, then 4, then 3 work is paused (as much as it needs; priority 1 and 2 are not paused), and a finished and reviewed priority 3 change may go to master while priority 1 or 2 jobs wait in the queue (today `do_spl_lane_preempt` still names priority 2, `SPAWN_PREEMPT` defaults to `dry`, and the barrier still holds priority 3 LAND rows; code follows in `c003-prio-pause-rule-code`).

UI work: never mistral until do_spl_vendor_ui_retest passes.
Coding: never mistral, as main or backup, in tests, simple_coding, complex_coding, secret or orchestration (owner: "Docs and reviews only, no coding"); a `SPAWN_PLACE=mistral:` placement of those kinds, or of a brief with no `Kind:` line, is refused.
Reviews: never mistral, as main or backup, on any review seat: plan or spec panel, R7 code review, doc review, consensus or debate seat (owner: "remove mistral from the review for all"); a review is cross-vendor, the precedence on the next line says who takes it. A `SPAWN_PLACE=mistral:` review seat is refused. Docs-writing lanes may still go to mistral.
Review vendor precedence (owner: "IF an agent kind is out of quota than the other agent kind takes its place. the ordre of presedence is as follows: agy-grok-claude", "do not ask me what to do if the fucking quota of an agent has ended - USE THE NEXT ONE !!!"): a review seat's vendor follows the workspace's settings (Settings -> Vendor split -> Code reviews); when that vendor is out (weekly limit, a limit verdict, no CLI, off or paused on the Fleet load page), the next vendor of **agy -> grok -> claude** that is in takes the seat, without asking the owner. The author's own vendor is skipped (cross-vendor), except claude, the last step, which may review a claude author. On secret-class work (Kind: secret or orchestration, or a data-rule marker) agy is skipped too: grok -> claude. Mistral is in no step. Only when every step is out does the seat wait.
Two R7 seats (owner: "post the 2-reviewer rule as my order"): a PRIO-01 change, or one over ~300 changed lines, gets TWO R7 seats at once, cross-vendor by the precedence above (secret-class work: no agy), and the work is SPLIT: the CODE seat reads and judges the code, the TESTS seat runs and judges the tests, red controls included (red on origin/master, green on head). GO on one PASS while the other seat's line is in and is no FAIL; a FAIL from either seat sends the change back. Every other change keeps one R7 seat. Both seats are fresh and single-use. The dispatch holder fills `csi-spl-orc/src/bash/run/assets/spl-review-split/r7-brief-template.md` and runs `do_spl_review_split`, which writes the CODE and TESTS briefs and their queue rows; `do_spl_review_go` holds the GO on the other seat's FAIL.
Slow seats: a review, panel or any other multi-seat step goes on without a seat that has not reported N minutes after the last other seat reported, and disregards its later input; any agent kind, any activity; a human seat is never cut. N is the workspace setting Settings -> General, Slow-seat cut-off (minutes). Code and tests of the review rules: `csi-spl-doc/doc/md/fleet-rules-index.md` section 2.

<!-- fleet-pin data-rule-vendors: claude grok mistral agy -->
**Data rule, overrides kind**: work that carries personal data or secrets (credentials, keys, customer data) goes only to `/claude-spawn`, `/grok-spawn`, `/mistral-spawn` or `/agy-spawn`, never to qwen (its endpoints are run by a Chinese provider), and a brief for those lanes never names a credential path. `do_spl_lane_mix` routes `LANE_MIX_KIND=secret` by its cnf row (`env.box.agent_split_by_kind.secret`), where claude, grok, mistral or agy may be the main or the backup. `LANE_MIX_KIND=orchestration` (dispatching and orchestrating) is secret-class the same way.

<!-- fleet-pin language-rule-final: gct -->
**Language rule** (owner: "google translationd Api 's are now available - use them - better and cheaper"): no user-facing text in several languages (blog posts, WUI i18n locale files, help pages) ships without a language check, and that check is Google Cloud Translation. For WUI locale text: `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` checks the new and changed keys (placeholders, a fresh reference, a back translation per key); fold its references in, run it again on the final text, commit its report with the change and its `Lang-review: gct <run id>` line; the pre-push part `wui-lang-review` and CI hold it. An agy review (`/agy-spawn`, `LANE_MIX_KIND=i18n`) may still be asked as an extra check; it is no longer required.

The only limit is **40 concurrent agent windows**. Count before spawning:

```bash
sudo -u box-user tmux -S /tmp/tmux-box/default list-windows -a -F '#{window_name}' | grep -cE '^([A-Za-z0-9][A-Za-z0-9._-]*: )?([acgmoqu]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)'
```

The optional `<tag>: ` group is the box tag (`$BOX_TAG`, e.g. `box1`) that decorates agent window and session names. Anchored on `CLE-` alone this count skips every tagged window.

At 40 or more: finish it yourself, or close a finished agent first, and say which you did. Below 40, spawning is the default rather than an escalation.

**An agent runs only in a tmux window.** Start one only through a launcher: a spawn, a restore or a respawn that leaves no tmux window is refused, and what it started is ended. An agent found running with no window is stopped, not left running: `tmux-close-window.sh --agent <ID> --retire` ends its process tree, puts its open issue on hold and retires the id. It refuses, naming the file or the commit, while the worktree holds work that is on no remote branch: save that work first. Role seats and desk services are never closed this way.

The trigger is **"this is a different lane from my brief and nobody owns it"**, not "this is big" — a one-file fix in someone else's lane still spawns. Before writing the brief, read `git -C <repo> worktree list` so the new scope is disjoint from every live agent, and name in the brief the files it must NOT touch. Route follow-ups to that agent through `spool-send.sh` instead of absorbing them yourself.

**`/spawn-an-agent` is the front door** — it applies the table above, checks the 40-agent ceiling, keeps the new scope disjoint from every live worktree, and then invokes `/claude-spawn`, `/mistral-spawn`, or `/agy-spawn`, which handle the worktree, the inbox dirs and the seed prompt. Invoke a launcher directly only when you have already decided which one.

<a id="ws-doc-57949ea1-d6a5-4115-9003-7495e2011af6"></a>
## 1 Review flow: fresh seat every round, no idle agents

Owner order (msg `67117faf`): "after each change the worker is retired, the reviewers do the work and if not accepted they spawn another work with the gist of the results"; "then there will be no idle agents, each time they will start fresh and push the change as many times as it pushes through"; "change the prompts and publish them to the system qto now, for each concerned party of this new flow, including the dispatchers and the orchestrators". It replaces any older rule here that makes a finished seat wait (for ACCEPTED, a GO or a review).

THE FLOW: one fresh seat per round, nobody waits idle.
1. WORKER (author or takeover): does its one change, pushes its branch, sends READY (issue key, branch, sha, tests run) to the dispatch holder, then exits with `/exit-clean` at once. It does not wait for a review, GO or ACCEPTED.
2. REVIEWER: a fresh, cross-vendor seat on that sha.
   - PASS: sends the verdict with its review line; the land train lands it (automatic GO on clean R7 PASS + review line check ok + CI green); the reviewer exits.
   - FAIL: writes a TAKEOVER BRIEF (the gist of the results): issue key, branch, sha, round number, each W/N finding with `file:line`, the command that shows it and what "fixed" means. It sends the brief to the dispatch holder as a new lane request, then exits. It never fixes the code it reviewed.
3. TAKEOVER WORKER: a fresh seat on the same branch, fixes exactly the findings, pushes, sends READY, exits. Then a fresh reviewer again — after the 1st FAIL only. **REWRITE after 2 FAILs** (owner: "if an implementation cannot pass 2 times its review it has to be rewritten with those"): that branch is not patched again. The dispatch holder queues a fresh lane to write the change anew from `origin/master` on a new branch (old branch and findings as input only), with spec 208 rules A to G in its brief (~200 changed lines max else split, 5-line author summary with what can break, risk level, wrong findings per vendor, inputs/outputs/edge cases/touched modules/red test, example to copy, only needed rules; owner sign-off by risk level starts after he sees its count, SPL-9257).
4. STUCK LOOP: when an issue has more than 3 FAILs ("if an issue is stuck in a loop of fails - more than 3 times it is brought to my attention and I have to do something about it"), counted over the issue with the rewrite's own FAILs included, no further takeover or rewrite is placed. The dispatch holder brings it to the owner (a poll form in his hub DM + an `#alerts` line): issue, the verdicts in one line each, and options (A) narrow the scope, (B) another vendor or a bigger model, (C) park it, (D) the owner decides himself. The issue waits for his answer.

PER PARTY
- Worker / author: steps 1 and 3. Never sit idle after READY; never exit with unpushed work or mid-task.
- Reviewer: step 2. Exit right after the verdict or the takeover brief; no wait for ACCEPTED.
- Dispatch holder (c-002/c-003, any box): treat a sent READY as handed over and a sent verdict as accepted; send ACCEPTED at once while any older exit gate still asks for it; place review seats and takeover lanes AHEAD of every new author lane, on any box with room, never pinned; count FAIL rounds per issue (CODE and TESTS seats of one round count as one), queue the rewrite of step 3 at 2 FAILs and run step 4 when there are more than 3 FAILs; hand a PASS to the land train.
- Orchestrator (c-001): enforce the flow fleet-wide; in every queue review, check that no finished seat sits idle, that takeover and review rows are at the head, and that every issue with more than 3 FAILs reached the owner; give the owner the count of rounds per issue in the daily status.
- Role seats 001-003 stay up; this flow is for lanes and review seats.
<!-- /fragment -->
<!-- fragment spool-install/22-ui-forms-for-user-input -->
> Generated from qto doc `3a10a5d3-7f7b-4a94-b3fa-f2896c1c3d09`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

## Decide mundane things yourself; ask only for critical decisions

Guiding principle (HUM-10, 2026-12-27, t1 `fa7303f4` msg `0ce5e3fb`, as long as it brings results): "Well, this is not only the way you should be working, but also an overall guiding principle for the work of the whole system, except for the most critical parts, for the most critical decisions. Anything which is mundane, I bet you can make the better decision and not involve me in that."

- **Mundane** (queue order, keep/close an issue, work split, vendor, retry, archiving): decide, do it, and tell the owner in the topic what was done and how to change it. No form, no waiting, day and night. A lane that is unsure asks the dispatch holder, not the owner.
- **Critical** (read as, c-003@sat `a8657a2d`): ask first with a form, recommended option first — his own sign-in, spending, email to people outside, cloud setup changes, and calls reserved for him (force-push, `terraform apply`, IAM). Home: `csi-spl-doc/doc/md/fleet-rules-index.md` section 2.

<a id="ws-doc-de345cf4-3e9f-4531-bb9b-cb1a65e8f51e"></a>
## Ask a user for input with a UI form, never in prose

Standing order from the human: "A , stop once and for all to propose me no forms questions !!! Write this into the global CLAUDE.md as imperative, for any agent on any spool-hub box , whener it is using the UI it must provide ui FORMS when asking for input from any iser".

- Every agent on every spool-hub box that asks ANY user for input in the UI (the owner, a member, a customer, in any workspace) asks with a UI form: a question, a choice, a yes/no, a go.
- The form is the `poll` block of `csi-spl-doc/doc/help/how-to-post.md` (section 7; grammar `csi-spl-wui/src/utils/poll.mjs`). Read it there.
- Never prose options ("reply A or B", "(a) ... (b) ... say 1 or 2"), never a table of options, never a bare "shall I proceed?". Every choice is an option of the form; a go is a form too.

Standing order from the human, 2026-12-25 (HUM-10, t1 topic
`5749eb85-a69f-4306-a643-49fed15a2273`, 04:14Z-04:16Z):
- msg `175473b5-8bbc-48c4-a2d5-21bd48926d5f`: "Well I sleep between 11:30 PM and 07:30AM"
- msg `f5c4058a-b080-4abd-ad25-d5db8ee02bc7`: "In these cases you must not not block the process with questions but ALWAAYS just take the reccomended action"
- msg `100369ba-b8d5-4b6d-a446-f231cfb665a0`: "And inform for that"

Our reading (`ed7f92d4`, not his words): those hours are Finnish time; a question with a recommended option
does not hold work — take it at once and post what was chosen and how to change it (never "still has no
answer"), except his own sign-in, spending, email to people outside, cloud setup, and the calls reserved
for him (force-push, `terraform apply`, IAM), which wait for his explicit go, day and night.

The desk holds the night rule in code (SPL-9687; owner, terminal,
2026-12-26 21:40Z: "between 23:30 and 07:30 [...] do not ask me for forms ,
but straight away take the recommended option - in this way not blocking the
flow"). From 23:30 up to 07:30 the owner's time, `do_spl_desk_reply` and
`do_spl_desk_post` refuse a `poll` form addressed to him (exit 12, nothing
sent, one line that names the rule, the window and his time now): take the
recommended option and post what was chosen. His time zone and the window are
cnf `env.owner.quiet_hours` (`Europe/Helsinki`, `23:30`, `07:30`), never the
box's clock zone. A form only he can answer (the steps above) passes with
`DESK_OWNER_GO_ONLY=1`, `DESK_OWNER_GO_CLASS` and `DESK_OWNER_GO_REASON`:
logged, and the post's first line tells him it was sent in his quiet hours.
<!-- /fragment -->
<!-- fragment spool-install/25-stay-in-your-lane -->
> Generated from qto doc `01898f21-2562-4a5f-9907-086103c40eac`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-93abda71-10d7-4aec-ae00-a5ea78c2711e"></a>
## Stay in your own lane

Standing order from the human, for every agent and stated explicitly for every Mistral (`m-`) seat: everyone stays in their own lane and does their own work. „Всяка жаба да си знае гьола“ ("every frog should know its own pond").

- Do your brief and only your brief.
- Never touch another lane's files, topic or work. Before you edit a path, check it with `lane-map.sh --check <paths> --agent <you>`: exit 3 names the owning lane; exit 4 = `unknown:` lanes that recorded no files and have edits: ask them first, never treat it as free; exit 5 = `LOCAL-ONLY:` the hub did not answer, other machines unread: not free, ask c-001.
- A finding outside your lane goes to the orchestrator (`spool-send.sh --to orchestrator`). You never fix it yourself. The one exception is your seed's SCOPE (c): it blocks your own tests and nobody owns it.
<!-- /fragment -->
<!-- fragment spool-install/27-lane-issue-and-docs -->
> Generated from qto doc `9fff85ce-2ad3-466f-9658-988025aeec16`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-a203d259-56ec-4fe0-947d-4e667e1b8944"></a>
## Every lane carries an issue; keep it and the docs current

Standing order from the human: "the discussions to be discussions, but the concrete decision on what needs to be done and the tracking of the statuses must be reflected in the issues. The agents must be updating those issues constantly and also making sure that the documentation is kept up to date as well, just like a regular software project."

- A lane placed from a discussion has an issue: the spawn files it (or links the `Issue: <KEY>` line of the brief), status `wip`. A lane without an issue key does not start.
- No issue without an epic and a git spec: a brief that files one carries a `Spec: csi-spl-doc/specs/<NNN-slug>` line (a folder on origin/master) and an `Epic: SPL-<n>` line; without them the enqueue and the issue filing refuse.
- Every discussion carries one issue, drafted with the owner, even when the work is an evaluation or answers the owner's questions: "Maybe spawn one issue always, and the agents should discuss with me how to define the issue properly." File it with the first answer (`LANE_ISSUE_OP=discussion ./run -a do_spl_lane_issue`); acks, chatter and announcements file none.
- Every issue has an assignee, always: whoever files it holds it until they hand it on by naming the next assignee; the hub gives a new issue its reporter and refuses to clear one.
- The issue holds condensed state (done, doing, next) and links the discussion; it does not become a discussion.
- Cite the key in every commit subject (`feat(orc, SPL-123): ...`). Only two forms close it on landing: a `fix|feat|perf|refactor` subject with the key in its scope, or a `Closes: SPL-123` trailer.
- A lane that ends without landing (dropped by its gate, superseded) ends its issue with the reason: `LANE_ISSUE_OP=end ./run -a do_spl_lane_issue`.
- A commit that changes behaviour lands with its `csi-spl-doc/` change, or says why not in a `Docs: none (<why>)` line.
- `/exit-clean` refuses a lane that breaks either of the last two.

How it is enforced: `csi-spl-doc/doc/md/lane-issue-and-docs.md`.
<!-- /fragment -->
<!-- fragment spool-install/28-wiki-designated-team-branch -->
> Generated from qto doc `cfd2823c-690c-4c59-81d3-3e724bb54207`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-91fa775e-a617-4167-928a-6d94181ffef8"></a>
## Never add or move a wiki page outside the owner's designated team branch

Standing order from the human: every agent on every box MUST NOT create, add or move any wiki (Confluence) page outside the owner's designated team branch of the wiki space unless the owner explicitly says so for that page.

- **Designated branch only**: create and add wiki (Confluence) pages exclusively under the owner's designated team branch of the wiki space. Never create a page at the space root, under another team's branch, or anywhere outside that branch tree, and never move an existing page out of it.
- **Explicit owner override only**: the sole exception is when the owner explicitly instructs you to place or move that specific page outside the owner's designated team branch. A general request to document or publish content is never permission to write outside that branch.
- **Where the branch is named**: the real branch name and wiki space live only in box-local configuration or the seat brief, never in this public repository. If neither names the owner's designated team branch, stop and ask before creating or moving any wiki page.
<!-- /fragment -->
<!-- fragment spool-install/29-rebase-every-5-min -->
## Rebase every 5 minutes until merged

Standing order from the human, 2026-12-25 (HUM-10, t1 91e93445, msg 63f0fb81):
"REBASING MUST HAPPEN EVERY 5 MIN UNTILL THE FEATURE BRANH IS MERGED".

- Every branch with commits not on `master` is rebased onto `origin/master`
  every 5 minutes UNTIL IT IS MERGED, and once more right before every push
  (including the agent's own feature branch).
- This holds while building, waiting, in review, paused and holding for a
  release. No order, `HOLD` or `PAUSE` of a dispatcher or orchestrator lifts it.
- Use a plain `git rebase origin/master` (never `-i`); commit first, never
  `git stash`. The rebase starts no test run and no push; push when ready.
- On a conflict, `git rebase --abort` and report `BLOCKED BY rebase conflict
  with <sha / lane> IN <your topic>, BECAUSE <files>` to your topic and the
  orchestrator (msg 4fd9909e, 2026-12-17 08:55Z).
- If a branch already on `origin` was rebased and must go up again, you may
  force-push your OWN feature branch only as `--force-with-lease=<branch>:<sha>`,
  never `master` and never another agent's branch (msg 1e08fba6; allowed by the
  guard once `c001-prepush-require-rebased` has landed, until then use a new
  branch name). The orchestrator enforces this rule.
<!-- /fragment -->
<!-- fragment spool-install/30-cross-lane-findings -->
> Generated from qto doc `2ba24040-dd42-4d60-9b08-e1a712fbe878`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-fa566d80-38af-4e0e-b0e8-0780e4238ccb"></a>
## A cross-lane finding states three fields

**Scope it narrowly or it becomes ceremony.** The trigger is *a finding that asks someone else to change something* — not status, not a question, not "here is what I did". The one-line test:

> **If your message would cause another agent to open a worktree, it states the version, the tree and the n.**

So a qualifying measurement carries three fields:

- **the version / config it ran under**
- **the tree or sha it ran on**: the receiver can only audit a claim if they can pin the tree and prove what it did and did not contain
- **n**: separates *demonstrated* from *suggested*. Six clean samples against a true rate of 2-in-6 happen ~9% of the time — that is evidence of a lower rate, never proof of absence.

**Claims about a FILE are not covered by those three fields — cite the command instead.** Do not write *"the README prints `--dataset-dir`"*; write *"`grep -c dataset-dir README.md` -> 3"*. If you will not run it, write *"I believe, unchecked, that…"*, which warns the reader. This matters most when **relaying** someone else's claim.

Both rules are one rule: **make claims that carry their own check.**

Corollary: a control that can only detect what someone guessed in advance — a `must_not_contain` ban list, a path filter, an allow-list — **cannot prove absence**. Any confident claim that something is NOT happening has to come from somewhere other than such a control.
<!-- /fragment -->
<!-- spool-install: end claude-md sha256=83007be3c074a6d34c14e8201936be80618de0cef6ea95393fa68a4d9af11e28 -->
<!-- fragment org/55-personal -->
## Personal rule

keep me
<!-- /fragment -->
