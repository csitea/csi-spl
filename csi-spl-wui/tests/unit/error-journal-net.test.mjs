// SPL-5745 (spec 162 F5): a transport drop says why. prd human_events
// (SPL-5733) held `GET /v1/view/channels` n=13, `/topics` n=12,
// `/topics/<id>` n=6 and `/flow` n=3 as `TypeError Failed to fetch` with no
// code, so a phone that was offline or a tab the browser had just woken read
// as a broken screen. The record now carries navigator.onLine,
// document.visibilityState, the ms since the last wake / online, and a code.
//
// Namespace import on purpose: on the old module the names are missing and
// these tests FAIL on their assertions instead of the file failing to load.
import { describe, it, beforeEach, afterEach } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

import * as EJ from '../../src/composables/errorJournal.mjs'
import { isNetworkEventCode } from '../../src/utils/net-event-code.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')
const CLIENT = { isClient: true }
const T0 = Date.parse('2026-11-15T17:15:34Z')
const drop = () => new TypeError('Failed to fetch')
const view = (url, now) => EJ.noteError({ source: 'api', method: 'GET', url, error: drop() }, { ...CLIENT, now })

const saved = {}
function browser({ onLine = true, visibility = 'visible' } = {}) {
  for (const k of ['navigator', 'document']) {
    saved[k] = Object.getOwnPropertyDescriptor(globalThis, k)
  }
  Object.defineProperty(globalThis, 'navigator', { value: { onLine }, configurable: true, writable: true })
  Object.defineProperty(globalThis, 'document', { value: { visibilityState: visibility }, configurable: true, writable: true })
}
function restore() {
  for (const k of ['navigator', 'document']) {
    if (saved[k]) Object.defineProperty(globalThis, k, saved[k])
    else delete globalThis[k]
    delete saved[k]
  }
}

describe('errorJournal: a transport drop is classified (SPL-5745)', () => {
  beforeEach(() => EJ.resetErrorJournal())
  afterEach(() => restore())

  it('offline: code net.offline, the record carries online=false and the visibility', () => {
    browser({ onLine: false })
    const r = view('/v1/view/channels', T0)
    assert.equal(r.code, 'net.offline')
    assert.equal(r.online, false)
    assert.equal(r.visibility, 'visible')
    assert.ok('sinceWakeMs' in r)
  })

  it('a hidden tab: code net.resumed', () => {
    browser({ visibility: 'hidden' })
    const r = view('/v1/view/topics', T0)
    assert.equal(r.code, 'net.resumed')
    assert.equal(r.visibility, 'hidden')
    assert.equal(r.online, true)
  })

  it('woke 3 s ago: code net.resumed, sinceWakeMs 3000', () => {
    browser()
    EJ.noteWake(T0 - 3_000)
    const r = view('/v1/view/flow', T0)
    assert.equal(r.code, 'net.resumed')
    assert.equal(r.sinceWakeMs, 3_000)
  })

  it('online, visible, woke long ago: net.unreachable, still an error', () => {
    browser()
    EJ.noteWake(T0 - EJ.NET_RESUME_MS - 1)
    const r = view('/v1/view/topics/x', T0)
    assert.equal(r.code, 'net.unreachable')
    assert.equal(r.sinceWakeMs, EJ.NET_RESUME_MS + 1)
    assert.equal(isNetworkEventCode(r.code), false)
  })

  it('offline then unreachable inside the coalesce window: two records, not one', () => {
    browser({ onLine: false })
    view('/v1/view/channels', T0)
    view('/v1/view/topics', T0 + 100)
    restore()
    browser()
    EJ.noteWake(T0 - 60_000)
    view('/v1/view/channels', T0 + 200)
    assert.deepEqual(EJ.getErrors().map((r) => [r.code, r.count]), [['net.offline', 2], ['net.unreachable', 1]])
  })

  it('a non-transport error gets no net fields and keeps its own code', () => {
    browser({ onLine: false })
    const r = EJ.noteError({ source: 'api', method: 'GET', url: '/v1/view/topics', status: 502 }, CLIENT)
    assert.equal(r.code, '')
    assert.equal('online' in r, false)
  })

  it('net.offline and net.resumed are network; net.unreachable and others are not', () => {
    assert.equal(isNetworkEventCode('net.offline'), true)
    assert.equal(isNetworkEventCode('net.resumed'), true)
    assert.equal(isNetworkEventCode('net.unreachable'), false)
    assert.equal(isNetworkEventCode(''), false)
    assert.equal(isNetworkEventCode('upload_failed'), false)
  })

  it('the Events page marks a network row as network, from the shared predicate', () => {
    const page = read('src/pages/monitoring/events/index.vue')
    assert.match(page, /isNetworkEventCode\(r\.code\)/)
    assert.match(page, /data-test="events-network"/)
    assert.match(page, /t\('events\.network'\)/)
  })
})

describe('errorJournal: a drop gets its code whichever source reports it (SPL-10254)', () => {
  beforeEach(() => {
    EJ.resetErrorJournal()
    browser()
    EJ.noteWake(T0 - 60_000)
  })
  afterEach(() => restore())
  const from = (source, error, now = T0, extra = {}) => EJ.noteError({ source, error, ...extra }, { ...CLIENT, now })
  const rows = () => EJ.getErrors().map((r) => [r.source, r.code, r.count])

  // Chrome, Firefox, Safari
  for (const text of ['Failed to fetch', 'NetworkError when attempting to fetch resource.', 'Load failed']) {
    it(`"${text}" from channel and promise: a net code, online / visibility / sinceWakeMs`, () => {
      for (const source of ['channel', 'promise']) {
        EJ.resetErrorJournal()
        const r = from(source, new TypeError(text))
        assert.equal(r.code, 'net.unreachable', source)
        assert.deepEqual([r.online, r.visibility, r.sinceWakeMs], [true, 'visible', 60_000])
      }
    })
  }

  it('one drop reported by api, channel and promise is one record, whichever comes first', () => {
    for (const order of [['api', 'channel', 'promise'], ['channel', 'promise', 'api'], ['promise', 'api', 'channel']]) {
      EJ.resetErrorJournal()
      order.forEach((source, i) => from(source, drop(), T0 + i))
      assert.deepEqual(rows(), [[order[0], 'net.unreachable', 3]])
    }
  })

  it('an inline channel notice first, then api: two records, so the snackbar still shows the api one', () => {
    from('channel', drop(), T0, { inline: true })
    from('api', drop(), T0 + 1)
    from('promise', drop(), T0 + 2)
    from('channel', drop(), T0 + 3, { inline: true })
    assert.deepEqual(EJ.getErrors().map((r) => [r.source, r.code, r.count, r.inline === true]),
      [['channel', 'net.unreachable', 1, true], ['api', 'net.unreachable', 3, false]])
  })

  it('drops more than TRANSPORT_COALESCE_MS apart are two records', () => {
    from('channel', drop())
    from('promise', drop(), T0 + EJ.TRANSPORT_COALESCE_MS + 1)
    assert.deepEqual(rows(), [['channel', 'net.unreachable', 1], ['promise', 'net.unreachable', 1]])
  })

  it('not a drop: a code fault, a stale page file, an invalid URL, a status: own record, no net code', () => {
    const faults = ['x is not a function', "Cannot read properties of undefined (reading 'id')",
      'Failed to fetch dynamically imported module: https://x.example.com/_nuxt/a.js', "Failed to parse URL from http://"]
    for (const source of ['channel', 'promise']) {
      EJ.resetErrorJournal()
      from('api', drop())
      for (const m of faults) from(source, new TypeError(m))
      from(source, Object.assign(drop(), { status: 502 }))
      assert.deepEqual(rows(), [['api', 'net.unreachable', 1], ...Array(5).fill([source, '', 1])])
      assert.ok(EJ.getErrors().slice(1).every((r) => !('online' in r)))
    }
  })

  it('an abort is not recorded; an input that brings its own code keeps it', () => {
    assert.equal(from('channel', Object.assign(drop(), { name: 'AbortError' })), null)
    assert.equal(from('promise', drop(), T0, { code: 'own_code' }).code, 'own_code')
    from('channel', drop())
    assert.deepEqual(rows(), [['promise', 'own_code', 1], ['channel', 'net.unreachable', 1]])
  })
})
