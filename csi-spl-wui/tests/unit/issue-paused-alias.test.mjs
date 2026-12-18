// SPL-7681 (owner 2026-12-17: "THE ISSUES GETS A STATUS PAUSED"; rdb 0401):
// paused is a status of its own, 04-paused, set by a pause of the issue's
// discussion or lane. It replaces SPL-6895 (t1 d7496805, msgs 58b65193 and
// 255b1d71), where paused was an alias of onhold. onhold stays a person's
// hold: the lane or issue right-click menu "Pause / set on-hold" sets onhold.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { importTs } from './lib/load-ts.mjs'

const { normalizeStatus, normalizeIssue, matchIssue, issueQuery, createMockIssues, ISSUE_STATUSES } = await import('../../src/utils/issues.mjs')
const { statusLabel } = await import('../../src/utils/issues-view.mjs')
const { laneHoldKeys } = await import('../../src/utils/monitoring-lanes.mjs')
const { OPEN_ISSUE_STATUSES } = await import('../../src/utils/my-issues-count.mjs')
const { listStateFromQuery } = await importTs('src/utils/issues-list-url.ts')
const src = (p) => readFileSync(new URL(`../../${p}`, import.meta.url), 'utf8')
const { MOCK_DEFAULT_TOPIC } = await import('../../src/utils/issue-discussions.mjs')
const LINK = { discussions: [MOCK_DEFAULT_TOPIC] }

describe('SPL-7681: paused is a status of its own', () => {
  it('is kept as paused and listed between 03-diss and 05-blocked', () => {
    assert.equal(normalizeStatus('paused'), 'paused')
    assert.equal(normalizeIssue({ key: 'SPL-1', status: 'paused' }).status, 'paused')
    assert.deepEqual(ISSUE_STATUSES.slice(3, 6), ['diss', 'paused', 'blocked'])
    assert.equal(normalizeIssue({ key: 'SPL-1', status: 'onhold' }).status, 'onhold', 'CONTROL: onhold stays onhold')
    assert.equal(normalizeStatus('in_progress'), 'wip', 'CONTROL: a first-set status still maps')
  })
  it('shows as 04-paused, apart from 06-on-hold, with its own hint in every locale', () => {
    assert.equal(statusLabel('paused'), '04-paused')
    assert.equal(statusLabel('onhold'), '06-on-hold')
    for (const f of readdirSync(new URL('../../i18n/locales/', import.meta.url)).filter((n) => n.endsWith('.json'))) {
      const hint = JSON.parse(src(`i18n/locales/${f}`)).issues.status_hint
      assert.ok(hint.paused && hint.paused !== hint.onhold, `${f}: issues.status_hint.paused`)
    }
  })
  it('a filter, a query and the list URL on paused find paused rows, never onhold ones', () => {
    const paused = normalizeIssue({ key: 'SPL-2', status: 'paused' })
    const held = normalizeIssue({ key: 'SPL-3', status: 'onhold' })
    assert.equal(matchIssue(paused, { status: ['paused'] }), true)
    assert.equal(matchIssue(held, { status: ['paused'] }), false, 'CONTROL: an onhold row is not paused')
    assert.notEqual(issueQuery({ status: ['paused'] }), issueQuery({ status: ['onhold'] }))
    assert.match(issueQuery({ status: ['wip', 'paused'] }), /status=wip%2Cpaused/)
    assert.equal(listStateFromQuery({ status: 'paused' }).status, 'paused')
  })
  it('the mock hub stores paused and lists it apart from onhold', () => {
    const hub = createMockIssues({ me: 'HUM-1', now: () => '2026-12-01T10:00:00Z' })
    const p = hub.create({ ...LINK, title: 'x', status: 'paused' }).issue
    const h = hub.create({ ...LINK, title: 'y', status: 'onhold' }).issue
    assert.equal(p.status, 'paused')
    const keys = (st) => hub.list(`kind=issue&status=${st}`).issues.map((r) => r.key)
    assert.deepEqual(keys('paused'), [p.key])
    assert.deepEqual(keys('onhold'), [h.key])
  })
  it('a paused issue is open: the Issues rail counts it', () => {
    assert.ok(OPEN_ISSUE_STATUSES.includes('paused'))
    assert.ok(!OPEN_ISSUE_STATUSES.includes('done'), 'CONTROL: done is not open')
  })
  it('a lane holds its open issues only (done, diss, qas, paused, onhold and a key with no status stay)', () => {
    const lane = { issues: [{ key: 'SPL-1', status: 'wip' }, { key: 'SPL-2', status: 'todo' }, { key: 'SPL-3', status: 'done' }, { key: 'SPL-4', status: 'onhold' },
      { key: 'SPL-5', status: 'qas' }, { key: 'ACME-7', status: '' }, { key: 'SPL-1', status: 'wip' }, { key: 'SPL-6', status: 'blocked' }, { key: 'SPL-8', status: 'paused' }] }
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
