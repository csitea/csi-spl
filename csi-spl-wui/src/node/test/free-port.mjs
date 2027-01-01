// free-port.mjs: the one way the WUI's tests ask for a free port (SPL-9043).
// Free means free on 127.0.0.1 AND [::1]: a server here listens on 127.0.0.1,
// but Chrome opens `localhost` on [::1] first, so a port another process holds
// there shows that process's page. Same rule as cdp-port.sh (SPL-8931).
import { createServer } from 'node:net'

const NO_IPV6 = ['EADDRNOTAVAIL', 'EAFNOSUPPORT']

/** A server listening on host:port (0: the system picks), or the bind error. */
export function listen(port, host) {
  return new Promise((resolve, reject) => {
    const s = createServer().once('error', reject).listen(port, host, () => resolve(s))
  })
}

/** A port free on both loopbacks; without IPv6, 127.0.0.1 alone decides. `candidate` and `probe` are for its test. */
export async function freePort({ tries = 20, candidate = () => 0, probe = listen } = {}) {
  for (let i = 0; i < tries; i++) {
    const held = []
    try {
      held.push(await probe(candidate(), '127.0.0.1'))
      const { port } = held[0].address()
      try {
        held.push(await probe(port, '::1'))
      } catch (e) {
        if (!NO_IPV6.includes(e.code)) throw e
      }
      return port
    } catch (e) {
      if (e.code !== 'EADDRINUSE') throw e
    } finally {
      await Promise.all(held.map((s) => new Promise((r) => s.close(r))))
    }
  }
  throw new Error(`no port free on both 127.0.0.1 and [::1] after ${tries} tries`)
}
