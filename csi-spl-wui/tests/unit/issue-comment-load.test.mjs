// SPL-9244, review round 1 (W1, W2): composables/useIssueComments.ts while the
// open issue's comments are being read from the hub. W1: an answer or an error
// that comes after the reader went to another issue changes nothing there.
// W2: what arrives live during the read outlives the read's older answer, and
// the same issue read again never leaves its live subscription.
// The order and the scrolling: issue-comment-order.test.mjs.
// Run: node tests/unit/issue-comment-load.test.mjs
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'
import * as vue from 'vue'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const landings = []
let restore = null
/* what the composable takes from other composables; the utils it uses are the real ones */
const stubs = {
  useMentionPicker: () => ({}),
  useMentionPoke: () => ({ poke: async () => {} }),
  useFileAttach: () => ({ picked: vue.ref([]), pickLost: vue.ref(false), picking: () => false }),
  useIssueCommentOrder: () => ({ landNewest: async (own = false) => { landings.push(own) } }),
  onDeleteRestore: (fn) => { restore = fn; return () => {} },
  useOmniboxStore: () => ({ register: () => {}, unregister: () => {} }),
  uploadRefs: async () => [], descFileLink: () => '', uploadWithFreshToken: async () => ({}),
}
Object.assign(globalThis, {
  ref: vue.ref, computed: vue.computed, watch: vue.watch, onMounted: (f) => f(), onUnmounted: () => {}, onBeforeUnmount: () => {},
}, stubs)
const src = readFileSync(join(WUI, 'src/composables/useIssueComments.ts'), 'utf8')
  .replace(/^import \{[^}]*\} from '~\/(composables|stores)\/.*\n/gm, '')
  .replace(/^import \{[^}]*\} from '~\/utils\/(issue-files|upload-retry\.mjs)'.*\n/gm, '')
  .replace(/from '~\/utils\/([\w-]+\.mjs)'/g, (_, f) => `from '${pathToFileURL(join(WUI, 'src/utils', f)).href}'`)
const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
const { useIssueComments } = await import(`data:text/javascript;base64,${Buffer.from(js).toString('base64')}`)

const A = { key: 'SPL-1', task_id: 'task-a' }
const B = { key: 'SPL-2', task_id: 'task-b' }
const msg = (msg_id, task_id = A.task_id, body = msg_id) => ({ msg_id, task_id, body, from: 'HUM-1', ts: '2026-12-24T00:00:00Z' })
/** the hub's answer: the newest first, as the read asks for it */
const answer = (...rows) => ({ messages: rows.reverse() })
const tick = () => new Promise((r) => setTimeout(r))

/** The composable on a hub whose reads the test answers, and a socket it drives. */
function open() {
  const reads = []
  const frames = []
  const live = {}
  const on = (name) => (fn) => { live[name] = fn; return () => {} }
  const sock = {
    subscribe: (id) => frames.push(`+${id}`), unsubscribe: (id) => frames.push(`-${id}`), send: async () => {},
  }
  const detail = vue.ref(null)
  const c = useIssueComments({
    api: { getTopic: (id) => new Promise((resolve, reject) => reads.push({ id, resolve, reject })) },
    live: { ensure: () => sock, onMessage: on('message'), onEdited: on('edited'), onDeleted: on('deleted'), onReaction: on('reaction') },
    t: (k) => k, detail, creating: vue.ref(false), phone: vue.computed(() => false), busy: vue.ref(false), saveError: vue.ref(''),
    failKey: String, commentEl: vue.ref(null), commentFileEl: vue.ref(null),
  })
  const show = (issue) => { detail.value = issue; return c.loadComments(issue) }
  const ids = () => c.comments.value.map((m) => m.msg_id).join(' ')
  const held = (id) => c.comments.value.find((m) => m.msg_id === id)
  return { c, reads, frames, live, detail, show, ids, held }
}
beforeEach(() => { landings.length = 0; restore = null })

describe('W1: another issue opened while the first one loads', () => {
  it('the late answer of the first leaves the second as it is, and scrolls nothing', async () => {
    const p = open()
    const a = p.show(A)
    const b = p.show(B)
    p.reads[1].resolve(answer(msg('b1', B.task_id)))
    await b
    p.reads[0].resolve(answer(msg('a1'), msg('a2')))
    await a
    assert.equal(p.ids(), 'b1')
    assert.deepEqual(landings, [false])
  })
  it('so does its late error', async () => {
    const p = open()
    const a = p.show(A)
    const b = p.show(B)
    p.reads[1].resolve(answer(msg('b1', B.task_id)))
    await b
    p.reads[0].reject(new Error('offline'))
    await a
    assert.equal(p.ids(), 'b1')
  })
  it('an answer after the dialog closed brings no comments back', async () => {
    const p = open()
    const a = p.show(A)
    await p.show(null)
    p.reads[0].resolve(answer(msg('a1')))
    await a
    assert.equal(p.ids(), '')
    assert.deepEqual(landings, [])
  })
  it('A to B to A: only the last read of A counts', async () => {
    const p = open()
    const first = p.show(A)
    void p.show(B)
    const last = p.show(A)
    p.reads[2].resolve(answer(msg('a1'), msg('a2')))
    await last
    p.reads[0].resolve(answer(msg('a1')))
    await first
    assert.equal(p.ids(), 'a1 a2')
  })
  it('a comment sent on A that finishes after the switch reads nothing over B', async () => {
    const p = open()
    void p.show(A)
    const b = p.show(B)
    p.reads[1].resolve(answer(msg('b1', B.task_id)))
    await b
    const sent = p.c.postComment(A, 'on A')
    await tick()
    p.reads[2]?.resolve(answer(msg('a1')))
    await sent
    assert.equal(p.ids(), 'b1')
    assert.equal(p.frames.at(-1), `+${B.task_id}`)
    assert.deepEqual(landings, [false])
  })
  it('a second read of an issue still opening takes over its landing at the newest end', async () => {
    const p = open()
    const first = p.show(A)
    const second = p.c.loadComments(A)
    p.reads[0].resolve(answer(msg('a1')))
    await first
    p.reads[1].resolve(answer(msg('a1'), msg('a2')))
    await second
    assert.equal(p.ids(), 'a1 a2')
    assert.deepEqual(landings, [false])
  })
})

describe('W2: what arrives live while the list loads', () => {
  /* each on the first read of an issue and on the same issue read again */
  for (const again of [false, true]) {
    const when = again ? 'read again' : 'first read'
    async function loading() {
      const p = open()
      if (again) {
        const one = p.show(A)
        p.reads[0].resolve(answer(msg('a1'), msg('a2')))
        await one
      }
      const done = again ? p.c.loadComments(A) : p.show(A)
      /* the hub's snapshot is older than every frame below */
      const land = async () => { p.reads.at(-1).resolve(answer(msg('a1'), msg('a2'))); await done }
      return { p, land }
    }
    it(`${when}: a new message stays, once, at the newest end`, async () => {
      const { p, land } = await loading()
      p.live.message(msg('a3'))
      await land()
      assert.equal(p.ids(), 'a1 a2 a3')
    })
    it(`${when}: a new message the answer holds too is there once`, async () => {
      const { p, land } = await loading()
      p.live.message(msg('a2'))
      await land()
      assert.equal(p.ids(), 'a1 a2')
    })
    it(`${when}: an edit stays`, async () => {
      const { p, land } = await loading()
      p.live.edited({ msg_id: 'a1', body: 'edited', edited_at: '2026-12-24T00:01:00Z' })
      await land()
      assert.equal(p.held('a1').body, 'edited')
      assert.equal(p.ids(), 'a1 a2')
    })
    it(`${when}: a delete stays`, async () => {
      const { p, land } = await loading()
      p.live.deleted({ msg_id: 'a1' })
      await land()
      assert.equal(p.ids(), 'a2')
    })
    it(`${when}: a reaction stays`, async () => {
      const { p, land } = await loading()
      p.live.reaction({ msg_id: 'a2', reactions: [{ emoji: '✅', actors: ['HUM-2'] }] })
      await land()
      assert.deepEqual(p.held('a2').reactions, [{ emoji: '✅', actors: ['HUM-2'] }])
    })
  }
  it('a comment deleted and brought back by Undo during the read is there once', async () => {
    const p = open()
    const one = p.show(A)
    p.reads[0].resolve(answer(msg('a1'), msg('a2')))
    await one
    const done = p.c.loadComments(A)
    const row = p.held('a1')
    p.c.onCommentDeleted(row)
    restore(row)
    p.reads[1].resolve(answer(msg('a1'), msg('a2')))
    await done
    assert.equal(p.ids(), 'a1 a2')
  })
  it('a read that fails keeps the comments on screen and the one that came live', async () => {
    const p = open()
    const one = p.show(A)
    p.live.message(msg('a3'))
    p.reads[0].reject(new Error('offline'))
    await one
    assert.equal(p.ids(), 'a3')
  })
  it('a frame from before the read is not played onto the next read', async () => {
    const p = open()
    const one = p.show(A)
    p.live.edited({ msg_id: 'a1', body: 'old edit' })
    p.reads[0].resolve(answer(msg('a1')))
    await one
    const two = p.c.loadComments(A)
    p.reads[1].resolve(answer(msg('a1', A.task_id, 'newer')))
    await two
    assert.equal(p.held('a1').body, 'newer')
  })
  it('the same issue read again keeps its subscription; another issue takes it over', async () => {
    const p = open()
    void p.show(A)
    void p.c.loadComments(A)
    assert.ok(!p.frames.includes(`-${A.task_id}`), p.frames.join(' '))
    void p.show(B)
    assert.deepEqual(p.frames.slice(-2), [`-${A.task_id}`, `+${B.task_id}`])
    void p.show(null)
    assert.equal(p.frames.at(-1), `-${B.task_id}`)
  })
})
