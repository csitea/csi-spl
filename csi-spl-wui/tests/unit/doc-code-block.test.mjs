// SPL-6785: Qto doc view code blocks (fenced blocks in MarkdownBlock and section
// attrs.src code blocks) use CodeBlock.vue for copy (data-testid="code-copy")
// and syntax highlighting (CodeLines / useCodeLines), without leaving read mode
// when clicking tool buttons.
//
// Run: node tests/unit/doc-code-block.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'

import { markdownTree } from '../../src/utils/markdown.mjs'
import { lineText } from '../../src/utils/code-view.mjs'
import { highlightLines } from '../../src/utils/highlighter.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')

describe('Qto doc view code block wiring', () => {
  const view = read('src/components/workspace-docs/WorkspaceDocView.vue')
  /* SPL-7692: the paragraph's text run (MdRun) lives in -doc-md-run.ts, shared with the print */
  const run = read('src/components/workspace-docs/-doc-md-run.ts')
  const insert = read('src/composables/useDocInsert.ts')
  const mdBlock = read('src/components/MarkdownBlock.vue')
  const docsWs = read('src/components/DocsWorkspaceDoc.vue')
  const bgCss = read('src/components/workspace-docs/-doc-background.css')

  it('WorkspaceDocView renders paragraph markdown in bare mode and section attrs.src with CodeBlock', () => {
    assert.match(run, /h\(MarkdownBlock,\s*\{[^}]*bare:\s*true/)
    assert.match(view, /<MdRun v-if="r\.kind === 'text'" :text="r\.text" \/>/)
    assert.match(view, /data-test="ws-doc-src-view"/)
    assert.match(view, /<CodeBlock\s+:text="attr\(it,\s*'src'\)"\s+:lang="attr\(it,\s*'lang'\)"\s*\/>/)
  })

  /* SPL-7594: a click on the code's lines (or a picture) opens the viewer first; a tool button or any other spot keeps its old meaning */
  it('clicking CodeBlock tool buttons in read mode does not switch paragraph or section code into edit mode', () => {
    assert.match(view, /data-test="ws-doc-para"[\s\S]*?@click="zoomPara\(\$event, it\) \|\| onCodeTool\(\$event\) \|\| \(tapEdit\.clickEdits\(\$event, 'p:' \+ it\.id\) && editPara\(it\.id\)\)"/)
    assert.match(view, /data-test="ws-doc-src-view"[\s\S]*?@click="zoomCode\(\$event, it\) \|\| onCodeTool\(\$event\) \|\| \(tapEdit\.clickEdits\(\$event, 'c:' \+ it\.id\) && editCode\(it\.id\)\)"/)
    assert.match(view, /data-test="ws-doc-src"[\s\S]*?@blur="leaveCode\(it,\s*\(\$event\.target as HTMLTextAreaElement\)\.value\)"/)
    assert.match(insert, /const codeEditing = reactive\(new Set<string>\(\)\)/)
  })

  it('DocsWorkspaceDoc uses MarkdownBlock bare mode for view and preview', () => {
    assert.match(docsWs, /<MarkdownBlock :text="preview" bare \/>/)
    assert.match(docsWs, /<MarkdownBlock v-else :text="rendered" bare \/>/)
  })

  it('MarkdownBlock renders bare <pre> via CodeBlock and scopes pre CSS away from .code-lines', () => {
    assert.match(mdBlock, /if \(props\.bare && n\.tag === 'pre'\)[\s\S]*?return h\(CodeBlock/)
    assert.match(mdBlock, /\.md-block :deep\(pre:not\(\.code-lines\)\)/)
    assert.doesNotMatch(mdBlock, /\.md-block :deep\(pre\)\s*\{/)
  })

  it('Qto doc background themes define syntax highlight and code expand tokens', () => {
    for (const tok of ['--color-bg-3:', '--color-accent-2:', '--color-ok:', '--color-danger:', '--color-warn:']) {
      assert.ok(bgCss.includes(tok), `missing ${tok} in -doc-background.css`)
    }
  })
})

describe('fenced code block parsing and highlighting', () => {
  it('markdownTree extracts fenced block language for CodeBlock', () => {
    const tree = markdownTree('```bash\necho hello\n```', { breaks: true, html: true })
    assert.equal(tree.length, 1)
    assert.equal(tree[0].tag, 'pre')
    assert.equal(tree[0].attrs['data-lang'], 'bash')
  })

  it('highlightLines produces hljs-* tokens and preserves text verbatim', async () => {
    const src = 'echo "hello" && exit 0'
    const lines = await highlightLines(src, 'bash')
    assert.equal(lines.length, 1)
    assert.equal(lineText(lines[0]), src)
    assert.ok(lines[0].some((tok) => tok.cls.startsWith('hljs-')), JSON.stringify(lines))
  })
})
