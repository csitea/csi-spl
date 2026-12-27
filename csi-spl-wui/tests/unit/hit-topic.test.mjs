// SPL-8771: who has the focus when a hit's topic opens in column 3
// (composables/useHitTopic.ts). A preview marks the message and leaves the
// focus in the list of hits: a key pressed while the message had it for a
// moment was lost. An open, and a preview begun elsewhere, focus the message.
// RED CONTROL: focus the row always and "a preview from the list" fails.
//
// Run: node --test tests/unit/hit-topic.test.mjs
import { after, beforeEach, describe, it, mock } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

const real = { document: globalThis.document, CSS: globalThis.CSS }
let row, onScreen
const node = (inList) => ({ closest: (sel) => (inList && sel === '.side-hits' ? {} : null) })
const list = node(true)
const elsewhere = node(false)
const { useHitTopic } = await importTsStubbed('src/composables/useHitTopic.ts', {
  '~/stores/live': { useLiveFeed: () => ({ open: async () => {}, close() {} }) },
  '~/stores/topic': { useTopicStore: () => ({ setTarget() {}, close() {} }) },
})
const { showTopic } = useHitTopic()

describe('the focus when a hit shows its topic', () => {
  beforeEach(() => {
    mock.timers.reset()
    mock.timers.enable({ apis: ['setTimeout'] })
    onScreen = true
    row = { ...node(false), marks: new Set(), focus() { document.activeElement = row } }
    row.classList = { add: (c) => row.marks.add(c), remove: (c) => row.marks.delete(c) }
    globalThis.CSS = { escape: (s) => s }
    globalThis.document = { activeElement: list, querySelector: () => (onScreen ? row : null) }
  })
  after(() => { mock.timers.reset(); Object.assign(globalThis, real) })
  const marked = () => row.marks.has('search-focus')

  it('a preview from the list keeps it there; the message is marked, then not', async () => {
    await showTopic('t', 'm', { keepList: true })
    assert.equal(document.activeElement, list)
    assert.ok(marked())
    mock.timers.tick(2400)
    assert.ok(!marked())
  })
  it('an open moves it to the message', async () => {
    await showTopic('t', 'm')
    assert.equal(document.activeElement, row)
    assert.ok(marked())
  })
  it('a preview with the focus elsewhere moves it to the message', async () => {
    document.activeElement = elsewhere
    await showTopic('t', 'm', { keepList: true })
    assert.equal(document.activeElement, row)
  })
  it('a message that comes late: where the focus is then decides', async () => {
    for (const [atStart, then, end] of [[elsewhere, list, () => list], [list, elsewhere, () => row]]) {
      onScreen = false
      document.activeElement = atStart
      await showTopic('t', 'm', { keepList: true })
      document.activeElement = then
      onScreen = true
      mock.timers.tick(100)
      assert.equal(document.activeElement, end())
    }
  })
  it('a view: a click or a key step is a preview, Enter an open; the search panel asks for neither', () => {
    const read = (f) => readFileSync(new URL('../../src/components/' + f, import.meta.url), 'utf8')
    const view = read('ViewHitList.vue')
    assert.match(view, /function preview\(row: SearchRow, keepList = true\)/)
    assert.match(view, /'topic' in to\) return preview\(row, false\)/)
    assert.match(view, /showTopic\(to\.topic, to\.focus, \{ keepList \}\)/)
    assert.match(read('SearchSidePanel.vue'), /showTopic\(to\.topic, to\.focus\)$/m)
  })
})
