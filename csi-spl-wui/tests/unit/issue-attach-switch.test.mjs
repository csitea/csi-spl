// SPL-9233, review W2: a file is attached to one issue and another is opened
// before the upload ends. The file goes to the issue it was picked for, and the
// open issue's comments are not replaced by the first one's
// (useIssueComments.ts attachToDescription); the Attachments section is one
// instance per issue, so its error, notice and disabled button do not carry over.
// Run: node tests/unit/issue-attach-switch.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import * as vue from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

const noop = () => {}
Object.assign(globalThis, {
  ref: vue.ref, computed: vue.computed, watch: vue.watch, nextTick: vue.nextTick,
  onMounted: noop, onUnmounted: noop, onBeforeUnmount: noop,
})
let uploaded
const { useIssueComments } = await importTsStubbed('src/composables/useIssueComments.ts', {
  '~/utils/live-follow.mjs': { withSessionRetry: (_api, fn) => fn() },
  '~/utils/upload-retry.mjs': { uploadWithFreshToken: () => new Promise((r) => { uploaded = () => r({ file_id: 'f1', sha256: 'f1', bytes: 1 }) }) },
  '~/composables/useMentionPicker': { useMentionPicker: () => ({ encode: (s) => s }) },
  '~/composables/useMentionPoke': { useMentionPoke: () => ({ poke: noop }) },
  '~/composables/useFileAttach': { useFileAttach: () => ({ picked: vue.ref([]), pickLost: vue.ref(false), picking: () => false }) },
  '~/composables/useDeleteUndo': { onDeleteRestore: () => noop, pendingDeleteId: vue.ref('') },
  '~/composables/useIssueCommentOrder': { useIssueCommentOrder: () => ({ landNewest: async () => {}, newestLast: vue.ref(false), shownComments: vue.computed(() => []), reverseComments: noop }) },
  '~/stores/omnibox': { useOmniboxStore: () => ({ register: noop, unregister: noop }) },
})
const A = { key: 'SPL-1', task_id: 'task-a' }
const B = { key: 'SPL-2', task_id: 'task-b' }

function dialog() {
  const sent = []
  const read = []
  const detail = vue.ref(A)
  const c = useIssueComments({
    api: {
      getTopic: async (id) => { read.push(id); return { messages: [{ msg_id: `m-${id}`, body: id }], next: null } },
      /* SPL-9441: the comments come from the issue's comments route; the topic read is the Attachments' */
      getIssueComments: async (key) => ({ messages: [{ msg_id: `m-task-${key === 'SPL-2' ? 'b' : 'a'}`, body: key }], next: null }),
      sendMessage: async (m) => { sent.push(m.task_id) },
      fileUrl: (id) => `/v1/files/${id}`,
    },
    live: { ensure: () => null },
    t: (k) => k, failKey: String,
    detail, creating: vue.ref(false), phone: vue.computed(() => false), busy: vue.ref(false), saveError: vue.ref(''),
    commentEl: vue.ref(null), commentFileEl: vue.ref(null),
  })
  return { c, detail, sent, read }
}
const settle = () => new Promise((r) => setImmediate(r))

describe('a file attached while another issue is opened', () => {
  it('goes to its own issue; the open one keeps its comments', async () => {
    const { c, detail, sent, read } = dialog()
    const done = c.attachToDescription([{ name: 'a.txt' }])
    detail.value = B
    await c.loadComments(B)
    uploaded()
    await done
    await settle()
    assert.deepEqual(sent, ['task-a'])
    assert.deepEqual(read, ['task-b'])
    assert.deepEqual(c.comments.value.map((m) => m.msg_id), ['m-task-b'])
  })
  it('the same issue still open: its comments are read again', async () => {
    const { c, detail, read } = dialog()
    const done = c.attachToDescription([{ name: 'a.txt' }])
    detail.value = { ...A } /* a live frame replaces the row, the issue is the same */
    uploaded()
    await done
    await settle()
    assert.deepEqual(read, ['task-a'])
  })
  it('the Attachments section is keyed by the issue', () => {
    const page = readFileSync(new URL('../../src/pages/issues.vue', import.meta.url), 'utf8')
    assert.match(/<LazyIssueAttachments\b[^>]*>/.exec(page)?.[0] ?? '', /\s:key="form\.key"/)
  })
})
