// Spec 192 row L6: Settings -> AI vendors reads the hub's /v1/vendor-logins
// (utils/vendor-logins.mjs): the cards, each box's row word, where a login
// came from, the seats a Switch account or a Log out names, the label name
// rule, and the mock hub. The hub half is csi-spl-api
// internal/hub/vendor_logins_test.go; the browser half is
// tests/e2e/ai-vendors.test.mjs.
// Run: node tests/unit/vendor-logins.test.mjs
import {
  AI_VENDOR_KINDS,
  labelNameOK,
  loginSource,
  mockVendorLogins,
  normalizeVendorLogins,
  runningSeats,
  vendorBoxRow,
  vendorLoginsErrorKey,
} from '../../src/utils/vendor-logins.mjs'
import { mockSigninRelay } from '../../src/utils/signin-relay.mjs'
import { runsInUnitSuite } from './lib/in-suite.mjs'

let failed = 0
const ok = (name, cond, why = '') => { if (cond) console.log(`  OK   ${name}`); else { failed++; console.log(`  FAIL ${name} ${why}`) } }
const raises = (fn, status, token) => { try { fn(); return false } catch (e) { return e.status === status && e.token === token } }

console.log('vendor-logins')
ok('five cards, codex not one (spec 8)', AI_VENDOR_KINDS.join() === 'claude,grok,agy,mistral,qwen')

/* a body as the hub sends it (hub vendorLoginsView) */
const body = {
  kinds: [{ kind: 'claude', switch_on: true }, { kind: 'grok', switch_on: true }, { kind: 'agy', switch_on: false }, { kind: 'codex', switch_on: true }],
  boxes: [
    { box: 'b1', state: 'online', logins: { claude: { signed_in: 'yes', account: 'acct-0a1b2c3d', plan: 'max', weekly_pct: 40 }, grok: { signed_in: 'no', relayable: 'no_relay' } }, relays: [], pending: [] },
    { box: 'b2', state: 'online', logins: { claude: { signed_in: 'yes', account: 'acct-0a1b2c3d' } }, relays: [{ relay: 'r1', kind: 'grok', op: 'login', state: 'url', url: 'https://example.com/x' }], pending: [] },
    { box: 'b3', state: 'offline', logins: {}, relays: [], pending: [{ kind: 'claude', op: 'copy', at: '2026-12-02T10:00:00Z' }] },
    { box: 'b4', state: 'rejoin_needed', logins: {}, relays: [], pending: [] },
    { box: 'b5', state: 'online', logins: { claude: { signed_in: 'expired', account: 'not-a-label' } }, relays: [{ relay: 'r2', kind: 'claude', op: 'renew', state: 'failed', reason: 'other_account' }], pending: [] },
  ],
  labels: { 'acct-0a1b2c3d': 'Team A', 'x@example.com': 'leak' },
  audit: [
    { kind: 'claude', box: 'b2', op: 'copy', by: 'FirstName LastName', at: '2026-12-02T10:01:00Z', result: 'copied', account: 'acct-0a1b2c3d' },
    { kind: 'claude', box: 'b1', op: 'login', by: 'FirstName LastName', at: '2026-12-02T10:00:00Z', result: 'signed_in', account: 'acct-0a1b2c3d' },
  ],
}
const v = normalizeVendorLogins(body)
ok('kinds: the five, in page order, the switch per kind', v.kinds.map((k) => k.kind + ':' + (k.switchOn ? 1 : 0)).join() === 'claude:1,grok:1,agy:0,mistral:0,qwen:0')
ok('mistral and qwen are key kinds [Q-5 B]', v.kinds.filter((k) => k.keyKind).map((k) => k.kind).join() === 'mistral,qwen')
ok('CONTROL a label key that is not acct-<8 hex> is dropped', Object.keys(v.labels).join() === 'acct-0a1b2c3d')
ok('a relay with a URL is mine; the URL itself is not kept', v.boxes[1].relays[0].mine === true && !JSON.stringify(v).includes('example.com/x'))
ok('a body that is not an object reads as no boxes', normalizeVendorLogins(null).boxes.length === 0 && normalizeVendorLogins('x').kinds.length === 5)

const row = (i, kind) => vendorBoxRow(v.boxes[i], kind, v.audit)
ok('b1 claude: done, signed in here, label and weekly %', row(0, 'claude').word === 'done' && row(0, 'claude').source === 'here' &&
  row(0, 'claude').login.account === 'acct-0a1b2c3d' && row(0, 'claude').login.weeklyPct === 40)
ok('b1 grok: no_relay (spec 5.2)', row(0, 'grok').noRelay === true && row(0, 'grok').word === 'none')
ok('b2 claude: copied from b1 (the sign-in of the same label)', row(1, 'claude').source === 'copied' && row(1, 'claude').from === 'b1')
ok('b2 grok: waiting for the code', row(1, 'grok').word === 'waiting' && row(1, 'grok').relay.relay === 'r1')
ok('b3: offline with an op pending; another kind just offline', row(2, 'claude').word === 'pending' && row(2, 'grok').word === 'offline')
ok('b4: re-join needed', row(3, 'claude').word === 'rejoin_needed')
ok('b5 claude: failed with the box reason; a bad label reads as none', row(4, 'claude').word === 'failed' && row(4, 'claude').reason === 'other_account' && row(4, 'claude').login.account === '')
ok('a failed relay with reason no_relay marks the row no_relay', vendorBoxRow({ box: 'x', state: 'online', logins: {}, pending: [],
  relays: [{ relay: 'r', kind: 'agy', state: 'failed', reason: 'no_relay' }] }, 'agy').noRelay === true)
ok('CONTROL a finished relay does not hold the row', vendorBoxRow({ box: 'x', state: 'online', logins: { claude: { signedIn: 'yes', account: '', noRelay: false } }, pending: [],
  relays: [{ relay: 'r', kind: 'claude', state: 'signed_in' }] }, 'claude').word === 'done')
ok('loginSource: no audit row -> here', loginSource([], 'claude', 'b1').source === 'here')
ok('loginSource: a copy with no sign-in on record -> copied, no box', loginSource([{ kind: 'claude', box: 'b2', op: 'copy', account: 'acct-0a1b2c3d', at: 'z' }], 'claude', 'b2').from === '')

const people = [
  { id: 'c-101', box: 'b1', online: true }, { id: 'c-102', box: 'b1', online: false }, { id: 'g-201', box: 'b1', online: true },
  { id: 'a-301', box: 'b2', online: true }, { id: 'c-103', box: 'b9', online: true }, { id: 'HUM-1', box: 'b1', online: true },
]
ok('the running claude seats on b1, b2: online, that vendor only', runningSeats(people, 'claude', ['b1', 'b2']).join() === 'c-101@b1')
ok('agy seats are the a- ids', runningSeats(people, 'agy', ['b1', 'b2']).join() === 'a-301@b2')

ok('a label name of letters, digits, spaces, - and _', labelNameOK('Team A-1_x'))
ok('CONTROL an email-shaped name is refused (R1)', !labelNameOK('x@example.com'))
ok('CONTROL empty and 41 characters are refused', !labelNameOK('') && !labelNameOK('x'.repeat(41)) && labelNameOK('x'.repeat(40)))
ok('known refusals have their own line', vendorLoginsErrorKey({ token: 'signin_relay_off' }).endsWith('.error.signin_relay_off') &&
  vendorLoginsErrorKey({ token: 'internal' }).endsWith('.error.generic'))

/* the mock hub: switch from the caller, a login opens a B11 mock relay */
ok('mock: switch off -> 403 signin_relay_off', raises(() => mockVendorLogins('op', 'claude', { op: 'login' }, []), 403, 'signin_relay_off'))
const m0 = normalizeVendorLogins(mockVendorLogins('list', '', null, ['claude', 'grok']))
ok('mock: four boxes on the mock roster, grok no_relay on box-a', m0.boxes.map((b) => b.box).join() === 'box-a,box-desk,box-b,box-x' &&
  vendorBoxRow(m0.boxes[0], 'grok').noRelay)
const ans = mockVendorLogins('op', 'claude', { op: 'login' }, ['claude'])
const relay = ans.relays['box-a']
ok('mock: a login opens one relay on the source box', ans.source === 'box-a' && Boolean(relay))
mockSigninRelay('input', relay, { input: 'relay-input-0000-fake' }, null)
const m1 = mockVendorLogins('list', '', null, ['claude'])
ok('mock: once signed in, box-desk has the copy and the audit says so', m1.boxes[1].logins.claude.signed_in === 'yes' && m1.audit.some((a) => a.op === 'copy' && a.box === 'box-desk'))
ok('mock: the code is nowhere in its answer', !JSON.stringify(m1).includes('relay-input-0000-fake'))
ok('mock: an email-shaped label name -> 400 bad_label_name', raises(() => mockVendorLogins('label', 'acct-0a1b2c3d', { name: 'x@example.com' }), 400, 'bad_label_name'))
mockVendorLogins('label', 'acct-0a1b2c3d', { name: 'Team A' })
ok('mock: a label name is kept', mockVendorLogins('list', '', null, []).labels['acct-0a1b2c3d'] === 'Team A')

const s = runsInUnitSuite(import.meta.url)
ok('pnpm test runs this suite', s.ok, s.why)

if (failed) {
  console.error(`\n${failed} failure(s)`)
  process.exit(1)
}
console.log('\nAll vendor-logins checks passed.')
