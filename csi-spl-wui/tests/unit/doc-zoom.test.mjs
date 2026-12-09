// SPL-7594: the Qto doc viewer's fit keeps the content's width/height ratio
// and stays inside the viewport less its pads; a paragraph fence's whole
// source is found by its index.
//   node --test tests/unit/doc-zoom.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { ZOOM_PAD, nthFence, zoomFit } from '../../src/utils/doc-zoom.mjs'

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

describe('nthFence', () => {
  const body = 'Run it.\n\n```bash\necho one\necho two\n```\n\ntext\n\n~~~dot\ndigraph { a -> b }\n~~~\n\n```\nplain\n```\n'
  it('finds each fence, its language and its whole source', () => {
    assert.deepEqual(nthFence(body, 0), { text: 'echo one\necho two', lang: 'bash' })
    assert.deepEqual(nthFence(body, 1), { text: 'digraph { a -> b }', lang: 'dot' })
    assert.deepEqual(nthFence(body, 2), { text: 'plain', lang: '' })
  })
  it('past the last, a negative index or no text is null', () => {
    assert.equal(nthFence(body, 3), null)
    assert.equal(nthFence(body, -1), null)
    assert.equal(nthFence('', 0), null)
  })
})
