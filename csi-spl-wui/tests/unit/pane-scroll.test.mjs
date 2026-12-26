// A click moves a row to the top of its own list. The document does not scroll.
// Run: node --test tests/unit/pane-scroll.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { openThreadRow, scrollRowIntoPane, scrollRowToTop } from '../../src/utils/pane-scroll.mjs'
import { edgeDelta, scrollRowToEdge, scrollStepIntoPane, threadEdge } from '../../src/utils/pane-edge.mjs'
import { channelSidebarSrc } from './lib/channel-sidebar-src.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')

/**
 * Viewport geometry: scrolling the list moves the row, scrolling the document
 * moves both. The scroller's own top stays put (it is the pane, not the page).
 */
function scene({ scrollerTop, rowTop, scrollTop, docScroll }) {
  const doc = { scrollingElement: { scrollTop: docScroll } }
  const origin = { scrollTop, docScroll }
  const scroller = {
    _top: scrollTop,
    get scrollTop() { return this._top },
    set scrollTop(v) { this._top = v },
    getBoundingClientRect() { return { top: scrollerTop } },
  }
  const row = {
    getBoundingClientRect() {
      const moved = (scroller.scrollTop - origin.scrollTop) + (doc.scrollingElement.scrollTop - origin.docScroll)
      return { top: rowTop - moved }
    },
  }
  return { doc, scroller, row }
}

describe('scrollRowToTop', () => {
  it('the row top meets the scroller top, and the document scrollTop does not change', () => {
    const { doc, scroller, row } = scene({ scrollerTop: 200, rowTop: 640, scrollTop: 80, docScroll: 36 })
    scrollRowToTop(scroller, row)
    assert.equal(row.getBoundingClientRect().top, scroller.getBoundingClientRect().top)
    assert.equal(scroller.scrollTop, 80 + (640 - 200))
    assert.equal(doc.scrollingElement.scrollTop, 36)
  })

  it('a row already at the top does not move the list or the document', () => {
    const { doc, scroller, row } = scene({ scrollerTop: 148, rowTop: 148, scrollTop: 20, docScroll: 0 })
    scrollRowToTop(scroller, row)
    assert.equal(row.getBoundingClientRect().top, 148)
    assert.equal(scroller.scrollTop, 20)
    assert.equal(doc.scrollingElement.scrollTop, 0)
  })

  it('a row above the list top scrolls the list up, still not the document', () => {
    const { doc, scroller, row } = scene({ scrollerTop: 220, rowTop: 90, scrollTop: 400, docScroll: 12 })
    scrollRowToTop(scroller, row)
    assert.equal(row.getBoundingClientRect().top, scroller.getBoundingClientRect().top)
    assert.equal(scroller.scrollTop, 400 + (90 - 220))
    assert.equal(doc.scrollingElement.scrollTop, 12)
  })
})

describe('scrollRowIntoPane (CLE-77840: the arrow-key walk)', () => {
  const box = (top, h) => ({ top, bottom: top + h })
  const mk = (sTop, sH, rTop, rH, scrollTop = 0) => {
    const scroller = { scrollTop, getBoundingClientRect: () => box(sTop, sH) }
    const row = { getBoundingClientRect: () => box(rTop - (scroller.scrollTop - scrollTop), rH) }
    return { scroller, row }
  }
  it('a fully visible row moves nothing', () => {
    const { scroller } = mk(100, 500, 200, 80, 40)
    scrollRowIntoPane(scroller, mk(100, 500, 200, 80, 40).row)
    assert.equal(scroller.scrollTop, 40)
  })
  it('a row below comes up to the bottom edge; one above down to the top edge', () => {
    const below = mk(100, 500, 580, 80, 0)
    scrollRowIntoPane(below.scroller, below.row)
    assert.equal(below.row.getBoundingClientRect().bottom, 600)
    const above = mk(100, 500, 60, 80, 300)
    scrollRowIntoPane(above.scroller, above.row)
    assert.equal(above.row.getBoundingClientRect().top, 100)
  })
  it('a row taller than the pane shows its top', () => {
    const tall = mk(100, 300, 500, 900, 0)
    scrollRowIntoPane(tall.scroller, tall.row)
    assert.equal(tall.row.getBoundingClientRect().top, 100)
  })
})

describe('the four views do not call scrollIntoView', () => {
  it('ChannelSidebar scrolls the pane; MessageCard focus does not scroll', () => {
    /* the Topics list (sidebar panel and `/`) that scrolled its row to the
       top is gone (t1 e4bfddb1); the sidebar still scrolls its own pane */
    const side = channelSidebarSrc()
    assert.doesNotMatch(side, /scrollIntoView\s*\(/)
    assert.match(side, /scrollRowIntoPane\(/)
    const card = read('src/components/MessageCard.vue')
    assert.doesNotMatch(card, /scrollIntoView\s*\(/)
    assert.match(card, /rowEl\.value\?\.focus\(\{\s*preventScroll:\s*true\s*\}\)/)
  })

  it('the feed list is the scroller and the shell under the bar does not scroll the document', () => {
    const css = read('src/assets/css/main.css')
    const layout = read('src/layouts/default.vue')
    const feed = css.slice(css.indexOf('.feed-body {'), css.indexOf('.feed-body {') + 500)
    assert.match(feed, /overflow-y:\s*auto/)
    assert.doesNotMatch(feed, /overflow-y:\s*visible/)
    assert.match(css, /\.new-pill-wrap\s*\{[^}]*top:\s*8px/)
    assert.match(layout, /overflow:\s*hidden/)
    assert.match(css, /\.spool-shell\s*\{[^}]*overflow:\s*clip/)
    assert.match(css, /\.sidebar-scroll\s*\{[^}]*overflow-y:\s*auto/)
    assert.match(feed, /overflow-anchor:\s*none/)
  })
})

describe('a thread is not scrolled', () => {
  it("a thread scroller's scrollTop is unchanged when a row in it is opened", () => {
    const scroller = { scrollTop: 240 }
    const row = { focus(opts) { this.opts = opts } }
    openThreadRow(row)
    assert.equal(scroller.scrollTop, 240)
    assert.deepEqual(row.opts, { preventScroll: true })
  })

  it('the thread panes do not assign scrollTop, and a replies click does not select Topics', () => {
    for (const rel of [
      'src/components/LiveTopicPane.vue',
      'src/components/TopicPane.vue',
    ]) {
      const src = read(rel)
      assert.match(src, /hold-scroll/, rel)
      assert.doesNotMatch(src, /scrollTop\s*=/, rel)
      assert.doesNotMatch(src, /scrollIntoView\s*\(/, rel)
      assert.doesNotMatch(src, /scrollRowToTop\s*\(/, rel)
    }
    const topicPage = read('src/pages/t/[task_id].vue')
    assert.doesNotMatch(topicPage, /scrollTop\s*=/)
    assert.doesNotMatch(topicPage, /scrollIntoView\s*\(/)
    /* its Topics list (the row it scrolled to the top) is gone (t1 e4bfddb1) */
    assert.doesNotMatch(topicPage, /scrollRowToTop\s*\(/)
    /* CLE-77884: the search list moved to the left panel */
    for (const rel of ['src/pages/search.vue', 'src/components/SearchSidePanel.vue', 'src/components/SideHitList.vue']) {
      assert.doesNotMatch(read(rel), /scrollIntoView\s*\(/, rel)
    }
    assert.match(read('src/components/SideHitList.vue'), /scrollRowIntoPane\(/)
    /* a linked row near the end of its list needs room after it to reach the top */
    assert.match(read('src/components/LiveFeed.vue'), /data-land-tail/)
    assert.match(read('src/components/MessageFeed.vue'), /data-land-tail/)
    /* spec 209 W3: one rule for the search panel and a view's hits */
    const search = read('src/composables/useHitTopic.ts')
    const focus = search.slice(search.indexOf('function focusMessage'), search.indexOf('export function useHitTopic'))
    assert.match(focus, /openThreadRow\(/)
    assert.doesNotMatch(focus, /scrollTop/)
    const card = read('src/components/MessageCard.vue')
    assert.doesNotMatch(card, /reveal\('topics'\)/)
    assert.doesNotMatch(card, /useSidePane/)
    const anchor = read('src/composables/useScrollAnchor.ts')
    assert.match(anchor, /if \(!enabled\(\)\) return null/)
  })
})

/* SPL-7335 (HUM-10, t1 3944bfc5): Up / Down in the topic pane puts the new
   reply on the pane's top edge (newest first) or bottom edge (newest last). */
describe('threadEdge: the edge follows the reading order, in the topic pane only', () => {
  const rowIn = ({ pane, order }) => ({
    closest(sel) {
      if (sel === 'aside.topic') return pane ? {} : null
      if (sel === '.live-rows') return { getAttribute: (a) => (a === 'data-order' ? order ?? null : null) }
      return null
    },
  })
  it('newest first (no data-order) -> top', () => assert.equal(threadEdge(rowIn({ pane: true })), 'top'))
  it('newest last -> bottom', () => assert.equal(threadEdge(rowIn({ pane: true, order: 'newest-last' })), 'bottom'))
  it('outside the topic pane (the middle list) -> none, the nearest-edge walk stays', () => {
    assert.equal(threadEdge(rowIn({ pane: false, order: 'newest-last' })), '')
    assert.equal(threadEdge(null), '')
  })
})

describe('edgeDelta', () => {
  const pane = { top: 100, bottom: 700 }
  it('top: the row top meets the pane top', () => assert.equal(edgeDelta({ top: 450, bottom: 550 }, pane, 'top'), 350))
  it('bottom: the row bottom meets the pane bottom', () => assert.equal(edgeDelta({ top: 450, bottom: 550 }, pane, 'bottom'), -150))
  it('bottom, a row below the pane: scrolls down to it', () => assert.equal(edgeDelta({ top: 800, bottom: 900 }, pane, 'bottom'), 200))
  it('a row taller than the pane aligns its start, in both orders', () => {
    const tall = { top: 300, bottom: 1000 }
    assert.equal(edgeDelta(tall, pane, 'top'), 200)
    assert.equal(edgeDelta(tall, pane, 'bottom'), 200)
  })
})

describe('scrollRowToEdge / scrollStepIntoPane', () => {
  /* a scroller at viewport top 100, 600 px visible; the row at `rowTop` while scrollTop is 0 */
  function pane({ rowTop, rowH = 100, order, inPane = true }) {
    const scroller = {
      scrollTop: 0, clientTop: 0, clientHeight: 600,
      getBoundingClientRect() { return { top: 100, bottom: 700 } },
    }
    const row = {
      getBoundingClientRect() { return { top: rowTop - scroller.scrollTop, bottom: rowTop + rowH - scroller.scrollTop } },
      closest(sel) {
        if (sel === 'aside.topic') return inPane ? {} : null
        if (sel === '.live-rows') return { getAttribute: () => order ?? null }
        return null
      },
    }
    return { scroller, row }
  }
  it('newest first: an already visible reply still moves to the top edge (the base left it where it was)', () => {
    const { scroller, row } = pane({ rowTop: 400 })
    scrollStepIntoPane(scroller, row)
    assert.equal(row.getBoundingClientRect().top, 100)
  })
  it('newest last: an already visible reply moves to the bottom edge', () => {
    const { scroller, row } = pane({ rowTop: 1200, order: 'newest-last' })
    scroller.scrollTop = 800
    scrollStepIntoPane(scroller, row)
    assert.equal(row.getBoundingClientRect().bottom, 700)
  })
  it('the middle list keeps the nearest-edge walk: a visible row does not move', () => {
    const { scroller, row } = pane({ rowTop: 400, inPane: false })
    scrollStepIntoPane(scroller, row)
    assert.equal(scroller.scrollTop, 0)
  })
  it('smooth scrollTo unless reduced motion; reduced motion sets scrollTop at once', () => {
    const calls = []
    const { scroller, row } = pane({ rowTop: 400 })
    scroller.scrollTo = (o) => calls.push(o)
    const had = globalThis.window
    globalThis.window = { matchMedia: () => ({ matches: false }) }
    try {
      scrollRowToEdge(scroller, row, 'top')
      assert.deepEqual(calls, [{ top: 300, behavior: 'smooth' }])
      globalThis.window = { matchMedia: () => ({ matches: true }) }
      scrollRowToEdge(scroller, row, 'top')
      assert.equal(calls.length, 1)
      assert.equal(scroller.scrollTop, 300)
    } finally {
      if (had === undefined) delete globalThis.window
      else globalThis.window = had
    }
  })
  it('at the scroller\'s end it asks for no more than the scroller can still move', () => {
    const { scroller, row } = pane({ rowTop: 400 })
    scroller.scrollHeight = 800
    scroller.scrollTop = 150
    const calls = []
    scroller.scrollTo = (o) => calls.push(o)
    scrollRowToEdge(scroller, row, 'top', true)
    assert.equal(scroller.scrollTop, 200)
    scrollRowToEdge(scroller, row, 'top')
    assert.equal(calls.length, 0)
  })
  it('R7 N1: a smooth scroll that stopped short is finished at once; data-edge-settling marks the watch', () => {
    const { scroller, row } = pane({ rowTop: 2000, order: 'newest-last' })
    scroller.scrollHeight = 4000
    scroller.scrollTop = 3400
    row.isConnected = true
    const attrs = new Map()
    scroller.setAttribute = (k, v) => attrs.set(k, v)
    scroller.removeAttribute = (k) => attrs.delete(k)
    /* the smooth scroll is cancelled (another writer): scrollTo does nothing */
    scroller.scrollTo = () => {}
    const frames = []
    const hadW = globalThis.window
    const hadR = globalThis.requestAnimationFrame
    globalThis.window = { matchMedia: () => ({ matches: false }) }
    globalThis.requestAnimationFrame = (f) => frames.push(f)
    const now = Date.now
    let t = 1000
    Date.now = () => t
    try {
      scrollStepIntoPane(scroller, row)
      assert.equal(attrs.get('data-edge-settling'), '1')
      for (let i = 0; i < 200 && frames.length; i++) { t += 16; frames.shift()() }
      assert.equal(row.getBoundingClientRect().bottom, 700)
      assert.equal(attrs.has('data-edge-settling'), false)
    } finally {
      Date.now = now
      if (hadW === undefined) delete globalThis.window
      else globalThis.window = hadW
      if (hadR === undefined) delete globalThis.requestAnimationFrame
      else globalThis.requestAnimationFrame = hadR
    }
  })
  it('wf 10 47672496774: a smooth scroll cancelled by another writer is asked again, not jumped to its end', () => {
    const { scroller, row } = pane({ rowTop: 0, order: 'newest-last' })
    scroller.scrollHeight = 2400
    scroller.scrollTop = 1745
    row.isConnected = true
    scroller.setAttribute = () => {}
    scroller.removeAttribute = () => {}
    const asks = []
    scroller.scrollTo = (o) => asks.push(o.top)
    const frames = []
    const hadW = globalThis.window
    const hadR = globalThis.requestAnimationFrame
    globalThis.window = { matchMedia: () => ({ matches: false }) }
    globalThis.requestAnimationFrame = (f) => frames.push(f)
    const now = Date.now
    let t = 1000
    Date.now = () => t
    try {
      scrollStepIntoPane(scroller, row)
      assert.equal(asks.length, 1)
      /* the trace: the feed's bottom pin writes 1760 in the first frame, which
         cancels the smooth scroll; it stands there until it is asked again */
      const glide = [1400, 1000, 600, 200, 0]
      let g = -1
      let jumped = ''
      for (let i = 0; i < 200 && frames.length; i++) {
        t += 16
        if (i === 0) scroller.scrollTop = 1760
        else if (asks.length > 1 && g < glide.length - 1) scroller.scrollTop = glide[++g]
        const set = scroller.scrollTop
        frames.shift()()
        if (!jumped && scroller.scrollTop !== set) jumped = `frame ${i}: ${set} -> ${scroller.scrollTop}`
      }
      assert.equal(jumped, '', `the watch wrote scrollTop at once (${jumped})`)
      assert.equal(asks.length, 2)
      assert.equal(scroller.scrollTop, 0)
    } finally {
      Date.now = now
      if (hadW === undefined) delete globalThis.window
      else globalThis.window = hadW
      if (hadR === undefined) delete globalThis.requestAnimationFrame
      else globalThis.requestAnimationFrame = hadR
    }
  })
  it('wf 10 47616892096: a smooth scroll that pauses a few frames mid-way is not jumped to its end', () => {
    const { scroller, row } = pane({ rowTop: 0, order: 'newest-last' })
    scroller.scrollHeight = 2400
    scroller.scrollTop = 1745
    row.isConnected = true
    scroller.setAttribute = () => {}
    scroller.removeAttribute = () => {}
    let target = null
    scroller.scrollTo = (o) => { target = o.top }
    const frames = []
    const hadW = globalThis.window
    const hadR = globalThis.requestAnimationFrame
    globalThis.window = { matchMedia: () => ({ matches: false }) }
    globalThis.requestAnimationFrame = (f) => frames.push(f)
    const now = Date.now
    let t = 1000
    Date.now = () => t
    const seen = [scroller.scrollTop]
    try {
      scrollStepIntoPane(scroller, row)
      assert.equal(target, 0)
      /* the compositor's animation as the main thread sees it: one move, 3 still frames, then on */
      const path = [1700, 1700, 1700, 1700, 1400, 1000, 600, 200, 0]
      let jumped = -1
      for (let i = 0; i < 200 && frames.length; i++) {
        t += 16
        if (i < path.length && jumped < 0) scroller.scrollTop = path[i]
        seen.push(scroller.scrollTop)
        frames.shift()()
        /* the watch wrote scrollTop itself: the instant finish */
        if (i < path.length && jumped < 0 && scroller.scrollTop !== path[i]) jumped = i
      }
      assert.equal(jumped, -1, `jumped at frame ${jumped} instead of animating: ${seen.slice(0, 10)}`)
      assert.equal(scroller.scrollTop, 0)
    } finally {
      Date.now = now
      if (hadW === undefined) delete globalThis.window
      else globalThis.window = hadW
      if (hadR === undefined) delete globalThis.requestAnimationFrame
      else globalThis.requestAnimationFrame = hadR
    }
  })
})

describe('SPL-7335 wiring', () => {
  it('Up / Down (stepFeedSelection) and the vim landing use stepScroll', () => {
    assert.match(read('src/utils/msg-shortcuts-dom.mjs'), /selectRow\(next, stepScroll\)/)
    assert.match(read('src/utils/pane-scroll.mjs'), /import\('\.\/pane-edge\.mjs'\)\.then\(\(m\) => m\.scrollStepIntoPane\(scroller, row\)\)/)
    assert.match(read('src/composables/useVimNavigation.ts'), /stepScroll\(scroller as HTMLElement, el\)/)
  })
  it('the topic pane carries its order, and newest last pins the header at the bottom on desktop', () => {
    const src = read('src/components/TopicPane.vue')
    assert.match(src, /:data-order="newestLast \? 'newest-last' : 'newest-first'"/)
    assert.match(src, /\.topic\[data-order="newest-last"\] > header \{\s*order: 1;/)
    /* R7 W1: the bottom row keeps clear of the collapse triangle on either side */
    assert.match(src, /> header > :is\(\.topic-head__row2, \.tags-slot\):last-child \{\s*padding-inline: calc\(4px \+ 24px \+ 4px\);/)
  })
})
