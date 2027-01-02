# Spec 212: Message-Level Tags and Issue-ID Auto-Tagging

**Status**: Draft for owner review
**Issue**: `SPL-8760` (Epic: `SPL-23`)
**Spec number**: `212` (claimed via `do_spl_numbered_id_check NUMBERED_ID_CMD=next`)
**Builds on**: [196 topic tags](../196-topic-tags/spec.md) (`topic_tags`, `topic_tag_links`, `topic_tag_stamps`, `NormalizeTopicTag`, tag-chip UX, `tag:` search), [039 spool issues](../039-spool-issues/spec.md) (workspace issue keys, issue modal Discussion tab), [197 universal search](../197-universal-search-results/spec.md), [209 Views](../209-wui-views-section/spec.md).

---

## 0. Decision: New spec `212-message-tags` vs amending `196-topic-tags`

This work is placed in a **new spec folder (`212-message-tags`)** rather than amending `196-topic-tags`:

1. Spec 196 already covers `T1..T9` plus two deltas (`v0.5`, `v0.6`), and its decided rows must remain untouched:
   `wc -l csi-spl-doc/specs/196-topic-tags/spec.md` -> 863
2. Message-level tags introduce a new object unit (`msg_id`), automatic content-derived tagging on message write and edit with strict parse-boundary and cross-workspace isolation rules, cross-topic message-card filtering inside the discussion view, and mirrored comment entries in the issue modal's Discussion tab (spec 039).
3. Spec 212 reuses spec 196's tag tables (`topic_tags`, `topic_tag_links`, `topic_tag_stamps`), normalisation (`NormalizeTopicTag`), chip styling, and `tag:` search infrastructure without duplicating them.

---

## 1. Owner's words (HUM-10, t1 `6e0c6a0c`, verbatim) and scope

- msg `124324d7-be5e-4b1e-93b0-af840c282a8f`: *"tags filtering in the topics's msgs"*
- msg `f9e9d3d0-fe47-4cb8-8ea7-ab1d0596ddff`: *"from now one each msg card when mentioning an workspace issue-id should add this msg ID as a msg card tag"*
- msg `a14da2d7-0142-4aa8-a99c-05f69e5a87d4` (form `a96d7a2e`): *"Answer: C — Something else: I describe it here"*
- msg `1f35bf82-1566-46ee-9957-17e740a87387`: *"we have to add the capability to add tags on the msg level as well , but the ui for this later on , the first way to add the tags will be to add them automatically when the issues-id is in the content of the msg card"*
- msg `e0410b8d-36f6-4763-a8fd-5fe41e395084`: *"And the tags will be show on the current tags place , but when one clicks on that tag ONLY the msg cards having this tag will be shown in the discussion , all of the rest of the tags which do not have will not be shown , and if there are multiple topics sharing the same issue id in their content all of them should be shown"*
- msg `ee338bf5-d3b0-4e12-84e5-6bafc2ed2aed`: *"so in a way those issues-id based tags should work almost the same as the current tags of the topics , but will filter all of the msg catds which do not have them in their content"*
- msg `a30f3118-d2b2-44cc-91e9-adb5d262635d`: *"in this way the users will be able to filter only card msgs for certain issues only by iltering them"*
- msg `9b37ec8e-948c-4f88-a2d7-d0de1613c86b`: *"also eahc card msg having the issue-id will be shown in the same chronological order in the issues discussion place"*
- msg `82052619-6b1a-4b77-953c-3a13865682b6`: *"as comments in the issues modal diaglog here"* (screenshot of the `SPL-8760` issue dialog, Discussion tab showing `"No comments yet."` above the Comment box).

### Scope and readings

1. **General message-level tags (base)**: Storage and API support arbitrary normalised tags on any single message (`msg_id`), not only issue keys.
2. **Manual message-tag UI comes later**: Adding or editing tags on a message by hand in the UI is deferred to a later build row (`M5`), not built now.
3. **First tag source built now**: Automatic tagging when a valid workspace issue id appears in a message card's content.
4. **Reading of *"this msg ID"* (`f9e9d3d0`)**: Read as **the mentioned workspace issue id** (e.g. `SPL-8760` -> tag slug `#spl-8760`), not the message's own UUID. This matches `ee338bf5` (*"those issues-id based tags"*) and `a30f3118` (*"filter only card msgs for certain issues"*). The alternative is placed in Section 7 (Q1).
5. **Reading of *"all of the rest of the tags which do not have"* (`e0410b8d`)**: Read as **all of the rest of the message cards that do not carry that tag** are hidden; only the matching cards remain shown.

---

## 2. What exists today

- **Global tag tables** (`csi-spl-rdb/src/sql/postgres/spool-hub/0328_topic_tags.sql` and `0383_global_tags_docs_events.sql`): `topic_tags` holds the workspace's canonical NFC lowercase slugs; `topic_tag_links` links `(tenant_id, task_id, tag_id)` with `kind IN ('topic', 'doc', 'event')`; `topic_tag_stamps` holds per-object lock and delta timestamps.
  `grep -c "topic_tag_links" csi-spl-rdb/src/sql/postgres/spool-hub/0383_global_tags_docs_events.sql` -> 11
- **Topic tag UI**: `TopicTagsBar.vue` sits in `.topic-head__row2` of `csi-spl-wui/src/components/TopicPane.vue` and `csi-spl-wui/src/components/LiveTopicPane.vue`. `csi-spl-wui/src/components/MessageCard.vue` renders read-only tag chips (`data-testid="topic-tag-chips"`) on topic cards (`is_parent !== 0`).
  `grep -c "topic-tag-chips" csi-spl-wui/src/components/MessageCard.vue` -> 1
- **Issue-key linkification in WUI**: `csi-spl-wui/src/utils/issue-key-links.mjs` (`keyRe` at line 38, `PROTECT_RE` at line 30, `linkifyIssueText` at line 82) already converts `<PREFIX>-<n>` in message bodies into `/issues?issue=<KEY>` links while leaving fenced code blocks, markdown links, bare URLs, another workspace's prefix, and keys past `last_number` as plain text.
  `grep -c "export function linkifyIssueText" csi-spl-wui/src/utils/issue-key-links.mjs` -> 1
- **Issue modal Discussion tab**: `csi-spl-wui/src/pages/issues.vue` (`#issues-talk-panel-discussion`) renders `comments` as `MessageCard` components above the Comment box (`data-test="issues-comment-input"`).
  `grep -c "issues-comment-empty" csi-spl-wui/src/pages/issues.vue` -> 1
- **Views (spec 209)**: `csi-spl-doc/specs/209-wui-views-section/spec.md` reads `topic_tags` via `GET /v1/view/topic-tags?kinds=all` and runs `tag:<slug>` searches. Message-level tags reuse the same `topic_tags` and `topic_tag_links` store, so Views requires no second tag store.

---

## 3. Store, RLS, and lifecycle

### 3.1 Schema extension (forward-only migration)

Claim the next migration number with `do_rdb_migration_next`:

1. Widen `topic_tag_links_kind` on `topic_tag_links`:
   `kind IN ('topic', 'doc', 'event', 'message')`.
   For `kind = 'message'`, `task_id` holds `messages.msg_id`.
2. Widen `topic_tag_links` primary key to `(tenant_id, task_id, tag_id, kind)` (from `(tenant_id, task_id, tag_id)` in `0328_topic_tags.sql`), and give a message its own lock row in a new table `message_tag_stamps (tenant_id, msg_id, updated_at)`, primary key `(tenant_id, msg_id)`, foreign key to `messages` `ON DELETE CASCADE`, the `tenant_scope` + `operator_scope` policies and the restrictive `channel_scope` policy of `message_labels` (rdb 0361). `topic_tag_stamps` keeps its key.
   Why: cards stored with `msg_id = task_id` (`public_notice.go`, `issue_backlog.go`, `fleet_tokens.go`, and message-rooted topics in `live.ts`) must be able to hold the same slug as both a `kind = 'topic'` tag and a `kind = 'message'` tag in either order without PK collision, and a message's stamp lock must not contend with or delete the topic's stamp row.
   Why a table, not a `kind` on `topic_tag_stamps` (as this item first read; changed by the dispatch holder, msg `02eeae16`, in row M1): a stamp key of `(tenant_id, task_id, kind)` leaves the hub that still runs while wf 20 applies the migration with an `ON CONFLICT (tenant_id, task_id)` upsert that has no arbiter, so every topic or doc tag write of that revision fails (`42P10`) until the roll. The link key has no such upsert (only `ON CONFLICT DO NOTHING`), so it takes the `kind`.
3. Add a `source` column on `topic_tag_links` with a constant default (catalogue-only, zero table rewrite):
   `source text NOT NULL DEFAULT 'manual' CHECK (source IN ('manual', 'auto_issue', 'auto_issue_backfill'))`.
   Why: when a message is edited and an issue key is removed from its body, only `source IN ('auto_issue', 'auto_issue_backfill')` links for that `msg_id` are reconciled; any `source = 'manual'` link added via the API or future `M5` UI is untouched.
4. Add a partial/composite index on `topic_tag_links (tenant_id, kind, tag_id, task_id)` so message-tag lookups and issue-comment mirrors do not scan topic/doc/event rows.
5. Keep existing `topic_tags`, `topic_tag_links`, and `topic_tag_stamps` `FORCE ROW LEVEL SECURITY` policies (`tenant_scope` + `operator_scope`) and `change_stamp` triggers unchanged. Every topic/doc/event query continues to filter `kind = 'topic'` (or its own kind), and every link write passes `kind` explicitly; a message's writes lock `message_tag_stamps`. The `issue_tags_sync` trigger (rdb 0371) follows this rule since rdb 0427 (SPL-9346): removing a label from an issue takes only the `kind = 'topic'` link, so a message whose `msg_id` is the issue's `task_id` keeps its own tag of the same name.

### 3.2 Normalisation, cap, and lock order

- **Normalisation**: All message tags (manual and auto-extracted) pass through `store.NormalizeTopicTag` (spec 196 2.3: NFC, trimmed, leading `#` stripped, lowercase, whitespace/dash runs collapsed to `-`). An issue key `SPL-8760` becomes slug `spl-8760`.
- **Cap**: At most 10 tags per message (`kind = 'message'`), matching spec 196 2.3. Auto-extraction takes distinct valid issue keys in first-appearance order up to the remaining capacity after any `manual` tags on that message.
- **Lock order**: All tag writes, edit reconciliations, and orphan prunes follow spec 196 2.3 lock order (the `message_tag_stamps` row for `(tenant_id, msg_id)` locked first—isolated from the topic's `topic_tag_stamps` row even when `msg_id = task_id`—then `topic_tags` rows in `tag_id` order with `FOR UPDATE` before orphan deletion).

### 3.3 Write, edit, delete, and who sees the tag

- **New messages ("from now on")**: On message insert (human WUI post, `spool send`, MCP `spool_send`, or hub `POST /v1/messages` — **agents' messages too**), the hub extracts valid workspace issue keys from `body` and writes `kind = 'message', source = 'auto_issue'` links in the same transaction under the message's `message_tag_stamps` lock. Because `topic_tag_links` keys on `kind` and a message's lock row is its own, a `msg_id = task_id` card that already holds `kind = 'topic'` tag `spl-N` succeeds and keeps both links (and the reverse order also succeeds). Existing messages written before the deploy are tagged once by the back-fill of row `M2b` (section 7, D2): every non-archived message, archived ones skipped.
- **Edits**: On `ApplyEdit`, the hub re-extracts issue keys from the new `body`, adds newly mentioned keys (`source = 'auto_issue'`), deletes `source IN ('auto_issue', 'auto_issue_backfill')` links whose key is no longer present (keeping `source = 'manual'`), updates `message_tag_stamps`, and prunes orphaned `topic_tags`.
- **Deletes / Archives / Channel moves**: Deleting a message (`DeleteMessage`) removes its `kind = 'message'` links and its `message_tag_stamps` row and prunes orphan `topic_tags`; `DeleteTopic` removes `kind = 'topic'` for `task_id` and `kind = 'message'` for the topic's messages. The message part is one statement-level `AFTER DELETE` trigger on `messages` (`message_tags_drop`, rdb 0423) plus the stamp's foreign-key cascade, so every writer that deletes a message (the retention sweep and a channel move's `<SRC>` delete too) drops its tags. Channel move (`csi-spl-api/src/go/spool-hub-api/internal/channelmove/catalogue.go`) includes `@msgs` in `topic_tag_links` `rewrittenTables` so reply/message tags are relinked to `<DST>` rather than left behind in `<SRC>`. Archived topics/messages keep their links in DB but are excluded from live views unless archived views are explicitly requested; the `M2b` back-fill writes no links for them (section 7, D2).
- **Visibility & RLS (who sees the tag)**: A caller (human or agent) sees a message's tags, filtered message cards, and mirrored issue-dialog comments **only** if they pass the read door (`canReadTopic` / `readerDoor`) for that message's topic (`messages.task_id`) in that `tenant_id`. Messages in private channels the caller is not a member of, DMs the caller is not a party to, or box-locked / demo-moderated topics are never returned and never counted.

---

## 4. Issue-key extraction and parse boundary rules

### 4.1 Which keys count

A token in a message body produces an `auto_issue` tag **if and only if** all of the following hold:

1. **Workspace prefix match**: The prefix matches the workspace's own configured issue prefix (from `issue_counters` for `tenant_id`, case-insensitive on input, stored as lowercase slug).
2. **Exists in this workspace & not deleted**: A row exists in `issues` with the same `tenant_id`, matching key, and `deleted_at IS NULL`.
   - An issue key belonging to **another workspace** (even with the same prefix, or a foreign prefix like `CSI-35` in `t1`) is **never** tagged and **never** leaked.
   - A **deleted issue** (`deleted_at IS NOT NULL`) is **never** tagged. If an issue is soft-deleted later, its `source IN ('auto_issue', 'auto_issue_backfill')` links are removed (keeping `source = 'manual'`) and orphan tags pruned.
   - An uncreated or out-of-range number (e.g. `SPL-999999`) is **never** tagged.
3. **Not inside protected ranges**: Fenced code blocks (```` ```...``` ````), markdown links (`[text](url)`), and bare URLs (`https://...`, `http://...`, `www....`, e.g. `https://spool-hub.ai/issues?issue=SPL-12`) are skipped. Inline code spans are skipped *unless* the entire inline span is a single issue key (e.g. `` `SPL-12` `` counts, matching `csi-spl-wui/src/utils/issue-key-links.mjs:115`, whereas `` `git commit -m "SPL-12"` `` does not).

### 4.2 Boundary regex and test table

Because extraction finds tokens inside prose rather than matching a whole string, the pattern is not `^...$` anchored; instead it enforces strict left/right boundary assertions (matching `keyRe` in `csi-spl-wui/src/utils/issue-key-links.mjs:38`):

```text
(?<![0-9A-Za-z_\-/.#@])<PREFIX>-[1-9][0-9]{0,8}(?![0-9A-Za-z_\-/@]|\.[0-9A-Za-z])
```

Note the `[1-9][0-9]{0,8}` rule: leading-zero numbers like `SPL-012` do not match, and `SPL-12` never partially matches `SPL-123`.

| Case | Input | Expected extracted keys (workspace prefix `SPL`, `SPL-12` & `SPL-123` exist) |
|---|---|---|
| Exact key | `See SPL-12 for details` | `["spl-12"]` |
| Boundary `SPL-12` vs `SPL-123` | `SPL-123 and SPL-12` | `["spl-123", "spl-12"]` |
| Prefix neighbours | `XSPL-12 1SPL-12 foo/SPL-12 @SPL-12` | `[]` |
| Suffix neighbours | `SPL-12a SPL-12_bar SPL-12.js SPL-12-foo` | `[]` |
| Trailing punctuation | `Done (SPL-12). Also SPL-12, SPL-12:` | `["spl-12"]` |
| Digits / leading zero | `SPL-012 SPL-12abc` | `[]` |
| Empty body | `""` | `[]` |
| Quotes inside quotes | `"see \"SPL-12\"" and 'SPL-123'` | `["spl-12", "spl-123"]` |
| Trailing newline | `"SPL-12\n"` and `"SPL-12\r\n"` | `["spl-12"]` |
| Code fence / URL | ```` ```\nSPL-12\n``` https://x/SPL-12 ```` | `[]` |
| Standalone inline code | `` `SPL-12` `` vs `` `fix SPL-12 now` `` | `["spl-12"]` vs `[]` |

### 4.3 As built (row M2, SPL-8921)

**What is tagged, and when**

- The extractor is `issueKeysIn` (`csi-spl-api/src/go/spool-hub-api/internal/store/message_issue_tags.go`), the table above as `TestIssueKeysInBoundaryTable`. Go's regexp has no look-around, so the 4.2 boundaries are checked on the bytes next to each match (`issueKeyBounded`); the protected ranges are the WUI linker's `PROTECT_RE`, plus an unclosed fence to the end of the body.
- Write: `InsertMessage` / `InsertMessageSent` reconcile in the insert's own transaction, but only for a body that has a letter or digit, a dash and a digit from 1 to 9; every other body keeps the one-batch round trip and takes no new lock. Edit: `applyEditTx` (so `ApplyEdit` and a merge) reconciles in its transaction, always, so a key that left the body loses its `auto_issue` or `auto_issue_backfill` link. Manual links stay, a manual link of a wanted key included.
- A channel copy (`mirror_of`) is a message of its own: it is tagged on its own write (`InsertMirrored`), and the edit that follows to it reconciles it too.
- Soft delete: `DeleteIssue`, `DeleteIssueCascade` and the topic and channel deletes' follow (`followDeleteTx`) drop the issues' automatic links in their transaction and prune the tags nothing links. An undeleted issue gets its tags back only on the message's next edit or by the `M2b` back-fill.

**No tag of a deleted issue stays, whichever commits first** (Postgres). The write or edit reads the live issues `FOR SHARE` and holds them to its commit. A delete is an `UPDATE` of `deleted_at`, which waits for `FOR SHARE` (not for `FOR KEY SHARE`), and drops the links after that stamp, so it sees every write it waited for. A write that comes second waits for the delete and reads the issue as deleted.

**Deadlocks: one mechanism, a bounded retry** (`deadlock_retry.go`). A message write holds the message, the month's counter, the issues, the tag stamp and the tags; a delete holds the same rows from the other end, some of them through triggers and foreign keys. Two rounds of a lock order kept by hand on each path each missed a path. So no order is kept: Postgres ends one transaction of a circle (`40P01`), and that one, rolled back whole, runs again from its start, at most 5 runs in all. A second run first takes one advisory lock of the workspace, with nothing in hand, so the calls that ended each other go one at a time and do not meet again. Two forms run again without that lock: a send whose body can hold no key, and a statement or issue creation that opens its own scope (`queryRowTenantRetry`, `CreateIssue`).

- Why not that advisory lock on the first run too: every send that names an issue would wait for every other one until its commit, and for a whole channel's delete, each holding a pool connection; and the lock breaks circles only between those who take it, so issue updates, manual and topic tags and the retention sweep (many workspaces at once) would each have to remember it. The retry costs nothing without a deadlock, and with one the `deadlock_timeout` (1 s by default) once.
- One circle is prevented, because it closed every time the two met: the stamp's lock (`messageTagLock`) takes the message `FOR KEY SHARE` before it inserts the first stamp row. Its foreign key took that lock after the insert, against an edit, which holds the message and then asks for the stamp.
- Covered: every function of the store that opens a transaction and writes a tag, locks or stamps an issue, or deletes messages. `TestDeadlockRetryCoversEveryPath` reads the source and fails on one that is neither retried nor listed with a reason.
- Safe to run twice: a run's writes are rolled back with it, and each closure sets its answer afresh. The issue cascade, the topic pause and the visitor retention reset theirs first; the epic's close passes a deadlock on in place of answering it as a failed cascade. `STORE_TX_TWICE=1` makes every retried transaction of the store's tests run twice.
- Not covered, and as before: the operator-run channel move and copy (their counters add up over a run; a failed batch is applied again from the journal), and the writes of calendar entries, calendar tags and documents, whose triggers write and prune tags (rdb 0383). One of those may be the transaction Postgres ends, and then answers the error.

### 4.4 As built (row M2b, SPL-9439): the back-fill of the older messages

One pass per workspace, `store.BackfillIssueTags` (`message_issue_tags_backfill.go`), run by `spool message-tags-backfill` on the hub DB; no route reaches it. It uses 4.2's extractor, 3.2's cap and 4.3's order of locks and deadlock retry.

- **What it reads**: the keys `(ts, msg_id)` of the workspace's messages once, then 500 messages per transaction in that order. A message is skipped when the lists hide it as archived (`archivedHideSQL`): its own row, a row of its topic or of its parent topic, or the lobby card whose thread it is in. A message written meanwhile is tagged by its own write.
- **It only adds.** No link goes or changes its source; a message at 10 tags gets none. A second run adds no link, no tag and no stamp; it still takes the row locks.
- **An edit or an issue delete at the same moment**: the messages that name an issue are held `FOR SHARE` before their body is read for good, so an edit under way is waited for and a later one waits and then sees the links. The issues are held as in 4.3.
- **Undo**: `store.UndoIssueTagBackfill` deletes the links with `source = 'auto_issue_backfill'`, 500 per transaction (and the rest of the last message's), the `message_tag_stamps` rows of messages left with no tag, and the tags nothing links.

How to run it, from `csi-spl-orc` (`ENV=prd` only with the owner's go):

| step | command |
|---|---|
| count, write nothing | `ENV=<env> WORKSPACE=<id> ./run -a do_spl_message_tags_backfill` |
| start | the same with `DRY_RUN=0` |
| stop | Ctrl-C: the batch in hand is rolled back, the last line prints `MESSAGE_TAGS_AFTER=<ts>,<msg_id>` |
| resume | the start command with that `MESSAGE_TAGS_AFTER`, or without it from the start |
| undo | `MESSAGE_TAGS_CMD=undo`, a count; with `DRY_RUN=0` it deletes. Stopped, run it again |

**Load**, measured on a local Postgres 16.6 (n = 3; 20001 messages of 1.3 KB, one in four names two issues; `BACKFILL_LOAD=20000`, `TestIssueTagBackfillLoad`): a dry run 2.1 to 2.5 s; a run 5.2 to 5.8 s for 41 batches, the slowest batch 0.21 s; a second run, which adds nothing, 4.3 to 5.4 s; the undo of its 10000 links 0.6 to 1.0 s. One connection, one batch at a time. While a batch is open, an edit of a message in it that names an issue, and an update of an issue it names, wait for its commit; reads and new messages do not. Over the Cloud SQL proxy each batch adds about 13 round trips, which this did not measure. A batch that writes moves the workspace's change stamp once, so the next view read is not answered `304`.

---

## 5. Hub API, search, and WUI behaviour

### 5.1 Hub API & live frames

- **Message tags CRUD (base capability)**:
  - `GET /v1/messages/{msg_id}/tags` returns `{"tags": [{"slug": "...", "source": "auto_issue|auto_issue_backfill|manual"}]}` (read door on message's topic; `404` otherwise).
  - `POST /v1/messages/{msg_id}/tags` `{"tag": "..."}` and `DELETE /v1/messages/{msg_id}/tags/{slug}` (session + `notes.send` + billing + demo check + read door; `400 bad_tag`, `404 not_found`, `409` if attempting to delete an `auto_issue` tag directly).
- **Filtered message reads**:
  - `GET /v1/topics/{task_id}/messages?tag=a,b` (optional filter on topic messages) and `GET /v1/view/messages?tag=a,b` (cross-topic filtered message cards across all readable topics in the workspace, ordered chronologically `ts ASC, msg_id ASC`, OR-combined: a card is returned when it carries any of the given tags (section 7, D3), max 10 tags).
  - Each returned message carries `tags: [...]` (slugs) and, on cross-topic reads, `topic_title` and `channel` so the WUI can label its source topic.
- **Issue Discussion tab feed (new route)**:
  - `GET /v1/issues/{ref}/comments` (new hub route, replacing `getTopic(issue.task_id)` in `useIssueComments.ts`) returns the issue's own comments merged in chronological order (`ts ASC, msg_id ASC`) with all readable `kind = 'message'` cards tagged with `lower(issue.key)`, deduplicated by `msg_id` so one message never appears twice (an issue-topic comment that mentions its own issue key is kept once as a native comment, not duplicated as a mirror).
  - Mirrored entries carry `mirrored: true`, `source_task_id`, `source_topic_title`, `source_channel`. They are **read-only mirrored entries** (not copied as real comment rows), so edits/deletes on the source message update the feed automatically and private-channel RLS is never bypassed.
- **Issue feed as built, row M4 part (a)** (SPL-9441; `csi-spl-api/src/go/spool-hub-api/internal/hub/issue_comments.go`, `internal/store/issue_comments.go`):
  - `GET /v1/issues/{ref}/comments` answers `{key, task_id, messages, next}`. Each message is a topic read's message; `mirrored`, `source_task_id`, `source_topic_title` and `source_channel` are on a mirrored one only. `source_channel` is `""` for a DM; `source_topic_title` is `<KEY> <title>` in another issue's topic, else the first line of the topic's first message this reader may read, `""` in the lobby.
  - It pages as `GET /v1/view/topics/{task_id}` does: `limit` (default 50, at most 200), `after`, `order=desc` with `before`, and `next`. The order is `(received_at, msg_id)`, the order and cursor of every topic read, not the envelope's `ts`.
  - The read doors are in the store's statement: a private channel, a DM, a hidden message, and a topic that touches a box locked to someone else. So nothing left out shortens a page or is named by `next`. The box lock takes the issue's own topic too, as its topic read does.
  - Any tag of the issue's key mirrors a message, a manual one included. An archived message or topic is not mirrored. An archived issue answers; a deleted or missing one is `404 not_found`.
- **Live WS frame**:
  - `message_tags` `{ tenant_id, task_id, msg_id, tags }` fanned out through `fanoutTopic` (only to sockets allowed to read `task_id`).
- **As built in row M1** (`csi-spl-api/src/go/spool-hub-api/internal/hub/message_tags.go`):
  - The read door is both: `canReadTopic` on the message's `task_id` (so the box owner lock, spec 025 row B5, hides it) and the per-message `messageDoor` (a DM inside a topic, a hidden message). Every refusal is `404 not_found`, as for a missing id.
  - `GET` needs a member session, as `GET /v1/messages/{msg_id}/labels`; an agent reads no message tags through this route in M1.
  - `POST` and `DELETE` answer `{msg_id, task_id, tags, added|removed, set_by, set_at}`; a `POST` writes `source = 'manual'`; a `DELETE` of an automatic tag is `409 auto_tag`.
  - `tags` in the answers and in the frame are `[{slug, source}]`, sorted by slug, `[]` for none.
- **As built in row M3, the hub half** (SPL-9440, `csi-spl-api/src/go/spool-hub-api/internal/hub/message_tag_reads.go`, store `internal/store/message_tag_reads.go`):
  - `tags` (slugs, sorted) is on each message of every stored-message read of the view: a topic, the inline `per_topic=` messages, the DM pointers, the archive. An untagged message omits the key, as `reactions` does. They ride the batch that already reads the deliveries: one more statement per page, no round trip, none per message (`TestMessageTagReadsQueryCount`).
  - `GET /v1/topics/{task_id}/messages` without `tag=` answers as `GET /v1/view/topics/{task_id}`, with the same parameters.
  - Both filtered reads are oldest first by `received_at, msg_id` (the order and the `after=` cursor of a topic read, in place of `ts`), `limit=` 50, at most 200. No tag on `/v1/view/messages`, an empty or a bad one: `400 bad_tag`, on both routes also a `tag=` that is not valid URL encoding (`%ZZ`, a bare `;`), which would else read as no filter; more than 10 distinct: `400 too_many_tags`; `order=desc`: `400 bad_json`.
  - Across topics each message also names `topic_title`, `channel` (`""` = a DM) and `task_id`. The title is the issue's key and title in an issue's topic, else the first line of the first message of the topic that this reader may read, `""` in the lobby.
  - Both doors are in the store's statement: the message's (a DM's ends, the channel's members, no message a moderator hid) and the topic's (none that touches a box locked to someone else; in the lobby only the message itself). So a page is never short and `next` never names a message left out.
  - The page probes each message that carries the tag by key, then its topic once for the lock and the archive, with full scans off for the statement: its cost follows the tag, not the workspace, whatever the planner's statistics say (`TestTaggedMessagesPlan`).
  - Across topics archived messages and topics are left out; one topic still answers while archived, as its plain read does.
  - A readable topic with no match is `200` with `[]`; a topic the reader sees no line of is `404`, whatever the tag.
- **Search (`tag:` and `issue:` in `/search`)**:
  - Extend `search.OpTag` (`tag:`) to also apply to `TypeMessage`, joining `topic_tag_links` (`kind = 'message'`) under the message read door.
  - Add `issue:<KEY>` operator in `search` grammar matching messages (and topics/issues) carrying that issue key tag/key, normalised and checked against the workspace.
- **Search as built, row M4 part (c)** (SPL-9441; grammar 1.13, `csi-spl-api/src/go/spool-hub-api/internal/search`, `internal/store/search.go`, `internal/store/search_postgres.go`; contract: `../003-spool-message-bus/contracts/search-v1.md` 3.2):
  - `tag:` finds messages by their own tags, automatic and manual. A topic's tag does not make its messages hits, nor a message's tag its topic.
  - `issue:<KEY>` finds the messages and the topics tagged `lower(KEY)` and the issue itself. The key's prefix is compared with the workspace's own inside the store's statement, so there is no extra read; a foreign key finds nothing, and a hand-typed tag such as `csi-35` stays reachable by `tag:` only. A value that is no key is `400 bad_query`.
  - The doors are the message section's own: private channel and DM in the statement, a hidden message and a box locked to someone else on the page. Agent-to-agent mail stays out unless the query asks for it, archived topics unless `in:archive`.
  - A scheduled task on new messages (spec 187) reads the message's tags, so `tag:`, `issue:` and `-tag:` work in its conditions. The tags are read only when such a task of the workspace asks for one, the workspace's prefix only for `issue:`. When a read fails, the tasks that need it do not fire (a log line says so); every other task does.
  - The search box offers `issue:` with an example; it does not list the workspace's keys.

### 5.2 WUI behaviour

- **Where tags show (`e0410b8d`, `ee338bf5`)**:
  - Message cards render their `#slug` chips in the card's existing tag-chips slot (`MessageCard.vue` `data-testid="topic-tag-chips"`), reusing spec 196's chip styling. Lift the `is_parent !== 0` gate for message tags and key message tag chips by `msg_id` (while topic tags remain keyed by `task_id` on `is_parent !== 0` cards).
- **Click behaviour**:
  - Clicking a message tag chip (e.g. `#spl-8760`) activates the **message-tag filter**:
    - In the open discussion, **only** message cards carrying that tag are shown; all other cards are hidden.
    - When multiple topics in the workspace have readable message cards carrying that tag, the filtered view displays the matching cards from **all** of those topics in chronological order, each showing a source-topic pill (`#channel · Topic title`) that navigates to that card in its topic.
    - With several tags picked, a card is shown when it carries **any** of them (OR, section 7, D3).
    - A filter bar at the top of the message list shows the active tag chip(s), a **Clear filter** button (and `Escape` shortcut) to restore the normal topic view, and an **"Open issue"** link when the tag corresponds to a workspace issue.
  - Clicking an inline `SPL-8760` link in the message body (`issue-key-links.mjs`) continues to open `/issues?issue=SPL-8760`.
- **As built in row M3, the web UI half** (SPL-9440):
  - A card of an open topic (and of a channel feed's own topic) shows the message's own `tags` from the topic read as `#slug` buttons in the `topic-tag-chips` slot (`data-testid="msg-tag-chip"`), the opening card too; a middle-pane topic card (`topicLink`) keeps the topic's tags only. Only a host that can show the filter opts in (`MessageCard` prop `msgTagChips`, passed by `TopicPane` and `LiveTopicPane` through `LiveFeed`, and by `MessageTagFilter` itself): the Issues page's comments and `BornTopics` show no message tag chip (their own tag view is row M4).
  - A click adds the slug to the filter (`stores/message-tags.ts`); `TopicPane` and `LiveTopicPane` then hide their feed and show `MessageTagFilter.vue`: the bar (each active `#slug` with its remove button and, when the slug is a key of this workspace's issue prefix, "Open issue"), a round `filter-x` Clear filter icon button (SPL-10484; `aria-label` from `message_tags.clear`, `title` from `message_tags.clear_hint`, 44 px phone touch target so it stays on the bar's line at 390 px), and the cards of `GET /v1/view/messages?tag=a,b` in the hub's order, each under its source pill `#channel · Topic title` (a DM says "Direct message") that opens the card in its topic, `/channel/<channel>?topic=<task_id>#<msg_id>` (a DM `/t/<task_id>#<msg_id>`). A chip on a filtered card adds its tag (OR). Show more pages with `next`.
  - The filter ends on Clear filter, `Escape`, a pill click, another topic, or closing the pane. `Escape` leaves it alone while a field, a menu or a dialog has focus, and while a menu, a picker, the phone status card or a modal dialog is open anywhere on the page, focus on the body included: that one owns the key. A pane clears the filter when it mounts too, so a topic never opens on a filter left on elsewhere.
  - Each read takes a new number and so does Clear; only the newest read writes its rows, `next`, loading or failure, so a slow read that answers after Clear and the same pick again, or a late second page, is dropped.
  - Each "Open issue" link is named for its key ("Open issue SPL-12": the link text plus the key), so two active issue tags read apart.
  - Not built: the live `message_tags` frame and a newly sent message are not merged into an open filter; the next pick or Clear + pick reads again.
- **Issue modal Discussion tab (`9b37ec8e`, `82052619`)**:
  - `csi-spl-wui/src/composables/useIssueComments.ts` loads the Discussion tab from `GET /v1/issues/{ref}/comments` (instead of `getTopic(issue.task_id)`), keeping `subscribe(issue.task_id)` and posting to `issue.task_id` unchanged; `csi-spl-wui/src/pages/issues.vue` (`#issues-talk-panel-discussion`) renders the merged, `msg_id`-deduplicated chronological list above the Comment box.
  - Each mirrored card shows its source topic pill (`#channel · Topic title`, linking to `/t/<task_id>#<msg_id>`) and omits edit/delete controls (editing/deleting happens at the source message).
  - `IssueDiscussions` (linked topics panel) remains unchanged: it links whole topics to an issue, whereas mirrored comments surface individual message cards mentioning the issue key from *any* topic.
- **Issue modal as built, row M4 part (b)** (SPL-9441; `csi-spl-wui/src/composables/useIssueComments.ts`, `src/utils/issue-comments.mjs`, `src/components/IssueCommentSource.vue`):
  - `loadComments` reads `getIssueComments(issue.key, { limit: 50 })` (`spool-client-lazy.mjs`, `GET /v1/issues/{ref}/comments?limit=50`), the same first window the topic read gave; the mirror fields are copied beside the view envelope, which does not carry them, and the rows pass `dedupeByMsgId` (`src/utils/issue-comments.mjs`, the first row kept, so a native comment wins); a live frame is added only when its msg_id is not listed yet, as before.
  - A mirrored card is read-only (round 1 W2): `MessageCard` with `editable` false (no Edit, Delete, merge, file removal, `e` key or double-click edit) and `mirrored` set, which also turns off the kind badge's picker (`KindBadge` `readonly`), Kind, Make it a task and Make an issue (menu, phone sheet and Shift + letter), the Add emoji button, the reaction chips, the phone sheet's Add emoji and the AI actions group. It keeps what only reads, copies or opens the source: Open, Copy link, Copy text, Export to PDF, Forward… and Add to note (each copies, the source is unchanged), and the phone sheet's Reply, which puts the caret in the issue's own Comment box. The topic actions (archive, delete topic, move, merge, loops, pause, select) and the swipes' archive and hide are not offered in the issue window to any card. The same message in its own topic has none of this: `mirrored` is set only here. The card has `data-mirrored="1"` and sits under an `IssueCommentSource` pill (`data-test="issues-comment-source"`, `#channel · Topic title`, `issues.comment_mirror_other` when both are empty) linking to `/t/<source_task_id>#<msg_id>`.
  - The reads are numbered (round 1 W1), as `IssueHistory.vue`'s are and as SPL-9244's guard does it: only the newest read writes the list, in its answer and in its error, and only while its issue is still the open one (`detail.task_id`); a reload for an issue the reader has left (a post that ends late) reads nothing, and a call with no issue (the window closed, a new issue started) ends the reads before it.
  - The Attachments section (SPL-9233, `useIssueFiles`) is not fed from this read: `readIssueFiles` reads the issue's own topic with `getTopic(issue.task_id, { limit: 200 })` and goes on with `getTopic(..., { limit: 200, after })` from that page's cursor, so the first page and its cursor are of one kind and a mirrored message's file is never listed as an attachment of the issue. The same read guard drops its late answer and its late error.
  - Live frames, the subscription and the post are unchanged: they follow `issue.task_id`, so an edit of a mirrored message shows on the next load of the tab.
  - The mock (`spool-client-mock.mjs` `mockIssueCommentFeed`) answers as the hub does: the issue topic's messages, then every message naming the key as a whole key (`mentionsIssueKey`), deduplicated, oldest first. Tests: `tests/unit/issue-comments.test.mjs`, `tests/e2e/issue-mirrored-comments.test.mjs` (1440 px and 390 px).
- **Manual message-tag UI (`M5`, later)**:
  - Not built in `M1..M4`. Later adds "Edit tags" to `MessageCard` menu (`msg-menu.mjs`) and an inline tag editor for `kind = 'message', source = 'manual'` tags.

---

## 6. Build rows (`M1..M5`, one small lane each)

All rows follow the repo's clean-code limits (`csi-spl-doc/doc/md/developer-guide.md` section 2.2) and land with red-then-green tests (`PRE_PUSH_TIER=full` for store/hub, unit + e2e + 19-locale GCT for WUI).

| Row | Scope | Key files | Depends on | Done test & Red control |
|---|---|---|---|---|
| **M1** | **Message-level tag storage + general API**: `rdb` migration (widen `topic_tag_links` PK to `(tenant_id, task_id, tag_id, kind)`, new `message_tag_stamps` (3.1 item 2), add `'message'` kind, `source` column, index), `store` CRUD + RLS + lock order + `DeleteMessage`/`DeleteTopic` cleanup + `channelmove/catalogue.go` (`@msgs` in `topic_tag_links` `rewrittenTables` so channel moves carry reply/message tags), `GET/POST/DELETE /v1/messages/{msg_id}/tags`, `message_tags` WS frame | `rdb/<NNNN>_message_tags.sql`, `api/internal/store/topic_tags*.go`, `api/internal/channelmove/catalogue.go`, `api/internal/hub/message_tags.go`, `openapi.json` | — | `PRE_PUSH_TIER=full`: add/remove/cap-10/RLS/cross-tenant/`fanoutTopic` read-door, plus `msg_id = task_id` card holding both `topic` tag `spl-N` and `message` tag `spl-N` in either order + stamp isolation + channel move; **Red**: keep PK without `kind` so the second write fails, or drop `canReadTopic` so private-channel `GET` returns 200 instead of 404 |
| **M2** | **Auto-tagging from workspace issue ids on write & edit**: anchored extractor (`4.2`), workspace-only & `deleted_at IS NULL` check, code/URL protection, write + `ApplyEdit` reconciliation (preserving `manual` tags), agent messages | `api/internal/store/message_issue_tags.go`, `messages_postgres.go`, `message_edit_postgres.go`, `message_issue_tags_test.go` | M1 | `PRE_PUSH_TIER=full`: parse-boundary table (`4.2`), foreign-workspace key, deleted issue, edit add/remove preserving manual tags, agent send; **Red**: unanchor `SPL-12` vs `SPL-123` or drop `deleted_at IS NULL` so boundary/deleted test fails |
| **M2b** | **One-time back-fill of existing messages** (section 7, D2): one idempotent pass over the workspace's existing messages that runs the `M2` extractor with `batch_size = 500` per transaction ordered by `(ts, msg_id)` and writes `kind = 'message', source = 'auto_issue_backfill'` links (widening `topic_tag_links.source` from `M1`) under the `3.2` cap and lock order; skips archived messages and every message of an archived topic (`messages.archived_at` on the card, `0065_messages_archived.sql`); resumes after a stop from the last committed `(ts, msg_id)` cursor (or re-runs from the start with `ON CONFLICT DO NOTHING`) so a second run writes nothing. **Undo**: `./run` undo mode deletes only `kind = 'message', source = 'auto_issue_backfill'` links for the workspace in `batch_size = 500` chunks and prunes orphaned `topic_tags` / `message_tag_stamps`, keeping `source = 'manual'` (and live `source = 'auto_issue'`) links untouched | `api/internal/store/message_issue_tags_backfill.go`, `message_issue_tags_backfill_undo.go`, `message_issue_tags_backfill_test.go`, `do_spl_message_tags_backfill` (as built: 4.4) | M2 | `PRE_PUSH_TIER=full`: a pre-deploy message mentioning `SPL-12` gets `#spl-12`; a message of an archived topic and an archived message get none; a run over more than one batch (including resume after a stop) adds every link once and a second run adds no rows; `--undo` removes `auto_issue_backfill` links while `manual` tags stay untouched; **Red**: drop the archived filter so the archived topic's message is tagged; cap at one batch or drop `ON CONFLICT DO NOTHING` so a multi-batch/resumed run misses rows or fails on rerun; drop `source = 'auto_issue_backfill'` in `--undo` so a `manual` link is deleted |
| **M3** | **WUI message tag chips + discussion & cross-topic filter**: lift `is_parent !== 0` gate for message tags & key chips by `msg_id` (`MessageCard.vue`), click-to-filter hiding non-matching cards and showing matching cards across all readable topics with source-topic pill & clear bar, several picked tags combined with OR (section 7, D3), `GET /v1/view/messages?tag=...`, i18n (19 locales + GCT) | `api/internal/hub/message_tags.go`, `wui/components/MessageCard.vue`, `TopicPane.vue`, `LiveTopicPane.vue`, `stores/topic-tags.ts`, `i18n/locales/*.json`, `tests/e2e/message-tags-filter.test.mjs` | M2 | `typecheck` + `do_spl_lang_review_gct` + e2e (1440 px & 390 px: click `#spl-8760`, non-matching cards hidden, cross-topic cards shown, clear restores topic; pick `#spl-12` and `#spl-123`: a card carrying only one of them is shown); **Red**: omit cross-topic merge so second topic's card is missing, or combine with AND so the one-tag card is hidden |
| **M4** | **Issue modal mirrored comments + `/search` (`tag:` & `issue:`)**: new `GET /v1/issues/{ref}/comments` with `msg_id` dedupe and chronological merge, `useIssueComments.ts` + read-only mirrored cards in `pages/issues.vue`, `OpTag` on `TypeMessage` + `issue:` operator in `search` + WUI omnibox | `api/internal/hub/issues.go`, `api/internal/search/*`, `wui/composables/useIssueComments.ts`, `wui/pages/issues.vue`, `wui/utils/search.mjs`, `tests/e2e/issue-mirrored-comments.test.mjs` | M2 | `PRE_PUSH_TIER=full` + e2e: mirrored card appears in chronological order in issue Discussion tab, an issue-topic comment whose body is `SPL-N` appears once, updates on edit/delete, private-channel card hidden from non-member; `tag:` / `issue:` search hits; **Red**: omit `msg_id` dedupe so self-referencing comment appears twice, or drop read door so private-channel card leaks |
| **M5** *(later)* | **Manual message-tag UI**: "Edit tags" in `MessageCard` menu (`msg-menu.mjs`) and inline tag editor for `source = 'manual'` tags | `wui/components/MessageCard.vue`, `wui/utils/msg-menu.mjs`, `i18n/locales/*.json` | M3 | `typecheck` + GCT + e2e add/remove manual tag |

---

## 7. Owner questions (ready-to-post `poll` blocks)

### Q1 — Tag value when a message mentions an issue id (recommend **A**)

```poll
When a message mentions an issue id (e.g. SPL-8760), what tag should be added to the message card?
(A) The mentioned issue id (#spl-8760)
(B) The message's own UUID
(C) A prefixed tag (#issue-spl-8760)
```

### Owner's answers (form `e2e28060`, t1 `6e0c6a0c`, 2026-12-20, verbatim)

- msg `aaf680c5-de0d-41ca-9df9-ffcf341d44c0` (2026-12-20 22:58Z): *"back fill all non archived msgs"*
- msg `5b5e5394-b596-43ba-85a2-7e5c06186c10`: *"Answer 1: B — Back-fill all existing messages too Answer 2: B — OR: cards that carry any of the picked tags"*

The form's Answer 1 decides Q2 (historical messages vs new messages only) and its Answer 2 decides Q3 (combining several issue tags) of this spec's draft; the option texts above are the form's own words, which differ slightly from the draft's poll lines. Q1 has no answer and stays open.

### D2 — Q2 decided: **B**, back-fill all existing non-archived messages

Every existing message that is not archived is tagged too, not only new and edited ones (`aaf680c5`, `5b5e5394` Answer 1). How: row `M2b`, one idempotent pass (a second run writes nothing) that runs the `M2` extractor over the existing messages, with its own test; archived messages and the messages of archived topics are skipped. New and edited messages keep the `3.3` write and edit path.

### D3 — Q3 decided: **B**, OR

Several picked tags combine with OR: *"cards that carry any of the picked tags"* (`5b5e5394` Answer 2). Changed: `5.1` (`?tag=a,b`), `5.2` (click behaviour), row `M3`.
