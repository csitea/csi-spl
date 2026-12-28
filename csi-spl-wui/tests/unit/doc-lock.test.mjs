// SPL-9823 (owner HUM-10, t1 82af69da, poll 2b119609: "locked to you"): a
// person locks a Qto document to themselves from the tree's right-click menu
// or the document's file menu, and lifts it again (-doc-lock.ts, the hub's
// PUT /v1/workspace/doctree/{doc}/lock, wsdoc_lock.go).
// - the menu's rule: "Lock to me" on an open document, "Unlock" on a locked
//   one; nothing for a folder's page, a reader without docs.write, or an
//   act-as session;
// - a node or head says locked; a hub without the field is "not locked";
// - the call runs under the head's fresh rev, a 412 reads it again and tries
//   once, a second 412 and the hub's refusals come back as plain-word keys;
// - every locale holds every lock key.
// Control (commit body): with docLockEntry's `w.kind !== 'doc'` dropped, the
// "folder's page" case FAILS; on origin/master there is no -doc-lock.ts, so
// this file FAILS.
//
// Run: node tests/unit/doc-lock.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const tmp = mkdtempSync(join(tmpdir(), 'doc-lock-'))
let a
try {
  const src = readFileSync(join(WUI, 'src/components/workspace-docs/-doc-lock.ts'), 'utf8')
  const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
  writeFileSync(join(tmp, 'a.mjs'), js)
  a = await import(pathToFileURL(join(tmp, 'a.mjs')).href)
} finally {
  rmSync(tmp, { recursive: true, force: true })
}

const member = { canWrite: true, actingAs: false }

describe('the menu entry (docLockEntry, docLockItems)', () => {
  it('an open document offers Lock to me, a locked one Unlock', () => {
    assert.equal(a.docLockEntry({ kind: 'doc', locked: false, ...member }), 'lock')
    assert.equal(a.docLockEntry({ kind: 'doc', locked: true, ...member }), 'unlock')
    assert.deepEqual(a.docLockItems('lock').map((i) => [i.id, i.labelKey]), [['lock', 'ws_doctree.lock.lock']])
    assert.deepEqual(a.docLockItems('unlock').map((i) => [i.id, i.labelKey]), [['unlock', 'ws_doctree.lock.unlock']])
  })
  it("a folder's page offers nothing (its node kind is folder)", () => {
    assert.equal(a.docLockEntry({ kind: 'folder', locked: false, ...member }), null)
    assert.equal(a.docLockEntry({ kind: 'folder', locked: true, ...member }), null)
  })
  it('a reader without docs.write, or an act-as session, gets nothing', () => {
    assert.equal(a.docLockEntry({ kind: 'doc', locked: false, canWrite: false, actingAs: false }), null)
    assert.equal(a.docLockEntry({ kind: 'doc', locked: true, canWrite: true, actingAs: true }), null)
    assert.deepEqual(a.docLockItems(null), [])
  })
})

describe('locked or not (docLocked)', () => {
  it("reads the tree's restricted and the head's restricted_to_human", () => {
    assert.equal(a.docLocked({ restricted: true }), true)
    assert.equal(a.docLocked({ restricted: false }), false)
    assert.equal(a.docLocked({ restricted_to_human: 'HUM-7' }), true)
    assert.equal(a.docLocked({ restricted_to_human: '' }), false)
  })
  it('a hub without the field, or no node at all, reads as not locked', () => {
    assert.equal(a.docLocked({ id: 'n', kind: 'doc' }), false)
    assert.equal(a.docLocked(undefined), false)
    assert.equal(a.docLocked(null), false)
  })
})

/** a hub double: head answers rev, lock fails with the given errors first */
function hub(fails = []) {
  const calls = []
  let rev = 4
  return {
    calls,
    head: async () => ({ rev }),
    lock: async (doc, r, restricted) => {
      calls.push([doc, r, restricted])
      const f = fails.shift()
      if (f) {
        rev++
        throw Object.assign(new Error(f.code), f)
      }
      return { rev: r + 1 }
    },
  }
}

describe('the call (setDocLock)', () => {
  it("locks under the head's rev", async () => {
    const h = hub()
    assert.deepEqual(await a.setDocLock(h, 'D1', true), { rev: 5 })
    assert.deepEqual(h.calls, [['D1', 4, true]])
  })
  it('a 412 reads the rev again and tries once more', async () => {
    const h = hub([{ status: 412, code: 'stale_rev' }])
    assert.deepEqual(await a.setDocLock(h, 'D1', false), { rev: 6 })
    assert.deepEqual(h.calls, [['D1', 4, false], ['D1', 5, false]])
  })
  it('a second 412 stops and says so', async () => {
    const h = hub([{ status: 412, code: 'stale_rev' }, { status: 412, code: 'stale_rev' }])
    assert.deepEqual(await a.setDocLock(h, 'D1', true), { error: 'ws_doctree.lock.err_stale' })
    assert.equal(h.calls.length, 2)
  })
  it("the hub's refusals come back in plain words", async () => {
    const cases = [
      [{ status: 403, code: 'restricted_needs_human' }, 'ws_doctree.lock.err_human'],
      [{ status: 403, code: 'repo_docs_unlockable' }, 'ws_doctree.lock.err_repo'],
      [{ status: 404, code: 'not_found' }, 'ws_doctree.lock.err_gone'],
      [{ status: 403, code: 'forbidden' }, 'ws_doctree.lock.err_forbidden'],
      [{ status: 500, code: 'error' }, 'ws_doctree.lock.err_failed'],
    ]
    for (const [f, key] of cases) assert.deepEqual(await a.setDocLock(hub([f]), 'D1', true), { error: key }, f.code)
  })
})

describe('every locale says it', () => {
  const dir = join(WUI, 'i18n/locales')
  const keys = Object.keys(JSON.parse(readFileSync(join(dir, 'en.json'), 'utf8')).ws_doctree.lock)
  it('en has the 13 lock texts', () => assert.equal(keys.length, 13))
  for (const f of readdirSync(dir).filter((x) => x.endsWith('.json'))) {
    it(f, () => {
      const lock = JSON.parse(readFileSync(join(dir, f), 'utf8')).ws_doctree.lock
      for (const k of keys) assert.ok(typeof lock?.[k] === 'string' && lock[k].trim(), `${f} ws_doctree.lock.${k}`)
    })
  }
})
