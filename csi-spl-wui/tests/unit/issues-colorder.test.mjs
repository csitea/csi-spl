// SPL-8734 (spec 039 "Column order"): the Issues sheet's column order per
// person. The WUI keeps exactly what the hub admits (auth.IsIssuesColOrder),
// Key never moves, a move / step / drop lands where it says, the save is
// optimistic with a rollback, and the auth client sends only the one key.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { createAuthClient } from '../../src/utils/auth-client.mjs'
import { importTs } from './lib/load-ts.mjs'

const {
  ISSUES_COL_FIXED, ISSUES_COL_ORDER_COLS, isColOrder, normalizeColOrder, sameColOrder, isDefaultColOrder, sheetColOrder,
  moveColTo, stepCol, keyStep, dropIndex, colOrderClaim, loadColOrder, saveColOrder, applyColOrder, ISSUES_COLORDER_KEY,
} = await importTs('src/utils/issues-colorder.ts')

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')
const DEF = [...ISSUES_COL_ORDER_COLS]

describe('issues_col_order values', () => {
  it('the hub (auth.IssuesColOrderColumns) and the WUI name the same movable columns; Key is not one', () => {
    const go = read('../csi-spl-api/src/go/spool-hub-api/internal/auth/issues_col_order.go')
    const list = go.match(/var IssuesColOrderColumns = \[\]string\{([^}]*)\}/)
    assert.ok(list, 'auth.IssuesColOrderColumns not found')
    assert.deepEqual(list[1].split(',').map((s) => s.trim().replace(/"/g, '')), DEF)
    assert.equal(ISSUES_COL_FIXED, 'key')
    assert.ok(!DEF.includes('key'))
  })
  it('every sheet column but Key moves (the page draws sheetColumns in this order)', () => {
    const cols = [...read('src/composables/useIssueFilters.ts').matchAll(/\{ col: '(\w+)', name:/g)].map((m) => m[1])
    assert.deepEqual(cols, ['key', ...DEF])
  })
  it('isColOrder is the hub shape: 1..9 distinct known columns', () => {
    assert.ok(isColOrder(DEF) && isColOrder(['updated', 'title']))
    for (const bad of [null, [], ['key'], ['title', 'title'], ['Title'], 'title', [...DEF, 'title']]) assert.ok(!isColOrder(bad), JSON.stringify(bad))
  })
  it('normalize keeps the named known columns first, then the rest in the default order; junk is the default', () => {
    for (const raw of [null, undefined, '', 7, {}, [], ['key'], ['nope']]) assert.deepEqual(normalizeColOrder(raw), DEF)
    assert.deepEqual(normalizeColOrder(['updated', 'key', 'updated', 'status']), ['updated', 'status', 'title', 'priority', 'level', 'assignee', 'reviewer', 'label', 'deadline'])
    assert.deepEqual(sheetColOrder(['status']), ['key', 'status', 'title', 'priority', 'level', 'assignee', 'reviewer', 'label', 'deadline', 'updated'])
    assert.ok(isDefaultColOrder(null) && isDefaultColOrder(DEF) && !isDefaultColOrder(['status']))
    assert.ok(sameColOrder(['title'], null) && !sameColOrder(['status'], null))
  })
})

describe('moves', () => {
  it('moveColTo drops before the index it names (counted before the removal)', () => {
    assert.deepEqual(moveColTo(DEF, 'status', 6).slice(0, 6), ['title', 'priority', 'level', 'assignee', 'reviewer', 'status'])
    assert.deepEqual(moveColTo(DEF, 'updated', 0)[0], 'updated')
    assert.deepEqual(moveColTo(DEF, 'title', DEF.length).at(-1), 'title')
    assert.deepEqual(moveColTo(DEF, 'status', 1), DEF)
    assert.deepEqual(moveColTo(DEF, 'status', 2), DEF)
    assert.deepEqual(moveColTo(DEF, 'key', 0), DEF)
  })
  it('stepCol moves one place and stops at either end', () => {
    assert.deepEqual(stepCol(DEF, 'status', 1).slice(0, 3), ['title', 'priority', 'status'])
    assert.deepEqual(stepCol(DEF, 'status', -1).slice(0, 2), ['status', 'title'])
    assert.deepEqual(stepCol(DEF, 'title', -1), DEF)
    assert.deepEqual(stepCol(DEF, 'updated', 1), DEF)
  })
  it('the move key is Alt+Shift with an arrow (Alt alone stays the width key), mirrored right-to-left', () => {
    const k = (key, mods = {}) => ({ key, altKey: true, shiftKey: true, ctrlKey: false, metaKey: false, ...mods })
    assert.equal(keyStep(k('ArrowLeft')), -1)
    assert.equal(keyStep(k('ArrowRight')), 1)
    assert.equal(keyStep(k('ArrowRight'), true), -1)
    assert.equal(keyStep(k('ArrowLeft', { shiftKey: false })), 0)
    assert.equal(keyStep(k('ArrowLeft', { ctrlKey: true })), 0)
    assert.equal(keyStep(k('Enter')), 0)
  })
  it('dropIndex: the first header whose middle is past the pointer', () => {
    const mids = [100, 200, 300]
    assert.equal(dropIndex(mids, 50), 0)
    assert.equal(dropIndex(mids, 150), 1)
    assert.equal(dropIndex(mids, 999), 3)
    assert.equal(dropIndex([300, 200, 100], 150, true), 2)
  })
})

describe('storage and the save', () => {
  it('the default order is stored as null; a moved one as the full list', () => {
    const mem = new Map()
    const store = { getItem: (k) => (mem.has(k) ? mem.get(k) : null), setItem: (k, v) => mem.set(k, String(v)) }
    assert.equal(colOrderClaim(DEF), null)
    saveColOrder(['status'], store)
    assert.deepEqual(JSON.parse(mem.get(ISSUES_COLORDER_KEY)), normalizeColOrder(['status']))
    assert.deepEqual(loadColOrder(store), normalizeColOrder(['status']))
    saveColOrder(DEF, store)
    assert.equal(mem.get(ISSUES_COLORDER_KEY), 'null')
    assert.deepEqual(loadColOrder(store), DEF)
  })
  const rig = (ok) => {
    const seen = { applied: [], saved: [] }
    return {
      seen,
      io: (current) => ({
        current,
        apply: (v) => seen.applied.push(v),
        save: async (v) => { seen.saved.push(v); if (ok === 'throw') throw new Error('net'); return { ok } },
      }),
    }
  }
  it('mirrors, saves, keeps on 200; the default goes as null; a refusal puts the old order back', async () => {
    const moved = normalizeColOrder(['status'])
    let r = rig(true)
    assert.deepEqual(await applyColOrder(['status'], r.io(null)), { ok: true, value: moved })
    assert.deepEqual(r.seen.saved, [moved])
    r = rig(true)
    await applyColOrder(DEF, r.io(moved))
    assert.deepEqual(r.seen.saved, [null])
    for (const ok of [false, 'throw']) {
      r = rig(ok)
      const out = await applyColOrder(['updated'], r.io(moved))
      assert.equal(out.ok, false)
      assert.deepEqual(r.seen.applied, [normalizeColOrder(['updated']), moved])
    }
    r = rig(true)
    await applyColOrder(moved, r.io(moved))
    assert.equal(r.seen.saved.length, 0)
  })
  it('saveIssueColOrder PUTs only issues_col_order; [] and null send null', async () => {
    const sent = []
    const fetchFn = async (url, init) => {
      sent.push({ url: String(url), method: init?.method, body: JSON.parse(init?.body || '{}') })
      return new Response('{}', { status: 200, headers: { 'content-type': 'application/json' } })
    }
    const c = createAuthClient({ fetchFn, base: 'https://hub.example.com/api/v1/auth' })
    await c.saveIssueColOrder(['status', 'title'])
    await c.saveIssueColOrder([])
    await c.saveIssueColOrder(null)
    assert.deepEqual(sent.map((s) => s.body), [{ issues_col_order: ['status', 'title'] }, { issues_col_order: null }, { issues_col_order: null }])
    assert.ok(sent.every((s) => s.method === 'PUT' && s.url.endsWith('/preferences')))
  })
  it('the session carries the claim and the store mirrors it', () => {
    const ts = read('src/stores/session.ts')
    assert.match(ts, /issues_col_order\?: string\[\] \| null/)
    assert.match(ts, /function setIssuesColOrder\(/)
  })
})
