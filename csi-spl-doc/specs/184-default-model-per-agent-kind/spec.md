# Spec 184: Default Model per Agent Kind

Status: **v0.7, built** (2026-11-28): rows M0, C1, L1, L2, L3, L4, L5, A1,
I1, H1, H2 (with its follow-up H3) and W1 are on master; how to set and
refresh it: [agent-model-per-kind.md](../../doc/md/agent-model-per-kind.md)
(row D1). Open: the hub's workspace rows are not yet wired into a launch
(that page, section 1.3; the box readings are reported since SPL-7284,
section 2.1), and
row F3 of section 10 (F4 and F5 done 2026-11-28, SPL-6757: the switch is
on, owner msg `511002e0`; review seats fall back, owner msg `d3d760e2`). Was: Draft v0.6 (2026-11-27). Lane `c-358` (`claude`, the backup for
`specs_and_docs`: no agy CLI on this box, agy at quota on the other).
v0.1 `3c8f2f7fd`; v0.2 folds the owner's answers to the form (poll
`ccb3a406`, HUM-10 msg `0d33aa83`): Q1 `bo`, Q2 `bo`, Q3 `liv`, Q4 `rot`,
Q5 `fb`; v0.3 folds the R7 review notes N1 and N2 (a-069, agy PASS on
`9ff267a3b`); v0.4 fills the agy, qwen and codex rows of 3.2 and 7.1.3
(row M0, lane `c-888`); v0.5 records the reading route's auth and the
built shapes of 7.1.5 and proposes row H2 (row H1, lane `c-894`); v0.6
adds section 10, the agy alternative-model fallback (lane `c-738`,
SPL-6661); v0.7 is row D1's status and docs; v0.8 adds section 11, the
model that ran must be the cnf model (SPL-7759; it replaces row L4, Q5
`fb`). Every change is in section 9 or 11.
Epic: **SPL-2398**. Issue: **SPL-6036**. Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:815215f5-2d1b-47df-b465-b4ea0ee5d991` (`t1`).
Builds on: [115 vendor split by task kind](../115-vendor-split-by-task-kind/spec.md)
(the task kinds and the per-kind table), [127 workspace vendor keys](../127-workspace-vendor-keys/spec.md)
(the workspace settings pages), [142 binaries management](../142-binaries-management/spec.md)
(pinned CLI versions), [161 Cursor and Codex](../161-cursor-codex-vendors/spec.md)
(the codex launcher) and [110 Mistral vendor](../110-mistral-vendor/spec.md)
(vibe's `active_model`).

Line references were measured on `origin/master` `dd7a2795a`. CLI help was
read with `--help` only, on this box (no paid call, and no list command that
may reach a vendor). Sections 1 to 9 were written before the build; what
landed is in the status line above and the "As built" parts.

## 0. The owner's words (HUM-10, t1 #spool-hub-biz, topic `815215f5`, msg `c91190e9`, verbatim)

> "add the option of starting the agents for each specific agent kind with a
> default model from the list of /models available from it"

What it asks: a setting that picks, per agent kind, the model a new agent
starts with, chosen from the models that kind's CLI offers. Today every
agent starts on its CLI's own default (section 3.1).

## 1. Decided (owner HUM-10, t1 `815215f5`, msg `0d33aa83`, poll `ccb3a406`)

The owner's answers, verbatim:

> Answer 1: A — Both: a model per vendor, plus an optional override per task kind (specs, tests, coding...)
> Answer 2: A — In the config, plus a per-workspace override on the WUI Split page
> Answer 3: B — Read live from each CLI (only grok has a list command today)
> Answer 4: A — New starts, rotations and restarts all take the new model
> Answer 5: A — Restart once on the CLI's own default and log a warning

| Q | answer | what it decides here |
|---|---|---|
| Q1 | **`bo`**: a model per vendor, plus an optional override per vendor per task kind | 7.1.1 `default` and `by_kind`; 7.1.2 steps 3 and 4 |
| Q2 | **`bo`**: cnf default, plus a per-workspace override on the WUI Split page | rows H1 and W1 are in; 7.1.2 step 2; 7.1.5 |
| Q3 | **`liv`**: the list is read live from each CLI | no catalogue in cnf; row A1 is the live read (7.1.6); the launcher checks the model against it (4 step 3); the validator checks syntax only (C1) |
| Q4 | **`rot`**: new starts, rotations and restarts take the setting in force | row L3 re-resolves at every restore; `lifetime/model.txt` is a record, not an input (7.1.4) |
| Q5 | **`fb`**: restart once on the CLI's default, log a WARN | row L4; 4 step 6 |

One point the answers leave open, decided here and open to the review:
**N1**. The hub cannot run a CLI, yet the WUI picker (row W1) needs a list.
The box reads the list live (7.1.6) and reports each reading to the hub,
which keeps only the latest per box and vendor, with its time and the CLI
version. The WUI offers that reading as choices and also takes a typed
model (syntax-checked). The reading is a display, never a gate: the gate is
the live read at spawn (4 step 3).

### 1.1 The form as asked (v0.1, kept as the record)

Each question had 2 to 4 options; the recommendation was first.

**Q1. What is an "agent kind" here?**

| key | option |
|---|---|
| `bo` | **(recommended)** Both: a default model per vendor (claude, agy, grok, mistral, qwen, codex), and an optional override per vendor per task kind of spec 115 (specs_and_docs, tests, simple_coding, ...). Most cells stay empty and fall back to the vendor's default. |
| `ven` | The vendor only: one default model per CLI. |
| `tk` | The task kind only: one model per task kind, whatever vendor the split picks (needs a model name every vendor accepts; no two vendors share one). |

**Q2. Where is it set?**

| key | option |
|---|---|
| `bo` | **(recommended)** Both: the cnf holds the fleet default; a workspace overrides it on the WUI Split page (Workspace settings -> Split), next to the split per kind. |
| `cnf` | cnf only (`csi-spl-cnf/csi-spl/all.env.yaml`), changed by a commit. |
| `wui` | The WUI page only, per workspace, stored in the hub. |

**Q3. Where does the list of models come from?**

| key | option |
|---|---|
| `cnf` | **(recommended)** A catalogue in cnf, one list per vendor, refreshed by a named action that reads what each CLI exposes without a paid call and records the CLI version it read. A setting outside the list is refused by the conf-validator. |
| `liv` | Read live from each CLI's `/models` (or equivalent) at every setting change. Measured: only grok has a list command (section 3.2); claude's `/model` is interactive only. |

**Q4. What happens to agents already running?**

| key | option |
|---|---|
| `rot` | **(recommended)** New starts, and also rotations and restarts (resume): a resumed seat starts with the setting in force at that moment. A running session is never interrupted. |
| `new` | Only new starts. A rotation or restart resumes on the model its seat was spawned with (recorded at spawn). |

**Q5. A configured model the CLI refuses at start (retired, not in the account's plan)?**

| key | option |
|---|---|
| `fb` | **(recommended)** Start again once without the model (the CLI's default), one WARN line in the spawn log and the lane journal. |
| `ref` | Refuse the spawn; the placer counts it as a failed try (spec 115 section 6) and the backup vendor takes the lane. |

## 2. Terms

- **vendor**: the CLI an agent runs: `claude`, `agy`, `grok`, `mistral`,
  `qwen`, `codex` (`SPAWN_KIND`, `spawn-core.inc.sh:32`).
- **task kind**: a spec 115 kind, read from the brief's `Kind:` line
  (`spawn-window.sh:598`).
- **model**: the id or alias the vendor's CLI accepts for its model setting.
- **empty**: no setting; the launcher adds nothing and the CLI uses its own
  default, exactly as today.

## 3. What exists today (measured)

Paths below are under `csi-spl-orc/src/bash/features/spawn-agents/` unless
they start with a top-level `csi-spl-*` directory.

### 3.1 The launchers pass no model

- Every interactive spawn goes through one function, `spawn_launch_session`
  (`scripts/spawn-core.inc.sh:812`). The launch line is
  `<bin> <name flag> <perm flags> <extra flags> <prompt>` (`:839`); the
  resume stub repeats the perm and extra flags (`:818`).
- The perm flags come from `spool_claude_perm_flags`
  (`lib/spool-env.inc.sh:703-711`), one case per vendor. Extra flags are set
  by two adapters only: mistral `--max-price N` (`scripts/spawn-mistral.sh:97`)
  and codex `-c analytics.enabled=false -c check_for_update_on_startup=false`
  (`scripts/spawn-codex.sh:60`).
- The restore path builds its own line the same way
  (`scripts/restore-core.inc.sh:140-142`); the chain launchers too
  (`scripts/spawn-chain-core.inc.sh:21-24`).
- No model flag anywhere:
  `git grep -nE -- '--model' origin/master -- 'csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-*.sh' 'csi-spl-orc/src/bash/features/spawn-agents/scripts/restore-*.sh' csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh`
  -> 0 lines (the 6 hits of `-m ` in those files are all `setfacl -m`).
- The adapters (`scripts/spawn-{claude,agy,grok,qwen,mistral,codex}.sh`)
  set only the `SPAWN_*` contract of `scripts/spawn-core.inc.sh:30-58`;
  none has a model variable.
- The task kind is known at spawn: `sw_category` reads the brief's `Kind:`
  and writes `<spool root>/<id>/lifetime/category.json`
  `{"work_kind", "category_path"}` (`scripts/spawn-window.sh:595-609`). The
  launcher itself is `spawn-$KIND.sh` (`scripts/spawn-window.sh:173`), which
  is not handed the task kind today.

### 3.2 Each CLI's model setting and list (this box)

| vendor | CLI on this box | model setting (`--help`) | list of models |
|---|---|---|---|
| claude | 2.1.323 | `--model <model>`: "an alias for the latest model (e.g. 'fable', 'opus', or 'sonnet') or a model's full name" | no list subcommand under `claude --help` "Commands:"; `/model` is interactive |
| grok | 1.0.89 | `-m, --model <MODEL>` "Model ID to use" | `grok models` "List available models and exit" (not run: it may call the vendor). The CLI's own cache `<agent home>/.grok/models_cache.json` (`fetched_at` 2026-11-20T11:30Z, `grok_version` 1.0.89) lists `grok-4.7`, `grok-4.7-build-fast`, `grok-4.6`, `grok-4.5` |
| mistral | vibe 2.26.0 | no model flag; `--agent NAME` picks a tool profile, not a model. "`VIBE_*` Override any config field (e.g. `VIBE_ACTIVE_MODEL=local`)" | the `[[models]]` entries (`name`, `alias`) of `<agent home>/.vibe/config.toml` |
| agy | 1.5.14 (second box) | `--model` "Model for the current CLI session" (no short form; the help is Go `flag` style, `Usage of agy:`). The help does not give the value form: the agent user's `~/.gemini/antigravity-cli/settings.json` holds `"model": "Gemini 3.8 Flash (High)"`, a display name with spaces and parentheses | `agy models` "List available models" (`agy help models`: flags `-h`, `--help` only). Not run: the help does not say whether it reads a local file or asks the vendor. No model cache file under `~/.gemini/antigravity-cli/` (`settings.json` holds the current model only) |
| qwen | 0.25.1 (second box) | `-m, --model` "Model  [string]"; also `--fallback-model` "Fallback model(s) for capacity errors (429/503/529), repeatable or comma-separated (max 3)" | no list subcommand under `qwen --help` "Commands:". The CLI keeps `~/.qwen/model-registry.json` (`source` `https://models.dev/api.json`, `fetchedAt` 2026-10-13T21:37Z, 301 entries): a public catalogue of every provider, not the models this account may use, so not a list for the live check |
| codex | codex-cli 0.166.0 (second box) | `-m, --model <MODEL>` "Model the agent should use"; and `-c, --config <key=value>`, whose help gives the example `` -c model="o3" `` (the value is parsed as TOML) | `codex debug models` "Render the raw model catalog as JSON"; its flag `--bundled` "Skip refresh and dump only the bundled catalog shipped with this binary" (not run; the help reads that without `--bundled` it refreshes from the vendor). The CLI's own cache `~/.codex/models_cache.json` (`fetched_at` 2026-11-14T11:46Z, `client_version` 0.166.0) lists `gpt-reserve`, `gpt-6-luna`, `gpt-5.6-terra`, `gpt-5.6-luna`, `codex-auto-review` |

The agy, qwen and codex rows were read on a second box, where all three
are in the agent user's `~/.local/bin` (`--version` and `--help` only, with
stdin from `/dev/null`; no model call, no list command run). On the same
box grok is 1.0.92: `grok help models` shows only `--debug`,
`--debug-file`, `-h` and `--leader-socket` ("Use a custom leader socket path
instead of the default `~/.grok/leader.sock`"), so the list goes through
the local grok leader process, and its help does not say whether that asks
the vendor. Whether `grok models` is a free list call stays UNVERIFIED; its
cache there (`fetched_at` 2026-11-21T13:30Z, `grok_version` 1.0.92) lists
the same four models as above.

### 3.3 Where a model is pinned today

- **mistral only**: cnf `env.box.mistral_vibe.model: mistral-vibe-cli-latest`
  (`csi-spl-cnf/csi-spl/all.env.yaml:1480`). `do_install_mistral_vibe`
  hands it to `spool-install/install.sh`
  (`csi-spl-orc/src/bash/run/install-mistral-vibe.func.sh:35`), which writes
  `active_model` into `~/.vibe/config.toml` **only when it has none**
  (`csi-spl-orc/src/bash/features/spool-install/install.sh:339-340,470-478`).
  On this box the agent user's `config.toml` reads
  `active_model = "mistral-large"`: a hand-set value beats the cnf, so the
  cnf does not say what runs.
- **grok**: nothing; every seat runs the CLI default
  (`csi-spl-doc/doc/md/grok-token-burn/06-lighter-model.md` section 1:
  289 of 292 sessions on `grok-4.7`, measured 2026-10-20).
- **prices**: cnf `env.box.model_prices` (`all.env.yaml:1865`) prices the
  model names the collector reports (claude-opus-5-5, claude-sonnet-5-5,
  claude-haiku-4-5, mistral-large, gemini-3.8-flash, gemini-4-argon). A
  model chosen here with no row stays unpriced.

### 3.4 The per-kind split and the WUI

- cnf `env.box.agent_split_by_kind` (`all.env.yaml:1461-1468`), validated by
  `csi-spl-cnf/src/python/conf-validator/EnvModels/agent_split.py`, rendered
  into `csi-spl-cnf/csi-spl/{dev,prd}.env.json`.
- Hub: `tenant_agent_split_kind`
  (`csi-spl-rdb/src/sql/postgres/spool-hub/0163_tenant_agent_split_kind.sql`,
  amended by 0178, 0262 and 0283) under RLS; store
  `csi-spl-api/src/go/spool-hub-api/internal/store/agent_split_kind.go`;
  `do_spl_agent_split_show --kind <k>` prints it.
- WUI: Workspace settings -> Split
  (`csi-spl-wui/src/pages/tenant-settings/split.vue`, component
  `csi-spl-wui/src/components/AgentSplitKinds.vue`) edits the split per
  kind; Agent keys (`agent-keys.vue`, spec 127 section 8); Agents
  (`agents.vue`) shows the seats and the caps read-only. No page shows or
  sets a model.

### 3.5 Where a running agent's model is visible

- The identity map records `"model": flag(argv, "--model")`
  (`scripts/agent-identity.py:542`, field list `:93`) into
  `<spool root>/agents/<ID>.json`. It reads only the long `--model`: grok's
  `-m` and vibe's `VIBE_ACTIVE_MODEL` would read as null.
- The dry-run plan line `adapter` (`scripts/spawn-core.inc.sh:699`) names
  the bin and the flags, no model.

## 4. The flow end to end

1. **Setting.** cnf `env.box.agent_model` (7.1.1) holds the vendor default
   and the per-kind cells (Q1 `bo`). The hub holds a workspace override
   (7.1.5), shown and set on the WUI Split page (row W1, Q2 `bo`).
2. **Resolve.** `spawn-window.sh` already knows the task kind (3.1); it
   exports it as `SPAWN_TASK_KIND`. `spawn_main` calls
   `spool_agent_model <vendor> <task kind>` (7.1.2): the caller's
   `SPAWN_MODEL` wins, then the workspace override, then the cnf cell,
   then the cnf vendor default, else empty.
3. **Live check (Q3 `liv`).** For a non-empty model the launcher runs
   `spool_agent_models <vendor>` (7.1.6), the CLI's list read at that
   moment. A model the list does not hold is treated as refused (step 6)
   before the start, with the same WARN. A vendor whose list cannot be
   read (exit 4: no list source, or the read failed) skips the check and
   lets the CLI itself decide (step 6). Each reading is reported to the hub
   for the WUI picker (N1).
4. **Words and launch.** `spool_model_args <vendor> <model>` (7.1.3)
   returns what to add: a flag for claude and grok (codex after M0); an env
   assignment for mistral, added to `SPAWN_EXEC_PREFIX`. Empty model:
   nothing, and the launch line stays byte-identical to today.
   `spawn-core.inc.sh:839` appends it after the perm and extra flags. The
   resolved model is recorded in `<spool root>/<id>/lifetime/model.txt`
   (7.1.4).
5. **Restore and rotation (Q4 `rot`).** The resume stub (`:818`) and
   `restore-core.inc.sh:140` re-resolve with `spool_agent_model` from the
   setting in force (task kind from `lifetime/category.json`), run the live
   check of step 3, and add `spool_model_args`. A changed setting is so
   taken at the next rotation or restart; a running session is never
   interrupted.
6. **Refused model (Q5 `fb`).** The start check (`lib/start-check.inc.sh`,
   `spool_start_check` rc 5 = the pane's process ended first) sees the CLI
   quit. The launcher relaunches once without the model (the CLI's own
   default) and logs `WARN model <m> refused by <vendor>, started on the
   CLI default` in the spawn log and the lane journal; `lifetime/model.txt`
   then reads `cli-default`. A second failure is an ordinary failed start.

   As built by row L4 (`scripts/spawn-window.sh`, test
   `tests/test-spawn-window-model-fallback.sh`):
   - A CLI that quits does not end its pane: the launcher prints the
     "session ... ended. Pane kept open" banner and runs a shell, so the
     start check reads it as the `session ended` dialog (rc 3), not rc 5.
     Both count as the CLI quitting, and only when this start recorded a
     model in `lifetime/model.txt`.
   - The relaunch is a `respawn-pane -k` of the same pane, running the
     launcher again with `SPAWN_REUSE_ID=1` and no setting in force
     (`SPAWN_MODEL` and `SPAWN_MODEL_MAP` unset,
     `SPOOL_AGENT_MODEL_CNF=/dev/null`). It happens once, and a second quit
     is the ordinary failed start (exit 11, or exit 4 for a dead pane).
   - The step 3 live check runs in `spawn-window.sh` before the window opens,
     for every vendor. The relaunch is limited to claude and codex, the only
     kinds the start check reads.
   - The lane journal is `<spool root>/<id>/lifetime/journal.log`, one
     `<UTC> spawn-window WARN model <m> refused by <vendor>, started on the
     CLI default (<why>)` line per fallback, where `<why>` is `not in its live
     list` or `the CLI quit at start`. The same WARN goes to stderr, which is
     the spawn log.
7. **Visible.** The plan line `adapter` gains `model=<m|cli-default>`; the
   identity record reads `--model`, `-m` and `VIBE_ACTIVE_MODEL` (row I1);
   the WUI Agents page may show the identity's model (row W1, optional).

## 5. Reused, and the gaps

Reused: the one launch function and its resume stub; the brief's `Kind:`
parse and `category.json`; the cnf + conf-validator + tpl-gen path of
`agent_split_by_kind`; the hub per-kind table pattern (RLS, store, show
action) and the Split page; the identity map's `model` field.

Gaps:

- **G1** No cnf key and no resolver for a model.
- **G2** The adapter is not handed the task kind.
- **G3** No list of models: claude has no list command; grok's list may
  call the vendor (its cache file does not); vibe's sits in a per-user
  config; agy, qwen and codex are unmeasured (M0).
- **G4** The mistral cnf model is not what runs (3.3): a hand-set
  `active_model` beats it. `VIBE_ACTIVE_MODEL` at launch sets it per seat.
- **G5** The identity map misses `-m` and env-set models.
- **G6** A model with no `model_prices` row is unpriced (spec 121): the
  validator warns; the price row is a separate lane.
- **G7** The list depends on the CLI version (spec 142, and the controlled
  update `do_spl_cli_update` of spec 102 9.1). With the live read (Q3) a
  CLI update changes the list at the next read; each reading reported to
  the hub carries the CLI version it came from.
- **G8** claude has no list command (3.2): its live list is the aliases its
  installed `--help` names (`fable`, `opus`, `sonnet` on 2.1.323). A full
  model name is not listable, so the live check passes any syntax-valid
  full claude name and leaves it to the CLI (step 6).

## 6. Build order (rows a later lane can take in parallel)

Every row works against the contracts of 7.1, so all rows except L2..L4 and
W1 can start at once (L1, A1, C1, H1, I1, M0 in parallel). Each row lands with its test and its red control
(developer guide 2.12.1).

| row | what | files | depends on | done test | red control |
|---|---|---|---|---|---|
| M0 | measure agy, qwen, codex: model setting and list command from `--help` on a box that has each CLI; fill 3.2 and 7.1.3 | this spec | none | the three rows of 3.2 cite a CLI version and a help line | n/a (doc) |
| C1 | cnf `env.box.agent_model` (7.1.1), shipped empty; conf-validator model; tpl-gen render | `csi-spl-cnf/csi-spl/all.env.yaml`, `csi-spl-cnf/src/python/conf-validator/EnvModels/agent_model.py` (new) and its test, `csi-spl-cnf/csi-spl/{dev,prd}.env.json` | none | validator test: a model failing the syntax of 7.1.2 is refused, a cell for an unknown task kind or vendor is refused, an UNVERIFIED vendor with a non-empty model is refused; `do_tpl_gen` then `git diff --exit-code` clean | a test copy with `claude: "a b"` passes the validator -> the test fails |
| L1 | `spool_agent_model`, `spool_model_args` (7.1.2, 7.1.3) | `lib/spool-env.inc.sh`, `tests/test-spool-agent-model.sh` (new) | contract 7.1.1 (fixture cnf) | the resolution order of 7.1.2, case by case; empty in, nothing out; a model with a quote is refused | swap steps 3 and 4 -> a case fails |
| L2 | launch: `SPAWN_TASK_KIND` export, the words at `:839` and `:818`, the mistral env in `SPAWN_EXEC_PREFIX`, chain `_ch_flags`, plan line `model=`, `lifetime/model.txt` | `scripts/spawn-window.sh`, `scripts/spawn-core.inc.sh`, `scripts/spawn-mistral.sh`, `scripts/spawn-chain-core.inc.sh`; tests `tests/test-spawn-dry-run.sh`, `tests/test-spawn-window-dry-run.sh`, `tests/test-spawn-chain.sh` | L1 | with the empty cnf every existing dry-run launch line is byte-identical; with `default.claude: sonnet` the launch and the resume stub each carry `--model 'sonnet'` once | drop the words from `:818` -> the resume-stub case fails |
| L3 | restore and rotation re-resolve the model from the setting in force, with the live check (Q4 `rot`) | `scripts/restore-core.inc.sh`, `scripts/restore-mistral.sh`, `tests/test-agent-identity-restore*.sh` | L1, A1 | a seat spawned with `sonnet`, the cnf then set to `opus`: its restore line carries `--model 'opus'`; with the setting emptied it carries none | a restore that reads `lifetime/model.txt` instead -> the case fails |
| L4 | refused model (Q5 `fb`): relaunch once on the CLI default, WARN in the spawn log and the lane journal, `model.txt` = `cli-default` | `lib/start-check.inc.sh` caller in `scripts/spawn-window.sh`, its test | L2 | a stub CLI that exits on `--model x` is relaunched once without it, the WARN is logged once, a second exit is a failed start (no third launch); a model missing from the live list starts without it at once, same WARN | a stub that does not exit -> no relaunch and no WARN, and the test asserts both |
| L5 | rotation, peer restart and lane restart re-resolve the task kind and run the live check (Q4 `rot`): rotation and peer restart reach L2's `sw_category` respawn read (`SPAWN_REUSE_ID=1`) and L4's live check; rotation, whose `SPAWN_START_CHECK=0` skips spawn-window's quit check, refuses a CLI that quit with the model itself (`spl_rotate_model_quit`, section 11.2: no respawn on the CLI default); the lane restart's own `claude` line takes the model like a restore (`spl_lane_restart_model`, resolved once, before the old session is touched) and refuses one the CLI does not take (section 11.2) | `csi-spl-orc/src/bash/run/spl-rotate-lib.func.sh` (`spl_rotate_spawn`), `csi-spl-orc/src/bash/run/spl-lane-restart.func.sh` (`spl_lane_restart_pane_cmd`); tests `csi-spl-orc/src/bash/tests/{lane-rotate,peer-restart,lane-restart}.tst.sh`, `csi-spl-orc/src/bash/tests/model-launch.inc.sh` (new) | L2, L4 | a lane spawned with `Kind: tests` (its `lifetime/category.json`) and cnf `by_kind.tests.claude: opus`, rotated: its launch carries `--model 'opus'` once; peer restart and lane restart the same; a model missing from the live list refuses the rotation and the lane restart (section 11.2; the rotation no longer skips the check) | drop the `category.json` read -> the rotated launch falls back to `default.claude` and the case fails |
| A1 | `spool_agent_models VENDOR` (7.1.6), the live read: grok `grok models` (M0 first confirms it makes no paid call; until then the CLI's own cache file), vibe's `[[models]]` names and aliases, claude's `--model` help aliases (G8), agy's `agy models` column 1 (wired by SPL-7375 on the measure of 10.1 item 1; qwen and codex have no source, exit 4); a reading is reported to the hub (`PUT /v1/boxes/{box}/agent-models/{vendor}`, 7.1.5); `do_spl_agent_models_list` prints it by hand | `lib/agent-models.inc.sh` (new; L1 owns `lib/spool-env.inc.sh`, so A1 never edits it), `csi-spl-orc/src/bash/run/spl-agent-models-list.func.sh` (new), `csi-spl-orc/src/bash/tests/spl-agent-models-list.tst.sh` (new) | contract 7.1.6 | stub CLIs and fixture homes give the expected list per vendor; a vendor with no source exits 4; the read never writes the cnf | a model added to the stub's output is missing from the list -> the test fails |
| I1 | the identity map reads `-m` and `VIBE_ACTIVE_MODEL` | `scripts/agent-identity.py`, `tests/test-agent-identity.sh` | none | `grok -m grok-4.6` and a vibe pid with the env both record their model | revert the `-m` read -> the grok case fails |
| H1 | hub: `tenant_agent_model` and `agent_model_reading` (7.1.5), store, the tenant settings field, the reading routes `PUT /v1/boxes/{box}/agent-models/{vendor}` and `GET /v1/tenant/agent-model-readings`, `do_spl_agent_model_show` | `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_tenant_agent_model.sql`, `csi-spl-api/src/go/spool-hub-api/internal/store/agent_model.go`, the hub handlers and their tests, `csi-spl-orc/src/bash/run/spl-agent-model-show.func.sh` | contract 7.1.5 | on PostgreSQL (`PRE_PUSH_TIER=full`): a workspace reads only its rows (RLS); an unknown vendor or kind, or a model failing the syntax, is refused; a newer reading replaces the older | drop the RLS policy in a test copy -> the cross-workspace read case fails |
| H2 | (proposed, the holder queues it after H1) a `spool agent-models report --vendor V --cli-version X` verb (models on stdin) that sends the PUT of 7.1.5 with the box's upload token; then A1's `spool_agent_models_report` calls it and drops curl and `SPOOL_AGENT_MODELS_HUB_TOKEN` | `csi-spl-api/src/go/spool-hub-api/internal/hubclient/` (one method, as `vendor_key_lease.go`), `csi-spl-api/src/go/spool-hub-api/cmd/spool/` (the verb) and their tests | H1 | against a test hub: the verb's reading is stored and read back; a second, older reading answers `stored false` | a verb that sends no bearer -> 401 `door` and the test fails |
| W1 | WUI: a model column on the Split page per vendor and kind; choices = the latest box reading (N1) with its time and CLI version, plus a typed model (syntax-checked); empty = "CLI default"; optionally the model in Agents | `csi-spl-wui/src/components/AgentSplitKinds.vue` (or a new `AgentModels.vue`), `csi-spl-wui/src/utils/tenant-settings.mjs`, a unit test, every locale (agy review last) | H1 | unit test, and e2e on the generated bundle | saving a model with a space -> the test fails |
| D1 | docs: how to set and refresh (operations guide), pointers from specs 115 and 110, this spec's status | `csi-spl-doc/` | the rows it documents | `do_check_fleet_rules_drift` green | n/a (doc) |

## 7. Contracts

### 7.1 Binding contracts for parallel rows

#### 7.1.1 cnf keys (row C1; Q1 `bo`)

```yaml
env:
  box:
    agent_model:
      # vendor -> model; "" = the CLI's own default (nothing added).
      default: { claude: "", agy: "", grok: "", mistral: "", qwen: "", codex: "" }
      # task kind -> vendor -> model; a cell beats default.
      # Keys are the agent_split_by_kind kinds; absent = no override.
      by_kind: {}
```

No catalogue (Q3 `liv`): the validator checks the syntax of 7.1.2, the
kind and vendor names, and that a vendor whose row in 7.1.3 is UNVERIFIED
holds only `""`. Whether the CLI offers the model is checked live at spawn
(7.1.6). The block ships empty: no seat changes until someone sets a value.

#### 7.1.2 Resolver (row L1)

`spool_agent_model VENDOR [TASK_KIND]` prints one model or nothing, exit 0;
exit 2 for an unknown vendor. First non-empty wins:

1. env `SPAWN_MODEL` (a caller's own pick; the placer never sets it);
2. the workspace override for (vendor, kind), then (vendor, `*`), from
   `SPAWN_MODEL_MAP` (the line of `do_spl_agent_model_show`, H1; Q2 `bo`);
3. cnf `by_kind.<kind>.<vendor>` (Q1 `bo`);
4. cnf `default.<vendor>` (Q1 `bo`);
5. empty.

A model must match `^[A-Za-z0-9._:/-]{1,80}$`; anything else is refused
(exit 3) before it reaches a command line.

Env: `SPAWN_TASK_KIND` (the brief's `Kind:`, lower case, exported by
`spawn-window.sh`), `SPAWN_MODEL`, `SPAWN_MODEL_MAP`.

With `SPAWN_MODEL` and `SPAWN_MODEL_MAP` both unset, step 2 asks the hub
once per start (`spool_agent_model_map_load`, SPL-7771: `timeout 5 spool
agent-models map` on the token burn's push.env, exported as
`SPAWN_MODEL_MAP`; never for a lane of another workspace: `spool_lane_foreign`
judges the brief's `Workspace:` line, the lane's spool dir (its
`lifetime/brief.md`, `brief.md`, `lifetime/issue-tenant`), `LANE_TENANT` and
`SPOOL_TENANT` against push.env's workspace, and a line it cannot read counts
as another's; spawn-window, the spawn core and the restore core pass it the
brief and the lane dir before their first resolve); any answer but
exit 0 with a well-formed line, a timeout or a program without `map` leaves
steps 3 and 4 to decide, with one WARN.

#### 7.1.3 Words per vendor (row L1; M0 fills the UNVERIFIED rows)

`spool_model_args VENDOR MODEL` prints the words to add; nothing for an
empty model:

| vendor | words | where | status |
|---|---|---|---|
| claude | `--model '<m>'` | after the perm flags | measured (2.1.323 `--help`) |
| grok | `--model '<m>'` (the long form, so the identity map reads it) | after the perm flags | measured (1.0.89 `--help`) |
| mistral | `VIBE_ACTIVE_MODEL='<m>'` | appended to `SPAWN_EXEC_PREFIX` (the `env ...` prefix, `scripts/spawn-mistral.sh:63`) | measured (vibe 2.26.0 `--help`: `VIBE_*` overrides any config field); `<m>` must be a `[[models]]` name or alias |
| codex | `--model '<m>'` (the long form of `-m`, so the identity map reads it) | after the perm and extra flags | measured (codex-cli 0.166.0 `--help`: `-m, --model <MODEL>`); `-c model="<m>"`, the help's own example, needs TOML quoting, so `--model` is used |
| agy | `--model '<m>'` | after the perm flags | flag measured (1.5.14 `--help`); the value form is the id column of `agy models` (`claude-sonnet-5-5-high`), measured on 1.5.18 (10.1 item 2); an unknown id is not refused. Since 2026-12-02 (SPL-7081; owner HUM-10, t1 `da5f58a7` poll `b523f966` B) the validator lets agy hold a model, `spool_model_args agy` prints `--model '<m>'`, and the cnf default is `gemini-4-hydrogen-high` (`gemini-4-neon-high` until 2026-12-15, SPL-8083: the agy accounts offer only Hydrogen); when the quota fallback (section 10) puts its own `--model` in the extra flags, the default is not added (spawn and restore) |
| qwen | `--model '<m>'` (the long form of `-m`) | after the perm flags | measured (0.25.1 `--help`: `-m, --model`) |

#### 7.1.4 Lifetime record (row L2)

`<spool root>/<id>/lifetime/model.txt`: one line, the model the CLI was
started with, or `cli-default` (none set, or Q5 fallback). Written at every
start, restore included. A record for the identity and the logs; never an
input: a restore re-resolves (Q4 `rot`).

#### 7.1.5 Hub tables, routes and show line (row H1; Q2 `bo`)

- `tenant_agent_model(tenant_id, vendor, kind, model, updated_by, updated_at)`,
  primary key `(tenant_id, vendor, kind)`; `kind` is one of the split
  kinds or `*` (the vendor default); `vendor` is the split table's CHECK
  list; RLS as in 0163. Set through the tenant settings PATCH (field
  `agent_models`), read through its GET.
- `agent_model_reading(tenant_id, box, vendor, cli_version, models, read_at)`,
  primary key `(tenant_id, box, vendor)`, `models` a text array; RLS as in
  0163. A box reports each live reading (7.1.6) with
  `PUT /v1/boxes/{box}/agent-models/{vendor}`, body
  `{"cli_version", "models": [...], "read_at"}`, under the box's own
  tenant; a newer `read_at` replaces the row, an older one is ignored
  (answer 200 either way). The WUI reads them with
  `GET /v1/tenant/agent-model-readings` -> `{"readings": [{"box",
  "vendor", "cli_version", "models", "read_at"}]}`. Display only (N1).
- `do_spl_agent_model_show` (`ENV`, `TENANT_ID`) prints one line,
  `SPAWN_MODEL_MAP=<vendor>:<kind>=<model>,...`, the form the resolver reads.

As built by row H1 (rdb `0309_tenant_agent_model.sql`, holder GO c-002
msg `8f132278`):

- **Auth of the PUT**: the box's own upload token, as every desk REST call
  (`tokenTenant`, `csi-spl-api/src/go/spool-hub-api/internal/hub/resolve.go`;
  the same check as `vendorKeyBox` in `internal/hub/vendor_key_lease.go`).
  The reading's tenant is the token's; an `X-Spool-Tenant` naming another
  is 403 `tenant_mismatch`. `{box}` must be the token's box, else 403
  `box_mismatch`; a WUI socket's token is 403 `box_only`; no token is 401
  `door`. No new token kind. Bash cannot get that token (it is minted over
  the WS session, `internal/hubclient/hubclient.go` `Session.rest`), so the
  box side is row H2's verb.
- **Body of the PUT**: read as JSON whatever its `Content-Type`
  (`Session.rest` sends `application/octet-stream`; the token is a bearer,
  never a cookie, so this opens no cross-site form). Unknown fields, a
  model outside the 7.1.2 syntax, more than 500 models, a `cli_version`
  over 80 printable characters, no `read_at` or one more than 10 minutes
  ahead of the hub's clock: 400 `bad_reading`. An unknown vendor: 400
  `bad_vendor`. The answer: `{"box", "vendor", "stored": true|false}`.
- **Tenant settings**: `PATCH /v1/tenant/settings`
  `{"agent_models": {"<vendor>": {"<kind>|*": "<model>" | "" | null}}}`
  sets the named cells; `""` and `null` drop a cell (it then reads as the
  cnf). An unknown vendor or kind, an alias kind (`spec`, `hard`,
  `default`) or a model outside the syntax is 400 `bad_model`, and nothing
  of that PATCH is written. `GET /v1/tenant/settings` carries
  `"agent_models": [{"vendor", "kind", "model", "updated_by", "updated_at"}]`,
  sorted by vendor (the split order), then kind (`*` first); `[]` = none.
- **Readings**: `GET /v1/tenant/agent-model-readings` needs
  `tenant.settings`, like the settings GET; sorted by box, then vendor.
- **The box's read of the cells** (SPL-7771, part 1):
  `GET /v1/boxes/{box}/agent-models` -> `{"agent_models": [{"vendor",
  "kind", "model"}]}`, read-only, on the box's own upload token, the
  token's workspace only (`{box}` not the token's 403 `box_mismatch`, a WUI
  token 403 `box_only`, another workspace's host 403 `tenant_mismatch`, no
  or an unheld token 401 `door`); no writer, time or member data.
  `spool agent-models map` prints them as the resolver's line,
  `SPAWN_MODEL_MAP=<vendor>:<kind>=<model>,...`; one cell that fails the
  settings write's check refuses the whole line (exit 1), and no hub mode
  or no route is off (exit 3). No launcher reads it yet: that is part 2.

As built by row W1 (lane `c-287`, SPL-6725), the WUI side:

- **Where**: Workspace settings -> Vendor split, a third card under the
  split per kind, `csi-spl-wui/src/components/AgentModels.vue` (mounted by
  `src/pages/tenant-settings/split.vue` for `tenant.settings` only). One row
  per kind: **Every kind** (`*`) first, then the seven split kinds; one
  text cell per vendor.
- **Choices (N1)**: each cell's `<datalist>` holds its vendor's newest
  reading of any box (`agentModelReadingsOf`, `src/utils/tenant-settings.mjs`);
  one line per vendor names that reading's box, time (UTC) and CLI version,
  or says no box has read it yet. A typed model is taken too.
- **Syntax**: `AGENT_MODEL_RX` (`^[A-Za-z0-9._:/-]{1,80}$`, 7.1.2). A cell
  outside it is marked, the rule is named and Save stays off; the PATCH body
  builder (`agentModelsPatchOf`) throws `bad_model` before anything is sent.
- **Empty**: an empty kind cell shows its vendor's Every kind model as its
  placeholder, else "CLI default"; saving an emptied cell sends `""`, which
  drops it (it then reads as the cnf `env.box.agent_model`).
- **Save** sends only the changed cells:
  `PATCH /v1/tenant/settings {"agent_models": {...}}`.
- Not built: the optional model column on the Agents page.
- Tests: `csi-spl-wui/tests/unit/agent-models.test.mjs`,
  `csi-spl-wui/tests/e2e/agent-models.test.mjs` (`PROVE_RED=space-save`).

**Follow-up (owner msg dab5efc8, SPL-6804):** the owner saw the cells as
plain text boxes on Android Chrome (a `<datalist>` input draws as one there)
and ruled "Those should be drop downs not text boxes". Every cell is now a
`<select>` (same `data-test` ids and `aria-label`); the bullets above that
say "text cell", "`<datalist>`" and "A typed model is taken too" are
superseded:

- **Options**: first the empty option, labelled as the placeholder was (the
  vendor's Every kind model for a kind cell that has one, else "CLI
  default"); then each model of the vendor's newest reading; then the cell's
  stored model when no reading holds it, so a saved model is never dropped or
  silently changed by opening the page.
- **No free typing** (owner's call), and no `<datalist>`. A model no box has
  read yet is set through the cnf `env.box.agent_model` until a box reads it.
- Save, the dirty check, the changed-cells-only PATCH and `agentModelsPatchOf`
  are unchanged. The syntax check of `AGENT_MODEL_RX` stays as a guard, but a
  select cannot produce a bad value.
- Test: `tests/e2e/agent-models.test.mjs` chooses by select; step 6b proves a
  stored model missing from the reading is still the selected option.

#### 7.1.6 Live list (row A1; Q3 `liv`)

`spool_agent_models VENDOR` prints the models the installed CLI offers,
one per line, read at call time; exit 0 with a list, exit 4 when the vendor
has no list source or the read failed (the caller then skips the check),
exit 2 for an unknown vendor. Never a paid call; never writes the cnf.
Sources: grok `grok models` (M0 confirms it is a free list call; until then
the CLI's own `<agent home>/.grok/models_cache.json`), mistral the
`[[models]]` `name` and `alias` of `<agent home>/.vibe/config.toml`, claude
the aliases its `--help` names for `--model` (a full claude name passes on
syntax alone, G8), agy column 1 of `agy models` (a list call, not a
model call: 10.1 item 1, and section 9.7), qwen and codex none (exit 4).
It also prints the CLI
version on stderr as `cli=<version>`, which the hub report carries.

## 8. Not in this spec

A price row for a new model (spec 121, a separate lane); reasoning effort
(grok-token-burn 6/6 measured that it acts on under 1% of grok's tokens);
switching the model of a running session; any paid model call.

## 9. Changes from v0.1

Folds the owner's answers (HUM-10, t1 `815215f5`, msg `0d33aa83`, poll
`ccb3a406`): Q1 `bo`, Q2 `bo`, Q3 `liv`, Q4 `rot`, Q5 `fb`.

- Section 1: the decided table with the answers verbatim; N1 (the WUI
  picker under a live list); the v0.1 form kept as 1.1.
- Section 4: step 3 is the live check; step 5 re-resolves at every restore
  and rotation; step 6 is the fallback only.
- Section 5: G7 reworded for the live list; G8 (claude has no list
  command) added.
- Section 6: C1 checks syntax only; L3 re-resolves (Q4 `rot`); L4 is the
  fallback (Q5 `fb`); A1 is the live read, not a cnf refresh; H1 adds the
  reading table; W1 offers the latest reading plus a typed model; H1 and W1
  no longer depend on an open question.
- Section 7.1: 7.1.1 drops `catalogue`; 7.1.2 and 7.1.5 drop the
  conditions; 7.1.4 is a record, not an input; 7.1.5 adds
  `agent_model_reading`; 7.1.6 (the live list) is new.

### 9.1 Changes from v0.2

Folds the R7 review notes (a-069, agy PASS on `9ff267a3b`), spec text only:

- N1: row A1 owns a new `lib/agent-models.inc.sh`; `lib/spool-env.inc.sh`
  stays row L1's, so the two parallel rows touch no common file.
- N2: the reading routes are named in row H1, row A1 and 7.1.5:
  `PUT /v1/boxes/{box}/agent-models/{vendor}` (a box reports a reading) and
  `GET /v1/tenant/agent-model-readings` (the WUI reads them).

### 9.2 Changes from v0.3

Row M0 (lane `c-888`), sections 3.2 and 7.1.3 only, measured from
`--version` and `--help` on a second box (no model call, no list command
run):

- 3.2: the agy (1.5.14), qwen (0.25.1) and codex (codex-cli 0.166.0) rows
  cite their help lines and their list source: agy `agy models` (not run,
  unknown whether it asks the vendor), qwen none (its models.dev registry
  is not the account's list), codex `codex debug models --bundled`
  (offline by its help) and its `models_cache.json`. The note under the
  table says that `grok models` (1.0.92) goes through the local leader and
  its help does not show a free call: UNVERIFIED.
- 7.1.3: codex `--model '<m>'` (was `-c model='"<m>"'`, unverified), qwen
  `--model '<m>'`, agy `--model '<m>'` with its value form open: agy's
  settings hold a display name with spaces and parentheses, outside the
  syntax of 7.1.2. That contract question goes to the spec's editor.

### 9.3 Changes from v0.4

Row H1 (lane `c-894`, holder GO c-002 msg `8f132278`): 7.1.5 gains "As
built by row H1": the PUT's auth (the box's upload token, `{box}` = the
token's box), its body and answer codes, the tenant settings shapes of
`agent_models`, and the readings GET's permission. Section 6 gains the
proposed row H2 (the `spool` verb that sends the PUT), which closes the
contract gap A1 raised (c-884 msg `0b5a2bc7`).

### 9.5 Row W1 as built

Row W1 (lane `c-287`, SPL-6725): 7.1.5 gains "As built by row W1" (the
Split page's model table, its choices, the syntax check, Save). The
status line is left to row D1.

### 9.6 Row D1: status and docs (v0.7)

Row D1 (lane `c-412`, SPL-6742), measured on `origin/master` `e6e9b2fd8`:
the status line names the landed rows (`git log origin/master --grep 'spec
184 row'`: L2 `d739b7614`, L3 `af1e4dd86`, L4 `3e0d9b961`, L5 `566080ade`,
H2 `2d8d0523d`, H3 `1989d4ff9`, W1 `d5e66eaed`) and points to the new
operations page `csi-spl-doc/doc/md/agent-model-per-kind.md`. Specs 115
(section 3.4) and 110 (section 2.3) point to it. Found while writing it, not
changed here (code of other rows):

- Nothing outside tests and docs sets `SPAWN_MODEL_MAP`, so a WUI setting
  reaches no launch. Was also: no box sent a reading; since SPL-7284 every
  box's token burn cron sends them (once a day, after a CLI update; see
  [agent-model-per-kind.md](../../doc/md/agent-model-per-kind.md) 2.1).
- `spool_model_args` (`lib/spool-env.inc.sh`) adds words for claude, grok
  and mistral only; 7.1.3 calls the agy, qwen and codex rows measured, yet a
  workspace model for them is dropped silently (the cnf validator refuses
  them).
- Lane handover mode B (`csi-spl-orc/src/bash/run/spl-lane-handover.func.sh:258`)
  takes the task kind only from the first `Kind:` line of the handover
  brief (the old lane's `lifetime/brief.md`, embedded); no brief there, no
  `by_kind` model.

### 9.4 Changes from v0.5

Section 10 is new (lane `c-738`, issue SPL-6661): the agy quota and model
measurements, the alternative-model fallback's design and its build. 7.1.3:
the agy value form is now measured (10.1, item 2).

### 9.7 agy's live list wired (SPL-7375)

The owner (HUM-10, t1 `bec13d31`, msg `6d951771`) found the Antigravity
column of the Split page offering only "CLI default": no box read agy's
list, as `spool_agent_models` still returned exit 4 for agy. It now reads
column 1 of `agy models`, as the agent user, bounded by
`SPOOL_AGENT_MODELS_AGY_TIMEOUT_S` (default 20 s), and the box's report
sends it. Measured on agy 1.5.25, 2026-12-06: `agy models` n=3, rc 0,
~1.9 s each, stdin `/dev/null`, no prompt, 20 ids; agy's quota
(`agy-quota-read.py`) read before and after was the same in all four
buckets: a list call, not a model call. A spawn and a restore now check
agy's model against this list (section 4 step 3), as they do for grok and
mistral. qwen and codex still have no source.

## 10. agy alternative-model fallback (SPL-6661)

The owner's words (HUM-10, t1 #spool-hub-ops, topic `6a27166d`): "agy
external models must be utlized better ..." (msg `41509d39`), and "we need
to setup a system that once agy reaches some threshhold for it's weekly or
5hours limit we should switch to it's alternative models , by the means
similar t othe one described in this post" (msg `72c52eaa`; the post is msg
`6e0e1d52`: a wrapper outside agy reads the quota and relaunches agy with
`--model claude-...`).

### 10.1 Measured (agy 1.5.18, one box, 2026-11-27 17:2x-17:4xZ)

No prompt was sent and no model was called in any of these.

1. **Model ids.** `agy models` (n=1, rc 0) prints 27 lines
   `<id> TAB <display name>`; stderr says "Fetching available models..."
   (it asks the vendor, `fetchAvailableModels`, not a generate call). The
   non-Gemini ids: `claude-opus-5-5-{low,medium,high}`,
   `claude-sonnet-5-5-{low,medium,high}`, `gpt-oss-120b-medium`. The
   Gemini ids: `gemini-4-{neon,carbon,argon,hydrogen}-<effort>`,
   `gemini-pro-orchestrator`, `gemini-pro-orchestrator-{neon,argon}`,
   `gemini-3.8-flash-{low,medium,high}`.
2. **`--model` value form**: the id of column 1. `agy --model
   claude-sonnet-5-5-high`, started with no prompt, shows "Claude Sonnet 5.5
   · high" in its status line (n=1). **An unknown id is not refused**:
   `agy --model bogus-model-x` started silently on "Gemini 4 Neon · high"
   (n=1). So the refused-model path of 4 step 6 never fires for agy; a model
   is passed only when `agy models` lists it.
3. **A separate quota pool.** The language server's
   `RetrieveUserQuotaSummary` answers two groups: "Gemini Models" (buckets
   `gemini-weekly`, `gemini-5h`) and "Claude and GPT models" (Claude Opus
   5.5, Claude Sonnet 5.5, GPT-OSS 120B; buckets `3p-weekly`, `3p-5h`),
   with "Within each group, models share a weekly limit and a 5-hour
   limit." First reading (17:31Z): gemini-weekly 0.0899 (reset
   2026-12-03T07:01:52Z), gemini-5h 0.466; 3p-weekly 1.0, 3p-5h 1.0. n=4
   readings that afternoon, the Gemini weekly falling (0.0899 -> 0.0830)
   while the 3p pool stayed at 1.0.
4. **Read without a model call.** agy has no CLI verb for its quota
   (`agy --help`: no usage subcommand). Its in-process language server
   answers once a session exists: start an own `agy acp` with env
   `ANTIGRAVITY_SERVER_CSRF_TOKEN=<own token>`, send ACP `initialize` and
   `session/new` (no prompt), then `POST
   http://127.0.0.1:<port>/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary`
   with headers `Connect-Protocol-Version: 1` and `x-codeium-csrf-token:
   <own token>`, body `{}`; then `session/close`. The server listens on two
   loopback ports; the plain-HTTP one answers (the other is HTTPS). The
   token is enforced: a wrong or missing one is 401. Its own
   `acp-server-*.log` files (n=3 probes) hold no `streamGenerateContent`
   call, only `loadCodeAssist` and `fetchAvailableModels`. Time: 1.5 s
   (n=1). This reads no other seat's process.
5. **What agy prints when a pool is out.** Gemini, from the watchdog's
   capture (fixture `csi-spl-orc/src/bash/tests/fixtures/wd-situations/s2-agy-quota.pane`):
   "⚠ Individual quota reached. Please upgrade your subscription to
   increase your limits. Resets in 13h53m38s." The Claude and GPT pool's
   text: **UNVERIFIED** (it was at 1.0, not provoked). Whether `agy
   --conversation <id> --model <m>` moves a resumed conversation to `<m>`:
   **UNVERIFIED** (not run: it would resume a real seat's conversation).

### 10.2 Design

- **Switch**: cnf `env.box.agent_split.agy_fallback` (`all.env.yaml`),
  validated by `csi-spl-cnf/src/python/conf-validator/EnvModels/agy_fallback.py`.
  `enabled` is `true` since 2026-11-28 (owner HUM-10, t1 `6a27166d`, poll
  `83ec0fe4`, msg `511002e0`: "GO", SPL-6757); it shipped `false`.

  | key | shipped | meaning |
  |---|---|---|
  | `enabled` | `true` (shipped `false`) | `false` = off: nothing read, written or added; every agy launch line as before |
  | `weekly_min` | `0.05` | gemini-weekly below it switches |
  | `five_hour_min` | `0.05` | gemini-5h below it switches |
  | `alt_min` | `0.10` | an alternative is taken only while its pool's weekly and 5h both hold this much |
  | `models` | `claude-sonnet-5-5-high`, `claude-opus-5-5-high`, `gpt-oss-120b-medium` | tried in order; each must be listed by `agy models` (10.1 item 2); no Gemini id (the validator refuses one) |
  | `kinds` | `specs_and_docs`, `tests`, `simple_coding`, `complex_coding` | the brief's `Kind:`; the validator refuses any other (i18n, secret, orchestration, review). A review seat is not held to it (below) |
  | `cache_s` | `300` | a quota or model reading is reused this long |

- **Where it switches**: only where a seat starts, never inside a session:
  `spawn-agy.sh` and `restore-agy.sh` set `SPAWN_EXTRA_FLAGS` /
  `RESTORE_EXTRA_FLAGS` to `--model '<id>'` from
  `spool_agy_fallback_flags` (`csi-spl-orc/src/bash/features/spawn-agents/lib/agy-fallback.inc.sh`).
  A restore decides again from the quota at that moment and the seat's own
  briefs, read after the box env is resolved (a preset `SPOOL_AGENT_USER`
  never skips it): the brief passed in, the seat's task brief
  `<spool root>/<seat>/lifetime/brief.md` (kept across rotations and
  restarts), and the brief its `lifetime/prompt.txt` names (a `briefs/`
  file or a `lifetime/brief.md`). The kind is the first `Kind:` line of
  those, in that order, so a rotation or watchdog-restart seed with no
  `Kind:` of its own decides by the task's brief. A seat restored after
  the Gemini reset goes back to Gemini. A rotation restarts through the
  same launchers. The launch core (`spawn-core.inc.sh`,
  `restore-core.inc.sh`, rows L2 and L3) is not touched.
- **The reading**: `scripts/agy-quota-read.py` (10.1 item 4), run as the
  agent user, cached in `<spool root>/dispatch/vendor-probe/agy-quota.tsv`;
  `agy models` cached in `agy-models.tsv` beside it. A read that fails
  keeps agy's default: a failed read never stops a start. Each read is
  bounded: `agy-quota-read.py` waits on agy's output with `select` up to
  its `--timeout`, and both reads run under `timeout`
  (`SPOOL_AGY_READ_TIMEOUT_S`, default 60 s), so a stalled `agy acp` or
  `agy models` ends as an unread reading. The two reads share one budget,
  kill grace included (`SPOOL_AGY_READ_BUDGET_S`, default 80 s): the
  second read gets what is left, and none starts with under 10 s left, so
  two stalled reads (60 + 5, then 10 + 5) stay below the 120 s a watchdog
  restart waits for the seat (`WD_START_WAIT`; R7 c-795 N4: 2 x 65 s did
  not). `SPAWN_DRY_RUN=1` starts no agy
  and writes nothing: only a fresh cached reading decides, else the
  reading counts as unread.
- **agy answered** (SPL-7769): a fresh quota read (not a cache hit) with
  `gemini-weekly` and `gemini-5h` both above 0 and at or above their marks
  touches `vendor-probe/agy.ok` (`_spool_agy_fb_mark_ok`, best effort). The
  placer (`spl_spawn_place_agy_out`) drops every limit record not newer than
  that file, so a stale banner stops holding agy restarts once agy answers.
  A failed, empty or low read writes nothing.
- **Review seats** (owner HUM-10, t1 `6a27166d`, poll `ae919276`, msg
  `d3d760e2`: "ANY — Yes, always, and accept a same-vendor review";
  SPL-6757): a review seat falls back like a doc or coding seat, on every
  row and whatever its `Kind:` (a `Kind: review` brief is not held to
  `kinds`). An agy seat running a `claude-*` model still counts as a
  claude review (rounds rulebook 2.7.2); on a claude author's row that
  same-vendor review is accepted, for a fallback seat only. Any one of
  these, in any of the seat's briefs (above), marks a review seat: `Kind:
  review`; `review`, `reviewer`, `R7` or `panel` in a file name or in ANY
  heading (a watchdog-restart seed nests the task brief, with its own
  heading, under its section A); any `Author:` line, plain, bold, a list
  item (`- **Author:**`) or a table row (`| Author | c-123 |`) (c-795 N3).
  Its reason line starts `a review seat (owner d3d760e2):`. Until
  2026-11-28 a review seat never fell back (c-001 `847c41a2`).
- **Review-go, measured** (`csi-spl-orc/src/bash/run/spl-review-go.func.sh`
  check [2], `grep -n 'shares the vendor'` -> line 883): the cross-vendor
  check compares the id letters of reviewer and author, so a fallback seat
  `a-<n>` reviewing a `c-<n>` author passes it unchanged. The review line
  check did not: `_spl_review_line_reviewer`
  (`csi-spl-orc/src/bash/run/spl-review-line-check.func.sh`) refused
  `review: a-<n> claude ...` with `SYNTAX FAIL vendor 'claude' is not
  a-<n>'s (agy)` (measured: case 38 of `spl-review-go.tst.sh` red, rc 8,
  before the fix). It now accepts `claude` on an agy id only when that
  seat's record on this box (below) names a model and says
  `effective_vendor` `claude`; its own `agy` stays valid. So the line names
  the model's vendor, review-go GOs it (case 38), and a plain claude seat on
  a claude author's row is still refused (case 2). Tests: line check case
  8b (red controls: no record, agy's default, a gpt alternative, grok).
- **The record**: each decision with the switch on writes
  `<spool root>/<seat>/lifetime/agy-fallback.json`
  `{"at", "model", "effective_vendor", "review", "why"}` (`model` empty =
  agy's default; `effective_vendor` `claude` for a `claude-*` model, else
  `agy`; `review` true for a review seat)
  and one `agy fallback: <model|default>: <why>` line on the launcher's
  stderr. The identity map already records `--model` from the process's
  argv (3.5), so `<spool root>/agents/<seat>.json` names the model too.
  The review line check reads `effective_vendor` (above). The lane
  map has no model column: the record and the identity map are where the
  model that ran is seen.
- **Not here**: the placer still holds an agy row while agy is out on
  every box (`spl_spawn_place_agy_hold`); with the switch on, a row placed
  while Gemini is low but not out falls back at its start. Letting the
  placer launch a doc or coding agy row on the alternative pool while
  Gemini is OUT is row F3.

### 10.3 Build rows

| row | what | files | state |
|---|---|---|---|
| F0 | measure (10.1) | this spec | done |
| F1 | cnf block + validator, shipped off | `csi-spl-cnf/csi-spl/all.env.yaml`, `EnvModels/agy_fallback.py`, `EnvModels/agent_split.py`, `tests/test_agy_fallback.py`; the `{dev,prd}.env.json` render | done; since F5 case 1 asserts the block is on; red control: the block set `enabled: false` -> case 1 fails |
| F2 | reader, decision, adapters | `scripts/agy-quota-read.py`, `lib/agy-fallback.inc.sh`, `scripts/spawn-agy.sh`, `scripts/restore-agy.sh`, `tests/test-agy-fallback.sh` (stubbed agy, no quota spent) | done; R7 a-766 W1-W3 fixed: cases 12-15 |
| F3 | the placer launches a doc or coding row placed as agy while Gemini is out, when F2 would pick an alternative | `csi-spl-orc/src/bash/run/spl-spawn-place.func.sh` and its test | proposed |
| F4 | the owner's ruling on review seats: ANY (msg `d3d760e2`); review seats fall back, the fallback seat's same-vendor review is accepted | `lib/agy-fallback.inc.sh`, `tests/test-agy-fallback.sh` (cases 7, 7b, 12, 16, 17), `spl-review-line-check.func.sh`, `spl-review-line-check.tst.sh` case 8b, `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh` case 38, rounds rulebook 2.7.2 | done (SPL-6757); red control `AGY_FB_RED=1` (the old review exclusion planted back) -> 17 checks of cases 7-17 fail |
| F5 | switch it on | cnf `enabled: true`, the `{dev,prd}.env.json` render | done (owner msg `511002e0`, SPL-6757); case 19; red control `AGY_FB_RED=cnf` (a copy set `false`) -> case 19 fails |

## 11. The model that ran must be the cnf model (SPL-7759)

### 11.1 What happened, measured (one box, 2026-12-11, agy 1.5.29)

Three agy seats (a-136, a-140, a-141) were launched with
`--model gemini-4-neon-high` and ran `gemini-4-hydrogen-high` on every call
(34, 27 and 32 calls in their `transcript.jsonl`), spending the Gemini week
in 16 minutes. Two causes, both proven from recorded logs:

1. **The agy login changed account.** At 20:42:42Z an interactive agy start
   logged out and signed in again (consumer OAuth, 20:43:40Z). The account
   (compared by the first 8 hex of the sha256 of its address, never the
   address) went from `bada3287` to `45bff7b3`, which offers only the four
   Hydrogen models. agy's cli log then shows `Failed to resolve model flag
   gemini-4-neon-high`, and agy ran its saved `settings.json` `.model`, a
   display-name alias that this account maps to Hydrogen High. agy does not
   refuse and does not warn.
2. **Our live check never read agy's list.** spawn-window's live check ran
   `agy models` as the box user, whose agy is not signed in ("Please sign
   in", rc 1). An unread list skipped the check, so no agy spawn was ever
   checked; section 9.7's "as the agent user" held only when the caller
   already was that user.

What agy obeys: `--model <id>`, for a new and a resumed (`--conversation`)
session, when the signed-in account's model list holds the id. Otherwise
it silently uses `settings.json .model`. `jetski_state.pbtxt` holds no
model. Since when: per seat and day, every seat on both boxes ran its cnf
model from 2026-12-02 (the Neon default, `58fc56689`) until the three seats
above.

### 11.2 The rule: refused, never the CLI default

Owner HUM-10, msg `5d24fb2f` ("this should not repeat"), relayed by
c-003 (msg `662833b8`): a model the CLI does not take **refuses the
start**, for every vendor. It **replaces row L4 (Q5 `fb`)**, under which a
refused model started once more on the CLI default. On 2026-12-11 that
default was the model the owner had chosen against.

- **Before the start** (spawn-window, restore): the live list is read as
  the agent user (`spool_agent_models`, `spool_agent_exec`). A model it
  lacks is refused with one line, `<vendor> model refused: wanted <id>, its
  live list offers: <ids>. ... Fix: ...`, written to the spawn log and the
  lane journal, with one alert (a blocker to the orchestrator,
  `spool_model_alert`). spawn-window exits 17. An unread list is one WARN,
  and the first-call check below still guards the seat.
- **At the start**: a CLI that quits with the model on its line is refused
  the same way (no relaunch on the default): spawn-window's `sw_model_quit`,
  and for a rotation, which skips that check, `spl_rotate_model_quit` (the
  reason is the rotation's FAIL row and one journal line; the old session
  keeps the lane).
- **A lane restart** (`do_spl_lane_restart`, SPL-7773) does both: an unlisted
  model is refused (exit 17, one alert) while the old session still runs, and
  a respawn that brings up no claude with the model is said and alerted, then
  `seat_fail_action` acts, whose own respawn carries the model too.
- **After the start** (agy and claude): `model-call-watch.sh`, detached,
  reads the seat's own session log (agy `transcript.jsonl`, claude
  `<session>.jsonl`; only calls at or after the start count, so a resumed
  log's old calls do not). At the first call whose id differs, it stops the
  pane and writes `agy model mismatch: wanted <id>, got <id>` to
  `lifetime/model-check.txt` and the journal, with one alert. A seat costs
  at most that one call. grok, mistral, qwen and codex have no log reader
  yet: the list check is their guard. It starts after a spawn, a restore
  and a lane restart (SPL-10389: once per claude that came up, the
  fallback's respawn and a lane restarting itself included), the last two
  through `spool_model_watch_start`, which first stops a watcher an earlier
  start of the seat left running (`lifetime/model-watch.pid`). The seat's
  log is the newest one with a user input that starts with a seed of that
  seat (spawn, restore note or lane restart); a log that only mentions the
  seat's paths is not. After a lane restart only calls later than the
  respawn count, never the last one of the session it ended.

Code: `lib/model-guard.inc.sh`, `scripts/model-call-watch.sh`,
`lib/agent-models.inc.sh`, `scripts/spawn-window.sh`,
`scripts/restore-core.inc.sh`, `csi-spl-orc/src/bash/run/spl-rotate-lib.func.sh`,
`csi-spl-orc/src/bash/run/spl-lane-restart.func.sh`.
Tests: `tests/test-model-guard.sh` (recorded transcripts in
`tests/fixtures/model-guard`, no live CLI call),
`tests/test-spawn-window-model-fallback.sh` and
`csi-spl-orc/src/bash/tests/lane-rotate.tst.sh` case 37 and
`csi-spl-orc/src/bash/tests/lane-restart.tst.sh` cases 9, 11 and 12.

### 11.3 A login that changes account, and the daily audit

c-003 (msg `c982eabd`): an account change of a vendor login on a box is
itself an alert, and a cached model list is thrown away when it happens.

- `spool_agent_account_hash <vendor>` (`lib/model-guard.inc.sh`) reads the
  signed-in account as the first 8 hex of the sha256 of its lower-cased
  address, never the address. For agy it reads the `applyAuthResult:
  email=` line of the newest **started** cli log, ordered by name: a seat
  started before a re-login keeps writing its old log, so the newest
  written log can name the old account. For claude it reads
  `.oauthAccount.emailAddress` of the agent user's `.claude.json`. Other
  vendors have no reader yet (exit 4).
- agy's model-list and quota caches (`vendor-probe/agy-models.tsv`,
  `agy-quota.tsv`) keep the hash they were read under in `<file>.account`.
  A reading under another account is read again (`lib/agy-fallback.inc.sh`).
- `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_agent_model_audit`, daily
  from cron (manifest row `agent-model-audit`, 06:17 box time), posts one
  #alerts line when a login's account hash changed since the last run, or
  when a seat's session log of the last 24 h holds calls of a model the cnf
  does not name. The cnf names the `agent_model` default, every `by_kind`
  cell and, for agy, the `agy_fallback` models. The calls are counted by
  `scripts/model-audit.py`, on the seat the log's first user input names,
  never one from a file the session read; a GC pass is `gc@<box>` (SPL-8303).
  Test: `csi-spl-orc/src/bash/tests/agent-model-audit.tst.sh`.
  A claude login that moved between two accounts the Auth Replicator trusts
  (`_ar_trusted`, its SPL-8387 go; matched on the first 8 hex of their
  sha256) is one INFO line in the log, not an alert (SPL-8512).

Not yet covered (outside this lane, to file separately): the WUI's per-kind
model values reaching a launch on the same path as the cnf (section 3.4,
"not yet wired"), and a first-call reader for grok, mistral, qwen and codex.

### 11.4 agy pinned to Hydrogen (SPL-8083)

On 2026-12-15 the agy accounts offered only the Hydrogen models, so the
guard of 11.2 refused every agy start that asked for Neon ("wanted
gemini-4-neon-medium, got gemini-4-hydrogen-medium"). Owner HUM-10, t1
`65548771`, msg `17f87ac0`, poll `1c73193d` answer A: switch agy to Gemini
4 Hydrogen. The cnf `env.box.agent_model` pins, same effort as before:

| cell | was | now |
|---|---|---|
| `default.agy` | `gemini-4-neon-high` | `gemini-4-hydrogen-high` |
| `by_kind.specs_and_docs.agy` | `gemini-4-neon-medium` | `gemini-4-hydrogen-medium` |

The Neon ids that remain in tests are fixtures of the mismatch guard (a
seat that asked for one model and ran another), not pins.
