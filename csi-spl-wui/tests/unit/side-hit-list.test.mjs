// CLE-77884: the left-panel compact list (Search results / Flow entries).
// Run: node tests/unit/side-hit-list.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { importTs } from './lib/load-ts.mjs'

const { cycleIndex, groupRuns, itemSegments } = await importTs('src/utils/side-hit-list.ts')

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('cycleIndex', () => {
  it('wraps ArrowDown / ArrowUp and jumps Home / End', () => {
    assert.equal(cycleIndex(-1, 3, 'ArrowDown'), 0)
    assert.equal(cycleIndex(2, 3, 'ArrowDown'), 0)
    assert.equal(cycleIndex(0, 3, 'ArrowUp'), 2)
    assert.equal(cycleIndex(-1, 3, 'ArrowUp'), 2)
    assert.equal(cycleIndex(1, 3, 'Home'), 0)
    assert.equal(cycleIndex(1, 3, 'End'), 2)
  })
  it('an empty list has no active entry', () => {
    assert.equal(cycleIndex(0, 0, 'ArrowDown'), -1)
  })
  it('an out-of-range index restarts', () => {
    assert.equal(cycleIndex(9, 3, 'ArrowDown'), 0)
    assert.equal(cycleIndex(1, 3, 'x'), 1)
  })
})

describe('groupRuns', () => {
  it('consecutive items of one group share a heading, flat indexes kept', () => {
    const runs = groupRuns([
      { key: 'a', group: 'Messages' },
      { key: 'b', group: 'Messages' },
      { key: 'c', group: 'Files' },
      { key: 'd' },
    ])
    assert.deepEqual(runs.map((r) => r.group), ['Messages', 'Files', ''])
    assert.deepEqual(runs.flatMap((r) => r.items.map((x) => x.index)), [0, 1, 2, 3])
  })
  it('null is no runs', () => assert.deepEqual(groupRuns(null), []))
})

describe('itemSegments', () => {
  it('prefers the marked segments, falls back to the plain text', () => {
    assert.deepEqual(itemSegments({ segs: [{ text: 'x', mark: true }], text: 'y' }), [{ text: 'x', mark: true }])
    assert.deepEqual(itemSegments({ text: 'y' }), [{ text: 'y', mark: false }])
    assert.deepEqual(itemSegments({}), [])
  })
})

describe('SideHitList.vue carries the shared acceptance hooks (lane D)', () => {
  const src = read('src/components/SideHitList.vue')
  it('listbox + mode, option + msg id + selection', () => {
    assert.match(src, /role="listbox"/)
    assert.match(src, /data-testid="left-list"/)
    assert.match(src, /:data-mode="mode"/)
    assert.match(src, /role="option"/)
    assert.match(src, /data-testid="left-entry"/)
    assert.match(src, /:data-msg-id="item\.msgId \|\| item\.key"/)
    assert.match(src, /:aria-selected=/)
  })
})

describe('an open from the list keeps the keyboard on the list (CLE-001, wf11 flow-left)', () => {
  const src = read('src/components/SideHitList.vue')
  it('Enter and a mouse click keep the focus; a tap does not', () => {
    assert.match(src, /emit\('open', props\.activeKey\)\n\s+keepFocus\(\)/)
    assert.match(src, /pointerType !== 'touch'\) keepFocus\(\)/)
  })
  it('the hand-back is bounded and yields to the reader', () => {
    assert.match(src, /const KEEP_MS = 8000/)
    /* SPL-2904: the keep ends shortly after the opened line's own focus is handed back */
    assert.match(src, /const KEEP_AFTER_LINE_MS = 600/)
    assert.match(src, /a\.matches\('\[data-msg-id\]'\)\) until = Math\.min\(until, Date\.now\(\) \+ KEEP_AFTER_LINE_MS\)/)
    assert.match(src, /addEventListener\('pointerdown', onPress, true\)/)
    assert.match(src, /addEventListener\('keydown', onKeyAny, true\)/)
    assert.match(src, /focus\(\{ preventScroll: true \}\)/)
  })
})

/* SPL-6937 (owner HUM-10, form 527e1073): "a visible menu button on each Flow line on a phone, same menu" */
describe('a Flow row on a phone has a menu button that opens the row menu (SPL-6937)', () => {
  const src = read('src/components/SideHitList.vue')
  const flow = read('src/components/FlowList.vue')
  it('the button shows only when the caller asks for it, named as the card\'s menu button', () => {
    assert.match(src, /rowMenu\?: boolean/)
    assert.match(src, /v-if="rowMenu"[\s\S]{0,200}data-testid="left-entry-menu"/)
    assert.match(src, /data-testid="left-entry-menu"\s+:aria-label="\$t\('feed\.msg_menu\.label'\)"/)
  })
  it('a tap emits the same `menu` a right-click emits, and neither opens the row nor starts its long press', () => {
    assert.match(src, /@pointerdown\.stop\s+@contextmenu\.stop\.prevent="emit\('menu', item\.key, \$event\)"\s+@click\.stop="emit\('menu', item\.key, \$event\)"/)
    assert.match(src, /@contextmenu="emit\('menu', item\.key, \$event\)"/)
  })
  it('the Flow asks for it at phone width only (the desktop list is unchanged)', () => {
    assert.match(flow, /:row-menu="stack\.isMobile\.value"[\s\S]{0,80}@menu="onMenu"/)
    /* the Search list does not ask for it */
    assert.doesNotMatch(read('src/components/SearchSidePanel.vue'), /row-menu/)
  })
})
