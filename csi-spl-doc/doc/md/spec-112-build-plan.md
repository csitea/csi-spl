# Spec 112 section 13 build round - plan v1.0 (10 rows in 7 batches, plus 1 follow-up row)

Epic: SPL-2396  
Spec: csi-spl-doc/specs/112-goals-strategy-roadmap (v1.4, tasks.md v1.3)  
Class: feature  
Kind: specs_and_docs  
Issue: SPL-6609  
Topic: 7653cb85-3382-459f-b6e1-feda580bf9c5  
Discussion: 7653cb85-3382-459f-b6e1-feda580bf9c5 (t1; the dispatch holder owns it; the planner reports on task `dispatch-7653cb85`)

Owner HUM-10, by pointer:

- t1 `7653cb85`, poll `7525ddb9`, msg `05ee72c6` (2026-11-26 14:59Z): **GO**
  on "Plan the spec 112 build round now?".
- Earlier answers built into spec 112 v1.4 (`421d354c5`, `802792297`,
  SPL-6483): form `c9291a5c`, Q1-Q6 (spec section 13.8). Not asked again here.
- Rules: [rounds-rulebook.md](rounds-rulebook.md) R1-R16, sections 1-3 and 5.
  The rulebook wins over this plan.

**What this round is.** Spec 112 section 13 (milestones as records, epic
dates with a computed roll-up, explicit mark-done and "to transfer", the
`/roadmap` timeline, the calendar read projection) names eleven build tasks in
`csi-spl-doc/specs/112-goals-strategy-roadmap/tasks.md` section 8, lanes
L11-L21 in its section 9. Nothing of them is on `origin/master` (1.1). This
plan re-measures each task's sites on one sha, keeps the order tasks.md gives,
orders the rows into batches of disjoint files (R1), names each row's kind,
author vendor, R7 reviewer, red control and test column (R2), checks the live
and queued lanes (R3), and proposes one brief per row. It writes no code and
edits neither spec 112 nor its tasks.md.

**Eleven tasks, ten rows.** Rulebook 1.1 caps a round at 10 rows. The
eleventh task in tasks.md order with the least waiting cost, **L21 (DOC-3)**,
a docs-only row, is the first row of a follow-up round of this build (the
pattern of rulebook 5.1: "a 4th candidate is the first row of the next
round"). Its brief is in this plan (7.11), so it needs no second planner. When
it places is note H1 (6.2).

**Status: v1.0, folding the panel seat's FAIL on v0.1 (`c-116`, W1-W2,
N1-N8; section 9), for its re-review and the dispatch holder's GO.** Planner: `c-109` (`claude`, the backup vendor for
`specs_and_docs`: agy is out of quota, re-placement ruling of `c-001`,
2026-12-04 11:5xZ, task `dispatch-unpause-requeue`). Panel seat:
`c002-spec112-build-claude-panel-seat` (`claude`, seated as `c-116`). The
plan does not land on master until that seat signs PASS and the holder
gives GO.

**One sha.** Every file:line read in v0.1 is on **`59c09a5c6`**
(`59c09a5c6ad19f45a6cb47f49761bdf94bcb8282`, `origin/master` at
2026-12-05T16:56Z after a fresh fetch), with `git show` / `git grep`, n=1 per
command. Spec 112's last change on that sha: `git log -1 --format=%h 59c09a5c6
-- csi-spl-doc/specs/112-goals-strategy-roadmap/` -> `802792297` (v1.4). The
v1.0 folds (F6, F10, the lane map) are read on **`422c5f701`**
(`origin/master` at 2026-12-05T18:28Z after a fresh fetch); spec 112 is
unchanged between the two shas. Lane map, queue and vendor picks are live
state and carry their own times.

No credential path, token, personal name, OS user name, box name or customer
name appears in this plan or in any proposed row brief.

## 1. Baseline

### 1.1 Nothing of section 13 is built

- `git grep -c 'needs_transfer\|roadmap_completion_audit\|RoadmapTimeline\|roadmap/timeline' 59c09a5c6 -- csi-spl-api csi-spl-rdb csi-spl-wui/src csi-spl-orc`
  -> no output (0 matching files).
- Every new file tasks.md section 8 names is absent on `59c09a5c6`
  (`git show 59c09a5c6:<path>` fails for each), e.g.
  `api:store/milestones.go`, `api:hub/milestones.go`,
  `api:hub/calendar_milestones_test.go`, `cmd:milestone.go`,
  `wui:components/RoadmapTimeline.vue`, `wui:utils/roadmap-timeline.mjs`,
  `csi-spl-wui/tests/e2e/roadmap-timeline.test.mjs`,
  `csi-spl-wui/tests/e2e/calendar-milestones.test.mjs`.
- `milestones` today exists only as a field of a goal (`api:hub/roadmap_goal_docs.go:74`,
  HUB-3) and a word in a comment (`api:hub/calendar_sync.go:20`); no table.

### 1.2 What sections 1-12 already put on master (built on, not re-planned)

Each sha below: `git merge-base --is-ancestor <sha> 59c09a5c6` -> rc 0.

| task | landed | what section 13 builds on |
|---|---|---|
| RDB-1 / STORE-1 | `961dbaaaf` (`0156_calendar_source_key.sql`), `0198be10c` | `calendar_events.source_key`; `UpsertCalendarBySourceKey`. Section 13 writes **no** `calendar_events` row (13.6): L14's control |
| HUB-1 / HUB-2 | `f6aa81630`, `21b6622a7` (`0162_tenant_roadmap_public.sql`) | `PUT /v1/calendar/sync`, `goal:<Gnn>:m:<key>` synced milestones: the read-only pins L16 shows (W6) and L18 keeps apart (`data-synced="true"`) |
| HUB-3 / ORC-2 fix | `c52eed566`, `caa58bdbc`, `493781aa6` | in-app goal docs; `specs` / `done_lines` props; L16's dangling `goal_id` chip (N6) reads goal ids from them |
| HUB-4 | `108a577d9` | goal fields on the event reads (`calendar.go`, `calendar_web.go`): L14 extends `calendar.go` beside them, `?source_key=` unchanged |
| WUI-1 / WUI-3 | `roadmap.vue`, `RoadmapSpecTable.vue`, `RoadmapGoals.vue` | the `/roadmap` page L16 adds its timeline tab to; `roadmap-page` and `roadmap-spec-table` markers in `perf-budget.py:86` |
| WUI-2 | `calSynced` (`calendar-event-form.mjs:166`), `calEditable` (`:176`) | the read-only branch L18 extends for `source: 'milestone'` and `'epic'` |

Two section 1-12 tasks are still `[ ]` in tasks.md and are **not** in this
round: **I18N-1** (measured: 52 `roadmap.*` / `goals.*` keys in `en.json`,
0 missing from `fi.json`, 1 left identical to English, so its box looks
done but unticked) and **ORC-4** (`git ls-tree --name-only 59c09a5c6
csi-spl-orc/src/bash/run/ | grep -c spl-goals-retrospective` -> 0, not
built). Reported to the holder as note H6; not this lane's to fix.

### 1.3 Sites, re-measured on `59c09a5c6`

`api:` = `csi-spl-api/src/go/spool-hub-api/internal/`, `cmd:` =
`csi-spl-api/src/go/spool-hub-api/cmd/spool/`, `rdb:` =
`csi-spl-rdb/src/sql/postgres/spool-hub/`, `wui:` = `csi-spl-wui/src/`.

| site | what lives there on `59c09a5c6` | used by |
|---|---|---|
| `rdb:` head | `git ls-tree --name-only 59c09a5c6 csi-spl-rdb/src/sql/postgres/spool-hub/ \| tail -1` -> `0354_fleet_lanes_paused.sql` (tasks.md says `0323`: drift); `git ls-remote origin 'refs/rdb-claims/*'` -> highest claim `0356`. L11 claims its own number at work time with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next` | L11 |
| `rdb:0047_issues.sql` | `issues.deadline timestamptz NULL` `:61` | L11 (epic backfill to `end_date`) |
| `rdb:0181_issue_events.sql`, `rdb:0347_issue_reviewer.sql` | `issue_events_record()` first `:65-110`, trigger `:112-113`; **redefined by 0347** (`issue_events_field_check` dropped and re-added `:29-32` with `reviewer`; `CREATE OR REPLACE FUNCTION issue_events_record()` `:34`) | L11 extends the 0347 definition (note F3) |
| `rdb:0174_workspace_vendor_keys.sql` | RLS `ENABLE` + `FORCE` `:92-93`, `tenant_scope` `:94`, `operator_scope` `:108`, append-only function `:116` and trigger `:124` | L11 (the shape of `roadmap_completion_audit`) |
| `api:store/crosstenant_test.go` | `seedTenantAll` `:30`; `appendOnlyTables` `:974` (tasks.md says `:908`: drift) | L11 |
| `api:store/public_export_grants_test.go` | `TestPublicExportGrantsEqualAllowList` `:185` | L11 |
| `api:store/rls_test.go`, `rls_failclosed_test.go` | `TestRLSCoversEveryTenantTable` `rls_test.go:113`; `TestRLSPoliciesFailClosed` `rls_failclosed_test.go:252` | L11 |
| `api:store/issues.go` (1191 lines) | `ErrInvalidIssue` `:89`; Memory `CreateIssue` `:751`, `UpdateIssue` `:810`, `ListIssues` `:968`, `DeleteIssue` `:998` | L12 |
| `api:store/issues_postgres.go` (821) | `CreateIssue` `:138`, `UpdateIssue` `:281`, `ListIssues` `:387`, `DeleteIssue` `:435` | L12 |
| `api:store/issue_history.go` | `issueChanges` `:109` (memory parity of `issue_events_record`) | L12 |
| `api:store/issue_epic_close_test.go` | `TestEpicCloseArchivesIssues` `:18` (SPL-1643, stays green; not in L12's files, in its test column) | L12 |
| `api:store/channel_move_issues_postgres.go` (225) | the cross-workspace channel move of issues | L12 (clear `milestone_id` and the transfer fields, W4) |
| `api:hub/issues.go` (1270) | `issueJSON` `:42`, `issueRequest` `:157`, `s.updateIssue` `:428`, `fanoutIssue` `:516`, `epicSummary` `:842-852` (`total`, `done`, `canceled`, `counts`; no `pct`), `routeIssues` `:900-903` | L13 |
| `api:hub/calendar.go` (1272) | `calendarEventJSON` `:70` (`source` `:72`), `deadlinesIn` `:650`, `calendarMarks` `:766`, `routeCalendar` `:1243-1265`, **`routeWorkItems` `:1269-1272` registers `routeIssues` and `routeCalendar`** | L14 (sole owner); L13 never edits it (note F4) |
| `api:hub/server.go` (1052) | `s.routeWorkItems(mux)` `:567` | L13 (adds its own `s.routeMilestones(mux)` line here) |
| `api:hub/openapi.json` | `/v1/calendar/events` `:2431`, `/v1/calendar/marks` `:2633`: 200 body "to be filled from the contract" | L13 (new routes); L14 needs no edit (note F7) |
| `api:hub/openapi_routes_test.go` | `TestOpenAPIRoutes` `:314` | L13 |
| `api:wire/wire.go` (1305) | `TIssue = "issue"` `:45` | L15 |
| `api:hub/ws.go` (1307) | `wire.TIssue` dispatch `:172`, `:225`; `senderRefusal` `:903` | L15 |
| `api:hub/issues_agent.go` (333) | `onIssue` `:29`, `agentIssueOp` `:54` | L15 |
| `cmd:main.go`, `cmd:usage_test.go` | usage text (comment `main.go:163`); `TestUsageNamesEveryVerb` `usage_test.go:16` | L15 |
| `api:mcp/mcp.go` | `IssueIn` `:71`, tool `spool_issue` `:183` | L15 |
| `api:hubclient/issue.go`, `api:action/issue.go` | the issue client and action L15's `milestone.go` twins mirror | L15 |
| `wui:pages/roadmap.vue` (147) | `RoadmapGoals` async `:61`, `fetch('/roadmap.json')` `:98` | L16 |
| `wui:utils/roadmap-goals-api.mjs` | calls the hub with plain `fetch` (`:38`, `:55`), not through `spool-client-lazy.mjs` | L16 (its `roadmap-timeline-api.mjs` follows it) |
| `wui:utils/live-ws.mjs` | `FRAMES` `:20`, `issue: 'issue'` `:74` | L16 (a `milestone` frame, note F6) |
| `wui:utils/issues-view.mjs` | `epicProgress` `:304-307`: `Math.round(done * 100 / (total - canceled))` | L12 (roll-up matches it, W1a), L16 (cards import it) |
| `csi-spl-orc/src/bash/scripts/perf-budget.py` | roadmap markers `:86`, `initial_names` `:178` | L16 |
| `csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json` | `ci_initial_gzip_kb` 155.0 `:4`, `ci_roadmap_route_gzip_kb` 25.0 `:10`; CI metric 153.2 KB `:27` (n=6 wf 10 runs, 2026-11-30): **1.8 KB headroom** | L16, L17 (note F9) |
| `wui:utils/sidebar-tabs.mjs` | `tabForPath` `:70-93`: no `/roadmap` branch, so it returns `null` | L17 |
| `wui:composables/useSidebarRailOnly.ts` | `issuesRailOnly` `:14`, `railOnly` `:38` | L17 |
| `wui:utils/rail-order.ts` | `RAIL_IDS` `:120` (untouched by every row) | L17 (control) |
| `wui:components/IssueEpicsPanel.vue` (115) | `epicProgress` use `:37-43`, import `:51` | L17 |
| `wui:pages/issues.vue` (2700), `wui:composables/useIssueCtxMenu.ts` (221), `wui:utils/issues.mjs` (640), `wui:utils/spool-client-lazy.mjs` (3107) | the Issues page, its row menu, its mock and the client | L17 |
| `wui:utils/calendar-event-form.mjs` (431), `wui:utils/calendar-mock.mjs` (335), `wui:components/CalendarMainView.vue` (882), `CalendarEventPopover.vue` (142), `CalendarPhone.vue` (844), `CalendarPhonePeek.vue` (505) | the calendar's read-only branch and its mock | L18 |
| `wui:node/test/e2e-shard-weights.txt` (598) | `calendar-synced.test.mjs` `:200`, `roadmap-goals.test.mjs` `:495`, `roadmap.test.mjs` `:496` | L18, L19 (serialised) |
| `csi-spl-wui/i18n/locales/` | 19 files (`ls \| wc -l` -> 19) | L16, L17, L18, L20 (serialised) |
| `csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh` | `do_spl_lang_review_gct`; report to `LANG_GCT_OUT_DIR/<run id>.json` (`csi-spl-wui/i18n/lang-review/`), `Lang-review: gct <run id>` line checked by the pre-push part `wui-lang-review` | L16, L17, L18, L20 (note F8) |
| `csi-spl-doc/specs/039-spool-issues/contracts/issues-v1.md` (394), `csi-spl-doc/specs/089-calendar-section/spec.md` (408), `csi-spl-doc/goals/README.md` (53) | the contracts L21 documents | L21 |

## 2. Findings against tasks.md v1.3 (folded into the rows, tasks.md not edited)

- **F1, rdb head.** tasks.md RDB-3 says "highest on disk `0323`"; on
  `59c09a5c6` it is `0354`, claims to `0356` (1.3). L11 takes its number from
  `do_rdb_migration_next` at work time, never from either figure.
- **F2, `appendOnlyTables`.** At `crosstenant_test.go:974`, not `:908`.
- **F3, `issue_events_record()`.** The newest definition is 0347's (it adds
  `reviewer`), not 0181's. L11's `CREATE OR REPLACE` starts from the newest
  definition on master at work time and keeps every field it records
  (`reviewer` included), adding `start_date`, `end_date`, `milestone_id`,
  `needs_transfer`; its `issue_events_field_check` is re-added with the full
  list. Control: dropping `reviewer` from the new function makes a reviewer
  change record no event (a case in `milestones_migrate_test.go`).
- **F4, route wiring.** `routeIssues` and `routeCalendar` are registered
  together by `routeWorkItems` in `calendar.go:1269-1272`, which `server.go:567`
  calls. L13 wires `s.routeMilestones(mux)` as its own line in `server.go`
  beside `:567` and never inside `routeWorkItems` (W4: `calendar.go` is L14's
  alone); the new `/v1/issues/{ref}/mark-done` and `/v1/issues/{ref}/transfer`
  go in `routeMilestones` or in `routeIssues` (`issues.go`, L13's), never in
  `calendar.go`.
- **F5, the roll-up's one rule.** The rounding lives in the WUI today
  (`issues-view.mjs:304-307`, `Math.round`, round half up for the
  non-negative values it sees); the hub's `epicSummary` (`:842-852`) has no
  `pct`. L12's shared roll-up computes `pct` with the same rule
  (`2/3 -> 67`) and L16's cards show the hub's `pct`, which must equal
  `epicProgress` of the same counts (a unit case in `roadmap-timeline.test.mjs`).
- **F6, live `milestone` frame (v1.0, panel W1).** No row of tasks.md owns
  `wui:utils/live-ws.mjs`, whose `FRAMES` map (`:20`) names `issue` (`:74`)
  but no `milestone`. A frame type with no `case` in its dispatch switch
  (`:580-595` on `422c5f701`) falls to `default: answerRequest(c, f)`
  (`:595`, defined `:747`), which drops a frame with no `req_id`, so a
  `milestone` frame never reaches a handler without a `case`. The handler
  list is typed twice more: `useLive.ts` (`onIssue` `:131`, `:238`, its
  return `:242`) and the `~/utils/live-ws.mjs` module declaration in
  `types/mjs-shims.d.ts` (`:303`, `onIssue?` `:337`); a new `onMilestone`
  missing from the shim fails `pnpm run typecheck`. So L16 owns all three
  files, unconditionally (section 4, Batch 4; R3 in 5), and its tests cover
  them (`live-ws.test.mjs`, 7.6). `live-ws` loads in its own chunk, not the
  initial one (`perf-budgets.json:25`, SPL-6342). Dropping the separate frame
  instead (milestone changes ride the `issue` frame) would depart from
  tasks.md HUB-5 and needs the holder's word; this plan keeps the frame.
- **F7, calendar OpenAPI.** The `/v1/calendar/events` and `/marks` 200 bodies
  are not filled in `openapi.json` (`:2431`, `:2633`), so L14 adds no
  `openapi.json` edit and the file stays L13's in Batch 3.
- **F8, locale text.** `i18n-untranslated.test.mjs` refuses a rise of a
  locale's values left identical to English (developer guide 2.7.3), and the
  pre-push part `wui-lang-review` refuses a locale change without its
  `Lang-review: gct <run id>` line. So the "draft keys" of L16, L17 and L18
  are written translated from a `do_spl_lang_review_gct` run (its references
  folded in, its report committed), never as English copies; L20 then re-runs
  the check over every section 13 key once the strings are frozen and folds
  each `differs` row (spec 13.4.4, the fleet language rule).
- **F9, initial bundle.** CI reads 153.2 KB against the 155.0 ceiling (1.8 KB,
  1.3). L17's `tabForPath` and `roadmapRailOnly` code sits in the sidebar,
  which loads at first paint; spec 13.4.4 estimates ~40 B raw (an estimate,
  not a reading). L16 and L17 each read `perf-budget.py bundle` on their tree
  before the push and quote the number in the commit body.
- **F10, the channel-move catalogue (v1.0, panel W2).** Every table with a
  `tenant_id` column needs an entry in `api:channelmove/catalogue.go`, or
  `TestCatalogueCoversEveryTenantTable` (`catalogue_test.go:567`, gate C2 of
  spec 169) fails the build. L11's two new tenant tables, `milestones` and
  `roadmap_completion_audit`, have none, and v0.1 kept L11 off every
  non-test Go file. Spec 192 L5 met the same trap (`60876873d`, the fix
  push). So L11 owns `catalogue.go` and classifies both tables in the same
  push. Proposed classes, which L11 confirms against the columns it
  writes: `milestones` is `NotChannel` (a workspace's roadmap; a moved
  epic's `milestone_id` is cleared by L12, W4); `roadmap_completion_audit`
  follows the audit rule of spec 169 section 5.2 (`Moved`, its rows about
  the moved issue numbers, as `operator_audit` at `catalogue.go:132`), or
  `NotChannel` with its reason if its rows name no channel item. The test
  enforces an entry, not a class; the R7 seat checks the class.

## 3. Rows

Kinds follow the fleet kind table and tasks.md section 8. Live picks,
`LANE_MIX_KIND=<kind> ./run -a do_spl_lane_mix` (csi-spl-orc,
2026-12-05T17:00Z), and `ENV=prd ./run -a do_spl_hub_agent_kinds` (17:00Z:
`off [grok,qwen], paused []`):

| kind | pick at 17:00Z | main / backup | for this round |
|---|---|---|---|
| `complex_coding` | `claude` | `claude` / `agy` | `claude` |
| `simple_coding` | `agy` | `claude` / `agy` | `claude` while agy is out of quota (re-placement ruling, to about 2026-12-10T17:4xZ); never `mistral` (no coding) |
| `tests` | `claude` | `claude` / `agy` | `claude` |
| `i18n` | `agy` | `agy` / `claude` | `claude` while agy is out; the required check is `do_spl_lang_review_gct`, an agy review optional |
| `specs_and_docs` | `agy` | `agy` / `claude` | `claude` while agy is out; never `mistral` on a review |

No row is `Kind: secret`: no row handles a credential, a key or a login
file. Issues and milestones are workspace content under RLS, not secret
class. No WUI row goes to `mistral` (developer guide 5.1).

**R7 review (rulebook 2.7.2).** Every row is `claude`-authored today, so its
cross-vendor reviewer is `agy`. While agy is out of quota the R7 seat is a
`claude` seat under **waiver 1a7c70da** (same-vendor review, the holder's
GO by hand), or an agy seat on its claude fallback model (rulebook 2.7.2's
exception), whichever the holder places; an agy seat takes over once agy's
quota is back. A row an `agy` lane authors gets a `claude` reviewer.
`mistral` sits on no review seat; `grok` is off on prd.

### 3.1 Action table

| row | task | what | kind | vendor | R7 reviewer | red control (tasks.md, plus this plan's) | depends on | batch |
|---|---|---|---|---|---|---|---|---|
| L11 | RDB-3 | rdb: `milestones` + RLS, epic `start_date`/`end_date`/`milestone_id`, epic `deadline` backfill + `issues_epic_no_deadline_check`, `needs_transfer` + `transfer_*` + CHECKs + index, append-only `roadmap_completion_audit` + RLS, `issue_events_record()` extended (F3), both new tables in the channel-move catalogue (F10) | `complex_coding` | `claude` | `agy` (claude seat under waiver 1a7c70da while agy is out) | drop `tenant_scope` on the audit table -> `TestRLSPoliciesFailClosed` fails; `deadline` or `needs_transfer = true` on an epic, or no append-only trigger -> `milestones_migrate_test.go` fails; `reviewer` dropped from the function -> its case fails (F3); either new table left out of `catalogue.go` -> `TestCatalogueCoversEveryTenantTable` fails (F10) | none | 1 |
| L12 | STORE-2 | store: milestones CRUD, epic dates, derived `overdue`, shared roll-up (F5), `MarkEpicDone` / `MarkMilestoneDone`, `TransferIssues`, auto-archive (W5), audit rows, channel-move clear (W4) | `complex_coding` | `claude` | as L11 | done epic left unarchived after its last flagged child moves (W5); no audit insert; `kind: "epic"` on a flagged row (W3d); `milestone_id` copied raw on channel move (W4) -> a test fails | L11 live on dev and prd (H2) | 2 |
| L13 | HUB-5 | hub: milestone, mark-done, transfer, timeline and audit routes, `OPTIONS`, `milestone` / `issue` frames, issue JSON and `epicSummary` fields, filters, W2 `deadline` refusal, Q4 guest guard, Q6 RBAC in `s.updateIssue`, `use_mark_done` guard, `openapi.json`; `routeMilestones` in `server.go` (F4) | `complex_coding` | `claude` | as L11 | no Q6 check on manual epic close (W3a), flag-clearing relink (W3b) or `mark-done` -> the non-creator member test fails; no Q4 guard -> the `channel_guest` timeline test fails; `deadline` allowed on an epic -> the W2 test fails | L12 | 3 |
| L14 | HUB-6 | hub: calendar read projection of milestones (`target_date`) and open epic `end_date`s (Q5 = A), no `roadmap_url`, no `calendar_events` write, none to `channel_guest`, `demo_user` or the public read | `simple_coding` | `claude` | as L11 | `milestonesIn` off; `roadmap_url` on a DB milestone or epic (W1); an epic `start_date` span; a row copied into `calendar_events`; no `channel_guest` guard -> `calendar_milestones_test.go` fails | L12 | 3 |
| L15 | CLI-1 | wire + cli + mcp: `wire.TMilestone`, `TIssue` `mark-done` / `transfer`, `spool milestone`, `spool issue` flags and verbs, Q6 on the agent path, `spool_milestone` / `spool_issue` | `simple_coding` | `claude` | as L11 | no `senderRefusal` or no Q6 check on `spool issue update --parent` of a flagged issue (W3c) -> the agent auth test fails; a verb left out of `usage` -> `TestUsageNamesEveryVerb` fails | L13 | 4 |
| L16 | WUI-4 | wui: `/roadmap` timeline, Issues \| Roadmap switcher, bare `/roadmap` guard, cards, dialogs, transfer drawer, phone agenda, live `milestone` frame in `live-ws.mjs`, `useLive.ts` and `mjs-shims.d.ts` (F6), `roadmap-timeline` perf marker, translated keys (F8) | `complex_coding` | `claude` | as L11 | `RoadmapTimeline.vue` imported from `app.vue` -> `"roadmap-timeline"` in `initial_names()`; signed-out `/roadmap` calling `/v1/roadmap/timeline` -> unit test fails; a card `pct` unequal to `epicProgress` of its counts -> unit case fails (F5); the `milestone` `case` dropped from `live-ws.mjs` -> a `live-ws.test.mjs` case fails (F6) | L13 | 4 |
| L17 | WUI-7 | wui: Issues-section `/roadmap` entry, Issues-active rail, **To transfer (N)** filter, badge, epic Mark done, flagged Transfer, translated keys (F8) | `complex_coding` | `claude` | as L11 | `tabForPath('/roadmap')` back to `null`, or `'roadmap'` in `RAIL_IDS` -> `sidebar-tabs.test.mjs` fails; no `needs_transfer` filter -> `issue-transfer.test.mjs` fails | L16 (locales) | 5 |
| L18 | WUI-5 | wui: calendar read-only milestone and epic end-date display, DB milestone apart from synced (W6), no `/roadmap` link (Q2 / W1), "Open issue" on epics, translated keys (F8), `calendar-milestones.test.mjs` in the shard weights | `simple_coding` | `claude` | as L11 | Edit left on a milestone pop-over; a `/roadmap` link on a DB milestone or epic (W1); a DB milestone tagged `data-synced="true"` -> e2e fails | L14, L17 | 6 |
| L19 | WUI-6 | wui e2e: the timeline, Q2 entry and active rail, Q3 mark-done and transfer flow, desktop and phone, both themes | `tests` | `claude` | as L11 | no `aria-selected="true"` on the Issues rail tab on `/roadmap`; an open child closed by epic mark-done; `?milestone=` ignored -> e2e fails | L18 (shard weights) | 7 |
| L20 | I18N-2 | i18n: final check of every section 13 key in the 19 locales with `do_spl_lang_review_gct`, `differs` rows folded (F8) | `i18n` | `claude` (agy main, out of quota) | as L11; an `agy` reviewer if agy is back | one new key left in English in a non-en locale -> `i18n-untranslated.test.mjs` fails | L16, L17, L18 (strings frozen) | 7 |
| L21 | DOC-3 | docs: `issues-v1.md`, spec 089 calendar note, `goals/README.md` | `specs_and_docs` | `claude` (agy main, out of quota) | docs-only: lands after its own gate, R7 seat after the land (rulebook 2.7.3) | a broken markdown anchor -> `lint-mdlinks` fails | L13, L14, L15, L16, L17 | follow-up round, row 01 (H1) |

Rows in this round: **10** (L11-L20, rulebook 1.1). Follow-up round: **1**
(L21). At most **2** rows live in any batch (3, 4 and 7).

### 3.2 Pushes per row (rulebook 1.2)

Aim 1, at most 3, never 5. L11 is one push (the migration and its tests).
L12, L13 and L16 are the large rows; each may take up to 3 (for instance a
memory-store parity fix after the Postgres run). The others aim at 1.

## 4. Batches and disjoint files (R1, R16)

No file path is in two rows of one batch. A dependent batch places within
30 minutes of its prerequisite landing (R16), except Batch 2 (gate H2).

- **Batch 1: L11.** New `rdb:<NNNN>_milestones_and_epic_dates.sql`;
  `api:store/crosstenant_test.go` (`seedTenantAll` `:30`, `appendOnlyTables`
  `:974`); `api:store/public_export_grants_test.go`; new
  `api:store/milestones_migrate_test.go`; `api:channelmove/catalogue.go`
  (F10, v1.0).
- **Gate H2 between Batch 1 and Batch 2.** L11's push runs workflow 20
  (`do_spl_db_bootstrap` before each env rolls). L12 places only after that
  run is green on dev **and** prd (`gh run list --commit <L11 sha>`;
  `cd csi-spl-orc && SHA=<L11 sha> ENV=dev ./run -a do_check_deploy_lag`,
  then `ENV=prd`) and the new columns and tables read back in both envs
  (tasks.md: "apply to dev and prd BEFORE STORE-2 deploys").
- **Batch 2: L12.** New `api:store/milestones.go`, `milestones_memory.go`,
  `milestones_postgres.go`, `milestones_test.go`, `roadmap_audit.go`,
  `roadmap_audit_postgres.go`, `roadmap_transfer_test.go`;
  `api:store/issues.go`, `issues_postgres.go`, `issues_test.go`,
  `issue_history.go`, `issue_history_test.go`,
  `channel_move_issues_postgres.go`, `channel_move_issues_postgres_test.go`.
- **Batch 3: L13, L14.**
  - **L13:** new `api:hub/milestones.go`, `milestones_test.go`,
    `issue_transfer.go`, `issue_transfer_test.go`; `api:hub/issues.go`,
    `issues_test.go`; `api:hub/server.go` (one `s.routeMilestones(mux)` line,
    F4); `api:hub/openapi.json`.
  - **L14:** `api:hub/calendar.go` (`milestonesIn`, `epicEndsIn`, the
    projection in the events and marks reads); new
    `api:hub/calendar_milestones_test.go`.
  - **Disjoint:** L13's eight paths and L14's two share none; L14 adds no
    `openapi.json` edit (F7) and L13 no `calendar.go` edit (F4).
- **Batch 4: L15, L16.**
  - **L15:** `api:wire/wire.go`; `api:hub/ws.go`; new
    `api:hub/milestones_agent.go`, `milestones_agent_test.go`;
    `api:hub/issues_agent.go`; new `api:hub/issues_agent_transfer_test.go`;
    new `api:hubclient/milestone.go`, `api:action/milestone.go`,
    `cmd:milestone.go`, `cmd:milestone_test.go`; `cmd:main.go`,
    `cmd:issue.go`, `cmd:issue_test.go`; `api:mcp/mcp.go`.
  - **L16:** `wui:pages/roadmap.vue`; new `wui:components/RoadmapTimeline.vue`,
    `RoadmapMilestoneCard.vue`, `RoadmapEpicCard.vue`,
    `RoadmapMilestoneDialog.vue`, `RoadmapEpicDatesDialog.vue`,
    `RoadmapMarkDoneDialog.vue`, `RoadmapTransferDrawer.vue`; new
    `wui:composables/useRoadmapTimeline.ts`; new `wui:utils/roadmap-timeline.mjs`,
    `roadmap-timeline-api.mjs`, `roadmap-timeline-mock.mjs`;
    `wui:utils/live-ws.mjs`, `wui:composables/useLive.ts`,
    `wui:types/mjs-shims.d.ts` (F6, v1.0: all three, unconditionally);
    `csi-spl-wui/tests/unit/live-ws.test.mjs`; new
    `csi-spl-wui/tests/unit/roadmap-timeline.test.mjs`;
    `csi-spl-orc/src/bash/scripts/perf-budget.py` (the `"roadmap-timeline"`
    marker at `:86`); the 19 `csi-spl-wui/i18n/locales/*.json`; new
    `csi-spl-wui/i18n/lang-review/<run id>.json`.
  - **Disjoint:** L15 is `csi-spl-api/` only, L16 `csi-spl-wui/` plus one
    orc script. None shared. No other row of this round writes `live-ws.mjs`,
    `useLive.ts` or `mjs-shims.d.ts`, and no other row writes `catalogue.go`
    (L12's channel-move files are `store/channel_move_issues_postgres*.go`).
- **Batch 5: L17** (after L16: both write the locale files). `wui:utils/sidebar-tabs.mjs`;
  `wui:composables/useSidebarRailOnly.ts`; `wui:pages/issues.vue`;
  `wui:components/IssueEpicsPanel.vue`; `wui:composables/useIssueCtxMenu.ts`;
  `wui:utils/issues.mjs`; `wui:utils/spool-client-lazy.mjs`;
  `csi-spl-wui/tests/unit/sidebar-tabs.test.mjs`, `issues-rail.test.mjs`, new
  `issue-transfer.test.mjs`; the 19 locale files; new lang-review report.
- **Batch 6: L18** (after L14 and L17). `wui:utils/calendar-event-form.mjs`,
  `calendar-mock.mjs`; `wui:components/CalendarMainView.vue`,
  `CalendarEventPopover.vue`, `CalendarPhone.vue`, `CalendarPhonePeek.vue`;
  new `csi-spl-wui/tests/e2e/calendar-milestones.test.mjs`;
  `wui:node/test/e2e-shard-weights.txt`; the 19 locale files; new
  lang-review report.
- **Batch 7: L19, L20** (after L18).
  - **L19:** new `csi-spl-wui/tests/e2e/roadmap-timeline.test.mjs`;
    `wui:node/test/e2e-shard-weights.txt`.
  - **L20:** the 19 locale files; new lang-review report.
  - **Disjoint:** none shared. L19's e2e runs on the mock bundle in English;
    L20's values change no test fixture.
- **Follow-up round, row 01: L21** (after L13-L17 land; H1).
  `csi-spl-doc/specs/039-spool-issues/contracts/issues-v1.md`;
  `csi-spl-doc/specs/089-calendar-section/spec.md`;
  `csi-spl-doc/goals/README.md`. It shares no file with L18, L19 or L20.

## 5. R3: live and queued lanes

**v1.0 reading, 2026-12-05T18:28:38Z-18:29:45Z** (panel N3; one
`lane-map.sh --check <row paths> --agent c-109` per row, the row's existing
paths, the `rdb:` migration directory for L11's new file, and for each WUI
row the 19 locale files `git ls-tree --name-only origin/master
csi-spl-wui/i18n/locales/` lists). Exit 4 means only `unknown:` lanes:
16 lanes on the other box with edits and no files recorded, the same 16 for
every path (L21's run lists them), so no path of this round is named; the
placer asks them or reads their briefs at placement (R3).

| row | checked at | exit | result |
|---|---|---|---|
| L11 | 18:28:38Z | 3 | the `rdb:` directory changed in `c-833`'s worktree (no files recorded); `channelmove/catalogue.go` alone (18:29:45Z): not held. L11 writes a new file under a claimed number, so a directory change is no file overlap; the placer re-checks the new path |
| L12 | 18:28:42Z | 4 | `unknown:` lanes only (above) |
| L13 | 18:28:47Z | 4 | `unknown:` lanes only |
| L14 | 18:28:51Z | 4 | `unknown:` lanes only |
| L15 | 18:28:56Z | 3 | `api:wire/wire.go` changed in `c-833`'s worktree (no files recorded) |
| L16 | 18:29:01Z | 3 | the locale files changed in `c-333`'s and `c-833`'s worktrees; `types/mjs-shims.d.ts` changed in `c-833`'s (SPL-7289; 18:29:45Z); `live-ws.mjs` and `useLive.ts` not held |
| L17 | 18:29:06Z | 3 | the locale files, as L16 (v0.1 read "free": its check omitted the locale paths) |
| L18 | 18:29:11Z | 3 | the locale files, as L16; `e2e-shard-weights.txt` in `c-333`'s |
| L19 | 18:29:16Z | 3 | `e2e-shard-weights.txt` changed in `c-333`'s worktree |
| L20 | 18:29:20Z | 3 | the locale files, as L16 |
| L21 | 18:29:25Z | 4 | `unknown:` lanes only (16) |

v0.1's reading (16:58:19Z-16:58:57Z, on `59c09a5c6`) is kept in git
history at `43fb5b11e`.

**L16 waits for SPL-7289.** `types/mjs-shims.d.ts` is held by `c-833@sat`
(SPL-7289) today: L16 places only after that lane lands, then rebases on it
(holder's ruling on W1, msg `ea121108`).

Every exit 3 today is a lane of another spec that will have landed or ended
long before Batch 4; the placer re-runs the check per row at placement (R3)
and waits for, or asks, any lane that still holds a path.

**Spawn queue** (`do_spl_spawn_queue`, 16:59:05Z, 29 rows): no row names a
spec 112 section 13 file, except the queued **spec 039 FR-014 epic-panel
round** (`csi-spl-doc/doc/md/epic-panel-fr014-round-plan.md`, v0.2 on master at
`ee271d80e`, its seat's re-review and the holder's GO still pending there; rows T017a, T017d and T017e queued at positions 26-28 by the
re-queue after the 12-03 pause; `git log 59c09a5c6 --oneline --grep=T017`
-> 0 lines, none landed). Its later batches write the same files as this
round:

| FR-014 row (its batch) | shared with | shared files |
|---|---|---|
| T017b (2) | L12 | `api:store/issues.go`, `api:store/issues_postgres.go` |
| T017c (3) | L13 | `api:hub/issues.go`, `api:hub/issues_test.go`, `api:hub/openapi.json` |
| T017c (3) | L21 | `csi-spl-doc/specs/039-spool-issues/contracts/issues-v1.md` |
| T017e (1), T017f (4), T017g (5) | L17 | `wui:pages/issues.vue`, `wui:components/IssueEpicsPanel.vue`, `wui:composables/useIssueCtxMenu.ts`, `wui:utils/issues.mjs`, `wui:utils/spool-client-lazy.mjs` |
| T017f (4), T017g (5) | L16, L17, L18, L20 | the 19 `csi-spl-wui/i18n/locales/*.json` |

The rule that settles it is R1 with R3, across rounds as within one
(rulebook 4.2): a row never places on a path a live lane holds; whichever of
the two rows places first keeps the path, and the other waits for its land,
then rebases on it. T017a and L11 each claim their own migration number and
touch different files; if T017a lands first, L11's `issue_events_record()`
starts from master's newest definition (F3). Note H3 says what each pair must
keep when it rebases.

## 6. Notes for the holder and the rows

### 6.1 Technical notes for the rows (no owner question)

- **N1, one roll-up everywhere (W1).** L12 owns the one roll-up function;
  L13 serves it in `epicSummary`, `GET /v1/view/issues/{ref}` and
  `/v1/roadmap/timeline` (a test compares the three); L16 shows the hub's
  `pct` and never recomputes it beyond the `epicProgress` equality case (F5).
- **N2, the epic `deadline` backfill (W2).** L11 moves each existing epic's
  `deadline` into `end_date` and clears `deadline` in the same migration,
  then adds `issues_epic_no_deadline_check`. An epic's date therefore leaves
  the deadline view (`deadlinesIn`, `calendar.go:650`, assignee and creator
  only) and comes back through L14's epic projection (every non-guest
  member). Between L11's deploy and L14's, an epic shows no date in the
  calendar; L11's commit body names that window.
- **N3, live frames.** L13 sends `milestone` frames with `fanoutIssue`'s
  pattern (`issues.go:516`); L16 reads them (F6); the `issue` frame with
  `op: "archive"` on a done epic's auto-archive (W5) uses the existing op.
- **N4, mock first.** L16, L17 and L18 extend their mocks
  (`roadmap-timeline-mock.mjs`, `issues.mjs`, `calendar-mock.mjs`) with the
  hub's shapes from L13 and L14 as landed, so L19's e2e on the mock bundle
  runs before any live data exists.
- **N5, the e2e selection.** The reviewer of each WUI row runs every e2e file
  `cd csi-spl-iac && WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e`
  selects (rulebook 2.7.4), not only the row's own.

### 6.2 For the holder

- **H1, when L21 places.** L21 is the follow-up round's row 01 (rulebook
  1.1). It needs no planner: its brief is 7.11. Its own dependencies are
  L13-L17; it shares no file with L18-L20. This plan proposes to place it
  as soon as L13-L17 have landed, beside Batches 6 and 7, rather than after
  round 1 is served (rulebook 5.2 is written for the next round of a
  bug, refactor or perf kind). The holder rules on it; if the rulebook's
  order is read strictly, L21 places once L20 is served.
- **H2, the migration gate.** As section 4: L12 waits for L11's workflow 20
  run green on dev and prd, not only its land.
- **H3, the FR-014 pairs.** When a section 13 row and an FR-014 row share a
  file (5), the second to place rebases on the first and keeps its work:
  L12 keeps T017b's `SetEpicPosition` and rank clear; L13 keeps T017c's
  `PUT /v1/issues/{ref}/position`, its `epics[]` summary fields and its
  `openapi.json` entries, and adds its own beside them; L17 keeps T017e's
  `IssueFilter*.vue` split and T017f/T017g's epic panel toolbar and reorder
  in `IssueEpicsPanel.vue`; L21 documents both rounds' routes in
  `issues-v1.md` if T017c landed first. The brief of the second row names
  the first row's landed sha.
- **H4, R7 placement.** Each row's R7 seat is placed with the row (R4), under
  waiver 1a7c70da while agy is out (3), and stays until the row lands
  (R7 2.7.1). The waiver is cited in every same-vendor review line.
  Rulebook 2.7.2's text (an agy seat on its claude fallback model) and
  waiver 1a7c70da (a claude seat, GO by hand) differ; the waiver governs
  this panel and these rows (holder's ruling, msg `ea121108`); this plan
  edits no rulebook text.
- **H4a, the push gate.** The review-line regex of the push gate
  (`spl-push-master.func.sh:309`) does not match these rows' subjects
  (`feat(api, SPL-<n>): ... (spec 112 L12)`), so the gate does not hold a
  row's land on its R7 line; each row lands on the holder's GO after its
  R7 PASS (panel N7).
- **H5, issues.** Each row files its own issue at placement under epic
  SPL-2396 with `Spec: csi-spl-doc/specs/112-goals-strategy-roadmap` and
  cites it in its subject scope, e.g. `feat(api, SPL-<n>): ... (spec 112 L12)`.
  Status (R6): `git fetch origin master && git log origin/master --grep='spec 112 L' --format='%h %cI %s'`.
  Slug check before a spawn (R4): the same grep with the row id, empty, and
  no live lane carrying the row's slug.
- **H6, outside this round.** tasks.md I18N-1 and ORC-4 (1.2) stay `[ ]`.
  I18N-1 reads translated; ORC-4 is not built. Neither is this round's or
  this lane's; the holder may tick or file them.

## 7. Proposed row briefs

Every row brief carries: `Epic: SPL-2396`,
`Spec: csi-spl-doc/specs/112-goals-strategy-roadmap`, `Class: feature`, its
`Kind:`, its action-table row verbatim and its tasks.md section 8 bullet
verbatim (R4), its R7 seat, "re-measure every cited file:line on
`origin/master` at work time", its red controls and test column (R2), the
release-note trailers (`csi-spl-doc/doc/help/release-notes.md`), and the
fleet's standing Never list (no file outside `Files: ONLY`, no prd writes,
no installs, no keys, no owner-topic posts; no customer, host, box, OS user
or personal name; the repo's commit identity, no AI trailers, explicit
pathspecs, no force-push). A row whose files are held (5) names the holder
and, for an FR-014 pair, the landed sha it rebases on (H3).

### 7.1 L11 - RDB-3, the migration

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy` (claude
  seat under waiver 1a7c70da while agy is out). **Batch:** 1.
  `PRE_PUSH_TIER=full`.
- **Files: ONLY** as section 4, Batch 1 (with `api:channelmove/catalogue.go`,
  F10); the number from
  `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`.
- **Work:** tasks.md RDB-3 as written, with F1 (number), F2 (`:974`) and F3
  (extend the newest `issue_events_record()`); `SET CONSTRAINTS ALL
  IMMEDIATE; SET LOCAL lock_timeout = '5s';` first; the audit table in the
  0174 shape (`:92-124`); the backfill window note of N2 in the body; both
  new tables classified in `catalogue.go` with their `Reason` (F10).
- **Red controls:** the action table's, each seen RED then GREEN in the body.
- **Test column:** `milestones_migrate_test.go`, `crosstenant_test.go`
  (`TestCrossTenantEveryTable`), `rls_test.go` (`TestRLSCoversEveryTenantTable`),
  `rls_failclosed_test.go` (`TestRLSPoliciesFailClosed`),
  `public_export_grants_test.go` (`TestPublicExportGrantsEqualAllowList`),
  `issue_history_test.go` (the trigger parity),
  `channelmove/catalogue_test.go` (`TestCatalogueCoversEveryTenantTable`,
  `TestCatalogueGateRedControls`), the migration lint
  (`lint-migration`), `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.
- **Done:** landed, then H2 (workflow 20 green on dev and prd).
- **Not touched:** any non-test Go file except `api:channelmove/catalogue.go`
  (F10), `csi-spl-wui/`, `csi-spl-orc/`.

### 7.2 L12 - STORE-2, the store

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** as L11.
  **Batch:** 2, after H2. `PRE_PUSH_TIER=full`.
- **Files: ONLY** as section 4, Batch 2.
- **Work:** tasks.md STORE-2 as written; the roll-up's rounding equals
  `issues-view.mjs:304-307` (F5, `2/3 -> 67`); memory parity in
  `issueChanges` (`issue_history.go:109`); H3 for T017b.
- **Red controls:** the action table's.
- **Test column:** `milestones_test.go`, `roadmap_transfer_test.go`,
  `issues_test.go`, `issue_history_test.go`,
  `channel_move_issues_postgres_test.go`, `issue_epic_close_test.go`
  (`TestEpicCloseArchivesIssues`, stays green), `crosstenant_test.go`,
  `rls_test.go`, `bash csi-spl-api/src/bash/tests/run-all-tests.sh`,
  `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.
- **Not touched:** `api:hub/`, `csi-spl-rdb/`, `csi-spl-wui/`.

### 7.3 L13 - HUB-5, the routes

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** as L11.
  **Batch:** 3, beside L14. `PRE_PUSH_TIER=full`.
- **Files: ONLY** as section 4, Batch 3 (L13).
- **Work:** tasks.md HUB-5 as written, with F4 (`routeMilestones` in
  `server.go` beside `:567`, never `routeWorkItems`), N1 (one roll-up, three
  reads compared), N3 (frames), H3 for T017c.
- **Red controls:** the action table's.
- **Test column:** `milestones_test.go`, `issue_transfer_test.go`,
  `issues_test.go`, `openapi_routes_test.go` (`TestOpenAPIRoutes`),
  `openapi_issue_history_test.go`, `run-all-tests.sh` (csi-spl-api),
  `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.
- **Not touched:** `api:hub/calendar.go`, `api:hub/ws.go`,
  `api:hub/issues_agent.go`, `api:wire/`, `api:store/`, `csi-spl-wui/`.

### 7.4 L14 - HUB-6, the calendar projection

- **Kind:** `simple_coding`. **Vendor:** `claude` (agy, the live pick, is out
  of quota). **R7:** as L11. **Batch:** 3, beside L13. `PRE_PUSH_TIER=full`.
- **Files: ONLY** `api:hub/calendar.go`; new `api:hub/calendar_milestones_test.go`.
- **Work:** tasks.md HUB-6 as written; epics leave `deadlinesIn` (`:650`)
  by L11's backfill and the check (N2), so the epic projection is the only
  epic date (W2, zero duplicates); no `openapi.json` edit (F7).
- **Red controls:** the action table's.
- **Test column:** `calendar_milestones_test.go`, `calendar_test.go`
  (`TestCalendarDemoReadsPublicOnly`), `calendar_guests_test.go`,
  `calendar_goal_fields_test.go`, `calendar_sync_test.go` (the
  `?source_key=` read), `run-all-tests.sh` (csi-spl-api),
  `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.
- **Not touched:** every other file.

### 7.5 L15 - CLI-1, wire, CLI and MCP

- **Kind:** `simple_coding`. **Vendor:** `claude`. **R7:** as L11.
  **Batch:** 4, beside L16.
- **Files: ONLY** as section 4, Batch 4 (L15).
- **Work:** tasks.md CLI-1 as written; the agent path reaches the same
  `s.updateIssue` RBAC as HTTP (`issues.go:428`, L13's), so L15 adds the
  verbs and their tests, never a second check.
- **Red controls:** the action table's.
- **Test column:** `milestones_agent_test.go`,
  `issues_agent_transfer_test.go`, `cmd:milestone_test.go`,
  `cmd:issue_test.go`, `cmd:usage_test.go` (`TestUsageNamesEveryVerb`),
  the `api:mcp` tests, `api:hubclient` and `api:action` tests,
  `run-all-tests.sh` (csi-spl-api).
- **Not touched:** `api:hub/issues.go`, `api:hub/calendar.go`,
  `api:hub/server.go`, `api:hub/openapi.json`, `api:store/`, `csi-spl-wui/`.

### 7.6 L16 - WUI-4, the timeline

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** as L11.
  **Batch:** 4, beside L15; places only after SPL-7289 (`c-833`, holds
  `types/mjs-shims.d.ts`) lands (5).
- **Files: ONLY** as section 4, Batch 4 (L16), with `utils/live-ws.mjs`,
  `composables/useLive.ts` and `types/mjs-shims.d.ts` (F6).
- **Work:** tasks.md WUI-4 as written; the API module uses plain `fetch` as
  `roadmap-goals-api.mjs:38` does; F5, F6 (a `milestone` entry in `FRAMES`,
  its `case` in the dispatch switch, `onMilestone` in `useLive.ts` and in
  the shim); F8, F9; every new component
  loads through `defineAsyncComponent` from `pages/roadmap.vue` only.
- **Red controls:** the action table's.
- **Test column:** `tests/unit/roadmap-timeline.test.mjs`,
  `tests/unit/live-ws.test.mjs` (a `milestone` frame reaches `onMilestone`
  and is not answered as a request; red: its `case` removed),
  `tests/unit/live-ws-lazy.test.mjs` (`live-ws` stays out of the initial
  chunk), `tests/unit/roadmap.test.mjs`, `tests/unit/roadmap-goals.test.mjs`,
  `tests/unit/signed-out-member-pages.test.mjs`, `tests/unit/i18n-parity.test.mjs`,
  `i18n-no-raw-text.test.mjs`, `i18n-untranslated.test.mjs`,
  `tests/e2e/roadmap.test.mjs`, `tests/e2e/roadmap-goals.test.mjs`,
  `csi-spl-orc/src/bash/tests/perf-budget.tst.sh`,
  `pnpm run typecheck`, `perf-budget.py bundle` (initial <= 155.0, roadmap
  route <= 25.0, `"roadmap-timeline"` not in `initial_names()`), every e2e
  file the pre-push map selects (N5).
- **Not touched:** `csi-spl-api/`, `wui:pages/issues.vue`,
  `wui:utils/sidebar-tabs.mjs`, the calendar files.

### 7.7 L17 - WUI-7, Issues entry and transfer UI

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** as L11.
  **Batch:** 5, after L16.
- **Files: ONLY** as section 4, Batch 5.
- **Work:** tasks.md WUI-7 as written; `rail-order.ts` untouched; F8, F9
  (quote the initial gzip reading); H3 for T017e, T017f, T017g.
- **Red controls:** the action table's.
- **Test column:** `sidebar-tabs.test.mjs`, `issues-rail.test.mjs`,
  `issue-transfer.test.mjs`, `rail-order.test.mjs`,
  `epic-feature-token.test.mjs`, `issue-detail-buttons.test.mjs`,
  `issue-paused-alias.test.mjs`, the three i18n tests, `pnpm run typecheck`,
  `perf-budget.py bundle`, every e2e file the pre-push map selects (N5).
- **Not touched:** `csi-spl-api/`, the roadmap files of L16, the calendar files.

### 7.8 L18 - WUI-5, the calendar display

- **Kind:** `simple_coding`. **Vendor:** `claude`. **R7:** as L11.
  **Batch:** 6, after L14 and L17.
- **Files: ONLY** as section 4, Batch 6.
- **Work:** tasks.md WUI-5 as written; the mock serves L14's shapes as
  landed (N4); F8.
- **Red controls:** the action table's.
- **Test column:** `tests/e2e/calendar-milestones.test.mjs`,
  `tests/e2e/calendar-synced.test.mjs`, `tests/e2e/calendar-phone-peek.test.mjs`,
  `tests/e2e/calendar.test.mjs`, `tests/unit/e2e-shard-pack.test.mjs`,
  `tests/unit/calendar-owner-name.test.mjs`, `calendar-calm-cards.test.mjs`,
  the three i18n tests, `pnpm run typecheck`, every e2e file the pre-push
  map selects (N5), at 1280 and 390 px in both themes.
- **Not touched:** `csi-spl-api/`, the roadmap and Issues files.

### 7.9 L19 - WUI-6, the e2e proof

- **Kind:** `tests`. **Vendor:** `claude`. **R7:** as L11. **Batch:** 7,
  beside L20.
- **Files: ONLY** new `csi-spl-wui/tests/e2e/roadmap-timeline.test.mjs`;
  `wui:node/test/e2e-shard-weights.txt`.
- **Work:** tasks.md WUI-6 as written, on a generated mock bundle.
- **Red controls:** the action table's.
- **Test column:** `BASE_URL=<generated bundle> pnpm run test:e2e` on
  `tests/e2e/roadmap-timeline.test.mjs`, `tests/unit/e2e-shard-pack.test.mjs`,
  every e2e file the pre-push map selects (N5).
- **Not touched:** every source file under `wui:` and every locale file.

### 7.10 L20 - I18N-2, the language check

- **Kind:** `i18n`. **Vendor:** `claude` while agy is out (agy is the main).
  **R7:** as L11; an `agy` reviewer once agy is back. **Batch:** 7, beside L19.
- **Files: ONLY** the 19 locale files; new
  `csi-spl-wui/i18n/lang-review/<run id>.json`.
- **Work:** `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` over
  every section 13 key (`roadmap.timeline_*`, `milestone.*`,
  `issues.roadmap_*`, `issues.transfer_*`, `issues.mark_done_*`,
  `calendar_event.milestone_*`, `calendar_event.epic_*`, spec 13.4.4); fold
  each `differs` row; run it again on the final text; commit the report and
  its `Lang-review: gct <run id>` line.
- **Red control:** one new key left English in a non-en locale ->
  `i18n-untranslated.test.mjs` fails.
- **Test column:** `i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs`,
  `i18n-untranslated.test.mjs`, the pre-push part `wui-lang-review`.
- **Not touched:** every source and test file.

### 7.11 L21 - DOC-3, the contracts (follow-up round, row 01)

- **Kind:** `specs_and_docs`. **Vendor:** `claude` while agy is out (agy is
  the main). **R7:** docs-only, after the land (rulebook 2.7.3), never a
  `mistral` seat. **When:** H1.
- **Files: ONLY** `csi-spl-doc/specs/039-spool-issues/contracts/issues-v1.md`,
  `csi-spl-doc/specs/089-calendar-section/spec.md`,
  `csi-spl-doc/goals/README.md`.
- **Work:** tasks.md DOC-3 as written, against the landed code of L13-L17
  (read on `origin/master`, every route, field, flag and refusal); H3 if
  T017c landed first.
- **Red control:** a planted broken markdown anchor -> `lint-mdlinks` fails.
- **Test column:** `cd csi-spl-iac && ./run -a do_check_dist_hygiene`,
  `./run -a do_check_pre_push_lint`.
- **Not touched:** every non-`.md` file.

## 8. Versions

| version | what |
|---|---|
| v0.1 | first plan on `59c09a5c6`: the 11 tasks of tasks.md section 8 as 10 rows in 7 batches plus L21 as the follow-up round's row 01 (rulebook 1.1); findings F1-F9 against tasks.md v1.3; the FR-014 overlap (5, H3); R7 under waiver 1a7c70da while agy is out |
| v1.0 | folds `c-116`'s FAIL on `43fb5b11e` and the holder's send-back (msg `ea121108`), read on `422c5f701`: W1 -> F6 rewritten, `live-ws.mjs`, `useLive.ts`, `mjs-shims.d.ts` in L16 unconditionally, `live-ws.test.mjs` in its test column, L16 after SPL-7289; W2 -> F10, `catalogue.go` in L11 and Batch 1 with both tables classified, the catalogue tests in L11's column, 7.1 "Not touched" amended; N1 -> H4 notes the waiver governs; N2 -> FR-014 plan named as v0.2 at `ee271d80e`; N3 -> lane map re-run 18:28-18:29Z with the locale files, exit codes recorded; N7 -> H4a. N4-N6 needed no change; N8 is the seat's own note |

## 9. Panel (same-vendor panel, waiver 1a7c70da)

agy, the cross-vendor reviewer of a claude planner, is out of quota to
about 2026-12-10T17:4xZ and grok is off on prd, so this panel is a
**same-vendor panel, waiver 1a7c70da**: a claude planner and a claude seat
(re-placement ruling of `c-001`, 2026-12-04 11:5xZ).

| seat | vendor | sha | verdict |
|---|---|---|---|
| `c002-spec112-build-claude-panel-seat` (`c-116`) | `claude` (same-vendor panel, waiver 1a7c70da) | `43fb5b11e` (v0.1) | FAIL (W1-W2, N1-N8; msg `18d40e35`) |
| `c002-spec112-build-claude-panel-seat` (`c-116`) | `claude` (same-vendor panel, waiver 1a7c70da) | `70e8346d2` (v1.0) | PASS (msg `dc838adf`, copy to the planner `4505273d`; N9 needs no change) |
| holder (`c-002`) | dispatch holder | v0.1 | no GO, send-back (msg `ea121108`) |
| holder (`c-002`) | dispatch holder | `70e8346d2` (v1.0) | GO by hand under waiver 1a7c70da (msg `2803b73b`; `do_spl_review_line_check` rc 0, "OK 5 of 5 named in ran:") |

### 9.1 Signature

The v1.0 sha `70e8346d2d9f4d9f710b54cb99170a4371a884d8` landed unchanged
(content unchanged, rebased onto origin/master); this record is the next commit, not an amend.
The panel line, verbatim (the log path's OS user written `<user>`, hygiene rule 4):

```text
review: c-116@sat claude PASS 70e8346d2d9f4d9f710b54cb99170a4371a884d8 ran: git ls-remote origin refs/heads/review/c-109-spec112-build-plan; git merge-base --is-ancestor 43fb5b11e 70e8346d2; git diff 43fb5b11e 70e8346d2; git show <sha>:<file> | sed -n <N>p for live-ws.mjs :20 :74 :580 :595 :747, useLive.ts :131 :238 :242, mjs-shims.d.ts :303 :337, catalogue_test.go :567, catalogue.go :132 (sha = 422c5f701 and origin/master 05e4f4d01); git grep Moved/NotChannel/notChannel( in catalogue.go; git ls-tree origin/master csi-spl-wui/tests/unit; git diff --name-only 422c5f701 origin/master; lane-map.sh --check <live-ws.mjs,useLive.ts,mjs-shims.d.ts,live-ws.test.mjs,catalogue.go> --agent c-116 (exit 3, mjs-shims.d.ts by c-833 SPL-7289); ./run -a do_spl_spawn_queue; git log --oneline -2 origin/master -- csi-spl-doc/doc/md/epic-panel-fr014-round-plan.md; ./run -a do_check_dist_hygiene (throwaway worktree at 70e8346d2, rc=0) | read: csi-spl-doc/doc/md/spec-112-build-plan.md@70e8346d2 (delta from 43fb5b11e), csi-spl-wui/src/utils/live-ws.mjs, csi-spl-wui/src/composables/useLive.ts, csi-spl-wui/src/types/mjs-shims.d.ts, channelmove/catalogue.go + catalogue_test.go, csi-spl-doc/specs/169-channel-workspace-move/spec.md (5.2 heading), /var/spool-hub/c-833/lifetime/brief.md (Issue line); seat-file review/c002-spec112-build-claude-seat 67082b4b12d588b37b5f18aef7142e8fa4f0bc4f | log: c-116@sat:/mnt/data/home/<user>/.claude/projects/-opt-csi-csi-spl-wt-c-116/b4772224-a7bc-4dec-9b4f-8053fda46dd9.jsonl
```

The holder's GO: `c-002`, msg `2803b73b`, by hand under waiver 1a7c70da
(standing ruling `401c14aa`); `c-001` REVIEW-GO HOLD `7b204417`
(same-vendor) cleared by the holder.

## 10. Open points for the owner

None. Every point this plan met is settled by a standing rule or by spec
112 v1.4 and goes to the holder, not the owner: the 10-row cap (rulebook
1.1, 5.1: L21 to a follow-up round), the vendors while agy is out (the kind
table and the re-placement ruling), the same-vendor review (waiver
1a7c70da), the order against the FR-014 round (R1 with R3, H3), the
migration gate (tasks.md, H2) and L21's timing (H1, the holder's). The
owner's GO (poll `7525ddb9`) and form `c9291a5c` cover the rest, so no poll
block is posted.
