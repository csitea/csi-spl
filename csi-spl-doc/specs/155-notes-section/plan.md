# Plan 155: finish the Notes section in small rows that each land

Version **0.1** (2026-12-12, by a-315 (agy), draft for the cross-vendor review).
Spec: [spec.md](spec.md) v1.8. Tasks: [tasks.md](tasks.md). Epic SPL-5294, this
plan's issue SPL-7819. Priority 4 (owner HUM-10, csitea `50e26cfe`, msg
`b11a7c84`: "put on the pipeline to be done, with lower priority"). Docs only:
this plan writes no product code and changes no decision of the spec.

Every number below carries the command that gave it. All were run on
`origin/master` `b8d5cf5166` (2026-12-12). What I could not read is said in
section 0.

## 0. Sources, and what I did not read

- **Read by me**: `spec.md` v1.8 and `seat-agy.md` in full; the tree and
  `git log` of `origin/master`; the dispatch briefs of the earlier notes lanes
  (`/var/spool-hub/dispatch/briefs/c002-s155-*.md` and the like, only for their
  scope).
- **Not read by me (unverified)**: the hub. My seat has no hub mode
  (`spool issue get --as a-315 --ref SPL-5294` -> "issues need hub mode
  ($SPOOL_HUB_URL is not set)") and no desk (`do_spl_issue_list` -> "no desk
  for a-315 on sat in t1"); I did not run `do_spl_desk_up`. c-001@sat read the
  hub for me (spool note `2ed1bfca`, 2026-12-12 16:4xZ), and I repeat it as
  **relayed, unchecked by me**: epic SPL-5294 is `todo`, prio 4, its
  description is the one line "Spec: csi-spl-doc/specs/155-notes-section", its
  only child issue is SPL-7819 (this lane), and topic `3131b764` holds no owner
  ask on Notes content. Not read by anyone: the archived earlier discussion of
  SPL-5294 and csitea topic `50e26cfe` beyond msg `b11a7c84`. So this plan
  treats spec 155 v1.8 as the whole of the owner's asks; a later ask I did not
  see would add a row, not change one.

## 1. What exists on master

`git log origin/master --oneline --grep 'SPL-5294'` -> 2 commits (`4b59bf0840`
B11, `4d8e48f988` B12). The other rows of the spec rode their own issues
(SPL-3636, 4219, 4330, 4331, 4578, 4579, 4615, 4651, 4652, 4701, 4893, 4897,
5255, 5708, 5717, 5725, 5727, 5769, 6063, 6153, 6175, 6542, named in the
subjects of `git log origin/master -- csi-spl-wui/src/pages/notes.vue` and the
spec), so the epic itself shows one child. The build, row by row:

| spec row | what | measured on master |
|---|---|---|
| B1 | hub admits `notes` in the rail order | `rdb/0224_human_rail_order_notes.sql`; `grep -n 'var RailTabs' csi-spl-api/src/go/spool-hub-api/internal/auth/handler.go` -> line 1041, 15 ids, `"notes"` among them |
| B2 | the three realm tables | `rdb/0225_personal_notes.sql`; `0254_note_priority.sql`; `0288_note_agent_ask.sql` |
| B3, B4 | store and routes, kill switch | `store/personal_notes.go`, `personal_notes_memory.go`; `hub/realm_notes.go`; `SPOOL_HUB_NOTES_ENABLED` and `SPOOL_HUB_NOTES_AGENT_ADD_ENABLED` are `"true"` in `csi-spl-cnf/csi-spl/all.env.yaml` (lines 635, 638); `grep -c SPOOL_HUB_NOTES` on the dev and on the prd `030-cloud-run-hub.vars.tfvars` -> 1 line each |
| B5 | rail entry, `/notes`, store, keys, help | `csi-spl-wui/src/pages/notes.vue`, `src/stores/notes.ts`, `csi-spl-doc/doc/help/notes.md` and its synced copy `csi-spl-wui/src/public/help-md/notes.md`; `NOTES_RAIL_ON: boolean = true` (`src/utils/rail-order.ts:29`) |
| B6 | the open note | `NoteDetail.vue`, `NoteChecklist.vue`, `NoteBodyEditor.vue`, `NotePriorityChooser.vue`, `utils/note-order.mjs`, `utils/note-wiki.mjs` |
| B7 | links: parse, render, open | `utils/note-links.mjs`, `NoteLinks.vue`; **not built inside it**: editing a link's label (M2 below) |
| B8 | Add to note everywhere | `AddToNotePicker.vue`, `composables/useAddToNote.ts`, `utils/add-to-note.mjs`; the item is in the message menu (Shift+N), the issue row menu and detail actions, `SidebarRowMenu.vue` (channel and topic rows) and the calendar entry dialog; **not built inside it**: the doc page's item and Shift+N on the Issues list (M1, M3) |
| B9 | `/note` and the palette | `omniboxMode` in `utils/search.mjs`; the palette's `notes` group |
| B10 | Settings -> Notes | `components/settings/notes.vue`, `utils/notes-data.mjs` |
| B11, B12 | an agent adds a note on a person's ask | `rdb/0288_note_agent_ask.sql`; `hub/notes_agent.go`; `spool note` is listed by `spool --help`; MCP `spool_note_add` (`internal/mcp/mcp.go`) |
| later asks | priority, one-line rows, editor, Archive section, menu, Delete key, phone drag, focus, the issue dialog's "My notes" | spec 2.9, 2.10, 2.12; e2e files under `csi-spl-wui/tests/e2e/`: `notes-menu`, `notes-delete-key`, `notes-phone-long-press-drag`, `notes-open-focus-new`, `notes-escape-list-focus`, `issue-my-notes`, `archive-notes`, `settings-notes`, `add-to-note`, `notes-rail-on`, `notes-link-click`, `notes-link-left`, `notes-design` (all listed by `ls`) |

The planned cases have tests: `hub/realm_notes_test.go` has
`TestNotesOtherPersonIs404`, `TestNotesRealmRefusals`,
`TestNotesLabelAfterLeave`, `TestNotesLimits`, `TestNotesExportErase`,
`TestNotesKillSwitch` and `TestNotesLogHoldsIDsOnly` (the C10-C16 set), and
`hub/notes_agent_test.go` carries the C35-C39 set. I did not run any of them:
this plan reads the tree, it does not re-prove it.

## 2. What is missing (measured)

Only three things of the spec's own text are unbuilt; the spec says so itself
in section 8 (B7 and B8, "Not built").

| id | the gap | proof it is missing today |
|---|---|---|
| M1 | **"Add to note" on the doc page** (spec 2.3 lists "the doc page"; B8 had no file for it) | `grep -in note csi-spl-wui/src/pages/docs.vue` -> 4 lines, all `savedNote` (the repo-edit "saved" line), none the feature; `grep -rn docNoteLink csi-spl-wui/src csi-spl-wui/tests` -> no hit: `utils/add-to-note.mjs` exports builders for msg, issue, event and channel only |
| M2 | **editing a link's label** (spec 2.3: "the person may edit it"; B7: "not built") | `NoteLinks.vue` has a remove button and no edit control; `grep -n 'updateLink\|patchLink' csi-spl-wui/src/stores/notes.ts` -> no hit, while the hub serves `PATCH /v1/me/realm/notes/{id}/links/{link_id}` (`hub/openapi.json`, "The link's label or position") |
| M3 | **Shift+N on the Issues list** (spec B8 "Not built") | the issue row menu already offers the item (`IssueRowMenu.vue` calls `withNoteItem`), but `ISSUE_SHORTCUTS` in `utils/msg-shortcuts.mjs` has no `N` (a `key: 'N'` count over that array -> 0) |

Not gaps, decided: the palette's section row and the Settings section stay
when the hub answers `notes_off` (spec section 8, SPL-4615); no WUI marker for
an agent-made note (OQ-4); the spec's "Out" list (sharing, colours, labels,
images, reminders, hub search, offline) stays out.

## 3. What the spec says that is no longer true

None of this changes a decision; each is a statement of state that master has
overtaken. Row T04 corrects them.

1. Section 1.1 "Nothing of the feature is built" and the header's "Nothing in
   it is built": false; section 1 of this plan lists what is built.
2. Section 1.2 and the section 7 sentence "\"Master today\" is `2daeaf1fa`":
   the table is the build-time measurement and its line numbers have moved:
   row 3 says `RailTabs` is 13 ids at `handler.go:1003` and that adding `notes`
   makes 14; master has 15 ids (`notes` and `expenses` both) at line 1041.
3. Section 7 "Every case is **planned**" and its "master today" column:
   C1-C40 are built (C41 was dropped, section 3.1 OQ-4); the column is history.
4. Section 8: rows B1-B6 carry no "Implemented" line, B7-B12 do.
5. The header ("it waits for that seat's re-check") and section 9 ("v1.1:
   waits for the same seat's re-check"): `seat-agy.md` ends "**SIGN**:
   `a-089` (agy cross-vendor reviewer seat) signs **spec 155 v1.1**
   (`12443cd0d`)".
6. Section 1.2 row 16 lists `ISSUE_SHORTCUTS` as "R E A O P L K M D"; today it
   is R E A O P C K M D (`sed -n '/ISSUE_SHORTCUTS/,/^\]/p'
   csi-spl-wui/src/utils/msg-shortcuts.mjs`).

## 4. What stays as it is

The owner's present Notes, built and tested, are not touched by any row:
pinned notes first; priority 1..5 with the drag-takes-priority rule (2.9, D8);
the one-line row with the `P<n>` chip and the 44 px floor; the editor (View,
Wiki code, Bold, Underline, lists); the checklist; the compact links list; the
note menu (Archive, Turn into a discussion, Delete) with its Undo snackbar; the
Delete key and the checked rows; the phone's held-press drag; the focus on the
+ on entering and on the row after Esc; the Archive section's Notes part; the
issue dialog's "My notes"; `/note` and the palette group; Settings -> Notes
export and erase; the agent's create-only `note_add`. The rows below add one
control to the doc page, one to a link, and one key.

## 5. The rows

Full detail (files, the test RED on master then GREEN, the docs line, the
kind) is in [tasks.md](tasks.md). In order:

| row | does | size | depends on | kind |
|---|---|---|---|---|
| T01 | the doc page gets "Add to note" (the first thing the owner can see) | <= 1 day | - | simple_coding (WUI, never mistral) |
| T02 | a link's label can be edited in the open note | <= 1 day; if it runs over, split: store and wire first, the control after | - | simple_coding (WUI) |
| T03 | the Issues list's row menu answers Shift+N | <= half a day | - | simple_coding (WUI) |
| T04 | spec 155 says what is true (section 3 above), v1.9, and its header names the last row built | <= half a day | T01-T03 landed or won't-do, none in flight | specs_and_docs |

Priority: the epic is prio 4; the holder queues one or two rows at a time
behind bugs and refactoring. T01 and T03 touch no common product file and may
run side by side; T02 shares only the one-line spec and help edit with them (a
rebase, not a conflict). Never two rows on `spec.md` at once, which is why T04
goes last or alone.

When T01-T03 are landed (or marked won't-do by T04) the epic has nothing left
to build: the holder closes SPL-5294 and gives it a real description (it is
one line today; that is a hub edit, not a repo row).

## 6. Open questions (work starts without an answer)

1. **Are M1-M3 still wanted, or is Notes done?** Each is a promise the spec
   made and did not keep, not a new owner ask. Recommendation: build T01 and
   T02 (the owner asked to "quickly link anything"; a doc is a thing, and a
   label the person cannot edit is a dead end); build T03 only if it costs
   under half a day, else T04 marks it won't-do. Until answered: start T01.
2. **Where does the doc item sit, and what does it link?** Recommendation: a
   button in the doc bar beside the path (`.docs-content__tools` in
   `pages/docs.vue`), for a signed-in reader on a repo doc only (the API page
   and a workspace doc get no item until `docsRoute` is shown to address
   them), linking kind `doc`, ref the docs path, label the page's first
   heading. Until answered: that.
3. **How is a label edited?** Recommendation: a pencil beside each link's
   label turns it into a one-line input; Enter or blur saves, Esc cancels, an
   empty label falls back to the short ref the list already draws. The row
   adds a few keys (`notes.link_edit`, `notes.link_label`,
   `notes.link_edit_failed`: names are a proposal) to all 19 locales, which an
   agy seat reviews last (spec 2.7). Until answered: that.

## 7. Review and landing

- **Cross-vendor review**: this plan is written by an agy seat, so a claude or
  grok seat reviews it (the holder places it). The reviewer re-runs the
  commands of sections 1-3 and reports defects; the plan lands after the fold.
- **Landing**: docs only, on the holder's GO and c-001@sat's SLOT, as
  `docs(doc, SPL-7819): ...` with its release note and a `Closes: SPL-7819`
  trailer (a `docs` subject alone does not close the lane's issue). The holder
  files each row of tasks.md as an issue under SPL-5294 when it places it,
  with its `Spec:` and `Epic:` lines.
- **WUI rows**: never on mistral (developer guide 5.1). The first-screen budget
  is not expected to be at risk: spec section 8 says `pages/notes.vue` is its
  own route chunk and `pages/docs.vue` is a page too (unchecked here); each
  WUI row runs the budget tests with its e2e, and T02 adds keys, so it
  re-measures `ci_initial_gzip_kb` as B5 did.
