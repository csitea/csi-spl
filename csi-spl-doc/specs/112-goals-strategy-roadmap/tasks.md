# 112 Goals, strategy and roadmap: tasks

Authority for what is built. `spec.md` holds the behaviour; this file follows its sections.
Each task names its layer, its dependency, the files it owns, a Done line
(what runs, what it prints, and a control that must fail), a vendor hint
(spec 110 D5: doc and low-level = mistral, hardest coding and secrets =
claude, multilingual text = agy review last) and a box hint (new lanes are
placed by the orchestrator; Postgres tests need the box's docker Postgres,
browser e2e needs Chrome or runs in CI on the mock bundle).
Status vocabulary: `../README.md` item 3 (`[x]` Implemented, `[~]` Partial / in progress, `[ ]` Planned).

Version **v1.3** (2026-11-25): v1.2 updated for spec v1.4 (owner Q1–Q6 answers, form `c9291a5c`, SPL-6483): adds explicit mark-done, `needs_transfer` flag, transfer verbs & `roadmap_completion_audit` across RDB-3, STORE-2, HUB-5, CLI-1, WUI-4, WUI-6, I18N-2, DOC-3; adds disjoint **WUI-7** (Issues-section `/roadmap` entry, Issues-active left rail, Issues-side transfer UI); serialises `WUI-4 -> WUI-7 -> WUI-5 -> WUI-6` on `i18n/locales/*.json` and `e2e-shard-weights.txt` (sections 8 and 9).
Version **v1.2** (2026-11-25): v1.1 plus the build tasks for spec section 13
(milestones as records, epic dates + roll-up, `/roadmap` timeline, CLI and
calendar read projection; spec v1.3, SPL-6452): RDB-3, STORE-2, HUB-5, HUB-6,
CLI-1, WUI-4, WUI-5, WUI-6, I18N-2, DOC-3 (sections 8 and 9).
Version **v1.1**: v1.0 plus the build tasks for spec section 12 (per-workspace
roadmaps, spec v1.2 with OQ1-OQ3 answered): RDB-2, DOC-2, HUB-2, HUB-3,
WUI-3, ORC-5, ORC-6 are new; WUI-1 and ORC-2 are re-split; WUI-2, I18N-1 and
ORC-4 keep their scope. The lane split is section 7.

Order: ORC-1 first (everything reads it); RDB-1 lands and is applied to dev
and prd BEFORE STORE-1/HUB-1 ship; WUI-1 after ORC-1; WUI-2 after HUB-1.
Section 12: RDB-2 is applied to dev and prd BEFORE HUB-2 ships; ORC-2,
ORC-5, ORC-6, WUI-3 and HUB-3 come after HUB-2.
Section 13 (v1.4, Q1–Q6 answered): RDB-3 starts now and is applied to dev and
prd BEFORE STORE-2 deploys; HUB-5 and HUB-6 run in parallel after STORE-2
(disjoint files: HUB-5 wires server.go and owns milestones/issues/transfer,
HUB-6 owns calendar.go); CLI-1 and WUI-4 run in parallel after HUB-5; WUI-7
follows WUI-4 (serialised on locale files); WUI-5 starts after HUB-6 and WUI-7
(serialised on locale files); WUI-6 follows WUI-5 (serialised on
e2e-shard-weights.txt); I18N-2 runs after WUI-4, WUI-7 and WUI-5 (parallel with
WUI-6); DOC-3 runs after HUB-5, HUB-6, CLI-1, WUI-4 and WUI-7 (parallel with
WUI-5, WUI-6 and I18N-2).

**Audience glossary** (calendar `audience`, in the words of c-723's rename;
before it, `workspace` was spelled `public` and `public` was spelled `web`):
`private` = the creator and the mentions; `internal` = the workspace's
members, guests dropped; `workspace` = everyone in the workspace, guests
included; `public` = `workspace` plus signed-out visitors. Spec 12.5's
"internal by default, override to public" is `internal` / `public` here.
The v1.0 "`public`" of spec 4.3 and 8.1 (goal, milestone, release and spec
events) meant `workspace`; 12.5 supersedes it.

## 1. Documentation

- [x] **DOC-1**: Goal and strategy templates.
  - Depends: none.
  - Owns: `csi-spl-doc/goals/template-strategy.md`, `csi-spl-doc/goals/template-goal.yaml`, `csi-spl-doc/goals/README.md`, `csi-spl-doc/goals/milestones.yaml` (the hand-listed first-of-its-kind milestones, 8.1, starting with `2026-09-17 spool-hub started`).
  - Done: `cd csi-spl-iac && ./run -a do_check_dist_hygiene` prints no finding for `csi-spl-doc/goals/`; the templates have the spec 2/3 fields and carry the owner as a role id, never a name (D2). Control: a planted personal name in a copy of the template turns the gate red.
  - Vendor: mistral drafts, agy reviews the language last. Box: any.

- [x] **DOC-2**: A goal names its workspace (spec 12.2, 12.3, 12.4).
  - Depends: DOC-1.
  - Owns: `csi-spl-doc/goals/template-goal.yaml`, `csi-spl-doc/goals/README.md`.
  - Done: the template has `workspace: "<workspace slug>"` (required, no default); `owner_role` reads `biz_owner or admin`; the README says a goal's events land in its `workspace` only and that a `biz_owner` or `admin` of that workspace approves it (12.3); the comment on `public:` says it is D1's repo-doc flag, never the calendar audience (the audience is the workspace switch, RDB-2). `do_check_dist_hygiene` prints nothing for `csi-spl-doc/goals/`. Control: `grep -c '^workspace:' csi-spl-doc/goals/template-goal.yaml` -> 1 (0 on today's file).
  - Vendor: mistral. Box: any.

## 2. Roadmap counts (one rule)

- [x] **ORC-1**: `do_spl_spec_progress` (spec 5.1).
  - Depends: none.
  - Owns: `csi-spl-orc/src/bash/run/spl-spec-progress.func.sh`, `csi-spl-orc/src/bash/tests/spl-spec-progress.tst.sh`, its fixture tree under `csi-spl-orc/src/bash/tests/fixtures/spec-progress/`.
  - Done: `./run -a do_spl_spec_progress` prints TSV `spec state x p o pct`, one row per spec dir, and a total line naming the sha; on `fecc09693` with 112 left out it reads 16 done / 59 in-progress / 14 no-boxes / 0 planned / 22 no-tasks (5.2). `--sha <ref>` reads `git archive`; `--json` writes the `roadmap.json` shape. Test: a fixture with one spec per state plus a spec whose only open box is `[~]`, which must read `in-progress` with pct = floor(100 x / (x+p+o)). Control: counting `[~]` as done turns that case red.
  - Vendor: mistral (low-level bash). Box: any.

## 3. Data model and hub

- [x] **RDB-1**: Migration `<next>_calendar_source_key.sql` (spec 4.2).
  - Depends: none. Apply to dev and prd before STORE-1/HUB-1 deploy.
  - Owns: `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_calendar_source_key.sql` (claim the number at build time; `ls … | tail -1` -> `0155_mistral_kind.sql` today).
  - Done: `calendar_events.source_key text NULL`, partial unique index `(tenant_id, source_key) WHERE source_key IS NOT NULL`, `kind` CHECK widened with `goal` and `milestone`; forward-only and additive; the migration catalogue gate is green. Control: inserting two rows with the same `(tenant_id, source_key)` fails; two NULL keys succeed.
  - Vendor: claude. Box: one with docker Postgres.
  - Landed: `0156_calendar_source_key.sql` in `961dbaaaf` (v4.0.1), test `TestCalendarSourceKey0156` (n=8 inserts; control: a non-unique index turns it red). `/version` schema_head `0156_calendar_source_key.sql` on dev and prd.

- [x] **STORE-1**: Store support for synced events (spec 4.2, 4.3).
  - Depends: RDB-1.
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/store/calendar_sync.go`, `calendar_sync_test.go` (memory + Postgres parity), the `calendarKinds` line in `internal/store/calendar.go`, and the allow-list assertion in `TestPublicExportGrantsEqualAllowList`.
  - Done: `UpsertCalendarBySourceKey` upserts by key and soft-deletes a `goal:`/`spec:` key missing from the batch; the same test runs green on memory and Postgres (`PRE_PUSH_TIER=full ./run -a do_check_pre_push`). Controls: a `db:%` key with audience `public` is refused; `calendar_events` added to the 091 allow-list turns the allow-list test red; a re-run of the same batch leaves the row count unchanged.
  - Vendor: claude. Box: one with docker Postgres.
  - Landed: `0198be10c` (v4.0.4), `internal/store/calendar_sync.go`; `TestCalendarSyncBySourceKey` green on memory and Postgres (n=2 drivers x 8 syncs). Controls, each red with its guard removed: db: key audience public refused; same batch re-run = 4 unchanged, row count kept; `calendar_events` on the allow-list fails `TestPublicExportGrantsEqualAllowList`. Hub on dev and prd serves `0198be10`.

- [x] **HUB-1**: Sync route, read-only synced events, approval check (spec 4.1, 4.2, D2).
  - Depends: STORE-1.
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/hub/calendar_sync.go`, `calendar_sync_test.go`, the 409 guard in `internal/hub/calendar.go`, the `source_key` prefix filter on the event list; cnf keys `env.roadmap.tenant_id` and `env.roadmap.approver_role` in `csi-spl-cnf/csi-spl/all.env.yaml` (no default).
  - Done: `PUT /v1/calendar/sync` upserts as `creator_type = 'system'`, `creator_id = 'roadmap-sync'` for the deploy identity and answers 403 for a human or agent seat; a goal whose `approval.msg_id` is missing, or not authored by a holder of `approver_role` in the roadmap workspace, is returned as `unapproved` and writes no event; PATCH or DELETE on an event with `source_key` set answers 409; `?source_key=goal:G01:` lists only that goal's events. Controls: an agent token gets 403; an approval message from a non-admin member writes nothing; a missing `approver_role` cnf key fails the sync fast.
  - Vendor: claude (auth). Box: one with docker Postgres.
  - Landed: `f6aa81630` (route, `internal/hub/calendar_sync.go`) + `f2fb2eeeb` (cnf `env.roadmap.*` = `~`, 030 passes them as `SPOOL_HUB_ROADMAP_*`), v4.0.6 on dev and prd. Deploy identity = the operator ID token; a seat is 403 `deploy_identity_only`. Finding 1: the route prunes only the key families the request carries (a family it leaves out, goal: or spec:, is carried unchanged; one it carries is carried whole). Finding 2: `source_key` on the read path + `CalendarBySourceKey` (`internal/store/calendar_source.go`). `calendar_sync_test.go` 5 tests green on memory and Postgres; controls, each red with its guard removed: agent token 403; a non-admin approval writes nothing; missing `approver_role` 503 `roadmap_not_configured`; a release:-only batch deletes 0 and carries the goals. Both cnf values wait on the owner (the sync answers 503 until set).
  - Amended by spec 12.2-12.4: HUB-2 replaces the one cnf workspace and the one cnf role; the 503 `roadmap_not_configured` goes with them.

- [x] **RDB-2**: Migration `<next>_tenant_roadmap_public.sql`, the roadmap visibility switch (spec 12.5, OQ3).
  - Depends: none. Apply to dev and prd before HUB-2 deploys.
  - Owns: `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_tenant_roadmap_public.sql` (claim the number at build time; `ls … | tail -1` -> `0158_calendar_web_audience.sql` today, c-723's rename may claim the next one).
  - Done: `tenants.roadmap_public boolean NOT NULL DEFAULT false`, the 0129 `marketing_enabled` pattern (catalog-only ADD COLUMN, RLS unchanged); forward-only and additive; the migration catalogue gate is green. Control: a fresh tenant row reads `roadmap_public = false` (a `DEFAULT true` turns the test red).
  - Vendor: claude. Box: one with docker Postgres.
  - Landed: `0162_tenant_roadmap_public.sql` in `21b6622a7` (0161 went to the audience rename), test `TestTenantRoadmapPublic0162` on Postgres (control: `DEFAULT true` turns it red). Applied to dev and prd by wf 20 before the HUB-2 hub rolled.

- [x] **HUB-2**: Sync over several workspaces, per-workspace approval and audience (spec 12.2, 12.3, 12.4, 12.5).
  - Depends: HUB-1, RDB-2.
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/hub/calendar_sync.go`, `calendar_sync_test.go`; the `roadmap_public` read and its switch route (`PATCH /v1/workspaces/<slug>/roadmap` `{public: bool}`, `biz_owner` or `admin` of that workspace only) with its store method and test; removal of cnf `env.roadmap.tenant_id` and `env.roadmap.approver_role` from `csi-spl-cnf/csi-spl/all.env.yaml` and of their `SPOOL_HUB_ROADMAP_*` passthrough in wf 030.
  - Done: each event and each goal in the `PUT /v1/calendar/sync` body names its `workspace`; the route upserts per workspace by `(tenant_id, source_key)` and prunes per workspace; an approval counts when its message is in the goal's own workspace and its author holds `biz_owner` or `admin` there (`rbac.RoleIDs`, no cnf); a `goal:`, `release:` or `spec:` event (deadlines and milestones included) carries no audience in the request (400 if it does) and is written `internal`, or `public` when that workspace's `roadmap_public` is true; flipping the switch re-audiences that workspace's synced non-`db:` events in the same transaction; `db:` stays `internal` (4.3). Unchanged: deploy identity only, idempotent, 409 on a synced event. Test on memory and Postgres. Controls, each red with its guard removed: the same `goal:G01:deadline` in two workspaces gives two rows, never one; a `biz_owner` approval and an `admin` approval each write the goal, a `member` approval writes nothing; an `admin` of workspace A approving a goal of workspace B writes nothing; a sync event with `audience: workspace` is refused; a `member` gets 403 on the switch route.
  - Vendor: claude (auth). Box: one with docker Postgres.
  - Landed (c-670): `internal/hub/calendar_sync.go` (each goal and event names `workspace`; 400 for a missing or unknown one, or for an audience on a roadmap event; a `db:` event may say `internal` or nothing), `internal/hub/roadmap_switch.go` (`GET` any member, `PATCH` biz_owner or admin of that workspace), `internal/store/roadmap_switch.go` (`RoadmapPublic`, `SetRoadmapPublic` re-audiences in one transaction); the answer is per workspace (`workspaces.<id>`) plus totals. `public` is the audience after the rename (rdb 0161). Tests on memory and Postgres; the 5 controls plus 4 more each red with its guard removed (n=9). cnf `env.roadmap.*` and the 030 `SPOOL_HUB_ROADMAP_*` passthrough removed: the hub no longer reads them, and the Cloud Run env keeps the two empty values until 030 is applied (owner go, through the orchestrator). Callers that still send no `workspace` (ORC-3/ORC-6 `db:` write half) get 400 until ORC-6.

- [x] **HUB-3**: In-app goals for a workspace with no repo (spec 12.2 OQ1, 12.8).
  - Depends: HUB-2; spec 113 workspace docs (0157) live.
  - Owns: a goal-doc reader in `csi-spl-api/src/go/spool-hub-api/internal/hub/roadmap_goal_docs.go` and its test: a spec 113 workspace doc marked as a goal carries the `template-goal.yaml` fields (DOC-2); saving one runs the same approval check and upsert as HUB-2 for that workspace, with `creator_id = 'roadmap-sync'`.
  - Done: a workspace with no repo gets the same `goal:<id>:deadline` and `goal:<id>:m:<key>` events from its in-app goal doc as a repo workspace gets from `goal.yaml`; the spool's own roadmap is just another workspace (OQ2, no special case). First step: a five-line shape note in this task (which doc field marks a goal) agreed with the spec 113 lane before code. Control: an unapproved in-app goal writes no event; a goal doc in workspace B never writes into A.
  - Vendor: claude. Box: one with docker Postgres.
  - Shape (agreed with the spec 113 lane c-686, msg 235e411e):
    1. A goal doc is a spec 113 workspace doc (rdb 0157) whose hidden root item has `attrs.goal`, a JSON object. Nothing else marks a goal. Root `attrs.topic_id` stays the topic link and is kept on every write.
    2. `attrs.goal` holds the `template-goal.yaml` fields: `id`, `owner_role`, `deadline`, `milestones [{key, date, title}]`, `done_lines`, `specs`, `approval {msg_id}` (also `public`, `backfill_start_sha`, `lanes`). The doc's tenant is the goal's workspace: a `workspace` field may be given, and must name that workspace (400 otherwise).
    3. `PUT /v1/workspace/doctree/{doc}/goal` (docs.write) saves it. It writes the root attrs under the root rev (412 when stale), then runs HUB-2's approval check and upsert for that workspace only, with `creator_id = 'roadmap-sync'`.
    4. A save carries the workspace's other live `goal:` keys unchanged, so one goal doc never prunes another. An unapproved goal keeps none of its own `goal:<Gnn>:` events. A `goal:<Gnn>:` key that another source already holds is a 409.
    5. The events are the same as ORC-2's from `goal.yaml`: `goal:<Gnn>:deadline` and `goal:<Gnn>:m:<key>`, all-day, with `roadmap_url` `/roadmap?ws=<workspace>&goal=<Gnn>`.
  - Landed (c-694): `internal/hub/roadmap_goal_docs.go` (`PUT /v1/workspace/doctree/{doc}/goal`, in `openapi.json`). It reuses HUB-2's `approval`, `syncEvent` and `syncWorkspace`. The deadline event's props carry `specs` and `done_lines`, and every event's props carry `goal_doc` = the doc id: that is how a save finds its own keys (a changed goal id replaces them) and refuses with 409 `goal_id_taken` a goal id another source holds. Saves of one workspace are serialised in-process. Tests `roadmap_goal_docs_test.go`, 5 tests on Postgres (the memory store has no doc tree): the in-app events equal HUB-2's from a goal.yaml (key, kind, day, creator, audience, link); the topic link survives a save; a re-save is idempotent. Controls, each red with its guard removed: an unapproved goal (draft, developer, another workspace's admin, a box message) writes no event; a goal doc of B naming A is 400 and writes nothing into A.
  - Finding for ORC-2 / HUB-2: a deploy sync whose batch carries the `goal:` family of a workspace soft-deletes every live `goal:` key it leaves out there, the in-app goals included (measured in `TestGoalDocCarriesOtherGoals` before it moved the goal.yaml case to its own workspace). Until a workspace may hold both, its goals live in goal.yaml or in goal docs, never in both (OQ1: in-app goals are for a workspace with no repo).
  - Fixed (c-748, `c52eed566`, v5.0.6 on dev and prd): the deploy sync owns only its goal.yaml goals. It carries the goal-doc rows (`props.goal_doc`) unchanged, and a goal.yaml goal whose id a goal doc holds is answered in `unapproved` with no event written (`syncDeployWorkspace`). No migration. `TestGoalDocCarriesOtherGoals` has the shared workspace again: red before (deleted 3, the in-app G02 lost), green after (n=3); control: a goal.yaml goal dropped from the next sync is still soft-deleted.

- [x] **HUB-4**: Goal fields on the event reads (spec 12.5; the `specs` and `done_lines` ORC-2 and HUB-3 store in props).
  - Owns: `internal/hub/calendar.go`, `internal/hub/calendar_web.go`, `internal/store/calendar_web.go` (the signed-out read's columns) and their tests (`calendar_goal_fields_test.go`, `store/calendar_web_test.go`).
  - Done: the member event JSON returns `specs` and `done_lines` top-level like `roadmap_url` (`[]` on a member's own event); the signed-out `GET /v1/public/calendar/events` adds `source_key`, `roadmap_url`, `specs`, `done_lines` to a synced event of a `public` roadmap only, and none of the four to any other event. Tests on memory and Postgres; controls red with each guard removed: (a) fields not copied, (b) a public synced event without its four fields, (b) an internal synced event read with the filter off carries a field.
  - Status: landed in 108a577d9 (c-744), after the trunk fix e071eeb96 (hub tests compile again).

## 4. WUI

- [x] **WUI-1**: Roadmap page, spec rows (spec 5, 5.1, 5.3 (b), 9). Re-split by spec 12: the goal parts moved to WUI-3.
  - Depends: ORC-1.
  - Owns: `csi-spl-wui/src/node/roadmap/sync-roadmap.mjs` (runs before `nuxt generate`, calls `do_spl_spec_progress --json`, writes `public/roadmap.json` with spec rows ONLY, never a goal: a goal's audience is a runtime per-workspace switch, 12.5, that a build-time file cannot honour), `csi-spl-wui/src/pages/roadmap.vue`, `csi-spl-wui/src/components/Roadmap*.vue` (the spec-row table), the existing e2e file it extends, and a 25 KB gzip roadmap route budget in `csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json`.
  - Done: one row per spec dir (no-tasks rows included); `/roadmap?when=week|month` filters by the `tasks.md` change date (5.3 (b)); `pnpm run typecheck` green; `perf-budget.py bundle` shows the initial chunk unchanged in bytes and the roadmap route chunk <= 25 KB. Test: e2e on the mock bundle with a fixture `roadmap.json`, at desktop and <= 820 px, in both themes. Controls: the filter toggle changes the visible row count in the fixture; `import`ing `roadmap.json` instead of fetching it turns the initial-chunk check red; a fixture `goal.yaml` next to the specs leaves `grep -c '"goals"' public/roadmap.json` at 0.
  - Vendor: claude. Box: one with Chrome for local e2e, else CI.
  - Status: built (c-668). `/roadmap` reads `/roadmap.json` (sync-roadmap.mjs sources `do_spl_spec_progress` and calls it with `--json`; a shallow clone leaves `tasks_changed` empty). The table is `RoadmapSpecTable.vue`; WUI-3 keeps to other `Roadmap*.vue` names. The route chunks are 3.0 KB gzip against `ci_roadmap_route_gzip_kb` 25 (`perf-budget.py` `route_chunks`). The initial chunk is not byte-identical: +219 B raw / +60 B gzip (153.7 -> 153.8 KB, n=1 each), which is Nuxt's route record for `/roadmap` plus its preload list, with no roadmap code or data in it. Controls: `tests/unit/roadmap.test.mjs` (the toggle, the goal.yaml) and `tests/e2e/roadmap.test.mjs` (an `import` of roadmap.json fails "no loaded chunk carries roadmap.json"). New strings: `roadmap.*` in en, drafts in the other 18 locales for I18N-1. The page has no rail or nav link yet: it opens by URL.

- [x] **WUI-3**: Workspace filter, goal rows and the goal page from the hub (spec 5.3 (a), 6, 12.6).
  - Depends: WUI-1, HUB-2 (and ORC-2 for real data; the mock serves fixture events).
  - Owns: `csi-spl-wui/src/pages/goals/[id].vue`, the workspace filter and goal rows in `csi-spl-wui/src/components/Roadmap*.vue` that WUI-1 does not own (name the files at build time, disjoint from WUI-1's), the mock's synced-event fixtures, the e2e file it adds.
  - Done: `/roadmap?ws=<slug>&when=week|month&goal=G01` (the filter in the URL, 12.6); the workspace list holds only the workspaces the viewer is a member of, plus the host workspace's roadmap when it is `public` (read signed-out via the public calendar read); goal rows and the goal page (countdown, approval state, done-lines, share-done, mean pct, 6) read the `goal:<id>:` events of that workspace (`?source_key=goal:G01:`, HUB-1) joined with the spec rows of `roadmap.json`. Test: e2e on the mock, signed in as a member of A only and signed out, at desktop and <= 820 px. Controls: a fixture workspace B the viewer is not in never appears in the filter; signed out, an `internal` roadmap shows no goal row.
  - Vendor: claude. Box: one with Chrome for local e2e, else CI.
  - Status: built (c-693). Files: `pages/goals/[id].vue`; `components/RoadmapGoals.vue` (the goal part, its own chunk), `RoadmapGoalTable.vue`, `RoadmapWorkspaceFilter.vue`; `composables/useRoadmapGoals.ts`; `utils/roadmap-goals.mjs` (pure), `utils/roadmap-goals-api.mjs`; the mock's fixtures `utils/roadmap-goals-mock.mjs` (workspace `demo` = A with G01/G02, `beta-ws` = B; the roadmap switch is localStorage `spool.mock.roadmap-public`). In `pages/roadmap.vue` only the mount point and the rows computed (5.3 (a), `?goal=`). The hub's member read is the session's workspace (`humanTenant`), so the filter lists every membership and another one shows after the tenant switch. Tests: `tests/unit/roadmap-goals.test.mjs`; e2e `tests/e2e/roadmap-goals.test.mjs` 62/62 on the mock bundle (1280 and 390 px; a member of A only, signed out on an internal and a public roadmap); `roadmap` 35/35 and `calendar-synced` 13/13 unchanged. Controls, red with the guard removed then green: workspace B added to the filter (unit 7 FAIL, e2e 14 FAIL with the next one); a public read that ignores the audience shows goal rows signed out on an internal roadmap. `perf-budget.py bundle`: initial 153.9 KB <= 155 with no goal code in it, roadmap route 2.9 KB <= 25. Hub gaps (findings, not built here): the sync route keeps only `roadmap_url` of an event's props, so ORC-2's `specs` and `done_lines` reach the WUI only once the hub stores and returns them (the goal rows show no share-done until then); the signed-out read (`calendar_web.go`) answers no `source_key`, so live a public roadmap shows no goal row until it does (the mock sends it). New strings `goals.*` and `roadmap.goal_*`: en, copied as drafts into the other 18 for I18N-1.

- [x] **WUI-2**: Synced events read-only in the calendar (spec 4.1, 4.4).
  - Depends: HUB-1.
  - Owns: the synced-event branch in `csi-spl-wui/src/components/CalendarMainView.vue` and its event dialog; links to `/roadmap?goal=…#spec-…` from `props.roadmap_url`.
  - Done: an event with `source_key` shows no edit button and no drag, and a "change it in the repo" link; the roadmap row opens `/calendar?d=<iso>&event=<id>`. Test: e2e on the mock. Control: a synced event in the fixture with the edit button visible turns the test red.
  - Vendor: claude. Box: one with Chrome for local e2e, else CI.
  - Spec 12: scope unchanged. The roadmap link is `props.roadmap_url` as ORC-2 writes it (now with `ws=<slug>`); WUI-2 follows it, never builds it.
  - Built (c-669): `calSynced` / `calStored` / `calRoadmapHref` in `csi-spl-wui/src/utils/calendar-event-form.mjs`; `calEditable` is false for an event with `source_key`, so the week grid gives it no drag and no resize, and `CalendarEventPopover` drops Edit and shows `calendar_event.synced_link` linking `roadmap_url` as given (a site path only). `/calendar?d=<iso>&event=<id>` opens a synced event's pop-over, a member's event its dialog. The mock refuses PATCH/DELETE of a synced event 409 `synced_read_only`, like the hub. e2e `tests/e2e/calendar-synced.test.mjs` 13/13 on the mock bundle; control: Edit left visible on a synced event -> 2 FAIL.

- [ ] **I18N-1**: `roadmap.*` and `goal.*` strings in all 19 locales (spec 9).
  - Depends: WUI-1 and WUI-3 strings frozen.
  - Owns: the new keys in `csi-spl-wui/i18n/locales/*`.
  - Done: every locale has every new key (the i18n parity test green); agy signs off last. Control: a key missing in one locale turns the parity test red.
  - Vendor: agy (final word on languages). Box: any.

## 5. Sync and backfill actions

- [x] **ORC-2**: Deploy-time goal sync, per workspace (spec 4.2, 12.2, 12.4). Re-split by spec 12: the git backfill moved to ORC-5.
  - Depends: HUB-2, DOC-2.
  - Owns: `csi-spl-orc/src/bash/run/spl-goals-sync.func.sh` (`do_spl_goals_sync`), its `.tst.sh`, and the wf 20 step that calls it after the hub deploy.
  - Done: reads every `goal.yaml`, takes each goal's `workspace`, and PUTs one batch whose events and goals each name their workspace; it sends NO audience (HUB-2 sets `internal` or `public` from the workspace switch); `props.roadmap_url` = `/roadmap?ws=<slug>&goal=G01#spec-089` and the deadline event's props carry the goal's `specs` and `done_lines` (WUI-3 reads them); a second run adds 0 events. Test against a stub route on a fixture with goals in two workspaces. Controls: a goal without `workspace` fails the run before any call; a batch that carries an `audience` on a `goal:` key turns the test red.
  - Vendor: mistral. Box: any.
  - Built (c-696, caa58bdbc): `do_spl_goals_sync` (`DRY_RUN=1` default prints the batch) and the wf 20 step "Sync the roadmap goals" after the release-note ingest, per env, `continue-on-error` like the ingest; no `goal.yaml` yet = a no-op, rc 0. `specs` and `done_lines` ride top-level on the deadline event (as `roadmap_url` does; no `props`, no `remind_at` on the wire). HUB-2's `calendarSyncEventIn` takes them since c-697's 493781aa6 (stored as `props.specs` / `props.done_lines`; live in dev and prd, v4.9.3). Test: `spl-goals-sync.tst.sh` against a HUB-2-like stub route, goals in two workspaces; both controls red-then-green.

- [x] **ORC-5**: Git backfill, per workspace (spec 8.1, 12.7). Split out of ORC-2.
  - Depends: HUB-2, DOC-1.
  - Owns: `csi-spl-orc/src/bash/run/spl-goals-backfill-git.func.sh` (`do_spl_goals_backfill_git`), its `.tst.sh`.
  - Done: `: "${WORKSPACE:?WORKSPACE must be set (no default)}"` first; builds the batch (`x.y.0` tags, release notes, specs turned done, `milestones.yaml`, starting at 2026-09-17) for that one workspace with no audience (HUB-2 sets it) and PUTs it to the sync route; the first event is `2026-09-17 spool-hub started`; a second run adds 0 events. Test on a fixture repo: tags `v1.2.0`, `v1.2.1`, `v1.3.0` give exactly 2 release events. Controls: a patch tag counted as major turns the test red; an unset `WORKSPACE` exits non-zero before any call.
  - Vendor: mistral. Box: any.
  - Status: built (c-695, fix-forward of m-734; the `/tmp/` mock-tag branch is gone from the func): `do_spl_goals_backfill_git` refuses a batch that breaks the row (first event, an `audience`, another workspace, a patch `release:`) before any call; release descriptions are the note's `Lay-What` line; `DRY_RUN=1` prints the batch. On the live repo it reads 106 events, 88 of them `x.y.0` releases (the 0-9 version odometer makes every tenth tag a `.0`). Test green on a fixture repo against a stub route, with the patch-tag, audience and no-`WORKSPACE` controls each shown red on a mutant.

- [x] **ORC-3**: DB backfill candidates, tenant-scoped (spec 8.2).
  - Depends: none for the read; HUB-1 for writing the kept ones.
  - Owns: `csi-spl-orc/src/bash/run/spl-goals-backfill-db.func.sh` (`do_spl_goals_backfill_db`), `csi-spl-orc/src/bash/tests/goals-backfill-db.tst.sh`.
  - Done: fails fast without `WORKSPACE`; runs `BEGIN TRANSACTION READ ONLY` with `SET LOCAL app.tenant_id` and no rls_scope; writes candidates `topic_id, msg_id, ts, kind, quote` (quote <= 140 chars, owner messages only) to a 0600 file under `$HOME`; kept ones are sent as `db:<topic_id>`, audience `internal`. Test on Postgres: two workspaces seeded, run in A, the output holds none of B's topic ids. Control: B's rows exist, counted as the operator.
  - Vendor: claude (DB content and personal data). Box: one with docker Postgres.
  - Status: the READ half is built (c-605): `do_spl_goals_backfill_db` writes the candidates; "owner" = a member holding `APPROVER_ROLE` / cnf `env.roadmap.approver_role` (D2); a login that bypasses RLS is refused. Test green on Postgres, with the operator-count control. The WRITE half is built (c-616): `KEPT_FILE=<the pruned 0600 candidates file>` PUTs the kept rows to `/v1/calendar/sync` as one `db:<topic_id>` event per topic, audience `internal`, as the env SA's id token; the batch carries only the `db:` family (no `goals[]`, a `goal:`/`spec:`/`release:` key is refused before the call), so the route prunes nothing; `WORKSPACE` must be cnf `env.roadmap.tenant_id`. Test A5 against a stub route, with the `goal:` control. The live call waits for the owner's `env.roadmap.*` (503 `roadmap_not_configured` until then).

- [x] **ORC-6**: DB backfill without the one cnf workspace (spec 12.2, 12.3, 12.7).
  - Depends: HUB-2 (it removes `env.roadmap.*`).
  - Owns: `csi-spl-orc/src/bash/run/spl-goals-backfill-db.func.sh`, `csi-spl-orc/src/bash/tests/goals-backfill-db.tst.sh`.
  - Done: the write half drops the `WORKSPACE == cnf env.roadmap.tenant_id` check (today line 83-85) and names `WORKSPACE` in each `db:` event of the batch; the read half counts messages of members holding `biz_owner` or `admin` in `WORKSPACE` (12.3) instead of `APPROVER_ROLE` / cnf `env.roadmap.approver_role` (today line 41); `WORKSPACE` stays required with no default; isolation unchanged (read-only, tenant-scoped, candidates under `$HOME`, `db:` = `internal`). Test on Postgres. Controls: an unset `WORKSPACE` fails fast; a `member`'s message is never a candidate; B's topic ids never appear in a run in A (ORC-3's control kept).
  - Vendor: claude (DB content and personal data). Box: one with docker Postgres.
  - Built (c-692): the action reads no `env.roadmap.*` and no `APPROVER_ROLE`; the read's owners are `tenant_memberships.role IN ('biz_owner', 'admin')` of `WORKSPACE` (RLS-scoped, unchanged); `spl_goals_backfill_db_body <ws>` names `workspace` on every `db:` event (still `internal`), and the action refuses a batch with an event of any other workspace before the call. Test on Postgres 38/38 (`goals-backfill-db.tst.sh`, n=1 run): a biz_owner's approval is a candidate, a developer's and a product_owner's are not. Controls, each red with its guard removed (n=6): no `WORKSPACE` guard (A1, A5), owners = any member (B1 member control), owners = admin only (B1 biz_owner), operator scope (B1 B's ids), no `workspace` in the event (A5), no workspace guard (A5 tb).

## 6. Retrospective

- [ ] **ORC-4**: Retrospective trigger (spec 7).
  - Depends: ORC-2.
  - Owns: `csi-spl-orc/src/bash/run/spl-goals-retrospective.func.sh` (`do_spl_goals_retrospective`), its `.tst.sh`.
  - Done: for a goal whose deadline passed and that has no `retrospective.md`, it sends one spool task to a mistral lane with `do_spl_spec_progress --sha <deadline sha>` attached, and an agy review task after it; the public part passes `do_check_dist_hygiene`; owner quotes go only to the spool post. Test: a fixture goal with yesterday's deadline gives exactly one task; a goal with a retrospective gives none. Control: a goal with tomorrow's deadline must give no task; one given turns the test red.
  - Vendor: mistral (the action is plain bash). Box: any.
  - Spec 12: scope unchanged; it reads every `goal.yaml` whatever its `workspace`, and the retrospective task names that workspace.

## 7. Lane split (v1.1)

One lane per row; a lane starts when its "starts after" tasks are landed. The
lanes own disjoint files; WUI-1 and WUI-3 share `Roadmap*.vue` and so run one
after the other, never side by side.

| lane | tasks | vendor | starts after |
|---|---|---|---|
| L1 | WUI-1 | claude | now (ORC-1 is landed) |
| L2 | WUI-2 | claude | now (HUB-1 is landed) |
| L3 | the 12.x hub task: RDB-2 then HUB-2 (one lane, the migration is applied to dev and prd before the hub ships) | claude | now |
| L4 | ORC-2 (with DOC-2 first, a mistral doc commit in the same lane) | mistral | L3 |
| L5 | ORC-4 | mistral | L4 |
| L6 | ORC-5 | mistral | L3 |
| L7 | ORC-6 | claude | L3 |
| L8 | WUI-3 | claude | L1 and L3 |
| L9 | HUB-3 | claude | L3 and the spec 113 shape note |
| L10 | I18N-1 | agy | the WUI lanes L1, L2, L8 (strings frozen) |

## 8. Milestones, epic dates, explicit mark-done / transfer and /roadmap timeline (spec 13, v1.3)

- [ ] **RDB-3**: Migration `<next>_milestones_and_epic_dates.sql` (spec 13.3.1, 13.3.4).
  - Split (SPL-9960): L11a is built (rdb `0451`: `milestones`, epic dates and link); L11b (transfer flag, audit) and L11c (`issue_events`) are open. The `deadline` backfill and `issues_epic_no_deadline_check` are dropped, superseded by SPL-8737 (spec 13.3.1).
  - Depends: none. Apply to dev and prd BEFORE STORE-2 deploys.
  - Owns: `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_milestones_and_epic_dates.sql` (claim with `do_rdb_migration_next`; highest on disk `0323_fleet_ask_queue_order.sql`), `seedTenantAll` (`:30`, for `milestones` and `roadmap_completion_audit`) and `appendOnlyTables` (`:908`, for `roadmap_completion_audit`) in `csi-spl-api/src/go/spool-hub-api/internal/store/crosstenant_test.go`, non-export assertions in `public_export_grants_test.go`, new `milestones_migrate_test.go`.
  - Done: `SET CONSTRAINTS ALL IMMEDIATE; SET LOCAL lock_timeout = '5s';` first; `milestones` table with RLS (`ENABLE + FORCE`, `tenant_scope` with `NULLIF`, `operator_scope`), status CHECK `('planned','active','reached','canceled')` (no stored `missed`, N4), `UNIQUE (tenant_id, milestone_id)`, partial indexes; `issues.start_date`, `issues.end_date`, `issues.milestone_id`, one-time backfill of existing epic `deadline` rows into `end_date` + clearing `deadline`, `issues_epic_no_deadline_check` (W2), PG16 composite FK `(tenant_id, milestone_id) -> milestones ON DELETE SET NULL (milestone_id)` (Q1 = A), range & level-1 CHECKs; `issues.needs_transfer`, `transfer_from_epic`, `transfer_from_milestone`, `transfer_flagged_at`, `transfer_flagged_by` with same-tenant FKs, `issues_transfer_issue_only_check`, `issues_transfer_meta_check`, and `issues_needs_transfer_idx` (Q3); append-only `roadmap_completion_audit` table (`action IN ('epic_mark_done','epic_close_cascade','milestone_mark_done','issue_transfer','transfer_cleared')`) with RLS (`ENABLE + FORCE`, `tenant_scope` + `operator_scope`) and append-only trigger (0174 shape); `issue_events` field CHECK & `issue_events_record()` extended for `start_date`, `end_date`, `milestone_id`, `needs_transfer`; `PRE_PUSH_TIER=full ./run -a do_check_pre_push` green (`TestCrossTenantEveryTable`, `TestRLSPoliciesFailClosed`, `TestPublicExportGrantsEqualAllowList`). Control: drop `tenant_scope` on `roadmap_completion_audit` -> `TestRLSPoliciesFailClosed` fails; plant `deadline` or `needs_transfer = true` on an epic, or drop append-only trigger -> `milestones_migrate_test.go` fails.
  - Kind: `complex_coding`. Vendor: `claude`. Box: one with docker Postgres.

- [ ] **STORE-2**: Store CRUD for milestones, epic dates/milestone persistence, derived `overdue`, shared computed roll-up, explicit mark-done, transfer & audit (spec 13.3.2, 13.3.4).
  - Depends: RDB-3 (applied to dev and prd).
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/store/milestones.go`, `milestones_memory.go`, `milestones_postgres.go`, `milestones_test.go`, `issues.go`, `issues_postgres.go`, `issues_test.go`, `issue_history.go`, `issue_history_test.go`, `channel_move_issues_postgres.go`, `channel_move_issues_postgres_test.go`, new `roadmap_audit.go`, `roadmap_audit_postgres.go`, `roadmap_transfer_test.go`.
  - Done: full CRUD on `milestones`, soft delete detaching linked epics in one tx, epic date & milestone validation, derived `overdue` (`status IN ('planned','active') AND target_date < current_date` UTC), shared computed epic + milestone roll-up (direct level-2 children, excluding `diss`, round half up matching `epicProgress` (`2/3 -> 67%`, W1a), live non-archived children for open epics and archived children included only for archived closed epics (W1b), `needs_transfer_count` across levels 2 & 3, plus `next_due`); `MarkEpicDone` sets epic `done`, archives immediately when 0 open children exist (W5) or leaves live and flags all open level-2/3 descendants `needs_transfer = true` + writes `epic_mark_done` audit row in one tx; `txMaybeArchiveDoneEpic` auto-archives a done epic when its last open/flagged child is transferred, closed, archived, or deleted (W5); `MarkMilestoneDone` sets `reached`, leaves open epics open, flags open children under linked epics + writes `milestone_mark_done` audit row in one tx; `TransferIssues` (single & batch) moves level-2 (clearing flagged subtasks) and promotes/re-parents level-3, clears flag, writes `issue_transfer` audit row in one tx; `UpdateIssue` refuses `kind` change on flagged rows (`ErrInvalidIssue`, W3d) and writes `epic_close_cascade` / `transfer_cleared` / `issue_transfer` audit rows; closing a flagged issue clears `needs_transfer`; `ListRoadmapAudit`; memory `issueChanges()` parity; `channel_move_issues_postgres.go` clears `milestone_id` and `needs_transfer`/`transfer_*` on cross-workspace channel move (keeping `start_date`/`end_date`, W4); SPL-1643 `TestEpicCloseArchivesIssues` stays green (`PRE_PUSH_TIER=full`). Control: leave a done epic unarchived after its last flagged child transfers (W5), omit `roadmap_completion_audit` insert, allow `kind: "epic"` on a flagged row (W3d), or copy `milestone_id` raw in `channel_move_issues_postgres.go` (W4) -> test fails.
  - Kind: `complex_coding`. Vendor: `claude`. Box: one with docker Postgres.

- [ ] **HUB-5**: Hub HTTP routes for milestones, timeline, mark-done, transfer & audit, epic date/rollup extensions, Q4/Q6 RBAC and OpenAPI (spec 13.5.1, 13.5.2).
  - Depends: STORE-2 (parallel with HUB-6).
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/hub/milestones.go`, `milestones_test.go`, `issues.go`, `issues_test.go`, new `issue_transfer.go`, `issue_transfer_test.go`, one-line `routeMilestones` wire in `server.go` (never `calendar.go`, W4), `openapi.json`.
  - Done: `GET/POST /v1/milestones`, `GET/PATCH/DELETE /v1/milestones/{id}`, `POST /v1/milestones/{id}/mark-done`, `POST /v1/issues/{ref}/mark-done`, `POST /v1/issues/{ref}/transfer`, `POST /v1/issues/transfer`, `GET /v1/roadmap/timeline`, `GET /v1/roadmap/audit`, `OPTIONS` preflights, live `milestone`/`issue` fanout frames, `issueRequest`/`issueJSON`/`epicSummary` extensions (`start_date`, `end_date`, `milestone_id`, `needs_transfer*`, `needs_transfer_count`, `rollup`, `pct`, `next_due`), `?needs_transfer=1`/`?transfer_from_*` filters, `deadline` refused `400` on epic/feature (W2), `GET /v1/view/issues/{ref}` `rollup` matches `epicSummary` and `/v1/roadmap/timeline` (W1), Q4 full-member read guard (`channel_guest`/`demo_user` `403`), shared Q6 RBAC in `s.updateIssue` covering HTTP & agent paths on delete, mark-done, manual epic close (`epic_close_cascade`, W3a), transfer, flagged-issue `parent`/`epic` move (W3c), and flag-clearing epic reopen/relink (`transfer_cleared`, W3b); `400 bad_issue` on `kind` change of a flagged issue (W3d); `PATCH /v1/milestones/{id}` `409 use_mark_done` guard on transitioning to `reached`. Memory + Postgres tests green. Control: drop Q6 check on manual epic close (W3a), flag-clearing epic relink (W3b), or `mark-done` -> non-creator member test fails; drop Q4 guest guard -> `channel_guest` timeline test fails; allow `deadline` on an epic -> W2 test fails.
  - Kind: `complex_coding`. Vendor: `claude`. Box: one with docker Postgres.

- [ ] **HUB-6**: Calendar read-only projection of milestones (`target_date` only) and open epic `end_date`s (`end_date` only, Q5 = A) (spec 13.6).
  - Depends: STORE-2 (parallel with HUB-5).
  - Owns: `milestonesIn` and `epicEndsIn` in `csi-spl-api/src/go/spool-hub-api/internal/hub/calendar.go`, new `calendar_milestones_test.go` (sole owner of `calendar.go`, W4).
  - Done: `GET /v1/calendar/events` and `GET /v1/calendar/marks` project live non-canceled milestones (`source: "milestone"`, `kind: "milestone"`, `target_date` only) and open epic `end_date`s (`source: "epic"`, `kind: "epic"`, `end_date` only, Q5 = A) with zero writes to `calendar_events` and empty `roadmap_url` (no new Calendar -> `/roadmap` links per Q2 / W1); epic appears once (zero duplicate via `deadlinesIn`, W2; drops out when marked done); visible to all signed-in non-guest, non-demo workspace members; **zero items returned to `channel_guest` (W3, Q4 = A), `demo_user`, and `/v1/public/calendar/events`**; `?source_key=` unchanged. Control: disable `milestonesIn`, emit `roadmap_url` on a DB milestone/epic (W1), emit an epic `start_date` span, copy a row into `calendar_events`, or drop the `channel_guest` guard -> test fails.
  - Kind: `simple_coding`. Vendor: `claude`. Box: one with docker Postgres.

- [ ] **CLI-1**: `spool milestone` CLI (including `mark-done`), `spool issue` epic-date/`--needs-transfer` flags + `mark-done`/`transfer` verbs, `wire.TMilestone` and MCP `spool_milestone` / `spool_issue` (spec 13.5.3).
  - Depends: HUB-5 (parallel with WUI-4..WUI-6).
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/wire/wire.go`, `internal/hub/ws.go`, `internal/hub/milestones_agent.go`, `milestones_agent_test.go`, `internal/hub/issues_agent.go`, new `internal/hub/issues_agent_transfer_test.go`, `internal/hubclient/milestone.go`, `internal/action/milestone.go`, `cmd/spool/milestone.go`, `cmd/spool/milestone_test.go`, `cmd/spool/main.go`, `cmd/spool/issue.go`, `cmd/spool/issue_test.go`, `internal/mcp/mcp.go`.
  - Done: `spool milestone <list|get|create|update|mark-done|delete> --as <AGENT>` and `spool issue <create|update|list|mark-done|transfer>` (`--start-date`/`--end-date`/`--milestone`/`--needs-transfer`/`--transfer-from-*`/`--to-epic`/`--to-parent`/`--note`) work over one-shot `role=cli` `wire.TMilestone` / `wire.TIssue`; Q6 creator check enforced for agent delete, mark-done, transfer, AND `spool issue update` (manual epic close, flagged `--parent`/`--epic` move, flag-clearing epic reopen/milestone-relink, W3a–W3c); `spool milestone update --status reached` refused `409 use_mark_done`; `spool issue update --kind epic` on flagged row refused `400 bad_issue` (W3d); MCP `spool_milestone` & `spool_issue` work; `TestUsageNamesEveryVerb` green. Control: remove `senderRefusal` or Q6 creator check on `spool issue update --parent` on a flagged issue (W3c) -> agent auth test fails; omit verb from `main.go` `usage` -> `TestUsageNamesEveryVerb` fails.
  - Kind: `simple_coding`. Vendor: `claude` (or `agy`). Box: any.

- [ ] **WUI-4**: `/roadmap` timeline view, **Issues \| Roadmap** header switcher, bare `/roadmap` guard, in-place milestone/epic CRUD, mark-done dialog & "To transfer" drawer (spec 13.4).
  - Depends: HUB-5 (parallel with CLI-1).
  - Owns: `csi-spl-wui/src/pages/roadmap.vue`, new `components/RoadmapTimeline.vue`, `RoadmapMilestoneCard.vue`, `RoadmapEpicCard.vue`, `RoadmapMilestoneDialog.vue`, `RoadmapEpicDatesDialog.vue`, `RoadmapMarkDoneDialog.vue`, `RoadmapTransferDrawer.vue`, `composables/useRoadmapTimeline.ts`, `utils/roadmap-timeline.mjs`, `utils/roadmap-timeline-api.mjs`, `utils/roadmap-timeline-mock.mjs`, `csi-spl-wui/tests/unit/roadmap-timeline.test.mjs`, `"roadmap-timeline"` marker in `csi-spl-orc/src/bash/scripts/perf-budget.py`, draft keys in `csi-spl-wui/i18n/locales/*.json`.
  - Done: desktop (`> 820 px`) Quarter/Month/Week timeline with Today line, **Issues \| Roadmap** switcher, bare `/roadmap` signed-out/guest guard (Goals & Specs only, zero member calls; `?tab=timeline`/`?milestone=`/`?epic=` redirects signed-out to `/login`), large Milestone & Epic cards (rounded progress matching `IssueEpicsPanel`, dates, next due, transfer badge, min width 220 px, dangling `goal_id` plain chip N6), read-only synced `goal:<Gnn>:m:*` pins under their goal chip (W6), `?milestone=`/`?epic=`/`?transfer=1` deep-link focus (W5), Unscheduled tray, in-place create/edit/delete, `RoadmapMarkDoneDialog.vue` & `RoadmapTransferDrawer.vue` (Q3), live `milestone`/`issue` frame updates; phone (`<= 820 px`) vertical chronological card agenda with Today divider and 44 px targets; `pnpm run typecheck`, `roadmap-timeline.test.mjs`, existing `roadmap*.test.mjs` & `signed-out-member-pages.test.mjs`, and `perf-budget.py bundle` (`ci_initial_gzip_kb <= 155.0`, roadmap route `<= 25.0`, `"roadmap-timeline"` absent from `initial_names()`, N3) green. Control: import `RoadmapTimeline.vue` eagerly from `app.vue` -> `"roadmap-timeline"` appears in `initial_names()` and fails; allow signed-out `/roadmap` to call `/v1/roadmap/timeline` -> unit test fails.
  - Kind: `complex_coding`. Vendor: `claude`. Box: one with Chrome, else CI.

- [ ] **WUI-7**: Issues-section `/roadmap` entry, Issues-active left rail (Q2) and Issues-side mark-done / "To transfer" UI (Q3) (spec 13.4.1, 13.4.2).
  - Depends: WUI-4 (serialised on `i18n/locales/*.json`).
  - Owns: `csi-spl-wui/src/utils/sidebar-tabs.mjs` (`tabForPath('/roadmap') -> 'issues'`), `composables/useSidebarRailOnly.ts` (`roadmapRailOnly`), `pages/issues.vue` (desktop header & phone `issues-mbar` **Roadmap** link; **To transfer (N)** filter, row badge, mark-done confirm & transfer picker), `components/IssueEpicsPanel.vue` (Roadmap link & transfer count pill), `composables/useIssueCtxMenu.ts` (epic **Mark done**, flagged issue **Transfer**), `utils/issues.mjs`, `utils/spool-client-lazy.mjs`, `tests/unit/sidebar-tabs.test.mjs`, `tests/unit/issues-rail.test.mjs`, new `tests/unit/issue-transfer.test.mjs`, draft keys in `csi-spl-wui/i18n/locales/*.json`.
  - Done: no Roadmap icon in `RAIL_IDS` (`rail-order.ts` untouched); `/roadmap` keeps **Issues** active on the left rail (`tabForPath('/roadmap') === 'issues'`, `roadmapRailOnly` full width); **Roadmap** reachable from `issues.vue` desktop header, phone `issues-mbar`, and `IssueEpicsPanel.vue`; Issues view exposes `?needs_transfer=1` filter, "To transfer" badge, epic mark-done, and flagged-issue transfer; `pnpm run typecheck`, `sidebar-tabs.test.mjs`, `issues-rail.test.mjs`, `issue-transfer.test.mjs`, and `perf-budget.py bundle` (`ci_initial_gzip_kb <= 155.0`) green. Control: return `null` from `tabForPath('/roadmap')` or add `'roadmap'` to `RAIL_IDS` -> `sidebar-tabs.test.mjs` fails; drop `needs_transfer` filter -> `issue-transfer.test.mjs` fails.
  - Kind: `complex_coding`. Vendor: `claude`. Box: one with Chrome, else CI.

- [ ] **WUI-5**: Calendar WUI read-only milestone and epic end-date display (spec 13.6).
  - Depends: HUB-6, WUI-7 (serialised on `i18n/locales/*.json`, W4).
  - Owns: `csi-spl-wui/src/utils/calendar-event-form.mjs`, `utils/calendar-mock.mjs`, `components/CalendarMainView.vue`, `CalendarEventPopover.vue`, `CalendarPhone.vue`, `CalendarPhonePeek.vue`, `csi-spl-wui/tests/e2e/calendar-milestones.test.mjs`, `csi-spl-wui/src/node/test/e2e-shard-weights.txt` (adds `calendar-milestones.test.mjs`), draft keys in `csi-spl-wui/i18n/locales/*.json`.
  - Done: `calMilestone`/`calEpic` read-only (`calEditable` false, no drag/resize/edit/duplicate), DB milestones (`data-source="milestone"`, "Workspace milestone") visually distinct from synced `goal:<Gnn>:m:*` milestones (`data-synced="true"`, W6), popover/peek shows date, status, progress, **no `/roadmap` link** (Q2 / W1), and "Open issue" (`/issues?issue=<key>`) for epics; no Roadmap link in Calendar header; legacy WUI-2 synced goal popover (`calendar-synced.test.mjs`) unchanged; `e2e-shard-pack.test.mjs`, `calendar-synced.test.mjs`, and `calendar-milestones.test.mjs` green at 1280 px and 390 px in dark and light themes. Control: leave Edit button visible on a milestone popover, add a `/roadmap` link to a DB milestone/epic popover (W1), or tag DB milestone `data-synced="true"` -> e2e fails.
  - Kind: `simple_coding`. Vendor: `claude`. Box: one with Chrome, else CI.

- [ ] **WUI-6**: E2E proof for `/roadmap` timeline, Q2 Issues-only entry & active rail, and Q3 mark-done + transfer flow on generated mock bundle (spec 13.4).
  - Depends: WUI-5 (serialised on `e2e-shard-weights.txt`; parallel with I18N-2 and DOC-3).
  - Owns: `csi-spl-wui/tests/e2e/roadmap-timeline.test.mjs`, `csi-spl-wui/src/node/test/e2e-shard-weights.txt` (adds `roadmap-timeline.test.mjs`).
  - Done: `e2e-shard-pack.test.mjs` and `BASE_URL=<generated bundle> pnpm run test:e2e` on `roadmap-timeline.test.mjs` green at desktop (1280 px) and phone (390 px), dark & light: navigate to Roadmap from Issues header (verify no Roadmap rail icon and Issues stays `aria-selected="true"`), bare `/roadmap` signed-in activates Issues while signed-out shows Goals & Specs only with 0 timeline requests, Quarter/Month/Week zoom, create/edit/delete milestone, schedule unscheduled epic, verify roll-up & next-due, `?milestone=`/`?epic=` deep-link focus (W5), read-only synced goal pin (W6), explicit epic & milestone mark-done keeping open issue + subtask open and flagged "To transfer" in both Roadmap drawer and Issues filter, then transferring to another open epic and clearing the flag. Control: drop `aria-selected="true"` on Issues rail tab on `/roadmap`, close an open child on epic mark-done, or ignore `?milestone=` -> e2e fails.
  - Kind: `tests`. Vendor: `claude`. Box: one with Chrome, else CI.

- [ ] **I18N-2**: Translate and check all section 13 chrome keys across 19 locales (spec 13.4.4).
  - Depends: WUI-4, WUI-7, WUI-5 (strings frozen; parallel with WUI-6 and DOC-3).
  - Owns: new keys in `csi-spl-wui/i18n/locales/*.json` (all 19 files).
  - Done: `i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs`, `i18n-untranslated.test.mjs`, and `do_spl_lang_review_gct` green. Control: leave one new key in English in a non-en locale -> `i18n-untranslated.test.mjs` fails.
  - Kind: `i18n`. Vendor: `agy`. Box: any.

- [ ] **DOC-3**: Contracts and user documentation for milestones, epic dates, mark-done / transfer, audit row and `/roadmap` (spec 13.4–13.6).
  - Depends: HUB-5, HUB-6, CLI-1, WUI-4, WUI-7 (parallel with WUI-5, WUI-6 and I18N-2; N2).
  - Owns: `csi-spl-doc/specs/039-spool-issues/contracts/issues-v1.md`, `csi-spl-doc/specs/089-calendar-section/spec.md`, `csi-spl-doc/goals/README.md`.
  - Done: every new route, field, CLI flag, `mark-done`/`transfer`/`needs_transfer`/`roadmap_completion_audit` contract, epic `deadline` refusal, Q2 Issues-section Roadmap access, and read-only calendar projection (Q4 `channel_guest` / Q5 end-date-only) is documented and matches code; `do_check_dist_hygiene` and `do_check_pre_push_lint` (`lint-mdlinks`) green. Control: plant a broken markdown anchor -> `lint-mdlinks` fails.
  - Kind: `specs_and_docs`. Vendor: `agy` (or `mistral`). Box: any.

## 9. Lane split (v1.3, section 13)

| lane | tasks | kind | vendor | starts after |
|---|---|---|---|---|
| L11a | RDB-3 part 1, built (SPL-9960) | `complex_coding` | `claude` | none |
| L11b | RDB-3 part 2: transfer flag, audit | `complex_coding` | `claude` | L11a landed |
| L11c | RDB-3 part 3: `issue_events` | `complex_coding` | `claude` | L11b landed |
| L12 | STORE-2 | `complex_coding` | `claude` | L11a, L11b and L11c live on dev and prd |
| L13 | HUB-5 | `complex_coding` | `claude` | L12 (parallel with L14) |
| L14 | HUB-6 | `simple_coding` | `claude` | L12 (parallel with L13) |
| L15 | CLI-1 | `simple_coding` | `claude` (or `agy`) | L13 (parallel with L16–L19) |
| L16 | WUI-4 | `complex_coding` | `claude` | L13 (parallel with L15) |
| L17 | WUI-7 | `complex_coding` | `claude` | L16 (serialised on locale files) |
| L18 | WUI-5 | `simple_coding` | `claude` | L14 and L17 (serialised on locale files) |
| L19 | WUI-6 | `tests` | `claude` | L18 (serialised on `e2e-shard-weights.txt`; parallel with L20, L21) |
| L20 | I18N-2 | `i18n` | `agy` | L16, L17 and L18 (strings frozen; parallel with L19, L21) |
| L21 | DOC-3 | `specs_and_docs` | `agy` (or `mistral`) | L13, L14, L15, L16 and L17 (parallel with L18, L19, L20) |
