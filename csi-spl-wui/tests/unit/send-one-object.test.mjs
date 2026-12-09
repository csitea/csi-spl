// Refactor round 19 row 03 (SPL-7624): the channel store's send also takes one
// SendArgs object as its first argument, beside the positional form the pages
// and the tests call. This runs the SHIPPED send path (stores/channel-send.ts,
// transpiled, with the real utils; useLive and the notification store faked)
// and its normaliser (sendArgsOf), and compares what an object call and a
// positional call with the same values put on the wire: the mock path's
// request and the live path's hub frame. The store's lazy wrapper
// (channel.ts lazySendSteps) reads the same two forms for its chunk-failed
// row; its read is cut out of the store and run on both forms.
//
// Run: node tests/unit/send-one-object.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const UTILS_URL = pathToFileURL(join(WUI, 'src/utils')).href
const read = (p) => readFileSync(join(WUI, p), 'utf8')
const dataUrl = (code) => 'data:text/javascript;base64,' + Buffer.from(code).toString('base64')
const tsToJs = (src) => ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022, verbatimModuleSyntax: false } }).outputText

/** lazySendSteps' read of send's arguments, cut out of channel.ts by its AST (the store needs pinia and Nuxt): the statements before `let st`. */
function lazyRead() {
  const src = read('src/stores/channel.ts')
  const sf = ts.createSourceFile('channel.ts', src, ts.ScriptTarget.ES2022, true)
  const fn = sf.statements.find((n) => ts.isFunctionDeclaration(n) && n.name?.text === 'lazySendSteps')
  assert.ok(fn, 'channel.ts declares lazySendSteps')
  let body = null
  const find = (n) => { if (!body && ts.isPropertyAssignment(n) && n.name.getText(sf) === 'send' && ts.isArrowFunction(n.initializer)) body = n.initializer.body; ts.forEachChild(n, find) }
  find(fn)
  assert.ok(body, 'lazySendSteps has a send arrow')
  const head = []
  for (const st of body.statements) { if (st.getText(sf).startsWith('let st')) break; head.push(st.getText(sf)) }
  return tsToJs(`export const read = (a) => { ${head.join('\n')}\n return { text, topicId, channelId, isParent } }`)
}

/* the composables and the store channel-send.ts imports, faked */
const PRELUDE = 'const useLive = () => globalThis.__so.live;\n'
  + 'const useNotificationStore = () => ({ markTopicRead() {} });\n'
const js = tsToJs(read('src/stores/channel-send.ts'))
  .replace(/^import .* from '~\/(composables|stores)\/.*$/gm, '')
  .replaceAll("'~/utils/", `'${UTILS_URL}/`)
const { channelSendSteps, sendArgsOf } = await import(dataUrl(PRELUDE + js))
const { read: lazySendRead } = await import(dataUrl(lazyRead()))

const ref = (value) => ({ value })

/** The store's send path on one fake store; `wire` collects each request / frame it sends. */
function sendPath(mock) {
  const wire = []
  const client = { state: 'open', send: async (f) => { wire.push(f); throw Object.assign(new Error('refused'), { token: 'refused' }) } }
  globalThis.__so = { live: { ensure: () => client, identity: ref('HUM-1') } }
  const s = {
    api: { mock, sendMessage: async (req) => { wire.push(req); return { ...req, task_id: req.parent_task_id || 'new' } } },
    active: ref('general'), peer: ref(''), messages: ref([]), mentionPoke: { poke: async () => {} },
  }
  const noop = () => {}
  const deps = {
    follow: noop, holdForNetwork: noop, queue: { drain: async () => {} }, mcHooks: {}, sendNote: ref(''),
    repliesFor: () => [], noteFresh: noop, errToken: String,
  }
  return { send: channelSendSteps(s, deps).send, wire }
}

/** what one send put on the wire, its fresh uuids left out: the msg_id, and a new topic's task_id (live) */
async function sent(mock, call) {
  const { send, wire } = sendPath(mock)
  try { await call(send) } catch (e) { if (e.message !== 'refused') throw e }
  assert.equal(wire.length, 1, 'one request / frame per send')
  const { msg_id: msgId, ...rest } = wire[0]
  assert.ok(msgId, 'the send carries its msg_id')
  if (!mock && !rest.task_id) assert.fail('the live frame carries a task_id')
  return rest
}
const minted = (frame, parentTaskId) => (parentTaskId ? frame : { ...frame, task_id: undefined })

const CASES = {
  'a channel reply': ['a reply', 'task-1', [], 'ops', 0, undefined],
  'a DM answer from /t/<task_id> (the 6th argument)': ['a poll answer', 'task-2', [], undefined, 0, 'CLE-7@box'],
  'a new topic': ['@CLE-3 a new topic'],
}

describe('send takes one SendArgs object as its first argument (r19-03)', () => {
  it('sendArgsOf reads the positional form by name and passes an object through', () => {
    const args = { text: 't', parentTaskId: 'p', files: [], channelId: 'c', isParent: 0, dmPeer: 'd' }
    assert.deepEqual(sendArgsOf(['t', 'p', [], 'c', 0, 'd']), args)
    assert.equal(sendArgsOf([args]), args)
  })

  for (const [name, a] of Object.entries(CASES)) {
    const [text, parentTaskId, files, channelId, isParent, dmPeer] = a
    const obj = { text, parentTaskId, files, channelId, isParent, dmPeer }
    for (const [path, mock] of [['mock request', true], ['live frame', false]]) {
      it(`${name}: the object and the positional call send the same ${path}`, async () => {
        const positional = minted(await sent(mock, (send) => send(...a)), parentTaskId)
        const one = minted(await sent(mock, (send) => send(obj)), parentTaskId)
        assert.deepEqual(one, positional)
        /* control: the wire carries this case's values, so equal is not equally empty */
        assert.equal(positional.channel, channelId || 'general')
        if (dmPeer) assert.equal(mock ? positional.peer : `${positional.to}@${positional.to_box}`, dmPeer)
        assert.equal(mock ? positional.text : positional.body, mock || dmPeer ? text : text.replace(/^@\S+\s+/, ''))
      })
    }
  }

  it('the lazy wrapper reads the text, topic, channel and parent bit of both forms alike', () => {
    for (const a of Object.values(CASES)) {
      const [text, parentTaskId, files, channelId, isParent, dmPeer] = a
      const want = { text, topicId: parentTaskId, channelId, isParent }
      assert.deepEqual(lazySendRead(a), want)
      assert.deepEqual(lazySendRead([{ text, parentTaskId, files, channelId, isParent, dmPeer }]), want)
    }
  })

  it('send normalises once, through sendArgsOf, which stays off the initial JS (channel-send.ts only)', () => {
    assert.match(read('src/stores/channel-send.ts'), /return sendOne\(sendArgsOf\(\[arg, parentTaskId, files, channelId, isParent, dmPeer\]\)\)/)
    assert.doesNotMatch(read('src/stores/channel.ts'), /sendArgsOf\(/)
  })

  it('PollForm.vue passes send one object', () => {
    assert.match(read('src/components/PollForm.vue'), /channel\.send\(\{\s*text, parentTaskId: String\(m\.task_id\)/)
  })
})
