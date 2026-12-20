// SPL-8687 (owner HUM-10, t1 a246789e, msg fabf093c): "I have selected the E
// option, but it does not show in the UI after I have selected it".
//
// A message card off screen skips its rendering (content-visibility: auto)
// and is sized from its remembered size (contain-intrinsic-size: auto 72px).
// A card that holds the focus renders normally. The browser records the
// remembered size only while contain-intrinsic-size `auto` applies, so when
// the estimate was switched off with content-visibility on a focused card, a
// card that grew while focused (a poll form that took its answer) came back
// at its OLD size for one frame when the focus left. The topic pane then
// lost its scroll under the pointer, and the click on the next poll's option
// was lost (tests/e2e/poll-answer-kept-topic.test.mjs drives it in Chrome).
//
// The rule held here: the estimate applies to every card; only
// content-visibility is switched off for a focused or swiping card.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const CARD = readFileSync(join(WUI, 'src/components/MessageCard.vue'), 'utf8')
const STYLE = CARD.slice(CARD.indexOf('<style'))

/** every rule of the card's style that declares `prop`: [{ selector, body }] */
function rulesWith(css, prop) {
  const out = []
  const noComments = css.replace(/\/\*[\s\S]*?\*\//g, '')
  for (const m of noComments.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
    if (new RegExp(`(^|[;\\s])${prop}\\s*:`).test(m[2])) out.push({ selector: m[1].trim(), body: m[2].trim() })
  }
  return out
}

describe('SPL-8687: a card keeps its size estimate while it holds the focus', () => {
  it('contain-intrinsic-size is declared on the bare .msg rule only', () => {
    const rules = rulesWith(STYLE, 'contain-intrinsic-size')
    assert.deepEqual(rules.map((r) => r.selector), ['.msg'], JSON.stringify(rules))
    assert.match(rules[0].body, /contain-intrinsic-size:\s*auto\s+72px/)
  })

  it('content-visibility: auto is still off for a focused or swiping card', () => {
    const rules = rulesWith(STYLE, 'content-visibility')
    assert.equal(rules.length, 1, JSON.stringify(rules))
    const sel = rules[0].selector
    for (const not of [':not(:focus-within)', ':not(.msg--swiping)', ':not(.msg--swipe-settle)']) assert.ok(sel.includes(not), `${sel} lacks ${not}`)
    assert.match(rules[0].body, /content-visibility:\s*auto/)
    assert.doesNotMatch(rules[0].body, /contain-intrinsic-size/)
  })
})
