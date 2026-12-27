// Which blog documents the test-only mock build writes (SPL-9772):
// src/node/test/test-build-pages.mjs, wired in nuxt.config.ts.
//
// Run: node --test tests/unit/test-build-pages.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { testBuildWritesBlog, testPagesOnly } from '../../src/node/test/test-build-pages.mjs'

const LOCALES = { bg: [{ id: 'a' }], de: [{ id: 'a' }, { id: 'b' }], el: [{ id: 'a' }, { id: 'b' }], en: [{ id: 'a' }, { id: 'b' }], es: [{ id: 'a' }, { id: 'b' }] }
const CODES = ['bg', 'de', 'el', 'en', 'es', 'fi', 'sv', 'tr']
const written = (path) => CODES.filter((c) => testBuildWritesBlog(path, c, { locales: LOCALES, defaultLocale: 'en', blogOnly: ['de'] })).join()

describe('the blog pages of a test build (SPL-9772)', () => {
  it('a post: en, the blog-only language and the ones the e2e names', () => {
    assert.equal(written('/blog/a'), 'bg,de,en,fi,sv')
  })
  it('a post with no bg copy: also its first translated language', () => {
    assert.equal(written('/blog/b'), 'bg,de,el,en,fi,sv')
  })
  it('the list pages: every language', () => {
    assert.equal(written('/blog'), CODES.join())
    assert.equal(written('/blog/page/2'), CODES.join())
  })
  it('is off unless asked for, and refused in a build for a real hub', () => {
    assert.equal(testPagesOnly({}, '1'), false)
    assert.equal(testPagesOnly({}, '0'), false)
    assert.equal(testPagesOnly({ WUI_TEST_PAGES: '1' }, '1'), true)
    assert.throws(() => testPagesOnly({ WUI_TEST_PAGES: '1' }, '0'), /mock test bundle only/)
  })
  it('nuxt.config.ts filters the prerendered blog routes with it', () => {
    const cfg = readFileSync(new URL('../../nuxt.config.ts', import.meta.url), 'utf8')
    assert.match(cfg, /testPagesOnly\(process\.env, wuiUseMock\(\)\)/)
    assert.match(cfg, /\.\.\.blogRoutes\(\)/)
  })
})
