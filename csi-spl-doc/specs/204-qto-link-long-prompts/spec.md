# Spec 204: Qto Document Links as Input for Long-Prompt Settings in the WUI

Status: **v0.4 (Owner Decisions Recorded — Ready to Land)** (2026-12-10). Lane `a-510` (`agy`, `specs_and_docs`). Docs only: this spec builds nothing (`../README.md` §2.4).
- v0.1 (`bbd8ec4d34`): initial inventory, design, build rows `QL-1`–`QL-8`, and open questions `OQ1`–`OQ3`.
- v0.2 (`95c8a26eaa`): folded first cross-vendor review `c-405` (`W1`–`W6`, `N1`–`N8`; msg `ec6f1403`).
- v0.3 (`1b10b6ec63`): folded delta review `c-405` (`W7`–`W9`, `N9`; msg `03febc11`) and dispatch rulings (`7997156f`); **PASSED** cross-vendor Claude review `c-405` (msg `16c413fd`).
- v0.4 (this commit): records the owner's `OQ1`–`OQ4` decisions (HUM-10, `csitea` topic `d18d350b`, msg `4b554454-6ea2-4ce7-a5a1-4b654848cde4`: **OQ1=A**, **OQ2=A**, **OQ3=A**, **OQ4=A**), applies them across §2–§8 (`QL-6` in Wave 1, `QL-7` deferred to Wave 2, `QL-5a`/`QL-5b` retain Wave 1 `403 prompt_doc_writers_too_wide` refusal until Spec 137 `NS-2` write ACLs land), and folds `c-405`'s non-blocking notes `N10`–`N12` (`wui.go:1058` fanout-skip cite, `ws.go:1151` + Spec 182 §5.2 `loop_id` comment update in `QL-5a`, `#scheduled-runs` agent-answer quote residual in §2.6.3, and plain statement of `OQ4=A`'s Wave 1 scope).

Epic: **SPL-2403**. Issue: **SPL-7651**. Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:d18d350b-b86c-4272-95c7-20d294a41b0e` (`csitea` workspace).
Parent spec: [113 workspace docs (Qto)](../113-workspace-docs-qto/spec.md).
Builds on & reconciles with: [182 topic loop prompt](../182-topic-loop-prompt/spec.md), [186 multicast prompt](../186-multicast-prompt/spec.md), [187 scheduled tasks and activities](../187-scheduled-tasks-activities/spec.md), [138 Qto section links](../138-qto-section-links/spec.md), [200 prompt docs](../200-prompt-docs/spec.md) (Draft v0.1, `SPL-7227`, unbuilt), and [202 Qto docs multilang](../202-qto-docs-multilang/spec.md).

**Why this is a new spec folder (`204-qto-link-long-prompts`) instead of a new section in `113-workspace-docs-qto/spec.md`:**
1. **Collision avoidance with `SPL-7642`:** `csi-spl-doc/specs/113-workspace-docs-qto/spec.md` is actively edited by live lane `a-443` (`SPL-7642`, branch `wip/a-443-spl7642`, adding section 16; `lane-map.sh --check` exits 3). This lane must not touch `SPL-7642`'s files.
2. **Scope boundary:** Spec 113 owns Qto document tree storage, hierarchy invariants, and the doc/grid views. Cross-cutting capabilities built on Qto docs live in their own numbered specs referencing 113 as parent spec (following `138-qto-section-links`, `190-qto-doc-media`, `200-prompt-docs`, and `202-qto-docs-multilang`).
3. **Cross-feature span:** This design spans four feature specs (`113`, `182`, `186`, `187`) plus reconciles with unbuilt `200-prompt-docs`. Numbering check on `origin/master` `355a035565`: the highest spec on master is `202-qto-docs-multilang` (`git ls-tree --name-only origin/master csi-spl-doc/specs/ | tail -n 3`), and `203-workspace-full-delete` is taken in a sibling worktree, so `204-qto-link-long-prompts` is the next free number.

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `wui/` = `csi-spl-wui/`. Every file path, line number, and `git grep` count was verified on `origin/master` `355a035565` (`SPL-7642` is **not yet on `origin/master`**; its pending design was inspected read-only on `origin/wip/a-443-spl7642` `13c0320363` and is explicitly marked pending wherever cited).

---

## 0. The Owner's Words (HUM-10, `csitea` topic `d18d350b`, 2026-12-10 08:40Z)

Msg `35cd15cc-08cb-4e54-b335-1aa28fa097a1`, verbatim:

> "yes, have you asked for a lane to identify the problem and fix it , the specs is that any qto doc link could feed as an input to an wui input of most of the settings in the spool-hub which require longer prompt"

Read as: instead of hard-coding a fixed document title per feature (as "Check report status" did in `SPL-7082` and the pending `SPL-7642`), every WUI setting that accepts a multi-line prompt should accept **either typed text or a Qto document link**, reading the document's live content at **use time** under strict tenant isolation, write-authority safety, and audience safety.

---

## 1. Complete Inventory of Long-Prompt WUI Settings (`origin/master` `355a035565`)

Measured via `git grep -n "<textarea" origin/master -- csi-spl-wui/src/` (**40** total hits = **37** `<textarea>` elements in templates + **3** comment lines at `composables/useMentionPicker.ts:8`, `composables/useSubmitKey.ts:8`, `utils/entities-browser.mjs:10`), `git grep -n "RegisterTenantSetting(" origin/master -- csi-spl-api/src/ | grep -v "_test.go"` (**16** non-test call sites, 0 prompt keys), and full inspection of `wui/src/pages/tenant-settings/`, `wui/src/components/settings/`, `wui/src/components/ChannelPropertiesDialog.vue`, `wui/src/pages/monitoring/agents/[id].vue`, and `wui/src/utils/msg-ai-actions.mjs`.

### 1.1 Persisted long-prompt settings in WUI (IN SCOPE — 3 active surfaces across 2 WUI components + 1 planned store-only sibling)

| # | Setting / surface | WUI `file:line` | Storage (table/column or key) | Hub routes & current cap | Who may edit | Status on `355a035565` |
|---|---|---|---|---|---|---|
| **1** | **Discussion (topic) loop prompt** (spec 182) | `wui/src/components/TopicLoopsDialog.vue:32-40` (`data-testid="topic-loops-prompt"`) | `topic_loops.prompt` (`rdb/0301_topic_loops.sql:57`, updated `rdb/0340_loops_prompt_8000.sql:20-21`) | `POST /v1/topics/{task_id}/loops`, `PUT /v1/topics/{task_id}/loops/{loop_id}` (`api/internal/hub/topic_loop.go:42-43`); cap `8,000` chars (`TopicLoopPromptMax`, `api/internal/store/topic_loop.go:56`, `LOOP_PROMPT_MAX`, `wui/src/utils/topic-loops.mjs:54`) | Any workspace member permitted by `tenants.topic_archive_policy` (`everyone` / `starter` / `admin_only`, `mayArchiveByPolicy`, `topic_loop.go:276`) on an open topic they can read; blocked for demo visitors (`403 demo_read_only`, `topic_priority.go:152-155`) | **Live (WUI + Hub + RDB)** |
| **2** | **Workspace scheduled task — agent action prompt** (spec 187) | `wui/src/components/ScheduledTasksAction.vue:47` (`data-test="sched-editor-prompt"`), inside `ScheduledTasksEditor.vue:52`, opened from `pages/tenant-settings/scheduled-tasks.vue:13` (`ScheduledTasksManager.vue`) and `ScheduledTasksDialog.vue:12` (channel/topic/issue/epic menus) | `scheduled_tasks.action_spec` JSONB key `prompt` (`rdb/0331_scheduled_tasks.sql:61`, `TaskActionSpec.Prompt`, `api/internal/store/scheduled_task.go:115`) | `POST /v1/tasks`, `PUT /v1/tasks/{id}` (`api/internal/hub/tasks_routes.go:61,63`); cap `4,000` chars (`TaskPromptMax`, `scheduled_task.go:37`, `TASK_PROMPT_MAX`, `wui/src/utils/scheduled-tasks.mjs:32`) | Workspace admins (`tenant.settings`) may create/edit any workspace task; non-admin members may create/edit their own bound-scope tasks (`owner_id == hum`, D3/D24, `tasks_routes.go:137`); blocked for demo visitors (`403 demo_read_only`, `tasks_routes.go:118-120`) | **Live (WUI + Hub + RDB)** |
| **3** | **Instance scheduled task — agent action prompt** (spec 187, D10) | Same component `wui/src/components/ScheduledTasksAction.vue:47`, reached via `pages/tenant-settings/scheduled-tasks.vue:14` -> `ScheduledTasksInstance.vue:49` (`ScheduledTasksManager instance`) | `scheduled_tasks.action_spec` JSONB key `prompt` with `level = 'instance'`, `tenant_id IS NULL` (`rdb/0331_scheduled_tasks.sql:61`) | `POST /v1/operator/tasks`, `PUT /v1/operator/tasks/{id}` (`api/internal/hub/operator_tasks.go:123-124`); cap `4,000` chars | Instance admins (members of `s.instanceAdminWorkspace()`, default `t1`, holding `tenant.settings`, `operator_tasks.go:56-68`) or allow-listed operator SA Bearer token; read-only for act-as clones (`operator_tasks.go:88-90`) | **Live (WUI + Hub + RDB)** |
| **4** | **Channel loop prompt** (spec 182 §9) | *None yet* (`git grep -c ChannelLoop origin/master -- csi-spl-wui/src` -> 0); planned in spec 182 row `C3` (reusing the loop dialog) | `channel_loops.prompt` (`rdb/0338_channel_loops.sql:45`, updated `rdb/0340_loops_prompt_8000.sql:24-25`) | Store landed (`api/internal/store/channel_loop.go`); hub routes (`C2a`/`C2b`) not yet landed (`git grep -c ChannelLoop origin/master -- csi-spl-api/src/go/spool-hub-api/internal/hub/` -> 0); cap `8,000` chars | Per spec 182 §9.3: channel creator or workspace admins (`tenant.settings`) per `topic_archive_policy` | **Partial (RDB + Store only)** |

### 1.2 Related prompt surfaces (NOT persisted WUI settings today — verified)

| # | Surface | WUI `file:line` | Storage & execution today | Who may use / edit | How it relates to this spec |
|---|---|---|---|---|---|
| **5** | **Multicast prompt** (spec 186) | `wui/src/components/MulticastDialog.vue:42` -> `MessageComposer.vue:162` | **Not persisted as a setting.** Browser `localStorage` draft only (`MULTICAST_DRAFT_PLACE = 'mc:multicast'` defined in `wui/src/utils/drafts.ts:26`, imported at `MulticastDialog.vue:60`); sent as one-off WebSocket `send` frames with `messages.mc_id` (`rdb/0321_messages_mc_id.sql:21`) | Any signed-in member with `notes.send` (+ `agents.command` when dispatching to agents) on all selected channel topics | Ephemeral send dialog, not a saved setting. **Included in Wave 1 (row `QL-6`, owner decision `OQ2=A`, msg `4b554454`):** adds a "Use Qto doc link" toggle to `MulticastDialog.vue` that resolves via the same hub endpoint at send time. *(Spec 186 M10 multicast loops are `topic_loops` rows with `targets jsonb`, not yet landed, and inherit row #1.)* |
| **6** | **Message AI actions** (spec 186 §7.1.8, pending `SPL-7642`) | **No settings input.** Hard-coded in `wui/src/utils/msg-ai-actions.mjs:33-41`: `ai-status` (`:37`, `promptDoc: true`), plus `ai-debate` (`:34`), `ai-spec` (`:35`), `ai-implement` (`:36`), `ai-risks` (`:39`) | `ai-status`: fixed title `STATUS_PROMPT_DOC_TITLE` (`msg-ai-actions.mjs:48`, `wui/src/utils/ai-prompt-doc.ts:43-58`; pending `SPL-7642` on `wip/a-443-spl7642` adds `GET /v1/workspace/doctree/status-prompt` with 3-tier fallback). The other 4 are hard-coded one-line English constants | Anyone who may post in the topic may run them; nobody can edit their prompts in Settings today | **Owner decision `OQ3=A` (msg `4b554454`):** keep pending `SPL-7642` as the zero-config 3-tier default (§5); defer per-workspace Qto-link overrides in Tenant Settings (`QL-7`, depends on `SPL-7642` landing) to **Wave 2**. |
| **7** | **Workspace / agent instructions** | **None exists.** Verified: `git grep -niE "system_prompt\|agent_instruction\|workspace_instruction\|custom_prompt\|default_prompt" origin/master -- csi-spl-api/src/ csi-spl-wui/src/ csi-spl-rdb/` -> `0` hits | `pages/tenant-settings/agents.vue` configures fallback responder IDs only (`tenants.responders`); `pages/monitoring/agents/[id].vue` is read-only; all 16 `RegisterTenantSetting(` non-test call sites register booleans, numbers, time zones, or takeover orders | N/A | Documented absence: no workspace or agent instruction textarea exists today. Any future workspace/agent instruction setting MUST mount `PromptSourceField.vue` and call `readPromptDoc` from day one. |

### 1.3 Exhaustive audit of every other `<textarea>` in `csi-spl-wui/src/` (classified & excluded)

All 37 template `<textarea>` occurrences on `origin/master` `355a035565` are accounted for (`2` in-scope persisted + `1` `MessageComposer.vue:162` shared by chat & Multicast + `12` excluded settings/admin/dialog + `22` excluded content editors = `37`, plus `3` comment mentions = `40` total `git grep` hits):

- **Excluded settings / admin / dialog textareas (12 occurrences across 11 files — NOT agent prompts):**
  1. `wui/src/components/InterestsSetting.vue:10` — Settings -> Profile: **Interests** (`humans.interests`, `rdb/0086`, max 1,000 chars, `PUT /api/v1/auth/preferences`, own signed-in human). Profile bio displayed on People cards, not a prompt.
  2. `wui/src/components/MarketingPostEditor.vue:21` — Tenant Settings -> Posts: **Marketing post body** (`marketing_drafts.body`, `rdb/0274:35`, max 3,000 chars, `POST/PATCH /v1/marketing/drafts`, admin/biz_owner). Social-media post copy published to LinkedIn/Facebook/Instagram/X, not an agent prompt.
  3. `wui/src/components/ChannelSidebar.vue:453` — Create channel dialog: **Channel description** (`channels.description`, `rdb/0027:6`, max 500 chars, `POST /v1/channels`). Short channel metadata, not a prompt.
  4. `wui/src/components/ScheduledTasksEditor.vue:39` — Scheduled task: **Scope query** (`scheduled_tasks.scope_query`, `rdb/0331`, max 512 chars). Search-grammar filter expression (`from:HUM-3 status:wip`), not a prompt.
  5. `wui/src/components/TopicSelectPatterns.vue:11` — Select by title: **Regex patterns** (ephemeral WS `topic_select` frame). RE2 regex list, not a prompt.
  6. `wui/src/components/reporting/finance/FinanceSettings.vue:32` — Reporting -> Finance: **Vendor exclusions** (`vendor_exclusions text[]`, `rdb/0255:63`, `PUT /v1/netvisor/settings`). Newline-separated vendor names, not a prompt.
  7. `wui/src/pages/embed/index.vue:40, 67` (2 occurrences) — Embed admin: **Allowed origins** (`embed_customers.allowed_origins text[]`, `rdb/0169:72`, `POST/PATCH /v1/tenant/embeds`). CSP `frame-ancestors` origin list, not a prompt.
  8. `wui/src/components/KeysSetting.vue:56` — Settings -> Keys: **Public key upload** (`POST /v1/keys`). Cryptographic public key material, not a prompt.
  9. `wui/src/components/BoxLockPane.vue:68` — Monitoring -> Boxes: **Box lock create payload** (`POST /v1/boxes/{box}/lock`). Signed JSON from `spool lock create`, not a prompt.
  10. `wui/src/components/OperatorPane.vue:76` — Operator console: read-only root public key display.
  11. `wui/src/pages/reporting/sql.vue:13` — Reporting -> SQL: ad-hoc read-only SQL query editor (`POST /v1/reporting/sql`, not persisted).
- **Excluded non-settings content editors (22 occurrences across 16 files):** `MessageCard.vue:395` (message edit), `IssueDescription.vue:19` & `pages/issues.vue:1021` (issue description/comment), `NoteBodyEditor.vue:36` (personal note), `DocsWorkspaceDoc.vue:44` / `RepoDocEditor.vue:13` / `RepoDocConflict.vue:18,22` / `WorkspaceDocNewDialog.vue:28` / `WorkspaceDocView.vue:127,184,254` / `WorkspaceGridView.vue:105,127` (document editors themselves), `CalendarEventDialog.vue:198` / `CalendarPhoneSheet.vue:291` / `CalendarHoursDay.vue:175` / `CalendarHoursTeam.vue:45` (calendar/hours notes), `expenses/CostEntriesCard.vue:53` / `monitoring/token-burn/PaidItemForm.vue:50` (expense notes), `checkout/private-workspace.vue:47` (billing address), `people/contact/[id].vue:30` (contact notes).

**Inventory count summary:**
- **3 active persisted long-prompt WUI setting surfaces** (across **2** live WUI components: `TopicLoopsDialog.vue:32-40` and `ScheduledTasksAction.vue:47` serving both workspace and instance tasks) + **1** planned sibling (`channel_loops`, store landed, hub/WUI pending).
- **2** related non-setting prompt surfaces (`MulticastDialog.vue:42` reusing `MessageComposer.vue:162`; `msg-ai-actions.mjs:33-41` hard-coded/fixed-title AI actions) + **0** workspace/agent instruction fields.
- **34** non-prompt template `<textarea>` occurrences audited and excluded (`12` settings/admin/dialog + `22` content editors) + `3` comment lines = **40** total `<textarea` hits.

---

## 2. Design: Qto Doc Links as Input for Long-Prompt Settings

### 2.1 Core contract: Text XOR Qto doc link, read at USE time

Every long-prompt setting field accepts **either** inline prompt text **or** a Qto document link — strictly mutually exclusive (`XOR`):

- **Inline text mode:** stores `prompt` (non-empty) and `prompt_doc_id = NULL` / `""`.
- **Qto doc link mode:** stores `prompt_doc_id` (canonical lowercase 36-char RFC 4122 UUID) and `prompt = ""`.
- **Never copied at save:** the setting row stores **only** `prompt_doc_id`, never a snapshot or cached copy of the document's text. Every execution (loop fire, scheduled task run, multicast send) resolves the document fresh from PostgreSQL at **use time**. Editing the Qto doc changes the next execution immediately with no re-save and no deploy.
- **Save-time validation:** on `POST` or `PUT` when `prompt_doc` is supplied or changed, the hub parses the link, verifies `rbac.DocsRead`, checks the write-authority rule (§2.6.1) and audience rule (§2.6.2), and resolves the doc via the shared reader (§2.4) **before writing**. Any refusal (§2.5) rejects the save with its exact error token and message so broken or unsafe links are caught immediately.
- **Pause / delete bypasses validation:** pausing (`state = "paused"`) or deleting a loop or scheduled task **never** re-validates `prompt_doc`, so a user can always pause or delete a setting whose linked doc was later deleted, locked, or emptied.
- **Both supplied -> refused:** sending both non-empty `prompt` and non-empty `prompt_doc` in one request returns `400` (`bad_loop` / `bad_task`).

### 2.2 Accepted Qto doc link forms (`api/internal/promptdoc`)

One pure Go helper `promptdoc.ParseLink(raw string) (docID string, err error)` and its matching pure JS helper `wui/src/utils/prompt-doc.mjs` `parsePromptDocLink(raw)` accept every URL form produced by Qto's "Copy link" (`wui/src/components/workspace-docs/-doc-anchor.ts:39-40`), Spec 202 locale prefixes (`/<lang>/workspace/docs`), and forward-looking Spec 137 namespace paths (`/workspace/docs/<ns>`):

| Form | Example | Extracted `docID` | Availability on `355a035565` |
|---|---|---|---|
| Full Qto Copy Link | `https://<host>/workspace/docs?doc=<uuid>&view=doc` | `<uuid>` (lowercase) | Live (`pages/workspace/docs.vue`) |
| Grid view or reordered query params | `https://<host>/workspace/docs?view=grid&doc=<uuid>` | `<uuid>` | Live |
| Section-anchored Copy Link (spec 138) | `https://<host>/workspace/docs?doc=<uuid>&view=doc#ws-doc-<item>` | `<uuid>` (anchor stripped) | Live |
| Locale-prefixed link (spec 202) | `https://<host>/fi/workspace/docs?doc=<uuid>&view=doc` | `<uuid>` | Live (router prefix) |
| Namespaced link (spec 137 `namespaces.md`) | `https://<host>/workspace/docs/prompts?doc=<uuid>` or `/en/workspace/docs/prompts/ops?doc=<uuid>` | `<uuid>` | **Accepted-for-later** (only `pages/workspace/docs.vue` exists today; forward-compatible when Spec 137 WUI routes land) |
| Relative path | `/workspace/docs?doc=<uuid>` (or `/workspace/docs/<ns>?doc=<uuid>` accepted-for-later) | `<uuid>` | Live / accepted-for-later |
| Bare full UUID | `be6e6b23-420f-4866-b83a-8f3b9d6743c5` | `<uuid>` | Live |

**Normalization & security rules:**
- `docID` is lower-cased and checked against RFC 4122 36-char UUID format.
- Query parameters other than `doc` (`view`, `in`, `q`, etc.) and fragment anchors (`#ws-doc-...`, `#...~<8hex>`) are ignored so copying a link from any heading in a doc always links the document cleanly.
- **No SSRF / no hostname trust:** the hub **never** fetches the URL over HTTP and **never** reads the URL's scheme or hostname to determine the workspace. Tenant identity comes exclusively from the authenticated caller session or the stored setting row's `tenant_id`.
- **Refused (`400 prompt_doc_invalid_link`):** blank input, 8-hex short IDs, non-UUID `doc=` values, non-`/workspace/docs` paths (e.g. `/t/<uuid>`, `/m/<uuid>`, `/issues`), repo-doc links (`/workspace/docs/repo?...` or `?fs=repo` — cross-workspace `system` tenant, refused under §2.6 unless the owner opts in via OQ4 of Spec 200), `javascript:` / `data:` schemes, or multi-line prose containing a URL.

### 2.3 Which revision & how provenance identifies exact text? **Latest at use time + `content_sha` provenance**

**Decision:** linked settings always read the **latest** version of the document at use time. Revision pinning is **not** supported.

**Empirical proof from `origin/master` (`355a035565`):**
1. **The DB does not store historical text snapshots:** `DocItemUpdateField` (`api/internal/store/workspace_docs_ops.go:259-280`) updates `title`, `body`, or `attrs` in place, bumping only `workspace_doc_item.rev` (`:242-247`). Structural ops alone bump `workspace_doc.rev` (`api/internal/store/workspace_docs.go:232`) and write `workspace_doc_rev_log` (spec 113 §3.3 & §5). Reading an arbitrary historical `rev` is impossible without a new full-snapshot versioning table.
2. **Matches the owner's workflow:** updating the linked Qto doc immediately updates every loop and task referencing it with no re-save or deploy.
3. **Why `workspace_doc.rev` alone is NOT sufficient provenance (W4):** because text edits do **not** bump `workspace_doc.rev`, a provenance string citing only `doc:<id>@rev<N>` would stay identical while the prompt text changed!
4. **Canonical provenance format (uniform across API, run row, fired message header, and WUI badge):**
   - `readPromptDoc` computes **`content_sha`** = the first 12 lowercase hex characters of `SHA-256(extractedText)` (`sha256[:12]`), AND captures **`item_id` + `item_rev`** (the `Prompt` section item under decided `OQ1=A`), alongside `doc_rev` (`workspace_doc.rev`).
   - **Canonical provenance string:** `doc:<doc_id>@r<doc_rev>/<content_sha>` (e.g. `doc:be6e6b23-...@r7/a1b2c3d4e5f6`, plus `item:<item_id>@r<item_rev>` in structured logs/run metadata).
   - **WUI badge:** `Linked to <Title> · rev <doc_rev> (<content_sha>)` (tooltip shows doc ID, structural rev, item rev, and SHA-256 prefix). Any single-character text edit immediately changes `<content_sha>` in the badge, the run row, and the fired prompt header.

### 2.4 Shared hub resolver (`readPromptDoc`), byte budget, and HTTP route (`GET /v1/workspace/doctree/{doc}/prompt`)

One Go package (`api/internal/promptdoc`) and one hub method (`s.readPromptDoc`) serve **every** consumer (WUI preview, topic loops, channel loops, workspace scheduled tasks, instance scheduled tasks, multicast, and Spec 200's CLI `spool doctree prompt` if built):

```go
type PromptDocResult struct {
    DocID      string // lowercase RFC 4122 uuid
    Title      string // workspace_doc.title
    Rev        int64  // workspace_doc.rev (structural rev)
    ItemID     string // Prompt section item id (OQ1=A)
    ItemRev    int64  // Prompt section item.rev (OQ1=A)
    ContentSHA string // hex(sha256(Text))[:12] — changes on every text edit
    Text       string // extracted prompt text
    Chars      int    // utf8.RuneCountInString(Text)
    Bytes      int    // len(Text)
}

func (s *Server) readPromptDoc(ctx context.Context, tenant, authorID, docID string, maxChars, maxBytes int) (PromptDocResult, error)
```

**Extraction rule (decided `OQ1=A`, owner msg `4b554454`, matching Spec 200 / poll `1314ae37`):**
- Extract the **single code block** inside the **single non-root `Prompt` section** (`strings.EqualFold(strings.TrimSpace(it.Title), "Prompt")`, either one CommonMark fenced code block in `it.Body` or one Qto `attrs.src` code block). Prose outside `Prompt`, preamble, sibling sections, and child sections under `Prompt` are **never** sent to agents.
- Missing `Prompt` heading (`prompt_missing_heading`), 2+ `Prompt` headings (`prompt_ambiguous_heading`), 0 code blocks (`prompt_missing_block`), 2+ code blocks (`prompt_multiple_blocks`), or unclosed fence (`prompt_unclosed_fence`) are refused `422`. Whole-doc fallback (`OQ1-B`) is **rejected**.

**Message body byte budget (`N5`, verified against `api/internal/msg/msg.go:42`):**
- `msg.MaxBodyBytes = 64 * 1024` (`65,536` bytes).
- For topic loops, `loopMessage` (`api/internal/hub/topic_loop_fire.go:516-525`) builds `head + "\n\n" + prompt + "\n\n" + quoteBlock(c.quote)`. Overhead budget:
  - Header line (`topicLoopPromptMark` + author + cause + `doc:<id>@r<N>/<sha12>` + loop title): `<= 512` bytes.
  - Worst-case quoted trigger (`topicLoopQuoteMax = 600` runes, `topic_loop_fire.go:56`, all 4-byte UTF-8 + `> ` line prefixes): `<= 3,600` bytes.
  - Separators + margin: `<= 1,008` bytes -> total overhead `<= 5,120` bytes (`5 KiB`).
- Therefore, the hard UTF-8 byte ceiling enforced by `promptdoc.Extract` / `readPromptDoc` is **`PromptDocMaxBytes = 59 * 1024` (`60,416` bytes)** (`60,416 + 5,120 = 65,536 == msg.MaxBodyBytes`), alongside the field's character cap (`8,000` for loops and `4,000` for scheduled tasks today; up to `20,000` chars if Spec 200's cap raise lands — Spec 200's `60 KiB` figure must tighten to `59 KiB` so `loopMessage` with a 600-rune 4-byte quote never exceeds `msg.MaxBodyBytes`). For scheduled tasks, `taskAgentPrompt` (`scheduled_task_agent.go:287-304`) already caps appended object lines at `taskAgentBodyRoom = msg.MaxBodyBytes - 2048` (`:55`); with `PromptDocMaxBytes = 59 KiB` at least `3 KiB` always remains for the task header and matched object links.

**Shared read route:** `GET /v1/workspace/doctree/{doc}/prompt` registered in `routeDocTree` (`api/internal/hub/wsdoc_tree.go:122-152`):
- **Authz door:** `s.docTreeWho(w, r, rbac.DocsRead)` (`wsdoc_tree.go:224-248`) — signed-in member holding `docs.read` (including `demo_user` in `DemoWorkspace`) or box agent token; verified `tenant` from session/token only.
- **Headers:** `Cache-Control: no-store`.
- **No `WithHuman` on execution:** `readPromptDoc` **never** attaches `store.WithHuman` (`wsdoc_lock.go:32-42`), so PostgreSQL's `AS RESTRICTIVE` `human_lock` policy (`rdb/0256`) ensures a personal locked document (`restricted_to_human IS NOT NULL`) is never returned for agent execution.
- **Disambiguating locked docs for human UI callers:** on the HTTP preview/save path only, if `DocHeadOf` returns `ErrDocNotFound` for a non-agent, non-act-as human caller, the handler runs one `DocHeadOf` check with `store.WithHuman(ctx, hum)` solely to return `403 prompt_doc_restricted` (when `h.Restricted != ""`) instead of `404 prompt_doc_not_found`, giving the author an actionable message without leaking anything to anyone else.
- **`200 OK` response:**
  ```json
  {
    "doc": "be6e6b23-420f-4866-b83a-8f3b9d6743c5",
    "title": "Daily channel digest",
    "rev": 7,
    "item_id": "9a1f2b3c-...",
    "item_rev": 3,
    "content_sha": "a1b2c3d4e5f6",
    "text": "...",
    "chars": 1420,
    "bytes": 1420
  }
  ```

### 2.5 Failure & edge-case matrix (missing, deleted, emptied, moved, unreadable, oversize)

**Zero silent fallback rule:** for a Qto-doc-linked setting, a broken or unreadable doc **never** falls back to built-in text, never sends a cached old version, and never sends the raw URL string to an agent.

| Condition | Error token | HTTP status (save/preview) | Behaviour at save / preview | Behaviour at use time (loops / scheduled tasks / multicast) |
|---|---|---|---|---|
| Malformed link, short 8-hex ID, non-Qto URL, repo link | `prompt_doc_invalid_link` | `400` | Save refused; inline error in `PromptSourceField` | Cannot be stored (blocked by save & DB `uuid` type) |
| Doc deleted, never existed, or belongs to another workspace | `prompt_doc_not_found` | `404` | Save refused; inline error ("Document not found in this workspace") | **No FK CASCADE** (deleting a doc never deletes loops/tasks). **Loop (`W6`):** skip **before** `CountTopicLoopFire` (0 cap burned), store `last_skip_reason` + increment `prompt_doc_fail_streak`; at **5 consecutive skips**, auto-pause the loop (`state = 'paused'`) and send **one** idempotent `HUB-0` DM notice to `l.SetBy` via `postHubDM` (`N9`); dialog row shows warning pill. **Workspace task:** run ends `failed` (`prompt_doc_not_found`, increments `fail_streak`, pauses `failing` at 5). **Instance task (post-`NS-2`, `W2`/`W8`):** pre-fanout `t1` read fails once per tick, records one failed run under `tenant_id = s.instanceAdminWorkspace()` (`level = 'instance'`), increments instance task `fail_streak`, pauses `failing` at 5. **Multicast:** send refused whole (`Q9 ALL`), error banner shown. |
| Doc emptied (blank content / empty `Prompt` block / only blank starter headings) | `prompt_empty` | `422` | Save refused; inline error ("Prompt document has no text") | Same as above — never sends an empty prompt to an agent. |
| Doc moved to another folder or renamed **within the same workspace** | *(none — succeeds)* | `200` | Succeeds; shows new title, rev, and `content_sha` | **Zero breakage:** links store immutable `workspace_doc.id` (UUID), never a path or title. |
| Doc moved to **another workspace** (or channel moved without the doc, `channelmove/catalogue.go:100-101`) | `prompt_doc_not_found` | `404` | Save refused | Resolves as `prompt_doc_not_found` because `DocHeadOf` enforces `d.tenant_id = callerTenant` — never reads cross-tenant. *(Note: `channel_copy_apply_postgres.go:76-77` does not copy `topic_loops` or `channel_loops`; if a future copy copies them, it must remap `prompt_doc_id` via its doc-ID map, N6.)* |
| Doc locked to one person (`restricted_to_human IS NOT NULL`, `rdb/0256`) | `prompt_doc_restricted` (to its own human on preview/save) / `prompt_doc_not_found` (to everyone else & at execution) | `403` / `404` | Save refused ("This document is locked to one person. Unlock it before using it as a prompt.") | If locked *after* save, execution skips/fails cleanly (`prompt_doc_not_found`), leaking nothing to agents. |
| Doc writers wider than setting editors (`W1`/`W7`, **decided `OQ4=A`**) | `prompt_doc_writers_too_wide` | `403` | **Wave 1 (no doc write ACLs yet):** refused (`403`) on instance tasks, all workspace scheduled tasks (admin-gated or owner-only), and `admin_only` / `starter` topic loops until Spec 137 `NS-2` write ACLs land; Wave 1 persisted links are allowed only on discussion loops with `topic_archive_policy == 'everyone'` | Checked at save time and use time; once Spec 137 `NS-2` / `workspace_doc_acl` write ACLs land in Go, unlocked when doc writers are restricted to the setting's editor role (§2.6.2). |
| Topic/channel audience includes roles without `docs.read` (`W3`: embed `channel_guest` or cluster-shared channel) | `prompt_doc_audience_too_wide` | `403` | Save / multicast send refused | Checked at save time and fire/send time (§2.6.2); skips/fails without posting doc text into the channel. |
| Author/owner lost `docs.read` or left workspace | `forbidden` / `author_no_docs_read` | `403` | Save refused | Checked at fire/run time beside `loopIdle` / task owner check: loop skips (`author_no_docs_read`), task fails (`author_no_docs_read`); nothing sent. |
| Namespace `readers` / `workspace_doc_acl` (`W5`, future Spec 137 `NS-2`) | `prompt_doc_not_found` | `404` | **Today (`355a035565`):** `DocHeadOf` (`store/wsdoc_hub.go:92-104`) passes `ns = nil`, and neither `workspace_doc_namespace_readable()` (`rdb/0349:442`) nor `workspace_doc_acl` has a Go caller yet — every `docs.read` holder reads every unlocked doc. | **Dependency contract for Spec 137 `NS-2`:** once `NS-2` / ACLs land, `readPromptDoc` MUST evaluate namespace `readers` and `workspace_doc_acl` against **`authorID`** (the setting's setter/owner) at BOTH save time and use time (never relying on an agent session), and enforce audience visibility (§2.6.2). |
| Doc exceeds `DocTreeMaxItems` (`20,000` items, `wsdoc_tree.go:78`) | `prompt_doc_too_large` | `413` | Save refused | Skips/fails cleanly (`prompt_doc_too_large`). |
| Extracted text exceeds field char cap or `PromptDocMaxBytes` (`59 KiB` UTF-8, §2.4) | `prompt_too_long` | `422` | Save refused; inline error naming the limit | Skips/fails cleanly (`prompt_too_long`); never silently truncated. |
| Invalid `Prompt` structure (decided `OQ1=A`: 0 headings -> `prompt_missing_heading`, 2+ headings -> `prompt_ambiguous_heading`, 0 blocks -> `prompt_missing_block`, 2+ blocks -> `prompt_multiple_blocks`, unclosed fence -> `prompt_unclosed_fence`) | `prompt_*` | `422` | Save refused with exact reason | Skips/fails cleanly with exact reason; never guesses. |

### 2.6 Security: Tenant Isolation, Write-Authority Escalation (`W1`), Cross-Workspace Reads (`W2`), and Audience Safety (`W3`)

#### 2.6.1 Tenant isolation & the two explicit `t1` -> customer cross-workspace read paths (`W2`)

Strict single-tenant isolation for all **workspace-level** settings is enforced by **two independent database layers**:
1. **PostgreSQL `ENABLE` + `FORCE ROW LEVEL SECURITY`** on `workspace_doc` and `workspace_doc_item` (`rdb/0157_workspace_docs.sql`), plus `AS RESTRICTIVE` `human_lock` (`rdb/0256`).
2. **Explicit `WHERE d.tenant_id = $4` in `DocHeadOf`** (`api/internal/store/wsdoc_hub.go:54`): even if another workspace shares a document via cluster share (specs 114/199) or a caller pastes a `system` repo doc UUID, `DocHeadOf(ctx, callerTenant, docID)` returns `ErrDocNotFound` -> `404 prompt_doc_not_found`.
- **No cross-tenant existence oracle:** a foreign workspace's valid doc UUID returns the exact same `404 prompt_doc_not_found` as a nonexistent UUID.
- **No workspace-level setting may ever read a doc outside its own `tenant_id`.**

**The ONLY two cross-workspace (`t1` -> customer) Qto doc read paths in the hub — named and fenced together (`W2`):**
1. **Pending `SPL-7642` (`wip/a-443-spl7642`, not yet on `origin/master`):** `GET /v1/workspace/doctree/status-prompt` (`OperatorStatusPromptDoc`, spec 113 §16) — fixed title only, no caller-supplied doc ID/title, unlocked docs (`restricted_to_human IS NULL`) only, **`s.o.DemoWorkspace` excluded**.
2. **Instance scheduled tasks (post-`NS-2` unlock, runtime fenced in `QL-5a`, `W2`/`W7`/`W8`):** an instance task (`scheduled_tasks.level = 'instance'`, `tenant_id IS NULL`) runs across customer workspaces (`taskRunCtx.tenant`, `scheduled_task_run.go:90-95`; `InstanceTenants`, `scheduled_tasks.go:100`, `scheduled_task_agent.go:371`) and sends the resolved `t1` doc text to agents in those customer workspaces. **Fences:**
   - **Wave 1 save gate (`W7`):** `POST/PUT /v1/operator/tasks` refuses any `prompt_doc` link with `403 prompt_doc_writers_too_wide` until Spec 137 `NS-2` / `workspace_doc_acl` write ACLs land in Go (see §2.6.2). Once `NS-2` write ACLs land, only `t1` docs whose write ACL is restricted to `t1` admins (`tenant.settings`) may be linked.
   - Source tenant is **exclusively** `s.instanceAdminWorkspace()` (`t1`), never any other workspace and never caller-supplied.
   - Only `t1` instance admins (`tenant.settings` in `t1`, `operator_tasks.go:56-68`) or operator SA can set `prompt_doc_id`.
   - Unlocked docs (`restricted_to_human IS NULL`, no `WithHuman`) only.
   - **`s.o.DemoWorkspace` excluded:** when an instance task carries `prompt_doc_id != ""`, `taskTenants` / `runTask` skips `s.o.DemoWorkspace` (recording `skipped: demo_excluded`), so a demo session in the demo workspace can never trigger or observe a `t1` Qto doc run.
   - **Pre-fanout resolution + instance fail-streak pause (`W2`/`W8`):** because `finishTaskRun` returns early for instance tasks (`scheduled_task_run.go:247-248`: `t.TenantID != r.TenantID`) AND `scheduled_task_runs.tenant_id` is `NOT NULL REFERENCES tenants (tenant_id)` with `PRIMARY KEY (tenant_id, run_id)` (`rdb/0331_scheduled_tasks.sql:78,94`), an instance task resolves its `t1` `prompt_doc_id` **once per tick** *before* iterating `s.taskTenants(ctx, t)` (`scheduled_tasks.go:82-84`). If resolution fails, the hub writes **never** `tenant_id = ""`; instead it records one failed run row under **`tenant_id = s.instanceAdminWorkspace()`** (a real `tenants` row, with `level = "instance"` per `rdb/0331:81`), increments `fail_streak` directly on the instance task row (`scheduled_tasks` where `tenant_id IS NULL`), and pauses it with `paused_reason = "failing"` after `taskFailingAfter` (5) consecutive failed ticks (emitting a warning log `scheduled_task_instance_prompt_doc_failed`). A successful resolution resets `fail_streak = 0`. A broken `t1` doc therefore never violates `scheduled_task_runs`'s FK and never fails endlessly across every customer workspace.

#### 2.6.2 Write-authority escalation: doc writers wider than setting editors (`W1`/`W7`)

Today on `origin/master` (`api/internal/rbac/rbac.go:288-305`), `Developer`, `Tester`, `RegularUser`, `PureAgent`, and `BizCustomer` all hold `rbac.DocsWrite`, and doc write routes (`api/internal/hub/wsdoc_tree.go`) check only `rbac.DocsWrite` — **no per-doc write ACL or admin-write-only flag exists in Go yet**. Meanwhile, prompt settings carry stricter edit gates:
- Instance scheduled tasks: `tenant.settings` in `t1` only (`operator_tasks.go:56-68`).
- Workspace scheduled tasks: `tenant.settings` admin, or task owner only (`tasks_routes.go:137`).
- Topic loops: `topic_archive_policy` (`everyone` / `starter` / `admin_only`, `topic_loop.go:276`).

If a `t1` admin linked a workspace-writable doc into an instance scheduled task, any `t1` `Tester` or `Developer` with `docs.write` could silently rewrite the prompt dispatched to every customer workspace's agent.

**Rule (decided `OQ4=A`, owner msg `4b554454` — strict write-authority match, `W1`/`W7`/`N12`):**
1. **Instance scheduled tasks (mandatory, no waiver):** Wave 1 **REFUSES** `prompt_doc` on `POST/PUT /v1/operator/tasks` with `403 prompt_doc_writers_too_wide` until Spec 137 `NS-2` / `workspace_doc_acl` write ACLs land in Go (tested and red-controlled in `QL-5a`). Once `NS-2` write ACLs exist, an instance task may link only a `t1` doc whose write ACL is restricted to `t1` admins (`tenant.settings`).
2. **Workspace settings (strict match, `OQ4=A`):** Wave 1 **REFUSES** `prompt_doc` with `403 prompt_doc_writers_too_wide` on every setting whose editor gate is narrower than workspace `docs.write` — specifically:
   - `admin_only` and `starter` topic loops (`topic_archive_policy != 'everyone'`), AND
   - **all workspace scheduled tasks** (because every workspace task is either `tenant.settings` admin-gated or single-owner `owner_id == hum`, `tasks_routes.go:137`).
   - **Plain Wave 1 consequence (`N12`):** until Spec 137 `NS-2` / `workspace_doc_acl` write ACLs land in Go, **no workspace or instance scheduled task accepts a Qto doc link in Wave 1** (`QL-5a`/`QL-5b` ship the refusal gate + tested post-`NS-2` runtime fences). Wave 1 live Qto doc links are enabled for **discussion loops on workspaces with `topic_archive_policy == 'everyone'`** (`QL-4a`/`QL-4b`) and **ephemeral Multicast sends** (`QL-6`). Once `NS-2` write ACLs land in Go, admin-gated / owner-only settings unlock automatically when the linked doc's write ACL is restricted to the setting's editor role/owner.

#### 2.6.3 Audience safety: never leak a doc to topic/channel readers without `docs.read` (`W3`/`W9`/`N10`–`N12`)

Verified on `origin/master` `355a035565`:
- Normal browser topic views filter `loop_id IS NULL` (`store/view_postgres.go:249,494,566,654`, `store/view_topics_batch.go:99`, `store/view_changes_postgres.go:47,51,55`), and `fanoutWUI` returns early on `row.LoopID != ""` (`api/internal/hub/wui.go:1058`, `N10`; `wui_wake.go:28` is `fannedSet`), hiding background loop prompts from every browser reader.
- **Confirmed master bug in `EmbedVisitorMessages` (`api/internal/store/embed_visitor_messages.go:48-49`):** the query does **NOT** filter `AND loop_id IS NULL`, so a `channel_guest` embed visitor (`rbac.go:308`, `Perms: []string{}`) reading `GET /v1/embed/{embed_id}/messages` (`hub/embed_visitor.go:23`) would see a message stored with `loop_id IS NOT NULL` on its embed channel. This master bug is tracked and fixed in a **separate bug lane** (listed as an explicit dependency of `QL-4a` in §7; `QL-4a` does **not** edit `embed_visitor_messages.go`).
- **Confirmed `#scheduled-runs` audience gap (`W9`):** `taskAgentStore` (`scheduled_task_agent.go:176-185`) currently stores the agent prompt visibly in `#scheduled-runs` (`loop_id IS NULL`), which every workspace member can read (spec 187 D14) — including **`InternalAccountant` (`api/internal/rbac/rbac.go:310`)**, which holds `rbac.TopicsRead` but does **NOT** hold `rbac.DocsRead`!
- Furthermore, `Multicast` (`QL-6`) posts visible messages into every selected channel, and cluster-shared channels (specs 114/199) are readable by foreign workspace members who do not hold `docs.read` in the doc's workspace.

**Rules (implemented and tested in `QL-4a`, `QL-5a`, `QL-6`):**
1. **External dependency on `EmbedVisitorMessages` bugfix:** `QL-4a` depends on the separate master bugfix lane adding `AND loop_id IS NULL` to `api/internal/store/embed_visitor_messages.go:49`.
2. **Refuse embed & cluster-shared targets for linked docs (`403 prompt_doc_audience_too_wide`):**
   - **Topic & channel loops (`QL-4a`):** refuse saving a `prompt_doc` link on a topic/channel that is an embed visitor channel (`embed_visitors`) or a cluster-shared channel (specs 114/199); re-check at fire time and skip with `prompt_doc_audience_too_wide` if the channel becomes shared later.
   - **Multicast (`QL-6`):** `multicast_check` and Send refuse the whole multicast (`Q9 ALL`, `prompt_doc_audience_too_wide`) if any selected target is in an embed channel or cluster-shared channel.
3. **Scheduled tasks (`QL-5a`, `W9`/`N11`/`N12`) — `#scheduled-runs` carries provenance only, doc text goes to the agent only:**
   - Because `#scheduled-runs` is readable by `InternalAccountant` (and any future member role without `docs.read`), when a scheduled task has `prompt_doc_id != ""`:
     - `taskAgentStore` (`scheduled_task_agent.go:176-186`) stores the agent's `kind: "task"` prompt message (carrying the resolved doc text) with **`withLoopID(ctx, r.RunID)`** (`messages.loop_id` is `uuid NULL` with no FK in `rdb/0301_topic_loops.sql:110`, carried into `commitRowTyped` at `ws.go:1151`), so the message is enqueued and delivered to **the agent's box (`pick.box`) only** and excluded from every browser view (`loop_id IS NULL`) and WUI WebSocket fanout (`wui.go:1058`, `N10`). `QL-5a` updates the comment on `ws.go:1151` ("set by a loop's fire only") and Spec 182 §5.2 (`csi-spl-doc/specs/182-topic-loop-prompt/spec.md`) so future readers know `messages.loop_id` carries either a loop ID or a doc-linked scheduled task run ID (`N11`).
     - Alongside it, `runTaskAgent` posts one visible `HUB-0` summary reply in `#scheduled-runs` via `s.postTaskNote` (`scheduled_task_agent.go:192`) carrying **only** the task name, run ID, trigger/cause, object count, agent ID, and provenance reference **`doc:<doc_id>@r<doc_rev>/<content_sha>`** — **zero bytes** of the linked doc's text.
     - Tested and red-controlled in `QL-5a` with an `InternalAccountant` viewer (`TopicsRead`, no `DocsRead`, `rbac.go:310`).
   - **Accepted residual (`N12`):** the agent's answer is still quoted (up to `taskAgentAnswerMax = 2000` chars) in the visible `#scheduled-runs` result post (`scheduled_task_agent.go:447`), and an agent may repeat parts of its prompt in its reply. That is agent output rather than a direct hub leak of the doc, and is accepted.
   - *(Once Spec 137 `NS-2` namespace `readers` land, also enforce that the task owner holds read access to the linked doc's namespace.)*

### 2.7 Demo visitors (`demo_user` / `s.o.DemoWorkspace`)

- **Viewing / reading:** `demo_user` holds `rbac.DocsRead` (`api/internal/rbac/rbac.go:307`). Inside `s.o.DemoWorkspace`, a demo visitor may view existing loops/tasks, see their `"Linked to <Title> · rev <N> (<sha12>)"` badge, and call `GET /v1/workspace/doctree/{doc}/prompt` **only** for unlocked docs belonging to `s.o.DemoWorkspace`. Any doc UUID from another workspace (including `t1`) returns `404 prompt_doc_not_found`. A `demo_user` session outside `s.o.DemoWorkspace` continues to get `403`.
- **Editing / saving:** Demo visitors remain **strictly read-only** on all persisted prompt settings:
  - Topic loops: `403 demo_read_only` (`topic_priority.go:152-155`).
  - Workspace scheduled tasks: `403 demo_read_only` (`tasks_routes.go:118-120`).
  - Instance scheduled tasks: `403 not_allowed` (`operator_tasks.go:84-87`).
  - WUI keeps Add/Edit/Save controls disabled for demo visitors as today.
- **Cross-workspace demo fences:** both pending `SPL-7642` (`serveOperatorStatusPrompt` on `wip/a-443-spl7642`) and instance scheduled tasks with `prompt_doc_id` (§2.6.1) exclude `s.o.DemoWorkspace`.

---

## 3. Storage & Wire Changes per Field

### 3.1 Topic loops & channel loops (Spec 182)

- **One forward-only migration** (claimed via `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`):
  - Add to BOTH `topic_loops` and `channel_loops`:
    - `prompt_doc_id uuid NULL`
    - `prompt_doc_fail_streak int NOT NULL DEFAULT 0 CHECK (prompt_doc_fail_streak >= 0)` (`W6`)
    - `last_skip_reason text NOT NULL DEFAULT '' CHECK (length(last_skip_reason) <= 200)` (`W6`)
  - Replace `topic_loops_prompt_check` and `channel_loops_prompt_check` (`rdb/0340_loops_prompt_8000.sql:20-25`) with XOR CHECK (`NOT VALID`, `lock_timeout = '5s'`):
    ```sql
    CHECK (
      (prompt_doc_id IS NULL AND prompt <> '' AND length(prompt) <= 8000)
      OR (prompt_doc_id IS NOT NULL AND prompt = '')
    )
    ```
    *(If Spec 200's 20,000-char cap raise is approved first or merged into `QL-4a`, replace `length(prompt) <= 8000` with `length(prompt) <= 20000 AND octet_length(prompt) <= 60416`, matching the `59 KiB` body budget of §2.4.)*
  - **No FK to `workspace_doc`** (deleting a doc never cascades to delete loops).
  - **Channel move & copy (`N6`):** `channelmove/catalogue.go:100-101` moves `topic_loops` and `channel_loops` rows with their `prompt_doc_id` (a linked doc not moved to the destination workspace resolves cleanly as `prompt_doc_not_found`, never cross-tenant). `channel_copy_apply_postgres.go:76-77` intentionally does not copy `topic_loops` or `channel_loops` (`false`); if a future copy ever includes them, it must remap `prompt_doc_id` through its doc-ID map.
- **Store (`api/internal/store/topic_loop.go`, `channel_loop.go`):** add `PromptDocID string`, `PromptDocFailStreak int`, `LastSkipReason string` on `TopicLoop` & `ChannelLoop`, and `PromptDocID *string` on `TopicLoopEdit`. Enforce strict XOR in `normTopicLoop`; changing `PromptDocID` (or resuming a loop) resets `HourStart`, `FiresInHour`, `PromptDocFailStreak`, and `LastSkipReason`.
- **Hub HTTP (`api/internal/hub/topic_loop.go`):**
  - `loopBody` adds `PromptDoc *string` (`json:"prompt_doc"`): accepts any §2.2 link/UUID or `""` to clear when switching back to typed `prompt`.
  - `loopJSON` adds when `l.PromptDocID != ""`:
    - `"prompt_doc_id": "<uuid>"`
    - `"prompt_doc_link": "/workspace/docs?doc=<uuid>&view=doc"`
    - `"prompt_doc_title": "<current title>"` (live read; `""` if unreadable)
    - `"prompt_doc_rev": <int64>` (live `workspace_doc.rev`; `0` if unreadable)
    - `"prompt_doc_item_rev": <int64>` and `"prompt_doc_sha": "<sha12>"` (`W4`; `""` if unreadable)
    - `"prompt_doc_error": "<token>"` and `"prompt_doc_error_message": "<reason>"` (empty when readable; populated when broken)
    - `"last_skip_reason": "<reason>"` and `"prompt_doc_fail_streak": <int>` (`W6`, whenever non-empty / > 0).
- **Fire-time execution (`api/internal/hub/topic_loop_fire.go` `loopSend` `:403`):**
  - When `l.PromptDocID != ""`:
    1. Check author still holds `rbac.DocsRead` in `l.TenantID` and channel passes audience check (§2.6.3) and write-authority check (§2.6.2).
    2. Call `s.readPromptDoc(ctx, l.TenantID, l.SetBy, l.PromptDocID, ...)` **before** `CountTopicLoopFire` (`:424`).
    3. On error: log via `s.loopSkip`, record `last_skip_reason` and increment `prompt_doc_fail_streak` (0 hourly cap burned). When `prompt_doc_fail_streak >= 5`: set `state = "paused"`, `last_skip_reason = "paused: " + errCode`, and send **one** idempotent `HUB-0` DM notice to `l.SetBy` via a new helper `s.postHubDM(ctx, l.TenantID, l.SetBy, seedID, body)` added in `api/internal/hub/topic_loop_fire.go` (`N9`, modelled on `postHubNote` at `blocker_issue.go:481-515` with `channel = ""`, `From: PublicNoticeFrom`, `To: l.SetBy`, `MsgID = TaskID = uid.FromSeed("loop-doc-paused:" + l.LoopID + ":" + l.PromptDocID)`, `IsParent: 1`, `s.insertRow` + `Enqueue` + WUI DM fanout — no hub DM helper exists today, and never posting in the topic so Spec 182 Q7 C holds).
    4. On success: reset `prompt_doc_fail_streak = 0` / `last_skip_reason = ""`, pass `res.Text` into `loopMessage` (`:516`) citing `doc:<id>@r<rev>/<content_sha>` (`W4`), preserving `topicLoopPromptMark` (`:71`).

### 3.2 Scheduled tasks — workspace & instance (Spec 187)

- **No RDB migration needed:** `scheduled_tasks.action_spec` is `jsonb` (`rdb/0331_scheduled_tasks.sql:61`).
- **Store (`api/internal/store/scheduled_task.go:60, 109-117`):**
  - Add `PromptDocID string \`json:"prompt_doc_id,omitempty"\`` to `TaskActionSpec`.
  - Update `checkTaskAction`: for `kind == "agent"`, enforce strict XOR `(a.Prompt != "") != (a.PromptDocID != "")` and `isUUID(a.PromptDocID)` in doc mode.
  - Append the **exact** error tokens (`N4`) to `TaskRunErrors` (`scheduled_task.go:60`): `"prompt_doc_not_found"`, `"prompt_doc_restricted"`, `"prompt_doc_too_large"`, `"prompt_doc_writers_too_wide"`, `"prompt_doc_audience_too_wide"`, `"prompt_empty"`, `"prompt_too_long"`, `"prompt_missing_heading"`, `"prompt_ambiguous_heading"`, `"prompt_missing_block"`, `"prompt_multiple_blocks"`, `"prompt_unclosed_fence"`, `"author_no_docs_read"`, `"demo_excluded"`.
- **Hub HTTP (`api/internal/hub/tasks_routes.go`, `operator_tasks.go`):**
  - **Workspace tasks (`tasks_routes.go`, `OQ4=A`):** accept `action_spec.prompt_doc` (link or UUID) on `POST`/`PUT`, parse with `promptdoc.ParseLink`, and enforce §2.6.2: in Wave 1 (before Spec 137 `NS-2` write ACLs land in Go), **refuse** non-empty `action_spec.prompt_doc` with `403 prompt_doc_writers_too_wide` because every workspace task is admin-gated or owner-only (`N12`). Once `NS-2` write ACLs land, resolves via `s.readPromptDoc` under `q.t.ID` verifying doc writers match the task's editor gate, and stores normalized `prompt_doc_id`.
  - **Instance tasks (`operator_tasks.go`, `W7`):** Wave 1 **refuses** non-empty `action_spec.prompt_doc` on `POST/PUT /v1/operator/tasks` with `403 prompt_doc_writers_too_wide` until Spec 137 `NS-2` / `workspace_doc_acl` write ACLs land in Go. Once `NS-2` write ACLs land, resolves under `s.instanceAdminWorkspace()` (`t1`) verifying `t1` admin-only doc writers.
  - Task list/get responses include live `prompt_doc_title`, `prompt_doc_rev`, `prompt_doc_item_rev`, `prompt_doc_sha`, `prompt_doc_link`, `prompt_doc_error`, `prompt_doc_error_message` when `prompt_doc_id != ""`.
- **Run-time execution (`api/internal/hub/scheduled_tasks.go`, `scheduled_task_run.go`, `scheduled_task_agent.go`):**
  - **Workspace task (`W9`):** before dispatching `taskAgentPrompt` (`:287`), verify owner holds `rbac.DocsRead` in `rc.tenant`, resolve under `rc.tenant`. On error: close run `outcome = "failed"`, `error = "<exact token>: <reason>"` (cut to 500 chars; increments `fail_streak`, pauses `failing` at 5). On success:
    1. Store the agent's `kind: "task"` message (carrying `res.Text` and `doc:<id>@r<rev>/<content_sha>`) in `taskAgentStore` (`:176-186`) using **`withLoopID(ctx, r.RunID)`** so it is delivered to the agent's box **only** and hidden from every `#scheduled-runs` browser reader (including `InternalAccountant`, `rbac.go:310`, no `docs.read`) and WUI fanout.
    2. Post one visible `HUB-0` run summary in `#scheduled-runs` via `s.postTaskNote` carrying **only** `doc:<id>@r<rev>/<content_sha>` (task name, run ID, trigger/cause, object count, agent ID) and **zero bytes** of the doc's text.
  - **Instance task (post-`NS-2` runtime fences, `W2`/`W8`/`W9`):** resolve `t.Action.PromptDocID` **once per tick** under `s.instanceAdminWorkspace()` (`t1`, unlocked only) before fanning out over `s.taskTenants(ctx, t)` (`scheduled_tasks.go:82-84`). Exclude `s.o.DemoWorkspace` (`skipped: demo_excluded`), and use the same `withLoopID(ctx, r.RunID)` + provenance-only `#scheduled-runs` summary (`W9`) per target workspace. On `t1` doc failure: record one failed run row under **`tenant_id = s.instanceAdminWorkspace()`** with `level = "instance"` (satisfying `scheduled_task_runs.tenant_id NOT NULL REFERENCES tenants`, `rdb/0331:78,94`, never `tenant_id = ""`), increment `fail_streak` on the instance task row, and pause `failing` at 5 consecutive failed ticks (not bypassed by `scheduled_task_run.go:247`).

---

## 4. WUI Input Component (`PromptSourceField.vue`) & 0 B First-Screen Budget

### 4.1 UX & "Linked to doc X · rev N (sha)" display

One reusable component `wui/src/components/PromptSourceField.vue` + pure module `wui/src/utils/prompt-doc.mjs` mounted inside every long-prompt setting editor (`TopicLoopsDialog.vue`, `ScheduledTasksAction.vue`, and future channel loops / optional multicast):

1. **Mode switch (segmented radio/tabs above the input):**
   - **Write prompt** (default for new items and existing typed rows): existing resizable `<textarea>` with `:maxlength`, live character counter, and optional smart-paste hint: if the user pastes a single Qto doc link into an **empty** textarea, show a non-destructive inline button **"Use as Qto doc link"** (never silently hijacking prose that happens to mention a URL).
   - **Qto doc link** (default when editing a row with `prompt_doc_id`): single-line input (`type="url"`, `inputmode="url"`, `spellcheck="false"`, placeholder showing `/workspace/docs?doc=...`).
2. **Live resolution & status badge (`data-test="prompt-doc-badge"`):**
   - On paste, blur, or debounced input (300 ms, using `createLatest()` so stale responses are dropped), parses locally via `parsePromptDocLink` and calls `GET /v1/workspace/doctree/{doc}/prompt`.
   - **Valid state:** renders a compact status card directly below the input:
     - Document icon (`file-text`) + **`Linked to <Title> · rev <N> (<sha12>)`** (`W4`, clickable `<NuxtLink>` / `<a>` opening `/workspace/docs?doc=<uuid>&view=doc` in a new tab with `rel="noopener noreferrer"`), character count (`<chars> chars`), a collapsible `<details>` **"Preview prompt"** showing the exact read-only prompt text that will be sent, and an **"Unlink"** button (switches back to Write prompt cleanly, keeping XOR intact).
   - **Invalid / unreadable state:** renders inline alert (`role="alert"`, `data-test="prompt-doc-error"`) with the localized reason for the §2.5 error token; Save stays blocked until fixed or switched to Write prompt.
3. **List rows (`TopicLoopsDialog.vue:208`, `ScheduledTasksManager.vue:30-38`):**
   - For a linked row, replaces the raw prompt snippet with the doc icon + **`Linked to <Title> · rev <N> (<sha12>)`** (clickable).
   - If `prompt_doc_error` or `last_skip_reason` is present from the hub's `GET` response, displays a warning pill (`data-test="prompt-doc-row-error"`) with the exact error reason so broken or auto-paused links are visible immediately on dialog open.
4. **Responsive & accessibility (`390x844` phone and `1280x800` desktop):**
   - All buttons, mode tabs, and inputs have `min-height: var(--tap, 44px)` at `@media (max-width: 600px)`; zero horizontal overflow at 390 px (`overflow-wrap: anywhere` on titles/URLs); dark and light CSS tokens; strict CSP (no inline styles/scripts).
   - All user-visible strings use `prompt_doc.*` i18n keys across all 19 locales, verified with `i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs`, `i18n-untranslated.test.mjs`, and `do_spl_lang_review_gct` (`developer-guide.md` §2.7).

### 4.2 Guaranteeing **0 B on the first screen** (`ci_home_gzip_kb`)

- `TopicLoopsDialog.vue` (`LazyTopicLoopsDialog`), `ScheduledTasksDialog.vue` (`ON_DEMAND_COMPONENTS` in `wui/src/utils/i18n-first-screen.mjs:105`), `pages/tenant-settings/scheduled-tasks.vue` (`defineAsyncComponent`, `:22-23`), and `MulticastDialog.vue` are **all** lazy-loaded off the first screen.
- `PromptSourceField.vue` and `utils/prompt-doc.mjs` must **never** be statically imported by any file in `FIRST_SCREEN_PAGES` (`i18n-first-screen.mjs:10-17`) or the shared shell/composer entry chunks.
- Register `components/PromptSourceField.vue` and `utils/prompt-doc.mjs` in `ON_DEMAND_COMPONENTS` (`wui/src/utils/i18n-first-screen.mjs`, gate `"idle"`), and gate `PromptSourceField.vue`'s template on `te('prompt_doc.mode_link')` (never quoting any `prompt_doc.*` key literal in any first-screen file or comment, per `i18n-first-screen.mjs:31-34`).
- Result: **0 B** added to the initial JS entry chunk and **0 B** added to the first-screen i18n core catalogue (`ci_home_gzip_kb` delta = `0 B`, proven by `measure-wui-perf.mjs` / build-size check).

---

## 5. How Pending `SPL-7642`'s Fixed-Title Lookup Fits In

*(Status on `origin/master` `355a035565`: `SPL-7642` is still on `wip/a-443-spl7642`; `wsdoc_status_prompt.go`, `/v1/workspace/doctree/status-prompt`, and `OperatorStatusPromptDoc` have `0` hits on `origin/master` today.)*

**Recommendation: KEEP `SPL-7642`'s fixed-title lookup (`GET /v1/workspace/doctree/status-prompt`, spec 113 §16) once it lands as the zero-config default; do NOT remove or break it.**

Reasons:
1. **Zero-configuration default for new workspaces:** every workspace gets working **Check report status** immediately via `SPL-7642`'s 3-tier resolution (`own workspace fixed-title doc -> instance admin doc -> built-in default`) without an admin having to create a doc and paste a link first.
2. **Fenced cross-workspace fallback:** `SPL-7642`'s `OperatorStatusPromptDoc` takes no caller-supplied ID or title and excludes `s.o.DemoWorkspace`.
3. **Clean Wave 2 migration path (row `QL-7`, owner decision `OQ3=A`, depends on `SPL-7642` landing):** deferred to Wave 2 — when built, adds optional `RegisterTenantSetting` keys `ai.action.<key>.prompt_doc_id` (own-workspace UUID only) in Tenant Settings. When `ai.action.status.prompt_doc_id` is set, `GET /v1/workspace/doctree/status-prompt` resolves that linked doc first via `readPromptDoc`; when unset, it falls straight through to `SPL-7642`'s existing 3-tier fallback unchanged.

---

## 6. Reconciliation with Spec 200 (`200-prompt-docs`, `SPL-7227`)

Spec 200 (`csi-spl-doc/specs/200-prompt-docs/spec.md`, Draft v0.1, 2026-12-04) was drafted before Spec 187 (`S1`–`S8`) landed on `origin/master` and has not started building (`git grep -c "prompt_doc\|promptdoc\|PromptSourceField" origin/master -- csi-spl-api csi-spl-wui csi-spl-rdb` -> 0).

To prevent duplicate code or conflicting migrations, **Spec 200 and Spec 204 share one implementation foundation**:
- **Shared Go package:** `api/internal/promptdoc` (`QL-1` == Spec 200 `PD-1`).
- **Shared Hub route & resolver:** `GET /v1/workspace/doctree/{doc}/prompt` + `s.readPromptDoc` (`QL-2` == Spec 200 `PD-3` reader half).
- **Shared WUI component:** `wui/src/components/PromptSourceField.vue` + `wui/src/utils/prompt-doc.mjs` (`QL-3` == Spec 200 `PD-5` component half).
- **What Spec 204 adds beyond Spec 200:** full audit of all 37 template `<textarea>`s on current `origin/master`, live integration with already-landed Spec 187 (`ScheduledTasksAction.vue` + `tasks_routes.go` + `operator_tasks.go` + `scheduled_task_agent.go`), `content_sha` provenance (`W4`), write-authority (`W1`) & audience (`W3`) security controls, `t1` instance-task fencing + pre-fanout fail-streak pause (`W2`), loop auto-pause & DM notice (`W6`), `59 KiB` byte budget (`N5`), `"Linked to <Title> · rev <N> (<sha12>)"` UI contract, 0 B first-screen guarantee, `SPL-7642` coexistence, and optional Multicast (`QL-6`) and AI-action override (`QL-7`) rows.
- **What stays in Spec 200 (separate follow-up rows if approved):** raising `TopicLoopPromptMax` / `TaskPromptMax` to `20,000` chars (tightening its byte guard to `59 KiB` per §2.4), `spool doctree prompt` CLI + `do_spl_orch_prompt_tick` (`PD-4`), and seeding the `/prompts` namespace (`PD-8`).

---

## 7. Build Rows (Small, Disjoint Lanes)

Every row is sized for one lane, has strictly disjoint file ownership within each parallel batch, and includes its test column (unit, e2e at `390x844` and desktop `1280x800`, Postgres for the hub, 0 B on the first screen) and red control (`developer-guide.md` §2.12.1). **i18n ownership (`N7`):** `QL-3` adds the full shared `prompt_doc.*` key set (badge, errors, mode toggle, row warning pill, write-access warning, multicast toggle label) across all 19 locales with `do_spl_lang_review_gct`; any later WUI row (`QL-4b`, `QL-5b`, `QL-6`, `QL-7`) that introduces any surface-specific key outside `prompt_doc.*` also owns its `wui/i18n/locales/*.json` edits and runs `do_spl_lang_review_gct`.

| Row | Batch | Depends on | Kind | Scope & exclusive files | Tests & red control |
|---|---|---|---|---|---|
| **QL-1: Pure link parser & prompt extractor** | 1 | — | `simple_coding` | `api/internal/promptdoc/{promptdoc.go,promptdoc_test.go}`: parse all 7 Qto URL/UUID forms (§2.2, incl. accepted-for-later namespace URLs), reject short IDs / non-Qto URLs / `fs=repo` / bad schemes, extract single code block from single `## Prompt` section (`OQ1=A`), compute `content_sha` (`sha256[:12]`, `W4`), enforce char & `59 KiB` UTF-8 byte caps (`N5`). | **Unit (`go test -race ./internal/promptdoc/...`)**: all 7 valid link forms, anchor stripping, locale prefix, namespace path, refusal matrix (bad link, empty, `>59 KiB` UTF-8, 0/2+ `Prompt` headings, 0/2+ code blocks, unclosed fence per `OQ1=A`), `content_sha` changes on any 1-byte body edit. **Red control:** remove short-ID refusal or `59 KiB` byte cap -> invalid input passes and test fails. |
| **QL-2: Hub `GET /v1/workspace/doctree/{doc}/prompt` + `readPromptDoc` + OpenAPI** | 2 | QL-1 | `complex_coding` | `api/internal/hub/{prompt_doc.go,prompt_doc_test.go,wsdoc_tree.go,openapi.json}`: shared `readPromptDoc(ctx, tenant, authorID, docID, maxChars, maxBytes)` returning `rev`, `item_id`, `item_rev`, `content_sha` (`W4`); no `WithHuman` on exec; `403 prompt_doc_restricted` disambiguation for human owner on preview; write-authority check hook (`W1`/`OQ4=A`); explicit `NS-2` / `workspace_doc_acl` hook comment (`W5`); route registration; canonical `jq -S` OpenAPI. | **Hub unit + real Postgres (`PRE_PUSH_TIER=full`, `go test -race ./internal/hub/...`)**: authz matrix (member w/ `docs.read`, agent token, missing `docs.read` 403, demo visitor own unlocked doc 200 / foreign doc 404, cross-tenant UUID 404 incl. cluster-shared doc, locked doc 403 to owner / 404 to other member & agent, >20k items 413, empty 422, moved/renamed doc resolves with new title; **text-only edit via `DocItemUpdateField` keeps `workspace_doc.rev` unchanged while `item_rev` and `content_sha` change** (`W4`)). **Red control:** attach `WithHuman` unconditionally -> locked-doc agent test leaks and fails; drop `d.tenant_id = $4` -> cluster-shared foreign doc reads and fails; omit `content_sha` update -> text-edit provenance test fails. |
| **QL-3: Shared WUI `PromptSourceField.vue` + `utils/prompt-doc.mjs` + all shared `prompt_doc.*` i18n** | 2 (parallel w/ QL-2) | — | `simple_coding` + `do_spl_lang_review_gct` | `wui/src/utils/{prompt-doc.mjs,prompt-doc.d.ts,spool-client-lazy.mjs,spool-client-mock.mjs,i18n-first-screen.mjs}`; `wui/src/components/PromptSourceField.vue`; `wui/i18n/locales/*.json` (19 locales: all `prompt_doc.*` keys incl. row warning pills & `NS-2` write-ACL gate notice, `N7`); `wui/tests/unit/prompt-doc.test.mjs`. | **WUI unit (`pnpm run typecheck`, `pnpm run test:unit`)**: link parser parity with Go, mode toggle, `"Linked to <Title> · rev <N> (<sha12>)"` badge + link + `<details>` preview + error alert, mock endpoint, `i18n-parity`, `i18n-untranslated`, `i18n-no-raw-text`, `cleancode`, `do_spl_lang_review_gct`. **0 B first screen:** `measure-wui-perf.mjs` / core catalogue test proves `0 B` delta on `ci_home_gzip_kb`. **Red control:** remove `PromptSourceField.vue` from `ON_DEMAND_COMPONENTS` -> first-screen catalogue check fails; raw string -> `i18n-no-raw-text` fails. |
| **QL-4a: Field 1 (Hub + RDB) — Topic & channel loops** | 3 | QL-2, separate `EmbedVisitorMessages` `loop_id IS NULL` master bugfix lane | `complex_coding` | `rdb/<NNNN>_loops_prompt_doc_id.sql` (via `do_rdb_migration_next`: `prompt_doc_id`, `prompt_doc_fail_streak`, `last_skip_reason`, XOR CHECK); `api/internal/store/{topic_loop.go,topic_loop_postgres.go,topic_loop_memory.go,topic_loop_test.go,channel_loop.go,channel_loop_postgres.go,channel_loop_memory.go,channel_loop_test.go}`; `api/internal/hub/{topic_loop.go,topic_loop_fire.go,topic_loop_test.go,topic_loop_fire_test.go,openapi.json}` (adds `postHubDM` in `topic_loop_fire.go`, `N9`). | **Postgres + Memory store + Hub (`PRE_PUSH_TIER=full`)**: RDB XOR CHECK (no FK cascade on doc delete); save validates link, `docs.read`, write-authority (`W1`/`W7`/`OQ4=A`: Wave 1 allows only `topic_archive_policy == 'everyone'` loops and refuses `admin_only`/`starter` with `403 prompt_doc_writers_too_wide`), and refuses embed/cluster-shared channels (`W3`); channel-move test (`N6`: moved loop with unmoved doc skips with `prompt_doc_not_found`); `GET` returns live title/rev/`item_rev`/`content_sha`/error/`last_skip_reason`; `loopSend` reads live text at fire time, cites `doc:<id>@r<rev>/<sha12>` (`W4`), stays `<= msg.MaxBodyBytes` with `59 KiB` prompt + 600-rune 4-byte quote (`N5`), skips broken/locked/lost-perm/shared-channel doc **before** `CountTopicLoopFire` (0 cap burned), increments `prompt_doc_fail_streak`, auto-pauses at 5 + sends 1 idempotent `HUB-0` DM to `SetBy` via `postHubDM` (`W6`/`N9`); demo `403 demo_read_only`. **Red control:** skip `readPromptDoc` before `CountTopicLoopFire` -> cap-burn test fails; drop auto-pause / `postHubDM` at 5 -> silent-skip test fails; drop embed/cluster-shared refusal -> W3 test fails; allow `admin_only` policy loop in Wave 1 -> OQ4=A test fails. |
| **QL-5a: Field 2 (Hub + Store) — Workspace & instance scheduled tasks (Wave 1 refusal + post-`NS-2` fences)** | 3 (parallel w/ QL-4a; rebase OpenAPI) | QL-2 | `complex_coding` | `api/internal/store/{scheduled_task.go,scheduled_task_test.go}`; `api/internal/hub/{scheduled_tasks.go,scheduled_task_run.go,tasks_routes.go,operator_tasks.go,scheduled_task_agent.go,ws.go,tasks_routes_test.go,operator_tasks_test.go,scheduled_task_agent_test.go,openapi.json}`; `csi-spl-doc/specs/182-topic-loop-prompt/spec.md` (`N11`: update `ws.go:1151` comment + Spec 182 §5.2 so `messages.loop_id` documents both loop IDs and doc-linked task run IDs). | **Postgres + Memory store + Hub (`PRE_PUSH_TIER=full`)**: `TaskActionSpec` XOR + exact `TaskRunErrors` tokens (`N4`); **Wave 1 write-authority gate (`W7`/`OQ4=A`/`N12`):** BOTH `POST/PUT /v1/operator/tasks` AND `POST/PUT /v1/tasks` refuse non-empty `prompt_doc` with `403 prompt_doc_writers_too_wide` until Spec 137 `NS-2` write ACLs land in Go; **`#scheduled-runs` provenance-only / `InternalAccountant` isolation (`W9`):** store-seeded doc-linked task test verifies `taskAgentStore` stores the agent prompt with `withLoopID(ctx, r.RunID)` (delivered to agent box only, skipped by `wui.go:1058`) and posts a `HUB-0` summary in `#scheduled-runs` carrying only `doc:<id>@r<rev>/<sha12>` — `InternalAccountant` (`TopicsRead`, no `DocsRead`, `rbac.go:310`) reading `#scheduled-runs` sees `doc:<id>@r<rev>/<sha12>` and zero bytes of doc text while the agent receives the full prompt; **post-`NS-2` workspace & instance runner fences (`W2`/`W8`):** store-seeded tests verify single-tenant resolution, single pre-fanout `t1` read, `DemoWorkspace` exclusion (`demo_excluded`), and failed `t1` read recording one run row under `tenant_id = s.instanceAdminWorkspace()` (`level = 'instance'`, honoring `rdb/0331` FK/NOT NULL) + incrementing instance `fail_streak` + pausing `failing` at 5 ticks; pause/delete succeeds on broken link. **Red control:** allow `prompt_doc` on `POST /v1/operator/tasks` or `POST /v1/tasks` in Wave 1 -> W7/OQ4=A tests fail; drop `withLoopID(ctx, r.RunID)` in `taskAgentStore` -> `InternalAccountant` leaks doc text and W9 test fails; pass `tenant_id = ""` on instance failed run -> Postgres FK/NOT NULL fails; drop `DemoWorkspace` fence -> demo leak test fails. |
| **QL-4b: Field 1 (WUI) — `TopicLoopsDialog.vue` + E2E** | 4 | QL-3, QL-4a | `simple_coding` | `wui/src/utils/{topic-loops.mjs,topic-loops.d.ts}`; `wui/src/components/TopicLoopsDialog.vue`; `wui/tests/unit/topic-loops.test.mjs`; `wui/tests/e2e/topic-loops-qto-link.test.mjs` *(uses `prompt_doc.*` keys from QL-3; if any extra key is added, also updates 19 locales + `do_spl_lang_review_gct`, `N7`)*. | **WUI unit + E2E (`pnpm run test:unit`, `BASE_URL=... pnpm run test:e2e`) at `390x844` (phone, 0 horizontal overflow, >=44px tap targets) AND `1280x800` (desktop)**: on `topic_archive_policy == 'everyone'`, create loop with Qto link -> badge `"Linked to <Title> · rev <N> (<sha12>)"`, preview, save, list row shows badge; on `admin_only`/`starter` policy, shows `NS-2` write-ACL gate notice / refuses save (`OQ4=A`); paste missing/locked/empty/audience-refused link -> error shown, Save blocked; edit switches cleanly between text and Qto link; broken or auto-paused doc shows warning pill + `last_skip_reason` on list row and still allows Pause/Delete; **0 B** delta on `ci_home_gzip_kb`. **Red control:** drop `prompt_doc_error`/`last_skip_reason` render on list row -> broken-doc e2e fails. |
| **QL-5b: Field 2 (WUI) — `ScheduledTasksAction.vue` & `ScheduledTasksManager.vue` + E2E (Wave 1 gate)** | 4 (parallel w/ QL-4b) | QL-3, QL-5a | `simple_coding` | `wui/src/utils/{scheduled-tasks.mjs,scheduled-tasks.d.ts}`; `wui/src/components/{ScheduledTasksAction.vue,ScheduledTasksManager.vue}`; `wui/tests/unit/scheduled-tasks.test.mjs`; `wui/tests/e2e/scheduled-tasks-qto-link.test.mjs` *(uses `prompt_doc.*` keys from QL-3; any extra key -> 19 locales + `do_spl_lang_review_gct`, `N7`)*. | **WUI unit + E2E at `390x844` AND `1280x800`**: mounts `PromptSourceField.vue` in `ScheduledTasksAction.vue` (ready for post-`NS-2` unlock) and badge display in `ScheduledTasksManager.vue`, keeping Qto doc link mode disabled in Wave 1 with the localized `NS-2` write-ACL gate notice for BOTH workspace tasks (`ScheduledTasksManager` / `ScheduledTasksDialog`) and instance tasks (`ScheduledTasksInstance`) per `OQ4=A` (`W7`/`N12`), while verifying typed prompt create/edit remains green; **0 B** delta on `ci_home_gzip_kb`. **Red control:** enable link mode in Wave 1 and submit -> hub returns `403 prompt_doc_writers_too_wide` and gate e2e fails. |
| **QL-6 *(Wave 1, decided `OQ2=A`)*: Field 3 — Multicast dialog Qto link mode** | 4 (parallel w/ QL-4b, QL-5b) | QL-2, QL-3 | `simple_coding` | `wui/src/components/MulticastDialog.vue`; `wui/src/composables/useMulticastSend.ts`; `wui/tests/e2e/multicast-qto-link.test.mjs` *(uses `prompt_doc.*` keys from QL-3; any extra key -> 19 locales + `do_spl_lang_review_gct`, `N7`)*. | **WUI unit + E2E at `390x844` AND `1280x800`**: toggle Qto doc link in `MulticastDialog`, preview `"Linked to <Title> · rev <N> (<sha12>)"`, resolve fresh at send time, post resolved text citing `doc:<id>@r<rev>/<sha12>` to all targets; broken/empty doc or embed/cluster-shared target (`W3`) refuses whole multicast (`Q9 ALL`) and keeps selection; **0 B** delta on `ci_home_gzip_kb`. **Red control:** skip fresh read at send -> editing doc between paste and Send posts stale text and fails. |
| **QL-7 *(Wave 2, decided `OQ3=A`)*: Field 4 — Per-workspace AI-action prompt link overrides** | 5 (Wave 2) | **SPL-7642 landed (`N2`)**, QL-2, QL-3 | `complex_coding` + `do_spl_lang_review_gct` | `api/internal/store/ai_action_prompts.go` (`RegisterTenantSetting`); `api/internal/hub/{wsdoc_status_prompt.go,tenant_settings.go}`; `wui/src/pages/tenant-settings/general.vue` (or lazy sub-panel); `wui/i18n/locales/*.json` (19 locales, `N7`); `wui/tests/e2e/ai-action-prompt-override.test.mjs`. | **Postgres + Hub + WUI unit + E2E at `390x844` AND `1280x800` + 0 B first screen**: setting `ai.action.status.prompt_doc_id` overrides `SPL-7642` with own-workspace linked doc; clearing it restores `SPL-7642`'s 3-tier fallback; demo visitor cannot edit (`403`); foreign doc refused (`404`); `do_spl_lang_review_gct`. **Red control:** bypass override check -> custom linked doc ignored and test fails. |
| **QL-8: Help docs & spec status** | 6 | QL-4b, QL-5b, QL-6 | `specs_and_docs` | `csi-spl-doc/doc/help/docs.md` (and `wui/src/public/help-md/docs.md` via `sync-help.mjs`); `csi-spl-doc/specs/204-qto-link-long-prompts/spec.md` (mark built rows). | `do_check_dist_hygiene`, `do_check_fleet_rules_drift`, `wui/tests/unit/help-sync.test.mjs`. |

*Note on Spec 182 channel loops (`C2a`/`C2b`/`C3`):* because `QL-4a` adds `prompt_doc_id`, `prompt_doc_fail_streak`, and `last_skip_reason` to `channel_loops` at the same time as `topic_loops`, the future channel-loop hub/WUI lanes inherit Qto doc link support with zero extra migration.

---

## 8. Owner Decisions (Resolved 2026-12-10, HUM-10, `csitea` topic `d18d350b`, msg `4b554454-6ea2-4ce7-a5a1-4b654848cde4`)

All four open questions were decided by the owner before build placement:

1. **OQ1 — Extraction rule: DECIDED `A` (`## Prompt` code block only).**
   - Require Spec 200's convention (matching owner poll `1314ae37` in `t1` `e42442ee`): the linked doc must contain one non-root `## Prompt` heading with one code block; prose/notes outside it are never sent to agents. Whole-doc fallback (`B`) is rejected.
2. **OQ2 — Ephemeral Multicast dialog (`QL-6`): DECIDED `A` (Wave 1).**
   - Include `QL-6` in Wave 1: add a Qto doc link toggle to `MulticastDialog.vue`, reading the doc live at Send time and refusing embed/cluster-shared targets per §2.6.3.
3. **OQ3 — Coexistence with pending `SPL-7642`: DECIDED `A` (keep fixed-title fallback; `QL-7` in Wave 2).**
   - Keep `SPL-7642`'s 3-tier fixed-title lookup as the zero-config default and defer optional per-workspace Tenant Settings link overrides (`QL-7`) to Wave 2.
4. **OQ4 — Doc write-authority escalation (`W1`/`W7`/`N12`): DECIDED `A` (strict write-authority matching).**
   - Wave 1 **refuses** `prompt_doc` (`403 prompt_doc_writers_too_wide`) on every setting whose editors are narrower than workspace `docs.write` until Spec 137 `NS-2` / `workspace_doc_acl` write ACLs land in Go.
   - **Plain Wave 1 consequence (`N12`):** because every workspace scheduled task is either admin-gated or owner-only (and every instance scheduled task is `t1` admin-only), **no workspace or instance scheduled task accepts a Qto doc link in Wave 1** (`QL-5a`/`QL-5b` ship the Wave 1 `403 prompt_doc_writers_too_wide` refusal + tested post-`NS-2` runtime fences). Wave 1 live Qto doc links are enabled for **discussion loops on workspaces with `topic_archive_policy == 'everyone'`** (`QL-4a`/`QL-4b`) and **ephemeral Multicast sends** (`QL-6`).

---

<!-- version: 0.4.0 · updated: 2026-12-10 · last-edit: 2026-12-10T10:43:00Z -->
