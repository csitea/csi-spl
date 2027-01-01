// SPL-9505 (owner HUM-10, t1 3217abc3: "Attaching files on mobile does not
// work", for issues only): the phone dock's comment on an open issue takes the
// dock's files (it refused them), and the comment box keeps a file picked while
// it posts and takes the focus after a pick (composables/useIssueComments.ts).
// In Chrome: tests/e2e/issue-attach-phone.test.mjs.
// Run: node tests/unit/issue-dock-files.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as vue from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

const noop = () => {}
let scrolled = 0
Object.assign(globalThis, {
  ref: vue.ref, computed: vue.computed, watch: vue.watch, nextTick: vue.nextTick,
  onMounted: noop, onUnmounted: noop, onBeforeUnmount: noop,
})
let target
let picked
let upload = async (f) => ({ file_id: `id-${f.name}`, sha256: 's', bytes: 1 })
const { useIssueComments } = await importTsStubbed('src/composables/useIssueComments.ts', {
  '~/utils/live-follow.mjs': { withSessionRetry: (_api, fn) => fn() },
  '~/utils/upload-retry.mjs': { uploadWithFreshToken: (_api, _live, f) => upload(f) },
  '~/composables/useMentionPicker': { useMentionPicker: () => ({ encode: (s) => s }) },
  '~/composables/useMentionPoke': { useMentionPoke: () => ({ poke: noop }) },
  '~/composables/useFileAttach': { useFileAttach: () => { picked = vue.ref([]); return { picked, pickLost: vue.ref(false), picking: () => false } } },
  '~/composables/useDeleteUndo': { onDeleteRestore: () => noop, pendingDeleteId: vue.ref('') },
  /* SPL-9244: the reader's own comment is brought into view at the newest end */
  '~/composables/useIssueCommentOrder': { useIssueCommentOrder: () => ({ landNewest: async (own) => { if (own) scrolled += 1 }, newestLast: vue.ref(false), shownComments: vue.computed(() => []), reverseComments: noop }) },
  '~/stores/omnibox': { useOmniboxStore: () => ({ register: (t) => { target = t }, unregister: noop }) },
})
const A = { key: 'SPL-1', task_id: 'task-a' }
const B = { key: 'SPL-2', task_id: 'task-b' }
const settle = () => new Promise((r) => setImmediate(r))

function phone() {
  const sent = []
  const focus = { n: 0 }
  const detail = vue.ref(A)
  const busy = vue.ref(false)
  scrolled = 0
  const c = useIssueComments({
    api: {
      getTopic: async () => ({ messages: [], next: null }),
      getIssueComments: async () => ({ messages: [], next: null }),
      sendMessage: async (m) => { sent.push([m.task_id, m.text, m.files.map((f) => f.name).join()]) },
    },
    live: { ensure: () => null }, t: (k) => k, failKey: String,
    detail, creating: vue.ref(false), phone: vue.computed(() => true), busy, saveError: vue.ref(''),
    commentEl: vue.ref({ focus: () => { focus.n += 1 } }), commentFileEl: vue.ref(null),
  })
  /* the page runs in a browser; here the watcher's `immediate` is import.meta.client (undefined) */
  detail.value = null
  return { c, detail, busy, sent, focus, open: async (i) => { detail.value = i; await vue.nextTick() } }
}

describe("the dock's files on an open issue", () => {
  it('go up with the comment, with or without text', async () => {
    const w = phone()
    await vue.nextTick()
    await w.open(A)
    await target.send('see this', [{ name: 'a.jpg' }])
    await target.send('  ', [{ name: 'b.jpg' }])
    await target.send(' ', [])
    assert.deepEqual(w.sent, [['task-a', 'see this', 'a.jpg'], ['task-a', '', 'b.jpg']])
    assert.equal(w.busy.value, false)
    assert.equal(scrolled, 2)
  })
  it('a refused upload throws to the dock, which keeps the file; nothing is posted', async () => {
    const w = phone()
    await vue.nextTick()
    await w.open(A)
    const was = upload
    upload = async () => { throw Object.assign(new Error('no'), { upload: true }) }
    try {
      await assert.rejects(target.send('', [{ name: 'a.jpg' }]), { upload: true })
    } finally { upload = was }
    assert.deepEqual(w.sent, [])
    assert.equal(w.busy.value, false)
  })
  it('go to the issue they were sent on; one opened meanwhile does not scroll', async () => {
    const w = phone()
    await vue.nextTick()
    await w.open(A)
    const done = target.send('', [{ name: 'a.jpg' }])
    w.detail.value = B
    await done
    assert.deepEqual(w.sent, [['task-a', '', 'a.jpg']])
    assert.equal(scrolled, 0)
  })
})

describe("the comment box's files", () => {
  it('a pick focuses the box, a removed file does not', async () => {
    const w = phone()
    await w.open(A)
    picked.value = [{ name: 'a.jpg' }]
    await settle()
    assert.equal(w.focus.n, 1)
    picked.value.splice(0, 1)
    await settle()
    assert.equal(w.focus.n, 1)
  })
  it('a file picked while another is posted stays, and the box is focused after the post', async () => {
    const w = phone()
    await w.open(A)
    const a = { name: 'a.jpg' }
    const b = { name: 'b.jpg' }
    picked.value = [a]
    await settle()
    const was = upload
    let go
    upload = (f) => new Promise((r) => { go = () => r({ file_id: f.name, sha256: 's', bytes: 1 }) })
    try {
      const done = w.c.sendComment()
      picked.value = [...picked.value, b]
      await settle()
      assert.equal(w.focus.n, 1, 'the box is disabled while it posts')
      go()
      await done
    } finally { upload = was }
    await settle()
    assert.deepEqual(w.sent, [['task-a', '', 'a.jpg']])
    assert.deepEqual(picked.value.map((f) => f.name), ['b.jpg'])
    assert.equal(w.focus.n, 2)
  })
})
