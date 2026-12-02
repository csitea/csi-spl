// SPL-7067: Qto plain-text copy, Shift+C / Shift+T key matching, and
// round-trip parity between Qto exported markdown and the message-card
// markdown renderer (MessageBody -> MarkdownBlock bare).
//
// Run: node tests/unit/doctree-copy.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'

import { markdownToHtml } from '../../src/utils/markdown.mjs'
import { looksLikeMarkdown, markdownSource } from '../../src/utils/code-blocks.mjs'
import { docToPlainText, qtoShortcutFor } from '../../src/utils/qto-copy.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const DIR = 'src/components/workspace-docs'

async function loadExport() {
  const tmp = mkdtempSync(join(tmpdir(), 'doctree-copy-'))
  try {
    for (const name of ['-doc-pics', '-doc-outline', '-doctree-export']) {
      const src = readFileSync(join(WUI, DIR, `${name}.ts`), 'utf8')
      const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
      writeFileSync(join(tmp, `${name}.mjs`), js.replace(/from '\.\/(-doc-pics|-doc-outline)'/g, "from './$1.mjs'"))
    }
    return await import(pathToFileURL(join(tmp, '-doctree-export.mjs')).href)
  } finally {
    rmSync(tmp, { recursive: true, force: true })
  }
}

const { branchToMarkdown } = await loadExport()

const FIXTURE_PREAMBLE = {
  id: 'r', outline: '', depth: 0, title: '',
  body: 'Intro **bold** and [docs](https://example.com).',
  attrs: {},
}

const FIXTURE_ITEMS = [
  {
    id: 'a', outline: '1', depth: 1, title: 'Goals',
    body: 'Read *carefully* with `code` and ++mark++.\n\n- First bullet\n- Second bullet\n\n1. Step one\n2. Step two',
    attrs: {},
  },
  {
    id: 'b', outline: '1.1', depth: 2, title: 'Code sample',
    body: '```bash\necho "# not a heading"\n```',
    attrs: { src: 'const x = 1', lang: 'ts' },
  },
  {
    id: 'c', outline: '1.2', depth: 2, title: 'Matrix',
    body: '| Col A | Col B |\n| --- | --- |\n| val 1 | val 2 |',
    attrs: {},
  },
]

describe('docToPlainText: plain text with no markdown markup', () => {
  it('strips heading hashes, inline marks, fences, list bullets and table pipes', () => {
    const text = docToPlainText(FIXTURE_ITEMS, 'Untitled', undefined, FIXTURE_PREAMBLE)
    assert.ok(text.includes('Intro bold and docs.'))
    assert.ok(text.includes('1 Goals'))
    assert.ok(text.includes('Read carefully with code and mark.'))
    assert.ok(text.includes('First bullet\nSecond bullet'))
    assert.ok(text.includes('Step one\nStep two'))
    assert.ok(text.includes('1.1 Code sample'))
    assert.ok(text.includes('echo "# not a heading"'))
    assert.ok(text.includes('const x = 1'))
    assert.ok(text.includes('1.2 Matrix'))
    assert.ok(text.includes('Col A\tCol B'))
    assert.ok(text.includes('val 1\tval 2'))
    assert.doesNotMatch(text, /^#/m)
    assert.doesNotMatch(text, /\*\*|\+\+|```|\| --- \|/)
    assert.doesNotMatch(text, /\[docs\]\(/)
  })
})

describe('qtoShortcutFor: Shift+C and Shift+T matching', () => {
  it('matches Shift+C -> copy_md and Shift+T -> copy_text', () => {
    assert.equal(qtoShortcutFor({ key: 'C', code: 'KeyC', shiftKey: true }), 'copy_md')
    assert.equal(qtoShortcutFor({ key: 'T', code: 'KeyT', shiftKey: true }), 'copy_text')
    assert.equal(qtoShortcutFor({ key: 'c', code: 'KeyC', shiftKey: false }), null)
    assert.equal(qtoShortcutFor({ key: 'C', code: 'KeyC', shiftKey: true, ctrlKey: true }), null)
    assert.equal(qtoShortcutFor({ key: 'C', code: 'KeyC', shiftKey: true, repeat: true }), null)
    assert.equal(qtoShortcutFor({ key: 'C', code: 'KeyC', shiftKey: true }, { enabled: false }), null)
    assert.equal(qtoShortcutFor({ key: 'C', code: 'KeyC', shiftKey: true }, { phone: true }), null)
  })
})

describe('round-trip parity: copied markdown renders identically on the message card', () => {
  it('renders headings, lists, code blocks and tables via MessageBody renderer', () => {
    const md = branchToMarkdown(FIXTURE_ITEMS, 'Untitled', undefined, FIXTURE_PREAMBLE).replace(/\n+$/, '')
    assert.equal(looksLikeMarkdown(md), true)
    const msgHtml = markdownToHtml(markdownSource(md), undefined, { breaks: true, html: true })
    assert.match(msgHtml, /<h1>1 Goals<\/h1>/)
    assert.match(msgHtml, /<h2>1\.1 Code sample<\/h2>/)
    assert.match(msgHtml, /<h2>1\.2 Matrix<\/h2>/)
    assert.match(msgHtml, /<ul>\s*<li>First bullet<\/li>\s*<li>Second bullet<\/li>\s*<\/ul>/)
    assert.match(msgHtml, /<ol>\s*<li>Step one<\/li>\s*<li>Step two<\/li>\s*<\/ol>/)
    assert.match(msgHtml, /<pre data-lang="bash"><code>echo &quot;# not a heading&quot;<\/code><\/pre>/)
    assert.match(msgHtml, /<pre data-lang="ts"><code>const x = 1<\/code><\/pre>/)
    assert.match(msgHtml, /<table><thead><tr><th>Col A<\/th><th>Col B<\/th><\/tr><\/thead><tbody><tr><td>val 1<\/td><td>val 2<\/td><\/tr><\/tbody><\/table>/)
  })
})
