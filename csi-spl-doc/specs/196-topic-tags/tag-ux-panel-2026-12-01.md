# Spec 196: tag UX panel, before row T6 (the tag editor)

Version 1.2 (2026-12-03; adds the owner's answers below, SPL-7113; the v1.1
text from section 0 on is unchanged). Version 1.1 (2026-12-02; folds R7 c-660 W1, N1, N2, N4, N5, N6). Issue **SPL-7029**, epic **SPL-23**, spec
[196 topic tags](spec.md) v0.3.2. Discussion: t1 `ec5e6237` (#spool-hub-ui
"topic tags"). Analysis only: this page changes no code and no decision of
spec 196. It proposes; the owner decides (section 5).

## Owner answers (2026-12-02, HUM-10, t1 `ec5e6237`)

The owner answered the poll of section 5 (`bdbd5ee3`) and a second poll on
who may tag (`e659ae15`). Folded into [spec 196](spec.md) v0.4.0 (section
0.4, rows T3b, T6-T9). Where an answer differs from this page's
recommendation, the answer wins; the analysis below is kept as it was.

| # | Question (section 5) | Recommended here | Owner's answer (verbatim) | Msg | In spec 196 v0.4.0 |
|---|---|---|---|---|---|
| 1 | Manage tags for admins? | A: admin-only list | "Everyone should be able to manage tax, not only the admins." (read: tags) | `529cafff` | Every member renames, merges and deletes tags, within the topics they can read (D11); row T9 |
| 2 | Near-duplicates | A: suggest the existing tag, explicit "Create" | **A** — Suggest the existing tag first; "Create" is explicit | `1ca8f2d4` | Section 3.2, row T6 (the 2.3 matcher here) |
| 3 | "Edit tags" on the phone card menu (D10) | A: desktop only | **B** — Phone menu too | `1ca8f2d4` | Phone menu too (also poll `df5386bf` B, msg `d88df9f7`, 2026-11-26); row T6 |
| 4 | How a tag is written | A: icon + name, no `#` | **B** — #name, as the tag page shows now | `1ca8f2d4` | `#name` on chips, sidebar rows and the `/tag/` title; section 1.1's icon + slug proposal is dropped; row T6 |
| 5 | Tag search in the universal search | A: `tag:` operator | **A** — A tag: operator in /search | `1ca8f2d4` | Section 3.6, row T8 (section 3 here) |
| - | Who may add or remove a tag on a topic? (poll `e659ae15`) | - (fixed input here: author and admins, #1B) | **A** — Any member who can see the topic | `508bf438` | Supersedes `dece6b4a` #1B; rows T3b, T6, T7 |

What this changes in the text below, read with the answers: the fixed input
"author and admins set them (#1B, #6A)" of section 0, the "Spec 196 #1B ...
is fixed" line of 2.4 (option B still holds for the menu shape, now for
DM / lobby / archived only) and the empty-state text of 2.5 ("Open a topic you
started" becomes any topic the member can see) follow `e659ae15` A.

## 0. Ask and base

The owner (HUM-10, t1 `ec5e6237`, 2026-12-01, verbatim):

- f69ca5ea: "where the tags can be defined in the UI .."
- edfe7f91: "need a panel of experts how the implmentation should be made as
  user friendly as possible"
- 3e4ee916: "Just to be clear once a tag is set by a person , everyone can see
  and use it"
- 96b28f4b: "also he rename the topic tags label in the ui , it should be
  simply tags , because later one we will add them to the issues and the lanes
  etc." (the rename is a separate lane)
- e56e8fa1: "aka the same tags should be possible to be used for any project
  and the search by tags should behave the same way as the universal search
  works now"

Fixed inputs, not reopened here: one shared tag list per workspace, everyone
who can read a topic sees and uses its tags (spec 196 #2A, #3A, D2 private
channel rule); author and admins set them (#1B, #6A); lowercase slugs (#2A);
header plus desktop card menu (#3A, D10); AND filter (#4B); WUI only (#5A).

Measured on `origin/master` `69768085f4`. Paths: `wui/` = `csi-spl-wui/src/`,
`api/` = `csi-spl-api/src/go/spool-hub-api/internal/`.

What is live (checked, not assumed):

- Hub routes: `api/hub/topic_tags.go:36-40` (GET `/v1/view/topic-tags`, POST
  and DELETE `/v1/topics/{task_id}/tags`); refusal text
  `api/hub/topic_tags.go:203`.
- T5a sidebar: `wui/components/SidebarTopicTags.vue` (155 lines).
- T5b: landed as `00da8172cf` (`wui/pages/tag/[slug].vue`, card chips in
  `wui/components/MessageCard.vue:305-324`).
  `git diff --stat 00da8172cf d763ac95d -- csi-spl-wui` shows only two
  unrelated help pages, so the review head and master agree on the tag code.
- T6 not built: `ls wui/components/TopicTagsBar.vue` -> "No such file".

## 1. The panel: five seats

### 1.1 Interaction designer

- The tag page's `+ Filter tag` combobox is the one tag picker on master
  (`wui/pages/tag/[slug].vue:29-62`). T6 should reuse its shape (input,
  listbox, Arrow / Enter / Escape, `wui/pages/tag/[slug].vue:184-199`) so a
  member learns one picker.
- The priority chooser is the model for saving: a pick saves at once, a
  failure puts the old value back and says why in a `role="status"` line
  (`wui/components/TopicPriorityChooser.vue:39,111-129`). Tags should do the
  same; no Save button.
- Writing tags in the message (a `#billing` word in the Omnibox) collides:
  a one-word `#name` line is already a channel lookup, never a post
  (`wui/utils/search.mjs:198-213`). The composer is not a place to set tags.
- `#` itself is a channel sign in this UI (`#lobby`,
  `wui/utils/search.mjs:201-204`), yet the tag page writes tags as `#billing`
  (`wui/pages/tag/[slug].vue:17,61,123`). The sidebar uses a tag icon and the
  bare slug (`wui/components/SidebarTopicTags.vue:35-36`); cards do the same
  (`wui/components/MessageCard.vue:324`). One form everywhere: icon plus slug.

### 1.2 Mobile-first UX engineer (390 px)

- The topic header's row 2 is full on a phone: the priority bar left and the
  card-size control right, 44 px tall (`wui/components/TopicPane.vue:37-40`,
  `wui/assets/css/main.css:813-840`). The pause control was kept off row 2
  for that reason (`wui/components/TopicPane.vue:27-30`). Tags need their own
  row 3, not a slot on row 2.
- Row 2 hides with the bars while the reader scrolls on a phone, unless it
  holds the focus (`wui/assets/css/main.css:1037`). Row 3 should follow the
  same rule (one behaviour for the header).
- Card chips are about 18 px tall (`font-size: 0.75rem; line-height: 1.5`)
  with no phone rule (`wui/components/MessageCard.vue:1066-1081`), well under
  the 44 px tap target of spec 043, and they sit inside a card whose own tap
  opens the topic. On a phone a chip tap and a card tap compete.
- The sidebar toggle is 32 px on desktop, `var(--tap)` on a phone
  (`wui/components/SidebarTopicTags.vue:137-138,152-154`); the sub-tabs are
  `var(--tap)` on a phone (`wui/components/ChannelSidebar.vue:1349,1355`).
  Both fine.
- The tag input needs 16 px on a phone (iOS zoom, spec 196 3.4); spec 196
  already requires it.

### 1.3 Accessibility and keyboard expert

- The tag page's combobox has the ARIA parts (`role="combobox"`,
  `aria-expanded`, `aria-activedescendant`, listbox with options,
  `wui/pages/tag/[slug].vue:35-60`). T6 copies them.
- A save or removal must be heard: the priority chooser's sr-only
  `role="status"` note (`wui/components/TopicPriorityChooser.vue:39`) is the
  pattern ("Tag billing added", "Tag billing removed").
- Screen readers read `#billing` as "number sign billing" (or "hash
  billing"); the icon plus slug form of 1.1 avoids it, with the icon
  `aria-hidden` and the chip named "Tag billing".
- Card shortcuts are Shift + a letter on the selected card; taken today: H R
  E A O P B U C L N K X T M D (`wui/utils/msg-shortcuts.mjs:49-64`). Two
  more are taken outside that list: Shift + G is vim "last item" in every
  panel (`wui/utils/vim-nav.mjs:11,92`, spec 103), J moves in the issue menu
  (`wui/composables/useIssueKeys.ts:117`) and W closes a pane
  (`wui/utils/pane-close.ts:42`). No tag-like letter is free (G, T taken).
  Shift + Y is bound nowhere: `grep -rnE "key === 'Y'|'Y':|key: 'Y'|case 'Y'"`
  over `wui/` (`.ts`, `.mjs`, `.vue`) -> 0 lines, and no `shiftKey` handler
  matches a `y`. The panel proposes Shift + Y; T6 re-checks every keydown
  handler on its own base before it binds it.
- The editor gate must read all roles: `topicMenuLocks` asks `isModerator`,
  which reads `me.role` only (`wui/utils/topic-menu.mjs:22-25`), while
  `mayEditTopicTags` reads `me.role` and `me.roles`
  (`wui/utils/topic-tags.ts:194-202`). `locks.tags` must come from the
  latter, or a member whose second role is admin sees "Edit tags" disabled
  while the hub allows it.

### 1.4 Information-architecture expert

- The owner wants one vocabulary for topics now and issues, lanes and
  projects later (msgs 96b28f4b, e56e8fa1). Today there are two normalizers:
  topic tags keep Unicode (`api/store/topic_tags.go:48`, spec 196 2.3) while
  issue labels drop every non-ASCII letter (`[^a-z0-9]+` to `-`,
  `api/store/issues.go:131,465-471`): "café" is the tag `café` and the label
  `caf`. Issue labels also carry a colour and are created on their own
  (`api/hub/issues.go:1201-1215`), topic tags not. When issues take tags,
  they should link to the same tag rows with `NormalizeTopicTag`, not to
  `issue_labels`.
- The tag icon already means two other things in the card menu: Kind and
  Make it a task (`wui/utils/msg-menu.mjs:155-156`), and a release in Flow
  (`wui/utils/msg-shortcuts.mjs:420`). "Edit tags" is the one entry that is
  about tags; the other two should move to their own icon.
- A tag has no home of its own beyond its topics: spec 196 #3A makes a tag
  by typing it, and the last removal deletes it (spec 196 2.2 orphan
  pruning). That keeps the list clean of typos, but nobody can fix a
  near-duplicate already in use (`bug` and `bugs` on 30 topics each) without
  editing 30 topics.

### 1.5 Frontend performance engineer

- Initial JS: CI reads 153.2 KB gzip against the 155 KB ceiling, about
  1.8 KB of room (`csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json`,
  `ceilings.ci_initial_gzip_kb` and `basis.metrics.ci_initial_gzip_kb`).
- Tag writes already sit in the lazy client chunk: `spool-client.mjs` keeps
  stubs (`wui/utils/spool-client.mjs:119-121`), the code is in
  `wui/utils/spool-client-lazy.mjs:1230-1246`. T6 adds no write code to the
  entry.
- `MessageCard.vue` imports the tag store statically
  (`wui/components/MessageCard.vue:605`), and the store imports
  `utils/topic-tags.ts` (`wui/stores/topic-tags.ts:6`). I did not measure
  whether they land in the entry chunk. Anything T6 adds for the editor
  (fuzzy match, near-duplicate key) belongs in the lazy component or a module
  only it imports, never in `utils/topic-tags.ts`.
- Suggestions come from the tag list already in the store (`loadTags`,
  `wui/stores/topic-tags.ts:50-53`): no request per keystroke.
- The header rows reserve their box before the lazy control mounts
  (`wui/assets/css/main.css:821-832`, SPL-2807). Row 3 should do the same
  from data the topic read already carries (spec 196 2.4: tags on
  `topicBody`, 0 extra round trips), so the title does not jump.

## 2. Questions (a) to (g)

Each table: the options, the recommendation in bold, and whether it fits
T6 / T7 as written or changes spec 196.

### 2.1 (a) Where a member defines a new tag

| Option | What | For | Against |
|---|---|---|---|
| A | On a topic only (spec 196 #3A as built) | nothing new to learn; typos vanish with their last use | no way to fix a near-duplicate in use, no rename |
| **B** | **A, plus an admin-only "Manage tags" list (rename, merge into another tag, delete) in the workspace settings; no colour** | fixes `bug`/`bugs` in one step; the tag list stays shared (3e4ee916) | one more page; a new hub route (rename/merge is a transaction over `topic_tag_links`) |
| C | B plus colours and admin-made tags before any topic uses them | matches issue labels (colour) | more to build; tags with 0 topics are hidden by D2 / spec 196 2.4 anyway |

Recommendation **B**: T6 ships A unchanged; "Manage tags" is a new row after
T7. Changes spec 196 (adds a row; #3A said no tag admin was required):
**needs the owner** (question 1).

### 2.2 (b) Where a tag is set, and how many taps

| Option | Where | Phone taps | Desktop |
|---|---|---|---|
| **A** | **Open topic header, own row 3 (chips, `+ Add tag`) + desktop card menu "Edit tags" + Shift + Y on a selected card** | card -> `+ Add tag` -> pick = **3 taps** (new tag: 2 taps + type + Enter) | in the open topic: `+ Add tag` -> pick = **2 clicks**; from a card: right-click -> Edit tags -> pick = **3 clicks**; keyboard: j/k, Shift + Y, type, Enter = **0 clicks** |
| B | A + "Edit tags" in the phone card sheet (D10 option B) | long-press -> Edit tags -> pick = 3 taps, without leaving the list | as A |
| C | `#tag` words in the composer | 0 extra taps | collides with the `#channel` lookup (`wui/utils/search.mjs:198-213`); a typo posts a message |

Recommendation **A**. Row 3, not row 2, for the reason in 1.2. Fits T6 as
written (spec 196 3.2 puts `TopicTagsBar` under row 2); Shift + Y adds one
entry to `MSG_SHORTCUTS` and a T7 help line, no decision changes. D10 stays
the open spec 196 question: **owner** (question 3).

### 2.3 (c) Autocomplete and near-duplicates

Case, spaces and a leading `#` are already one slug
(`wui/utils/topic-tags.ts:83-92`, `api/store/topic_tags.go:48`). What is left:
accents (`cafe` / `café`), separators (`release-notes` / `release_notes` /
`releasenotes`), plurals (`bug` / `bugs`).

| Option | Behaviour | Against |
|---|---|---|
| A | Suggest by plain substring, as the tag page does today (`g.slug.includes(q)`, `wui/pages/tag/[slug].vue:180-183`) | `cafe` never finds `café`; near-duplicates are made silently |
| **B** | **Match like universal search: fold (lower case, accents off as `search.Fold`, `api/search/fold.go:17`), prefix while typing; suggestions = existing tags by use, at most 8, then a last row "Create tag x". When the new slug's near key (folded, `-_.` removed, a final `s`/`es` dropped) equals an existing tag's, the top row is that tag and Enter picks it; creating the new one takes the explicit "Create" row.** | a small client function; plural rule is English-only (other locales just get the fold) |
| C | B, and the hub refuses a near-duplicate (`409`) | blocks real distinct tags (`ops` / `op`); a hub change |

Recommendation **B**, client-only, inside T6. It changes no spec 196
decision; the poll asks it as question 2 to confirm the choice between a
suggestion and a refusal (C is a hub change). The JS fold must keep
`search.Fold`'s rule (`api/search/fold.go:10-16`: marks off for Latin and
Greek letters and for `ё` only, ligatures expanded); it needs no dependency
(`String.prototype.normalize` and `\p{M}`), and T6 adds a parity test that
runs the Go fold cases through the JS port. The tag
page's `+ Filter tag` should use the same matcher: a one-file follow-up to
`wui/pages/tag/[slug].vue:180-183` in the T6 lane (not in T6's file list
today, so the brief must add it). Pasting `a, b, c` adds three tags (`,` is
never part of a slug, spec 196 D3).

### 2.4 (d) Who may tag, and what the others see

Spec 196 #1B (author, `typed_by` author, admins) is fixed. Everyone else
still sees and uses every tag (3e4ee916): reads chips, opens `/tag/`, filters.

| Option | Non-editor sees | Against |
|---|---|---|
| A | Nothing of the editor anywhere | the card menu would change shape per viewer, against CLE-77891 (`wui/utils/topic-menu.mjs:1-14`) |
| **B** | **Header: the chips only, no `+ Add tag`, and no empty row when the topic has no tag. Card menu: "Edit tags" shown disabled with the reason (spec 196 3.2 `locks.tags`)** | none found |
| C | Header shows a disabled `+ Add tag` with a reason | a dead control on every topic for most members |

Recommendation **B**, as spec 196 3.2 already says. Fits T6. One fix inside
T6: `locks.tags` from `mayEditTopicTags`, not `isModerator` (1.3).

### 2.5 (e) A first-time user finding tags

| Option | What | Against |
|---|---|---|
| A | As built: the sidebar empty line "No topic has a tag yet." (`csi-spl-wui/i18n/locales/en.json:645`) and the sub-tab tooltip (`wui/components/ChannelSidebar.vue:331`) | says there are none, not how to add one |
| **B** | **The empty line tells how ("Open a topic you started and choose + Add tag"), with a link to the help section; `+ Add tag` always visible to an editor (never hover-only, spec 043 FR-006); the help page `message-levels-and-topics.md` gets a "Tags" section (T7)** | one changed key in 19 locales (GCT run) |
| C | B plus a one-time hint bubble on the first topic a member opens | per-user state, more bytes |

Recommendation **B**. Fits T6 (the key change, with `do_spl_lang_review_gct`)
and T7 (the help section; `grep -c tag` on
`wui/public/help-md/keyboard-shortcuts.md` -> 0 today). No decision changes.

### 2.6 (f) Keyboard and screen reader

| Option | What |
|---|---|
| A | Mouse first; Tab reaches the controls |
| **B** | **WAI-ARIA combobox copied from the tag page; Enter or `,` adds; Escape closes and returns focus to `+ Add tag`; Backspace in an empty input moves focus to the last chip, a second Backspace removes it; after a removal focus goes to the next chip, else the input; every chip remove button named "Remove tag x"; a sr-only `role="status"` line says each add / remove / refusal; Shift + Y on a selected card opens the editor** |
| C | B plus a tag palette on a global key (any page) |

Recommendation **B**. Fits T6 and T7 (keyboard help); no decision changes.

### 2.7 (g) Initial-JS budget

| Option | What | Cost |
|---|---|---|
| **A** | **`LazyTopicTagsBar` (like `LazyTopicPriorityChooser`, `wui/components/TopicPane.vue:38`); matcher and near key in the lazy chunk; only the shortcut row and the menu entry reach shared code** | expected tens of bytes in the entry (estimate, not measured) |
| B | Eager editor in the header | KBs into a 1.8 KB margin |
| C | Matcher in `utils/topic-tags.ts` | may ride the entry via the card's store import (1.5, unmeasured) |

Recommendation **A**. T6's done test adds: wf 10 `ci_initial_gzip_kb` read
on the T6 sha, compared with the trunk before it. Fits T6.

## 3. Tag search "the same way as the universal search"

How the universal search works now (read in the code):

- The Omnibox switches to search on `/search` or `/s`
  (`wui/utils/search.mjs:20,145-149`) and sends the raw line to
  `GET /v1/view/search?q=` (`wui/utils/spool-client.mjs:945-955`). The WUI
  never parses the grammar; the hub does (`api/search/grammar.go:472`).
- Words are ANDed (`conj`, `api/search/grammar.go:509`), `OR` between terms
  (`disj`, `:547`), `-` negates, quotes make a phrase, `op:value` filters.
- Each word is folded: lower case, accents off for Latin and Greek
  (`api/search/fold.go:10-17`), so `cafe` finds `café`.
- The last bare word is a prefix while typing (`asYouType`,
  `api/search/grammar.go:822-834`).
- The Omnibox offers operators and their closed values as you type
  (`wui/utils/search.mjs:38,53-77`); issue `label:` is free text, matched
  whole and case-blind (`api/search/match.go:232-238`).

Proposal (one recommendation): a `tag:` operator in the same grammar.

- `tag:billing` finds topics carrying the tag (later issues, lanes,
  projects: `Applies` grows, the operator stays). The value goes through
  `NormalizeTopicTag`, so `tag:#Billing` works.
- AND, OR and `-` come free: `tag:billing tag:q4` is the `/tag/billing,q4`
  set; `tag:billing OR tag:ops` and `-tag:wip` are new. Text and other
  operators combine (`tag:billing from:HUM-10 after:7d`).
- As-you-type: `tag:bil` would match by prefix while it is the last term.
  This is new grammar work: today `asYouType` makes only a bare text word a
  prefix (`last.Op == OpText`, `api/search/grammar.go:832`).
- The Omnibox offers the workspace's tags as `tag:` values (from the tag
  store, like `values` for closed operators).
- The `/tag/<a>,<b>` page stays the browse view; its picker uses the same
  fold + prefix matcher (2.3).

This is new hub and WUI work outside rows T1-T7: **needs the owner**
(question 5).

## 4. Changes to spec 196 that need the owner

1. Add a "Manage tags" row (admin-only rename, merge, delete; no colour) after
   T7 (2.1; spec 196 #3A said none was required).
2. Add a `tag:` operator to the universal search grammar and the Omnibox
   (section 3; spec 196 has no search row; #5A scope stays WUI).
3. Show a tag as icon + slug, never `#slug` (1.1, 1.3): changes the
   `/tag/` page title and chips of T5b (`#billing + #q4-plan`, spec 196 3.3).
4. D10 (phone card menu): still the one open spec 196 question.
5. One tag vocabulary across objects (1.4): when issues take tags they link
   to the workspace tag rows, not `issue_labels`. Not for v1; recorded so a
   later spec does not build a third list. No poll needed now.

6. Question 2 (near-duplicates) is a confirmation: the recommended A fits
   T6 and changes no decision; B would add a hub refusal.

Spec 196 text to amend in the T6 lane, no owner decision (form `115fd5b2`
#3A says cards show tag chips, not what a tap on one does):

- Phone card chips (1.2): at `max-width: 820px` the card chips are display
  only (the tap opens the topic, where the header chips are 44 px links).
  This changes spec 196 3.2 ("Clicking a chip ... navigates to
  `/tag/<slug>`") and T5b's live behaviour on phones (it lives in
  `wui/components/MessageCard.vue`, a T6 file). Desktop keeps the click. The
  T6 brief names it, and the T6 lane amends spec 196 3.2.

Inside T6 / T7 as written, no owner needed: row 3 in the header (2.2), Shift +
Y (2.2, 2.6), the fold matcher with its Go parity test and the paste split
(2.3, confirmed by question 2), the `locks.tags` source (2.4), the
empty-state text and help section (2.5), the keyboard and screen-reader rules
(2.6), the lazy split and budget reading (2.7).

## 5. Owner questions (one poll)

1. **Manage tags for admins?** A: yes, an admin-only list to rename, merge
   and delete tags (new row after T7, recommended). B: no, tags live on
   topics only.
2. **Near-duplicates (`bug` / `bugs`, `cafe` / `café`)?** A: suggest the
   existing tag first and make "Create" an explicit choice (recommended).
   B: the hub refuses them. C: nothing.
3. **"Edit tags" on the phone card menu (spec 196 D10)?** A: desktop menu
   only; phones tag in the open topic (recommended). B: phone menu too.
4. **How a tag is written?** A: tag icon + name, no `#` (`#` stays the
   channel sign, recommended). B: `#name` as the tag page shows now.
5. **Tag search in the universal search?** A: a `tag:` operator in
   `/search`, with AND / OR / `-`, accents ignored, prefix while typing
   (recommended). B: only the `/tag/` page and its picker.

<!-- version: 1.2 · updated: 2026-12-03 -->
