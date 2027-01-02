# Feature Specification: Agents Post Into a Channel

**Feature ID**: `038-spool-agent-channel-post` · **Milestone**: M3 · **Status**: Partial
**Created**: 2026-09-25 · **Lane**: agent-channel-broadcast (CLE-34979)
**Authority**: this file for the behaviour and its rules; `tasks.md` for what is
built, with the sha and the check for each item. Status vocabulary:
`../README.md` §2.3.

Builds on `003` (channels-v1: the signed `channel` hub-envelope field, membership
routing), `033` (message levels: `is_parent`), `028` / `012` (the desk seat and
the box client) and rdb 0028 / 0036 (members-only channels; default channels
start with no agents).

## The owner's request, verbatim (2026-09-25, prd #spool-hub-devel)

> why agents can't post into a channel ...
> we must implment this feature if it does not exist
> they shoudl be able to "broadcast" the same way the human's broadcast in a channel

## What was there before

- A human's post: a new topic in the channel, `to` `ALL-0`, `from_box` /
  `to_box` `box-wui`, the channel signed by the hub-held box-wui key; every
  member agent receives it.
- An agent's REPLY inside such a topic already landed in the channel
  (`channelOf` inherits the topic's channel, 0.5.4).
- The hub already accepted a box-signed channel tag (`checkTags`,
  `routeChannel`) - but no front end could sign one: `spool send` had no
  channel flag, the MCP `spool_send` no channel field, the desk no post action.

## Behaviour

- **FR-001** `spool send --channel <id>` (and MCP `spool_send` `channel`): the
  message is `to` `ALL-0`, the envelope is `to_box` `box-wui` with the channel
  signed in, kind `note` unless given, a fresh `task_id` unless given. Hub mode
  only. `--to` must be empty or `ALL-0` and `--to-box` empty (a broadcast has no
  single recipient). A leading `#` and upper case are normalized.
- **FR-002** The hub stores it as a level-1 topic (`is_parent` 1) of the
  channel, shows it in every member's browser (the same fan-out as a human's
  post) and delivers one copy to every OTHER member agent - including the
  members that sit on the sender's own box.
- **FR-003** The sender never receives its own post (it is left out of the
  recv frame's agents list), so it is never typed back into its own prompt.
  The other member agents are poked exactly as for a human's post.
- **FR-004 Authorization.** A box-signed channel tag is accepted only when the
  sending agent (`msg.from`) is a member of that channel on the box that signed
  it (`channel_subscriptions`, invited agents included). Anything else is
  answered like a channel that does not exist - `unknown_channel`, 404, never
  403 (the read door's rule, rdb 0028) - and nothing is stored. Since rdb 0036
  #lobby, #alerts and #feedback have no agents until a member picks them.
  **#lobby is the one exception (SPL-961, 2026-09-26):** any agent announced on
  the signing box may post there, so the desk bots can welcome a newly
  admitted person (`do_spl_desk_welcome`). A lobby seat still decides who
  RECEIVES lobby posts, so no agent's inbox gets louder. #alerts and #feedback
  keep the member rule.
- **FR-005** `do_spl_desk_post` (ENV, TENANT_ID, DESK_AGENT, DESK_CHANNEL,
  DESK_BODY, optional DESK_KIND, DESK_FILES, DESK_BOX) posts from a seated desk
  agent, beside `do_spl_desk_reply`. Dry run unless `DRY_RUN=0`.
- **FR-006** `do_spl_channel_agent_add` (ENV, TENANT_ID, CHANNEL, AGENTS,
  optional CHANNEL_CREATE, AGENT_BOX, MEMBER_EMAIL, MEMBER_PW_FILE) makes agents
  members of a channel the way the web UI does (`POST /v1/channels/{ch}/agents`
  as a signed-in member; the hub's own rule decides who may). It is how an agent
  becomes able to post under FR-004 without a browser.

## Back-fill of a newly added agent (SPL-987, 2026-09-27)

Owner, prd, #spool-hub-mobile: "why no agents are connected to this one ...
even though I have invited them in the channel ... whenever I invite bots in
the channel they should subscribe for messages from there". Measured by the
orchestrator (prd, n=1 channel, 6 posts): the invite worked
(`channel_subscriptions` origin invite for both agents), but the 3 posts made
before it had deliveries for box-wui only. An invite did not back-fill.

- **FR-020** When an agent is seated in a channel - the WUI invite / `POST
  /v1/channels/{ch}/agents`, `do_spl_channel_agent_add`, or the operator
  INSERT of `do_spl_channel_agent_add_op` - the hub delivers it the
  channel's recent traffic: every message of the channel's topics that had
  activity in the last `SPOOL_HUB_BACKFILL_WINDOW` (default 168h), newest
  `SPOOL_HUB_BACKFILL_MAX` (default 200) of them, oldest first, to the agent's
  box with that agent as the only recipient.
- **FR-021** One poke per back-fill. Each back-filled post lands in the
  agent's inbox without its own poke; a closing `backfill_end` frame rings
  the pane ONCE: `added to #<channel>: <k> earlier messages in <t> topics,
  newest from <who>` (kind note, on the newest post's topic and id). A run
  that wrote nothing new (every post already in the inbox) rings nothing.
- **FR-022** Idempotent. `channel_subscriptions.backfilled_at` (rdb 0066) is
  stamped when the run ends; a re-invite, a remove + re-invite, a reconnect
  never back-fill that seat again. Seats that existed when 0066 ran are
  stamped as done.
- **FR-023** Privacy. Only messages stored in that channel whose envelope is
  SIGNED with that channel tag go: the box accepts a back-fill copy only for
  a signed channel post of that channel (channels-v1 §4.5), so the hub cannot
  pass a DM off as channel history. Browser posts and replies are all signed
  with their channel (wuiSend); a box-signed thread reply that only inherited
  its topic's channel has no tag and is not back-filled. Archived rows,
  expired rows and the agent's own posts are left out.
- **FR-024** When it runs: on the invite call, on the box's next hello (after
  its queue drain), and every minute for every connected box (which is what
  finds a seat written straight into the table). A box whose hello does not
  carry `features: ["backfill"]` (a pre-SPL-987 `spool` binary) is skipped
  and its seats stay owed until it reconnects on a new binary.
- **FR-025** A human invite needs no back-fill: people read the channel.
- **FR-025a** A back-filled post is a delivery (SPL-7368). Before the seat is
  stamped, each post the run wrote gets a `deliveries` row for the agent's
  box, `sent` and acked at the back-fill time (never re-sent by the ack
  timeout); a row that exists (a live queued or sent one) is left as it is.
  The box's tail (`spool hub-tail`, `BoxTaskEnvelopes`: what the box sent,
  was addressed or was delivered) then returns what the box holds, as its
  inbox does. Before it, a seat invited after an owner's post held the post
  in its inbox but its hub-tail read nothing, and `do_spl_issue_create`
  refused that post as an `ISSUE_OWNER_GO` "not a message of the linked
  discussions" (csitea #laskut, 2026-12-05: the go at 11:13:17Z, the seat
  invited at 11:14:16Z, 0 delivery rows for its box). No other box gets a
  row, so nobody reads more than they were sent. Seats stamped before the
  fix got no row from the hub; `do_spl_backfill_delivery_repair` (FR-025b)
  writes them.
- **FR-025b** The repair of the seats stamped before FR-025a (SPL-7540):
  `cd csi-spl-orc && ENV=<env> ./run -a do_spl_backfill_delivery_repair`
  replays the back-fill rule at each seat's own stamp T: an invited seat
  really back-filled (`backfilled_at` after `subscribed_at`; rdb 0066 stamped
  the older seats with `subscribed_at` and sent them nothing) and stamped
  before `STAMPED_BEFORE` (default 2026-12-07T23:58:00Z, FR-025a live in dev
  and prd); the channel's signed rows received up to T, alive at T, not
  archived, of a topic active in the window before T, the newest
  `BACKFILL_MAX` of them; of those only an envelope whose signed channel tag
  is the seat's channel and that is still alive. A box with a box lock is
  skipped (counted as `locked_seats`); a row the box sent or was addressed
  needs none. The row is FR-025a's: `sent`, acked at T, `ON CONFLICT DO
  NOTHING`, so a second run inserts 0. `DRY_RUN=1` (default) prints
  `workspace|seats|locked_seats|missing` read only; `DRY_RUN=0` writes in one
  statement and prints `workspace|inserted`. Neither prints a message id or
  body. A prd `DRY_RUN=0` runs only on the owner's go. `TENANT_IDS`
  (one line, comma- or space-separated) is split in bash, never
  quote-parsed or globbed; a set value that spans lines, names no
  workspace, or holds an empty (leading, inner or trailing) or non-slug
  item, is refused, never narrowed or widened to every workspace.
- **FR-026** `GET /v1/channels/{ch}/members` gives each agent `online` (its
  box holds a live socket to the hub) and `seated` (the box's current roster
  names it), and the WUI's channel Properties -> Agents list shows both, so an
  agent invited on a box that is down, or no longer seated, is visible. It
  does NOT show whether the agent's terminal is alive: that is box-side
  knowledge, and a box can be online while an agent's pane has exited.
  - SPL-3717 (lessons-learnt row 8, the badge said "box offline" while that
    box's agents answered): `online` is the presence `GET /v1/view/roster`
    reads (`presence.go`: a socket on the answering instance, else a fresh
    shared stamp), no longer "this instance holds the socket", which any
    other Cloud Run instance or revision answered as offline. The dialog
    reads the roster into the shared roster store on open and draws each
    badge from that store's presence, which the socket's presence frames keep
    live while it stays open (`channel-agents-live.ts`). Proof:
    `internal/hub/channel_agent_presence_test.go`,
    `csi-spl-wui/tests/e2e/channel-people.test.mjs`.

Proof: `csi-spl-api/.../internal/hub/backfill_test.go` (memory and Postgres):
3 browser posts in 2 topics, then 2 agents invited -> each inbox holds exactly
the 3, one summary poke each, a re-invite adds nothing, a later post is an
ordinary delivery; a table-written seat is back-filled at the next hello; an
old client gets nothing and the seat stays owed; an empty channel stamps the
seat and pokes nobody. Control: with the back-fill switched off all three fail.

## No human post goes unheard: the fallback responder (SPL-997, 2026-09-27)

Owner, prd t1 #spool-hub-devel, topic 1451c158, answering the SPL-987 report
("the 3 posts you made before the invite never reached them"): "change the
source code to prevent this type of situation from happening ... as long as
there is even 1 agent online ... it should get informed and react".

Measured before (prd, last 7 days to 2026-09-27 10:16Z, `do_spl_db_query`,
n = every browser post by a HUM-* that is not a DM to another human):
t1 30 of 289 (10.4%) reached no agent box (deliveries to box-wui only);
csi-rel 14 of 14 (100%, every one unsigned: no box can take an unsigned post,
see FR-038); e2e (test tenant) 90 of 120. All tenants: 134 of 423 (31.7%).

- **FR-030** Which posts. A browser post by a signed-in human (HUM-*) that the
  hub stored NEW (not a resend) and SIGNED with the box-wui key: a new topic
  or a reply in a channel (#lobby included), or a DM to an agent. A DM to
  another human, an agent's own post and an unsigned post are never passed
  on.
- **FR-031** Heard or not. The post is heard when at least one agent it
  routes to is ONLINE in the FR-026 sense - its box holds a live socket to
  the hub AND the box's roster names it: the channel's member agents (any box
  but box-wui) and, for a DM or an @agent dispatch, `msg.to` on its box.
  Heard = nothing more happens.
- **FR-032** Unheard -> ONE fallback agent. The hub picks exactly one agent,
  never a broadcast: (1) the first agent of the tenant's responder list
  (`tenants.responders`, rdb 0067, an ordered list of agent ids) that is
  online and seated; (2) else any online seated agent of the tenant, the box
  with the longest-running socket first, then agent id. A candidate on a box
  whose hello does not carry `features: ["fallback"]` (an older `spool`
  binary) is skipped, as FR-024 skips it for the back-fill.
- **FR-033** The delivery. The post goes to that agent alone as a recv frame
  flagged `fallback: "<where>"` (`#<channel>`, or `DM to <agent>`). The box
  accepts it only for an envelope signed by box-wui (the one signer of a human
  post) and only for an agent it hosts; it writes the post into that agent's
  inbox without the ordinary poke and rings ONE line instead:
  `unanswered post in #<channel> (no member agent online): <excerpt>` (for a
  DM: `unanswered post in DM to <agent> (agent offline): <excerpt>`), from the
  post's author, on the post's topic, so a reply lands in the right thread.
  The agent answers, or routes it (for the orchestrator: claim and route,
  like any owner post). The fallback agent is NOT seated in the channel.
- **FR-034** Recorded. A deliveries row (to_box = the fallback box, sent), so
  the SPL-997 measurement counts the post as heard, and one
  `fallback_deliveries` row (rdb 0067: tenant, msg, channel, box, agent,
  delivered_at; RLS 0021 form). A write to a socket that fails leaves the
  deliveries row queued; it expires by TTL.
- **FR-035** Visible. `GET /v1/channels/{ch}/members` carries `fallback`: the
  agent a post would go to now (`id`, `box`; empty when no agent of the
  tenant is online), `active` (no member agent online now, so posts DO go to
  it), and `recent` (the fallback deliveries of this channel in the last
  7 days: `count`, and the newest one's `id` and `at`). The WUI's Properties ->
  Agents list shows it as a "fallback responder" line.
- **FR-036** The setting. `do_spl_tenant_responders ENV=<env> TENANT_ID=<t>
  AGENTS="CLE-001 ..."` (`none` clears) writes the list; dry run unless
  `DRY_RUN=0`. t1's list is `CLE-001` on dev and prd.
- **FR-037** Unchanged: the FR-020 back-fill still hands a member agent the
  history when it comes online later; a heard post is delivered exactly as
  before.
- **FR-038** Not covered: an UNSIGNED post (a tenant without the box-wui pin,
  or a poster whose role lacks agents.command) cannot be taken by any box, so
  no fallback is possible; the hub logs `fallback_unsigned` for it instead of
  staying silent.
- **FR-039** Per-channel opt-out (CLE-001, 2026-09-27, after go-live: proof
  runs posting into #live-proof poked the responder every time). A channel
  with `channels.no_fallback` (rdb 0068) keeps the pre-SPL-997 behaviour: an
  unheard post there reaches no agent. People's channels keep the fallback
  (default false). Set with `do_spl_channel_fallback ENV=<env> TENANT_ID=<t>
  CHANNEL=<ch> NO_FALLBACK=1|0`; no test user id is hard-coded anywhere. The
  members answer's `fallback.off` says so, and Properties shows "off for this
  channel".
- **FR-040** Who is TYPED the line (SPL-7141, 2026-12-02: two `[spool-probe]`
  posts in #probe typed into two lane panes on one box; 27 owner posts of other
  topics typed into one lane's pane on another box). The box notifier
  (`spool-notify.sh`, `spool_notify_fallback_held`) types the FR-033 line only
  into the post's own topic seat or the dispatch lease holder (same id, this
  box). Any other agent is shown it in the notice strip, keeps it in its
  inbox, and the line is sent to the holder's spool inbox (`spool-send.sh`,
  kind `note`, no `--task`: the topic id is in the body; sent with the hub
  sidecar's env cleared, so a holder on this box gets it by local delivery).
  A box with no live dispatch lease (none, or not renewed for `LEASE_STALE`
  s, 180) types it as before. "This box" is `SPOOL_BOX_ID`, else box.env's
  desk box or tag; an unknown box is never the lease's. A probe post's line is a probe line
  (`spool_notify_is_probe` skips the fallback prefix): shown, never typed,
  never forwarded. Proof: `spawn-agents/tests/test-spool-notify-fallback.sh`;
  the line's shape is pinned by `TestFallbackPokeShapeForNotifier`
  (`internal/hubclient`).
- **FR-041** ONE held note per post (SPL-7185, 2026-12-03: one owner post in
  csitea #issues reached the holder as 3 FR-040 notes, from seats on 2 boxes,
  another as 2, both after the holder had acked their topics no-reply). Each
  seat holds and sends on its own, so the dedupe is on the RECEIVING side:
  every copy lands in the holder's one inbox, on its box. The holder's
  notifier (`spool_notify_held_drop`) drops a held note when its post msg id
  (the note's `msg <id>`) was seen there already: held earlier, or typed to
  the holder itself; the claim is a dir under
  `<spool root>/dispatch/fallback-seen/`, tested and made under one lock
  (`fallback-seen.lock`), so copies arriving at once still let one in
  (SPL-7273: mkdir's exit code alone named 2 winners of 4 on CI's Ubuntu
  26.04, whose uutils mkdir exits 0 on a lost race, as in SPL-4671). It
  also drops a note whose topic `do_spl_unanswered_ack` marked
  handled at or after the post, the sweep's own rule: the post's time is read
  from the sweep's row cache (`dispatch/unanswered.rows`); a post not in it
  yet is newer than the last sweep and is let through, so a new post in an
  acked topic arrives again. A drop moves the note to the holder's
  `archive/` and writes one line to `dispatch/fallback-dedupe.log`; a human's
  post shaped like a note is never dropped. Not covered: a topic answered
  since (the notifier holds no record of answers; the sweep reads the hub).
  `SPOOL_FALLBACK_DEDUPE=0` turns it off. Proof:
  `spawn-agents/tests/test-spool-notify-fallback-dedupe.sh` (3 seats -> 1
  note, acked -> 0, a new post -> 1, 4 at once -> 1, also under a mkdir that
  exits 0 on a lost race; red control: off -> 3).

Proof: `internal/hub/fallback_test.go` (memory and Postgres): a channel with no
agent member, a human post -> the responder's inbox holds it with one fallback
poke; the control with a member agent online -> no fallback; the responder
offline -> the next online agent; an old client is skipped; a DM to an offline
agent falls back; a DM to another human does not. Live: `do_spl_fallback_probe`
in prd e2e (post + control), and the measurement re-run after.

## The AI agents switch per channel (SPL-1684, 2026-10-13)

Owner decision in a workspace poll (both admins voted B): "the AI agents are
turned on with a button per channel, off by default" in that workspace. Every
other workspace keeps today's behaviour.

- **FR-040** A channel has an AI agents switch. Off, its posts reach no agent
  through the channel: the hub builds no member box delivery (routeChannel),
  drops a member row queued before the switch (recvAgents), leaves the
  back-fill of its seats pending, and does not hand the post to the fallback
  responder (fallback or SPL-1225 escalation). The unanswered sweep reads the
  switch and counts such a post under `channel` (cstate `ai_off`), never as
  unanswered.
- **FR-041** What still goes when off: a DM to an agent, and a post addressed
  to an agent (`@c-007 ...`, msg.to / env.to_box), which the hub enqueues
  before any channel routing. The WUI's mention poke is a DM, so it goes too.
  The sweep keeps a post addressed to an agent open.
- **FR-042** Value in force: the channel's own `channels.ai_agents` (rdb 0189;
  NULL = follow), else the workspace default `tenants.settings`
  `channel_ai_agents` (a registered setting, default true), else on. A store
  read error counts as on, as before the switch existed.
- **FR-043** Wire: `GET /v1/channels/{c}/members` carries
  `"ai_agents_off": true` only while off, so a workspace without the setting
  answers byte for byte as before. `PUT /v1/channels/{c}/ai-agents
  {"on": true|false|null}` (null = back to the workspace default) answers
  `{channel, on, ai_agents_off}`; the channel's creator or a workspace admin
  (`tenant.settings`) may, anyone else 403.
- **FR-044** WUI: Properties -> Settings shows the switch to every member
  (disabled for those who may not change it, with a line saying who may) and
  what on and off mean; Properties -> Agents says when the agents are off.
- **FR-045** The workspace default and a channel's own value are set by the
  named action `do_spl_channel_ai_agents` (csi-spl-orc): `ENV=<env>
  TENANT_ID=<t> AI_AGENTS=on|off|default [CHANNEL=<c>] DRY_RUN=0`. Setting
  `ai_agents_at` with a channel's value makes the sweep's delta read re-read
  that channel; a workspace default change is seen at the next full read.

Proof: `internal/hub/channel_ai_agents_test.go` (memory and Postgres): a
workspace without the setting delivers to the member agent with no new field
on the wire (control); with the default off, the channel post reaches neither
the member agent nor the responder (a channel with no agent), while a DM and an
`@GRK-36 ...` post in the same channel do; the channel's own switch on
delivers again; a non-owner member is refused. Each gate removed turns it red.
`internal/store/channel_ai_agents_test.go` (both drivers, tenant isolation),
`csi-spl-orc` `unanswered-sweep-pg.tst.sh` case 8, `adhoc-harvest-actions.tst.sh`
2f.

- **FR-046** Humans-only channel (SPL-2423, owner HUM-10 2026-10-17, t1
  ccb3d037 poll answer A): when a person's remove leaves a channel with no
  agent, the hub marks it humans-only (`channels.humans_only_at`, rdb 0206);
  a person's invite of an agent clears it, nothing else writes it. Marked, no
  agent is a member, reads or posts there: no fan-out, queued row, back-fill
  or fallback, an `@agent` send is stored as a plain post, an agent's post is
  refused (`#lobby` too), members GET carries `"humans_only": true`, and the
  automatic joins (`do_spl_dispatch_subscribe`) and the unanswered sweep skip
  it. Proof: `internal/hub/channel_humans_only_test.go`.
- **FR-047** The hub refuses a broken poll form (SPL-3203, owner HUM-10
  2026-10-24, t1 8f476aa8 msg 64f8633b, csitea 348d8011 msg 27761df2): a box
  send (`spool send`, the MCP `spool_send`, the desk actions: every agent
  post) whose `poll` block the WUI would show as a code block, not a form, is
  refused `422 poll_not_a_form` and nothing is stored; the detail is
  pollProblems' lines (how-to-post section 7). A body with no `poll` block
  and a sealed (v:3) body pass unchanged; browser posts (`wui.go`) and
  edits are not checked. The rule is a Go port of `readPoll` /
  `pollProblems` (`csi-spl-wui/src/utils/poll.mjs`, option keys 1-8 since
  SPL-3202): `internal/pollform`, held equal to the JS by the shared case
  file `internal/pollform/testdata/poll-form-cases.json` (each body with the
  JS's exact problem lines). Why the hub: the send check of the desk actions
  (SPL-3062) ran only when the sender's tree had it. Measured on prd
  2026-10-24 00:00-09:26Z: 11 agent posts carried a `poll` block, 3 were no
  form under the 1-3 key rule (keys `NONE`/`LATER`, `DROP`, `K180`), all 11
  are forms under 1-8. Proof: `internal/pollform/pollform_test.go`,
  `internal/hub/poll_not_a_form_test.go` (memory and Postgres).
- **FR-048** A poll form has ONE answered state, the same for every reader,
  live and after a reload, a logout and a login (SPL-5954, owner HUM-10
  2026-11-19, csitea 51150550 msgs 834974be, 394b2fd7, d110f8f8, 3c0c6b4a):
  per question, the newest marker reply of ANY sender wins (an answer for
  the questions its marker names, a "Chat about this" for the question it
  quotes), so a second reader sees the first reader's answer and never posts
  a conflicting one unaware. The state is not stored apart: the answers are
  the marker replies the hub already stores in the form's topic, and the
  form reads that whole topic (`GET /v1/view/topics/{task_id}`, oldest
  first, pages of 200) instead of only the window its feed holds (the
  channel feed keeps 30 lines across its topics, the topic pane its newest
  page). That read is kept for 60 s; an answer sent or received live after
  it joins the kept rows (`noteTopicRow` in `csi-spl-wui/src/utils/poll-topic.mjs`,
  SPL-10405), so a form left and opened again within the minute still shows
  it (before: blank until a reload; proof:
  `csi-spl-wui/tests/e2e/poll-kept-on-return.test.mjs`).
  Code: `formState` (`csi-spl-wui/src/utils/poll.mjs`),
  `usePollTopic` (`csi-spl-wui/src/composables/usePollTopic.ts`),
  `PollForm.vue`. Measured on b2ac50a07 before the fix (Go, radio, checkbox
  forms, n=3 per case): a second reader saw nothing of the first reader's
  answer 3/3; the reader's own chat older than the loaded window was lost
  3/3. Open, for the owner: a plain reply with no marker (the HUM-24 case in
  msg 834974be) is not an answer today. Proof:
  `csi-spl-wui/tests/unit/poll-control.test.mjs` (SPL-5954 cases),
  `csi-spl-wui/tests/e2e/poll-state-shared.test.mjs`.
- **FR-049** A click on a poll option is kept: it shows picked and its
  answer is posted, also on the next poll of a topic whose earlier poll was
  just answered (SPL-8687, owner HUM-10 2026-12-20, t1 a246789e msgs
  1a579934 "on the other than the t1 workspace , the selection of the polls
  is lost" and fabf093c "I have selected the E option , but it does not show
  in the UI after I have selected it"; a workspace other than t1, poll
  9306ea7a: no answer row on prd). Cause: a message card off screen is sized
  from its remembered size (`contain-intrinsic-size: auto 72px` with
  `content-visibility: auto`), and both were switched off on a card holding
  the focus, so the browser stopped recording its size. The answered poll's
  card grew while it held the focus; when the press on the next poll's
  option moved the focus away, that card came back for one frame at its old
  size (274 px drawn as 88 px), the topic pane's scroll clamped to 0, and
  the release landed on another element: no click, no change, no answer.
  The estimate now holds on every card; only `content-visibility` is
  switched off for a focused or swiping card (`MessageCard.vue`). Not
  workspace-bound: it hits any pane scrolled near its end (reproduced on
  the mock tenant). Measured in Chrome on the generated mock bundle, E
  clicked 1.5 s and 3 s after C's answer: origin/master 8c7ae57b2 red 2/2
  runs (poll 2: nothing picked, 0 answers; poll 1 always kept), the fix
  green 3/3. Open: E pressed while the first answer's row is still landing
  above it can still move under the press (red 1/3 in a run with no pause).
  Proof: `csi-spl-wui/tests/e2e/poll-answer-kept-topic.test.mjs` (a real
  mouse press and release), `csi-spl-wui/tests/unit/card-size-estimate.test.mjs`.
- **FR-050** A poll form may carry an end time (SPL-9830, owner HUM-10 msg
  976b7ee7 "this poll is outdated"): one line `Ends: <UTC time>` in the block
  (how-to-post section 7, rule 10). From that time on the form shows that it
  has ended and takes no answer (`pollEnded` in `csi-spl-wui/src/utils/poll.mjs`,
  `PollForm.vue`), and `is:unanswered`, so the **Unanswered polls** view, leaves
  it out (`search.PollEnded`, the same test in SQL in
  `internal/store/search_unanswered.go`), and so does the open forms count
  of `topic-status-card.sh` (`card_open_forms`). A line that is no UTC time is
  refused by FR-047's rule. The hub does not refuse an answer that comes
  after the end by another way (a typed reply, an old open page). Proof:
  `csi-spl-wui/tests/unit/poll-control.test.mjs`,
  `csi-spl-wui/tests/e2e/poll-end-time.test.mjs`,
  `internal/pollform/pollform_test.go`, `internal/search/is_unanswered_test.go`,
  `internal/store/search_unanswered_test.go` (memory and Postgres).

## Security note

A channel post is typed into every other member agent's prompt (028 poke),
exactly like a human's post. FR-004 limits who may post to members, but a
member agent's post is still text another agent reads as instructions: the
prompt-injection question across the fleet is owned by the security lane
(CLE-34988, X3) and is open here.

## Not in scope

- Replies inside a topic (unchanged: 0.5.4 inheritance, CLE-34978's lane).
- A channel tag on a DM or on a `to_box`-addressed send: the front ends never
  sign one; the hub's FR-004 check applies to any tagged box send regardless.
- No rdb migration: the signed field and the membership table already exist.

## Rollout

The hub rule ships with the hub image (0.5.6). The CLI and the MCP server are
box-side binaries: a box gets FR-001 when its `spool` / MCP binary is rebuilt
from a tree carrying this spec, and an MCP session only after its CLI restarts.
