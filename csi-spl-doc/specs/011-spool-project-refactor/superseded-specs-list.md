# Superseded and Unbuilt Specs List (`SPL-10010`)

Measured on `origin/master` `d98a3c05a` (2026-12-30; takeover fixes verified on `8b6bd642cd`). Open issues were read from `prd` (`t1`) via `do_spl_issue_list` (40 open epics, 448 open issues).

## Scope Checked

1. All **18** `spec only` rows in `csi-spl-doc/doc/md/csi-spl.feature.md` (covering **19** spec folders, as row `206` names both `171-workspace-own-repo` and `173-multi-project-lifecycle`).
2. All spec folders on `origin/master:csi-spl-doc/specs/` not named in `csi-spl.feature.md`: **1** folder (`214-workspace-copy`). Total on `origin/master`: 214 folders (213 named in `csi-spl.feature.md`, including the 38 folders in Section 8 `177..215` added on 2026-12-29). Note: those 38 folders (`177..215`) were not compared with the code, so unbuilt ones among them may be missing from both lists.

Of the **20** candidate folders checked against `origin/master`:
- **2** are built (listed in the Built / Excluded note below).
- **0** unbuilt whole specs are replaced by a sentence in a newer spec (**List 1: 0**).
- **18** specs are not fully built and have no replacement sentence in any newer spec (**List 2: 18**).

---

## List 1: Not Built, Replaced by a Newer Spec (0)

*None.* No unbuilt whole spec among the 18 unbuilt candidates has a sentence in a newer spec stating that the newer spec replaces it.

*(Sub-item note: `170-day-tasks-reminder` is built on `origin/master` for rows B0–B3 and is therefore excluded from List 1 and List 2. Its row `B5` — the morning pop-up card — is not built: it was dropped on 2026-11-15 (poll `acef24b9`, `csi-spl-doc/specs/170-day-tasks-reminder/spec.md:225-226`), then reinstated by the owner on 2026-12-03 (form `17cfc18a`, "Yes, build B5 too"), and is planned as `177-reporter-role` row `B11` (`csi-spl-doc/specs/177-reporter-role/spec.md:454,525`).)*

---

## List 2: Not Fully Built (Check "Already on master" Before Archiving), Nothing Replaces It (18)

> **Warning:** Several specs in this list already have implemented parts on `origin/master` (see **Already on master**). Do not archive a folder from this list without checking that column first.

| Folder | What it was to do | Already on master | Newer spec (`file:line`) | External `git grep` links (`origin/master`) | Open issues naming it (`prd` `t1`) |
|---|---|---|---|---|---|
| `034-spool-topic-gist` | Download a topic's transcript or summary gist as a file, and re-incarnate a discussion. | Built on master: the gist download is not built; the re-incarnate discussion feature (`FR-RI-001`..`003`, `FR-RI-005` implemented, ships off) is built in `csi-spl-api/src/go/spool-hub-api/internal/hub/issues.go:1051` (`POST /v1/topics/{task_id}/issues/move`), `topic_issue_move.go`, `internal/store/issue_discussion_move.go`, `csi-spl-wui/src/utils/msg-ai-actions.mjs:51`, and `csi-spl-orc/src/bash/run/spl-discussion-over-limit.func.sh`. | None | 3 (`csi-spl.feature.md`, `082-clean-list-rows/spec.md`, `specs/README.md`) | `SPL-52` (epic, `wip`), `SPL-9933` (`onhold`), `SPL-9145` (`onhold`), `SPL-9776` (`todo`, `re-incarnate`) |
| `084-compact-row-spacing` | Add a Comfortable vs Compact vertical row-padding toggle in Appearance settings. | None | None | 2 (`csi-spl.feature.md`, `109-desktop-ui-refactor/spec.md`) | None |
| `094-hub-multi-instance` | Run `N >= 2` active-active hub instances sharing a full frame bus. | None | None | 4 (`bug-round-43-plan.md`, `csi-spl.feature.md`, `system-guide.md`, `096-manual-status/spec.md`) | None |
| `095-web-push` | Send VAPID encrypted Web Push notifications when no Spool browser tab is open. | None | None | 5 (`csi-spl.feature.md`, `096-manual-status/spec.md`, `097-calendar-full-editing/spec.md`, `107-hours-tracking/spec.md`, `107-hours-tracking/tasks.md`) | None |
| `105-wildcard-tenant-hosts` | Serve all workspace hosts behind one Google Certificate Manager wildcard TLS certificate. | None | None | 3 (`csi-spl.feature.md`, `system-guide.md`, `203-workspace-full-delete/spec.md`) | None |
| `122-capacity-scale-out` | Collect `box_capacity` utilization, govern spawn admission by box load, and auto-provision new cloud agent boxes above 80% load. | Built on master: Section 15 (box load governor `sysload` / `hwload` in `csi-spl-api/src/go/spool-hub-api/internal/sysload/`, `cmd/hwload/`, `csi-spl-orc/lib/bash/funcs/spl-box-hwload.func.sh`, `csi-spl-cnf/csi-spl/all.env.yaml:2391-2392` `enabled: true`, commit `603cce13b2`) is built and enabled. Only `box_capacity` collection and adding boxes automatically are not built. | None | 8 (`csi-spl.feature.md`, `121`, `123`, `127`, `140`, `181`, etc.) | None |
| `129-private-git-specs` | Let customer workspaces keep private `specs/` repos with a public-repo crossing gate. | None | None | 2 (`csi-spl.feature.md`, `137-qto-only-doc-editor/spec.md`) | None |
| `139-sa-least-privilege` | Replace `roles/owner` on per-env GCP service accounts with narrow least-privilege IAM roles. | Built on master: read-only audit action `do_gcp_report_sa_usage` (commit `825d13042b`). Not built: the IAM role split (`gcp-003-configure-proj-sa-permissions.func.sh` still grants `roles/owner`). | None | 2 (`csi-spl.feature.md`, `brief-dispatcher.tpl.md`) | None |
| `141-invite-display-name` | Let admins lock a pseudonym on an invite so IdP name and avatar are suppressed on first sign-in. | None | None | 3 (`csi-spl.feature.md`, `137-qto-only-doc-editor/spec.md`, `154-contacts-section/spec.md`) | None |
| `144-dedicated-agents` | Bind an agent exclusively to one private channel or discussion topic. | Built on master: migration `0219_dedicated_agents.sql` (table and RLS), `store.DedicatedStore`, operator action `do_spl_dedicated_bind` (`csi-spl-orc/src/bash/run/spl-dedicated-bind.func.sh`), hub checks (`notes_agent.go:244`, `tail_count_door.go:48`, `box_archive.go:189,202`), and the unanswered sweep. Not built: the hub HTTP route and web UI controls. | None | 5 (`csi-spl.feature.md`, `145`, `147`, `151`, `210`) | None |
| `145-issue-spec-qto-sync` | Synchronize checklists and attributes bidirectionally across issues, git specs, and Qto docs. | Built on master: migrations `0207_issue_spec_attributes.sql` and `0208_spec_sync_map.sql`, plus `T011` shared area specs `000-operations` and `000-quick-fixes` (`tasks.md:39`). Not built: hub API/store wiring, CLI, WUI, and sync engine. | None | 4 (`spec_sync_schema_test.go`, `csi-spl.feature.md`, `000-operations/spec.md`, `000-quick-fixes/spec.md`) | None |
| `151-dedicated-bot-avatar` | Add multiple dedicated bots to a human DM and render deterministic blobatar avatars. | Built on master: migration `0228_dm_agents.sql` and `csi-spl-api/src/go/spool-hub-api/internal/store/dm_agents.go`. Not built: hub callers, HTTP routes, and web UI. | None | 1 (`csi-spl.feature.md`) | None |
| `172-work-chain-enforcement` | Forbid bare issues, lanes, and agents outside the `discussion -> issue -> lane -> agent` chain. | Built on master: `T11` (`0264_fleet_lanes_topic_issue_required.sql`, commit `9bae5ff35e`, DB refuses lanes without a topic or issue), `T12` check (`csi-spl-orc/src/bash/run/spl-lane-links-check.func.sh`), `T17`, `T18`, `T19`, and the refusal half of `T5` (`spec.md:264,270,271,276-278`). Remaining: `T1`..`T4`, `T5` `ASK_DISCUSSION`, `T6`..`T10`, `T12` seat half, `T13`..`T16`, `T20`. | None | 8 (`bug-round-38-plan.md`, `csi-spl.feature.md`, `refactor-round-94-plan.md`, `refactor-round-95-plan.md`, etc.) | `SPL-7896` (`onhold`) |
| `173-multi-project-lifecycle` | Run lanes, pre-push gates, and CI across multiple workspace-owned non-`csi-spl` repositories. | None | None | 2 (`csi-spl.feature.md`, `spec-173-build-plan.md`) | None |
| `174-activity-issues` | Add `activity` to `issues.kind` for recurring fleet role-seat duties. | None | None | 2 (`csi-spl.feature.md`, `187-scheduled-tasks-activities/spec.md`) | None |
| `175-alert-root-causes-99-9` | Deliver 99.9% monthly availability SLI guardrails and 30-day alert root-cause mitigations. | Built on master: landed fixes listed in `spec.md` sections 3.1 and 3.4, including `SPL-5686`, `SPL-5697`, and `SPL-5698`. Remaining: open follow-ups in section 3.3. | None | 3 (`prio_one_open_heads_test.go`, `csi-spl.feature.md`, `flow-counts-gate.mjs`) | `SPL-9749` (`wip`), `SPL-8111` (`onhold`), `SPL-7415` (`wip`) |
| `176-full-offline-ai-stack` | Provision local open-weight model servers for hybrid or full-offline AI execution. | Built on master: `FR-12` private hub on one box (`spec.md:434`, `guides/local-hub.md`, `local_hub_signin_test.go`) and P0 task `T0.1` replay harness `do_spl_local_replay` (commit `1a86b09c72`). Not built: model server, `local` vendor, GCP VM step, and egress-deny proof. | None | 4 (`csi-spl.feature.md`, `qto-docs.tsv`, `177-reporter-role/spec.md`, `spl-local-replay.func.sh`) | None |
| `214-workspace-copy` | Copy all data of one workspace into another workspace for an admin of both. | None | None | 1 (`114-workspace-doc-privacy-sharing/spec.md`) | `SPL-9014` (`wip`) |

---

## Built on `origin/master` (Excluded from Lists 1 and 2)

| Folder | Evidence on `origin/master` `d98a3c05a` |
|---|---|
| `170-day-tasks-reminder` | Migration `csi-spl-rdb/src/sql/postgres/spool-hub/0252_humans_day_tasks_reminder.sql`, WUI `csi-spl-wui/src/components/CalendarTodoView.vue`, `csi-spl-wui/src/utils/day-tasks.mjs`, `calTodoKind` in `calendar.vue` and `CalendarPhone.vue` (rows B0–B3 landed; row B5 is not built, was dropped on 2026-11-15, brought back by owner form `17cfc18a` on 2026-12-03, and is planned as `177-reporter-role` row `B11` at `177-reporter-role/spec.md:454,525`). |
| `171-workspace-own-repo` | Read-side ingest landed: `workspace_repos` and `software_projects` in hub store, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_repos.go`, `repo_sync.go`, and `csi-spl-orc/src/bash/run/workspace-repo-register.func.sh` (`do_workspace_repo_register`). |
