> Generated from qto doc `65fc715a-d60b-4b15-8b57-882dd8ad32c1`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-b94fee9f-d307-459c-b7eb-bbd244e243e2"></a>
## Permission mode — bypass only, everywhere

Standing order from the human, 2026-10-06. **The only permission mode allowed
on any box of the fleet is the most permissive one:
`--dangerously-skip-permissions` (`bypassPermissions`).** No
other `--permission-mode` value (auto, default, acceptEdits, plan or dontAsk)
anywhere: launchers, restore scripts, worktrees, settings, docs or tests.
This never changes.

- `{{AGENT_HOME}}/.claude/settings.json` and `{{BOX_HOME}}/.claude/settings.json`
  carry `permissions.defaultMode = bypassPermissions` and
  `skipDangerousModePermissionPrompt = true`; spool-install's
  `settings/00-fleet.json` re-asserts both on every install run.
- The same file sets `permissions.disableAutoMode = "disable"`: without it
  Claude Code (2.1.290+) offers every fresh seat "Make auto mode your default
  permission mode?" and the seat waits on it. It turns auto mode off, never
  bypass. Never answer Yes: that writes `defaultMode = "auto"`.
- A command-line `--permission-mode <x>` BEATS `defaultMode`, so every
  launcher passes `--dangerously-skip-permissions` itself; the setting only
  covers a bare `claude`.
- A long-lived wrapper loop (e.g. `restore-claude-plain.sh` in a pane) keeps
  the flags of the code it started with: after changing a launcher, kill the
  wrapper first, then its claude, then
  `IDENTITY_RESTORE_IDS=<id> DRY_RUN=0 ./run -a do_spl_agent_identity_restore`,
  which resumes the session with the current flags.
- Check after any start (must print nothing):
  ```bash
  ps -eo args= | awk '$1 ~ /(^|\/)claude$/' | grep -E -- '--permission-mode (auto|default|acceptEdits|plan|dontAsk)'
  ```
