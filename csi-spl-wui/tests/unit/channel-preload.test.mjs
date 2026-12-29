// SPL-9966: 200.html asks for the message page's files at once
// (src/utils/channel-preload.mjs). modules/channel-preload.ts runs
// channelPreloadProblem on the 200.html of every build and fails it.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import vm from 'node:vm'
import { addChannelPreload, channelPreloadFiles, channelPreloadProblem } from '../../src/utils/channel-preload.mjs'

const PAGE = '/w/src/pages/channel/[name].vue', LAYOUT = '/w/src/layouts/default.vue'
const graph = {
  moduleChunk: {
    [PAGE]: '_nuxt/page.js', [LAYOUT]: '_nuxt/layout.js', '/w/src/components/Lazy.vue': '_nuxt/lazy.js',
    '/w/i18n/.split/en.json': '_nuxt/en.js', '/w/i18n/.split/fi.json': '_nuxt/fi.js', '/w/i18n/.split/more/fi.json': '_nuxt/fi-more.js',
  },
  chunks: {
    '_nuxt/page.js': { imports: ['_nuxt/shared.js', '_nuxt/entry.js'], css: ['_nuxt/page.css'] },
    '_nuxt/layout.js': { imports: ['_nuxt/shared.js'], css: [] },
    ...Object.fromEntries(['shared', 'entry', 'lazy', 'en', 'fi', 'fi-more'].map((n) => [`_nuxt/${n}.js`, { imports: [], css: [] }])),
  },
}
const opts = { base: '/', defaultLocale: 'en' }
const want = channelPreloadFiles(graph, [PAGE, LAYOUT])
const SHELL = '<html><head><script type="module" src="/_nuxt/entry.js" crossorigin></script>'
  + '<template id="spl-prefetch"><link rel="prefetch" as="script" crossorigin href="/_nuxt/page.js"></template></head><body></body></html>'
const html = addChannelPreload(SHELL, want, opts)
const problemOf = (files) => channelPreloadProblem(addChannelPreload(SHELL, { ...want, files }, opts), want, '/')

/** The links the script adds at an address. */
function linksAt(pathname, window = {}) {
  const added = []
  const document = { createElement: () => ({}), head: { appendChild: (e) => added.push(e) } }
  vm.runInNewContext(/<script>(.*?)<\/script>/s.exec(html)[1], { window, document, location: { pathname } })
  return added
}
const hrefs = (links) => links.map((l) => l.href.replace('/_nuxt/', '')).sort()

describe('channel preload: the list and the check every build runs', () => {
  it('is the static closure of page + layout, never a lazy chunk, and each catalogue on its own', () => {
    assert.deepEqual([...want.files].sort(), ['_nuxt/entry.js', '_nuxt/layout.js', '_nuxt/page.css', '_nuxt/page.js', '_nuxt/shared.js'])
    assert.deepEqual(want.byLocale, { en: ['_nuxt/en.js'], fi: ['_nuxt/fi.js'] })
    assert.throws(() => channelPreloadFiles(graph, ['/w/src/pages/gone.vue', LAYOUT]), /no chunk holds .*gone\.vue/)
  })
  it('passes the document it wrote', () => assert.equal(channelPreloadProblem(html, want, '/'), ''))
  it('fails a 200.html without the list', () => assert.match(channelPreloadProblem(SHELL, want, '/'), /no channel preload list/))
  it('fails a list naming a file outside the static import closure', () => {
    assert.match(problemOf([...want.files, '_nuxt/lazy.js']), /outside the page's static import closure: _nuxt\/lazy\.js/)
  })
  it('fails a list that misses a file of the closure', () => {
    assert.match(problemOf(['_nuxt/page.js']), /misses files of the closure: .*_nuxt\/shared\.js/)
  })
})

describe('channel preload: the script in the browser', () => {
  it('adds the links on a channel, the entry left to the document', () => {
    const links = linksAt('/channel/alerts')
    assert.deepEqual(hrefs(links), ['en.js', 'layout.js', 'page.css', 'page.js', 'shared.js'])
    for (const l of links) assert.deepEqual([l.rel, l.as, l.crossOrigin], l.href.endsWith('.css') ? ['preload', 'style', ''] : ['modulepreload', undefined, ''])
  })
  it('a language prefix takes that language\'s catalogue', () => {
    assert.deepEqual(hrefs(linksAt('/fi/channel/alerts')), ['fi.js', 'layout.js', 'page.css', 'page.js', 'shared.js'])
  })
  it('adds nothing on another address, or when the reader is leaving for the sign-in page', () => {
    for (const p of ['/', '/lobby', '/fi', '/channel', '/channel/', '/xx/channel/a', '/blog/channel/a']) assert.deepEqual(linksAt(p), [], p)
    assert.deepEqual(linksAt('/channel/alerts', { __spoolLeaving: 1 }), [])
  })
})
