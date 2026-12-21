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
  STACK_ORDERS, defaultStackOrder, stackOrderFor, withStackOrder,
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

// SPL-8867 (owner HUM-10, t1 5cf02e4f, msgs 5b961e39, 0871962b): in stacked
// the topic goes on top or below the list; a view never swapped follows the
// message order (newest first = topic on top).
describe('the stack order: the view\'s swap, else the message order', () => {
  it('list-top | topic-top', () => {
    assert.deepEqual([...STACK_ORDERS], ['list-top', 'topic-top'])
  })
  it('default: newest first (the default, null, a bad value) = topic-top; newest last = list-top', () => {
    for (const mo of ['newest-first', null, undefined, '', 'x']) assert.equal(defaultStackOrder(mo), 'topic-top', String(mo))
    assert.equal(defaultStackOrder('newest-last'), 'list-top')
  })
  it('a view\'s own swap wins over the message order, per view', () => {
    const st = withStackOrder({}, 'channel', 'list-top')
    assert.equal(stackOrderFor(st, 'channel', 'newest-first'), 'list-top')
    assert.equal(stackOrderFor(st, 'issues', 'newest-first'), 'topic-top', 'another view keeps the default')
    assert.equal(stackOrderFor(withStackOrder(st, 'issues', 'topic-top'), 'issues', 'newest-last'), 'topic-top')
    assert.equal(stackOrderFor(null, 'dm', 'newest-last'), 'list-top')
  })
  it('withStackOrder leaves the input, the switches and the heights alone; a bad value = list-top', () => {
    const st = { views: { channel: 'stacked' }, h: { channel: 0.3 } }
    const a = withStackOrder(st, 'channel', 'topic-top')
    assert.deepEqual(a, { views: { channel: 'stacked' }, h: { channel: 0.3 }, order: { channel: 'topic-top' } })
    assert.equal(st.order, undefined, 'the input is not changed')
    assert.equal(withStackOrder(a, 'channel', 'up').order.channel, 'list-top')
  })
  it('Settings clearing the switches keeps the stack orders', () => {
    const a = withStackOrder({ views: { channel: 'stacked' }, h: {} }, 'channel', 'list-top')
    assert.deepEqual(withoutSwitches(a), { views: {}, h: {}, order: { channel: 'list-top' } })
  })
})

describe('the stored shape', () => {
  it('round-trips through JSON and drops what is not ours', () => {
    const s = withStackHeight(withArrangement({}, 'channel', 'stacked'), 'channel', 300, 800)
    assert.deepEqual(arrangeState(JSON.parse(JSON.stringify(s))), s)
    assert.deepEqual(arrangeState({ views: { a: 'up', b: 'stacked' }, h: { a: 2, b: 0.3, c: '0.4' }, x: 1 }), { views: { b: 'stacked' }, h: { b: 0.3 } })
    for (const bad of [null, 'x', [], 3]) assert.deepEqual(arrangeState(bad), { views: {}, h: {} })
  })
  it('SPL-8867: the stack order round-trips in the same record; a bad one is dropped', () => {
    const s = withStackOrder(withArrangement({}, 'channel', 'stacked'), 'channel', 'topic-top')
    assert.deepEqual(arrangeState(JSON.parse(JSON.stringify(s))), s)
    assert.deepEqual(arrangeState({ views: {}, h: {}, order: { a: 'topic-top', b: 'top', c: 1 } }), { views: {}, h: {}, order: { a: 'topic-top' } })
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
  it('SPL-8867 topic on top: the divider is under pane 3, so down grows it (keys and drag)', () => {
    assert.equal(stackKey('ArrowDown', 300, 160, 640, true), 300 + STACK_STEP)
    assert.equal(stackKey('ArrowUp', 300, 160, 640, true), 300 - STACK_STEP)
    assert.equal(stackKey('Home', 300, 160, 640, true), 640)
    assert.equal(stackKey('End', 300, 160, 640, true), 160)
    assert.equal(stackDrag(300, 500, 560, true), 360)
    assert.equal(stackDrag(300, 500, 450, true), 250)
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
  it('SPL-8867: the swap button is in both topic panes, stacked only, icon only, labelled from i18n', () => {
    for (const f of ['src/components/TopicPane.vue', 'src/components/LiveTopicPane.vue']) {
      assert.match(read(f), /<PaneStackSwap v-if="!phone" \/>/, f)
    }
    const c = read('src/components/PaneStackSwap.vue')
    assert.match(c, /v-if="arr\.stacked\.value"/)
    assert.match(c, /data-test="pane-stack-swap"/)
    assert.match(c, /:aria-label="label"/)
    assert.match(c, /pane\.arrange\.to_list_top/)
    assert.match(c, /pane\.arrange\.to_topic_top/)
    assert.doesNotMatch(c.replace(/<!--[\s\S]*?-->/g, '').split('<script')[0], />\s*[A-Za-z{][^<]*<\/button>/, 'no text label in the button')
  })
  it('SPL-8867: the shell says the stack order and the topic-top grid turns the rows over', () => {
    const l = read('src/layouts/default.vue')
    assert.match(l, /:data-pane-stack="stackedOn \? arrange\.order\.value : undefined"/)
    assert.match(l, /:topic-top="arrange\.topicTop\.value"/)
    const css = read('src/assets/css/main.css')
    assert.match(css, /\[data-pane-stack="topic-top"\] \{ grid-template-rows: auto auto minmax\(0, 1fr\); \}/)
    assert.match(css, /\[data-pane-stack="topic-top"\] > \.spool-main \{ grid-row: 3; \}/)
  })
  it('Settings -> Behaviour lists pane_arrangement and a pick clears the per-view switches', () => {
    const c = read('src/components/ViewPrefsSetting.vue')
    assert.match(c, /key: 'pane_arrangement' as const, values: PANE_ARRANGEMENTS/)
    assert.match(c, /if \(res\.ok && key === 'pane_arrangement'\) arrange\.clearSwitches\(\)/)
  })
  it('every locale has the switcher and the setting words', () => {
    const en = JSON.parse(read('i18n/locales/en.json'))
    assert.deepEqual(Object.keys(en.pane.arrange).sort(), ['resize', 'to_list_top', 'to_side', 'to_stacked', 'to_topic_top'])
    assert.deepEqual(Object.keys(en.settings.pane_arrangement).sort(), ['hint', 'label', 'side', 'stacked'])
  })
})
