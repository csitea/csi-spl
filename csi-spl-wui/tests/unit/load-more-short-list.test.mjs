// SPL-6926 (owner, t1 07de163f): "the load more button appears when there is
// nothing to load more - if the list contains less than 30 items it should not
// show at all". prd #refactoring showed 6 topic cards and a Load more under
// them: the hub names an older topic page (`next`) whenever its page of topic
// ROWS was full, and not every row becomes a card (a sub-topic's lines carry
// parent_task_id). The channel store showed the button for any cursor.
// Now: a list shorter than one page (30 cards) reads the older pages behind it
// first (fillShortList), and the button shows only for a full page with a
// cursor, rows held past the window, a /search, or a fill that hit its cap.
// Run: node --test tests/unit/load-more-short-list.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { channelView } from '../../src/utils/channel-feed.mjs'
import { fillShortList, moreToLoad, readMore } from '../../src/utils/feed-read.mjs'

const SRC = join(dirname(fileURLToPath(import.meta.url)), '../../src')
const read = (p) => readFileSync(join(SRC, p), 'utf8')
const PAGE = 30
const ref = (value) => ({ value })

/** A topic's opening line: one card. */
function card(n) {
  const hh = String(n).padStart(3, '0')
  return { msg_id: `m${hh}`, task_id: `t${hh}`, ts: `2026-11-30T10:00:${String(n % 60).padStart(2, '0')}Z`, from: 'HUM-2', kind: 'note', body: `topic ${n}`, channel: 'refactoring', parent_task_id: null }
}

/** A sub-topic's line: a hub topic row that never becomes a card here. */
function subLine(n) {
  const hh = String(n).padStart(3, '0')
  return { msg_id: `s${hh}`, task_id: `u${hh}`, ts: `2026-11-29T10:00:${String(n % 60).padStart(2, '0')}Z`, from: 'c-002', kind: 'note', body: `sub ${n}`, channel: 'refactoring', parent_task_id: 'elsewhere' }
}

const range = (from, n, f) => Array.from({ length: n }, (_, i) => f(from + i))

/**
 * The channel store's state and its two rules, shaped like stores/channel.ts:
 * `oldRule` is the rule before SPL-6926, `hasOlder` the store's rule now.
 * `pages` are the hub's older pages, read in order by readOlder.
 */
function feed(first, next, pages) {
  const s = {
    active: ref('refactoring'), peer: ref(null), messages: ref(first), olderCursor: ref(next),
    search: ref(''), visible: ref(PAGE), fillCapped: ref(false),
  }
  const reads = []
  const view = () => channelView(s.messages.value, { search: s.search.value, visible: s.visible.value })
  const oldRule = () => view().hasOlder || Boolean(s.olderCursor.value)
  const hasOlder = () => moreToLoad({
    hidden: view().hasOlder, cursor: s.olderCursor.value, shown: view().rows.length, page: PAGE,
    searching: Boolean(s.search.value.trim()), capped: s.fillCapped.value,
  })
  async function readOlder() {
    const before = s.olderCursor.value
    await readMore(s, {
      read: async () => { reads.push(before); return pages[reads.length - 1] || { messages: [], next: null } },
      land: (page) => { s.messages.value = [...s.messages.value, ...page.messages]; s.olderCursor.value = page.next || null },
      fail: () => { s.olderCursor.value = null },
    })
  }
  async function fill() {
    const where = { channel: 'refactoring' }
    s.fillCapped.value = await fillShortList({
      cursor: () => s.olderCursor.value,
      cards: () => view().rows.length,
      same: () => (s.active.value || undefined) === where.channel && !s.peer.value,
      readOlder,
    }, { page: PAGE, maxPages: 5 })
  }
  return { s, reads, view, oldRule, hasOlder, fill }
}

describe('SPL-6926: no Load more under a list with nothing more to load', () => {
  it('the owner case: 6 cards and a cursor whose older page holds no card -> no button', async () => {
    const f = feed([...range(1, 6, card), ...range(1, 14, subLine)], 'C1', [{ messages: range(15, 3, subLine), next: null }])
    assert.equal(f.view().rows.length, 6)
    assert.equal(f.oldRule(), true, 'before the fix: the cursor alone showed the button')
    await f.fill()
    assert.deepEqual(f.reads, ['C1'])
    assert.equal(f.view().rows.length, 6)
    assert.equal(f.s.olderCursor.value, null)
    assert.equal(f.hasOlder(), false)
  })

  it('a short first page is never a button, even before the fill read returns', () => {
    const f = feed(range(1, 6, card), 'C1', [])
    assert.equal(f.hasOlder(), false)
  })

  it('a short first page whose older pages hold a full page and more -> the button', async () => {
    const f = feed(range(1, 6, card), 'C1', [{ messages: range(7, 30, card), next: 'C2' }])
    await f.fill()
    assert.deepEqual(f.reads, ['C1'])
    assert.equal(f.view().rows.length, PAGE)
    assert.equal(f.hasOlder(), true)
  })

  it('a full first page with a cursor keeps the button and reads nothing more', async () => {
    const f = feed(range(1, 30, card), 'C1', [])
    await f.fill()
    assert.deepEqual(f.reads, [])
    assert.equal(f.hasOlder(), true)
  })

  it('a short list with no cursor: no button', async () => {
    const f = feed(range(1, 6, card), null, [])
    await f.fill()
    assert.deepEqual(f.reads, [])
    assert.equal(f.hasOlder(), false)
  })

  it('rows held past the window keep the button with no cursor', () => {
    const f = feed(range(1, 40, card), null, [])
    assert.equal(f.hasOlder(), true)
  })

  it('a fill stopped at its cap with a cursor left shows the button, so no topic is out of reach', async () => {
    const pages = range(1, 5, (i) => ({ messages: [subLine(100 + i)], next: `C${i + 1}` }))
    const f = feed(range(1, 6, card), 'C1', pages)
    await f.fill()
    assert.equal(f.reads.length, 5)
    assert.equal(f.s.fillCapped.value, true)
    assert.equal(f.hasOlder(), true)
  })

  it('under a /search the cursor alone shows it: older pages may match', () => {
    const f = feed(range(1, 30, card), 'C1', [])
    f.s.search.value = 'topic 3'
    assert.ok(f.view().rows.length < PAGE)
    assert.equal(f.hasOlder(), true)
  })

  it('a fill stops when the open feed changed', async () => {
    const f = feed(range(1, 6, card), 'C1', [{ messages: [subLine(200)], next: 'C2' }, { messages: [], next: null }])
    const fill = f.fill()
    f.s.active.value = 'other'
    await fill
    assert.ok(f.reads.length <= 1)
    assert.equal(f.s.fillCapped.value, false)
  })

  it('the channel store uses the rule and fills after a foreground first page', () => {
    const st = read('stores/channel.ts')
    assert.doesNotMatch(st, /hasOlder = computed\(\(\) => view\.value\.hasOlder \|\| Boolean\(olderCursor\.value\)\)/)
    assert.match(st, /const hasOlder = computed\(\(\) => moreToLoad\(\{/)
    const refresh = st.slice(st.indexOf('async function refresh'), st.indexOf('async function catchUp'))
    assert.match(refresh, /if \(!background\) void fillFirstPage\(\)/)
    const fillFn = st.slice(st.indexOf('function fillStep'), st.indexOf('export const useChannelStore'))
    assert.match(fillFn, /fillShortList\(/)
    assert.match(fillFn, /loadOlder\(false\)/)
  })
})
