# Superseded and Unbuilt Specs List (`SPL-10010`)

Measured on `origin/master` `d98a3c05a` (2026-12-30). Open issues were read from `prd` (`t1`) via `do_spl_issue_list` (40 open epics, 448 open issues).

## Scope Checked

1. All **18** `spec only` rows in `csi-spl-doc/doc/md/csi-spl.feature.md` (covering **19** spec folders, as row `206` names both `171-workspace-own-repo` and `173-multi-project-lifecycle`).
2. All spec folders on `origin/master:csi-spl-doc/specs/` not named in `csi-spl.feature.md`: **1** folder (`214-workspace-copy`). Total on `origin/master`: 214 folders (213 named in `csi-spl.feature.md`, including the 38 folders in Section 8 `177..215` added on 2026-12-29).

Of the **20** candidate folders checked against `origin/master`:
- **2** are built (listed in the Built / Excluded note below).
- **0** unbuilt whole specs are replaced by a sentence in a newer spec (**List 1: 0**).
- **18** unbuilt specs have no replacement sentence in any newer spec (**List 2: 18**).

---

## List 1: Not Built, Replaced by a Newer Spec (0)

*None.* No unbuilt whole spec among the 18 unbuilt candidates has a sentence in a newer spec stating that the newer spec replaces it.

*(Sub-item note: `170-day-tasks-reminder` is built on `origin/master` for rows B0–B3 and is therefore excluded from List 1 and List 2; however, its dropped row `B5` — the morning pop-up card — was explicitly replaced by `177-reporter-role`: `csi-spl-doc/specs/170-day-tasks-reminder/spec.md:225-226` `"the Reporter's daily note (spec 177) replaces the morning card"` and `csi-spl-doc/specs/177-reporter-role/spec.md:454`.)*

---

## List 2: Not Built, Nothing Replaces It (18)

| Folder | What it was to do | Newer spec (`file:line`) | External `git grep` links (`origin/master`) | Open issues naming it (`prd` `t1`) |
|---|---|---|---|---|
| `034-spool-topic-gist` | Download a topic's transcript or summary gist as a file. | None | 3 (`csi-spl.feature.md`, `082-clean-list-rows/spec.md`, `specs/README.md`) | `SPL-52` (epic, `wip`), `SPL-9933` (`onhold`), `SPL-9145` (`onhold`); `re-incarnate` refs in `SPL-9776`, `SPL-9782`–`SPL-9786` (`todo`) |
| `084-compact-row-spacing` | Add a Comfortable vs Compact vertical row-padding toggle in Appearance settings. | None | 2 (`csi-spl.feature.md`, `109-desktop-ui-refactor/spec.md`) | None |
| `094-hub-multi-instance` | Run `N >= 2` active-active hub instances sharing a full frame bus. | None | 4 (`bug-round-43-plan.md`, `csi-spl.feature.md`, `system-guide.md`, `096-manual-status/spec.md`) | `SPL-9861` (`todo`) |
| `095-web-push` | Send VAPID encrypted Web Push notifications when no Spool browser tab is open. | None | 5 (`csi-spl.feature.md`, `096-manual-status/spec.md`, `097-calendar-full-editing/spec.md`, `107-hours-tracking/spec.md`, `107-hours-tracking/tasks.md`) | None |
| `105-wildcard-tenant-hosts` | Serve all workspace hosts behind one Google Certificate Manager wildcard TLS certificate. | None | 3 (`csi-spl.feature.md`, `system-guide.md`, `203-workspace-full-delete/spec.md`) | None |
| `122-capacity-scale-out` | Collect `box_capacity` utilization and auto-provision new cloud agent boxes above 80% load. | None | 8 (`csi-spl.feature.md`, `121`, `123`, `127`, `140`, `181`, etc.) | None |
| `129-private-git-specs` | Let customer workspaces keep private `specs/` repos with a public-repo crossing gate. | None | 2 (`csi-spl.feature.md`, `137-qto-only-doc-editor/spec.md`) | None |
| `139-sa-least-privilege` | Replace `roles/owner` on per-env GCP service accounts with narrow least-privilege IAM roles. | None | 2 (`csi-spl.feature.md`, `brief-dispatcher.tpl.md`) | None |
| `141-invite-display-name` | Let admins lock a pseudonym on an invite so IdP name and avatar are suppressed on first sign-in. | None | 3 (`csi-spl.feature.md`, `137-qto-only-doc-editor/spec.md`, `154-contacts-section/spec.md`) | None |
| `144-dedicated-agents` | Bind an agent exclusively to one private channel or discussion topic (`DedicatedStore` only, no HTTP/WUI). | None | 5 (`csi-spl.feature.md`, `145`, `147`, `151`, `210`) | None |
| `145-issue-spec-qto-sync` | Synchronize checklists and attributes bidirectionally across issues, git specs, and Qto docs (schema only). | None | 4 (`spec_sync_schema_test.go`, `csi-spl.feature.md`, `000-operations/spec.md`, `000-quick-fixes/spec.md`) | None |
| `151-dedicated-bot-avatar` | Add multiple dedicated bots to a human DM and render deterministic blobatar avatars (store only). | None | 1 (`csi-spl.feature.md`) | None |
| `172-work-chain-enforcement` | Forbid bare issues, lanes, and agents outside the `discussion -> issue -> lane -> agent` chain. | None | 8 (`bug-round-38-plan.md`, `csi-spl.feature.md`, `refactor-round-94-plan.md`, `refactor-round-95-plan.md`, etc.) | `SPL-7896` (`onhold`) |
| `173-multi-project-lifecycle` | Run lanes, pre-push gates, and CI across multiple workspace-owned non-`csi-spl` repositories. | None | 2 (`csi-spl.feature.md`, `spec-173-build-plan.md`) | None |
| `174-activity-issues` | Add `activity` to `issues.kind` for recurring fleet role-seat duties. | None | 2 (`csi-spl.feature.md`, `187-scheduled-tasks-activities/spec.md`) | None |
| `175-alert-root-causes-99-9` | Deliver 99.9% monthly availability SLI guardrails and 30-day alert root-cause mitigations. | None | 3 (`prio_one_open_heads_test.go`, `csi-spl.feature.md`, `flow-counts-gate.mjs`) | `SPL-9749` (`wip`), `SPL-8111` (`onhold`), `SPL-7415` (`wip`) |
| `176-full-offline-ai-stack` | Provision local open-weight model servers for hybrid or full-offline AI execution. | None | 4 (`csi-spl.feature.md`, `qto-docs.tsv`, `177-reporter-role/spec.md`, `spl-local-replay.func.sh`) | None |
| `214-workspace-copy` | Copy all data of one workspace into another workspace for an admin of both. | None | 1 (`114-workspace-doc-privacy-sharing/spec.md`) | `SPL-9014` (`wip`) |

---

## Built on `origin/master` (Excluded from Lists 1 and 2)

| Folder | Evidence on `origin/master` `d98a3c05a` |
|---|---|
| `170-day-tasks-reminder` | Migration `csi-spl-rdb/src/sql/postgres/spool-hub/0252_humans_day_tasks_reminder.sql`, WUI `csi-spl-wui/src/components/CalendarTodoView.vue`, `csi-spl-wui/src/utils/day-tasks.mjs`, `calTodoKind` in `calendar.vue`, `CalendarMainView.vue`, and `CalendarPhone.vue` (rows B0–B3 landed; dropped row B5 replaced by `177-reporter-role` at `177-reporter-role/spec.md:454`). |
| `171-workspace-own-repo` | Read-side ingest landed: `workspace_repos` and `software_projects` in hub store, `csi-spl-api/src/go/spool-hub-api/internal/hub/operator_repos.go`, `repo_sync.go`, and `csi-spl-orc/src/bash/run/workspace-repo-register.func.sh` (`do_workspace_repo_register`). |
