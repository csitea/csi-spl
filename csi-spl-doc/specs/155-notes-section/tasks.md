# Tasks: Notes section, the tail (spec 155 v1.8)

**Feature**: `csi-spl-doc/specs/155-notes-section`  |  **Spec**: ./spec.md  |  **Plan**: ./plan.md
**Epic**: SPL-5294  |  **Issue of this plan**: SPL-7819  |  **Priority**: 4 (the rows are queued behind bugs and refactoring, one or two at a time)

Version 0.1, 2026-12-12, by a-315 (agy). Measured on `origin/master`
`b8d5cf5166`. Rows B1-B12 of the spec are built (plan section 1); these rows
are what is left: M1-M3 and the spec's own text (plan sections 2 and 3). Paths:
`wui/` = `csi-spl-wui/src/`, `wui-tests/` = `csi-spl-wui/tests/`.

## Format: `[ID] [P?] Description (files)`

- **[P]** = may run beside another row (no common product file).
- Each row is one lane, at most one day, lands alone and green, and carries:
  **Files**, **Test** (RED on master, GREEN after, both outputs in the commit
  body, developer guide 2.12.1), **Docs** (its line, or `Docs: none (why)`),
  **After**, **Kind**. A new case takes the next free number of spec section 7
  (C42 on; C41 was dropped).
- Every WUI row runs the gate of its tree (repo CLAUDE.md): `pnpm run
  typecheck`, the unit tests, `BASE_URL=<generated bundle> pnpm run test:e2e`
  for what the browser draws, `./run -a do_check_pre_push_lint`,
  `./run -a do_check_dist_hygiene`; and `node src/node/help/sync-help.mjs` when
  the help page changes. No WUI row goes to mistral (developer guide 5.1).
- Each row's issue is filed by the dispatch holder under SPL-5294 with
  `Spec: csi-spl-doc/specs/155-notes-section` and `Epic: SPL-5294`.

## Phase 1: the doc page 🎯 first row, the smallest thing the owner can SEE

- [ ] T01 [P] "Add to note" on the doc page (spec 2.3 "the doc page"; plan M1)
  - **Does**: a signed-in reader on a repo doc (`/docs/<path>`) sees an "Add to
    note" button in the doc bar beside the path; it opens the same picker as
    every other object (`useAddToNote().open(link)`), the link is kind `doc`,
    ref the docs path, label the page's first heading (else the file name),
    workspace the page's. Not shown to a signed-out reader, on `/docs/api`, on a
    workspace doc, or while `notes_off`.
  - **Files**: `wui/utils/add-to-note.mjs` (new `docNoteLink(path, title,
    workspace)`), `wui/types/add-to-note.d.ts`, `wui/pages/docs.vue` (the button
    in `.docs-content__tools`, `data-test="docs-add-to-note"`),
    `wui-tests/unit/add-to-note.test.mjs`, `wui-tests/e2e/add-to-note.test.mjs`
    (1440 and 390 px).
  - **Test**: RED on master: `docNoteLink` is not exported
    (`grep -rn docNoteLink csi-spl-wui/src csi-spl-wui/tests` -> no hit) and the
    e2e finds no `[data-test=docs-add-to-note]` on a repo doc. GREEN: the unit
    row builds `{kind: 'doc', workspace_id, ref: <path>, label}` and refuses an
    empty path or no workspace (twin: a path with a space is kept as is, as
    `docsRoute` does); the e2e picks a note and finds the link of kind `doc` on
    it, its anchor opening `/docs/<path>`; twin: signed-out, `/docs/api` and
    notes-off show no button. Case C42.
  - **Docs**: `csi-spl-doc/doc/help/notes.md` one line + its synced copy
    `wui/public/help-md/notes.md` (`node src/node/help/sync-help.mjs`); spec 155
    2.3 and section 8: the doc page's item built (strike it from B8's "Not
    built"). No new key if the existing `issues_menu.add_to_note` text is
    reused; a new key means all 19 locales and an agy review, and the row says
    so in its commit.
  - **After**: nothing. **Kind**: simple_coding.

## Phase 2: a link's label

- [ ] T02 Edit a link's label in the open note (spec 2.3 "the person may edit
  it"; B7 "not built"; plan M2)
  - **Does**: each link in the open note's list has a pencil; it turns the label
    into a one-line input (<= 200 characters); Enter or blur saves through the
    hub's existing `PATCH /v1/me/realm/notes/{id}/links/{link_id}`, Esc cancels,
    an empty label shows the short ref again; a failed save puts the old label
    back and shows "Not saved, retry". A link into a workspace the person left
    (D4) has no pencil: its label is masked anyway.
  - **Files**: `wui/stores/notes.ts` (`updateLink` on the real and the mock
    wire), `wui/types/note-links.d.ts`, `wui/components/NoteLinks.vue`,
    `csi-spl-wui/i18n/locales/*.json` (19 files; keys proposed `notes.link_edit`,
    `notes.link_label`, `notes.link_edit_failed`), `wui-tests/e2e/notes-open.test.mjs`
    (1440 and 390 px), `wui-tests/unit/note-links.test.mjs` if a pure helper
    appears.
  - **Test**: RED on master: `grep -n 'updateLink' csi-spl-wui/src/stores/notes.ts`
    -> no hit; the e2e finds no `[data-test=note-link-edit]` and cannot rename.
    GREEN: rename a link, reload, the new label stays; Esc keeps the old;
    a failing PATCH (the mock refuses) restores it with the message; twin: the
    remove button still works and a left-workspace link has no pencil.
    `i18n-parity.test.mjs`, `i18n-untranslated.test.mjs` and
    `i18n-no-raw-text.test.mjs` stay green; `ci_initial_gzip_kb` re-measured
    (the keys are in `en.json`, so the first screen may grow; B5's budget note
    in spec section 8 is the precedent). Case C43.
  - **Docs**: `notes.md` + synced copy, one line; spec 155 2.3 and B7 "built";
    the locale files go to an agy seat for the language review as the last step
    (spec 2.7), a reviewer lane the holder places.
  - **If it runs over a day**: split it as T02a (the store's `updateLink`, both
    wires, a node test on the mock; invisible) and T02b (the control, the keys,
    the e2e).
  - **After**: nothing. **Kind**: simple_coding (WUI).

## Phase 3: one key

- [ ] T03 [P] Shift+N on the Issues list (spec B8 "Not built"; plan M3)
  - **Does**: with the row menu's keys on, Shift+N on a focused issue row (the
    key of the item the menu already shows) opens the note picker for that
    issue, as Shift+N does on a message.
  - **Files**: `wui/utils/msg-shortcuts.mjs` (`ISSUE_SHORTCUTS` gets `N`, item
    `add-to-note`), `wui/composables/useIssueCtxMenu.ts` (the item is added by
    `IssueRowMenu.vue` through `withNoteItem`, not by `menuItemsFor`, so the
    key must be resolved where the item exists), `wui/components/IssueRowMenu.vue`
    (the hint), `wui/components/MsgShortcutsHelp.vue` if the help lists issue
    keys, `wui-tests/unit/msg-shortcuts.test.mjs`, a case in
    `wui-tests/e2e/add-to-note.test.mjs`.
  - **Test**: RED on master: the count of `key: 'N'` in `ISSUE_SHORTCUTS` is 0
    and the unit assertion `issueShortcutItem('N', ids)` is `null`. GREEN: it
    gives `add-to-note` when notes are on, `null` when `notes_off` (twin);
    the e2e presses Shift+N on a row and sees the picker for that issue. Case
    C44.
  - **Docs**: `csi-spl-doc/doc/help/keyboard-shortcuts.md` and its synced copy
    (the Issues list's keys), spec 155 B8 "built". No new key if the menu's
    label is reused.
  - **After**: nothing. **Kind**: simple_coding (WUI).

## Phase 4: the spec tells the truth

- [ ] T04 Spec 155 v1.9: state what master is (plan section 3)
  - **Does**: one docs commit, no decision changed: 1.1 and the header's
    "Nothing in it is built" (wrapped over two lines) replaced by what is built (a short pointer to the
    rows of section 8); 1.2 marked as the build-time measurement with its date;
    section 7's "planned" and "master today" column marked as history, C42-C44
    added with their rows; B1-B6 get their "Implemented" line; section 9's
    "waits for the re-check" replaced by `seat-agy.md`'s SIGN; row 16's
    `ISSUE_SHORTCUTS` list corrected; the version header gets one line.
    If T03 was marked won't-do (plan question 1), B8's "Not built" says "won't
    do, owner" with the answer's message id.
  - **Files**: `csi-spl-doc/specs/155-notes-section/spec.md` only.
  - **Test**: no code; the red control is a grep: before,
    `grep -c 'Nothing of the feature is built' spec.md` -> 1 and
    `grep -c 'Every case is \*\*planned\*\*' spec.md` -> 1; after, both -> 0.
    `cd csi-spl-iac && ./run -a do_check_dist_hygiene` is green.
  - **Docs**: itself. `Docs: none` is not needed.
  - **After**: T01-T03 landed or marked won't-do, and no other row on
    `spec.md` in flight. **Kind**: specs_and_docs.

## Dependencies and parallelism

- T01, T02 and T03 each stand alone; T04 comes last.
- Pairs that may run side by side: T01 + T03 (no common product file). T02 may
  join them; the three share only the one-line help and spec edits, which a
  rebase settles.
- Never two lanes on `spec.md` at once.

## Implementation strategy

MVP = T01 (the doc page button): the owner sees it. Then T02 (a link label the
person can fix), T03 only if cheap, and T04 to close the spec. When T04 lands
the holder closes SPL-5294 and gives it a real description (a hub edit).

## Coverage note (what each spec gap maps to)

| gap | row | spec place |
|---|---|---|
| M1 the doc page's item | T01 | 2.3 (the list of objects), B8 "Not built" |
| M2 a link's label edit | T02 | 2.3 ("the person may edit it"), B7 "Not built" |
| M3 Shift+N on the Issues list | T03 | B8 "Not built" |
| stale state of the spec | T04 | plan section 3 |
| nothing else of spec 155 v1.8 is unbuilt | - | plan section 1 (checked by `ls` and `grep`; the cases' tests were not re-run) |
