// Operator console (spec 074 T008): the row reader, the status of a row,
// search + status filter, the create body, the visibility rule (the list
// answered AND names the operator workspace), and the mock hub the e2e runs
// against (403 operator.workspaces unless opted in; soft archive).
// Run: node tests/unit/operator-console.test.mjs
import { readFileSync } from 'node:fs'
import {
  OPERATOR_MOCK_KEY,
  filterOperatorWorkspaces,
  READINESS_DETAIL_KEYS,
  READINESS_SEATS_COUNT_KEY,
  normalizeOperatorReadiness,
  normalizeOperatorWorkspaces,
  readinessBagKind,
  readinessDetailText,
  readinessStuck,
  operatorConsoleVisible,
  operatorCreateBody,
  operatorForbidden,
  operatorRootKey,
  operatorWorkspaceStatus,
  replaceOperatorWorkspace,
} from '../../src/utils/operator-console.mjs'
import {
  OPERATOR_MOCK_READINESS_KEY,
  OPERATOR_MOCK_STORE_KEY,
  mockOperatorArchive,
  mockOperatorCreate,
  mockOperatorList,
  mockOperatorPatch,
  mockOperatorReadiness,
} from '../../src/utils/operator-console-mock.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }

function memStore(init = {}) {
  const m = new Map(Object.entries(init))
  return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k) }
}

console.log('operator-console')

const s = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', s.ok, s.why)

const rows = normalizeOperatorWorkspaces({ workspaces: [
  { id: 'acme', display_name: 'Acme', billing_status: 'active', suspended_at: null, archived_at: null, operator: false },
  { id: 't1', display_name: 'Operator', operator: true },
  { id: 'beta', display_name: 'Beta Labs', suspended_at: '2026-10-02T09:00:00Z', archived_at: null },
  { id: 'gamma', display_name: '', suspended_at: '2026-10-03T09:00:00Z', archived_at: '2026-10-03T09:00:00Z' },
  { display_name: 'no id' },
] })
ok('reader drops a row without an id', rows.length === 4, JSON.stringify(rows.map((r) => r.id)))
ok('reader keeps operator only when it is true', rows.filter((r) => r.operator).map((r) => r.id).join() === 't1')

ok('status: active / suspended / archived (archived outranks suspended)',
  ['acme', 'beta', 'gamma'].map((id) => operatorWorkspaceStatus(rows.find((r) => r.id === id))).join() === 'active,suspended,archived')

const all = filterOperatorWorkspaces(rows)
ok('the operator workspace sorts first, then by name', all.map((r) => r.id).join() === 't1,acme,beta,gamma', all.map((r) => r.id).join())
ok('status filter: suspended', filterOperatorWorkspaces(rows, { status: 'suspended' }).map((r) => r.id).join() === 'beta')
ok('status filter: archived', filterOperatorWorkspaces(rows, { status: 'archived' }).map((r) => r.id).join() === 'gamma')
ok('status filter: an unknown value is all', filterOperatorWorkspaces(rows, { status: 'nope' }).length === 4)
ok('search matches the display name, any case', filterOperatorWorkspaces(rows, { q: 'LABS' }).map((r) => r.id).join() === 'beta')
ok('search matches the id', filterOperatorWorkspaces(rows, { q: 'gamm' }).map((r) => r.id).join() === 'gamma')
ok('CONTROL: search with no match is empty', filterOperatorWorkspaces(rows, { q: 'zzz' }).length === 0)

ok('visible when the list names the operator workspace', operatorConsoleVisible(rows))
ok('CONTROL: hidden when no row is the operator workspace', !operatorConsoleVisible(rows.filter((r) => !r.operator)))
ok('CONTROL: hidden with no list', !operatorConsoleVisible(null))

const good = operatorCreateBody({ id: ' New-WS ', displayName: ' New ', adminEmail: 'Boss@Example.com', billingStatus: 'grace' })
ok('create body: trimmed, lower-cased id and email', JSON.stringify(good.body) === JSON.stringify({ id: 'new-ws', display_name: 'New', first_admin_email: 'boss@example.com', billing_status: 'grace' }), JSON.stringify(good))
ok('create body: only the id is required', JSON.stringify(operatorCreateBody({ id: 'x' }).body) === '{"id":"x"}')
ok('CONTROL: create refuses a bad id', operatorCreateBody({ id: '-x' }).error === 'operator.error_id')
ok('CONTROL: create refuses an id over 32', operatorCreateBody({ id: 'a'.repeat(33) }).error === 'operator.error_id')
ok('CONTROL: create refuses an email without the at sign', operatorCreateBody({ id: 'x', adminEmail: 'nope' }).error === 'operator.error_email')
ok('CONTROL: create refuses an unknown billing status', operatorCreateBody({ id: 'x', billingStatus: 'free' }).error === 'operator.error_billing')

const replaced = replaceOperatorWorkspace(rows, { id: 'acme', display_name: 'Acme', suspended_at: '2026-10-04T00:00:00Z' })
ok('replace swaps the row in place', replaced[0].id === 'acme' && operatorWorkspaceStatus(replaced[0]) === 'suspended')
ok('replace appends a new row', replaceOperatorWorkspace(rows, { id: 'new' }).length === 5)

ok('root key: read once from a create answer', operatorRootKey({ root_private_key: 'k' }) === 'k')
ok('CONTROL: root key is empty when absent or not a string', operatorRootKey({}) === '' && operatorRootKey({ root_private_key: 1 }) === '' && operatorRootKey(null) === '')
ok('forbidden: 403 operator.workspaces', operatorForbidden({ status: 403, permission: 'operator.workspaces' }))
ok('CONTROL: forbidden is false for another 403', !operatorForbidden({ status: 403, permission: 'members.invite' }))

/* the mock hub */
const off = memStore()
let threw = null
try { mockOperatorList(off) } catch (e) { threw = e }
ok('mock: 403 operator.workspaces without the opt-in', operatorForbidden(threw))
const on = memStore({ [OPERATOR_MOCK_KEY]: '1' })
const seed = normalizeOperatorWorkspaces(mockOperatorList(on))
ok('mock: the seed has one row of each status and the operator', operatorConsoleVisible(seed)
  && ['active', 'suspended', 'archived'].every((st) => seed.some((r) => operatorWorkspaceStatus(r) === st)))
const onThrows = { getItem: (k) => { if (k === OPERATOR_MOCK_KEY) return '1'; throw new Error('denied') } }
ok('mock: a throwing getItem on the rows reseeds', mockOperatorList(onThrows).workspaces.length === seed.length)
const onNull = { getItem: (k) => (k === OPERATOR_MOCK_KEY ? '1' : null) }
const onJsonNull = { getItem: (k) => (k === OPERATOR_MOCK_KEY ? '1' : 'null') }
ok('mock: unset (null) or JSON-null rows reseed',
  mockOperatorList(onNull).workspaces.length === seed.length && mockOperatorList(onJsonNull).workspaces.length === seed.length)
const made = mockOperatorCreate({ id: 'delta', display_name: 'Delta', first_admin_email: 'a@example.com' }, on, '2026-10-04T10:00:00Z')
ok('mock create: the row, a root key once, the invite', made.workspace.id === 'delta' && typeof made.root_private_key === 'string' && made.invite.status === 'invited')
let dup = null
try { mockOperatorCreate({ id: 'delta' }, on) } catch (e) { dup = e }
ok('mock create: 409 on an existing id', dup && dup.status === 409 && dup.token === 'exists')
ok('mock: rows persist in the store', JSON.parse(on.getItem(OPERATOR_MOCK_STORE_KEY)).some((r) => r.id === 'delta'))
const sus = mockOperatorPatch('acme', { suspended: true }, on, '2026-10-04T11:00:00Z')
ok('mock suspend stamps suspended_at', sus.workspace.suspended_at === '2026-10-04T11:00:00Z')
const arc = mockOperatorArchive('acme', on, '2026-10-04T12:00:00Z')
ok('mock archive: soft, suspended + archived', arc.workspace.archived_at === '2026-10-04T12:00:00Z' && arc.workspace.suspended_at === '2026-10-04T11:00:00Z')
const res = mockOperatorPatch('acme', { suspended: false }, on)
ok('mock resume clears both stamps (the hub does too)', res.workspace.suspended_at === null && res.workspace.archived_at === null)
let self = null
try { mockOperatorArchive('t1', on) } catch (e) { self = e }
ok('CONTROL: mock refuses to archive the operator workspace (409 self)', self && self.status === 409 && self.token === 'self')

/* the pane is the third kind of the ONE right-pane section, and lazy */
const layout = readFileSync(new URL('../../src/layouts/default.vue', import.meta.url), 'utf8')
ok('the layout mounts OperatorPane in the one section chain', /<OperatorPane v-else-if="section === OPERATOR"/.test(layout))
ok('the layout loads OperatorPane lazily', /defineAsyncComponent\(\(\) => import\('@\/components\/OperatorPane\.vue'\)\)/.test(layout))
const sidebar = readFileSync(new URL('../../src/components/ChannelSidebar.vue', import.meta.url), 'utf8')
ok('the rail button shows only when the pane store says visible', /v-if="operatorPane\.visible"[\s\S]{0,200}data-testid="operator-console-open"/.test(sidebar))

/* spec 158 V2: the operator row shows each readiness step. These fail until the row exists. */
const paneSrc = readFileSync(new URL('../../src/components/OperatorPane.vue', import.meta.url), 'utf8')
ok('the pane shows a readiness line', /data-test="operator-readiness"/.test(paneSrc))
const opcSrc = readFileSync(new URL('../../src/utils/operator-console.mjs', import.meta.url), 'utf8')
ok('readiness normalizer is exported', /export function normalizeOperatorReadiness/.test(opcSrc))
ok('readiness stuck is exported', /export function readinessStuck/.test(opcSrc))

/* perf round 25 row 02: the mock hub stays off the first screen. operator-console.mjs
   is in the first-screen closure (operator-pane.ts, agent-caps.mjs); the mock lives in
   operator-console-mock.mjs, which only spool-client-lazy.mjs and the tests import. */
const mockInCore = (opcSrc.match(/^export (?:async )?(?:function|const) (?:mock\w*|operatorMockSeed|OPERATOR_MOCK_STORE_KEY|OPERATOR_MOCK_READINESS_KEY)\b/gm) || []).length
  + (opcSrc.match(/from '\.\/operator-console-mock\.mjs'/g) || []).length
ok('the mock hub is not in operator-console.mjs (count 0)', mockInCore === 0, `count ${mockInCore}`)

const ordered = normalizeOperatorReadiness({
  workspace: 't1',
  read_at: '2026-10-04T12:00:00Z',
  steps: [
    { step: 'first_answer', state: 'answered', detail: 'an agent answered a member\'s post', u: 'U6' },
    { step: 'extra', state: 'ok' },
    { step: 'invite', state: 'accepted', detail: 'an invited person is a member', u: 'U2' },
  ],
})
ok('normalize: six steps in order, extras dropped, a missing step is unknown',
  ordered.steps.map((s) => s.step).join() === 'invite,host,docs,pin,seats,first_answer'
  && ordered.steps[0].state === 'accepted'
  && ordered.steps[1].state === 'unknown' && ordered.steps[1].detail === '' && ordered.steps[1].row === ''
  && ordered.workspace === 't1' && ordered.readAt === '2026-10-04T12:00:00Z')
const junk = normalizeOperatorReadiness(null)
ok('normalize: junk body is six unknown', junk.steps.length === 6 && junk.steps.every((s) => s.state === 'unknown'))
ok('normalize: an empty state is unknown',
  normalizeOperatorReadiness({ steps: [{ step: 'host', state: '' }] }).steps.find((s) => s.step === 'host').state === 'unknown')
ok('stuck: host waiting', readinessStuck({ step: 'host', state: 'waiting' }))
ok('not stuck: invite accepted', !readinessStuck({ step: 'invite', state: 'accepted' }))
ok('not stuck: invite sent', !readinessStuck({ step: 'invite', state: 'sent' }))
ok('not stuck: pin no_post', !readinessStuck({ step: 'pin', state: 'no_post' }))
ok('stuck: pin unsigned', readinessStuck({ step: 'pin', state: 'unsigned' }))
ok('not stuck: first_answer no_post', !readinessStuck({ step: 'first_answer', state: 'no_post' }))
ok('stuck: an unknown step name', readinessStuck({ step: 'nope', state: 'ok' }))

let readyThrew = null
try { mockOperatorReadiness('t1', memStore()) } catch (e) { readyThrew = e }
ok('mock readiness: 403 without the opt-in', operatorForbidden(readyThrew))
const readyOn = memStore({ [OPERATOR_MOCK_KEY]: '1' })
const acmeReady = normalizeOperatorReadiness(mockOperatorReadiness('acme', readyOn))
const acmeHost = acmeReady.steps.find((s) => s.step === 'host')
const acmeDocs = acmeReady.steps.find((s) => s.step === 'docs')
ok('mock acme: host waiting with row H3',
  acmeHost.state === 'waiting' && acmeHost.detail === 'no reason recorded' && acmeHost.row === 'H3' && readinessStuck(acmeHost))
ok('mock acme: docs waiting behind the host',
  acmeDocs.state === 'waiting' && acmeDocs.detail === 'follows the host: its bucket is applied with it' && readinessStuck(acmeDocs))
const t1Ready = normalizeOperatorReadiness(mockOperatorReadiness('t1', readyOn))
const t1Host = t1Ready.steps.find((s) => s.step === 'host')
ok('mock t1: host ready and not stuck', t1Host.state === 'ready' && !readinessStuck(t1Host) && t1Ready.steps.every((s) => !readinessStuck(s)))
const betaInvite = normalizeOperatorReadiness(mockOperatorReadiness('beta', readyOn)).steps.find((s) => s.step === 'invite')
ok('mock beta: invite not sent', betaInvite.state === 'not_sent' && betaInvite.detail === 'no invite stored' && readinessStuck(betaInvite))
const gammaPin = normalizeOperatorReadiness(mockOperatorReadiness('gamma', readyOn)).steps.find((s) => s.step === 'pin')
ok('mock gamma: pin revoked', gammaPin.state === 'revoked' && gammaPin.detail === 'box-wui pin is revoked' && readinessStuck(gammaPin))
const deltaReady = normalizeOperatorReadiness(mockOperatorReadiness('delta', readyOn))
const deltaHost = deltaReady.steps.find((s) => s.step === 'host')
const deltaSeats = deltaReady.steps.find((s) => s.step === 'seats')
ok('mock unknown id: host missing with no row',
  deltaHost.state === 'missing' && deltaHost.detail === 'no tenant_hosts row' && deltaHost.row === '' && readinessStuck(deltaHost))
ok('mock unknown id: seats unknown names row S2', deltaSeats.state === 'unknown' && deltaSeats.row === 'S2' && readinessStuck(deltaSeats))
ok('mock unknown id: first answer no_post is not stuck', !readinessStuck(deltaReady.steps.find((s) => s.step === 'first_answer')))
const over = memStore({
  [OPERATOR_MOCK_KEY]: '1',
  [OPERATOR_MOCK_READINESS_KEY]: JSON.stringify({
    t1: { workspace: 't1', read_at: '2026-10-04T12:00:00Z', steps: [{ step: 'pin', u: 'U5', state: 'unsigned', detail: 'a member post is stored with an empty env_sig' }] },
  }),
})
const overPin = normalizeOperatorReadiness(mockOperatorReadiness('t1', over)).steps.find((s) => s.step === 'pin')
ok('mock override key drives one step',
  overPin.state === 'unsigned' && readinessStuck(overPin) && overPin.detail === 'a member post is stored with an empty env_sig')

/* a stuck reason uses its locale key; a string the hub did not fix stays raw */
const stamp = (key, params) => 'T:' + key + (params ? JSON.stringify(params) : '')
const hasDetail = (key) => key === READINESS_SEATS_COUNT_KEY || Object.values(READINESS_DETAIL_KEYS).includes(key)
ok('detail: a known hub string uses its key',
  readinessDetailText('no invite stored', stamp, hasDetail) === 'T:operator.ready_detail_no_invite')
ok('detail: an unknown string stays raw',
  readinessDetailText('host said: disk full', stamp, hasDetail) === 'host said: disk full')
ok('detail: empty is empty', readinessDetailText('', stamp, hasDetail) === '' && readinessDetailText(1, stamp, hasDetail) === '')
ok('detail: a known string with no catalogue key stays raw',
  readinessDetailText('no invite stored', stamp, () => false) === 'no invite stored')
ok('detail: seats count fills the three counts',
  readinessDetailText('2 of 3 listed desk boxes pinned here, 4 agents in the roster', stamp, hasDetail)
  === 'T:operator.ready_detail_seats_count{"pinned":"2","desks":"3","agents":"4"}')
ok('detail: a near-miss seats line stays raw',
  readinessDetailText('2 of 3 listed desk boxes pinned here', stamp, hasDetail) === '2 of 3 listed desk boxes pinned here')
const enOp = JSON.parse(readFileSync(new URL('../../i18n/locales/en.json', import.meta.url), 'utf8')).operator
const hostRowHub = 'no tenant_hosts row'
let detailEn = true
for (const [hub, key] of Object.entries(READINESS_DETAIL_KEYS)) {
  if (hub === hostRowHub) continue
  if (enOp[key.slice('operator.'.length)] !== hub) detailEn = false
}
ok('detail: every mapped string equals its en value', detailEn && Object.keys(READINESS_DETAIL_KEYS).length === 23)
ok('detail: the host-row line does not say tenant',
  enOp.ready_detail_no_tenant_hosts === 'no host row' && !/tenant/i.test(enOp.ready_detail_no_tenant_hosts))
ok('detail: the seats key keeps the three placeholders',
  enOp.ready_detail_seats_count === '{pinned} of {desks} listed desk boxes pinned here, {agents} agents in the roster')

/* the loading and failed lines are the pane's own text */
ok('the pane names the loading text', /t\('operator\.readiness_loading'\)/.test(paneSrc))
ok('the pane names the failed text', /t\('operator\.readiness_failed'\)/.test(paneSrc))
ok('bag: no bag is loading', readinessBagKind(undefined) === 'loading')
ok('bag: pending is loading', readinessBagKind({ pending: true }) === 'loading')
ok('bag: an error is failed', readinessBagKind({ error: true }) === 'failed')
ok('bag: no body is failed', readinessBagKind({}) === 'failed')
ok('bag: a body is ready', readinessBagKind({ body: { steps: [] } }) === 'ready')

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nAll operator-console checks passed.')
