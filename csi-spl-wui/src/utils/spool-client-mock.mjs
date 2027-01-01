/**
 * The mock tenant's answers to the client's first-screen reads and its send
 * (NUXT_PUBLIC_USE_MOCK=1: lde and the e2e bundle). spool-client.mjs reaches
 * this module only through import(), so none of it rides the initial JS
 * (ci_initial_gzip_kb, 027 perf-budgets.json; the act-as-mock.mjs pattern).
 * `state` is the client's cloned mock data (mock-data.mjs); each function
 * reads or appends to it exactly as the inline branches did.
 */
import { belongsTo, isPublicChannel, normalizeChannelId } from './channel-feed.mjs'
import { mockDmPointers } from './dm-pointer.mjs'
import { isAgentId } from './agent-id.mjs'
import { noteBoxPins, topicBoxPins } from './topic-box-pin-state.mjs'
import { topicMessages, topicsFromMessages } from './view-api.mjs'
import { storageGetJson, storageSetJson } from './prefs.mjs'
import { mockReadFault } from './plain-error.mjs'
import { mentionedIds } from './notify.mjs'
import { mockBoxSendRefusal } from './box-lock.mjs'
import { TOPIC_PRIORITY_DEFAULT } from './topic-list-order.mjs'
import { LOOP_KEYS, loopBody, loopFormError } from './topic-loops.mjs'
import { pauseRefusal } from './topic-pause.mjs'
import { createMockIssues } from './issues.mjs'
import { ISSUES_CHANNEL_ID, issueOpeningRow, issueOpeningText, withOpening } from './issue-channel.mjs'
import { dedupeByMsgId, mentionsIssueKey } from './issue-comments.mjs'

/** The priorities set in this mock, over the e2e hook `spool.mock.priorities`
    = { <task_id>: 1..5 } (spec 189 B5: a channel that holds unread P1 cards). */
function mockPriorities(state) {
  const seeded = storageGetJson('spool.mock.priorities', null)
  return { ...(seeded && typeof seeded === 'object' ? seeded : {}), ...(state.priorities || {}) }
}

/** Spec 179 B6: the pauses in this mock, over the e2e hook `spool.mock.paused-topics`
    = { <task_id>: { paused_by, paused_at, pause_reason } }; a resume stores null. */
function mockPauses(state) {
  const seeded = storageGetJson('spool.mock.paused-topics', null)
  return { ...(seeded && typeof seeded === 'object' ? seeded : {}), ...(state.pauses || {}) }
}

/** SPL-7627: the mock's paused task ids, what its search answers to is:paused. */
export function mockPausedTaskIds(state) {
  return Object.entries(mockPauses(state)).filter(([, p]) => p).map(([id]) => id)
}

/** A topic's pause fields as the hub's read and list row carry them (spec 179 6.1). */
function mockPauseFields(state, id) {
  const p = mockPauses(state)[id]
  return p ? { paused: true, paused_by: String(p.paused_by || ''), paused_at: String(p.paused_at || ''), pause_reason: String(p.pause_reason || '') } : { paused: false }
}

/** The tags set in this mock, over the e2e hook `spool.mock.topic-tags`
    = { <task_id>: [<slug>, ...] } (spec 196 row T4). */
function mockTopicTags(state) {
  const seeded = storageGetJson('spool.mock.topic-tags', null)
  return { ...(seeded && typeof seeded === 'object' ? seeded : {}), ...(state.topicTags || {}) }
}

/** One topic's or issue's tags in this mock. */
export function mockTagsOf(state, taskId) {
  return mockTopicTags(state)[taskId] || []
}

/** The topic rows carrying EVERY tag of `tags` (spec 196 2.4: AND, channel topics only). */
function withEveryTag(topics, tagsOf, tags) {
  if (!tags.length) return topics
  return topics.filter((t) => t.channel && tags.every((g) => (tagsOf[t.task_id] || []).includes(g)))
}

/* SPL-9232 (spec 039, the default #issues channel): the mock tenant's live
   issues, the rows the hub lists as the #issues topics */
function mockIssueRows(state) {
  try {
    return state.issueBook ? state.issueBook((me) => createMockIssues({ me })).all() : []
  } catch {
    return []
  }
}

/** The opening row of an issue's topic, derived from the issue as the hub's topic read does. */
function mockIssueOpening(i) {
  return issueOpeningRow(i.task_id, { key: i.key, title: i.title, from: i.created_by, ts: i.created_at })
}

/** The opening of `taskId`'s topic when it is an issue's, live or archived (as store.IssueTopic), else null. */
function mockOpeningOf(state, taskId) {
  let rows = []
  try {
    rows = state.issueBook ? state.issueBook((me) => createMockIssues({ me })).all(true) : []
  } catch { rows = [] }
  const issue = rows.find((i) => i.task_id === taskId)
  return issue ? mockIssueOpening(issue) : null
}

/* a reply sent in the topic pane has its own task_id and names the topic as its parent */
const inIssueTopic = (m, id) => m.task_id === id || m.parent_task_id === id

/* the comments of the live issues: a comment of an archived issue is not listed */
function mockIssueComments(state, issues) {
  const live = new Set(issues.map((i) => i.task_id))
  return state.messages.filter((m) => m.channel === ISSUES_CHANNEL_ID && (live.has(m.task_id) || live.has(m.parent_task_id)))
}

/** GET /v1/view/topics?channel=issues over the mock: one row per live issue, newest activity first. */
export function mockIssueTopics(state) {
  const issues = mockIssueRows(state)
  const comments = mockIssueComments(state, issues)
  const rows = issues.map((i) => {
    const mine = comments.filter((m) => inIssueTopic(m, i.task_id))
    const last = mine.reduce((at, m) => (String(m.ts) > at ? String(m.ts) : at), String(i.updated_at || i.created_at || ''))
    return {
      task_id: i.task_id, parent_task_id: '', channel: ISSUES_CHANNEL_ID, subject: issueOpeningText(i.key, i.title),
      first_ts: i.created_at, last_ts: last, count: mine.length + 1, kinds: {},
      participants: [...new Set([i.created_by, ...mine.map((m) => m.from)])], issue_key: i.key, issue_title: i.title,
    }
  })
  return rows.sort((a, b) => (a.last_ts < b.last_ts ? 1 : a.last_ts > b.last_ts ? -1 : 0))
}

/** The #issues feed's rows: each live issue's opening and its comments, oldest first. */
function mockIssueFeed(state) {
  const issues = mockIssueRows(state)
  const rows = [...issues.map(mockIssueOpening), ...mockIssueComments(state, issues)]
  return rows.sort((a, b) => (String(a.ts) < String(b.ts) ? -1 : String(a.ts) > String(b.ts) ? 1 : 0))
}

/** view-v1 §4.3 over the mock messages: one row per topic, no server pages. */
export function mockListTopics(state, { limit = 50, channel, dm, peer, tags = [] } = {}) {
  if (channel === ISSUES_CHANNEL_ID) return { topics: mockIssueTopics(state).slice(0, limit), next: null }
  let rows = state.messages.slice()
  if (channel) rows = rows.filter((m) => m.channel === channel)
  else if (dm) rows = rows.filter((m) => !m.channel)
  if (peer) {
    const [id] = String(peer).split('@')
    rows = rows.filter((m) => m.from === id || m.to === id)
  }
  /* spec 150 B3: each row carries its priority, 3 when nobody set it */
  const prio = mockPriorities(state)
  const tagsOf = mockTopicTags(state)
  const topics = withEveryTag(topicsFromMessages(rows), tagsOf, Array.isArray(tags) ? tags : []).slice(0, limit)
    .map((t) => ({ ...t, priority: prio[t.task_id] || TOPIC_PRIORITY_DEFAULT, ...mockPauseFields(state, t.task_id), box_pins: mockBoxPinsOf(state, t.task_id), ...(tagsOf[t.task_id]?.length ? { tags: tagsOf[t.task_id].slice().sort() } : {}) }))
  return { topics, next: null }
}

/** GET /v1/view/topic-tags over the mock: each used tag's channel topics, most used first, then by slug. `others` = one slug per tagged object of the other kinds (?kinds=all). */
export function mockListTopicTags(state, others = []) {
  const tagsOf = mockTopicTags(state)
  const lines = new Map(topicsFromMessages(state.messages.filter((m) => m.channel)).map((t) => [t.task_id, t.count]))
  const topics = new Map()
  for (const [task, tags] of Object.entries(tagsOf)) {
    if (!lines.has(task)) continue
    for (const slug of tags) topics.set(slug, [...(topics.get(slug) || []), { task_id: task, count: lines.get(task) }])
  }
  /* SPL-8193: each row names its topics with their line counts, by task id (the hub's shape) */
  const rows = new Map([...topics].map(([slug, list]) => [slug, { slug, count: list.length, topics: list.sort((a, b) => (a.task_id < b.task_id ? -1 : 1)) }]))
  for (const slug of others) rows.set(slug, { slug, count: (rows.get(slug)?.count || 0) + 1 }) // an every-kind row names no topics
  const tags = [...rows.values()]
  tags.sort((a, b) => (b.count - a.count) || (a.slug < b.slug ? -1 : 1))
  return { tags }
}

/** Spec 212 M3: GET /v1/view/messages?tag= over the mock: the messages carrying any of `tags`, oldest first. */
export function mockListTaggedMessages(state, tags) {
  holdExtraMessages(state, true)
  const want = new Set((tags || []).map(String))
  const rows = state.messages.filter((m) => (m.tags || []).some((g) => want.has(g)))
  rows.sort((a, b) => String(a.ts).localeCompare(String(b.ts)) || String(a.msg_id).localeCompare(String(b.msg_id)))
  const titles = new Map(topicsFromMessages(state.messages).map((t) => [t.task_id, String(t.subject || '')]))
  return { messages: rows.map((m) => ({ ...m, topic_title: titles.get(m.task_id) || '', channel: m.channel || '' })), next: null }
}

/* the mock takes the slug the caller normalized (utils/topic-tags.ts); the
   hub's own rule is store.NormalizeTopicTag. 400 bad_tag on '' or a ',' */
function mockTagWrite(state, taskId, slug, change) {
  const s = String(slug ?? '')
  if (!s || s.includes(',')) throw Object.assign(new Error('spool 400 bad_tag'), { status: 400, token: 'bad_tag' })
  const opener = state.messages.find((m) => m.task_id === taskId)
  if (!opener) throw Object.assign(new Error('spool 404 not_found'), { status: 404, token: 'not_found' })
  if (!opener.channel) throw Object.assign(new Error('spool 409 not_a_topic'), { status: 409, token: 'not_a_topic' })
  const before = mockTopicTags(state)[taskId] || []
  const tags = change(before, s).slice().sort()
  state.topicTags = { ...(state.topicTags || {}), [taskId]: tags }
  return { task_id: taskId, channel: opener.channel, tags, set_by: state.me.id, set_at: new Date().toISOString() }
}

/** POST /v1/topics/{task_id}/tags over the mock: 400 too_many_tags past 10, an existing tag a no-op. */
export function mockAddTopicTag(state, taskId, slug) {
  const out = mockTagWrite(state, taskId, slug, (tags, s) => {
    if (tags.includes(s)) return tags
    if (tags.length >= 10) throw Object.assign(new Error('spool 400 too_many_tags'), { status: 400, token: 'too_many_tags' })
    return [...tags, s]
  })
  return { ...out, added: String(slug) }
}

/** DELETE /v1/topics/{task_id}/tags/{slug} over the mock. */
export function mockRemoveTopicTag(state, taskId, slug) {
  return { ...mockTagWrite(state, taskId, slug, (tags, s) => tags.filter((t) => t !== s)), removed: String(slug) }
}

/* SPL-7710: the hook rows (`spool.mock.extra-messages`) each mock state has
   already held. A row joins the feed ONCE: the delete takes it out of
   state.messages, and a read after that must not bring it back (it did: a
   refresh racing the confirm left msg-edit-empty's deleted row on screen). */
const extraSeen = new WeakMap()

/** Remember the hook rows the feed holds; with `add`, also add the ones it never held. */
function holdExtraMessages(state, add) {
  const extra = storageGetJson('spool.mock.extra-messages', [])
  if (!Array.isArray(extra) || !extra.length) return
  let seen = extraSeen.get(state)
  if (!seen) extraSeen.set(state, (seen = new Set()))
  const held = new Set(state.messages.map((m) => m.msg_id))
  for (const m of extra) {
    /* an archived card (archived_at) was filed under state.archived at boot */
    if (!m || !m.msg_id || m.archived_at || seen.has(m.msg_id)) continue
    if (held.has(m.msg_id)) seen.add(m.msg_id)
    else if (add) {
      seen.add(m.msg_id)
      state.messages.push(m)
    }
  }
}

/** view-v1 §4.4 over the mock messages, `order: 'desc'` paged by `before`. */
export function mockGetTopic(state, id, { limit = 200, after, order, before, viewToken } = {}) {
  mockReadFault('topic') // SPL-1839 e2e hook: `spool.mock.read-fault`
  holdExtraMessages(state, false)
  /* e2e hook (topic-view-door): `spool.mock.view-door` = { detail } stands in
     for a hub whose door this session does not open (view-v1 section 2): a
     401 view_door until a view token is set */
  const door = storageGetJson('spool.mock.view-door', null)
  if (door && !viewToken) throw Object.assign(new Error('spool 401 view_door'), { status: 401, token: 'view_door', detail: String(door.detail || '') })
  /* e2e hook (topic-moved-link): `spool.mock.moved-topics` = { <task_id>: <link> }
     stands in for the hub's 404 topic_moved of a moved channel's topic (spec 169 W5) */
  const moved = storageGetJson('spool.mock.moved-topics', null)
  if (moved && typeof moved[id] === 'string') return { task_id: id, messages: [], next: null, moved_to: moved[id] }
  /* t1 404cd808: the hub's topic read keeps the topic's own archived
     card (only the lobby feed hides archived rows), so the mock does too */
  const all = topicMessages([...state.messages, ...(state.archived || [])], id)
  /* t1 8fb802cd: the hub's archive stamp, as its own rule reads it */
  const arch = (state.archived || []).find((m) => m.archived_at && (m.msg_id === id || m.task_id === id))
  const stamp = arch && !after ? { archived_at: arch.archived_at, archived_by: arch.archived_by } : {}
  /* spec 150 B3: the hub's topic read carries its priority, 3 when nobody set it */
  stamp.priority = mockPriorities(state)[id] || TOPIC_PRIORITY_DEFAULT
  if (!after) Object.assign(stamp, mockPauseFields(state, id))
  /* spec 196 2.4: the hub's full topic read carries its tags, sorted; absent when untagged */
  const tags = after ? [] : mockTopicTags(state)[id] || []
  if (tags.length) stamp.tags = tags.slice().sort()
  /* SPL-9232: an issue's topic opens with its derived "<KEY> <title>" (not on an after= poll) */
  const opening = after ? null : mockOpeningOf(state, id)
  if (order !== 'desc') return withOpening({ task_id: id, messages: all, next: null, ...stamp }, opening, order)
  const desc = all.slice().reverse()
  const start = before ? desc.findIndex((m) => m.msg_id === before) + 1 : 0
  const page = desc.slice(start, start + limit)
  const more = start + limit < desc.length
  return withOpening({ task_id: id, messages: page, next: more && page.length ? page[page.length - 1].msg_id : null, ...stamp }, opening, order)
}

/* the source topic's title as the hub names it: the #issues topic's
   "<KEY> <title>", else the first line of the topic's first message */
function mockSourceTitle(state, taskId) {
  const issue = mockIssueRows(state).find((i) => i.task_id === taskId)
  if (issue) return issueOpeningText(issue.key, issue.title)
  const first = topicMessages(state.messages, taskId)[0]
  return first ? String(first.body || '').split('\n')[0].slice(0, 120) : ''
}

/**
 * GET /v1/issues/{ref}/comments over the mock (spec 212 5.1, SPL-9441): the
 * issue topic's messages and every other message naming the issue's key,
 * each msg_id once (the native comment kept), oldest first; `order: 'desc'`
 * the newest `limit`, newest first, as the hub. An archived message is not in
 * state.messages, so it is never mirrored.
 */
export function mockIssueCommentFeed(state, issue, { limit = 50, order = '' } = {}) {
  const task = String((issue && issue.task_id) || '')
  const key = String((issue && issue.key) || '')
  const own = task ? topicMessages(state.messages, task) : []
  const tagged = state.messages.filter((m) => mentionsIssueKey(m.body, key)).map((m) => {
    const src = String(m.parent_task_id || m.task_id || '')
    return { ...m, mirrored: true, source_task_id: src, source_channel: String(m.channel || ''), source_topic_title: mockSourceTitle(state, src) }
  })
  const all = dedupeByMsgId([...own, ...tagged]).sort((a, b) => String(a.ts).localeCompare(String(b.ts)))
  const rows = order === 'desc' ? all.reverse() : all
  return { key, task_id: task, messages: rows.slice(0, limit), next: null }
}

/** The flat messages of a channel or a DM peer, oldest first; mock has no server pages. */
export function mockListMessages(state, { channel, peer, limit = 50, since, before, dir } = {}) {
  mockReadFault('list') // SPL-1839 e2e hook: `spool.mock.read-fault`
  /* the same test hook, read again: a line an e2e adds after boot is
     held as the hub would hold a reply its socket just delivered */
  holdExtraMessages(state, true)
  let rows = state.messages.slice()
  if (channel === ISSUES_CHANNEL_ID) rows = mockIssueFeed(state)
  else if (channel) rows = rows.filter((m) => m.channel === channel)
  /* specs/058: a DM is per <ID>@<box>, as the hub's peer filter is */
  /* dc6d5e3f: plus the channel lines between me and that agent, as pointers */
  else if (peer) rows = [...rows.filter((m) => belongsTo(m, { peer: String(peer) })), ...mockDmPointers(rows, state.me && state.me.id, String(peer))]
  if (since) rows = rows.filter((m) => m.ts > since)
  /* SPL-6205: the cap keeps the newest `limit` lines but never a topic's
     opening line, as the live listMessages does (spool-client.mjs): a topic
     longer than the cap keeps its middle card. Only a topic ROOT counts as
     an opening line (is_parent 1, or msg_id = task_id): an old reply that is
     its task's first held row stays outside the window, as live, where the
     opener is read only for a topic the page lists */
  /* spec 164 11.3: the hub's rows carry each topic's own box pins */
  for (const m of rows) noteBoxPins(topicBoxPins, m.task_id, mockBoxPinsOf(state, m.task_id))
  const isRoot = (m) => Number(m.is_parent) === 1 || Boolean(m.msg_id && m.msg_id === m.task_id)
  const openers = new Set()
  const seenTask = new Set()
  for (const m of rows) {
    if (!m || !m.task_id || seenTask.has(m.task_id)) continue
    seenTask.add(m.task_id)
    if (isRoot(m)) openers.add(m)
  }
  const hook = storageGetJson('spool.mock.topic-pages', null)
  if (hook && channel) return mockTopicPage(rows, mockPriorities(state), { ...hook, before, dir })
  const cut = rows.length - limit
  return { messages: rows.filter((m, i) => i >= cut || openers.has(m)), next: null, ...seededTotals(rows) }
}

/**
 * SPL-9668: the hub's paged channel list, under the e2e hook
 * `spool.mock.topic-pages` = { size, old }: `size` topics a page, by last
 * update, or with `dir` in priority order (view-v1 4.3 sort=priority; one
 * priority newest first). A cursor of the other order is 400 bad_cursor.
 * `old: true` = a hub that does not know `sort=`.
 */
export function mockTopicPage(rows, prio, { size, old, before, dir }) {
  const by = old ? '' : dir || ''
  const last = new Map()
  for (const m of rows) if (m.task_id && !(last.get(m.task_id) >= m.ts)) last.set(m.task_id, m.ts)
  const prioOf = (id) => prio[id] || TOPIC_PRIORITY_DEFAULT
  const rank = (id) => (by ? prioOf(id) : 0) * (by === 'desc' ? -1 : 1)
  const ids = [...last.keys()].sort((a, b) => rank(a) - rank(b) || last.get(b).localeCompare(last.get(a)) || b.localeCompare(a))
  const [order, from] = String(before || `${by}|`).split('|')
  if (order !== by) throw Object.assign(new Error('spool 400 bad_cursor'), { status: 400, token: 'bad_cursor' })
  const start = from ? ids.indexOf(from) + 1 : 0
  const page = ids.slice(start, start + size)
  return {
    messages: rows.filter((m) => page.includes(m.task_id)),
    next: start + size < ids.length ? `${by}|${page[page.length - 1]}` : null,
    totals: Object.fromEntries(page.map((id) => [id, { count: rows.filter((m) => m.task_id === id).length, last_ts: last.get(id), priority: prioOf(id) }])),
  }
}

/** spec 189 B5: the e2e hook's priorities ride on the feed read as the hub's
    topic totals do (spec 150 B6); nothing when the hook is unset. */
function seededTotals(rows) {
  const seeded = storageGetJson('spool.mock.priorities', null)
  if (!seeded || typeof seeded !== 'object') return {}
  const held = new Set(rows.map((m) => m && m.task_id))
  const totals = {}
  for (const [id, n] of Object.entries(seeded)) if (held.has(id)) totals[id] = { count: 0, last_ts: '', priority: n }
  return { totals }
}

/**
 * SPL-7023: the mock twin of the hub's channelBoxRefusal (spec 164 5.1),
 * under the e2e hook `spool.mock.channel-box-pins` = { <channel>: [box, ...] }:
 * a send in a pinned channel to an agent seated on another box is 403
 * channel_box_mismatch with the hub's detail. No hook, no pins: no refusal.
 */
function mockChannelBoxRefusal(channel, box) {
  const hook = storageGetJson('spool.mock.channel-box-pins', null)
  const ch = normalizeChannelId(channel)
  const pins = hook && typeof hook === 'object' && Array.isArray(hook[ch]) ? hook[ch].map(String) : []
  if (!pins.length || !box || pins.includes(box)) return
  const detail = `#${ch} runs only on ${pins.join(', ')}; box ${box} is not one of them`
  throw Object.assign(new Error(detail), { status: 403, token: 'channel_box_mismatch', detail })
}

/**
 * The mock's send: the row the hub's insert would store, appended to the
 * mock messages. `p` is sendMessage's arguments plus its parsed post
 * (to, toBox, kind, body); `uuid` is the client's id maker.
 */
export function mockSendMessage(state, p, uuid) {
  if (p && p.forward_of) return mockForward(state, p, uuid)
  const { channel, task_id, parent_task_id, is_parent, files, msg_id, mc_id, to, toBox, kind, body } = p
  /* 080 T006: the hub de-dupes by msg_id, so a resend of a held send
     (same msg_id) stores nothing new - the mock does the same */
  const dup = msg_id ? state.messages.find((m) => m.msg_id === msg_id) : null
  if (dup) return dup
  /* spec 186 7.1.1: a multicast copy goes into an existing channel topic only */
  if (mc_id) mockMulticastDoor(state, task_id, is_parent)
  /* spec 117 FR-1: a reply with no channel and no `to` into a topic that has
     no single other end names nobody to deliver it to, and the hub refuses it
     (400 dm_needs_to). With one other end the hub re-addresses it; the mock
     stores it as sent, so a reply the WUI did not address still shows. */
  /* FR-2: a new channel-less root with no `to` (no topic yet, or one with
     no rows) is refused the same way: a new topic belongs in a channel or
     goes to a person (22f73584 was readable by its author only) */
  const topic = task_id || parent_task_id
  if (!channel && (!to || to === '@channel')) {
    const rows = topic ? state.messages.filter((m) => m.task_id === topic || m.parent_task_id === topic) : []
    const ends = new Set(rows.flatMap((m) => [m.from, m.to]).filter((i) => i && i !== state.me.id && i !== 'ALL-0' && i !== '@channel'))
    if (!rows.length || ends.size !== 1) throw Object.assign(new Error('say who this is for'), { status: 400, token: 'dm_needs_to' })
  }
  /* spec 068: what the hub's insert stores - <to>@<to_box> for a
     message to one agent; the mock reads a bare peer's box off the roster */
  const seatBox = toBox || Object.keys(state.roster || {}).find((b) => (state.roster[b] || []).includes(to))
  /* spec 025 box owner lock (B8): the hub's 403 box_locked, under the e2e hook `spool.mock.box-lock` */
  if (isAgentId(to)) mockBoxSendRefusal(state.me.id, seatBox)
  if (isAgentId(to) && channel) mockChannelBoxRefusal(channel, seatBox)
  /* SPL-9232: a topic in #issues is an issue's discussion; the hub refuses to start one (409) */
  if (channel === ISSUES_CHANNEL_ID && !mockIssueRows(state).some((i) => i.task_id === topic)) {
    throw Object.assign(new Error('a topic in #issues is an issue\'s discussion: open an issue instead'), { status: 409, token: 'issue_topic_needs_issue' })
  }
  const row = {
    v: 1,
    msg_id: msg_id || uuid(),
    task_id: task_id || uuid(),
    ts: new Date().toISOString(),
    from: state.me.id,
    from_box: state.me.box,
    to,
    to_box: toBox,
    kind,
    body,
    files: files || [],
    channel: channel || null,
    parent_task_id: parent_task_id || null,
    ...(is_parent === 0 || is_parent === 1 ? { is_parent } : {}),
    ...(isAgentId(to) && seatBox ? { responsible: `${to}@${seatBox}` } : {}),
  }
  if (mockNoteToSelf(state.me.id, to, body)) row.note_to_self = true
  state.messages.push(row)
  /* 7.1.3: the hub keeps mc_id in a column, on neither the row nor the frame */
  if (mc_id) (state.multicast ||= {})[row.msg_id] = String(mc_id)
  mockNoteNonMembers(state, row)
  mockFanout({ type: 'message', row })
  return row
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

/** The hub's refusal of a send frame: `token` with its HTTP status. */
function sendRefusal(status, token) {
  return Object.assign(new Error(`spool ${status} ${token}`), { status, token })
}

/**
 * Spec 185 7.1.1 (row F3), the mock twin of the hub's forward: a plain copy
 * (Q1) of the source card's body and files, from the forwarder, into the
 * EXISTING topic `task_id`. 400 bad_json on a non-UUID `forward_of` or with a
 * body, files, `to`, `to_box`, `mc_id` or `is_parent: 1`; 404
 * forward_not_found when the source is not held; 404 forward_no_topic when
 * `task_id` holds no topic. The ROOT card's id (7.1.2: the source's own root
 * when it is a forward) is kept off the row, in `state.forwards`, as the hub
 * keeps `fwd_of` in a column on neither the view row nor the frame.
 */
export function mockForward(state, p, uuid) {
  const { forward_of, task_id, msg_id, channel } = p
  const extra = p.body || (Array.isArray(p.files) && p.files.length) || p.to || p.toBox || p.to_box || p.mc_id || p.is_parent === 1
  if (!UUID_RE.test(String(forward_of || '')) || extra) throw sendRefusal(400, 'bad_json')
  const dup = msg_id ? state.messages.find((m) => m.msg_id === msg_id) : null
  if (dup) return dup
  const source = state.messages.find((m) => m.msg_id === forward_of)
  if (!source) throw sendRefusal(404, 'forward_not_found')
  const target = task_id ? state.messages.find((m) => m.task_id === task_id) : null
  if (!target) throw sendRefusal(404, 'forward_no_topic')
  const row = {
    v: 1,
    msg_id: msg_id || uuid(),
    task_id,
    ts: new Date().toISOString(),
    from: state.me.id,
    from_box: state.me.box,
    to: 'ALL-0',
    kind: 'note',
    body: String(source.body || ''),
    files: Array.isArray(source.files) ? source.files.slice() : [],
    channel: channel || target.channel || null,
    parent_task_id: null,
    is_parent: 0,
  }
  state.messages.push(row)
  const forwards = (state.forwards ||= {})
  forwards[row.msg_id] = forwards[source.msg_id] || source.msg_id
  return row
}

/**
 * Spec 042 "Note to self", the mock twin of the hub's isNoteToSelf
 * (internal/hub/note_to_self.go): a person's post addressed only to the
 * person (its @mentions, and `to` when it is a person: a leading @tag is
 * sent as the addressee). The mock has no linked accounts.
 */
export function mockNoteToSelf(me, to, body) {
  const ids = [...mentionedIds(body), ...(PERSON_RE.test(String(to || '')) ? [to] : [])]
  return PERSON_RE.test(me) && ids.length > 0 && ids.every((id) => id === me)
}

/** A person's seat id (store.IsFlowMember): only people can be outside a channel's read door. */
const PERSON_RE = /^(HUM|GST)-[0-9]+$/

/** The hub's unnamedPerson: a person with no name and no sign-in address on file. */
const UNNAMED_PERSON = 'a person with no name on file'

/**
 * SPL-2426, the hub's mentionNames over the mock's humans: the display name,
 * else the part before @ of the sign-in address, else UNNAMED_PERSON; never
 * the bare id.
 */
export function mockPersonName(state, id) {
  const h = (state.humans || []).find((x) => x.human_id === id) || {}
  const name = String(h.display_name || '').trim() || String(h.email || '').trim().split('@')[0]
  return name || UNNAMED_PERSON
}

/** The hub's mentionNonMemberBody: "A", "A and B", "A, B and C". */
function namesList(names) {
  return names.length > 1 ? `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}` : names.join('')
}

/**
 * SPL-2419, the mock twin of the hub's noteMentionNonMembers
 * (internal/hub/mention_non_member.go): after a post in a members-only
 * channel that @mentions people who are not members, one automatic HUB-0
 * line in the same topic names them, by name (SPL-2426). The words are the
 * hub's, verbatim.
 */
export function mockNoteNonMembers(state, row) {
  const channel = normalizeChannelId(row.channel)
  if (!channel || isPublicChannel(channel)) return null
  const inside = new Set([state.me.id, ...((state.memberships || {})[channel] || [])])
  const ids = [...new Set(mentionedIds(row.body))].filter((id) => PERSON_RE.test(id) && !inside.has(id))
  if (!ids.length) return null
  const verb = ids.length > 1 ? 'do not belong' : 'does not belong'
  const note = {
    v: 1, msg_id: `${row.msg_id}-non-member`, task_id: row.task_id, ts: row.ts, from: 'HUB-0', from_box: 'box-wui',
    to: 'ALL-0', to_box: 'box-wui', kind: 'note', files: [], channel: row.channel, parent_task_id: null, is_parent: 0,
    body: `${namesList(ids.map((id) => mockPersonName(state, id)))} ${verb} to this channel and cannot see these messages.`,
  }
  state.messages.push(note)
  return note
}

/** The mock hub's fanout: a BroadcastChannel, so another tab of this browser gets the frame (spec 150 C309). */
const MOCK_LIVE_CHANNEL = 'spool.mock.live'

function mockLive() {
  return typeof BroadcastChannel === 'function' ? new BroadcastChannel(MOCK_LIVE_CHANNEL) : null
}

/* SPL-9232: this tab's id on the fanout, so a tab never hears its own frames */
const MOCK_TAB = Math.random().toString(36).slice(2)

/**
 * The mock hub's frame to the browser's other tabs, as the hub sends one to
 * every socket of the tenant: a message, an edit, a delete, a reaction or an
 * issue. The two-page e2e (issues-channel) reads a write in one tab live in
 * the other.
 */
export function mockFanout(frame) {
  const bc = mockLive()
  if (!bc) return
  bc.postMessage(JSON.parse(JSON.stringify({ ...frame, tab: MOCK_TAB })))
  bc.close()
}

function mockApplyRow(state, row) {
  const at = state.messages.findIndex((m) => m.msg_id === row.msg_id)
  if (at >= 0) state.messages[at] = { ...state.messages[at], ...row }
}

/* one frame from another tab into this tab's store; the listener's name, or '' */
function mockTakeFrame(state, f) {
  if (f.type === 'message' && f.row) {
    if (state.messages.some((m) => m.msg_id === f.row.msg_id)) return ''
    state.messages.push({ ...f.row })
    return 'message'
  }
  if (f.type === 'message_edited' && f.row) { mockApplyRow(state, f.row); return 'edited' }
  if (f.type === 'message_reaction') { mockApplyRow(state, { msg_id: f.msg_id, reactions: f.reactions }); return 'reaction' }
  if (f.type === 'message_deleted') {
    state.messages = state.messages.filter((m) => m.msg_id !== f.msg_id)
    return 'deleted'
  }
  if (f.type === 'issue' && f.issue && state.issueBook) {
    state.issueBook((me) => createMockIssues({ me })).adopt(f.issue)
    return 'issue'
  }
  return ''
}

/**
 * The receiving half: each frame another tab sent is applied to this tab's
 * store and handed to the listener set of its kind (useLive's onMessage,
 * onEdited, onDeleted, onReaction, onIssue).
 *
 * @param {object} state the mock store
 * @param {Record<string, Set<(f: object) => void>>} sets
 */
export function mockOnLive(state, sets) {
  const bc = mockLive()
  if (!bc) return
  bc.addEventListener('message', (e) => {
    const f = e && e.data
    if (!f || f.tab === MOCK_TAB) return
    const kind = mockTakeFrame(state, f)
    const row = f.row ? { ...f.row } : f
    for (const fn of (kind && sets[kind]) || []) fn(row)
  })
}

/**
 * Spec 150 row B7, the mock twin of PUT /v1/topics/{task_id}/priority: 400
 * outside 1..5; e2e hook `spool.mock.priority-fault` = a token (e.g.
 * not_allowed) answers 403 with it, as the hub refuses by the archive
 * policy. Sends the `topic_priority` frame to the browser's other tabs.
 */
export function mockSetTopicPriority(state, id, priority) {
  const fault = storageGetJson('spool.mock.priority-fault', null)
  if (fault) throw Object.assign(new Error(`spool 403 ${fault}`), { status: 403, token: String(fault) })
  const n = Number(priority)
  if (!Number.isInteger(n) || n < 1 || n > 5) throw Object.assign(new Error('priority must be 1..5'), { status: 400, token: 'bad_json' })
  state.priorities = { ...(state.priorities || {}), [id]: n }
  const out = { task_id: id, priority: n, set_by: state.me.id, set_at: new Date().toISOString() }
  const bc = mockLive()
  if (bc) {
    bc.postMessage({ type: 'topic_priority', task_id: id, priority: n })
    bc.close()
  }
  return out
}

/**
 * Spec 153 3.31 (SPL-8677), the mock twin of PUT
 * /v1/operator/fleet-asks/{ask_id}/priority: 400 outside 1..5; the value is
 * kept as `ask:<id>` among the priorities the Lanes mock reads.
 */
export function mockSetFleetAskPriority(state, id, priority) {
  const n = Number(priority)
  if (!Number.isInteger(n) || n < 1 || n > 5) throw Object.assign(new Error('priority must be 1..5'), { status: 400, token: 'bad_json' })
  state.priorities = { ...(state.priorities || {}), ['ask:' + id]: n }
  return { ask: { ask_id: id, priority: n, priority_source: 'own', state: 'queued' } }
}

/** The receiving side: fn(task_id, priority) for each frame another tab sends. */
export function mockOnTopicPriority(fn) {
  const bc = mockLive()
  if (!bc) return
  bc.onmessage = (e) => {
    const f = e && e.data
    if (f && f.type === 'topic_priority') fn(f.task_id, f.priority)
  }
}

/* the mock's lobby task (mock-ids.ts MOCK_LOBBY_TASK_ID; a .ts module, so not imported here) */
const MOCK_LOBBY_TASK = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'

/**
 * Spec 179 row B6, the mock twin of PUT / DELETE /v1/topics/{task_id}/pause
 * (row B2): e2e hook `spool.mock.pause-fault` = a token (e.g. not_allowed)
 * answers 403 with it. A change writes the hub's notice into the topic (6.2)
 * and sends the `topic_paused` frame to the browser's other tabs; a repeat
 * changes nothing, as the hub's. The lobby task itself and an archived
 * topic answer 409 lobby_task / topic_archived, as B2 does (R7 W1, W2).
 */
export function mockSetTopicPaused(state, id, paused) {
  const fault = storageGetJson('spool.mock.pause-fault', null)
  if (fault) throw Object.assign(new Error(`spool 403 ${fault}`), { status: 403, token: String(fault) })
  const arch = (state.archived || []).find((m) => m.archived_at && m.task_id === id)
  const refused = pauseRefusal(id, MOCK_LOBBY_TASK, arch ? arch.archived_at : '')
  if (refused) throw Object.assign(new Error(`spool 409 ${refused}`), { status: 409, token: refused })
  const was = mockPauseFields(state, id).paused
  if (was === paused) return { task_id: id, ...mockPauseFields(state, id) }
  const at = new Date().toISOString()
  state.pauses = { ...(state.pauses || {}), [id]: paused ? { paused_by: state.me.id, paused_at: at, pause_reason: '' } : null }
  mockPauseNotice(state, id, paused, at)
  const out = { task_id: id, ...mockPauseFields(state, id) }
  const bc = mockLive()
  if (bc) {
    bc.postMessage({ type: 'topic_paused', ...out, ...(paused ? {} : { resumed_by: state.me.id, resumed_at: at }) })
    bc.close()
  }
  return out
}

/** The hub's visible pause / resume post (spec 179 6.2): the actor's reply in the topic. */
function mockPauseNotice(state, id, paused, at) {
  const card = state.messages.find((m) => m.task_id === id && m.is_parent !== 0)
  const when = `${at.slice(0, 10)} ${at.slice(11, 16)} UTC`
  const body = paused
    ? `Agents paused on this discussion by @${state.me.id} (${when}). Running agents stop cleanly and open issues move to on-hold.`
    : `Agents resumed on this discussion by @${state.me.id} (${when}).`
  state.messages.push({
    v: 1, msg_id: `${id}-pause-${at}`, task_id: id, ts: at, from: state.me.id, from_box: 'box-wui', to: 'ALL-0', to_box: 'box-wui',
    kind: 'note', files: [], channel: card ? card.channel : null, parent_task_id: null, is_parent: 0, body,
  })
}

/**
 * Spec 186 7.1.9 (SPL-7064): PUT /v1/topics/{id}/free in the mock: the
 * pause's refusals, 409 topic_paused while paused, else the request and
 * the hub's notice in the topic. `spool.mock.free-fault` (a token) makes
 * every request fail with it, as the pause fault does.
 */
export function mockSetTopicFree(state, id, scope) {
  const fault = storageGetJson('spool.mock.free-fault', null)
  if (fault) throw Object.assign(new Error(`spool 403 ${fault}`), { status: 403, token: String(fault) })
  const arch = (state.archived || []).find((m) => m.archived_at && m.task_id === id)
  const refused = pauseRefusal(id, MOCK_LOBBY_TASK, arch ? arch.archived_at : '') || (mockPauseFields(state, id).paused ? 'topic_paused' : '')
  if (refused) throw Object.assign(new Error(`spool 409 ${refused}`), { status: 409, token: refused })
  const at = new Date().toISOString()
  const card = state.messages.find((m) => m.task_id === id && m.is_parent !== 0)
  const what = scope === 'lanes' ? 'Lanes of this discussion closed' : 'Resources of this discussion freed'
  state.messages.push({
    v: 1, msg_id: `${id}-free-${at}`, task_id: id, ts: at, from: state.me.id, from_box: 'box-wui', to: 'ALL-0', to_box: 'box-wui',
    kind: 'note', files: [], channel: card ? card.channel : null, parent_task_id: null, is_parent: 0,
    body: `${what} by @${state.me.id} (${at.slice(0, 10)} ${at.slice(11, 16)} UTC). Running agents save their work and stop; one still running after 15 minutes is closed. Nothing restarts them.`,
  })
  state.frees = { ...(state.frees || {}), [id]: { scope, requested_by: state.me.id, requested_at: at } }
  return { task_id: id, scope, requested_by: state.me.id, requested_at: at }
}

/**
 * Spec 186 7.1.9 (SPL-7064): PUT /v1/topics/{id}/close | discard in the
 * mock: the pause's refusals (paused is allowed: the archive lifts it), a
 * free-up request with the act's notice, the topic archived. Discard counts
 * the mock's queued asks of the topic (`spool.mock.topic-asks`, {task: n}).
 * `spool.mock.free-fault` fails it as it fails Free up.
 */
export function mockCloseTopic(state, id, act) {
  const fault = storageGetJson('spool.mock.free-fault', null)
  if (fault) throw Object.assign(new Error(`spool 403 ${fault}`), { status: 403, token: String(fault) })
  const arch = (state.archived || []).find((m) => m.archived_at && m.task_id === id)
  const refused = pauseRefusal(id, MOCK_LOBBY_TASK, arch ? arch.archived_at : '')
  if (refused) throw Object.assign(new Error(`spool 409 ${refused}`), { status: 409, token: refused })
  const at = new Date().toISOString()
  const asks = storageGetJson('spool.mock.topic-asks', {}) || {}
  const declined = act === 'discard' ? Number(asks[id] || 0) : 0
  const card = state.messages.find((m) => m.task_id === id && m.is_parent !== 0)
  const what = act === 'discard' ? 'Discussion discarded (its open and queued spawn requests declined, archived)' : 'Discussion closed (archived)'
  state.messages.push({
    v: 1, msg_id: `${id}-${act}-${at}`, task_id: id, ts: at, from: state.me.id, from_box: 'box-wui', to: 'ALL-0', to_box: 'box-wui',
    kind: 'note', files: [], channel: card ? card.channel : null, parent_task_id: null, is_parent: 0,
    body: `${what} by @${state.me.id} (${at.slice(0, 10)} ${at.slice(11, 16)} UTC). Running agents save their work and stop; one still running after 15 minutes is closed. Nothing restarts them.`,
  })
  state.frees = { ...(state.frees || {}), [id]: { scope: 'all', requested_by: state.me.id, requested_at: at } }
  if (card) {
    const idx = state.messages.indexOf(card)
    state.messages.splice(idx, 1)
    state.archived = [{ ...card, archived_at: at, archived_by: state.me.id }, ...(state.archived || [])]
  }
  return { task_id: id, act, scope: 'all', requested_by: state.me.id, requested_at: at, declined, archived_at: at }
}

/* spec 164 11.3 (SPL-10183): the mock's discussion pins, { <task_id>: [box, ...] },
   kept in this tab's storage too, so a reload reads them back as from a hub (and an e2e can seed them) */
const TOPIC_PINS_KEY = 'spool.mock.topic-box-pins'
const mockErr = (status, token) => Object.assign(new Error(`spool ${status} ${token}`), { status, token })

function mockTopicPins(state) {
  state.topicBoxPins ||= storageGetJson(TOPIC_PINS_KEY, null) || {}
  return state.topicBoxPins
}

/** A row's own pins in this mock, as the hub's lists carry them (box_pins, spec 164 11.3). */
const mockBoxPinsOf = (state, id) => mockTopicPins(state)[id] || []

/** e2e hook: the box-pins reads so far, once a test has set `spool.mock.box-pin-reads` to []. */
export function mockCountPinRead(what) {
  const reads = storageGetJson('spool.mock.box-pin-reads', null)
  if (Array.isArray(reads)) storageSetJson('spool.mock.box-pin-reads', [...reads, what])
}

/** The mock twin of GET /v1/channels/{ch}/box-pins: the tenant mock's pins, else the SPL-7023 hook's. */
export function mockChannelBoxPins(channel, tenant) {
  const hook = storageGetJson('spool.mock.channel-box-pins', null) || {}
  const set = channel ? tenant.channelBoxPins(channel).box_pins : []
  const boxes = set.length ? set : (hook[channel] || []).slice()
  return { channel, box_pins: boxes, is_pinned: boxes.length > 0 }
}

/** The mock twin of GET /v1/topics/{id}/box-pins; `tenant` is the tenant mock (the channel's pins). */
export function mockTopicBoxPins(state, id, tenant) {
  const card = id === MOCK_LOBBY_TASK ? null : state.messages.find((m) => m.task_id === id)
  if (!card) throw mockErr(404, 'unknown_topic')
  const channel = String(card.channel || '')
  const pins = mockTopicPins(state)[id] || []
  const channelPins = mockChannelBoxPins(channel, tenant).box_pins
  const effective = !pins.length ? channelPins : channelPins.length ? pins.filter((b) => channelPins.includes(b)) : pins
  return { task_id: id, channel, box_pins: pins.slice(), is_pinned: pins.length > 0, channel_box_pins: channelPins, effective }
}

/** The mock twin of the PUT, with the hub's refusals in its order (hub/topic_box_pins.go). */
export function mockSetTopicBoxPins(state, id, boxes, tenant, me) {
  const now = mockTopicBoxPins(state, id, tenant)
  if (me && !me.permissions.includes('tenant.settings')) throw mockErr(403, 'forbidden')
  const list = [...new Set(boxes.map((b) => b.trim()))].sort()
  const known = tenant.pins().pins.map((p) => p.box_id)
  if (list.some((b) => !known.includes(b))) throw mockErr(400, 'unknown_box')
  if (now.channel_box_pins.length && list.some((b) => !now.channel_box_pins.includes(b))) throw mockErr(400, 'topic_box_outside_channel')
  const pins = mockTopicPins(state)
  if (list.length) pins[id] = list
  else delete pins[id]
  storageSetJson(TOPIC_PINS_KEY, pins)
  return mockTopicBoxPins(state, id, tenant)
}

/** The receiving side: fn(task_id, frame) for each `topic_paused` frame another tab sends. */
export function mockOnTopicPause(fn) {
  const bc = mockLive()
  if (!bc) return
  bc.addEventListener('message', (e) => {
    const f = e && e.data
    if (f && f.type === 'topic_paused') fn(f.task_id, f)
  })
}

/*
 * Spec 182 row L3 (SPL-6034), the mock twin of the loop routes of section
 * 7.1.2 (GET / POST /v1/topics/{task_id}/loops, PUT / DELETE
 * .../loops/{loop_id}, PUT .../loops/order of v0.11 change 8), so the dialog works before the hub (row L2) serves
 * them. `state.loops` is task_id -> loops. A write is checked with the
 * form's rule (400 bad_loop) and sends the `topic_loops` frame to the
 * browser's other tabs. e2e hook `spool.mock.loops-fault` = a token (e.g.
 * not_allowed) refuses every write with 403 and answers may_edit false.
 */
function mockLoopsOf(state, taskId) {
  state.loops = state.loops || {}
  return (state.loops[taskId] ||= [])
}

function mockLoopFault() {
  const fault = storageGetJson('spool.mock.loops-fault', null)
  if (fault) throw Object.assign(new Error(`spool 403 ${fault}`), { status: 403, token: String(fault) })
}

function mockLoopTell(taskId, loops) {
  const bc = mockLive()
  if (!bc) return
  bc.postMessage({ type: 'topic_loops', task_id: taskId, loops })
  bc.close()
}

/**
 * A route body (7.1.2) over the loop it edits, as the form of topic-loops.mjs.
 * v0.11: `others` keeps the extra triggers of a loop stored with several,
 * while the body does not send triggers (a pause / resume keeps them).
 */
function mockLoopForm(body, old = {}) {
  const b = body && typeof body === 'object' ? body : {}
  const pick = (k) => (b[k] !== undefined ? b[k] : old[k])
  const [trigger = '', ...others] = Array.isArray(pick('triggers')) ? pick('triggers').map(String) : []
  return {
    prompt: pick('prompt'), trigger, others: b.triggers !== undefined ? [] : others, sent: b.triggers, interval: pick('interval_min'), keyword: pick('keyword'),
    idle: pick('idle_min'), dailyAt: pick('daily_at'), dailyTz: pick('daily_tz') || 'UTC',
    // v0.12 (SPL-6744): the work window, '' / false clears it
    windowOn: Boolean(pick('window_from')), windowFrom: pick('window_from') || '', windowTo: pick('window_to') || '',
    workdays: pick('workdays_only') === true, hadWindow: false,
    silent: pick('silent') === true, hadSilent: false,
  }
}

/** MOCK ONLY: the next hh:mm in UTC (the hub computes it in daily_tz) */
function mockNextDaily(hhmm) {
  const [h, m] = String(hhmm).split(':').map(Number)
  const d = new Date()
  d.setUTCHours(h, m, 0, 0)
  if (d.getTime() <= Date.now()) d.setUTCDate(d.getUTCDate() + 1)
  return d.toISOString()
}

const MOCK_LOOP_FIELDS = ['interval_min', 'next_due_at', 'keyword', 'idle_min', 'daily_at', 'daily_tz', 'daily_due_at', 'window_from', 'window_to', 'workdays_only', 'silent']

/** The loop JSON of 7.1.2 from a checked form and the row it replaces: each field only with its box. */
function mockLoopRow(form, old) {
  const body = { triggers: [] }
  for (const trigger of [form.trigger, ...(form.others || [])]) {
    const one = loopBody({ ...form, trigger })
    Object.assign(body, one, { triggers: [...body.triggers, ...one.triggers] })
  }
  const row = { ...old, prompt: body.prompt, triggers: body.triggers }
  for (const k of MOCK_LOOP_FIELDS) delete row[k]
  for (const k of ['interval_min', 'keyword', 'idle_min', 'daily_at', 'daily_tz']) if (body[k] !== undefined) row[k] = body[k]
  if (body.window_from) [row.window_from, row.window_to] = [body.window_from, body.window_to]
  if (body.workdays_only === true) row.workdays_only = true
  if (body.silent === true) row.silent = true
  if (body.daily_at && row.state !== 'paused') row.daily_due_at = mockNextDaily(body.daily_at)
  const every = body.interval_min || (body.triggers.includes('every_hour') ? 60 : 0)
  if (every && row.state !== 'paused') row.next_due_at = new Date(Date.now() + Math.min(every, 60) * 60000).toISOString()
  return row
}

/* v0.11: a write that sends triggers sends exactly one (the hub's 400 bad_loop);
   one that leaves them out keeps the stored ones, a retired key such as
   post_has_file too (change 9, as the hub's store does) */
function mockLoopBad(form) {
  const several = Array.isArray(form.sent) && new Set(form.sent).size !== 1
  const err = loopFormError(form)
  const kept = form.sent === undefined && err === 'feed.topic_loops.err_trigger' && LOOP_KEYS.includes(form.trigger)
  if (several || (err && !kept)) throw Object.assign(new Error('bad loop'), { status: 400, token: 'bad_loop' })
}

/** GET: { task_id, may_edit, loops } */
export function mockTopicLoops(state, taskId) {
  const fault = storageGetJson('spool.mock.loops-fault', null)
  return { task_id: taskId, may_edit: !fault, loops: mockLoopsOf(state, taskId).slice() }
}

/** POST: 201 <loop> */
export function mockAddTopicLoop(state, taskId, body) {
  mockLoopFault()
  const form = mockLoopForm(body)
  mockLoopBad(form)
  const loop_id = typeof crypto !== 'undefined' && crypto.randomUUID ? crypto.randomUUID() : `loop-${Date.now()}`
  const base = { loop_id, task_id: taskId, state: 'on', set_by: state.me.id, set_at: new Date().toISOString(), fires_in_hour: 0, idle: '' }
  const row = mockLoopRow(form, base)
  const list = mockLoopsOf(state, taskId)
  list.push(row)
  mockLoopTell(taskId, list.slice())
  return row
}

/** PUT: any of prompt, triggers, interval_min, state; the editor becomes the author (4.5) */
export function mockEditTopicLoop(state, taskId, loopId, patch) {
  mockLoopFault()
  const list = mockLoopsOf(state, taskId)
  const at = list.findIndex((l) => l.loop_id === loopId)
  if (at < 0) throw Object.assign(new Error('no such loop'), { status: 404, token: 'not_found' })
  const old = list[at]
  const p = patch && typeof patch === 'object' ? patch : {}
  if (p.state !== undefined && p.state !== 'on' && p.state !== 'paused') throw Object.assign(new Error('bad state'), { status: 400, token: 'bad_loop' })
  const form = mockLoopForm(p, old)
  mockLoopBad(form)
  const edited = ['prompt', 'triggers', ...MOCK_LOOP_FIELDS].some((k) => p[k] !== undefined)
  const next = { ...old, state: p.state || old.state, set_by: state.me.id, set_at: new Date().toISOString() }
  if (edited) next.fires_in_hour = 0
  list[at] = mockLoopRow(form, next)
  mockLoopTell(taskId, list.slice())
  return list[at]
}

/** DELETE: { loop_id, deleted } (idempotent) */
export function mockDeleteTopicLoop(state, taskId, loopId) {
  mockLoopFault()
  const list = mockLoopsOf(state, taskId)
  const at = list.findIndex((l) => l.loop_id === loopId)
  if (at >= 0) list.splice(at, 1)
  mockLoopTell(taskId, list.slice())
  return { loop_id: loopId, deleted: at >= 0 }
}

/** PUT .../loops/order (v0.11 change 8): { task_id, loops } in the order sent; every loop id once, else 400 bad_loop */
export function mockOrderTopicLoops(state, taskId, loopIds) {
  mockLoopFault()
  const list = mockLoopsOf(state, taskId)
  const ids = Array.isArray(loopIds) ? loopIds.map(String) : []
  const byId = new Map(list.map((l) => [l.loop_id, l]))
  if (ids.length !== list.length || new Set(ids).size !== ids.length || !ids.every((id) => byId.has(id))) {
    throw Object.assign(new Error('bad loop order'), { status: 400, token: 'bad_loop' })
  }
  list.splice(0, list.length, ...ids.map((id) => byId.get(id)))
  mockLoopTell(taskId, list.slice())
  return { task_id: taskId, loops: list.slice() }
}

/** GET .../loops/{loop_id}/runs (v0.18, SPL-7654): recent silent runs for a loop in mock mode. */
export function mockTopicLoopRuns(state, taskId, loopId, limit = 20) {
  const list = mockLoopsOf(state, taskId)
  if (!list.some((l) => l.loop_id === loopId)) throw Object.assign(new Error('no such loop'), { status: 404, token: 'not_found' })
  const seeded = storageGetJson('spool.mock.loop-runs', null)
  const raw = (seeded && (seeded[loopId] || seeded['*'])) || (state.loopRuns && state.loopRuns[loopId]) || []
  const max = Math.min(50, Math.max(1, Number(limit) || 20))
  const runs = Array.isArray(raw) ? raw.slice(0, max).map((r) => ({ task_id: taskId, loop_id: loopId, ...r })) : []
  return { task_id: taskId, loop_id: loopId, runs }
}

/** The receiving side: fn(frame) for each `topic_loops` frame another tab sends; returns the off switch. */
export function mockOnTopicLoops(fn) {
  const bc = mockLive()
  if (!bc) return () => {}
  bc.onmessage = (e) => {
    const f = e && e.data
    if (f && f.type === 'topic_loops') fn(f)
  }
  return () => bc.close()
}

/* spec 186 7.1.2: the hub's limits on a topic_select frame */
const SELECT_PATTERNS_MAX = 10
const SELECT_PATTERN_BYTES = 256

/**
 * Spec 186 7.1.2 (row M3): the mock hub's `topic_select`. It stands in for
 * the hub's resolver (internal/hub/topic_select.go): each line trimmed, an
 * empty one dropped, `*` = every topic in scope, any other line a
 * case-insensitive unanchored pattern on the topic's title; ticked task ids
 * join; a line that does not compile answers `topic_select_bad_pattern`
 * naming it ("line N: <pattern>: <why>"). Scope: the channel topics of the
 * mock tenant, never a DM, never `issues`, never an archived topic. This is
 * the mock's own code: the page and its components never read a pattern.
 */
export function mockTopicSelect(state, { req_id, action, task_ids = [], patterns = [] } = {}) {
  const refuse = (error, detail) => ({ type: 'topic_selected', req_id, ok: false, error, detail, topics: [] })
  if (action !== 'multicast') return refuse('bad_json', `unknown action "${action}"`)
  if (!task_ids.length && !patterns.length) return refuse('bad_json', 'task_ids and patterns are both empty')
  if (patterns.length > SELECT_PATTERNS_MAX) return refuse('bad_json', `at most ${SELECT_PATTERNS_MAX} patterns`)
  let all = false
  const res = []
  for (const [i, raw] of patterns.entries()) {
    if (new TextEncoder().encode(String(raw)).length > SELECT_PATTERN_BYTES) return refuse('bad_json', `pattern ${i + 1} is over ${SELECT_PATTERN_BYTES} bytes`)
    const p = String(raw).trim()
    if (p === '') continue
    if (p === '*') { all = true; continue }
    try { res.push(new RegExp(p, 'i')) } catch (e) { return refuse('topic_select_bad_pattern', `line ${i + 1}: ${p}: ${e && e.message ? e.message : 'invalid'}`) }
  }
  const ticks = new Set(task_ids.map((id) => String(id).toLowerCase()))
  const inScope = topicsFromMessages(state.messages.filter((m) => m.channel && m.channel !== 'issues'))
  const topics = inScope
    .filter((t) => all || ticks.has(String(t.task_id).toLowerCase()) || res.some((re) => re.test(String(t.subject || ''))))
    .map((t) => ({ task_id: t.task_id, channel: String(t.channel || ''), title: String(t.subject || '') }))
  return { type: 'topic_selected', req_id, ok: true, topics }
}

/**
 * Spec 186 M11 e2e hook: `spool.mock.multicast-refuse` = { "<task_id or
 * title>": "<token>" } makes the mock's multicast_check refuse those targets
 * with that token, as the hub would for an archived or unreadable topic.
 */
const MULTICAST_REFUSE_MOCK_KEY = 'spool.mock.multicast-refuse'

/** The mock tenant's multicast scope: its channel topics, never a DM, never `issues` (7.1.2, R1). */
function mockMulticastScope(state) {
  return topicsFromMessages(state.messages.filter((m) => m.channel && m.channel !== 'issues'))
}

/** A copy's target must be an existing channel topic of the mock tenant, as a reply (7.1.1); else the 404 that never says it exists. */
function mockMulticastDoor(state, taskId, isParent) {
  const known = mockMulticastScope(state).some((t) => t.task_id === String(taskId || ''))
  if (isParent !== 0 || !known) throw Object.assign(new Error('no such topic'), { status: 404, token: 'multicast_no_topic' })
}

/**
 * Spec 186 7.1.2 (row M11): the mock hub's `multicast_check`. Each selected
 * task id in scope is ok unless the e2e hook refuses it; one out of scope is
 * `multicast_no_topic`; none answers `multicast_none`. The mock has no
 * quota. It stores nothing.
 */
export function mockMulticastCheck(state, { req_id, task_ids = [] } = {}, refuse = storageGetJson(MULTICAST_REFUSE_MOCK_KEY, {}) || {}) {
  const answer = (ok, targets, error = '', detail = '') => ({ type: 'multicast_checked', req_id, ok, ...(error ? { error, detail } : {}), targets })
  const ids = [...new Set(task_ids.map((id) => String(id)))]
  if (!ids.length) return answer(false, [], 'multicast_none', 'no topic selected')
  const scope = new Map(mockMulticastScope(state).map((t) => [t.task_id, t]))
  const targets = ids.map((id) => {
    const t = scope.get(id)
    if (!t) return { task_id: id, channel: '', title: '', ok: false, error: 'multicast_no_topic' }
    const title = String(t.subject || '')
    const why = refuse[id] || refuse[title]
    return { task_id: id, channel: String(t.channel || ''), title, ok: !why, ...(why ? { error: String(why) } : {}) }
  })
  return answer(targets.every((t) => t.ok), targets)
}

/** Spec 204 row QL-3 e2e hook: `spool.mock.prompt-docs` = { "<uuid>": { title, rev, item_id, item_rev, text } | { error, status?, detail? } }. */
const PROMPT_DOCS_MOCK_KEY = 'spool.mock.prompt-docs'
const PROMPT_DOC_MOCK_MAX_BYTES = 59 * 1024

const PROMPT_DOC_ERR_STATUS = {
  prompt_doc_invalid_link: 400,
  prompt_doc_not_found: 404,
  prompt_doc_restricted: 403,
  prompt_doc_writers_too_wide: 403,
  prompt_doc_audience_too_wide: 403,
  author_no_docs_read: 403,
  demo_excluded: 403,
  forbidden: 403,
  prompt_doc_too_large: 413,
  prompt_empty: 422,
  prompt_too_long: 422,
  prompt_missing_heading: 422,
  prompt_ambiguous_heading: 422,
  prompt_missing_block: 422,
  prompt_multiple_blocks: 422,
  prompt_unclosed_fence: 422,
}

async function promptDocSha12(text) {
  const bytes = new TextEncoder().encode(text)
  const digest = await globalThis.crypto.subtle.digest('SHA-256', bytes)
  return [...new Uint8Array(digest).slice(0, 6)].map((b) => b.toString(16).padStart(2, '0')).join('')
}

/**
 * Spec 204 §2.4 (row QL-3): mock twin of GET /v1/workspace/doctree/{doc}/prompt.
 * Reads fixtures from `state.promptDocs` merged with localStorage
 * `spool.mock.prompt-docs` (keyed by lowercase UUID).
 */
export async function mockReadPromptDoc(state, docId, seeded = storageGetJson(PROMPT_DOCS_MOCK_KEY, null)) {
  const id = String(docId || '').trim().toLowerCase()
  if (!UUID_RE.test(id)) throw sendRefusal(400, 'prompt_doc_invalid_link')
  const map = {
    ...(state && state.promptDocs && typeof state.promptDocs === 'object' ? state.promptDocs : {}),
    ...(seeded && typeof seeded === 'object' ? seeded : {}),
  }
  const entry = map[id]
  if (!entry || typeof entry !== 'object') throw sendRefusal(404, 'prompt_doc_not_found')
  if (entry.error) {
    const token = String(entry.error)
    const status = Number(entry.status) || PROMPT_DOC_ERR_STATUS[token] || 400
    const detail = String(entry.detail || token)
    throw Object.assign(new Error(detail), { status, token, detail })
  }
  const text = String(entry.text ?? '')
  if (!text.trim()) throw sendRefusal(422, 'prompt_empty')
  const bytes = new TextEncoder().encode(text).length
  if (bytes > PROMPT_DOC_MOCK_MAX_BYTES) throw sendRefusal(422, 'prompt_too_long')
  const sha = entry.content_sha ? String(entry.content_sha).toLowerCase() : await promptDocSha12(text)
  return {
    doc: id,
    title: String(entry.title || 'Untitled'),
    rev: Number(entry.rev) || 1,
    item_id: String(entry.item_id || id).toLowerCase(),
    item_rev: Number(entry.item_rev) || 1,
    content_sha: sha,
    text,
    chars: [...text].length,
    bytes,
  }
}
