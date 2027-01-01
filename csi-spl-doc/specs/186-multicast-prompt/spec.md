# Spec 186: Multicast Prompt

Status: **Draft v0.6, the owner's select-then-Multicast flow** (2026-11-24). v0.1
`83295f6d1`; v0.2
`b53947cee` folded the spec review's W1-W6 and N1; v0.3 (`a86daa6c5`) folds
the owner's answers to form `e864b1cb` (Q1-Q5, Q7-Q11, msg `dcf298b8`) and
the Q6 chat answer (msg `1b95d0ec`), and drops every part only an unchosen
answer needed; v0.4 (`cbbc11996`) folds the v0.3 delta review (c-240, msg
`9598398d`: W1-W5, N1-N6) and put R2 (the cap) and R3 (the phone entry) to
the owner as form `a07226d8` (t1 `032d8010`); v0.5 folds the owner's answers
(msg `ee9b2558`: R2 **QTA**, R3 **ATT**), drops the target cap with every
part only it needed (`hub.multicast.max_targets`, `multicast_too_many`,
`multicast_max`), and folds the v0.4 review's notes (c-240, msg
`d12953b2`: N1 the R2/R3-dependent spots, N2 the box-lock filter's row
type, 7.1.2). v0.6 folds the owner's 2026-11-24 redesign (msgs
`5fdfff6c`, `656b2576`, `4b3833e7`, and the addendum `ae2caeb2`): the
targets are no longer picked from the composer. Step 1 is a **select
phase**: topics are ticked in a topic list the way issues are ticked, also
by criteria and by title pattern; step 2 is a **Multicast** button in the
selection bar, beside the other bulk actions as Archive is on issues, that
opens the prompt for the selected topics. Every composer entry is dropped
(R3 ATT, the desktop button beside Attach, the phone long press); the
select phase is one shared component whose second user is spec 153's
priority action (section 8.3). Versions: section 10. Open questions for
the holder: section 11.
v0.1-v0.5: lane `c-098`. v0.6: lane `c-038` (`claude`, backup for
`specs_and_docs`: agy on its usage limit), placement
`c002-s186-v06-select-multicast`.
Epic: **SPL-2403**. Issues: **SPL-6058** (v0.1-v0.5), **SPL-6360** (v0.6).
Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:032d8010-f150-4125-b1c2-70e503b1a450` (`t1`).
Builds on: [005 spool WUI](../005-spool-wui/spec.md) (the composer),
[185 forward a message card](../185-message-forward/spec.md) (one card into
another topic over the same `send` frame; section 8.1 says where multicast
differs), [045 move by drag](../045-spool-move-by-drag/spec.md) (the topic
picker) and [182 topic loop prompt](../182-topic-loop-prompt/spec.md) (the
multicast loop, 4.8).

Line references were measured on `origin/master` `adcd75dbb` (v0.1) and
re-checked on `4c4e97f75` (v0.3): since `adcd75dbb` the only change in the
files cited here is `csi-spl-wui/src/public/help-md/how-to-post.md`. The
references v0.4 adds (the box lock, the phone dock, the rdb head) were read
on `7df5cecfc`; the ones v0.5 adds (the quota, the Attach button, the
phone e2e tests that tap it, `keepTopics`, `TopicRow.Parties`) on
`2500f49fc`; the ones v0.6 adds (the issues list's multi-select, the
event log's bulk bar, the topic card and its menu, the topic lists, the
socket's frame switch) on `387370a79`.

## 0. The owner's words (HUM-10, t1 topic 032d8010)

Msg `f7782824`, verbatim: "multicast prompt feature - I would like to be able
to write a single prompt to multiple topics from multiple channels within a
workspace"

Msg `1b95d0ec` (answer to Q6, "How many topics at most per multicast?"),
verbatim: "well I should be able to specify regexes for the topics titles
and * should be multicast to all" (as the dispatch holder relayed the hub
row, c-002 msg `1ab08343`; the topic is not readable from this box)

Msg `ee9b2558` (20:51:09Z, form `a07226d8`), as the dispatch holder
c-003@sat relayed it (msg `37cdfda8`): "Answer 1: ATT — Inside the Attach
sheet; the dock row stays Back | Attach | Send" and "Answer 2: QTA — No cap:
only the existing per-sender quota counts each copy".

Owner, HUM-10, t1 `032d8010`, 2026-11-24, verbatim (these override every
entry point decided before them):

- 07:12:47Z msg `5fdfff6c`: "The multi-cast feature should work so that
  one should be able to select a list of message topics in the topics list
  view or in the channels view (the same way one is able to select multiple
  issues). Once the issues are selected by certain criteria, then there
  should be the button "multicasts", the same way it is done for, for
  example, the archive button on the issues."
- 07:13:09Z msg `656b2576`: "which overrides my previous requests for
  keeping longer. Press the play button and separate control for the whole
  thing on the UI on the desktop."
- 07:13:30Z msg `4b3833e7`: "First, the select phase, which also should
  enable the selection by regexes, and then the multicast play button."
- Still standing: 07:05:19Z poll `e722e403`, answer A (msg `a158a4fd`): a
  build round for M1-M9 follows this spec (a planner).

Owner addendum, HUM-10, t1 `906c1b28`, 08:34:27Z, msg `ae2caeb2`,
verbatim: "this could be combined with the implementation of the multicast
feature - first pre-select list of topics similarly how the issues are
selected ... check that discussion latest 2 comments of mine". The dispatch
holder's reading (c-002): the select phase is ONE shared selection; spec
186's Multicast and spec 153's priority setting are two bulk actions on it,
built once (section 8.3).

Superseded, kept as history only (R3, section 1): msg `ee9b2558` R3 **ATT**
(the Attach sheet row); 07:04:46Z msg `fe3ced5e` (a long press on the play
button on a phone); 07:04:57Z msg `afc6f1d7` (a separate desktop control
beside the composer).

These words were relayed by the dispatch holder in the lane brief; this
lane did not read the t1 rows itself.

Read as: the author first SELECTS several topics, from any channels of the
same workspace, by ticking them in a topic list, by the list's criteria, or
by title regexes (`*` = every topic); a Multicast button in the selection
bar then opens one prompt (ONE text, with files, if any), and the hub posts
it into each selected topic. Nothing named multicast exists today:
`git grep -n -i multicast origin/master -- csi-spl-wui/src csi-spl-api/src csi-spl-cnf | wc -l` -> 0.

## 1. Decided (form `e864b1cb`, msgs `dcf298b8` and `1b95d0ec`)

| Q | Question | Answer |
|---|---|---|
| Q1 | How are the target topics picked? | **MSL** — a multi-select over the topics of every channel you may post in, with a filter; since v0.6 (S1) the multi-select is the topic lists' select phase, not a picker dialog |
| Q2 | Which topics can be targets? | **EX** — existing topics only |
| Q3 | What does each topic get? | **LNK** — one ordinary post per topic, linked by a hidden shared multicast id |
| Q4 | Where are the replies read? | **OWN** — each topic on its own, as any post |
| Q5 | Do agents act on the copies? | **NRM** — each copy is a normal post: the topic's agent, the channel's agents and a leading @mention get it |
| Q6 | How many topics per multicast? | **Regexes on topic titles; `*` = every topic** (chat answer; section 4.2) |
| Q7 | Attachments? | **SHR** — allowed: uploaded once, the same files on every copy |
| Q8 | Members-only channels and DMs as targets? | **CHN** — channel topics only (public and members-only), no DMs |
| Q9 | Some targets refuse: what happens? | **ALL** — nothing is posted unless every target passes a pre-check |
| Q10 | Does it compose with loops (spec 182)? | **CMP** — also a "multicast loop": one loop whose prompt goes to several topics |
| Q11 | Where is it offered? | **BTH** — desktop and phone; since v0.6 (S1) the same flow on both, from the selection bar, not from the dock |
| R2 | A target cap? (form `a07226d8`, msg `ee9b2558`) | **QTA** — no cap: only the existing quota counts each copy |
| R3 | The phone entry? (form `a07226d8`, msg `ee9b2558`) | ~~**ATT** — inside the Attach sheet~~: **superseded** by S1 (v0.6); so are msgs `fe3ced5e` (phone long press) and `afc6f1d7` (desktop control beside Attach) |
| S1 | The flow (msgs `5fdfff6c`, `656b2576`, `4b3833e7`, 2026-11-24) | **SEL** — select topics in a topic list as issues are selected (ticks, criteria, title regexes), then a **Multicast** button in the selection bar opens the prompt; no composer entry |

Dropped with the unchosen answers: saved target groups (Q1 GRP/BTH), the
"new topic in #channel" row (Q2 NEW), unlinked copies (Q3 IND), the gathered
"Multicast" view (Q4 GTH), the MEN/NON agent rules (Q5), DM targets (Q8),
the send-what-passes path (Q9 SND), the fixed caps 10/25/50 (Q6), the cnf
guard and the confirm above N (R2 CNF/ASK), the topic-header button and the
fourth dock button (R3 HDR/DCK). Dropped in v0.6 by S1: every composer
entry, i.e. the Attach sheet (R3 ATT, `AttachSheet.vue`,
`composer.attach_files`), the desktop button beside Attach, the phone long
press on Send (msg `fe3ced5e`, never in a landed version) and the picker
dialog of v0.5 4.1 / 7.1.6 (its list becomes the select phase).

One reading this spec decides (the v0.3 review confirmed it), the two
owner answers to the v0.4 questions, and the v0.6 flow:

- **R1, decided.** `*` covers every channel topic the author may post in,
  the lobby and `general` included ("* should be multicast to all" plus Q8
  CHN), and leaves out the `issues` channel: an issue's discussion is that
  issue's comment thread, never a topic of a list
  (`TopicQuery.NoIssues`, `internal/store/view.go:43-45`), so a title
  pattern cannot name it. Ticking changed with SPL-9430 (owner HUM-10, t1
  3d115ea5, msg 98f26e83, 2026-12-24; t1 d32137c3, msg c9ff2072): an
  `issues` card is ticked like any topic card; the hub's scope for `*`,
  patterns and Multicast still leaves `issues` out, so the bar treats an
  issue's discussion on its own (7.1.6, "Issue discussions").
- **R2, decided: QTA, no target cap.** Nothing counts targets: no cnf key,
  no cap refusal, no limit on the `welcome` frame. The one limit is the
  existing monthly message quota, and each copy counts as one message in
  it (`admit`, 3.2 step 5), so a multicast larger than the remaining quota
  is refused whole at the check (Q9 ALL on the existing quota, 4.2). The
  form's words say "per-sender quota"; the quota that exists is per
  workspace: `messageQuota(ctx, tenant, msgID)` counts
  `CountMessagesSince(ctx, tenant, ...)` (`internal/hub/ws.go:918-938` on
  `2500f49fc`), and no per-sender message quota exists
  (`git grep -n -i -E 'sender.?quota|quota.?per.?sender' origin/master -- csi-spl-api/src csi-spl-cnf | wc -l`
  -> 0). This spec reuses that quota as it is and adds none. A `*`
  multicast loop with `daily_at` sends one `kind: task` per target per
  fire, each counted in that quota, while 182's stop cap counts fires (4.8
  step 4).
- **R3, superseded (history).** v0.5 decided ATT (msg `ee9b2558`): docked,
  Attach opened a sheet of "Files" and "Send to several topics", and on the
  desktop a multicast button sat beside Attach. On 2026-11-24 the owner
  first moved the phone entry to a long press on the play (Send) button
  (07:04:46Z msg `fe3ced5e`) with a separate desktop control (07:04:57Z msg
  `afc6f1d7`), then replaced both eight minutes later by S1 (msg
  `656b2576`: "which overrides my previous requests for keeping longer").
  None of the three reached master as code. A draft of the long-press
  design (branch `review/c002-s186-v06-phone-longpress-send`, `97c48803f`)
  was written before S1 and is not landed.
- **S1, decided: SEL, select then Multicast** (msgs `5fdfff6c`,
  `656b2576`, `4b3833e7`). The composer is not touched: the phone dock row
  stays Back | Attach | Send (topic `d4bc9db4`,
  `MessageComposer.vue:270-275`; `csi-spl-wui/tests/e2e/dock-buttons.test.mjs:158`
  and `tests/unit/touch-ui.test.mjs:235-238` keep asserting it), Attach
  keeps opening the OS picker at once, docked or not, and the three phone
  e2e tests that tap Attach (`composer-buttons-bottom.test.mjs:121-128`,
  `mobile-rail-whole-icons.test.mjs:254-259`,
  `snackbar-top-mobile.test.mjs:137-140`) stay as they are. The flow is
  the issues list's (3.6): tick topics, the selection bar replaces the
  list's header, and its **Multicast** button (beside the bulk actions)
  opens the prompt (4.1). The owner's "multicast play button" (msg
  `4b3833e7`) is that prompt's Send. Same on desktop and phone (4.6).

## 2. Terms

| term | meaning |
|---|---|
| multicast | one prompt sent into several target topics |
| select phase | the shared topic multi-select of the topic lists (4.1, 7.1.6): ticks, criteria and title patterns; its bulk actions are Multicast (this spec) and Set priority (spec 153, 8.3) |
| selection | the `task_id`s the select phase holds; the targets of a bulk action |
| selection bar | the bar that replaces a topic list's header while the selection is not empty, as `IssuesBulkBar.vue` does (3.6) |
| selector | what picks the topics: ticked topics plus title patterns (4.2) |
| pattern | a topic-title regex, or the line `*` = every topic in scope |
| target | a channel topic the selector resolved to |
| copy | the post the hub stores in one target |
| multicast id | `mc_id`, a client-minted UUID shared by every copy of one multicast, stored on each copy (7.1.3) |
| author | the signed-in member who selects and sends; the `from` of every copy |

## 3. What exists today (measured)

### 3.1 How the composer posts into one topic

- The composer emits `send(text, parentTaskId, files, channelId)`
  (`csi-spl-wui/src/components/MessageComposer.vue:397-398`); the target is
  the page's topic, or one topic named by an `in: <title>` clause on the
  Omnibox line (`csi-spl-wui/src/composables/useComposerSend.ts:104-121`,
  `csi-spl-wui/src/utils/topic-in.mjs:1-12`). The `in:` list is the
  composer's own one-topic picker (`csi-spl-wui/src/composables/useComposerPickers.ts:110-156`,
  catalogue `topicChoices`, `topic-in.mjs:80`). There is no way to name two
  topics. On a phone the composer dock is `MessageComposer.vue` itself
  (`--composer-dock-h`, `MessageComposer.vue:995`), and its button row is
  the owner's Back | Attach | Send (R3). Attach calls `openFiles`
  (`MessageComposer.vue:288-300`, `useComposerFiles`), which opens the
  hidden file input at once, docked or not.
- The store's `send` (`csi-spl-wui/src/stores/channel.ts:540`) calls
  `sendLive` (`:640-696`): files become refs once (`toFileRefs`), an
  optimistic row is drawn under a client-minted `msg_id`, one frame goes over
  the socket with one automatic resend (`sendWithResend`, `:684`), a network
  failure waits for reconnect under the same `msg_id`.
- The frame is built by `sendMessage`
  (`csi-spl-wui/src/utils/spool-client.mjs:935-976`): `{task_id, kind: 'note',
  body, files}` plus `msg_id`, `to` / `to_box`, `channel`, `parent_task_id`,
  `is_parent` (`:948-956`). Contract: `csi-spl-doc/specs/003-spool-message-bus/contracts/wui-live-ws.md`
  section 4 (`:115-148`). Every browser post is this one WebSocket frame.

### 3.2 The hub's send path and its checks

`wuiSend` (`csi-spl-api/src/go/spool-hub-api/internal/hub/wui.go:571-643`),
per frame, in order:

1. `wuiIDs` (`:831-852`): `task_id` and `msg_id` UUIDs, `is_parent` 0 or 1.
2. `wuiRecipient` (`:887-930`): `to`, and when box-wui dispatch is on, the
   agent a leading `@ID` in the body names (`dispatchAgent`,
   `internal/hub/dispatch.go:51`).
3. `wuiMessage` (`:700`): the v:1 object, `from` = the member.
4. `wuiRoute` (`:741-800`): the channel and parent tags (`checkTags`), the
   archived-topic refusal (`wuiArchivedRefusal`,
   `internal/hub/topic_archived_input.go:48-61`), the moved-topic refusal,
   a humans-only channel turning an @agent into a plain post
   (`channelHumansOnly`, `:756-758`), note to self (`:759-761`), then
   `wuiMayPost` (`:858-873`): the member must READ the target channel
   (`canReadChannel`, else `unknown_channel` 404) and hold `notes.send`
   (`agents.command` for an agent dispatch). Then the addressee: an @agent
   dispatch (`:765-781`); a channel-less reply goes to the topic's agent
   (`topicReplyAgent`, `internal/hub/topic_reply.go:26`); a channel post
   gets the channel agent fan-out decision (`:797-798`).
5. `senderAllowed`, `demoDM`, `admit` (`:997-1020`: billing, the message
   quota `messageQuota` `internal/hub/ws.go:918`, `missingFile` `ws.go:945`,
   `unreadableFile` `ws.go:979`), `demoAgentTurn` and `tokenBudget`
   (`internal/hub/token_budget.go:40`) when an agent will act, the demo audit
   (`:593-612`).
6. `wuiEnvelope` (`:962-992`), `commitRow` (`ws.go:1014`, the one store
   path), the ack (`wuiAck`, `:804-826`), then `wuiAfterStore`
   (`:647-654`): the agent fallback and three notes that read the body
   (mentions of non-members SPL-2419, agents in a humans-only channel
   SPL-2423, the owner's priority word SPL-5524). A channel post's delivery
   to each member box is `routeChannel` (`internal/hub/channels.go:351`),
   gated by `channelAgentsHear`; spec 179's topic pause is read with the
   topic's access row (`internal/store/channel_humans.go:56-59`, rdb 0297).
7. A refusal is one `error` frame naming the frame's `msg_id`
   (`wuiRefuse`, `:659-672`; `wuiErr.MsgID`, `:147`), and a resend of a
   stored `msg_id` re-acks (contract section 4; `wuiArchivedRefusal` lets it
   pass).

Every check is per message and per target. **A send with an unknown
`task_id` opens a new topic**: no check asks that the task exists (spec 185
adds `forward_no_topic` for this).

### 3.3 Who may read and post (the doors)

`internal/hub/privacy.go`: a channel message is readable by the channel's
humans; the default channels and issue discussions are public to the
workspace, every created channel is members-only (`:13-33`,
`canReadChannel` `:71`); `canReadTopic` (`:129`) adds the box owner lock. A
workspace is a tenant (spec 185 section 0): the socket is bound to one
tenant, so a target in another workspace cannot be named.

### 3.4 Topic lists and titles

- `ViewTopics` (`internal/store/view.go:202`, Postgres
  `internal/store/view_postgres.go:132`) lists topics by a `TopicQuery`
  (`view.go:35-66`): `Reader` keeps only topics in a channel that member may
  read (rdb 0028), `NoIssues` drops issue discussions, archived topics are
  always left out, `DM` false lists channel topics; pages of at most
  `viewLimitMax` = 200 (`internal/hub/view.go:43`), keyed by
  `(BeforeAt, BeforeTask)`.
- A topic has no stored title: its title is `subject(body)` of its first
  message, the first line, trimmed, at most `subjectMax` = 140 runes
  (`internal/hub/view.go:44,1094-1100`); `TopicRow.FirstMsg` carries that
  body (`view.go:79`). `git grep -n -i -E 'topic_titles|RenameTopic' origin/master -- csi-spl-rdb csi-spl-api/src`
  -> empty: no rename.
- `MovePickerDialog.vue` mode `topic` lists, with a filter, the topics of
  every channel the viewer may read, one page of 50 per channel
  (`csi-spl-wui/src/components/MovePickerDialog.vue:90-125`, SPL-4892),
  channels from `moveChannelTargets` (`csi-spl-wui/src/utils/move-apply.mjs:16-25`),
  which drops `lobby`, `general` and `issues` (`MOVE_BLOCKED_CHANNELS`,
  `csi-spl-wui/src/utils/move.mjs:13`: a topic never moves in or out of
  them). Single pick; it closes on the pick (`:129-141`). No topic list
  has a multi-select; the issues list and the event log do (3.6).
- The topic lists a member sees (measured on `387370a79`). The Topics
  page is gone (owner, t1 `e4bfddb1`, msg `a78e06c8`: "Remove the whole
  topics view"; `csi-spl-wui/src/pages/index.vue:1-4`). What lists topics
  now: a channel's page, `pages/channel/[name].vue:3-4` = `FeedHeader` +
  `MessageFeed` -> `LiveFeed` -> one `MessageCard` per topic opener
  (`LiveFeed.vue:83`), with spec 150's Filter New/All and Sort in the
  header (`components/TopicListControl.vue:1-12`, `FeedHeader.vue:47`);
  the DM and lobby pages reuse that feed. And Monitoring -> Topics (spec
  153 3.10, `pages/monitoring/topics/index.vue:1-11`): one narrow row per
  topic with lane activity, from every workspace the reader may see, a
  title linked only "when it is this workspace's topic", column filters
  in a sheet (`SheetHead.vue`, `SheetPhoneBar.vue`).
- A topic card already owns the touch gestures: a long press opens its
  menu (`useCardLongPress`, `MessageCard.vue:778`; menu `LazyMessageMenu`,
  `:410-447`), a left swipe archives the topic and a right swipe opens the
  menu (`MessageCard.vue:38-41`, owner t1 `2d09e9c2`), and the first ~3 mm
  is the move handle (`:54-56`, spec 045).
- Go's `regexp` is RE2: matching is linear in the input, no backtracking.
  A JavaScript `RegExp` backtracks and differs in syntax, so the WUI never
  decides which titles a pattern matches (4.2).

### 3.5 Attachments

`msg.Attachment` is a blob by `file_id` = the sha256 of the bytes; the
object key is per tenant and file (`internal/blob/blob.go:27-31`), so N
copies carrying one `file_id` share one object. `unreadableFile` lets the
author attach a fresh upload no message carries yet
(`internal/hub/rest.go:346-351`) and any file a message they may read
carries. Limits: body 64 KiB, 16 files (`internal/msg/msg.go:42-43`).

### 3.6 The issues list's multi-select (the model, owner msg `5fdfff6c`)

Owner HUM-10, t1 `53ab04e7`, msg `14b0e604`: "the issues listing should
have checkboxes to perform multiple actions the same way as in gmail".
Measured on `387370a79`:

- **Row box.** Each issue row has a checkbox
  (`csi-spl-wui/src/pages/issues.vue:409-418`, `data-test=issues-row-check`);
  a shift-click checks the run from the last box clicked, `x` the focused
  row, Esc clears (`composables/useIssueBulk.ts:8-16`).
- **Selection bar.** With one row checked, `IssuesBulkBar.vue` (lazy) takes
  the list header's place (`pages/issues.vue:12-31`;
  `components/IssuesBulkBar.vue:1-9`): the page box (all / some / none of
  the rows shown), the count, the bulk buttons Status, Assignee, Move to,
  **Archive**, Delete (`IssuesBulkBar.vue:90-96`; Archive `:94`) and Clear.
  After a page-wide check Gmail's line offers "Select all N matching"
  (`:98-103`), i.e. every row the filters match, loaded or not.
- **Criteria.** The selection is made under the list's filters (status,
  priority, level, label: `pages/issues.vue:218-256`); "another filter is
  another list: nothing stays checked" (`useIssueBulk.ts:30-31,65`).
- **The run.** No bulk route on the hub: per-item calls, at most
  `BULK_PARALLEL` at a time (`utils/issues-bulk.ts:80`, `runBulk`), a
  progress line and a result line naming the failed keys
  (`IssuesBulkBar.vue:52-56`). Archive and Delete confirm first
  (`useIssueBulk.ts:55,146`).
- **Phone.** The same bar and boxes; the buttons show icons only, the
  names on `aria-label` and `title` (`IssuesBulkBar.vue:38,43`).
- **Pure helpers**, keyed by strings, not by issues: `toggleKey`,
  `rangeSelect`, `pageState`, `toggleAll`, `keepShown`, `runBulk`
  (`utils/issues-bulk.ts:20,34,47,56,68,80`).
- **A second copy exists.** The event log's bar (`components/EventsBulkBar.vue:1-7`,
  spec 162 B7) re-draws the same bar for one action. The select phase of
  this spec is built once and reused (4.1, 8.3), not copied a third time.

## 4. The flow end to end

### 4.1 Select, then Multicast (S1)

**Step 1, the select phase** (shared, 7.1.6; Q1 MSL, Q8 CHN).

1. **Where.** A channel's topic list (the "channels view": each topic card
   of `LiveFeed`, 3.4) and Monitoring -> Topics (the "topics list view",
   spec 153 3.10), on rows of the author's own workspace only: another
   workspace's row shows no box, and its `title` says why (3.3: a
   multicast cannot cross workspaces). Not in DM lists (Q8 CHN). In
   `issues` too since SPL-9430 (7.1.6, "Issue discussions"). Question H1 (section 11) asks the holder to confirm
   these two places.
2. **Ticks.** Each topic card or row carries a checkbox at its start, as
   an issue row does (3.6): a click toggles, a shift-click checks the run
   from the last box clicked, `x` the focused card, Esc clears. On a
   desktop the box shows on hover and on focus, and on every card once one
   topic is ticked, so an unticked feed reads as today (question H3).
3. **Criteria.** The list's own filters narrow what is shown (the channel
   page's Filter New/All, Monitoring -> Topics' column filters); the page
   box ticks every topic shown, and Gmail's line then offers "Select all
   N matching" (3.6). On a channel's topic list the filter also holds the
   **title search** (item 4), and the header's **select tick** (row 2,
   while nothing is ticked) ticks exactly the topics listed: all of them
   with no filter, only the filtered ones with a filter (owner HUM-10, t1
   `f7b53cf8`, 2026-11-26, msg `5b8f9db2`: "make the search by title part
   of the filter and the select the one which actually selects either all ,
   but the already listed / filtered"; SPL-6613). A filter change does NOT clear the selection, unlike
   the issues list (3.6): the selection spans channels, so moving from one
   channel's page to another keeps it (question H2). It is kept for the
   session in one store per workspace and cleared by Clear, by a finished
   bulk action, or by switching workspace.
4. **By title pattern** (Q6, msg `4b3833e7`; a filter since SPL-6613,
   msg `5b8f9db2`). The channel topic list's Filter popover (the funnel,
   beside New / All) has a "Topic title" field: one pattern, the RE2 rules
   of 4.2, `*` = every topic in scope. 300 ms after the last key it sends
   one `topic_select` frame (7.1.2) with the text as typed; the hub
   resolves it and returns the explicit `task_id`s, and the list keeps only
   those topics (New and the sort still apply). The WUI never evaluates a
   pattern. A bad pattern names its line under the field and ends the
   title filter; an empty field ends it too. The answer narrows the list,
   it does not join the selection: the select tick then ticks the topics
   listed. The filter icon's dot shows while the title narrows the list.
   The field is on a channel's topic list only (not the lobby or a DM) and
   only where `topic_select` can be sent (R7 W1); it lives while the
   page's header does. The bar and the header have no "Select by title"
   button. `TopicSelectPatterns.vue` (the multi-line pattern box) stays
   for the multicast loop's field (4.8, M10).
5. **The selection bar.** While the selection is not empty the bar takes
   the list header's place, as `IssuesBulkBar` does (3.6): on a channel
   page first the list's filter and sort (so the title filter of item 4
   stays usable while topics are ticked; SPL-6613), the page box (it ticks
   the topics listed), "n selected" (with "in k channels" when k > 1), the
   bulk buttons, Clear. Its buttons come from a list each bulk action adds
   itself to; this spec adds **Multicast**, spec 153 adds **Set
   priority** (8.3). A progress line and a result line, as on issues,
   belong to the bar; the action fills them.

**Step 2, Multicast** (the button "multicasts" of msg `5fdfff6c`).

1. **The prompt.** Multicast opens a dialog titled "Send to n topics": the
   selected topics, grouped by channel, each with a remove cross, and
   a composer (above or below them, see below), the same text field, @mentions and Attach as the
   page composer (an instance of `MessageComposer` whose `send` emit the
   dialog handles, so the page's own composer is not changed; question
   H5). Its Send button, the owner's "multicast play button" (msg
   `4b3833e7`), reads "Send to n topics".
   The composer's place follows the person's Settings -> Behaviour
   "Message order", read live: newest first (prepend, the default) puts it
   ABOVE the target list, newest last (append) BELOW it, on desktop and
   phone alike (owner HUM-10, t1 `c9b86153`, 2026-11-26: "the multicast
   prompt should be on top of the topics to multicast to based on the
   pre-pend or append order of the person in his personal settings";
   SPL-6603, test `csi-spl-wui/tests/e2e/multicast-composer-order.test.mjs`).
2. **Preview.** On open, and on every change of the list, the text or the
   files (debounced 300 ms), the dialog sends one `multicast_check` frame
   (7.1.2) naming the selected `task_id`s. Its answer is each target with
   ok or the refusal token; the dialog shows "n topics" and the refused
   ones with their reason; an answer whose `req_id` is not the newest sent
   is dropped (7.1.2). Send is enabled only when the check returned `ok`
   for every target (Q9 ALL) and n >= 1; a refused target can be removed
   from the list with its cross, which re-runs the check.
3. **Send** as 4.3; results as 4.4. When every copy is acked the dialog
   closes and the selection clears.

### 4.2 The selector: ticks and title patterns (Q6)

- The title field of the topic list filter (4.1, step 1 item 4; the loop's
  pattern box, 4.8, takes several lines) takes one pattern per
  line, at most 10 lines, each at most 256 bytes. The hub trims each line (Go `strings.TrimSpace`) before
  anything else and drops a line that is then empty.
- The trimmed line `*` means every topic in scope, so ` * ` does too.
  (`*` alone is not a valid RE2 pattern, so it cannot mean anything else;
  untrimmed, ` * ` would compile and match every title with a space.)
- Any other line is an RE2 regex (Go `regexp`), matched case-insensitively
  (the hub prefixes `(?i)`) and unanchored (`MatchString`: a match anywhere
  in the title) against each topic's title (3.4). `^release` anchors.
  A line that does not compile refuses the check with
  `topic_select_bad_pattern` 400, naming the line.
- **Scope**, the same for ticks, patterns and `*`: the channel topics of the
  author's workspace in channels the author may read (`canReadChannel`)
  and, for the action the frame names, may act in (Multicast:
  `notes.send`, 3.2 step 4; spec 153's priority: its own permission,
  8.3), not archived, not in `issues` (R1; a ticked issue discussion is
  left out of Multicast by the bar, 7.1.6), and
  not hidden from the author by the box owner lock (row B5: a topic that
  touches a box locked to someone else reads as absent, `topicDoor`,
  `internal/hub/privacy.go:145-150`; here through `listRules`,
  `internal/hub/topic_list_rules.go`: every message of the topic counts,
  as on the page, one read a page; the lobby stays, with an empty title
  that no pattern matches when its first listed line is on a locked
  box), nor by the demo workspace's moderation (as the topic list). The
  lobby and `general` are in scope (R1). A hidden topic is never resolved, so its title never
  comes back in any answer: a pattern is not a title oracle.
- The targets are the union of the ticked topics and every in-scope topic a
  pattern matches, deduplicated by `task_id`. A ticked topic out of scope
  is left out by `topic_select` and answers `multicast_no_topic` in
  `multicast_check`.
- **The hub alone resolves patterns**, in `topic_select` (7.1.2), and
  returns the explicit list, which joins the selection. The check and the
  send then name each target's `task_id` (7.1.1), so what is posted is
  exactly the list the author saw. A topic opened after the pattern was
  applied is not selected; applying the pattern again picks it up.
- **Limit** (R2 QTA): no target count. More targets than the tenant's
  remaining monthly messages (`messageQuota`) refuse the whole
  `multicast_check` with the quota token, saying the count and the remaining messages, so the
  author narrows the selection. An unlimited quota (`MessagesPerMonth` <= 0)
  refuses nothing.

### 4.3 Send

1. The dialog uploads the files once (`toFileRefs`, Q7 SHR), mints one
   `mc_id` and, per target of the last check, one ordinary `send` frame
   (7.1.1) with its own `msg_id`, at most 4 in flight. Each copy is the
   author's post into that topic: the same body, files and kind `note`.
2. **Hub, per frame.** The whole chain of 3.2, unchanged, plus the
   multicast checks of 7.1.1: the target topic exists, is a channel topic
   and the author may read it (`multicast_no_topic`, Q2 EX, Q8 CHN); the
   `mc_id` belongs to this author (`bad_json`). No count of the copies of
   one `mc_id` (R2 QTA): each copy passes the quota in `admit` as any
   post. The copy is stored with `mc_id` (Q3 LNK).
3. **Fan-out, per copy** (Q5 NRM): as any post of the author in that topic:
   `topicReplyAgent`, the channel's agents via `routeChannel`, a leading
   @mention dispatch; a paused topic's agents get nothing (spec 179); an
   @mention in a humans-only channel is a plain post. The after-store notes
   run per copy: the text is the author's own words (unlike a forward, 185
   7.1.3).

### 4.4 Results

The dialog shows one line per target as its ack or error frame arrives
(matched by `msg_id`). It closes, and the selection clears, when every
target is acked. The pre-check
makes a refusal at send time rare but not impossible (the topic archived,
the quota spent, or a membership lost between check and send): then the
dialog stays open, keeps the text, lists the refused targets with the token's reason
and offers Retry for them under the same `msg_id`s (a resend of a stored
copy only re-acks). Copies already stored stay: Q9 ALL is a promise of the
check, not a transaction across N topics (7.1.2).

### 4.5 Replies (Q4 OWN)

Each topic is answered on its own, as any post. Nothing gathers the
replies; `mc_id` is on neither the view row nor the `message` frame.

### 4.6 Phone (Q11 BTH, S1)

The same two steps as on a desktop. The composer and its dock row (Back |
Attach | Send) are not touched.

- **Entering the select phase.** A topic card's menu (opened by a long
  press or a right swipe, 3.4) gets a first item "Select", which ticks
  that topic. A Monitoring -> Topics phone card has no menu
  (`grep -c -i menu csi-spl-wui/src/pages/monitoring/topics/index.vue`
  -> 0 on `387370a79`), so there its box shows at the card's start
  always. While the selection is not empty every card shows its box, a tap
  on a card toggles it instead of opening the topic, and the swipes and
  the move handle are off until the selection is empty (question H4).
- **The selection bar** takes the header's place at the top, as the
  issues list's does on a phone (3.6): icon buttons, each name on
  `aria-label` and `title`: the page box, the count, the actions (Mark as
  read first, always on screen, SPL-9743; then Multicast), Clear
  (the title search is in the Filter popover, SPL-6613).
- **Moving between channels** (the Channels list, the left panel) keeps the
  selection (4.1, step 1 item 3); the bar shows on every channel page of
  that workspace while the selection is not empty.
- **Multicast** opens the dialog as a full-screen sheet: the selected
  topics, then the composer at its foot with its own Attach and "Send to
  n topics"; Back closes the sheet and keeps the selection; the result
  lines replace the list.

### 4.7 Not changed

Editing or deleting a copy is done on that copy's card, as today; a copy is
a normal post for loops, search, export and archive.

### 4.8 The multicast loop (Q10 CMP)

A spec 182 loop whose prompt goes to several topics. It needs 182's loops
on master first: `git grep -n topic_loops origin/master -- csi-spl-rdb csi-spl-api/src | wc -l`
-> 0 on `4c4e97f75`, 40 on `2500f49fc` (182's L1, `0301_topic_loops.sql`,
landed; M10 also needs 182's L2, section 6).

1. **Set.** In 182's "Discussion loops" dialog (182 4.1), on a topic the
   author may post in, a "Send to several topics" switch shows the
   selector of 4.2: the select phase's current selection as the ticks
   (empty when nothing is selected) and the select phase's pattern field,
   whose patterns are stored unresolved. The loop's home topic is a target
   always. Saved as `targets` on the loop row (7.1.7).
2. **Fire.** The loop fires on its home topic's triggers, as 182 4.2 says.
   Each fire resolves the selector anew, under the loop author's access at
   fire time (so a new topic whose title matches joins, a topic the author
   can no longer read drops out), and runs the check of 7.1.2 for the
   whole set. A target with no announced agent is a failed target of that
   check (`loop_no_agent`; 182 4.3 step 1 skips such a fire for one
   topic). If any target fails, nothing is sent (Q9 ALL, no partial fire)
   and the hub logs one line naming the loop and the first refusal.
3. **Send.** Per target, the message of 182 4.3 step 2 (`kind: task`, to
   that topic's newest announced agent, hidden by `loop_id`), with
   `mc_id` = UUIDv5 of `(loop_id, the fire's seed)` and `msg_id` = UUIDv5 of
   `(loop_id, the fire's seed, target task_id)`, the seed being 182 4.3
   step 3's.
4. **Stop.** As 182 4.5, from the home topic; the cap counts fires, not
   copies, so a fire of a `*` loop sends one message per target, each
   counted in the monthly quota; a fire whose targets exceed the remaining
   quota fails whole at step 2's check (R2 QTA).

### 4.9 The Omnibox's send with 2+ ticked (the second path)

Owner HUM-10, t1 #spool-hub-ui topic `ec411af3` (msg `f0a3b378`, also
filed as `4649db44`): "if there a re selected topics ( more than 1 ) in
the channel topics listing regardless of wheather or not a topic is open ,
typing a text on the omnibox and hitting the play button should work as a
multicast to all of hte selected topics". Issue **SPL-6741**.

1. **When.** The selection (7.1.6) holds 2 or more topics and the client
   can send `multicast_check` (`canMulticastCheck`). An open topic does
   not matter. With 0 or 1 ticked the Omnibox sends as before (a reply to
   the open topic, else a new topic in the page's channel).
2. **Not multicast**, as before: a `/search` line, a `/note` line (spec
   155 2.5) and a line whose `in: <title>` names one topic (it names its
   target).
3. **Before the send.** The GO button's label and tooltip read "Send to n
   topics" (`multicast.send`), the target chip "n topics"
   (`multicast.count`, its tooltip `multicast.send`; the phone dock has
   no chip, its GO says it); the 7.1.4 keys, already in every locale.
   SPL-7796 (t1 `14994187`, owner msg `90feaa52`: one post meant for one
   topic was stored in 9): a selection left ticked is kept when a topic
   opens, and a GO tooltip is no sign on a phone. So while this path is on
   (n >= 2, not item 2) the box also shows one line, "Send to n topics"
   (`multicast.send`), empty box or not, docked on a phone too, with an `x`
   (`topic_select.clear`, 44x44 in the phone dock) that clears the
   selection and keeps the text (`MessageComposer.vue`
   `data-test=composer-multicast`, TopBar clears `topicSelect`). Gate:
   `csi-spl-wui/tests/e2e/multicast-leftover.test.mjs` (1280x800 and
   390x844).
4. **Send.** GO and the send key (Settings -> Behaviour "Text fields")
   hand the text and files to the Multicast flow
   (`useMulticastSend().sendNow`, loaded on the first such send): the same
   upload, one `multicast_check` with the text, then one copy per selected
   topic with one `mc_id` (4.3). No compose step; the Multicast dialog
   opens on the copies (4.4), mounted by TopBar (`via: 'omnibox'`), so it
   shows on a page with no selection bar too.
5. **Results.** Every copy acked: the dialog closes and the selection
   clears. A check that refuses sends nothing: the dialog stays in compose
   with the text in its own composer and the refused targets named, as
   4.1 step 2 item 2. While the send runs the selection bar's actions are
   off (`busy`).
6. **Tests.** `csi-spl-wui/tests/e2e/multicast-omnibox.test.mjs` (2+
   ticked with and without an open topic: one copy in each ticked topic,
   none elsewhere; 1 ticked: the normal send), `tests/unit/multicast-send.test.mjs`
   (`sendNow`).

### 4.10 The dialog's draft (FR: saved as the Omnibox's)

Owner HUM-10, t1 #spool-hub-ui topic `cfed7c74` (msg `ab9367fd`,
2026-12-03): "the multicast text-input must have the same draft saving
mechanism as in the omnibox". Issue **SPL-7208**. Before it the dialog's
text lived only in its composer: a close, a reload or the dialog's own
remount after a refused send lost it (the composer kept drafts only as the
top-bar box, `useComposerDraft.ts` "Only the top-bar box keeps drafts").

1. **The same mechanism, the same code.** The dialog's `MessageComposer`
   names its place (`draftPlace`), and `useComposerDraft` keeps it as it
   keeps the Omnibox's (spec 080 FR-001..FR-004, 088 FR-001, SPL-2143):
   saved 300 ms after the last key under `spool.drafts` (per member), the
   "Draft saved" line with Clear, written at once on hide and pagehide
   (`drafts-flush.client.ts`), pruned at 30 days / newest 50, wiped on
   sign-out. No second store: `utils/drafts.ts` only learns the place.
2. **One draft, its own place: `mc:multicast`** (`MULTICAST_DRAFT_PLACE`).
   It is not tied to the ticked targets: the text is what the person is
   writing, the selection changes under it (a cross, a new tick, a reload
   that empties it), and one draft is the simpler rule. Being its own place
   it never overwrites, nor is overwritten by, an Omnibox draft (`ch:`,
   `dm:`, `t:`), including the open topic's. A search or pane-switch line
   is the top bar's only rule; the dialog keeps any text.
3. **Back** when the dialog is reopened and after a reload: the composer
   loads the place when it mounts; the check reads that text.
4. **Through a send.** The composer leaves the dialog while the copies go
   (4.4), so the dialog keeps the sent text as the draft from then on: a
   send the final check refuses (back to compose, the text in the box), a
   copy refused at send (Retry), a close or a reload mid-send all keep it.
   **Every copy acked drops it** (spec 080 FR-003, a successful send), so
   the next dialog opens empty. The Omnibox's send with 2+ ticked (4.9)
   goes the same way once its dialog shows. The drop wins: one watcher
   (`flush: 'post'`, immediate) over the phase and "every copy acked"
   clears when all are acked and saves only otherwise, so a lazy dialog
   that mounts after the last ack, or a phase change and the last ack in
   one flush, never leaves the sent text behind (R7 a-467 W1).
5. **Two composers, two flush sources.** `registerDraftSource` keeps a set,
   so the dialog's close no longer unregisters the Omnibox's pending save
   (before, the last registered source replaced the other).
6. **Tests.** `csi-spl-wui/tests/unit/drafts.test.mjs` (the `mc:multicast`
   key passes, survives a load, is apart from a `t:` draft; two sources
   both flushed; a closed source leaves the other),
   `tests/unit/multicast-send.test.mjs` (the dialog names only
   `MULTICAST_DRAFT_PLACE`), `tests/unit/multicast-draft-watch.test.mjs`
   (the dialog's watcher block on Vue: mounted already acked, phase and
   last ack in one flush, a refused copy keeps it; red on the two-watcher
   block, 2 of 4), `tests/e2e/multicast-draft.test.mjs` (1280 and
   390 px on the mock: type, close, reopen = back; reload = back; a refused
   send keeps it; an acked send drops it and the next dialog is empty; the
   Omnibox draft of the open topic unchanged throughout). Red control: the
   e2e on the base files, 21 of 42 checks fail.
7. **Help.** The user help on drafts (`doc/help/omnibox-and-navigation.md`
   section 10) and on Multicast (`doc/help/message-levels-and-topics.md`
   7.1) are Qto exports: their line on the dialog's draft is a doctree
   write, not this change.

## 5. Reused, and the gaps

Reused as is: the composer (inside the Multicast dialog) and its file
upload, the `send` frame and every
check of `wuiSend` (3.2), the doors (3.3), `ViewTopics` with `Reader` (3.4),
shared blobs (3.5), the per-`msg_id` ack, error frame and resend.

Why N frames and not one `multicast` frame: every check of 3.2 is per
message and per target, and the error frame already names one `msg_id`; a
new frame would have to repeat the chain in a loop and invent a partial
answer. The two new frames (7.1.2) read and store nothing: `topic_select`
is where patterns become task ids (shared by every bulk action),
`multicast_check` is the per-target dry run.

| gap | what is missing | row |
|---|---|---|
| G1 | the column that links the copies | M1 |
| G2 | `mc_id` on the frame, the existing-channel-topic check, the author check, the store write | M2 |
| G3 | the frames: `topic_select` (patterns, `*`) and `multicast_check` (the per-target dry run, the quota for the whole count) | M4 |
| G4 | the shared select phase: boxes on topic cards and Monitoring -> Topics rows, the selection store, the selection bar with its action list, "Select by title" | M3 |
| G9 | the Multicast button, the dialog with its composer, the N sends, the result list with Retry | M11 |
| G5 | e2e | M7 |
| G6 | translations, agy's review | M8 |
| G7 | contract and user docs | M9 |
| G8 | the multicast loop | M10 |

## 6. Build order (rows a later lane can take in parallel)

Every row codes against section 7.1, not against another row's branch: the
WUI rows run on the mock client, the hub rows on the store interface. M1,
M2, M3, M4 and M9 can start together; M11 after M3 has landed (it adds a
button to M3's bar and must not fork it); M7 after M3, M4 and M11; M8
after M3 and M11 have landed their en keys; M10 after spec 182's L1 and L2
and this spec's M2, M3 and M4 have landed. Spec 153's Set priority action
(8.3) waits on M3 too. (M5 and M6 were the gathered view and saved groups,
dropped with Q4 GTH and Q1 GRP; the numbers are not reused. In v0.6 M3
became the shared select phase and its v0.5 multicast half moved to the
new row M11.)

| row | what | files | depends on | done test | red control |
|---|---|---|---|---|---|
| M1 | rdb: `mc_id` and its index | `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_messages_mc_id.sql` (head `0301_topic_loops.sql` on `2500f49fc`, spec 182's L1; spec 185's F1 plans one more, so 0302 or later: re-check) | none | applies twice on a throwaway postgres; `\d messages` lists `mc_id uuid` nullable and the partial index | a migration test asserting `mc_id` fails before the file exists |
| M2 | hub: the send-time multicast checks and store | `internal/hub/wui.go` (`wuiIn.McID`, one `wuiMulticast` step after `wuiIDs`), new `internal/hub/wui_multicast.go` + `wui_multicast_test.go`, `internal/store` (postgres + memory: write `mc_id`, `MulticastAuthor`); no cnf key (R2 QTA) | 7.1.1, 7.1.3; M1's file for the postgres test | Go tests on postgres: N frames with one `mc_id` into N readable topics of different channels store N rows with that `mc_id`; each copy routes as 3.2 step 4 (Q5 NRM); an @agent copy into a humans-only channel is a plain post; 1200 copies of one `mc_id` with an unlimited quota all store (no cap, R2 QTA); a resend of a stored copy re-acks, also with the quota spent (`messageQuota` exempts a stored `msg_id`); with the monthly quota set to the stored count + 2, 4 copies store 2 and the other 2 answer the quota token 429; an unpaid tenant answers 402 on every copy; of 3 targets where the middle one is an existing topic of a members-only channel the author is not in, or a DM topic, the first and third are stored and the middle one answers `multicast_no_topic` 404, the same token and detail as an unknown `task_id`, and its error frame names only its own `msg_id` | an unknown `task_id` with `mc_id` must answer `multicast_no_topic` (without the check it opens a topic); a DM topic the author is an end of must answer `multicast_no_topic` (Q8 CHN); a second author reusing the `mc_id` must answer `bad_json`; add any count of the copies of one `mc_id`: the 1200 test fails; answer `forbidden` for an unreadable topic: the members-only test fails (it must not say the topic exists) |
| M3 | WUI: the shared select phase (S1; also spec 153's Set priority, 8.3) | new `stores/topicSelect.ts` (the selection per workspace, 7.1.6), new `composables/useTopicSelect.ts` (ticks, shift-range, `x`, Esc, page box, Select all N matching, Select by title; the action list), new `components/TopicSelectBar.vue` (lazy, the bar of 4.1 step 1 item 5, drawn as `IssuesBulkBar.vue` is and reusing `utils/issues-bulk.ts`'s helpers, not a third copy of the bar's logic), new `components/TopicSelectPatterns.vue` (the pattern field, also M10's), `components/MessageCard.vue` + `components/LiveFeed.vue` (the box on a topic opener card; the menu's "Select" item via `components/MessageMenu.vue`; tap toggles and swipes off while the selection is not empty), `components/FeedHeader.vue` (the bar in the header's place), `pages/monitoring/topics/index.vue` (the row box, own-workspace rows only), `utils/spool-client.mjs` + `spool-client-mock.mjs` (`topicSelect`), `i18n/locales/*.json` (en + machine drafts). Not touched: `MessageComposer.vue`, `dock-buttons.test.mjs`, `touch-ui.test.mjs` and the three phone Attach e2e tests (S1) | 7.1.2 (`topic_select`), 7.1.4, 7.1.6 | unit tests of the store and composable: tick, shift-range and Esc as on issues; a selection made on channel A's page is still there on channel B's page and the bar says "in 2 channels"; a filter change keeps it; Clear and a workspace switch empty it; the page box and "Select all N matching" tick exactly the topics the filter matches; Select by title sends the patterns verbatim in one `topic_select` and adds exactly the answer's `task_id`s, deduplicated; a bad-pattern answer adds nothing and names the line; an answer with an older `req_id` is dropped; DM cards show no box (`issues` cards too until SPL-9430); on Monitoring -> Topics another workspace's row shows no box; the bar lists the actions registered with it (a test action registers and shows); a component test at a 390 px viewport: the card menu's "Select" ticks the card, a tap then toggles instead of opening the topic, a left swipe does not archive while the selection is not empty; `dock-buttons.test.mjs` and `touch-ui.test.mjs` stay green unchanged; `pnpm run typecheck`; i18n gates | evaluate a pattern in JS: the "verbatim" test sees a filtered list and fails; clear the selection on a filter change (the issues rule): the "channel B" test fails; leave the swipe on in selection mode: the swipe test archives and fails; render a box on a DM card: the DM test fails |
| M4 | hub: the two frames | `internal/hub/wui.go` (two cases in the frame switch, `wui.go:359-381` on `387370a79`), new `internal/hub/topic_select.go` (`topic_select` handler, `resolveTopicSelector`, shared by every bulk action) + `topic_select_test.go`, `internal/hub/wui_multicast.go` (`multicast_check` handler), `wui_multicast_check_test.go` | 7.1.2; `ViewTopics` (3.4) | Go tests on postgres, `topic_select` with action `multicast`: `*` in a tenant with topics in a public channel, a members-only channel the author is in, one the author is not in, the lobby, `issues`, an archived topic and a DM returns exactly the first two and the lobby one; a topic in a channel the author reads but which touches a box locked to someone else (row B5) is absent under `*` and under `.`, and its title is in no answer; a channel the author reads without `notes.send` is absent for action `multicast`; ` * ` (spaces round the star) resolves as `*`; a line of spaces is dropped; `^rel` matches "Release 2.0" and not "pre-release"; two patterns and a tick are unioned and deduplicated; a tenant with 450 topics (more than two pages of 200) resolves all 450 under `*`; a bad pattern answers `topic_select_bad_pattern` naming its line; an unknown action answers `bad_json`. `multicast_check`: 1200 targets with an unlimited quota are all `ok` (no cap, R2 QTA); one target more than the remaining quota answers the whole check refused with the quota token, the count and the remaining messages; an archived topic comes back `ok: false` `topic_archived`; a `task_id` out of scope comes back `multicast_no_topic`; neither frame stores anything (`messages` count unchanged); with one frame of a kind in flight on a connection, a newer `req_id` of that kind cancels it: the older gets no answer, the newer one answer | stop paging: the 450 test fails; drop `(?i)`: "release" does not match "Release" and the test fails; drop `NoIssues`: the `*` test sees the issue topic and fails; drop the box-lock filter (7.1.2): the box-lock test sees the hidden topic's title and fails; drop the action's permission filter: the no-`notes.send` test fails; count the quota per target instead of once: the quota test refuses at the first target past it, not the whole check, and fails; drop the trim: ` * ` compiles as a regex, misses the titles without a space, and the test fails |
| M7 | e2e | new `csi-spl-wui/tests/e2e/multicast-prompt.test.mjs` | M3, M4, M11 (mock) | on the generated bundle, mock-served, desktop: on channel A's page tick one topic, go to channel B's page, Select by title `^release` matching two topics there, the bar reads "3 selected" "in 2 channels", click Multicast, see "Send to 3 topics", type and send once, the card appears in all three and the selection is empty; a check that refuses one target keeps Send disabled with the reason shown, and removing that target enables it; the same flow at a 390x844 touch viewport: long-press a topic card, its menu's "Select", tap two more cards, the bar's Multicast opens the full-screen sheet, send; the dock row is still `dock-back,attach,send` and Attach still opens the OS picker at once | the e2e fails when the card box, the menu's "Select" item, the bar's Multicast button or Select by title is absent |
| M8 | i18n: agy's final review | the 18 non-en locale files, the keys of 7.1.4 | M3 and M11 landed | agy review per the language rule; gates green | the untranslated-count gate (`i18n-untranslated.test.mjs`) |
| M9 | docs | `csi-spl-doc/specs/005-spool-wui/spec.md` (an FR for the select phase and the multicast send: FR-022: FR-020 is the last on `4c4e97f75` and still on `387370a79`, and spec 185 row F7 plans FR-021; re-check), `csi-spl-doc/specs/003-spool-message-bus/contracts/wui-live-ws.md` (section 4: `mc_id` and its refusals; the `topic_select` / `topic_selected` and `multicast_check` / `multicast_checked` frames), the user help for the topic lists (ticking topics, the selection bar, Select by title with patterns and `*`, Multicast, the phone's "Select" menu item) | 7.1 | `grep -c -e mc_id -e multicast_no_topic -e topic_select_bad_pattern -e topic_select -e multicast_check -e multicast_none csi-spl-doc/specs/003-spool-message-bus/contracts/wui-live-ws.md` -> at least 6 (0 on `4c4e97f75`) | none automatic: no test parses the fields of `wui-live-ws.md`; the reviewer re-runs the grep with one name removed and must see the count drop |
| M10 | rdb + hub + WUI: the multicast loop (Q10 CMP) | `<next>_topic_loops_targets.sql` (7.1.7), the 182 fire path (`resolveTopicSelector` from M4 per fire), the 182 loop dialog (the switch, the current selection as ticks, M3's pattern field), its tests | 4.8, 7.1.7; 182 L1, L2; M2, M3, M4 | Go tests: a loop with `targets` `{"patterns": ["^ops"]}` fires once and stores one hidden `kind: task` per matching topic with one shared `mc_id`; a topic created after the loop was saved whose title matches gets the next fire; a target archived since makes the whole fire send nothing and logs one line; a target topic with no announced agent makes the whole fire send nothing and logs `loop_no_agent`; a refire for the same seed is a no-op (UUIDv5 ids) | resolve the targets at save time instead of fire time: the new-topic test fails; send what passes: the archived-target test sees N-1 rows and fails; skip the agentless target and send the rest: the no-agent test sees N-1 rows and fails |
| M11 | WUI: the Multicast action (S1 step 2) | new `components/MulticastDialog.vue` (the selected topics with remove crosses, a `MessageComposer` instance whose `send` it handles, the preview, the result lines; a full-screen sheet on a phone), new `composables/useMulticastSend.ts`, `stores/channel.ts` (`sendMulticast`, one `sendLive` per target), `utils/spool-client.mjs` + `spool-client-mock.mjs` (`mc_id`, `multicastCheck`), the one line that adds Multicast to M3's action list, `i18n/locales/*.json` (en + machine drafts). Not touched: the page composer and its dock row | M3; 7.1.1, 7.1.2 (`multicast_check`), 7.1.4 | a unit test of `useMulticastSend` on the mock: the check names exactly the selection's `task_id`s and carries no pattern; Send is disabled while any target is not ok; removing a refused target re-runs the check; files uploaded once; N frames with one `mc_id` and N `msg_id`s, exactly the check's `task_id`s; the mock socket drops after 2 of 5 frames are acked: the 2 show sent, the 3 others show "waiting for network" (`sendLive` returns `waitForNetwork`, `channel.ts:681,686` on `2500f49fc`), the dialog keeps the text until all 5 are acked, and on reconnect the 3 go again under their own `msg_id`s; a send-time refusal lists that target with Retry under the same `msg_id`; when all are acked the dialog closes and the selection is empty; the page composer's draft is unchanged by a multicast; an answer with an older `req_id` than the newest sent is dropped; `pnpm run typecheck`; i18n gates | make the mock check refuse one target: Send must stay disabled; clear the dialog on the first ack: the socket-drop test fails; mint a new `msg_id` on the reconnect resend: 7 frames stored, not 5, and the test fails; send through the page composer's store draft: the "draft unchanged" test fails |

## 7. Contracts

### 7.1 Binding contracts for the parallel rows

#### 7.1.1 The send frame (wui-live-ws section 4)

One frame per target, the frame the WUI sends today for a post in that
topic, plus one field:

```
{ "type": "send",
  "msg_id": "<uuid, client-minted, one per copy>",
  "task_id": "<the target topic's task_id, from the check>",
  "kind": "note", "body": "<the text>", "files": [ <the same refs on every copy> ],
  "channel": "<the target topic's channel>",
  "is_parent": 0,
  "mc_id": "<uuid, client-minted, the same on every copy>" }
```

- `to` / `to_box` as the WUI sends them today for that topic; a leading
  @mention in the body dispatches in every copy, as it would in each single
  post (Q5 NRM).
- `mc_id` must be a UUID (`bad_json` 400). A frame without `mc_id` is an
  ordinary send, unchanged. Patterns never travel on a send frame.
- With `mc_id`, `is_parent` must be 0 and the `task_id` must hold an
  existing channel topic the author may read (`canReadTopic`), else
  `multicast_no_topic` 404 (Q2 EX, Q8 CHN). An existing topic the author
  may not read, and a DM topic, answer the same token and detail as an
  unknown one: the refusal never says the topic exists (the 404 rule of
  3.3). Its error frame names its own `msg_id` only; the other copies are
  untouched.
- An `mc_id` already stored with another `from` is refused `bad_json` 400.
- No count of the copies of one `mc_id` and no cnf key (R2 QTA): each copy
  is one message in the monthly quota, as any post. The resend of a
  `msg_id` already stored re-acks and is never refused by the quota or
  the archive (`messageQuota`, `ws.go:918-938`; `wuiArchivedRefusal`,
  `topic_archived_input.go:48-61`).
- Every existing refusal of `wuiSend` applies to each copy unchanged
  (`topic_archived`, `unknown_channel`, `forbidden`, `402 unpaid`, `429
  quota`: each copy counts as one message in `admit`; `missing_file`, the
  token budget, the demo checks). The ack is the existing ack.

#### 7.1.2 The two read-only frames: select and check (Q9 ALL, Q6, S1)

**`topic_select`**, the select phase's resolver, shared by every bulk
action (4.1 step 1 item 4):

```
{ "type": "topic_select", "req_id": "<uuid>", "action": "multicast" | "<a later action>",
  "task_ids": ["<ticked task_id>", ...], "patterns": ["*" | "<RE2>", ...] }
->
{ "type": "topic_selected", "req_id": "<same>",
  "ok": true|false, "error?": "<token>", "detail?": "<text>",
  "topics": [{ "task_id", "channel", "title" }] }
```

- `patterns` at most 10 of at most 256 bytes; `task_ids` has no count of
  its own (R2 QTA): duplicates count once, and the frame is bounded by the
  socket's read limit, `maxFrameBytes` = 512 KiB (`internal/hub/ws.go:30`,
  `SetReadLimit` `wui.go:239`). Both may be empty, not both (`bad_json`
  400). An `action` the hub does not know answers `bad_json` 400; this
  spec defines `multicast`, spec 153 adds its own (8.3).
- Resolution (`resolveTopicSelector`): pages `ViewTopics` with `Reader` =
  the author, `ReaderChannels`, `NoIssues`, `DM` false, until the end
  (3.4); applies the box owner lock to each page as the topic list does
  (4.2). `keepTopics` takes `[]viewTopic` and reads `Participants`
  (`internal/hub/box_lock_view.go:315-333`), while `ViewTopics` returns
  `store.TopicRow`, whose seats are `Parties` (`internal/store/view.go:78`):
  the filter drops a row when `lockViewFor(author).hidesSeat(p)` holds for
  any `p` in `row.Parties`, the lobby exempt (the same loop as
  `keepTopics`, run on the store rows before titles are read; converting
  each row to a `viewTopic` first is the other way). It keeps a topic
  when the trimmed `*` is a pattern, or a pattern `(?i)<p>` matches its
  `subject`, or its `task_id` is ticked; drops topics in channels where the
  author lacks the action's permission (`multicast`: `notes.send`). A
  ticked `task_id` not in that set is left out of `topics` (it reads as
  absent, the 404 rule of 3.3).
- `ok: false` with `error` = `topic_select_bad_pattern` (detail: the
  line) adds nothing; `topics` empty with `ok: true` is a selection of
  none (the WUI says "No topic matches").
- **Cost bound**: one `topic_select` in flight per connection; a newer one
  cancels the running one (its context), which then answers nothing. A
  resolution pages the in-scope topics (200 a page) and runs at most 10
  RE2 matches on titles of at most 140 runes, linear in the input (3.4).

**`multicast_check`**, the Multicast dialog's dry run (4.1 step 2):

```
{ "type": "multicast_check", "req_id": "<uuid>",
  "task_ids": ["<selected task_id>", ...],
  "files": [ <refs> ], "body": "<the text>" }
->
{ "type": "multicast_checked", "req_id": "<same>",
  "ok": true|false, "error?": "<token>", "detail?": "<text>",
  "targets": [{ "task_id", "channel", "title", "ok": true|false, "error?": "<token>" }] }
```

- No patterns: the selection is already explicit (the loop of 4.8 is the
  one place patterns reach a multicast unresolved, and it calls
  `resolveTopicSelector` on the hub itself). `task_ids` empty answers
  `multicast_none`; bounded as above.
- Each `task_id` is checked to be in scope as `resolveTopicSelector` with
  action `multicast` would keep it, else `ok: false` `multicast_no_topic`.
- Per target it runs the read-only checks of 3.2 steps 4 and 5 for a copy
  of this `body` and `files` (archived, moved, door, `notes.send` /
  `agents.command`, billing, `missing_file`, token budget when an agent will
  act), and the quota once for the whole count.
- The whole check is `ok: false` with `error` = the quota token (detail:
  the count and the remaining messages), or `multicast_none` (no target);
  `targets` is then as far as the check got. Otherwise `ok` is true only
  when every target is ok.
- **Cost bound**: one `multicast_check` in flight per connection, as
  `topic_select`; the WUI sends at most one per 300 ms (4.1).
- Both frames store nothing and send nothing to any box. Their `req_id`
  lets the WUI drop an answer to an older frame.
- A check is a promise for the moment it runs: the send frames are checked
  again one by one (7.1.1, 4.4).

#### 7.1.3 The stored copy

v:1 unchanged: `from` = author, `to` = what 3.2 step 4 resolves for that
topic, `kind` = `note`, `body` and `files` = the frame's. The hub column
`mc_id` (rdb `<next>_messages_mc_id.sql`: `mc_id uuid NULL`, no default, no
FK; `CREATE INDEX IF NOT EXISTS messages_mc_id ON messages (tenant_id, mc_id) WHERE mc_id IS NOT NULL`;
catalog-only, RLS unchanged) is on neither the view row nor the `message`
frame (Q4 OWN), and never inside the v:1 object (`Parse` refuses an unknown
key, spec 185 3.8). After the store, the fallback and the three notes of
3.2 step 6 run per copy, as for any post.

#### 7.1.4 The WUI keys

New i18n keys (en text). The select phase (M3): `topic_select.label`
"Selected topics", `topic_select.count` "{count} selected",
`topic_select.in_channels` "in {n} channels", `topic_select.select_page`
"Select all topics shown", `topic_select.select_row` "Select {title}",
`topic_select.select_matching` "Select all {total} matching",
`topic_select.select` "Select" (the card menu's item), SPL-6613's
`feed.topic_list.filter_title` "Topic title" (the filter's title field),
`topic_select.by_title` "Select by title",
`topic_select.patterns` "Topic title patterns, one per line; * = every
topic", `topic_select.apply` "Add matching topics",
`topic_select.bad_pattern` "Pattern {line} is not valid: {reason}",
`topic_select.none` "No topic matches", `topic_select.clear` "Clear
selection", `topic_select.other_workspace` "Another workspace's topic:
it cannot be selected here". The Multicast action (M11):
`multicast.action` "Multicast", `multicast.title` "Send to {n} topics",
`multicast.count` "{n} topics", `multicast.send` "Send to {n} topics",
`multicast.remove` "Remove {title}", `multicast.sent` "Sent to {n}
topics", `multicast.refused` "Not sent to {topic}: {reason}",
`multicast.retry` "Retry", `multicast.none` "No topic selected". Every
key in all 19 locale files (`i18n-parity.test.mjs`). The v0.5 keys
`composer.multicast*` and `composer.attach_files` are dropped with the
composer entry (S1).

#### 7.1.5 (dropped with Q4 GTH)

#### 7.1.6 The select phase (shared; S1, M3)

One component set every bulk action on topics reuses; no action builds a
second topic multi-select (owner addendum `ae2caeb2`, 8.3).

- **Selection.** `stores/topicSelect.ts`: per workspace, an ordered list of
  `{task_id, channel, title}` (the title from the card, the row or the
  `topic_selected` answer). Kept for the browser session across channel
  pages and Monitoring -> Topics, cleared by Clear, by a workspace switch
  and by an action that reports it finished. Never stored on the hub.
- **Where boxes show.** On a topic opener card of a channel's topic list
  (`LiveFeed`), the lobby, `general` and (SPL-9430) `issues` included, and
  on Monitoring -> Topics rows of the reader's own workspace. Never on a DM
  card, a reply card inside a topic, nor another workspace's row.
- **Issue discussions** (SPL-9430; owner HUM-10, t1 3d115ea5, msg
  98f26e83: "it should be possible to also run the mulitple actions set on
  the issues discussions the same way as they can be run on the regular
  discussions"). A pick of channel `issues` (`isIssuePick`) carries its
  issue key (`issue`, from the card's `issue_key` or the topic list row's).
  Each bar action, against the hub as built (an in-memory hub probe,
  n=1 per route, 2026-12-26):
  - Archive and Delete: the topic routes refuse an issue's discussion
    (`PUT /v1/messages/{id}/archive` 409 `issue_topic`; `DELETE
    /v1/messages/{id}/topic` 404 on the derived opening, 409 `not_a_card` on
    a comment). The bar runs them on the ISSUE with the Issues list's calls
    (`archiveIssue` / `deleteIssue`, `cascade`, `useIssueBulk.ts`) and its
    rights; the issue's card and its sub-issues' cards leave the feed; a
    404 on an issue a ticked parent took along counts as done. The Delete
    confirm adds "N of them are issue discussions: those issues and their
    sub-issues are deleted too".
  - Copy link and Mark as read: as on any topic.
  - AI actions: as on any topic, each posts in the issue's discussion (the
    card menu offers them on an issue's opening too, `offersAiActions`).
    Re-incarnate discussion starts a new topic in the topic's channel,
    which #issues refuses (409 `issue_topic_needs_issue`), so the menu
    leaves it out while only issue discussions are ticked.
  - Multicast (`multicast_check` answers `multicast_no_topic`: the scope
    leaves `issues` out, so Send would stay off for all), Pause and Free up
    resources / Close lanes (404 `not_found` while the discussion has no
    comment; the card menu offers no Pause on an issue's opening) and Close
    and Discard (409 `issue_topic`): an action registered without
    `issues: true` is not offered while only issue discussions are ticked;
    in a mixed selection it runs on the other topics, and the issue
    discussions stay ticked and are counted as skipped on the result line
    (`useTopicSelect` `runAction`).
  - One result line counts both kinds.
- **Bar.** `TopicSelectBar.vue`, drawn while the selection is not empty in
  the header's place on those pages: on a channel page the topic list's
  filter and sort first (`TopicListControl`, the header's own, Topic title
  included: a filter change while topics are ticked keeps the selection,
  4.1 step 1 item 3; SPL-6613, holder GO `dc0fa0cb`), the page box (it
  ticks the topics listed), the count ("in k
  channels" when k > 1), the registered actions, Clear. The actions show
  in their registration order, one registered with `first: true` before the
  others (Mark as read, SPL-9743; `useTopicSelect` `offered`); the order is
  the same on a desktop and a phone. At 390 px it fits with no horizontal
  overflow and Multicast on screen (`multicast-prompt.test.mjs` P). On a
  phone the actions are a strip that scrolls sideways, and the `first` one
  stays at the strip's start while the others scroll under it; the bar is
  one 44 px row, on Monitoring -> Topics too. A progress
  line and a result line an action fills, as on issues (3.6).
- **Actions.** `useTopicSelect().registerAction({ id, icon, labelKey,
  run(selection) })`; `run` gets the selection and returns when the action
  is done or cancelled; a finished action clears the selection. Multicast
  (M11) registers `multicast`; spec 153 registers its priority action.
- **Patterns.** The title field of the topic list filter
  (`TopicListControl.vue`, SPL-6613): `useTopicSelect().filterByTitle`
  sends `topic_select` (7.1.2) with the action the page was opened for;
  with no action yet chosen it sends the action of the first registered
  button the hub knows (`multicast` while this spec's action is the only
  one); a `local` action (7.1.8) never names the frame. The
  answer is `stores/topicSelect.ts` `titleMatch`; `useTopicListChoice`
  exposes its ids (`titleIds`, a channel page only) and `MessageFeed`
  passes them to `topicListView` (`only`). `TopicSelectPatterns.vue`, the
  multi-line field, is the loop's (M10).
- **Criteria.** The page box, the header's select tick and "Select all N
  matching" use the page's own filters: the tick and the page box tick the
  topics listed (`store.shown`, what the filters keep). On a channel page
  "all N matching" pages the channel's topics through the existing list
  call (`listTopics`, as `MovePickerDialog.vue:111-116` reads them) until
  the end; under a title filter it adds the hub's answer for the page's
  channel instead, N exact, with no paging. In `issues` (SPL-9430) it
  reads `GET /v1/view/topics?channel=issues` itself, 200 rows a read, no
  per-topic read, at most 100 reads (20,000 discussions); with more left
  the bar says "Only the first N are selected" instead of a silent part
  (`matchCapped`). Tests:
  `csi-spl-wui/tests/unit/topic-select.test.mjs`,
  `tests/unit/topic-list-order.test.mjs` and
  `tests/e2e/topic-title-filter.test.mjs` (desktop and 390x844).

#### 7.1.7 The loop targets (Q10 CMP, M10)

`<next>_topic_loops_targets.sql`: `ALTER TABLE topic_loops ADD COLUMN IF
NOT EXISTS targets jsonb NULL` (NULL = a one-topic loop, as 182). Shape:
`{"task_ids": [...], "patterns": [...]}`, the limits of 7.1.2. 182's
`POST`/`PUT /v1/topics/{task_id}/loops` accept `targets`; a bad pattern
answers `topic_select_bad_pattern` 400 at save. Resolution
(`resolveTopicSelector`, action `multicast`) and checks per fire as 4.8.

#### 7.1.8 The bar's topic actions (SPL-6983)

Owner HUM-10, t1 `7058517f`: "it should be possible to apply multiple
actions on multiple topics selection by having the button for each
operation ... basically all of the actions which are on the single topic
right click menu, which do not require furhter interaction" (msg
`0783271e`), "delete" (msg `db6305d6`), and "copy link - should copy a
list of all of the links whhich were selected into the clipboard" (msg
`918addfb`).

- **Which actions.** Of the topic card menu (`utils/msg-menu.mjs`
  `msgMenuItems`), the entries that ask nothing more: **Archive**, **Copy
  link** and **Delete** (whose confirm is the single Delete's, as the owner
  named it). They register after Multicast, in that order
  (`composables/useTopicBulkActions.ts`, called by `TopicSelectBar.vue`).
  Open, Open in channels view and the Export to PDF entries go to one
  topic; Add to note, Edit, Move to channel, Merge into and Discussion
  loops open a dialog. Close, Close lane and Discard had no single-topic
  action (no menu entry, no hub route): the owner's poll `6b996ccc`
  (answer 1, msg `1dc95ac8`) gives them to a new lane, for one topic and
  in bulk, with Free up resources (msg `2f513dab`): section 7.1.9.
- **AI actions** (poll `6b996ccc` answer 2, msg `1dc95ac8`: "Add them to
  the bulk bar"). One bar button, **AI actions**, last, opens the card
  menu's actions but Turn into an issue (`TopicBulkAiMenu.vue`,
  `AI_ACTIONS`; SPL-8212: that one opens a single draft to Create, spec 135
  section 12.1): more buttons would not fit the phone's one-row bar. A pick runs on each topic's
  opening message (`getTopic(task, {limit: 1})`, as a topic row's pick,
  `useAiListRun` `runTopic`) through `msg-ai-run.ts` `doAiAction`, the
  single action's work without its page open: Debate, Spec, Implement,
  Check report status and Find risks post in each topic; Add to calendar
  creates one event per topic and opens nothing (the snackbar counts them). A topic whose opener the single menu offers no
  AI actions on (`offersAiActions`) is refused.
- **Check report status** (owner HUM-10, t1 `274e8b18`: msg `6aa1f2b4`
  "remove the right click analyse on the topic and card msg level, but add
  the check report status action", msg `3edb96f3` "add also the same action
  into the actions of the multicast selection board", msg `4fe9c3fe` "uder
  the AI actions button"). It replaces Analyse in `AI_ACTIONS`, so in every
  card menu and in this menu. Its instruction is read at the pick via `GET /v1/workspace/doctree/status-prompt`
  (`msg-ai-run.ts` `readPromptDoc`, `ai-prompt-doc.ts` `readStatusPromptDoc`,
  SPL-7642): first the reader's own workspace's Qto doc titled `Status check
  prompt - spool-hub (generic)` (`STATUS_PROMPT_DOC_TITLE`, under tenant RLS
  and `human_lock`); if none exists there (and the workspace is not the demo workspace), the
  instance admin workspace's unlocked copy (read server-side under operator
  scope); if that is missing too, a built-in default text. The post names
  the doc id and rev (as `instance admin Qto doc` on operator fallback), or
  `"built-in"` for the built-in default; an edit of the doc changes the prompt
  with no deploy. Two copies in one workspace (`409 prompt_ambiguous`), no
  access or an empty own doc (`422 prompt_empty`) still post nothing and show
  "The status check prompt could not be read from its Qto doc. Nothing was
  posted."
  (`feed.msg_menu.ai_prompt_missing`, beside the `feed.msg_menu.ai.*`
  labels so the first screen's core catalogue leaves it to the second one:
  ci_home_gzip_kb stays at 352.1). The bar reads the doc once per run;
  a failed read posts in no topic and keeps the selection.
- **Mark as read** (SPL-9447; owner HUM-10, t1 `5d3f3e22` msg `68d36b37`:
  "both the single action for a discussion and the multiple set action for
  marking the discussion as read - the same way the emails are marked as
  read in gmail"). The bar's first action on a desktop and a phone, and on
  a phone always on screen without a swipe (`first`, 7.1.6; SPL-9743, owner
  HUM-10, t1 `894d83a8` msg `089cac8a`: "First in the bar when discussions
  are ticked, always visible without a swipe"; test
  `tests/e2e/topic-select-read-first.test.mjs`, 390 and 360 px)
  (`composables/useTopicBulkRead.ts`), also `local`. It makes no call per topic: it writes the mark opening a topic
  writes (`t:<task_id>`, its reply total; `utils/topic-mark-read.ts`) for all
  ticked topics at once and sends them with `PUT /v1/me/reads`, at most 200
  marks a write, one write after another (`utils/read-sync.mjs` `pushAll`).
  A topic with nothing new is skipped and counted. The reply total of a topic
  the page has not loaded ("Select all N matching" under a title filter) is
  read from the topic list, `GET /v1/view/topics?channel=<id>&limit=200`, its
  rows' `count` less the opening message; a topic whose total cannot be read
  stays ticked and is named. The card menu has the same action for one topic,
  while its card shows something new (`utils/msg-menu.mjs` `unread`).
- **Local.** These four run in the WUI on the single action's own calls,
  so each registers with `local: true` and a `topic_select` frame never
  names it (the hub knows only `multicast`, 7.1.2).
- **Calls.** One per topic, at most `BULK_PARALLEL` at once
  (`utils/issues-bulk.ts` `runBulk`, through `useTopicSelect` `runEach`),
  each on the topic's opening card as the card menu does
  (`useCardTopicActions.ts`): Archive `archiveTopic(card, true)`, Delete
  `deleteTopic(card)`. The hub re-checks each one (the same 403 / 404 /
  409 as the single action); a refused topic stays ticked, the others
  leave the selection, and the bar's result line reads "Done: k of n"
  with the refused titles. Copy link writes each topic's `/t/<task_id>`
  link to the clipboard, one per line.
- **Delete confirm.** `TopicBulkDeleteDialog.vue` names the count, says
  it cannot be undone and offers Archive instead, as `TopicDeleteDialog.vue`
  does; Cancel keeps the selection.
- **Count.** A run with no refusal empties the selection and the bar
  goes, so the shell's snackbar (`TopicBulkToast.vue`, no Undo) says
  "Archived: n of n", "Deleted: n of n", "Copied n links" or, for an AI action, "Done: n of n.". A bulk
  Archive has no Undo; the Archive page restores the topics.
- **Test.** `csi-spl-wui/tests/e2e/topic-select-bulk.test.mjs` (1280x800,
  the mock): the button order, Copy link's clipboard, Archive with one
  refused topic, Delete's Cancel and Delete, AI actions -> Check report
  status posting the Qto doc's text in each topic.

#### 7.1.9 Free up resources, Close lane, Close and Discard (SPL-7064)

Owner HUM-10, t1 `9eef3919`: "basically all of the actions which are on the
single topic right click menu, which do not require furhter interaction,
such as, close lane, archive, close, disgard" (msg `0783271e`), "A — New
lane: build them for one topic and in bulk" (poll `6b996ccc`, msg
`1dc95ac8`), and "there should be also an explicit - free-up resources,
which basiclly means that wheterver there is an opened agent it will be
prompted to stop and save the discussino, but exit immediately and if he
is not within a reasonable time - killed" (msg `2f513dab`). Definitions 1
and 2: GO of the dispatch holder (msg `cc8d190f`); 3 and 4: the owner's
answer to form `2aa904ee` (msg `be784a9c`).

1. **Free up resources** (built). Every agent working on the topic is told
   to save and exit now, and is closed if it has not after a bounded wait.
   The topic stays open; nothing is paused, nothing resumes.
   - Hub: `PUT /v1/topics/{task_id}/free`, body `{}` or
     `{"scope": "all" | "lanes"}` (default `all`), behind the pause's doors
     (`topic_pause.go`): a member session, billing, notes.send; the lobby
     409 `lobby_task`; the read door 404; "Who can archive topics" 403
     `not_allowed`; an archived topic 409 `topic_archived`. Answer 200
     `{task_id, scope, requested_at, requested_by}`. A repeat stores a new
     request (a fresh window).
   - Store: `topic_free_requests` (tenant, task, scope, requested_by,
     requested_at), one row per topic, overwritten by the next request;
     RLS as `topic_pauses`. The hub touches no issue.
   - Box: the read the pause already uses (`spool lane --paused --box`,
     `lane_op paused`, `box_lane_paused.go`) also answers the live lanes of
     a topic that is NOT paused and has a request younger than 30 minutes
     (twice the drain), each row with `topic_free_at`, `topic_free_by`,
     `topic_free_scope` and no `topic_paused_at`. `do_spl_paused_seats_free`
     (spec 179 3.3.2) frees them with its own verdict, free and drain: a
     lane at a safe point ends its issue `onhold` with the reason
     "resources freed by <by> at <at>" and is closed and retired; a busy or
     dirty one is snapshotted (`do_spl_lane_wip_push`) and gets ONE note
     starting `FREED` (the `/exit-clean` gate takes it as it takes
     `PAUSED`), then after `PAUSED_DRAIN_MAX_MIN` (15) it is snapshotted
     again and closed; a running push or pre-push is never cut. No
     `paused-lanes.tsv` row is written, so nothing resumes. Role seats,
     workspace-wide and multi-topic seats and a lane spawned after the
     request stay. `tmux-close-window.sh` records such an exit `paused`,
     never `fail:F3`. Test: `csi-spl-orc/src/bash/tests/spl-paused-seats-free-up.tst.sh`.
   - Visible: one notice post in the topic, as the pause's (spec 179 6.2).
   - Order: the box code lands before the hub that answers free rows, so
     no box reads a free row as a pause (which would write a Resume row).
2. **Close lane** (built): Free up resources with `scope: "lanes"`: the
   task and review lanes only; a standing seat of the topic (brief heading
   `# ... standing ... seat`) is skipped.
3. **Close** (hub built; owner form `2aa904ee`, answer msg `be784a9c`: A,
   no new state). Close = Archive + Free up resources now.
   `PUT /v1/topics/{task_id}/close`, no body (`topic_close.go`): Free up's
   doors except the paused one (an archive lifts a pause), plus 409
   `issue_topic` (an issue's discussion is archived with its issue, as the
   archive route refuses it). It stores a Free up request (scope `all`)
   with one notice "Discussion closed (archived) by @<by>", then archives
   the opening card with everything an archive does (`archiveCard` in
   `topic_archive.go`: the pause lifted, the loops paused, the open linked
   issues diss). Answer 200 `{task_id, act, scope, requested_at,
   requested_by, declined: 0, archived_at}`; a second Close is 409
   `topic_archived`.
4. **Discard** (hub built; same answer: as proposed).
   `PUT /v1/topics/{task_id}/discard`: first every ask of the operator
   workspace whose discussion is the topic, in state open, queued or
   paused (a queued ask its topic's pause or archive parked, rdb 0346,
   SPL-7075) and not an OD pool job (`store.DiscardableAsks`, fleets from
   `FleetsWithDiscussionAsks`), is declined with "discussion discarded by
   <by>" (an acked ask, held by its orchestrator, stays; one another
   writer closed first is skipped), then Close. `declined` counts them.
   Only the operator workspace's own topic, or a caller who owns the
   operator workspace, declines its asks (`discardOperatorTenant`, the
   rule of the priority chooser's operator copy; R7 W1): anyone else's
   Discard closes the topic with `declined: 0`.
   A store error before the archive answers 500 and archives nothing.

- **Menu**: a topic card, desktop, after Pause agents: **Free up
  resources** (shortcut `Shift + F` on a focused/selected live topic card,
  `⇧F` hint in the menu and listed in the keyboard shortcuts help,
  SPL-7655; in the right panel, with a reply selected, the focus elsewhere
  in the panel or the panel itself selected, `Shift + F` frees that panel's
  whole discussion: it runs the panel's opening card's item under that
  card's gate, `msg-shortcuts-dispatch.mjs` `paneTopicItem`, SPL-9128,
  owner t1 `b03670ea` msg `134238fe`) and **Close lanes**, disabled with the pause's reason for a
  viewer the archive setting does not allow, absent while the topic is
  paused (the pause already frees it); then **Close** and **Discard**,
  offered while paused too (`topic-free.mjs` `freeMenuItems`,
  `closeMenuItems`). Close and Discard ask once (`TopicCloseConfirm.vue`).
- **First download**: none of it adds to ci_home_gzip_kb past the bar's
  button label. `MessageMenu.vue` adds the four entries (`withFreeItems`)
  once their strings are merged (`FREE_READY_KEY`, the second catalogue,
  in place a few seconds after load), not `msg-menu.mjs`, so
  the palette never offers them; `msg-shortcuts.mjs` gates `Shift + F`
  (`topic-free`) on `topic-pause` being offered (same live/allowed gate)
  without importing `topic-free.mjs`, so `topic-free.mjs`, the done
  and refusal lines (`topic-free-notice.mjs`) and the confirm are on
  demand (`i18n-first-screen.mjs`); the card or the bar that asks mounts
  the confirm, not the shell. Measured on a mock generate (box node
  20.20.2, n=1): 360 566 B, against 360 588 to 360 595 B for three cached
  master bundles; 352.9 KB before this.
- **Bulk**: one bar button **Free up**, after AI actions, opens a menu with
  the same four (`TopicBulkFreeMenu.vue`; one button, as AI actions, so
  the phone's one-row bar fits). A pick runs per topic through `runEach`
  (`BULK_PARALLEL`); a topic the hub refuses stays ticked and is counted
  in the result line. Close and Discard are confirmed once with the count.
- **Test**: `csi-spl-wui/tests/e2e/topic-free.test.mjs` (one topic and the
  bar, all four), `csi-spl-wui/tests/unit/topic-free.test.mjs`.

## 8. Related specs

### 8.1 Spec 185 (forward), where multicast differs

Both post into existing topics over the `send` frame, keep every check of
`wuiSend` and store a hub-only marker column (`fwd_of`, `mc_id`). They
differ:

| | forward (185) | multicast (186) |
|---|---|---|
| the text | someone's card, copied by the hub from `forward_of` | the author's own, in the frame |
| targets | one | the select phase's selection: ticks plus title patterns, `*` = all (4.1, 4.2) |
| @mentions in the body | not read (185 Q6) | read as the author's own (Q5 NRM) |
| after-store notes | skipped (185 7.1.3) | run per copy |
| widening confirm | yes, a DM or members-only source | none: the author already writes there |
| DM targets | per 185 | none (Q8 CHN) |

A later lane may share one helper for "the target topic must exist and be
readable" (185's `forward_no_topic`, 186's `multicast_no_topic`); whichever
lands first owns it, the other calls it.

### 8.2 Spec 182 (topic loop prompt)

182 repeats a prompt in time inside one topic; multicast sends one prompt
across topics once. Q10 CMP joins them: the multicast loop (4.8, M10,
7.1.7) is a 182 loop with `targets`. A copy of a one-off multicast is a
normal post in its topic, so a loop there whose triggers include a human
post fires on it as on any post.

### 8.3 Spec 153 (the Queue tab's priority), the select phase's second user

Owner addendum (t1 `906c1b28`, msg `ae2caeb2`, section 0): the topic
multi-select is built once. Spec 153 3.22
([153 3.22](../153-monitoring-lanes-tab/spec.md), "The Queue tab:
requests and plans, priority, drag, resources, and why it slows") sets a
discussion's priority one topic at a time (3.22.6, "On a lane": the
chooser writes that topic's priority). Its bulk form is the select phase's
second action, **Set priority**: it registers with the bar of 7.1.6,
opens 153's 1..5 chooser once, and writes each selected topic's priority
with 153's own route and permission (`runBulk`, 3.6). Its permission
filter in `topic_select` is 153's to define (an `action` value of its
own, 7.1.2). Spec 153's Q1-Q12 plan reuses M3 and adds no second topic
multi-select; its row that needs it waits on M3. This spec defines only
the shared part; the priority action, its route and its tests are 153's.

## 9. Not in this spec

- Targets in another workspace (the socket is bound to one tenant).
- DM topics as targets (Q8 CHN).
- A multicast from an agent, the box socket or the `spool` CLI.
- Editing or deleting all copies at once: each copy is edited or deleted on
  its own card, as today.
- Multicasting an existing card (that is a forward, spec 185).
- A view that gathers the copies and their replies (Q4 OWN).

## 10. Versions

| version | sha | what |
|---|---|---|
| v0.1 | `83295f6d1` | first draft, questions Q1-Q11 |
| v0.2 | `b53947cee` | the spec review's W1-W6 and N1 |
| v0.3 | `a86daa6c5` | the owner's answers Q1-Q11 (form `e864b1cb`, msgs `dcf298b8`, `1b95d0ec`) |
| v0.4 | `cbbc11996` | the v0.3 review (c-240, msg `9598398d`); R2 and R3 to the owner (form `a07226d8`) |
| v0.5 | `31b583afe` | R2 QTA, R3 ATT (msg `ee9b2558`); the v0.4 review's N1, N2 |
| v0.6 | this commit | S1: select, then Multicast (msgs `5fdfff6c`, `656b2576`, `4b3833e7`; addendum `ae2caeb2`) |
| v0.7 | SPL-6741 | 4.9: the Omnibox's send multicasts to the selection when 2+ are ticked (msg `f0a3b378`) |
| v0.8 | SPL-6983 | 7.1.8: the bar's Archive, Copy link and Delete (t1 `7058517f`, msgs `0783271e`, `db6305d6`, `918addfb`); AI actions (poll `6b996ccc`, msg `1dc95ac8`) |
| v0.9 | SPL-7082 | 7.1.8: Check report status replaces Analyse, its prompt read from a Qto doc (t1 `274e8b18`, msgs `6aa1f2b4`, `3edb96f3`, `4fe9c3fe`); its refusal key `feed.msg_menu.ai_prompt_missing` stays out of core, and blank starter headings refuse (R7) |
| v0.10 | SPL-7064 | 7.1.9: Free up resources, Close lane, Close and Discard, one topic and bulk (msgs `2f513dab`, `cc8d190f`; form `2aa904ee`, answer `be784a9c`) |
| v0.11 | SPL-7064 | 7.1.9: Discard declines the operator workspace's asks only for its own topic or its owner (R7 W1, a-144) |
| v0.12 | SPL-7064 | 7.1.9: Discard declines a paused ask too (the queued ask its topic's pause or archive parks since rdb 0346, SPL-7075) |
| v0.13 | SPL-7655 | 7.1.9: `Shift + F` runs Free up resources on the focused/selected live topic card (owner t1 `1d86cdd8` msg `0e42a9f1`), with `⇧F` menu hint and help list entry; `topic-free.mjs` stays off the first download |
| v0.14 | SPL-9128 | 7.1.9: `Shift + F` in the right panel frees that panel's whole discussion, from a reply or with the panel selected (owner t1 `b03670ea` msg `134238fe`); the middle pane and every guard unchanged |
| v0.15 | SPL-9447 | 7.1.8: Mark as read, on the bar and in the card menu (owner t1 `5d3f3e22` msg `68d36b37`) |
| v0.16 | SPL-9743 | 7.1.6, 7.1.8, 4.6: Mark as read is the bar's first action and stays on screen on a phone (owner t1 `894d83a8` msg `089cac8a`) |

### 10.1 Changes in v0.6

- Section 0 and 1: the owner's 2026-11-24 words; R3 ATT, msg `fe3ced5e`
  (phone long press) and msg `afc6f1d7` (desktop control) recorded as
  superseded history; decision S1 added; Q1 and Q11 read through S1.
- Terms: select phase, selection, selection bar.
- 3.4: the topic lists that exist (the Topics page is gone; a channel's
  topic list; Monitoring -> Topics) and the card's gestures. New 3.6: the
  issues list's multi-select, cited on `387370a79`, as the model.
- 4.1 rewritten: step 1 the select phase (ticks, criteria, Select by
  title), step 2 the Multicast button and its dialog. 4.2: patterns are
  resolved by `topic_select`, scope per action. 4.3, 4.4: the dialog, not
  the composer. 4.6 rewritten: the phone selects through the card menu,
  the bar on top, the dialog as a full-screen sheet; the dock untouched.
  4.8: the loop dialog takes the selection and the pattern field.
- 5: G3 is the two frames, G4 the shared select phase, new G9 the
  Multicast action.
- 6: M3 is now the shared select phase (no composer change, no Attach
  sheet, the three phone Attach e2e tests untouched); new M11 the
  Multicast dialog and send; M4 adds `topic_select` and the action's
  permission filter; M7's cells select in two channels and on a phone
  through the card menu; M8, M9, M10 follow.
- 7.1.2: the resolver moves to `topic_select` / `topic_selected`
  (`resolveTopicSelector`, an `action` field); `multicast_check` names
  task ids only; `multicast_bad_pattern` is renamed
  `topic_select_bad_pattern`. 7.1.4: `topic_select.*` and `multicast.*`
  keys replace `composer.multicast*` and `composer.attach_files`. 7.1.6:
  the picker becomes the shared select phase.
- 8.1: targets come from the selection. New 8.3: spec 153's priority as
  the select phase's second action.

## 11. Open questions for the dispatch holder (to ask the owner as a form)

This lane did not guess these; the text above takes the first reading
named in each, so a different answer changes only the cited spots.

- **H1. Which lists?** "The topics list view or the channels view" (msg
  `5fdfff6c`): the Topics page was removed (msg `a78e06c8`). This spec
  reads the topics list view as Monitoring -> Topics (spec 153 3.10) and
  the channels view as a channel's topic list. Alternative: a channel's
  topic list only (Monitoring -> Topics lists only topics with lane
  activity, across workspaces). Spots: 4.1 step 1 item 1, 7.1.6, M3.
- **H2. Does the selection survive moving between channels?** The issues
  list clears it on a filter change (3.6). This spec keeps it across
  channel pages of one workspace, so one multicast can reach several
  channels (msg `f7782824`, "multiple channels"). Alternative: one
  channel's list at a time, several channels only by Select by title.
  Spots: 4.1 step 1 item 3, 4.6, 7.1.6.
- **H3. Desktop boxes: always, or on hover until the first tick?** The
  issues list shows them always. This spec shows them on hover and focus
  until one topic is ticked, so the feed reads as today. Spot: 4.1 step 1
  item 2.
- **H4. Phone: how does selecting start?** This spec adds "Select" to the
  card menu (long press or right swipe); then taps toggle and the swipes
  pause. Alternative: a box on every card always, as issues on a phone.
  Spot: 4.6.
- **H5. Where is the prompt written?** This spec writes it in the
  Multicast dialog's own composer (the holder's reading: the button "opens
  the prompt for the selected topics"). Alternative: while topics are
  selected, the page composer's play button reads "Send to n topics" and
  multicasts. Spots: 4.1 step 2, M11.
