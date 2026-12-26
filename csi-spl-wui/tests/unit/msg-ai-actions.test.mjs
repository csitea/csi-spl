// t1 b6c742f0 (HUM-10): the AI actions group in the menu of a message - a
// person's or (HUM-10 643c30a8) an agent's, never a pending row - and of every
// card kind with a right-click menu (topic row, issue / epic, through
// aiSubject), and what each action sends: the
// instruction post (same topic, quoting the source), the issue body, and the
// calendar event body (POST /v1/calendar/events, spec 089 6.1.2). HUM-10
// 274e8b18: Analyse is gone; Check report status posts the text of the
// workspace's status check Qto doc, read at the pick, and nothing without it.
// Run: node tests/unit/msg-ai-actions.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import {
  AI_ACTIONS, AI_SUBJECT_KINDS, STATUS_PROMPT_DOC_TITLE, aiActionPost, isTopicLevel, reincarnatePost, reincarnateTitle, aiCalendarRoute, aiEventBody, TRACE_ATTR, aiIssueDraft, aiIssueDraftRoute, aiMenuItems, aiPostTarget, aiSubject, createCalendarEvent, offersAiActions, pickPromptDoc, withAiItems,
} from '../../src/utils/msg-ai-actions.mjs'
import { setTimeZoneSource } from '../../src/utils/date-iso.mjs'
import { calEventDay } from '../../src/utils/calendar-drag.mjs'
import { importTs } from './lib/load-ts.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = (rel) => readFileSync(join(WUI, rel), 'utf8')
const TASK = 'b6c742f0-163c-4833-b369-b918a2d56c34'
const person = { msg_id: 'm-1', task_id: TASK, from: 'HUM-24', from_box: 'box-wui', channel: 'general', body: 'Ship the export\nby Friday', is_parent: 0 }
const agent = { ...person, msg_id: 'm-2', from: 'c-002', from_box: 'box-a' }
const where = { workspace: 'acme', link: 'https://example.com/t/' + TASK + '#m-1' }
const LOCALES = readdirSync(join(WUI, 'i18n/locales')).filter((f) => f.endsWith('.json')).map((f) => f.slice(0, -5))

describe('a person\'s message and an agent\'s (HUM-10 643c30a8)', () => {
  it('offers the group on a person\'s message, a guest\'s, and a line a person typed at an agent', () => {
    assert.equal(offersAiActions(person), true)
    assert.equal(offersAiActions({ ...person, from: 'GST-3' }), true)
    assert.equal(offersAiActions({ ...agent, typed_by: 'HUM-10' }), true)
  })
  it('an agent\'s message gets the same seven, legacy id or new', () => {
    assert.equal(offersAiActions(agent), true)
    assert.equal(offersAiActions({ ...person, from: 'CLE-77' }), true)
    assert.deepEqual(aiMenuItems(agent).map((i) => i.id), aiMenuItems(person).map((i) => i.id))
  })
  it('an agent\'s message, turned into an issue, credits the agent', () => {
    assert.match(aiIssueDraft(agent, where).description, /msg `m-2`, by c-002@box-a/)
    assert.match(aiActionPost(agent, 'ai-risks', where), /by c-002@box-a/)
  })
  it('a pending agent row has none either', () => {
    assert.equal(offersAiActions({ ...agent, pending: true }), false)
    assert.deepEqual(aiMenuItems({ ...agent, pending: true, waiting: true }), [])
  })
  it('never on an unknown sender, a pending row or a row with no topic', () => {
    assert.equal(offersAiActions({ ...person, from: '' }), false)
    assert.equal(offersAiActions({ ...person, pending: true }), false)
    assert.equal(offersAiActions({ ...person, task_id: '', parent_task_id: '' }), false)
    assert.equal(offersAiActions(null), false)
  })
  it('lists the seven actions in order, the group heading on the first', () => {
    const items = aiMenuItems(person)
    assert.deepEqual(items.map((i) => i.id), ['ai-debate', 'ai-spec', 'ai-implement', 'ai-status', 'ai-issue', 'ai-risks', 'ai-calendar'])
    assert.equal(items[0].groupKey, 'feed.msg_menu.ai.group')
    assert.equal(items.filter((i) => i.groupKey).length, 1)
    for (const i of items) assert.match(i.labelKey, /^feed\.msg_menu\.ai\.[a-z]+$/)
  })
  it('every label and the heading exist in every locale', () => {
    for (const loc of ['en', 'bg', 'fi', 'he', 'uk']) {
      const menu = JSON.parse(src(`i18n/locales/${loc}.json`)).feed.msg_menu
      const ai = menu.ai
      for (const a of AI_ACTIONS) assert.ok(ai[a.key], `${loc} ${a.key}`)
      assert.ok(ai.group && ai.failed && menu.ai_prompt_missing, loc)
      assert.equal(ai.analyse, undefined, `${loc}: Analyse is gone`)
    }
    for (const loc of LOCALES) {
      const menu = JSON.parse(src(`i18n/locales/${loc}.json`)).feed.msg_menu
      /* the refusal sits beside the ai labels, out of the core catalogue (i18n-split.test.mjs) */
      assert.ok(menu.ai.status && menu.ai_prompt_missing && !menu.ai.prompt_missing, loc)
    }
    assert.equal(JSON.parse(src('i18n/locales/en.json')).feed.msg_menu.ai.issue, 'Turn into an issue')
  })
  it('MessageCard passes every message, an agent\'s too', () => {
    assert.match(src('src/components/MessageCard.vue'), /:ai-msg="msg"/)
  })
})

describe('the post', () => {
  it('Find risks quotes the source and carries the instruction', () => {
    const text = aiActionPost(person, 'ai-risks', where)
    assert.match(text, /^\*\*AI action: Find risks\*\* \(ai-action=risks\): reply with the risks of this message\./)
    assert.match(text, new RegExp(`Source: workspace \\*\\*acme\\*\\*, topic \`${TASK}\`, msg \`m-1\`, by HUM-24@box-wui - https://example\\.com/t/${TASK}#m-1`))
    assert.match(text, /\n\n> Ship the export\n> by Friday$/)
  })
  it('each post action has its own instruction; issue and calendar are not posts', () => {
    assert.match(aiActionPost(person, 'ai-debate'), /run an agent panel debate on this message/)
    assert.match(aiActionPost(person, 'ai-spec'), /write a spec from this message/)
    assert.match(aiActionPost(person, 'ai-implement'), /build what this message asks for \(a lane\)/)
    assert.match(aiActionPost(person, 'ai-risks'), /reply with the risks of this message/)
    assert.equal(aiActionPost(person, 'ai-issue'), '')
    assert.equal(aiActionPost(person, 'ai-calendar'), '')
    assert.equal(aiActionPost(person, 'nope'), '')
  })
  it('a long body is cut in the quote', () => {
    const text = aiActionPost({ ...person, body: 'x'.repeat(2000) }, 'ai-risks')
    assert.ok(text.length < 900, String(text.length))
    assert.match(text, /…$/)
  })
  it('goes to the same topic, as a reply, in the message\'s channel', () => {
    assert.deepEqual(aiPostTarget(person), { taskId: TASK, channel: 'general' })
    assert.deepEqual(aiPostTarget({ ...person, channel: '#ops' }), { taskId: TASK, channel: 'ops' })
    assert.deepEqual(aiPostTarget({ ...person, channel: null }), { taskId: TASK, channel: '' })
  })
})

describe('Check report status (HUM-10 274e8b18)', () => {
  const prompt = { doc: 'd7850703-f30e-410a-bea3-fe2bd05819e8', title: STATUS_PROMPT_DOC_TITLE, rev: 22, text: '# 1. Prerequisites\n\nWhat is the status of this topic?' }
  it('replaces Analyse in the list, a post action with no instruction in code', () => {
    assert.equal(AI_ACTIONS.some((a) => a.key === 'analyse' || a.id === 'ai-analyse'), false)
    const a = AI_ACTIONS.find((x) => x.id === 'ai-status')
    assert.equal(a.mode, 'post')
    assert.equal(a.promptDoc, true)
    assert.equal(a.instruction, '')
    assert.equal(JSON.parse(src('i18n/locales/en.json')).feed.msg_menu.ai.status, 'Check report status')
  })
  it('the doc text goes into the post, with the doc it came from, the source and the quote', () => {
    const text = aiActionPost(person, 'ai-status', where, prompt)
    assert.match(text, /^\*\*AI action: Check report status\*\* \(ai-action=status\): follow the prompt below, read from Qto doc "Status check prompt - spool-hub \(generic\)" \(doc `d7850703-f30e-410a-bea3-fe2bd05819e8`, rev 22\)\./)
    assert.match(text, /\n\n# 1\. Prerequisites\n\nWhat is the status of this topic\?\n\nSource: workspace \*\*acme\*\*, topic/)
    assert.match(text, /\n\n> Ship the export\n> by Friday$/)
  })
  it('no prompt, or a prompt with no text, posts nothing', () => {
    assert.equal(aiActionPost(person, 'ai-status', where), '')
    assert.equal(aiActionPost(person, 'ai-status', where, null), '')
    assert.equal(aiActionPost(person, 'ai-status', where, { ...prompt, text: '  \n ' }), '')
  })
  it('the doc is the one titled so in the workspace; none or two is refused', () => {
    const doc = { id: 'd1', title: STATUS_PROMPT_DOC_TITLE }
    assert.equal(STATUS_PROMPT_DOC_TITLE, 'Status check prompt - spool-hub (generic)')
    assert.equal(pickPromptDoc([{ id: 'x', title: 'Handbook' }, doc]), doc)
    assert.equal(pickPromptDoc([{ id: 'x', title: 'Handbook' }]), null)
    assert.equal(pickPromptDoc([doc, { ...doc, id: 'd2' }]), null)
    assert.equal(pickPromptDoc(null), null)
  })
  it('wired: read at the pick through the doctree client, an empty post is never sent, the bar reads it once', () => {
    const run = src('src/utils/msg-ai-run.ts')
    assert.match(run, /export async function readPromptDoc\(/)
    const reader = src('src/utils/ai-prompt-doc.ts')
    /* one name per auto-imported util export (Nuxt warns on a duplicate) */
    assert.match(reader, /export async function readStatusPromptDoc\(/)
    assert.doesNotMatch(reader, /function readPromptDoc\(/)
    /* a new doc's empty starter headings are no prompt (R7 N1) */
    assert.match(reader, /if \(!r\.items\.some\(\(it\) => it\.title\.trim\(\) \|\| it\.body\.trim\(\) \|\| it\.attrs\?\.src\)\) throw missing\(\)/)
    assert.match(reader, /docGet<StatusPromptReply>\(api, '\/status-prompt'\)/)
    /* never -doctree-api: its ws_doctree.* keys would join the first screen's catalogue (ci_home_gzip_kb) */
    assert.doesNotMatch(reader + run, /['"][^'"\n]*-doctree-api['"]/)
    assert.match(run, /if \(!text\) throw Object\.assign\(new Error\('nothing to post'\)/)
    assert.ok(run.indexOf("if (!text) throw") < run.indexOf('await deps.send(text'), 'the empty check comes before the send')
    assert.match(run, /'prompt_missing' \? PROMPT_MISSING_KEY/)
    assert.doesNotMatch(run, /['"]feed\.msg_menu\.ai_prompt_missing['"]/, 'a quoted key would pull it into core')
    const bar = src('src/composables/useTopicBulkActions.ts')
    assert.match(bar, /run\.readPromptDoc\(api\)/)
    assert.match(bar, /prompt === null \? false : each\(/)
    /* the selection bar's AI actions menu lists AI_ACTIONS (spec 186 7.1.8) */
    /* SPL-8212: but the issue action, which opens one draft to Create */
    assert.match(src('src/components/TopicBulkAiMenu.vue'), /const all = AI_ACTIONS\.filter\(\(a\) => a\.mode !== 'issue'\)\.map\(/)
    /* SPL-9430: no Re-incarnate (a new topic, refused in #issues) while only issue discussions are ticked */
    assert.match(src('src/components/TopicBulkAiMenu.vue'), /store\.picks\.every\(isIssuePick\) \? all\.filter\(\(a\) => !a\.topicOnly\) : all/)
  })
})

describe('Turn into an issue (SPL-8212: a prefilled draft)', () => {
  it('titles the draft with the first line and links the source', () => {
    const b = aiIssueDraft({ ...person, body: '## Ship the export\nby Friday' }, where)
    assert.equal(b.title, 'Ship the export')
    assert.match(b.description, /^## Ship the export\nby Friday\n\n---\n\nSource: workspace \*\*acme\*\*/)
    assert.equal(aiIssueDraft({ ...person, body: '' }).title, 'Message m-1')
    assert.deepEqual(aiIssueDraft(person, where).discussions, [TASK])
  })
  it('opens with the attribute lines, the message link under Traceability anchor', () => {
    const lines = aiIssueDraft(person, where, ['Context / Why', TRACE_ATTR]).description.split('\n')
    assert.equal(TRACE_ATTR, 'Traceability anchor')
    assert.deepEqual(lines.slice(0, 3), ['Context / Why: ', `Traceability anchor: ${where.link}`, ''])
    assert.equal(aiIssueDraft(person, where, ['Context / Why']).description.split('\n')[0], 'Context / Why: ')
  })
  it('opens /issues, never an issue key: nothing is created on the pick', () => {
    assert.deepEqual(aiIssueDraftRoute(), { path: '/issues', query: {} })
    const run = src('src/utils/msg-ai-run.ts')
    assert.doesNotMatch(run, /createIssue/)
    assert.match(run, /holdIssueDraft\(aiIssueDraft\(msg, where, ISSUE_ATTR_LINES\)\)/)
  })
})

describe('Add to calendar', () => {
  const now = Date.parse('2026-10-06T14:35:12Z')
  it('creates a one-hour event at the next whole hour, linked to the topic', () => {
    const b = aiEventBody(person, where, now)
    assert.deepEqual(Object.keys(b).sort(), ['description', 'ends_at', 'starts_at', 'title', 'topic_id'])
    assert.equal(b.title, 'Ship the export')
    assert.equal(b.starts_at, '2026-10-06T15:00:00Z')
    assert.equal(b.ends_at, '2026-10-06T16:00:00Z')
    assert.equal(b.topic_id, TASK)
    assert.match(b.description, /Source: workspace \*\*acme\*\*, topic/)
  })
  it('keeps the description inside rdb 0125\'s 4000 characters', () => {
    assert.ok(aiEventBody({ ...person, body: 'y'.repeat(9000) }, where, now).description.length <= 4000)
  })
  it('opens the event\'s week on /calendar', () => {
    assert.deepEqual(aiCalendarRoute({ starts_at: '2026-10-06T15:00:00Z' }), { path: '/calendar', query: { d: '2026-10-06' } })
    assert.deepEqual(aiCalendarRoute(null), { path: '/calendar', query: {} })
  })
  /* wf 10 e2e red every Sunday 20-23Z east of UTC: the event is local Monday,
     the calendar draws the viewer's week, so the route must name that day */
  it('opens the event\'s LOCAL day, the day the calendar draws it on', () => {
    const sun2030 = Date.parse('2026-10-11T20:30:00Z')
    const ev = aiEventBody(person, where, sun2030)
    assert.equal(ev.starts_at, '2026-10-11T21:00:00Z')
    setTimeZoneSource(() => 'Europe/Helsinki')
    try {
      assert.equal(calEventDay(ev), '2026-10-12')
      assert.deepEqual(aiCalendarRoute(ev).query, { d: calEventDay(ev) })
    } finally { setTimeZoneSource(() => '') }
    setTimeZoneSource(() => 'UTC')
    try {
      assert.deepEqual(aiCalendarRoute(ev).query, { d: '2026-10-11' })
    } finally { setTimeZoneSource(() => '') }
  })
  it('POSTs the body to /v1/calendar/events with the session', async () => {
    const seen = []
    const prev = globalThis.fetch
    globalThis.fetch = async (url, init) => {
      seen.push({ url, init })
      return { ok: true, status: 201, json: async () => ({ event: { id: 'e-1', starts_at: '2026-10-06T15:00:00Z' } }) }
    }
    try {
      const ev = await createCalendarEvent({ base: 'https://hub.example.com', token: 'tok', credentials: 'include' }, aiEventBody(person, where, now))
      assert.equal(ev.id, 'e-1')
    } finally {
      globalThis.fetch = prev
    }
    assert.equal(seen.length, 1)
    assert.equal(seen[0].url, 'https://hub.example.com/v1/calendar/events')
    assert.equal(seen[0].init.method, 'POST')
    assert.equal(seen[0].init.headers.authorization, 'Bearer tok')
    assert.equal(JSON.parse(seen[0].init.body).topic_id, TASK)
  })
  it('a refusal is an error, not a silent success', async () => {
    const prev = globalThis.fetch
    globalThis.fetch = async () => ({ ok: false, status: 403, json: async () => ({}) })
    try {
      await assert.rejects(createCalendarEvent({ base: 'x' }, aiEventBody(person, where, now)), /403/)
    } finally {
      globalThis.fetch = prev
    }
  })
})

describe('every message menu, one rule (t1 b6c742f0, HUM-10 14dc0232)', () => {
  const base = [{ id: 'open' }, { id: 'copy' }, { id: 'delete' }]
  const ids = (list) => list.map((i) => i.id)
  const SEVEN = ['ai-debate', 'ai-spec', 'ai-implement', 'ai-status', 'ai-issue', 'ai-risks', 'ai-calendar']
  it('desktop: the menu\'s own entries, then the seven', () => {
    assert.deepEqual(ids(withAiItems(base, person)), ['open', 'copy', 'delete', ...SEVEN])
  })
  it('phone: one AI actions entry before Delete, Delete stays last', () => {
    assert.deepEqual(ids(withAiItems(base, person, { sheet: true })), ['open', 'copy', 'ai-more', 'delete'])
    assert.deepEqual(ids(withAiItems([{ id: 'original' }], person, { sheet: true })), ['original', 'ai-more'])
  })
  it('that entry picked: the seven alone, no heading', () => {
    const only = withAiItems(base, person, { sheet: true, only: true })
    assert.deepEqual(ids(only), SEVEN)
    assert.ok(only.every((i) => !i.groupKey))
  })
  it('an agent\'s message ends with the seven too (643c30a8)', () => {
    assert.deepEqual(ids(withAiItems(base, agent)), ['open', 'copy', 'delete', ...SEVEN])
    assert.deepEqual(ids(withAiItems(base, agent, { sheet: true })), ['open', 'copy', 'ai-more', 'delete'])
  })
  it('a pending row keeps the menu as it is', () => {
    assert.equal(withAiItems(base, { ...person, pending: true }), base)
    assert.equal(withAiItems(base, { ...agent, pending: true }, { sheet: true }), base)
  })
  it('a search hit and a Flow entry carry what the rule reads', () => {
    const hit = { type: 'messages', key: 'k', msg_id: 'm-9', task_id: TASK, from: 'HUM-2', from_box: 'box-wui', snippet: { text: 'x' } }
    assert.equal(offersAiActions(hit), true)
    assert.equal(offersAiActions({ ...hit, from: 'c-007' }), true)
  })
  it('the card menu, the search row menu and the Flow menu all use it', () => {
    assert.match(src('src/composables/useAiMenuGroup.ts'), /withAiItems\(/)
    assert.match(src('src/components/MessageMenu.vue'), /useAiMenuGroup\(/)
    assert.match(src('src/components/SearchRowMenu.vue'), /useAiMenuGroup\(/)
    /* spec 130: a folded Flow line's menu acts on its topic (menuAi), an old entry on its row */
    assert.match(src('src/components/FlowList.vue'), /:ai-msg="menuAi"/)
    assert.match(src('src/components/SearchSidePanel.vue'), /:ai-msg=/)
    assert.match(src('src/components/MessageCard.vue'), /:ai-msg="msg"/)
  })
})

describe('every card with a right-click menu, one adapter per kind (HUM-10 643c30a8)', () => {
  const SEVEN = ['ai-debate', 'ai-spec', 'ai-implement', 'ai-status', 'ai-issue', 'ai-risks', 'ai-calendar']
  const ids = (list) => list.map((i) => i.id)
  const issue = {
    kind: 'issue', key: 'SPL-12', title: 'Export as PDF', description: 'Weekly, from the reports page.',
    task_id: TASK, channel: 'issues', created_by: 'c-007',
  }
  it('names the kinds', () => {
    assert.deepEqual(AI_SUBJECT_KINDS, ['msg', 'topic', 'issue'])
  })
  it('msg: the message row as it is; an unknown kind or card is null', () => {
    assert.equal(aiSubject('msg', person), person)
    assert.equal(aiSubject('channel', { channel_id: 'ops' }), null)
    assert.equal(aiSubject('issue', null), null)
    assert.equal(aiSubject('issue', { title: 'no key' }), null)
    assert.equal(aiSubject('topic', { title: 'no id' }), null)
  })
  it('topic: a topic row gets the seven and Re-incarnate (SPL-8900), its opener is read on the pick', () => {
    const t = aiSubject('topic', { task_id: TASK, title: 'Release plan' })
    assert.deepEqual(t, { ai_kind: 'topic', task_id: TASK, title: 'Release plan' })
    assert.equal(offersAiActions(t), true)
    assert.deepEqual(ids(aiMenuItems(t)), [...SEVEN, 'ai-reincarnate'])
    assert.equal(aiMenuItems(t)[0].groupKey, 'feed.msg_menu.ai.group')
  })
  it('issue: six actions - an issue is not turned into an issue', () => {
    const s = aiSubject('issue', issue)
    assert.equal(offersAiActions(s), true)
    assert.deepEqual(ids(aiMenuItems(s)), SEVEN.filter((id) => id !== 'ai-issue'))
    assert.equal(aiMenuItems(s)[0].groupKey, 'feed.msg_menu.ai.group')
  })
  it('issue: title and description are the subject, its author and discussion topic carry over', () => {
    const s = aiSubject('issue', issue)
    assert.equal(s.body, 'Export as PDF\n\nWeekly, from the reports page.')
    assert.deepEqual(aiPostTarget(s), { taskId: TASK, channel: 'issues' })
    const text = aiActionPost(s, 'ai-risks', { workspace: 'acme', link: 'https://example.com/issues?issue=SPL-12' })
    assert.match(text, /^\*\*AI action: Find risks\*\*/)
    assert.match(text, new RegExp(`Source: workspace \\*\\*acme\\*\\*, issue \`SPL-12\`, topic \`${TASK}\`, by c-007 - https://example\\.com/issues\\?issue=SPL-12`))
    assert.doesNotMatch(text, /msg `/)
    assert.match(text, /\n\n> Export as PDF\n>\n> Weekly, from the reports page\.$/)
    const ev = aiEventBody(s, {}, Date.parse('2026-10-06T14:35:12Z'))
    assert.equal(ev.title, 'Export as PDF')
    assert.equal(ev.topic_id, TASK)
  })
  it('issue: its own link - an epic opens its list', () => {
    assert.deepEqual(aiSubject('issue', issue).ai_link, { path: '/issues', search: '?issue=SPL-12' })
    assert.deepEqual(aiSubject('issue', { key: 'SPL-3', kind: 'epic', title: 'Reports' }).ai_link, { path: '/issues', search: '?epic=SPL-3' })
  })
  it('an epic summary (no discussion topic yet) still offers the group: the pick reads the issue', () => {
    assert.equal(offersAiActions(aiSubject('issue', { key: 'SPL-3', kind: 'epic', title: 'Reports' })), true)
  })
  it('wired: the issue / epic menu uses the one group; no topic row is left to carry it', () => {
    /* t1 e4bfddb1: the topic rows (rail Topics tab, the Topics home) are gone,
       and SidebarRowAi with them; a topic's AI actions are on its card */
    const row = src('src/components/SidebarRowMenu.vue')
    assert.doesNotMatch(row, /SidebarRowAi|msg-ai-actions|useAiMenuGroup/)
    assert.equal(existsSync(join(WUI, 'src/components/SidebarRowAi.vue')), false)
    /* r13-06: the page's context menu is composables/useIssueCtxMenu.ts */
    assert.match(src('src/pages/issues.vue'), /useIssueCtxMenu\(\{/)
    const issues = src('src/composables/useIssueCtxMenu.ts')
    assert.match(issues, /useAiMenuGroup\(/)
    assert.match(issues, /aiSubject\('issue'/)
    assert.match(src('src/composables/useAiListRun.ts'), /async function runTopic\(/)
  })
})

describe('Check report status fallback (SPL-7642)', () => {
  it('names "built-in" when the prompt came from the built-in default, and doc id + rev for operator fallback', () => {
    const builtIn = aiActionPost(person, 'ai-status', where, {
      doc: '', title: STATUS_PROMPT_DOC_TITLE, rev: 0, text: 'Default check text', source: 'built-in',
    })
    assert.match(builtIn, /built-in/i)
    assert.doesNotMatch(builtIn, /doc ``/)
    assert.match(builtIn, /Default check text/)

    const op = aiActionPost(person, 'ai-status', where, {
      doc: 'op-doc-1', title: STATUS_PROMPT_DOC_TITLE, rev: 15, text: 'Operator check text', source: 'operator',
    })
    assert.match(op, /instance admin Qto doc "Status check prompt - spool-hub \(generic\)" \(doc `op-doc-1`, rev 15\)/)
    assert.match(op, /Operator check text/)
  })

  it('built-in default prompt text matches the hub constant StatusPromptDefaultText', async () => {
    const goPath = join(WUI, '../csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_status_prompt.go')
    const goSrc = readFileSync(goPath, 'utf8')
    const m = goSrc.match(/const StatusPromptDefaultText = ([\s\S]*?)\n\n/)
    assert.ok(m, 'StatusPromptDefaultText constant found in hub')
    const goText = [...m[1].matchAll(/"((?:\\.|[^"\\])*)"/g)].map((x) => JSON.parse(`"${x[1]}"`)).join('')
    const { readStatusPromptDoc } = await importTs('src/utils/ai-prompt-doc.ts')
    const prev = globalThis.fetch
    globalThis.fetch = async (url) => {
      if (String(url).endsWith('/status-prompt')) return { ok: false, status: 404, json: async () => ({}) }
      return { ok: true, status: 200, json: async () => ({ docs: [] }) }
    }
    try {
      const bi = await readStatusPromptDoc({ mock: false, base: 'https://hub.example.com', token: 't', credentials: 'include' })
      assert.equal(bi.source, 'built-in')
      assert.equal(bi.text, goText)
    } finally {
      globalThis.fetch = prev
    }
  })

  it('readStatusPromptDoc reads GET /v1/workspace/doctree/status-prompt: own wins, no doc falls back (operator or built-in), two refused', async () => {
    const { readStatusPromptDoc } = await importTs('src/utils/ai-prompt-doc.ts')
    const api = { mock: false, base: 'https://hub.example.com', token: 'tok', credentials: 'include' }
    const seen = []
    const prev = globalThis.fetch
    let reply = null
    globalThis.fetch = async (url, init) => {
      seen.push({ url: String(url), init })
      return reply(String(url))
    }
    try {
      // 1. No own doc -> hub returns operator fallback
      reply = () => ({
        ok: true, status: 200,
        json: async () => ({ source: 'operator', doc: 'op-1', title: STATUS_PROMPT_DOC_TITLE, rev: 12, text: 'Operator prompt' }),
      })
      const op = await readStatusPromptDoc(api)
      assert.equal(op.source, 'operator')
      assert.equal(op.doc, 'op-1')
      assert.equal(op.rev, 12)
      assert.equal(op.text, 'Operator prompt')
      assert.equal(seen[0].url, 'https://hub.example.com/v1/workspace/doctree/status-prompt')
      assert.equal(seen[0].init.headers.authorization, 'Bearer tok')

      // 2. No doc anywhere -> hub returns built-in default
      reply = () => ({
        ok: true, status: 200,
        json: async () => ({ source: 'built-in', doc: '', title: STATUS_PROMPT_DOC_TITLE, rev: 0, text: 'Built-in prompt' }),
      })
      const bi = await readStatusPromptDoc(api)
      assert.equal(bi.source, 'built-in')
      assert.equal(bi.doc, '')
      assert.equal(bi.text, 'Built-in prompt')

      // 3. Own doc -> hub returns workspace copy
      reply = () => ({
        ok: true, status: 200,
        json: async () => ({ source: 'workspace', doc: 'own-1', title: STATUS_PROMPT_DOC_TITLE, rev: 4, text: 'Own prompt' }),
      })
      const own = await readStatusPromptDoc(api)
      assert.equal(own.source, 'workspace')
      assert.equal(own.doc, 'own-1')
      assert.equal(own.text, 'Own prompt')

      // 4. Two copies (409) -> refused with token prompt_missing
      reply = () => ({ ok: false, status: 409, json: async () => ({ error: 'prompt_ambiguous' }) })
      await assert.rejects(() => readStatusPromptDoc(api), (e) => e && e.token === 'prompt_missing')

      // 5. Empty own doc (422) -> refused with token prompt_missing
      reply = () => ({ ok: false, status: 422, json: async () => ({ error: 'prompt_empty' }) })
      await assert.rejects(() => readStatusPromptDoc(api), (e) => e && e.token === 'prompt_missing')

      // 6. Legacy hub (404 on /status-prompt) with 0 own docs -> built-in default; 2 own docs -> refused
      reply = (u) => {
        if (u.endsWith('/status-prompt')) return { ok: false, status: 404, json: async () => ({ error: 'not_found' }) }
        return { ok: true, status: 200, json: async () => ({ docs: [{ id: 'other', title: 'Handbook', rev: 1 }] }) }
      }
      const legacyBuiltIn = await readStatusPromptDoc(api)
      assert.equal(legacyBuiltIn.source, 'built-in')
      assert.ok(legacyBuiltIn.text.length > 0)

      reply = (u) => {
        if (u.endsWith('/status-prompt')) return { ok: false, status: 404, json: async () => ({ error: 'not_found' }) }
        return { ok: true, status: 200, json: async () => ({ docs: [{ id: 'a', title: STATUS_PROMPT_DOC_TITLE, rev: 1 }, { id: 'b', title: STATUS_PROMPT_DOC_TITLE, rev: 1 }] }) }
      }
      await assert.rejects(() => readStatusPromptDoc(api), (e) => e && e.token === 'prompt_missing')
    } finally {
      globalThis.fetch = prev
    }
  })
})

/* SPL-8900 (HUM-10, t1 35d083a3; spec 034 "Re-incarnate a discussion"):
   "Re-incarnate discussion" is a topic-level action. RED CONTROL: without the
   topicOnly filter in aiMenuItems a reply lists it (case 1 fails). */
describe('Re-incarnate discussion (SPL-8900)', () => {
  const ids = (list) => list.map((i) => i.id)
  const opener = { ...person, msg_id: TASK, body: '## Ship the export\nby Friday', is_parent: 1 }
  const NOW = Date.parse('2026-12-21T23:59:59Z')
  it('offered on a topic row and a topic\'s opening card, never on a reply or an issue', () => {
    assert.equal(ids(aiMenuItems(person)).includes('ai-reincarnate'), false)
    assert.equal(ids(aiMenuItems(agent)).includes('ai-reincarnate'), false)
    assert.equal(ids(aiMenuItems(opener)).at(-1), 'ai-reincarnate')
    assert.equal(ids(aiMenuItems({ ai_kind: 'topic', task_id: TASK, title: 'x' })).at(-1), 'ai-reincarnate')
    const issue = aiSubject('issue', { kind: 'issue', key: 'SPL-12', title: 'T', task_id: TASK, created_by: 'c-007' })
    assert.equal(ids(aiMenuItems(issue)).includes('ai-reincarnate'), false)
    assert.equal(isTopicLevel({ ...opener, is_parent: '1' }), true)
    assert.equal(isTopicLevel(null), false)
  })
  it('the new title is the old one plus today (UTC) as yyyy-mm-dd, one date only', () => {
    assert.equal(reincarnateTitle('Release plan', NOW), 'Release plan 2026-12-21')
    assert.equal(reincarnateTitle('Release plan 2026-11-02', NOW), 'Release plan 2026-12-21')
    assert.equal(reincarnateTitle('Plan for 2026-11-02 launch', NOW), 'Plan for 2026-11-02 launch 2026-12-21')
    assert.equal(reincarnateTitle('  ', NOW), 'Discussion 2026-12-21')
    assert.equal(reincarnateTitle('x', Date.parse('2026-12-31T23:30:00-05:00')), 'x 2027-01-01')
  })
  it('the post asks the desk for the seat: title, the six steps, the move command, no-secret rule, the source', () => {
    const text = reincarnatePost(opener, where, NOW)
    assert.match(text, /^\*\*AI action: Re-incarnate discussion\*\* \(ai-action=reincarnate\): /)
    assert.match(text, /titled \*\*Ship the export 2026-12-21\*\*/)
    assert.match(text, /Create a NEW topic in #general/)
    /* SPL-9433: the new topic names the old one as its origin, so it takes its priority */
    assert.match(text, new RegExp(`^2\\. .*\`DESK_ORIGIN=${TASK}\` .*\`spool send --channel <channel> --origin ${TASK}\``, 'm'))
    assert.match(text, new RegExp(`/t/${TASK}`))
    assert.match(text, new RegExp(`spool issue move-open --as <you> --from ${TASK} --to <new topic id>`))
    assert.match(text, /Copy no secret .* and no line of a direct message/)
    assert.match(text, /^5\. Post one line in the old topic pointing to the new one\.$/m)
    /* owner poll 75fe30e5: the loops move with the issues, the old topic is archived after the pointer */
    assert.match(text, /^4\. Move the old topic's open issues and its loops: /m)
    assert.match(text, new RegExp(`^6\\. Then archive the old topic: \`spool archive --as <you> --task ${TASK}\`\\.$`, 'm'))
    assert.match(text, /Source: workspace \*\*acme\*\*/)
    assert.match(aiActionPost(opener, 'ai-reincarnate', where), /ai-action=reincarnate/)
  })
  it('posts nothing for a reply, even when called directly', () => {
    assert.equal(aiActionPost(person, 'ai-reincarnate', where), '')
  })
  it('a topic row is titled by the row, its channel unknown: "the same channel"', () => {
    const text = reincarnatePost({ ai_kind: 'topic', task_id: TASK, title: 'Release plan' }, {}, NOW)
    assert.match(text, /titled \*\*Release plan 2026-12-21\*\*/)
    assert.match(text, /Create a NEW topic in the same channel/)
  })
})
