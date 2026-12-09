// SPL-7606 (spec 027, lazy-load study Batch 1 C2): code-fence-core.mjs is the
// composer's side of code blocks, split out of code-blocks.mjs and
// code-view.mjs so the composer no longer pulls the body renderer into the
// first download. These pin that nothing changed on the way:
//   - code-blocks.mjs and code-view.mjs name the very same functions;
//   - codeBlocksOf, which the send limit now reads, gives exactly the code
//     blocks parseBody renders, plain and {{wiki}} bodies alike;
//   - the core imports nothing, so it can never pull the renderer back.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import * as core from '../../src/utils/code-fence-core.mjs'
import * as blocks from '../../src/utils/code-blocks.mjs'
import * as view from '../../src/utils/code-view.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const big = (n) => Array.from({ length: n }, (_, i) => `line ${i}`).join('\n')

const BODIES = [
  '',
  'plain text, no code',
  'a `inline` word and ``two`` ticks',
  '```\ncode\n```',
  '```js\nconst a = 1\n```\ntext after',
  'before ```js\nmid-line opener``` after',
  '```unclosed at line start\nruns to the end',
  'mid-line ``` unclosed stays text',
  '````\nfour ``` inside\n````',
  '```\r\nCRLF body\r\n```',
  '{{wiki}}\n# Title\n- item\n```py\nprint(1)\n```\n> quote\n{{/wiki}}',
  '{{wiki}}\n```\n{{/wiki}} inside a fence\n```\n{{/wiki}}\nafter ```sh\nls\n```',
  '{{wiki}}\n```md\nunclosed in wiki\n{{/wiki}}',
  '{{wiki}} not alone on its line\n```\nx\n```',
  'two ```a\n1\n``` and ```b\n2\n```',
  '```text\n' + big(151) + '\n```',
  '{{wiki}}\n```\n' + big(160) + '\n```\n{{/wiki}}',
  '```\n' + 'x'.repeat(9001) + '\n```',
]

describe('code-fence-core (SPL-7606)', () => {
  it('code-blocks.mjs re-exports the composer helpers unchanged', () => {
    for (const n of ['normalizeNewlines', 'tokenize', 'fenceStateAt', 'exitFence', 'closeOpenFence', 'wikiRegions']) {
      assert.equal(blocks[n], core[n], n)
    }
  })
  it('code-view.mjs re-exports the page size and the send limit unchanged', () => {
    for (const n of ['A4_PAGE', 'MAX_SEND_PAGES', 'SEND_LIMIT', 'countLines', 'measureCode', 'overSendLimit', 'oversizeBlocks', 'sendLimitError']) {
      assert.equal(view[n], core[n], n)
    }
  })
  it('codeBlocksOf gives exactly the code blocks parseBody renders', () => {
    for (const body of BODIES) {
      const want = blocks.parseBody(body).filter((b) => b.type === 'code')
      assert.deepEqual(core.codeBlocksOf(body), want, JSON.stringify(body.slice(0, 60)))
    }
  })
  it('the send limit still refuses a snippet over 3 A4, in a plain or a {{wiki}} body', () => {
    assert.equal(core.sendLimitError('```text\n' + big(150) + '\n```'), null)
    assert.equal(core.sendLimitError(BODIES[15])?.key, 'code.too_big')
    assert.equal(core.sendLimitError(BODIES[16])?.blocks[0].lines, 160)
    assert.equal(core.sendLimitError(BODIES[17])?.blocks[0].chars, 9001)
  })
  it('imports nothing, so the composer never pulls the renderer back', () => {
    const src = readFileSync(join(WUI, 'src/utils/code-fence-core.mjs'), 'utf8')
    assert.equal(/^\s*import\b|\bimport\s*\(/m.test(src), false)
  })
})
