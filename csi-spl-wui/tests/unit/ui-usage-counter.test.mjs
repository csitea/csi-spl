// SPL-7607 (spec 027 lazy-load study row L0): the usage counter sends
// allow-listed open counts only (no user, session, text or URL), its key
// list is the hub's, it counts through markers the templates already carry,
// and it is reached only through perf-rum.mjs's dynamic import (0 B on the
// first screen; the build measurement is in the commit body).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync, statSync } from 'node:fs'
import { dirname, join, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import { UI_FEATURE_KEYS, UI_MARKS, uiRouteKey } from '../../src/utils/ui-usage-keys.mjs'
import { UI_FAIL_STOP, UI_OPENS_MAX, createUiCounts, startUiUsage, uiMarkKey } from '../../src/utils/ui-usage-counter.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')

function walk(dir, out = []) {
  for (const n of readdirSync(dir)) {
    const p = join(dir, n)
    if (statSync(p).isDirectory()) walk(p, out)
    else if (/\.(vue|ts|mjs|js)$/.test(n)) out.push(p)
  }
  return out
}
const SRC = walk(join(WUI, 'src')).map((p) => ({ rel: relative(WUI, p), text: readFileSync(p, 'utf8') }))

/* an element with a marker, inside a parent, the way closest() walks */
function el(attrs, parent = null, tagName = 'BUTTON') {
  return {
    tagName,
    parent,
    parentElement: parent,
    getAttribute: (a) => attrs[a] ?? null,
    closest(sel) {
      for (let e = this; e; e = e.parent) {
        if (sel.split(',').some((s) => e.getAttribute(s.slice(1, -1)) !== null)) return e
      }
      return null
    },
  }
}

/* a window and document whose listeners, timers and sends the test drives */
function fakeWin(path = '/channel/c-1') {
  const on = {}
  const add = (t, fn) => { (on[t] ||= []).push(fn) }
  const rm = (t, fn) => { on[t] = (on[t] || []).filter((f) => f !== fn) }
  const w = { on, sent: [], beacons: [], timers: [], intervals: [], status: 202 }
  w.location = { pathname: path }
  w.document = { visibilityState: 'visible', addEventListener: add, removeEventListener: rm }
  w.addEventListener = add
  w.removeEventListener = rm
  w.setTimeout = (fn) => { w.timers.push(fn) }
  w.setInterval = (fn) => { w.intervals.push(fn); return w.intervals.length }
  w.clearInterval = () => { w.intervals = [] }
  w.navigator = { sendBeacon: (url, body) => { w.beacons.push({ url, body }); return true } }
  w.fetchFn = async (url, init) => {
    w.sent.push({ url, init })
    if (w.status === 'throw') throw new Error('offline')
    return { status: w.status }
  }
  w.fire = (t, e = {}) => { for (const fn of on[t] || []) fn(e) }
  w.tick = () => { for (const fn of w.timers.splice(0)) fn() }
  w.flush = async () => { for (const fn of w.intervals) fn(); await new Promise((r) => setImmediate(r)) }
  return w
}

describe('ui usage keys', () => {
  it('are the hub allow-list, key for key', () => {
    const go = read('../csi-spl-api/src/go/spool-hub-api/internal/store/ui_feature_counts.go')
    const block = go.match(/var UIFeatureKeys = \[\]string\{([\s\S]*?)\n\}/)
    assert.ok(block, 'store.UIFeatureKeys found')
    const goKeys = [...block[1].matchAll(/"([a-z]+:[a-z0-9_]+)"/g)].map((m) => m[1]).sort()
    assert.deepEqual([...UI_FEATURE_KEYS], goKeys)
  })

  it('every key has the rdb 0365 shape', () => {
    for (const k of UI_FEATURE_KEYS) assert.match(k, /^(dialog|panel|action|composer|route):[a-z0-9_]{1,40}$/)
  })

  it('every marker is on a template today (a renamed marker turns this red, not the counts silent)', () => {
    for (const mark of Object.keys(UI_MARKS)) {
      const re = new RegExp(`data-test(?:id)?="${mark}"`)
      assert.ok(SRC.some((f) => /\.vue$/.test(f.rel) && re.test(f.text)), `no template carries data-test(id)="${mark}"`)
    }
  })

  it('a route key is the page kind, never the id after it', () => {
    const cases = {
      '/': 'route:home', '/lobby': 'route:lobby', '/t/0b6e1d2a-1111-4222-8333-444455556666': 'route:topic',
      '/channel/c-17?x=1': 'route:channel', '/dm/h-42': 'route:dm', '/fi/calendar': 'route:calendar',
      '/tenant-settings/billing': 'route:tenant_settings', '/fi': 'route:home', '/nope/x': 'route:other',
      '/constructor': 'route:other', '/__proto__': 'route:other',
    }
    for (const [p, k] of Object.entries(cases)) assert.equal(uiRouteKey(p), k, p)
  })
})

describe('ui usage counter', () => {
  it('counts a marked click, refuses an unlisted key and caps a key', () => {
    const c = createUiCounts()
    c.add('panel:user_menu')
    c.add('panel:not_listed')
    c.add('route:/t/123')
    for (let i = 0; i < UI_OPENS_MAX + 5; i++) c.add('composer:send')
    assert.deepEqual(c.take(), { 'panel:user_menu': 1, 'composer:send': UI_OPENS_MAX })
    assert.equal(c.take(), null, 'taken counts are gone')
    assert.equal(uiMarkKey(el({ 'data-testid': 'x' }, el({ 'data-test': 'user-menu-trigger' }), 'SPAN')), 'panel:user_menu')
    assert.equal(uiMarkKey(el({ 'data-test': 'not-a-listed-mark' })), '')
    assert.equal(uiMarkKey(null), '')
  })

  it('sends {counts} and nothing else: no user, session, text or URL leaves the browser', async () => {
    const w = fakeWin('/t/0b6e1d2a-1111-4222-8333-444455556666')
    const stop = startUiUsage({ url: 'https://hub.example.com/v1/perf/ui-counts', win: w, fetchFn: w.fetchFn, ready: () => true })
    const card = el({ 'data-test': 'msg-menu-btn', 'data-user': 'FirstName LastName' }, el({ 'data-testid': 'message-text-secret' }))
    w.fire('click', { target: card })
    w.fire('click', { target: el({ 'data-testid': 'user-menu-trigger' }) })
    w.fire('keydown', { key: '@', target: { tagName: 'TEXTAREA', value: 'hello secret text @' } })
    w.fire('keydown', { key: 'a', target: { tagName: 'TEXTAREA' } })
    w.fire('dragstart', {})
    w.location.pathname = '/calendar'
    w.tick()
    await w.flush()
    assert.equal(w.sent.length, 1)
    const { url, init } = w.sent[0]
    assert.equal(url, 'https://hub.example.com/v1/perf/ui-counts')
    assert.equal(init.headers['content-type'], 'text/plain')
    const body = JSON.parse(init.body)
    assert.deepEqual(Object.keys(body), ['counts'])
    assert.deepEqual(body.counts, { 'route:topic': 1, 'panel:msg_menu': 1, 'panel:user_menu': 1, 'composer:mention': 1, 'action:drag_move': 1, 'route:calendar': 1 })
    for (const k of Object.keys(body.counts)) assert.ok(UI_FEATURE_KEYS.includes(k), k)
    for (const leak of ['0b6e1d2a', 'FirstName', 'secret', 'hello', 'session', 'user_id', '/t/']) assert.ok(!init.body.includes(leak), `body carries ${leak}`)
    await w.flush()
    assert.equal(w.sent.length, 1, 'nothing counted, nothing sent')
    stop()
    assert.equal((w.on.click || []).length, 0, 'stop() removes the listeners')
  })

  it('waits for a session, keeps counts over a failed send, stops after repeated failures', async () => {
    let ready = false
    const w = fakeWin('/lobby')
    startUiUsage({ url: 'https://hub.example.com/v1/perf/ui-counts', win: w, fetchFn: w.fetchFn, ready: () => ready })
    await w.flush()
    assert.equal(w.sent.length, 0, 'no session: no send')
    ready = true
    w.status = 'throw'
    await w.flush()
    w.fire('click', { target: el({ 'data-testid': 'attach' }) })
    await w.flush()
    assert.deepEqual(JSON.parse(w.sent[1].init.body).counts, { 'route:lobby': 1, 'composer:attach': 1 }, 'the failed counts came back')
    for (let i = 0; i < UI_FAIL_STOP; i++) await w.flush()
    const n = w.sent.length
    w.fire('click', { target: el({ 'data-testid': 'attach' }) })
    await w.flush()
    assert.equal(w.sent.length, n, `stopped after ${UI_FAIL_STOP} failures in a row`)
  })

  it('sends the rest in a beacon when the tab hides', () => {
    const w = fakeWin('/notes')
    startUiUsage({ url: 'https://hub.example.com/v1/perf/ui-counts', win: w, fetchFn: w.fetchFn })
    w.document.visibilityState = 'hidden'
    w.fire('visibilitychange')
    assert.equal(w.beacons.length, 1)
    assert.deepEqual(JSON.parse(w.beacons[0].body), { counts: { 'route:notes': 1 } })
  })
})

describe('0 B on the first screen', () => {
  it('only perf-rum.mjs reaches the counter, and only through a dynamic import()', () => {
    const users = SRC.filter((f) => /ui-usage-counter|ui-usage-keys/.test(f.text) && !/utils\/ui-usage-(counter|keys)\.mjs$/.test(f.rel))
    assert.deepEqual(users.map((f) => f.rel), ['src/utils/perf-rum.mjs'])
    const rum = users[0].text
    assert.match(rum, /import\('\.\/ui-usage-counter\.mjs'\)/)
    assert.doesNotMatch(rum, /^import [^\n]*ui-usage/m, 'no static import')
  })

  it('perf-rum.mjs itself stays a dynamic import of the plugin', () => {
    const plugin = read('src/plugins/perf-rum.client.ts')
    assert.match(plugin, /import\('~\/utils\/perf-rum\.mjs'\)/)
    assert.doesNotMatch(plugin, /^import [^\n]*perf-rum\.mjs/m)
  })
})
