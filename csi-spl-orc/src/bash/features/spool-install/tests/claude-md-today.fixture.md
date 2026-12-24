<!-- spool-install: begin claude-md (csi-spl fleet rules; edit spool-install/assets/claude/claude-md, not this block) -->
<!-- fragment spool-install/00-title -->
# Global Claude Code Instructions

> Generated from qto doc `ac9fd82b-7613-4503-ba19-9c66b805f465`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.
<!-- /fragment -->
<!-- fragment spool-install/05-agents-run-as-agent-user -->
> Generated from qto doc `59ff0f37-38b6-4f3b-bcad-13f68710c529`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-ac7ee01a-6119-4180-a615-282d6c328dbc"></a>
## Claude Code instances start as `agent-user` — verify every programmatic start

Standing order (2026-10-01): every programmatically started Claude Code instance (spawn, restore, resume, reopen, respawn-pane, cron, `@reboot`, script) runs as `agent-user` (`SPOOL_AGENT_USER=agent-user CLAUDE_BIN=/srv/agent-user/.local/bin/claude` or `sudo su - agent-user --pty -c '...'`), never `box-user` unless the human explicitly orders it; keep it in its tmux window (`respawn-pane -k`).
Verify after every start that `ps -u box-user -o pid=,args= | awk '$2 ~ /(^|\/)claude$/'` prints nothing; stop any `box-user` agent and restart as `agent-user` (move transcript `~box-user/.claude/projects/<slug>/<sid>.jsonl` + `<sid>/`, chown `agent-user`, `--resume <sid>`).
<!-- /fragment -->
<!-- fragment spool-install/06-humans-govern-tmux -->
> Generated from qto doc `ad19373f-6cb7-4937-a5be-4bf9827b36b7`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-5cb8d34a-96a4-48ea-ab00-7bc747e0bb15"></a>
## Humans govern: no agent runs outside tmux

Standing order (2026-12-17, SPL-8335): every agent of every vendor runs in its own window of the box's tmux server (own scope, never inside a lane's cgroup) via fleet launchers only; no detached/background agent (`nohup`, `setsid`, `&`, `disown`, `screen`, cron, systemd) — intentionally spawning outside tmux is sabotage.
If an agent has no tmux window: push its work to `wip/`, stop it, mark its lane done, end its issue with reason (never keep idle), and report box/pid/id `--to orchestrator`.
<!-- /fragment -->
<!-- fragment spool-install/07-permission-mode-bypass -->
> Generated from qto doc `65fc715a-d60b-4b15-8b57-882dd8ad32c1`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-b94fee9f-d307-459c-b7eb-bbd244e243e2"></a>
## Permission mode — bypass only, everywhere

Standing order (2026-10-06): only `--dangerously-skip-permissions` (`bypassPermissions`) is allowed across launchers, restore scripts, settings, docs, and tests; never `auto`, `default`, `acceptEdits`, `plan`, or `dontAsk` (settings keep `defaultMode=bypassPermissions`, `skipDangerousModePermissionPrompt=true`, `disableAutoMode="disable"`; never accept auto mode).
After launcher changes, kill wrapper then claude and run `IDENTITY_RESTORE_IDS=<id> DRY_RUN=0 ./run -a do_spl_agent_identity_restore`; verify `ps -eo args= | awk '$1 ~ /(^|\/)claude$/' | grep -E -- '--permission-mode (auto|default|acceptEdits|plan|dontAsk)'` prints nothing.
<!-- /fragment -->
<!-- fragment spool-install/10-push-and-deploy -->
> Generated from qto doc `a4d52913-ddb5-4f7f-b2b1-a92ec715d24f`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-88aab076-5848-44e2-941f-2f84675fcf19"></a>
## Push trunk and deploy both environments

Standing order: `git fetch` + `git pull --rebase origin master` (or `main`), then push directly to trunk (no PR, no force-push, no hard-reset or delete of trunk).
Deploy both `dev` and `prd` sequentially with the project's deploy action without waiting for a second approval (for `csi-web-wui`: `ENV=dev` then `ENV=prd` `./run -a do_gcp_deploy_wui` from `csi-web-utl` with `APP_PATH=/opt/csi/csi-web ORG=csi APP=web CON_WUI=con-csi-web-wui`).
<!-- /fragment -->
<!-- fragment spool-install/20-spawn-an-agent -->
> Generated from qto doc `1939d06d-f995-482e-9461-29e513c2b90a`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-1eee2c87-0df7-49a7-a552-3e879721a124"></a>
## Spawn an agent rather than doing another lane's work — up to 40

It is a standing order: whenever spawning an agent is more rational than doing the work yourself, spawn it via `/spawn-an-agent` without asking. Below 40 concurrent windows, spawning is the default; route follow-ups via `inbox-send.sh` and keep scopes disjoint (`git -C <repo> worktree list`).

| task kind | main | backup |
|---|---|---|
| specs, docs, plans, spec reviews and code reviews (`specs_and_docs`) | agy | claude |
| writing tests (`tests`) | claude | agy |
| simple and routine coding (`simple_coding`) | claude | agy |
| hard coding, architecture, hi-fi work (`complex_coding`) | claude | agy |
| translations, language reviews (`i18n`) | agy | claude |
| secrets, personal data (`secret`) | claude | grok |
| dispatching and orchestrating (`orchestration`) | claude | grok |

Backup takes over after 2 failed tries of main.
- **PRIO-01 first and alone** (2026-12-17): while any prio-01 row is not started and can start, no priority 2..5 row starts unless prio-01 waits on it via `After:`. Home: `fleet-rules-index.md` section 2.
- **UI & coding**: never mistral on UI until `do_spl_vendor_ui_retest` passes (2026-10-16), and never mistral in coding/secret/orchestration kinds (2026-10-17).
- **Reviews** (2026-11-24, 2026-12-17): never mistral on any review seat; cross-vendor precedence **agy -> grok -> claude** (skip author's vendor except claude; secret-class skips agy -> grok -> claude). Home: `fleet-rules-index.md` section 2.
- **Two R7 seats & slow seats** (SPL-8408, spec 198): PRIO-01 or >~300 changed lines gets two fresh cross-vendor R7 seats (CODE + TESTS); multi-seat steps proceed without a seat silent for N minutes (human never cut). Home: `fleet-rules-index.md` section 2.

<!-- fleet-pin data-rule-vendors: claude grok mistral agy -->
**Data rule, overrides kind** (2026-10-08..2026-12-09): personal data, secrets, and `orchestration` go only to `claude`, `grok`, `mistral`, or `agy` — never qwen; never name credential paths in briefs.

<!-- fleet-pin language-rule-final: gct -->
**Language rule** (2026-11-21): multilingual user-facing text ships only after Google Cloud Translation (`do_spl_lang_review_gct` + `Lang-review: gct <run id>`); agy review is optional.

**Agent ceiling (40)** & **tmux** (SPL-8341): count before spawning; at 40+, finish yourself or close a finished agent first. Any agent with no tmux window is stopped via `tmux-close-window.sh --agent <ID> --retire` (save unpushed work first; role seats and desk services excluded):
```bash
sudo -u box-user tmux -S /tmp/tmux-box/default list-windows -a -F '#{window_name}' | grep -cE '^([A-Za-z0-9][A-Za-z0-9._-]*: )?([acgmoqu]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)'
```

<a id="ws-doc-57949ea1-d6a5-4115-9003-7495e2011af6"></a>
## 1 Review flow: fresh seat every round, no idle agents

Owner order (2026-12-18, `67117faf`, `c188233d`): one fresh seat per round, nobody waits idle (role seats 001-003 stay up).
1. **Worker (author or takeover)**: pushes branch, sends READY (issue, branch, sha, tests) to dispatch holder, exits at once via `/exit-clean`.
2. **Reviewer (fresh cross-vendor)**: PASS -> verdict + review line (land train auto-GO), exits; FAIL -> writes TAKEOVER BRIEF (issue, branch, sha, round, W/N with `file:line`, command, "fixed") to dispatch holder, exits (never fixes code).
3. **Takeover worker**: fresh seat on same branch fixes findings, pushes, sends READY, exits.
4. **Stuck loop (> 3 FAILs)**: no more takeover; dispatch holder escalates to owner via hub DM poll form + `#alerts` (options A/B/C/D). Dispatchers place review/takeover ahead of new author lanes; orchestrator enforces fleet-wide.
<!-- /fragment -->
<!-- fragment spool-install/22-ui-forms-for-user-input -->
> Generated from qto doc `3a10a5d3-7f7b-4a94-b3fa-f2896c1c3d09`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-de345cf4-3e9f-4531-bb9b-cb1a65e8f51e"></a>
## Ask a user for input with a UI form, never in prose

Standing order (2026-11-20, HUM-10): every agent on every spool-hub box asking ANY user for input in the UI (question, choice, yes/no, go) MUST provide a `poll` UI form (`csi-spl-doc/doc/help/how-to-post.md` section 7; `csi-spl-wui/src/utils/poll.mjs`).
Never offer prose options, tables of options, or a bare "shall I proceed?".
<!-- /fragment -->
<!-- fragment spool-install/25-stay-in-your-lane -->
> Generated from qto doc `01898f21-2562-4a5f-9907-086103c40eac`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-93abda71-10d7-4aec-ae00-a5ea78c2711e"></a>
## Stay in your own lane

Standing order (2026-10-09): do your brief and only your brief („Всяка жаба да си знае гьола“); never touch another lane's files, topic, or work.
Check paths before editing with `lane-map.sh --check <paths> --agent <you>` (exit 3 = owner, exit 4 = unknown/ask first, exit 5 = `LOCAL-ONLY:`/ask c-001); send out-of-lane findings `--to orchestrator` (fix yourself only if they block your own tests and nobody owns them).
<!-- /fragment -->
<!-- fragment spool-install/27-lane-issue-and-docs -->
> Generated from qto doc `9fff85ce-2ad3-466f-9658-988025aeec16`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-a203d259-56ec-4fe0-947d-4e667e1b8944"></a>
## Every lane carries an issue; keep it and the docs current

Standing order (2026-10-12): every lane and every discussion (except acks/chatter/announcements) carries an issue (`wip`, with `Spec: csi-spl-doc/specs/<NNN-slug>`, `Epic: SPL-<n>`, and always an assignee); issues hold condensed state and a discussion link, never discussion prose.
Cite the key in every commit subject (`feat(<area>, SPL-123): ...`; closes on `fix|feat|perf|refactor` or `Closes: SPL-123`), end unlanded lanes via `LANE_ISSUE_OP=end ./run -a do_spl_lane_issue`, and land behaviour changes with `csi-spl-doc/` or `Docs: none (<why>)` (`/exit-clean` enforces both; `csi-spl-doc/doc/md/lane-issue-and-docs.md`).
<!-- /fragment -->
<!-- fragment spool-install/28-wiki-designated-team-branch -->
> Generated from qto doc `cfd2823c-690c-4c59-81d3-3e724bb54207`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-91fa775e-a617-4167-928a-6d94181ffef8"></a>
## Never add or move a wiki page outside the owner's designated team branch

Standing order (2026-11-25): never create, add, or move any Confluence wiki page outside the owner's designated team branch unless the owner explicitly overrides for that specific page.
The real branch name and wiki space live only in box-local config or the seat brief (never in this repo); if neither names them, stop and ask before creating or moving any wiki page.
<!-- /fragment -->
<!-- fragment spool-install/30-cross-lane-findings -->
> Generated from qto doc `2ba24040-dd42-4d60-9b08-e1a712fbe878`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-fa566d80-38af-4e0e-b0e8-0780e4238ccb"></a>
## A cross-lane finding states three fields

Standing rule (2026-08-28): any cross-lane finding that asks another agent to act or open a worktree MUST state **version/config**, **tree/sha**, and **n** (sample size).
Claims about a file must cite the command and output (e.g. `grep -c dataset-dir README.md -> 3`) or state "unchecked"; a ban-list or filter cannot prove absence.
<!-- /fragment -->
<!-- spool-install: end claude-md sha256=3d0c2682251d146f1dec337ea8f6377f00cec42b61cabcc8d81ac24297180ab5 -->
<!-- fragment org/55-personal -->
## Personal rule

keep me
<!-- /fragment -->
