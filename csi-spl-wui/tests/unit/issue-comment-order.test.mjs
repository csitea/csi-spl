// SPL-9244 (owner HUM-10, t1 cf354a6b, msg f9e16425): the issue dialog's comment
// order, composables/useIssueCommentOrder.ts: the account's "Message order"
// rules until the reader reverses here, the choice is this browser's only, and
// the read asks the hub for the NEWEST comments. The layout and the scrolling in
// Chrome: tests/e2e/issue-comment-order.test.mjs.
// Run: node tests/unit/issue-comment-order.test.mjs
import { afterEach, beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'
import * as vue from 'vue'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const KEY = 'spool.issue-comment-order'
const store = new Map()
const messageOrder = vue.ref('newest-first')
Object.assign(globalThis, {
  ref: vue.ref, shallowRef: vue.shallowRef, computed: vue.computed, nextTick: vue.nextTick, watch: vue.watch, onMounted: (f) => f(),
  useViewPrefs: () => ({ messageOrder }),
  localStorage: { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => { store.set(k, v) } },
})
const src = readFileSync(join(WUI, 'src/composables/useIssueCommentOrder.ts'), 'utf8')
  .replace(/import \{ useViewPrefs \}.*\n/, '')
  .replace(/from '~\/utils\/([\w-]+\.mjs)'/g, (_, f) => `from '${pathToFileURL(join(WUI, 'src/utils', f)).href}'`)
const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
const { useIssueCommentOrder } = await import(`data:text/javascript;base64,${Buffer.from(js).toString('base64')}`)

const comments = vue.ref(['a', 'b', 'c'].map((msg_id) => ({ msg_id })))
const none = vue.ref(null)
/* its watchers end with the case */
const scopes = []
function inScope(...args) {
  const scope = vue.effectScope()
  scopes.push(scope)
  return scope.run(() => useIssueCommentOrder(...args))
}
const ids = (o) => o.shownComments.value.map((c) => c.msg_id).join('')
beforeEach(() => { store.clear(); messageOrder.value = 'newest-first' })

describe('useIssueCommentOrder', () => {
  it('follows the setting, and a change of it at once', () => {
    const o = inScope(comments, none)
    assert.equal(ids(o), 'cba')
    messageOrder.value = 'newest-last'
    assert.equal(ids(o), 'abc')
    assert.equal(o.newestLast.value, true)
  })
  it('the control reverses it, a new page keeps it, the setting is untouched', () => {
    const o = inScope(comments, none)
    o.reverseComments()
    assert.equal(ids(o), 'abc')
    assert.equal(messageOrder.value, 'newest-first')
    assert.equal(store.get(KEY), 'newest-last')
    assert.equal(ids(inScope(comments, none)), 'abc')
  })
  it('reversing back drops the choice: the setting rules again', () => {
    const o = inScope(comments, none)
    o.reverseComments()
    o.reverseComments()
    assert.equal(store.get(KEY), '')
    messageOrder.value = 'newest-last'
    assert.equal(ids(o), 'abc')
  })
  it('a stored value it does not know is no choice', () => {
    store.set(KEY, 'sideways')
    assert.equal(ids(inScope(comments, none)), 'cba')
  })
})

/* A dialog 500 px high with `height` of content, the comments (#issues-comment-flow)
   its last part. `resize` is the browser's: it cuts the scroll, then tells the observers. */
function dialog({ height = 2000, card = [0, 50], compose = null } = {}) {
  const on = new Map()
  const observers = new Set()
  const rect = (top, bottom) => ({ top, bottom })
  let top = 0
  const s = {
    style: {}, parentElement: null, clientHeight: 500, scrollHeight: height,
    get scrollTop() { return top },
    set scrollTop(v) { top = Math.max(0, Math.min(v, s.scrollHeight - 500)) },
    getBoundingClientRect: () => rect(0, 500),
  }
  const flow = {
    isConnected: true, parentElement: s, querySelectorAll: () => (card ? [{ getBoundingClientRect: () => rect(...card) }] : []),
    getBoundingClientRect: () => rect(-top, s.scrollHeight - top),
  }
  const parts = { 'issues-comment-flow': flow, 'issues-compose': compose && { getBoundingClientRect: () => rect(...compose) } }
  const document = {
    getElementById: (id) => parts[id] ?? null,
    defaultView: { getComputedStyle: (el) => ({ overflowY: el === s ? 'auto' : 'visible' }) },
    addEventListener: (t, f) => on.set(t, (on.get(t) ?? new Set()).add(f)),
    removeEventListener: (t, f) => on.get(t)?.delete(f),
  }
  class ResizeObserver {
    constructor(f) { this.f = f }
    observe() { observers.add(this) }
    disconnect() { observers.delete(this) }
  }
  Object.assign(globalThis, { document, ResizeObserver, getComputedStyle: () => ({ paddingBottom: '0px' }) })
  const fire = (t) => { for (const f of on.get(t) ?? []) f({ target: s }) }
  return {
    s, fire, end: () => s.scrollHeight - 500,
    resize(h) { s.scrollHeight = h; s.scrollTop = top; for (const o of [...observers]) o.f() },
    scroll(y) { s.scrollTop = y; fire('scroll') },
    listeners: () => [...on.values()].reduce((n, x) => n + x.size, 0),
    watched: () => observers.size,
  }
}
/** the order of one opened issue; `opened.value = null` closes it */
function open(order) {
  messageOrder.value = order
  const opened = vue.shallowRef({})
  return { opened, ...inScope(vue.ref([]), opened) }
}
afterEach(() => {
  for (const s of scopes.splice(0)) s.stop()
  for (const k of ['document', 'ResizeObserver', 'getComputedStyle']) delete globalThis[k]
})

/* W3 of the review: with the discussion filling the dialog the comment box is
   sticky at the top of the list, over whatever is scrolled under it */
describe('the reader\'s own new comment, newest at the top', () => {
  /** the view is at 300; true when landing brought the newest end (0) into view */
  async function lands({ card, compose }) {
    const d = dialog({ card, compose })
    const o = open('newest-first')
    d.scroll(300)
    await o.landNewest(true)
    return d.s.scrollTop === 0
  }
  it('is brought out from behind the sticky comment box', async () => {
    assert.equal(await lands({ card: [40, 90], compose: [0, 120] }), true)
  })
  it('also when only its top edge is behind it', async () => {
    assert.equal(await lands({ card: [100, 180], compose: [0, 120] }), true)
  })
  it('below the box and in view it moves nothing', async () => {
    assert.equal(await lands({ card: [128, 180], compose: [0, 120] }), false)
  })
  it('a box scrolled out above does not count', async () => {
    assert.equal(await lands({ card: [8, 60], compose: [-120, 0] }), false)
  })
})

/* W2 of the rewrite's round 1: the landing pulled back a reader who scrolled
   right after the issue opened */
describe('an opened issue, newest at the bottom: the landing obeys the reader', () => {
  it('lands at the newest end and follows comments that still grow or shrink', async () => {
    const d = dialog()
    await open('newest-last').landNewest()
    assert.equal(d.s.scrollTop, 1500)
    d.fire('scroll')
    d.resize(2600)
    assert.equal(d.s.scrollTop, d.end())
    d.resize(1800)
    d.fire('scroll')
    d.resize(2400)
    assert.equal(d.s.scrollTop, d.end())
  })
  it('an issue with no comment opens at its top', async () => {
    const d = dialog({ card: null })
    await open('newest-last').landNewest()
    assert.equal(d.s.scrollTop, 0)
  })
  it('a scroll ends it, whatever made the scroll', async () => {
    const d = dialog()
    await open('newest-last').landNewest()
    d.scroll(40)
    d.resize(2600)
    assert.equal(d.s.scrollTop, 40)
    assert.equal(d.watched(), 0)
  })
  it('a scroll and a growth in one frame: the scroll counts', async () => {
    const d = dialog()
    await open('newest-last').landNewest()
    d.s.scrollTop = 40
    d.resize(2600)
    assert.equal(d.s.scrollTop, 40)
  })
  for (const input of ['wheel', 'touchstart', 'keydown', 'pointerdown']) {
    it(`a ${input} ends it`, async () => {
      const d = dialog()
      await open('newest-last').landNewest()
      d.fire(input)
      d.resize(2600)
      assert.equal(d.s.scrollTop, 1500)
    })
    it(`a ${input} before the comments have arrived: it does not land`, async () => {
      const d = dialog()
      const o = open('newest-last')
      d.fire(input)
      await o.landNewest()
      assert.equal(d.s.scrollTop, 0)
    })
  }
  it('a scroll before the comments have arrived: it does not land', async () => {
    const d = dialog()
    const o = open('newest-last')
    d.scroll(70)
    await o.landNewest()
    assert.equal(d.s.scrollTop, 70)
  })
  it('the next issue in the same dialog lands, its shorter text cut the scroll only', async () => {
    const d = dialog()
    const o = open('newest-last')
    await o.landNewest()
    o.opened.value = {}
    d.resize(900)
    d.fire('scroll')
    d.resize(3000)
    await o.landNewest()
    assert.equal(d.s.scrollTop, d.end())
  })
  it('the reader\'s own comment lands after any move of theirs, and holds until their next one', async () => {
    const d = dialog()
    const o = open('newest-last')
    d.fire('keydown')
    await o.landNewest(true)
    assert.equal(d.s.scrollTop, 1500)
    d.resize(2600)
    assert.equal(d.s.scrollTop, d.end())
    d.fire('wheel')
    d.resize(3000)
    assert.equal(d.s.scrollTop, 2100)
  })
  it('a closed issue lands nothing and leaves no listener', async () => {
    const d = dialog()
    const o = open('newest-last')
    await o.landNewest()
    const late = o.landNewest()
    d.s.scrollTop = 0
    o.opened.value = null
    await late
    assert.equal(d.s.scrollTop, 0)
    assert.equal(d.watched() + d.listeners(), 0)
  })
})

describe('the read behind it', () => {
  it('asks for the newest comments (a plain read is the oldest page) and holds them oldest first', () => {
    const s = readFileSync(join(WUI, 'src/composables/useIssueComments.ts'), 'utf8')
    assert.match(s, /getIssueComments\(issue\.key, \{ limit: COMMENTS_MAX, order: 'desc' \}\)/)
    assert.match(s, /asNotes\(data && data\.messages\)\.reverse\(\)/)
  })
})
