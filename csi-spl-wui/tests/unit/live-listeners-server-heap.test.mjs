// SPL-8854: useLive's listener sets keep nothing on the server.
//
// The sets (listeners, presenceListeners, ...) are module state, so on the
// server they live as long as the server bundle. A store that subscribes
// during a render (roster.ts: live.onPresence(applyFrame)) left its closure
// there, and the closure held that render's pinia, Vue app, router and i18n
// messages: `nuxt generate` kept every prerendered page alive, ~6.5 MB each
// (spec 016, generate-heap-per-page-2026-12-21.md). Here useLive.ts runs for
// real (its store and api stubbed): a listener subscribed on the server must
// be collectable at once; in the browser it is held until its unsubscribe.
//
// Run: node --test tests/unit/live-listeners-server-heap.test.mjs
import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { setFlagsFromString } from 'node:v8'
import { runInNewContext } from 'node:vm'
import { computed, ref } from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

setFlagsFromString('--expose-gc')
const gc = runInNewContext('gc')

const SUBSCRIBERS = ['onMessage', 'onEdited', 'onDeleted', 'onTopic', 'onReaction', 'onIssue', 'onIssueLabel', 'onFlow', 'onReconnected', 'onPresence', 'onChannel']
const stubs = {
  '~/composables/useSpoolApi': { useSpoolApi: () => ({ mock: false, base: '', token: '' }) },
  '~/stores/session': { useSessionStore: () => ({ state: 'unknown' }) },
}
let saved

before(() => {
  saved = { ref: globalThis.ref, computed: globalThis.computed, useRuntimeConfig: globalThis.useRuntimeConfig }
  Object.assign(globalThis, { ref, computed, useRuntimeConfig: () => ({ public: { lobbyTaskId: '', authBase: '' } }) })
})

after(() => {
  Object.assign(globalThis, saved)
})

/** One "render": subscribe a listener holding a page-sized object to every set; WeakRefs to each. */
function render(live) {
  const refs = []
  const offs = []
  for (const name of SUBSCRIBERS) {
    const page = { app: new Array(4096).fill(name) }
    refs.push(new WeakRef(page))
    offs.push(live[name](() => page.app.length))
  }
  return { refs, offs }
}

/** A render whose listeners all unsubscribe again (its unsubscribe calls hold them too). */
function renderAndLeave(live) {
  const { refs, offs } = render(live)
  const gone = offs.map((off) => off())
  assert.deepEqual(gone, offs.map(() => true))
  return { refs }
}

/** gc after the current job (a WeakRef keeps its target alive until the job ends). */
async function collect() {
  await new Promise((r) => setTimeout(r, 0))
  gc()
  gc()
}

describe('useLive listener sets (SPL-8854)', () => {
  it('server: a listener subscribed during a render is not kept', async () => {
    const { useLive } = await importTsStubbed('src/composables/useLive.ts', stubs)
    let held = { refs: [] }
    for (let i = 0; i < 20; i++) held = { refs: [...held.refs, ...render(useLive()).refs] }
    await collect()
    const alive = held.refs.filter((r) => r.deref() !== undefined).length
    assert.equal(alive, 0, `${alive} of ${held.refs.length} server-side listener closures are still reachable`)
  })

  it('browser: a listener is held until its unsubscribe, then released', async () => {
    const { useLive } = await importTsStubbed('src/composables/useLive.ts', stubs, { client: true })
    const kept = render(useLive())
    const dropped = renderAndLeave(useLive())
    await collect()
    /* deref() pins its target for the rest of the job: each WeakRef is read once, after the gc */
    assert.equal(kept.refs.filter((r) => r.deref() !== undefined).length, SUBSCRIBERS.length, 'a subscribed listener was dropped')
    assert.equal(dropped.refs.filter((r) => r.deref() !== undefined).length, 0, 'an unsubscribed listener is still held')
    for (const off of kept.offs) off()
  })
})
