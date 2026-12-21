// The verdict of the generate heap check (SPL-8854): src/node/heap/generate-heap-check.mjs.
// The numbers are the measured ones of 2026-12-21 (LIMIT=120, node 22.23.5).
//
// Run: node --test tests/unit/generate-heap-check.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { heapVerdict } from '../../src/node/heap/generate-heap-check.mjs'

const LIMITS = { warm: 40, maxHeld: 10, maxPerPage: 1 }

describe('generate heap check verdict (SPL-8854)', () => {
  it('passes the fixed tree: renders collected, flat heap', () => {
    const lines = [{ pages: 40, heapMB: 594, appsHeld: 34 }, { pages: 80, heapMB: 502, appsHeld: 2 }, { pages: 119, heapMB: 502, appsHeld: 2, done: true }]
    assert.deepEqual(heapVerdict(lines, LIMITS), [])
  })

  it('fails the leaking tree: every render held', () => {
    const lines = [{ pages: 40, heapMB: 1149, appsHeld: 83 }, { pages: 119, heapMB: 1232, appsHeld: 117, done: true }]
    const fails = heapVerdict(lines, LIMITS)
    assert.match(fails.join('\n'), /117 rendered pages still held after 119 pages/)
    assert.match(fails.join('\n'), /1\.05 MB per page/)
  })

  it('fails a heap that grows per page even with few renders held', () => {
    const lines = [{ pages: 40, heapMB: 600, appsHeld: 3 }, { pages: 140, heapMB: 1250, appsHeld: 3, done: true }]
    assert.match(heapVerdict(lines, LIMITS).join(), /6\.50 MB per page/)
  })

  it('refuses a run without the probe, gc or counter', () => {
    assert.match(heapVerdict([], LIMITS)[0], /no prerender:done sample/)
    assert.match(heapVerdict([{ pages: 9, heapMB: -1, appsHeld: 2, done: true }], LIMITS)[0], /--expose-gc/)
  })
})
