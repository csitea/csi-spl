/**
 * The mock hub's member directory (NUXT_PUBLIC_USE_MOCK=1). Its
 * own module so spool-client loads it only in a mock build (dynamic import):
 * the initial chunk stays inside the 027 budget (SPL-1037).
 */
import { looksLikeEmail } from './tenant-users.mjs'


function mockErr(status, token) {
  const e = new Error(`spool ${status} ${token}`)
  e.status = status
  e.token = token
  return e
}

/** The hub's invitemail.DefaultMinGap: least time between two mails of one invite. */
export const MOCK_MAIL_GAP_MS = 10 * 60 * 1000

/**
 * The hub's rules for one POST /v1/members/invites (CLE-77780, FR-016): every
 * POST (re)stores the invite and resets mail_count, keeping mailed_at; no_mail
 * sends nothing; a mailing POST mails unless the last mail is under
 * MOCK_MAIL_GAP_MS old ('rate_limited'). HUM-10 2026-10-03: the page hid that
 * skip; the mock reproduces it so the e2e can drive it.
 */
function mockMailStep(prev, at, noMail) {
  const last = prev?.mailed_at || null
  if (noMail) return { mail: 'not_sent', mailCount: 0, mailedAt: last }
  if (last && at.getTime() - new Date(last).getTime() < MOCK_MAIL_GAP_MS) return { mail: 'rate_limited', mailCount: 0, mailedAt: last }
  return { mail: 'sent', mailCount: 1, mailedAt: at.toISOString() }
}

/** The hub's SPOOL_HUB_AUTH_NATIVE_MAIL_MIN_INTERVAL default: least time between two reset links. */
export const MOCK_RESET_GAP_MS = 60 * 1000

const MOCK_ROLES = ['biz_owner', 'product_owner', 'admin', 'developer', 'tester', 'pure_agent', 'biz_customer', 'regular_user', 'architect', 'visitor']

/** The mock directory's seed members (a fresh copy per directory: remove() splices it). */
function mockMembers() {
  const t0 = '2026-09-20T09:00:00Z'
  return [
    { human_id: 'HUM-1', display_name: 'Admin (you)', email: 'admin@example.com', role: 'admin', since: t0, sign_in: ['password'] },
    { human_id: 'HUM-2', display_name: 'Owner', email: 'owner@example.com', role: 'biz_owner', since: t0, sign_in: ['google'] },
    { human_id: 'HUM-3', display_name: 'Dev One', email: 'dev1@example.com', role: 'developer', since: '2026-09-21T10:00:00Z', sign_in: ['password'] },
    { human_id: 'HUM-12', display_name: 'Tess Tester', email: 'tester@example.com', role: 'tester', roles: ['tester', 'regular_user'], since: '2026-09-22T11:00:00Z', sign_in: ['google'] },
  ]
}

/**
 * t1 ea0af569: the hub's POST /v1/members/{id}/password-reset rules over the
 * mock members; resetAt holds when each member's last link went out (the
 * hub's mail floor).
 */
function mockPasswordReset(find, you, now) {
  const resetAt = {}
  return (id, signOut) => {
    const m = find(id)
    if (!m) throw mockErr(404, 'not_found')
    if (m.role === 'biz_owner') throw mockErr(403, 'forbidden')
    if (id === you) throw mockErr(409, 'self')
    if (!(m.sign_in || []).includes('password')) throw mockErr(409, 'no_password')
    const at = now().getTime()
    if (resetAt[id] && at - resetAt[id] < MOCK_RESET_GAP_MS) throw mockErr(429, 'rate_limited')
    resetAt[id] = at
    return { human_id: id, email: m.email, signed_out: Boolean(signOut) }
  }
}

/**
 * What another admin did meanwhile, for the e2e's controls: a one-shot
 * localStorage row { human, roles } changes that member before the call,
 * { refuse: token } makes the hub refuse it with 409.
 */
function takeMockNext() {
  try {
    const raw = globalThis.localStorage?.getItem('spool.mock.members.next')
    if (!raw) return null
    globalThis.localStorage.removeItem('spool.mock.members.next')
    return JSON.parse(raw)
  } catch { return null }
}

/** PUT /v1/members/{id}/roles over the mock members, in the order the hub checks. */
function mockSetRoles({ find, holds, setOf, admins }) {
  return (id, roles, primary, from) => {
    const next = takeMockNext()
    if (next?.refuse) throw mockErr(409, next.refuse)
    if (next?.human) Object.assign(find(next.human), { role: next.roles[0], roles: next.roles })
    if (!roles.length || roles.some((r) => !MOCK_ROLES.includes(r))) throw mockErr(400, 'bad_role')
    if (roles.includes('biz_owner')) throw mockErr(403, 'forbidden')
    if (primary && !roles.includes(primary)) throw mockErr(400, 'bad_role')
    const m = find(id)
    if (!m) throw mockErr(404, 'not_found')
    if (holds(m, 'biz_owner')) throw mockErr(403, 'forbidden')
    const held = setOf(m)
    if (from && (from.length !== held.length || from.some((r) => !held.includes(r)))) throw mockErr(409, 'role_changed')
    if (holds(m, 'admin') && !roles.includes('admin') && admins(id) === 0) throw mockErr(409, 'last_admin')
    m.role = primary || (roles.includes(m.role) ? m.role : roles[0])
    m.roles = [m.role, ...roles.filter((r) => r !== m.role)]
    return { tenant_id: 'mock', human_id: id, role: m.role, roles: m.roles }
  }
}

/**
 * The hub's rules in memory: the viewer (HUM-1) is an admin; a biz_owner is
 * beyond the admin's reach; nobody removes themselves; the last admin stays.
 * `now` is the one clock: it drives an invite's `mailed_at` and `expired`, the
 * mail rate limit (MOCK_MAIL_GAP_MS) and a member's `access_ended`.
 */
export function createMockDirectory(now = () => new Date()) {
  const members = mockMembers()
  let invites = [{ email: 'pending@example.com', role: 'developer', invited_by: 'HUM-1', created_at: '2026-09-24T08:00:00Z', expires_at: '2026-10-01T08:00:00Z' }]
  const you = 'HUM-1'
  const setOf = (m) => m.roles || [m.role]
  const holds = (m, role) => setOf(m).includes(role)
  const admins = (except) => members.filter((m) => m.human_id !== except && holds(m, 'admin')).length
  const find = (id) => members.find((m) => m.human_id === id)
  return {
    list() {
      return {
        tenant_id: 'mock',
        you,
        members: members.map((m) => ({ ...m, roles: setOf(m), you: m.human_id === you, manageable: m.human_id !== you && !holds(m, 'biz_owner') })),
        invites: invites.map((i) => ({ ...i, expired: new Date(i.expires_at) <= now() })),
        roles: MOCK_ROLES.map((id) => ({ id, grantable: id !== 'biz_owner' })),
      }
    },
    invite(email, role, { noMail } = {}) {
      const e = String(email || '').trim().toLowerCase()
      if (!looksLikeEmail(e)) throw mockErr(400, 'bad_email')
      const r = role || 'developer'
      if (!MOCK_ROLES.includes(r)) throw mockErr(400, 'bad_role')
      if (r === 'biz_owner') throw mockErr(403, 'forbidden')
      const at = now()
      const { mail, mailCount, mailedAt } = mockMailStep(invites.find((i) => i.email === e), at, noMail)
      invites = invites.filter((i) => i.email !== e)
      invites.push({ email: e, role: r, invited_by: you, created_at: at.toISOString(), expires_at: new Date(at.getTime() + 7 * 864e5).toISOString(), mail_count: mailCount, mailed_at: mailedAt })
      return { email: e, role: r, mail }
    },
    setRoles: mockSetRoles({ find, holds, setOf, admins }),
    patch(id, p = {}) {
      const m = find(id)
      if (!m) throw mockErr(404, 'not_found')
      if (m.role === 'biz_owner') throw mockErr(403, 'forbidden')
      if (p.disabled === true && id === you) throw mockErr(409, 'self')
      if (p.disabled === true && m.role === 'admin' && admins(id) === 0) throw mockErr(409, 'last_admin')
      if (p.display_name !== undefined) {
        const n = String(p.display_name).trim()
        if (!n) throw mockErr(400, 'bad_name')
        m.display_name = n
      }
      if (p.disabled !== undefined) m.suspended = Boolean(p.disabled)
      if (p.access_until !== undefined) {
        if (id === you) throw mockErr(409, 'self')
        if (p.access_until !== null && Number.isNaN(Date.parse(p.access_until))) throw mockErr(400, 'bad_access_until')
        m.access_until = p.access_until
        m.access_ended = p.access_until !== null && Date.parse(p.access_until) <= now().getTime()
      }
      return null
    },
    remove(id) {
      const m = find(id)
      if (!m) throw mockErr(404, 'not_found')
      if (m.role === 'biz_owner') throw mockErr(403, 'forbidden')
      if (id === you) throw mockErr(409, 'self')
      if (m.role === 'admin' && admins(id) === 0) throw mockErr(409, 'last_admin')
      members.splice(members.indexOf(m), 1)
      return null
    },
    resetPassword: mockPasswordReset(find, you, now),
    revoke(email) {
      const e = String(email || '').trim().toLowerCase()
      if (!invites.some((i) => i.email === e)) throw mockErr(404, 'not_found')
      invites = invites.filter((i) => i.email !== e)
      return null
    },
  }
}
