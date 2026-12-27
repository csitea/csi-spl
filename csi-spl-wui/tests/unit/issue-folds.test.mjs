// SPL-9230 (owner HUM-10, csitea CSI-193, msg 7dfc72d0): the issue dialog's
// collapsible parts, composables/useIssueFolds.ts: what is stored, when the
// parts may collapse, and that a refused value or a failed save is never
// collapsed out of sight. The layout in Chrome: tests/e2e/issue-dialog-collapse.test.mjs.
// Run: node tests/unit/issue-folds.test.mjs
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'
import * as vue from 'vue'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const KEY = 'spool.issue-dialog-collapsed'
const PHONE_KEY = 'spool.issue-phone-collapsed'
const store = new Map()
let invalid = {}
Object.assign(globalThis, {
  ref: vue.ref, computed: vue.computed, nextTick: vue.nextTick, onMounted: (f) => f(),
  localStorage: { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => { store.set(k, v) }, removeItem: (k) => { store.delete(k) } },
  document: { getElementById: (id) => ({ querySelector: (sel) => { assert.equal(sel, '[aria-invalid="true"]'); return invalid[id] ?? null } }) },
})
const src = readFileSync(join(WUI, 'src/composables/useIssueFolds.ts'), 'utf8')
  .replace("'~/utils/prefs.mjs'", `'${pathToFileURL(join(WUI, 'src/utils/prefs.mjs')).href}'`)
const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
const { useIssueFolds } = await import(`data:text/javascript;base64,${Buffer.from(js).toString('base64')}`)

const stored = () => JSON.parse(store.get(KEY) || 'null')
const storedPhone = () => JSON.parse(store.get(PHONE_KEY) || 'null')
const NONE = { desc: false, fields: false, actions: false }
beforeEach(() => { store.clear(); invalid = {} })

describe('useIssueFolds', () => {
  it('starts open, stores each choice, and a new page reads it', () => {
    const f = useIssueFolds(() => true)
    assert.deepEqual(f.folded.value, NONE)
    f.toggle('desc')
    f.toggle('fields')
    assert.deepEqual(stored(), { desc: true, fields: true, actions: false })
    assert.equal(f.full.value, true)
    assert.deepEqual(useIssueFolds(() => true).folded.value, stored())
  })
  it('a broken stored value is the default layout', () => {
    for (const bad of ['{', '7', '"x"', '{"desc":"yes"}', '[true]']) {
      store.set(KEY, bad)
      assert.deepEqual(useIssueFolds(() => true).folded.value, NONE, bad)
    }
  })
  it('SPL-9794: a broken stored phone value is the default phone layout, and reading it does not throw', () => {
    for (const bad of ['{', '7', '"x"', '{"desc":"yes"}', '[true]']) {
      store.clear()
      store.set(PHONE_KEY, bad)
      let f
      assert.doesNotThrow(() => { f = useIssueFolds(() => true, () => true) }, bad)
      assert.deepEqual(f.phoneFolded.value, { desc: false, fields: false }, bad)
    }
  })
  it('nothing is collapsed where the controls are not (a new issue), whatever is stored', () => {
    store.set(KEY, JSON.stringify({ desc: true, fields: true, actions: true }))
    const on = vue.ref(false)
    const f = useIssueFolds(() => on.value)
    assert.deepEqual(f.folded.value, NONE)
    assert.equal(f.full.value, false)
    on.value = true
    assert.equal(f.full.value, true)
  })
  it('a part with a refused value stays open and its field gets the focus', () => {
    let focused = 0
    invalid = { 'issues-part-fields': { focus: () => { focused += 1 } } }
    const f = useIssueFolds(() => true)
    f.toggle('fields')
    assert.equal(f.folded.value.fields, false)
    assert.equal(focused, 1)
    assert.equal(stored(), null)
    f.toggle('desc')
    assert.equal(f.folded.value.desc, true, 'the other parts still collapse')
  })
  it('a description save that fails or throws opens the part again; the stored choice stays', async () => {
    for (const save of [async () => false, async () => { throw new Error('down') }]) {
      const f = useIssueFolds(() => true)
      if (!f.folded.value.desc) f.toggle('desc')
      assert.equal(await f.showOnFail(save)('text'), false)
      assert.equal(f.folded.value.desc, false)
      assert.equal(stored().desc, true)
    }
  })
  it('a save that works leaves it collapsed', async () => {
    const f = useIssueFolds(() => true)
    f.toggle('desc')
    let got = ''
    assert.equal(await f.showOnFail(async (v) => { got = v; return true })('text'), true)
    assert.equal(got, 'text')
    assert.equal(f.folded.value.desc, true)
  })
  it('SPL-9233: the attachments are open on a computer and collapsed on a phone until the person chooses', () => {
    assert.equal(useIssueFolds(() => true, () => false).filesFolded.value, false)
    const phone = useIssueFolds(() => false, () => true)
    assert.equal(phone.filesFolded.value, true)
    phone.toggle('files')
    assert.equal(phone.filesFolded.value, false)
    assert.deepEqual(stored(), { ...NONE, files: false })
    assert.equal(useIssueFolds(() => false, () => true).filesFolded.value, false, 'a new page reads it')
    phone.toggle('files')
    assert.equal(useIssueFolds(() => true, () => false).filesFolded.value, true)
    assert.deepEqual(useIssueFolds(() => true).folded.value, NONE, 'the other parts are as they were')
  })
  it('SPL-9505: a file attached on a phone opens the collapsed attachments, and that is no stored choice', async () => {
    const phone = useIssueFolds(() => false, () => true)
    await phone.show('files')
    assert.equal(phone.filesFolded.value, false)
    assert.equal(stored(), null)
  })
  it('SPL-9794: a phone folds the description and the fields from its rows, both open at first, a new page reads the choice', () => {
    const f = useIssueFolds(() => true, () => true)
    assert.deepEqual(f.phoneFolded?.value, { desc: false, fields: false })
    f.toggle('desc')
    f.toggle('fields')
    assert.deepEqual(f.phoneFolded.value, { desc: true, fields: true })
    assert.deepEqual(storedPhone(), { desc: true, fields: true })
    assert.deepEqual(useIssueFolds(() => true, () => true).phoneFolded.value, { desc: true, fields: true }, 'a new page reads it')
    f.toggle('desc')
    assert.deepEqual(storedPhone(), { desc: false, fields: true })
  })
  it('SPL-9794: a phone and a computer keep their own choice; the phone never folds the computer way', () => {
    store.set(KEY, JSON.stringify({ desc: true, fields: true, actions: true }))
    const phone = useIssueFolds(() => true, () => true)
    assert.deepEqual(phone.phoneFolded.value, { desc: false, fields: false }, 'a computer\'s choice does not fold a phone')
    assert.deepEqual(phone.folded.value, NONE, 'the computer layout is off on a phone')
    assert.equal(phone.full.value, false)
    phone.toggle('fields')
    assert.deepEqual(stored(), { desc: true, fields: true, actions: true }, 'the computer\'s choice is as it was')
    const desk = useIssueFolds(() => true, () => false)
    assert.deepEqual(desk.phoneFolded.value, { desc: false, fields: false }, 'a phone\'s choice does not fold a computer')
    assert.deepEqual(desk.folded.value, { desc: true, fields: true, actions: true })
  })
  it('SPL-9794: the screen turned across 820 px: each width shows its own choice, live', () => {
    store.set(PHONE_KEY, JSON.stringify({ desc: true, fields: false }))
    const narrow = vue.ref(true)
    const f = useIssueFolds(() => true, () => narrow.value)
    assert.deepEqual(f.phoneFolded.value, { desc: true, fields: false })
    narrow.value = false
    assert.deepEqual(f.phoneFolded.value, { desc: false, fields: false })
    assert.deepEqual(f.folded.value, NONE)
    narrow.value = true
    assert.equal(f.phoneFolded.value.desc, true)
  })
  it('SPL-9794: nothing folds on a phone for a new issue', () => {
    store.set(PHONE_KEY, JSON.stringify({ desc: true, fields: true }))
    assert.deepEqual(useIssueFolds(() => false, () => true).phoneFolded.value, { desc: false, fields: false })
  })
  it('SPL-9794: on a phone a refused value keeps its part open and focused; a failed save opens the description', async () => {
    let focused = 0
    invalid = { 'issues-part-fields': { focus: () => { focused += 1 } } }
    const f = useIssueFolds(() => true, () => true)
    f.toggle('fields')
    assert.equal(f.phoneFolded.value.fields, false)
    assert.equal(focused, 1)
    assert.equal(storedPhone(), null)
    f.toggle('desc')
    assert.equal(await f.showOnFail(async () => false)('text'), false)
    assert.equal(f.phoneFolded.value.desc, false)
    assert.equal(storedPhone().desc, true, 'the stored choice stays')
  })
})
