// SPL-8771: who has the focus when a hit's topic opens in column 3
// (composables/useHitTopic.ts). A preview marks the message and leaves the
// focus in the list of hits; an open focuses the message, or a message of the
// topic when the hit has none; the search panel's call focuses its message.
// RED CONTROL: focus the row on every call and "a preview from the list" fails.
//
// Run: node --test tests/unit/hit-topic.test.mjs
import { after, beforeEach, describe, it, mock } from 'node:test'
import assert from 'node:assert/strict'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

const real = { document: globalThis.document, CSS: globalThis.CSS }
let row, onScreen, asked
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
    asked = []
    row = { ...node(false), marks: new Set(), focus() { document.activeElement = row } }
    row.classList = { add: (c) => row.marks.add(c), remove: (c) => row.marks.delete(c) }
    globalThis.CSS = { escape: (s) => s }
    globalThis.document = {
      activeElement: list,
      querySelector: () => null,
      querySelectorAll: (sel) => { asked.push(sel); return onScreen ? [row] : [] },
    }
  })
  after(() => { mock.timers.reset(); Object.assign(globalThis, real) })
  const marked = () => row.marks.has('search-focus')

  it('a preview from the list keeps it there; the message is marked, then not', async () => {
    await showTopic('t', 'm', 'preview')
    assert.equal(document.activeElement, list)
    assert.ok(marked())
    mock.timers.tick(2400)
    assert.ok(!marked())
  })
  it('an open and the search panel\'s call move it to the message', async () => {
    for (const how of ['open', '']) {
      document.activeElement = list
      await showTopic('t', 'm', how)
      assert.equal(document.activeElement, row, how)
    }
  })
  it('a preview with the focus elsewhere moves it to the message', async () => {
    document.activeElement = elsewhere
    await showTopic('t', 'm', 'preview')
    assert.equal(document.activeElement, row)
  })
  it('a topic hit: its open focuses a message of the topic, its preview none', async () => {
    await showTopic('t', '', 'preview')
    await showTopic('t', '')
    assert.deepEqual(asked, [])
    await showTopic('t', '', 'open')
    assert.deepEqual(asked, ['.live-pane article[data-task-id="t"]'])
    assert.equal(document.activeElement, row)
  })
  it('a message that comes late: where the focus is then decides', async () => {
    for (const [atStart, then, end] of [[elsewhere, list, () => list], [list, elsewhere, () => row]]) {
      onScreen = false
      document.activeElement = atStart
      await showTopic('t', 'm', 'preview')
      document.activeElement = then
      onScreen = true
      mock.timers.tick(100)
      assert.equal(document.activeElement, end())
    }
  })
})
