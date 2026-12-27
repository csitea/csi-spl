// The blog documents a build made only for the browser tests writes (SPL-9772).
//
// WUI_TEST_PAGES=1 (wf 10's wui-generate job and the pre-push mock bundle, both
// with NUXT_PUBLIC_USE_MOCK=1) leaves out the blog posts no e2e file opens as a
// written document: every post in every language was 480 of the bundle's 595
// pages. A left-out route boots from 200.html, as any route with no document
// does, so a test that starts to need one fails on the raw document, not
// silently. A live build never sets it; nuxt.config.ts refuses it without mock.

/** The languages tests/e2e/blog.test.mjs names by hand. */
export const TEST_POST_LOCALES = ['bg', 'fi', 'sv']

/** WUI_TEST_PAGES=1 in a mock build; throws when a real-hub build sets it. */
export function testPagesOnly(env, useMock) {
  if (env.WUI_TEST_PAGES !== '1') return false
  if (useMock !== '1') throw new Error('WUI_TEST_PAGES=1 is for the mock test bundle only (SPL-9772): a live build writes every page')
  return true
}

/**
 * Does the test build write blog page `path` ('/blog', '/blog/page/<n>',
 * '/blog/<id>') in language `code`? Every list page; a post in the default and
 * the blog-only languages, in TEST_POST_LOCALES, and in the first other
 * language that has a copy (the one blog.test.mjs's language menu picks).
 * `locales` is blog-md/index.json's: { code: [{ id }] }.
 * @param {string} path
 * @param {string} code
 * @param {{ locales?: Record<string, Array<{ id: string }>>, defaultLocale: string, blogOnly?: string[] }} opts
 */
export function testBuildWritesBlog(path, code, { locales = {}, defaultLocale, blogOnly = [] }) {
  const id = /^\/blog\/([^/]+)$/.exec(path)?.[1]
  if (!id || code === defaultLocale || blogOnly.includes(code) || TEST_POST_LOCALES.includes(code)) return true
  const first = Object.keys(locales).find((c) => c !== defaultLocale && !blogOnly.includes(c) && locales[c].some((e) => e.id === id))
  return code === first
}
