// Spec 209 row W2 (SPL-8767; owner HUM-10, t1 3d9033fa: "one shuld be able to
// save any search as a view"), below the components:
// - stores/views.ts: a save shows at once and is taken back on the hub's 409;
//   rename, edit, reorder and remove the same; a list read that a write
//   overtook is read again; `views_changed` and a reconnect read it again;
// - utils/saved-views-client.mjs: the five calls on the wire (views-v1.md) and
//   the mock tenant's refusals; the `views_changed` frame of live-ws.mjs;
// - utils/saved-views.ts: what each surface saves, and a refusal's sentence.
// RED CONTROLS: drop `list.value = before` in the store and the rollback cases
// fail; drop the `at !== rev` check and the overtaken read case fails.
// Row W5 (SPL-8770), the hub's built-in Unanswered polls: first, never in a
// PATCH, a DELETE or an order, outside the 100. RED CONTROLS: send `ids` as they
// came in reorder() and the order case fails; drop `builtin` in viewRow() and
// the wire case fails.
//
// Run: node --test tests/unit/views-store.test.mjs
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createPinia, defineStore, setActivePinia } from 'pinia'
import { createLiveClient } from '../../src/utils/live-ws.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

const tick = () => new Promise((r) => setTimeout(r, 0))
const view = (n, over = {}) => ({ view_id: `id-${n}`, name: `View ${n}`, q: `tag:t${n}`, sort: 'newest', types: null, ...over })
const refusal = (status, token) => Object.assign(new Error(token), { status, token })
/** A promise the test settles itself. */
function gate() {
  const g = {}
  g.done = new Promise((yes, no) => { g.yes = yes; g.no = no })
  return g
}

const hub = { rows: [], calls: [], next: [] }
const frames = []
const reconnects = []
const fakeApi = {
  mock: false,
  async views(op, ...args) {
    hub.calls.push([op, ...args])
    const g = hub.next[0]?.op === op ? hub.next.shift() : null
    if (g) return g.done
    if (op === 'list') return hub.rows.map((v) => ({ ...v }))
    throw new Error(`no answer planned for ${op}`)
  },
}
/** The next `op` waits for the returned gate. */
function plan(op) {
  const g = { op, ...gate() }
  hub.next.push(g)
  return g
}
const { useViewsStore } = await importTsStubbed('src/stores/views.ts', {
  pinia: { defineStore },
  '~/composables/useSpoolApi': { useSpoolApi: () => fakeApi },
  '~/composables/useLive': { useLive: () => ({ onViews: (fn) => frames.push(fn), onReconnected: (fn) => reconnects.push(fn) }) },
}, { client: true })
const sv = await importTsStubbed('src/utils/saved-views.ts')

describe('stores/views.ts', () => {
  let store
  const names = () => store.list.map((v) => v.name)
  const lists = () => hub.calls.filter(([op]) => op === 'list').length
  beforeEach(async () => {
    Object.assign(hub, { rows: [view(1), view(2), view(3)], calls: [], next: [] })
    frames.length = 0
    reconnects.length = 0
    setActivePinia(createPinia())
    store = useViewsStore()
    assert.equal(hub.calls.length, 0, 'nothing is read before the section opens')
    await store.load()
  })

  it('a save is in the list at once, last, and takes the hub\'s id', async () => {
    const g = plan('save')
    const done = store.save({ name: 'Deploy', q: 'deploy', sort: 'relevance' })
    await tick()
    assert.deepEqual(names(), ['View 1', 'View 2', 'View 3', 'Deploy'])
    assert.equal(store.list[3].pending, true)
    g.yes(view(4, { name: 'Deploy', q: 'deploy', sort: 'relevance' }))
    assert.equal((await done).view_id, 'id-4')
    assert.deepEqual(store.list[3], view(4, { name: 'Deploy', q: 'deploy', sort: 'relevance' }))
  })
  it('a 409 takes the save back, throws it and reads the list again', async () => {
    const g = plan('save')
    const done = store.save({ name: 'view 1', q: 'deploy' })
    await tick()
    assert.equal(store.list.length, 4)
    const again = plan('list') // held, so what is seen first is the rollback itself
    g.no(refusal(409, 'view_name_taken'))
    await assert.rejects(done, { status: 409, token: 'view_name_taken' })
    assert.deepEqual(names(), ['View 1', 'View 2', 'View 3'])
    again.yes([view(1), view(2), view(3), view(9)])
    await tick()
    assert.deepEqual(names(), ['View 1', 'View 2', 'View 3', 'View 9'], 'what another tab saved')
  })
  it('rename, edit, reorder and remove show at once and roll back', async () => {
    const cases = [
      ['edit', () => store.rename('id-2', 'Two'), ['View 1', 'Two', 'View 3']],
      ['edit', () => store.edit('id-3', { name: 'Three', q: 'x' }), ['View 1', 'View 2', 'Three']],
      ['order', () => store.reorder(['id-3', 'id-1', 'id-2']), ['View 3', 'View 1', 'View 2']],
      ['remove', () => store.remove('id-1'), ['View 2', 'View 3']],
    ]
    for (const [op, act, shown] of cases) {
      const g = plan(op)
      const done = act()
      await tick()
      assert.deepEqual(names(), shown, op)
      const again = plan('list')
      g.no(refusal(500, 'internal'))
      await assert.rejects(done, { status: 500 })
      assert.deepEqual(names(), ['View 1', 'View 2', 'View 3'], `${op} rolled back`)
      again.yes(hub.rows)
      await tick()
    }
  })
  it('removing a view that is gone already is done, not an error', async () => {
    const g = plan('remove')
    const done = store.remove('id-1')
    await tick()
    g.no(refusal(404, 'not_found'))
    await done
    assert.deepEqual(names(), ['View 2', 'View 3'])
  })
  it('writes run one after another: a refused one leaves the next one alone', async () => {
    const a = plan('edit')
    const first = store.rename('id-1', 'One')
    const second = store.rename('id-2', 'Two')
    await tick()
    assert.deepEqual(hub.calls.filter(([op]) => op === 'edit').length, 1)
    const b = plan('edit')
    a.no(refusal(409, 'view_name_taken'))
    await assert.rejects(first)
    await tick()
    hub.rows = [view(1), view(2, { name: 'Two' }), view(3)]
    b.yes(view(2, { name: 'Two' }))
    await second
    assert.deepEqual(names(), ['View 1', 'Two', 'View 3'])
  })
  it('a list read that a save overtook is dropped and read again', async () => {
    const old = plan('list')
    frames[0]({ type: 'views_changed' })
    await tick()
    const g = plan('save')
    const done = store.save({ name: 'Deploy', q: 'deploy' })
    await tick()
    g.yes(view(4, { name: 'Deploy' }))
    await done
    hub.rows = [view(1), view(2), view(3), view(4, { name: 'Deploy' })]
    old.yes([view(1), view(2), view(3)])
    for (let i = 0; i < 5; i++) {
      await tick()
      assert.equal(names().at(-1), 'Deploy', 'never off the screen')
    }
    assert.equal(lists(), 3)
  })
  it('a views_changed frame and a reconnect read the list again', async () => {
    for (const fire of [frames[0], reconnects[0]]) {
      hub.rows = [...hub.rows, view(hub.rows.length + 1)]
      fire()
      await tick()
      assert.equal(store.list.length, hub.rows.length)
    }
    assert.equal(lists(), 3)
  })
  it('an offline read keeps the held list and fails its caller', async () => {
    plan('list').no(refusal(500, 'internal'))
    await assert.rejects(store.load())
    assert.equal(store.list.length, 3)
  })
  it('is full at 100 views', async () => {
    hub.rows = Array.from({ length: 99 }, (_, i) => view(i))
    await store.load()
    assert.equal(store.full, false)
    hub.rows.push(view(99))
    await store.load()
    assert.equal(store.full, true)
  })

  describe('the built-in Unanswered polls (4.9)', () => {
    const BUILTIN = view(0, { view_id: '00000000-0000-4000-8000-000000000001', name: 'Unanswered polls', q: 'has:poll is:unanswered', builtin: true })
    const writes = () => hub.calls.filter(([op]) => op !== 'list')
    beforeEach(async () => {
      hub.rows = [view(1), BUILTIN, view(2)] // out of place on purpose
      await store.load()
      hub.calls = []
    })

    it('is first, and is not one of the stored views', () => {
      assert.deepEqual(names(), ['Unanswered polls', 'View 1', 'View 2'])
      assert.deepEqual(store.stored.map((v) => v.name), ['View 1', 'View 2'])
    })
    it('is in no order that is sent, and stays first before and after the answer', async () => {
      const g = plan('order')
      const done = store.reorder(['id-2', BUILTIN.view_id, 'id-1'])
      await tick()
      assert.deepEqual(writes(), [['order', ['id-2', 'id-1']]])
      assert.deepEqual(names(), ['Unanswered polls', 'View 2', 'View 1'])
      g.yes([view(2), view(1), BUILTIN])
      await done
      assert.deepEqual(names(), ['Unanswered polls', 'View 2', 'View 1'])
    })
    it('a rename, an edit and a delete of it are refused here: nothing is sent, nothing changes', async () => {
      for (const act of [() => store.rename(BUILTIN.view_id, 'x'), () => store.edit(BUILTIN.view_id, { q: 'x' }), () => store.remove(BUILTIN.view_id)]) {
        await assert.rejects(act(), { status: 409, token: 'built_in_view' })
      }
      assert.deepEqual(writes(), [])
      assert.deepEqual(names(), ['Unanswered polls', 'View 1', 'View 2'])
    })
    it('takes no place of the 100', async () => {
      hub.rows = [BUILTIN, ...Array.from({ length: 99 }, (_, i) => view(i))]
      await store.load()
      assert.equal(store.list.length, 100)
      assert.equal(store.full, false)
      hub.rows.push(view(99))
      await store.load()
      assert.equal(store.full, true)
    })
  })
})

describe('the client\'s five calls', () => {
  it('live: views-v1\'s routes, bodies and refusals', async () => {
    const sent = []
    let answer = { status: 200, body: {} }
    const api = createSpoolClient({
      base: 'https://hub.example.com', mock: false, door: 'session',
      fetchFn: async (url, init) => {
        sent.push([init.method || 'GET', url.replace('https://hub.example.com', ''), init.body ? JSON.parse(init.body) : null])
        return new Response(answer.status === 204 ? null : JSON.stringify(answer.body), { status: answer.status, headers: { 'content-type': 'application/json' } })
      },
    })
    answer.body = { views: [{ ...view(1), position: 0, updated_at: 'x' }] }
    assert.deepEqual(await api.views('list'), [view(1)])
    await api.views('order', ['id-1'])
    answer = { status: 201, body: { view: view(2) } }
    assert.deepEqual(await api.views('save', { name: 'View 2', q: 'tag:t2', sort: 'newest' }), view(2))
    await api.views('edit', 'id-2', { name: 'Two' })
    answer = { status: 204 }
    await api.views('remove', 'id-2')
    assert.deepEqual(sent, [
      ['GET', '/v1/views', null],
      ['PUT', '/v1/views/order', { view_ids: ['id-1'] }],
      ['POST', '/v1/views', { name: 'View 2', q: 'tag:t2', sort: 'newest' }],
      ['PATCH', '/v1/views/id-2', { name: 'Two' }],
      ['DELETE', '/v1/views/id-2', null],
    ])
    answer = { status: 409, body: { error: 'views_cap', detail: 'full' } }
    await assert.rejects(api.views('save', { name: 'x', q: 'x' }), { status: 409, token: 'views_cap', detail: 'full' })
  })
  it('live: the hub\'s built-in view keeps its mark, a stored one has none', async () => {
    const rows = [{ ...view(0), builtin: true, position: 0 }, { ...view(1), builtin: 'yes', position: 0 }]
    const api = createSpoolClient({
      base: 'https://hub.example.com', mock: false, door: 'session',
      fetchFn: async () => new Response(JSON.stringify({ views: rows }), { status: 200, headers: { 'content-type': 'application/json' } }),
    })
    assert.deepEqual(await api.views('list'), [view(0, { builtin: true }), view(1)])
  })
  it('mock: a built-in row is refused as the hub does, and stays first', async () => {
    const mem = new Map([['spool.mock.views', JSON.stringify([view(0, { builtin: true }), view(1), view(2)])]])
    globalThis.localStorage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) }
    try {
      const api = createSpoolClient({ mock: true })
      await assert.rejects(api.views('edit', 'id-0', { name: 'z' }), { status: 409, token: 'built_in_view' })
      await assert.rejects(api.views('remove', 'id-0'), { status: 409, token: 'built_in_view' })
      await assert.rejects(api.views('order', ['id-0', 'id-2', 'id-1']), { status: 400, token: 'bad_order' })
      assert.deepEqual((await api.views('order', ['id-2', 'id-1'])).map((v) => v.view_id), ['id-0', 'id-2', 'id-1'])
    } finally {
      delete globalThis.localStorage
    }
  })
  it('mock: kept in the browser, with the hub\'s refusals', async () => {
    const mem = new Map()
    globalThis.localStorage = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, String(v)), removeItem: (k) => mem.delete(k) }
    try {
      const api = createSpoolClient({ mock: true })
      const a = await api.views('save', { name: ' Café ', q: 'deploy' })
      assert.equal(a.name, 'Café')
      await assert.rejects(api.views('save', { name: 'CAFE', q: 'x' }), { status: 409, token: 'view_name_taken' })
      await assert.rejects(api.views('save', { name: ' ', q: 'x' }), { token: 'bad_view_name' })
      await assert.rejects(api.views('save', { name: 'x', q: ' ' }), { token: 'bad_query' })
      const b = await api.views('save', { name: 'B', q: 'x' })
      await assert.rejects(api.views('order', [a.view_id]), { token: 'bad_order' })
      await assert.rejects(api.views('order', [a.view_id, a.view_id]), { token: 'bad_order' })
      await api.views('order', [b.view_id, a.view_id])
      assert.deepEqual((await createSpoolClient({ mock: true }).views('list')).map((v) => v.name), ['B', 'Café'], 'a new page reads them')
      await api.views('remove', a.view_id)
      await assert.rejects(api.views('edit', a.view_id, { name: 'z' }), { status: 404, token: 'not_found' })
      for (let i = 1; i < 100; i++) await api.views('save', { name: `n${i}`, q: 'x' })
      await assert.rejects(api.views('save', { name: 'one more', q: 'x' }), { status: 409, token: 'views_cap' })
    } finally {
      delete globalThis.localStorage
    }
  })
  it('the views_changed frame reaches onViews', () => {
    let ws
    class FakeWS {
      constructor() { ws = this; this.readyState = 0; this.on = {} }
      addEventListener(t, fn) { (this.on[t] ||= []).push(fn) }
      send() {}
      close() {}
    }
    const got = []
    createLiveClient({ url: 'ws://x', WebSocketImpl: FakeWS, onViews: (f) => got.push(f) }).connect()
    const ev = { data: JSON.stringify({ type: 'views_changed' }) }
    ws.onmessage?.(ev)
    for (const fn of ws.on.message || []) fn(ev)
    assert.deepEqual(got, [{ type: 'views_changed' }])
  })
})

describe('utils/saved-views.ts', () => {
  it('each surface\'s search line', () => {
    assert.equal(sv.tagViewQuery(['billing', 'q4-plan']), 'tag:billing tag:q4-plan')
    assert.equal(sv.calendarViewQuery('  planning day '), 'type:calendar planning day')
    assert.equal(sv.calendarViewQuery('  '), '')
  })
  it('the name offered is the line, cut to 80 characters and never through one', () => {
    assert.equal(sv.viewNameFor('  tag:a \n b '), 'tag:a b')
    assert.equal(sv.viewNameFor('😀'.repeat(90)), '😀'.repeat(80))
  })
  it('knows a line that picks its own kinds', () => {
    for (const q of ['type:doc x', 'x TYPE:doc', '(kind:issue)']) assert.equal(sv.picksKinds(q), true, q)
    for (const q of ['x', 'subtype:doc', 'type doc', '']) assert.equal(sv.picksKinds(q), false, q)
  })
  it('the built-in view is named in the reader\'s language, any other as it was saved', () => {
    const t = (key) => `<${key}>`
    assert.equal(sv.viewName(view(0, { builtin: true }), t), '<views.builtin_unanswered_polls>')
    assert.equal(sv.viewName(view(1), t), 'View 1')
  })
  it('one place up or down; none past an end', () => {
    const rows = [view(1), view(2), view(3)]
    assert.deepEqual(sv.stepView(rows, 'id-2', -1), ['id-2', 'id-1', 'id-3'])
    assert.deepEqual(sv.stepView(rows, 'id-2', 1), ['id-1', 'id-3', 'id-2'])
    assert.equal(sv.stepView(rows, 'id-1', -1), null)
    assert.equal(sv.stepView(rows, 'id-3', 1), null)
    assert.equal(sv.stepView(rows, 'nope', 1), null)
  })
  it('every refusal of 4.6 has its sentence, any other the general one', () => {
    const en = JSON.parse(readFileSync(new URL('../../i18n/locales/en.json', import.meta.url), 'utf8'))
    const seen = new Set()
    for (const token of ['view_name_taken', 'views_cap', 'bad_view_name', 'bad_query', 'bad_sort', 'bad_order', 'not_found', 'demo_read_only', 'internal']) {
      const { key } = sv.viewRefusal(refusal(400, token))
      assert.equal(typeof key.split('.').reduce((o, k) => o?.[k], en), 'string', token)
      seen.add(key)
    }
    assert.equal(seen.size, 9)
    assert.equal(sv.viewRefusal(null).key, 'views.failed')
    assert.equal(sv.viewRefusal({ token: 'bad_query', detail: 'why' }).params.detail, 'why')
  })
})
