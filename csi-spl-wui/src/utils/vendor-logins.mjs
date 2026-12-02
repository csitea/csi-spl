/**
 * The AI vendors section of Settings (spec 192 section 8, row L6; build plan
 * v1.0 section 3.7): each agent vendor's login on every box of the
 * workspace, for its biz owners and admins (vendor_logins.manage, Q-1 A).
 * The hub half is row L2 (csi-spl-api internal/hub/vendor_logins.go):
 *   GET  /v1/vendor-logins           { kinds: [{ kind, switch_on }],
 *                                      boxes: [{ box, state, logins, relays, pending, pauses }],
 *                                      labels: { acct: name }, audit: [{ kind, box, op, by, at, result, account }] }
 *   POST /v1/vendor-logins/{kind}    { op, box? } -> 202 { op, kind, source, relays: { box: relay }, pending }
 *   PUT  /v1/vendor-logins/labels/{account_label} { name } -> 204
 * The code the vendor shows goes through the B11 relay
 * (POST /v1/signin-relay/{relay}/input, utils/signin-relay.mjs), never
 * through here. Nothing below holds a code, a token or an email: a login is
 * its yes / no, its label acct-<8 hex>, its plan word, expiry and weekly %.
 * Node tests import this file; pages/tenant-settings/ai-vendors.vue, its
 * components and the lazy client half (its mock) do too.
 */

import { agentKindOf, isAgentId } from './agent-id.mjs'
import { mockOpenRelay, mockRelayState } from './signin-relay.mjs'

/** The cards, in page order (spec 8): codex is not one. */
export const AI_VENDOR_KINDS = Object.freeze(['claude', 'grok', 'agy', 'mistral', 'qwen'])
/** The kinds whose key is set on Agent keys, not signed in here [Q-5 B]. */
const AI_VENDOR_KEY_KINDS = Object.freeze(['mistral', 'qwen'])

const LABEL_RE = /^acct-[0-9a-f]{8}$/
/* the hub's labelNameRe: no @, so no email-shaped name is ever stored (R1) */
const LABEL_NAME_RE = /^[A-Za-z0-9 _-]{1,40}$/
/* relay states after which the box has nothing more to say on it */
const RELAY_FINAL = ['signed_in', 'signed_out', 'copied', 'ended', 'status']

const str = (v) => (typeof v === 'string' ? v : '')
const arr = (v) => (Array.isArray(v) ? v : [])
const obj = (v) => (v && typeof v === 'object' && !Array.isArray(v) ? v : {})

/** True for a name the hub keeps for a label: 1..40 letters, digits, spaces, - or _. */
export function labelNameOK(name) {
  return typeof name === 'string' && LABEL_NAME_RE.test(name)
}

function normalizeLogin(v) {
  const l = obj(v)
  const pct = Number.isInteger(l.weekly_pct) && l.weekly_pct >= 0 && l.weekly_pct <= 100 ? l.weekly_pct : null
  return {
    signedIn: str(l.signed_in), account: LABEL_RE.test(str(l.account)) ? l.account : '', plan: str(l.plan),
    expiresAt: str(l.expires_at), weeklyPct: pct, weeklyReset: str(l.weekly_reset), noRelay: l.relayable === 'no_relay',
  }
}

function normalizeBox(v) {
  const b = obj(v)
  /** @type {Record<string, ReturnType<typeof normalizeLogin>>} */
  const logins = {}
  for (const [k, l] of Object.entries(obj(b.logins))) logins[k] = normalizeLogin(l)
  /* mine: the hub sends the vendor URL only to the member who started it */
  const relays = arr(b.relays).map((r) => ({
    relay: str(r && r.relay), kind: str(r && r.kind), op: str(r && r.op), state: str(r && r.state),
    reason: str(r && r.reason), mine: Boolean(r && str(r.url)),
  })).filter((r) => r.relay && r.kind)
  const pending = arr(b.pending).map((p) => ({ kind: str(p && p.kind), op: str(p && p.op) })).filter((p) => p.kind)
  const state = ['online', 'offline', 'rejoin_needed'].includes(b.state) ? b.state : 'offline'
  return { box: str(b.box), state, logins, relays, pending }
}

/** GET's answer as the page reads it; anything malformed is left out. */
export function normalizeVendorLogins(body) {
  const b = obj(body)
  const on = new Set(arr(b.kinds).filter((k) => k && k.switch_on === true).map((k) => k.kind))
  /** @type {Record<string, string>} */
  const labels = {}
  for (const [k, n] of Object.entries(obj(b.labels))) if (LABEL_RE.test(k) && typeof n === 'string') labels[k] = n
  const audit = arr(b.audit).map((a) => ({
    kind: str(a && a.kind), box: str(a && a.box), op: str(a && a.op), by: str(a && a.by),
    at: str(a && a.at), result: str(a && a.result), account: str(a && a.account),
  })).filter((a) => a.kind && a.box)
  return {
    kinds: AI_VENDOR_KINDS.map((kind) => ({ kind, switchOn: on.has(kind), keyKind: AI_VENDOR_KEY_KINDS.includes(kind) })),
    boxes: arr(b.boxes).map(normalizeBox).filter((x) => x.box),
    labels,
    audit,
  }
}

/**
 * Where a box's login of kind came from (spec 7.2): 'copied' when the newest
 * audit row naming this box is a copy, with the source box when a sign-in of
 * the same label on another box is on record before it; else 'here'. The
 * audit is newest first, as the hub sends it.
 */
export function loginSource(audit, kind, box) {
  const rows = arr(audit).filter((a) => a.kind === kind)
  const last = rows.find((a) => a.box === box)
  if (!last || last.op !== 'copy') return { source: 'here', from: '' }
  const from = rows.find((a) => a.op !== 'copy' && a.box !== box && a.account === last.account && a.at <= last.at && a.result === 'signed_in')
  return { source: 'copied', from: from ? from.box : '' }
}

/**
 * One box's row of one kind (spec 7.2, 5.3). word: done, waiting (for the
 * code), working, failed (reason), offline, pending (an op waits for the
 * box), rejoin_needed, expired, limited, or none (no login).
 */
export function vendorBoxRow(box, kind, audit = []) {
  const login = box.logins[kind] || normalizeLogin(null)
  const relay = box.relays.find((r) => r.kind === kind && !RELAY_FINAL.includes(r.state)) || null
  const base = { box: box.box, login, relay, noRelay: login.noRelay, word: 'none', reason: '', source: 'here', from: '' }
  if (box.state === 'rejoin_needed') return { ...base, word: 'rejoin_needed' }
  if (relay && relay.state === 'failed') {
    return { ...base, word: 'failed', reason: relay.reason || 'other', noRelay: login.noRelay || relay.reason === 'no_relay' }
  }
  if (relay) return { ...base, word: relay.state === 'url' ? 'waiting' : 'working' }
  if (box.state === 'offline') return { ...base, word: box.pending.some((p) => p.kind === kind) ? 'pending' : 'offline' }
  if (login.signedIn === 'yes') return { ...base, word: 'done', ...loginSource(audit, kind, box.box) }
  if (login.signedIn === 'expired' || login.signedIn === 'limited') return { ...base, word: login.signedIn }
  return base
}

/** The running seats of kind on boxes (that vendor's agent ids, online), for the confirms (spec 6.2). */
export function runningSeats(people, kind, boxes) {
  const want = kind === 'agy' ? 'antigravity' : kind
  const on = new Set(arr(boxes))
  return arr(people).filter((p) => p && p.online && on.has(p.box) && isAgentId(p.id) && agentKindOf(p.id) === want)
    .map((p) => p.id + '@' + p.box)
}

/** A refusal -> its i18n key under tenant_settings.vendor_logins.error. */
export function vendorLoginsErrorKey(err) {
  const token = err && typeof err.token === 'string' ? err.token : ''
  const known = ['signin_relay_off', 'box_offline', 'box_key_not_enrolled', 'bad_label_name', 'act_as_refused', 'admin_unconfirmed']
  return 'tenant_settings.vendor_logins.error.' + (known.includes(token) ? token : 'generic')
}

/* ---- the mock hub (NUXT_PUBLIC_USE_MOCK) --------------------------------- */

/*
 * The mock workspace, on the mock roster's boxes: box-a online with claude
 * signed in and grok's CLI not relayable (no_relay), box-desk online with no
 * login, box-b offline, box-x never enrolled its key (rejoin_needed). The
 * switch per kind is the B11 mock's (spool.mock.signin_relay_kinds). The
 * state lives in memory, for one page load.
 */
const MOCK_BOX_STATE = Object.freeze({ 'box-a': 'online', 'box-desk': 'online', 'box-b': 'offline', 'box-x': 'rejoin_needed' })
const MOCK_URL = 'https://example.com/oauth/authorize?mock=1'
const mockState = { labels: {}, logins: null, relays: [], audit: [] }

function mockLogins() {
  if (!mockState.logins) {
    mockState.logins = {
      'box-a': { claude: { signed_in: 'yes', account: 'acct-0a1b2c3d', plan: 'max', weekly_pct: 42 }, grok: { signed_in: 'no', relayable: 'no_relay' } },
      'box-desk': {},
      'box-b': { claude: { signed_in: 'yes', account: 'acct-0a1b2c3d' } },
      'box-x': {},
    }
  }
  return mockState.logins
}

function mockError(status, token) {
  const err = new Error(token)
  err.status = status
  err.token = token
  return err
}

function mockAudit(kind, box, op, result, account) {
  mockState.audit.unshift({ kind, box, op, by: 'FirstName LastName', at: new Date().toISOString(), result, account })
}

/* a relay the B11 mock signed in -> the box's login, then a copy to box-desk */
function mockSettle() {
  for (const r of mockState.relays) {
    if (r.done || mockRelayState(r.relay) !== 'signed_in') continue
    r.done = true
    mockLogins()[r.box][r.kind] = { signed_in: 'yes', account: 'acct-5e6f7a8b' }
    mockAudit(r.kind, r.box, r.op, 'signed_in', 'acct-5e6f7a8b')
    mockLogins()['box-desk'][r.kind] = { signed_in: 'yes', account: 'acct-5e6f7a8b' }
    mockAudit(r.kind, 'box-desk', 'copy', 'copied', 'acct-5e6f7a8b')
  }
}

function mockGet(kindsOn) {
  mockSettle()
  const boxes = Object.entries(MOCK_BOX_STATE).map(([box, state]) => ({
    box, state, logins: mockLogins()[box], pending: [], pauses: {},
    relays: mockState.relays.filter((r) => r.box === box && !r.done)
      .map((r) => ({ relay: r.relay, kind: r.kind, op: r.op, state: mockRelayState(r.relay) || 'ended', url: MOCK_URL })),
  }))
  return {
    kinds: ['claude', 'grok', 'agy', 'mistral', 'qwen', 'codex'].map((kind) => ({ kind, switch_on: kindsOn.includes(kind) })),
    boxes, labels: { ...mockState.labels }, audit: mockState.audit.slice(0, 50),
  }
}

function mockOp(kind, body, kindsOn) {
  const op = body && body.op
  if (['login', 'switch', 'renew'].includes(op)) {
    if (!kindsOn.includes(kind)) throw mockError(403, 'signin_relay_off')
    const relay = mockOpenRelay(kind, 'box-a')
    mockState.relays.push({ relay, kind, op, box: 'box-a' })
    return { op, kind, source: 'box-a', relays: { 'box-a': relay }, pending: ['box-b'] }
  }
  if (op === 'logout') {
    for (const box of ['box-a', 'box-desk']) {
      if (!mockLogins()[box][kind]) continue
      mockLogins()[box][kind] = { ...mockLogins()[box][kind], signed_in: 'no', account: '' }
      mockAudit(kind, box, op, 'signed_out', '')
    }
    return { op, kind, relays: {}, pending: ['box-b'] }
  }
  throw mockError(400, 'bad_op')
}

/** One mock route: 'list'; 'op' (kind, {op, box?}); 'label' (account label, {name}). kindsOn: the switch. */
export function mockVendorLogins(op, kind, body, kindsOn = []) {
  if (op === 'list') return mockGet(kindsOn)
  if (op === 'op') return mockOp(kind, body, kindsOn)
  if (op === 'label') {
    if (!LABEL_RE.test(String(kind))) throw mockError(400, 'bad_label')
    if (!labelNameOK(body && body.name)) throw mockError(400, 'bad_label_name')
    mockState.labels[kind] = body.name
    return null
  }
  throw new Error('vendorLogins: unknown op ' + op)
}
