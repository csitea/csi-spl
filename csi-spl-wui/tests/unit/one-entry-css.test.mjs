// SPL-9682: Vite's preload helper with src/node/css/one-entry-css.mjs applied
// never adds a second main stylesheet. Browser proof:
// tests/e2e/one-entry-stylesheet.test.mjs.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { oneEntryCssPlugin, skipSecondEntryCss } from '../../src/node/css/one-entry-css.mjs'

const CHECK = 'if ((isCss ? preloadedHrefs.styles : preloadedHrefs.all).has(dep.href)) return;'
/** Would the helper add `file` to a page that links `styles`? */
function adds(file, styles) {
  const body = skipSecondEntryCss(`${CHECK} return true;`)
  const dep = new URL(`https://wui.example.net/_nuxt/${file}`)
  const all = new Set(styles.map((s) => `https://wui.example.net/_nuxt/${s}`))
  return new Function('isCss', 'dep', 'preloadedHrefs', body)(file.endsWith('.css'), dep, { all, styles: all }) === true
}

describe('one-entry-css', () => {
  it('skips the main stylesheet of another build', () => {
    assert.equal(adds('entry.DOqBzjrs.css', ['entry.DmxPDFyp.css']), false)
    assert.equal(adds('entry.a_-9Zz01.css', ['UiIcon.AAAAAAAA.css', 'entry.DmxPDFyp.css']), false)
  })
  it('still adds the main stylesheet to a page that has none', () => {
    assert.equal(adds('entry.DOqBzjrs.css', ['UiIcon.AAAAAAAA.css']), true)
  })
  it('leaves every other file alone', () => {
    for (const f of ['UiIcon.ZyCRiI4Q.css', 'reentry.ZyCRiI4Q.css', 'entry.x.y.css', 'entry.ZyCRiI4Q.js']) {
      assert.equal(adds(f, ['entry.DmxPDFyp.css']), true, f)
    }
  })
  it('fails the build when Vite\'s helper has changed or is not there', () => {
    assert.throws(() => skipSecondEntryCss('export const __vitePreload = 1'), /SPL-9682/)
    assert.throws(() => oneEntryCssPlugin().generateBundle(), /SPL-9682/)
    const p = oneEntryCssPlugin()
    assert.equal(p.transform('x', '/src/app.vue'), null)
    p.transform(CHECK, '\0vite/preload-helper.js')
    p.generateBundle()
  })
})
