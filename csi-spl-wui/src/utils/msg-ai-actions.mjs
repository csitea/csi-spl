import { isoSeconds } from './iso-seconds.mjs'
import { isoDate } from './date-iso.mjs'
import { typedByAuthor } from './typed-by.mjs'
import { issueFieldLines } from './issue-fields.mjs'
import { HUB_WRITE_TIMEOUT_MS } from './fetch-timeouts.mjs'

/**
 * t1 b6c742f0 (HUM-10; csitea 41261a3f HUM-24): an "AI actions" group in the
 * menu of a message. HUM-10 643c30a8: "add them to agents' messages as well
 * and actually add them to every card which has right click menu" - any
 * stored message (a person's or an agent's), and every card kind that has a
 * right-click menu through its subject adapter (aiSubject: a topic row, an
 * issue / epic). Loaded lazily, with the menu (MessageMenu.vue) and on a pick
 * (MessageCard.vue), never in the initial JS.
 *
 * `post` actions write a reply in the SAME topic, by the clicking member, that
 * names the source message and carries the instruction: the dispatcher desk
 * reads every post and answers there. `issue` (HUM-10 ad5829e1: "turn into
 * issue"; e9d1f99a: "to point to the issues UI") opens a new-issue draft
 * prefilled from the message on /issues (SPL-8212: created only on
 * Create). `calendar` (HUM-10 f7d18dfb, 69224b39, 6a855f5f) creates a
 * calendar event from it through the calendar API (POST
 * /v1/calendar/events, spec 089 section 6.1) and opens its week on
 * /calendar.
 *
 * The instruction is English on purpose: the desk reads it, it is not a
 * label. The labels are `feed.msg_menu.ai.*`.
 *
 * HUM-10 274e8b18 (msg 6aa1f2b4): "Analyse" is gone; "Check report status"
 * (`promptDoc`) has no instruction in code: at click time it reads the
 * workspace's Qto doc titled STATUS_PROMPT_DOC_TITLE and posts that doc's
 * current text (msg-ai-run.ts readPromptDoc), so an edit of the doc changes
 * the prompt with no deploy. A doc that cannot be read posts nothing.
 *
 * SPL-8900 (HUM-10, t1 35d083a3, spec 034 "Re-incarnate a discussion"):
 * "Re-incarnate discussion" is `topicOnly`: offered on a topic row and a
 * topic's opening card (is_parent 1), never on a reply or an issue. Its post
 * asks the desk for a seat that opens the new topic, titled by
 * reincarnateTitle, with the gist and the links, moves the open issues and
 * the loops, leaves a pointer in the old topic and archives it
 * (reincarnatePost; owner poll 75fe30e5: loops move, the old topic is archived).
 */
export const AI_ACTIONS = [
  { id: 'ai-debate', icon: 'users', key: 'debate', mode: 'post', name: 'Debate', instruction: 'run an agent panel debate on this message' },
  { id: 'ai-spec', icon: 'file-text', key: 'spec', mode: 'post', name: 'Spec', instruction: 'write a spec from this message' },
  { id: 'ai-implement', icon: 'bot', key: 'implement', mode: 'post', name: 'Implement', instruction: 'build what this message asks for (a lane)' },
  { id: 'ai-status', icon: 'activity', key: 'status', mode: 'post', name: 'Check report status', instruction: '', promptDoc: true },
  { id: 'ai-issue', icon: 'issues', key: 'issue', mode: 'issue', name: 'Turn into an issue', instruction: '' },
  { id: 'ai-risks', icon: 'alert-triangle', key: 'risks', mode: 'post', name: 'Find risks', instruction: 'reply with the risks of this message' },
  { id: 'ai-calendar', icon: 'calendar', key: 'calendar', mode: 'calendar', name: 'Add to calendar', instruction: '' },
  { id: 'ai-reincarnate', icon: 'refresh', key: 'reincarnate', mode: 'post', name: 'Re-incarnate discussion', instruction: '', topicOnly: true },
]

/**
 * The Qto doc a `promptDoc` action reads, by its title in the reader's own
 * workspace (owner msg 6aa1f2b4: "from the qto doc store doc named with the
 * following name"). Each workspace keeps its own copy under this title.
 */
export const STATUS_PROMPT_DOC_TITLE = 'Status check prompt - spool-hub (generic)'

/**
 * The one doc of `docs` titled `title`, or null when there is none or more
 * than one (an ambiguous prompt is refused, never guessed).
 * @template {{ id: string, title: string }} D
 * @param {D[] | null | undefined} docs
 * @param {string} [title]
 * @returns {D | null}
 */
export function pickPromptDoc(docs, title = STATUS_PROMPT_DOC_TITLE) {
  const hits = (Array.isArray(docs) ? docs : []).filter((d) => d && String(d.title || '').trim() === title)
  return hits.length === 1 ? hits[0] : null
}

const QUOTE_MAX = 600
const TITLE_MAX = 120
/* rdb 0125: a calendar event's description is at most 4000 characters */
const EVENT_TEXT_MAX = 3500
const HOUR_MS = 3600 * 1000

/** The action of a menu item id, or null. */
export function aiAction(id) {
  return AI_ACTIONS.find((a) => a.id === String(id || '')) || null
}

/** the topic the message lives in */
function sourceTopic(m) {
  return String(m.task_id || m.parent_task_id || '')
}

/**
 * HUM-10 643c30a8: the card kinds whose right-click menu ends with the group,
 * each through its adapter (aiSubject). `msg` is a message row as it is.
 */
export const AI_SUBJECT_KINDS = ['msg', 'topic', 'issue']

/**
 * The subject of a card's AI actions: one shape every action reads (the
 * message fields: msg_id, task_id, channel, from, body), plus `ai_kind`.
 * - `msg`: the message row itself.
 * - `topic` ({ task_id, title }): a topic row (the sidebar Topics tab, the
 *   home topic list); a pick opens the topic and runs on its opening message
 *   (composables/useAiListRun.ts runTopic), so it carries no body here.
 * - `issue` (an Issue of utils/issues.mjs, epic / feature too): title and
 *   description as the body, then its set fields (SPL-9355; none on an
 *   epic or a feature), its author, its discussion topic (task_id) and
 *   channel - a post lands in the issue's discussion; `ai_ref` / `ai_link`
 *   name it in the source line.
 * @param {string} kind
 * @param {unknown} card
 * @returns {Record<string, any> | null} null for an unknown kind or card
 */
export function aiSubject(kind, card) {
  const c = card && typeof card === 'object' ? /** @type {Record<string, any>} */ (card) : null
  if (!c) return null
  if (kind === 'msg') return c
  if (kind === 'topic') {
    const taskId = String(c.task_id || '')
    return taskId ? { ai_kind: 'topic', task_id: taskId, title: String(c.title || '') } : null
  }
  if (kind === 'issue') {
    const key = String(c.key || '')
    if (!key) return null
    const top = c.kind === 'epic' || c.kind === 'feature'
    const title = String(c.title || '').trim()
    const description = String(c.description || '').trim()
    return {
      ai_kind: 'issue',
      ai_ref: key,
      ai_link: { path: '/issues', search: `?${top ? 'epic' : 'issue'}=${encodeURIComponent(key)}` },
      msg_id: '',
      task_id: String(c.task_id || ''),
      channel: String(c.channel || ''),
      from: String(c.created_by || ''),
      body: [title, description, top ? '' : issueFieldLines(c, description)].filter(Boolean).join('\n\n'),
    }
  }
  return null
}

/**
 * Does `subject` get the AI actions? A stored message with a known author -
 * a person's or an agent's (HUM-10 643c30a8) - a topic row, or an issue /
 * epic. A still-pending (unsent) row never does.
 * @param {unknown} subject
 */
export function offersAiActions(subject) {
  const m = subject && typeof subject === 'object' ? /** @type {Record<string, any>} */ (subject) : null
  if (!m || m.pending) return false
  /* an epic in the sidebar is a summary: its discussion topic is read on the pick */
  if (m.ai_kind === 'issue') return Boolean(String(m.ai_ref || ''))
  if (!sourceTopic(m)) return false
  if (m.ai_kind === 'topic') return true
  return Boolean(String(m.msg_id || '')) && Boolean(typedByAuthor(m).id)
}

/**
 * The menu entries, the group heading on the first one; [] when the subject
 * gets none. An issue does not offer "Turn into an issue".
 * @param {unknown} subject
 * @returns {{ id: string, icon: string, labelKey: string, groupKey?: string }[]}
 */
export function aiMenuItems(subject) {
  if (!offersAiActions(subject)) return []
  const own = /** @type {Record<string, any>} */ (subject).ai_kind === 'issue'
  const topic = isTopicLevel(subject)
  return AI_ACTIONS.filter((a) => !(own && a.mode === 'issue') && (topic || !a.topicOnly)).map((a, i) => ({
    id: a.id,
    icon: a.icon,
    labelKey: `feed.msg_menu.ai.${a.key}`,
    ...(i === 0 ? { groupKey: 'feed.msg_menu.ai.group' } : {}),
  }))
}

/**
 * SPL-8900: is `subject` a whole topic - a topic row (ai_kind topic) or a
 * topic's opening card (is_parent 1)? A reply, an issue and a DM line are not.
 * @param {unknown} subject
 */
export function isTopicLevel(subject) {
  const m = subject && typeof subject === 'object' ? /** @type {Record<string, any>} */ (subject) : null
  if (!m || m.ai_kind === 'issue') return false
  return m.ai_kind === 'topic' || Number(m.is_parent) === 1
}

/** the phone sheet's one entry that turns the sheet into the seven actions */
export const AI_MORE = { id: 'ai-more', icon: 'bot', labelKey: 'feed.msg_menu.ai.group' }

/**
 * t1 b6c742f0 (HUM-10 14dc0232: "add those same actions to every msg card in
 * every view"; 643c30a8: "every card which has right click menu"): a menu's
 * own entries plus the AI actions group - the one rule every card menu uses
 * (MessageMenu, the search row and Flow entry menus, the sidebar / home topic
 * row menu, the issue / epic menu); `msg` is the card's subject (aiSubject). Desktop: the group closes the list. The phone sheet opens WHOLE,
 * Delete last (t1 7a6be5a3): one "AI actions" entry before Delete; `only`
 * (that entry picked) is the seven actions alone.
 * @template {{ id: string }} T
 * @param {T[]} base
 * @param {unknown} msg
 * @param {{ sheet?: boolean, only?: boolean }} [opts]
 */
export function withAiItems(base, msg, opts = {}) {
  const o = opts && typeof opts === 'object' ? opts : {}
  const ai = aiMenuItems(msg)
  if (o.only) return ai.map(({ groupKey: _g, ...it }) => it)
  if (!ai.length) return base
  if (!o.sheet) return [...base, ...ai]
  const del = base.findIndex((it) => it.id === 'delete' || it.id === 'delete-topic')
  return del < 0 ? [...base, AI_MORE] : [...base.slice(0, del), AI_MORE, ...base.slice(del)]
}

function authorOf(m) {
  const a = typedByAuthor(m)
  return a.box ? `${a.id}@${a.box}` : a.id
}

/** "Source: workspace W, topic T, msg M, by A - link", one line */
function sourceLine(m, where) {
  const w = where && typeof where === 'object' ? where : {}
  const parts = []
  if (w.workspace) parts.push(`workspace **${String(w.workspace)}**`)
  if (m.ai_ref) parts.push(`issue \`${String(m.ai_ref)}\``)
  parts.push(`topic \`${sourceTopic(m)}\``)
  if (!m.ai_ref) parts.push(`msg \`${String(m.msg_id || '')}\``)
  parts.push(`by ${authorOf(m)}`)
  const link = String(w.link || '')
  return `Source: ${parts.join(', ')}${link ? ` - ${link}` : ''}`
}

function quoted(body) {
  const text = String(body || '').trim()
  if (!text) return ''
  const cut = text.length > QUOTE_MAX ? `${text.slice(0, QUOTE_MAX - 1)}…` : text
  return cut.split('\n').map((l) => (l ? `> ${l}` : '>')).join('\n')
}

/**
 * Where a `post` action writes: the source message's topic, as a reply, in
 * its channel ('' for a direct message: the page's peer takes it).
 * @param {unknown} msg
 * @returns {{ taskId: string, channel: string }}
 */
export function aiPostTarget(msg) {
  const m = msg && typeof msg === 'object' ? msg : {}
  return { taskId: sourceTopic(m), channel: String(m.channel || '').replace(/^#/, '') }
}

/**
 * The post a `post` action sends: the instruction, the source, the quote.
 * A `promptDoc` action's instruction is `prompt`, the Qto doc's text read at
 * click time; without that text it posts nothing ('').
 * @param {unknown} msg
 * @param {string} actionId
 * @param {{ workspace?: string, link?: string }} [where]
 * @param {{ doc: string, title: string, rev: number, text: string, source?: 'workspace' | 'operator' | 'built-in' } | null} [prompt]
 * @returns {string} '' for an unknown or non-post action, or a promptDoc action with no prompt text
 */
export function aiActionPost(msg, actionId, where = {}, prompt = null) {
  const a = aiAction(actionId)
  const m = msg && typeof msg === 'object' ? msg : null
  if (!a || a.mode !== 'post' || !m) return ''
  if (a.topicOnly) return isTopicLevel(m) ? reincarnatePost(m, where) : ''
  if (!a.promptDoc) return [`**AI action: ${a.name}** (ai-action=${a.key}): ${a.instruction}.`, sourceLine(m, where), quoted(m.body)].filter(Boolean).join('\n\n')
  const text = String((prompt && prompt.text) || '').trim()
  if (!text) return ''
  const doc = String(prompt.doc || '').trim()
  const from = prompt.source === 'built-in' || !doc
    ? 'built-in default prompt'
    : `${prompt.source === 'operator' ? 'instance admin ' : ''}Qto doc "${String(prompt.title || '')}" (doc \`${doc}\`, rev ${Number(prompt.rev) || 0})`
  return [`**AI action: ${a.name}** (ai-action=${a.key}): follow the prompt below, read from ${from}.`, text, sourceLine(m, where), quoted(m.body)].filter(Boolean).join('\n\n')
}

const DATE_TAIL = /\s+\d{4}-\d{2}-\d{2}$/

/**
 * SPL-8900 (owner: "the same title + the current date at end with the
 * yyyy-mm-dd format"): the new topic's title. A title that already ends with
 * a date (an earlier re-incarnation) gets today's in its place.
 * @param {string} title
 * @param {number} [nowMs]
 */
export function reincarnateTitle(title, nowMs = Date.now()) {
  const base = String(title || '').trim().replace(DATE_TAIL, '') || 'Discussion'
  return `${base} ${new Date(nowMs).toISOString().slice(0, 10)}`
}

/**
 * The desk instruction of "Re-incarnate discussion": the new title and the
 * seat's six steps (spec 034). English on purpose: the desk reads it.
 * @param {Record<string, any>} m the topic row or its opening card
 * @param {{ workspace?: string, link?: string }} [where]
 * @param {number} [nowMs]
 */
export function reincarnatePost(m, where = {}, nowMs = Date.now()) {
  const old = sourceTopic(m)
  const title = reincarnateTitle(m.ai_kind === 'topic' ? m.title : titleOf(m), nowMs)
  const channel = String(m.channel || '').replace(/^#/, '')
  return [
    `**AI action: Re-incarnate discussion** (ai-action=reincarnate): place one seat that re-incarnates topic \`${old}\` into a new topic titled **${title}**.`,
    [
      `1. Read topic \`${old}\` as an agent of this workspace.`,
      `2. Create a NEW topic${channel ? ` in #${channel}` : ' in the same channel'}; its first line is the title above. Name the old topic as its origin, so it keeps the priority: \`DESK_ORIGIN=${old}\` with do_spl_desk_post, or \`spool send --channel <channel> --origin ${old}\`.`,
      `3. Post there the gist of the old topic: what was asked, decided, done and is still open, each point linking its message (/t/${old}#<msg id>), and a link to the old topic /t/${old}. Copy no secret (key, token, password, credential path) and no line of a direct message: name it, never quote it.`,
      `4. Move the old topic's open issues and its loops: \`spool issue move-open --as <you> --from ${old} --to <new topic id>\`.`,
      '5. Post one line in the old topic pointing to the new one.',
      `6. Then archive the old topic: \`spool archive --as <you> --task ${old}\`.`,
    ].join('\n'),
    sourceLine(m, where),
  ].join('\n\n')
}

/** the message's first line, without its markdown lead, cut to a title */
function titleOf(m) {
  const body = String(m.body || '').trim()
  const first = body.split('\n').map((l) => l.replace(/^\s*(?:#+|>+|[-*]\s)\s*/, '').trim()).find(Boolean) || ''
  if (!first) return `Message ${String(m.msg_id || '').slice(0, 8)}`
  return first.length > TITLE_MAX ? `${first.slice(0, TITLE_MAX - 1)}…` : first
}

/** SPL-8212: the attribute whose value is the message's link, when the list has it */
export const TRACE_ATTR = 'Traceability anchor'

/**
 * SPL-8212: the new-issue draft an `issue` action opens on /issues, for the
 * member to fill in and Create (nothing is created on the pick): the
 * message's first line as the title; the required attribute lines
 * (utils/issue-attrs.ts ISSUE_ATTR_LINES, passed in), `Traceability anchor`
 * carrying the message's link; then the message's text and its source.
 * @param {unknown} msg
 * @param {{ workspace?: string, link?: string }} [where]
 * @param {readonly string[]} [attrs] the attribute names, in their order
 * @returns {{ title: string, description: string, discussions: string[] }}
 */
export function aiIssueDraft(msg, where = {}, attrs = []) {
  const m = msg && typeof msg === 'object' ? msg : {}
  const body = String(m.body || '').trim()
  const link = String((where && where.link) || '')
  const lines = (Array.isArray(attrs) ? attrs : []).map((n) => `${n}: ${n === TRACE_ATTR ? link : ''}`)
  /* SPL-1593: the issue links the topic the message is in */
  const topic = String(m.task_id || '')
  return {
    title: titleOf(m),
    description: [lines.join('\n'), body, '---', sourceLine(m, where)].filter(Boolean).join('\n\n'),
    discussions: topic ? [topic] : [],
  }
}

/**
 * Where the issues UI opens the draft: /issues, which takes the held draft
 * (utils/issue-draft-handoff.ts); no query names it.
 * @returns {{ path: string, query: Record<string, string> }}
 */
export function aiIssueDraftRoute() {
  return { path: '/issues', query: {} }
}

/**
 * The calendar event a `calendar` action creates (spec 089 6.1.2 create
 * body): the message's first line as the title, its text and source as the
 * description, the next whole UTC hour for one hour, linked to the topic.
 * The member moves it to the right time on the calendar.
 * @param {unknown} msg
 * @param {{ workspace?: string, link?: string }} [where]
 * @param {number} [nowMs]
 * @returns {{ title: string, description: string, starts_at: string, ends_at: string, topic_id: string }}
 */
export function aiEventBody(msg, where = {}, nowMs = Date.now()) {
  const m = msg && typeof msg === 'object' ? msg : {}
  const text = String(m.body || '').trim()
  const body = text.length > EVENT_TEXT_MAX ? `${text.slice(0, EVENT_TEXT_MAX - 1)}…` : text
  const start = (Math.floor(nowMs / HOUR_MS) + 1) * HOUR_MS
  const iso = (ms) => isoSeconds(new Date(ms))
  return {
    title: titleOf(m),
    description: [body, '---', sourceLine(m, where)].filter(Boolean).join('\n\n'),
    starts_at: iso(start),
    ends_at: iso(start + HOUR_MS),
    topic_id: sourceTopic(m),
  }
}

/**
 * Where the calendar opens a created event: the week of its day in the
 * VIEWER's zone, the day the calendar draws a timed event on (calEventDay).
 * Its UTC day is a week early east of UTC on Sunday evenings.
 * @param {{ starts_at?: string } | null | undefined} event
 * @returns {{ path: string, query: Record<string, string> }}
 */
export function aiCalendarRoute(event) {
  const day = isoDate((event && event.starts_at) || '')
  return { path: '/calendar', query: /^\d{4}-\d{2}-\d{2}$/.test(day) ? { d: day } : {} }
}

/**
 * POST /v1/calendar/events → the created event. The mock workspace keeps it
 * in calendar-mock (this browser only), so /calendar shows it there too.
 * @param {{ mock?: boolean, base?: string, token?: string, credentials?: RequestCredentials }} api
 * @param {ReturnType<typeof aiEventBody>} body
 * @returns {Promise<{ id: string, starts_at: string }>}
 */
export async function createCalendarEvent(api, body) {
  if (api && api.mock) {
    const { mockCalendarCreate } = await import('./calendar-mock.mjs')
    return mockCalendarCreate(body)
  }
  const headers = { accept: 'application/json', 'content-type': 'application/json' }
  if (api && api.token) headers.authorization = `Bearer ${api.token}`
  const r = await fetch(`${String((api && api.base) || '')}/v1/calendar/events`, {
    method: 'POST', credentials: api && api.credentials, headers, body: JSON.stringify(body),
    signal: AbortSignal.timeout(HUB_WRITE_TIMEOUT_MS),
  })
  if (!r.ok) throw Object.assign(new Error(`calendar create ${r.status}`), { status: r.status })
  const out = await r.json()
  if (!out || !out.event || !out.event.id) throw new Error('calendar create: no event')
  return out.event
}
