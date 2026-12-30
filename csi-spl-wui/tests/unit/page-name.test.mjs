// SPL-10214 (owner HUM-10, t1 6a249c48, msg e5a70a0a): the browser tab shows
// the name of the open channel, discussion or issue. Every page names itself.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { pageName, pageNameHead } from '../../src/composables/usePageName.ts'
import { tabTitle, withUnread } from '../../src/utils/tab-title.mjs'

const SRC = join(dirname(fileURLToPath(import.meta.url)), '../../src')
const read = (rel) => readFileSync(join(SRC, rel), 'utf8')

describe('page name', () => {
  it('one clean line; the parts joined; nothing yet = no name', () => {
    assert.equal(pageName('SPL-1  a\n title '), 'SPL-1 a title')
    assert.equal(pageName(['Lanes', '', null, 'Monitoring']), 'Lanes · Monitoring')
    for (const none of ['', '  ', null, undefined, [], [null, '']]) assert.equal(pageName(none), '')
  })
  it('a very long title is cut at 100 characters, never inside one', () => {
    const cut = pageName('😀'.repeat(300))
    assert.equal([...cut].length, 100)
    assert.equal(cut, '😀'.repeat(99) + '…')
    assert.equal(pageName('x'.repeat(100)), 'x'.repeat(100))
  })
  it('right-to-left text stays; a bidi control does not reach the tab', () => {
    assert.equal(pageName('SPL-2 שלום עולם'), 'SPL-2 שלום עולם')
    assert.equal(pageName('a\u202eb\u2066c'), 'a b c')
  })
  it('no name gives no title, so the name below shows; an open discussion goes first', () => {
    assert.deepEqual(pageNameHead('', true), {})
    assert.deepEqual(pageNameHead('#lobby'), { title: '#lobby' })
    assert.deepEqual(pageNameHead('A title', true), { title: { textContent: 'A title', tagPriority: 'high' } })
  })
  it('the unread number stays in front (spec 079 FR-006)', () => {
    assert.equal(withUnread(tabTitle(pageName('#lobby'), 'spool-hub'), 1), '(1) #lobby · spool-hub')
  })
})

/* a page whose name is given by the component or composable that holds it */
const BY_COMPONENT = {
  'issues.vue': 'composables/useIssueOpen.ts',
  'views/[[kind]]/[[ref]].vue': 'components/ViewsPane.vue',
  'workspace/docs.vue': 'components/workspace-docs/WorkspaceDocsPage.vue',
}
/* pages that only send the reader on to another address */
const REDIRECTS = ['index.vue', 'search.vue', 'users.vue', 'settings/[[section]].vue']

const NAMES = /\busePageName\(|\busePublicSeo\(|\buseHead\(\{ title\b|\buseHead\(\(\) => \(\{ title\b/
/** Why a page has a name of its own or needs none; '' = it has none. */
function namedBy(file, src, sourceOf = read) {
  if (NAMES.test(src)) return 'page'
  if (BY_COMPONENT[file] && NAMES.test(sourceOf(BY_COMPONENT[file]))) return 'component'
  if (REDIRECTS.includes(file) || /<LegacyMonitoringRedirect \/>/.test(src)) return 'redirect'
  /* the sign-in and checkout screens: the tab names the workspace (SPL-6413) */
  if (/definePageMeta\(\{ layout: 'login'/.test(src)) return 'sign-in layout'
  const parent = 'pages/' + file.split('/')[0] + '.vue'
  if (file.includes('/') && existsSync(join(SRC, parent)) && NAMES.test(sourceOf(parent))) return 'parent'
  return ''
}

describe('every page gives the browser tab a name', () => {
  const pages = readdirSync(join(SRC, 'pages'), { recursive: true }).map(String).filter((f) => f.endsWith('.vue'))
  it('no page without one', () => {
    assert.ok(pages.length > 50, `${pages.length} pages read`)
    const none = pages.filter((f) => !/\buseHead\(/.test(read('pages/' + f)) && !namedBy(f, read('pages/' + f)))
    assert.deepEqual(none, [], 'call usePageName(() => <name>) in these pages')
  })
  it('a page with no name is found (the control)', () => {
    assert.equal(namedBy('new-page.vue', '<template><p /></template>'), '')
    assert.equal(namedBy('channel/[name].vue', read('pages/channel/[name].vue').replace(/usePageName\(/g, 'x(')), '')
    assert.equal(namedBy('monitoring/lanes/index.vue', '', () => ''), '')
  })
  it('both discussion panes name the open discussion', () => {
    for (const f of ['TopicPane', 'LiveTopicPane']) assert.match(read(`components/${f}.vue`), /useOpenTopicName\(\(\) => \([^\n]*titleText\.value : ''\)\)/)
  })
})
