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
  it('opens with its name and a one-paragraph summary, and stays within 500 words', () => {
    assert.deepEqual(blocks.slice(0, 2).map((b) => b.tag), ['h3', 'blockquote'])
    const words = text.split(/\s+/).filter(Boolean).length
    assert.ok(words >= 350 && words <= 500, String(words))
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
