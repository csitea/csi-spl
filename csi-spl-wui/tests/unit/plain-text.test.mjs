import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { plainRows, plainText } from '../../src/utils/plain-text.mjs'

// spec 082 AC1: a list row shows the text, never the markdown marks
describe('plainText (082 AC1)', () => {
  it('removes emphasis and keeps channel names and mentions', () => {
    assert.equal(plainText('Welcome to **#lobby**.'), 'Welcome to #lobby.')
    assert.equal(plainText('ask @c-001 in #ops'), 'ask @c-001 in #ops')
    assert.equal(plainText('*one* _two_ __three__ ~~four~~'), 'one two three four')
  })

  it('removes code ticks, link and image syntax', () => {
    assert.equal(plainText('`x`'), 'x')
    assert.equal(plainText('run ``a `b` c``'), 'run a `b` c')
    assert.equal(plainText('[docs](https://example.com)'), 'docs')
    assert.equal(plainText('see ![chart](https://example.com/c.png) now'), 'see chart now')
    assert.equal(plainText('<https://example.com>'), 'https://example.com')
  })

  it('removes block marks: quotes, headings, bullets, fences', () => {
    assert.equal(plainText('> quote'), 'quote')
    assert.equal(plainText('# Title'), 'Title')
    assert.equal(plainText('### Title ###'), 'Title')
    assert.equal(plainText('- one\n* two\n1. three'), 'one two three')
    assert.equal(plainText('- [x] done'), 'done')
    assert.equal(plainText('```sh\nls\n```'), 'ls')
  })

  it('leaves plain text that only looks like markup', () => {
    assert.equal(plainText('snake_case_name'), 'snake_case_name')
    assert.equal(plainText('2 * 3 * 4'), '2 * 3 * 4')
    assert.equal(plainText('#lobby'), '#lobby')
    assert.equal(plainText('\\*not bold\\*'), '*not bold*')
  })

  it('collapses whitespace and cuts at max with "…"', () => {
    assert.equal(plainText('  a\n\n  b  '), 'a b')
    assert.equal(plainText('a'.repeat(120), 100), 'a'.repeat(100) + '…')
    assert.equal(plainText('a'.repeat(100), 100), 'a'.repeat(100))
    assert.equal(plainText('ä'.repeat(101), 100), 'ä'.repeat(100) + '…')
    assert.equal(plainText('a'.repeat(120)), 'a'.repeat(120))
  })

  /* SPL-9798 (owner HUM-10, t1 88cf7e74 msg 47870c33): a title cut before its closing marks showed
     `**Goal: when a discussion gets more than 9 issues, ...` */
  it('drops an opening mark whose closing half was cut away (SPL-9798)', () => {
    assert.equal(plainText('**Goal: when a discussion gets more than 9 issues, it goes on'), 'Goal: when a discussion gets more than 9 issues, it goes on')
    assert.equal(plainText('__bold cut'), 'bold cut')
    assert.equal(plainText('*italic cut'), 'italic cut')
    assert.equal(plainText('see _italic cut'), 'see italic cut')
    assert.equal(plainText('run `code cut'), 'run code cut')
    assert.equal(plainText('~~struck cut'), 'struck cut')
    assert.equal(plainText('**done** and (**more'), 'done and (more')
  })

  it('keeps a mark the words really contain (SPL-9798)', () => {
    assert.equal(plainText('2 * 3 is 6, snake_case_name stays'), '2 * 3 is 6, snake_case_name stays')
    assert.equal(plainText('a ~ b and x _ y'), 'a ~ b and x _ y')
    assert.equal(plainText('\\*escaped stays'), '*escaped stays')
  })

  it('treats null and undefined as empty', () => {
    assert.equal(plainText(null), '')
    assert.equal(plainText(undefined, 10), '')
  })

  /* the table internal/plaintext/plaintext_test.go reads too: the hub's cards and the app's titles agree */
  it('gives the rows and the one-line text the hub gives (SPL-9574)', () => {
    const table = new URL('../../../csi-spl-api/src/go/spool-hub-api/internal/plaintext/testdata/plain-text-cases.json', import.meta.url)
    const cases = JSON.parse(readFileSync(table, 'utf8'))
    assert.ok(cases.length > 0)
    for (const c of cases) {
      assert.deepEqual(plainRows(c.in), c.rows, JSON.stringify(c.in))
      assert.equal(plainText(c.in), c.rows.join(' ').replace(/\s+/g, ' ').trim(), JSON.stringify(c.in))
    }
  })

  /* 16 times the text takes about 16 times as long, 100 and more when each mark reads to the end again.
     The ratio is judged, never milliseconds; the best of 5 tries counts. */
  it('takes linear time on marks that never close (SPL-9574)', () => {
    const took = (s) => {
      const start = performance.now()
      plainRows(s)
      plainText(s)
      return performance.now() - start
    }
    for (const mark of ['*a ', '**a ', '_a ', '++a ', '~~a ', '[a](', '[a](/x', '![', '[', '`a ``b ', '<http:a', ' ']) {
      const text = (n) => mark.repeat(n / mark.length) + 'x'
      for (let i = 0; i < 20; i++) took(text(3750)) /* compiled first: a cold run is no measure */
      let best = Infinity
      for (let i = 0; i < 5 && best >= 48; i++) {
        const small = Math.min(took(text(3750)), took(text(3750)), took(text(3750)))
        best = Math.min(best, took(text(60000)) / small)
      }
      assert.ok(best < 48, `60 KB of ${JSON.stringify(mark)} takes ${best.toFixed(0)} times as long as 3.75 KB, want about 16`)
    }
  })
})
