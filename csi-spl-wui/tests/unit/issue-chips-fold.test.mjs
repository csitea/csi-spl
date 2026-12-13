// SPL-7853: the linked-issue chips above a topic fold to one line, the choice
// kept per person. CONTROL: before SPL-7853 src/utils/issue-chips-fold.mjs did
// not exist, so every case fails at the import.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { chipsSummary, chipsOpenKey, readChipsOpen, writeChipsOpen } from '../../src/utils/issue-chips-fold.mjs'
import { memoryStore } from '../../src/utils/prefs.mjs'

const src = (p) => readFileSync(new URL(`../../${p}`, import.meta.url), 'utf8')

describe('issue chips fold (SPL-7853)', () => {
  it('counts the issues and the open ones: done and diss are closed', () => {
    const chips = ['done', 'todo', 'wip', 'diss', 'blocked', 'eval'].map((status, i) => ({ key: `SPL-${i}`, status }))
    assert.deepEqual(chipsSummary(chips), { n: 6, open: 4 })
    assert.deepEqual(chipsSummary([]), { n: 0, open: 0 })
    assert.deepEqual(chipsSummary(null), { n: 0, open: 0 })
  })
  it('folded by default; the choice is kept per person, both ways', () => {
    const store = memoryStore()
    assert.equal(readChipsOpen('HUM-1', store), false)
    writeChipsOpen('HUM-1', true, store)
    assert.equal(readChipsOpen('HUM-1', store), true)
    assert.equal(readChipsOpen('HUM-2', store), false, 'another person keeps their own default')
    writeChipsOpen('HUM-1', false, store)
    assert.equal(readChipsOpen('HUM-1', store), false)
    assert.equal(chipsOpenKey(''), 'spool.issue-chips-open.in')
  })
  it('a junk or unreadable value reads folded', () => {
    assert.equal(readChipsOpen('HUM-1', memoryStore({ 'spool.issue-chips-open.HUM-1': '"yes"' })), false)
    assert.equal(readChipsOpen('HUM-1', memoryStore({ 'spool.issue-chips-open.HUM-1': '{' })), false)
    const broken = { getItem() { throw new Error('denied') }, setItem() { throw new Error('denied') } }
    assert.equal(readChipsOpen('HUM-1', broken), false)
    assert.equal(writeChipsOpen('HUM-1', true, broken), false)
  })
  it('the component folds with a button that carries aria-expanded, and every locale has the line', () => {
    const vue = src('src/components/TopicIssueChips.vue')
    assert.match(vue, /<button[^>]*type="button"[^>]*data-test="topic-issue-chips-toggle"[^>]*:aria-expanded=/s)
    assert.match(vue, /t\('topic\.issue_chips_fold', \{ n: summary\.n, open: summary\.open \}, summary\.n\)/)
    for (const l of ['bg', 'el', 'en', 'es', 'et', 'fi', 'he', 'lt', 'lv', 'mk', 'nl', 'pl', 'ro', 'ru', 'sk', 'sr', 'sv', 'tr', 'uk']) {
      const v = JSON.parse(src(`i18n/locales/${l}.json`)).topic.issue_chips_fold
      assert.ok(v && v.includes('{open}'), `${l}: topic.issue_chips_fold with {open}`)
    }
  })
})
