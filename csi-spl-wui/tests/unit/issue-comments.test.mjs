// Spec 212 row M4 part (b), SPL-9441: the issue's Discussion tab reads
// GET /v1/issues/{ref}/comments. The helpers (utils/issue-comments.mjs), the
// client call on the live hub (the mirror fields survive the view envelope)
// and the mock's answer (each msg_id once, oldest first, whole keys only).
// CONTROL: dedupeByMsgId returning its input fails "each msg_id once" and
// "a comment naming its own key is listed once". Round 1 W1: loadComments in
// composables/useIssueComments.ts without its read number (the guard taken
// out) fails the "read that ends after the reader moved on" cases.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as vue from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'
import { dedupeByMsgId, mentionsIssueKey, mirrorFields } from '../../src/utils/issue-comments.mjs'
import { createSpoolClient } from '../../src/utils/spool-client.mjs'
import { createMockIssues } from '../../src/utils/issues.mjs'
import { mockIssueCommentFeed } from '../../src/utils/spool-client-mock.mjs'

const TASK = '00000000-0000-4000-8000-000000000001'
const OTHER = 'f5921200-0000-4000-8000-0000000000a1'

describe('issue-comments: the helpers', () => {
  it('each msg_id once, the first row kept', () => {
    const out = dedupeByMsgId([{ msg_id: 'a', n: 1 }, { msg_id: 'b' }, { msg_id: 'a', n: 2 }, { msg_id: '' }, null])
    assert.deepEqual(out, [{ msg_id: 'a', n: 1 }, { msg_id: 'b' }])
  })
  it('a mirrored row keeps its source, a native one gets nothing', () => {
    assert.deepEqual(mirrorFields({ mirrored: true, source_task_id: OTHER, source_channel: 'lobby', source_topic_title: 'Plan' }),
      { mirrored: true, source_task_id: OTHER, source_channel: 'lobby', source_topic_title: 'Plan' })
    assert.deepEqual(mirrorFields({ msg_id: 'x' }), {})
  })
  it('a key counts only whole', () => {
    for (const b of ['SPL-1', 'see SPL-1.', '(SPL-1)', 'x\nSPL-1 y']) assert.ok(mentionsIssueKey(b, 'SPL-1'), b)
    for (const b of ['SPL-12', 'XSPL-1', 'SPL-1a', 'spl1', '']) assert.ok(!mentionsIssueKey(b, 'SPL-1'), b)
  })
})

describe('issue-comments: the live client', () => {
  it('asks the comments route, keeps the mirror fields beside the envelope, each msg_id once', async () => {
    const urls = []
    const env = (id, task, body) => ({ env: { channel: 'lobby', from_box: 'b', msg: { v: 1, msg_id: id, task_id: task, from: 'HUM-1', body, ts: '2026-12-24T10:00:00Z' } }, received_at: '2026-12-24T10:00:00Z' })
    const fetchFn = async (url) => {
      urls.push(String(url))
      const body = { key: 'SPL-1', task_id: TASK, next: null, messages: [env('n1', TASK, 'own'), env('n1', TASK, 'own'), { ...env('m1', OTHER, 'see SPL-1'), mirrored: true, source_task_id: OTHER, source_channel: 'lobby', source_topic_title: 'Plan' }] }
      return new Response(JSON.stringify(body), { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const c = createSpoolClient({ mock: false, base: 'https://hub.invalid', fetchFn })
    const data = await c.getIssueComments('SPL-1', { limit: 50 })
    assert.ok(urls.some((u) => u.includes('/v1/issues/SPL-1/comments?limit=50')), urls.join())
    assert.deepEqual(data.messages.map((m) => [m.msg_id, Boolean(m.mirrored), m.source_channel || '']), [['n1', false, ''], ['m1', true, 'lobby']])
    assert.equal(data.messages[1].source_topic_title, 'Plan')
    assert.equal(data.messages[1].body, 'see SPL-1')
  })
})

describe('issue-comments: the mock answer', () => {
  const msg = (o) => ({ channel: 'lobby', from: 'HUM-1', is_parent: 0, parent_task_id: null, ...o })
  const state = () => ({
    messages: [
      msg({ msg_id: 'a', task_id: OTHER, is_parent: 1, body: 'Plan\nsee SPL-1', ts: '2020-01-01T10:00:00Z' }),
      msg({ msg_id: 'b', task_id: TASK, channel: 'issues', body: 'SPL-1', ts: '2020-01-01T11:00:00Z' }),
      msg({ msg_id: 'c', task_id: OTHER, parent_task_id: OTHER, body: 'only SPL-12', ts: '2020-01-01T12:00:00Z' }),
      msg({ msg_id: 'd', task_id: 'r1', parent_task_id: OTHER, body: 'SPL-1 too', ts: '2020-01-01T09:00:00Z' }),
    ],
  })
  const issue = { key: 'SPL-1', task_id: TASK }
  it('each msg_id once, oldest first, a key only whole', () => {
    const feed = mockIssueCommentFeed(state(), issue)
    assert.deepEqual(feed.messages.map((m) => m.msg_id), ['d', 'a', 'b'])
  })
  it('a comment naming its own key is listed once, as the issue\'s own', () => {
    const b = mockIssueCommentFeed(state(), issue).messages.filter((m) => m.msg_id === 'b')
    assert.equal(b.length, 1)
    assert.ok(!b[0].mirrored)
  })
  it('a mirror names its source topic, as the hub does', () => {
    const d = mockIssueCommentFeed(state(), issue).messages.find((m) => m.msg_id === 'd')
    assert.deepEqual([d.mirrored, d.source_task_id, d.source_channel, d.source_topic_title], [true, OTHER, 'lobby', 'SPL-1 too'])
  })
  it('the mock client answers getIssueComments for a seeded issue', async () => {
    const c = createSpoolClient({ mock: true })
    c.bindIssuesMock((me) => createMockIssues({ me }))
    const data = await c.getIssueComments('SPL-1')
    assert.equal(data.key, 'SPL-1')
    assert.equal(data.task_id, TASK)
    assert.ok(Array.isArray(data.messages))
  })
})

/* ---- round 1 W1: a late read never writes over the issue now open ---- */
const noop = () => {}
let undo = noop
const lands = []
/* the hub answers order=desc newest first (SPL-9244); the cases write their rows oldest first */
const hubOrder = (q, done) => (d) => done(q?.order === 'desc' && Array.isArray(d?.messages) ? { ...d, messages: d.messages.slice().reverse() } : d)
Object.assign(globalThis, {
  ref: vue.ref, computed: vue.computed, watch: vue.watch, nextTick: vue.nextTick,
  onMounted: (f) => f(), onUnmounted: vue.onScopeDispose, onBeforeUnmount: noop,
})
/* what the composable takes from other composables; the rest (utils, useIssueFiles) is real */
const { useIssueComments } = await importTsStubbed('src/composables/useIssueComments.ts', {
  '~/utils/live-follow.mjs': { withSessionRetry: (_api, fn) => fn() },
  '~/utils/upload-retry.mjs': { uploadWithFreshToken: async () => ({}) },
  '~/composables/useMentionPicker': { useMentionPicker: () => ({ encode: (s) => s }) },
  '~/composables/useMentionPoke': { useMentionPoke: () => ({ poke: async () => {} }) },
  '~/composables/useFileAttach': { useFileAttach: () => ({ picked: vue.ref([]), pickLost: vue.ref(false), picking: () => false }) },
  '~/composables/useDeleteUndo': { onDeleteRestore: (fn) => { undo = fn; return noop }, pendingDeleteId: vue.ref('') },
  '~/stores/omnibox': { useOmniboxStore: () => ({ register: noop, unregister: noop }) },
  /* SPL-9244: each time the newest end is brought into view (own = after the reader's comment) */
  '~/composables/useIssueCommentOrder': { useIssueCommentOrder: () => ({ landNewest: async (own = false) => { lands.push(own ? 'own' : 'open') }, newestLast: vue.ref(true), shownComments: vue.computed(() => []), reverseComments: noop }) },
})

const A = { key: 'SPL-1', task_id: 'task-a' }
const B = { key: 'SPL-2', task_id: 'task-b' }
const row = (msg_id, task_id = A.task_id) => ({ msg_id, task_id, body: msg_id, from: 'HUM-1', ts: '2026-12-24T00:00:00Z' })

/** The composable on a hub whose comment reads the test answers by hand. */
function openWindow() {
  const reads = []
  const topicReads = []
  const subs = new Set()
  const on = () => () => () => {}
  const sock = { subscribe: (id) => subs.add(id), unsubscribe: (id) => subs.delete(id), send: async () => {} }
  const creating = vue.ref(false)
  const scope = vue.effectScope()
  const detail = vue.ref(null)
  const c = scope.run(() => useIssueComments({
    api: {
      getIssueComments: (key, q) => new Promise((resolve, reject) => reads.push({ key, q, resolve: hubOrder(q, resolve), reject })),
      getTopic: (id, q) => new Promise((resolve, reject) => topicReads.push({ id, q, resolve, reject })),
    },
    live: { ensure: () => sock, onMessage: on(), onEdited: on(), onDeleted: on(), onReaction: on() },
    t: (k) => k, detail, creating, phone: vue.computed(() => false), busy: vue.ref(false), saveError: vue.ref(''),
    failKey: String, commentEl: vue.ref(null), commentFileEl: vue.ref(null),
  }))
  /* as issues.vue's watch(detail) does: the window shows the issue, then reads it */
  const show = (issue) => { creating.value = false; detail.value = issue; return c.loadComments(issue) }
  /* as its startCreate does: loadComments is not called */
  const newIssue = () => { creating.value = true; detail.value = null }
  const ids = () => c.comments.value.map((m) => m.msg_id).join(' ')
  return { c, reads, topicReads, show, ids, newIssue, creating, scope, subs: () => [...subs].join(' ') }
}

describe('issue-comments: a read that ends after the reader moved on (W1)', () => {
  it('a slow first answer that comes after the switch leaves the second issue as it is', async () => {
    const w = openWindow()
    const a = w.show(A)
    const b = w.show(B)
    w.reads[1].resolve({ messages: [row('b1', B.task_id)] })
    await b
    w.reads[0].resolve({ messages: [row('a1'), row('a2')] })
    await a
    assert.equal(w.ids(), 'b1')
  })
  it('a slow first error that comes after the switch does not empty the second issue', async () => {
    const w = openWindow()
    const a = w.show(A)
    const b = w.show(B)
    w.reads[1].resolve({ messages: [row('b1', B.task_id)] })
    await b
    w.reads[0].reject(new Error('offline'))
    await a
    assert.equal(w.ids(), 'b1')
  })
  it('an answer after the window closed (no issue) brings nothing back', async () => {
    const w = openWindow()
    const a = w.show(A)
    await w.show(null)
    w.reads[0].resolve({ messages: [row('a1')] })
    await a
    assert.equal(w.ids(), '')
  })
  it('the same issue read twice: only the newest read writes', async () => {
    const w = openWindow()
    const first = w.show(A)
    const last = w.show(A)
    w.reads[1].resolve({ messages: [row('a1'), row('a2')] })
    await last
    w.reads[0].resolve({ messages: [row('a1')] })
    await first
    assert.equal(w.ids(), 'a1 a2')
  })
  it('the reload after a post on an issue the reader left reads nothing over the open one', async () => {
    const w = openWindow()
    const b = w.show(B)
    w.reads[0].resolve({ messages: [row('b1', B.task_id)] })
    await b
    await w.c.postComment(A, 'on A')
    assert.equal(w.reads.length, 1)
    assert.equal(w.ids(), 'b1')
  })
})

/* SPL-9233 x SPL-9441 (holder ruling, msg a996c9dc): the Attachments section's
   read is its own getTopic read of the issue's topic, so its first page and
   its cursor are of one kind, and a mirrored message's file is never an
   attachment of the issue. RED when both sides are only merged: the
   getIssueComments answer (mirrored rows, its cursor) went to files.fill. */
describe('issue-comments: the Attachments read beside the mirrored comments', () => {
  const file = (id) => [{ file_id: id, name: `${id}.txt`, sha256: id, bytes: 1 }]
  it('an issue with a mirrored file and two pages of own comments lists only its own files, all pages read by topic cursor', async () => {
    const w = openWindow()
    const done = w.show(A)
    const mirror = { ...row('x1', 'task-other'), files: file('fx'), mirrored: true, source_task_id: 'task-other' }
    w.reads[0].resolve({ key: 'SPL-1', task_id: A.task_id, messages: [row('a1'), mirror], next: 'comments-cursor' })
    await done
    for (let i = 0; i < 20 && !w.topicReads.length; i++) await new Promise((r) => setImmediate(r))
    assert.equal(w.topicReads.length, 1, 'the Attachments read asks the issue topic itself')
    assert.deepEqual([w.topicReads[0].id, w.topicReads[0].q.after], [A.task_id, undefined])
    w.topicReads[0].resolve({ messages: [{ ...row('a1'), files: file('f1') }], next: 'topic-cursor' })
    for (let i = 0; i < 20 && w.topicReads.length < 2; i++) await new Promise((r) => setImmediate(r))
    assert.deepEqual([w.topicReads[1].id, w.topicReads[1].q.after], [A.task_id, 'topic-cursor'], 'page 2 by the topic cursor')
    w.topicReads[1].resolve({ messages: [{ ...row('a2'), files: file('f2') }], next: null })
    for (let i = 0; i < 20 && w.c.issueFiles.state.value !== 'ok'; i++) await new Promise((r) => setImmediate(r))
    assert.equal(w.c.issueFiles.state.value, 'ok')
    assert.deepEqual(w.c.issueFiles.rows.value.map((m) => m.msg_id), ['a1', 'a2'])
    assert.ok(w.c.comments.value.some((m) => m.msg_id === 'x1'), 'the mirror is still a comment')
  })
  it('the Attachments read of an issue the reader left changes nothing', async () => {
    const w = openWindow()
    void w.show(A)
    void w.show(B)
    for (let i = 0; i < 20 && w.topicReads.length < 2; i++) await new Promise((r) => setImmediate(r))
    w.topicReads[1].resolve({ messages: [{ ...row('b1', B.task_id), files: file('fb') }], next: null })
    w.topicReads[0].resolve({ messages: [{ ...row('a1'), files: file('fa') }], next: null })
    for (let i = 0; i < 20; i++) await new Promise((r) => setImmediate(r))
    assert.deepEqual(w.c.issueFiles.rows.value.map((m) => m.msg_id), ['b1'])
  })
})

/* SPL-9244: one object per opened issue (openIssueWindow). RED with one set of
   variables for every issue: New issue kept the subscription, Undo crossed over. */
describe('issue-comments: nothing of an issue outlives it', () => {
  const a2 = row('a2')
  async function onA() {
    const w = openWindow()
    const a = w.show(A)
    w.reads[0].resolve({ messages: [row('a1'), a2, row('a3')] })
    await a
    return w
  }
  it('one subscription, for the open issue: open, switch, close, leave the page', async () => {
    const w = await onA()
    assert.equal(w.subs(), A.task_id)
    void w.show(B)
    assert.deepEqual([w.ids(), w.subs()], ['', B.task_id])
    void w.show(null)
    assert.equal(w.subs(), '')
    void w.show(A)
    w.scope.stop()
    assert.equal(w.subs(), '')
  })
  it('New issue, Cancel, the same issue again: no subscription meanwhile, then a fresh read', async () => {
    const w = await onA()
    void w.show(A)
    w.newIssue()
    assert.deepEqual([w.ids(), w.subs()], ['', ''])
    w.creating.value = false
    const again = w.show(A)
    w.reads[1].resolve({ messages: [row('old')] })
    w.reads[2].resolve({ messages: [row('a1')] })
    await again
    assert.deepEqual([w.ids(), w.subs()], ['a1', A.task_id])
  })
  it('a comment deleted in one issue: Undo puts it back there, never into another', async () => {
    const w = await onA()
    w.c.onCommentDeleted(a2)
    undo(a2)
    assert.equal(w.ids(), 'a1 a2 a3')
    w.c.onCommentDeleted(a2)
    void w.show(B)
    undo(a2)
    assert.equal(w.ids(), '')
  })
})

/* SPL-9244: the read is the NEWEST 200 (the hub's most a read), held oldest
   first; it read the oldest 50, so an issue with 60 comments never showed its
   newest 10 */
describe('issue-comments: the newest comments are read', () => {
  const sixty = Array.from({ length: 60 }, (_, i) => ({ msg_id: `c${i}`, task_id: A.task_id, channel: 'issues', from: 'HUM-1', body: `c${i}`, is_parent: 0, parent_task_id: null, ts: new Date(Date.UTC(2026, 11, 24, 0, 0, i)).toISOString() }))
  it('asks the hub for the newest 200 and holds them oldest first', async () => {
    const w = openWindow()
    const done = w.show(A)
    w.reads[0].resolve({ messages: [row('a1'), row('a2'), row('a3')] })
    await done
    assert.deepEqual(w.reads[0].q, { limit: 200, order: 'desc' })
    assert.equal(w.ids(), 'a1 a2 a3')
  })
  it('60 comments over the mock hub: all of them, the newest last in the list', async () => {
    const w = openWindow()
    const done = w.show(A)
    /* the mock's oldest-first page of the asked size; the stub above turns it
       newest first when order=desc is asked, as the hub answers */
    w.reads[0].resolve(mockIssueCommentFeed({ messages: sixty }, A, { limit: w.reads[0].q?.limit }))
    await done
    const ids = w.c.comments.value.map((m) => m.msg_id)
    assert.deepEqual([ids.length, ids[0], ids[59]], [60, 'c0', 'c59'])
  })
  it('the mock answers order=desc with the newest `limit`, newest first, as the hub', () => {
    const feed = mockIssueCommentFeed({ messages: sixty }, A, { limit: 50, order: 'desc' })
    assert.deepEqual([feed.messages.length, feed.messages[0].msg_id, feed.messages[49].msg_id], [50, 'c59', 'c10'])
    assert.equal(mockIssueCommentFeed({ messages: sixty }, A, { limit: 50 }).messages[49].msg_id, 'c49')
  })
})

/* SPL-9244 part 2: the newest end comes into view once per opened issue (its
   window's read says when) and after the reader's own comment; the "shown once"
   mark is the window's, so New issue and Cancel cannot leave it behind (the
   round 2 finding of the first version) */
describe('issue-comments: the newest end into view', () => {
  const opened = async (w, issue, ...rows) => {
    const done = w.show(issue)
    w.reads[w.reads.length - 1].resolve({ messages: rows })
    await done
  }
  it('the first read of an opened issue lands, a second read of it does not', async () => {
    lands.length = 0
    const w = openWindow()
    await opened(w, A, row('a1'))
    await opened(w, A, row('a1'), row('a2'))
    assert.deepEqual(lands, ['open'])
  })
  it('open A, New issue, Cancel, open A again: it lands again', async () => {
    lands.length = 0
    const w = openWindow()
    await opened(w, A, row('a1'), row('a2'))
    w.newIssue()
    w.creating.value = false
    await opened(w, A, row('a1'), row('a2'))
    assert.deepEqual(lands, ['open', 'open'])
  })
  it('a read that ends after the switch lands nothing; the open issue\'s does', async () => {
    lands.length = 0
    const w = openWindow()
    const a = w.show(A)
    const b = w.show(B)
    w.reads[0].resolve({ messages: [row('a1')] })
    await a
    assert.deepEqual(lands, [])
    w.reads[1].resolve({ messages: [row('b1', B.task_id)] })
    await b
    assert.deepEqual(lands, ['open'])
  })
  it('a read that fails lands nothing, the next one does', async () => {
    lands.length = 0
    const w = openWindow()
    const a = w.show(A)
    w.reads[0].reject(new Error('offline'))
    await a
    assert.deepEqual(lands, [])
    await opened(w, A, row('a1'))
    assert.deepEqual(lands, ['open'])
  })
  it('the reader\'s own comment lands at the newest end, on the issue still open only', async () => {
    const w = openWindow()
    await opened(w, A, row('a1'))
    lands.length = 0
    const sent = w.c.postComment(A, 'mine')
    while (w.reads.length < 2) await new Promise((r) => setImmediate(r))
    w.reads[1].resolve({ messages: [row('a1'), row('mine')] })
    await sent
    assert.deepEqual(lands, ['own'])
    void w.show(B)
    lands.length = 0
    await w.c.postComment(A, 'on A, left')
    assert.deepEqual(lands, [])
  })
})

describe('issue-comments: a text left unsent (SPL-10412)', () => {
  it('stays with its issue; a post that ends after the switch clears only its own', async () => {
    const w = openWindow()
    void w.show(A)
    w.c.commentText.value = 'for A'
    void w.show(B)
    assert.equal(w.c.commentText.value, '')
    w.c.commentText.value = 'for B'
    void w.show(A)
    assert.equal(w.c.commentText.value, 'for A')
    const sent = w.c.sendComment()
    void w.show(B)
    await new Promise((r) => setTimeout(r))
    w.reads.forEach((r) => r.resolve({ messages: [] }))
    await sent
    assert.equal(w.c.commentText.value, 'for B')
    void w.show(A)
    assert.equal(w.c.commentText.value, '')
    w.scope.stop()
  })
})
