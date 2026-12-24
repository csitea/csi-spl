// SPL-9283: /issues/<KEY> -> the issues page with the issue open, in the
// owner's format (t1 3d25fd24 msg 87fc81b0). The browser half is
// tests/e2e/issue-path.test.mjs.
//
// Run: node tests/unit/issue-path.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { importTs } from './lib/load-ts.mjs'

const { issuePathTarget } = await importTs('src/utils/issue-path.ts')
const LIST = { view: 'list', fold: 'wip,blocked,qas' }

describe('issuePathTarget', () => {
  it('a key opens in the owner\'s format, the locale prefix kept', () => {
    assert.deepEqual(issuePathTarget('/issues/SPL-9274'), { path: '/issues', query: { ...LIST, issue: 'SPL-9274' } })
    assert.deepEqual(issuePathTarget('/fi/issues/spl-12/'), { path: '/fi/issues', query: { ...LIST, issue: 'SPL-12' } })
  })
  it('a malformed key goes to the list, no issue named', () => {
    for (const p of ['/issues/nope', '/issues/SPL-0', '/issues/SPL-1/x', '/issues/%3Cb%3E']) {
      assert.deepEqual(issuePathTarget(p), { path: '/issues', query: LIST }, p)
    }
  })
  it('the link\'s own query is kept, the path names the issue', () => {
    assert.deepEqual(issuePathTarget('/issues/SPL-1', { view: 'status', issue: 'SPL-2' }).query, { ...LIST, view: 'status', issue: 'SPL-1' })
  })
  it('CONTROL: every other path is left alone', () => {
    for (const p of ['/issues', '/issues/', '/fi/issues', '/channel/issues', '/monitoring/issues/SPL-1', '/', '']) assert.equal(issuePathTarget(p), null, p)
  })
})
