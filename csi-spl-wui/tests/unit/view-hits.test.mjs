// Spec 209 section 6 (row W3, SPL-8768): the hits of a view or a tag - each
// kind's icon and section, the row's menu, what a live frame does to a listed
// topic, the line a stored view runs, and the tag list over every kind.
// RED CONTROLS: send a person to searchTarget's /dm and "opens for real" fails;
// drop ?kinds=all and the last test fails.
//
// Run: node tests/unit/view-hits.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { importTs } from './lib/load-ts.mjs'
import { SEARCH_GROUPS, normalizeSearchResponse } from '../../src/utils/search-results.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'

const { viewHitIcon, viewHitMenu, viewHitPath, withTopicFrame, withTopicMessage } = await importTs('src/utils/view-hits.ts')
const { viewLine } = await importTs('src/utils/saved-views.ts')
const icons = readFileSync(new URL('../../src/utils/uiIcons.ts', import.meta.url), 'utf8')
const UUID = '3e4e8e2b-ca74-4a21-b308-257b78817bc8'

describe('a hit of a view', () => {
  it('has its kind\'s icon (the table of section 6)', () => {
    const want = { topics: 'hash', messages: 'messages', files: 'paperclip', issues: 'issues', docs: 'notes', calendars: 'calendar', channels: 'hash', users: 'user', robots: 'bot', boxes: 'server', contacts: 'user', events: 'activity' }
    for (const [type, icon] of Object.entries(want)) {
      assert.ok(SEARCH_GROUPS.includes(type), type)
      assert.equal(viewHitIcon(type), icon)
      assert.match(icons, new RegExp(`\\n  ${icon}: \\[`), icon)
    }
    assert.equal(viewHitIcon('no-such-kind'), undefined)
  })
  it('opens for real in its own section', () => {
    const cases = [
      [{ type: 'issues', issue_key: 'SPL-7' }, '/issues?issue=SPL-7'],
      [{ type: 'docs', doc_id: UUID, top: true }, `/workspace/docs?doc=${UUID}&view=doc`],
      [{ type: 'calendars', id: UUID, starts_at: '2026-12-03T09:00:00Z' }, `/calendar?d=2026-12-03&event=${UUID}`],
      [{ type: 'channels', channel: 'general' }, '/channel/general'],
      [{ type: 'users', id: 'HUM-3' }, '/people/HUM-3'],
      [{ type: 'robots', id: 'c-004', box: 'box-a' }, '/monitoring/agents/c-004%40box-a'],
      [{ type: 'boxes', box_id: 'box-a' }, '/monitoring/boxes/box-a'],
      [{ type: 'contacts', contact_id: 'k1' }, '/people/contact/k1'],
      [{ type: 'events', event_id: 9 }, '/monitoring/events#9'],
      [{ type: 'topics', task_id: 't1' }, ''],
    ]
    for (const [row, path] of cases) assert.equal(viewHitPath(row), path, row.type)
  })
  it('has Open, Copy link and Open in a new tab; another workspace has Open only', () => {
    assert.deepEqual(viewHitMenu({ type: 'topics', task_id: 't1', channel: 'general' }).map((i) => i.id), ['open', 'copy', 'tab'])
    assert.deepEqual(viewHitMenu({ type: 'issues', issue_key: 'SPL-7' }).map((i) => i.id), ['open', 'copy', 'tab'])
    assert.deepEqual(viewHitMenu({ type: 'tenants', tenant_id: 't2' }).map((i) => i.id), ['open'])
  })
})

describe('the line a stored view runs', () => {
  it('its types are the one type: term, unless the line picks its kinds itself', () => {
    assert.equal(viewLine({ q: 'tag:a', types: null }), 'tag:a')
    assert.equal(viewLine({ q: 'tag:a', types: 'topic,issue' }), 'tag:a type:topic,issue')
    assert.equal(viewLine({ q: 'type:doc x', types: 'topic' }), 'type:doc x')
  })
})

describe('a live frame on the listed hits', () => {
  const list = () => normalizeSearchResponse({ groups: {
    topics: { results: [{ task_id: 't1', channel: 'general', count: 2, last_ts: '2026-12-01T10:00:00Z', title: { text: 'A', highlights: [] } }, { task_id: 't2', channel: 'ops', title: { text: 'B', highlights: [] } }], next: null },
    messages: { results: [{ msg_id: 'm1', task_id: 't9', parent_task_id: 't1', channel: 'general', snippet: { text: 'x', highlights: [] } }], next: null },
    issues: { results: [{ key: 'SPL-7', task_id: 't1', title: { text: 'I', highlights: [] } }], next: null },
  } })
  const keys = (r) => r.groups.flatMap((g) => g.items.map((i) => i.key)).sort()
  it('an archived topic\'s topic and message hits leave; an issue stays', () => {
    assert.deepEqual(keys(withTopicFrame(list(), { type: 'topic_archived', archived: true, task_id: 't1' })), ['issues:SPL-7', 'topics:t2'])
  })
  it('a paused and a moved topic change their own rows only', () => {
    const paused = withTopicFrame(list(), { type: 'topic_paused', task_id: 't1', paused: true })
    const moved = withTopicFrame(list(), { type: 'topic_moved', task_id: 't2', channel: 'general' })
    const rows = (r) => Object.fromEntries(r.groups.flatMap((g) => g.items.map((i) => [i.key, i])))
    assert.equal(rows(paused)['topics:t1'].paused, true)
    assert.equal(rows(paused)['topics:t2'].paused, undefined)
    assert.equal(rows(moved)['topics:t2'].channel, 'general')
  })
  it('a topic that lost the page\'s tag leaves a tag\'s page, not a saved view', () => {
    const f = { type: 'topic_tags', task_id: 't2', tags: ['x'] }
    assert.ok(!keys(withTopicFrame(list(), f, ['billing'])).includes('topics:t2'))
    assert.ok(keys(withTopicFrame(list(), f, ['x'])).includes('topics:t2'))
    assert.ok(keys(withTopicFrame(list(), f)).includes('topics:t2'))
  })
  it('a frame of another topic changes nothing at all', () => {
    const r = list()
    assert.equal(withTopicFrame(r, { type: 'topic_archived', archived: true, task_id: 'other' }), r)
    assert.equal(withTopicMessage(r, { task_id: 'other', ts: '2026-12-02T10:00:00Z' }), r)
  })
  it('a new message counts once in its topic\'s row', () => {
    const top = (r) => r.groups.find((g) => g.type === 'topics').items[0]
    const one = withTopicMessage(list(), { task_id: 'r1', parent_task_id: 't1', ts: '2026-12-02T10:00:00Z' })
    assert.deepEqual([top(one).count, top(one).last_ts], [3, '2026-12-02T10:00:00Z'])
    assert.equal(withTopicMessage(one, { task_id: 'r1', parent_task_id: 't1', ts: '2026-12-02T10:00:00Z' }), one)
  })
})

describe('the tag list', () => {
  it('Views asks for every kind, Channels for its topics as before', async () => {
    const urls = []
    const fetchFn = async (url) => {
      urls.push(String(url))
      return new Response(JSON.stringify({ tags: [{ slug: 'billing', count: 3 }] }), { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const api = createSpoolClient({ fetchFn, mock: false, base: 'https://hub.example.com', token: 'tok' })
    assert.deepEqual(await api.listTopicTags({ all: true }), [{ slug: 'billing', count: 3 }])
    await api.listTopicTags()
    assert.match(urls[0], /\/v1\/view\/topic-tags\?kinds=all$/)
    assert.match(urls[1], /\/v1\/view\/topic-tags$/)
  })
})
