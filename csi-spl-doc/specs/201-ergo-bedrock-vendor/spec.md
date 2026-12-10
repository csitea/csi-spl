# Spec 201: Amazon Ergo on Bedrock as an agent vendor of the fleet (OpenCode CLI)

Version **v1.0** (2026-12-05). Authored by lane c-239 (claude).
Placement slug: `c002-spl-ergo-bedrock-vendor-spec`.
Epic: **SPL-2402**. Issue: **SPL-7318**. Kind: **specs_and_docs**.
Authority: dispatch task `dispatch-09282de1`, the dispatch lease holder.
Template: [spec 161](../161-cursor-codex-vendors/spec.md) (Codex) and
[spec 110](../110-mistral-vendor/spec.md) (mistral). Spec 201 was the next
free number on origin/master when written (`git ls-tree origin/master
csi-spl-doc/specs/` -> highest `200-prompt-docs`).

Docs only. This spec changes no code, no cnf and installs nothing; section 10
splits the build into small lanes.

---

## 0. Owner asks and decisions (verbatim)

HUM-10, t1 topic `09282de1-d9de-47ab-8f59-a7bd5f0e35b3`, 2026-12-05
03:27:58Z..03:28:50Z:

| msg | text |
|---|---|
| `c451c282` | "Take the new Amazon Ergo model into use." |
| `7683233f` | "Option 3: Proxy-Free CLI Alternatives (OpenCode & Codex CLI) If you want to connect directly to Amazon Bedrock without running a local translation proxy: OpenCode: Connects directly to https://bedrock-runtime.us-west-2.amazonaws.com/openai/v1 using @ai-sdk/openai-compatible and AWS_BEARER_TOKEN_BEDROCK. OpenAI Codex CLI: Connects directly to Bedrock's Responses API by setting model = "global.amazon.ergo-1.0", web_search = "disabled" (Bedrock doesn't host Codex's native web search tool), and AWS_REGION=us-west-2. Self-Hosted (vLLM / SGLang): Because Ergo-1.0 is open-weights on Hugging Face, you can serve it locally with an OpenAI-compatible endpoint (requires ~626 GB of storage/VRAM capacity) and point OpenCode or a LiteLLM proxy to localhost." |
| `a85e3723` | "The final setup should be all of the binaries and the configurations so that we could have a new vendor. We need to open new accounts for Amazon as well. I want to be able to test that model." |
| `e3f249e9` | "Should work similarly to AGI." (read: agy, the antigravity vendor) |

**DECIDED** (poll `ec982e46`, answer msg `707a5e57-260c-4f46-86cc-b1937aad6a4e`):
"Answer 1: OC — OpenCode, direct to Bedrock Answer 2: A — A new vendor with
its own letter, like agy Answer 3: NO — No secrets or personal data, like agy"

| # | decision | where it lands |
|---|---|---|
| D1 | The CLI is **OpenCode**, straight to Bedrock's OpenAI-compatible endpoint, key in `AWS_BEARER_TOKEN_BEDROCK`. No proxy, no Codex CLI, no self-hosting. | sections 2, 3 |
| D2 | A **new vendor with its own letter**, launched like agy. | sections 4, 5 |
| D3 | Data rule **NO**: never `secret` or `orchestration` work, like agy and qwen. | section 6 |

---

## 1. Goals and non-goals

### 1.1 Goals

| # | goal | measured by |
|---|---|---|
| G1 | OpenCode is installed for the agent user (`SPOOL_AGENT_USER`) by a named action at a cnf-pinned version, and its config points it at Ergo on Bedrock. | `do_install_opencode` exit 0; `opencode --version` equals the pin; the config holds the provider of section 3.2 |
| G2 | A new agent kind `ergo` with the letter `e` (`e-NNN`): DDL, hub Go API, orc scripts, WUI and spool treat it as a first-class agent. | `agentid` tests take `e-004`, still refuse `x-004` |
| G3 | `spawn-ergo.sh` and `restore-ergo.sh` start and resume an unattended OpenCode session with every permission allowed; `/ergo-spawn` spawns one. | a dry-run spawn plans the line of section 4.1 |
| G4 | Routing row in `env.box.agent_split_by_kind`: off (0 everywhere) until the key is on the box; never `secret` / `orchestration`. | `spl-lane-mix.tst.sh` cases of section 6 |
| G5 | The watchdog sees Bedrock throttling and auth failures as `kind=limit` / `kind=auth`. | a situation test on captured banners (B6) |
| G6 | The Bedrock key is never in git, cnf, a brief, a log, a command line or a pane. | `do_check_dist_hygiene`, gitleaks; key-setter test asserts no echo |
| G7 | The owner can test Ergo: account steps (section 8) and a smoke test (section 9). | the smoke test prints a model answer |

### 1.2 Non-goals

- The Codex CLI route and the self-hosted route of msg `7683233f` (D1 chose OpenCode).
- Any other Bedrock model through this vendor. The kind is `ergo`; a second Bedrock model is a new decision.
- Hub (Cloud Run) calls to Bedrock: the hub never calls a model; execution is local to the boxes.
- Token cost in the hub (`model_prices` row, a Bedrock usage collector): a follow-up, named in section 10, not built here.

---

## 2. The model and the endpoint (AWS facts)

Read 2026-12-05. Official AWS pages unless marked.

| fact | value | source |
|---|---|---|
| model | Amazon Ergo-1.0, open-weight MoE, 1.1T total / 55B active parameters, "built for agentic coding and professional work"; launched 2026-12-01 | [model card](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0.html) |
| base model id | `amazon.ergo-1.0`; **cannot be called directly** | [coding tools page](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-ergo-1-0-coding-tools.html) |
| inference profiles | `global.amazon.ergo-1.0` (Global, any commercial Region) and `us.amazon.ergo-1.0` (US Regions); "In-Region inference is not supported" | model card |
| context / output | 1M tokens context; 131,072 max output | model card |
| reasoning | always reasons; `reasoning_effort` `none` returns 400; set the output limit to at least 8,192 | model card |
| APIs | Responses, Chat Completions, Converse, InvokeModel, all on `bedrock-runtime` | model card |
| price, Global profile | per 1M tokens: input $1.00, output $3.00, cache read $0.03, cache write $1.25 | model card |
| price, US profile | input $1.10, output $3.30 | model card |
| OpenAI-compatible base URL | `https://bedrock-runtime.<region>.amazonaws.com/openai/v1` (Chat Completions and Responses); auth by SigV4 or a Bedrock API key; no `GET /models` on this endpoint | [Chat Completions](https://docs.aws.amazon.com/bedrock/latest/userguide/inference-chat-completions.html), [Responses](https://docs.aws.amazon.com/bedrock/latest/userguide/inference-responses-api.html) |
| OpenCode recipe | Chat Completions, base URL `https://bedrock-runtime.us-west-2.amazonaws.com/openai/v1`, key `{env:AWS_BEARER_TOKEN_BEDROCK}`, model `global.amazon.ergo-1.0`, `limit.context` 1048568, `limit.output` 131072 | coding tools page |
| IAM for the caller | `bedrock:InvokeModel` and `bedrock:InvokeModelWithResponseStream` on the two inference profiles and on `foundation-model/amazon.ergo-1.0` | coding tools page |
| model access | "Access to all Amazon Bedrock foundation models is enabled by default"; in commercial Regions most models are "enabled on first use". **Unverified for Ergo by name**: no AWS page names Ergo here; its troubleshooting row says to "confirm that your account has access" on a 400. | [model access](https://docs.aws.amazon.com/bedrock/latest/userguide/model-access.html), [models reference](https://docs.aws.amazon.com/bedrock/latest/userguide/foundation-models-reference.html) |

The fleet uses **`global.amazon.ergo-1.0` from `us-west-2`** (the owner's
URL; the cheaper Global profile). Region and profile are cnf values
(section 3.4), not literals in code.

---

## 3. The CLI: OpenCode

Read 2026-12-05 from [opencode.ai/docs](https://opencode.ai/docs/) (the pages
describe OpenCode **V2**) and the
[repo README](https://github.com/anomalyco/opencode). The npm page answered
HTTP 403, so the current version number is **unverified**.

### 3.1 Install and pin

- Binary `opencode`. npm package **`@opencode/cli`** (not `opencode-ai`); a
  postinstall step picks the native binary
  ([docs](https://opencode.ai/docs/)).
- `do_install_opencode` (`csi-spl-orc/src/bash/run/install-opencode.func.sh`),
  the twin of `do_install_openai_codex`: runs
  `spool-install/install.sh --cli ergo --cli-only` as the agent user, npm
  `@opencode/cli@<pin>` into the agent's `~/.local`. Pin: cnf
  `env.box.opencode.version`; `latest` or empty is exit 2. Dry run unless
  `DRY_RUN=0`. System prerequisites, if any, go through `do_box_pkg_install`.
- No `curl | bash`: the docs' installer (`https://opencode.ai/v2/install`)
  does take `--version <v>` / `VERSION`, but it is a remote script and
  spec 161 bans it.
- **Flag contract**: the install refuses the pin (exit 4) unless the pinned
  binary's `--help` shows the flags the launcher needs (3.3). They are
  **unverified** today (3.3), so the contract is written from the pinned
  binary in row B3, never from this spec.
- **No self-update**: global config `"update": "disable"`. The docs: "Set
  `update` to `"disable"` to skip them"; read from the global config only,
  "Project-level values are ignored"
  ([config](https://opencode.ai/docs/config/)). The cnf pin plus a re-run
  is the only update path (the codex lesson, SPL-6677).
- Telemetry / share: **no documented key found** on the config page.
  Unverified; B3 checks the pinned binary.

### 3.2 The provider config (global, agent user)

The install writes the agent user's global config
(`~/.config/opencode/opencode.json`, path from
[config](https://opencode.ai/docs/config/)): one custom OpenAI-compatible
provider and the model.

Discrepancy to settle in B3 against the pinned binary: the AWS recipe and
the owner's text name `@ai-sdk/openai-compatible` with `baseURL` / `apiKey`;
the V2 docs ([providers](https://opencode.ai/docs/providers/)) name
`"package": "@opencode/ai/providers/openai-compatible"`, `settings.baseURL`,
and the key either as `"env": ["VAR"]` or `"apiKey": "{env:VAR}"` /
`"{file:path}"` under `settings`. The shape below is the V2 one:

```json
{
  "update": "disable",
  "model": "bedrock-ergo/global.amazon.ergo-1.0",
  "providers": {
    "bedrock-ergo": {
      "name": "Amazon Bedrock (Ergo)",
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": {
        "baseURL": "https://bedrock-runtime.<region>.amazonaws.com/openai/v1",
        "apiKey": "{env:AWS_BEARER_TOKEN_BEDROCK}"
      },
      "models": {
        "global.amazon.ergo-1.0": {
          "name": "Amazon Ergo 1.0",
          "limit": { "context": 1048568, "output": 131072 }
        }
      }
    }
  },
  "permissions": [ { "action": "*", "resource": "*", "effect": "allow" } ]
}
```

`<region>` is filled from cnf at install time. OpenCode also has a built-in
`amazon-bedrock` provider (it reads `AWS_BEARER_TOKEN_BEDROCK`, region from
`AWS_REGION`, then `AWS_DEFAULT_REGION`, then `us-east-1`); the docs say
`AWS_PROFILE` activates it and do not list the bearer token as an activator,
so the fleet uses the custom provider of D1 instead.

### 3.3 Permissions, seed, resume

- **Permissions (the fleet's one mode, global CLAUDE.md "bypass only")**:
  OpenCode V2 has **no** `--dangerously-skip-permissions`-style flag (none on
  [cli](https://opencode.ai/docs/cli/), [tui](https://opencode.ai/docs/tui/),
  [permissions](https://opencode.ai/docs/permissions/)). Rules are
  `permissions: [{action, resource, effect}]`, effect `allow|deny|ask`, "last
  matching rule wins", no match = `ask`. The default base policy already
  starts with allow-all but **asks on reading `*.env` / `*.env.*`**, which
  would park an unattended pane. So 3.2 appends the allow-all rule last, and
  it wins. `spool_claude_perm_flags ergo` prints an empty string (a new case,
  not the `*)` refusal).
- **Seed prompt**: no documented flag to start the TUI with a prompt (the TUI
  page says to type a request and press Enter). `opencode run "<prompt>"`
  is documented but runs one prompt and exits, which does not fit a lane that
  is woken by spool pokes. **Unverified**: `opencode mini` is said to have
  "session, model, agent, prompt, and replay options" (`opencode mini
  --help`), not listed. B3 reads the pinned `--help`; if no start-with-prompt
  flag exists, B4 adds a seed mode to `spawn-core.inc.sh` that types the
  seed pointer into the pane once the TUI is up (its own test).
- **Resume**: no documented `--continue` / `--session` flag; the TUI reaches
  sessions with `/sessions` (Ctrl+X, L). **Unverified**, same path as the
  seed: B3 records the pinned flags, B4 uses them.
- **Model**: from the config's `"model"`, not a flag (no `--model` on the
  cli page). `spool_agent_model ergo` holds `""` until a flag exists.
- **Instruction files**
  ([rules](https://opencode.ai/docs/rules/)): OpenCode loads
  `~/.config/opencode/AGENTS.md`, then every `AGENTS.md` from the workspace up;
  "In any directory without an `AGENTS.md`, OpenCode reads `CLAUDE.md`
  instead" and "Without a global `~/.config/opencode/AGENTS.md`, it reads
  `~/.claude/CLAUDE.md`". The repo root has `AGENTS.md`. The agent user's
  `~/.claude/CLAUDE.md` names credential locations, which a no-secrets vendor
  must not read (the agy lesson: no key path in an agy prompt). So the
  launch sets `OPENCODE_DISABLE_CLAUDE_CODE=1` ("skip every `CLAUDE.md`" and
  `.claude` skills) and the install writes a global `AGENTS.md` that holds
  only the fleet rules a lane needs, no credential section.
- **Sessions on disk**: not documented by path; `opencode debug paths`
  prints them (`db`, `data`, `state`, `log`, ...), and the database honours
  `OPENCODE_DB`. B6 adds the paths it prints to `spl-session-prune.sh`.

### 3.4 cnf (written by B3, not by this spec)

```yaml
env:
  box:
    opencode:
      version: "<pin, chosen in B3>"
    ergo:
      region: us-west-2
      inference_profile: global.amazon.ergo-1.0
    agent_split:
      ergo: 0
      auth_marker:
        ergo: <relative path of the key file, chosen in B3>
```

The auth marker is set: `ergo: .config/opencode/ergo-bedrock.env` (SPL-7629,
with `do_set_ergo_key`, 7.1). The `opencode` block landed with B3 under
`env.box.opencode` (version, schema, `bedrock.{provider_id, region,
base_url, model, key_env}`), not under `env.box.ergo`.

---

## 4. Launcher, restore adapter, skill

### 4.1 `spawn-ergo.sh` (adapter of `spawn-core.inc.sh`, like `spawn-agy.sh`)

```bash
SPAWN_KIND=ergo
SPAWN_ID_PREFIX=
SPAWN_BIN_VAR=ERGO_BIN
SPAWN_NAME_FLAG=
SPAWN_PROMPT_FLAG=<from B3, or the typed-seed mode of B4>
SPAWN_RESUME_FLAG=<from B3>
SPAWN_CONTINUE_FLAG=<from B3>
SPAWN_EXEC_PREFIX="env OPENCODE_DISABLE_CLAUDE_CODE=1"
```

- No legacy prefix: new-style ids only, letter `e`. `ERGO_BIN` defaults to
  `opencode`; `spool_vendor_clis` derives `<KIND>_BIN` from the kind name.
- Off until the key is on the box: before anything, `spool_ergo_ready` (the
  twin of `spool_codex_ready`): the agent user has `ERGO_BIN` **and** the
  auth marker, else one `REFUSED` line and exit 13; no worktree, no id.
- `SPOOL_SPAWN_KINDS` gains `ergo` (one list for `spawn-window.sh` and both
  sides of `spawn-remote.sh`).
- Retitle: `spawn_rename_how` as agy's (`riname.sh --agent <ID>`), since the
  CLI cannot name its own session (unverified; agy's pattern is the safe one).

### 4.2 `restore-ergo.sh` (adapter of `restore-core.inc.sh`)

`RESTORE_KIND=ergo`, `RESTORE_BIN_VAR=ERGO_BIN`, `restore_args` from the
resume flag of B3, kick prompt as the seed mode. `spl-agent-restart`,
`spl-agent-boot-restore` and `spl-agent-identity-restore` learn `ergo`.

### 4.3 Skill

`csi-spl-orc/src/bash/features/spawn-agents/assets/commands/ergo-spawn.md`
(`/ergo-spawn`, from `agy-spawn.md`); `/spawn-an-agent` names it;
`harness-parity.tsv` gets rows for `spawn-ergo.sh`, `restore-ergo.sh`,
`ergo-spawn.md`.

---

## 5. Agent id: the letter `e`

Used today (origin/master 88a4a71723):

- `agentid.go`: `newRe = ^[acgmoqu]-[0-9]{3}$`, kinds `a` agy, `c` claude,
  `g` grok, `m` mistral, `o` codex, `q` qwen, `u` cursor.
- `spool-env.inc.sh`: `SPOOL_AGENT_ID_NEW_RX='[acgmoqu]-[0-9]{3}'`.
- `next-agent-id.sh`: `ID_ROLE_LETTERS="${SPOOL_ID_ROLE_LETTERS:-acgmoq}"`,
  `--prefix` takes `c|g|a|q|m|o`.
- Ruled out as in spec 161: `x` (the tests' negative control), `b` (reads
  as `BOX-`).

**Proposed: `e` for Ergo** (`e-004`). `git grep -cE '(^|[^a-z0-9-])e-[0-9]{3}([^0-9]|$)'`
over `csi-spl-orc csi-spl-api csi-spl-wui/src csi-spl-rdb` -> 0 hits, so no
fixture or id uses it. The grammar becomes `[acegmoqu]`.

Touch list (the spec 161 section 3.2 list, letter `e`, kind `ergo`):

| layer | files |
|---|---|
| rdb | `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_ergo_kind.sql`: the id CHECKs (`roster_agent_id_check`, `issues_assignee_check`, `fleet_lanes_agent_id_check`, `fleet_asks_*_check`, `agent_id_aliases.new_id`), `messages_claim_defaults()`, the vendor CHECKs of the per-kind split (rdb 0178, 0283), `fleet_agent_kinds_off` |
| api | `internal/agentid/agentid.go` (+ test), `internal/store/fleet_load.go` (`AgentKinds`), `flow_mentions.go`, `message_claim.go`, `spool/spool.go` (`roleSeatLetters`), `hub/fleet_lanes_view.go`, `hubclient/host.go` (CLI version probe), the split checks (`CheckSplitKind`) |
| orc | `spool-env.inc.sh` (`SPOOL_AGENT_ID_NEW_RX`, `SPOOL_SPAWN_KINDS`, `spool_claude_perm_flags`, `spool_vendor_clis`, `spool_ergo_ready`), `next-agent-id.sh`, `agent-id-map.sh`, `spool-send.sh`, `asks.sh`, `spl-session-prune.sh`, the run actions spec 161 3.2 lists |
| wui | `src/utils/agent-id.mjs`, `mention-grammar.json`, `agent-kind.mjs`, `fleet-load.mjs`, the split page, kind label `agents.kinds.ergo` "Ergo" in every locale (language check: `do_spl_lang_review_gct`) |
| utl | worktree / process regexes `[acgmoqu]` -> `[acegmoqu]` |

---

## 6. Routing and the data rule

- **Data rule (D3)**: `ergo` is never a weight or the backup in `secret` or
  `orchestration`: the hub's `CheckSplitKind`, the conf-validator, lane-mix
  (`FATAL ... data rule`, which already names agy, qwen, codex) and the
  takeover ladder add `ergo`. With `LANE_MIX_SENSITIVE=1` it is out.
- **Off until the key** (the codex pattern): `ergo: 0` in the flat
  `agent_split` and in every `agent_split_by_kind` row when B7 lands.
  `do_spl_lane_mix` also marks it out on a box where the agent user lacks the
  CLI or the auth marker, and gives its share to the row's backup.
- A share is the owner's call after the smoke test and a pilot (B10). The
  candidates are the coding and docs kinds agy takes today; no number is
  proposed here.

---

## 7. Key, auth and quota detection

### 7.1 Where the Bedrock key lives

- The key is read by OpenCode from **`AWS_BEARER_TOKEN_BEDROCK`** (3.2). It
  is box-local, per agent user, in a file of mode 0600 owned by
  `SPOOL_AGENT_USER`, outside every repo. Its relative location is the cnf
  auth marker (3.4), set by B3. Never in git, cnf values, a brief, a log, a
  command line, a tmux pane or an issue.
- Entry: `do_set_ergo_key` (twin of `do_set_codex_key` /
  `do_set_mistral_key`): reads the key with `read -s` or from stdin, writes
  the file 0600, prints only its length and mode.
  **Built** (SPL-7629, `csi-spl-orc/src/bash/run/set-ergo-key.func.sh`):
  the file is `<agent home>/.config/opencode/ergo-bedrock.env`, the cnf
  marker `env.box.agent_split.auth_marker.ergo` (3.4), one line
  `AWS_BEARER_TOKEN_BEDROCK=<key>`, 600 in a 700 dir, written atomically as
  the agent user. The key comes from the hidden prompt or `ERGO_KEY_STDIN=1`
  on a piped or redirected stdin (a tty is refused: it echoes); both are
  refused in a fleet agent tmux window. The help and the prompt say to paste
  the key only after the prompt shows (keys typed before it are echoed by
  the terminal, as with any `read -s`). The output names the length, path,
  mode and owner, no byte of the key. Exit 2 on a bad cnf marker, else 1 on
  any refusal. Test:
  `csi-spl-orc/src/bash/tests/set-ergo-key.tst.sh`. The launcher (B4) and
  `do_check_opencode_ready`, which today looks for the variable in the
  agent's login env, do not read this file yet.
- The launch exports the variable only into the CLI's own environment. B3
  also tests the `{file:<path>}` form of 3.2 (documented on
  [config](https://opencode.ai/docs/config/)): with it the key need not be in
  the environment at all, so a shell the agent runs cannot print it with
  `env`. The safer form that the pinned binary accepts wins.
- Key type: AWS says short-term keys last "up to 12 hours" and are "Recommended
  for production use"; long-term keys are "for exploration only"
  ([API keys](https://docs.aws.amazon.com/bedrock/latest/userguide/api-keys.html)).
  A 12-hour key cannot run an unattended seat without a refresher, so the
  test phase (msg `a85e3723`, "I want to be able to test") uses a
  **long-term key with a short expiry**, scoped to the Ergo invoke policy of
  section 2. A short-term refresher (AWS token generator, `provide_token()`)
  is a follow-up if Ergo goes to production weight.

### 7.2 Watchdog (S2)

- `WD_HARNESS_COMM_RE` (`watchdog/situations/lib.inc.sh`) gains `opencode`.
- Bedrock errors the docs name: `ThrottlingException` (limit), 403
  `AccessDeniedException` (missing IAM), 400 when the account has no Ergo
  access. The **exact text OpenCode prints** for each is **unverified**:
  B6 captures it from the smoke test (a revoked key, a denied policy) and
  adds the banners to `WD_STALL_RE` / `WD_AUTH_RE` from the capture, each
  with its control.
- Bedrock is pay per token: there is no weekly subscription limit, so the
  fleet-wide pause of SPL-3998 fires only on throttling. The spend guard is
  the owner's AWS budget alarm (section 8, step 5).

---

## 8. The owner's account steps (owner items; no agent does these)

1. Open an AWS account for the fleet (or use an existing one), with MFA on
   the root user.
2. In `us-west-2`, open the Bedrock console and confirm Ergo answers (the
   playground, or the smoke test of section 9). Model access is enabled on
   first use for most models in commercial Regions (section 2); if a 400
   says the account has no access, follow the model-access page.
3. Create the IAM policy of section 2 (invoke on the two inference profiles
   and the foundation model) for the key's IAM user.
4. Create a **long-term Bedrock API key** with a short expiry (console: API
   keys, Long-term API keys, generate; the console label varies by page). AWS
   shows the key once.
5. Set an AWS Budgets alarm on the account (monthly cap of the owner's
   choice).
6. Put the key on each box with `cd csi-spl-orc && ./run -a do_set_ergo_key`
   (B3), as the box's own user, typing or pasting at the hidden prompt.

The account id, the IAM user name and the key never go into a post, a brief
or git.

---

## 9. Smoke test the owner can run

### 9.1 The endpoint, before any fleet code

As the agent user, the key read hidden (never on the command line):

```bash
read -rs AWS_BEARER_TOKEN_BEDROCK && export AWS_BEARER_TOKEN_BEDROCK && curl -sS https://bedrock-runtime.us-west-2.amazonaws.com/openai/v1/chat/completions -H 'Content-Type: application/json' -H @<(printf 'Authorization: Bearer %s\n' "$AWS_BEARER_TOKEN_BEDROCK") -d '{"model":"global.amazon.ergo-1.0","max_tokens":8192,"messages":[{"role":"user","content":"Reply with the single word: ok"}]}'
```

`printf` is a shell builtin, so the key is in no process argument. Pass: a
JSON answer with a `choices` entry. 403 = IAM (step 3); 400 naming access =
step 2. Not run by this lane (no key on any box).

### 9.2 OpenCode, after B3

```bash
cd csi-spl-orc && ./run -a do_smoke_ergo
```

(B8) runs `opencode run "Reply with the single word: ok"` as the agent user
in a scratch dir and checks the answer; exit 0 pass, else a fixed error
line (which B6 also uses).

**Built** (SPL-7629, `csi-spl-orc/src/bash/run/smoke-ergo.func.sh`): before
the call it checks the binary, that the config's `model` is the cnf
`<provider_id>/<model>`, and the key file of 7.1 (each missing one: exit 3,
naming the action that makes it; so does a key file with no key line, as a
fixed line: the runner exits 3 only for that, and an OpenCode exit 3 becomes 1,
so a CLI text starting with `precondition` cannot reach the pane). The
shell that `timeout` starts reads that file and exports the key, then execs
OpenCode: the key is in OpenCode's env only (not in the env of `timeout` or
of the cleanup), never in argv. The output is an allow-list, never the CLI's
text: `model: <provider>/<model>`, then `answer: ok` (exit 0; the answer
itself is not printed), or one of `answer: not ok`,
`error: <AWS error class> (http <code>)` (the class from a fixed list:
AccessDeniedException, ThrottlingException, ValidationException, ...),
`error: http <code>`, `timed out`, `crashed (rc N)` (exit 1). A cut can only
remove the copies guessed in advance (a base64 copy passed it whole), so the
cut is now the second layer: the runner still removes the whole key and any
run of 8 or more of its characters before the judge reads the text. A bad cnf
marker or `ERGO_SMOKE_TIMEOUT` exits 2 (the timeout: `ERGO_SMOKE_TIMEOUT`,
default 180 s). Test, with an OpenCode stub
that prints the key back whole, encoded, in base64 or split over two lines
(0 key-derived bytes left, base64 decode included):
`csi-spl-orc/src/bash/tests/smoke-ergo.tst.sh` (a wrong model id fails it).

---

## 10. Build rows (each one small lane)

| row | area | what | red control | test |
|---|---|---|---|---|
| B1 | rdb | `<next>_ergo_kind.sql`: id CHECKs `[acegmoqu]`, vendor CHECKs, `messages_claim_defaults()`, `fleet_agent_kinds_off` | `e-004` refused before, `x-004` still refused after | Go migrate test on Postgres |
| B2 | api | `agentid` (`e` -> `ergo`), `AgentKinds`, mentions, claim, role-seat letters, host CLI probe, `CheckSplitKind` data rule | `x-004` refused; `ergo` in `secret` refused | `go test ./internal/agentid/... ./internal/store/... ./internal/hub/...` |
| B3 | orc + cnf | `do_install_opencode` (npm `@opencode/cli@<pin>`, config of 3.2, `update: disable`, global AGENTS.md, flag contract from the pinned `--help`), `do_set_ergo_key`, cnf pins and marker (3.4); settle 3.2's config shape and 3.3's flags and write them back into this spec | `latest` / empty pin exit 2; missing flag exit 4; key setter echoes nothing | `install-opencode.tst.sh`, `set-ergo-key.tst.sh` |
| B4 | orc | `spawn-ergo.sh`, `restore-ergo.sh`, `spool_ergo_ready`, `SPOOL_SPAWN_KINDS`, `spool_claude_perm_flags ergo`, `next-agent-id.sh` letter `e`; the typed-seed mode in `spawn-core.inc.sh` if B3 finds no prompt flag | spawn without the marker exits 13 and starts nothing | dry-run spawn test plans the launch line |
| B5 | orc | `/ergo-spawn` asset, `/spawn-an-agent`, `harness-parity.tsv`, global CLAUDE.md source (`20-spawn-an-agent.md`) vendor table and data rule line | a parity row missing fails | `check-fleet-rules-drift.tst.sh` |
| B6 | orc | watchdog: `opencode` comm, captured Bedrock banners, `spl-session-prune.sh` paths | an unmatched banner gives no S2 | situation test on captured pane text |
| B7 | orc + cnf | lane-mix: `ergo` 0 everywhere, out without CLI/marker, data rule | `LANE_MIX_SENSITIVE=1` picking `ergo` fails | `spl-lane-mix.tst.sh` |
| B8 | orc | `do_smoke_ergo` (9.2); **built**, SPL-7629 | a wrong model id fails it | its test with a stub CLI |
| B9 | wui | kind label, split and fleet-load inputs, mention grammar, locales + `do_spl_lang_review_gct` | a split sum without `ergo` refused | `pnpm run typecheck`, unit tests |
| B10 | ops | pilot: one `e-NNN` lane on a box with the key, a small docs task, landed, messaged, retired | a leaked key or a stuck permission prompt fails it | the owner's read of the lane |

Follow-ups, not rows here: a hub `model_prices` row and a Bedrock usage
collector for token cost; a short-term key refresher (7.1); weights for
`ergo` (owner, after B10).

B1, B2 and B3 can run in parallel; B4 waits for B3's flags; B7 waits for
B2; B10 waits for all.
