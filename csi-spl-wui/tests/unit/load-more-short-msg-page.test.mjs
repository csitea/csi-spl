// SPL-6954 (owner, t1 07de163f): "the load more button appears when there is
// nothing to load more - if the list contains less than 30 items it should not
// show at all". SPL-6926 fixed the channel's topic list; the MESSAGE lists
// (the #lobby, stores/live.ts; the topic pane, composables/useTopicPaneRead.ts)
// still showed Load more for any cursor. The hub's message page sets `next`
// on a full page of rows (internal/hub/view.go topicPage, limit+1), THEN drops
// the rows this reader may not see (lockedRows, moderatedRows), so a page can
// come back short with a cursor, and its older pages may add nothing.
// Now: a page shorter than the reader's page size (currentPageSize(), SPL-6933,
// default 30) with a cursor reads up to 5 older pages
// behind it first, and the button shows only for a full page with a cursor,
// rows held past the window, a /search, or a fill that hit its cap.
// Run: node --test tests/unit/load-more-short-msg-page.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { windowed } from '../../src/utils/feed.mjs'
import { fillShortList, moreToLoad } from '../../src/utils/feed-read.mjs'

const SRC = join(dirname(fileURLToPath(import.meta.url)), '../../src')
const read = (p) => readFileSync(join(SRC, p), 'utf8')
const PAGE = 30

/** One reply of a topic, newest first by n (n = 1 is the newest). */
function msg(n, hidden = false) {
  const hh = String(n).padStart(3, '0')
  return { msg_id: `m${hh}`, task_id: 'T', ts: `2026-11-30T10:${hh.slice(1)}:00Z`, from: 'HUM-2', kind: 'note', body: `reply ${n}`, hidden }
}

/**
 * The hub's GET /v1/view/topics/{id}?order=desc&limit=<page> as view.go
 * answers it: read limit+1 rows, a full read names `next`, then the rows the
 * reader may not see are dropped.
 */
function hub(rows, size = PAGE) {
  const reads = []
  return {
    reads,
    getTopic(before) {
      reads.push(before)
      const from = before ? rows.findIndex((r) => r.msg_id === before) + 1 : 0
      let page = rows.slice(from, from + size + 1)
      let next = null
      if (page.length === size + 1) {
        page = page.slice(0, size)
        next = page[page.length - 1].msg_id
      }
      return { messages: page.filter((r) => !r.hidden), next }
    },
  }
}

/** A message list as the stores hold it: rows, a cursor, a window of the reader's page size. */
function feed(rows, size = PAGE) {
  const h = hub(rows, size)
  const s = { messages: [], cursor: null, visible: size, search: '', capped: false }
  const first = h.getTopic(null)
  s.messages = first.messages
  s.cursor = first.next
  const view = () => windowed(s.messages, s.visible)
  const oldRule = () => view().hasOlder || Boolean(s.cursor)
  const hasOlder = () => moreToLoad({
    hidden: view().hasOlder, cursor: s.cursor, shown: view().rows.length, page: size,
    searching: Boolean(s.search.trim()), capped: s.capped,
  })
  async function fill() {
    s.capped = await fillShortList({
      cursor: () => s.cursor,
      cards: () => view().rows.length,
      same: () => true,
      readOlder: async () => {
        const page = h.getTopic(s.cursor)
        s.messages = [...s.messages, ...page.messages]
        s.cursor = page.next
      },
    }, { page: size, maxPages: 5 })
  }
  return { s, h, view, oldRule, hasOlder, fill }
}

const range = (from, n, hidden = false) => Array.from({ length: n }, (_, i) => msg(from + i, hidden))

describe('SPL-6954: no Load more under a short message page', () => {
  it('the hub case: 31 rows, 8 hidden from this reader -> a short page with a cursor; the button showed before, not now', async () => {
    const f = feed([...range(1, 20), ...range(21, 8, true), ...range(29, 3)])
    assert.equal(f.view().rows.length, 22, 'the hub dropped 8 of its 30 rows')
    assert.equal(f.s.cursor, 'm030', 'and still named an older page')
    assert.equal(f.oldRule(), true, 'before the fix: the cursor alone showed the button')
    assert.equal(f.hasOlder(), false, 'a short page is never a button, even before the fill returns')
    await f.fill()
    assert.deepEqual(f.h.reads, [null, 'm030'])
    assert.equal(f.view().rows.length, 23, 'the one reply behind the cursor is reached')
    assert.equal(f.s.cursor, null)
    assert.equal(f.hasOlder(), false)
  })

  it('a cursor whose older page is all hidden adds nothing and leaves no button', async () => {
    const f = feed([...range(1, 10), ...range(11, 30, true)])
    assert.equal(f.oldRule(), true)
    await f.fill()
    assert.equal(f.view().rows.length, 10)
    assert.equal(f.hasOlder(), false)
  })

  it('a short page whose older pages hold more than a page -> the button', async () => {
    const f = feed([...range(1, 10), ...range(11, 20, true), ...range(31, 60)])
    await f.fill()
    assert.equal(f.view().rows.length, PAGE)
    assert.equal(f.hasOlder(), true)
  })

  it('a full page with a cursor keeps the button and reads nothing more', async () => {
    const f = feed(range(1, 45))
    await f.fill()
    assert.deepEqual(f.h.reads, [null])
    assert.equal(f.hasOlder(), true)
  })

  it('a fill stopped at its cap with a cursor left shows the button, so no reply is out of reach', async () => {
    const f = feed([...range(1, 5), ...range(6, 26, true), ...range(32, 150, true), ...range(182, 3)])
    await f.fill()
    assert.equal(f.h.reads.length, 6)
    assert.equal(f.s.capped, true)
    assert.equal(f.hasOlder(), true)
  })

  it('page size 5 (SPL-6933): a full 5-row page with a cursor -> one read and the button; 2 of 5 hidden -> the fill reads behind', async () => {
    const full = feed(range(1, 20), 5)
    await full.fill()
    assert.deepEqual(full.h.reads, [null], 'a full page of the reader\'s size reads nothing more')
    assert.equal(full.hasOlder(), true)
    const short = feed([...range(1, 3), ...range(4, 2, true), ...range(6, 1), ...range(7, 2, true), ...range(9, 1)], 5)
    assert.equal(short.view().rows.length, 3)
    assert.equal(short.hasOlder(), false)
    await short.fill()
    assert.deepEqual(short.h.reads, [null, 'm005'])
    assert.equal(short.view().rows.length, 5)
    assert.equal(short.hasOlder(), false)
  })

  it('both message lists measure a full page by the reader\'s page size, not a fixed 30 (SPL-6933)', () => {
    for (const p of ['stores/live.ts', 'composables/useTopicPaneRead.ts']) {
      const src = read(p)
      assert.doesNotMatch(src, /page: WINDOW/, `${p}: no fixed WINDOW in the rule or the fill`)
      assert.match(src, /moreToLoad\(\{[^}]*page: currentPageSize\(\)/, `${p}: the rule`)
      assert.match(src, /\}, \{ page: currentPageSize\(\), maxPages: FILL_PAGES \}\)/, `${p}: the fill`)
    }
    const st = read('stores/live.ts')
    const behind = st.slice(st.indexOf('async function readBehind'), st.indexOf('async function fillFirstPage'))
    assert.match(behind, /limit: currentPageSize\(\), before:/, 'readBehind reads a page of the reader\'s size, as loadOlder does')
  })

  it('the lobby and the pane (stores/live.ts) use the rule and fill after the first page', () => {
    const st = read('stores/live.ts')
    assert.doesNotMatch(st, /Boolean\(olderCursor\.value\)\)/, 'no list shows Load more for a cursor alone')
    assert.match(st, /const hasOlder = computed\(\(\) => more\(view\.value\)\)/)
    assert.match(st, /const lobbyHasOlder = computed\(\(\) => more\(lobbyView\.value\)\)/)
    assert.match(st, /moreToLoad\(\{/)
    const readNewest = st.slice(st.indexOf('async function readNewest'), st.indexOf('async function readBehind'))
    assert.match(readNewest, /void fillFirstPage\(s, id\)/)
    const fillFn = st.slice(st.indexOf('async function fillFirstPage'), st.indexOf('function admit'))
    assert.match(fillFn, /fillShortList\(/)
    assert.match(fillFn, /readBehind\(s, id\)/)
    assert.match(fillFn, /lobbyView/, 'the lobby counts its topic starters')
  })

  it('the topic pane (composables/useTopicPaneRead.ts) uses the rule and fills after the first page', () => {
    const src = read('composables/useTopicPaneRead.ts')
    assert.doesNotMatch(src, /hasOlder = computed\(\(\) => Boolean\(olderCursor\.value\)\)/)
    assert.match(src, /const hasOlder = computed\(\(\) => moreToLoad\(\{/)
    assert.match(src, /await fillFirstPage\(topic, s, loadOlder, id\)\n\s+void reachHash\(\)/)
    assert.match(src, /void fillFirstPage\(topic, s, loadOlder, id\)/, 'the mock pane fills too')
    const fillFn = src.slice(src.indexOf('async function fillFirstPage'), src.indexOf('function topicCatchUp'))
    assert.match(fillFn, /fillShortList\(/)
  })
})
