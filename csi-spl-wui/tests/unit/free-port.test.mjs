// SPL-9043: freePort answers only a port free on 127.0.0.1 AND [::1]. Chrome
// opens `localhost` on [::1] first, so a port held there shows another
// process's page. `candidate` names the port to try, so no case needs luck.
import { it } from 'node:test'
import assert from 'node:assert/strict'
import { freePort, listen } from '../../src/node/test/free-port.mjs'

const close = (s) => new Promise((r) => s.close(r))
const noIpv6 = await listen(0, '::1').then(close, (e) => e.code)

for (const host of ['127.0.0.1', '::1']) {
  it(`a port held on ${host} is passed over, and alone it ends in an error`, { skip: host === '::1' && noIpv6 }, async (t) => {
    const holder = await listen(0, host)
    t.after(() => close(holder))
    const held = holder.address().port
    const ports = [held, 0]
    assert.notEqual(await freePort({ candidate: () => ports.shift() }), held)
    assert.equal(ports.length, 0, 'the held port was tried first')
    await assert.rejects(freePort({ candidate: () => held, tries: 3 }), /no port free on both 127\.0\.0\.1 and \[::1\] after 3 tries/)
  })
}

it('two calls in a row: each port can be bound on both addresses at once', async () => {
  for (const port of [await freePort(), await freePort()]) {
    for (const host of noIpv6 ? ['127.0.0.1'] : ['127.0.0.1', '::1']) await close(await listen(port, host))
  }
})

for (const code of ['EADDRNOTAVAIL', 'EAFNOSUPPORT', 'EACCES']) {
  it(`${code} on [::1]: ${code === 'EACCES' ? 'an error, not a free port' : '127.0.0.1 alone decides'}`, async () => {
    const open = []
    const probe = async (port, host) => {
      if (host === '::1') throw Object.assign(new Error(code), { code })
      open.push(await listen(port, host))
      return open[0]
    }
    const answer = freePort({ probe })
    if (code === 'EACCES') await assert.rejects(answer, { code })
    else assert.ok(await answer > 0)
    assert.deepEqual(open.map((s) => s.listening), [false], 'the 127.0.0.1 probe is closed')
  })
}
