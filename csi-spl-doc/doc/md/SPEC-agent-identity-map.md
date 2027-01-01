# SPEC: the agent identity map

> Generated from qto doc `7d16ff11-ac4a-4856-87e7-5453e51d7d87`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Status: steps (a) to (d) are built. The box engine calling (d) at boot is the last switch.
Owner order, 2026-10-01: "some kind of hash to keep up-to-date the runtime tmux
window names and the session names in sync with this hash on the disk".

<a id="ws-doc-c5ab6a22-c3cb-40f7-a621-9ae818062837"></a>
## 1. Why

1.1 On 2026-10-01 a reboot restore resumed seven agents in their neighbours'
sessions. The save had recorded window-name to session pairs it never
verified.

1.2 The same day, every spawn shifted six to nine window names by one. The
badge loop looked panes up by window index while the sorter moved them
(fixed in `agent-top.sh`, test `test-agent-top-race.sh`).

1.3 Window names and registry rows were the identity, and both drift. The map
replaces them as the source of truth. Names become derived output.

<a id="ws-doc-de06d683-d508-4291-bfbd-c68c9868bb44"></a>
## 2. The record

Agent ids follow the grammar in [spec 061 section 0](../../specs/061-agent-id-rename/spec.md#0-the-marker-the-old-form-ends-2026-10-03):
`^[acgmq]-[0-9]{3}$` (`c-`, `a-`, `g-`, `q-`, `m-` with 3 digits `004`..`999`; role seats `001`..`003`). Legacy ids end at `2026-10-03T20:59:59Z`.

2.1 There is one file per agent, `$SPOOL_ROOT/agents/<ID>.json`. Each is
written atomically (temp file plus rename) by `agent-identity.py`, and by
nothing else. Its record pass runs from `do_spl_agent_identity_record`, from
`do_spl_agent_identity_reconcile` (the per-minute cron line, the tmux
`after-new-window` and `pane-exited` hooks, `riname.sh`, the boot restore),
and as `adopt` from the hourly rotation; `set-title`, `rename` and `retire`
change a record that exists.

| field | from |
|---|---|
| `id` | `SPOOL_AGENT_ID` (else `MCP_BOT_AGENT_ID`) in the process environment |
| `kind` | the CLI's argv[0] (claude, grok, agy, qwen, vibe = mistral) |
| `session_id` | claude: the process's own `~/.claude/sessions/<pid>.json` (its start time must match); else `--session-id` / `--resume` / `--conversation` in its argv; grok with no such flag: grok's own store, `<GROK_HOME or ~/.grok>/sessions/<cwd>/<sid>/summary.json`, the newest session of its cwd created since the process started (with `--continue`, the newest of that cwd); agy with no such flag: agy's own store, `~/.gemini/antigravity-cli`, the conversation `cache/last_conversations.json` names for its cwd, only when line 1 of that conversation's transcript is this id's seed prompt, created since the process started; else none, and the restore refuses the record as unknown |
| `worktree` | the session file's cwd, else `/proc/<pid>/cwd` |
| `session_name` | the session file's `name` (`--name`, `/rename`) |
| `title` | the session name without tag and id, adopted when the session name changes; else what `riname.sh` set; first set from the window name only when that name carries the same id |
| `model`, `permission_mode` | the CLI's argv |
| `user`, `pid`, `proc_start` | `/proc/<pid>/status` and `/proc/<pid>/stat` |
| `tmux_session`, `window_id`, `pane_id` | the pane whose process tree holds the process |
| `alive` | false once the process is gone; the record and its session are kept |
| `updated_at` | changes only when another field changes |

2.2 `index.json` holds `{v, hash, records, reconciled_at}`. `hash` is a sha256
over every record except `updated_at`, so it changes exactly when a record
changes.

2.3 An id that two live processes carry is reported as CONFLICT and never
recorded. A process whose environment carries no id is skipped, with the
reason.

2.4 A process that only carries a seat's id never writes that seat's record
(SPL-8464). A CLI started by hand in a seat's tmux session inherits its
`SPOOL_AGENT_ID`: on 2026-12-17 and 18 a bare agy in c-001's scratch session
wrote `agents/c-001.json` as kind agy with no session, and the boot restore
could not resume the seat. A pass, `adopt` included, refuses the write when:

- the process's kind is not its id's vendor letter (`c-` claude, `g-` grok,
  `a-` agy, `q-` qwen, `m-` mistral; legacy `CLE-`, `GRK-`, `AGY-`, `QWN-`);
- outside `adopt`, the record's own process still runs (its pid with its
  start time) and this pass could not read it, so it is no CONFLICT.

While the record's process runs, the record is kept exactly as it is; once it
is gone it turns `alive: false` as ever, its kind and session kept for the
restore. Each refusal is a `SKIP pid <pid> (<kind>): REFUSED write: <why>`
line of the pass, and one line per id and pid in `agents/refused.log` (a
dry run writes none). A seat started again under its own kind is recorded as
ever. Test: `spawn-agents/tests/test-agent-identity-inherited-id.sh`.

<a id="ws-doc-688cc564-366c-4729-85df-778b73fa90db"></a>
## 3. Liveness

3.1 One rule holds for every reader (`ai_alive <ID>`, which prints the pid):
the record says alive, the pid exists with the recorded start time, the
process is that agent's CLI, and it carries `SPOOL_AGENT_ID=<ID>`.

3.2 The dispatch lease keeps its own `/proc` walk as a fallback. A relaunched
master is recorded only on the next pass.

<a id="ws-doc-3fe7243b-4dc4-4f6f-bdce-8e5805bf4b55"></a>
## 4. Steps

4.1 (a) Lib `features/spawn-agents/lib/agent-identity.inc.sh`, engine
`scripts/agent-identity.py`, and the actions `do_spl_agent_identity_record` and
`do_spl_agent_identity_check`. Test: `tests/test-agent-identity.sh`.

4.2 (b) `do_spl_agent_identity_reconcile` sets every agent window to
`<ID>@<tag> [badge] <title>` (older windows: `<tag>: <ID> [badge] <title>`) from its record. It keeps a state badge only on
the right id, compare-and-sets each rename on the pane id, and turns off
`allow-rename` / `automatic-rename` on that window. `riname.sh` writes the
title into the record (`set-title`) and then reconciles. Its pane comes from
the process, never from a registry row. `do_spl_agent_identity_install` adds
the per-minute cron line and the `after-new-window[1]` / `pane-exited[1]`
hooks (the sorter keeps index 0); `IDENTITY_UNINSTALL=1` removes them. Test:
`tests/test-agent-identity-reconcile.sh`.

4.3 (c) The resolvers read the map first and verify the process:
`spool_pane_of` (which pokes from `spool-send.sh` and `agent-send.sh` go
through), `tmux-close-window.sh --agent`, and the desk's live-agent list. The
desk now counts an agent as live when the map proves its process, even when no
window carries its id. The check is fork-free bash (`ai_alive_fast`,
`ai_pane_of`), so a poke costs the same as before (about 120 to 170 ms live).
When there is no record, or the process cannot be proven (another user's
environment), the old registry and window-name lookup runs unchanged. A
process of another user is read as that user (`sudo -n -u <owner>`, only on a
permission error), so agents that run as the agent user are mapped too.
Test: `tests/test-agent-identity-resolve.sh`.

4.4 (d) `do_spl_agent_identity_restore` (DRY_RUN=1 default) starts again every
agent the restart killed:

- a record that still says alive with no process, or one the first pass after
  the restart flipped (dead between the boot time and
  `IDENTITY_RESTORE_WINDOW` minutes later);
- each resumes its own session in its own worktree, in a NEW window (tmux
  re-issues pane ids after a restart), through `restore-<kind>.sh`, as the
  box's AGENT user (`SPOOL_AGENT_USER`), never the user the record says it
  ran as (owner rule 2026-10-01: every programmatic start runs as the agent
  user); a claude transcript only in that recorded user's home is copied into
  the agent user's `~/.claude/projects` first (the jsonl and its `<sid>/`,
  never overwriting), and a started agent that still runs as the box user is
  an ALERT with a non-zero exit;
- an agy seat is also told, in its restore note, that its background commands
  are dead and its task is its first message (`restore-agy.sh`, SPL-10376);
- an agy lane of a workspace hosted on the box is the exception to the agent
  user: it comes back as that workspace's OS user or stays down
  ([spec 159](../../specs/159-byo-ai-keys/spec.md) 5.3, SPL-10383);
- each gets a fresh spool-registry row (`IDENTITY_LEGACY_REGISTRY` also takes
  one), then reconcile names the windows and check runs.

A record is REFUSED, named and skipped, when its session is unknown, is on two
records, or is already running; when its worktree is gone; or when its
transcript is not under that worktree's project dir or belongs to another
agent. The run uses the box tmux socket whichever user runs it, through the
socket's owner, and prints it, the dry run too; a socket another user owns, or
one with no owner to read when the caller is not the box user, refuses the run
(SPL-5139). Tests: `tests/test-agent-identity-restore.sh`,
`tests/test-agent-identity-restore-user.sh`,
`tests/test-agent-identity-restore-agy.sh`,
`tests/test-agent-identity-restore-box-socket.sh`. The box engine's boot job
calls this action instead of inferring agent sessions from window names.

4.5 A box with no such boot job (the satellite) runs
`do_spl_agent_boot_restore` at `@reboot`, installed by
`do_spl_agent_boot_restore_install_cron` (one line tagged
`csi-spl:agent-boot-restore`): it waits for the tmux server (creates the
session when none came), runs (d), then applies the owner's check (no agent
CLI runs as the box user). A failure leaves `<SPOOL_ROOT>/agents/boot-FAILED`.
Test: `tests/test-agent-boot-restore.sh`.
