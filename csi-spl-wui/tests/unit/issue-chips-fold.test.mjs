// SPL-7853: the linked-issue chips above a topic fold to one line, the choice
// kept per person. CONTROL: before SPL-7853 src/utils/issue-chips-fold.mjs did
// not exist, so every case fails at the import.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { chipGroups, chipsOf, chipsSummary, chipsOpenKey, readChipsOpen, writeChipsOpen } from '../../src/utils/issue-chips-fold.mjs'
import { ISSUE_STATUSES } from '../../src/utils/issues.mjs'
import { memoryStore } from '../../src/utils/prefs.mjs'

const src = (p) => readFileSync(new URL(`../../${p}`, import.meta.url), 'utf8')

describe('issue chips fold (SPL-7853)', () => {
  /* SPL-9725. CONTROL: before it chipGroups did not exist and the summary counted open issues, not wip */
  it('in progress is wip alone, done is done, diss and every archived one, the rest is not finished', () => {
    const chip = (status, archived = false) => ({ key: `${status}${archived ? '-put-away' : ''}`, status, archived })
    const statuses = ['eval', 'todo', 'wip', 'diss', 'blocked', 'onhold', 'qas', 'done', 'paused', 'no-such-status', '']
    assert.deepEqual(ISSUE_STATUSES.filter((s) => !statuses.includes(s)), [], 'every status of the hub is in this case')
    const chips = [...statuses.map((s) => chip(s)), ...statuses.map((s) => chip(s, true))]
    const groups = chipGroups(chips)
    assert.deepEqual(groups.map((g) => g.id), ['wip', 'unfinished', 'done'], 'their order')
    const keys = Object.fromEntries(groups.map((g) => [g.id, g.chips.map((c) => c.key)]))
    assert.deepEqual(keys.wip, ['wip'])
    assert.deepEqual(keys.unfinished, ['eval', 'todo', 'blocked', 'onhold', 'qas', 'paused', 'no-such-status', ''])
    assert.deepEqual(keys.done, ['diss', 'done', ...statuses.map((s) => `${s}-put-away`)])
    assert.equal(groups.reduce((n, g) => n + g.chips.length, 0), chips.length, 'the counts add up')
    assert.deepEqual(chipsSummary(chips), { n: 22, wip: 1 })
  })
  it('an empty group is left out; no chips, no groups', () => {
    const archived = [{ status: 'wip', archived: true }, { status: 'done', archived: true }, { status: 'todo', archived: true }]
    assert.deepEqual(chipGroups(archived).map((g) => [g.id, g.chips.length]), [['done', 3]])
    assert.deepEqual(chipsSummary(archived), { n: 3, wip: 0 })
    for (const none of [[], null, undefined]) {
      assert.deepEqual(chipGroups(none), [])
      assert.deepEqual(chipsSummary(none), { n: 0, wip: 0 })
    }
  })
  /* SPL-9716. CONTROL: before it chipsOf did not exist and an archived todo counted as open */
  it('every linked issue is a chip, archived last, and an archived one never counts as in progress', () => {
    const at = '2026-12-27T00:00:00Z'
    const data = { prefix: 'SPL', issues: [
      { key: 'SPL-4', status: 'done', archived_at: at }, { key: 'SPL-3', status: 'wip' }, { key: 'SPL-2', status: 'todo', archived_at: at },
      { key: 'SPL-1', status: 'done', archived_at: '' }, { key: 'X-1', status: 'todo' } ] }
    const chips = chipsOf(data, (prefix, key) => (key.startsWith(`${prefix}-`) ? `/issues?issue=${key}` : ''))
    assert.deepEqual(chips.map((c) => [c.key, c.archived]), [['SPL-3', false], ['SPL-1', false], ['SPL-4', true], ['SPL-2', true]])
    assert.equal(chips[0].href, '/issues?issue=SPL-3')
    assert.deepEqual(chipsSummary(chips), { n: 4, wip: 1 })
    assert.deepEqual(chipsSummary(chips.filter((c) => c.archived)), { n: 2, wip: 0 })
    assert.deepEqual(chipsOf(null, () => '/x'), [])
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
    assert.match(vue, /t\('topic\.issue_chips_fold', \{ n: summary\.n, wip: summary\.wip \}, summary\.n\)/)
    for (const l of ['bg', 'el', 'en', 'es', 'et', 'fi', 'he', 'lt', 'lv', 'mk', 'nl', 'pl', 'ro', 'ru', 'sk', 'sr', 'sv', 'tr', 'uk']) {
      const { topic } = JSON.parse(src(`i18n/locales/${l}.json`))
      const forms = topic.issue_chips_fold.split(' | ')
      assert.equal(forms.length, 2, `${l}: topic.issue_chips_fold for one issue and for more`)
      assert.ok(forms.every((f) => f.includes('{wip}')) && forms[1].includes('{n}'), `${l}: topic.issue_chips_fold with {wip} and {n}`)
      assert.ok(topic.issue_chips_unfinished, `${l}: topic.issue_chips_unfinished`)
    }
  })
})
