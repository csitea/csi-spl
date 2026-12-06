# Spec 195 build round - plan v1.2 (12 rows: 10 change rows, 1 folded, 1 live proof; 5 batches)

Epic: SPL-21  
Spec: csi-spl-doc/specs/195-message-revoke (v0.3)  
Class: feature  
Kind: specs_and_docs  
Issue: SPL-6608  
Topic: 8bdf63d0-a656-4841-9fbf-db81c926f4af  
Discussion: 8bdf63d0-a656-4841-9fbf-db81c926f4af (t1 #spool-hub-biz; the dispatch holder owns it; the planner reports on task `dispatch-8bdf63d0`)

Owner HUM-10, by pointer:

- t1 `8bdf63d0`, poll `ce1cde14`, msg `e95421dd` (2026-11-26 14:59Z):
  "A — Yes: plan the build round now, show me the plan first". The holder's
  reply (`dc6d3482`): the signed plan is posted in the topic before any build
  row starts.
- Earlier answers built into spec 195 v0.3 (`de1db7f52`, SPL-6448): form
  `99017105`, Q1-Q7 (spec section 1.1: who may revoke, what others see, no
  unrevoke, reason required, running lanes asked first, text withdrawn at
  once, long-press sheet too). Not asked again here.
- Rules: [rounds-rulebook.md](rounds-rulebook.md) R1-R16 and sections 1-3.
  The rulebook wins over this plan.

**What this round is.** Spec 195 section 7 names twelve build rows, T1-T12.
This plan re-measures each row's sites on one sha, orders the rows into five
batches of disjoint files (R1), names each row's kind, author vendor, R7
reviewer, red control and test column (R2), orders the rows after the live
lanes that hold their files (R3), and proposes one brief per row. It writes
no code and edits no spec file. Two points need the owner (section 10, one
form): the 10-row cap (T8 folded into T6) and the prd live proof T12.

**Status: v1.2, the claude seat's v0.1 findings W1-W5 and N1-N7 and its
v1.0 findings V1 and V2, and the agy seat's v1.1 findings W1-W3 and N1-N3
folded in (section 8), for the agy seat's signature and the holder's GO; no
row starts before the owner has this plan.** Planner: `c-499` (`claude`, the
backup for `specs_and_docs`; placed on `claude` on 2026-11-30 while `agy`
was out of quota). Panel: **cross-vendor**, `agy` seat `a-966` on v1.1 and
later (section 9). The owner announced `agy` and `grok` available at about
2026-12-06T16:25Z (ask `9d30870a`), so waiver `1a7c70da` (the same-vendor
panel of `c-519`) lapsed for verdicts after it (holder ruling, ask
`1f4fa741`). Live at 17:41Z: `ENV=prd ./run -a do_spl_hub_agent_kinds` ->
`off [qwen], paused []`; `LANE_MIX_KIND=specs_and_docs ./run -a
do_spl_lane_mix` -> `pick=agy`.

**One sha.** Every file:line below is read on **`3b9ece70e`**
(`3b9ece70e188b40126784ad634336d66f93d84b6`, `origin/master` after a fresh
fetch at 2026-12-06T03:5xZ), with `git grep` / `sed -n` on that tree, n=1 per
command. `git merge-base --is-ancestor de1db7f52 3b9ece70e` -> rc 0 (spec 195
v0.3 is on trunk) and `git log --oneline de1db7f52..3b9ece70e --
csi-spl-doc/specs/195-message-revoke | wc -l` -> 0 (no newer spec edit).
Lane map, queue and vendor mix are live state and carry their own time.
v1.0 re-reads only what the seat's findings touch, on `origin/master`
`f74dea19a` (2026-12-06T05:5xZ); the seat found all 110 cited file:lines
unchanged between `3b9ece70e` and `a04fe497b` (its check 4). v1.1 re-reads
spec:59 and spec:360-369 on `origin/master` `2e275a34a`
(2026-12-06T07:0xZ); `git log --oneline f74dea19a..2e275a34a --
csi-spl-doc/specs/195-message-revoke | wc -l` -> 0. v1.2 reads the view
files it adds to T2 and T6 (2.2) on `origin/master` `6622ff476`
(2026-12-06T17:4xZ), `git grep -n` / `sed -n`, n=1 per command; the spec is
not re-read.

No credential path, key, host, box name, OS user, customer or personal name
appears in this plan or in any proposed row brief.

## 1. Baseline

### 1.1 Nothing of spec 195 is built

- `git grep -c -E 'message_revocations|box_revokes|message_revoke_policy|message_revoked|topic_revoked|REVOKED-TOPIC' 3b9ece70e -- csi-spl-api csi-spl-rdb csi-spl-wui/src csi-spl-orc | wc -l`
  -> **0** files.
- `git grep -n -E 'source_msg|Source-Msg' 3b9ece70e -- csi-spl-orc` -> **0**
  (G8 is not built either).
- **rdb head.** `git ls-tree --name-only 3b9ece70e csi-spl-rdb/src/sql/postgres/spool-hub/ | tail -1`
  -> `0355_join_token_channels.sql`; `git ls-remote origin 'refs/rdb-claims/*'`
  -> highest claim `0356` (held by c-073's SPL-7064 branch,
  `topic_free_requests`); at 17:41Z the claims reach `0358`, trunk's head
  file is still `0355`. T1 and T9 each claim their own number at work time
  with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`
  (developer guide 2.8.3); at 17:41Z that is `0359` or later. The spec measured
  `0323` on `1bc99663b`.

### 1.2 Sites, re-measured on `3b9ece70e`

`api:` = `csi-spl-api/src/go/spool-hub-api/internal/`, `cmd:` =
`csi-spl-api/src/go/spool-hub-api/cmd/spool/`, `orc:` = `csi-spl-orc/src/bash/`,
`spawn:` = `orc:features/spawn-agents/`, `wui:` = `csi-spl-wui/src/`. The
"spec" column is the line spec 195 names (measured on `1bc99663b`); a dash
means unchanged.

| site | on `3b9ece70e` | spec | row |
|---|---|---|---|
| `api:hub/server.go` | edit routes `:593-595`, archive / topic routes and preflights `:605-609` | `:568-584` | T2 |
| `api:hub/edit.go` | `editedFrame` `:44`, `handleEditMessage` `:67`, `not_editable` `:205`, `deletedFrame` `:381`, `handleDeleteMessage` `:387`, box-signed delete refusal `:430` | `:204`, `:429` | T2 |
| `api:hub/topic_archive.go` | frames `:38-39`, `mayArchiveByPolicy` `:172`, `mayChangeTopic` `:188`, `TenantOwner \|\| Has(rbac.Admin)` `:193` | - | T2 |
| `api:store/topic_archive_postgres.go` | `DeleteTopic` `:160` (the set D6 reuses), `archivedHideSQL` `:408` | `archivedHideSQL` was `search_postgres.go:454` | T2 |
| `api:store/store.go` | `type Store interface` `:235`, `TaskEnvelopes` `:282`, `BoxTaskEnvelopes` `:288` | - | T2, T4 |
| `api:store/postgres.go` | `QueuedFor` `:614`, `QueuedForBoxes` `:641`, `TaskEnvelopes` `:661`, `BoxTaskEnvelopes` `:675` | `:609,636,656,670` | T3 |
| `api:store/memory.go` | `type Memory struct` `:19` (every memory map is a field of it, e.g. `asks` `:37`), `QueuedFor` `:498`, `TaskEnvelopes` `:523`, `BoxTaskEnvelopes` `:545` | not named | T2, T3, T4 |
| `api:store/` `mirror_of`, `copied_from`, `fwd_of` | `messages.fwd_of` is on trunk since `6d2523f2d` (spec 185 F1, SPL-6780; `git merge-base --is-ancestor 6d2523f2d f74dea19a` -> rc 0); no Go code writes it yet | spec 5.2 rows "copies", "forwards", "answers to a revoked poll"; 6.1 (a) | T2 |
| `api:store/backfill_postgres.go`, `backfill_memory.go` | `ChannelBackfill` `:32`, `:35` | - | T3 |
| `api:store/fallback_postgres.go`, `fallback_memory.go` | `UnheardPosts` / `UnansweredPosts` / `ReescalatablePosts` `:106,136,160`; memory `:100,129,169` | - | T3 |
| `api:store/live_acks.go` | `NackedPosts` Postgres `:84`, Memory `:151` | `:81` | T3 |
| `api:store/replay_postgres.go`, `replay_memory.go` | `UnsignedWUIPosts` `:12`, `:12` | - | T3 |
| `api:store/flow_fold.go`, `api:hub/flow_fold.go` | `left(r.body, 400)` `:347`; `Title` / `Text` `:34-35`, set `:56` | - | T3 |
| `api:hub/topics_agent.go` | `Subject` `:35`, filled `:121` | - | T3 |
| `api:hub/topic_export.go` | `routeTopicExport` `:36`, `handleTopicExport` `:40` | `:37` | T3 |
| `api:store/blocker_issue.go` | `BlockerAnswer` Postgres `:303`, Memory `:407` | - | T3 |
| `api:store/view_changes_postgres.go`, `view_changes.go` | `archive` kind `:39`, `ViewChanges` `:59`; Memory `:86` | `:28-36` | T2 |
| `api:store/link_preview.go` | `PreviewRows` Memory `:54`, Postgres `:103` | - | T2 |
| `api:store/issue_discussions.go` | `DiscussionStates` Memory `:185`, read `:383`, Postgres `:387` | - | T2 |
| `api:store/embed_visitor_messages.go` | `EmbedVisitorMessages` `:44` | - | T2 |
| `api:store/search_postgres.go`, `search.go` | `SearchMessages` `:429`; Memory `:181` | `:416` | T2 |
| `api:wire/wire.go` | `THello` `:30`; `MsgVersions` on `wire.Frame` `:310` (the hello is a `Frame`, so `caps` is a `Frame` field too) | `:296` | T5 |
| `api:hubclient/hubclient.go` | `replies chan` `:377`, buffer 64 `:451`, `readLoop` `:655`, cases `:674-699`, default to `s.replies` `:706`, `receive` `:1054` | `:615-668`, `:429`, `:1011` | T5 |
| `api:spool/spool.go` | `writeBoxRing` `:425`, "the ONE place" `:445`, `Recv` `:473`, `Tail` `:550` | `:416`, `:435-441`, `:463`, `:540` | T5 |
| `spawn:scripts/spool-agent-hook.sh` | `inject` doc `:20-24`, `def inbox` `:483` | `:452-460` | T5 |
| `spawn:scripts/agent-inbox.sh`, `topic-text.sh` | present | - | T5 |
| `api:store/fleet_ask.go`, `fleet_ask_postgres.go` | `PutFleetAsk` Memory `:491`, `INSERT INTO fleet_asks` `:59` | not named | T9 |
| `api:hub/box_ask.go`, `api:action/ask.go`, `cmd:ask.go` | `IssueKey` on the ask `box_ask.go:117,201,440`, `action/ask.go:62,229,239`; the `spool ask` verb | not named | T9 |
| `orc:run/spl-spawn-place.func.sh` (2399 lines) | `spl_spawn_place_drop_archived` `:1398` (called `:1109`), `spl_spawn_place_ask_topic` `:1432` (writes `Ask-Topic:` `:1435`) | `:919-942`, `:947-958` | T9, T10 |
| `spawn:lib/spool-asks.inc.sh` | `spool_ask_summary` `:72` | `:31` | T9, T10 |
| `orc:run/spl-unanswered-sweep.func.sh` | `do_spl_unanswered_sweep` `:136`, `left(l.body, 400)` `:627` | `:120`, `:575` | T10 |
| `spawn:lib/spool-env.inc.sh` | reads `assets/seed-truth-rule.txt` `:108-112` (the seed rule pattern T10 copies) | not named | T10 |
| `api:store/view.go` (v1.2, on `6622ff476`) | `TopicRow` `:77`, `ViewMsg` `:166`, `Memory.ViewTopics` `:257`, `Memory.ViewTopic` `:379` | not named | T2 |
| `api:store/view_postgres.go` (v1.2) | `Postgres.ViewTopics` `:132`, `scanTopicRows` `:146`, `viewTopicsSQL` `:225`, `Postgres.ViewTopic` `:512` | not named | T2 |
| `api:hub/view.go` (v1.2) | `type viewTopic` `:568`, `handleViewTopics` `:662`, `topicView` `:1086`, `type viewMsg` `:1141`, `handleViewTopic` `:1204`, `viewMsgsIn` `:1454` | not named | T2 |
| `wui:utils/view-api-core.mjs` (v1.2) | `normalizeTopicRow` `:36`, `flattenViewMessage` `:102` (allow-listed: an unlisted key is dropped, `:138-142`) | not named | T6 |
| `wui:components/MessageMenu.vue` (v1.2) | `defineProps` `:39`, `defineEmits` `:95`, `msgMenuItems` call `:173`, `choose` `:204` | not named | T6 |
| `wui:types/mjs-shims.d.ts`, `wui:types/spool.ts` (v1.2) | `archiveTopic` `:237`, `message_edited` `:329`, `msgMenuItems` `:915`, `topicMenuLocks` `:984`; topic row `archived_at` `spool.ts:115` | not named | T6 |
| `wui:composables/useCardMove.ts`, frame subscribers (v1.2) | `topicMenuLocks` call `useCardMove.ts:59`; `onEdited` / `onDeleted` in `components/TopicPane.vue:259-260`, `composables/useSpoolEvents.ts:75`, `stores/channel.ts:443` | not named | T6 |
| `wui:utils/msg-menu.mjs` | `msgMenuItems` `:123`, Edit `:128`, Archive `:162`, Delete topic `:184`, Delete message `:187`; the same function builds the phone's long-press sheet (`touch`) | `:102,132,137,157,160` | T6 |
| `wui:utils/topic-menu.mjs` | `topicMenuLocks` `:45`, `topicCardMenuOpts` `:87` | `:38`, `:78` | T6 |
| `wui:components/MessageCard.vue` | `@contextmenu` `:32`, "(edited)" `:175` | `:163-167` | T6 |
| `wui:composables/useCardTopicActions.ts` | `onMenuArchive` `:64`, `onMenuDeleteTopic` `:87`, `onMenuDelete` `:100` | - | T6 |
| `wui:utils/topic-archive.mjs` | `TOPIC_ADMIN_ROLES = ['biz_owner','admin']` `:20` | - | T2 (hub side), T6 |
| `csi-spl-wui/i18n/locales/` | 19 files (`ls \| wc -l` -> 19) | - | T6 |
| `csi-spl-iac/src/bash/run/check-pre-push.func.sh` | part `wui-lang-review` `:31`: a commit that adds or changes a locale key with no `Lang-review:` line is refused; `check-pre-push-lang-review.func.sh:17` takes `Lang-review: gct <run id>` | not named | T6 (T8) |
| `csi-spl-doc/specs/003-spool-message-bus/contracts/` | `wui-live-ws.md` (frames 3.2 `:90`), `view-v1.md`, `http-v1.md` | - | T11 |
| box wire contract | `msg_versions` is documented in `csi-spl-doc/specs/030-spool-wire-fastpath/contracts/fastpath-v1.md` (`:35`) and spec 020's `contracts/migration.md` | "the box wire contract" | T11 |
| `csi-spl-doc/doc/help/message-actions-and-formatting.md` | "2. The Message Context Menu" `:48`, Archive row `:68`, long-press sheet `:71` | "the user help for the card menu" | T11 |

## 2. Rows

Kinds follow the fleet kind table and cnf `env.box.agent_split_by_kind`.
Live picks, `LANE_MIX_KIND=<kind> ./run -a do_spl_lane_mix` (csi-spl-orc,
2026-12-06T03:52Z), and `ENV=prd ./run -a do_spl_hub_agent_kinds` (03:52Z:
`off [grok,qwen], paused []`). Re-read at v1.2 (17:41Z): `off [qwen],
paused []`, `specs_and_docs` -> `pick=agy`:

| kind | pick at 03:52Z | main / backup | rows | notes |
|---|---|---|---|---|
| `complex_coding` | `claude` | `claude` / `agy` | T2, T3, T4, T5, T6, T9, T10 | no `mistral` on any coding kind (owner msg `91bf8278`) |
| `simple_coding` | `agy` | `claude` / `agy` | T1 | the main is `claude`; the 03:52Z draw was `agy` (the mix), the vendor column binds (below) |
| `tests` | `claude` | `claude` / `agy` | T7, T12 | no `mistral` |
| `specs_and_docs` | `agy` | `agy` / `claude` | T11 | `agy` (the main, available again at 16:25Z); never `mistral` (T11's help push runs `sync-help.mjs`, which writes `csi-spl-wui/`, developer guide 5.1) |
| `i18n` | `agy` | `agy` / `claude` | T8 (folded into T6, Q1) | the required language check is Google Cloud Translation, `do_spl_lang_review_gct`, not an agy review |

**The vendor column of 2.1 binds** (seat N6). The cnf mix also draws
`codex` (15 in `simple_coding` and `tests`) and `mistral` (15 in
`specs_and_docs`); the placer places each row on the vendor this plan names
(`SPAWN_PLACE=<vendor>:<slug>`), never on a mix draw.

`prd paused []` at 03:52Z does not prove `agy` has quota: the hub's pause
list and the weekly quota are different reads. The placer re-reads both at
placement.

**R7 review (rulebook 2.7.2).** Every change row is `claude`-authored, so its
R7 seat is `agy`, cross-vendor. `agy` is available again (owner, about
16:25Z, ask `9d30870a`); no row has a same-vendor fallback. If `agy` is out
again at a row's placement, the holder rules then. Waiver `1a7c70da` covered
only this plan's same-vendor panel and has lapsed (Status). T11 is docs-only (`*.md`, `docs(<area>, SPL-<n>)` subjects): it lands
after its own gate and gets its R7 seat after the land (2.7.3,
`docs-only: <id>@<box> <sha> review/<slug>`).

### 2.1 Action table

| row | what | kind | vendor | R7 reviewer | red control | depends on | batch |
|---|---|---|---|---|---|---|---|
| T1 | rdb: `messages.revoked_at/revoked_by/revoke_id` + 2 partial indexes, `message_revocations` (append-only, reason 1..200), `box_revokes`, `tenants.message_revoke_policy` | `simple_coding` | `claude` (backup `agy`) | `agy` | drop one table's `FORCE ROW LEVEL SECURITY` -> `TestRLSCoversEveryTenantTable` fails; a 0-char reason insert succeeds -> the CHECK test fails | none | 1 |
| T5 | box: `caps: ["revoke"]` on the hello, the `revoke` / `revoke_ack` wire types, the sidecar's move to `revoked/<subdir>/` and ack; `recv`, `tail`, the hook and `agent-inbox.sh` skip `revoked/` | `complex_coding` | `claude` (backup `agy`) | `agy` | remove the move -> the `recv` test prints the text; flatten the subdir -> the archive copy is found under `revoked/inbox/` and the test fails | the 4.3 contract | 1 |
| T9 | source ids (G8): `Source-Msg:` in placed briefs, `fleet_asks.source_msg_ids` (rdb + store + hub + `spool ask`), recorded on the lane issue | `complex_coding` | `claude` (backup `agy`) | `agy` | drop the line write -> the brief test fails; drop the column write -> the ask round-trip test reads `[]` and fails | none; re-check `spl-spawn-place.func.sh` at placement (2.3) | 1 |
| T11 | docs, push 1a: contracts `view-v1.md`, `http-v1.md`, the box wire contract `fastpath-v1.md` (`caps`, `revoke`, `revoke_ack`) | `specs_and_docs` | `agy` (backup `claude`) | docs-only, R7 after the land (2.7.3) | break one new anchor -> `lint-mdlinks` fails | the 4.3 contract | 1 |
| T11 | docs, push 1b: contract `wui-live-ws.md` (the `message_revoked` / `topic_revoked` frames) | `specs_and_docs` | `agy` (backup `claude`) | docs-only, R7 after the land | as 1a | c-502 (`c-502-c002-s185-f7-docs-help`) landed or freed the file (W4, 2.3) | 1 (placed when free) |
| T2 | hub: `PUT …/revoke`, `GET …/revoke/effects`, preflights, `405` on `DELETE`, the door + `message_revoke_policy`, `message_revocations`, hub-side walker (6.1 a) **with the same-act set (`mirror_of`, `copied_from`, `fwd_of`, the poll's answers)**, `message_revoked` / `topic_revoked`, `ViewChanges` kind `revoke`, people-facing blanking, `openapi.json` | `complex_coding` | `claude` (backup `agy`) | `agy` | remove the reason check -> the empty-reason test gets `200`; remove one reader's blanking -> its test prints the text; drop the `fwd_of` (or `mirror_of`, `copied_from`, poll-answer) hop -> that row's same-act test finds it unrevoked | T1, T9 landed; SPL-7064 (c-073) landed (`openapi.json`) | 2 |
| T3 | hub: every box-facing reader of 5.1 skips or blanks revoked rows (Postgres and memory), plus the reader guard test | `complex_coding` | `claude` (backup `agy`) | `agy` | each reader's test fails with its filter removed; the guard fails on a new unlisted `m.body` / `m.env` reader | T1, T2 landed (the memory `revoked` fields, P3) | 3 |
| T10 | orc: box-side walker `do_spl_revoke_effects` (6.1 b), outcomes (6.2), placer refusal, sweep + asks drop, seed rule | `complex_coding` | `claude` (backup `agy`) | `agy` | a revoked ask still offered by the tick -> fails; a lane stopped before the owner's answer -> fails | T2, T9 landed; T4 for the frame on a live box (not for its tests) | 3 |
| T4 | hub: `box_revokes` store (its map on `Memory`, `memory.go`), `revoke` fan-out to boxes with the cap, drain on hello, `revoke_ack` -> `sent`, the stored `REVOKED` notice | `complex_coding` | `claude` (backup `agy`) | `agy` | a box without the cap gets a frame -> the test fails; the notice body grepped for the revoked text -> found, fails | T2, T5 landed; **T3 landed** (`memory.go`, W3) | 4 |
| T6 | WUI: Revoke… / Revoke topic… (desktop menu and long-press sheet), `RevokeDialog.vue` (reason required, effects), revoked card and topic row, frames, reconnect, 19 locales + **T8's GCT check** | `complex_coding` | `claude` (never `mistral`) | `agy` | drop the `locks` gate -> the locked-viewer assertion fails; enable Revoke with an empty reason -> the dialog test fails | **T2, T3 and T4 served on dev and prd** (W2, V1; T6 may code beside T4, only its push waits); T11 push 1a and 1b landed; SPL-7064 (c-073) landed; SPL-7333 re-read at placement (2.3) | 4 |
| T8 | i18n final language check (GCT) | `i18n` | in T6 (Q1 A) | in T6's R7 | in T6: a new key left English in a non-en locale -> `i18n-untranslated.test.mjs` fails | T6 | 4 (in T6) |
| T7 | WUI e2e `msg-revoke.test.mjs` | `tests` | `claude` (backup `agy`) | `agy` | remove the Revoke entry -> the e2e fails | T6 landed | 5 |
| T11 | docs, push 2: the card menu help (Revoke…, Revoke topic…, the revoked card), `sync-help.mjs` copy | `specs_and_docs` | `agy` (backup `claude`) | docs-only, R7 after the land | `sync-help.mjs --check` rc 1 when the copy is left out | T6 served on dev and prd | 5 |
| T12 | live proof, dev then prd `e2e` tenant | `tests` (a run) | `claude` | the holder reads the run report | the same run before T3 is served shows the text | T2-T7 served on dev and prd; the owner's GO (Q2) | 5 (last) |

Change rows: **10** (T1-T7, T9, T10, T11), within rulebook 1.1's cap of 10;
T8 is a step of T6 and T12 is a run, not a change (Q1). Rows live at once:
at most 4 (batch 1). Pushes per row (1.2): T11 takes 3 (contracts 1a, the
WUI frames contract 1b once c-502 frees it, then the help), within "up to
3"; every other row aims at 1.

### 2.2 Batches and disjoint files (R1, R16)

No file path appears in two rows of one batch, test files included (seat
N5: every row names its test files). A dependent batch places within 30
minutes of its prerequisite landing (R16). **The hub deploy migrates each
env before it rolls the new revision** (seat N2):
`.github/workflows/20_hub-build-deploy.yml:718-727` applies the schema on dev
and on prd before each env's roll, and `:59` triggers the deploy on a
migration alone. So "T1 landed" is enough for T2, T3, T4 and T9's hub side;
nobody waits on a separate migration check.

- **Batch 1: T1, T5, T9, T11 push 1a** (spec section 7: "T1, T5, T9 and T11
  can start together"); **T11 push 1b** places when c-502 frees
  `wui-live-ws.md` (W4, 2.3), in batch 1 or later, before T6.
  - **T1:** new `csi-spl-rdb/src/sql/postgres/spool-hub/<NNNN>_messages_revoked.sql`
    only. `TestRLSCoversEveryTenantTable` (`api:store/rls_test.go:113`) finds
    every `tenant_id` table itself, so T1 runs it and does not edit it
    (c-073 holds `rls_test.go`, 2.3). Follow-up (seat N3): the reverse check
    reads the `rlsTables` list (`rls_test.go`, e.g. rdb 0341
    `workspace_kind_pauses` `:107-108`), so the new tables
    (`message_revocations`, `box_revokes`) go into that list in a one-line
    commit once SPL-7064 lands; the holder places it with T2 (T2 already
    runs `rls_test.go`) or as its own tiny row.
  - **T5:** `api:wire/wire.go` (`Caps []string` on `Frame`, next to
    `MsgVersions` `:310`); new `api:wire/revoke.go` (`TRevoke`,
    `TRevokeAck`, `CapRevoke`, the frame fields of 4.3) + new
    `api:wire/revoke_test.go`; `api:hubclient/hubclient.go` (announce the
    cap, `case wire.TRevoke` in `readLoop`, ack); new
    `api:hubclient/revoke.go` + new `revoke_test.go`; `api:spool/spool.go`
    (the move, `Recv` / `Tail` skip `revoked/`) + new
    `api:spool/revoked_test.go`; `spawn:scripts/spool-agent-hook.sh`,
    `spawn:scripts/agent-inbox.sh`, `spawn:tests/test-agent-hook.sh`.
  - **T9:** new `csi-spl-rdb/src/sql/postgres/spool-hub/<NNNN>_fleet_asks_source_msg_ids.sql`;
    `api:store/fleet_ask.go`, `fleet_ask_postgres.go` + new
    `api:store/fleet_ask_source_msg_test.go`; `api:hub/box_ask.go`;
    `api:action/ask.go`; `cmd:ask.go` (`--source-msg`);
    `orc:run/spl-spawn-place.func.sh` (`Source-Msg:` next to
    `spl_spawn_place_ask_topic` `:1432`); `spawn:lib/spool-asks.inc.sh`;
    `orc:run/spl-lane-issue.func.sh`; new
    `orc:tests/spl-spawn-place-source-msg.tst.sh`, `orc:tests/asks.tst.sh`,
    `orc:tests/spl-lane-issue.tst.sh`.
  - **T11 push 1a:** `csi-spl-doc/specs/003-spool-message-bus/contracts/view-v1.md`,
    `http-v1.md`, `csi-spl-doc/specs/030-spool-wire-fastpath/contracts/fastpath-v1.md`.
  - **T11 push 1b:** `csi-spl-doc/specs/003-spool-message-bus/contracts/wui-live-ws.md`
    only.
  - **Disjoint check:** T1 one new rdb file; T9 another new rdb file plus
    `fleet_ask*`, `box_ask.go`, `action/ask.go`, `cmd:ask.go` and three orc
    files; T5 `wire/`, `hubclient/`, `spool/` and two spawn scripts; T11
    four `.md` files over two pushes. Zero overlap.
- **Batch 2: T2** (after T1 and T9 land, and after SPL-7064; 2.3).
  - **T2:** new `api:hub/revoke.go`, `revoke_test.go`, `revoke_walk.go`
    (6.1 a, with the same-act set, W1) + new `revoke_walk_test.go`;
    `api:hub/server.go` (routes next to `:605-609`); `api:hub/openapi.json`;
    `api:store/store.go` (interface); new `api:store/revoke.go`,
    `revoke_postgres.go`, `revoke_memory.go` + new `revoke_test.go`,
    `revoke_postgres_test.go` (the write, the log, `deliveries` ->
    `expired`, the same-act hops); `api:store/memory.go` (the `revoked`
    fields on the memory message); `api:store/view_changes_postgres.go`,
    `view_changes.go`, `view_topics_head.go`, `link_preview.go`,
    `issue_discussions.go`, `embed_visitor_messages.go`, `search_postgres.go`,
    `search.go`; **the view rows (agy seat W2):** `api:store/view.go`
    (`TopicRow` `:77`, `ViewMsg` `:166`, Memory `ViewTopics` / `ViewTopic`
    `:257,379`), `api:store/view_postgres.go` (`scanTopicRows` `:146`,
    `viewTopicsSQL` `:225`, `ViewTopic` `:512`) and `api:hub/view.go`
    (`viewTopic` `:568`, `topicView` `:1086`, `viewMsg` `:1141`,
    `viewMsgsIn` `:1454`), for spec 4.3's `revoked: {at, by, reason}` on a
    message row, `revoked_at` on a topic row and the topic-read blanking;
    their existing tests run, not edited (e.g. `view_topics_head_test.go`,
    `issue_discussions_test.go`); the new blanking cases go in new
    `api:store/revoked_people_readers_test.go`, the view-row cases in
    `api:store/view_test.go` and `api:hub/view_test.go` (edited, T2 only).
  - **The window between T2 and T3** (W2): once T2 is served, `PUT …/revoke`
    exists while the box-facing readers still hand the text to agents. The
    guard is that nothing calls it: no WUI entry exists until T6, and T6
    places only after T3 and T4 are served on dev and prd (V1); the round's briefs
    forbid a manual revoke on dev or prd before then (T12 waits too). T2's
    commit body says so.
  - One row only: T2 touches `memory.go`, `store.go` and `openapi.json`,
    which T3 or T4 also need. No later row of this plan edits the three view
    files.
- **Batch 3: T3, T10** (T3 after T2 lands; T10 after T2 and T9).
  - **T3:** `api:store/postgres.go`, `memory.go` (the reader bodies only:
    `QueuedFor` `:498`, `TaskEnvelopes` `:523`, `BoxTaskEnvelopes` `:545`),
    `backfill_postgres.go`, `backfill_memory.go`, `fallback_postgres.go`,
    `fallback_memory.go`, `live_acks.go`, `replay_postgres.go`,
    `replay_memory.go`, `flow_fold.go`, `blocker_issue.go`;
    `api:hub/flow_fold.go`, `topics_agent.go`, `topic_export.go`; new
    `api:store/revoked_box_readers_test.go` (one test per store reader, both
    stores), new `api:hub/revoked_box_readers_test.go` (flow fold, topics
    agent, topic export), new `api:store/revoked_readers_guard_test.go`.
    Existing tests it runs, not edits: `store/queued_set_test.go`,
    `hub/backfill_test.go`, `hub/blocker_issue_test.go`, `hub/flow_test.go`,
    `hub/topic_export_test.go`, `store/topic_export_test.go`.
  - **T10:** new `orc:run/spl-revoke-effects.func.sh` + new
    `orc:tests/spl-revoke-effects.tst.sh`; `orc:run/spl-unanswered-sweep.func.sh`;
    `orc:run/spl-asks-tick.func.sh`; `orc:run/spl-spawn-place.func.sh` (the
    refusal next to `spl_spawn_place_drop_archived` `:1398`); new
    `spawn:assets/seed-revoke-rule.txt`; `spawn:lib/spool-env.inc.sh` (read it,
    as `:108-112` reads the truth rule); new `spawn:tests/test-seed-revoke-rule.sh`.
  - **Disjoint check:** T3 `csi-spl-api/` only, T10 `csi-spl-orc/` only.
    Zero overlap.
- **Batch 4: T4, T6 (T8 inside T6)** (T4 after T3 lands, W3; T6 codes
  beside T4 in this batch, but **its push waits until T2, T3 and T4 are
  served on dev and prd** (W2, V1), `cd csi-spl-orc && SHA=<sha>
  ENV=<env> ./run -a do_check_deploy_lag` on each of the three shas, and
  until T11 push 1a and 1b land).
  - **T4:** new `api:store/box_revokes.go`, `box_revokes_postgres.go`,
    `box_revokes_memory.go` + new `box_revokes_test.go`;
    `api:store/memory.go` (the `boxRevokes` map on `type Memory struct`
    `:19`, as `asks` `:37`; W3); `api:store/store.go` (interface);
    `api:hub/ws.go` (fan-out, drain after `QueuedFor` on hello,
    `revoke_ack`); new `api:hub/revoke_box.go`, `revoke_notice.go` + new
    `revoke_box_test.go`, `revoke_notice_test.go`, new
    `api:hub/hello_revoke_drain_test.go` (not `hub_hello_test.go`);
    `api:hub/revoke.go` (one call into the fan-out and the notice).
  - **T6:** `wui:utils/msg-menu.mjs`, `wui:utils/topic-menu.mjs`,
    `wui:components/MessageCard.vue`, new `wui:components/RevokeDialog.vue`,
    `wui:composables/useCardTopicActions.ts`, `wui:utils/live-ws.mjs`,
    `wui:composables/useLive.ts`, `wui:stores/live.ts`,
    `wui:utils/spool-client.mjs`, `spool-client-mock.mjs`,
    `spool-client-lazy.mjs`; **the view and menu plumbing (agy seat W3):**
    `wui:utils/view-api-core.mjs` (`normalizeTopicRow` `:36`,
    `flattenViewMessage` `:102`: allow-listed, so without an edit a reload
    drops `revoked`), `wui:components/MessageMenu.vue` (props `:39`, emits
    `:95`, the `msgMenuItems` call `:173`, `choose` `:204`),
    `wui:types/mjs-shims.d.ts` (`:237`, `:329`, `:915`, `:984`) and
    `wui:types/spool.ts` (`:115`) for `pnpm run typecheck`,
    `wui:composables/useCardMove.ts` (`topicMenuLocks` call `:59`), and the
    frame subscribers outside `stores/live.ts`: `wui:components/TopicPane.vue`
    (`:259-260`), `wui:composables/useSpoolEvents.ts` (`:75`),
    `wui:stores/channel.ts` (`:443`); the 19 `csi-spl-wui/i18n/locales/*.json`, new
    `csi-spl-wui/i18n/lang-review/<run id>.json` (T8; the action's default
    out dir, `spl-lang-review-gct.func.sh:42`, W5),
    `tests/unit/msg-menu.test.mjs`, new `tests/unit/revoke-dialog.test.mjs`,
    new `tests/unit/revoked-card.test.mjs`.
  - **Disjoint check:** T4 `csi-spl-api/` only; T6 `csi-spl-wui/` only
    (the v1.2 additions included). Zero overlap.
- **Batch 5: T7, T11 push 2, then T12** (T7 after T6 lands; T11 push 2
  after T6 is served on dev and prd; T12 after T2-T7 are served on dev and
  prd and the owner's GO, Q2).
  - **T7:** new `csi-spl-wui/tests/e2e/msg-revoke.test.mjs`.
  - **T11 push 2:** `csi-spl-doc/doc/help/message-actions-and-formatting.md`
    (section 2 rows for Revoke… and Revoke topic…, the revoked card, the
    long-press sheet line `:71`); `wui:public/help-md/message-actions-and-formatting.md`
    only through `cd csi-spl-wui && node src/node/help/sync-help.mjs`. The
    copy is `*.md`, so the push stays docs-only, but it is under
    `csi-spl-wui/`: the post-land R7 seat's `do_spl_review_line_check`
    checks the `do_check_pre_push_e2e` selection on it (agy seat N3, 3.4).
  - **T12:** no file (a run); its report goes to the holder on the round's
    task.
  - **Disjoint check:** T7 one new `csi-spl-wui/tests/e2e/` file; T11 push 2
    one help file and its synced copy under `csi-spl-wui/src/public/`. Zero
    overlap.

### 2.3 R3: live and queued lanes, read 2026-12-06T03:52-03:56Z, re-read 05:53-05:56Z (v1.0) and 17:3x-17:41Z (v1.2)

`lane-map.sh --check <row paths> --agent c-499`, one run per row with the
paths of 2.2 (`rdb:0357_...` standing in for the new migrations):

- **Exit 3, T1, T2, T6, T11:** one lane, **c-073**
  (`c-073-c001-spl7064-land-c837-branch`, SPL-7064, spec 179's topic
  free-up), "changed in its worktree; no files recorded". Its branch, `git
  diff --stat origin/master...HEAD` -> 71 files, 24 commits ahead, head
  `0433656d8` (03:29+01:00), holds `api:hub/openapi.json`,
  `api:store/rls_test.go`, all 19 locales, `wui:components/MessageCard.vue`,
  `wui:utils/spool-client.mjs`, `spool-client-mock.mjs`,
  `spool-client-lazy.mjs`, `csi-spl-doc/doc/help/message-actions-and-formatting.md`
  and rdb claim `0356`. Placement: T1 is clear (it does not edit
  `rls_test.go`); **T2 and T6 wait for SPL-7064 to land** (batches 2 and
  4); T11 push 2 is batch 5. Re-read at v1.0 (05:53Z, rc 3 on T2's
  `openapi.json` and T6's `en.json`, `MessageCard.vue`, `spool-client.mjs`,
  T11 push 2's help file): c-073 still holds them; `git log origin/master
  --grep=SPL-7064` -> no landing commit (one mention, `ebb1a8c18`).
- **Exit 3, T11 push 1 (W4, seat 04:3xZ, re-read 05:5xZ):** **c-502**
  (`c-502-c002-s185-f7-docs-help`) holds
  `specs/003-spool-message-bus/contracts/wui-live-ws.md` ("changed in its
  worktree; no files recorded"); the other three contracts name no rc-3
  owner. So T11 push 1 splits: **1a** (`view-v1.md`, `http-v1.md`,
  `fastpath-v1.md`) is batch 1; **1b** (`wui-live-ws.md` alone) waits for
  c-502 to land or free it, and T6, which codes against those frames,
  waits for 1b.
- **Exit 4, every row:** live lanes on another fleet box that record no
  files. 9 at 03:52Z (`c-107`, `c-136`, `c-150`, `c-213`, `c-244`, `c-265`,
  `c-267`, `c-458`, `c-884`), 11 at the seat's 04:3xZ read (plus `c-292`,
  `c-333`), 7 at 05:53Z (`c-107`, `c-150`, `c-213`, `c-267`, `c-310`,
  `c-458`, `c-884`): the list moves by the hour. One was known to touch a
  row's files: **c-136** (`c-136-c002-ci-spl7332-initial-js-winback`,
  SPL-7333) held `wui:utils/spool-client.mjs` and `spool-client-lazy.mjs` at
  2026-12-05 22:4xZ ([spec 200 plan](spec-200-build-plan.md) 2.3). At
  05:53Z c-136 is not in the list, and SPL-7333 commits are on
  `origin/master` (`7c696da6c`, `80a352246`, `6ce5d5f06`); whether that
  lane is finished is not read here, so the placer re-reads SPL-7333 before
  T6 (batch 4). Exit 4 is not free: the placer re-runs the check per row
  (R3) and asks any lane still at exit 4. The seat's v1.0 read found 8
  (`c-323` new, M1); this plan does not re-list them.
- **v1.2 re-read on T6's paths (agy seat N1).** The agy seat's read from
  the other fleet box at 17:30-17:35Z: rc 3 on T6, **c-310**
  (`c-310-c002-wui-drop-topic-page-issue-chips-in-split`) on
  `MessageCard.vue`, `TopicPane.vue` and `types/mjs-shims.d.ts`; `c-073`
  and `c-502` still live in its exit-4 list (SPL-7064 not landed). This
  planner's read on this box at 17:41Z, `lane-map.sh --check` on the nine
  v1.2 T6 paths: rc 3, **c-073** (no files recorded) on `MessageCard.vue`,
  `MessageMenu.vue` and `types/mjs-shims.d.ts`; c-310 is not named there.
  The two reads differ by box and time; both say T6 waits. The placer
  re-reads before T6 and serialises it after c-310 and c-073 (SPL-7064).
- **s153 Q3 and `spl-spawn-place.func.sh` (the brief's 15:0xZ reading).**
  s153 Q3 has landed: `4609bb49e` (`feat(api, SPL-6596): ... (spec 153 Q3)`,
  2026-11-26) is on `3b9ece70e`, and `lane-map.sh --check
  orc:run/spl-spawn-place.func.sh --agent c-499` at 03:52Z names no owner
  (rc 4, the 9 lanes above). The file is hot: `git log -3 3b9ece70e --
  <it>` -> `09872709a` (SPL-7310, 12-05), `dc1e893b5` (SPL-7147, 12-05),
  `6230d11a1` (SPL-7241, 12-04). T9 (batch 1) and T10 (batch 3) never share
  a batch, and each re-checks the file at placement.
- **Spawn queue (`do_spl_spawn_queue`, 03:52Z, 31 rows).** No row names spec
  195 or revoke (`grep -iE '195|revoke'` -> 0), and none names spec 200 or
  spec 137 (`grep -ciE 's200|spec200|pd-[0-9]|s137|ns-[0-9]'` -> 0). The
  [spec 200 plan](spec-200-build-plan.md) (not landed rows) puts its PD-3 on
  `openapi.json` and PD-5 on the locales and `spool-client-mock`, after spec
  137 NS-3 / NS-6 on the same files; the placer serialises T2 and T6 with
  whichever of them places first (R1 across rounds, rulebook 4.2). Re-read
  at v1.0: 05:56Z, rc 0, 29 lines, `grep -ciE '195|revoke'` -> 0.

### 2.4 Plan changes to spec 195 section 7 (planner, no spec edit)

- **P1. T9 needs Go (the spec lists orc files only).** `fleet_asks` is
  written by the hub, not by orc: `spool-asks.inc.sh:10` says its other half
  is "the hub's fleet_asks (rdb 0097, `spool ask`)", and the insert is
  `api:store/fleet_ask_postgres.go:59`, reached from `cmd:ask.go` ->
  `api:action/ask.go` -> `api:hub/box_ask.go`. So "the ask row stores it"
  needs those files (2.2). T9 stays one row; its kind is `complex_coding`.
- **P2. T5 owns the wire types; T4 consumes them.** The hello is a
  `wire.Frame` (`MsgVersions` `wire.go:310`), and the box must announce
  `caps` and parse `revoke` before the hub sends one. T5 starts in batch 1,
  T4 in batch 4, so T5 writes `Caps` and new `wire/revoke.go`; the spec's T4
  "files: `api/internal/wire`" moves to T5. T4 codes against T5's types.
- **P3. T3 after T2 (the spec says T1 only).** T3's readers have memory twins
  (`memory.go:498,523,545`, `backfill_memory.go`, `fallback_memory.go`,
  `replay_memory.go`, `live_acks.go:151`, `blocker_issue.go:407`), and the
  memory message gets its `revoked` fields from T2's revoke write. Ordering
  T3 after T2 keeps `memory.go` in one row per batch.
- **P3a. T4 after T3 (W3; the spec says T2 only).** Every memory store keeps
  its map as a field of `type Memory struct` (`memory.go:19`, e.g. `asks`
  `:37`), so T4's `box_revokes_memory.go` needs a field there too. T4 lists
  `memory.go` and places in batch 4, after T3 has landed; T3 and T4 never
  share a batch.
- **P3b. T6 after T2, T3 and T4 are served on dev and prd (W2, V1; the
  spec says T2 for the WUI).** A served T6 shows "Revoke…" to admins. Before T2 is
  served the call fails; after T2 but before T3 is served every box-facing
  reader of 5.1 still hands the revoked text to agents, against the owner's
  Q6 ("Revoke the text now", spec:59). And only T4 writes the
  `box_revokes` rows, at revoke time (spec:363-364); a revoke made before
  T4 is served has no row, so T4's drain on `hello` never sends it and the
  card stays readable in the agents' local inbox and archive (V1). T6
  therefore codes beside T4 in batch 4 and pushes only after T2, T3 and T4
  are all served (`do_check_deploy_lag` per sha); T7 moves to batch 5. The
  other fix, T4 draining revokes made before it, is not taken: it needs a
  backfill from `message_revocations` that the spec does not describe.
- **P3c. The same-act set is in T2 (W1).** Spec 5.2 revokes `copied_from`
  copies, `mirror_of` DM mirrors and a revoked poll's answers with the
  source, and forwards once spec 185 F1 has its `fwd_of` column; 6.1 (a)
  traces them. F1 is on trunk (`6d2523f2d`, an ancestor of `f74dea19a`), so
  forwards are in this round. No Go code writes `fwd_of` yet, so T2's
  forward test inserts the row itself.
- **P4. T2 after T9.** The hub walker (6.1 a) traces asks by
  `fleet_asks.source_msg_ids`, which T9 adds; without it T2 could trace by
  topic only.
- **P5. T8 is a step of T6 (Q1).** The pre-push part `wui-lang-review`
  refuses a locale key change without a `Lang-review:` line, and
  `Lang-review: gct <run id>` is the form it takes
  (`check-pre-push-lang-review.func.sh:17`). T6 therefore cannot push its 19
  locales without running `do_spl_lang_review_gct` itself, which is T8.
- **P6. T11 in three pushes.** The contracts follow 4.3 and land first, so
  T6 codes against them: push 1a (three contracts) in batch 1, push 1b
  (`wui-live-ws.md`, held by c-502, W4) when that file is free and before
  T6. The user help describes a menu entry and must not go live before T6
  is served: push 2 is batch 5.
- **P7. T12 touches prd** (a revoke in the prd `e2e` tenant, and the proof
  box's sidecar on a T5 build): the owner's GO, Q2 (spec D7; repo
  CLAUDE.md).

### 2.5 For the holder (no owner question)

- **N1. Migration numbers.** T1 and T9 each claim with
  `do_rdb_migration_next` at work time, never a number from this plan.
  T1, T2, T3, T4 and T9 are `PRE_PUSH_TIER=full` rows (store or migration).
- **N2. The cap gate makes T4 / T5 order-free in production** (spec 7): a
  hub with T4 sends nothing to a box without the cap. In this plan T4 still
  follows T5 for the types (P2).
- **N3. `biz_owner` door (spec 4.1, T2).** `topic-archive.mjs:20` counts
  `biz_owner` as admin; `topic_archive.go:193` checks `TenantOwner ||
  Has(rbac.Admin)`. T2 makes the revoke door agree with the WUI and says so
  in its commit; it does not change the archive door (not in its brief).
- **N4. Topic set.** T2 reuses the `DeleteTopic` walk
  (`topic_archive_postgres.go:160`) for D6's set, and skips cards already
  revoked on their own.
- **N5. Seed rule home.** The rule text goes in a new
  `spawn:assets/seed-revoke-rule.txt`, rendered like `seed-truth-rule.txt`
  (`spool-env.inc.sh:108-112`), not into `spawn-core.inc.sh` (a hot shared
  file).

## 3. Proposed row briefs

Every row brief carries: `Epic: SPL-21`,
`Spec: csi-spl-doc/specs/195-message-revoke`, `Class: feature`, its `Kind:`,
its action-table row verbatim and its 2.2 bullet (R4), its R7 seat,
"re-measure every cited file:line on `origin/master` at work time", its red
control(s) seen RED then GREEN in the commit body (C2), its test column
(R2), release-note trailers (`csi-spl-doc/doc/help/release-notes.md`), and
the standing Never list (no revoke call on dev or prd before T6 places,
2.2 batch 2; no file outside `Files: ONLY`, no prd writes, no
installs, no keys, no owner-topic posts, public-repo hygiene, the repo's
commit identity with no AI trailers, explicit pathspecs, no force-push).
Each row files its own issue at placement under epic SPL-21 and cites it in
its commit subject scope, e.g. `feat(api, SPL-<n>): ... (spec 195 T2)`.

### 3.1 T1 - rdb: revoked columns, the log, the box queue, the policy

- **Kind:** `simple_coding`. **Vendor:** `claude`. **R7:** `agy`. **Batch:** 1. `PRE_PUSH_TIER=full`.
- **Files:** new `csi-spl-rdb/src/sql/postgres/spool-hub/<NNNN>_messages_revoked.sql`.
- **Work:** spec 4.3 "rdb": the three `messages` columns, the two partial
  indexes, `message_revocations` (PK `tenant_id, revoke_id`; `scope`
  `card|topic`; `reason NOT NULL` CHECK 1..200 characters; append-only
  trigger as other audit tables; RLS `ENABLE` + `FORCE`), `box_revokes` (PK
  `tenant_id, revoke_id, to_box`; `state queued|sent`; RLS),
  `tenants.message_revoke_policy` CHECK in (`authors_and_admins`,
  `admins`). No `op` column (Q3: no unrevoke).
- **Done and red controls:** applies twice on a throwaway Postgres; `\d
  messages` lists the three columns; `TestRLSCoversEveryTenantTable`
  green (red: drop one `FORCE`); a reason of 0 or 201 characters is refused
  (red: drop the CHECK).
- **Test column:** `api:store/rls_test.go` (run, not edited),
  `lint-migration`, `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.
- **Not touched:** `csi-spl-api/` Go, `csi-spl-wui/`, `csi-spl-orc/`.

### 3.2 T5 - box: the cap, the move to `revoked/`, every local reader skips it

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy`. **Batch:** 1.
- **Files:** 2.2 batch 1, T5.
- **Work:** `Caps []string` (`json:"caps,omitempty"`) on `wire.Frame`; the
  box's hello announces `revoke`; `wire/revoke.go` holds `TRevoke`
  (`revoke_id`, `msg_ids[]`, `task_ids[]`) and `TRevokeAck` (`revoke_id`); in
  `readLoop` a `TRevoke` frame is handled, never sent to `s.replies`
  (`hubclient.go:706`); the handler moves every inbox / archive / outbox /
  FleetRoot file of each msg id to `<root>/<id>/revoked/<subdir>/<file>`
  (D5), then sends `revoke_ack`; `Recv` and `Tail` skip `revoked/`; the hook
  `inject` / `inbox()` and `agent-inbox.sh` never read it.
- **Done and red controls:** spec T5's done test and red control.
- **Test column:** `api:spool/*_test.go`, `api:hubclient/*_test.go`,
  `api:wire/v2_test.go` (`TestHelloMsgVersionsOptional`, the optional-field
  pattern), `spawn:tests/test-agent-hook.sh`, `bash
  csi-spl-api/src/bash/tests/run-all-tests.sh`, `do_check_pre_push_lint`.
- **Not touched:** `api:hub/`, `api:store/`, `csi-spl-wui/`, `csi-spl-rdb/`.

### 3.3 T9 - source message ids (G8)

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy`. **Batch:** 1. `PRE_PUSH_TIER=full`.
- **Files:** 2.2 batch 1, T9 (P1).
- **Work:** a migration adds `fleet_asks.source_msg_ids uuid[] NOT NULL
  DEFAULT '{}'`; `spool ask --source-msg <uuid>` (repeatable) reaches the
  row through `action/ask.go` and `box_ask.go`; the placer writes one
  `Source-Msg: <uuid>` line per source next to `Ask-Topic:`
  (`spl_spawn_place_ask_topic` `:1432`); `do_spl_lane_issue place` records
  them on the issue. A brief without the line binds by topic, as today.
- **Done and red controls:** spec T9's, plus the ask round-trip (P1).
- **Test column:** `orc:tests/spl-spawn-place-*.tst.sh`,
  `orc:tests/asks.tst.sh`, `orc:tests/spl-lane-issue.tst.sh`, the
  `fleet_ask` store tests, the `cmd:` CLI tests that name `ask`, `bash
  csi-spl-api/src/bash/tests/run-all-tests.sh`, `bash
  csi-spl-iac/src/bash/tests/run-all-tests.sh`.
- **Not touched:** `api:hub/revoke*`, `csi-spl-wui/`.

### 3.4 T11 - contracts, then the user help

- **Kind:** `specs_and_docs`. **Vendor:** `agy` (backup `claude`; never
  `mistral`). **R7:** docs-only, after the land (2.7.3). **Batch:** 1 (push
  1a; push 1b when c-502 frees `wui-live-ws.md`, before T6), 5 (push 2).
- **Files:** 2.2 batch 1 and batch 5, T11.
- **Work:** push 1a writes every field, route, preflight, error and delta
  kind of 4.3 into `view-v1.md`, `http-v1.md` and the box wire contract;
  push 1b the `message_revoked` / `topic_revoked` frames into
  `wui-live-ws.md`; push 2 adds the menu rows and the revoked-card text to the help
  and runs `sync-help.mjs`.
- **Done and red control:** `lint-mdlinks` green (red: one broken new
  anchor); push 2: `node src/node/help/sync-help.mjs --check` rc 0 (red: the
  copy left out -> rc 1).
- **Test column:** pushes 1a and 1b: `cd csi-spl-iac && ./run -a
  do_check_pre_push_lint` (`lint-mdlinks`), `do_check_dist_hygiene`; push 2:
  also `csi-spl-wui/tests/unit/help-sync.test.mjs`, `sync-help.mjs
  --check` (seat N4), and `cd csi-spl-iac && WUI_E2E_RANGE=<sha>^..<sha>
  ./run -a do_check_pre_push_e2e` for the synced copy under `csi-spl-wui/`,
  which the post-land R7 line check reads (agy seat N3).

### 3.5 T2 - hub: endpoints, door, log, walker, frames, blanking

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy`. **Batch:** 2. **After:** T1, T9, SPL-7064.
  `PRE_PUSH_TIER=full`. Runs `rls_test.go`; adds the N3 `rlsTables`
  follow-up if the holder places it here (2.2 batch 1, T1).
- **Files:** 2.2 batch 2, T2.
- **Work:** spec 4.1-4.3 hub side and 6.1 (a): the door (author for an own
  browser-sent card under `message_revoke_policy`; tenant owner and `admin`
  for any card; `mayChangeTopic` for a topic; N3), `400 reason_required` /
  `reason_too_long`, `409 already_revoked` / `not_a_card`, `400 bad_scope`,
  `405` on `DELETE`, one `revoke_id` over the D6 set **and the same-act set
  of spec 5.2 / 6.1 (a)**: `mirror_of` DM mirrors, `copied_from` copies,
  `fwd_of` forwards (one hop by the column, P3c) and the answers to a
  revoked poll, all revoked with the source under the same `revoke_id` and
  listed by `GET …/revoke/effects`; `deliveries` of the rows set `expired`, the WUI frames, `ViewChanges` kind `revoke`, the view
  rows' `revoked` object and the blanking in every people-facing reader.
- **Done and red controls:** spec T2's done test and red controls, plus the
  same-act test: revoke a source card that has a mirror, a copy, a forward
  and (for a poll) an answer -> each of the four rows carries the source's
  `revoke_id` and its text is blanked; red: drop one hop (`fwd_of`,
  `mirror_of`, `copied_from` or the poll answers) -> that row's case reads
  it unrevoked and fails. The commit body names the T2-to-T3 window guard
  (2.2 batch 2).
- **Test column:** the new `revoke*_test.go` (the same-act cases in
  `revoke_walk_test.go`), `revoked_people_readers_test.go`,
  `api:store/view_test.go` and `api:hub/view_test.go` (the view rows, agy
  seat W2), the `view_changes*`,
  `link_preview*`, `issue_discussions*`, `embed_visitor_messages*` and
  `search*` tests, `api:hub/openapi_routes_test.go`,
  `api:store/rls_test.go`, `bash csi-spl-api/src/bash/tests/run-all-tests.sh`,
  `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.

### 3.6 T6 - WUI: menus, dialog, revoked rendering, frames, 19 locales, GCT (T8)

- **Kind:** `complex_coding`. **Vendor:** `claude` (never `mistral`). **R7:**
  `agy`. **Batch:** 4. **After:** T2, T3 and
  T4 served on dev and prd (`do_check_deploy_lag` on each sha, P3b, V1;
  T6 may code beside T4, only its push waits), T11 push
  1a and 1b, SPL-7064; SPL-7333 re-read at placement.
- **Files:** 2.2 batch 4, T6.
- **Work:** spec 4.2 and T6; "Revoke…" after Edit (`msg-menu.mjs:128`),
  "Revoke topic…" next to Archive (`:162`) and in `topic-menu.mjs`; both on
  the `touch` sheet (Q7); no revoke entry on a revoked card; the dialog's
  Revoke disabled until a 1..200 character reason; the effects list with
  box-side ones as "checked after the revoke"; every string a key in all 19
  locales; then **T8**: `cd csi-spl-orc && ENV=dev ./run -a
  do_spl_lang_review_gct` on the new keys, fold its references, run it again
  on the final text, commit its report and the `Lang-review: gct <run id>`
  line. The report goes to `csi-spl-wui/i18n/lang-review/<run id>.json`
  (the action's default, `spl-lang-review-gct.func.sh:42`, W5).
- **Done and red controls:** spec T6's and T8's.
- **Test column:** `tests/unit/msg-menu.test.mjs`, the two new unit tests,
  `tests/unit/i18n-*`, `cleancode`, `unused-exports`, `font-size`,
  `focus-tokens`, `pnpm run typecheck`, and every e2e file
  `cd csi-spl-iac && WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e`
  selects (rulebook 2.7.4).

### 3.7 T3 - hub: box-facing readers skip revoked rows, and the guard

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy`. **Batch:** 3. **After:** T2. `PRE_PUSH_TIER=full`.
- **Files:** 2.2 batch 3, T3.
- **Work:** spec 5.1, every row of its table that is in `csi-spl-api`; the
  guard test lists every `internal/store` function whose SQL reads
  `messages.body` or `messages.env` (spec 3.2's `git grep`) and fails on one
  not in its reviewed list.
- **Done and red controls:** spec T3's.
- **Test column:** new `api:store/revoked_box_readers_test.go` and
  `api:hub/revoked_box_readers_test.go` (one case per reader, both stores),
  new `api:store/revoked_readers_guard_test.go`; the existing reader tests
  it runs (2.2 batch 3); `bash csi-spl-api/src/bash/tests/run-all-tests.sh`,
  `PRE_PUSH_TIER=full` (seat N5).

### 3.8 T4 - hub: box queue, the `revoke` frame, drain, ack, the notice

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy`. **Batch:** 4. **After:** T2, T5, **T3** (`memory.go`,
  P3a). `PRE_PUSH_TIER=full`.
- **Files:** 2.2 batch 4, T4.
- **Work:** spec 4.3 "Box frames" and 5.4: `box_revokes` rows `queued` for
  every box holding a delivery or an end; sent at once to a connected box
  whose session announced `revoke`; drained after `QueuedFor` on hello;
  `revoke_ack` -> `sent`; the `note` notice `REVOKED <msg_id>` (or
  `REVOKED-TOPIC <task_id>`) stored on the task, never quoting the text.
- **Done and red controls:** spec T4's.
- **Test column:** new `api:store/box_revokes_test.go`,
  `api:hub/revoke_box_test.go`, `revoke_notice_test.go` and
  `hello_revoke_drain_test.go` (the drain on hello; the existing
  `hub_hello_test.go` runs, not edited; seat N5), `bash
  csi-spl-api/src/bash/tests/run-all-tests.sh`, `PRE_PUSH_TIER=full`.

### 3.9 T7 - WUI e2e

- **Kind:** `tests`. **Vendor:** `claude`. **R7:** `agy`. **Batch:** 5. **After:** T6.
- **Files:** new `csi-spl-wui/tests/e2e/msg-revoke.test.mjs`.
- **Done and red control:** spec T7's, on the generated bundle, mock-served
  (`BASE_URL=<bundle> pnpm run test:e2e msg-revoke`).
- **Test column:** `csi-spl-wui/tests/e2e/msg-revoke.test.mjs` itself, and
  `cd csi-spl-iac && WUI_E2E_RANGE=<sha>^..<sha> ./run -a
  do_check_pre_push_e2e` (seat N4).

### 3.10 T10 - orc: the box-side walker, outcomes, placer refusal, seed rule

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy`. **Batch:** 3. **After:** T2, T9.
- **Files:** 2.2 batch 3, T10.
- **Work:** spec 6.1 (b) and 6.2: `do_spl_revoke_effects` (dry run unless
  `DRY_RUN=0`) finds lanes by `Source-Msg` / `Ask-Topic`, unlaunched briefs,
  owner orders; declines open asks `revoked <revoke_id>`; refuses a queued
  row; sends a running lane the notice and the holder one form request per
  lane, never stopping it; lifts an owner order only on the owner's revoke;
  flags commits, deploys, applies and outside effects, never reverts; reports
  "unknown", never "none". The sweep adds `AND l.revoked_at IS NULL`
  (`spl-unanswered-sweep.func.sh:627`); the tick drops revoked asks; the seed
  rule (5.4, N5).
- **Done and red controls:** spec T10's.
- **Test column:** new `orc:tests/spl-revoke-effects.tst.sh`,
  `orc:tests/asks.tst.sh`, the sweep and spawn-place tests, the seed test,
  `bash csi-spl-iac/src/bash/tests/run-all-tests.sh`,
  `do_check_pre_push_lint`.

## 4. The live proof T12

Spec T12, after T2-T7 are served on dev and prd
(`cd csi-spl-orc && SHA=<sha> ENV=<env> ./run -a do_check_deploy_lag`) and
the proof box's sidecar runs a T5 build: dev test tenant first, then the prd
`e2e` tenant, on the owner's GO (Q2). Revoke a card an agent received; on
that agent's box `spool recv` and `spool hub-tail` do not show it;
`message_revocations` +1; the `box_revokes` row `sent`. Red: the same run
before T3 is served shows the text (read from the run log, not re-run on
prd). The report quotes each command and its output (R12).

## 5. Placement checklist for the holder

1. Before each batch: `lane-map.sh --check <row paths>` per row (R3);
   `git log origin/master --grep='spec 195 T<n>'` empty (R4).
2. Batch 2 (T2) and T6 wait for SPL-7064 (c-073); T6 also re-reads
   SPL-7333, waits for c-310 (v1.2 R3, 2.3) and for T11 push 1b (c-502, W4); each read by its
   landing commit with `git merge-base --is-ancestor <sha> origin/master`.
   T4 waits for T3 to land (P3a); T6's push for T2, T3 and T4 served on
   dev and prd (P3b, V1, `do_check_deploy_lag` on each sha).
3. Each brief names its R7 seat (section 2), and T12's brief carries the
   owner's GO message id.
4. Status by git only (R6): `git log origin/master --grep='spec 195 T'
   --format='%h %cI %s'`.

## 6. Not in this round

Spec 195 section 9 (reverts, rollbacks, transcript rewrites, agent revokes,
unrevoke). Forwards are in this round: spec 185 F1's `fwd_of` is on trunk
(P3c, T2).

## 7. Risks

- `spl-spawn-place.func.sh`, `openapi.json`, the locales and
  `spool-client*.mjs` are edited by many lanes; a batch may wait for one
  (2.3).
- Five batches, two of them gated on "served on dev and prd" (T6 after T3 and T4,
  T11 push 2 and T12 after T6): the round is longer than v0.1's four, the
  price of never showing Revoke before the readers skip revoked rows.
- T5 and T4 deploy on different paths (box binary vs Cloud Run hub); the
  cap gate (N2) keeps a mixed fleet safe.

## 8. Versions

| version | what |
|---|---|
| v0.1 | first plan, on `3b9ece70e`: 12 rows (10 change rows, T8 in T6, T12 a run) in 4 batches; plan changes P1-P7; R3 at 03:52-03:56Z; two owner questions |
| v1.0 | seat `c-519` FAIL on v0.1 (`905a1f5fa`, seat file `c00e369e9`) folded in. W1: T2 revokes the same-act set (`mirror_of`, `copied_from`, `fwd_of`, poll answers), stale section 6 line dropped (P3c). W2: T6 after T2 and T3 served on dev and prd, batch 4, the T2-to-T3 window guard named (P3b). W3: T4 lists `memory.go`, after T3, batch 4 (P3a). W4: T11 push 1 split, 1b (`wui-live-ws.md`) waits for c-502, T6 waits for 1b; R3 re-read 05:53-05:56Z. W5: T8 report under `csi-spl-wui/i18n/lang-review/`. N1 seat id; N2 deploy migrates first (2.2); N3 `rlsTables` follow-up (T1 / T2); N4 test columns for T7, T11; N5 test files named per row; N6 the vendor column binds; N7 no target box per row, as the spec 192 plan (the holder picks the box at placement). 5 batches |
| v1.1 | seat `c-519` FAIL on v1.0 (`772ed7254`, seat file `a21a3b57e` section 12) folded in. V1: T6's push waits for T4 served on dev and prd as well as T2 and T3, since only T4 writes `box_revokes` (2.1 T6 row, 2.2 batch 4 and the T2-to-T3 window, P3b, 3.6, section 5 item 2, section 7). V2: `Files:` pointers fixed (3.4 batch 1 and 5; 3.6 batch 4). M1: exit-4 list noted at 8 (2.3) |
| v1.2 | `agy` seat `a-966` FAIL on v1.1 (`758e4dc74`, seat file `review/a-966-spec195-seat-agy` `98da06999`) folded in, after the owner's 16:25Z `agy` / `grok` announcement lapsed waiver `1a7c70da`. W1: Status, section 2 (live kinds and mix at 17:41Z, R7 `agy` with no `claude` fallback, T11 on `agy` / backup `claude`) and section 9 (cross-vendor seat) updated. W2: T2 lists `store/view.go`, `store/view_postgres.go`, `hub/view.go` and the two `view_test.go` (1.2, 2.2 batch 2, 3.5). W3: T6 lists `view-api-core.mjs`, `MessageMenu.vue`, `mjs-shims.d.ts`, `spool.ts`, `useCardMove.ts` and the frame subscribers `TopicPane.vue`, `useSpoolEvents.ts`, `stores/channel.ts` (1.2, 2.2 batch 4). N1: R3 re-read on T6, c-310 added (2.3, section 5). N2: rdb claims at `0358` (1.1). N3: T11 push 2's synced copy and the post-land e2e line check (2.2 batch 5, 3.4). File:lines of the additions on `6622ff476` |

## 9. Panel

Until about 2026-12-06T16:25Z: same-vendor panel under waiver `1a7c70da`
(`claude` planner `c-499`, `claude` seat `c-519`, which replaced `c-897`
before any review), while `agy` was out of quota and `grok` off on prd.
The owner then announced `agy` and `grok` available (ask `9d30870a`), the
waiver lapsed for verdicts after it (holder ruling, ask `1f4fa741`), and the
holder asked a cross-vendor `agy` seat, `a-966`, on v1.1. `mistral` sits on
no review seat.

| seat | vendor | sha | verdict |
|---|---|---|---|
| `c-519` | `claude` (same-vendor panel, waiver 1a7c70da) | v0.1 `905a1f5fa0a1014de154ccf506dac8939dbc9dc3` | FAIL (W1-W5; seat file `review/c002-spec195-build-claude-seat` `c00e369e9`) |
| `c-519` | `claude` (same-vendor panel, waiver 1a7c70da) | v1.0 `772ed7254fe809e629d6fb3820ec82e2c2170343` | FAIL (V1, V2; seat file `a21a3b57e` section 12) |
| `c-519` | `claude` (same vendor; after the 16:25Z lapse it does not carry the plan alone) | v1.1 `758e4dc74cdca2d54cf277f3f1014b11f15bebe9` | PASS + signature (seat file `ecbd1bbe3`) |
| `a-966` | `agy` (cross-vendor) | v1.1 `758e4dc74cdca2d54cf277f3f1014b11f15bebe9` | FAIL (W1-W3, N1-N3; seat file `review/a-966-spec195-seat-agy` `98da06999`) |
| `a-966` | `agy` (cross-vendor) | v1.2 (pending) | pending |
| holder | dispatch holder | v1.2 (pending) | pending |

## 10. Open points for the owner

Two questions, one form. The first option of each is the recommended one.

```poll
Q1. Spec 195 has 12 rows; a round holds at most 10. How should T8 (the language check) and T12 (the live proof) count?
(A) T8 runs inside T6 (the push gate already needs its Google Translation check), T12 is a run, not a change row: 10 rows, one round
(B) Keep T8 as its own row after T6 and allow 11 change rows in this round
(C) Split into two rounds: hub and box (T1-T5, T9) first, then WUI, orc and docs
Q2. T12 revokes a test card in the prd e2e workspace and needs the proof box's sidecar on the new build. May it run once T2-T7 are live on dev and prd?
(A) Yes: GO now for that one dev-then-prd run, reported in this topic
(B) No: ask me again when T2-T7 are live
```

- **Q1 A** keeps one round and loses no check: the `wui-lang-review` push
  gate refuses T6's locale keys without `Lang-review: gct <run id>` (P5).
  **B** breaks rulebook 1.1's cap for this round only. **C** adds a planner
  round trip; the second round waits for the first anyway.
- **Q2 A** lets T12 run as soon as its rows are served; the run touches only
  the `e2e` workspace and the one proof box. **B** adds one round trip to you
  at the end.
