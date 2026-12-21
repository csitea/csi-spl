// Spec 209 row W1 (SPL-8766; owner HUM-10, t1 3d9033fa: "just after the
// channels button by default"): the Views rail tab and its empty section.
// RED CONTROLS: drop the insert in parseRailOrder and the older order draws
// Views last; pin 'views' in isRailMovable and the movable check fails.
//
// Run: node tests/unit/views-rail.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { SIDE_TABS, routeForTab, tabForPath } from '../../src/utils/sidebar-tabs.mjs'
import { loadPaneWidths, savePaneWidths, viewOf } from '../../src/utils/pane-widths.mjs'
import { isProductScreen } from '../../src/utils/signed-out-redirect.mjs'
import { importTs } from './lib/load-ts.mjs'

const {
  DEFAULT_RAIL_ORDER, RAIL_HUB_PENDING, RAIL_IDS, RAIL_TABS, isRailMovable, moveTo, parseRailOrder, wireRailOrder,
} = await importTs('src/utils/rail-order.ts')
const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('the Views rail tab', () => {
  it('is second by default, right after Channels, with its icon and label', () => {
    assert.deepEqual(DEFAULT_RAIL_ORDER.slice(0, 3), ['channels', 'views', 'dm'])
    assert.deepEqual({ ...RAIL_TABS.find((x) => x.id === 'views') }, { id: 'views', icon: 'bookmark', labelKey: 'sidebar.views' })
    assert.match(read('src/utils/uiIcons.ts'), /\n {2}bookmark: \[/)
  })
  it('an order stored before it draws it right after Channels, wherever Channels is', () => {
    for (const stored of [
      ['channels', 'dm', 'issues', 'topics', 'flow', 'archive', 'events', 'people', 'agents', 'boxes', 'calendar', 'monitoring', 'reporting', 'notes', 'expenses'],
      ['issues', 'people', 'dm', 'flow', 'channels', 'calendar', 'archive'],
      ['issues', 'dm', 'archive', 'channels'],
      ['flow', 'dm'], // no Channels either: both come in, still side by side
    ]) {
      const drawn = parseRailOrder(stored)
      assert.equal(drawn.indexOf('views'), drawn.indexOf('channels') + 1, stored.join())
      assert.equal(drawn.filter((id) => id === 'views').length, 1)
      assert.equal(drawn.at(-1), 'archive')
    }
  })
  it('a stored place is kept, and a save carries it to the hub, which admits it (A1)', () => {
    const dragged = moveTo([...DEFAULT_RAIL_ORDER], 'views', 4)
    assert.deepEqual(parseRailOrder(dragged), dragged)
    assert.equal(RAIL_HUB_PENDING.includes('views'), false)
    assert.deepEqual(parseRailOrder(wireRailOrder(dragged)), dragged)
  })
  it('moves like every tab but Archive; Help, Docs and the settings are no rail ids (Q1)', () => {
    assert.equal(isRailMovable('views'), true)
    assert.equal(isRailMovable('archive'), false)
    for (const id of ['help', 'docs', 'settings', 'tenant-settings']) assert.equal(RAIL_IDS.includes(id), false, id)
  })
})

describe('the Views section', () => {
  it('its routes select its tab; a lookalike does not', () => {
    assert.equal(SIDE_TABS.indexOf('views'), SIDE_TABS.indexOf('channels') + 1)
    assert.equal(routeForTab('views'), '/views')
    for (const p of ['/views', '/views/v/x', '/views/t/a,b', '/fi/views', '/fi/views/v/x']) assert.equal(tabForPath(p), 'views', p)
    for (const p of ['/viewsx', '/view', '/v/x']) assert.notEqual(tabForPath(p), 'views', p)
    assert.ok(existsSync(join(WUI, 'src/pages/views/[[kind]]/[[ref]].vue')))
  })
  it('its page holds only the address check; the pane is a lazy chunk', () => {
    /* the first-load JS (ci_initial_gzip_kb) lists every chunk a page imports */
    const page = read('src/pages/views/[[kind]]/[[ref]].vue')
    assert.match(page, /<LazyViewsPane :kind="kind" :target="target" \/>/)
    assert.doesNotMatch(page, /^\s*import |useI18n|<style|<MobileBack/m)
    assert.match(read('src/components/ViewsPane.vue'), /t\('views\.landing'\)/)
  })
  it('a signed-out visitor is sent to sign in', () => {
    for (const p of ['/views', '/views/v/x', '/fi/views/t/a']) assert.equal(isProductScreen(p), true, p)
  })
  it('keeps its own pane widths and starts from Channels\'', () => {
    assert.equal(viewOf('/views/v/x'), 'views')
    assert.equal(viewOf('/lobby', 'views'), 'views')
    const mem = new Map()
    const store = { getItem: (k) => mem.get(k) ?? null, setItem: (k, v) => mem.set(k, v), removeItem: (k) => mem.delete(k) }
    savePaneWidths({ sidebar: 333, topic: 444 }, store, 'channel')
    assert.deepEqual(loadPaneWidths(store, 'views'), { sidebar: 333, topic: 444 })
    savePaneWidths({ sidebar: 280, topic: 500 }, store, 'views')
    assert.deepEqual(loadPaneWidths(store, 'views'), { sidebar: 280, topic: 500 })
    assert.equal(loadPaneWidths(store, 'channel').sidebar, 333)
  })
})
