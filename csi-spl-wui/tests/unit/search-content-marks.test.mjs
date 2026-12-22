// SPL-8860: the searched words marked in the opened content - the query terms
// and the text-node walker (src/utils/search-content-marks.mjs).
// Run: node tests/unit/search-content-marks.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { MARK_LIMITS, MARK_MAX_TOTAL, contentMarkSpans, firstOf, searchMarkTerms, skipsElement, termRanges } from '../../src/utils/search-content-marks.mjs'

/* a tiny DOM: what the walker reads (nodeType, nodeName, nodeValue, childNodes, getAttribute) */
const txt = (s) => ({ nodeType: 3, nodeName: '#text', nodeValue: s })
const el = (tag, attrs, ...kids) => ({
  nodeType: 1,
  nodeName: tag.toUpperCase(),
  childNodes: kids.map((k) => (typeof k === 'string' ? txt(k) : k)),
  getAttribute: (n) => (attrs && n in attrs ? attrs[n] : null),
})
/** the marked text of each span, in document order */
const marked = (root, q) => contentMarkSpans(root, searchMarkTerms(q)).map(({ node, start, end }) => node.nodeValue.slice(start, end))

describe('searchMarkTerms: the free text of a query', () => {
  it('words, a phrase, a prefix', () => {
    assert.deepEqual(searchMarkTerms('versions "hub api" gre*'), [
      { words: ['versions'], prefix: false },
      { words: ['hub', 'api'], prefix: false },
      { words: ['gre'], prefix: true },
    ])
  })
  it('operators, negations, OR / AND / NOT and parentheses mark nothing', () => {
    const terms = searchMarkTerms('in:lobby from:"Ann Lee" (deploy OR ship) -draft NOT wip AND is:open')
    assert.deepEqual(terms.map((t) => t.words), [['deploy'], ['ship']])
  })
  it('an empty query or one with no letter or digit has no terms', () => {
    assert.deepEqual(searchMarkTerms(''), [])
    assert.deepEqual(searchMarkTerms('   !!! '), [])
    assert.deepEqual(searchMarkTerms(undefined), [])
  })
})

describe('termRanges: as the search matches', () => {
  it('plain: a whole word, every occurrence', () => {
    assert.deepEqual(termRanges('versions and versions', searchMarkTerms('versions')), [[0, 8], [13, 21]])
  })
  it('mixed case matches case-insensitively', () => {
    assert.deepEqual(termRanges('Versions VERSIONS vErSiOnS', searchMarkTerms('versions')).length, 3)
  })
  it('a word inside a longer word is not a match; word* is a prefix', () => {
    assert.deepEqual(termRanges('subversions version', searchMarkTerms('version')), [[12, 19]])
    assert.deepEqual(termRanges('greet green', searchMarkTerms('gre*')), [[0, 3], [6, 9]])
  })
  it('two words each match; a phrase only in order', () => {
    assert.deepEqual(termRanges('deploy then ship', searchMarkTerms('ship deploy')), [[0, 6], [12, 16]])
    assert.deepEqual(termRanges('hub api / api hub', searchMarkTerms('"hub api"')), [[0, 7]])
  })
  it('letters outside ASCII match as words', () => {
    assert.deepEqual(termRanges('Версии и версии', searchMarkTerms('версии')), [[0, 6], [9, 15]])
  })
  it('no match: no ranges', () => {
    assert.deepEqual(termRanges('nothing here', searchMarkTerms('versions')), [])
  })
})

describe('contentMarkSpans: text nodes only', () => {
  it('plain and mixed case across nodes', () => {
    const root = el('div', null, el('p', null, 'Versions list'), el('p', null, 'no versions'))
    assert.deepEqual(marked(root, 'versions'), ['Versions', 'versions'])
  })
  it('two words', () => {
    const root = el('p', null, 'deploy, ', el('strong', null, 'ship'), ' it')
    assert.deepEqual(marked(root, 'deploy ship'), ['deploy', 'ship'])
  })
  it('a word inside a link text is marked; its href is never read', () => {
    const root = el('p', null, el('a', { href: 'https://example.com/versions' }, 'see versions'))
    const spans = contentMarkSpans(root, searchMarkTerms('versions'))
    assert.equal(spans.length, 1)
    assert.equal(spans[0].node.nodeValue, 'see versions')
  })
  it('inline code is marked (text the reader sees); fenced code and editable fields are not', () => {
    const root = el('div', null,
      el('p', null, el('code', { class: 'code-inline' }, 'versions')),
      el('pre', null, el('code', null, 'versions')),
      el('div', { class: 'md code-block wide' }, el('span', null, 'versions')),
      el('textarea', null, 'versions'),
      el('div', { contenteditable: 'plaintext-only' }, 'versions'),
      el('div', { contenteditable: 'false' }, 'versions'))
    assert.deepEqual(marked(root, 'versions'), ['versions', 'versions'])
    assert.equal(skipsElement(el('pre', null)), true)
    assert.equal(skipsElement(el('code', null)), false)
  })
  it('HTML-like text stays text: offsets into the text, nothing parsed', () => {
    const root = el('p', null, '<b>versions</b> & <img src=x onerror=alert(1)>')
    const spans = contentMarkSpans(root, searchMarkTerms('versions'))
    assert.deepEqual(spans.map((s) => [s.start, s.end]), [[3, 11]])
    assert.equal(root.childNodes.length, 1, 'the walker adds no node')
    assert.deepEqual(marked(root, 'img onerror'), ['img', 'onerror'])
  })
  it('no match, no terms or no root: no spans', () => {
    const root = el('p', null, 'nothing here')
    assert.deepEqual(marked(root, 'versions'), [])
    assert.deepEqual(marked(root, ''), [])
    assert.deepEqual(contentMarkSpans(null, searchMarkTerms('x')), [])
  })
})

/* SPL-8860 W1 (a-791 FAIL 0ebec1be): a very long document or a broad query stops cleanly */
/* a clock that never moves: only the cap under test can stop the scan, not a loaded box's wall clock (c-304 R7 W1 bc15fc3c) */
const NO_TIME_BUDGET = Object.freeze({ now: () => 0 })
describe('the caps: a long document or a broad query never walks or marks without bound', () => {
  it('a huge text node with 100 000 hits of a* gives at most maxSpans spans, flagged truncated', () => {
    const root = el('div', null, 'a '.repeat(100000))
    const spans = contentMarkSpans(root, searchMarkTerms('a*'))
    assert.equal(spans.length, MARK_LIMITS.maxSpans)
    assert.equal(spans.truncated, true)
    assert.deepEqual([spans[0].start, spans[1].start], [0, 2], 'the first hits, in order')
  })
  it('termRanges(text, terms, max) keeps the first max matches of every term, merged', () => {
    const terms = searchMarkTerms('a b')
    assert.deepEqual(termRanges('b a b a', terms, 2), [[0, 1], [2, 3]])
    assert.equal(termRanges('a '.repeat(1000), terms).length, 1000, 'no max: every match')
  })
  it('50 000 paragraphs with one hit each: stops at maxSpans, not at the last node', () => {
    const root = el('div', null, ...Array.from({ length: 50000 }, (_, i) => el('p', null, `line ${i} versions`)))
    const spans = contentMarkSpans(root, searchMarkTerms('versions'), NO_TIME_BUDGET)
    assert.equal(spans.length, MARK_LIMITS.maxSpans)
    assert.equal(spans.truncated, true)
  })
  it('the node budget: a document of nodes with no hit stops after maxNodes', () => {
    let walked = 0
    const quiet = () => ({ nodeType: 3, nodeName: '#text', get nodeValue() { walked++; return 'nothing' } })
    const root = { nodeType: 1, nodeName: 'DIV', childNodes: Array.from({ length: 30000 }, quiet), getAttribute: () => null }
    const spans = contentMarkSpans(root, searchMarkTerms('versions'), { ...NO_TIME_BUDGET, maxNodes: 1000 })
    assert.equal(walked, 1000)
    assert.equal(spans.truncated, true)
  })
  it('the time budget: a scan past budgetMs stops, with the spans found so far', () => {
    let clock = 0
    const now = () => clock
    const ticking = (i) => ({ nodeType: 3, nodeName: '#text', get nodeValue() { clock += 1; return `hit ${i}` } })
    const root = { nodeType: 1, nodeName: 'DIV', childNodes: Array.from({ length: 10000 }, (_, i) => ticking(i)), getAttribute: () => null }
    const spans = contentMarkSpans(root, searchMarkTerms('hit'), { budgetMs: 100, maxSpans: 100000, now })
    assert.equal(spans.truncated, true)
    assert.ok(spans.length > 0 && spans.length < 200, `stopped near the budget: ${spans.length}`)
  })
  it('a small document is not truncated', () => {
    const spans = contentMarkSpans(el('p', null, 'versions and versions'), searchMarkTerms('versions'))
    assert.equal(spans.length, 2)
    assert.equal(spans.truncated, false)
  })
  it('firstOf: the page paints at most MARK_MAX_TOTAL ranges across every body, in order', () => {
    const bodies = Array.from({ length: 10 }, (_, b) => Array.from({ length: MARK_LIMITS.maxSpans }, (_, i) => `${b}:${i}`))
    const all = firstOf(bodies)
    assert.equal(all.length, MARK_MAX_TOTAL)
    assert.equal(all[0], '0:0')
    assert.deepEqual(firstOf([[1, 2], [3]], 10), [1, 2, 3])
  })
})
