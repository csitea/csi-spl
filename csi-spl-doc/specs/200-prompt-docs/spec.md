# Spec 200: Prompt Docs (Qto Document Links for Loops, Scheduled Tasks, and Reusable Prompts)

Status: **Draft v0.2** (2026-12-21). Lane `a-690` (`agy`, `specs_and_docs`) wrote v0.1 (docs only). v0.2: §6.3, the prompt docs' write right, is built (SPL-8920, lane `c-833`), and OQ6, OQ7 are added.
Epic: **SPL-2398**. Issue: **SPL-7227**. Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:e42442ee-1240-4adc-b729-8bc05c068bbb` (`t1`).
Builds on: [182 topic loop prompt](../182-topic-loop-prompt/spec.md) (topic and channel loops), [187 scheduled tasks and activities](../187-scheduled-tasks-activities/spec.md) (scheduled tasks and `orch-prompt-tick.md`), [137 Qto-only doc editor](../137-qto-only-doc-editor/spec.md) (§10.7–10.8 `t1 /prompts/sys` and [namespaces.md](../137-qto-only-doc-editor/namespaces.md) v0.5), [113 workspace docs (Qto)](../113-workspace-docs-qto/spec.md), and [138 Qto section links](../138-qto-section-links/spec.md).

Number: the highest spec on `origin/master` `9852bd972` is `199-workspace-cluster-share` (`git ls-tree --name-only origin/master csi-spl-doc/specs/ | tail -n 5`), and no live worktree on this machine holds a `2*` spec folder, so this is `200-prompt-docs`.

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `orc/` = `csi-spl-orc/`, `wui/` = `csi-spl-wui/`. Every file path and line number was verified on `origin/master` `9852bd972` (`9852bd972823a0a9262b0bdc82263e46f0640a91`).

---

## 0. The owner's words (HUM-10, `t1` topic `e42442ee`, 2026-12-03)

Verbatim from `topic:e42442ee-1240-4adc-b729-8bc05c068bbb` (`t1`):

- 18:59Z: *"we need to create the foundation for everything which is md files in the project, or some kind of copy pasteable text which goes into the configuration, such as loop prompts etc. to-be referable via it's own qto doc link - aka it should be possible to just store the link to the prompt in the loops settings and the loop when triggered should fetch ONLY the prompt 1 per document from that document and execute it - no ai logic required - the convention should be that there should be a code formatted section for the Prompt, which will be THE PROMPT to run, for the agents, but the whole document will be human readable and editable"*
- 19:00Z: *"the same should apply for the prompts for the up-coming scheduled tasks"*; *"we should aim to collect small and generic prompts and be able to refer to them via the qto docs links"*
- 20:02Z, poll `1314ae37`: **Answer A — "Yes, as proposed"** (the dispatch holder's 19:07Z proposal in that topic).
- 20:0xZ, msg `d330bd57`: *"Make also the loop bigger than 8000 chars at least 20 000"*

### 0.1 Governing order: Qto docs as master store of every agent prompt and template (HUM-10, `t1` topic `f00d2b75`, 2026-12-21)

Verbatim from `topic:f00d2b75-af27-45f4-97ef-80deee1b32c3` (`t1`), after the SPL-8733 prompt-source audit (`/var/spool-hub/dispatch/reports/f00d2b75-prompt-source.md`):

- msg `975abe49-b271-42de-83eb-bbe81c16996a`: *"well they must , but now that the sysem works well , the first time we have to do the update from system -> qto and THAN start using the qto doc store as the major one - that is the part for the prompts , which is not written in code"*
- msg `ba2f0114-5194-43ad-b669-f009800d41f8`: *"so the aim is to have also the templates etc in qto"*
- msg `a70493ad-102f-4659-99c6-9ff751a1bee2`: *"and tan the software to fill in the templates from the qto docs and continue trough the current execution / control flow"*
- msg `4c3465af-fc20-43cf-a652-c4f0a1bdec06`: *"aka I do not want ANY big bank now that the control flow is working and we are getting the speed up to the 130 - 140 commits per day where it MUST be"*

Execution plan and numbered lane-sized task list for this governing order: [plan.md](plan.md) and [tasks.md](tasks.md).

---

## 1. Today, measured on `origin/master` (`9852bd972`)

Three separate mechanisms currently read or store prompts, with no shared convention and two different character ceilings:

| surface | how it works today | verified where (`9852bd972`) | gap |
|---|---|---|---|
| **Discussion & channel loops (spec 182)** | Stores raw inline text `prompt` (`1..8000` chars); no Qto doc reference. Channel loops store layer (`C1`, `rdb/0338`, `rdb/0340`) is landed; channel loop hub routes (`C2a/C2b`) and WUI (`C3`) are not landed yet (`git grep -c ChannelLoopStore internal/hub/` -> 0). | `rdb/0340_loops_prompt_8000.sql:20-25`, `api/internal/store/topic_loop.go:56, 460`, `api/internal/hub/topic_loop.go:288-311`, `api/internal/hub/topic_loop_fire.go:516-525`, `wui/src/utils/topic-loops.mjs:54, 165-173`, `wui/src/components/TopicLoopsDialog.vue:30-41` | Cannot store a Qto doc link; cap is 8000 chars (owner msg `d330bd57` asks for at least 20,000). |
| **Scheduled tasks (spec 187)** | `S1` (store, `rdb/0331`), `S2` (grammar), and `S3` (fixed-action runner) are landed; `S5` (agent action), `S7` (routes), and `S8` (WUI) are not built yet (`specs/187-scheduled-tasks-activities/tasks.md:10-21`). `TaskActionSpec.Prompt` is inline text only, capped at `4000` chars. | `api/internal/store/scheduled_task.go:35, 344-368`, `specs/187-scheduled-tasks-activities/spec.md:432, 941, 1004-1012` | No `prompt_doc_id` field on `TaskActionSpec`; cap is `4000` chars. |
| **2-hourly orchestrator prompt tick (SPL-7089)** | Temporary box cron `do_spl_orch_prompt_tick` exports Qto doc `be6e6b23-420f-4866-b83a-8f3b9d6743c5` (`t1` `/prompts/sys`) via `do_spl_desk_doctree export` (`spool doctree export`) and sends the **WHOLE** exported Markdown document to the orch lease holder. | `orc/src/bash/run/spl-orch-prompt-tick.func.sh:19, 34, 89-100`, `specs/187-scheduled-tasks-activities/orch-prompt-tick.md:24-29`, `api/cmd/spool/doctree.go:622-682`, `api/cmd/spool/doctree_export.go:188-228` | Sends human prose, title, notes, and headings along with the prompt; no check that exactly one prompt block exists. |
| **Message AI action "Check report status"** | Browser (`ai-prompt-doc.ts`) fetches `GET /v1/workspace/doctree`, finds one doc by exact title `'Status check prompt - spool-hub (generic)'`, fetches `/subtree`, and renders the **WHOLE** doc with `branchToMarkdown`. | `wui/src/utils/ai-prompt-doc.ts:43-58`, `wui/src/utils/msg-ai-actions.mjs:37, 48, 58-61`, `wui/src/components/workspace-docs/-doctree-export.ts:33-55` | Duplicate browser-side doc reader; sends the whole doc instead of one `Prompt` code block; fragile title lookup. |
| **Qto namespaces (spec 137 `namespaces.md`)** | Migration 1 (`rdb/0349_workspace_doc_namespace.sql`, `NS-1a`) is landed: `workspace_doc_namespace` table exists with top-level slug check (`'prompts'` is allowed, not in reserved list at `0349:78`), per-namespace nested sets, and `publish`/`readers`/`naming` rules. Store/hub/WUI namespace routes (`NS-2`..`NS-5`) are next. | `rdb/0349_workspace_doc_namespace.sql:59-91, 442-458`, `specs/137-qto-only-doc-editor/namespaces.md:244-258` | No `/prompts` namespace seeded yet; today `t1` holds fleet prompt `.md` masters in a plain folder `/prompts/sys` (`a96bffcb-c4e3-4128-a97d-271f435c9f37`, `spec 137 §10.7`). |

---

## 2. The Prompt Doc Convention

A **Prompt Doc** is an ordinary Qto workspace document (`workspace_doc` + `workspace_doc_item` tree) that people can read, document, comment on, and edit freely, while agents execute **only** its one machine-readable prompt block.

### 2.1 Structure of a valid Prompt Doc

1. **Human sections (ignored by the runner):** Any document title, preamble (hidden root body), and sibling/other sections (`Context`, `When to use`, `Inputs`, `Examples`, `Changelog`, etc.) are for people only and are **never** sent to the agent.
2. **Exactly one `Prompt` heading:** Among all non-root `DocItem` rows (`parent_id IS NOT NULL`, `api/internal/store/workspace_docs.go:54-64`), **exactly one** item has a title equal to `Prompt` (trimmed, case-insensitive: `strings.EqualFold(strings.TrimSpace(it.Title), "Prompt")`).
   - Because Qto stores outline numbers in `it.Outline` rather than `it.Title` (`api/internal/store/workspace_docs_read.go:136-138`), both unnumbered `## Prompt` and numbered `## 2. Prompt` have `it.Title == "Prompt"` and match identically.
   - The `Prompt` section may sit at any heading depth (`depth >= 1`).
3. **Exactly one code block inside that `Prompt` section:** Directly on the `Prompt` section item (not inside child sub-headings), the author puts the prompt text in **one** code block, using either of Qto's two native representations:
   - **A Markdown fenced code block in `it.Body`:** CommonMark fenced code block opening on `^ {0,3}(`{3,}|~{3,})<info>$` (no backtick in `<info>` for backtick fences) and closing on `^ {0,3}<same char repeated >= opening length>[ \t]*$`. Any language tag (empty, `text`, `markdown`, `prompt`, etc.) is accepted and stripped; the inner lines between the opening and closing fence lines are the prompt. Using a 4-backtick fence (````` ```` `````) or tilde fence (`~~~`) allows prompts that themselves contain triple-backtick code examples.
   - **Qto's built-in section code block (`it.Attrs.src`, `wui/src/components/workspace-docs/WorkspaceDocView.vue:240, 255`):** When `attrs.src` is a non-empty string on the `Prompt` item, it counts as one code block whose value is the raw `attrs.src` string (no fence-escaping ambiguity even if the prompt contains fences).
   - **Combined count:** `total_blocks = len(fencedBlocks(it.Body)) + (1 if attrs.src != "" else 0)`.
   - Explanatory prose before or after the fenced code block inside `it.Body` is ignored (human-only).
   - Child items under the `Prompt` section (`parent_id == promptItem.ID`) are ignored for extraction (they may hold human notes, examples, or version history without leaking into the prompt).
4. **Non-empty and within size caps:** The extracted block must contain at least one non-whitespace rune (`strings.TrimSpace(prompt) != ""`) and must fit within the prompt character and UTF-8 byte caps (§5.2: `<= 20,000` runes and `<= 60 KiB` UTF-8 bytes).
5. **No AI step:** Extraction is 100% deterministic string/tree parsing. No LLM is ever called to locate, summarize, or rewrite the prompt.

### 2.2 Refusal rules (every invalid doc is refused with a concrete reason)

Zero blocks, two or more blocks, missing/duplicate headings, unclosed fences, empty blocks, unreadable/locked docs, and oversize blocks are **always refused** — never guessed, never truncated, and never fallen back to the whole document.

| error token | HTTP status (reader route) | trigger | user-facing reason |
|---|---|---|---|
| `prompt_doc_invalid_link` | `400` | Input is not a valid Qto doc URL or full RFC 4122 UUID (includes 8-hex short IDs, non-Qto URLs, arbitrary paths) | "Enter a valid Qto document link (or full document UUID)." |
| `prompt_doc_not_found` | `404` | Document does not exist, was deleted, belongs to another tenant, or caller lacks namespace `readers` access | "Prompt document not found or not readable in this workspace." |
| `prompt_doc_restricted` | `403` | Document has `restricted_to_human` set (`rdb/0256`, `wsdoc_lock.go`): a personal locked doc cannot be sent to agents | "This document is locked to one person. Unlock it before using it as an agent prompt." |
| `prompt_doc_too_large` | `413` | Document exceeds `DocTreeMaxItems` (`20,000` items, `wsdoc_tree.go:78`) | "Prompt document has more than 20,000 sections and cannot be read." |
| `prompt_missing_heading` | `422` | Zero non-root items titled `Prompt` | "Document has no 'Prompt' heading. Add a section titled 'Prompt' with one code block." |
| `prompt_ambiguous_heading` | `422` | Two or more items titled `Prompt` (names count `N`) | "Document has {N} 'Prompt' headings; a prompt document must have exactly one." |
| `prompt_missing_block` | `422` | `Prompt` section has zero code blocks (neither a fenced code block in its body nor a Qto `attrs.src` code block) | "The 'Prompt' section has no code block. Put the prompt in one fenced code block." |
| `prompt_multiple_blocks` | `422` | `Prompt` section has two or more code blocks (counting fenced blocks in body + `attrs.src`, names count `N`) | "The 'Prompt' section has {N} code blocks; a prompt document must have exactly one." |
| `prompt_unclosed_fence` | `422` | Opening code fence in `Prompt` body has no matching closing fence before end of section | "The 'Prompt' section has an unclosed code fence." |
| `prompt_empty` | `422` | The single code block is empty or whitespace-only | "The 'Prompt' code block is empty." |
| `prompt_too_long` | `422` | Extracted prompt exceeds `TopicLoopPromptMax` (`20,000` characters) or `TopicLoopPromptMaxBytes` (`60 KiB` UTF-8) | "The extracted prompt is longer than 20,000 characters (or 60 KiB)." |

### 2.3 Canonical example of a Prompt Doc

````markdown
# Daily channel digest

Use this prompt in a scheduled task or daily loop to summarize one channel's
recent messages. Edit the notes below freely; agents only receive the fenced
block under **Prompt**.

## When to use
Attach to a daily 08:00 task scoped to one active project channel.

## Prompt

```markdown
Summarize the messages from the last 24 hours in this channel:
1. Decisions made
2. Open questions and who owns each
3. Blockers waiting on a reply

Link every item to its topic or message. Keep the summary under 300 words.
```

## Changelog
- 2026-12-04: initial generic template.
````

---

## 3. Shared Hub-Side Reader and Consumers

### 3.1 Accepted Qto doc link formats (`internal/promptdoc`)

One pure Go helper `promptdoc.ParseLink(raw string) (Ref, error)` parses every link form produced by Qto's "Copy link" (`wui/src/components/workspace-docs/-doc-anchor.ts:39-40`) and Spec 137 namespaces (`namespaces.md` §3.1):

| input form | example | parsed `Ref` |
|---|---|---|
| Standard Qto Copy Link | `https://<host>/workspace/docs?doc=<uuid>&view=doc` | `{DocID: "<uuid>", FS: "workspace"}` |
| Locale-prefixed or anchored link | `https://<host>/en/workspace/docs?doc=<uuid>&view=doc#ws-doc-<item>` | `{DocID: "<uuid>", FS: "workspace"}` |
| Namespaced Qto link (`namespaces.md` §3.1) | `https://<host>/workspace/docs/prompts?doc=<uuid>&view=doc` | `{DocID: "<uuid>", FS: "workspace"}` |
| Nested namespace link | `https://<host>/workspace/docs/prompts/ops?doc=<uuid>` | `{DocID: "<uuid>", FS: "workspace"}` |
| Repo doc link (`fs=repo`, `namespaces.md` §3.1, OQ4) | `https://<host>/workspace/docs/repo?doc=<uuid>` or `.../workspace/docs/repo/<ns>?doc=<uuid>` | `{DocID: "<uuid>", FS: "repo"}` |
| Relative path | `/workspace/docs?doc=<uuid>` or `/workspace/docs/prompts?doc=<uuid>` | `{DocID: "<uuid>", FS: "workspace"}` |
| Bare full UUID | `be6e6b23-420f-4866-b83a-8f3b9d6743c5` | `{DocID: "be6e6b23-...", FS: "workspace"}` |

- **Normalization:** `DocID` is a lower-cased 36-char RFC 4122 UUID. Any `#ws-doc-...` anchor or `&view=` query param is ignored.
- **Security boundary:** The hub **never** fetches the URL over HTTP and **never** trusts its hostname to choose a tenant. Only `(DocID, FS)` is extracted; the document is always read from PostgreSQL under the caller's **verified tenant** (or `store.SystemTenant` when `FS == "repo"`, OQ4), under RLS.
- **Refused:** 8-hex short IDs (matching `orc/src/bash/run/spl-desk-doctree.func.sh:225-257`), non-UUID `doc=` values, non-`/workspace/docs` paths, `javascript:`/`data:` schemes, and blank input -> `prompt_doc_invalid_link`.

### 3.2 Shared hub reader (`api/internal/hub/prompt_doc.go`)

One hub method serves every internal and external caller:

```go
type PromptDocResult struct {
    DocID  string // uuid, lower case
    FS     string // "workspace" | "repo"
    Title  string // workspace_doc.title
    Rev    int64  // workspace_doc.rev at read time
    Prompt string // the single extracted code block
    Chars  int    // utf8.RuneCountInString(Prompt)
}

func (s *Server) readPromptDoc(ctx context.Context, tenant, docID, fs string) (PromptDocResult, error)
```

Steps inside `readPromptDoc`:
1. Resolve storage tenant: `docTenant = tenant` for `fs == "" || fs == "workspace"`, or `store.SystemTenant` for `fs == "repo"` (if OQ4 allows `fs=repo`).
2. **Never attach `store.WithHuman`** (`wsdoc_lock.go:32-42`): PostgreSQL's `AS RESTRICTIVE` `human_lock` policy (`rdb/0256`) ensures a personal locked doc is never returned for agent execution. On a human-initiated save or preview route where `DocHeadOf` returns `ErrDocNotFound`, the handler may run a single check with `store.WithHuman(ctx, hum)` solely to distinguish `403 prompt_doc_restricted` (doc exists and `h.Restricted != ""`) from `404 prompt_doc_not_found`.
3. Call `DocHeadOf(ctx, docTenant, docID)` (checks existence, RLS, and namespace `readers` once `NS-2` lands). Refuse `h.Items - 1 > DocTreeMaxItems` with `prompt_doc_too_large` (`wsdoc_tree.go:497`).
4. Call `DocSubtree(ctx, docTenant, docID, "")` and pass the non-root items to `promptdoc.Extract(items, maxChars, maxBytes)`.
5. Return `PromptDocResult` or a typed `*promptdoc.Error{Code, Message, Count}`.

### 3.3 Shared HTTP route (`GET /v1/workspace/doctree/{doc}/prompt`)

Registered in `routeDocTree` (`api/internal/hub/wsdoc_tree.go:122-152`) behind the exact same `s.docTreeCaller(w, r, rbac.DocsRead)` door as `/subtree` (`wsdoc_tree.go:516`), accepting `?fs=workspace|repo`:

- **`200 OK`**:
  ```json
  {
    "doc": "be6e6b23-420f-4866-b83a-8f3b9d6743c5",
    "fs": "workspace",
    "title": "Orchestrator: 2-hourly spawn-queue review",
    "rev": 7,
    "prompt": "...",
    "chars": 1420
  }
  ```
- **Errors**: `400 prompt_doc_invalid_link`, `403 prompt_doc_restricted` / `forbidden`, `404 prompt_doc_not_found` / `workspace_doc_tree_off`, `413 prompt_doc_too_large`, `422` (`prompt_missing_heading`, `prompt_ambiguous_heading`, `prompt_missing_block`, `prompt_multiple_blocks`, `prompt_unclosed_fence`, `prompt_empty`, `prompt_too_long`) in the standard error envelope `{"error": "<token>", "message": "<reason>"}`.

### 3.4 Consumers of the one reader

| consumer | how it calls the reader | what changes from today |
|---|---|---|
| **Topic loops (spec 182)** | Calls `s.readPromptDoc` directly in Go inside `handleTopicLoopAdd`/`Edit` (save check) and `loopSend` (`api/internal/hub/topic_loop_fire.go:403`) at fire time. | Supports `prompt_doc` alongside typed `prompt` (§4.1); zero HTTP round trip. |
| **Channel loops (spec 182 §9)** | Calls `s.readPromptDoc` directly in Go inside `C2a` routes and `C2b` fire/tick paths. | Same store columns and hub helper as topic loops (§4.1). |
| **Scheduled tasks (spec 187)** | Calls `s.readPromptDoc` directly in Go inside `S7` routes and `S5` `scheduled_task_agent.go` at run time. | `TaskActionSpec` gains `prompt_doc_id` / `prompt_doc_fs` (§4.2). |
| **Orch prompt tick (SPL-7089)** | `spool doctree prompt <doc>` calls `GET /v1/workspace/doctree/{doc}/prompt` and prints `.prompt` to stdout; `do_spl_desk_doctree` adds `prompt` to its read verb list (`spl-desk-doctree.func.sh:73`); `do_spl_orch_prompt_tick` switches `DOCTREE_ARGS="export $doc"` (`spl-orch-prompt-tick.func.sh:95`) to `DOCTREE_ARGS="prompt $doc"`. | Stops sending the whole doc; refuses 0 or 2+ blocks and sends nothing. |
| **WUI Loop & Task editors** | Calls `GET /v1/workspace/doctree/{doc}/prompt` on paste/blur (debounced) to show doc title, character count, read-only prompt preview, or inline refusal reason before Save. | Shared `PromptSourceField.vue` + `utils/prompt-doc.mjs`. |
| **WUI "Check report status" (`ai-prompt-doc.ts`, OQ3)** | Optional row `PD-6`: replaces `/subtree` + `branchToMarkdown` (`wui/src/utils/ai-prompt-doc.ts:48-55`) with `GET /v1/workspace/doctree/{doc}/prompt`. | Stops sending the whole doc; shares the one convention with loops and scheduled tasks. |

---

## 4. Loops (Spec 182) and Scheduled Tasks (Spec 187) Integration

### 4.1 Discussion & channel loops (Spec 182)

1. **Storage (one forward-only migration, claimed via `do_rdb_migration_next`):**
   - Add `prompt_doc_id uuid NULL` and `prompt_doc_fs text NOT NULL DEFAULT 'workspace' CHECK (prompt_doc_fs IN ('workspace', 'repo'))` to both `topic_loops` and `channel_loops`.
   - Replace `topic_loops_prompt_check` and `channel_loops_prompt_check` (`0340_loops_prompt_8000.sql:20-25`) with a mutually exclusive CHECK (`NOT VALID`, `lock_timeout = '5s'`):
     ```sql
     CHECK (
       (prompt_doc_id IS NULL AND prompt <> '' AND length(prompt) <= 20000 AND octet_length(prompt) <= 61440)
       OR (prompt_doc_id IS NOT NULL AND prompt = '')
     )
     ```
   - No foreign key to `workspace_doc`: deleting a doc never cascades and deletes a loop; instead, fire-time resolution fails visibly with `prompt_doc_not_found`. This also keeps `fs=repo` (`system` tenant) and `store.Memory` parity intact.
   - `channelmove/catalogue.go`: `topic_loops` and `channel_loops` rows already move cleanly; `prompt_doc_id` is carried as a column value (if a linked doc stayed in the source workspace, fire-time resolution in the destination workspace fails cleanly with `prompt_doc_not_found`, never reading across tenants).
2. **Go store (`TopicLoop`, `ChannelLoop`, `TopicLoopEdit`):**
   - Add `PromptDocID string` and `PromptDocFS string` to `TopicLoop` (`api/internal/store/topic_loop.go:86`), `ChannelLoop` (`api/internal/store/channel_loop.go:51`), and pointer fields `*string` to `TopicLoopEdit` (`topic_loop.go:137`).
   - `normTopicLoop` (`topic_loop.go:458`) enforces the exact XOR rule:
     - Typed mode: `PromptDocID == ""` and `PromptDocFS == ""` (normalized to `"workspace"` on DB write) and `1 <= runeCount(Prompt) <= TopicLoopPromptMax` and `len(Prompt) <= TopicLoopPromptMaxBytes`.
     - Doc mode: `isUUID(PromptDocID)` and `Prompt == ""` and `PromptDocFS` in `{"", "workspace", "repo"}`.
   - Editing `PromptDocID` (or switching between typed prompt and doc link) resets `HourStart` and `FiresInHour`, just like editing `Prompt` does (`topic_loop.go:135-136`).
3. **HTTP wire (`POST` / `PUT` / `GET /v1/topics/{task_id}/loops` and channel loop routes):**
   - `loopBody` (`api/internal/hub/topic_loop.go:288`) adds `PromptDoc *string` (`json:"prompt_doc"`): accepts any Qto doc link form (§3.1) or `""` to clear when switching back to a typed `prompt`.
   - Sending both a non-empty `prompt` and a non-empty `prompt_doc` returns `400 bad_loop` (*"provide either prompt or prompt_doc, not both"*).
   - When `prompt_doc` is set on `POST` or changed on `PUT`: the hub parses the link via `promptdoc.ParseLink`, verifies the caller holds `rbac.DocsRead`, and calls `s.readPromptDoc` **before storing**. Any §2.2 refusal rejects the save with its exact error token and message.
   - Pausing a loop (`{"state": "paused"}`) never validates `prompt_doc` so a user can always pause a loop whose doc was later deleted or broken.
   - `loopJSON` (`topic_loop.go:168`) adds when `l.PromptDocID != ""`:
     - `"prompt_doc_id": "<uuid>"`
     - `"prompt_doc_fs": "workspace" | "repo"`
     - `"prompt_doc_link": "/workspace/docs?doc=<uuid>"` (or `/workspace/docs/repo?doc=<uuid>`)
     - `"prompt_doc_title": "<current title>"` (resolved live on `GET`; `""` if unreadable)
     - `"prompt_doc_error": "<error token>"` and `"prompt_doc_error_message": "<reason>"` (empty when valid; populated when the doc is currently missing, locked, or violates §2.1, so the dialog displays the status immediately on open).
4. **Fire-time execution (`loopSend`, `api/internal/hub/topic_loop_fire.go:403`):**
   - When `l.PromptDocID != ""`:
     1. Check author still holds `rbac.DocsRead` in `l.TenantID` (beside `loopIdle`, `:404`). If not, skip with `author_no_docs_read`.
     2. Call `res, err := s.readPromptDoc(ctx, l.TenantID, l.PromptDocID, l.PromptDocFS)` **before** `CountTopicLoopFire` (`:424`), so a broken doc never burns the loop's 12/h cap.
     3. If `err != nil`: call `s.loopSkip(l.TenantID, l.TaskID, l.LoopID, "prompt doc: "+errCode)` and return — nothing is sent to the agent.
     4. If `err == nil`: pass `res.Prompt` (and provenance `doc:<id>@rev<N>`) into `loopMessage` (`:516`).
   - **Fired message format** (preserves `topicLoopPromptMark = "Loop prompt (background; "` at `topic_loop_fire.go:71` so `isLoopTrigger`, `latestPost`, and SPL-6309's `spool_notify_is_loop_prompt` work unchanged):
     ```text
     Loop prompt (background; set by @HUM-n, fired by msg:<trigger uuid>, doc:<doc uuid>@rev<N>): <title>

     <extracted prompt block>

     > <the trigger post, cut to 600 characters>
     ```

### 4.2 Scheduled tasks (Spec 187)

1. **No DB migration needed for `scheduled_tasks`:** `action_spec` is `jsonb` (`rdb/0331_scheduled_tasks.sql`).
2. **Go store (`api/internal/store/scheduled_task.go:1004-1012`):**
   - Extend `TaskActionSpec`:
     ```go
     Prompt      string `json:"prompt,omitempty"`        // agent: typed prompt (mutually exclusive with PromptDocID)
     PromptDocID string `json:"prompt_doc_id,omitempty"` // agent: Qto doc uuid (mutually exclusive with Prompt)
     PromptDocFS string `json:"prompt_doc_fs,omitempty"` // agent: "" | "workspace" | "repo"
     Agent       string `json:"agent,omitempty"`         // agent (D11)
     ```
   - Update `checkTaskAction` (`scheduled_task.go:344-368`): for `kind == "agent"`, require `(a.Prompt != "") != (a.PromptDocID != "")` (strict XOR), validate `TaskPromptMax` (`20,000` chars) and `TaskPromptMaxBytes` (`60 KiB`) in typed mode, or `isUUID(a.PromptDocID)` + valid `PromptDocFS` in doc mode.
3. **Save check (Spec 187 row `S7`):** Accept `action_spec.prompt_doc` (link or UUID), parse via `promptdoc.ParseLink`, validate via `s.readPromptDoc` on save, and store normalized `prompt_doc_id` + `prompt_doc_fs`.
4. **Run-time execution (Spec 187 row `S5`, `scheduled_task_agent.go`):**
   - Before sending the task message to the agent, if `t.Action.PromptDocID != ""`:
     - Verify owner (if `t.Level == "workspace"`) still holds `rbac.DocsRead`.
     - Call `s.readPromptDoc(ctx, tenant, t.Action.PromptDocID, t.Action.PromptDocFS)` (for an instance task targeting workspace `tenant`, `fs=repo` reads `system` and `fs=workspace` reads `tenant`).
     - On error: close the `scheduled_task_runs` row with `outcome = "failed"` and `error = "<token>: <reason>"` (cut to 500 chars per spec 187 §4.6), which increments `fail_streak` (pauses `failing` after 5 failures) and posts no broken prompt.
     - Add `prompt_doc` error prefix to `TaskRunErrors` (`scheduled_task.go:58`).
   - On success: send the extracted prompt block + matched objects to the chosen agent, citing `doc:<id>@rev<N>` in the task header.

### 4.3 WUI prompt-source control (`PromptSourceField.vue`)

Used in `TopicLoopsDialog.vue` (`PD-5`) and reused by Spec 187 `S8`'s task editor:
- Two-option segmented toggle above the prompt input: **Write prompt** (default for new items and existing typed rows) and **Qto doc link** (default when editing a row with `prompt_doc_id`).
- **Write prompt mode:** existing resizable `<textarea>` with `:maxlength="LOOP_PROMPT_MAX"` (`20000`), live character counter (e.g. `1,240 / 20,000`), and client-side check for both `20,000` characters and `60 KiB` UTF-8 bytes.
- **Qto doc link mode:** single-line text input accepting any Qto doc URL or UUID. On paste/change (debounced 300 ms), calls `GET /v1/workspace/doctree/{doc}/prompt`:
  - Valid: displays the document title (linked to open in Qto), rev, character count, and a collapsed/expandable read-only preview of the extracted prompt block.
  - Invalid: displays the exact error reason from §2.2 inline (`role="alert"`) and prevents saving until fixed.
- **List row display (`TopicLoopsDialog.vue:208`):** for a doc-linked loop, renders a doc icon + clickable document title (or short UUID if unreadable) in place of `loopFirstLine(l.prompt)`, plus an inline warning badge if `l.prompt_doc_error` is non-empty.
- All user-visible strings use i18n keys across all 19 locales, checked with `do_spl_lang_review_gct` (`developer-guide.md` §2.7, `CLAUDE.md` language rule).

---

## 5. Raising the Loop Prompt Limit from 8000 to 20,000 Characters (Owner Msg `d330bd57`)

### 5.1 Complete audit of where `8000` (and related caps) are enforced today on `origin/master` (`9852bd972`)

Verified via `git grep` on `origin/master` `9852bd972`:

| layer | file:line (`origin/master` `9852bd972`) | current enforcement | required change |
|---|---|---|---|
| **DB CHECK (`topic_loops`)** | `csi-spl-rdb/src/sql/postgres/spool-hub/0340_loops_prompt_8000.sql:20-21` (supersedes `0301_topic_loops.sql:57` at 4000) | `CHECK (prompt <> '' AND length(prompt) <= 8000) NOT VALID` | New forward-only migration drops and re-adds `topic_loops_prompt_check` with XOR + `length(prompt) <= 20000 AND octet_length(prompt) <= 61440` (`NOT VALID`, `lock_timeout = '5s'`). |
| **DB CHECK (`channel_loops`)** | `csi-spl-rdb/src/sql/postgres/spool-hub/0340_loops_prompt_8000.sql:24-25` (supersedes `0338_channel_loops.sql:45` at 4000) | `CHECK (prompt <> '' AND length(prompt) <= 8000) NOT VALID` | Same migration drops and re-adds `channel_loops_prompt_check` identically. |
| **Go store constant (loops)** | `csi-spl-api/src/go/spool-hub-api/internal/store/topic_loop.go:56` | `TopicLoopPromptMax = 8000` (validates both topic loops and channel loops via `channelLoopAsTopic`, `channel_loop.go:188, 231`) | Raise to `20000`; add `TopicLoopPromptMaxBytes = 60 << 10` (`61440`). |
| **Go store error text** | `csi-spl-api/src/go/spool-hub-api/internal/store/topic_loop.go:83` | `ErrBadTopicLoop`: `"a topic loop needs a prompt (1..8000 characters)..."` | Update to `"a prompt (1..20000 characters, <= 60 KiB) or a prompt_doc_id"`. |
| **Go store validator** | `csi-spl-api/src/go/spool-hub-api/internal/store/topic_loop.go:460` | `len([]rune(l.Prompt)) > TopicLoopPromptMax` | Check XOR with `PromptDocID`, rune count `<= TopicLoopPromptMax`, and `len(l.Prompt) <= TopicLoopPromptMaxBytes`. |
| **Go store constant (scheduled tasks)** | `csi-spl-api/src/go/spool-hub-api/internal/store/scheduled_task.go:35, 365` | `TaskPromptMax = 4000`, checked in `checkTaskAction` | Raise `TaskPromptMax` to `20000` (+ `TaskPromptMaxBytes = 60 << 10`) so loops and scheduled tasks share one ceiling. |
| **Hub HTTP body reader** | `csi-spl-api/src/go/spool-hub-api/internal/hub/topic_loop.go:306` | `http.MaxBytesReader(w, r.Body, 64<<10)` (64 KiB) | **Must raise to `256 << 10` (256 KiB):** a 20,000-char prompt with multi-byte UTF-8 or JSON-escaped newlines/quotes can exceed 64 KiB on the wire. |
| **OpenAPI reference** | `csi-spl-api/src/go/spool-hub-api/internal/hub/openapi.json:1181` (`TopicLoop`), `:21773` (`POST /v1/topics/{task_id}/loops`), `:22068` (`PUT /v1/topics/{task_id}/loops/{loop_id}`) | `"maxLength": 8000` in all three places | Update all three to `20000`, add `prompt_doc` / `prompt_doc_id` / `prompt_doc_fs` / `prompt_doc_title` / `prompt_doc_error`, and add `GET /v1/workspace/doctree/{doc}/prompt` (keeping `jq -S .` canonical order). |
| **WUI constant & validator** | `csi-spl-wui/src/utils/topic-loops.mjs:54, 158, 169` | `export const LOOP_PROMPT_MAX = 8000`; `prompt.length > LOOP_PROMPT_MAX` | Raise `LOOP_PROMPT_MAX` to `20000`; add `LOOP_PROMPT_MAX_BYTES = 61440` (`TextEncoder` byte-length check). |
| **WUI textarea attribute** | `csi-spl-wui/src/components/TopicLoopsDialog.vue:36, 247` | `:maxlength="LOOP_PROMPT_MAX"` | Picks up `20000` automatically from `LOOP_PROMPT_MAX`. |
| **WUI mock client** | `csi-spl-wui/src/utils/spool-client-mock.mjs:19, 488` | Calls `loopFormError(form)` | Picks up `20000` automatically; extend mock to store/validate `prompt_doc`. |
| **WUI i18n (all 19 locales)** | `csi-spl-wui/i18n/locales/{bg,el,en,es,et,fi,he,lt,lv,mk,nl,pl,ro,ru,sk,sr,sv,tr,uk}.json:1113` | `"err_prompt_long": "The prompt is longer than 8000 characters."` (localized) | Update to `20000` (or `{max}` parameter) across all 19 locales with `do_spl_lang_review_gct`. |
| **Existing tests pinning 8000** | `api/internal/store/loop_prompt_cap_test.go:19, 22, 62, 72`; `api/internal/store/topic_loop_test.go:61`; `api/internal/store/channel_loop_test.go:182`; `api/internal/hub/topic_loop_prompt_cap_test.go:20-22, 34`; `api/internal/hub/topic_loop_fire_test.go:116`; `wui/tests/unit/topic-loops.test.mjs:88-92`; `wui/tests/e2e/topic-loops-dialog.test.mjs:14, 217` | Assert `8000` accepted and `8001` refused | Update to `20000` accepted, `20001` refused, plus `60 KiB` UTF-8 byte boundary tests. |

### 5.2 Critical wire-limit finding: why `60 KiB` UTF-8 bytes beside `20,000` characters

Measured on `origin/master` `9852bd972`:
- `api/internal/msg/msg.go:42, 212-213`: `MaxBodyBytes = 64 * 1024` (65,536 bytes).
- `api/internal/hub/topic_loop_fire.go:571`: `loopStorePrompt` calls `m.Validate()`, which rejects any message body over `65,536` bytes.
- `api/internal/enc/enc.go:67, 134` and `api/internal/wire/wire.go:1188`: every deployed box `spool` binary calls `m.Validate()` when unsealing envelopes. Raising `msg.MaxBodyBytes` above 64 KiB on the hub without first upgrading every box binary would cause existing box clients to reject incoming envelopes.
- `api/internal/hub/ws.go:30` (`maxFrameBytes = 512 << 10`) and `api/internal/hubclient/hubclient.go:474` (`maxFrameBytes = 1 << 20`) already have ample frame headroom.
- **Byte budget math under `msg.MaxBodyBytes = 65,536` bytes:**
  - Header line (`Loop prompt (background; set by @HUM-n, fired by msg:<uuid>, doc:<uuid>@rev<N>): <title>`): `<= 400` bytes.
  - Quoted trigger post (`topicLoopQuoteMax = 600` runes, `topic_loop_fire.go:56`): worst case `600 * 4 = 2,400` bytes (+ quote prefixes `<= 1,200` bytes).
  - Prompt at `60 KiB = 61,440` bytes -> total message body `<= 65,440 < 65,536` bytes in every case.
  - In practice, `61,440` bytes holds **20,000** ASCII characters (`20,000 B`), **20,000** 2-byte UTF-8 characters (`ä`, Cyrillic, Greek, Hebrew = `40,000 B`), or **20,000** 3-byte CJK characters (`60,000 B`). Only a prompt made mostly of 4-byte emoji (e.g. 20,000 `😀` = `80,000 B`) hits the 60 KiB byte guard — and is refused cleanly at save/read time instead of failing at fire time.
  - *(Note: `TestTopicLoopPrompt8000PostsWhole` at `topic_loop_prompt_cap_test.go:20` previously used `strings.Repeat("😀", 8000)` = 32 KiB; under 20,000 chars + 60 KiB byte guard, the updated test verifies 20,000 2-byte runes `"ä"` = 40 KiB + 600 `"😀"` quote posts whole under `MaxBodyBytes`, and 16,000 `"😀"` = 64 KiB is refused at save time.)*

---

## 6. The `/prompts` Namespace and Seed Inventory

### 6.1 Namespace design (builds on Spec 137 `namespaces.md` & `rdb/0349`)

Per `rdb/0349_workspace_doc_namespace.sql:72-78`, `prompts` is a valid, non-reserved top-level namespace slug, giving every workspace a dedicated library tree at **`/workspace/docs/prompts`** (and optional child namespaces such as `/workspace/docs/prompts/sys`, `/workspace/docs/prompts/loops`, `/workspace/docs/prompts/tasks`).

Recommended default rules on `/prompts` (`namespaces.md` §4):
- `slug`: `"prompts"`, `title`: `"Prompts"`, `description`: `"Reusable agent prompts for loops, scheduled tasks, and AI actions."`
- `publish`: `{"mode": "none"}` (workspace-private; never auto-published to external wikis or GitHub unless a child namespace explicitly overrides it).
- `readers`: `{"mode": "workspace"}` (every member and agent with `docs.read` can read prompts — required so workspace agents and hub runners can read them).
- `naming`: `{"unique_doc_titles": true}` (keeps library browsing unambiguous).

**Sequencing with Spec 137 namespaces:**
- `rdb/0349` (`NS-1a`) is landed; `NS-2`..`NS-5` (namespace store/hub/WUI) are next.
- Because prompt-doc links reference the **immutable document UUID** (`?doc=<uuid>`), rows `PD-1`..`PD-7` do **not** block on `NS-2`: a prompt doc in any folder of the workspace works immediately, and once `NS-2` lands, row `PD-8` creates the `/prompts` namespace and seeds the starter prompt library there.
- **Important distinction from `t1 /prompts/sys` (`SPL-7088`, `spec 137 §10.7–10.8`):** `t1` already has a folder `/prompts/sys` (`a96bffcb-c4e3-4128-a97d-271f435c9f37`) whose 47 mapped `.md` files in `qto-docs.tsv` are exported whole by `do_spl_prompts_sys_export` into `csi-spl-orc/` for `spool-install` (Claude/Agy rules, skills, commands, brief templates). Those 47 whole-file Markdown exports stay whole-file exports and are **not** required to wrap their entire contents in a `Prompt` fence. Only executable prompt docs read through `readPromptDoc` (`GET /v1/workspace/doctree/{doc}/prompt`) follow the §2 convention.

### 6.2 Inventory of prompts in use today (verified on `origin/master` `9852bd972`)

| # | prompt name | where it lives today (`9852bd972`) | current mechanism | target in `/prompts` |
|---|---|---|---|---|
| 1 | **Orchestrator: 2-hourly spawn-queue review** | Qto doc `be6e6b23-420f-4866-b83a-8f3b9d6743c5` in `t1 /prompts/sys`; called by `orc/src/bash/run/spl-orch-prompt-tick.func.sh:19, 34, 95` (`orch-prompt-tick.md:24-26`, SPL-7089) | `do_spl_desk_doctree export` (sends whole doc) | Keep in `t1` `/prompts/sys` (or `/prompts/ops`), wrap prompt body in `## Prompt` + one fenced block; switch action to `DOCTREE_ARGS="prompt $doc"` (`PD-4`). |
| 2 | **Status check prompt - spool-hub (generic)** | Workspace Qto doc titled `'Status check prompt - spool-hub (generic)'`; called by `wui/src/utils/msg-ai-actions.mjs:37, 48` & `wui/src/utils/ai-prompt-doc.ts:43-58` | Browser title lookup + `/subtree` + `branchToMarkdown` (sends whole doc) | Seed in `/prompts` with `## Prompt` + one fenced block; migrate `ai-prompt-doc.ts` to `GET .../prompt` (`PD-6`, OQ3). |
| 3 | **Message AI Action: Debate** | Hard-coded string in `wui/src/utils/msg-ai-actions.mjs:34` (`'run an agent panel debate on this message'`) | Inline constant | Seed generic starter doc in `/prompts` (keep inline fallback in code). |
| 4 | **Message AI Action: Spec** | Hard-coded string in `wui/src/utils/msg-ai-actions.mjs:35` (`'write a spec from this message'`) | Inline constant | Seed generic starter doc in `/prompts` (keep inline fallback in code). |
| 5 | **Message AI Action: Implement** | Hard-coded string in `wui/src/utils/msg-ai-actions.mjs:36` (`'build what this message asks for (a lane)'`) | Inline constant | Seed generic starter doc in `/prompts` (keep inline fallback in code). |
| 6 | **Message AI Action: Find risks** | Hard-coded string in `wui/src/utils/msg-ai-actions.mjs:39` (`'reply with the risks of this message'`) | Inline constant | Seed generic starter doc in `/prompts` (keep inline fallback in code). |
| 7 | **Scheduled Task template: Daily digest of a channel** | Inline text in `specs/187-scheduled-tasks-activities/spec.md:733` (`S8` not yet built) | Spec template string | Seed generic starter doc in `/prompts`; `S8` template can reference it or pre-fill it. |
| 8 | **Scheduled Task template: Weekly status report** | Inline text in `specs/187-scheduled-tasks-activities/spec.md:736` (`S8` not yet built) | Spec template string | Seed generic starter doc in `/prompts`; `S8` template can reference it or pre-fill it. |
| 9 | **Topic Loop worked example: Export topic PDF & email** | Inline text in `specs/182-topic-loop-prompt/spec.md:558` | Spec example string | Seed generic starter doc in `/prompts`. |
| 10 | **Cost labels translation review** | `orc/src/bash/run/assets/spl-cost-labels-translate/prompt.txt` (19 lines, `{{SCHEMA}}` / `{{INPUT}}`, not in `qto-docs.tsv`) | Local git file | Optional follow-up: seed in `t1` `/prompts/sys` if desired; note it uses `{{SCHEMA}}`/`{{INPUT}}` placeholders. |
| 11 | **GC agent pass prompt** | `orc/src/bash/features/gc/gc-prompt.md` — already mastered in `t1 /prompts/sys/briefs` as doc `16fb2470-1bd5-4aa6-93fd-1740bbfbe953` (`qto-docs.tsv:256`) | Whole-file export via `do_spl_prompts_sys_export` | Remains a fleet system prompt in `t1 /prompts/sys/briefs` (not wrapped in a `Prompt` fence unless GC switches to hub-side read). |
| 12 | **46 other fleet prompt `.md` files (`rules` 10, `skills` 22, `commands` 9, `briefs` 2, `agy` 3)** | `csi-spl-doc/doc/md/qto-docs.tsv` (`awk -F'\t' '$3=="t1"' qto-docs.tsv \| wc -l` -> 50 rows: 3 guides + 47 fleet prompt files including GC above); `orc/src/bash/run/spl-prompts-sys-export.func.sh:210-217` | Whole-file export every 2 h to `prompts-sys/*` review branch (`SPL-7088`) | Remain in `t1 /prompts/sys` (`spec 137 §10.7–10.8`); not converted to single-block prompt docs. |

### 6.3 Who writes the prompt docs: the workspace's admins only (SPL-8920)

Owner HUM-10 (forms `c47b0aa8` "Who may change the prompt texts in Qto? Only the admins" and `89e427db` "B — Properly: first build per-document write rights (only admins may write the prompt docs), then land SPL-8819"; topic `21746643`, post `cb8ccbab`). Before this rule `docs.write` was granted to all 8 roles (`api/internal/rbac/lifecycle.go`, `DocsWrite: {lettersAll, ...}`) and to every agent token, with no per-document check, so anyone could rewrite the text an agent seed reads.

The rule, built in the hub (`api/internal/hub/wsdoc_prompt_guard.go`, the place lookup `api/internal/store/workspace_doc_node_place.go`):

- **Guarded:** the Qto folder `/prompts/sys` of a workspace and everything under it (folder names compared case-insensitively, as the sibling name index does). A document there, a folder there, and the folder `/prompts` itself (its rename, move or delete would carry `/prompts/sys` out of the guard). A destination too: a new or moved document whose folder would be guarded, and a new, moved or renamed folder whose path would be `/prompts`, `/prompts/sys` or below.
- **Who writes there:** a signed-in member of the document's own workspace who is its owner (`biz_owner`, `TenantOwner`) or holds the `admin` role, and is not an act-as clone.
- **Everyone else gets `403 prompt_docs_admin_only`** on every write route of the doc tree: create (document or folder), add, edit, move or delete a section, rename, delete, move a node, rename or delete a folder, lock, tag, picture, media, asset and goal writes (every route that calls `docTreeCaller` with `docs.write` and names a `{doc}`, `{folder}` or `{node}`, plus the body-borne destinations of create, folder create, node move and folder rename). That covers every other role, an act-as clone and every agent (box) token, the fleet's import as an agent included. Another workspace's admin never reaches the document (RLS, `404`).
- **Reading is unchanged:** `docs.read` as before; the head read (`GET /v1/workspace/doctree/{doc}`) answers `read_only: true` to a caller who may not write a guarded document, and the editor (`WorkspaceDocView.vue`) shows it read-only: a notice, no edit fields, a section menu of view entries only.
- **Fail closed:** a failed place lookup refuses the write (`500 prompt_docs_guard_failed`, or `prompt_docs_guard_off` for a store without the lookup) and reads as `read_only` on the head; a node that does not exist goes on to the write's own `404`.
- **Not covered:** the repo docs (`fs=repo`, the system workspace) keep their own rule (`repoDocsWriter`, spec 137 T030a). Folders other than `/prompts/sys` keep `docs.write`, `/prompts` itself included (`/prompts/loops` and a document directly in `/prompts` stay writable by every `docs.write` holder).
- **Tests:** `api/internal/hub/wsdoc_prompt_guard_test.go` (`TestPromptDocsAdminOnly`, Postgres: 8 refused callers x 14 writes, the escapes, the admin and owner writes, the reads) and `wsdoc_prompt_guard_internal_test.go` (the places' boundary cases and the fail-closed lookups); `wui/tests/e2e/qto-prompt-doc-read-only.test.mjs` (the editor on the mock tenant, whose `-doctree-mock.ts` plays the guard: read-only for a non-admin on `/prompts/sys`, editable on another doc and for an admin, the notice's longest locale, `el`, fitting 360 and 412 px). The notice's text is `ws_doctree.read_only_prompt` in the 19 locales, each with the locale's existing word for a prompt document (the `prompt_doc.*` keys).

The narrowest reading of two open owner questions (OQ6, OQ7 below) is what is built; an answer that widens either is a follow-up row.

### 6.4 Templates read from their Qto doc

Owner (HUM-10, `t1` topic `f00d2b75`): the templates move to Qto one by one, the control flow stays as it is. One row per template that is live.

| template (git fallback) | Qto doc | reader |
|---|---|---|
| Truth rule, `orc/src/bash/features/spawn-agents/assets/seed-truth-rule.txt` | `3541a7ca-0a4b-4233-ab88-4aeab1fee5d1`, `t1` `/prompts/sys`, the block under `Prompt` | `spool_truth_rule` (`spawn-agents/lib/spool-env.inc.sh`), from the box cache `$SPOOL_ROOT/dispatch/prompt-cache/seed-truth-rule.txt`, never the hub. `do_spl_seed_cache_refresh` writes the cache hourly (cron row `prompts-sys-export`). A cache that is missing, older than `SPOOL_SEED_CACHE_STALE_S`, or not a valid text: the git file; a refused cache logs one line in `$SPOOL_ROOT/dispatch/prompt-cache.log` (SPL-8819). |

---

## 7. Build Rows (Disjoint, One Lane Each)

Every row is small enough for one lane, has strictly disjoint file ownership across parallel batches, and includes a red control (`developer-guide.md` §2.12.1). Vendor assignments follow the fleet kind table (`csi-spl-cnf/csi-spl/all.env.yaml:1672-1675`; `mistral` is excluded from WUI and reviews).

| row | batch | depends on | kind | exclusive files | tests & red control |
|---|---|---|---|---|---|
| **PD-1 pure extractor + link parser** | 1 | — | `simple_coding` | `api/internal/promptdoc/{promptdoc.go,promptdoc_test.go}` | `go test ./internal/promptdoc/...`: parses all 7 Qto link forms (§3.1); refuses 8-hex short ID, non-Qto URL, arbitrary scheme; extracts single backtick fence, 4-backtick fence containing ```` ``` ````, tilde fence, and Qto `attrs.src`; ignores prose before/after block, preamble, sibling sections, and child sections under `Prompt`; refuses 0 headings, 2+ headings, 0 blocks, 2+ blocks (including 1 body fence + 1 `attrs.src`), unclosed fence, empty block, >20,000 runes, >60 KiB UTF-8. **Red control:** drop the 2-block refusal -> 2-block test passes instead of returning `prompt_multiple_blocks` and fails. |
| **PD-2 rdb + store (20k cap + `prompt_doc_id`)** | 1 | — | `complex_coding` | `rdb/<NNNN>_prompt_docs_and_20k_cap.sql` (via `do_rdb_migration_next`); `api/internal/store/{topic_loop.go,topic_loop_postgres.go,topic_loop_memory.go,topic_loop_test.go,channel_loop.go,channel_loop_postgres.go,channel_loop_memory.go,channel_loop_test.go,loop_prompt_cap_test.go,scheduled_task.go,scheduled_task_test.go}` | `PRE_PUSH_TIER=full`: Postgres + Memory parity; `topic_loops` and `channel_loops` accept 20,000 `"ä"` (40 KiB) and refuse 20,001 or >60 KiB UTF-8 (RDB CHECK 23514 + store `ErrBadTopicLoop`); accept `prompt_doc_id` with empty `prompt`, refuse both set or neither set (RDB CHECK + store); `TaskActionSpec` accepts `Prompt` (up to `TaskPromptMax = 20000`, `<= 60 KiB`) XOR `PromptDocID`; editing `PromptDocID` resets hour counter. **Red control:** leave `0340` CHECK at 8000 -> `TestLoopPromptCapRDB` fails on 20,000; drop XOR CHECK -> row with both `prompt` and `prompt_doc_id` inserts and test fails. |
| **PD-3 hub reader + route + loop fire + OpenAPI** | 2 | PD-1, PD-2 | `complex_coding` | `api/internal/hub/{prompt_doc.go,prompt_doc_test.go,wsdoc_tree.go,topic_loop.go,topic_loop_fire.go,topic_loop_test.go,topic_loop_fire_test.go,topic_loop_prompt_cap_test.go,openapi.json}` | `go test ./internal/hub/...`: `GET /v1/workspace/doctree/{doc}/prompt` authz matrix (member with `docs.read`, agent token, missing `docs.read` 403, cross-tenant 404, locked doc 403 `prompt_doc_restricted`, 0/2+ blocks 422); `readLoopBody` accepts 20,000-char JSON payload (`256<<10`); `POST`/`PUT /v1/topics/{task_id}/loops` with `prompt_doc` validates at save, rejects invalid/locked/missing doc, rejects both `prompt` and `prompt_doc`, allows pausing broken-doc loop; `loopSend` fetches fresh prompt at fire time (edit doc -> next fire sends updated block without re-saving loop), preserves `topicLoopPromptMark`, skips broken doc without incrementing `fires_in_hour`, skips when author lost `docs.read`; `TestTopicLoopPrompt20000PostsWhole` verifies 20,000 `"ä"` + 600 `"😀"` quote stays under `msg.MaxBodyBytes` and 16,000 `"😀"` (>60 KiB) is refused; `openapi.json` stays `jq -S` canonical. **Red control:** pass `store.WithHuman` inside `readPromptDoc` -> locked-doc test leaks prompt to agent and fails; skip `readPromptDoc` before `CountTopicLoopFire` -> broken-doc test burns hourly cap and fails. |
| **PD-4 CLI `spool doctree prompt` + `do_spl_orch_prompt_tick`** | 3 | PD-3 | `simple_coding` | `api/cmd/spool/{doctree.go,doctree_help.go,doctree_test.go,doctree_help_test.go}`; `orc/src/bash/run/{spl-desk-doctree.func.sh,spl-orch-prompt-tick.func.sh}`; `orc/src/bash/tests/{spl-desk-doctree.tst.sh,spl-orch-prompt-tick.tst.sh}` | `go test ./cmd/spool/...` + `bash csi-spl-orc/src/bash/tests/spl-desk-doctree.tst.sh` + `spl-orch-prompt-tick.tst.sh`: `spool doctree prompt <doc>` calls `/v1/workspace/doctree/{doc}/prompt` and prints only the extracted block (refuses 8-hex short id in `do_spl_desk_doctree`, surfaces 422 reason on stderr); `do_spl_orch_prompt_tick` invokes `DOCTREE_ARGS="prompt $doc"` and refuses empty/broken export without sending. **Red control:** revert `spl-orch-prompt-tick.func.sh` to `DOCTREE_ARGS="export $doc"` -> test asserting `prompt` verb fails. |
| **PD-5 WUI `PromptSourceField` + loop dialog + 20k cap + i18n** | 3 (parallel with PD-4) | PD-3 | `simple_coding` + `do_spl_lang_review_gct` | `wui/src/utils/{prompt-doc.mjs,prompt-doc.d.ts,topic-loops.mjs,topic-loops.d.ts,spool-client.mjs,spool-client-lazy.mjs,spool-client-mock.mjs}`; `wui/src/components/{PromptSourceField.vue,TopicLoopsDialog.vue}`; `wui/i18n/locales/*.json` (19 files); `wui/tests/unit/{prompt-doc.test.mjs,topic-loops.test.mjs}` | `pnpm run typecheck`, `pnpm run test:unit` (`prompt-doc`, `topic-loops` 20,000 ok / 20,001 `err_prompt_long` / >60 KiB byte error, `i18n-parity`, `i18n-untranslated`, `i18n-no-raw-text`, `cleancode`), `do_spl_lang_review_gct` across all 19 locales. **Red control:** cap back at 8000 -> `topic-loops.test.mjs` 20,000 case fails; raw string in `PromptSourceField.vue` -> `i18n-no-raw-text.test.mjs` fails. |
| **PD-6 WUI `ai-prompt-doc.ts` migration** *(conditional on OQ3 A)* | 3 (parallel with PD-4, PD-5) | PD-3 | `simple_coding` | `wui/src/utils/{ai-prompt-doc.ts,msg-ai-run.ts}`; `wui/tests/unit/msg-ai-actions.test.mjs`; `wui/tests/e2e/msg-ai-actions.test.mjs` | `pnpm run typecheck`, unit + e2e `msg-ai-actions`: reads via `GET /v1/workspace/doctree/{doc}/prompt` (prompt block only, no human sections), refuses 0/2+ block doc and posts nothing. **Red control:** return whole doc markdown -> assertion that human notes are absent from posted prompt fails. |
| **PD-7 WUI E2E** | 4 | PD-5 | `tests` | `wui/tests/e2e/{topic-loops-dialog.test.mjs,prompt-docs.test.mjs}` | `BASE_URL=<generated bundle> pnpm run test:e2e`: textarea `maxLength === 20000`; create loop with valid Qto doc link -> preview shows title + saves + row links doc; paste 0-block / 2-block / missing / locked doc -> inline refusal reason shown, Save blocked; edit switches cleanly between Qto doc link and typed prompt. **Red control:** drop `prompt_doc` error render in `PromptSourceField.vue` -> invalid-doc e2e fails. |
| **PD-8 `/prompts` namespace seed + starter library + help** | 5 | PD-3, Spec 137 `NS-2` | `simple_coding` + `specs_and_docs` | Seed action / migration for `/prompts` namespace + starter docs (§6.2); `csi-spl-doc/specs/200-prompt-docs/spec.md` (row status); `csi-spl-doc/doc/help/{docs.md,index.md}` (or new `prompt-docs.md`) + `wui/src/public/help-md/*.md` (`sync-help.mjs`) | Seed idempotence test (second run creates zero duplicates; every seeded doc passes `promptdoc.Extract` with 1 block); `do_check_dist_hygiene`, `do_check_fleet_rules_drift`, `help-sync.test.mjs`. **Red control:** break one seeded doc to 2 fences -> seed self-check test fails. |

**Coordination with unbuilt sibling rows:**
- **Spec 182 channel loops (`C2a`, `C2b`, `C3`):** when built after `PD-2`/`PD-3`/`PD-5`, reuse `s.readPromptDoc`, `PromptDocID`/`PromptDocFS`, and `PromptSourceField.vue` directly.
- **Spec 187 scheduled tasks (`S5`, `S7`, `S8`):** when built after `PD-2`/`PD-3`/`PD-5`, `S5` calls `s.readPromptDoc` on `TaskActionSpec.PromptDocID`, `S7` validates `action_spec.prompt_doc`, and `S8` mounts `PromptSourceField.vue`.

---

## 8. Open Questions for the Owner

1. **OQ1 — Upper bound for typed & extracted prompts** (owner msg `d330bd57`: *"bigger than 8000 chars at least 20 000"*):
   - **(A, Recommended)** **20,000 characters** (with a **60 KiB UTF-8 byte ceiling** so every fired prompt stays under `msg.MaxBodyBytes = 64 KiB` without breaking existing box `spool` binaries), applied uniformly to topic loops, channel loops, and Spec 187 scheduled tasks (`TaskPromptMax`: 4000 -> 20,000).
   - **(B)** **32,000 characters** (still capped at 60 KiB UTF-8 bytes; fits 32k ASCII or ~30k 2-byte UTF-8).
   - **(C)** Raise `msg.MaxBodyBytes` from 64 KiB to 128 KiB as well (requires a coordinated box `spool` binary rollout before >64 KiB messages can be sent).
2. **OQ2 — Seeding the `/prompts` namespace:**
   - **(A, Recommended)** Seed a `/prompts` namespace (`readers: workspace`, `publish: none`) automatically in every new and existing workspace (once Spec 137 `NS-2` lands) with the generic starter prompt docs (§6.2 items 2–9), while `t1`'s fleet-specific prompts stay in `t1`'s `/prompts/sys`.
   - **(B)** Create `/prompts` in `t1` first and let other workspaces create `/prompts` on demand.
3. **OQ3 — Migrate "Check report status" (`ai-prompt-doc.ts`) to the `Prompt` fenced-block reader now?**
   - **(A, Recommended)** Yes (`PD-6`), right after wrapping the existing `'Status check prompt - spool-hub (generic)'` doc in `## Prompt` + one fenced code block so there is zero downtime.
   - **(B)** Keep `ai-prompt-doc.ts` exporting the whole doc for now and migrate later.
4. **OQ4 — Allow loops and scheduled tasks to reference repo docs (`fs=repo`, `/workspace/docs/repo?doc=<uuid>`)?**
   - **(A, Recommended)** Yes — allow both `fs=workspace` (default) and `fs=repo`, so shared generic prompts in the repo tree can be referenced directly without copying them into every workspace.
   - **(B)** Workspace docs only (`fs=workspace`); each workspace uses its own copy under `/prompts`.
5. **OQ5 — Behaviour when a linked prompt doc becomes invalid (deleted, locked, or edited to 0 or 2+ blocks) after a loop was saved:**
   - **(A, Recommended)** Skip firing without burning the hourly cap, log the structured error, and show the exact error inline on the loop row in the dialog (while Spec 187 scheduled tasks record a `failed` run and pause `failing` after 5 consecutive failures).
   - **(B)** Also auto-pause the loop after 5 consecutive prompt-doc failures and send one notice to the loop's author.
6. **OQ6 — Which documents count as prompt docs (§6.3, SPL-8920)?** Built: the folder `/prompts/sys` and all under it, which holds every `t1` doc a seed reads (the `qto-docs.tsv` rows of spec 137 §10.7 and doc `3541a7ca` of SPL-8819). Wider choices: the whole `/prompts` folder, or every document a seed, loop or scheduled task links.
7. **OQ7 — May a workspace's own admins change its system prompts, or only `t1`'s admins?** Built: the admins of the document's own workspace (for the fleet prompts, the admins of `t1`).

---

<!-- version: 0.2.0 · updated: 2026-12-21 · last-edit: 2026-12-21T19:30:00Z -->
