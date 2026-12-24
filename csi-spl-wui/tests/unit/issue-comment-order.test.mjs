// SPL-9244 (owner HUM-10, t1 cf354a6b, msg f9e16425): the issue dialog's comment
// order, composables/useIssueCommentOrder.ts: the account's "Message order"
// rules until the reader reverses here, the choice is this browser's only, and
// the read asks the hub for the NEWEST comments. The layout and the scrolling in
// Chrome: tests/e2e/issue-comment-order.test.mjs.
// Run: node tests/unit/issue-comment-order.test.mjs
import { beforeEach, describe, it } from 'node:test'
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
  ref: vue.ref, computed: vue.computed, nextTick: vue.nextTick, watch: vue.watch, onMounted: (f) => f(),
  useViewPrefs: () => ({ messageOrder }),
  localStorage: { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => { store.set(k, v) } },
})
const src = readFileSync(join(WUI, 'src/composables/useIssueCommentOrder.ts'), 'utf8')
  .replace(/import \{ useViewPrefs \}.*\n/, '')
  .replace("await import('~/utils/parent-section-open.mjs')", '{ landCard: globalThis.landCard }')
  .replace(/from '~\/utils\/([\w-]+\.mjs)'/g, (_, f) => `from '${pathToFileURL(join(WUI, 'src/utils', f)).href}'`)
const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
const { useIssueCommentOrder } = await import(`data:text/javascript;base64,${Buffer.from(js).toString('base64')}`)

const comments = vue.ref(['a', 'b', 'c'].map((msg_id) => ({ msg_id })))
const ids = (o) => o.shownComments.value.map((c) => c.msg_id).join('')
beforeEach(() => { store.clear(); messageOrder.value = 'newest-first' })

describe('useIssueCommentOrder', () => {
  it('follows the setting, and a change of it at once', () => {
    const o = useIssueCommentOrder(comments)
    assert.equal(ids(o), 'cba')
    messageOrder.value = 'newest-last'
    assert.equal(ids(o), 'abc')
    assert.equal(o.newestLast.value, true)
  })
  it('the control reverses it, a new page keeps it, the setting is untouched', () => {
    const o = useIssueCommentOrder(comments)
    o.reverseComments()
    assert.equal(ids(o), 'abc')
    assert.equal(messageOrder.value, 'newest-first')
    assert.equal(store.get(KEY), 'newest-last')
    assert.equal(ids(useIssueCommentOrder(comments)), 'abc')
  })
  it('reversing back drops the choice: the setting rules again', () => {
    const o = useIssueCommentOrder(comments)
    o.reverseComments()
    o.reverseComments()
    assert.equal(store.get(KEY), '')
    messageOrder.value = 'newest-last'
    assert.equal(ids(o), 'abc')
  })
  it('a stored value it does not know is no choice', () => {
    store.set(KEY, 'sideways')
    assert.equal(ids(useIssueCommentOrder(comments)), 'cba')
  })
})

/* W3 of the review: with the discussion filling the dialog the comment box is
   sticky at the top of the list, over whatever is scrolled under it */
describe('the reader\'s own new comment, newest at the top', () => {
  const box = (top, bottom) => ({ getBoundingClientRect: () => ({ top, bottom }) })
  /** the scroller shows 0..500; true when landing brought the newest end into view */
  async function lands({ card, compose }) {
    let landed = false
    const flow = { isConnected: true, parentElement: null, querySelectorAll: () => [card] }
    globalThis.landCard = (el) => { landed = el === flow }
    globalThis.document = {
      getElementById: (id) => ({ 'issues-comment-flow': flow, 'issues-compose': compose })[id] ?? null,
      defaultView: { getComputedStyle: () => ({ overflowY: 'auto' }) },
    }
    flow.getBoundingClientRect = box(0, 500).getBoundingClientRect
    try {
      await useIssueCommentOrder(vue.ref([])).landNewest(true)
    } finally {
      delete globalThis.document
    }
    return landed
  }
  it('is brought out from behind the sticky comment box', async () => {
    assert.equal(await lands({ card: box(40, 90), compose: box(0, 120) }), true)
  })
  it('also when only its top edge is behind it', async () => {
    assert.equal(await lands({ card: box(100, 180), compose: box(0, 120) }), true)
  })
  it('below the box and in view it moves nothing', async () => {
    assert.equal(await lands({ card: box(128, 180), compose: box(0, 120) }), false)
  })
  it('a box scrolled out above does not count', async () => {
    assert.equal(await lands({ card: box(8, 60), compose: box(-120, 0) }), false)
  })
})

describe('the read behind it', () => {
  it('asks for the newest comments (a plain topic read is the oldest page) and holds them oldest first', () => {
    const s = readFileSync(join(WUI, 'src/composables/useIssueComments.ts'), 'utf8')
    assert.match(s, /getTopic\(issue\.task_id, \{ order: 'desc', limit: COMMENTS_MAX \}\)/)
    assert.match(s, /asNotes\(data && data\.messages\)\.reverse\(\)/)
  })
})
