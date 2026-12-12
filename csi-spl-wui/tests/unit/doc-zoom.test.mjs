// SPL-7594: the Qto doc viewer's fit keeps the content's width/height ratio
// and stays inside the viewport less its pads; a paragraph code block's whole
// source is found by its place among the blocks the page draws (review W2:
// an empty fence or a ```dot diagram never shifts which block opens); a
// click on a video's own control bar stays the player's.
//   node --test tests/unit/doc-zoom.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { markdownTree } from '../../src/utils/markdown.mjs'
import { importTs } from './lib/load-ts.mjs'

const { VIDEO_BAR_PX, ZOOM_PAD, codeBlocksOf, inVideoBar, zoomFit } = await importTs('src/utils/doc-zoom.ts')
const { isDotLang } = await importTs('src/utils/dot-diagram.ts')

const AW = (vw) => vw - 2 * ZOOM_PAD.side
const AH = (vh) => vh - ZOOM_PAD.top - ZOOM_PAD.bottom

describe('zoomFit', () => {
  const cases = [[300, 100, 1280, 800], [100, 300, 1280, 800], [1, 1, 390, 844], [4000, 3000, 390, 844], [640, 360, 844, 390]]
  for (const [w, h, vw, vh] of cases) {
    it(`${w}x${h} in ${vw}x${vh}: same ratio, inside, touching one side`, () => {
      const f = zoomFit(w, h, vw, vh)
      assert.ok(f)
      assert.ok(Math.abs(f.width / f.height - w / h) / (w / h) < 1e-9, JSON.stringify(f))
      assert.ok(f.width <= AW(vw) + 1e-9 && f.height <= AH(vh) + 1e-9, JSON.stringify(f))
      assert.ok(Math.abs(f.width - AW(vw)) < 1e-9 || Math.abs(f.height - AH(vh)) < 1e-9, 'covers as much as possible')
    })
  }
  it('no size yet is null', () => {
    assert.equal(zoomFit(0, 10, 800, 600), null)
    assert.equal(zoomFit(10, NaN, 800, 600), null)
  })
  it('the phone gutter is 16px', () => assert.equal(ZOOM_PAD.side, 16))
})

/* the blocks as the read paragraph draws them (MdRun: bare markdown, breaks and html on) */
const blocks = (body) => codeBlocksOf(markdownTree(body, { breaks: true, html: true }), isDotLang)

describe('codeBlocksOf', () => {
  const body = 'Run it.\n\n```bash\necho one\necho two\n```\n\ntext\n\n~~~dot\ndigraph { a -> b }\n~~~\n\n```\nplain\n```\n'
  it('finds each drawn code block, its language and its whole source; a dot fence is a diagram, not a block', () => {
    assert.deepEqual(blocks(body), [{ text: 'echo one\necho two', lang: 'bash' }, { text: 'plain', lang: '' }])
  })
  it('W2: an empty fence is a block of its own and does not shift the next one', () => {
    const b = blocks('```\n```\n\nthen\n\n```sh\nls -la\n```\n')
    assert.equal(b.length, 2, JSON.stringify(b))
    assert.deepEqual(b[0], { text: '', lang: '' })
    assert.deepEqual(b[1], { text: 'ls -la', lang: 'sh' })
  })
  it('a 30-line fence comes back whole (the card shows 20)', () => {
    const lines = Array.from({ length: 30 }, (_, i) => `echo line-${i + 1}`)
    assert.deepEqual(blocks('```bash\n' + lines.join('\n') + '\n```'), [{ text: lines.join('\n'), lang: 'bash' }])
  })
  it('no text, no block', () => assert.deepEqual(blocks(''), []))
})

describe('inVideoBar', () => {
  it(`the bottom ${VIDEO_BAR_PX}px of a video are its control bar`, () => {
    assert.equal(inVideoBar(400, 400 - VIDEO_BAR_PX + 1), true)
    assert.equal(inVideoBar(400, 399), true)
    assert.equal(inVideoBar(400, 400 - VIDEO_BAR_PX - 1), false)
    assert.equal(inVideoBar(400, 100), false)
  })
})
