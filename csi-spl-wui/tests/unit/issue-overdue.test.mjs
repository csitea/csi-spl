// SPL-8739 (owner HUM-10, t1 a9b43eff msg 5fa61b0c: "the issues in the
// issues listing whould have reddish backround if they have by-passed their
// deadline"):
// 1. issueOverdue: a deadline before now on an open issue; never with no
//    deadline, a future one, done, diss or archived.
// 2. --color-overdue-row is set once per theme family, and --color-fg and
//    --color-muted clear 4.5:1 on it in all 8 themes.
// 3. issues.vue marks the row and the card with data-overdue from that
//    predicate on a once-a-minute clock, paints the tint, and lets checked,
//    hover and selected paint over it.
// 4. SPL-9005 (owner HUM-10, t1 a9b43eff msg 13085324): hover, selected and
//    checked keep a reddish fill of their own (--color-overdue-row-hover,
//    --color-overdue-row-selected, 4.5:1 in all 8 themes) and a red bar.
// Each block carries a control: the nearest input that must fail.
// Run: node tests/unit/issue-overdue.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { issueOverdue, normalizeIssue } from '../../src/utils/issues.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const VARS = readFileSync(join(WUI, 'src/assets/css/variables.css'), 'utf8')
const PAGE = readFileSync(join(WUI, 'src/pages/issues.vue'), 'utf8')
const CLOCK = readFileSync(join(WUI, 'src/composables/useMinuteNow.ts'), 'utf8')

const NOW = Date.parse('2026-12-20T14:00:00Z')
const PAST = '2026-12-20T13:59:00Z'
const FUTURE = '2026-12-20T14:01:00Z'

describe('issueOverdue (SPL-8739)', () => {
  it('past deadline, open status: overdue, for every open status', () => {
    for (const status of ['eval', 'todo', 'wip', 'blocked', 'onhold', 'qas']) {
      assert.equal(issueOverdue({ deadline: PAST, status }, NOW), true, status)
    }
  })
  it('a normalized hub row past its deadline is overdue', () => {
    assert.equal(issueOverdue(normalizeIssue({ key: 'SPL-2', status: 'wip', deadline: PAST }), NOW), true)
  })
  it('control: future deadline, no deadline, an unparsable one, exactly now', () => {
    assert.equal(issueOverdue({ deadline: FUTURE, status: 'wip' }, NOW), false)
    assert.equal(issueOverdue({ deadline: '', status: 'wip' }, NOW), false)
    assert.equal(issueOverdue({ status: 'wip' }, NOW), false)
    assert.equal(issueOverdue({ deadline: 'soon', status: 'wip' }, NOW), false)
    assert.equal(issueOverdue({ deadline: new Date(NOW).toISOString(), status: 'wip' }, NOW), false)
  })
  it('control: done, diss and archived are never overdue', () => {
    assert.equal(issueOverdue({ deadline: PAST, status: 'done' }, NOW), false)
    assert.equal(issueOverdue({ deadline: PAST, status: 'diss' }, NOW), false)
    assert.equal(issueOverdue({ deadline: PAST, status: 'wip', archived_at: '2026-12-19T10:00:00Z' }, NOW), false)
    assert.equal(issueOverdue(null, NOW), false)
  })
  it('the clock decides: the same row turns overdue once now passes its deadline', () => {
    const row = { deadline: FUTURE, status: 'todo' }
    assert.equal(issueOverdue(row, NOW), false)
    assert.equal(issueOverdue(row, NOW + 2 * 60_000), true)
  })
})

/* ---- the token ---- */
const THEMES = ['', 'dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']

function blocksOf(css) {
  return [...css.replace(/\/\*[\s\S]*?\*\//g, '').matchAll(/([^{}]+)\{([^}]*)\}/g)].map((m) => ({
    sels: m[1].split(',').map((s) => s.trim()),
    decls: Object.fromEntries([...m[2].matchAll(/(--[a-z0-9-]+)\s*:\s*([^;]+);/g)].map((d) => [d[1], d[2].trim()])),
  }))
}
function applies(sel, theme) {
  if (sel === ':root') return true
  const eq = sel.match(/^:root\[data-theme="([^"]+)"\]$/)
  if (eq) return eq[1] === theme
  const pre = sel.match(/^:root\[data-theme\^="([^"]+)"\]$/)
  return Boolean(pre && theme.startsWith(pre[1]))
}
function token(blocks, theme, name) {
  let v
  for (const b of blocks) if (b.sels.some((s) => applies(s, theme)) && name in b.decls) v = b.decls[name]
  assert.ok(v !== undefined, `${theme || 'default'}: ${name} is not defined`)
  return v
}
function luminance(hex) {
  const m = String(hex).match(/^#([0-9a-f]{6})$/i)
  assert.ok(m, `not an opaque hex colour: ${hex}`)
  const [r, g, b] = [0, 2, 4]
    .map((i) => parseInt(m[1].slice(i, i + 2), 16) / 255)
    .map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4))
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}
function contrast(a, b) {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x)
  return (hi + 0.05) / (lo + 0.05)
}
/** every text token under 4.5:1 on the overdue fill in `theme` */
function lowPairs(blocks, theme, name = '--color-overdue-row') {
  const fill = token(blocks, theme, name)
  return ['--color-fg', '--color-muted']
    .map((t) => ({ theme: theme || 'default', t, ratio: +contrast(token(blocks, theme, t), fill).toFixed(2) }))
    .filter((r) => r.ratio < 4.5)
}
/** reddish: red is the strongest channel */
function reddish(hex) {
  const [r, g, b] = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16))
  return r > g + 16 && r > b + 16
}
const BLOCKS = blocksOf(VARS)

describe('--color-overdue-row: one per theme family, readable', () => {
  it('set in :root and in :root[data-theme^="light"], the two differ, both reddish', () => {
    const d = BLOCKS.find((b) => b.sels.includes(':root') && '--color-overdue-row' in b.decls)?.decls['--color-overdue-row']
    const l = BLOCKS.find((b) => b.sels.includes(':root[data-theme^="light"]') && '--color-overdue-row' in b.decls)?.decls['--color-overdue-row']
    assert.ok(d && l, `${d} / ${l}`)
    assert.notEqual(d, l)
    assert.ok(reddish(d) && reddish(l), `${d} ${l}`)
  })
  for (const th of THEMES) {
    it(`${th || 'default'}: --color-fg and --color-muted >= 4.5:1 on it`, () => {
      assert.deepEqual(lowPairs(BLOCKS, th), [])
    })
  }
  it('control: the dark fill in the light family fails', () => {
    const bad = blocksOf(`${VARS}\n:root[data-theme^="light"] { --color-overdue-row: #4a1a1f; }`)
    assert.ok(lowPairs(bad, 'light').length > 0)
  })
  it('control: a grey fill is not reddish', () => {
    assert.equal(reddish('#cccccc'), false)
  })
})

/* ---- the page ---- */
const style = PAGE.slice(PAGE.indexOf('<style'))
const at = (re) => { const m = style.match(re); return m ? m.index : -1 }

describe('issues.vue marks overdue rows and cards', () => {
  it('row and card carry :data-overdue from issueOverdue on the minute clock', () => {
    assert.match(PAGE, /const minuteNow = useMinuteNow\(\)/)
    assert.match(PAGE, /issueOverdue\(issue, minuteNow\.value\)/)
    const row = PAGE.slice(PAGE.indexOf('data-test="issues-row"'), PAGE.indexOf('@click="onRowActivate(issue)"'))
    const card = PAGE.slice(PAGE.indexOf('data-test="issues-card"'), PAGE.indexOf('@click="onCardActivate(issue)"'))
    assert.match(row, /:data-overdue="overdueAttr\(issue\)"/)
    assert.match(card, /:data-overdue="overdueAttr\(issue\)"/)
  })
  it('the clock ticks once a minute and stops on unmount', () => {
    assert.match(CLOCK, /everyMs = 60_000/)
    assert.match(CLOCK, /setInterval\(/)
    assert.match(CLOCK, /onUnmounted\([\s\S]*clearInterval\(id\)/)
  })
  it('the tint is drawn, and checked, hover and selected come after it', () => {
    const row = at(/\.issues-row\[data-overdue='true'\] > td \{ background: var\(--color-overdue-row\); \}/)
    const card = at(/\.issues-card\[data-overdue='true'\] \{ background: var\(--color-overdue-row\);/)
    assert.ok(row > -1 && card > -1, `${row} ${card}`)
    assert.ok(at(/\.issues-row\[data-checked='true'\] > td/) > row)
    assert.ok(at(/\.issues-row:hover td \{/) > row)
    assert.ok(at(/\.issues-row\[data-selected="true"\] td \{/) > row)
    assert.ok(at(/\.issues-card\[data-selected="true"\] \{/) > card)
  })
})

/* ---- SPL-9005: the marker stays when hovered, selected or checked ---- */
const STATE_FILLS = ['--color-overdue-row-hover', '--color-overdue-row-selected']

describe('SPL-9005: hover and selected overdue fills, readable and reddish', () => {
  for (const name of STATE_FILLS) {
    for (const th of THEMES) {
      it(`${th || 'default'}: ${name} is reddish, --color-fg and --color-muted >= 4.5:1 on it`, () => {
        assert.ok(reddish(token(BLOCKS, th, name)), token(BLOCKS, th, name))
        assert.deepEqual(lowPairs(BLOCKS, th, name), [])
      })
    }
  }
  it('control: a selected fill too deep for the light family fails 4.5:1', () => {
    const bad = blocksOf(`${VARS}\n:root[data-theme^="light"] { --color-overdue-row-selected: #eeaba4; }`)
    assert.ok(lowPairs(bad, 'light', '--color-overdue-row-selected').length > 0)
  })
  it('control: the plain --color-selected of a light theme is not reddish', () => {
    assert.equal(reddish(token(BLOCKS, 'light', '--color-selected')), false)
  })
})

describe('SPL-9005: issues.vue keeps the overdue look over hover, selected and checked', () => {
  const sel = at(/\.issues-row\[data-selected="true"\] td \{/)
  const hov = at(/\.issues-row:hover td \{/)
  const chk = at(/\.issues-row\[data-checked='true'\] > td/)
  it('the row: a red bar in every state, the state fills after the plain ones', () => {
    assert.match(style, /\.issues-row\[data-overdue='true'\] > td:first-child \{ box-shadow: inset var\(--select-bar-w\) 0 0 var\(--color-danger\); \}/)
    const h = at(/\.issues-row\[data-overdue='true'\]:hover > td \{ background: var\(--color-overdue-row-hover\); \}/)
    const s = at(/\.issues-row\[data-overdue='true'\]\[data-selected="true"\] > td,\s*\.issues-row\[data-overdue='true'\]\[data-checked='true'\] > td,\s*\.issues-table \.issues-row\[data-overdue='true'\]\[data-checked='true'\] > \.issues-c-key \{ background: var\(--color-overdue-row-selected\); \}/)
    assert.ok(h > hov && h > sel && h > chk, `${h} ${hov} ${sel} ${chk}`)
    assert.ok(s > h, `${s} ${h}`)
    assert.match(style, /\.issues-row\[data-overdue='true'\]\[data-selected="true"\] > td:first-child \{ box-shadow: inset var\(--select-bar-w\) 0 0 var\(--focus-ring\), inset calc\(2 \* var\(--select-bar-w\)\) 0 0 var\(--color-danger\); \}/)
  })
  it('the card: a red bar, the selected and checked overdue fill after the plain ones', () => {
    const plain = at(/\.issues-card\[data-selected="true"\] \{/)
    const s = at(/\.issues-card\[data-overdue='true'\]\[data-selected="true"\] \{ background: var\(--color-overdue-row-selected\);/)
    const c = at(/\.issues-card-li\[data-checked='true'\] > \.issues-card\[data-overdue='true'\] \{ background: var\(--color-overdue-row-selected\); \}/)
    assert.ok(s > plain && c > at(/\.issues-card-li\[data-checked='true'\] > \.issues-card \{/), `${s} ${plain} ${c}`)
    assert.match(style, /\.issues-card\[data-overdue='true'\] \{ background: var\(--color-overdue-row\); box-shadow: inset var\(--select-bar-w\) 0 0 var\(--color-danger\); \}/)
  })
})
