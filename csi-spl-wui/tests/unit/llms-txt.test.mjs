// spec 116 section 9 (SPL-10369): src/public/llms.txt and its parser
// (src/node/landing/llms-blocks.mjs), the one source of the landing page's
// "For AI bots" section. The rendered page is read in tests/e2e/blog.test.mjs.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { llmsBlocks } from '../../src/node/landing/llms-blocks.mjs'

const PUBLIC = join(dirname(fileURLToPath(import.meta.url)), '../../src/public')
const text = readFileSync(join(PUBLIC, 'llms.txt'), 'utf8')
const blocks = llmsBlocks(text)
const parts = blocks.flatMap((b) => b.lines.flat())

describe('llms.txt (spec 116 section 9)', () => {
  it('opens with its name and a one-paragraph summary, and stays within 1100 words', () => {
    assert.deepEqual(blocks.slice(0, 2).map((b) => b.tag), ['h3', 'blockquote'])
    const words = text.split(/\s+/).filter(Boolean).length
    // 1073 words with the two SPL-10427 parts, "Why you can rely on it" and "Also included"; next 50 is 1100
    assert.ok(words >= 350 && words <= 1100, String(words))
  })
  it('says right after the quote who it is for, what you get and that it stays open source (SPL-10406)', () => {
    const at = blocks.findIndex((b) => b.tag === 'blockquote')
    const heads = blocks.filter((b) => b.tag === 'h4').map((b) => b.lines[0][0].s)
    assert.equal(blocks[at + 1].lines[0][0].s, 'Who it is for')
    assert.deepEqual(heads.slice(0, 6), ['Who it is for', 'What you get', 'Why you can rely on it', 'Also included', 'Open source, always', 'What it is not'])
    assert.deepEqual(blocks[at + 3].lines.map((l) => l[0]), ['Any vendor:', 'Your own ground:', 'Everything as code:'].map((s) => ({ s, bold: true })))
  })
  it('lists the 30-day track record and pace of delivery in "What you get" (SPL-10417)', () => {
    const at = blocks.findIndex((b) => b.tag === 'h4' && b.lines[0][0].s === 'What you get')
    assert.ok(at >= 0)
    const ul = blocks[at + 2]
    assert.equal(ul?.tag, 'ul')
    const lines = ul.lines.map((l) => l.map((p) => p.s).join(''))
    assert.ok(lines.includes('Proven around the clock: spool-hub is built with spool-hub. Its own agents have worked day and night, every day, for more than 30 days.'))
    assert.ok(lines.includes('A steady pace: in the 30 days up to 2 January 2027, on average about 97 changes a day reached the main branch, about 19 of them new features, and more than 20 new versions a day were made.'))
  })
  it('has "Why you can rely on it" and "Also included" between "What you get" and "Open source, always" (SPL-10427)', () => {
    const at = blocks.findIndex((b) => b.tag === 'h4' && b.lines[0][0].s === 'Why you can rely on it')
    assert.ok(at >= 0)
    const [why, , also] = blocks.slice(at + 1, at + 4)
    assert.deepEqual(why.lines.map((l) => l[0].s), ['Try it first:', 'Checked before it ships:', 'Backed up:', 'Under your control:', 'Costs in view:', 'Explained in plain words:', 'Open to your visitors:'])
    assert.deepEqual(also.lines.map((l) => l[0].s), ['19 languages:', 'Made for the phone too:', 'Working hours:', 'Expenses:', 'An API with its own description:'])
    /* the demo asks for a sign-in (spec 077 3.4): never "without an account" */
    assert.match(why.lines[0].map((p) => p.s).join(''), /sign in with Google, Facebook or LinkedIn/)
  })
  it('uses only the markdown the section renders: no mark is left in the text', () => {
    for (const p of parts) assert.doesNotMatch(p.s, /\*\*|`|\]\(|^#|^>|\{\{/, p.s)
  })
  it('every site link names a help page, a file or a public page that exists', () => {
    const help = JSON.parse(readFileSync(join(PUBLIC, 'help-md/pages.json'), 'utf8')).pages.map((p) => `/help/${p.slug}`)
    const site = parts.map((p) => p.href).filter((h) => h?.startsWith('/'))
    assert.ok(site.length > 8)
    for (const h of site) assert.ok(['/login', '/help', '/blog', '/about', ...help].includes(h) || existsSync(join(PUBLIC, h)), h)
  })
  it('parses each form, text around a mark kept, and a blank line ends a list', () => {
    assert.deepEqual(llmsBlocks('## T\n\n- a `b` c\n- **d**: [e](/f)\n\n- g\n1. h\n2 i\n'), [
      { tag: 'h4', lines: [[{ s: 'T' }]] },
      { tag: 'ul', lines: [[{ s: 'a ' }, { s: 'b', code: true }, { s: ' c' }], [{ s: 'd', bold: true }, { s: ': ' }, { s: 'e', href: '/f' }]] },
      { tag: 'ul', lines: [[{ s: 'g' }]] },
      { tag: 'ol', lines: [[{ s: 'h' }]] },
      { tag: 'p', lines: [[{ s: '2 i' }]] },
    ])
    assert.deepEqual(llmsBlocks(''), [])
  })
})
