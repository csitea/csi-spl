# 069: ysg-box out - every spool dependency on ysg-box moves into csi-spl

Status: **v0.4: section 8 "Desks under `<agent-user>`" at v1.0 (editor
c-156, mistral seat m-171 verdict GOOD on v0.1 in `reviews/seat-mistral-v0.4.md`
(459f828dc), its v1.0 sign-off goes in the same file); v0.3 owner
answered Q1..Q4 (section 6); inventory measured on `<pc box>` and on sat
(section 2.9, by `do_check_ysg_box_deps`).**
Spec only: no code, no crontab, no home-dir file, no ysg-box file was touched by
this lane. Draft 2026-10-03, c-138 (v0.1 `6f9fe600`); v0.2 folds in the owner's
answers, HUM-10 at 14:37Z, topic `828d50b1`.
Related: [068 peer seats](../068-peer-seats/spec.md) (acceptance check 8.1,
"every OD script lives in source"), [048 agent harness parity](../048-agent-harness-parity/),
the 2026-09-28 order that made the AI CLI harness canonical in csi-spl and froze
ysg-box for it (`844b088`).

Placeholders (box tags, OS users and home dirs are banned literals in this tree):

| placeholder | stands for |
|---|---|
| `<pc box>` | the PC's box tag |
| `<box-user>` | the box owner OS user (runs tmux, cron, the desks) |
| `<agent-user>` | the OS user every agent seat runs as |
| `<engine>` | the frozen ysg-box engine checkout, `/opt/<box-user>/ysg-box` |
| `<overlay>` | the csi overlay checkout `/opt/csi/ysg-box` (repo `csitea/ysg-box-csi`) |
| `YB:` | `<engine>/ysg-box-orc/src/bash/features/` |

## 1. Why

### 1.1 What the owner asked (HUM-10, verbatim)

> 14:30Z: "there seem to be quite a lot of dependencies from the ysg-box -
> scripts and configs to the functioning of the whole spool-hub.ai system -
> ALL of those must be made part of the spool project ... all"

> 14:23Z: "make sure all of the scripts are in the source code of the project"

### 1.2 What "done" means

The spool-hub.ai system (hub, WUI, desks and sidecars, dispatchers,
orchestrators, spawn harness, agent seats, crons, boot restore) runs on a box on
which `<engine>` and `<overlay>` **do not exist**. Section 7 makes that a
check, not a claim.

## 2. Inventory - measured, not guessed

Measured on `<pc box>` 2026-10-03 ~14:20..14:35Z, origin/master `fd0a49300`.
Each subsection names the command and lists the **whole population** it
returned, so absence is shown by the listing, not asserted. `grep` below is
`/usr/bin/grep` (the box's `grep` shim skips git-ignored files).

### 2.1 csi-spl source naming ysg-box

`git grep -l -E 'ysg-box|/opt/<box-user>/' origin/master -- ':!*.md' | wc -l` -> **15**
(45 including `.md`; c-001's 14:30Z count reproduces).

| # | file | kind | runtime dependency? |
|---|---|---|---|
| S1 | `csi-spl-iac/src/terraform/060-gcp-vm-satellite/box-playbook.yaml` | clones `csitea/ysg-box` (engine) and `csitea/ysg-box-csi` (overlay) onto the satellite | **yes** |
| S2 | `.../060-gcp-vm-satellite/roles/05_users/tasks/main.yml` | reads the box users from the overlay's `boxes/<box_tag>/box.env` | **yes** |
| S3 | `.../060-gcp-vm-satellite/roles/07_ysg_box/tasks/main.yml` | runs the engine's `claude-config/scripts/claude-apply.sh` (renders CLAUDE.md, settings, skills) | **yes** |
| S4 | `csi-spl-orc/src/bash/features/spool-install/render-yield.sh` | works around S3 (drops the engine's stale harness copies from its render) | yes, as a workaround |
| S5 | `csi-spl-iac/src/bash/tests/satellite-ansible.tst.sh` | asserts S3's `claude-apply.sh` line | test of S3 |
| S6 | `csi-spl-iac/src/bash/tests/satellite-actions.tst.sh` | asserts the S4 yield | test of S4 |
| S7 | `csi-spl-api/src/bash/tests/no-ysg-box-ref.tst.sh` | gate: spool Go source carries no ysg-box path | guard, keep |
| S8 | `csi-spl-api/src/bash/tests/run-all-tests.sh` | runs S7 | guard, keep |
| S9 | `.github/workflows/10_ci-quality.yml` | runs S7 as its own job | guard, keep |
| S10 | `csi-spl-orc/src/bash/features/mcp-bot/tests/test-hygiene.sh` | gate: no path into the engine | guard, keep |
| S11 | `csi-spl-orc/src/bash/features/spawn-agents/tests/test-hygiene.sh` | same gate for spawn-agents | guard, keep |
| S12 | `csi-spl-api/src/go/spool-hub-api/internal/spool/spool.go:543` | comment: `readLegacyMD` ingests legacy `.md` messages | no (comment) |
| S13 | `csi-spl-api/src/bash/tests/spool-smoke.tst.sh` | comment | no |
| S14 | `csi-spl-iac/src/bash/tests/check-dist-hygiene.tst.sh` | comment | no |
| S15 | `csi-spl-orc/src/bash/features/spawn-agents/tests/test-strip-two-way.sh` | comment | no |

Runtime dependencies in source: **S1..S4** (all the satellite path). The other
11 are guards or prose.

### 2.2 Crontabs

`crontab -u <u> -l | grep -nE 'ysg-box|/opt/<box-user>/'` for `<box-user>`,
`<agent-user>`, root; `grep -rlE ... /etc/cron*`.

| # | user | schedule | runs | used by |
|---|---|---|---|---|
| C1 | `<box-user>` | `* * * * *` | `YB:claude-sessions/scripts/claude-save-sessions.sh` | snapshots every tmux window + agent session id (feeds C2); its log reads `11 windows (9 with a live agent session)` |
| C2 | `<box-user>` | `@reboot` | `YB:claude-sessions/scripts/claude-sessions-boot.sh` | **boot restore of the whole fleet** (tmux socket dir, landing session, resume every saved seat) |
| C3 | `<box-user>` | `*/15 8-19 * * *` | `YB:graft/scripts/graft-cron.sh` | graft code index refresh (agents' `graft` skill) |
| C4 | `<box-user>` | `0 20 * * *` | same, final run | same |

Population: `<box-user>` has 16 non-comment lines - these 4, 7 csi-spl lines
(desk-reconcile dev+prd, agent-identity-reconcile, unanswered-sweep,
orch-rotate, dispatch-rotate, spawn-remote: all on csi-spl already), 1
owner-utility creds backup and 4 other-project lines (not ysg-box, out of scope).
`<agent-user>`: 1 line (csi-spl `tmp-scratch-sweep`). root: none. `/etc/cron*`:
no hit. **Note:** c-001's 14:30Z figure was 8; this anchored count is **4**.

### 2.3 Symlinks from the two homes into ysg-box

`find ~<u> \( -path ~<u>/.cache -o -name node_modules -o -path ~<u>/go -o -path ~<u>/.claude/projects \) -prune -o -type l -print`, keeping targets matching `ysg-box|/opt/<box-user>/|/tmp/tmp.*`, with `test -e` for liveness.

`~<box-user>`: **18**, all resolve. `~<agent-user>`: **14**, 12 of them **broken**.
(c-001's 14:30Z figure was 13 per home.)

| # | link (both homes unless noted) | target | live use |
|---|---|---|---|
| L1 | `~/.local/mcp-bot/mcp-start.sh` (`<box-user>`) | `YB:mcp-bot/scripts/mcp-start.sh` | **every agent's `firefox` MCP server** (`~<agent-user>/.claude.json` `mcpServers.firefox` runs it via `sudo -u <box-user>`) |
| L2 | `~/.local/mcp-bot/mcp-start-chrome.sh` (`<box-user>`) | `YB:mcp-bot/scripts/mcp-start-chrome.sh` | **every agent's `chrome` MCP server**; csi-spl already has `csi-spl-orc/.../mcp-bot/scripts/mcp-start-chrome.sh`, but the link still points at the engine |
| L3 | `~/.local/wa-bot/wa_send.py`, `wa_start.sh` (`<box-user>`, 2 links) | `YB:wa-bot/scripts/` | WhatsApp send; overlay skill `whatsapp-send-msg`; not a spool path |
| L4 | `~/.claude/skills/graft` | `YB:graft/assets/skills/graft` | agents' `graft` skill |
| L5 | `~/.gemini/config/rules/graft.md` | `YB:graft/assets/agy-rules/graft.md` | agy agents' graft rule |
| L6 | `~/.tmux/scripts/{agent-name,agent-state.inc,agent-top,riname,tmux-sort-windows,tmux-sort-pause,tmux-window-color,tmux-window-event}.sh` (8) | `YB:spawn-agents/scripts/`, `YB:tmux-windows/scripts/` | `<box-user>`: resolve, but **not sourced** (see 2.5). `<agent-user>`: all 8 **broken** |
| L7 | `~/.tmux/{agent-status,tmux-windows,tmux-window-events,window-sort}.conf` (4) | `YB:.../assets/` | `<box-user>`: not sourced. `<agent-user>`: **broken**, and `~<agent-user>/.tmux.conf:155,160` sources two of them |

The 12 broken `<agent-user>` links point into
`/tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/...` (mtime 2026-09-18 10:48): an
engine test ran its tmux install against the real home instead of a sandbox
`HOME`, then deleted its temp tree. Harmless today only because the tmux server
runs as `<box-user>`; an `<agent-user>` tmux server would start with errors.

### 2.4 Files in the homes that call into ysg-box

`grep -nE 'ysg-box|/opt/<box-user>/'` over `.bashrc .profile .bash_profile .zshrc .tmux.conf`, `~/.local/bin/*` (text), `~/.claude/{CLAUDE.md,settings.json,commands/*,skills/*/SKILL.md}`, `~/.claude.json` `mcpServers`, `/etc/profile`, `/etc/bash.bashrc`, `/etc/profile.d`.

| # | file | calls | live use |
|---|---|---|---|
| H1 | `~/.local/bin/graft` (both) | `exec bash <engine>/.../graft/scripts/graft-safe.sh` | the `graft` CLI every agent runs |
| H2 | `~/.bashrc` (both) | sources `<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash` | `./run -a` tab completion (humans) |
| H3 | `~<box-user>/.bashrc:237` | `YB:dotfiles/scripts/wifi-up.sh` | personal wifi helper, not spool |
| H4 | `~<agent-user>/.claude/commands/signed-prompt.md` (lines 48, 56, 70) | `YB:directive/scripts/directive-session.sh`, `directive-sign.sh` | **`/signed-prompt`: owner-signed directives to another box** |
| H5 | `~<agent-user>/.claude/skills/tmux-color/SKILL.md:31` | `YB:tmux-windows/scripts/tmux-window-color.sh` | `/tmux-color` on every agent |
| H6 | `~<agent-user>/.claude/CLAUDE.md`, `settings.json`, skills `graft`, `tmux-color`, `paste-html-into-chrome`, `spec-kit-tasks`, command `signed-prompt` | rendered by the engine's `claude-config` (`claude-render.sh` / `claude-apply.sh`) from `YB:claude-config/assets/claude-md/*` (e.g. `20-spawn-an-agent.agent.md`, `30-cross-lane-findings.agent.md`) plus `<overlay>/claude/{claude-md,settings,skills}` | **every agent's standing orders and its Stop/UserPromptSubmit hooks** (spec 067's `spool-mirror.py` hook comes from `<overlay>/claude/settings/30-spool-mirror.agent.json`) |

Classified by the `spool-install` marker (`grep -c spool-install`): of the 15
command/skill files under `~<agent-user>/.claude`, 10 are csi-spl's
(`install.sh` step 5b) and 5 are the engine's (H4, H5, graft,
paste-html-into-chrome, spec-kit-tasks).

No hit in `.profile`, `.bash_profile`, `.zshrc`, `/etc/profile`,
`/etc/bash.bashrc`, `/etc/profile.d`. `~<box-user>/.claude/statusline-title.sh`:
no hit. `~<box-user>/.claude.json` `mcpServers`: one entry, no engine path.
The `~/.claude.json` `projects` keys naming `/opt/<box-user>/ysg-box-wt/*` are
session history, not dependencies.

### 2.5 tmux runtime (the live server)

`tmux show-hooks -g | grep '\['` -> 5 hooks (`after-new-window[0..1]`,
`after-rename-window[0]`, `window-linked[0]`, `window-unlinked[0]`), **all**
call `csi-spl-orc/.../spawn-agents/scripts/{tmux-sort-windows,agent-identity-reconcile}.sh`.
`show-options -g | grep -E '\.sh|#\('` -> `status-right` calls csi-spl
`agent-top.sh`. `~<box-user>/.tmux.conf` sources only
`~/.local/share/spool-agent/tmux-agent-status.conf` (csi-spl `install.sh`).
**The live tmux server has no ysg-box dependency.** It has one at boot, through C2.

### 2.6 systemd, env files, processes

- `grep -rlE ... /etc/systemd /lib/systemd/system ~/.config/systemd`: no hit.
  `systemctl list-units --type=service | grep -iE 'spool|spl|<box-user>|claude'`: 4
  GitHub runner units, none touching ysg-box.
- `ps -eo user,args | grep -E 'ysg-box|/opt/<box-user>/'`: no long-running
  process; C1 runs once a minute and exits.

### 2.7 State dirs

`/var/<box-user>/ysg-box/{claude-sessions,tmux-windows,ysg-box-orc,ysg-box-utl}`:
C1/C2 write `claude-sessions/` (save.log, boot.log, the snapshot the restore
reads). It moves with C1/C2.

### 2.8 Population summary (`<pc box>`)

| group | measured | runtime deps |
|---|---|---|
| csi-spl source | 15 files | 4 (S1..S4) |
| crontab | 4 lines | 4 |
| symlinks | 18 + 14 | L1, L2, L4, L5 live; L6/L7 dead or broken; L3 non-spool |
| home files calling in | 6 | H1, H4, H5, H6 spool; H2 human; H3 personal |
| tmux live / systemd / processes | 0 / 0 / 0 | - |

**33 inventory rows** (S1..S15, C1..C4, L1..L7, H1..H6, the state dir).

### 2.8.1 Reproduced by `do_check_ysg_box_deps` (Y9) on `<pc box>`

`cd csi-spl-orc && ./run -a do_check_ysg_box_deps`, run as `<box-user>`
2026-10-03 ~14:50Z on lane Y9's tree (`a7f4cfff5` + the action), n=1 run,
default pattern `ysg-box(-[a-z]+)?/|/opt/<box-user>/` (a PATH into the engine;
a file merely NAMED `ysg-box-*`, e.g. a brief, is no row). Exit **1**,
**96 rows**:

| kind | `<box-user>` | `<agent-user>` | root | matches section |
|---|---|---|---|---|
| cron | 4 | 0 | 0 | 2.2: C1..C4, reproduces 4 |
| link | 18 (all live) | 14 (12 BROKEN) | - | 2.3: reproduces 18 + 14, 12 broken |
| home | 54 lines in 15 files | 6 lines in 4 files | - | 2.4: H1, H2, H4, H5 on `<agent-user>`; H1..H3 on `<box-user>` |
| tmux / systemd / proc | 0 / 0 / 0 | 0 / 0 / 0 | 0 | 2.5, 2.6: reproduces 0 |

**New against 2.4:** `~<box-user>/.claude/` carries 12 command/skill files that
call into the engine (`agy-spawn`, `claude-spawn`, `grok-spawn`, `riname`,
`signed-prompt`, `spawn-an-agent`, `tmux-close-window` commands; `exit-clean`,
`kill-your-self`, `login-to-claude`, `tmux-color`, `whatsapp-send-msg` skills):
51 of the 54 `<box-user>` home lines. 2.4 grepped only `~<agent-user>/.claude`.
These are the box user's own Claude config (the human's sessions), not the
agent seats; Y4's scope decides whether they move (Q4 kept personal fragments out).

Output, users/homes/engine replaced by this spec's placeholders (`YB:` =
`<engine>/ysg-box-orc/src/bash/features/`), details cut at 160 chars by the action:

```text
cron	<box-user>	crontab:44	* * * * * /bin/bash 'YB:claude-sessions/scripts/claude-save-sessions.sh' >> '/var/<box-user>/ysg-box/claude-sessions/save.l
cron	<box-user>	crontab:45	@reboot /bin/bash 'YB:claude-sessions/scripts/claude-sessions-boot.sh' >> '/var/<box-user>/ysg-box/claude-sessions/boot.log
cron	<box-user>	crontab:49	*/15 8-19 * * * YB:graft/scripts/graft-cron.sh # graft:index-refresh
cron	<box-user>	crontab:50	0 20 * * * YB:graft/scripts/graft-cron.sh # graft:index-refresh-final
home	<agent-user>	~<agent-user>/.bashrc:106	[ -r "<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash" ] && . "<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash"
home	<agent-user>	~<agent-user>/.claude/commands/signed-prompt.md:48	bash YB:directive/scripts/directive-session.sh --status
home	<agent-user>	~<agent-user>/.claude/commands/signed-prompt.md:56	bash YB:directive/scripts/directive-session.sh --minutes 60
home	<agent-user>	~<agent-user>/.claude/commands/signed-prompt.md:70	bash YB:directive/scripts/directive-sign.sh --reply-to <pc box> <target> "<the owner's literal text>"
home	<agent-user>	~<agent-user>/.claude/skills/tmux-color/SKILL.md:31	bash YB:tmux-windows/scripts/tmux-window-color.sh --agent <YOUR-AGENT-ID> "$ARGUMENTS"
home	<agent-user>	~<agent-user>/.local/bin/graft:4	exec bash 'YB:graft/scripts/graft-safe.sh' "$@"
home	<box-user>	~<box-user>/.bashrc:138	[ -r "<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash" ] && . "<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash"
home	<box-user>	~<box-user>/.bashrc:237	bash "YB:dotfiles/scripts/wifi-up.sh" "${1:-YG-21}"
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:116	(`sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh --from AGY-01 CLE-04 "…"`) — allowed by the
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:136	| `YB:spawn-agents/scripts/next-agent-id.sh` | Allocate the next agent id from registry.tsv and CLAIM its inbox dir 
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:137	| `YB:spawn-agents/scripts/spawn-agy.sh` | Window command: worktree (if git), inbox dirs, restore stub, launch as ai
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:138	| `YB:spawn-agents/scripts/inbox-send.sh` | The file based inbox protocol sender (file + poke) |
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:139	| `YB:spawn-agents/scripts/riname.sh` | Rename window to `AGY-0n <title>` |
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:149	YB:spawn-agents/scripts/next-agent-id.sh --kind agy)
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:168	(`YB:spawn-agents/tests/test-next-agent-id.sh`,
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:194	S=YB:spawn-agents/scripts
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:218	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:96	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:131	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:171	sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh \
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:190	YB:spawn-agents/scripts/next-agent-id.sh --kind claude)
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:209	(`YB:spawn-agents/tests/test-next-agent-id.sh`,
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:216	scripts in the engine's spawn-agents feature (`YB:spawn-agents/scripts/`):
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:250	S=YB:spawn-agents/scripts
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:313	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:400	YB:mcp-bot/scripts/mcp-start.sh`, an entry in `<agent-user>`'s `~/.claude.json`) drives a
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:405	`ysg-box-orc/src/bash/features/mcp-bot/scripts/mcp-start.sh`) therefore gives **each agent its
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:433	MCP_BOT_AGENT_ID=CLE-07 sudo -u <box-user> -H --preserve-env=MCP_BOT_AGENT_ID YB:mcp-bot/scripts/mcp-start.sh
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:113	(`sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh --from GRK-01 CLE-04 "…"`) — allowed by the
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:121	| `YB:spawn-agents/scripts/next-agent-id.sh` | Allocate the next agent id from registry.tsv and CLAIM its inbox dir 
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:122	| `YB:spawn-agents/scripts/spawn-grok.sh` | Window command: worktree (if git), inbox dirs, restore stub, launch as a
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:123	| `YB:spawn-agents/scripts/inbox-send.sh` | The file based inbox protocol sender (file + poke) |
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:124	| `YB:spawn-agents/scripts/riname.sh` | Rename window to `GRK-0n <title>` |
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:134	YB:spawn-agents/scripts/next-agent-id.sh --kind grok)
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:153	(`YB:spawn-agents/tests/test-next-agent-id.sh`,
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:179	S=YB:spawn-agents/scripts
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:202	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:93	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/riname.md:18	bash YB:spawn-agents/scripts/riname.sh --agent <YOUR-AGENT-ID> "$ARGUMENTS"
home	<box-user>	~<box-user>/.claude/commands/signed-prompt.md:48	bash YB:directive/scripts/directive-session.sh --status
home	<box-user>	~<box-user>/.claude/commands/signed-prompt.md:56	bash YB:directive/scripts/directive-session.sh --minutes 60
home	<box-user>	~<box-user>/.claude/commands/signed-prompt.md:70	bash YB:directive/scripts/directive-sign.sh --reply-to <pc box> <target> "<the owner's literal text>"
home	<box-user>	~<box-user>/.claude/commands/spawn-an-agent.md:82	sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh CLE-03 "the message"
home	<box-user>	~<box-user>/.claude/commands/tmux-close-window.md:18	bash YB:spawn-agents/scripts/tmux-close-window.sh $ARGUMENTS
home	<box-user>	~<box-user>/.claude/skills/exit-clean/SKILL.md:199	bash YB:spawn-agents/scripts/tmux-close-window.sh --defer --agent <YOUR-AGENT-ID>
home	<box-user>	~<box-user>/.claude/skills/exit-clean/SKILL.md:40	bash YB:spawn-agents/scripts/kill-your-self-report.sh 2>/dev/null || true
home	<box-user>	~<box-user>/.claude/skills/exit-clean/SKILL.md:43	bash YB:spawn-agents/scripts/tmux-close-window.sh --defer --agent <YOUR-AGENT-ID>
home	<box-user>	~<box-user>/.claude/skills/kill-your-self/SKILL.md:164	bash YB:spawn-agents/scripts/tmux-close-window.sh --defer --agent <YOUR-AGENT-ID>
home	<box-user>	~<box-user>/.claude/skills/kill-your-self/SKILL.md:31	`YB:spawn-agents/scripts/kill-your-self-report.sh`  
home	<box-user>	~<box-user>/.claude/skills/kill-your-self/SKILL.md:35	`YB:spawn-agents/scripts/tmux-close-window.sh --defer --agent <YOUR-AGENT-ID>`
home	<box-user>	~<box-user>/.claude/skills/kill-your-self/SKILL.md:71	bash YB:spawn-agents/scripts/kill-your-self-report.sh 2>/dev/null || true
home	<box-user>	~<box-user>/.claude/skills/login-to-claude/SKILL.md:35	sudo -u <box-user> bash YB:claude-login/scripts/claude-login-cli.sh --status
home	<box-user>	~<box-user>/.claude/skills/login-to-claude/SKILL.md:42	sudo -u <box-user> bash YB:claude-login/scripts/claude-login-cli.sh
home	<box-user>	~<box-user>/.claude/skills/tmux-color/SKILL.md:31	bash YB:tmux-windows/scripts/tmux-window-color.sh --agent <YOUR-AGENT-ID> "$ARGUMENTS"
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:27	sudo -u <box-user> bash YB:wa-bot/scripts/wa_start.sh
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:44	- Attach-and-send script: `YB:wa-bot/scripts/wa_send.py`
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:45	- One-time launcher: `YB:wa-bot/scripts/wa_start.sh`
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:60	sudo -u <box-user> bash -c "\$HOME/.local/wa-bot/venv/bin/python YB:wa-bot/scripts/wa_send.py --to '+<country><number>' --m
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:64	sudo -u <box-user> bash -c "\$HOME/.local/wa-bot/venv/bin/python YB:wa-bot/scripts/wa_send.py --to 'FirstName LastName' --m
home	<box-user>	~<box-user>/.local/bin/graft:4	exec bash 'YB:graft/scripts/graft-safe.sh' "$@"
link	<agent-user>	~<agent-user>/.claude/skills/graft	-> YB:graft/assets/skills/graft (live)
link	<agent-user>	~<agent-user>/.gemini/config/rules/graft.md	-> YB:graft/assets/agy-rules/graft.md (live)
link	<agent-user>	~<agent-user>/.tmux/agent-status.conf	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/spawn-agents/assets/tmux-agent-status.conf (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/scripts/agent-name.sh	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/spawn-agents/scripts/agent-name.sh (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/scripts/agent-state.inc.sh	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/spawn-agents/scripts/agent-state.inc.sh (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/scripts/agent-top.sh	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/spawn-agents/scripts/agent-top.sh (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/scripts/riname.sh	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/spawn-agents/scripts/riname.sh (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/scripts/tmux-sort-pause.sh	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/tmux-windows/scripts/tmux-sort-pause.sh (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/scripts/tmux-sort-windows.sh	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/tmux-windows/scripts/tmux-sort-windows.sh (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/scripts/tmux-window-color.sh	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/tmux-windows/scripts/tmux-window-color.sh (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/scripts/tmux-window-event.sh	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/tmux-windows/scripts/tmux-window-event.sh (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/tmux-window-events.conf	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/tmux-windows/assets/tmux-window-events.conf (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/tmux-windows.conf	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/tmux-windows/assets/tmux-windows.conf (BROKEN)
link	<agent-user>	~<agent-user>/.tmux/window-sort.conf	-> /tmp/tmp.2y0uw9Btmd/r10/engine/ysg-box-orc/src/bash/features/tmux-windows/assets/tmux-windows.conf (BROKEN)
link	<box-user>	~<box-user>/.claude/skills/graft	-> YB:graft/assets/skills/graft (live)
link	<box-user>	~<box-user>/.gemini/config/rules/graft.md	-> YB:graft/assets/agy-rules/graft.md (live)
link	<box-user>	~<box-user>/.local/mcp-bot/mcp-start-chrome.sh	-> YB:mcp-bot/scripts/mcp-start-chrome.sh (live)
link	<box-user>	~<box-user>/.local/mcp-bot/mcp-start.sh	-> YB:mcp-bot/scripts/mcp-start.sh (live)
link	<box-user>	~<box-user>/.local/wa-bot/wa_send.py	-> YB:wa-bot/scripts/wa_send.py (live)
link	<box-user>	~<box-user>/.local/wa-bot/wa_start.sh	-> YB:wa-bot/scripts/wa_start.sh (live)
link	<box-user>	~<box-user>/.tmux/agent-status.conf	-> YB:spawn-agents/assets/tmux-agent-status.conf (live)
link	<box-user>	~<box-user>/.tmux/scripts/agent-name.sh	-> YB:spawn-agents/scripts/agent-name.sh (live)
link	<box-user>	~<box-user>/.tmux/scripts/agent-state.inc.sh	-> YB:spawn-agents/scripts/agent-state.inc.sh (live)
link	<box-user>	~<box-user>/.tmux/scripts/agent-top.sh	-> YB:spawn-agents/scripts/agent-top.sh (live)
link	<box-user>	~<box-user>/.tmux/scripts/riname.sh	-> YB:spawn-agents/scripts/riname.sh (live)
link	<box-user>	~<box-user>/.tmux/scripts/tmux-sort-pause.sh	-> YB:tmux-windows/scripts/tmux-sort-pause.sh (live)
link	<box-user>	~<box-user>/.tmux/scripts/tmux-sort-windows.sh	-> YB:tmux-windows/scripts/tmux-sort-windows.sh (live)
link	<box-user>	~<box-user>/.tmux/scripts/tmux-window-color.sh	-> YB:tmux-windows/scripts/tmux-window-color.sh (live)
link	<box-user>	~<box-user>/.tmux/scripts/tmux-window-event.sh	-> YB:tmux-windows/scripts/tmux-window-event.sh (live)
link	<box-user>	~<box-user>/.tmux/tmux-window-events.conf	-> YB:tmux-windows/assets/tmux-window-events.conf (live)
link	<box-user>	~<box-user>/.tmux/tmux-windows.conf	-> YB:tmux-windows/assets/tmux-windows.conf (live)
link	<box-user>	~<box-user>/.tmux/window-sort.conf	-> YB:tmux-windows/assets/tmux-windows.conf (live)
INFO users: <box-user> <agent-user> root; pattern: ysg-box(-[a-z]+)?/|/opt/<box-user>/
FAIL 96 dependency row(s) on the ysg-box engine (one per row above)
```

### 2.9 sat - measured by `do_check_ysg_box_deps` (v0.3)

History: the inline probe sent to c-001@sat at 14:29Z (msg `578725d9`) was
refused by Claude Code's safety check (msg `7d447ce9`), so it became the named
read-only action of lane **Y9**. c-001@sat ran it 2026-10-03 ~14:55Z as the
sat box user, its checkout fast-forwarded to origin/master (includes
`24db15c23`), n=1 run, default pattern (msg `01ea9460`). Exit **1**,
**70 rows, all `home`**:

| kind | `<box-user>` | `<agent-user>` | root | vs `<pc box>` (2.8.1) |
|---|---|---|---|---|
| cron | 0 | 0 | 0 | pc: C1..C4. sat has **no** boot-restore, save-sessions or graft cron |
| link | 0 | 0 | - | pc: 18 + 14. sat has no `mcp-bot`, `graft`, `wa-bot` or `~/.tmux` links |
| home | 64 lines in 15 files | 6 lines in 4 files | - | same files as pc, plus `qwen-spawn.md` (11 lines) and a `graft` SKILL.md that is a FILE (one prose line) |
| tmux / systemd / proc | 0 / 0 / 0 | 0 / 0 / 0 | 0 | same: none |

Reading of the rows:

- `<agent-user>`: H2 (`.bashrc` completion), H4 (`signed-prompt.md`, 3 lines),
  H5 (`tmux-color` SKILL.md). No H1: sat has no `~/.local/bin/graft` calling the engine.
- `<box-user>`: H2 plus 14 command/skill files: the 12 of 2.8.1's "new"
  finding (the S3 render of the engine's `claude-config`, H6), `qwen-spawn.md`
  and the `graft` SKILL.md. No H3 (`wifi-up`) on sat.
- The `graft/SKILL.md:63` row on both users is prose naming `ysg-box-utl/...`
  in a quoted example, not a call: the one false positive of the default
  pattern on sat. It goes away when Y4 moves or drops that skill.
- So on sat every runtime dependency is a rendered `~/.claude` file or a
  `.bashrc` line: lanes Y4 (render), Y10 (completion) and the S1..S3 lanes
  cover them; sat needs no cron or link move.

Output, users/homes/engine replaced by this spec's placeholders (`YB:` =
`<engine>/ysg-box-orc/src/bash/features/`):

```text
home	<agent-user>	~<agent-user>/.bashrc:106	[ -r "<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash" ] && . "<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash"
home	<agent-user>	~<agent-user>/.claude/commands/signed-prompt.md:48	bash YB:directive/scripts/directive-session.sh --status
home	<agent-user>	~<agent-user>/.claude/commands/signed-prompt.md:56	bash YB:directive/scripts/directive-session.sh --minutes 60
home	<agent-user>	~<agent-user>/.claude/commands/signed-prompt.md:70	bash YB:directive/scripts/directive-sign.sh --reply-to sat <target> "<the owner's literal text>"
home	<agent-user>	~<agent-user>/.claude/skills/graft/SKILL.md:63	> "The index shows 3 call sites in `ysg-box-utl/src/bash/run/`. It only covers shell and
home	<agent-user>	~<agent-user>/.claude/skills/tmux-color/SKILL.md:31	bash YB:tmux-windows/scripts/tmux-window-color.sh --agent <YOUR-AGENT-ID> "$ARGUMENTS"
home	<box-user>	~<box-user>/.bashrc:113	[ -r "<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash" ] && . "<engine>/ysg-box-utl/lib/bash/completions/run.completion.bash"
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:117	(`sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh --from AGY-01 CLE-04 "…"`) — allowed by the
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:137	| `YB:spawn-agents/scripts/next-agent-id.sh` | Allocate the next agent id from registry.tsv and CLAIM its inbox dir 
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:138	| `YB:spawn-agents/scripts/spawn-agy.sh` | Window command: worktree (if git), inbox dirs, restore stub, launch as ai
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:139	| `YB:spawn-agents/scripts/inbox-send.sh` | The file based inbox protocol sender (file + poke) |
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:140	| `YB:spawn-agents/scripts/riname.sh` | Rename window to `AGY-0n <title>` |
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:150	YB:spawn-agents/scripts/next-agent-id.sh --kind agy)
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:169	(`YB:spawn-agents/tests/test-next-agent-id.sh`,
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:195	S=YB:spawn-agents/scripts
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:219	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/agy-spawn.md:97	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:138	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:178	sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh \
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:197	YB:spawn-agents/scripts/next-agent-id.sh --kind claude)
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:216	(`YB:spawn-agents/tests/test-next-agent-id.sh`,
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:223	scripts in the engine's spawn-agents feature (`YB:spawn-agents/scripts/`):
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:257	S=YB:spawn-agents/scripts
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:321	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:408	YB:mcp-bot/scripts/mcp-start.sh`, an entry in `<agent-user>`'s `~/.claude.json`) drives a
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:413	`ysg-box-orc/src/bash/features/mcp-bot/scripts/mcp-start.sh`) therefore gives **each agent its
home	<box-user>	~<box-user>/.claude/commands/claude-spawn.md:441	MCP_BOT_AGENT_ID=CLE-07 sudo -u <box-user> -H --preserve-env=MCP_BOT_AGENT_ID YB:mcp-bot/scripts/mcp-start.sh
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:114	(`sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh --from GRK-01 CLE-04 "…"`) — allowed by the
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:122	| `YB:spawn-agents/scripts/next-agent-id.sh` | Allocate the next agent id from registry.tsv and CLAIM its inbox dir 
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:123	| `YB:spawn-agents/scripts/spawn-grok.sh` | Window command: worktree (if git), inbox dirs, restore stub, launch as a
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:124	| `YB:spawn-agents/scripts/inbox-send.sh` | The file based inbox protocol sender (file + poke) |
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:125	| `YB:spawn-agents/scripts/riname.sh` | Rename window to `GRK-0n <title>` |
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:135	YB:spawn-agents/scripts/next-agent-id.sh --kind grok)
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:154	(`YB:spawn-agents/tests/test-next-agent-id.sh`,
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:180	S=YB:spawn-agents/scripts
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:203	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/grok-spawn.md:94	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:101	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:121	(`sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh --from QWN-01 CLE-04 "…"`) — allowed by the
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:141	| `YB:spawn-agents/scripts/next-agent-id.sh` | Allocate the next agent id from registry.tsv and CLAIM its inbox dir 
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:142	| `YB:spawn-agents/scripts/spawn-qwen.sh` | Window command: worktree (if git), inbox dirs, restore stub, launch as a
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:143	| `YB:spawn-agents/scripts/inbox-send.sh` | The file based inbox protocol sender (file + poke) |
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:144	| `YB:spawn-agents/scripts/riname.sh` | Rename window to `QWN-0n <title>` |
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:154	YB:spawn-agents/scripts/next-agent-id.sh --kind qwen)
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:173	(`YB:spawn-agents/tests/test-next-agent-id.sh`,
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:19	`<engine>/ysg-box-doc/doc/md/feature/spawn-agents/qwen-setup.md`. Two modes, selected by the first argument:
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:199	S=YB:spawn-agents/scripts
home	<box-user>	~<box-user>/.claude/commands/qwen-spawn.md:223	SEND=YB:spawn-agents/scripts/inbox-send.sh
home	<box-user>	~<box-user>/.claude/commands/riname.md:18	bash YB:spawn-agents/scripts/riname.sh --agent <YOUR-AGENT-ID> "$ARGUMENTS"
home	<box-user>	~<box-user>/.claude/commands/signed-prompt.md:48	bash YB:directive/scripts/directive-session.sh --status
home	<box-user>	~<box-user>/.claude/commands/signed-prompt.md:56	bash YB:directive/scripts/directive-session.sh --minutes 60
home	<box-user>	~<box-user>/.claude/commands/signed-prompt.md:70	bash YB:directive/scripts/directive-sign.sh --reply-to sat <target> "<the owner's literal text>"
home	<box-user>	~<box-user>/.claude/commands/spawn-an-agent.md:84	sudo -u <box-user> bash YB:spawn-agents/scripts/inbox-send.sh CLE-03 "the message"
home	<box-user>	~<box-user>/.claude/commands/tmux-close-window.md:18	bash YB:spawn-agents/scripts/tmux-close-window.sh $ARGUMENTS
home	<box-user>	~<box-user>/.claude/skills/exit-clean/SKILL.md:199	bash YB:spawn-agents/scripts/tmux-close-window.sh --defer --agent <YOUR-AGENT-ID>
home	<box-user>	~<box-user>/.claude/skills/exit-clean/SKILL.md:40	bash YB:spawn-agents/scripts/kill-your-self-report.sh 2>/dev/null || true
home	<box-user>	~<box-user>/.claude/skills/exit-clean/SKILL.md:43	bash YB:spawn-agents/scripts/tmux-close-window.sh --defer --agent <YOUR-AGENT-ID>
home	<box-user>	~<box-user>/.claude/skills/graft/SKILL.md:63	> "The index shows 3 call sites in `ysg-box-utl/src/bash/run/`. It only covers shell and
home	<box-user>	~<box-user>/.claude/skills/kill-your-self/SKILL.md:164	bash YB:spawn-agents/scripts/tmux-close-window.sh --defer --agent <YOUR-AGENT-ID>
home	<box-user>	~<box-user>/.claude/skills/kill-your-self/SKILL.md:31	`YB:spawn-agents/scripts/kill-your-self-report.sh`  
home	<box-user>	~<box-user>/.claude/skills/kill-your-self/SKILL.md:35	`YB:spawn-agents/scripts/tmux-close-window.sh --defer --agent <YOUR-AGENT-ID>`
home	<box-user>	~<box-user>/.claude/skills/kill-your-self/SKILL.md:71	bash YB:spawn-agents/scripts/kill-your-self-report.sh 2>/dev/null || true
home	<box-user>	~<box-user>/.claude/skills/login-to-claude/SKILL.md:35	sudo -u <box-user> bash YB:claude-login/scripts/claude-login-cli.sh --status
home	<box-user>	~<box-user>/.claude/skills/login-to-claude/SKILL.md:42	sudo -u <box-user> bash YB:claude-login/scripts/claude-login-cli.sh
home	<box-user>	~<box-user>/.claude/skills/tmux-color/SKILL.md:31	bash YB:tmux-windows/scripts/tmux-window-color.sh --agent <YOUR-AGENT-ID> "$ARGUMENTS"
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:27	sudo -u <box-user> bash YB:wa-bot/scripts/wa_start.sh
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:44	- Attach-and-send script: `YB:wa-bot/scripts/wa_send.py`
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:45	- One-time launcher: `YB:wa-bot/scripts/wa_start.sh`
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:60	sudo -u <box-user> bash -c "\$HOME/.local/wa-bot/venv/bin/python YB:wa-bot/scripts/wa_send.py --to '+<country><number>' --m
home	<box-user>	~<box-user>/.claude/skills/whatsapp-send-msg/SKILL.md:64	sudo -u <box-user> bash -c "\$HOME/.local/wa-bot/venv/bin/python YB:wa-bot/scripts/wa_send.py --to 'FirstName LastName' --m
INFO users: <box-user> <agent-user> root; pattern: ysg-box(-[a-z]+)?/|/opt/<box-user>/
FAIL 70 dependency row(s) on the ysg-box engine (one per row above)
```

## 3. Inventory with decisions

Decision: **move** (copy into csi-spl, repoint, then delete the engine use),
**replace** (an existing csi-spl file already does it: repoint only),
**drop** (not a spool dependency, or dead), **keep** (guard/prose in csi-spl).

| item | used by | target in csi-spl | decision | risk |
|---|---|---|---|---|
| C1 save-sessions | boot restore | `csi-spl-orc/src/bash/features/box-sessions/scripts/save-sessions.sh` + state `/var/csi/csi-spl/box-sessions/` | move | high: a gap means the next reboot restores nothing |
| C2 sessions-boot | boot restore | `.../box-sessions/scripts/sessions-boot.sh` | move | high |
| C3, C4 graft cron | graft index | `csi-spl-orc/src/bash/features/graft/scripts/graft-cron.sh` | move (Q1: move) | low |
| the crontab lines themselves | C1..C4 | a named action `do_install_box_crons` writing marked lines from a csi-spl manifest | move | medium: the crontab is shared with other projects; edit only marked lines |
| L1 mcp-start.sh (firefox) | every agent's browser MCP | `csi-spl-orc/src/bash/features/mcp-bot/scripts/mcp-start.sh` | move | high: a broken link silently drops the MCP server |
| L2 mcp-start-chrome.sh | every agent's browser MCP | existing `csi-spl-orc/.../mcp-bot/scripts/mcp-start-chrome.sh` | replace | medium: diff the two first |
| L3 wa-bot | WhatsApp | - | drop from spool (Q2: yes); stays in ysg-box | none |
| L4, L5, H1 graft skill/rule/wrapper | agents | `csi-spl-orc/src/bash/features/graft/{scripts/graft-safe.sh,assets/}` installed by `install.sh` | move (Q1: move) | low |
| L6, L7 tmux links | nothing live | - (`install.sh` already ships the tmux snippet) | drop: remove the links, point `~<agent-user>/.tmux.conf:155,160` at the csi-spl snippet | low |
| H2 run completion | humans | `csi-spl-orc/lib/bash/completions/run.completion.bash`, sourced from `.bashrc` by an `install.sh` step | move (Q3: no, do not drop) | low |
| H3 wifi-up | personal | - | drop from spool (personal, like Q4) | none |
| H4 directive / `/signed-prompt` | cross-box owner directives | `csi-spl-orc/src/bash/features/directive/` + `spawn-agents/assets/commands/signed-prompt.md` | move | medium: signing key handling; the key stays out of git |
| H5 tmux-color | `/tmux-color` | `spawn-agents/scripts/tmux-window-color.sh` + `assets/skills/tmux-color` | move | low |
| H6 CLAUDE.md fragments + settings | every agent | `csi-spl-orc/src/bash/features/spool-install/assets/claude/{claude-md,settings}/` rendered by `install.sh` | move the fleet fragments (spawn, cross-lane, run-as-agent-user, push-and-deploy, spool-mirror settings); the personal ones (Slack, HTML docs, doc-hub) stay outside csi-spl (Q4: yes) | high: a half-rendered CLAUDE.md changes every agent's rules |
| H6 skills paste-html-into-chrome, spec-kit-tasks | agents | `spawn-agents/assets/skills/` | move | low |
| S1..S3 satellite clone + apply | sat provisioning | role 05 reads users from `csi-spl-cnf`; role 07 runs `install.sh` only | move | medium: re-provision test on a throwaway VM |
| S4 render-yield.sh | S3 workaround | - | drop once S3 is gone | low |
| S5, S6 | tests of S3/S4 | rewritten to assert the engine is NOT cloned | move | - |
| S7..S11 | guards | - | keep, and widen (section 7) | - |
| S12..S15 | comments | - | keep | - |
| state dir | C1/C2 | `/var/csi/csi-spl/box-sessions/` | move (copy the last snapshot once) | medium |

## 4. Migration lanes

Small and disjoint. None touches spec 068's files (`csi-spl-doc/specs/068-peer-seats/`,
hub claim columns / migrations, peer poll / restart / ensure, `spool-send.sh`,
`asks.sh`, the spawn launchers, `desk-reconcile*`) nor `restore-claude.sh`.
Each lane lands its scripts with a test, then a named install action applies
them to the homes; no lane edits a home or crontab by hand.

| lane | files (new unless said) | test | done when |
|---|---|---|---|
| Y9 gate + probe (first) | `csi-spl-orc/src/bash/run/check-ysg-box-deps.func.sh` (`do_check_ysg_box_deps`, read-only, lists sections 2.2..2.6) | plant one link + one cron line in a sandbox `HOME`/crontab file; it fails naming both | it runs on `<pc box>` and sat; sat's rows go into this spec as v0.2 |
| Y1 mcp-bot | `csi-spl-orc/src/bash/features/mcp-bot/scripts/mcp-start.sh`; an `install.sh` step links `~<box-user>/.local/mcp-bot/*` at csi-spl | `mcp-bot/tests/test-hygiene.sh` + a link test in a sandbox `HOME` | both links resolve into csi-spl; chrome + firefox MCP connect in a fresh agent |
| Y4 claude-config | `spool-install/assets/claude/{claude-md,settings}/`, `install.sh` render step | render into a sandbox `HOME`; diff vs today's `~<agent-user>/.claude/CLAUDE.md` = only the personal fragments | `CLAUDE.md` + `settings.json` carry the `spool-install` marker |
| Y5 skills + commands | `spawn-agents/assets/skills/{tmux-color,paste-html-into-chrome,spec-kit-tasks}`, `assets/commands/signed-prompt.md`, `scripts/tmux-window-color.sh`, `features/directive/` | `spawn-agents/tests/test-hygiene.sh` (no engine path) | all 15 files under `~/.claude/{commands,skills}` carry the marker |
| Y2 box-sessions | `csi-spl-orc/src/bash/features/box-sessions/{scripts/save-sessions.sh,scripts/sessions-boot.sh,tests/}` | save then restore in a private tmux socket and a private state dir | a reboot of `<pc box>` restores every seat from the csi-spl copy |
| Y3 box crons | `csi-spl-orc/src/bash/run/install-box-crons.func.sh` (`do_install_box_crons`) + manifest | dry run prints the diff; touches only `# csi-spl:` marked lines | C1..C4 run from csi-spl paths; `crontab -l \| grep -c '/opt/<box-user>/'` -> 0 |
| Y6 graft (Q1: move) | `features/graft/{scripts,assets}` | the wrapper runs `graft-safe.sh` from csi-spl in a sandbox | H1, L4, L5, C3, C4 point at csi-spl |
| Y7 tmux cleanup | `install.sh` removes engine-pointing `~/.tmux/*` links and repoints `~<agent-user>/.tmux.conf` | a sandbox `HOME` seeded with today's 12 broken links | 0 broken links in either home |
| Y10 run completion (Q3) | `csi-spl-orc/lib/bash/completions/run.completion.bash`; an `install.sh` step replaces the engine `.bashrc` line with a marked csi-spl one | completes `./run -a` for `csi-spl-iac/run` and `csi-spl-orc/run` in a sandbox shell; the `.bashrc` edit is idempotent | `grep -c '/opt/<box-user>/' ~/.bashrc` -> only the personal `wifi-up` line (H3) |
| Y8 satellite | S1, S2, S3, S5, S6; S4 deleted; users into `csi-spl-cnf` | `satellite-ansible.tst.sh`, `satellite-actions.tst.sh` assert no engine clone | sat re-provisions on a throwaway VM with no `<engine>` |

Order: Y9 (the probe, so sat is measured), then Y1, Y4, Y5 (live agent paths),
then Y2+Y3 together (boot), Y6, Y10, Y7, Y8. Y4 and Y5 both edit `install.sh`: run
them in sequence, not in parallel; so do Y6, Y7 and Y10, which also edit it.

## 5. Out of scope

the owner-utility creds backup cron, the four other-project crontab lines,
`~/.claude.json` project history, and any file of spec 068.

## 6. Owner questions - answered

Answered by the owner, HUM-10 at 14:37Z, verbatim: "1. move 2 y 3 n 4 y".

| Q | question | answer | effect |
|---|---|---|---|
| Q1 | graft (the code index tool the agents use): move into csi-spl? | **move** | Y6 is in scope |
| Q2 | wa-bot (WhatsApp send): drop from spool? | **y** | L3 dropped; stays in ysg-box |
| Q3 | `./run` tab completion in `.bashrc`: drop from spool? | **n** | H2 moves: lane Y10 |
| Q4 | personal CLAUDE.md fragments (Slack, HTML docs, doc-hub rules): stay outside csi-spl? | **y** | Y4 moves only the fleet fragments |

No question is open.

## 7. Acceptance check

`do_check_ysg_box_deps` (Y9) runs every section-2 command on the box and lists
the population; it passes only when **each list is empty**, on `<pc box>` and
sat. Then the proof the owner asked for: move `<engine>` and `<overlay>`
aside, reboot, and the fleet comes back (C2's job, now csi-spl's), agents
connect the chrome/firefox MCP, and `/signed-prompt` and `/tmux-color` work.

## 8. Desks under `<agent-user>` (v0.4)

v1.0, 2026-10-22. Editor seat c-156 (draft v0.1 `e55e6de2a`); mistral seat
m-171, verdict GOOD on v0.1 in [its seat file](reviews/seat-mistral-v0.4.md)
(`459f828dc`), which also carries its v1.0 sign-off; its two discrepancies are
folded in 8.2.1 and 8.2.3. Lane
SPL-2849, epic SPL-2151. Docs only: nothing below has been built, installed,
stopped or moved.

### 8.1 What the owner asked (HUM-10, topic `13a90dc3`, verbatim)

> e07ec1c2: "wouldn't it be more rational to have the desk's under the [<agent-user>]
> OS user"

> 533d1e27 (poll answer): "A — Yes: a spec first (panel), then a box-by-box
> move, sat first"

Out of scope (owner): the `box_mode_shared` join refusal on `<pc box>`.

### 8.2 Today, measured

All on csi-spl sha `8bd808cbf` (origin/master at this lane's start), n=1 run
per box, 2026-10-22 ~11:00Z. `<pc box>` was measured locally. sat was
measured over `ssh` with the same read-only probe (owners, modes and counts
only; no key file was opened). `<state>` = `<home of the desk owner>/.local/share/csi-spl/cloud`.

#### 8.2.1 Desk folders, owners, modes

`find <state>/<env>/desk -mindepth 2 -maxdepth 2 -type d -printf '%u:%g %m\n' | sort | uniq -c`

| box | env | desks | workspaces | desk ids | seats | owner:group mode | size |
|---|---|---|---|---|---|---|---|
| `<pc box>` | dev | 6 | 2 | 4 | 3 | 6 x `<box-user>:<box-user> 700` | 131M |
| `<pc box>` | prd | 24 | 10 | 4 | 153 | 24 x `<box-user>:<box-user> 700` | 628M |
| sat | dev | 5 | 4 | 2 | 17 | 5 x `<box-user>:<box-user> 700` | 28M |
| sat | prd | 11 | 10 | 2 | 137 | 11 x `<box-user>:<box-user> 700` | 502M |

- Modes by level (`find <state>/<env>/desk -mindepth N -maxdepth N -type d -printf '%m\n' | sort | uniq -c`,
  re-measured for the mistral seat's 0775 finding): `<state>/<env>/desk/`
  itself and every `<workspace>/` dir are **0775** on both boxes (`<pc box>`
  2 + 10, sat 4 + 10 workspace dirs); every desk below them is **0700**. So a
  desk is closed even though its parents are not; the target (8.3) keeps
  that, and the move sets the parents to 0700 as well since no other user
  needs to list them.
- A file under `<state>` not owned by `<box-user>`
  (`find <state> ! -user <box-user> | wc -l`): **0** on both boxes.
- `<state>` itself: `<box-user>:<box-user> 700` on `<pc box>`, **`775` on sat**.
- One desk = `<state>/<env>/desk/<workspace>/<desk id>/` holding `keys/`
  (0700), `spool/` (0700; one dir per seat, `.hub/` with `hub-run.{pid,log,lock}`,
  `files/` = the attachments, `pins/`), `retired/`, and top-level files
  `pinned`, `answered`, `up-all.lock`, `responder.lock`, `seen-topics`,
  `rebox-seated.txt`, `probe-results.json` (all 0600 except 7 x
  `rebox-seated.txt` 0664 on `<pc box>` and 1 x `responder.lock` 0664 on sat).
- **Keys** (`find <state>/*/desk -path '*/keys/*' -type f -printf '%u:%g %m\n' | sort | uniq -c`):
  `<pc box>` **29**, sat **16**, every one `<box-user>:<box-user> 600`, one
  `box-<desk id>.key` per desk. Contents not read.
- **Attachments** (`<desk>/spool/files/`): `<pc box>` 14 dirs, 914 files;
  sat 7 dirs, 307 files.
- Beside `desk/`, each `<state>/<env>/` holds the sidecar binary `bin/spool`,
  the rendered cnf (`cnf/`, `<env>.env.yaml`), `hub-url`, and operator state
  (tenant root keys, backups, hub operator context, probe logins, e2e and
  perf logs). Only `desk/` and `bin/` are desk state.

#### 8.2.2 Sidecars and who starts them

`ps -eo user,args | awk '/ hub-run$/ {print $1}' | sort | uniq -c`

| box | `spool hub-run` processes | user | live desks / desk dirs |
|---|---|---|---|
| `<pc box>` | 12 | 12 x `<box-user>` | dev 1/6, prd 11/24 |
| sat | 10 | 10 x `<box-user>` | dev 0/5, prd 10/11 |

sat reproduces the dispatcher's figure (cac723f1: "10 sidecars run as the box
user").

Starters, `crontab -u <user> -l | grep -c desk-reconcile`:

| starter | `<pc box>` | sat |
|---|---|---|
| `<box-user>` crontab `# csi-spl:desk-reconcile{,-prd}` (every 3 min, dev and prd) | 2 | 2 (in the count of 4) |
| `<box-user>` crontab `# csi-spl:desk-reconcile{,-prd}@boot` | 2 | 2 (in the count of 4) |
| `<agent-user>` crontab, any `desk` line | 0 | 0 |
| systemd units (system + user) starting a sidecar | 0 | 0 (the one hit on sat is the `/var/spool-hub` mount) |

The chain: `desk-reconcile-cron.sh` -> `do_spl_desk_up_all`
(`spl-desk-up-all.func.sh:87`) -> `do_spl_desk_up` (`spl-desk-up.func.sh:62`)
-> `spl_desk_detach ... spool hub-run` (`spl-desk-up.func.sh:463`). Other
callers of `do_spl_desk_up` start a sidecar on demand: `spool-agent.sh:268`,
`spool-mcp.sh:114` (`--seat`), `spl-desk-check.func.sh:255`,
`spl-desk-rebox.func.sh:222`, `spl-desk-up-boxes.func.sh:113,116`,
`spl-dispatch-setup.func.sh:443`, `spl-responder-sweep.func.sh:137`,
`spl-pool-ctl.func.sh:257`. Each runs as whoever calls it, so it lands in
**that user's** `$HOME` (`spl-cloud-cnf.func.sh:99`:
`SPL_STATE_DIR="${SPL_STATE_DIR:-$HOME/.local/share/$SPL_ORG_APP/cloud/$ENV}"`).
`do_spl_desk_install_service` installs only the cron line, by design (its
header: no `loginctl enable-linger`, no root unit).

The prd reconcile lines also pass the hub roster check a probe login (two
files under `<box-user>`'s `<state>/prd/`) for `DESK_HUB_CHECK` (stranded-box
repair, `spl-desk-up-all.func.sh:61-69`).

#### 8.2.3 Who reaches a desk through `sudo -u <box-user>`

The box user is resolved once: `SPOOL_BOX_USER` = owner of `$SPOOL_ROOT`
(`spool_env_resolve` in `spool-env.inc.sh`), or the owner of the orc checkout
(`spool-agent.sh:102`); the MCP reads `SPOOL_MCP_BOX_USER` from
`~<agent-user>/.config/spool-mcp/env` (both boxes: `=<box-user>`, serve half
`~<box-user>/.local/share/csi-spl/mcp/spool-mcp.sh`).

Since SPL-5609 (2026-11-15): a desk sidecar runs with `SPOOL_ROOT` = the desk
spool, which is owned by the DESK user once the desks move (8.3). So when
`SPOOL_FLEET_ROOT` names a directory, the box user is that directory's owner,
not the desk spool's. Before this, every desk sidecar on a moved box took the
desk user, looked for panes on that user's tmux server, found none, and typed
no channel post into any seat. It was measured on prd on 2026-11-14 as 3 of 3
owner posts in a topic seat's own topic, each in its desk inbox within 0.2 s
and none typed. Test: `spawn-agents/tests/test-spool-env-desk-box-user.sh`.

`git grep -n -E 'sudo[^|;]*-u "?\$\{?[A-Za-z_]*(BOX_USER|...)' 8bd808cbf` over
non-test `.sh`/`.py` -> **29 lines in 22 files**. Classified by reading each:

| class | lines | sites |
|---|---|---|
| **reaches a desk** (desk tree or box key) | **10** | `spool-agent.sh:118,127` (seat discovery, `do_spl_desk_up`); `spool-mcp.sh:153` (every agent's spool MCP); `spool-fleet.inc.sh:125` (cross-machine relay: "the desk tree and its box key are the box user's (0700)"); `spool-send.sh:158` (topic-kind probe on every send); `agent-id-retire.sh:224` (seat drop); `asks.sh:149`, `lane-map.sh:98`, `lane-issue.inc.sh:224`, `spawn-window.sh:396` (`./run` actions that sign to the hub with the desk) |
| tmux server (stays `<box-user>`) | 7 (6 calls + 1 comment; with the 10 above, the 17 the mistral seat counted) | `spool-env.inc.sh:475`, `spool-mcp.sh:126`, `tmux-close-window.sh:228`, `tmux-sort-windows.sh:74`, `tmux-window-color.sh:84`, `spl-watchdog.func.sh:435` (socket dir), and `tmux-close-window.sh:43` (comment) |
| printed instructions | 6 | `spl-dispatch-setup.func.sh:329,336` (`do_spl_desk_reply` / `do_spl_take` as the box user: **desk**); `spl-{dispatch,lane,orch}-rotate`, `spl-role-failover` ack lines (rotation, not desk) |
| seed / prompt text | 6 | `spawn-core.inc.sh:314,319,336`, `spawn-chain-core.inc.sh:75,77`, `gc-session.sh:44` (the git-as-box-user rule; not desk) |

One hop goes the other way: `spl-desk-session-upload.func.sh:118`
(`sudo -n -u <agent-user>`, the desk owner reading an agent's session).

Desk paths derived from a home, not from the box user variable
(`git grep -n 'local/share/csi-spl' 8bd808cbf`, non-test, desk sites only):
`agent-id-rename.sh:72`, `role-seat-switch.sh:55`, `desk-seat-drop.sh:55`,
`agent-id-retire.sh:221`, `spool-agent.sh:111`, `spool-fleet-relay.sh:78`,
`spool-topic-kind.sh:41`, `topic-text.sh:59`, `spool-mirror.py:488-491`,
`agent-mirror-check.py:137-139`, `spl-desk-reply.sh:82,91,106-107`,
`spool-mcp.sh:108,158` (relative to the serve half's install dir),
`spl-cloud-cnf.func.sh:99`. 18 files name the root in all; the others are
blog, lde, standby-bench, purge-undo and IAM state, not desks.

So yes: every agent post, MCP call and seat change crosses one
`sudo -n -u <box-user>`, and only the `[ "$(id -un)" = "$SPOOL_BOX_USER" ]`
fast paths already in those files avoid it.

#### 8.2.4 Default desk of the spool MCP

`spool-mcp.sh:86-89, 175-197`: env from the argument (`spool-prd` -> `prd`),
desk id = `SPOOL_DESK_BOX` (env, else `/var/spool-hub/box.env`; both boxes
set it), workspace = the one seat, else `SPOOL_FLEET_TENANT` (set on sat
only), else the first seated, else the first with a live sidecar.

#### 8.2.5 Not a desk, unchanged by this section

`/var/spool-hub` (`<box-user>:spool-agents 2770` on both; the local spool),
the tmux server, the git checkouts (`/opt/csi/csi-spl`, the desk-cron
checkout), the other csi-spl crontab lines, operator state. spec 108 boxes
(one workspace, its own OS user, `spl-box-workspace.func.sh`) already run
their desk under a per-workspace user and are out of scope: neither box has a
claim.

### 8.3 Target

- **One new box key, `SPOOL_DESK_USER`**, in `/var/spool-hub/box.env`
  (added to `SPOOL_BOX_ENV_KEYS`, `spool-env.inc.sh:292`). Unset = today
  (`SPOOL_BOX_USER`), so every build row lands with no behaviour change, and
  the per-box cutover is the one line that flips it to `<agent-user>`.
- **One resolver each side**: `spool_desk_user` / `spool_desk_state` in
  `spool-env.inc.sh` (scripts) and `spl_desk_state_root` in
  `spl-cloud-cnf.func.sh` (`./run`). The state root is
  `<home of SPOOL_DESK_USER from getent>/.local/share/<org-app>/cloud/<env>`,
  never a literal path. A desk keeps its relative layout:
  `<state>/<env>/desk/<workspace>/<desk id>/{keys,spool,retired,...}`; desk
dirs 0700 as today, `desk/` and `<workspace>/` 0700 (today 0775).
- **Sidecar user** = `SPOOL_DESK_USER`. With it = `<agent-user>`, the
  existing same-user fast paths fire and agents reach their desk with **no
  sudo**.
- **Moves to `<agent-user>`**: `<state>/<env>/desk/` (whole), `<state>/<env>/bin/spool`
  (rebuilt by `do_spl_desk_up`, not copied), a fresh cnf render
  (`do_spl_desk_cnf`), the MCP serve half, and the 4 `desk-reconcile` crontab
  lines (2 periodic, 2 `@reboot`). The prd probe login gets a 0600
  `<agent-user>` copy for the hub check (named by role in logs, never by
  content).
- **Keys**: copied with the desk, `keys/` 0700, each `box-<desk id>.key`
  0600, owner `<agent-user>`. The key identifies the desk to the hub, so the
  hub sees the same box: no re-pin, no new key. Never in git, never in a log
  or a post: the move action names keys by count and mode and compares
  `sha256` source vs copy as a yes/no, never printed. A new desk after the
  cutover still needs `ROOT_KEY_JSON` once; the operator hands it on stdin
  (row B7).
- **What `<box-user>` keeps**: the tmux server and socket, `/var/spool-hub`,
  its crontab's other csi-spl lines, the checkouts, all operator state under
  its `<state>/<env>/` (tenants, root keys, backups, hub operator context,
  probe logins), the moved-aside desk copies until 8.4 step 6, its own
  Claude login, and read access to the desks through
  `sudo -u <agent-user>` (its sudoers rule). The human's own `claude`
  sessions (`SPL-2112` minted ids) hop the other way:
  `SPOOL_MCP_BOX_USER` becomes the desk user, `<agent-user>`.

#### 8.3.1 Where a `./run` caller looks for a desk (SPL-4536)

`SPL_STATE_DIR` is the CALLER's state root (`$HOME/...`): the operator state
stays there, the desks do not. Every `./run` reader and writer of a desk takes
its path from ONE resolver, `spl_desk_dir <workspace> <desk id> [env]`
(`csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh`), never from
`$SPL_STATE_DIR/desk`. A walker over many desks uses `spl_desk_glob '<glob>'`,
the same roots in the same order. The roots (`spl_desk_roots`), first hit wins:

1. `SPL_STATE_DIR` (this `ENV`), else the caller's own root: every desk that
   has not moved is found exactly as before.
2. the desk user's root (`SPOOL_DESK_USER`, `spl_desk_state_root`).
3. the agent user's and the box user's (`SPOOL_AGENT_USER` of `box.env`,
   `SPOOL_BOX_USER`, else the checkout's owner): `do_spl_desk_move` moves desk
   by desk and writes `SPOOL_DESK_USER` only once all moved, so a half-moved
   box holds desks under both users, either way round.

With no `[env]` argument the env is `spl_desk_env`: `ENV`, else the env of the
`SPL_STATE_DIR` that `do_spl_desk_cnf` set (`<root>/cloud/<env>`). Lane-map and
the dispatch lease run `ENV=<env> do_spl_desk_cnf`, so their shell has no `ENV`.
On 2026-11-01 the ask book read `hub: off` on prd for that reason
(`FATAL spl_desk_dir: ... env are required`).

Not found: it prints the caller's path (where `do_spl_desk_up` seats a new
desk) and returns 1, and the caller keeps its own `run do_spl_desk_up` FATAL.
The desk user's root, when the caller cannot enter it (`drwx------`, never
loosened), may hold the desk: it returns 3, prints no path, and the refusal
names that user and the fix, `run this ./run action as <agent-user> (sudo -n
-u <agent-user> env HOME=<its home> ./run -a <action>)`. Every caller returns
on 3, the creators (`do_spl_desk_up`, `do_spl_desk_up_all`, `do_spl_desk_pin`,
`do_spl_desk_rebox`) included, so no twin desk is seated under the caller and
no second `no desk for` line points at the wrong fix. The agent user's and the
box user's roots are best-effort: one the caller cannot enter is skipped and a
missing desk still returns 1 (the box user's `.local` is 0700 on a moved box,
and the desk user must still seat new desks).

The lane issue step of `spawn-window.sh` hops before it calls
`do_spl_lane_issue`, so it must pick the user first (SPL-4560). With no
`SPOOL_DESK_USER`, `li_desk_hop` (`lane-issue.inc.sh`) takes the desk the
action will use (`li_desk_where`: the brief's `Workspace:` map row, else the
lease's env and tenant and this box's desk box) and hops to the owner of the
first root in `spl_desk_roots` order that holds it, asking a root it cannot
enter with `sudo -n -u <its user> test -d`. No root holds it: the hop to the
box user, as before. With `SPOOL_DESK_USER` set nothing changes. On
2026-11-01 a `Workspace: csi-rel` brief failed launch exit 12 three times
(`FATAL no desk for c-002 on <box> in csi-rel`): its desk sat under
`<agent-user>`, the action ran as `<box-user>`. Test:
`csi-spl-orc/src/bash/tests/desk-user-hops.tst.sh` case 5.

`do_spl_desk_reply` hops for itself on such a box, because the command a
dispatcher's brief teaches names `<workspace>` as a placeholder, so no fixed
`sudo -u` prefix fits every workspace (SPL-4938). With no `SPOOL_DESK_USER`,
when `spl_desk_moved_to` reads the desk pinned under another root and not under
the caller's, the action re-runs once as that root's user with its HOME; its
exit code and output are that run's. `do_spl_take` posts through the reply, so
it needs no hop of its own, and the taught commands stay as they are. It reads
`pinned`, not "a root holds the dir": on 2026-11-07 sat's `<box-user>` root
held unpinned stubs of two workspaces' desks with a mailbox, where a
reply would be written and no sidecar would flush it. An unpinned copy under
another root gets no hop. It hops with `SPOOL_DESK_USER` set too (SPL-4985,
8.4.4): the fleet loop's owner page runs it as `<box-user>` after
`MOVE_CMD=switch`. Test: `desk-user-hops.tst.sh` cases 6 and 13.

sudo drops the environment, so the hop (`spl_desk_action_hop`,
`csi-spl-orc/lib/bash/funcs/spl-desk-moved.func.sh`) passes by name every
`DESK_*` variable, `ENV`, `TENANT_ID`, `DRY_RUN`, `SPOOL_ROOT`,
`SPOOL_BOX_ENV`, `RUN_STDOUT_IS_DATA` and the names its caller lists.
`do_spl_desk_reply` and `do_spl_desk_post` hop with the inputs of a **Live**
post's proof that are no `DESK_*` (`spl_desk_live_hop`): `LIVE_REPO`,
`LANE_WT`, `LANE_REMOTE`, `LANE_BRANCH`, `LANE_ENVS`, `LANE_FETCH_SCRIPT`.
The callers name them, not the hop, since `LANE_*` means other things to other
hopped actions (SPL-5824: on 2026-11-17 a **Live** post with `LIVE_REPO` set
hopped without it and was refused "none of the body's hex words is a commit").
Test: `desk-user-hops.tst.sh` cases 6 and 7.

`do_spl_dispatch_setup` hops the same way (SPL-7424). When no workspace is
pinned for this desk box in any root the caller can enter, `SPL_STATE_DIR`
and `DISPATCH_TENANTS` are unset, and the desk user (`DISPATCH_DESK_USER`,
else `SPOOL_DESK_USER`, else `SPOOL_AGENT_USER`) is another user whose state
root the caller cannot enter, the action re-runs once as that user with its
HOME (`spl_dispatch_setup_hop`), passing the caller's exported `DISPATCH_*`
and `LEASE_*` by name. Why: the dispatcher rotation's HEAL runs the setup as
`<box-user>` from cron; after sat's desks moved to `<agent-user>` (0700) it
ended "FATAL no workspace" on every run from 2026-11-14 (379 HEAL FAIL lines
by 2026-12-07), so a dead master dispatcher was never respawned. Test:
`csi-spl-orc/src/bash/tests/dispatch-setup-check.tst.sh` case 13.

A post with nowhere to go is refused (SPL-5115): when the caller's copy is an
unpinned stub with no live sidecar and no pinned copy can be hopped to,
`do_spl_desk_reply` and `do_spl_desk_post` (so `do_spl_fleet_notice` too) end
FATAL, rc 1, nothing sent, in a dry run as well (`spl_desk_undelivered_refuse`).
`spool send` only writes the outbox, so the post used to sit there with rc 0.
A pinned desk with its sidecar down is still accepted, but a restart is
promised only for a sidecar that died with the box: the box user's unpaused
tick re-runs `do_spl_desk_reseat_dead` as each other desk user
(`DESK_RESEAT_OTHERS=1`, `sudo -n`; SPL-5210), and that run re-seats only the
pinned desks it owns whose `hub-run.pid` predates the boot. A sidecar that
dies later under a user with no reconcile of its own stays down until a hand
re-seat. Tests: `desk-user-hops.tst.sh` case 14, `desk-reseat-dead.tst.sh`
cases 4e and 4f.

So a desk under `<agent-user>` is **readable only by `<agent-user>`**: a
`<box-user>` cron that reads or posts through a moved desk keeps failing,
now with that refusal instead of a bare `no desk for`, until it runs as the
desk user. Rows of `cnf/box-crons/box-crons.manifest` that reach a desk
(SPL-4536 inventory, first desk access): `issue-close-landed`, `qas-ci-accept`,
`owner-digest`, `topic-status-card`, `vendor-terms-check` (the desk issue
leg, `spl-desk-issue.func.sh`), `archived-seats-free`, `weekly-limit-alert`,
`zombie-topics`, `token-burn` (`spl_lane_init`, `spl-lane-map.func.sh`),
`file-streams` (when enabled). Moving those lines to the desk user's crontab,
or hopping them with `sudo -n -u <agent-user>`, is a separate row and an
owner decision; this row moves no crontab.

**The fleet lease's tenant copies (SPL-5120).** The loop runs as the box user,
so `spl_desk_glob` cannot see a desk under the desk user's `0700` root and the
copies had stopped for every moved tenant (sat 2026-11-08, read-only: 0 of
21072 dial lines for any tenant but t1). `spl_fleet_mirror_pins` lists such a
root through its owner, one hop per root under `LEASE_HOP_TIMEOUT`; a hop that
fails is logged once per root (`COPY-ROOT-UNREAD`) until it lists again. A pass runs
off the loop thread (`spl_fleet_mirror_bg`, one per role by `flock`), after the
role's own write, so a slow or hung tenant cannot delay that write
(`LEASE_STALE` is 180 s). A pass still running skips the next; the next won
write makes it up. Measured on sat at 82cea0a5e: read through the hop p50 258
ms (n=20) to 540 ms (n=60, the same dial under `./run`), a located dial 137 ms
(n=20), the locate 94 ms (n=20), a real write 114..131 ms (n=3).

**The lease reads its own env's desks (SPL-5390).** Both desk-reconcile crons
(`ENV=dev` and `ENV=prd`) run the lease ensure, so the prd loop can be started
by the dev tick and keep `ENV=dev` for its whole life. `spl_desk_env` reads `ENV`
first, so every locate searched the dev roots: no pinned t1/sat there, and the
fallback was the box user's prd path. On sat the loop started that way at
2026-11-09T10:12:12Z (the dev cron's `cron.out`). From the move of prd t1/sat
(2026-11-10 05:39Z) until a restart at 15:58Z, every dial was rc=78 `no private
key for sat` and the gate read `desk: no hub-run sidecar in <box-user prd path>`
(n=1 loop). Until the move the bug did not show: the box user's own pinned desk
is found before any env is read. `spl_fleet_desk_at` and `spl_fleet_mirror_pins`
now pass `spl_fleet_env` (`LEASE_ENV`, else `spl_desk_env`) to the desk
resolvers, so the loop needs no `SPOOL_DESK_USER` or `ENV` in its environment.
Test: `dispatch-lease-moved-desk.tst.sh` case 13.

#### 8.3.2 Desk rows run in the desk user's crontab (SPL-4558)

A row of `cnf/box-crons/box-crons.manifest` carries a sixth field, `as`:
empty for the box user's crontab, else the desk the job reaches: `desk` (the
box's own desk, `<SPOOL_FLEET_TENANT>/<SPOOL_DESK_BOX>`), `desk:rsp` (the
responder desk, `<SPOOL_FLEET_TENANT>/<SPOOL_RSP_BOX>`) or `desk:any` (the desk
roots only, no one desk). A row is marked when its job reaches a desk: a call
path from its cron script ends in `spl_desk_dir`, `spl_desk_glob` or
`spl_desk_roots`.
`csi-spl-orc/src/bash/tests/box-crons-desk-reach.py` measures it from the code
and prints the path; `install-box-crons.tst.sh` (case 7) fails when a mark and
the measurement disagree. On 2026-11-01 it marks the 10 rows of 8.3.1.

`do_install_box_crons` puts a marked row into the crontab of the user whose
state root holds the `pinned` file of the desk it reaches: the running (box)
user or the desk user (`BOX_CRONS_DESK_USER`, else `spl_desk_user`, the
`SPOOL_DESK_USER` of `box.env`), whose crontab it writes through
`sudo -n crontab -u <desk user>`. The desk user alone never moves a row: on
sat on 2026-11-01 `t1/sat` was still under the box user and `t1/sat-rsp`
under the desk user, and an install by the desk user alone (14:55Z) moved the
`t1/sat` rows away from their desk (weekly-limit-alert, archived-seats-free,
topic-status-card went rc=1; token-burn pushed nothing). No pin under either
user, or `desk:any`: the row stays in the crontab that holds it, with a
`WARN`. A row whose line is already there, unchanged, keeps its place, so a
re-run plans nothing. It writes the desk user's crontab first: refused, the
box user's still holds every row. No desk user, or the running user is the
desk user: one crontab, as before.
The desk roots stay 0700. The logs and locks stay under `/var/csi/csi-spl`,
whose dirs are group `<box-user>` and setgid, so the desk user (a member of
that group) writes them.

A box where `do_spl_desk_move` has not written `SPOOL_DESK_USER` yet (a
half-moved box) has no desk user for this action: pass
`BOX_CRONS_DESK_USER=<agent-user>`; each row then follows its desk's pin, so
the rows of a desk not moved yet stay with the box user.

### 8.4 Per-box cutover (sat first, then `<pc box>`)

Each box needs the **owner's go** for that box (G-sat, then G-pc). G-pc is
asked only after sat ran 24 h with every check below green. Everything runs
through `do_spl_desk_move` (row B7); nothing by hand.

| step | what | downtime |
|---|---|---|
| 0 | Rows B1..B6 landed and on the desk-cron checkout of that box; `do_spl_desk_move` with `DRY_RUN=1` (the default) prints per desk: source, target, size, key count and modes, live sidecar pid, seats, and the exact order below. The owner's go is asked with that printout. | none |
| 1 | Pause reconcile on that box: the existing `<spool root>/.desk-reconcile.<env>.pause` file (`desk-reconcile-cron.sh:373`). | none |
| 2 | Per desk, one at a time, prd before dev, the dispatch and orchestrator desk (`SPOOL_FLEET_TENANT` / `SPOOL_DESK_BOX`) **last**: stop its sidecar (`do_spl_desk_down`), copy the desk dir to the `<agent-user>` target preserving modes, `chown -R <agent-user>`, verify (file count equal, key sha256 equal, modes as 8.3), rename the source to `desk.moved-<UTC>` beside it, start the sidecar as `<agent-user>` (`do_spl_desk_up`, `DESK_SEATED_ONLY=1`). | that desk only: stop -> start. Target <= 60 s per desk; **estimate, not measured**: the copy is local and the largest env dir is 628M for 24 desks. The first desk on sat measures it, and the action stops if one desk exceeds 120 s. |
| 3 | Proof per desk, before the next one: `do_spl_desk_check` for that desk says live with a hub session (not `down`, not `stranded`). | - |
| 4 | Switch the box: `SPOOL_DESK_USER=<agent-user>` in `box.env`; `do_spl_agent_mcp_install` rewrites `SPOOL_MCP_BOX_USER`; `do_spl_desk_install_service` moves the 4 marked reconcile lines to the `<agent-user>` crontab. | none for desks; each agent's MCP server reconnects (row B5) |
| 5 | Unpause reconcile; one post per workspace (`do_spl_desk_probe`, one seat per workspace, posts and reads it back); `ps` shows every `hub-run` as `<agent-user>`, 0 as `<box-user>`; `do_check_ysg_box_deps` unchanged. | - |
| 6 | After 7 days green, `do_spl_desk_move MOVE_CMD=prune` removes the `desk.moved-*` copies (dry run first). | - |

Open measurement, made in the sat dry run and not assumed here: whether the
hub queues a message for a desk whose sidecar is down, or the sender gets
"Not sent". If it does not queue, step 2 runs in the quietest hour of that
box's history (`do_spl_desk_check` traffic counts) and the owner is told the
minute.

**Rollback**, per desk or the whole box, any time before step 6:
`do_spl_desk_move MOVE_CMD=back` runs the same steps in reverse (stop the
`<agent-user>` sidecar, copy the target back over the `desk.moved-*` source so
messages received since the move are kept, rename, start as `<box-user>`,
check), then clears `SPOOL_DESK_USER` and moves the cron lines back. A desk
whose step 3 fails is rolled back at once by the action, and the box stops
there.

#### 8.4.1 The quiesce window (SPL-4534)

Measured on sat (SPL-4531, desk-cron `5675aa1c3`): 11 of 12 prd desks moved;
the fleet desk failed its verify (`1 file(s) missing in the copy`, `12 file(s)
not in the source`) and rolled back. It is the one desk with local writers
while its sidecar is down, so its spool changed between the copy and the
verify. The verify stays exact (equal lists, equal key digest, modes);
instead the move quiesces the desk for its copy. One exception (SPL-5247):
`spool-mirror.py`'s 60 s dedupe markers `<seat>/.mirror/seen/*` are left out
of both lists; every other file is compared.

- **The marker.** From just before the copy until the new desk's proof
  passes, or the rollback has renamed the source back (R7 W1, below),
  `do_spl_desk_move` keeps `<desk dir>.quiesce` beside the desk dir,
  written as the desk's owner and renewed (mtime) before the start and
  proof. It is outside the tree
  the move copies, so the verify never sees it. It is removed on success, on
  every rollback and on INT/TERM/HUP; a `kill -9` leaves it, and then it is
  ignored once older than `DESK_QUIESCE_MAX_SECS` (default 300 s), so a
  crashed move cannot freeze the desk. The same limit reopens the writers
  of a copy and verify that run past 300 s: safe (the exact verify then
  fails and the desk rolls back), but that move fails; split it with
  `MOVE_DESKS` or raise the limit for it.
- **The target's marker** (SPL-5247). The same marker is written as the
  target's owner beside the target desk dir (`<target desk dir>.quiesce`)
  for the copy and the verify, and lifted before the start (its proof writes
  the target's spool) and on every rollback. A writer that still resolves
  the target's path (on a back, the box user's own agents) waits on it too.
  Found on sat 2026-11-10: a back of prd/t1 failed its verify on 5
  `<seat>/.mirror/seen/` files, pruned mid-copy by a box-user hook running
  on the target path, which no source marker can reach.
- **How long.** The copy starts `DESK_QUIESCE_SETTLE_SECS` (default 2 s)
  after the marker, so a write already under way ends first. The window is
  then the copy, the verify, the rename, the start and the proof: seconds for a desk, never more
  than the move's own `MOVE_MAX_SECS` limit plus the settle in practice, and
  at most 300 s for a writer however long the move takes.
- **What a writer sees.** It waits, polling each second, up to
  `DESK_QUIESCE_WAIT_SECS` (default 120 s), and writes once the marker goes.
  Still held after that: it writes nothing and refuses, exit 75, with
  `... is still held after 120 s (do_spl_desk_move <from> -> <to> <stamp>);
  nothing was written, retry when the move is done` (the spool CLI prints
  the same as `spool: desk quiesced: ...`). One line on stderr says it is
  waiting.
- **A writer that outlives the move** (R7 W1). A writer resolves its spool
  root before it waits, so after a move the root it holds is the old,
  renamed-aside desk; the Store's `MkdirAll` would re-create an orphan desk
  there (and a later `MOVE_CMD=back` refuses: `already exists`). So a writer
  that waited re-checks the desk dir once the marker goes: gone, it writes
  nothing and refuses, exit 75, `... moved <desk> away while this writer
  waited; nothing was written, re-run to resolve the desk's new root` (Go
  `quiesce.Gate`, bash `desk_quiesce_wait`, `spool-mirror.py`
  `quiesce_clear`). After a rollback the desk is back before the marker
  goes, and the writer writes into it. A writer that ignores the marker and
  re-creates the source (an old binary) makes the rollback refuse its rename
  back with `FATAL <src> exists again ...`, the desk kept aside with its
  keys, rather than nest the desk inside it. Not covered: a writer that
  starts after a successful move but before `box.env` names the desk user
  still resolves the old root (as before this change).

The local writers of a desk's spool while its sidecar is down, and which of
them honour the marker (sha of this change's parent `5675aa1c3`):

| writer | writes | honours |
|---|---|---|
| every `spool` box command (`recv` / `recv --ack`, `send`, `edit`, `delete`, `move`, `put-file`, `hub-sync`, ...), so `spl-desk-reply.sh`, `spool-send.sh`, `do_spl_take_auto`, the asks, lane-map and token-burn pushes, the probes; the Store writes are `internal/spool/spool.go:395,425,505` | inbox, outbox, archive, `.hub/` | yes: `runBoxCmd` (`cmd/spool/main.go`) waits before every box command but `tail`, `hub-tail`, `get-file`, `get-dir`, `hub-get-file` |
| the MCP server (`spool mcp`, one per agent session, long-lived) | outbox, archive, files | yes: `spool_send`, `spool_recv`, `spool_put_file` wait (`internal/mcp/mcp.go`, `tools.gate`); `spool_reply` writes a workspace desk it resolves itself and does not |
| `spool-mirror.py` (the claude / grok / agy / qwen / vibe hooks) | `<seat>/.mirror/{seen,turn,topic,last-answer,mirror.log}` | yes: `post_one` waits (`quiesce_clear`), and skips that post when still held; `first_sighting` prunes and writes no `seen/` marker while the marker is live (SPL-5247) |
| `spool_notify_mark_trigger` (`spool-notify.inc.sh`) | `<seat>/.mirror/trigger/*` | yes: it never waits (the notice's latency budget), it writes no trigger while the marker is live |
| the poke retry daemon `spool-poke-retry.sh` (detached, up to `SPOOL_POKE_RETRY_SECS` 1800 s) | removes `<seat>/.pokes/*.poke`, makes `retry.lock` / `retry.pid`, removes `retry.pid` on exit | yes (R7 W2): it waits before its first file (75 when still held), and a sweep is skipped (no entry removed, no exit) while the marker is live |
| the poke log (`spool-poke-queue.inc.sh`, `spool_notice_record`, `spool_show_notice_pane`) | creates `<seat>/.pokes/` and `notices.log` on a seat's FIRST notice, appends after | no: an append changes no file list, its lines after the copy stay in `desk.moved-*`; a seat's first notice in the window adds a file, the verify fails and the desk rolls back |
| `up-all.lock` (`spl-desk-agent-rename.func.sh:90`, the desk up-all) | opens an existing lock file | no: no file is created |
| the seat retire and drop (`agent-id-retire.sh`, `desk-seat-drop.sh`) | move a seat dir to `.retired/` | no: rare, by hand; a race fails the exact verify and rolls back |
| the hub sidecar `hub-run` | inbox, `.hub/` | stopped by the move before the marker |

A writer that does not honour the marker still cannot make the move lose a
file: the exact verify fails and the desk rolls back, as on sat. A spool
binary built before this change does not honour it either: refresh the box's
binaries (`do_spl_spool_refresh`) before the fleet desk's retry.
Test: `csi-spl-orc/src/bash/tests/desk-move.tst.sh` case 12 (a writer that
adds a file every 0.1 s during a slowed copy: FAIL verify without the
quiesce, a clean move with it) and case 13 (a writer that arrives in the
window and writes after it: refused after a clean move, written into the
restored desk after a failed proof, and a re-created source refuses the
rollback's rename; red on d91a4ebea), case 18 (the `seen/` markers: left out
of the verify, not pruned under a marker, a back with a target-side hook;
red on 675236324), `internal/quiesce/quiesce_test.go`,
`cmd/spool/quiesce_gate_test.go`, and
`features/spawn-agents/tests/test-spool-poke-queue.sh` (the daemon in the
window; red on origin/master's daemon).

#### 8.4.2 A reconcile never takes a moved desk back (SPL-4699)

Measured on sat prd 2026-11-03, after the reconcile was unpaused at
10:03Z: the box user's prd reconcile (still the box user's, since
prd/t1/sat stays there) found stub dirs `desk/<ws>/sat/spool/<agent>`
under its own root, left by a writer during the 2026-10-31 moves. It
seated them, minted new box keys for two workspaces' `sat` desks and
t1/sat-rsp (the hub refused them with `bad_sig`), and printed a
`do_spl_desk_pin` line with that key every 5 min. Running that line would
have taken the desk from the agent user's live sidecar.

- **The signal.** `spl_desk_moved_to <ws> <desk id>`
  (`csi-spl-orc/lib/bash/funcs/spl-desk-moved.func.sh`) is asymmetric:
  the desk is moved only when another user's root of `spl_desk_roots`
  holds a pinned `desk/<ws>/<desk id>` (its `pinned` file) AND the
  caller's own copy is not pinned (a stub, or absent). `keys/` proves
  nothing: the box user's reconcile minted keys into the sat stubs. A move
  copies the desk with its `pinned` file, and a rollback or `MOVE_CMD=back`
  sets that copy aside in that user's `desk.moved-*`, so a pinned copy is
  there only while the desk is that user's. A root the caller cannot enter
  is read with `sudo -n -u <user> test -s`, the access `do_spl_desk_move`
  uses. With no sudo rule the result is unknown: one WARN line, and the
  reconcile behaves as before. The `desk.moved-*` marker is not used,
  because the 8.4 step 6 prune removes it and the stub stays. The
  caller's own copy also wins while its sidecar is live.
  - Why asymmetric (R7 review, W1): the agent user runs the reconcile too,
    including at boot, when no sidecar is up yet. A symmetric "another root
    holds the dir" check made the agent user skip its own pinned desk
    because a box-user stub existed, and then nobody served that desk.
- **The skips.** `do_spl_desk_up_tenants`, `do_spl_desk_up_all` and the
  responder box leg (`_spl_desk_up_all_rsp`) log one INFO line for such a
  desk, `desk <id> of <ws> (<env>) lives under <user>'s state root ...`,
  and seat nothing, mint no key and log no FAIL. `spl_desk_pin_check`
  refuses it (rc 1) without a key or a `do_spl_desk_pin` line.
- **Stray dirs** the old reconcile made under the caller's root are left
  in place; the dispatcher decides whether to remove them.

Test: `csi-spl-orc/src/bash/tests/desk-moved-skip.tst.sh` (red on
`35bc30aca`: the moved desk reconciled, a key minted, the pin line
printed; red on the symmetric first version `7a5b6470a`: the agent user's
pinned desk with its sidecar down was skipped, case 1g).

#### 8.4.3 A pause holds moves, not a boot (SPL-4772)

Measured on sat 2026-11-01: the box rebooted at 02:39:12Z while a desk-move
pause (step 1) was fresh. Every desk-reconcile tick skipped every seat step
("no seat step", cron.out 02:42:07Z), so 11 of 12 prd sidecars stayed dead
for ~5 min. The relay from sat to the other box refused sends with rc 3, every sat workspace
seat was deaf, and box-restart pass 2 reported only `rc 1`. The desks were
re-seated by hand between 02:42Z and 02:45Z.

- **The paused tick.** While `.desk-reconcile.<env>.pause` is fresh,
  `desk-reconcile-cron.sh` still runs `do_spl_desk_reseat_dead`
  (`csi-spl-orc/src/bash/run/spl-desk-reseat-dead.func.sh`). Its scope:
  every desk of that env whose `hub-run.pid` was written before the current
  boot and names no live `hub-run`. Such a sidecar died with the box. A move
  stops a sidecar with `do_spl_desk_down`, which removes the pid file, so a
  sidecar stopped by a move is never in this set.
- **As its current user.** A desk is re-seated (`do_spl_desk_up` for its
  first agent, through `spl_desk_box_restart`) only when the caller owns
  the desk dir and the desk is pinned there. Then the run has no root key,
  no join token, no keygen, no pin, no move and no rebox. A desk owned by
  another user is left to that user's tick; a desk that moved (8.4.2) is
  one of those, since its dir belongs to its new user. A desk retired by a
  rebox, an unpinned desk
  and a sidecar that died after the boot are left alone, one line each.
  Live sidecars are never touched. `DESK_PAUSE_RESEAT=0` turns the step off.
- **The after-check.** After its desk pass, `do_spl_box_restart_after` names
  every desk of `BOX_RESTART_DESK_ENVS` (default `dev prd`) whose sidecar is
  still dead. Each one gets an `ERROR dead desk after the restart: env=..
  tenant=.. box=.. user=..` line and a `dead_desk` row in `<utc>.after`, and
  the final ERROR line lists them. This is a new way for a restart to end
  rc 1: a desk that was already dead before the boot and was never stopped
  through `do_spl_desk_down` (a stale `hub-run.pid`) fails every box
  restart until it is re-seated or taken down with `do_spl_desk_down`.

Test: `csi-spl-orc/src/bash/tests/desk-reseat-dead.tst.sh`, cases (a) to (d).

#### 8.4.4 The fleet desk: what must hold before it moves (SPL-4985)

Measured on sat 2026-11-07 with the plan of `do_spl_desk_move` (read-only):
`prd/t1/sat` is the one live desk left under `<box-user>`, 508M, 15 seats. The
full plan lists 9 more: 3 stubs of desks already under `<agent-user>`, `prd/demo`
and 5 dev desks, none with a live sidecar.

- **`MOVE_CMD=switch` writes `SPOOL_DESK_USER`, no desk moves.** A full move run
  stops at its first stub (`already exists: not overwritten`) and would move
  every other desk, so on such a box step 4 had no path through the action.
  `switch` refuses unless the fleet desk is pinned and live under the desk user
  and no desk under the box user has a live sidecar; it names each desk that
  stays. It looks at every desk of both envs, so it refuses `MOVE_DESKS` and
  `MOVE_ENVS`, and it writes no reconcile pause: it leans on what is left of the
  move's 30 min. Acceptance 8.6 item 2 stays unmet for the desks left behind.
- **`MOVE_CMD=unswitch` is its reverse, AFTER a `MOVE_DESKS` rollback.** `back`
  reads the desk user from box.env. In the other order it needs `MOVE_DESK_USER`,
  and a stub at the target refuses it (`already exists`) with box.env already
  reversed and no action that clears the stub. Whether this order stops a stub
  from appearing is not shown: start and proof are stubs in `desk-move.tst.sh`, so
  read the target before `back`. A second `unswitch` is a no-op.
- **A box-user `./run` reaches a moved desk through its owner.**
  `spl_desk_action_hop_to` / `spl_desk_action_hop`
  (`lib/bash/funcs/spl-desk-moved.func.sh`) re-run `do_spl_desk_post`,
  `do_spl_topic_archive`, `do_spl_desk_poll_ack`, `do_spl_lane_issue`,
  `do_spl_spawn_fill`, `do_spl_alert_issue_tick`, `do_spl_epic_reopen`,
  `do_spl_desk_reply` and `do_spl_desk_edit` once as the desk's owner, with or
  without `SPOOL_DESK_USER`. `do_spl_desk_poll_ack` hops once the fleet desk moved, so its
  scan sees every moved workspace. `do_spl_lane_issue` is the end line every lane
  is taught to run as the box user; `do_spl_spawn_fill` has its own cron row, no
  manifest row, so step 4 leaves it in the box user's crontab.
  `do_spl_alert_issue_tick` is started by the asks tick of the fleet loop, which
  stays the box user's; the hopped tick reads the GCP source with the owner's
  HOME, so the owner needs the project key there. `do_spl_epic_reopen` is the
  placer's and the enqueue's reopen of an auto-closed epic (SPL-2558); the
  placer's cron row, like the filler's, has no manifest row.
  The asks tick of the fleet loop pages the owner through `do_spl_desk_reply`
  (the no-orchestrator DM) and clears its `#alerts` posts through
  `do_spl_desk_edit`; without these hops each alert cause posted once and never
  cleared, and the page failed every tick after `switch`. The other actions that reach `spl_desk_issue_run` do not hop:
  run them as the desk's owner.
- **The lane map and the ask book.** `spl_lane_desk_at` locates a moved desk and
  `spl_lane_desk_spool` signs there as its owner, with its binary. The unmarked
  box-user rows that reach `spl_lane_init` (`box-stats`, the unanswered sweep's
  link check, `agent-id-reap`, `spawn-remote`) rely on it.
- **The cross-box relay reaches a moved fleet desk (SPL-5246).**
  `spool-fleet-relay.sh` reads the desk under `spool_desk_root`: the box user's
  own root while box.env has no `SPOOL_DESK_USER`, which a half-moved box keeps.
  On sat 2026-11-10 every placer launch pinned to another box exited 8 (`no live
  hub-run sidecar for sat in t1`, 20 cron lines): the placer cron runs as the
  box user and read its stub of `prd/t1/sat`. When that desk has no live
  sidecar and `spl_desk_moved_to` names its owner, the relay now re-runs once
  as that owner (`SPL_DESK_AS_CMD`, default `sudo -n -u`) with
  `SPOOL_DESK_USER` set, keeping every argument. That covers the placer
  (`spawn-remote.sh` -> `spool-send.sh`), `box-link-watch-relay.sh` and every
  other caller. No hop with `SPOOL_FLEET_STATE_ROOT` set, after one hop
  (`SPL_DESK_HOPPED`), under `SPOOL_TEST=1` without `SPL_DESK_AS_CMD`, or when
  `SPOOL_DESK_USER` (env, else box.env) names a user other than the caller:
  `spool_desk_root` already reads that user's root (`desk-root.inc.sh`). A desk
  that did not move behaves as before. Test: `fleet-relay-desk-moved.tst.sh`.
  The same caller-root read, not fixed here: `spool-topic-kind.sh:68` (the
  owner-topic probe of `spool-send.sh`), `topic-text.sh:65`,
  `desk-seat-drop.sh:58`, `role-seat-switch.sh:62`, `agent-id-rename.sh:74`.
- **The fleet loop stays the box user's.** `spl_lease_ensure` runs as the owner
  of `fleet.run` (`spl_lease_ensure_as_owner`), so moving the reconcile cron does
  not strand a loop on old code, and a boot does not seat it under another user.
- **The window and the lease.** The lease demotes after `LEASE_STALE` (180 s)
  with no good hub call. On 2026-11-01 the desk came up in 35 s but the hub calls
  never came back: orch fell at 10:24:49Z. With SPL-4942 they hop, so a window
  under `MOVE_MAX_SECS` (120 s) stays inside it. Not yet measured on the fleet
  desk: that is the move itself.

Tests: `desk-move.tst.sh` cases 14 and 15, `desk-user-hops.tst.sh` cases 6 to 13,
`dispatch-lease-moved-desk.tst.sh` cases 10 and 11, and for the cron rows going
back `install-box-crons.tst.sh` case 9.

#### 8.4.5 The proof's credential and its login (SPL-5233)

**Superseded by 8.4.6 (SPL-5318).** The move's proof no longer logs in and
reads no password file: `MOVE_DESK_PW_FILE`, `MOVE_BOX_PW_FILE`, the
plan-time `test -r` check, the session file and the login 429 wait are gone
from `do_spl_desk_move`. What follows is the record of why that path failed.
`do_spl_desk_check` (a human's health check) still reads the roster with a
member login, as its own header documents.

Measured on sat 2026-11-10 (n=2, one prd desk, desk-cron orc `b3ddc72b2`):
the plan was clean, the real move copied, verified and started the sidecar as
`<agent-user>`, then the proof gave `no verdict`. First run: the probe password
file passed as `PROBE_PW_FILE` was `<box-user>`'s, mode 0600, and the proof runs
as `<agent-user>`. Second run, with a `<agent-user>` copy: the login answered
429 `rate_limited`, and the rollback's proof (as `<box-user>`) could not read
the `<agent-user>` copy. Both runs rolled back.

- **Each proof reads a credential its own user can read.** The forward proof
  runs as the target user, the rollback's as the source user. The desk user's
  proof reads `MOVE_DESK_PW_FILE`, the box user's `MOVE_BOX_PW_FILE`, each
  defaulting to `PROBE_PW_FILE`, else that user's own
  `<state>/m3-e2e/{<workspace>,e2e}/pw-human`. `DESK_ROSTER_JSON`, when set, is
  the one file both read.
- **Checked before anything moves.** The plan, and a real run before any stop
  or copy, read each file as its user (`sudo -n -u <user> test -r`) for every
  desk with a live sidecar, and refuse with a FATAL that names the file and
  the user. Nothing is read or printed beyond that test.
- **One login per proof.** The hub allows 10 member logins per address per 15
  minutes (`SPOOL_HUB_AUTH_NATIVE_LOGIN_PER_EMAIL`, `_RATE_WINDOW`); the old
  proof logged in on each of its up to 13 checks. Now `roster-show.py` keeps
  the session in `PROBE_COOKIE_FILE` (0600, in a `mktemp -d` of the proof's
  user, removed after, also when the proof is stopped by INT, TERM or HUP)
  and signs in again only when the session is refused. Forward and rollback
  are two proofs, so a move that rolls back signs in twice.
- **A 429 waits, with a bound.** A login 429 waits the hub's `Retry-After`
  (printed as `retry_after`), else `MOVE_CHECK_EVERY` doubled per 429, at most
  60 s a wait, and retries. A `Retry-After` under 1 s counts as the doubled
  wait, so every retry costs at least 1 s. The 429 waits of one proof sum to at
  most `MOVE_CHECK_429_SECS` (300 s), on top of `MOVE_CHECK_SECS` (60 s); a wait
  past it ends the proof with `no verdict`. These bound the sleeps and so the
  number of checks, not the wall time: each check can also spend up to 3 HTTP
  calls of 20 s each. A proof that waits counts in the desk's downtime, so it
  can pass `MOVE_MAX_SECS` and stop the box after that desk.
- **Not checked at plan time** (R7 notes, 2026-11-10): a desk whose sidecar
  starts after the check (it is not proved either, so the two agree); and the
  probe email, which the proof reads from its user's own
  `m3-e2e/<workspace>/human-email`: with `MOVE_DESK_PW_FILE` pointing at a
  copy, that email must belong to the same member, or the proof fails at login
  after the move and the desk rolls back.

Tests: `desk-move.tst.sh` cases 16 and 17, `roster-show.tst.sh` (the session
file and `retry_after`).

#### 8.4.6 A login-free proof: the desk's own key (SPL-5318)

Measured on sat 2026-11-10 (c-499, n=1, `cd01a509e`): the `dev/demo/sat` move
passed stop, copy, verify and start, then waited out a login 429 (828 s) and
got `401 invalid_credentials`: no verdict, rolled back. A member login is the
wrong proof: it rate-limits and goes stale, and `DESK_ROSTER_JSON` is a saved
capture (the tests' seam), not a live read.

No box-signed hub read carried presence (checked on `e2e5b45fd`: every lane
op, `/v1/fleet/workspaces`, the welcome and roster frames). And the stamp the
roster's `online` falls back to, `boxes.last_hello_at`, is written by EVERY
hello, the probe's own role=cli one included (`seatSession` -> `TouchBox`),
so a probe signed by the desk's key reads the desk online with its sidecar
dead.

- **The hub's answer.** `lane_op box_presence_get` (`spool box-presence`,
  over the box-signed hello like `spool fleet-load get`) answers
  `{box, socket, agents}` for the asking box only. `socket` is true only
  while the answering hub instance holds a role=box socket for the box
  (`s.boxes`); it never reads `last_hello_at`, and the asking cli session is
  never in `s.boxes`. `agents` is the box's seated roster.
- **Per instance.** The hub runs up to `hub.cloud_run.max_instances`
  instances per revision, and twice that during a deploy roll (two revisions
  hold sockets): a socket on another instance reads `socket` false. A false is "not seen here", never proof of down; a true is a live
  socket. The proof retries, each try a fresh dial.
- **The move's proof reads it** (`_spl_dm_proof` in `spl-desk-move.func.sh`).
  The forward proof runs as the target user, the rollback's as the source
  user. Each runs `spool box-presence` from the desk dir (`SPOOL_ROOT=<desk>/spool`,
  `SPOOL_KEYS_DIR=<desk>/keys`, the desk's box id and workspace, the cnf
  hub), so the hub sees a hello signed by the desk's own key. No member
  login, no password file, no plan-time credential check.
  - `socket` true, seat in `agents`: `ok`.
  - `socket` true, seat not listed: `agent-missing`, which passes as before
    (the box is live; the seat re-announces).
  - `socket` false, an error, or no JSON: read again every
    `MOVE_CHECK_EVERY` (5 s) for `MOVE_CHECK_SECS` (60 s), then `no verdict`
    and the desk rolls back. The FAIL line names the reason (socket false,
    or the read's last `spool:` error).
  - A busy or unreachable hub (a 429 or 5xx dial answer, `hub refused:
    internal`, a read past `MOVE_PRESENCE_SECS`, 30 s) waits
    `MOVE_CHECK_EVERY` doubled per such answer, at most 60 s a wait. These
    waits sum to at most `MOVE_CHECK_429_SECS` (300 s) per proof, on top of
    `MOVE_CHECK_SECS`; past it: `no verdict`.
  - `DESK_ROSTER_JSON` stays `do_spl_desk_check`'s seam and is no part of
    the proof.

Tests: `internal/hub/box_presence_test.go` (no socket -> false while the
roster reads the box online; socket -> true with its agents; the other
instance -> false; closed -> false). `csi-spl-orc/src/bash/tests/desk-move.tst.sh`
cases 16 (login-free: unreadable password files pass, no `test -r`,
`do_spl_desk_check` never runs; socket false -> no verdict; agent-missing
passes) and 17 (429 / 503 back-off and its bound; the verdict of one read;
the real read's env; a hung read is busy).

### 8.5 Build rows

Rounds-rulebook rows. Disjoint files; batch 1 lands first, batch 2 rows in
parallel, batch 3 after the sat cutover. Every row lands with
`SPOOL_DESK_USER` unset = no change on either box.

| row | what | sites (sha `8bd808cbf`) | red control | measure after | vendor | batch |
|---|---|---|---|---|---|---|
| B1 | the key and the resolvers | `spool-env.inc.sh:292,379-383`; `spl-cloud-cnf.func.sh:99`; new test `desk-user-resolve.tst.sh` | unset key -> today's paths (a test that expects the agent home must fail with the key unset) | test: unset = `SPOOL_BOX_USER`'s state root, set = the named user's home | claude | 1 |
| B2 | agent-side hops follow the desk user | `spool-agent.sh:102-127,268`; `spool-send.sh:155-158`; `spool-fleet.inc.sh:119-125`; `agent-id-retire.sh:221-224` | a stub `sudo` that exits 99: with desk user = caller the send, relay and seat path never call it; with it unset they still do | `grep -c 'SPOOL_BOX_USER' <those files>` drops to the tmux lines only | claude | 2 |
| B3 | `./run` hops follow the desk user | `asks.sh:147-149`; `lane-map.sh:96-98`; `lane-issue.inc.sh:222-224`; `spawn-window.sh:395-396` | same stub `sudo`; `HOME` passed is the desk user's | same grep | mistral | 2 |
| B4 | desk-root readers use the resolver | `agent-id-rename.sh:72`; `role-seat-switch.sh:55`; `desk-seat-drop.sh:55`; `spool-fleet-relay.sh:78`; `spool-topic-kind.sh:41`; `topic-text.sh:59`; `spl-desk-reply.sh:82-107` (drops the `/home/*` glob); `spool-mirror.py:488-491`; `agent-mirror-check.py:137-139`; `spl-desk-session-upload.func.sh:118` (no hop when same user) | a sandbox with desks under user B and `SPOOL_DESK_USER=B`: each script finds them; with the old `$HOME` default it does not | `git grep -c 'local/share/csi-spl/cloud' -- <those files>` -> 0 outside the resolvers | mistral | 2 |
| B5 | MCP follows the desk user | `spool-mcp.sh:107-108,137,153,158`; `spl-agent-mcp-install.func.sh:113` | the serve half exits (so the CLI restarts it) when its desk dir is renamed; red: today it keeps serving the old path | a live agent's `spool_send` works after its desk moved, no session restart | claude | 2 |
| B6 | reconcile cron for the desk user | `spl-desk-install-service.func.sh`; `desk-reconcile-cron.sh:187-189` (`--print-crontab`); the probe-login location from env | installing for user B leaves 0 marked lines in user A's crontab and 4 in B's (sandbox crontab files); `PATH` carries `go` | `crontab -u <agent-user> -l \| grep -c desk-reconcile` = 4, `<box-user>` = 0, after G-sat | claude | 2 |
| B7 | the move action | new `spl-desk-move.func.sh` (`do_spl_desk_move`, `MOVE_CMD=plan\|move\|back\|prune`) + `desk-move.tst.sh`; `ROOT_KEY_JSON=-` (stdin) in `spl-desk-up.func.sh:219` | sandbox desks with a fake sidecar: a planted key mode 0644 or a missing file stops the move and rolls that desk back; nothing prints key content (`grep` the log for the key bytes -> 0) | the sat dry run printout; then per desk downtime in seconds | claude | 2 |
| B8 | docs and printed commands | `spl-dispatch-setup.func.sh:329,336`; the fleet CLAUDE.md fragment and dispatcher docs that say `sudo -u <box-user>` for a desk reply; this spec's acceptance | `do_check_fleet_rules_drift` green; printed command runs as the desk user | `git grep -c 'sudo -u .*do_spl_desk_reply'` -> 0 | agy | 3 |

B2 and B5 both read `spool-env.inc.sh` but do not edit it (B1 does). B7
calls B1's resolver and the existing desk up/down/check/probe actions; it
edits only its own files plus one line in `spl-desk-up.func.sh`, which no
other row touches.

Build status, 2026-10-29 (SPL-4159, checked on origin/master `6d70ca07d`):
B1 `50941490a`, B2 `f2e2af405`, B3 `74a335452`, B4 `ec95d0f96`, B5
`e56361dac`, B6 `8e18e63ca`, B7 `5dc2707e6`. B8 code: the dispatcher's taught
reply and take commands and its allow rules hop to the desk user
(`spl_dispatch_desk_hop` in `spl-dispatch-setup.func.sh`), with no `sudo` when
the seat runs as the desk user; test `csi-spl-orc/src/bash/tests/dispatch-desk-user.tst.sh`.
B9 (SPL-4536): every `./run` desk path through `spl_desk_dir` /
`spl_desk_glob` (8.3.1); test `csi-spl-orc/src/bash/tests/desk-dir-follows-desk-user.tst.sh`.
B8 docs still open: the three `sudo -u "$BOX_USER" ... do_spl_desk_reply`
lines are in the Qto exports `isg/claude-agent-setup.ISG.md` and
`isg/antigravity-agent-setup.ISG.md`; they change in their Qto docs, not here.

### 8.6 Acceptance, per box

1. `ps -eo user,args | awk '/ hub-run$/ {print $1}' | sort | uniq -c` ->
   only `<agent-user>`, as many as before the move (sat 10, `<pc box>` 12 at
   the 8.2 measurement; re-read in the step 0 dry run).
2. `find <box-user state>/*/desk -maxdepth 0` -> none (only `desk.moved-*`
   until step 6); every desk under `<agent-user>`'s state root, 0700, keys
   0600.
3. `do_spl_desk_check` green for every desk; one probe post read back per
   workspace (sat 10 prd + 4 dev, `<pc box>` 10 prd + 2 dev, re-read at step 0).
4. Agents: `spool_send` from one seat per vendor works with no `sudo` in its
   process tree.
5. Re-run the 8.2.3 classification: the 10 desk lines no longer hop.

### 8.7 Owner gates

- G-sat: the go for the sat cutover, asked with the step 0 printout.
- G-pc: the go for `<pc box>`, asked after sat's 24 h green.
- No other question: the rows land without a go (no behaviour change while
  `SPOOL_DESK_USER` is unset).
