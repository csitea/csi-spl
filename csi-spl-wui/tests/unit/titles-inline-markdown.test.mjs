// Collapsed topic title inline markdown (SPL-8870):
//   - titleInlineParts (code-blocks.mjs): bold (** / __), italic (* / _),
//     inline code (`...`), links ([label](url) and bare URLs), mentions
//   - block stripping (headings, quotes, lists, fences, {{wiki}}, newlines)
//   - sanitization: raw HTML (<img onerror=...>, <script>) and javascript:/data:
//     links stay text; never v-html
//   - boundary cases and 90-code-point visible-text truncation
//   - MessageCard / useCardTitle / MessageRuns / useCardPointer wiring
//
// Run: node --test tests/unit/titles-inline-markdown.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { computed, ref } from 'vue'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'
import { titleInlineParts } from '../../src/utils/code-blocks.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')

describe('titleInlineParts: inline markdown rendering', () => {
  it('parses bold, italic, inline code and a link in one title', () => {
    const parts = titleInlineParts('**Deploy** *ready* in `csi-spl-wui` — [see docs](https://example.com/docs)')
    assert.deepEqual(parts, [
      { type: 'strong', text: 'Deploy' },
      { type: 'text', text: ' ' },
      { type: 'em', text: 'ready' },
      { type: 'text', text: ' in ' },
      { type: 'inline', text: 'csi-spl-wui' },
      { type: 'text', text: ' — ' },
      { type: 'link', text: 'see docs', href: 'https://example.com/docs' },
    ])
  })

  it('supports __bold__, _italic_, bare URLs and @mentions', () => {
    const parts = titleInlineParts('__Alert__ for @CLE-07: _check_ https://example.com/a')
    assert.deepEqual(parts, [
      { type: 'strong', text: 'Alert' },
      { type: 'text', text: ' for ' },
      { type: 'mention', text: '@CLE-07' },
      { type: 'text', text: ': ' },
      { type: 'em', text: 'check' },
      { type: 'text', text: ' ' },
      { type: 'link', text: 'https://example.com/a', href: 'https://example.com/a' },
    ])
  })

  it('strips block markers so a collapsed title stays one inline line', () => {
    for (const [src, want] of [
      ['# **Heading** `x`', [{ type: 'strong', text: 'Heading' }, { type: 'text', text: ' ' }, { type: 'inline', text: 'x' }]],
      ['> Quoted *text*', [{ type: 'text', text: 'Quoted ' }, { type: 'em', text: 'text' }]],
      ['- [ ] Task **one**\n- **two**', [{ type: 'text', text: 'Task ' }, { type: 'strong', text: 'one' }, { type: 'text', text: ' ' }, { type: 'strong', text: 'two' }]],
      ['1. First\n2. Second', [{ type: 'text', text: 'First Second' }]],
      ['```js\nconst x = 1\n```', [{ type: 'text', text: 'const x = 1' }]],
      ['{{wiki}}\n## **Wiki**\n{{/wiki}}', [{ type: 'strong', text: 'Wiki' }]],
    ]) {
      assert.deepEqual(titleInlineParts(src), want, src)
    }
  })

  it('keeps hostile HTML and unsafe link schemes as plain text', () => {
    const img = '<img src=x onerror=alert(1)> <script>alert(1)</script>'
    assert.deepEqual(titleInlineParts(img), [{ type: 'text', text: img }])
    for (const bad of [
      '[click](javascript:alert(1))',
      '[click](data:text/html,<script>alert(1)</script>)',
      '[click](vbscript:msgbox(1))',
    ]) {
      const parts = titleInlineParts(bad)
      assert.equal(parts.some((p) => p.type === 'link'), false, bad)
      assert.equal(parts.map((p) => p.text).join(''), bad, bad)
    }
  })

  it('boundary cases: empty, prefix/suffix neighbours, trailing newline and 90-char cut', () => {
    const cases = [
      ['', []],
      ['   \n\t  ', []],
      ['2*3*4', [{ type: 'text', text: '2*3*4' }]],
      ['foo_bar_baz', [{ type: 'text', text: 'foo_bar_baz' }]],
      ['rm *.log *.tmp', [{ type: 'text', text: 'rm *.log *.tmp' }]],
      ['x * not italic * y', [{ type: 'text', text: 'x * not italic * y' }]],
      ['**bold**\n', [{ type: 'strong', text: 'bold' }]],
      ['**bold**\r\n', [{ type: 'strong', text: 'bold' }]],
    ]
    for (const [input, expect] of cases) {
      assert.deepEqual(titleInlineParts(input), expect, JSON.stringify(input))
    }

    // Long URL keeps its href when visible text is under 90 chars
    const longUrl = 'https://example.com/' + 'path/'.repeat(25)
    const linked = titleInlineParts(`Read [guide](${longUrl}) now`)
    assert.deepEqual(linked, [
      { type: 'text', text: 'Read ' },
      { type: 'link', text: 'guide', href: longUrl },
      { type: 'text', text: ' now' },
    ])

    // Over 90 visible code points: cuts cleanly without splitting surrogate pairs
    const cut = titleInlineParts('**' + 'a'.repeat(89) + '😀' + 'ZZZZ**')
    const rendered = cut.map((p) => p.text).join('')
    assert.equal([...rendered].length, 91)
    assert.equal(rendered, 'a'.repeat(89) + '😀…')
    assert.equal(cut[0].type, 'strong')
  })
})

describe('MessageCard and useCardTitle wiring', () => {
  it('useCardTitle builds titleParts only in titles mode and falls back to file names', async () => {
    globalThis.computed ??= computed
    globalThis.ref ??= ref
    const mod = await importTsStubbed('src/composables/useCardHeight.ts', {
      '~/utils/viewport-resize': { onViewportResize: () => () => {} },
      '~/composables/useLinkPreviewRefs': { useLinkPreviewRefs: () => ref([]) },
    })
    const editing = ref(false)
    const files = ref([{ name: 'report.pdf' }])
    const collapsed = mod.useCardTitle(
      { msg: { msg_id: 'm1', body: '**Bold** `code` [link](https://example.com)' }, clipMode: 'titles' },
      editing,
      files,
    )
    assert.equal(collapsed.titleOnly.value, true)
    assert.deepEqual(collapsed.titleParts.value, [
      { type: 'strong', text: 'Bold' },
      { type: 'text', text: ' ' },
      { type: 'inline', text: 'code' },
      { type: 'text', text: ' ' },
      { type: 'link', text: 'link', href: 'https://example.com/' },
    ])
    assert.equal(collapsed.titleText.value, 'Bold code link')

    const rows = mod.useCardTitle(
      { msg: { msg_id: 'm2', body: '**Bold**' }, clipMode: 'rows' },
      editing,
      files,
    )
    assert.equal(rows.titleOnly.value, false)
    assert.deepEqual(rows.titleParts.value, [])

    const fileOnly = mod.useCardTitle(
      { msg: { msg_id: 'm3', body: '' }, clipMode: 'titles' },
      editing,
      files,
    )
    assert.deepEqual(fileOnly.titleParts.value, [{ type: 'text', text: 'report.pdf' }])
  })

  it('MessageCard renders titleParts via MessageRuns with nowrap and link click isolation', () => {
    const card = read('src/components/MessageCard.vue')
    const start = card.indexOf('v-if="titleOnly"')
    const end = card.indexOf('v-else', start)
    const block = card.slice(start, end)
    assert.match(block, /<MessageRuns :parts="titleParts" \/>/)
    assert.doesNotMatch(card.replace(/<!--[\s\S]*?-->/g, ''), /v-html/)
    assert.match(card, /\.msg-title__text :deep\(\.code-inline\),\s*\.msg-title__text :deep\(\.msg-link\)\s*\{\s*white-space:\s*nowrap;/)

    const runs = read('src/components/MessageRuns.vue')
    assert.match(runs, /@click\.stop="onLink\(\$event, p\.href\)"/)
    const ptr = read('src/composables/useCardPointer.ts')
    assert.match(ptr, /const INTERACTIVE = 'a,/)
  })
})
