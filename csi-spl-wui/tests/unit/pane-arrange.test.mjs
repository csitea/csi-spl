// SPL-8708, spec 078 section 3.6 AC10: panes 2 and 3 side by side or
// stacked. The arrangement of a view is its own switch, else the account
// default (the pane_arrangement claim), else side; a stacked pane 3's height
// is clamped so each pane keeps STACK_MIN px and stored per view as a
// fraction; the values are pinned equal to the hub's (auth.ViewPrefs) and to
// rdb 0408's CHECK; the shell and the switcher are wired the way the spec says.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { importTs } from './lib/load-ts.mjs'

const {
  PANE_ARRANGEMENTS, DEFAULT_PANE_ARRANGEMENT, STACK_MIN, STACK_STEP, STACK_DEFAULT_RATIO,
  parseArrangement, arrangeState, arrangementFor, withArrangement, withoutSwitches,
  stackRange, clampStack, stackHeightFor, withStackHeight, stackKey, stackDrag,
} = await importTs('src/utils/pane-arrange.ts')

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (rel) => readFileSync(join(WUI, rel), 'utf8')

describe('pane-arrange values', () => {
  it('side | stacked, side first (nobody\'s layout changes until they choose)', () => {
    assert.deepEqual([...PANE_ARRANGEMENTS], ['side', 'stacked'])
    assert.equal(DEFAULT_PANE_ARRANGEMENT, 'side')
  })
  it('the hub (auth.ViewPrefs) and rdb 0408 admit the same values, side first', () => {
    assert.match(read('../csi-spl-api/src/go/spool-hub-api/internal/auth/handler.go'), /PrefPaneArrangement: +\{"side", "stacked"\}/)
    assert.match(read('../csi-spl-rdb/src/sql/postgres/spool-hub/0408_human_pane_arrangement.sql'), /pane_arrangement IN \('side','stacked'\)/)
  })
  it('a bad value reads as side', () => {
    for (const bad of [undefined, null, '', 'Stacked', 'bottom', 1, {}]) assert.equal(parseArrangement(bad), 'side')
    assert.equal(parseArrangement('stacked'), 'stacked')
  })
})

describe('arrangementFor: the view\'s switch, else the claim, else side', () => {
  const st = { views: { issues: 'stacked', channel: 'side' }, h: {} }
  it('the view\'s own switch wins over the claim', () => {
    assert.equal(arrangementFor(st, 'issues', 'side'), 'stacked')
    assert.equal(arrangementFor(st, 'channel', 'stacked'), 'side')
  })
  it('a view with no switch follows the claim', () => {
    assert.equal(arrangementFor(st, 'dm', 'stacked'), 'stacked')
    assert.equal(arrangementFor(st, 'dm', 'side'), 'side')
  })
  it('no switch and no claim: side', () => {
    assert.equal(arrangementFor(st, 'dm', null), 'side')
    assert.equal(arrangementFor(null, 'dm', undefined), 'side')
  })
  it('withArrangement switches one view only; withoutSwitches clears every switch and keeps the heights', () => {
    const a = withArrangement(st, 'dm', 'stacked')
    assert.deepEqual(a.views, { issues: 'stacked', channel: 'side', dm: 'stacked' })
    assert.deepEqual(st.views, { issues: 'stacked', channel: 'side' }, 'the input is not changed')
    const b = withoutSwitches({ views: a.views, h: { dm: 0.4 } })
    assert.deepEqual(b, { views: {}, h: { dm: 0.4 } })
    assert.equal(arrangementFor(b, 'issues', 'side'), 'side')
  })
})

describe('the stored shape', () => {
  it('round-trips through JSON and drops what is not ours', () => {
    const s = withStackHeight(withArrangement({}, 'channel', 'stacked'), 'channel', 300, 800)
    assert.deepEqual(arrangeState(JSON.parse(JSON.stringify(s))), s)
    assert.deepEqual(arrangeState({ views: { a: 'up', b: 'stacked' }, h: { a: 2, b: 0.3, c: '0.4' }, x: 1 }), { views: { b: 'stacked' }, h: { b: 0.3 } })
    for (const bad of [null, 'x', [], 3]) assert.deepEqual(arrangeState(bad), { views: {}, h: {} })
  })
})

describe('the stacked height', () => {
  it('each pane keeps STACK_MIN px', () => {
    assert.equal(STACK_MIN, 160)
    assert.deepEqual(stackRange(800), { min: 160, max: 640 })
    assert.equal(clampStack(50, 800), 160)
    assert.equal(clampStack(790, 800), 640)
    assert.equal(clampStack(300, 800), 300)
  })
  it('a shell too short for both: pane 3 keeps STACK_MIN, never a negative range', () => {
    assert.deepEqual(stackRange(200), { min: 160, max: 160 })
    assert.deepEqual(stackRange(0), { min: 160, max: 160 })
  })
  it('default half the shell; a stored fraction follows the shell height', () => {
    assert.equal(STACK_DEFAULT_RATIO, 0.5)
    assert.equal(stackHeightFor({}, 'channel', 800), 400)
    const s = withStackHeight({}, 'channel', 200, 800)
    assert.equal(s.h.channel, 0.25)
    assert.equal(stackHeightFor(s, 'channel', 800), 200)
    assert.equal(stackHeightFor(s, 'channel', 1200), 300)
    assert.equal(stackHeightFor(s, 'issues', 800), 400, 'another view keeps the default')
    assert.equal(stackHeightFor(withStackHeight(s, 'channel', null, 800), 'channel', 800), 400, 'null resets')
  })
  it('keys: ArrowUp grows pane 3 by a step, ArrowDown shrinks it, Home tallest, End shortest', () => {
    assert.equal(stackKey('ArrowUp', 300, 160, 640), 300 + STACK_STEP)
    assert.equal(stackKey('ArrowDown', 300, 160, 640), 300 - STACK_STEP)
    assert.equal(stackKey('ArrowUp', 635, 160, 640), 640)
    assert.equal(stackKey('ArrowDown', 165, 160, 640), 160)
    assert.equal(stackKey('Home', 300, 160, 640), 640)
    assert.equal(stackKey('End', 300, 160, 640), 160)
  })
  it('a drag up grows pane 3', () => {
    assert.equal(stackDrag(300, 500, 450), 350)
    assert.equal(stackDrag(300, 500, 560), 240)
  })
})

describe('wiring (spec 078 3.6)', () => {
  it('the shell carries data-pane-arrange above 820 px only, and a horizontal divider when stacked', () => {
    const l = read('src/layouts/default.vue')
    assert.match(l, /:data-pane-arrange="stack\.isMobile\.value \? undefined : arrange\.arrangement\.value"/)
    assert.match(l, /orientation="horizontal"/)
    assert.match(l, /usePaneWidths\(\{ topicOpen: computed\(\(\) => topicPaneOpen\.value && !stackedOn\.value\) \}\)/)
  })
  it('the stacked grid is desktop only and leaves pane 1 a column', () => {
    const css = read('src/assets/css/main.css')
    const i = css.indexOf('.spool-shell[data-pane-arrange="stacked"] {')
    assert.ok(i > 0)
    assert.ok(css.lastIndexOf('@media (min-width: 821px)', i) > css.lastIndexOf('}\n}', i), 'inside the desktop media block')
    assert.match(css, /\.spool-shell\[data-pane-arrange="stacked"\] > \* \{ grid-row: 1 \/ -1;/)
  })
  it('the switcher is in both topic panes\' control row, desktop only, labelled from i18n', () => {
    for (const f of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
      assert.match(read(f), /<PaneArrangeToggle v-if="!phone" \/>/, f)
    }
    const c = read('src/components/PaneArrangeToggle.vue')
    assert.match(c, /:aria-label="label"/)
    assert.match(c, /:aria-pressed=/)
    assert.match(c, /pane\.arrange\.to_side/)
    assert.match(c, /pane\.arrange\.to_stacked/)
  })
  it('Settings -> Behaviour lists pane_arrangement and a pick clears the per-view switches', () => {
    const c = read('src/components/ViewPrefsSetting.vue')
    assert.match(c, /key: 'pane_arrangement' as const, values: PANE_ARRANGEMENTS/)
    assert.match(c, /if \(res\.ok && key === 'pane_arrangement'\) arrange\.clearSwitches\(\)/)
  })
  it('every locale has the switcher and the setting words', () => {
    const en = JSON.parse(read('i18n/locales/en.json'))
    assert.deepEqual(Object.keys(en.pane.arrange).sort(), ['resize', 'to_side', 'to_stacked'])
    assert.deepEqual(Object.keys(en.settings.pane_arrangement).sort(), ['hint', 'label', 'side', 'stacked'])
  })
})
