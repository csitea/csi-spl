> Generated from qto doc `65fc715a-d60b-4b15-8b57-882dd8ad32c1`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

<a id="ws-doc-b94fee9f-d307-459c-b7eb-bbd244e243e2"></a>
## Permission mode — bypass only, everywhere

Standing order (2026-10-06): only `--dangerously-skip-permissions` (`bypassPermissions`) is allowed across launchers, restore scripts, settings, docs, and tests; never `auto`, `default`, `acceptEdits`, `plan`, or `dontAsk` (every launcher passes the flag itself, because `--permission-mode` beats `defaultMode`; settings keep `defaultMode=bypassPermissions`, `skipDangerousModePermissionPrompt=true`, `disableAutoMode="disable"`; never accept auto mode).
After launcher changes, kill wrapper then claude and run `IDENTITY_RESTORE_IDS=<id> DRY_RUN=0 ./run -a do_spl_agent_identity_restore`; verify `ps -eo args= | awk '$1 ~ /(^|\/)claude$/' | grep -E -- '--permission-mode (auto|default|acceptEdits|plan|dontAsk)'` prints nothing.
