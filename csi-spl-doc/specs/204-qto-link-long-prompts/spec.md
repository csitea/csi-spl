# Spec 204: Qto Document Links as Input for Long-Prompt Settings in the WUI

Status: **Draft v0.1** (2026-12-10). Lane `a-510` (`agy`, `specs_and_docs`). Docs only: this spec builds nothing (`../README.md` §2.4).
Epic: **SPL-2403**. Issue: **SPL-7651**. Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:d18d350b-b86c-4272-95c7-20d294a41b0e` (`csitea` workspace).
Parent spec: [113 workspace docs (Qto)](../113-workspace-docs-qto/spec.md).
Builds on & reconciles with: [182 topic loop prompt](../182-topic-loop-prompt/spec.md), [186 multicast prompt](../186-multicast-prompt/spec.md), [187 scheduled tasks and activities](../187-scheduled-tasks-activities/spec.md), [138 Qto section links](../138-qto-section-links/spec.md), [200 prompt docs](../200-prompt-docs/spec.md) (Draft v0.1, `SPL-7227`, unbuilt), and [202 Qto docs multilang](../202-qto-docs-multilang/spec.md).

**Why this is a new spec folder (`204-qto-link-long-prompts`) instead of a new section in `113-workspace-docs-qto/spec.md`:**
1. **Collision avoidance with `SPL-7642`:** `csi-spl-doc/specs/113-workspace-docs-qto/spec.md` is actively edited by live lane `a-443` (`SPL-7642`, branch `wip/a-443-spl7642`, adding section 16; `lane-map.sh --check` exits 3). This lane must not touch `SPL-7642`'s files.
2. **Scope boundary:** Spec 113 owns Qto document tree storage, hierarchy invariants, and the doc/grid views. Cross-cutting capabilities built on Qto docs live in their own numbered specs referencing 113 as parent spec (following `138-qto-section-links`, `190-qto-doc-media`, `200-prompt-docs`, and `202-qto-docs-multilang`).
3. **Cross-feature span:** This design spans four feature specs (`113`, `182`, `186`, `187`) plus reconciles with unbuilt `200-prompt-docs`. Numbering check on `origin/master` `355a035565`: the highest spec on master is `202-qto-docs-multilang` (`git ls-tree --name-only origin/master csi-spl-doc/specs/ | tail -n 3`), and `203-workspace-full-delete` is taken in a sibling worktree, so `204-qto-link-long-prompts` is the next free number.

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `wui/` = `csi-spl-wui/`. Every file path, line number, and `git grep` count was verified on `origin/master` `355a035565` (and `SPL-7642` references were inspected read-only on `origin/wip/a-443-spl7642` `13c0320363`).

---

## 0. The Owner's Words (HUM-10, `csitea` topic `d18d350b`, 2026-12-10 08:40Z)

Msg `35cd15cc-08cb-4e54-b335-1aa28fa097a1`, verbatim:

> "yes, have you asked for a lane to identify the problem and fix it , the specs is that any qto doc link could feed as an input to an wui input of most of the settings in the spool-hub which require longer prompt"

Read as: instead of hard-coding a fixed document title per feature (as "Check report status" did in `SPL-7082` / `SPL-7642`), every WUI setting that accepts a multi-line prompt should accept **either typed text or a Qto document link**, reading the document's live content at **use time** under strict tenant isolation.

---

## 1. Complete Inventory of Long-Prompt WUI Settings (`origin/master` `355a035565`)

Measured via `git grep -n "<textarea" origin/master -- csi-spl-wui/src/` (35 `<textarea>` elements in templates + 3 comment mentions = 38 hits), `git grep -n "RegisterTenantSetting" origin/master -- csi-spl-api/src/` (15 registered tenant setting keys, 0 prompt keys), and full inspection of `wui/src/pages/tenant-settings/`, `wui/src/components/settings/`, `wui/src/components/ChannelPropertiesDialog.vue`, `wui/src/pages/monitoring/agents/[id].vue`, and `wui/src/utils/msg-ai-actions.mjs`.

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
| **5** | **Multicast prompt** (spec 186) | `wui/src/components/MulticastDialog.vue:42` -> `MessageComposer.vue:162` | **Not persisted as a setting.** Browser `localStorage` draft only (`MULTICAST_DRAFT_PLACE = 'mc:multicast'`, `MulticastDialog.vue:60`); sent as one-off WebSocket `send` frames with `messages.mc_id` (`rdb/0321_messages_mc_id.sql:21`) | Any signed-in member with `notes.send` (+ `agents.command` when dispatching to agents) on all selected channel topics | Ephemeral send dialog, not a saved setting. **Optional row `QL-6`** adds a "Use Qto doc link" toggle to `MulticastDialog.vue` that resolves via the same hub endpoint at send time (see §8 OQ2). *(Spec 186 M10 multicast loops are `topic_loops` rows with `targets jsonb`, not yet landed, and inherit row #1.)* |
| **6** | **Message AI actions** (spec 186 §7.1.8, `SPL-7642`) | **No settings input.** Hard-coded in `wui/src/utils/msg-ai-actions.mjs:33-41`: `ai-status` (`:37`, `promptDoc: true`), plus `ai-debate` (`:34`), `ai-spec` (`:35`), `ai-implement` (`:36`), `ai-risks` (`:39`) | `ai-status`: fixed title `STATUS_PROMPT_DOC_TITLE` (`msg-ai-actions.mjs:48`, `wui/src/utils/ai-prompt-doc.ts:43-58`; `SPL-7642` adds `GET /v1/workspace/doctree/status-prompt` with 3-tier fallback). The other 4 are hard-coded one-line English constants | Anyone who may post in the topic may run them; nobody can edit their prompts in Settings today | See **§5** for how `SPL-7642` stays as the zero-config default, and **optional row `QL-7`** (OQ3) for per-workspace Qto-link overrides in Tenant Settings via `RegisterTenantSetting`. |
| **7** | **Workspace / agent instructions** | **None exists.** Verified: `git grep -niE "system_prompt\|agent_instruction\|workspace_instruction\|custom_prompt\|default_prompt" origin/master -- csi-spl-api/src/ csi-spl-wui/src/ csi-spl-rdb/` -> `0` hits | `pages/tenant-settings/agents.vue` configures fallback responder IDs only (`tenants.responders`); `pages/monitoring/agents/[id].vue` is read-only; all 15 `RegisterTenantSetting` keys are booleans, numbers, time zones, or takeover orders | N/A | Documented absence: no workspace or agent instruction textarea exists today. Any future workspace/agent instruction setting MUST mount `PromptSourceField.vue` and call `readPromptDoc` from day one. |

### 1.3 Exhaustive audit of every other `<textarea>` in `csi-spl-wui/src/` (classified & excluded)

Every remaining `<textarea>` on `origin/master` `355a035565` was inspected and excluded for concrete reasons:

- **Other settings / admin / dialog textareas (11 occurrences across 10 files — NOT agent prompts):**
  1. `wui/src/components/InterestsSetting.vue:10` — Settings -> Profile: **Interests** (`humans.interests`, `rdb/0086`, max 1,000 chars, `PUT /api/v1/auth/preferences`, own signed-in human). Profile bio displayed on People cards, not a prompt.
  2. `wui/src/components/MarketingPostEditor.vue:21` — Tenant Settings -> Posts: **Marketing post body** (`marketing_drafts.body`, `rdb/0274:35`, max 3,000 chars, `POST/PATCH /v1/marketing/drafts`, admin/biz_owner). Social-media post copy published to LinkedIn/Facebook/Instagram/X, not an agent prompt.
  3. `wui/src/components/ChannelSidebar.vue:453` — Create channel dialog: **Channel description** (`channels.description`, `rdb/0027:6`, max 500 chars, `POST /v1/channels`). Short channel metadata, not a prompt.
  4. `wui/src/components/ScheduledTasksEditor.vue:39` — Scheduled task: **Scope query** (`scheduled_tasks.scope_query`, `rdb/0331`, max 512 chars). Search-grammar filter expression (`from:HUM-3 status:wip`), not a prompt.
  5. `wui/src/components/TopicSelectPatterns.vue:11` — Select by title: **Regex patterns** (ephemeral WS `topic_select` frame). RE2 regex list, not a prompt.
  6. `wui/src/components/reporting/finance/FinanceSettings.vue:32` — Reporting -> Finance: **Vendor exclusions** (`vendor_exclusions text[]`, `rdb/0255:63`, `PUT /v1/netvisor/settings`). Newline-separated vendor names, not a prompt.
  7. `wui/src/pages/embed/index.vue:40, 67` — Embed admin: **Allowed origins** (`embed_customers.allowed_origins text[]`, `rdb/0169:72`, `POST/PATCH /v1/tenant/embeds`). CSP `frame-ancestors` origin list, not a prompt.
  8. `wui/src/components/KeysSetting.vue:56` — Settings -> Keys: **Public key upload** (`POST /v1/keys`). Cryptographic public key material, not a prompt.
  9. `wui/src/components/BoxLockPane.vue:68` — Monitoring -> Boxes: **Box lock create payload** (`POST /v1/boxes/{box}/lock`). Signed JSON from `spool lock create`, not a prompt.
  10. `wui/src/components/OperatorPane.vue:76` — Operator console: read-only root public key display.
  11. `wui/src/pages/reporting/sql.vue:13` — Reporting -> SQL: ad-hoc read-only SQL query editor (`POST /v1/reporting/sql`, not persisted).
- **Non-settings content editors (21 occurrences across 15 files — excluded):** `MessageComposer.vue:162` (chat composer), `MessageCard.vue:395` (message edit), `IssueDescription.vue:19` & `pages/issues.vue:1021` (issue description/comment), `NoteBodyEditor.vue:36` (personal note), `DocsWorkspaceDoc.vue:44` / `RepoDocEditor.vue:13` / `RepoDocConflict.vue:18,22` / `WorkspaceDocNewDialog.vue:28` / `WorkspaceDocView.vue:127,184,254` / `WorkspaceGridView.vue:105,127` (document editors themselves), `CalendarEventDialog.vue:198` / `CalendarPhoneSheet.vue:291` / `CalendarHoursDay.vue:175` / `CalendarHoursTeam.vue:45` (calendar/hours notes), `expenses/CostEntriesCard.vue:53` / `monitoring/token-burn/PaidItemForm.vue:50` (expense notes), `checkout/private-workspace.vue:47` (billing address), `people/contact/[id].vue:30` (contact notes).

**Inventory count summary:**
- **3 active persisted long-prompt WUI setting surfaces** (across **2** live WUI components: `TopicLoopsDialog.vue:32-40` and `ScheduledTasksAction.vue:47` serving both workspace and instance tasks) + **1** planned sibling (`channel_loops`, store landed, WUI pending).
- **2** related non-setting prompt surfaces (`MulticastDialog.vue:42` one-off compose; `msg-ai-actions.mjs:33-41` hard-coded/fixed-title AI actions) + **0** workspace/agent instruction fields.
- **32** non-prompt `<textarea>` occurrences audited and excluded (`11` settings/admin/dialog + `21` content editors).

---

## 2. Design: Qto Doc Links as Input for Long-Prompt Settings

### 2.1 Core contract: Text XOR Qto doc link, read at USE time

Every long-prompt setting field accepts **either** inline prompt text **or** a Qto document link — strictly mutually exclusive (`XOR`):

- **Inline text mode:** stores `prompt` (non-empty) and `prompt_doc_id = NULL` / `""`.
- **Qto doc link mode:** stores `prompt_doc_id` (canonical lowercase 36-char RFC 4122 UUID) and `prompt = ""`.
- **Never copied at save:** the setting row stores **only** `prompt_doc_id`, never a snapshot or cached copy of the document's text. Every execution (loop fire, scheduled task run, multicast send) resolves the document fresh from PostgreSQL at **use time**. Editing the Qto doc changes the next execution immediately with no re-save and no deploy.
- **Save-time validation:** on `POST` or `PUT` when `prompt_doc` is supplied or changed, the hub parses the link, verifies `rbac.DocsRead`, and resolves the doc via the shared reader (§2.4) **before writing**. Any refusal (§2.5) rejects the save with its exact error token and message so broken links are caught immediately.
- **Pause / delete bypasses validation:** pausing (`state = "paused"`) or deleting a loop or scheduled task **never** re-validates `prompt_doc`, so a user can always pause or delete a setting whose linked doc was later deleted, locked, or emptied.
- **Both supplied -> refused:** sending both non-empty `prompt` and non-empty `prompt_doc` in one request returns `400` (`bad_loop` / `bad_task`).

### 2.2 Accepted Qto doc link forms (`api/internal/promptdoc`)

One pure Go helper `promptdoc.ParseLink(raw string) (docID string, err error)` and its matching pure JS helper `wui/src/utils/prompt-doc.mjs` `parsePromptDocLink(raw)` accept every URL form produced by Qto's "Copy link" (`wui/src/components/workspace-docs/-doc-anchor.ts:39-40`), Spec 202 locale prefixes (`/<lang>/workspace/docs`), and Spec 137 namespaces (`/workspace/docs/<ns>`):

| Form | Example | Extracted `docID` |
|---|---|---|
| Full Qto Copy Link | `https://<host>/workspace/docs?doc=<uuid>&view=doc` | `<uuid>` (lowercase) |
| Grid view or reordered query params | `https://<host>/workspace/docs?view=grid&doc=<uuid>` | `<uuid>` |
| Section-anchored Copy Link (spec 138) | `https://<host>/workspace/docs?doc=<uuid>&view=doc#ws-doc-<item>` | `<uuid>` (anchor stripped) |
| Locale-prefixed link (spec 202) | `https://<host>/fi/workspace/docs?doc=<uuid>&view=doc` | `<uuid>` |
| Namespaced link (spec 137 `namespaces.md`) | `https://<host>/workspace/docs/prompts?doc=<uuid>` or `/en/workspace/docs/prompts/ops?doc=<uuid>` | `<uuid>` |
| Relative path | `/workspace/docs?doc=<uuid>` or `/workspace/docs/prompts?doc=<uuid>` | `<uuid>` |
| Bare full UUID | `be6e6b23-420f-4866-b83a-8f3b9d6743c5` | `<uuid>` |

**Normalization & security rules:**
- `docID` is lower-cased and checked against RFC 4122 36-char UUID format.
- Query parameters other than `doc` (`view`, `in`, `q`, etc.) and fragment anchors (`#ws-doc-...`, `#...~<8hex>`) are ignored so copying a link from any heading in a doc always links the document cleanly.
- **No SSRF / no hostname trust:** the hub **never** fetches the URL over HTTP and **never** reads the URL's scheme or hostname to determine the workspace. Tenant identity comes exclusively from the authenticated caller session or the stored setting row's `tenant_id`.
- **Refused (`400 prompt_doc_invalid_link`):** blank input, 8-hex short IDs, non-UUID `doc=` values, non-`/workspace/docs` paths (e.g. `/t/<uuid>`, `/m/<uuid>`, `/issues`), repo-doc links (`/workspace/docs/repo?...` or `?fs=repo` — cross-workspace `system` tenant, refused under §2.6 unless the owner opts in via OQ4 of Spec 200), `javascript:` / `data:` schemes, or multi-line prose containing a URL.

### 2.3 Which revision? **Always latest at use time (no rev pinning)**

**Decision:** linked settings always read the **latest** version of the document at use time. Revision pinning is **not** supported.

**Empirical proof from `origin/master` (`355a035565`):**
1. **The DB does not store historical text snapshots:** `DocItemUpdateField` (`api/internal/store/workspace_docs_ops.go:259-280`) updates `title`, `body`, or `attrs` in place, bumping only `workspace_doc_item.rev`. It does **not** bump `workspace_doc.rev` and does **not** write old text snapshots to `workspace_doc_rev_log` (spec 113 §3.3 & §5). Reading an arbitrary historical `rev` is impossible without a new full-snapshot versioning table.
2. **Matches the owner's workflow:** the purpose of linking a Qto doc is single-source-of-truth prompt editing — updating the doc immediately updates every loop and task that links it.
3. **Provenance is recorded per run:** every execution records `doc:<uuid>@rev<docRev>` (or `doc:<uuid> (rev <N>)`) in the fired prompt header and run metadata so operators can always trace which version ran.
4. **Live rev shown in UI:** the WUI displays the live current `rev` (`Linked to <Title> · rev <N>`) returned by the hub when the dialog/editor loads or previews the link.

### 2.4 Shared hub resolver (`readPromptDoc`) and HTTP route (`GET /v1/workspace/doctree/{doc}/prompt`)

One Go package (`api/internal/promptdoc`) and one hub method (`s.readPromptDoc`) serve **every** consumer (WUI preview, topic loops, channel loops, workspace scheduled tasks, instance scheduled tasks, multicast, and Spec 200's CLI `spool doctree prompt` if built):

```go
type PromptDocResult struct {
    DocID  string // lowercase RFC 4122 uuid
    Title  string // workspace_doc.title
    Rev    int64  // workspace_doc.rev at read time
    Text   string // extracted prompt text
    Chars  int    // utf8.RuneCountInString(Text)
    Bytes  int    // len(Text)
}

func (s *Server) readPromptDoc(ctx context.Context, tenant, docID string, maxChars, maxBytes int) (PromptDocResult, error)
```

**Extraction rule (reconciling with Spec 200 — see §8 OQ1):**
- **Default (honouring Spec 200 / owner poll `1314ae37` Answer A):** extract the **single code block** inside the **single non-root `Prompt` section** (`strings.EqualFold(strings.TrimSpace(it.Title), "Prompt")`, either one CommonMark fenced code block in `it.Body` or one Qto `attrs.src` code block; prose outside `Prompt`, preamble, sibling sections, and child sections under `Prompt` are ignored).
- **Alternative (OQ1-B for owner confirmation):** if a `Prompt` section exists, extract its single code block (refusing 0 or 2+ blocks); if **no** `Prompt` section exists, render the whole doc via `renderPromptDocMarkdown` (matching `SPL-7642` / `branchToMarkdown`), refusing empty docs.
- Note: switching between OQ1-A and OQ1-B changes **only** one pure function in `api/internal/promptdoc`; every route, table, RLS check, WUI component, and build row below is identical under both.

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
| Doc deleted, never existed, or belongs to another workspace | `prompt_doc_not_found` | `404` | Save refused; inline error ("Document not found in this workspace") | **No FK CASCADE** (deleting a doc never deletes loops/tasks). **Loop:** skip before `CountTopicLoopFire` (0 cap burned), log `prompt_doc_not_found`, dialog row shows warning badge. **Task:** run ends `failed` (`prompt_doc_not_found`, increments `fail_streak`, pauses `failing` at 5). **Multicast:** send refused whole (Q9 ALL), error banner shown. |
| Doc emptied (blank content / empty `Prompt` block / only blank starter headings) | `prompt_empty` | `422` | Save refused; inline error ("Prompt document has no text") | Same as above — never sends an empty prompt to an agent. |
| Doc moved to another folder or renamed **within the same workspace** | *(none — succeeds)* | `200` | Succeeds; shows new title and current rev | **Zero breakage:** links store immutable `workspace_doc.id` (UUID), never a path or title. |
| Doc moved to **another workspace** (or channel moved to another workspace without the doc, `channelmove/catalogue.go`) | `prompt_doc_not_found` | `404` | Save refused | Resolves as `prompt_doc_not_found` because `DocHeadOf` enforces `d.tenant_id = callerTenant` — never reads cross-tenant. |
| Doc locked to one person (`restricted_to_human IS NOT NULL`, `rdb/0256`) | `prompt_doc_restricted` (to its own human on preview/save) / `prompt_doc_not_found` (to everyone else & at execution) | `403` / `404` | Save refused ("This document is locked to one person. Unlock it before using it as a prompt.") | If locked *after* save, execution skips/fails cleanly (`prompt_doc_not_found`), leaking nothing to agents. |
| Author/owner lost `docs.read` or left workspace | `forbidden` / `author_no_docs_read` | `403` | Save refused | Checked at fire/run time beside `loopIdle` / task owner check: loop skips (`author_no_docs_read`), task fails (`prompt_doc_forbidden`); nothing sent. |
| Namespace `readers` excludes caller/workspace (spec 137 `NS-2`) | `prompt_doc_not_found` | `404` | Save refused | Enforced inside `DocHeadOf`; fails cleanly without leaking existence. |
| Doc exceeds `DocTreeMaxItems` (`20,000` items, `wsdoc_tree.go:78`) | `prompt_doc_too_large` | `413` | Save refused | Skips/fails cleanly (`prompt_doc_too_large`). |
| Extracted text exceeds field cap (`<= 20,000` chars or `<= 60 KiB` UTF-8 bytes under `msg.MaxBodyBytes = 64 KiB`, `api/internal/msg/msg.go:42`; or current `8,000` / `4,000` if Spec 200 cap raise is not yet landed) | `prompt_too_long` | `422` | Save refused; inline error naming the limit | Skips/fails cleanly (`prompt_too_long`); never silently truncated. |
| Invalid `Prompt` structure (under OQ1-A: 0 headings -> `prompt_missing_heading`, 2+ headings -> `prompt_ambiguous_heading`, 0 blocks -> `prompt_missing_block`, 2+ blocks -> `prompt_multiple_blocks`, unclosed fence -> `prompt_unclosed_fence`) | `prompt_*` | `422` | Save refused with exact reason | Skips/fails cleanly with exact reason; never guesses. |

### 2.6 Tenant isolation

Strict single-tenant isolation is enforced by **two independent database layers** (defense in depth):
1. **PostgreSQL `ENABLE` + `FORCE ROW LEVEL SECURITY`** on `workspace_doc` and `workspace_doc_item` (`rdb/0157_workspace_docs.sql`), plus `AS RESTRICTIVE` `human_lock` (`rdb/0256`).
2. **Explicit `WHERE d.tenant_id = $4` in `DocHeadOf`** (`api/internal/store/wsdoc_hub.go:54`): even if another workspace shares a document via cluster share (specs 114/199) or if a caller pastes a `system` repo doc UUID, `DocHeadOf(ctx, callerTenant, docID)` returns `ErrDocNotFound` -> `404 prompt_doc_not_found`.
- **No cross-tenant existence oracle:** a foreign workspace's valid doc UUID returns the exact same `404 prompt_doc_not_found` as a random nonexistent UUID.
- **No cross-workspace reads on workspace settings:** a workspace setting (topic loop, channel loop, workspace scheduled task, multicast, or future workspace AI action override) can **only** read documents owned by its own `tenant_id`.
- **Instance scheduled tasks (`level = "instance"`, `tenant_id IS NULL`):** created and edited exclusively by instance admins (`s.instanceAdminWorkspace()`, default `t1`, D10). An instance task's `prompt_doc_id` references a document in `s.instanceAdminWorkspace()` (`t1`), validated on save under `t1` and read unlocked (`restricted_to_human IS NULL`, never `WithHuman`) under `t1` when the instance task runs. Customer workspaces cannot reference `t1` documents in their own settings, and an instance task never reads a customer workspace's Qto doc.
- **SPL-7642 remains the ONLY cross-workspace Qto doc read:** `OperatorStatusPromptDoc` on `GET /v1/workspace/doctree/status-prompt` (`SPL-7642`, spec 113 §16) takes no caller-supplied doc ID or title and remains the sole cross-workspace read in the hub.

### 2.7 Demo visitors (`demo_user` / `s.o.DemoWorkspace`)

- **Viewing / reading:** `demo_user` holds `rbac.DocsRead` (`api/internal/rbac/rbac.go:307`). Inside `s.o.DemoWorkspace`, a demo visitor may view existing loops/tasks, see their `"Linked to <Title> · rev <N>"` badge, and call `GET /v1/workspace/doctree/{doc}/prompt` **only** for unlocked docs belonging to `s.o.DemoWorkspace`. Any doc UUID from another workspace (including the operator workspace `t1`) returns `404 prompt_doc_not_found`. A `demo_user` session outside `s.o.DemoWorkspace` continues to get `403`.
- **Editing / saving:** Demo visitors remain **strictly read-only** on all persisted prompt settings:
  - Topic loops: `403 demo_read_only` (`topic_priority.go:152-155`).
  - Workspace scheduled tasks: `403 demo_read_only` (`tasks_routes.go:118-120`).
  - Instance scheduled tasks: `403 not_allowed` (`operator_tasks.go:84-87`).
  - WUI keeps Add/Edit/Save controls disabled for demo visitors as today.
- **SPL-7642 demo fence stays intact:** `serveOperatorStatusPrompt` (`wsdoc_status_prompt.go:108-110`) skips operator fallback for `s.o.DemoWorkspace`.

---

## 3. Storage & Wire Changes per Field

### 3.1 Topic loops & channel loops (Spec 182)

- **One forward-only migration** (claimed via `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`):
  - `ALTER TABLE topic_loops ADD COLUMN IF NOT EXISTS prompt_doc_id uuid NULL;`
  - `ALTER TABLE channel_loops ADD COLUMN IF NOT EXISTS prompt_doc_id uuid NULL;`
  - Replace `topic_loops_prompt_check` and `channel_loops_prompt_check` (`rdb/0340_loops_prompt_8000.sql:20-25`) with XOR CHECK (`NOT VALID`, `lock_timeout = '5s'`):
    ```sql
    CHECK (
      (prompt_doc_id IS NULL AND prompt <> '' AND length(prompt) <= 8000)
      OR (prompt_doc_id IS NOT NULL AND prompt = '')
    )
    ```
    *(If Spec 200's 20,000-char / 60 KiB cap raise is approved first or merged into `QL-4a`, replace `length(prompt) <= 8000` with `length(prompt) <= 20000 AND octet_length(prompt) <= 61440`.)*
  - **No FK to `workspace_doc`** (deleting a doc never cascades to delete loops; RLS and `channelmove/catalogue.go` carry `prompt_doc_id` cleanly).
- **Store (`api/internal/store/topic_loop.go`, `channel_loop.go`):** add `PromptDocID string` on `TopicLoop`, `ChannelLoop`, and `PromptDocID *string` on `TopicLoopEdit`. Enforce strict XOR in `normTopicLoop`; changing `PromptDocID` resets `HourStart`/`FiresInHour`.
- **Hub HTTP (`api/internal/hub/topic_loop.go`):**
  - `loopBody` adds `PromptDoc *string` (`json:"prompt_doc"`): accepts any §2.2 link/UUID or `""` to clear when switching back to typed `prompt`.
  - `loopJSON` adds when `l.PromptDocID != ""`:
    - `"prompt_doc_id": "<uuid>"`
    - `"prompt_doc_link": "/workspace/docs?doc=<uuid>&view=doc"`
    - `"prompt_doc_title": "<current title>"` (live read; `""` if unreadable)
    - `"prompt_doc_rev": <int64>` (live `workspace_doc.rev`; `0` if unreadable)
    - `"prompt_doc_error": "<token>"` and `"prompt_doc_error_message": "<reason>"` (empty when readable; populated when deleted/locked/empty/invalid so the dialog surfaces broken links immediately).
- **Fire-time execution (`api/internal/hub/topic_loop_fire.go` `loopSend` `:403`):**
  - When `l.PromptDocID != ""`: verify author holds `rbac.DocsRead` in `l.TenantID`, then call `s.readPromptDoc(ctx, l.TenantID, l.PromptDocID, ...)` **before** `CountTopicLoopFire` (`:424`). On error, call `s.loopSkip` and return without burning the hourly cap. On success, pass `res.Text` and cite `doc:<id>@rev<N>` in `loopMessage` (`:516`), preserving `topicLoopPromptMark` (`:71`).

### 3.2 Scheduled tasks — workspace & instance (Spec 187)

- **No RDB migration needed:** `scheduled_tasks.action_spec` is `jsonb` (`rdb/0331_scheduled_tasks.sql:61`).
- **Store (`api/internal/store/scheduled_task.go:109-117`):**
  - Add `PromptDocID string \`json:"prompt_doc_id,omitempty"\`` to `TaskActionSpec`.
  - Update `checkTaskAction` (`scheduled_task.go`): for `kind == "agent"`, enforce strict XOR `(a.Prompt != "") != (a.PromptDocID != "")` and `isUUID(a.PromptDocID)` in doc mode.
  - Add `"prompt_doc_"` error prefix to `TaskRunErrors` (`scheduled_task.go:60`).
- **Hub HTTP (`api/internal/hub/tasks_routes.go`, `operator_tasks.go`):**
  - Accept `action_spec.prompt_doc` (link or UUID) on `POST`/`PUT`, parse with `promptdoc.ParseLink`, resolve via `s.readPromptDoc` under `q.t.ID` (workspace task) or `s.instanceAdminWorkspace()` (instance task) before saving, and store normalized `prompt_doc_id`.
  - Task list/get responses include live `prompt_doc_title`, `prompt_doc_rev`, `prompt_doc_link`, `prompt_doc_error`, `prompt_doc_error_message` inside `action_spec` (or a sibling `prompt_doc_meta` object) when `prompt_doc_id != ""`.
- **Run-time execution (`api/internal/hub/scheduled_task_agent.go`):**
  - Before dispatching the `kind: task` message (`taskAgentPrompt`, `:287`), if `rc.t.Action.PromptDocID != ""`:
    - For workspace tasks: check owner still holds `rbac.DocsRead` in `rc.tenant`, resolve under `rc.tenant`.
    - For instance tasks: resolve under `s.instanceAdminWorkspace()` (`t1`), unlocked only.
    - On error: close the `scheduled_task_runs` row `outcome = "failed"`, `error = "<token>: <reason>"` (truncated to 500 chars per spec 187 §4.6; increments `fail_streak`).
    - On success: substitute `res.Text` and cite `doc:<id>@rev<N>` in the header line.

---

## 4. WUI Input Component (`PromptSourceField.vue`) & 0 B First-Screen Budget

### 4.1 UX & "Linked to doc X rev N" display

One reusable component `wui/src/components/PromptSourceField.vue` + pure module `wui/src/utils/prompt-doc.mjs` mounted inside every long-prompt setting editor (`TopicLoopsDialog.vue`, `ScheduledTasksAction.vue`, and future channel loops / optional multicast):

1. **Mode switch (segmented radio/tabs above the input):**
   - **Write prompt** (default for new items and existing typed rows): existing resizable `<textarea>` with `:maxlength`, live character counter, and optional smart-paste hint: if the user pastes a single Qto doc link into an **empty** textarea, show a non-destructive inline button **"Use as Qto doc link"** (never silently hijacking prose that happens to mention a URL).
   - **Qto doc link** (default when editing a row with `prompt_doc_id`): single-line input (`type="url"`, `inputmode="url"`, `spellcheck="false"`, placeholder showing `/workspace/docs?doc=...`).
2. **Live resolution & status badge (`data-test="prompt-doc-badge"`):**
   - On paste, blur, or debounced input (300 ms, using `createLatest()` so stale responses are dropped), parses locally via `parsePromptDocLink` and calls `GET /v1/workspace/doctree/{doc}/prompt`.
   - **Valid state:** renders a compact status card directly below the input:
     - Document icon (`file-text`) + **`Linked to <Title> · rev <N>`** (clickable `<NuxtLink>` / `<a>` opening `/workspace/docs?doc=<uuid>&view=doc` in a new tab with `rel="noopener noreferrer"`), character count (`<chars> chars`), a collapsible `<details>` **"Preview prompt"** showing the exact read-only prompt text that will be sent, and an **"Unlink"** button (switches back to Write prompt without copying unless user asks, keeping XOR clean).
   - **Invalid / unreadable state:** renders inline alert (`role="alert"`, `data-test="prompt-doc-error"`) with the localized reason for the §2.5 error token; Save stays blocked until fixed or switched to Write prompt.
3. **List rows (`TopicLoopsDialog.vue:208`, `ScheduledTasksManager.vue:30-38`):**
   - For a linked row, replaces the raw prompt snippet with the doc icon + **`Linked to <Title> · rev <N>`** (clickable).
   - If `prompt_doc_error` is present from the hub's live check on `GET`, displays a warning pill (`data-test="prompt-doc-row-error"`) with the error reason so broken links are visible immediately on dialog open.
4. **Responsive & accessibility (`390x844` phone and `1280x800` desktop):**
   - All buttons, mode tabs, and inputs have `min-height: var(--tap, 44px)` at `@media (max-width: 600px)`; zero horizontal overflow at 390 px (`overflow-wrap: anywhere` on titles/URLs); dark and light CSS tokens; strict CSP (no inline styles/scripts).
   - All user-visible strings use `prompt_doc.*` i18n keys across all 19 locales, verified with `i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs`, `i18n-untranslated.test.mjs`, and `do_spl_lang_review_gct` (`developer-guide.md` §2.7).

### 4.2 Guaranteeing **0 B on the first screen** (`ci_home_gzip_kb`)

- `TopicLoopsDialog.vue` (`LazyTopicLoopsDialog`), `ScheduledTasksDialog.vue` (`ON_DEMAND_COMPONENTS` in `wui/src/utils/i18n-first-screen.mjs:105`), `pages/tenant-settings/scheduled-tasks.vue` (`defineAsyncComponent`, `:22-23`), and `MulticastDialog.vue` are **all** lazy-loaded off the first screen.
- `PromptSourceField.vue` and `utils/prompt-doc.mjs` must **never** be statically imported by any file in `FIRST_SCREEN_PAGES` (`i18n-first-screen.mjs:10-17`) or the shared shell/composer entry chunks.
- Register `components/PromptSourceField.vue` and `utils/prompt-doc.mjs` in `ON_DEMAND_COMPONENTS` (`wui/src/utils/i18n-first-screen.mjs`, gate `"idle"`), and gate `PromptSourceField.vue`'s template on `te('prompt_doc.mode_link')` (never quoting any `prompt_doc.*` key literal in any first-screen file or comment, per `i18n-first-screen.mjs:31-34`).
- Result: **0 B** added to the initial JS entry chunk and **0 B** added to the first-screen i18n core catalogue (`ci_home_gzip_kb` delta = `0 B`, proven by `measure-wui-perf.mjs` / build-size check).

---

## 5. How `SPL-7642`'s Fixed-Title Lookup Fits In

**Recommendation: KEEP `SPL-7642` (`GET /v1/workspace/doctree/status-prompt`, spec 113 §16) as the zero-config default; do NOT remove or break it.**

Reasons:
1. **Zero-configuration default for new workspaces:** every workspace gets working **Check report status** immediately via `SPL-7642`'s 3-tier resolution (`own workspace fixed-title doc -> instance admin doc -> built-in default`) without an admin having to create a doc and paste a link first.
2. **Sole cross-workspace fallback:** `SPL-7642`'s `OperatorStatusPromptDoc` is specifically audited and fenced (no caller-supplied ID/title, demo workspace excluded, unlocked docs only). Generalizing cross-workspace reads to arbitrary links would weaken tenant isolation.
3. **Clean optional migration path (Wave 2, row `QL-7` / OQ3):** if the owner wants workspaces to override any AI action's prompt (`status`, `debate`, `spec`, `implement`, `risks`) with an explicit Qto doc link in Tenant Settings, add optional `RegisterTenantSetting` keys `ai.action.<key>.prompt_doc_id` (own-workspace UUID only). When `ai.action.status.prompt_doc_id` is set, `GET /v1/workspace/doctree/status-prompt` resolves that linked doc first via `readPromptDoc`; when unset, it falls straight through to `SPL-7642`'s existing 3-tier fallback unchanged.

---

## 6. Reconciliation with Spec 200 (`200-prompt-docs`, `SPL-7227`)

Spec 200 (`csi-spl-doc/specs/200-prompt-docs/spec.md`, Draft v0.1, 2026-12-04) was drafted before Spec 187 (`S1`–`S8`) landed on `origin/master` and has not started building (`git grep -c "prompt_doc\|promptdoc\|PromptSourceField" origin/master -- csi-spl-api csi-spl-wui csi-spl-rdb` -> 0).

To prevent duplicate code or conflicting migrations, **Spec 200 and Spec 204 share one implementation foundation**:
- **Shared Go package:** `api/internal/promptdoc` (`QL-1` == Spec 200 `PD-1`).
- **Shared Hub route & resolver:** `GET /v1/workspace/doctree/{doc}/prompt` + `s.readPromptDoc` (`QL-2` == Spec 200 `PD-3` reader half).
- **Shared WUI component:** `wui/src/components/PromptSourceField.vue` + `wui/src/utils/prompt-doc.mjs` (`QL-3` == Spec 200 `PD-5` component half).
- **What Spec 204 adds beyond Spec 200:** full audit of all 35 WUI textareas on current `origin/master`, live integration with already-landed Spec 187 (`ScheduledTasksAction.vue` + `tasks_routes.go` + `operator_tasks.go` + `scheduled_task_agent.go`), explicit revision semantics (latest only, with DB proof), strict single-tenant + demo-visitor fencing, `"Linked to <Title> · rev <N>"` UI contract, 0 B first-screen guarantee, `SPL-7642` coexistence, and optional Multicast (`QL-6`) and AI-action override (`QL-7`) rows.
- **What stays in Spec 200 (separate follow-up rows if approved):** raising `TopicLoopPromptMax` / `TaskPromptMax` to `20,000` chars / `60 KiB`, `spool doctree prompt` CLI + `do_spl_orch_prompt_tick` (`PD-4`), and seeding the `/prompts` namespace (`PD-8`).

---

## 7. Build Rows (Small, Disjoint Lanes)

Every row is sized for one lane, has strictly disjoint file ownership within each parallel batch, and includes its test column (unit, e2e at `390x844` and desktop `1280x800`, Postgres for the hub, 0 B on the first screen) and red control (`developer-guide.md` §2.12.1).

| Row | Batch | Depends on | Kind | Scope & exclusive files | Tests & red control |
|---|---|---|---|---|---|
| **QL-1: Pure link parser & prompt extractor** | 1 | — | `simple_coding` | `api/internal/promptdoc/{promptdoc.go,promptdoc_test.go}`: parse all 7 Qto URL/UUID forms (§2.2), reject short IDs / non-Qto URLs / `fs=repo` / bad schemes, extract prompt per OQ1 decision, enforce char & 60 KiB UTF-8 byte caps. | **Unit (`go test -race ./internal/promptdoc/...`)**: all 7 valid link forms, anchor stripping, locale prefix, namespace path, refusal matrix (bad link, empty, oversize, 0/2+ headings/blocks per OQ1). **Red control:** remove short-ID or 2-block refusal -> test passes invalid input and fails. |
| **QL-2: Hub `GET /v1/workspace/doctree/{doc}/prompt` + `readPromptDoc` + OpenAPI** | 2 | QL-1 | `complex_coding` | `api/internal/hub/{prompt_doc.go,prompt_doc_test.go,wsdoc_tree.go,openapi.json}`: shared `readPromptDoc` (no `WithHuman` on exec; `403 prompt_doc_restricted` disambiguation for human owner on preview), route registration, canonical `jq -S` OpenAPI. | **Hub unit + real Postgres (`PRE_PUSH_TIER=full`, `go test -race ./internal/hub/...`)**: authz matrix (member w/ `docs.read`, agent token, missing `docs.read` 403, demo visitor own unlocked doc 200 / foreign doc 404, cross-tenant UUID 404 including cluster-shared doc, locked doc 403 to owner / 404 to other member & agent, >20k items 413, empty 422, moved/renamed doc still resolves with new title & rev). **Red control:** attach `WithHuman` unconditionally inside `readPromptDoc` -> locked-doc agent test leaks prompt and fails; drop `d.tenant_id = $4` check -> cluster-shared foreign doc reads and fails. |
| **QL-3: Shared WUI `PromptSourceField.vue` + `utils/prompt-doc.mjs` + i18n** | 2 (parallel w/ QL-2) | — | `simple_coding` + `do_spl_lang_review_gct` | `wui/src/utils/{prompt-doc.mjs,prompt-doc.d.ts,spool-client-lazy.mjs,spool-client-mock.mjs,i18n-first-screen.mjs}`; `wui/src/components/PromptSourceField.vue`; `wui/i18n/locales/*.json` (19 locales); `wui/tests/unit/prompt-doc.test.mjs`. | **WUI unit (`pnpm run typecheck`, `pnpm run test:unit`)**: link parser parity with Go, mode toggle, `"Linked to <Title> · rev <N>"` badge + link + `<details>` preview + error alert, mock endpoint, `i18n-parity`, `i18n-untranslated`, `i18n-no-raw-text`, `cleancode`, `do_spl_lang_review_gct`. **0 B first screen:** `measure-wui-perf.mjs` / core catalogue test proves `0 B` delta on `ci_home_gzip_kb`. **Red control:** remove `PromptSourceField.vue` from `ON_DEMAND_COMPONENTS` -> first-screen catalogue check fails; raw string -> `i18n-no-raw-text` fails. |
| **QL-4a: Field 1 (Hub + RDB) — Topic & channel loops** | 3 | QL-2 | `complex_coding` | `rdb/<NNNN>_loops_prompt_doc_id.sql` (via `do_rdb_migration_next`); `api/internal/store/{topic_loop.go,topic_loop_postgres.go,topic_loop_memory.go,topic_loop_test.go,channel_loop.go,channel_loop_postgres.go,channel_loop_memory.go,channel_loop_test.go}`; `api/internal/hub/{topic_loop.go,topic_loop_fire.go,topic_loop_test.go,topic_loop_fire_test.go,openapi.json}`. | **Postgres + Memory store + Hub (`PRE_PUSH_TIER=full`)**: RDB XOR CHECK (`prompt` XOR `prompt_doc_id`, no FK cascade on doc delete), save validates link & `docs.read`, refuses foreign/locked/empty doc, allows pausing/deleting broken-doc loop; `GET` returns live `prompt_doc_title`/`rev`/`error`; `loopSend` reads live text at fire time (doc edit changes next fire without re-saving loop), skips broken/locked/lost-perm doc **before** `CountTopicLoopFire` (0 hourly cap burned), demo visitor `403 demo_read_only`. **Red control:** skip `readPromptDoc` before `CountTopicLoopFire` -> broken-doc test burns cap and fails; drop XOR CHECK -> both-set row inserts and fails. |
| **QL-5a: Field 2 (Hub + Store) — Workspace & instance scheduled tasks** | 3 (parallel w/ QL-4a; rebase OpenAPI) | QL-2 | `complex_coding` | `api/internal/store/{scheduled_task.go,scheduled_task_test.go}`; `api/internal/hub/{tasks_routes.go,operator_tasks.go,scheduled_task_agent.go,tasks_routes_test.go,operator_tasks_test.go,scheduled_task_agent_test.go,openapi.json}`. | **Postgres + Memory store + Hub (`PRE_PUSH_TIER=full`)**: `TaskActionSpec` XOR (`Prompt` XOR `PromptDocID`), workspace task resolves strictly in `q.t.ID` (foreign/demo-read-only refused), instance task resolves unlocked doc in `s.instanceAdminWorkspace()` (`t1`), run-time read fetches latest doc text and cites `doc:<id>@rev<N>`, broken/deleted/locked doc ends run `failed` (`prompt_doc_*`) and increments `fail_streak` to `failing` pause at 5, pause/delete succeeds on broken link. **Red control:** allow cross-tenant doc on workspace task -> tenant-isolation test passes foreign doc and fails. |
| **QL-4b: Field 1 (WUI) — `TopicLoopsDialog.vue` + E2E** | 4 | QL-3, QL-4a | `simple_coding` | `wui/src/utils/{topic-loops.mjs,topic-loops.d.ts}`; `wui/src/components/TopicLoopsDialog.vue`; `wui/tests/unit/topic-loops.test.mjs`; `wui/tests/e2e/topic-loops-qto-link.test.mjs`. | **WUI unit + E2E (`pnpm run test:unit`, `BASE_URL=... pnpm run test:e2e`) at `390x844` (phone, 0 horizontal overflow, >=44px tap targets) AND `1280x800` (desktop)**: create loop with Qto link -> badge `"Linked to <Title> · rev <N>"`, preview, save, list row shows badge; paste missing/locked/empty link -> error shown, Save blocked; edit switches cleanly between text and Qto link; broken doc after save shows warning pill on list row and still allows Pause/Delete; **0 B** delta on `ci_home_gzip_kb`. **Red control:** drop `prompt_doc_error` render on list row -> broken-doc e2e fails. |
| **QL-5b: Field 2 (WUI) — `ScheduledTasksAction.vue` & `ScheduledTasksManager.vue` + E2E** | 4 (parallel w/ QL-4b) | QL-3, QL-5a | `simple_coding` | `wui/src/utils/{scheduled-tasks.mjs,scheduled-tasks.d.ts}`; `wui/src/components/{ScheduledTasksAction.vue,ScheduledTasksManager.vue}`; `wui/tests/unit/scheduled-tasks.test.mjs`; `wui/tests/e2e/scheduled-tasks-qto-link.test.mjs`. | **WUI unit + E2E at `390x844` AND `1280x800`**: workspace task (both Settings -> Scheduled tasks and per-object `ScheduledTasksDialog`) AND instance task (`ScheduledTasksInstance`) accept Qto link via `PromptSourceField.vue`, show `"Linked to <Title> · rev <N>"`, validate/refuse invalid/locked/empty docs, switch cleanly between text and link, **0 B** delta on `ci_home_gzip_kb`. **Red control:** drop `prompt_doc` from `taskBody` -> save sends empty prompt and e2e fails. |
| **QL-6 *(optional, OQ2)*: Field 3 — Multicast dialog Qto link mode** | 4 (parallel w/ QL-4b, QL-5b) | QL-2, QL-3 | `simple_coding` | `wui/src/components/MulticastDialog.vue`; `wui/src/composables/useMulticastSend.ts`; `wui/tests/e2e/multicast-qto-link.test.mjs`. | **WUI unit + E2E at `390x844` AND `1280x800`**: toggle Qto doc link in `MulticastDialog`, preview `"Linked to <Title> · rev <N>"`, resolve fresh at send time, post resolved text citing `doc:<id>@rev<N>` to all targets; broken/empty doc refuses whole multicast (Q9 ALL) and keeps selection; **0 B** delta on `ci_home_gzip_kb`. **Red control:** skip fresh read at send -> editing doc between paste and Send posts stale text and fails. |
| **QL-7 *(optional, OQ3)*: Field 4 — Per-workspace AI-action prompt link overrides** | 5 | QL-2, QL-3 | `complex_coding` | `api/internal/store/ai_action_prompts.go` (`RegisterTenantSetting`); `api/internal/hub/{wsdoc_status_prompt.go,tenant_settings.go}`; `wui/src/pages/tenant-settings/general.vue` (or lazy sub-panel); `wui/tests/e2e/ai-action-prompt-override.test.mjs`. | **Postgres + Hub + WUI unit + E2E at `390x844` AND `1280x800` + 0 B first screen**: setting `ai.action.status.prompt_doc_id` overrides `SPL-7642` with own-workspace linked doc; clearing it restores `SPL-7642`'s 3-tier fallback; demo visitor cannot edit (`403`); foreign doc refused (`404`). **Red control:** bypass override check -> custom linked doc ignored and test fails. |
| **QL-8: Help docs & spec status** | 6 | QL-4b, QL-5b | `specs_and_docs` | `csi-spl-doc/doc/help/docs.md` (and `wui/src/public/help-md/docs.md` via `sync-help.mjs`); `csi-spl-doc/specs/204-qto-link-long-prompts/spec.md` (mark built rows). | `do_check_dist_hygiene`, `do_check_fleet_rules_drift`, `wui/tests/unit/help-sync.test.mjs`. |

*Note on Spec 182 channel loops (`C2a`/`C2b`/`C3`):* because `QL-4a` adds `prompt_doc_id` to `channel_loops` at the same time as `topic_loops`, the future channel-loop hub/WUI lanes inherit Qto doc link support with zero extra migration.

---

## 8. Open Questions for the Owner (Before Build Lanes Start)

1. **OQ1 — Whole Qto doc vs Spec 200 `## Prompt` code block when a user pastes a Qto link:**
   - **(A, Recommended — matches owner poll `1314ae37` in `t1` `e42442ee`)** Require Spec 200's convention: the doc must have one `## Prompt` heading with one code block, and human prose/notes outside it are never sent to agents.
   - **(B)** Auto-detect: if the doc has a `## Prompt` heading, extract its single code block (still refusing 0 or 2+ blocks inside `Prompt`); if it has **no** `## Prompt` heading, send the whole doc rendered as Markdown (like `SPL-7642` does today), so any existing plain Qto doc link works immediately with zero reformatting.
2. **OQ2 — Include the ephemeral Multicast dialog (`QL-6`) in Wave 1?**
   - **(A, Recommended)** Yes — add a Qto doc link toggle to `MulticastDialog.vue` in Wave 1 (`QL-6`), reading the doc live at Send time.
   - **(B)** Persisted settings only in Wave 1 (`QL-1`–`QL-5b`: topic loops and workspace/instance scheduled tasks); defer Multicast.
3. **OQ3 — Keep `SPL-7642` fixed-title lookup as-is, or also add per-workspace AI-action link overrides (`QL-7`)?**
   - **(A, Recommended)** Keep `SPL-7642`'s 3-tier fixed-title lookup as the zero-config default and defer optional Tenant Settings link overrides (`QL-7`) to Wave 2.
   - **(B)** Build `QL-7` in Wave 1 so admins can override any AI action (`Check report status`, `Debate`, `Spec`, `Implement`, `Find risks`) with a Qto doc link right away.

---

<!-- version: 0.1.0 · updated: 2026-12-10 · last-edit: 2026-12-10T10:05:00Z -->
