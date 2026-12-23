// SPL-9203 (owner HUM-10, t1 ea77bd23 msgs 4e61c524, 2eb5b432; spec 197
// FR-US-18): the address carries the open search. The rules of
// utils/search-url.ts; the browser proof is tests/e2e/search-url.test.mjs.
//
// Run: node tests/unit/search-url.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { importTs } from './lib/load-ts.mjs'

const { pageOwnsQ, queryWithSearch, searchOfQuery, searchUrlStep } = await importTs('src/utils/search-url.ts')

describe('the search an address asks for', () => {
  const cases = [
    [{}, null],
    [{ q: '' }, null],
    [{ q: '  ' }, null],
    [{ q: null }, null],
    [{ topic: 'x', sort: 'relevance' }, null],
    [{ q: ' deploy ' }, { q: 'deploy', sort: '' }],
    [{ q: ['a', 'b'] }, { q: 'a', sort: '' }],
    [{ q: 'deploy', sort: 'relevance' }, { q: 'deploy', sort: 'relevance' }],
    [{ q: 'deploy', sort: 'newest' }, { q: 'deploy', sort: '' }],
    [{ q: 'deploy', sort: 'bogus' }, { q: 'deploy', sort: '' }],
    [{ q: 'deploy', type: 'issue' }, { q: 'type:issue deploy', sort: '' }],
    [{ q: 'deploy', type: 'issue,task' }, { q: 'type:issue,task deploy', sort: '' }],
    [{ q: 'a OR b', type: 'issue' }, { q: 'type:issue (a OR b)', sort: '' }],
    [{ q: 'type:issue deploy', type: 'calendar' }, { q: 'type:issue deploy', sort: '' }],
    [{ q: 'deploy kind:task', type: 'calendar' }, { q: 'deploy kind:task', sort: '' }],
    [{ q: 'prototype:x', type: 'issue' }, { q: 'type:issue prototype:x', sort: '' }],
    [{ q: 'deploy', type: 'issue from:x' }, { q: 'deploy', sort: '' }],
    [{ q: 'deploy', type: 'issue\n' }, { q: 'deploy', sort: '' }],
  ]
  for (const [query, want] of cases) it(JSON.stringify(query), () => assert.deepEqual(searchOfQuery(query), want))
})

describe('the address of a search', () => {
  it('adds q and a non-default sort, keeps every other parameter', () => {
    assert.deepEqual(queryWithSearch({ topic: 't', q: 'old', type: 'issue' }, { q: 'new ', sort: 'relevance' }), { topic: 't', q: 'new', sort: 'relevance' })
    assert.deepEqual(queryWithSearch({ topic: 't' }, { q: 'new', sort: '' }), { topic: 't', q: 'new' })
  })
  it('no search, or a bare one, leaves none', () => {
    assert.deepEqual(queryWithSearch({ topic: 't', q: 'old', sort: 'relevance' }, null), { topic: 't' })
    assert.deepEqual(queryWithSearch({ q: 'old' }, { q: ' ', sort: '' }), {})
  })
  it('the docs grid keeps its own q', () => {
    assert.equal(pageOwnsQ('/workspace/docs', { view: 'grid' }), true)
    assert.equal(pageOwnsQ('/fi/workspace/docs/', { view: 'grid' }), true)
    assert.equal(pageOwnsQ('/workspace/docs', { view: 'doc' }), false)
    assert.equal(pageOwnsQ('/channel/lobby', { view: 'grid' }), false)
  })
})

describe('a finished navigation', () => {
  const A = { q: 'a', sort: '' }
  const B = { q: 'b', sort: '' }
  const NONE = { q: '', sort: '' }
  const step = (o) => searchUrlStep({ open: false, aside: false, pop: false, now: NONE, from: null, to: null, ...o })
  it('closed: a link or Back to a search opens it, no search does nothing', () => {
    assert.equal(step({ to: A }), 'open')
    assert.equal(step({ from: A, to: A, pop: true }), 'open')
    assert.equal(step({}), '')
  })
  it('closed: a search that only rode along is taken out, never reopened', () => {
    assert.equal(step({ from: A, to: A, now: A }), 'write')
  })
  it('open: a page that dropped the search gets it back; the same one is left alone', () => {
    assert.equal(step({ open: true, now: A, from: A }), 'write')
    assert.equal(step({ open: true, now: A, from: A, to: A }), '')
  })
  it('open: another search in the address opens; the old one riding along is rewritten', () => {
    assert.equal(step({ open: true, now: A, from: A, to: B }), 'open')
    assert.equal(step({ open: true, now: B, from: A, to: A }), 'write')
    assert.equal(step({ open: true, now: A, to: { q: 'a', sort: 'relevance' } }), 'open')
  })
  it('aside (a phone\'s tapped hit): its address stays without the search; Back opens it', () => {
    assert.equal(step({ open: true, aside: true, now: A, from: A }), '')
    assert.equal(step({ open: true, aside: true, now: A, from: A, to: A }), '')
    assert.equal(step({ open: true, aside: true, now: A, to: A, pop: true }), 'open')
  })
})
