// SPL-7594: the Qto doc viewer's fit keeps the content's width/height ratio
// and stays inside the viewport less its pads; a code block's whole source
// is the one the block was given (code-source.mjs).
//   node --test tests/unit/doc-zoom.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { ZOOM_PAD, zoomFit } from '../../src/utils/doc-zoom.mjs'
import { codeSourceOf, setCodeSource } from '../../src/utils/code-source.mjs'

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

describe('code-source', () => {
  /* W2 of the a-098 review: the viewer reads the block's own source, so nothing is counted in the text */
  it('gives back the whole source and language a block was given, the last one set', () => {
    const block = {}
    setCodeSource(block, 'a\nb', 'bash')
    assert.deepEqual(codeSourceOf(block), { text: 'a\nb', lang: 'bash' })
    setCodeSource(block, '', undefined)
    assert.deepEqual(codeSourceOf(block), { text: '', lang: '' }, 'an empty fence is a source, not a miss')
  })
  it('an unknown block, null or undefined is undefined (the caller falls back to the card text)', () => {
    assert.equal(codeSourceOf({}), undefined)
    assert.equal(codeSourceOf(null), undefined)
    assert.equal(codeSourceOf(undefined), undefined)
    setCodeSource(null, 'x', 'y')
  })
})
