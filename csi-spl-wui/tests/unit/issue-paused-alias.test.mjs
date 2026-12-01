// SPL-6895 (owner, t1 d7496805, msgs 58b65193 and 255b1d71): paused is an
// alias of onhold. One stored value: the WUI reads paused as onhold in a
// filter, a list query and the list's URL, shows the status as on-hold, and
// a lane or issue right-click menu offers "Pause / set on-hold".
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { importTs } from './lib/load-ts.mjs'

const { normalizeStatus, normalizeIssue, matchIssue, issueQuery, createMockIssues, ISSUE_STATUSES } = await import('../../src/utils/issues.mjs')
const { statusLabel } = await import('../../src/utils/issues-view.mjs')
const { laneHoldKeys } = await import('../../src/utils/monitoring-lanes.mjs')
const { listStateFromQuery } = await importTs('src/utils/issues-list-url.ts')
const src = (p) => readFileSync(new URL(`../../${p}`, import.meta.url), 'utf8')
const { MOCK_DEFAULT_TOPIC } = await import('../../src/utils/issue-discussions.mjs')
const LINK = { discussions: [MOCK_DEFAULT_TOPIC] }

describe('SPL-6895: paused is onhold', () => {
  it('normalizes to onhold and is never a status of its own', () => {
    assert.equal(normalizeStatus('paused'), 'onhold')
    assert.equal(normalizeIssue({ key: 'SPL-1', status: 'paused' }).status, 'onhold')
    assert.equal(ISSUE_STATUSES.includes('paused'), false)
    assert.equal(normalizeStatus('wip'), 'wip', 'CONTROL: another status passes as it is')
  })
  it('shows as on-hold, never as paused', () => {
    assert.equal(statusLabel('onhold'), '06-on-hold')
  })
  it('a filter or a query on paused is the one on onhold', () => {
    const held = normalizeIssue({ key: 'SPL-2', status: 'onhold' })
    const wip = normalizeIssue({ key: 'SPL-3', status: 'wip' })
    assert.equal(matchIssue(held, { status: ['paused'] }), true)
    assert.equal(matchIssue(wip, { status: ['paused'] }), false, 'CONTROL: a wip row is not held')
    assert.equal(issueQuery({ status: ['wip', 'paused'] }), issueQuery({ status: ['wip', 'onhold'] }))
    assert.equal(listStateFromQuery({ status: 'paused' }).status, 'onhold')
  })
  it('the mock hub stores paused as onhold and lists it under both words', () => {
    const hub = createMockIssues({ me: 'HUM-1', now: () => '2026-12-01T10:00:00Z' })
    const i = hub.create({ ...LINK, title: 'x', status: 'paused' }).issue
    assert.equal(i.status, 'onhold')
    hub.create({ ...LINK, title: 'y', status: 'wip' })
    const keys = (st) => hub.list(`kind=issue&status=${st}`).issues.map((r) => r.key)
    assert.deepEqual(keys('paused'), keys('onhold'))
    assert.deepEqual(keys('onhold'), [i.key])
  })
  it('a lane holds its open issues only (done, diss, qas, onhold and a key with no status stay)', () => {
    const lane = { issues: [{ key: 'SPL-1', status: 'wip' }, { key: 'SPL-2', status: 'todo' }, { key: 'SPL-3', status: 'done' }, { key: 'SPL-4', status: 'onhold' },
      { key: 'SPL-5', status: 'qas' }, { key: 'ACME-7', status: '' }, { key: 'SPL-1', status: 'wip' }, { key: 'SPL-6', status: 'blocked' }] }
    assert.deepEqual(laneHoldKeys(lane), ['SPL-1', 'SPL-2', 'SPL-6'])
    assert.deepEqual(laneHoldKeys({ issues: [] }), [])
    assert.deepEqual(laneHoldKeys(null), [])
  })
  it('the issue menu and the lane row menu offer Pause / set on-hold, which sets onhold', () => {
    const menu = src('src/composables/useIssueCtxMenu.ts')
    assert.match(menu, /\{ id: 'hold', icon: 'pause', labelKey: 'issues_menu\.hold' \}/)
    assert.match(menu, /id === 'hold'\) \{ closeCtxMenu\(\); void o\.save\(tg\.key, \{ status: 'onhold' \}\)/)
    assert.match(src('src/composables/useLaneHold.ts'), /updateIssue\(k, \{ status: 'onhold' \}\)/)
    assert.match(src('src/pages/monitoring/lanes/index.vue'), /@contextmenu="openHoldMenu\(l, \$event\)"/)
    const en = JSON.parse(src('i18n/locales/en.json'))
    assert.equal(en.issues_menu.hold, 'Pause / set on-hold')
  })
})
