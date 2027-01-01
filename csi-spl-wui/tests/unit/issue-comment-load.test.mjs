// SPL-9244 part 1b: the comment loader of the issue window
// (composables/useIssueComments.ts) on every path an issue opens, closes and
// changes by. One object per opened issue owns its rows, its read, its
// subscription and its Undo places, so nothing of an issue the reader left can
// reach the open one.
//   P  the paths: open, switch, close, New issue, Cancel, reopen, leave the page
//   W1 an answer or an error that comes after the reader went elsewhere
//   W2 what comes live while the comments are being read
//   U  delete and Undo, in one issue and across two
// CONTROL: on the loader that emptied the list at each read and wrote the answer
// over what came meanwhile, W2 and the "read again" and Undo-offered cases fail.
// Run: node tests/unit/issue-comment-load.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as vue from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

const noop = () => {}
Object.assign(globalThis, {
  ref: vue.ref, computed: vue.computed, watch: vue.watch, nextTick: vue.nextTick,
  onMounted: (f) => f(), onUnmounted: vue.onScopeDispose, onBeforeUnmount: noop,
})
let undo = noop
/* the comment whose Undo is offered now: the hub gets its delete only later */
const pendingDeleteId = vue.ref('')
const { useIssueComments } = await importTsStubbed('src/composables/useIssueComments.ts', {
  '~/utils/live-follow.mjs': { withSessionRetry: (_api, fn) => fn() },
  '~/utils/upload-retry.mjs': { uploadWithFreshToken: async () => ({}) },
  '~/composables/useMentionPicker': { useMentionPicker: () => ({ encode: (s) => s }) },
  '~/composables/useMentionPoke': { useMentionPoke: () => ({ poke: async () => {} }) },
  '~/composables/useFileAttach': { useFileAttach: () => ({ picked: vue.ref([]), pickLost: vue.ref(false), picking: () => false }) },
  '~/composables/useDeleteUndo': { onDeleteRestore: (fn) => { undo = fn; return noop }, pendingDeleteId },
  '~/composables/useIssueCommentOrder': { useIssueCommentOrder: () => ({ landNewest: async () => {}, newestLast: vue.ref(false), shownComments: vue.computed(() => []), reverseComments: noop }) },
  '~/stores/omnibox': { useOmniboxStore: () => ({ register: noop, unregister: noop }) },
})

const A = { key: 'SPL-1', task_id: 'task-a' }
const B = { key: 'SPL-2', task_id: 'task-b' }
const msg = (msg_id, task_id = A.task_id, body = msg_id) => ({ msg_id, task_id, body, from: 'HUM-1', ts: '2026-12-24T00:00:00Z' })
const answer = (...messages) => ({ messages })
/* the hub answers order=desc newest first (SPL-9244); the cases write their rows oldest first */
const hubOrder = (q, done) => (d) => done(q?.order === 'desc' && Array.isArray(d?.messages) ? { ...d, messages: d.messages.slice().reverse() } : d)
const tick = () => new Promise((r) => setImmediate(r))

/** The composable on a hub whose reads the test answers, a socket it drives, and the page's own steps. */
function page() {
  const p = { topic: [] }
  const reads = []
  const subs = new Set()
  const live = {}
  const on = (name) => (fn) => { live[name] = fn; return noop }
  const sock = { subscribe: (id) => subs.add(id), unsubscribe: (id) => subs.delete(id), send: async () => {} }
  const detail = vue.shallowRef(null)
  const creating = vue.ref(false)
  const scope = vue.effectScope()
  const c = scope.run(() => useIssueComments({
    api: {
      getIssueComments: (key, q) => new Promise((resolve, reject) => reads.push({ key, resolve: hubOrder(q, resolve), reject })),
      getTopic: async () => ({ messages: p.topic, next: null }),
    },
    live: { ensure: () => sock, onMessage: on('message'), onEdited: on('edited'), onDeleted: on('deleted'), onReaction: on('reaction') },
    t: (k) => k, detail, creating, phone: vue.computed(() => false), busy: vue.ref(false), saveError: vue.ref(''),
    failKey: String, commentEl: vue.ref(null), commentFileEl: vue.ref(null),
  }))
  /* pages/issues.vue: watch(detail) reads the comments, unless a new issue is being written */
  scope.run(() => vue.watch(detail, (issue) => { if (!creating.value) void c.loadComments(issue) }))
  const show = async (issue) => { creating.value = false; detail.value = issue && { ...issue }; await tick() }
  return Object.assign(p, {
    c, reads, live, show,
    startCreate: async () => { creating.value = true; detail.value = null; await tick() },
    cancelCreate: async () => { creating.value = false; await tick() },
    leave: () => scope.stop(),
    /** the hub answers read `n` (the last one when left out) */
    answers: async (rows, n = reads.length - 1) => { reads[n].resolve(answer(...rows)); await tick() },
    fails: async (n = reads.length - 1) => { reads[n].reject(new Error('offline')); await tick() },
    ids: () => c.comments.value.map((m) => m.msg_id).join(' '),
    held: (id) => c.comments.value.find((m) => m.msg_id === id),
    subs: () => [...subs].join(' '),
  })
}
/** issue A open with a1 a2 a3 */
async function onA() {
  const p = page()
  await p.show(A)
  await p.answers([msg('a1'), msg('a2'), msg('a3')])
  return p
}

describe('P: only the open issue has comments and a subscription', () => {
  it('open, switch, close', async () => {
    const p = await onA()
    assert.deepEqual([p.ids(), p.subs()], ['a1 a2 a3', 'task-a'])
    await p.show(B)
    assert.deepEqual([p.ids(), p.subs()], ['', 'task-b'])
    await p.answers([msg('b1', B.task_id)])
    assert.equal(p.ids(), 'b1')
    await p.show(null)
    assert.deepEqual([p.ids(), p.subs()], ['', ''])
  })
  it('New issue: no comments and no subscription; Cancel leaves it so; the same issue opens afresh', async () => {
    const p = await onA()
    await p.startCreate()
    assert.deepEqual([p.ids(), p.subs()], ['', ''])
    p.live.message(msg('a4'))
    assert.equal(p.ids(), '')
    await p.cancelCreate()
    assert.deepEqual([p.ids(), p.subs()], ['', ''])
    await p.show(A)
    assert.deepEqual([p.ids(), p.subs(), p.reads.length], ['', 'task-a', 2])
    await p.answers([msg('a1'), msg('a4')])
    assert.equal(p.ids(), 'a1 a4')
  })
  it('New issue while the comments load: their late answer shows nothing, nor does it on the reopened issue', async () => {
    const p = page()
    await p.show(A)
    await p.startCreate()
    await p.answers([msg('old')], 0)
    assert.equal(p.ids(), '')
    await p.show(A)
    assert.equal(p.ids(), '')
    await p.answers([msg('a1')], 1)
    assert.equal(p.ids(), 'a1')
  })
  it('the same issue read again (a field saved) keeps its comments on screen and its subscription', async () => {
    const p = await onA()
    await p.show({ ...A, title: 'saved' })
    assert.deepEqual([p.ids(), p.subs(), p.reads.length], ['a1 a2 a3', 'task-a', 2])
    await p.answers([msg('a1'), msg('a2'), msg('a3'), msg('a4')])
    assert.equal(p.ids(), 'a1 a2 a3 a4')
  })
  it('leaving the page ends the subscription', async () => {
    const p = await onA()
    p.leave()
    assert.equal(p.subs(), '')
  })
})

describe('W1: an answer that comes after the reader went elsewhere', () => {
  for (const end of ['answers', 'fails']) {
    it(`A to B: A ${end} late, B stays as it is`, async () => {
      const p = page()
      await p.show(A)
      await p.show(B)
      await p.answers([msg('b1', B.task_id)], 1)
      if (end === 'answers') await p.answers([msg('a1')], 0)
      else await p.fails(0)
      assert.equal(p.ids(), 'b1')
    })
  }
  it('A closed: nothing comes back', async () => {
    const p = page()
    await p.show(A)
    await p.show(null)
    await p.answers([msg('a1')])
    assert.deepEqual([p.ids(), p.subs()], ['', ''])
  })
  it('A to B to A: only the read of the A now open counts', async () => {
    const p = page()
    await p.show(A)
    await p.show(B)
    await p.show(A)
    await p.answers([msg('a1'), msg('a2')], 2)
    await p.answers([msg('a1')], 0)
    assert.equal(p.ids(), 'a1 a2')
  })
  it('the same issue read twice: only the newest read counts', async () => {
    const p = page()
    await p.show(A)
    await p.show(A)
    await p.answers([msg('a1'), msg('a2')], 1)
    await p.answers([msg('a1')], 0)
    assert.equal(p.ids(), 'a1 a2')
  })
  it('a comment sent on A that ends after the switch reads nothing over B, nor over New issue', async () => {
    const p = await onA()
    await p.show(B)
    await p.c.postComment(A, 'on A')
    assert.deepEqual([p.reads.length, p.subs()], [2, 'task-b'])
    await p.startCreate()
    await p.c.postComment(B, 'on B')
    assert.deepEqual([p.reads.length, p.subs()], [2, ''])
  })
})

describe('W2: what comes live while the comments are being read', () => {
  /* the hub's answer is older than every frame that came during its read */
  for (const again of [false, true]) {
    const when = again ? 'read again' : 'first read'
    const loading = async () => {
      const p = page()
      await p.show(A)
      if (again) { await p.answers([msg('a1'), msg('a2')]); await p.show(A) }
      return p
    }
    const land = (p) => p.answers([msg('a1'), msg('a2')])
    it(`${when}: a new comment stays, once, whether the answer holds it or not`, async () => {
      const p = await loading()
      p.live.message(msg('a2'))
      p.live.message(msg('a3'))
      await land(p)
      assert.equal(p.ids(), 'a1 a2 a3')
    })
    it(`${when}: an edit, a delete and a reaction stay`, async () => {
      const p = await loading()
      p.live.edited({ msg_id: 'a2', body: 'edited', edited_at: '2026-12-24T00:01:00Z' })
      p.live.reaction({ msg_id: 'a2', reactions: [{ emoji: '✅', actors: ['HUM-2'] }] })
      p.live.deleted({ msg_id: 'a1' })
      await land(p)
      assert.equal(p.ids(), 'a2')
      assert.equal(p.held('a2').body, 'edited')
      assert.deepEqual(p.held('a2').reactions, [{ emoji: '✅', actors: ['HUM-2'] }])
    })
    it(`${when}: a read that fails keeps what is on screen and what came live`, async () => {
      const p = await loading()
      p.live.message(msg('a3'))
      await p.fails()
      assert.equal(p.ids(), again ? 'a1 a2 a3' : 'a3')
    })
  }
  it('a frame from before a read is not played onto its newer answer', async () => {
    const p = page()
    await p.show(A)
    p.live.edited({ msg_id: 'a1', body: 'old edit' })
    await p.answers([msg('a1')])
    await p.show(A)
    await p.answers([msg('a1', A.task_id, 'newer')])
    assert.equal(p.held('a1').body, 'newer')
  })
  it('a live comment of another issue is not listed; a reply in this one\'s topic is', async () => {
    const p = await onA()
    p.live.message(msg('b1', B.task_id))
    p.live.message({ ...msg('a4', 'reply-task'), parent_task_id: A.task_id })
    assert.equal(p.ids(), 'a1 a2 a3 a4')
  })
})

describe('U: a deleted comment and its Undo', () => {
  it('Undo puts it back where it was', async () => {
    const p = await onA()
    const row = p.held('a2')
    p.c.onCommentDeleted(row)
    assert.equal(p.ids(), 'a1 a3')
    undo(row)
    assert.equal(p.ids(), 'a1 a2 a3')
  })
  it('deleted in A, Undo in B: B is left as it is', async () => {
    const p = await onA()
    const row = p.held('a2')
    p.c.onCommentDeleted(row)
    await p.show(B)
    await p.answers([msg('b1', B.task_id)])
    undo(row)
    assert.equal(p.ids(), 'b1')
  })
  it('nor when the hub\'s own frame of the delete came while B was open (a delete the hub then refuses)', async () => {
    const p = await onA()
    const row = p.held('a2')
    p.c.onCommentDeleted(row)
    await p.show(B)
    await p.answers([msg('b1', B.task_id)])
    p.live.deleted({ msg_id: 'a2' })
    undo(row)
    assert.equal(p.ids(), 'b1')
  })
  it('deleted in A, Undo while a new issue is written: nothing; A reopened holds it once', async () => {
    const p = await onA()
    const row = p.held('a2')
    p.c.onCommentDeleted(row)
    await p.startCreate()
    undo(row)
    assert.equal(p.ids(), '')
    await p.show(A)
    await p.answers([msg('a1'), msg('a2'), msg('a3')])
    undo(row)
    assert.equal(p.ids(), 'a1 a2 a3')
  })
  it('the hub still holds it until the snackbar closes: a read in between does not bring it back, Undo does', async () => {
    const p = await onA()
    const row = p.held('a2')
    p.c.onCommentDeleted(row)
    await p.show(A)
    await p.answers([msg('a1'), msg('a2'), msg('a3')])
    assert.equal(p.ids(), 'a1 a3')
    undo(row)
    assert.equal(p.ids(), 'a1 a2 a3')
  })
  it('deleted and undone during one read: it is there once', async () => {
    const p = await onA()
    await p.show(A)
    const row = p.held('a1')
    p.c.onCommentDeleted(row)
    undo(row)
    await p.answers([msg('a1'), msg('a2'), msg('a3')])
    assert.equal(p.ids(), 'a1 a2 a3')
  })
  it('a comment that came live during a read and is deleted in it stays away, and Undo brings it back', async () => {
    const p = await onA()
    await p.show(A)
    p.live.message(msg('a4'))
    const row = p.held('a4')
    p.c.onCommentDeleted(row)
    await p.answers([msg('a1'), msg('a2'), msg('a3')])
    assert.equal(p.ids(), 'a1 a2 a3')
    undo(row)
    assert.equal(p.ids(), 'a1 a2 a3 a4')
  })
  for (const late of [false, true]) {
    it(`closed and opened again while the Undo is offered: away with its file, Undo ${late ? 'before' : 'after'} the answer brings both back in place`, async () => {
      const p = await onA()
      const row = { ...p.held('a2'), files: [{ file_id: 'f2', name: 'f2.txt', sha256: 'f2', bytes: 1 }] }
      const all = [msg('a1'), row, msg('a3')]
      const attached = () => p.c.issueFiles.rows.value.map((m) => m.msg_id).join(' ')
      pendingDeleteId.value = 'a2'
      p.c.onCommentDeleted(row)
      await p.show(null)
      p.topic = all
      await p.show(A)
      const offUndo = () => { pendingDeleteId.value = ''; undo(row) }
      if (late) offUndo()
      await p.answers(all)
      if (!late) {
        assert.deepEqual([p.ids(), attached()], ['a1 a3', ''])
        offUndo()
      }
      assert.deepEqual([p.ids(), attached()], ['a1 a2 a3', 'a2'])
    })
  }
})
