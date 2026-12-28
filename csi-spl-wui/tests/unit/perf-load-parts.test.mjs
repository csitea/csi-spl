// spec 066 section 13 (SPL-9762): the opening time in parts, read from the
// browser's own timings. Each rule has its control: the same load minus the
// one thing reads differently.
import { afterEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { perfLoadFields, perfLoadParts, perfVisit, perfWasHidden } from '../../src/utils/perf-load-parts.mjs'
import { perfMark, perfRumReset, perfSample, startPerfRum } from '../../src/utils/perf-rum.mjs'

const APP = 'https://t1.example.com'
const API = 'https://api.example.com'
const file = (startTime, responseEnd, transferSize = 1000, encodedBodySize = 1000) =>
  ({ name: `${APP}/_nuxt/a${startTime}.js`, startTime, responseEnd, transferSize, encodedBodySize })
const hub = (path, startTime, responseEnd) => ({ name: API + path, startTime, responseEnd, transferSize: 0, encodedBodySize: 0 })
const timings = ({ first = 100, resources = [], seen = [{ name: 'visible', startTime: 0 }] } = {}) => ({
  getEntriesByType: (t) => ({ navigation: [{ responseStart: first }], resource: resources, 'visibility-state': seen }[t] || []),
})
const sum = (p) => Object.values(p).reduce((a, b) => a + b, 0)

/* first byte 100; the session probe 110..400; files 120..300; first read 500..800; its answer painted at 900 */
const LOAD = [hub('/api/v1/auth/session', 110, 400), file(120, 300), file(150, 280), hub('/v1/view/channels', 500, 700), hub('/v1/view/me', 520, 800)]

describe('perfLoadParts: every instant is in one part', () => {
  it('splits a plain load, and the parts add up to the whole', () => {
    const p = perfLoadParts(900, timings({ resources: LOAD }))
    /* wait = probe alone 110..120 and 300..400, then the reads 500..800 */
    assert.deepEqual(p, { net: 100, files: 180, start: 110, wait: 410, show: 100 })
    assert.equal(sum(p), 900)
  })
  it('a request still open at the paint was not waited for', () => {
    const p = perfLoadParts(900, timings({ resources: [...LOAD, hub('/v1/view/roster', 810, 2000), file(820, 1500)] }))
    assert.equal(p.show, 100)
    /* CONTROL: answered before the paint, it was */
    assert.equal(perfLoadParts(900, timings({ resources: [...LOAD, hub('/v1/view/roster', 810, 890)] })).show, 20)
  })
  it('a chunk the view asks for after the first read is download, not painting', () => {
    const p = perfLoadParts(900, timings({ resources: [...LOAD, file(800, 860)] }))
    assert.deepEqual([p.files, p.show, sum(p)], [240, 40, 900])
  })
  it('rows painted before any read is sent (kept on the device): no wait but the probe, all start', () => {
    const p = perfLoadParts(450, timings({ resources: LOAD }))
    assert.deepEqual(p, { net: 100, files: 180, start: 60, wait: 110, show: 0 })
  })
  it('avatars and other hosts are in no part of their own', () => {
    const p = perfLoadParts(900, timings({ resources: [...LOAD, { name: 'https://pics.example.org/v1x/a.png', startTime: 100, responseEnd: 890 }] }))
    assert.equal(p.wait, 410)
  })
  it('no parts when the records do not cover the load', () => {
    assert.equal(perfLoadParts(900, timings({ first: 0, resources: LOAD })), null)
    assert.equal(perfLoadParts(50, timings({ resources: LOAD })), null)
    const full = Array.from({ length: 250 }, (_, i) => file(100 + i, 200 + i))
    assert.equal(perfLoadParts(900, timings({ resources: full })), null)
    /* CONTROL: a full buffer that reaches past the paint covers it */
    assert.ok(perfLoadParts(900, timings({ resources: [...full, file(880, 950)] })))
  })
})

describe('perfVisit: first or repeat, by the file bytes that came over the network', () => {
  it('downloaded = first, kept = repeat, a few new files on a repeat visit = repeat', () => {
    assert.equal(perfVisit(900, timings({ resources: LOAD })), 'first')
    const kept = [file(120, 125, 0), file(121, 126, 0), file(122, 127, 0)]
    assert.equal(perfVisit(900, timings({ resources: kept })), 'repeat')
    assert.equal(perfVisit(900, timings({ resources: [...kept, file(130, 300)] })), 'repeat')
  })
  it('no file sizes: not known', () => assert.equal(perfVisit(900, timings({ resources: [hub('/v1/x', 1, 2)] })), undefined))
})

describe('a tab hidden before the paint is no sample', () => {
  it('hidden at any time before the paint, also when it is visible again', () => {
    const seen = [{ name: 'visible', startTime: 0 }, { name: 'hidden', startTime: 300 }, { name: 'visible', startTime: 700 }]
    assert.equal(perfWasHidden(900, timings({ seen })), true)
    assert.equal(perfLoadFields('load_messages', 900, { cache: 'cold' }, timings({ seen, resources: LOAD })), null)
  })
  it('CONTROL: hidden only after the paint counts', () => {
    const seen = [{ name: 'visible', startTime: 0 }, { name: 'hidden', startTime: 950 }]
    const f = perfLoadFields('load_messages', 900, { cache: 'cold' }, timings({ seen, resources: LOAD }))
    assert.equal(f.cache, 'cold')
    assert.equal(f.visit, 'first')
    assert.equal(f.parts.net, 100)
    assert.equal(perfLoadFields('load_rail', 900, {}, timings({ seen, resources: LOAD })).parts, null)
  })
  it('a browser without the history: the state now', () => {
    assert.equal(perfWasHidden(900, timings({ seen: [] }), { visibilityState: 'hidden' }), true)
    assert.equal(perfWasHidden(900, timings({ seen: [] }), { visibilityState: 'visible' }), false)
  })
})

describe('the wire', () => {
  const ctx = { sessionId: 'x', device: 'phone', net: '', build: '' }
  it('the parts go out as whole ms, within 3 ms of the value', () => {
    const parts = { net: 100.4, files: 180.4, start: 110.4, wait: 410.4, show: 100.4 }
    const s = perfSample('load_messages', sum(parts), { visit: 'repeat', parts }, ctx)
    assert.equal(s.visit, 'repeat')
    const total = s.net_ms + s.files_ms + s.start_ms + s.wait_ms + s.show_ms
    assert.ok(Number.isInteger(total) && Math.abs(total - s.value_ms) <= 3, `${total} against ${s.value_ms}`)
    assert.equal('auto' in s, false)
  })
  it('an automated browser is marked; a visit or part out of its set drops the sample', () => {
    assert.equal(perfSample('inp', 5, {}, { ...ctx, auto: true }).auto, true)
    assert.equal(perfSample('load_messages', 5, { visit: 'again' }, ctx), null)
    assert.equal(perfSample('load_messages', 5, { parts: { net: -1 } }, ctx), null)
  })
})

describe('startPerfRum reads the parts for a page load only', () => {
  const real = Object.getOwnPropertyDescriptor(globalThis, 'performance')
  afterEach(() => { perfRumReset(); Object.defineProperty(globalThis, 'performance', real) })
  const start = (entries) => {
    Object.defineProperty(globalThis, 'performance', { configurable: true, value: { now: () => 900, ...entries } })
    const win = { addEventListener() {}, document: null, navigator: {} }
    return startPerfRum({ url: `${API}/v1/perf/samples`, win })
  }
  it('a load in a hidden tab is dropped, any other timing of it is kept', () => {
    const c = start(timings({ seen: [{ name: 'hidden', startTime: 0 }], resources: LOAD }))
    assert.equal(perfMark('load_messages', 900), false)
    assert.equal(perfMark('load_rail', 900), false)
    assert.equal(perfMark('send_ack', 90), true)
    assert.equal(c.state().kept, 1)
  })
  it('CONTROL: a visible one is kept', () => {
    start(timings({ resources: LOAD }))
    assert.equal(perfMark('load_messages', 900, { cache: 'cold' }), true)
  })
})
