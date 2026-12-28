// 080 T006 (FR-009, mobile §3.3): a send the network failed waits and goes
// again with the SAME msg_id on reconnect; TopBar's Retry reuses the msg_id.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createSendQueue, isNetworkFailure, isOffline, offlineError, retryWith, secondTry, takeMsgId } from '../../src/utils/offline-queue.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = (rel) => readFileSync(join(WUI, rel), 'utf8')
const closed = () => Object.assign(new Error('socket closed'), { token: 'closed' })
const timeout = () => Object.assign(new Error('send timed out'), { token: 'timeout' })

describe('isOffline / isNetworkFailure', () => {
  it('reads navigator.onLine, and no navigator is online', () => {
    assert.equal(isOffline({ onLine: false }), true)
    assert.equal(isOffline({ onLine: true }), false)
    assert.equal(isOffline(null), false)
  })

  it('closed or timeout while offline or with the socket down is the network', () => {
    assert.equal(isNetworkFailure(closed(), { offline: true }), true)
    assert.equal(isNetworkFailure(timeout(), { offline: true }), true)
    assert.equal(isNetworkFailure(timeout(), { socket: 'reconnecting' }), true)
    assert.equal(isNetworkFailure(offlineError(), { offline: true }), true)
  })

  it('a timeout on an open socket while online is a slow hub: reported, not held', () => {
    assert.equal(isNetworkFailure(timeout(), { offline: false, socket: 'open' }), false)
  })

  it('a hub refusal is never the network', () => {
    const refused = Object.assign(new Error('403'), { token: 'tenant_mismatch' })
    assert.equal(isNetworkFailure(refused, { offline: true, socket: 'closed' }), false)
    assert.equal(isNetworkFailure(new Error('x'), { offline: true }), false)
  })
})

describe('createSendQueue: held sends go again on drain', () => {
  it('AC8: a held send is resent once on drain and then leaves', async () => {
    const sent = []
    const q = createSendQueue({ stillOffline: () => true })
    q.hold('m1', async () => { sent.push('m1') })
    assert.equal(q.size, 1)
    await q.drain()
    assert.deepEqual(sent, ['m1'])
    assert.equal(q.has('m1'), false)
    await q.drain()
    assert.deepEqual(sent, ['m1'], 'a landed send is not sent again')
  })

  it('still offline: the send stays held, in order, for the next drain', async () => {
    let online = false
    const sent = []
    const q = createSendQueue({ stillOffline: (e) => e.token === 'closed' })
    for (const id of ['a', 'b']) {
      q.hold(id, async () => {
        if (!online) throw closed()
        sent.push(id)
      })
    }
    await q.drain()
    assert.equal(q.size, 2)
    online = true
    await q.drain()
    assert.deepEqual(sent, ['a', 'b'])
    assert.equal(q.size, 0)
  })

  it('a hub refusal on drain leaves the queue and is reported, never dropped silently', async () => {
    const failed = []
    const q = createSendQueue({ stillOffline: () => false, onFail: (id, e) => failed.push([id, e.message]) })
    q.hold('m1', async () => { throw new Error('403 refused') })
    await q.drain()
    assert.equal(q.size, 0)
    assert.deepEqual(failed, [['m1', '403 refused']])
  })

  it('two drains at once (online + reconnect) send each held frame once', async () => {
    let calls = 0
    const q = createSendQueue()
    q.hold('m1', async () => { calls++; await new Promise((r) => setTimeout(r, 5)) })
    await Promise.all([q.drain(), q.drain()])
    assert.equal(calls, 1)
  })

  /* SPL-7333 W1 (c-373 delta R7 on d75143cd4): a held resend whose send
     answered `waiting` has held the SAME msg_id again (channel-send
     waitForNetwork) and resolved. That new hold stays for the next drain. */
  it('a resend that held its msg_id again keeps the new hold, and it goes once on the next drain', async () => {
    const sent = []
    const q = createSendQueue({ stillOffline: () => true })
    q.hold('m1', async () => {
      q.hold('m1', async () => { sent.push('m1') })
      return { waiting: true }
    })
    await q.drain()
    assert.equal(q.has('m1'), true, 'the re-hold is not deleted')
    assert.deepEqual(sent, [])
    await q.drain()
    assert.deepEqual(sent, ['m1'])
    assert.equal(q.size, 0)
  })

  it('the lazy resend throws offline on `waiting`: held while offline, reported once with Retry when not', async () => {
    for (const offline of [true, false]) {
      const failed = []
      const q = createSendQueue({ stillOffline: () => offline, onFail: (id) => failed.push(id) })
      q.hold('m1', async () => {
        q.hold('m1', async () => {})
        throw offlineError()
      })
      await q.drain()
      assert.equal(q.has('m1'), offline)
      assert.deepEqual(failed, offline ? [] : ['m1'])
    }
  })
})

/* SPL-9724: the send path's chunk could not load because the network was gone */
describe('secondTry: one more try, once the connection is back', () => {
  const drop = () => new TypeError('Failed to fetch dynamically imported module')
  const isNetwork = (e) => e instanceof TypeError
  const o = (ask) => ({ ask, waitMs: 1 })

  it('the load is repeated once, after the site answered', async () => {
    let asks = 0
    let loads = 0
    const ask = async () => { if (++asks < 3) throw drop() }
    assert.equal(await secondTry(async () => { loads++; return 'steps' }, isNetwork, o(ask)), 'steps')
    assert.deepEqual([asks, loads], [3, 1])
  })

  it('a second network failure is reported once, with a code, and not tried again', async () => {
    let loads = 0
    const failed = []
    const q = createSendQueue({ stillOffline: () => true, onFail: (id, e) => failed.push([id, e.token]) })
    q.hold('m1', () => secondTry(async () => { loads++; throw drop() }, isNetwork, o(async () => {})))
    await q.drain()
    await q.drain()
    assert.equal(loads, 1)
    assert.deepEqual(failed, [['m1', 'closed']])
  })

  it('no connection: no load, one error; the send behind it stays held', async () => {
    const failed = []
    const load = async () => assert.fail('loaded with no connection')
    const q = createSendQueue({ stillOffline: () => true, onFail: (id, e) => failed.push([id, e.token]) })
    for (const id of ['m1', 'm2']) q.hold(id, () => secondTry(load, isNetwork, { ...o(async () => { throw drop() }), tries: 2 }))
    await q.drain()
    assert.deepEqual(failed, [['m1', 'closed']])
    assert.deepEqual([q.has('m1'), q.has('m2')], [false, true])
  })

  it('an error that is not the network is thrown as it is, not repeated', async () => {
    let loads = 0
    const bug = new RangeError('bug')
    await assert.rejects(secondTry(async () => { loads++; throw bug }, isNetwork, o(async () => {})), (e) => e === bug && !e.token)
    assert.equal(loads, 1)
  })

  it('a send held while a drain runs is sent by that drain', async () => {
    const sent = []
    const q = createSendQueue()
    q.hold('m1', async () => { q.hold('m2', async () => { sent.push('m2') }); sent.push('m1') })
    await q.drain()
    assert.deepEqual(sent, ['m1', 'm2'])
  })

  it('channel.send: only a failed chunk load is held, its Retry keeps the msg_id', () => {
    const s = src('src/stores/channel.ts')
    assert.match(s, /try \{ st = await load\(true\) \} catch \(e\) \{\s*if \(!isChunkLoadError\(e\)\) throw e\s*const msgId = heldMsgId\(text\)/)
    assert.match(s, /await secondTry\(load, isChunkLoadError\)/)
  })
})

describe('retryWith / takeMsgId: Retry reuses the msg_id', () => {
  it('the retried text takes the armed msg_id, once', () => {
    retryWith('m1', 'hello')
    assert.equal(takeMsgId('hello', 'fresh'), 'm1')
    assert.equal(takeMsgId('hello', 'fresh2'), 'fresh2')
  })

  it('a different text never inherits it', () => {
    retryWith('m1', 'hello')
    assert.equal(takeMsgId('other', 'fresh'), 'fresh')
  })

  it('disarmed: a fresh id', () => {
    retryWith('m1', 'hello')
    retryWith('')
    assert.equal(takeMsgId('hello', 'fresh'), 'fresh')
  })
})

describe('wiring (source)', () => {
  const channel = (src('src/stores/channel.ts') + src('src/stores/channel-send.ts'))
  const topBar = src('src/components/TopBar.vue')
  const live = src('src/stores/live.ts')

  it('channel.sendLive holds a network-failed send instead of rolling it back', () => {
    assert.match(channel, /isNetworkFailure\(e, \{ offline: isOffline\(\), socket: client\.state \}\)\) return waitForNetwork\(sent, client\)/)
    assert.match(channel, /frame\.msg_id = takeMsgId\(text, newId\(\)\)/)
  })

  it('reconnect and `online` drain the queue', () => {
    assert.match(channel, /addEventListener\('online', \(\) => \{ void queue\.drain\(\) \}\)/)
    assert.match(channel, /onReconnected\(\(\) => \{ void queue\.drain\(\) \}\)/)
  })

  it('TopBar Retry arms the failed msg_id, and both stores put it on the error', () => {
    assert.match(topBar, /retryWith\(failed\.msgId \|\| '', failed\.text\)/)
    assert.match(channel, /Object\.assign\(e, \{ msgId: frame\.msg_id \}\)/)
    assert.match(live, /msgId = takeMsgId\(body, crypto\.randomUUID\(\)\)/)
    assert.match(live, /Object\.assign\(e, \{ msgId \}\)/)
  })
})
