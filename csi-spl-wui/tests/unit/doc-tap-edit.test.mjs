// SPL-7706 (owner HUM-10, csitea topic 11a45283, msg 8ef72b3c): on a phone
// one tap on a read paragraph or code block reads it and a double tap on the
// same field edits it; a mouse or pen click and keyboard focus edit at once.
// A long press never edits, and a mouse click right after a tap on a touch
// laptop still edits (R7 a-992 W2, W3, N1).
//
// Run: node tests/unit/doc-tap-edit.test.mjs
import { describe, it, beforeEach } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const tmp = mkdtempSync(join(tmpdir(), 'doc-tap-edit-'))
let a
try {
  const src = readFileSync(join(WUI, 'src/components/workspace-docs/-doc-tap-edit.ts'), 'utf8')
  const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
  writeFileSync(join(tmp, 'a.mjs'), js)
  a = await import(pathToFileURL(join(tmp, 'a.mjs')).href)
} finally {
  rmSync(tmp, { recursive: true, force: true })
}

let now = 0
Object.defineProperty(performance, 'now', { value: () => now, configurable: true })

const ev = (pointerType, pointerId = 1, detail = 1) => ({ pointerType, pointerId, detail })
/** a finger tap on field `key` at time `at`: down, up, click; true when it edits */
function tap(t, key, at, id = 1) {
  now = at
  t.down(ev('touch', id))
  now = at + 50
  t.up(ev('touch', id))
  return t.clickEdits(ev('touch', id), key)
}
function click(t, key, at, kind = 'mouse') {
  now = at
  t.down(ev(kind))
  return t.clickEdits(ev(kind), key)
}

describe('useTapToEdit', () => {
  let t
  beforeEach(() => { now = 10_000; t = a.useTapToEdit() })

  it('a mouse or pen click edits at once', () => {
    assert.equal(click(t, 'p:1', 10_000), true)
    assert.equal(click(t, 'p:2', 20_000, 'pen'), true)
  })

  it('one finger tap reads, a second tap on the same field within 350 ms edits', () => {
    assert.equal(tap(t, 'p:1', 10_000), false)
    assert.equal(tap(t, 'p:1', 10_200), true)
  })

  it('a second tap after 350 ms is one more single tap', () => {
    assert.equal(tap(t, 'p:1', 10_000), false)
    assert.equal(tap(t, 'p:1', 10_500), false)
  })

  it('a tap on a paragraph and one on the code block of the same section do not pair', () => {
    assert.equal(tap(t, 'p:1', 10_000), false)
    assert.equal(tap(t, 'c:1', 10_100), false)
  })

  it('a click with detail 2 from a finger edits', () => {
    now = 10_000
    t.down(ev('touch'))
    assert.equal(t.clickEdits(ev('touch', 1, 2), 'p:1'), true)
  })

  it('keyboard focus edits; focus a finger gave does not', () => {
    assert.equal(t.focusEdits(), true)
    tap(t, 'p:1', 10_000)
    now = 10_100
    assert.equal(t.focusEdits(), false)
  })

  it('a long press never edits: focus while held and right after the lift', () => {
    now = 10_000
    t.down(ev('touch'))
    now = 12_000
    assert.equal(t.focusEdits(), false)
    t.up(ev('touch'))
    now = 12_050
    assert.equal(t.focusEdits(), false)
    now = 13_200
    assert.equal(t.focusEdits(), true)
  })

  it('a pointercancel (scroll) lifts the finger too', () => {
    now = 10_000
    t.down(ev('touch'))
    now = 10_400
    t.up(ev('touch'))
    now = 11_500
    assert.equal(t.focusEdits(), true)
  })

  it('a mouse click right after a tap still edits (touch laptop)', () => {
    assert.equal(tap(t, 'p:1', 10_000), false)
    assert.equal(click(t, 'p:2', 10_300), true)
    now = 10_310
    assert.equal(t.focusEdits(), true)
  })
})
