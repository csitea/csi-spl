// Spec 185 row F3 (SPL-7610): Forward…'s picker rows and its widening confirm.
// Run: node --test tests/unit/forward-picker.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { importTs } from './lib/load-ts.mjs'
import { mockForward } from '../../src/utils/spool-client-mock.mjs'
import { createLiveClient } from '../../src/utils/live-ws.mjs'

const { forwardErrorKey, forwardPeerOf, forwardRows, forwardSend, forwardSourcePlace, forwardWidensAudience } = await importTs('src/utils/forward-picker.ts')

const ME = 'HUM-10@box-wui'
const CHANNELS = [{ channel_id: 'ops' }, { channel_id: 'public' }, { channel_id: 'lobby' }, { channel_id: 'issues' }, { channel_id: 'secret' }]
const CHANNEL_TOPICS = [
  { task_id: 't-ops-1', channel: 'ops', subject: 'Deploy plan', last_ts: '2026-12-01T10:00:00Z' },
  { task_id: 't-ops-2', channel: 'ops', subject: 'Old thread', last_ts: '2026-11-01T10:00:00Z' },
  { task_id: 't-pub-1', channel: 'public', subject: 'Hello all', last_ts: '2026-12-03T10:00:00Z' },
  { task_id: 't-lobby', channel: 'lobby', subject: 'Lobby talk', last_ts: '2026-12-04T10:00:00Z' },
  { task_id: 't-issue', channel: 'issues', subject: 'An issue', last_ts: '2026-12-04T11:00:00Z' },
  { task_id: 't-gone', channel: 'nowhere', subject: 'Not mine', last_ts: '2026-12-05T10:00:00Z' },
]
const DM_TOPICS = [
  { task_id: 'd-ann', subject: 'Lunch?', participants: [ME, 'HUM-20@box-wui'], last_ts: '2026-12-02T10:00:00Z' },
  { task_id: 'd-agent', subject: 'Run the tests', participants: ['c-001@sat', ME], last_ts: '2026-12-06T10:00:00Z' },
]
const rows = (over = {}) => forwardRows({ channels: CHANNELS, channelTopics: CHANNEL_TOPICS, dmTopics: DM_TOPICS, self: ME, sourceTask: 't-ops-2', ...over })

describe('forwardRows (spec 185 7.1.5)', () => {
  it('lists channel topics and DM topics in one list, newest first, with #channel and the peer as hint', () => {
    const got = rows({ nameOf: (p) => (p.startsWith('HUM-20') ? 'Ann' : p) })
    assert.deepEqual(got.map((r) => r.id), ['d-agent', 't-pub-1', 'd-ann', 't-ops-1'])
    assert.deepEqual(got.map((r) => r.kind), ['dm', 'topic', 'dm', 'topic'])
    assert.deepEqual(got.map((r) => r.hint), ['c-001@sat', '#public', 'Ann', '#ops'])
    assert.equal(got.find((r) => r.id === 'd-ann').peer, 'HUM-20@box-wui')
    assert.equal(got.find((r) => r.id === 't-ops-1').channel, 'ops')
  })
  it('leaves out the source topic, the lobby, issues and channels the viewer may not post in', () => {
    const ids = rows().map((r) => r.id)
    assert.equal(ids.includes('t-ops-2'), false, 'the source topic is never offered')
    for (const id of ['t-lobby', 't-issue', 't-gone']) assert.equal(ids.includes(id), false, id)
    assert.equal(rows({ sourceTask: 'd-ann' }).some((r) => r.id === 'd-ann'), false, 'a DM source topic too')
    assert.equal(rows({ sourceTask: '' }).some((r) => r.id === 't-ops-2'), true, 'CONTROL: another card of the same channel is offered')
  })
  it('shows no markdown in a channel or a DM topic row (SPL-9574)', () => {
    const subject = '**Deploy plan** of ' + 'x'.repeat(120)
    const md = { last_ts: '2026-12-01T10:00:00Z', subject }
    const got = rows({ channelTopics: [{ ...md, task_id: 'c', channel: 'ops' }], dmTopics: [{ ...md, task_id: 'd', participants: [ME, 'HUM-20@box-wui'] }] })
    assert.deepEqual(got.map((r) => r.label), Array(2).fill('Deploy plan of ' + 'x'.repeat(85) + '...'))
  })
  it('filters by title or hint', () => {
    assert.deepEqual(rows({ query: 'deploy' }).map((r) => r.id), ['t-ops-1'])
    assert.deepEqual(rows({ query: '#pub' }).map((r) => r.id), ['t-pub-1'])
    assert.deepEqual(rows({ query: 'ann', nameOf: (p) => (p.startsWith('HUM-20') ? 'Ann' : p) }).map((r) => r.id), ['d-ann'])
    assert.deepEqual(rows({ query: 'zzz' }), [])
  })
  it('lists a topic once, even when held and read', () => {
    const twice = rows({ channelTopics: [...CHANNEL_TOPICS, CHANNEL_TOPICS[0]], dmTopics: [...DM_TOPICS, DM_TOPICS[0]] })
    assert.equal(new Set(twice.map((r) => r.id)).size, twice.length)
  })
})

describe('forwardWidensAudience (spec 185 4 step 3, plan N4)', () => {
  const ch = (channel) => ({ channel, peer: '' })
  const dm = (peer) => ({ channel: '', peer })
  it('a DM source widens to a channel or another DM, not to a DM with the same peer', () => {
    assert.equal(forwardWidensAudience(dm('HUM-20@box-wui'), ch('ops')), true)
    assert.equal(forwardWidensAudience(dm('HUM-20@box-wui'), ch('public')), true, 'DM -> public widens')
    assert.equal(forwardWidensAudience(dm('HUM-20@box-wui'), dm('HUM-30@box-wui')), true)
    assert.equal(forwardWidensAudience(dm('HUM-20@box-wui'), dm('HUM-20')), false, 'same peer, any box label')
    assert.equal(forwardWidensAudience(dm(''), dm('HUM-20')), true, 'an unknown peer asks')
  })
  it('a members-only channel source widens to any other place, not to its own channel', () => {
    assert.equal(forwardWidensAudience(ch('secret'), ch('ops')), true)
    assert.equal(forwardWidensAudience(ch('secret'), ch('public')), true)
    assert.equal(forwardWidensAudience(ch('secret'), dm('HUM-20')), true)
    assert.equal(forwardWidensAudience(ch('secret'), ch('secret')), false)
  })
  it('a public channel source never widens', () => {
    for (const src of ['public', 'lobby', 'alerts', 'feedback', 'issues', '#public']) {
      for (const tgt of [ch('secret'), ch('ops'), dm('HUM-20')]) assert.equal(forwardWidensAudience(ch(src), tgt), false, `${src} -> ${JSON.stringify(tgt)}`)
    }
  })
})

describe('forwardSourcePlace / forwardPeerOf', () => {
  it('reads a channel card by its channel and a DM card by its other end', () => {
    assert.deepEqual(forwardSourcePlace({ channel: 'ops', from: 'HUM-10' }, ME), { channel: 'ops', peer: '' })
    assert.deepEqual(forwardSourcePlace({ from: 'HUM-10', from_box: 'box-wui', to: 'HUM-20', to_box: 'box-wui' }, ME), { channel: '', peer: 'HUM-20@box-wui' })
    assert.deepEqual(forwardSourcePlace({ from: 'c-001', from_box: 'sat', to: 'HUM-10' }, ME), { channel: '', peer: 'c-001@sat' })
    assert.equal(forwardPeerOf(['ALL-0', '@channel', ME], ME), '')
  })
})

describe('forwardErrorKey', () => {
  it('maps the hub refusals of 7.1.1', () => {
    assert.equal(forwardErrorKey({ token: 'forward_not_found' }), 'feed.forward.error_not_found')
    assert.equal(forwardErrorKey({ token: 'forward_no_topic' }), 'feed.forward.error_no_topic')
    assert.equal(forwardErrorKey({ token: 'bad_json' }), 'feed.forward.error')
    assert.equal(forwardErrorKey(null), 'feed.forward.error')
  })
})

describe('mockForward (spec 185 7.1.1 - 7.1.3, the mock hub)', () => {
  const SRC = '11111111-1111-4111-8111-111111111111'
  const state = () => ({
    me: { id: 'HUM-10', box: 'box-wui' },
    messages: [
      { msg_id: SRC, task_id: 'src-task', channel: 'secret', from: 'HUM-20', body: 'the words', files: [{ file_id: 'f1' }] },
      { msg_id: 'm-target', task_id: 'tgt-task', channel: 'ops', from: 'HUM-30', body: 'target topic' },
    ],
  })
  let n = 0
  const uuid = () => `00000000-0000-4000-8000-${String(++n).padStart(12, '0')}`
  it('copies body and files from the source, from the forwarder, into the target topic; keeps the root off the row', () => {
    const s = state()
    const row = mockForward(s, { forward_of: SRC, task_id: 'tgt-task', channel: 'ops' }, uuid)
    assert.equal(row.body, 'the words')
    assert.deepEqual(row.files, [{ file_id: 'f1' }])
    assert.equal(row.from, 'HUM-10')
    assert.equal(row.task_id, 'tgt-task')
    assert.equal(row.is_parent, 0)
    assert.equal('fwd_of' in row, false, 'Q1: nothing on the row says it is a forward')
    assert.equal(s.forwards[row.msg_id], SRC)
    const again = mockForward(s, { forward_of: row.msg_id, task_id: 'src-task' }, uuid)
    assert.equal(s.forwards[again.msg_id], SRC, '7.1.2: a forward of a forward stores the root')
  })
  it('refuses as the hub does', () => {
    const code = (p) => { try { mockForward(state(), p, uuid); return 'ok' } catch (e) { return `${e.status} ${e.token}` } }
    assert.equal(code({ forward_of: 'not-a-uuid', task_id: 'tgt-task' }), '400 bad_json')
    assert.equal(code({ forward_of: SRC, task_id: 'tgt-task', body: 'x' }), '400 bad_json')
    assert.equal(code({ forward_of: SRC, task_id: 'tgt-task', to: 'c-001' }), '400 bad_json')
    assert.equal(code({ forward_of: SRC, task_id: 'tgt-task', mc_id: SRC }), '400 bad_json')
    assert.equal(code({ forward_of: SRC, task_id: 'tgt-task', is_parent: 1 }), '400 bad_json')
    assert.equal(code({ forward_of: '22222222-2222-4222-8222-222222222222', task_id: 'tgt-task' }), '404 forward_not_found')
    assert.equal(code({ forward_of: SRC, task_id: 'no-such-task' }), '404 forward_no_topic')
    assert.equal(code({ forward_of: SRC, task_id: 'tgt-task' }), 'ok', 'CONTROL')
  })
})

/* A WebSocket that keeps every frame the client writes, as JSON. */
function fakeSocket() {
  const sockets = []
  class FakeWS {
    constructor(url) { this.url = url; this.sent = []; sockets.push(this) }
    send(s) { this.sent.push(JSON.parse(s)) }
    close() { this.onclose && this.onclose() }
    open() { this.onopen && this.onopen() }
    recv(obj) { this.onmessage && this.onmessage({ data: JSON.stringify(obj) }) }
  }
  return { FakeWS, sockets }
}

describe('forwardSend: the live path (W1, W2)', () => {
  const SRC = '11111111-1111-4111-8111-111111111111'
  const noApi = { sendMessage: () => { throw new Error('a live forward must not use api.sendMessage') } }

  it('a live forward goes over the WUI socket as the 7.1.1 frame: forward_of, is_parent 0, channel; no body, files, kind, to, to_box, mc_id', async () => {
    const { FakeWS, sockets } = fakeSocket()
    const sock = createLiveClient({ url: 'ws://x', WebSocketImpl: FakeWS })
    sock.connect(); sockets[0].open(); sockets[0].recv({ type: 'welcome' })
    const p = forwardSend(sock, noApi, { task_id: 't-ops-1', forward_of: SRC, is_parent: 0, channel: 'ops', msg_id: 'm-fwd-1' })
    const sent = sockets[0].sent.filter((f) => f.type === 'send')
    assert.equal(sent.length, 1)
    assert.deepEqual(sent[0], { type: 'send', msg_id: 'm-fwd-1', task_id: 't-ops-1', forward_of: SRC, is_parent: 0, channel: 'ops' })
    sockets[0].recv({ type: 'ack', msg_id: 'm-fwd-1', task_id: 't-ops-1' })
    assert.equal((await p).msg_id, 'm-fwd-1')
  })

  it('a live forward into a DM topic has no channel, and the socket mints the msg_id', async () => {
    const { FakeWS, sockets } = fakeSocket()
    const sock = createLiveClient({ url: 'ws://x', WebSocketImpl: FakeWS })
    sock.connect(); sockets[0].open(); sockets[0].recv({ type: 'welcome' })
    const p = forwardSend(sock, noApi, { task_id: 't-dm-1', forward_of: SRC, is_parent: 0 })
    const [frame] = sockets[0].sent.filter((f) => f.type === 'send')
    assert.deepEqual(Object.keys(frame).sort(), ['forward_of', 'is_parent', 'msg_id', 'task_id', 'type'])
    assert.ok(frame.msg_id)
    sockets[0].recv({ type: 'ack', msg_id: frame.msg_id })
    await p
  })

  it('a live forward is never a plain note: even with body, files and to passed, the frame drops them', async () => {
    const { FakeWS, sockets } = fakeSocket()
    const sock = createLiveClient({ url: 'ws://x', WebSocketImpl: FakeWS })
    sock.connect(); sockets[0].open(); sockets[0].recv({ type: 'welcome' })
    const p = sock.send({ task_id: 'T', forward_of: SRC, body: 'x', files: [{ file_id: 'f' }], to: 'HUM-2', to_box: 'b', mc_id: 'mc', kind: 'note', msg_id: 'm2' })
    const [frame] = sockets[0].sent.filter((f) => f.type === 'send')
    assert.deepEqual(frame, { type: 'send', msg_id: 'm2', task_id: 'T', forward_of: SRC, is_parent: 0 })
    sockets[0].recv({ type: 'ack', msg_id: 'm2' })
    await p
  })

  it('without a socket (the mock client) the forward is the api send, with an empty text', async () => {
    const calls = []
    const api = { sendMessage: async (o) => { calls.push(o); return { msg_id: 'x' } } }
    await forwardSend(null, api, { task_id: 't1', forward_of: SRC, is_parent: 0, channel: 'ops' })
    assert.deepEqual(calls, [{ text: '', task_id: 't1', forward_of: SRC, is_parent: 0, channel: 'ops' }])
  })
})

describe('ForwardPickerDialog.vue sends through the live socket (W1)', () => {
  const src = readFileSync(new URL('../../src/components/ForwardPickerDialog.vue', import.meta.url), 'utf8')
  it('the dialog forwards with forwardSend(live.ensure(), api, ...), never api.sendMessage directly', () => {
    assert.match(src, /forwardSend\(live\.ensure\(\), api, \{/)
    assert.doesNotMatch(src, /api\.sendMessage\(/)
  })
})
