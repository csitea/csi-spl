/**
 * P3-30 (perf audit round 3): the spool client's writers, admin and issue
 * calls - every method no first screen needs. spool-client.mjs is in the
 * initial JS; this half loads on the first call to one of these (its stubs
 * there await this chunk), so it no longer rides every first load. Each
 * takes the client's ctx first: { live, mock, state, dir, tenantMock,
 * issuesMock, root, configError, conn, hubFetch }.
 *
 * Only `lazySpoolMethods` is exported: Nuxt auto-imports every utils/ export
 * by name, and a name like createChannel would collide with other modules'.
 */
import { channelSlug, isPublicChannel, normalizeChannelId, parseMention, rosterHumanIds, sha256Hex } from './channel-feed.mjs'
import { channelsFromView, normalizeViewMessage } from './view-api.mjs'
import { dedupeByMsgId, mirrorFields } from './issue-comments.mjs'
import { storageGet, storageGetJson, storageSetJson } from './prefs.mjs'
import { CHANNEL_ORDER_MAX, MOCK_CHANNEL_ORDER_KEY, normalizeChannelOrder } from './channel-order.mjs'
import { credentialsFor } from './spool-client.mjs'
import { FLOW_SEEN_KEY, flowEventKind, mockFlowCounts, mockFlowEvents, mockFlowKeys, parseFlowCounts, parseFlowKeys } from './flow-badge.mjs'
import { MOCK_RELEASES, flowByNewest, foldFlowEvents, foldReleases, parseFlowLines } from './flow-fold.mjs'
import { loadCursors } from './read-cursor.mjs'
import { mockArchivePolicy, mockMeGet, mockRefused } from './act-as-mock.mjs'
import { mockLookupIds } from './id-lookup.mjs'
import { mockFleetRead, mockFleetWrite } from './fleet-load.mjs'
import { mockPreviews } from './link-preview-lookup.mjs'
import { mockOperatorArchive, mockOperatorCreate, mockOperatorList, mockOperatorPatch, mockOperatorReadiness } from './operator-console.mjs'

const HUMAN_ID_RE = /^HUM-[0-9]+$/

/* issues-v1 §4 query - the same as issues.mjs issueQuery (kept here so the
   Issues code stays out of this chunk too; tests/unit/issues.test.mjs
   checks the two agree). */
function issueQuery(filter = {}, sort = '', page = {}) {
  const q = new URLSearchParams()
  if (filter.kind) q.set('kind', filter.kind)
  const normSt = (st) => (st === '10-archived' ? 'archived' : st === 'paused' ? 'onhold' : st)
  for (const k of ['epic', 'parent', 'status', 'priority', 'level', 'assignee', 'reviewer', 'label']) {
    const v = filter[k]
    if (Array.isArray(v) && v.length) q.set(k, (k === 'status' ? v.map(normSt) : v).join(','))
  }
  if (filter.mine) q.set('mine', '1')
  if (filter.includeArchived) q.set('include_archived', '1')
  if (filter.discussion) q.set('discussion', filter.discussion)
  if (filter.deadlineBefore) q.set('deadline_before', filter.deadlineBefore)
  if (filter.deadlineAfter) q.set('deadline_after', filter.deadlineAfter)
  if (sort && sort !== 'priority') q.set('sort', sort)
  if (page.dir) q.set('dir', page.dir)
  if (page.limit) q.set('limit', String(page.limit))
  if (page.cursor) q.set('cursor', page.cursor)
  return q.toString()
}

const CHANNEL_ERRORS = {
  channel_exists: (slug) => `#${slug} already exists`,
  channel_archived: (slug) => `#${slug} is reserved: an archived channel has this name`,
  bad_channel: (slug) => `"${slug}" is not a valid channel name (a-z, 0-9, "-", max 64)`,
}

function parseMemberList(data, channel) {
  const members = Array.isArray(data && data.members) ? data.members.map((id) => String(id)) : []
  const agents = Array.isArray(data && data.agents)
    ? data.agents.map((a) => {
      const row = { id: String((a && a.id) || ''), box: String((a && a.box) || '') }
      if (a && typeof a.online === 'boolean') row.online = a.online
      if (a && typeof a.seated === 'boolean') row.seated = a.seated
      return row
    }).filter((a) => a.id)
    : []
  const responders = Array.isArray(data && data.responders)
    ? data.responders.map((id) => String(id)).filter(Boolean)
    : []
  return {
    channel: String((data && data.channel) || channel || ''),
    default: Boolean(data && data.default),
    members,
    members_open_invite: Boolean(data && data.members_open_invite),
    created_by: String((data && data.created_by) || ''),
    agents,
    responders,
    // spec 025 section 11: addresses added before they joined the workspace
    invited: Array.isArray(data && data.invited) ? data.invited.map((e) => String(e)).filter(Boolean) : [],
    // spec 025 section 13: the same rows with their invite ids; a masked label
    // (j…@example.com) is undone by its id
    invitees: parseInvitees(data && data.invitees),
    ...(data && data.ai_agents_off === true ? { ai_agents_off: true } : {}), // SPL-1684
  }
}

/**
 * spec 025 section 13: [{id, label, masked}] of a members answer; [] when
 * absent. A masked row with no label (a name-only workspace, spec 154 section
 * 12.6) is kept: the dialog names it.
 */
function parseInvitees(rows) {
  if (!Array.isArray(rows)) return []
  return rows
    .map((r) => ({ id: String((r && r.id) || ''), label: String((r && r.label) || ''), masked: Boolean(r && r.masked === true) }))
    .filter((r) => r.id && (r.label || r.masked))
}

function memberError(status, token, detail) {
  return Object.assign(new Error(detail || token), { status, token, detail: detail || '' })
}

function mockMemberList(ctx, channel) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const known = id && state.channels.some((c) => c.channel_id === id)
  if (!known) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  if (isPublicChannel(id)) {
    return {
      channel: id,
      default: true,
      members: [],
      members_open_invite: false,
      created_by: 'hub',
      agents: (state.agentMembers[id] || []).slice(),
      ...mockAIAgentsOff(state, id),
    }
  }
  const row = state.channels.find((c) => c.channel_id === id)
  const members = (state.memberships[id] || []).slice()
  if (!members.includes(state.me.id)) {
    throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  }
  return {
    channel: id,
    default: false,
    members,
    members_open_invite: state.openInvite[id] === true,
    created_by: String((row && row.created_by) || ''),
    agents: (state.agentMembers[id] || []).slice(),
    // an invite id (a masked pick, t1) carries no label, like the hub's
    // name-only answer (spec 154 section 12.6); an address shows itself
    invited: mockInvited(state, id).map((e) => (INVITE_ID_RX.test(e) ? '' : e)),
    invitees: mockInvited(state, id).map((e) => (INVITE_ID_RX.test(e) ? { id: e, label: '', masked: true } : { id: e, label: e, masked: false })),
    ...mockAIAgentsOff(state, id),
  }
}

/** spec 025 section 13: an invite id, INV- and 16 hex. */
const INVITE_ID_RX = /^INV-[0-9a-f]{16}$/

/** spec 025 section 11: the mock's pending addresses of one channel. */
function mockInvited(state, id) {
  state.channelInvites ||= Object.create(null)
  state.channelInvites[id] ||= []
  return state.channelInvites[id]
}

/**
 * SPL-1684: the members answer carries ai_agents_off only when it is off. A
 * channel's own switch (state.aiAgents) wins over the workspace default; the
 * mock's default is on unless localStorage `spool.mock.ai-agents-default` is
 * 'off' (an e2e hook).
 */
function mockAIAgentsOff(state, id) {
  state.aiAgents ||= Object.create(null)
  const own = state.aiAgents[id]
  const on = typeof own === 'boolean' ? own : storageGet('spool.mock.ai-agents-default', 'on') !== 'off'
  return on ? {} : { ai_agents_off: true }
}

function mockMayInvite(ctx, row) {
  const { state } = ctx
  if (!row) return false
  if (row.created_by === state.me.id) return true
  if (state.openInvite[row.channel_id] === true) return true
  return Boolean(row.created_by) && !HUMAN_ID_RE.test(row.created_by)
}

function mockAddMember(ctx, channel, humanId) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const hid = String(humanId || '')
  if (!hid) throw memberError(400, 'bad_json', 'body must be {human_id}')
  const row = state.channels.find((c) => c.channel_id === id)
  if (!row) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  if (isPublicChannel(id)) {
    throw memberError(409, 'channel_public', `#${id} is a default channel: every member of the tenant already reads it`)
  }
  const members = state.memberships[id]
  if (!members || !members.includes(state.me.id)) {
    throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  }
  if (!mockMayInvite(ctx, row)) throw memberError(403, 'forbidden', 'forbidden')
  if (!HUMAN_ID_RE.test(hid) || !rosterHumanIds(state.roster).includes(hid)) {
    throw memberError(404, 'not_a_member', `${hid} is not a member of this tenant`)
  }
  if (!members.includes(hid)) members.push(hid)
  return { channel: id, human_id: hid, added_by: state.me.id }
}

/**
 * spec 025 section 11: an address, not a HUM id. The mock has no workspace
 * invites, so every well-formed address becomes a pending row.
 */
function mockAddInvitee(ctx, channel, email) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const raw = String(email || '').trim()
  const byId = INVITE_ID_RX.test(raw) // spec 025 section 13: an invite id
  const addr = byId ? raw : raw.toLowerCase()
  if (!byId && !addr.includes('@')) throw memberError(400, 'bad_email', 'email must be an address')
  const row = state.channels.find((c) => c.channel_id === id)
  if (!row) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  if (isPublicChannel(id)) {
    throw memberError(409, 'channel_public', `#${id} is a default channel: every member of the tenant already reads it`)
  }
  const members = state.memberships[id]
  if (!members || !members.includes(state.me.id)) {
    throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  }
  if (!mockMayInvite(ctx, row)) throw memberError(403, 'forbidden', 'forbidden')
  const invited = mockInvited(state, id)
  if (!invited.includes(addr)) invited.push(addr)
  return { channel: id, email: addr, pending: true, invite: 'created', added_by: state.me.id }
}

function mockAddAgent(ctx, channel, agentId, box) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const agent = String(agentId || '')
  const boxId = String(box || '')
  if (!agent || !boxId) throw memberError(400, 'bad_json', 'body must be {id, box}')
  const row = state.channels.find((c) => c.channel_id === id)
  if (!row) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  // A default channel takes agents too; any member picks them (created_by hub).
  if (!isPublicChannel(id)) {
    const members = state.memberships[id]
    if (!members || !members.includes(state.me.id)) {
      throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
    }
    if (!mockMayInvite(ctx, row)) throw memberError(403, 'forbidden', 'forbidden')
  }
  const announced = (state.roster && state.roster[boxId]) || []
  if (!announced.includes(agent)) {
    throw memberError(404, 'not_a_member', `${agent} is not announced on ${boxId}`)
  }
  const list = state.agentMembers[id] || (state.agentMembers[id] = [])
  if (!list.some((a) => a.id === agent && a.box === boxId)) list.push({ id: agent, box: boxId })
  return { channel: id, id: agent, box: boxId }
}

function mockRemoveMember(ctx, channel, humanId) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const hid = String(humanId || '')
  const row = state.channels.find((c) => c.channel_id === id)
  if (!row) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  if (isPublicChannel(id)) throw memberError(409, 'channel_public', `#${id} has no membership to remove`)
  const members = state.memberships[id]
  if (!members || !members.includes(state.me.id)) {
    throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  }
  if (hid !== state.me.id && !mockMayInvite(ctx, row)) throw memberError(403, 'forbidden', 'forbidden')
  if (hid.includes('@') || hid.startsWith('INV-')) { // a pending address (spec 025 sections 11, 13)
    const invited = mockInvited(state, id)
    if (!invited.includes(hid)) throw memberError(404, 'not_found', `no pending invite for that address in #${id}`)
    state.channelInvites[id] = invited.filter((e) => e !== hid)
    return null
  }
  state.memberships[id] = members.filter((m) => m !== hid)
  return null
}

function mockRemoveAgent(ctx, channel, agentId, box) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const agent = String(agentId || '')
  const boxId = String(box || '')
  const row = state.channels.find((c) => c.channel_id === id)
  if (!row) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  if (!isPublicChannel(id)) {
    const members = state.memberships[id]
    if (!members || !members.includes(state.me.id)) {
      throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
    }
    if (!mockMayInvite(ctx, row)) throw memberError(403, 'forbidden', 'forbidden')
  }
  const list = state.agentMembers[id] || []
  state.agentMembers[id] = list.filter((a) => !(a.id === agent && a.box === boxId))
  return null
}

function mockDeleteChannel(ctx, channel) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const row = state.channels.find((c) => c.channel_id === id)
  if (!row) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  const members = state.memberships[id] || []
  if (!isPublicChannel(id) && !members.includes(state.me.id)) {
    throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  }
  if (isPublicChannel(id)) throw memberError(409, 'channel_public', `#${id} is a default channel: it cannot be deleted`)
  if (row.created_by !== state.me.id) throw memberError(403, 'forbidden', 'forbidden')
  state.channels = state.channels.filter((c) => c.channel_id !== id)
  delete state.memberships[id]
  if (state.archivedChannels) delete state.archivedChannels[id]
  return null
}

function mockArchiveChannel(ctx, channel) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const row = state.channels.find((c) => c.channel_id === id)
  if (!row) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  const members = state.memberships[id] || []
  if (!isPublicChannel(id) && !members.includes(state.me.id)) {
    throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  }
  if (isPublicChannel(id)) throw memberError(409, 'channel_public', `#${id} is a default channel: it cannot be archived`)
  if (row.created_by !== state.me.id) throw memberError(403, 'forbidden', 'forbidden')
  state.archivedChannels = state.archivedChannels || {}
  state.archivedChannels[id] = { ...row, members: [...members] }
  state.channels = state.channels.filter((c) => c.channel_id !== id)
  return null
}

function mockUnarchiveChannel(ctx, channel) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const kept = state.archivedChannels && state.archivedChannels[id]
  if (!kept) throw memberError(404, 'unknown_channel', `no archived channel ${channel} in this tenant`)
  const { members, ...row } = kept
  if (!state.channels.some((c) => c.channel_id === id)) state.channels.push(row)
  state.memberships[id] = members || [state.me.id]
  delete state.archivedChannels[id]
  return row
}

function mockSetOpen(ctx, channel, flag) {
  const { state } = ctx
  const id = normalizeChannelId(channel)
  const row = state.channels.find((c) => c.channel_id === id)
  if (!row) throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  if (isPublicChannel(id)) {
    throw memberError(409, 'channel_public', `#${id} is a default channel: every member of the tenant already reads it`)
  }
  const members = state.memberships[id] || []
  if (!members.includes(state.me.id)) {
    throw memberError(404, 'unknown_channel', `no channel ${channel} in this tenant`)
  }
  if (row.created_by !== state.me.id) throw memberError(403, 'forbidden', 'forbidden')
  state.openInvite[id] = flag === true
  return { channel: id, members_open_invite: state.openInvite[id] === true }
}

/**
 * PUT /v1/me/channel-order (contracts/move-v1.md §7): the whole list;
 * answers the stored one, normalized ([] clears it -> null).
 */
async function setChannelOrder(ctx, ids) {
  const { live, mock } = ctx
  if (!Array.isArray(ids) || ids.some((v) => typeof v !== 'string')) {
    throw Object.assign(new Error('channel_order must be a list'), { status: 400, token: 'bad_json' })
  }
  if (mock) {
    const list = normalizeChannelOrder(ids)
    if (list.length > CHANNEL_ORDER_MAX) throw Object.assign(new Error('too many ids'), { status: 400, token: 'bad_json' })
    storageSetJson(MOCK_CHANNEL_ORDER_KEY, list.length ? list : null)
    return { channel_order: list.length ? list : null }
  }
  return live('/v1/me/channel-order', {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ channel_order: ids }),
  })
}

/**
 * DELETE /v1/members/{human_id} (025 FR-007). Humans only; the hub
 * answers 404 for anything else. Mock has no memberships.
 */
async function removeMember(ctx, humanId) {
  const { live, mock } = ctx
  const id = String(humanId || '')
  if (!/^HUM-\d+$/.test(id)) {
    const err = new Error('not a member')
    err.status = 404
    err.token = 'not_found'
    throw err
  }
  if (mock) return null
  return live(`/v1/members/${encodeURIComponent(id)}`, { method: 'DELETE' })
}

/**
 * SPL-4452: the hub answers 403 to a reader without the route's permission
 * (specs/046 section 3). The mock still answers, as for its admin, but when
 * an e2e plays a role (spool.mock.me) without `perm` it records the read the
 * hub would refuse in `globalThis.SPOOL_MOCK_403`, one 'GET <path>' each, so
 * an e2e can count them.
 */
function mockRecord403(perm, path) {
  const me = mockMeGet()
  if (!me || me.permissions.includes(perm)) return
  const g = /** @type {{ SPOOL_MOCK_403?: string[] }} */ (globalThis)
  g.SPOOL_MOCK_403 = [...(g.SPOOL_MOCK_403 || []), 'GET ' + path]
}

/**
 * GET /v1/members: the tenant's members, pending invites and
 * the roles the caller may grant. members.invite (admin) only.
 */
async function listTenantUsers(ctx) {
  const { live, mock, dir } = ctx
  if (mock) {
    mockRecord403('members.invite', '/v1/members')
    return (await dir()).list()
  }
  return live('/v1/members')
}

/**
 * POST /v1/members/invites: store the invite, and mail it unless noMail
 * (CLE-77780: no mail without an explicit click). `locale` rides as
 * X-Locale for the mail.
 */
async function inviteTenantUser(ctx, { email, role, locale, noMail } = {}) {
  const { live, mock, dir } = ctx
  const body = { email: String(email || '').trim(), ...(role ? { role: String(role) } : {}), ...(noMail ? { no_mail: true } : {}) }
  if (mock) return (await dir()).invite(body.email, body.role, { noMail: Boolean(noMail) })
  return live('/v1/members/invites', {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(locale ? { 'x-locale': String(locale) } : {}) },
    body: JSON.stringify(body),
  })
}

/** PUT /v1/members/{id}/roles: the whole set; `fromRoles` makes a stale page answer 409 role_changed. */
async function setTenantUserRoles(ctx, humanId, roles, primary, fromRoles) {
  const { live, mock, dir } = ctx
  const id = String(humanId || '')
  if (mock) return (await dir()).setRoles(id, roles, primary, fromRoles)
  return live(`/v1/members/${encodeURIComponent(id)}/roles`, {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ roles, primary, from_roles: fromRoles }),
  })
}

/** DELETE /v1/members/{id}: remove a member from the tenant. */
async function removeTenantUser(ctx, humanId) {
  const { live, mock, dir } = ctx
  const id = String(humanId || '')
  if (mock) return (await dir()).remove(id)
  return live(`/v1/members/${encodeURIComponent(id)}`, { method: 'DELETE' })
}

/**
 * POST /v1/members/{id}/password-reset (t1 ea0af569): mail the member the
 * one-time reset link; signOut (default on) also kills the old password and
 * every session. The admin never sees the password. `locale` rides as
 * X-Locale, the mail's last fallback language.
 */
async function resetTenantUserPassword(ctx, humanId, { signOut = true, locale } = {}) {
  const { live, mock, dir } = ctx
  const id = String(humanId || '')
  if (mock) return (await dir()).resetPassword(id, Boolean(signOut))
  return live(`/v1/members/${encodeURIComponent(id)}/password-reset`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(locale ? { 'x-locale': String(locale) } : {}) },
    body: JSON.stringify({ sign_out: Boolean(signOut) }),
  })
}

/**
 * GET /v1/audit/clones (specs/054 §7, CLE-77797): the tenant's act-as
 * trail, newest first. CLE-77799 reads it for the People-card Activity log
 * and filters it to one person (target_hum) client-side. audit.read only;
 * a 403 is left to the caller. The mock answers a small fixed trail.
 */
async function auditClones(ctx) {
  const { live, mock } = ctx
  if (mock) {
    const data = await import('./mock-data.mjs')
    return data.MOCK_CLONES.map((c) => ({ ...c }))
  }
  return live('/v1/audit/clones')
}

/**
 * GET /v1/members/{id}/activity (CLE-77799): one member's audit trail —
 * membership events (role change, removal) and auth events (sign-in with
 * method, sign-out, session expiry), newest first. Readable by the tenant's
 * admins/owners (audit.read) or by the member themself; the hub is the
 * authority. The act-as trail rides GET /v1/audit/clones and is merged by
 * the caller. The mock records no server events, so it answers [].
 */
async function memberActivity(ctx, humanId) {
  const { live, mock } = ctx
  if (mock) return []
  return live(`/v1/members/${encodeURIComponent(String(humanId || ''))}/activity`)
}

/** DELETE /v1/members/invites?email=: revoke a pending invite. */
async function revokeTenantInvite(ctx, email) {
  const { live, mock, dir } = ctx
  const e = String(email || '').trim()
  if (mock) return (await dir()).revoke(e)
  return live(`/v1/members/invites?email=${encodeURIComponent(e)}`, { method: 'DELETE' })
}

/**
 * PATCH /v1/members/{id} (specs/046): { display_name?, locale?, disabled?, access_until? }.
 * disabled suspends the member in THIS tenant only; access_until (RFC 3339,
 * null = no end) ends their access here on a date (spec 072 A27).
 */
async function patchTenantUser(ctx, humanId, patch = {}) {
  const { live, mock, dir } = ctx
  const id = String(humanId || '')
  if (mock) return (await dir()).patch(id, patch)
  return live(`/v1/members/${encodeURIComponent(id)}`, {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(patch),
  })
}

/** GET /v1/tenant/settings (specs/046, tenant.settings): name, default locale, responders. */
async function getTenantSettings(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) {
    mockRecord403('tenant.settings', '/v1/tenant/settings')
    return (await tenantMock()).settings()
  }
  return live('/v1/tenant/settings')
}

/** PATCH /v1/tenant/settings { display_name?, default_locale?, responders? } → the new settings. */
async function patchTenantSettings(ctx, patch = {}) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).patch(patch)
  return live('/v1/tenant/settings', {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(patch),
  })
}

/** GET /v1/agent-split (spec 115 HUB-1, tenant.settings): the vendor split per task kind. */
async function getAgentSplit(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) {
    mockRecord403('tenant.settings', '/v1/agent-split')
    return (await tenantMock()).splitKinds()
  }
  return live('/v1/agent-split')
}

/** GET /v1/tenant/agent-model-readings (spec 184 row W1, tenant.settings): each box's latest live model list per vendor. */
async function getAgentModelReadings(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) {
    mockRecord403('tenant.settings', '/v1/tenant/agent-model-readings')
    return (await tenantMock()).modelReadings()
  }
  return live('/v1/tenant/agent-model-readings')
}

/**
 * PATCH /v1/agent-split { kinds: { <kind>: { weights, backup } | null },
 * review_policy?: { same_vendor_fallback, exception_hours } | null } → every
 * kind and the review policy again (spec 115 section 13: undefined leaves
 * the policy out, null resets it).
 */
async function patchAgentSplit(ctx, kinds = {}, reviewPolicy = undefined) {
  const { live, mock, tenantMock } = ctx
  const body = reviewPolicy === undefined ? { kinds } : { kinds, review_policy: reviewPolicy }
  if (mock) return (await tenantMock()).patchSplitKinds(body)
  return live('/v1/agent-split', {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

let takeoverMock = null
const takeoverLadderMock = async () => (takeoverMock ||= (await import('./takeover-ladder.mjs')).createMockTakeover())

/** GET /v1/takeover-ladder (SPL-2115, any member): the vendor order and max failures per task kind. */
async function getTakeoverLadder(ctx) {
  const { live, mock } = ctx
  if (mock) return (await takeoverLadderMock()).get()
  return live('/v1/takeover-ladder')
}

/** PUT /v1/takeover-ladder { kinds: { <kind>: { order, max_failures } | null } } (tenant.settings) → every kind again. */
async function putTakeoverLadder(ctx, kinds = {}) {
  const { live, mock } = ctx
  if (mock) return (await takeoverLadderMock()).put(kinds)
  return live('/v1/takeover-ladder', {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ kinds }),
  })
}

let senderMock = null
const senderAllowMock = async () => (senderMock ||= (await import('./sender-allow-mock.mjs')).createMockSenderAllow())

/** GET /v1/tenant/agent-senders (SPL-1018, tenant.settings): every agent's sender allow-list. */
async function listAgentSenders(ctx) {
  const { live, mock } = ctx
  if (mock) return (await senderAllowMock()).list()
  return live('/v1/tenant/agent-senders')
}

/** PUT /v1/tenant/agent-senders/{agent} { members } ([] = nobody) -> the list. */
async function putAgentSenders(ctx, agent, members = []) {
  const { live, mock } = ctx
  if (mock) return (await senderAllowMock()).put(agent, members)
  return live(`/v1/tenant/agent-senders/${encodeURIComponent(agent)}`, {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ members }),
  })
}

/** DELETE /v1/tenant/agent-senders/{agent}: no list, every member may message it again. */
async function dropAgentSenders(ctx, agent) {
  const { live, mock } = ctx
  if (mock) return (await senderAllowMock()).drop(agent)
  return live(`/v1/tenant/agent-senders/${encodeURIComponent(agent)}`, { method: 'DELETE' })
}

let joinMock = null
const joinTokensMock = async () => (joinMock ||= (await import('./join-tokens-mock.mjs')).createMockJoinTokens())

/**
 * POST /v1/tenant/agents/join-tokens (spec 073 4.3, agents.join): mint one
 * join token; body { label?, box_id?, for_human? }. The answer carries the
 * token once: { id, token, expires_at, box_id, for_human, join_line }.
 */
async function mintJoinToken(ctx, body = {}) {
  const { live, mock } = ctx
  if (mock) return (await joinTokensMock()).mint(body)
  return live('/v1/tenant/agents/join-tokens', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

/** GET /v1/tenant/agents/join-tokens: the unexpired tokens, never a token value. */
async function listJoinTokens(ctx) {
  const { live, mock } = ctx
  if (mock) return (await joinTokensMock()).list()
  return live('/v1/tenant/agents/join-tokens')
}

/** DELETE /v1/tenant/agents/join-tokens/{id}: revoke an unused token (id = 8 hex). */
async function revokeJoinToken(ctx, id) {
  const { live, mock } = ctx
  const t = String(id || '')
  if (mock) return (await joinTokensMock()).revoke(t)
  return live(`/v1/tenant/agents/join-tokens/${encodeURIComponent(t)}`, { method: 'DELETE' })
}

/** DELETE /v1/tenant/agents/pins/{box_id}: revoke one seated box (pins_history wui-revoke). */
async function revokeSeat(ctx, boxId) {
  const { live, mock } = ctx
  const b = String(boxId || '')
  if (mock) return (await joinTokensMock()).revokeSeat(b)
  return live(`/v1/tenant/agents/pins/${encodeURIComponent(b)}`, { method: 'DELETE' })
}

/**
 * SPL-7851 "Connect my computer": POST /v1/me/box-install { label? } mints the
 * member's own one-use join token, bound to a box id of hers; the answer
 * carries the token once: { id, token, box_id, expires_at, hub }.
 */
async function mintMyBox(ctx, body = {}) {
  const { live, mock } = ctx
  if (mock) {
    const r = (await joinTokensMock()).mint({ label: 'my computer', box_id: `hum-1-${body.label || 'pc'}-0001` })
    return { id: r.id, token: r.token, box_id: r.box_id, expires_at: r.expires_at, hub: 'http://localhost:8080' }
  }
  return live('/v1/me/box-install', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

/** GET /v1/me/box-install: { enabled, tokens } of the member's own computers, never a token. */
async function listMyBox(ctx) {
  const { live, mock } = ctx
  if (mock) return (await joinTokensMock()).list()
  return live('/v1/me/box-install')
}

/** DELETE /v1/me/box-install/{box_id}: disconnect one of the member's own computers. */
async function revokeMyBox(ctx, boxId) {
  const { live, mock } = ctx
  const b = String(boxId || '')
  if (mock) return (await joinTokensMock()).revokeSeat(b)
  return live(`/v1/me/box-install/${encodeURIComponent(b)}`, { method: 'DELETE' })
}

let boxLockMock = null
const boxLockMockOf = async () => (boxLockMock ||= (await import('./box-lock.mjs')).createMockBoxLock())

/** GET /v1/boxes/{box}/lock (spec 025 box owner lock, B2): the lock, its audit and a nonce, to an owner; null (204) for an open box or anyone else (SPL-4516); 404 only for a box never pinned. */
async function getBoxLock(ctx, box) {
  const { live, mock, state } = ctx
  if (mock) return (await boxLockMockOf()).get(String(box || ''), state.me.id)
  return live(`/v1/boxes/${encodeURIComponent(String(box || ''))}/lock`)
}

/** POST /v1/boxes/{box}/lock { signed_body, signature, box_signature }: `spool lock create`'s output, confirmed by an owner. */
async function createBoxLock(ctx, box, req) {
  const { live, mock, state } = ctx
  if (mock) return (await boxLockMockOf()).create(String(box || ''), req, state.me.id)
  return live(`/v1/boxes/${encodeURIComponent(String(box || ''))}/lock`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(req),
  })
}

let embedMock = null
const embedsMock = async () => (embedMock ||= (await import('./embed-admin-mock.mjs')).createMockEmbeds())

/** GET /v1/tenant/embeds (spec 121 T203, the workspace owner): { embeds: [...] }, never a private key. */
async function listEmbeds(ctx) {
  const { live, mock } = ctx
  if (mock) return (await embedsMock()).list()
  return live('/v1/tenant/embeds')
}

/** POST /v1/tenant/embeds { embed_id, allowed_origins }: a new embed, disabled and keyless. */
async function createEmbed(ctx, body = {}) {
  const { live, mock } = ctx
  if (mock) return (await embedsMock()).create(body)
  return live('/v1/tenant/embeds', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

/** PATCH /v1/tenant/embeds/{embed_id} { allowed_origins?, enabled? } -> the embed. */
async function patchEmbed(ctx, embedId, patch = {}) {
  const { live, mock } = ctx
  const id = String(embedId || '')
  if (mock) return (await embedsMock()).patch(id, patch)
  return live(`/v1/tenant/embeds/${encodeURIComponent(id)}`, {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(patch),
  })
}

/** POST /v1/tenant/embeds/{embed_id}/key: a new ES256 key; the ONE answer carrying private_key. */
async function newEmbedKey(ctx, embedId) {
  const { live, mock } = ctx
  const id = String(embedId || '')
  if (mock) return (await embedsMock()).newKey(id)
  return live(`/v1/tenant/embeds/${encodeURIComponent(id)}/key`, { method: 'POST' })
}

/**
 * GET /v1/marketing/settings (spec 090 §15, tenant.settings): the workspace
 * admin's marketing switch, { tenant_id, enabled }. 404 outside the cnf
 * allow-list, 403 for a non-admin: the WUI then hides the toggle.
 */
async function getMarketingSwitch(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).marketing()
  return live('/v1/marketing/settings')
}

/** PATCH /v1/marketing/settings { enabled } → the new switch. */
async function patchMarketingSwitch(ctx, enabled) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).setMarketing(enabled)
  return live('/v1/marketing/settings', {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ enabled: Boolean(enabled) }),
  })
}

/**
 * GET /v1/marketing/posts (SPL-1698, SPL-5196): the live blog posts an admin
 * or business owner can still publish on the workspace's LinkedIn, { posts: [{ id, title,
 * summary, image }] }. 403 for anyone but an admin or business owner, 404 while
 * marketing is off or no LinkedIn account is connected: the WUI then hides the list.
 */
async function listMarketingPosts(ctx, channel) {
  const { live, mock, tenantMock } = ctx
  const ch = String(channel || '')
  if (mock) return (await tenantMock()).marketingPosts(ch)
  // spec 090 T035: ?channel=<id> = the posts not shared on that Meta channel
  return live(ch ? `/v1/marketing/posts?channel=${encodeURIComponent(ch)}` : '/v1/marketing/posts')
}

/**
 * POST /v1/marketing/posts/{id}/publish (SPL-40): an admin or business owner shares one post
 * on LinkedIn, { post, scheduled, published, retried, failed }; 403 for
 * anyone but an admin or business owner, 409 once it is published or recorded.
 */
async function publishMarketingPost(ctx, postId, channel) {
  const { live, mock, tenantMock } = ctx
  const id = String(postId || '')
  const ch = String(channel || '')
  if (mock) return (await tenantMock()).publishMarketingPost(id, ch)
  // T034: ?channel=<id> publishes on that Facebook Page or Instagram account
  const q = ch ? `?channel=${encodeURIComponent(ch)}` : ''
  return live(`/v1/marketing/posts/${encodeURIComponent(id)}/publish${q}`, { method: 'POST' })
}

/**
 * spec 090 section 22 (SPL-5240): the workspace's own posts. GET
 * /v1/marketing/drafts → { drafts: [{ id, author_id, body, image_url,
 * published_at, mine, posts: [{ channel_id, status }] }], channels:
 * [{ channel_id, platform, name }] }. tenant.settings only (403), 404 while
 * marketing is off.
 */
async function listMarketingDrafts(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).marketingDrafts()
  return live('/v1/marketing/drafts')
}

/** POST /v1/marketing/drafts { body, image_url } → 201 the draft. */
async function createMarketingDraft(ctx, body, imageUrl) {
  const { live, mock, tenantMock } = ctx
  const b = { body: String(body ?? ''), image_url: String(imageUrl ?? '') }
  if (mock) return (await tenantMock()).createMarketingDraft(b)
  return live('/v1/marketing/drafts', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(b) })
}

/** PATCH /v1/marketing/drafts/{id} { body, image_url } → the draft; 409 once published, 403 not the author's. */
async function updateMarketingDraft(ctx, id, body, imageUrl) {
  const { live, mock, tenantMock } = ctx
  const did = String(id || '')
  const b = { body: String(body ?? ''), image_url: String(imageUrl ?? '') }
  if (mock) return (await tenantMock()).updateMarketingDraft(did, b)
  return live(`/v1/marketing/drafts/${encodeURIComponent(did)}`, { method: 'PATCH', headers: { 'content-type': 'application/json' }, body: JSON.stringify(b) })
}

/** DELETE /v1/marketing/drafts/{id} → 204; 409 once published, 403 not the author's. */
async function deleteMarketingDraft(ctx, id) {
  const { live, mock, tenantMock } = ctx
  const did = String(id || '')
  if (mock) return (await tenantMock()).deleteMarketingDraft(did)
  return live(`/v1/marketing/drafts/${encodeURIComponent(did)}`, { method: 'DELETE' })
}

/**
 * POST /v1/marketing/drafts/{id}/publish { channels } → { draft, results:
 * [{ channel_id, platform, outcome, error }] }: the author publishes, no approval step.
 */
async function publishMarketingDraft(ctx, id, channels) {
  const { live, mock, tenantMock } = ctx
  const did = String(id || '')
  const chs = (Array.isArray(channels) ? channels : []).map(String)
  if (mock) return (await tenantMock()).publishMarketingDraft(did, chs)
  return live(`/v1/marketing/drafts/${encodeURIComponent(did)}/publish`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ channels: chs }),
  })
}

/**
 * GET /v1/marketing/posts/{id}/share-links (spec 090 T037): the live blog
 * post's one-click links, { post_id, url, facebook, viber, whatsapp,
 * instagram: { caption, images, open } }; any member, marketing on.
 */
async function getMarketingShareLinks(ctx, postId) {
  const { live, mock, tenantMock } = ctx
  const id = String(postId || '')
  if (mock) return (await tenantMock()).marketingShareLinks(id)
  return live(`/v1/marketing/posts/${encodeURIComponent(id)}/share-links`)
}

/**
 * POST /v1/marketing/posts/{id}/manual-publish?channel=<id> (spec 090 T036):
 * the member posted the blog post by hand on that connected channel,
 * { post, channel, status: 'published', platform_post_id: 'manual',
 * published_at }; 403 for a member who may not, 409 once it is published.
 */
async function manualPublishMarketingPost(ctx, postId, channel) {
  const { live, mock, tenantMock } = ctx
  const id = String(postId || '')
  const ch = String(channel || '')
  if (mock) return (await tenantMock()).manualPublishMarketingPost(id, ch)
  return live(`/v1/marketing/posts/${encodeURIComponent(id)}/manual-publish?channel=${encodeURIComponent(ch)}`, { method: 'POST' })
}

/**
 * GET /v1/marketing/facebook/pages (spec 090 T033): the workspace's connected
 * Facebook Pages, each with its Instagram account, { pages: [{ channel_id,
 * page_id, name, status, instagram: { channel_id, username, status } | null }] }.
 * 503 not_configured while the Meta app is not wired on the hub.
 */
async function listMetaPages(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).metaPages()
  return live('/v1/marketing/facebook/pages')
}

/** GET /v1/marketing/channels: every connected account, with its metadata (a Page's tasks). */
async function listMarketingChannels(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).marketingChannels()
  return live('/v1/marketing/channels')
}

/** POST /v1/marketing/facebook/connect → { authorize_url }: Meta's consent page to open. */
async function connectFacebook(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).connectFacebook()
  return live('/v1/marketing/facebook/connect', { method: 'POST' })
}

/**
 * GET /v1/marketing/x/accounts (spec 090 X row, SPL-5194): the workspace's
 * connected X accounts, { accounts: [{ channel_id, user_id, username, name,
 * status, delegated_by }] }. 503 not_configured while the X app is not wired.
 */
async function listXAccounts(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).xAccounts()
  return live('/v1/marketing/x/accounts')
}

/** POST /v1/marketing/x/connect → { authorize_url }: X's consent page to open (PKCE). */
async function connectX(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).connectX()
  return live('/v1/marketing/x/connect', { method: 'POST' })
}

/**
 * GET /v1/marketing/linkedin-org/pages (spec 090 T041, SPL-5258): the
 * workspace's connected LinkedIn company pages, { pages: [{ channel_id,
 * organization_id, organization_urn, name, vanity_name, role, status,
 * delegated_by, expires_at }] }, never a token. 503 not_configured while the
 * Company Page app is not wired.
 */
async function listLinkedInPages(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).linkedInPages()
  return live('/v1/marketing/linkedin-org/pages')
}

/** POST /v1/marketing/linkedin-org/connect → { authorize_url }: LinkedIn's consent page of the Company Page app. */
async function connectLinkedInPage(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).connectLinkedInPage()
  return live('/v1/marketing/linkedin-org/connect', { method: 'POST' })
}

/**
 * DELETE /v1/marketing/channels/{channel_id} → 204 (lane SPL-4496): the
 * channel and its sealed token go; a Page takes its Instagram account along.
 * Not on the hub yet: metaDisconnectLive() keeps the button off a live client.
 */
async function disconnectMarketingChannel(ctx, channelId) {
  const { live, mock, tenantMock } = ctx
  const id = String(channelId || '')
  if (mock) return (await tenantMock()).disconnectMarketingChannel(id)
  return live(`/v1/marketing/channels/${encodeURIComponent(id)}`, { method: 'DELETE' })
}

/** GET /v1/tenant/channels: every channel of the tenant (private ones too), admin view. */
async function listTenantChannels(ctx) {
  const { live, mock, tenantMock } = ctx
  if (mock) {
    mockRecord403('tenant.settings', '/v1/tenant/channels')
    return (await tenantMock()).channels()
  }
  return live('/v1/tenant/channels')
}

/** PATCH /v1/tenant/channels/{ch} { no_fallback }. */
async function setTenantChannelNoFallback(ctx, channel, off) {
  const { live, mock, tenantMock } = ctx
  const ch = String(channel || '')
  if (mock) return (await tenantMock()).setNoFallback(ch, off)
  return live(`/v1/tenant/channels/${encodeURIComponent(ch)}`, {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ no_fallback: Boolean(off) }),
  })
}

/** DELETE /v1/tenant/channels/{ch}: archive a channel without being its creator. */
async function archiveTenantChannel(ctx, channel) {
  const { live, mock, tenantMock } = ctx
  const ch = String(channel || '')
  if (mock) return (await tenantMock()).archive(ch)
  return live(`/v1/tenant/channels/${encodeURIComponent(ch)}`, { method: 'DELETE' })
}

/**
 * GET /v1/admin/perf/summary (spec 066 section 6 (b), tenant.settings): this
 * workspace's timings per (metric, device, view). The mock build answers
 * perf-summary.mjs's canned summary.
 */
async function getPerfSummary(ctx, opts = {}) {
  const { live, mock } = ctx
  const ps = await import('./perf-summary.mjs')
  if (mock) {
    mockRecord403('tenant.settings', '/v1/admin/perf/summary')
    return ps.mockPerfSummary(opts)
  }
  return live(`/v1/admin/perf/summary?${ps.perfSummaryQuery(opts)}`)
}

/**
 * HUM-10 (t1 f77c9f87): GET /v1/tenant/box-stats?box=&since= - a box's load
 * and memory history, raw rows plus per-hour avg / peak (rdb 0117, audit.read).
 * A hub without the route answers 404; the Boxes pane reads that as "no
 * history yet". Mock: box-desk's one fixture sample and its hour (mock-data),
 * and its snapshot (spec 071 row T16a; spool.mock.box-snapshot redacts it).
 */
async function boxStats(ctx, { box = '', since = '' } = {}) {
  const { live, mock } = ctx
  if (mock) {
    const { MOCK_BOX_STATS, MOCK_BOX_STAT_HOURS, MOCK_BOX_SNAPSHOT_KEY, mockBoxSnapshots } = await import('./mock-data.mjs')
    const mine = (r) => !box || r.box === box
    const knob = storageGetJson(MOCK_BOX_SNAPSHOT_KEY, null) || {}
    const snapshots = Object.fromEntries(Object.entries(mockBoxSnapshots({ redacted: knob.redacted === true, noDirs: knob.no_dirs === true })).filter(([id]) => !box || id === box))
    return { box, since: '', rows: MOCK_BOX_STATS.filter(mine), hours: MOCK_BOX_STAT_HOURS.filter(mine), snapshots }
  }
  const q = new URLSearchParams()
  if (box) q.set('box', String(box))
  if (since) q.set('since', String(since))
  return live(`/v1/tenant/box-stats?${q.toString()}`)
}

/**
 * Spec 071 7.3 + 7.6.4 (SPL-6239 row T15): POST /v1/tenant/box-stats/refresh,
 * body {} for every box the page lists or {"box": "<id>"}. The hub asks each
 * box for a fresh sample and answers {asked_at, wait_ms, boxes: [{box, state,
 * row, snapshot}]} within its wait cap (45 s, 8.3.4); tenant.settings only
 * (403), 429 with Retry-After past the hour's limit. Mock: mockBoxRefresh,
 * after the opt-in `delay_ms` (spool.mock.box-refresh).
 */
async function refreshBoxStats(ctx, { box = '' } = {}) {
  const { live, mock } = ctx
  if (mock) {
    const me = mockMeGet()
    if (me && !me.permissions.includes('tenant.settings')) {
      throw Object.assign(new Error('only the workspace owner or an admin refreshes box stats'), { status: 403, token: 'forbidden' })
    }
    const { MOCK_BOX_REFRESH_KEY, MOCK_BOX_SNAPSHOT_KEY, mockBoxRefresh } = await import('./mock-data.mjs')
    const knob = storageGetJson(MOCK_BOX_REFRESH_KEY, null) || {}
    const snapKnob = storageGetJson(MOCK_BOX_SNAPSHOT_KEY, null) || {}
    const delay = Number(knob.delay_ms) || 0
    if (delay > 0) await new Promise((resolve) => setTimeout(resolve, delay))
    return mockBoxRefresh({ box: String(box || ''), stale: Array.isArray(knob.stale) ? knob.stale.map(String) : [], redacted: snapKnob.redacted === true })
  }
  return live('/v1/tenant/box-stats/refresh', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(box ? { box: String(box) } : {}),
  })
}

/**
 * message-edit-v1 §1 — PATCH /v1/messages/{msg_id}, body { body }.
 *
 * The prefix is `/v1/`, NOT `/api/v1/`: the latter is the auth handler's
 * mount, the view / channels surface is `/v1/`. `content-type` is the
 * only header, and it is one the channels POST already sends, so this
 * adds no new CORS preflight — a new request header has broken sign-in
 * in this repo before.
 *
 * The tenant is the member session's (spec 026) and is never in the body.
 * Refusals arrive as { error, detail } and `live()` already lifts `error`
 * onto err.token, which is what utils/msg-edit.mjs switches on.
 */
async function editMessage(ctx, msgId, body) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  const text = String(body == null ? '' : body)
  if (!id) throw Object.assign(new Error('msg_id required'), { status: 400, token: 'bad_json' })
  if (mock) {
    /* The lde mock is a real edit against the in-memory store, including
       the two refusals the hub makes, so the browser e2e exercises the
       whole path (open, type, commit, marker, rollback) without a hub. */
    const row = state.messages.find((m) => m.msg_id === id)
    if (!row) throw Object.assign(new Error('no such message'), { status: 404, token: 'not_found' })
    if (!text.trim()) throw Object.assign(new Error('body must not be empty'), { status: 400, token: 'empty_body' })
    if (row.from !== state.me.id) throw Object.assign(new Error('only the author may edit this message'), { status: 403, token: 'not_author' })
    if (row.from_box !== state.me.box) throw Object.assign(new Error('box-signed envelope'), { status: 409, token: 'not_editable' })
    row.body = text
    /* §FR-ED-009: an edit does NOT move the message — ts, received_at and
       cursor are deliberately left exactly as they were. */
    row.edited_at = new Date().toISOString().replace(/\.\d+Z$/, 'Z')
    row.edited_by = state.me.id
    row.revision = (Number(row.revision) || 1) + 1
    /* SPL-9232: the browser's other tabs get the edit, as the hub's frame */
    mockTell(ctx, { type: 'message_edited', row: { ...row } })
    return { ...row }
  }
  const data = await live(`/v1/messages/${encodeURIComponent(id)}`, {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ body: text }),
  })
  return normalizeViewMessage(data)
}

/**
 * DELETE /v1/messages/{msg_id}. 204 on success. The same refusals as an
 * edit: not_author, not_editable, not_found. The mock removes the row
 * from its store so a later read does not bring it back.
 */
async function deleteMessage(ctx, msgId) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  if (!id) throw Object.assign(new Error('msg_id required'), { status: 400, token: 'bad_json' })
  if (mock) {
    const at = state.messages.findIndex((m) => m.msg_id === id)
    if (at < 0) throw Object.assign(new Error('no such message'), { status: 404, token: 'not_found' })
    const row = state.messages[at]
    if (row.from !== state.me.id) throw Object.assign(new Error('only the author may delete this message'), { status: 403, token: 'not_author' })
    if (row.from_box !== state.me.box) throw Object.assign(new Error('box-signed envelope'), { status: 409, token: 'not_editable' })
    state.messages.splice(at, 1)
    mockTell(ctx, { type: 'message_deleted', msg_id: id, task_id: row.task_id })
    return null
  }
  await live(`/v1/messages/${encodeURIComponent(id)}`, { method: 'DELETE' })
  return null
}

/**
 * POST /v1/messages/{msg_id}/merge {into}. {msg_id} is the
 * source, the row that goes away; `into` keeps both bodies, older first.
 * ONE request: the hub edits `into` and deletes the source in one
 * transaction, so a merge can no longer leave the source behind (the old
 * PATCH-then-DELETE lost its DELETE on prd). Resolves with the kept row
 * (plus merged_from); rejects with the hub token on err.token
 * (not_same_thread, not_same_author, not_allowed, not_editable, is_card,
 * has_replies, not_found, too_large). The mock applies the same rules
 * against its store.
 */
async function mergeMessage(ctx, msgId, intoId) {
  const { live, mock, state } = ctx
  const src = String(msgId || '')
  const into = String(intoId || '')
  if (!src || !into || src === into) throw Object.assign(new Error('two message ids required'), { status: 400, token: 'bad_json' })
  /* the mock's rules load on use: they are not first-paint code (specs/027) */
  if (mock) return (await import('./mock-merge.mjs')).mockMerge(state, src, into)
  const data = await live(`/v1/messages/${encodeURIComponent(src)}/merge`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ into }),
  })
  const row = normalizeViewMessage(data)
  row.merged_from = src
  return row
}

/**
 * SPL-1560: DELETE /v1/attachments/{file_id} - the X on an attachment takes
 * the file off every message the caller may change that carries it (the
 * uploader, the tenant owner or an admin), and the hub deletes the blob once
 * nothing carries it. Resolves { file_id, removed: msg_id[], messages: rows,
 * kept, blob_deleted }; rejects with the hub token on err.token (not_found,
 * not_author, not_editable). The mock applies the author rule to its store.
 */
async function removeAttachment(ctx, fileId) {
  const { live, mock, state } = ctx
  const id = String(fileId || '')
  if (!id) throw Object.assign(new Error('file_id required'), { status: 400, token: 'bad_json' })
  if (mock) {
    const carries = (m) => Array.isArray(m.files) && m.files.some((f) => f && (f.file_id === id || f.sha256 === id))
    const rows = state.messages.filter(carries)
    if (!rows.length) throw Object.assign(new Error('no such file'), { status: 404, token: 'not_found' })
    const mine = rows.filter((m) => m.from === state.me.id && m.from_box === state.me.box)
    if (!mine.length) throw Object.assign(new Error('only the uploader may remove this attachment'), { status: 403, token: 'not_author' })
    for (const m of mine) m.files = m.files.filter((f) => !(f && (f.file_id === id || f.sha256 === id)))
    return { file_id: id, removed: mine.map((m) => m.msg_id), messages: mine.map((m) => ({ ...m })), kept: rows.length - mine.length, blob_deleted: rows.length === mine.length }
  }
  const data = await live(`/v1/attachments/${encodeURIComponent(id)}`, { method: 'DELETE' })
  const messages = (Array.isArray(data?.messages) ? data.messages : []).map((m) => normalizeViewMessage(m))
  return { ...data, messages }
}

/**
 * SPL-983, specs/041 topic-archive-v1 §2: archive (PUT) or unarchive
 * (DELETE) a topic card. The hub lets the card's author, the tenant owner
 * or an admin (403 not_allowed otherwise); a reply is 409 not_a_card.
 * Returns { msg_id, task_id, archived, archived_at?, archived_by? }.
 */
async function archiveTopic(ctx, msgId, archived = true) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  if (!id) throw Object.assign(new Error('msg_id required'), { status: 400, token: 'bad_json' })
  if (mock) {
    state.archived = state.archived || []
    if (archived) {
      const at = state.messages.findIndex((m) => m.msg_id === id)
      if (at < 0) throw Object.assign(new Error('no such message'), { status: 404, token: 'not_found' })
      const row = { ...state.messages[at], archived_at: new Date().toISOString(), archived_by: state.me.id }
      state.messages.splice(at, 1)
      state.archived.unshift(row)
      return { msg_id: id, task_id: row.task_id, archived: true, archived_at: row.archived_at, archived_by: row.archived_by }
    }
    const at = state.archived.findIndex((m) => m.msg_id === id)
    if (at >= 0) {
      const [row] = state.archived.splice(at, 1)
      state.messages.push({ ...row, archived_at: undefined, archived_by: undefined })
    }
    return { msg_id: id, task_id: '', archived: false }
  }
  return live(`/v1/messages/${encodeURIComponent(id)}/archive`, { method: archived ? 'PUT' : 'DELETE' })
}

/** Owner (t1 56b8cc17): an archived topic leaves the unread counts; the Flow store re-reads them on this.
    t1 5108d85d: the shell closes a right pane open on it (useArchiveUndo closeArchivedPane). */
const TOPIC_ARCHIVED_EVENT = 'spool:topic-archived'

async function archiveTopicAndTell(ctx, msgId, archived = true) {
  const out = await archiveTopic(ctx, msgId, archived)
  if (typeof globalThis.dispatchEvent === 'function' && typeof CustomEvent === 'function') {
    globalThis.dispatchEvent(new CustomEvent(TOPIC_ARCHIVED_EVENT, { detail: { msgId, archived, taskId: String(out?.task_id || '') } }))
  }
  return out
}

/*
 * Spec 179 row B6 (SPL-6969): pause (PUT) or resume (DELETE)
 * /v1/topics/{task_id}/pause, the hub's row B2. The answer {task_id, paused,
 * paused_at, paused_by, pause_reason} is noted in the client's pause cache
 * (spool-client.mjs topicPauses), so every badge on the page follows. 403
 * not_allowed by the archive setting, 409 topic_archived / lobby_task.
 */
async function setTopicPaused(ctx, taskId, paused = true) {
  const id = String(taskId || '')
  if (!id) throw Object.assign(new Error('task_id required'), { status: 400, token: 'bad_json' })
  const out = ctx.mock
    ? (await ctx.answers()).mockSetTopicPaused(ctx.state, id, Boolean(paused))
    : await ctx.live(`/v1/topics/${encodeURIComponent(id)}/pause`, paused
      ? { method: 'PUT', headers: JSON_HEAD, body: '{}' }
      : { method: 'DELETE' })
  ctx.notePause(id, out)
  return out
}

/**
 * Spec 186 7.1.9 (SPL-7064; owner form 2aa904ee): Close (archive + free up
 * now) or Discard (decline the topic's open and queued spawn requests, then
 * Close): PUT /v1/topics/{taskId}/close | discard. Answers {task_id, act,
 * scope, requested_at, requested_by, declined, archived_at}. 403 not_allowed,
 * 409 topic_archived / lobby_task / issue_topic.
 */
async function closeTopic(ctx, taskId, act = 'close', msgId = '') {
  const id = String(taskId || '')
  const a = act === 'discard' ? 'discard' : 'close'
  if (!id) throw Object.assign(new Error('task_id required'), { status: 400, token: 'bad_json' })
  const out = ctx.mock
    ? (await ctx.answers()).mockCloseTopic(ctx.state, id, a)
    : await ctx.live(`/v1/topics/${encodeURIComponent(id)}/${a}`, { method: 'PUT' })
  /* the topic is archived: the counts and an open pane follow, as after Archive */
  if (msgId && typeof globalThis.dispatchEvent === 'function' && typeof CustomEvent === 'function') {
    globalThis.dispatchEvent(new CustomEvent(TOPIC_ARCHIVED_EVENT, { detail: { msgId, archived: true, taskId: id } }))
  }
  return out
}

/**
 * Spec 186 7.1.9 (SPL-7064): Free up resources (scope all) or Close lanes
 * (scope lanes) on a topic: PUT /v1/topics/{taskId}/free. Answers {task_id,
 * scope, requested_at, requested_by}. 403 not_allowed by the archive
 * setting, 409 topic_archived / lobby_task / topic_paused.
 */
async function setTopicFree(ctx, taskId, scope = 'all') {
  const id = String(taskId || '')
  const sc = scope === 'lanes' ? 'lanes' : 'all'
  if (!id) throw Object.assign(new Error('task_id required'), { status: 400, token: 'bad_json' })
  return ctx.mock
    ? (await ctx.answers()).mockSetTopicFree(ctx.state, id, sc)
    : await ctx.live(`/v1/topics/${encodeURIComponent(id)}/free`, { method: 'PUT', headers: JSON_HEAD, body: JSON.stringify({ scope: sc }) })
}

/*
 * Spec 182 row L3 (SPL-6034): a topic's Discussion loops, the routes of
 * section 7.1.2. The hub (row L2) re-checks the archive policy on every
 * write (403 not_allowed); a hub without the store answers 501
 * not_implemented. The mock answers from spool-client-mock.mjs.
 */
function loopsPath(taskId, loopId = '') {
  const id = String(taskId || '')
  if (!id) throw Object.assign(new Error('task_id required'), { status: 400, token: 'bad_json' })
  const base = `/v1/topics/${encodeURIComponent(id)}/loops`
  return loopId ? `${base}/${encodeURIComponent(String(loopId))}` : base
}

const JSON_HEAD = { 'content-type': 'application/json' }

/**
 * PUT /v1/topics/{task_id}/priority (spec 150 3.3): 404 off the read door, 403
 * not_allowed by the archive policy. Moved out of the initial JS (SPL-7333);
 * the answer is noted for every badge (spool-client.mjs topicPriorities).
 */
async function setTopicPriority(ctx, taskId, priority) {
  const id = String(taskId || '')
  if (!id) throw Object.assign(new Error('task_id required'), { status: 400, token: 'bad_json' })
  const out = ctx.mock
    ? (await ctx.answers()).mockSetTopicPriority(ctx.state, id, priority)
    : await ctx.live(`/v1/topics/${encodeURIComponent(id)}/priority`, { method: 'PUT', headers: JSON_HEAD, body: JSON.stringify({ priority }) })
  ctx.notePriority(id, out && out.priority)
  return out
}

/**
 * Spec 153 3.31 (SPL-8677): PUT /v1/operator/fleet-asks/{ask_id}/priority, a
 * queued request's own priority, for a Lanes row whose discussion is another
 * workspace's topic (prio_via ask): an admin of the operator workspace only,
 * else 403; 409 not_queued once placed. The mock keeps it among its
 * priorities as `ask:<id>` (spool-client-mock.mjs mockSetFleetAskPriority).
 */
async function setFleetAskPriority(ctx, askId, priority) {
  const id = String(askId || '')
  if (!id) throw Object.assign(new Error('ask_id required'), { status: 400, token: 'bad_json' })
  return ctx.mock
    ? (await ctx.answers()).mockSetFleetAskPriority(ctx.state, id, priority)
    : ctx.live(`/v1/operator/fleet-asks/${encodeURIComponent(id)}/priority`, { method: 'PUT', headers: JSON_HEAD, body: JSON.stringify({ priority }) })
}

/*
 * Spec 196 row T4 (SPL-6898): the workspace's topic tags (GET
 * /v1/view/topic-tags: the visible channel topics' counts, most used first)
 * and a tag's add / remove on one channel topic (POST / DELETE
 * /v1/topics/{task_id}/tags); the hub answers 403 not_allowed to anyone but
 * the author or an admin, 409 not_a_topic on a DM or the lobby.
 */
function tagsPath(taskId) {
  const id = String(taskId || '')
  if (!id) throw Object.assign(new Error('task_id required'), { status: 400, token: 'bad_json' })
  return `/v1/topics/${encodeURIComponent(id)}/tags`
}

/** The tags of the documents mock (-doctree-mock.ts): it keeps every write under this key and starts with no tag. A util imports no component. */
function mockDocTags() {
  try {
    return (JSON.parse(globalThis.sessionStorage?.getItem('spool.mock.doctree') || 'null')?.docs || []).flatMap((d) => d.tags || [])
  } catch {
    return [] // storage blocked or not JSON: the documents mock starts afresh then, with no tag
  }
}

/** The mock tenant's tags past its channel topics, as ?kinds=all counts them: one slug per tagged issue and Qto document. */
async function mockOtherKindTags(ctx) {
  const { mockTagsOf } = await ctx.answers()
  const { createMockIssues } = await import('./issues.mjs')
  const issues = (await ctx.issuesMock((me) => createMockIssues({ me })).list('')).issues || []
  return [...issues.flatMap((i) => mockTagsOf(ctx.state, i.task_id)), ...mockDocTags()]
}

/** [{ slug, count, topics: [{ task_id, count }] }], the channel topics (SPL-8193; topics [] from an older hub); `all` = [{ slug, count }] over every kind the reader may read (spec 209 section 5, ?kinds=all) */
async function listTopicTags(ctx, { all = false } = {}) {
  const data = ctx.mock
    ? (await ctx.answers()).mockListTopicTags(ctx.state, all ? await mockOtherKindTags(ctx) : [])
    : await ctx.live('/v1/view/topic-tags' + (all ? '?kinds=all' : ''))
  const rows = (data && Array.isArray(data.tags) && data.tags) || []
  return rows.map((t) => ({ slug: String(t.slug || ''), count: Number(t.count) || 0, ...(all ? {} : { topics: tagTopicsOf(t.topics) }) })).filter((t) => t.slug)
}
function tagTopicsOf(list) {
  return (Array.isArray(list) ? list : []).map((tp) => ({ task_id: String(tp?.task_id || ''), count: Number(tp?.count) || 0 })).filter((tp) => tp.task_id)
}

/** POST { tag }: { task_id, tags, added, set_by, set_at } */
async function addTopicTag(ctx, taskId, tag) {
  const path = tagsPath(taskId)
  if (ctx.mock) return (await ctx.answers()).mockAddTopicTag(ctx.state, String(taskId), tag)
  return ctx.live(path, { method: 'POST', headers: JSON_HEAD, body: JSON.stringify({ tag: String(tag ?? '') }) })
}

/** DELETE: { task_id, tags, removed, set_by, set_at } */
async function removeTopicTag(ctx, taskId, slug) {
  const path = `${tagsPath(taskId)}/${encodeURIComponent(String(slug ?? ''))}`
  if (ctx.mock) return (await ctx.answers()).mockRemoveTopicTag(ctx.state, String(taskId), slug)
  return ctx.live(path, { method: 'DELETE' })
}

/**
 * Spec 212 M3: GET /v1/view/messages?tag=a,b, the readable messages carrying
 * ANY of the tags (OR, D3) from every topic, oldest first; `after` = the
 * answer's `next`. Each row has its topic_title and channel.
 */
async function listTaggedMessages(ctx, tags, { after, limit } = {}) {
  const q = new URLSearchParams({ tag: (tags || []).map(String).join(',') })
  if (after) q.set('after', String(after))
  if (limit) q.set('limit', String(limit))
  const data = ctx.mock ? (await ctx.answers()).mockListTaggedMessages(ctx.state, tags) : await ctx.live(`/v1/view/messages?${q}`)
  const rows = (data && Array.isArray(data.messages) && data.messages) || []
  return { messages: rows.map((m) => copyTopicFields(m, normalizeViewMessage(m, ''))), next: (data && data.next) || null }
}

/**
 * Spec 212 M3: the cross-topic read's topic title and channel id beside the
 * envelope (and its task when the envelope has none). Here, not in
 * view-api-core.mjs, so the first screen's entry chunk does not carry it.
 */
function copyTopicFields(e, out) {
  if (typeof e.topic_title !== 'string') return out
  out.topic_title = e.topic_title
  if (typeof e.channel === 'string' && !out.channel) out.channel = e.channel
  if (typeof e.task_id === 'string' && e.task_id && !out.task_id) out.task_id = e.task_id
  return out
}

/** GET: { task_id, may_edit, loops } */
async function listTopicLoops(ctx, taskId) {
  const path = loopsPath(taskId)
  if (ctx.mock) return (await ctx.answers()).mockTopicLoops(ctx.state, String(taskId))
  return ctx.live(path)
}

/** POST { prompt, triggers, interval_min? }: the new loop */
async function addTopicLoop(ctx, taskId, body) {
  const path = loopsPath(taskId)
  if (ctx.mock) return (await ctx.answers()).mockAddTopicLoop(ctx.state, String(taskId), body)
  return ctx.live(path, { method: 'POST', headers: JSON_HEAD, body: JSON.stringify(body) })
}

/** PUT any of { prompt, triggers, interval_min, state }: the loop after it */
async function editTopicLoop(ctx, taskId, loopId, patch) {
  const path = loopsPath(taskId, loopId)
  if (ctx.mock) return (await ctx.answers()).mockEditTopicLoop(ctx.state, String(taskId), String(loopId), patch)
  return ctx.live(path, { method: 'PUT', headers: JSON_HEAD, body: JSON.stringify(patch) })
}

/** DELETE: { loop_id, deleted } (idempotent) */
async function deleteTopicLoop(ctx, taskId, loopId) {
  const path = loopsPath(taskId, loopId)
  if (ctx.mock) return (await ctx.answers()).mockDeleteTopicLoop(ctx.state, String(taskId), String(loopId))
  return ctx.live(path, { method: 'DELETE' })
}

/** PUT .../loops/order { loop_ids }: the list in its new order (v0.11 change 8) */
async function orderTopicLoops(ctx, taskId, loopIds) {
  const path = `${loopsPath(taskId)}/order`
  if (ctx.mock) return (await ctx.answers()).mockOrderTopicLoops(ctx.state, String(taskId), loopIds)
  return ctx.live(path, { method: 'PUT', headers: JSON_HEAD, body: JSON.stringify({ loop_ids: loopIds }) })
}

/** GET .../loops/{loop_id}/runs (spec 182 v0.18, SPL-7654): recent silent runs, newest first. */
async function listTopicLoopRuns(ctx, taskId, loopId, limit) {
  const qs = limit ? `?limit=${encodeURIComponent(String(limit))}` : ''
  const path = `${loopsPath(taskId, loopId)}/runs${qs}`
  if (ctx.mock) return (await ctx.answers()).mockTopicLoopRuns(ctx.state, String(taskId), String(loopId), limit)
  return ctx.live(path)
}

/** MOCK ONLY: the other tabs' `topic_loops` frames; the live ones ride useLive().onTopic. Returns the off switch. */
async function onMockTopicLoops(ctx, fn) {
  if (!ctx.mock) return () => {}
  return (await ctx.answers()).mockOnTopicLoops(fn)
}

/** topic-archive-v1 §3: { replies, task_ids, can_delete, ... } for the confirm dialog. */
async function topicSize(ctx, msgId) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  if (mock) {
    /* test hook (mock only): a confirm dialog reads the reply count from
       the hub, and on prd that round-trip takes real time. e2e sets
       `spool-mock-topic-size-delay-ms` to replay that latency window so a
       test can prove the Delete button stays keyboard-usable while it
       loads (TopicDeleteDialog, owner topic b6a7db19). Off by default. */
    const delay = typeof localStorage !== 'undefined' ? Number(localStorage.getItem('spool-mock-topic-size-delay-ms') || 0) : 0
    if (delay > 0) await new Promise((r) => setTimeout(r, delay))
    const all = [...state.messages, ...(state.archived || [])]
    const row = all.find((m) => m.msg_id === id)
    const replies = row ? all.filter((m) => m.msg_id !== id && (m.task_id === row.task_id || m.task_id === id)).length : 0
    /* CLE-77819: with the opt-in policy, the mock answers can_archive the
       way the hub's resolveCard does for a plain developer. */
    const policy = mockArchivePolicy()
    const canArchive = !policy || policy === 'everyone' || (policy === 'starter' && Boolean(row) && row.from === state.me.id)
    /* the hub's answer carries the archive stamp (topic_archive.go archivedBody) */
    const stamp = row && row.archived_at ? { archived: true, archived_at: row.archived_at, archived_by: row.archived_by } : { archived: false }
    return { msg_id: id, task_id: row ? row.task_id : '', replies, task_ids: row ? [row.task_id] : [], can_delete: true, can_archive: canArchive, ...stamp }
  }
  return live(`/v1/view/messages/${encodeURIComponent(id)}/topic`)
}

/**
 * topic-archive-v1 §4: DELETE the card and every child, one transaction.
 * Returns { deleted, msg_ids, task_ids }.
 */
async function deleteTopic(ctx, msgId) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  if (!id) throw Object.assign(new Error('msg_id required'), { status: 400, token: 'bad_json' })
  if (mock) {
    const pool = [...state.messages, ...(state.archived || [])]
    const row = pool.find((m) => m.msg_id === id)
    if (!row) throw Object.assign(new Error('no such message'), { status: 404, token: 'not_found' })
    const gone = (m) => m.msg_id === id || m.task_id === row.task_id || m.task_id === id
    const ids = pool.filter(gone).map((m) => m.msg_id)
    state.messages = state.messages.filter((m) => !gone(m))
    state.archived = (state.archived || []).filter((m) => !gone(m))
    return { msg_id: id, task_id: row.task_id, deleted: ids.length, msg_ids: ids, task_ids: [row.task_id, id] }
  }
  return live(`/v1/messages/${encodeURIComponent(id)}/topic`, { method: 'DELETE' })
}

/**
 * SPL-1024 move-v1 §2: POST /v1/messages/{msg_id}/move {to_channel} moves
 * a topic's card and every row under it to another channel. The answer
 * carries `undo` ({ to_channel }). Refusals keep the hub token (409
 * lobby / same_place / not_in_channel / issue_topic / not_a_card, 404
 * unknown_channel, 403 not_allowed).
 */
async function moveTopic(ctx, msgId, toChannel) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  const to = String(toChannel || '').trim().replace(/^#/, '').toLowerCase()
  if (!id || !to) throw Object.assign(new Error('msg_id and channel required'), { status: 400, token: 'bad_json' })
  if (mock) return (await import('./move-mock.mjs')).mockMove(state, id, { to_channel: to })
  return live(`/v1/messages/${encodeURIComponent(id)}/move`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ to_channel: to }),
  })
}

/**
 * move-v1 §3: {to_task} moves a reply (and its own thread) into another
 * topic. The answer carries `undo` ({ to_task: <home task> }).
 */
async function moveMessage(ctx, msgId, toTask) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  const to = String(toTask || '')
  if (!id || !to) throw Object.assign(new Error('msg_id and task required'), { status: 400, token: 'bad_json' })
  if (mock) return (await import('./move-mock.mjs')).mockMove(state, id, { to_task: to })
  return live(`/v1/messages/${encodeURIComponent(id)}/move`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ to_task: to }),
  })
}

/**
 * 714c7028: {to_task} merges a whole topic (this card's topic) into another
 * topic, ordered by the original timestamps; the source opener becomes a
 * reply. The answer carries `undo` ({ from_task, msg_ids }). Refusals keep
 * the hub token (409 same_place / lobby / not_in_channel / issue_topic /
 * not_a_card / cycle, 404 not_found, 403 not_allowed).
 */
async function mergeTopic(ctx, msgId, toTask) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  const to = String(toTask || '')
  if (!id || !to) throw Object.assign(new Error('msg_id and task required'), { status: 400, token: 'bad_json' })
  if (mock) return (await import('./move-mock.mjs')).mockMergeTopic(state, id, { to_task: to })
  return live(`/v1/messages/${encodeURIComponent(id)}/merge-topic`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ to_task: to }),
  })
}

/** 714c7028: the undo of a merge - {undo:{from_task,msg_ids}} puts the topic back. */
async function mergeUndo(ctx, msgId, fromTask, msgIds) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  const undo = { from_task: String(fromTask || ''), msg_ids: (Array.isArray(msgIds) ? msgIds : []).map(String) }
  if (!id || !undo.from_task) throw Object.assign(new Error('msg_id and from_task required'), { status: 400, token: 'bad_json' })
  if (mock) return (await import('./move-mock.mjs')).mockMergeTopic(state, id, { undo })
  return live(`/v1/messages/${encodeURIComponent(id)}/merge-topic`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ undo }),
  })
}

/**
 * 8f588edd: POST /v1/messages/{msg_id}/promote-topic {} splits a reply out
 * of its topic into a NEW topic of its own (the hub mints the task_id, in
 * the message's own channel). The answer carries the new `task_id` and
 * `undo` ({ from_task: <new topic>, msg_ids }). Refusals keep the hub token
 * (409 is_card / lobby / not_in_channel / issue_topic / cycle, 403
 * not_allowed).
 */
async function promoteTopic(ctx, msgId) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  if (!id) throw Object.assign(new Error('msg_id required'), { status: 400, token: 'bad_json' })
  if (mock) return (await import('./move-mock.mjs')).mockPromoteTopic(state, id, {})
  return live(`/v1/messages/${encodeURIComponent(id)}/promote-topic`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({}),
  })
}

/** 8f588edd: the undo of a promote - {undo:{from_task,msg_ids}} re-seats the reply. */
async function promoteUndo(ctx, msgId, fromTask, msgIds) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  const undo = { from_task: String(fromTask || ''), msg_ids: (Array.isArray(msgIds) ? msgIds : []).map(String) }
  if (!id || !undo.from_task) throw Object.assign(new Error('msg_id and from_task required'), { status: 400, token: 'bad_json' })
  if (mock) return (await import('./move-mock.mjs')).mockPromoteTopic(state, id, { undo })
  return live(`/v1/messages/${encodeURIComponent(id)}/promote-topic`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ undo }),
  })
}

/** move-v1 §4: { msg_id, task_id, channel, is_card, can_move, moved_from_channel?, moved_from_task? }. */
async function moveInfo(ctx, msgId) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  if (mock) {
    /* an archived card is still a message the hub answers for */
    const row = state.messages.find((m) => m.msg_id === id) || (state.archived || []).find((m) => m.msg_id === id)
    if (!row) throw Object.assign(new Error('no such message'), { status: 404, token: 'not_found' })
    /* parent_task_id: mock only. The hub reads a topic by task_id, so a
       reply is found in getTopic(task_id); the mock reads it by
       parent_task_id || task_id and loses it (open-message.mjs). */
    return { msg_id: id, task_id: row.task_id, parent_task_id: row.parent_task_id || undefined, channel: row.channel || null, is_card: row.is_parent !== 0, can_move: row.from === state.me.id }
  }
  return live(`/v1/view/messages/${encodeURIComponent(id)}/move`)
}

/**
 * topic-archive-v1 §5: the archived cards this member may read, newest
 * archived first. { cards: [{ message, msg_id, task_id, channel,
 * archived_at, archived_by, replies, can_delete }], next }.
 */
async function listArchived(ctx, { before } = {}) {
  const { live, mock, state } = ctx
  if (mock) {
    return {
      cards: (state.archived || []).map((m) => ({ message: m, msg_id: m.msg_id, task_id: m.task_id, channel: m.channel || null,
        archived_at: m.archived_at, archived_by: m.archived_by, replies: 0, can_delete: false })),
      next: null,
    }
  }
  const q = before ? `?before=${encodeURIComponent(before)}` : ''
  const body = await live(`/v1/view/archived${q}`)
  const cards = Array.isArray(body && body.cards) ? body.cards : []
  return {
    cards: cards.map((c) => ({ ...c, message: normalizeViewMessage(c.message || {}, '') })),
    next: (body && body.next) || null,
  }
}

/**
 * PUT adds the viewer's emoji; DELETE removes it. Body is {emoji} either
 * way. The same call for an opening message and a reply — the hub does
 * not look at is_parent. Returns { msg_id, task_id, reactions }.
 */
/**
 * SPL-952 — PATCH /v1/messages/{msg_id}/kind, body { kind }. The hub lets
 * the author, a biz_owner or an admin set it (403 not_allowed otherwise)
 * and answers the view element with the kind override beside the envelope.
 */
async function setMessageKind(ctx, msgId, kind) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  const k = String(kind || '')
  if (!id || !k) throw Object.assign(new Error('kind required'), { status: 400, token: 'bad_json' })
  if (mock) {
    /* the lde mock member sets any kind, as a biz_owner would */
    const row = state.messages.find((m) => m.msg_id === id)
    if (!row) throw Object.assign(new Error('no such message'), { status: 404, token: 'not_found' })
    row.kind = k
    row.kind_set_by = state.me.id
    row.kind_set_at = new Date().toISOString().replace(/\.\d+Z$/, 'Z')
    return { ...row }
  }
  const data = await live(`/v1/messages/${encodeURIComponent(id)}/kind`, {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ kind: k }),
  })
  return normalizeViewMessage(data)
}

/**
 * Owner HUM-10, t1 5ea2e615 msg db5ed497: "An owner question should not
 * become an issue until the owner decides that." POST
 * /v1/messages/{msg_id}/issue: a workspace owner makes an issue of a message
 * that carries the blocker mark (todo, label blocker, linked both ways);
 * 403 not_allowed for anyone else, 409 not_blocker once the mark is gone.
 * A second call answers the same issue. Resolves with `{ issue }`.
 */
const mockMadeIssues = new Map()
async function makeBlockerIssue(ctx, msgId) {
  const { live, mock, state, issuesMock } = ctx
  const id = String(msgId || '')
  if (!id) throw Object.assign(new Error('msg_id required'), { status: 400, token: 'bad_json' })
  if (mock) {
    const { createMockIssues } = await import('./issues.mjs')
    /* A channel can make an issue before the issues page ever bound its
       mock: the first use falls back to the same store the page would bind. */
    const issues = issuesMock((me) => createMockIssues({ me }))
    const row = state.messages.find((m) => m.msg_id === id)
    if (!row) throw Object.assign(new Error('no such message'), { status: 404, token: 'not_found' })
    if (row.kind !== 'blocker') throw Object.assign(new Error('not a blocker'), { status: 409, token: 'not_blocker' })
    const made = mockMadeIssues.get(id)
    if (made) return issues.get(made)
    try { issues.label({ name: 'blocker', color: '#dc2626' }) } catch { /* label_exists */ }
    const line = String(row.body || '').split('\n').map((l) => l.replace(/^[\s#>]+/, '').trim()).find(Boolean) || `Blocker from ${row.from}`
    /* SPL-1593: the issue links the blocker's topic, as the hub does; a
       topic the mock does not know links the mock default instead. */
    const { MOCK_DEFAULT_TOPIC, mockResolveTopic } = await import('./issue-discussions.mjs')
    let topic = MOCK_DEFAULT_TOPIC
    try { topic = mockResolveTopic(String(row.task_id || '')) } catch { /* unknown to the mock */ }
    const out = issues.create({ title: line.slice(0, 200), status: 'todo', labels: ['blocker'], assignee: state.me.id,
      discussions: [topic],
      description: `Blocker from ${row.from}: ${state.me.id} made it this issue.\n\n[Open the message](/m/${id})` })
    mockMadeIssues.set(id, out.issue.key)
    return out
  }
  return live(`/v1/messages/${encodeURIComponent(id)}/issue`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: '{}',
  })
}

async function setReaction(ctx, msgId, emoji, op, current) {
  const { live, mock, state } = ctx
  const id = String(msgId || '')
  const glyph = String(emoji || '')
  if (!id || !glyph) throw Object.assign(new Error('emoji required'), { status: 400, token: 'bad_json' })
  if (mock) {
    /* A mock send from the live store keeps the row in that store and
       does not push it here. The card still has the message, so the
       first emoji on it starts the row from the list the card holds. */
    let row = state.messages.find((m) => m.msg_id === id)
    if (!row) {
      row = { msg_id: id, task_id: '', reactions: Array.isArray(current) ? current.map((r) => ({ emoji: r.emoji, actors: Array.isArray(r.actors) ? r.actors.slice() : [] })) : [] }
      state.messages.push(row)
    }
    const me = state.me.id
    const list = Array.isArray(row.reactions)
      ? row.reactions.map((r) => ({ emoji: r.emoji, actors: Array.isArray(r.actors) ? r.actors.slice() : [] }))
      : []
    const at = list.findIndex((r) => r.emoji === glyph)
    if (op === 'remove') {
      if (at >= 0) {
        list[at].actors = list[at].actors.filter((a) => a !== me)
        if (!list[at].actors.length) list.splice(at, 1)
      }
    } else if (at < 0) {
      list.push({ emoji: glyph, actors: [me] })
    } else if (!list[at].actors.includes(me)) {
      list[at].actors.push(me)
    }
    row.reactions = list.map((r) => ({ emoji: r.emoji, actors: r.actors.slice() }))
    const out = { msg_id: id, task_id: row.task_id, reactions: row.reactions.map((r) => ({ emoji: r.emoji, actors: r.actors.slice() })) }
    mockTell(ctx, { type: 'message_reaction', ...out })
    return out
  }
  return live(`/v1/messages/${encodeURIComponent(id)}/reactions`, {
    method: op === 'remove' ? 'DELETE' : 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ emoji: glyph }),
  })
}

/**
 * channels-v1 §5.1: POST /v1/channels; 409 channel_exists / 400 bad_channel
 * keep their token. `description` (§5.1, 1.2.0) is what the new-channel
 * dialog collected next to the title, and is sent ONLY when there is one:
 * the hub rejects unknown fields, so a no-description create still works
 * against a hub that predates rdb 0027.
 */
async function createChannel(ctx, { channel_id, name, description } = {}) {
  const { live, mock, state } = ctx
  const slug = channelSlug(channel_id || name)
  if (!slug) throw Object.assign(new Error('channel id required'), { status: 400, token: 'bad_channel' })
  const about = String(description || '').trim().slice(0, 500)
  if (mock) {
    if (state.archivedChannels && state.archivedChannels[slug]) {
      throw memberError(409, 'channel_archived', 'reserved: an archived channel has this name')
    }
    const row = { channel_id: slug, name: name || slug, created_by: state.me.id }
    if (about) row.description = about
    if (!state.channels.some((c) => c.channel_id === slug)) {
      state.channels.push(row)
      // channels-v1 §7.4: creating a channel puts its creator in it.
      if (!isPublicChannel(slug)) {
        state.memberships[slug] = [state.me.id]
        state.openInvite[slug] = false
      }
    }
    return row
  }
  let data
  try {
    data = await live('/v1/channels', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        channel: slug,
        name: String(name || slug).slice(0, 80),
        ...(about ? { description: about } : {}),
      }),
    })
  } catch (e) {
    const msg = CHANNEL_ERRORS[e && e.token]
    if (msg) e.message = msg(slug)
    throw e
  }
  const [row] = channelsFromView({ channels: [data || { channel: slug }] })
  return row
}

/**
 * channels-v1 §7.4. A default channel answers `default: true`,
 * `members: []` (people: everyone) and the agents someone added. A caller who is not in the channel gets the same 404
 * as a missing channel (`unknown_channel`).
 */
async function listChannelMembers(ctx, channel) {
  const { live, mock } = ctx
  if (mock) return mockMemberList(ctx, channel)
  const data = await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/members`)
  return parseMemberList(data, channel)
}

/**
 * channels-v1 §7.4: POST `{human_id}`. 201 on success. The caller must
 * already be in the channel and hold `channels.manage`; the target must
 * already be in the tenant. Mock records the id on that channel.
 */
async function addChannelMember(ctx, channel, humanId) {
  const { live, mock } = ctx
  const id = String(humanId || '')
  if (mock) return mockAddMember(ctx, channel, id)
  const data = await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/members`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ human_id: id }),
  })
  return data || { channel: String(channel || ''), human_id: id }
}

/**
 * spec 025 section 11: POST `{email}`. A member's address is the plain add
 * (201 `{human_id}`); any other address is a pending row tied to the
 * person's workspace invite (201 `{email, pending: true, invite}`), made
 * first when the caller holds members.invite.
 */
async function addChannelInvitee(ctx, channel, email) {
  const { live, mock } = ctx
  const addr = String(email || '').trim()
  if (mock) return mockAddInvitee(ctx, channel, addr)
  const data = await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/members`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ email: addr }),
  })
  return data || { channel: String(channel || ''), email: addr, pending: true }
}

/**
 * spec 025 section 13: POST `{invite_id}`, an inactive member picked from the
 * workspace's open invites where its address is masked. 201 `{email, pending:
 * true, invite: "existing"}`; 404 `no_open_invite` when the invite is gone.
 * It never creates an invite. Mock: the id is kept as the pending row.
 */
async function addChannelInviteById(ctx, channel, inviteId) {
  const { live, mock } = ctx
  const id = String(inviteId || '')
  if (mock) return mockAddInvitee(ctx, channel, id)
  const data = await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/members`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ invite_id: id }),
  })
  return data || { channel: String(channel || ''), pending: true }
}

/**
 * Invite one announced agent into the channel. The row survives the
 * box's next announce. 201 {channel, id, box}.
 */
async function addChannelAgent(ctx, channel, agentId, box) {
  const { live, mock } = ctx
  const id = String(agentId || '')
  const boxId = String(box || '')
  if (mock) return mockAddAgent(ctx, channel, id, boxId)
  const data = await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/agents`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ id, box: boxId }),
  })
  return data || { channel: String(channel || ''), id, box: boxId }
}

/** Take one human out of the channel. Leaving yourself needs no extra permission. */
async function removeChannelMember(ctx, channel, humanId) {
  const { live, mock } = ctx
  const id = String(humanId || '')
  if (mock) return mockRemoveMember(ctx, channel, id)
  await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/members/${encodeURIComponent(id)}`, {
    method: 'DELETE',
  })
  return null
}

/** Take one agent out. A later announce does not put that agent back. */
async function removeChannelAgent(ctx, channel, agentId, box) {
  const { live, mock } = ctx
  const id = String(agentId || '')
  const boxId = String(box || '')
  if (mock) return mockRemoveAgent(ctx, channel, id, boxId)
  await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/agents/${encodeURIComponent(boxId)}/${encodeURIComponent(id)}`, {
    method: 'DELETE',
  })
  return null
}

/**
 * SPL-1684: the channel's AI agents switch. on = true | false, or null (back
 * to the workspace default). The channel owner or a workspace admin
 * (tenant.settings) may. Answers whether it is off now.
 */
async function setChannelAIAgents(ctx, channel, on) {
  const { live, mock, state } = ctx
  const value = on === true || on === false ? on : null
  const id = String(channel || '')
  if (mock) {
    const key = normalizeChannelId(id)
    state.aiAgents ||= Object.create(null)
    if (value === null) delete state.aiAgents[key]
    else state.aiAgents[key] = value
    return { channel: key, on: value, ai_agents_off: mockAIAgentsOff(state, key).ai_agents_off === true }
  }
  const data = await live(`/v1/channels/${encodeURIComponent(id)}/ai-agents`, {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ on: value }),
  })
  return { channel: String((data && data.channel) || id), on: value, ai_agents_off: Boolean(data && data.ai_agents_off === true) }
}

/**
 * channels-v1 membership flag. Only the channel owner may change it.
 * Absent on a read means false. 403 forbidden, 409 channel_public,
 * 404 unknown_channel.
 */
async function setMembersOpenInvite(ctx, channel, open) {
  const { live, mock } = ctx
  const flag = open === true
  if (mock) return mockSetOpen(ctx, channel, flag)
  const data = await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}`, {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ members_open_invite: flag }),
  })
  const returned = data && typeof data.members_open_invite === 'boolean' ? data.members_open_invite : flag
  return {
    channel: String((data && (data.channel || data.channel_id)) || channel || ''),
    members_open_invite: returned,
  }
}

/**
 * SPL-72, channels-v1 §5.4: the creator HARD-deletes a channel (rdb 0092),
 * so the name is free again. 204. 404 unknown_channel (not a member),
 * 409 channel_public, 403 forbidden.
 */
async function deleteChannel(ctx, channel) {
  const { live, mock } = ctx
  if (mock) return mockDeleteChannel(ctx, channel)
  await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}`, { method: 'DELETE' })
  return null
}

/**
 * rdb 0092: the creator archives a channel - it is hidden, its slug stays
 * reserved, and its topics move to the Archive view. PUT .../archive, 204.
 * 404 unknown_channel, 409 channel_public, 403 forbidden. Reversible by
 * unarchiveChannel.
 */
async function archiveChannel(ctx, channel) {
  const { live, mock } = ctx
  if (mock) return mockArchiveChannel(ctx, channel)
  await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/archive`, { method: 'PUT' })
  return null
}

/**
 * rdb 0092: bring an archived channel back (channels.manage). PUT
 * .../unarchive, 200 {channel,...}. 404 when no archived channel by that
 * name.
 */
async function unarchiveChannel(ctx, channel) {
  const { live, mock } = ctx
  if (mock) return mockUnarchiveChannel(ctx, channel)
  const data = await live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/unarchive`, { method: 'PUT' })
  const [row] = channelsFromView({ channels: [data || { channel: normalizeChannelId(channel) }] })
  return row
}

/**
 * specs/039 issues-v1 §1: the tenant's issues with the filters and sort
 * of §4 applied by the hub. `{ prefix, statuses, counts, issues, labels,
 * channel, total, next_cursor }`. t1 d5d00918: `limit` asks a page and
 * `cursor` (the next_cursor before) the next one; no limit = every issue.
 */
async function listIssues(ctx, { filter = {}, sort = '', dir = '', limit = 0, cursor = '' } = {}) {
  const { live, mock, issuesMock } = ctx
  const q = issueQuery(filter, sort, { dir, limit, cursor })
  if (mock) {
    /* SPL-8717: a cold /m/<msg_id> asks which issue owns a topic before any
       issues view bound the mock; fall back to the store that view binds
       (as makeBlockerIssue does), never answer "not bound" */
    const { createMockIssues } = await import('./issues.mjs')
    return issuesMock((me) => createMockIssues({ me })).list(q)
  }
  return live(`/v1/view/issues${q ? `?${q}` : ''}`)
}

/** issues-v1 §1: one issue by key (SPL-12) → `{ issue }`; 404 not_found. */
async function getIssue(ctx, ref, { includeArchived = false } = {}) {
  const { live, mock, issuesMock } = ctx
  if (mock) return issuesMock().get(ref, { includeArchived })
  return live(`/v1/view/issues/${encodeURIComponent(String(ref || ''))}${includeArchived ? '?include_archived=1' : ''}`)
}

/**
 * rdb 0181 (owner t1 62e48cef): one issue's History tab, oldest first →
 * `{ key, events: [{ at, actor, event, field?, old, new, msg_id? }] }`;
 * 404 not_found.
 */
async function getIssueHistory(ctx, ref, { includeArchived = false } = {}) {
  const { live, mock, issuesMock } = ctx
  if (mock) return issuesMock().history(ref, { includeArchived })
  return live(`/v1/view/issues/${encodeURIComponent(String(ref || ''))}/history${includeArchived ? '?include_archived=1' : ''}`)
}

/**
 * Spec 212 5.1 (SPL-9441): the issue's Discussion tab, GET
 * /v1/issues/{ref}/comments → `{ key, task_id, messages, next }`, oldest
 * first, each msg_id once; a mirrored message keeps `mirrored` and its
 * `source_*` fields. `order: 'desc'` (SPL-9244) asks the newest `limit`,
 * newest first, as the topic read does.
 */
async function getIssueComments(ctx, ref, { limit = 50, order = '' } = {}) {
  const { live, mock, issuesMock } = ctx
  if (mock) {
    const { issue } = issuesMock().get(ref, { includeArchived: true })
    return (await ctx.answers()).mockIssueCommentFeed(ctx.state, issue, { limit, order })
  }
  const desc = order === 'desc' ? '&order=desc' : ''
  const data = await live(`/v1/issues/${encodeURIComponent(String(ref || ''))}/comments?limit=${encodeURIComponent(String(limit))}${desc}`)
  const task = String((data && data.task_id) || '')
  const rows = Array.isArray(data && data.messages) ? data.messages : []
  return { key: String((data && data.key) || ''), task_id: task, messages: dedupeByMsgId(rows.map((m) => ({ ...normalizeViewMessage(m, task), ...mirrorFields(m) }))), next: (data && data.next) || null }
}

/** issues-v1 §3: create → `{ issue }`. Refusals keep their token (bad_issue, unknown_label, bad_assignee, unknown_parent). */
async function createIssue(ctx, body = {}) {
  const { live, mock, issuesMock } = ctx
  if (mock) return mockIssueFrame(ctx, 'created', issuesMock().create(body))
  return live('/v1/issues', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

/* SPL-9232: the mock's issues-v1 §5 frame to the browser's other tabs (a new
   issue is a new #issues topic there, a rename its new opening line) */
function mockIssueFrame(ctx, op, answer) {
  if (answer && answer.issue) mockTell(ctx, { type: 'issue', op, issue: answer.issue })
  return answer
}

/* the frame to the other tabs goes out on its own: the writer's answer never
   waits for the chunk that sends it, as the hub's answer never waits for a
   socket (a create that waited left the form on "New issue") */
function mockTell(ctx, frame) {
  ctx.answers().then((m) => m.mockFanout(frame)).catch((e) => console.warn('mock fan-out to the other tabs failed', e))
}

/**
 * SPL-9232: the mock's frames from the browser's other tabs, each applied to
 * this tab's store and handed to useLive's listener set of its kind. Live
 * has the socket; nothing to do.
 */
async function onMockLive(ctx, sets) {
  if (ctx.mock) (await ctx.answers()).mockOnLive(ctx.state, sets)
}

/** issues-v1 §3: a partial update; only the fields given change, '' clears → `{ issue }`. */
async function updateIssue(ctx, ref, patch = {}) {
  const { live, mock, issuesMock } = ctx
  if (mock) return mockIssueFrame(ctx, 'updated', issuesMock().update(ref, patch))
  return live(`/v1/issues/${encodeURIComponent(String(ref || ''))}`, {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(patch),
  })
}

/** issues-v1 §1 (SPL-1027 / SPL-1226): the soft delete → `{ issue, descendants }`
 *  as it was; 403 forbidden, 409 issue_has_children. With `{ cascade: true }`
 *  a whole epic or feature and all of its descendants go in one call. */
async function deleteIssue(ctx, ref, { cascade = false } = {}) {
  const { live, mock, issuesMock } = ctx
  if (mock) return issuesMock().remove(ref, cascade)
  const q = cascade ? '?cascade=1' : ''
  return live(`/v1/issues/${encodeURIComponent(String(ref || ''))}${q}`, { method: 'DELETE' })
}

/** SPL-1226: soft-archive an issue → `{ issue, descendants }`; with
 *  `{ cascade: true }` the whole epic / feature and its descendants. */
async function archiveIssue(ctx, ref, { cascade = false } = {}) {
  const { live, mock, issuesMock } = ctx
  const q = cascade ? '?cascade=1' : ''
  return tellIssueArchived('archive', mock ? issuesMock().archive(ref, cascade)
    : await live(`/v1/issues/${encodeURIComponent(String(ref || ''))}/archive${q}`, { method: 'POST' }))
}

/** SPL-10430: this tab hears of its own archive, or its Undo, as the other
    tabs do by the hub's `issue` frame (the same op): utils/hidden-cards-sweep.ts. */
function tellIssueArchived(op, out) {
  if (typeof globalThis.dispatchEvent === 'function' && typeof CustomEvent === 'function') {
    globalThis.dispatchEvent(new CustomEvent('spool:issue-archived', { detail: { op, issue: out?.issue, descendants: out?.descendants } }))
  }
  return out
}

/** SPL-2783: bring an archived issue back (the phone's Archived · Undo)
 *  → `{ issue, descendants }`; POST /v1/issues/{ref}/unarchive. */
async function unarchiveIssue(ctx, ref) {
  const { live, mock, issuesMock } = ctx
  return tellIssueArchived('create', mock ? issuesMock().unarchive(ref)
    : await live(`/v1/issues/${encodeURIComponent(String(ref || ''))}/unarchive`, { method: 'POST' }))
}

/** SPL-1559 (rdb 0184): the signed-in member opened the issue, so it is no
 *  longer marked new for them → `{ key, unopened: false }`; 404 not_found. */
async function markIssueOpened(ctx, ref) {
  const { live, mock, issuesMock } = ctx
  if (mock) return issuesMock().opened(ref)
  return live(`/v1/issues/${encodeURIComponent(String(ref || ''))}/opened`, { method: 'POST' })
}

/** SPL-1593 (issues-v1 §2.2): link one discussion (a topic id, its short id
 *  or a /t/ link) → `{ issue }` with its discussions; 400 unknown_discussion /
 *  ambiguous_discussion. */
async function linkIssueDiscussion(ctx, ref, discussion) {
  const { live, mock, issuesMock } = ctx
  if (mock) return issuesMock().link(ref, discussion)
  return live(`/v1/issues/${encodeURIComponent(String(ref || ''))}/discussions`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ discussion: String(discussion || '') }),
  })
}

/** SPL-1593: unlink one discussion → `{ issue }`; 409 last_discussion for the last one. */
async function unlinkIssueDiscussion(ctx, ref, taskId) {
  const { live, mock, issuesMock } = ctx
  if (mock) return issuesMock().unlink(ref, taskId)
  return live(`/v1/issues/${encodeURIComponent(String(ref || ''))}/discussions/${encodeURIComponent(String(taskId || ''))}`, { method: 'DELETE' })
}

/** issues-v1 §1: a new label in the tenant's catalogue → `{ label }`; 409 label_exists. */
async function createIssueLabel(ctx, { name = '', color = '' } = {}) {
  const { live, mock, issuesMock } = ctx
  if (mock) return issuesMock().label({ name, color })
  return live('/v1/issue-labels', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(color ? { name, color } : { name }),
  })
}

/* ---- spec 187 row S8 (SPL-7559): scheduled tasks, 9.1.5 -------------------
   /v1/tasks (hub/tasks_routes.go), the instance's /v1/operator/task*
   (hub/operator_tasks.go) and the topic and message labels of 4.3.1
   (hub/object_labels.go). The mock answers from spool-client-tasks-mock.mjs,
   loaded only when the mock calls one. */
const tasksMock = () => import('./spool-client-tasks-mock.mjs')
const taskPath = (id, tail = '') => `/v1/tasks/${encodeURIComponent(String(id || ''))}${tail}`
const jsonCall = (method, body) => ({ method, headers: JSON_HEAD, body: JSON.stringify(body) })

/** GET /v1/tasks[?channel=|topic=|issue=|epic=] -> { tasks } */
async function listTasks(ctx, filter = {}) {
  if (ctx.mock) return (await tasksMock()).mockListTasks(ctx.state, filter)
  const q = new URLSearchParams()
  for (const k of ['channel', 'topic', 'issue', 'epic']) if (filter && filter[k]) q.set(k, String(filter[k]))
  const qs = q.toString()
  return ctx.live(`/v1/tasks${qs ? `?${qs}` : ''}`)
}

/** POST /v1/tasks -> the task; PUT /v1/tasks/{id} (with id) -> the task */
async function saveTask(ctx, id, body) {
  if (ctx.mock) return (await tasksMock()).mockSaveTask(ctx.state, id, body)
  return ctx.live(id ? taskPath(id) : '/v1/tasks', jsonCall(id ? 'PUT' : 'POST', body))
}

/** DELETE /v1/tasks/{id} (soft, 4.4) */
async function deleteTask(ctx, id) {
  if (ctx.mock) return (await tasksMock()).mockDeleteTask(ctx.state, id)
  return ctx.live(taskPath(id), { method: 'DELETE' })
}

/** POST /v1/tasks/{id}/run: run now */
async function runTaskNow(ctx, id) {
  if (ctx.mock) return (await tasksMock()).mockRunTask(ctx.state, id)
  return ctx.live(taskPath(id, '/run'), { method: 'POST' })
}

/** GET /v1/tasks/{id}/runs -> { task_id, runs } newest first */
async function listTaskRuns(ctx, id) {
  if (ctx.mock) return (await tasksMock()).mockTaskRuns(ctx.state, id)
  return ctx.live(taskPath(id, '/runs'))
}

/** GET /v1/tasks/preview?object=&where=&q= -> { count, more }: the live match count (4.3, D6) */
async function previewTask(ctx, { object = '', where = [], q = '' } = {}) {
  if (ctx.mock) return (await tasksMock()).mockPreviewTask(ctx.state, { object, where, q })
  const p = new URLSearchParams({ object: String(object), q: String(q) })
  if (where && where.length) p.set('where', where.join(','))
  return ctx.live(`/v1/tasks/preview?${p}`)
}

/**
 * The instance level (5.1, D10), behind instanceAdminAuth: 403 not_allowed
 * to anyone but an admin of the instance-admin workspace (t1).
 *   'settings'          GET  /v1/operator/task-settings -> { settings }
 *   'put-settings', b   PUT  /v1/operator/task-settings {settings: b}
 *   'tasks'             GET  /v1/operator/tasks -> { tasks }
 *   'save', id, b       POST /v1/operator/tasks, or PUT .../{id}
 *   'delete', id        DELETE /v1/operator/tasks/{id}
 *   'runs', id          GET  /v1/operator/task-runs[?task=id] -> { runs } (each with its tenant)
 *   'usage'             GET  /v1/operator/task-usage -> { day_start, month_start, instance, workspaces } (SPL-7560)
 */
async function instanceTasks(ctx, op, a, b) {
  if (ctx.mock) return (await tasksMock()).mockInstanceTasks(ctx.state, op, a, b)
  const base = '/v1/operator/task'
  const one = (id) => `${base}s/${encodeURIComponent(String(id || ''))}`
  if (op === 'settings') return ctx.live(`${base}-settings`)
  if (op === 'put-settings') return ctx.live(`${base}-settings`, jsonCall('PUT', { settings: a }))
  if (op === 'tasks') return ctx.live(`${base}s`)
  if (op === 'save') return ctx.live(a ? one(a) : `${base}s`, jsonCall(a ? 'PUT' : 'POST', b))
  if (op === 'delete') return ctx.live(one(a), { method: 'DELETE' })
  if (op === 'runs') return ctx.live(`${base}-runs${a ? `?task=${encodeURIComponent(String(a))}` : ''}`)
  if (op === 'usage') return ctx.live(`${base}-usage`)
  throw Object.assign(new Error(`unknown instance task op ${op}`), { status: 400, token: 'bad_json' })
}

const labelsPath = (kind, id) => `/v1/${kind === 'message' ? 'messages' : 'topics'}/${encodeURIComponent(String(id || ''))}/labels`

/** Spec 187 4.3.1 (D19): PUT (on) or DELETE (off) /v1/{topics|messages}/{id}/labels/{label_id}, 204. */
async function setObjectLabel(ctx, kind, id, labelId, on) {
  if (ctx.mock) return (await tasksMock()).mockSetObjectLabel(ctx.state, kind, id, labelId, on)
  return ctx.live(`${labelsPath(kind, id)}/${encodeURIComponent(String(labelId || ''))}`, { method: on ? 'PUT' : 'DELETE' })
}

/**
 * The stored labels of a topic or a message (SPL-7560): GET
 * /v1/{topics|messages}/{id}/labels -> {labels}, the label ids sorted, []
 * for none; 404 as for a missing id. A chip UI loads it when it opens and
 * again after a PUT or DELETE, so add and remove start from the truth.
 */
async function getObjectLabels(ctx, kind, id) {
  if (ctx.mock) return (await tasksMock()).mockObjectLabels(ctx.state, kind, id)
  return ctx.live(labelsPath(kind, id))
}

/**
 * Spec 204 §2.4 (row QL-3, SPL-7651): GET /v1/workspace/doctree/{doc}/prompt.
 * Rides the existing `tasks` lazy slot so 0 B is added to LAZY_METHODS / the
 * first-screen entry chunk.
 */
async function readPromptDoc(ctx, docId, opts) {
  const id = String(docId || '').trim().toLowerCase()
  if (!id) throw Object.assign(new Error('invalid prompt doc link'), { status: 400, token: 'prompt_doc_invalid_link' })
  if (ctx.mock) return (await ctx.answers()).mockReadPromptDoc(ctx.state, id)
  return ctx.live(`/v1/workspace/doctree/${encodeURIComponent(id)}/prompt`, { cache: 'no-store', ...opts })
}

/**
 * The task calls (plus Spec 204 promptDoc) behind ONE client method,
 * tasks(op, ...args): every name in LAZY_METHODS sits in the entry chunk, and
 * extra names put the first screen over budget (R7 g-885 W1, ci_initial and
 * ci_home_gzip_kb).
 */
const TASK_OPS = { list: listTasks, save: saveTask, delete: deleteTask, run: runTaskNow, runs: listTaskRuns, preview: previewTask, instance: instanceTasks, label: setObjectLabel, labels: getObjectLabels, promptDoc: readPromptDoc, mockLive: onMockLive }
async function tasks(ctx, op, ...args) {
  const fn = Object.hasOwn(TASK_OPS, op) ? TASK_OPS[op] : null
  if (!fn) throw Object.assign(new Error(`unknown task op ${op}`), { status: 400, token: 'bad_json' })
  return fn(ctx, ...args)
}

/** Spec 209 W2: the saved views, one name for its five calls (saved-views-client.mjs). */
async function views(ctx, op, ...args) {
  const m = await import('./saved-views-client.mjs')
  return m.savedViewsCall(ctx, op, ...args)
}

/** The client's lazy half by method name (spool-client.mjs LAZY_METHODS names the same set). */
/* spec 062 (Flow per user): the mock's marks - f:seen and the entries opened */
function mockFlowMarks(state) {
  /* spec 130: topics = t:<task_id> marks (task -> ts), rel = the f:rel:<version> marks */
  if (!state.flowMarks) state.flowMarks = { seen: '', opened: new Set(), topics: new Map(), rel: new Set() }
  return state.flowMarks
}

/** MOCK ONLY: a topic's title, its first message (the card itself, else its oldest row). */
function mockTopicTitle(messages, task) {
  const rows = (messages || []).filter((m) => String(m.msg_id) === task || String(m.task_id) === task)
  const card = rows.find((m) => String(m.msg_id) === task)
  if (card) return String(card.body || '')
  rows.sort((a, b) => String(a.ts || '').localeCompare(String(b.ts || '')))
  return rows.length ? String(rows[0].body || '') : ''
}

/**
 * Spec 062 §4.2: the viewer's flow events, a page (`before` = the hub's
 * cursor), optionally one kind; `countsOnly` reads the counts alone. The hub
 * filters and counts (FR-008); the mock derives both from its feed for `self`.
 * Returns { events, next, counts, unread, keys } (counts = the badge, unread
 * = the chips, keys = unread per sidebar row; each null when the hub sends none).
 */
/** MOCK ONLY: 'off' makes the mock Flow answer without `keys`, as an older hub. */
const MOCK_FLOW_KEYS_OFF = 'spool.mock.flow-keys'

async function listFlow(ctx, { limit = 30, before = '', kind = '', countsOnly = false, self = '', member = '', fold = false } = {}) {
  const { live, mock, state } = ctx
  if (mock) {
    /* spec 130 section 3.1: another member's Flow is theirs; the reader's marks do not cover it */
    const marks = member ? mockFlowMarks({}) : mockFlowMarks(state)
    /* a t:<task_id> mark covers the topic's events at or before it */
    /* the mock's rows name an agent by its bare id: <id>@<box> reads as <id> */
    const all = mockFlowEvents(state.messages, String(member || self).split('@')[0]).map((e) => {
      const t = marks.topics.get(String(e.task_id || ''))
      if (t && String(e.at) <= t) marks.opened.add(String(e.msg_id))
      return e
    })
    /* the reader's read cursors stand in for the hub's read marks */
    const cursors = member ? null : loadCursors()
    /* an archived topic's lines are read, as the hub's cover rule has them (t1 56b8cc17) */
    const cards = state.archived || []
    const gone = new Set([...cards.map((m) => String(m.msg_id)), ...cards.map((m) => String(m.task_id))])
    const opened = new Set([...marks.opened, ...all.filter((e) => gone.has(String(e.msg_id)) || gone.has(String(e.task_id)) || gone.has(String(e.parent_task_id || ''))).map((e) => String(e.msg_id))])
    const counts = mockFlowCounts(all, marks.seen, opened, cursors)
    const unread = mockFlowCounts(all, '', opened, cursors)
    /* MOCK_FLOW_KEYS_OFF: the mock answers as a hub without `keys` (the rows keep their own counts) */
    const keys = storageGet(MOCK_FLOW_KEYS_OFF) === 'off' ? null : mockFlowKeys(all, opened, cursors)
    if (countsOnly) return { events: [], next: '', counts, unread, keys }
    const pick = kind ? all.filter((e) => flowEventKind(e.kind) === kind) : all
    const from = Number(before) || 0
    if (fold) {
      /* spec 130: the mock folds as the hub does (contract flow-fold-v1), releases merged by time */
      const pickFold = kind === 'release' ? [] : pick
      /* the pins as setTopicBoxPins stores them; no import here, the list must answer at once */
      const pins = storageGetJson('spool.mock.topic-box-pins', null) || {}
      const topics = foldFlowEvents(pickFold.map((e) => ({ ...e, where: e.channel ? '' : String(e.from || '') })), {
        titleOf: (task) => mockTopicTitle(state.messages, task),
        unreadOf: (e) => !opened.has(String(e.msg_id)),
      }).map((l) => ({ ...l, box_pins: pins[l.task_id] || [] }))
      const rel = kind && kind !== 'release' ? [] : foldReleases(MOCK_RELEASES, { seen: marks.seen, marked: (v) => marks.rel.has(v) })
      const lines = flowByNewest([...topics, ...rel])
      return { events: [], lines: lines.slice(from, from + limit), next: from + limit < lines.length ? String(from + limit) : '', counts, unread, keys }
    }
    const page = pick.slice(from, from + limit).map((e, i) => ({ ...e, cursor: String(from + i + 1), unread: !opened.has(String(e.msg_id)) }))
    return { events: page, next: from + limit < pick.length ? String(from + limit) : '', counts, unread, keys }
  }
  const q = new URLSearchParams()
  if (member) q.set('member', String(member))
  if (countsOnly) q.set('counts_only', 'true')
  else {
    q.set('limit', String(limit))
    if (before) q.set('before', String(before))
    if (kind) q.set('kind', String(kind))
    if (fold) q.set('fold', 'day')
  }
  const data = (await live(`/v1/view/flow?${q}`)) || {}
  const events = Array.isArray(data.events) ? data.events : []
  return {
    events,
    /* spec 130: the hub's folded lines; a hub that answers events only is folded here */
    lines: Array.isArray(data.lines) ? parseFlowLines(data.lines) : fold ? foldFlowEvents(events) : [],
    next: String(data.next || ''),
    counts: parseFlowCounts(data.counts),
    unread: parseFlowCounts(data.unread),
    keys: parseFlowKeys(data.keys),
  }
}

/**
 * Spec 062 §2.4: write the Flow's read marks - f:seen (the pane opened) and
 * f:<msg_id> (an entry opened) - through the read-marks route. The hub then
 * pushes a `flow` frame to every socket of the member (FR-007).
 */
async function markFlow(ctx, marks) {
  const { live, mock, state } = ctx
  if (mock) {
    const m = mockFlowMarks(state)
    for (const [k, v] of Object.entries(marks || {})) {
      if (k === FLOW_SEEN_KEY) m.seen = String((v && v.ts) || '')
      else if (k.startsWith('f:rel:')) m.rel.add(k.slice(6))
      else if (k.startsWith('f:')) m.opened.add(k.slice(2))
      else if (k.startsWith('t:')) m.topics.set(k.slice(2), String((v && v.ts) || ''))
    }
    return null
  }
  return live('/v1/me/reads', {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ marks }),
    keepalive: true,
  })
}

/**
 * HUM-10 (topic cd357c76): the ids quoted in one body, resolved by the hub
 * (view-v1 §4.6, POST /v1/view/ids). The mock answers from every mock row.
 */
async function lookupIds(ctx, ids, self = '') {
  const { live, mock, state } = ctx
  if (mock) {
    const archived = state.archived || []
    return mockLookupIds([...state.messages, ...archived], archived, ids, self)
  }
  return live('/v1/view/ids', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ ids }),
  })
}

/**
 * rdb 0118: GET /v1/operator/fleet-load. 403 operator.workspaces when this
 * session is not an admin of the operator workspace. The mock answers that
 * unless the e2e opted in (spool.mock.fleet_operator).
 */
async function getFleetLoad(ctx) {
  const { live, mock } = ctx
  if (mock) return mockFleetRead()
  return live('/v1/operator/fleet-load')
}

/**
 * Spec 123 5.2 (SPL-2056): GET /v1/tenant/costs?month=YYYY-MM, the month's
 * cost parts, totals and coverage (costs.read; 403 names it). No month =
 * the current month so far. The mock answers from tenant-costs.mjs, which
 * loads only here and on the costs page. `secondCurrency` is the reader's
 * pick (spec 123 5.4): the hub converts by the session's own, so only the
 * mock reads it. `locale` is the interface language: the hand-entered
 * items' labels come in it (SPL-5546).
 */
async function getTenantCosts(ctx, month = '', secondCurrency = '', locale = '') {
  const { live, mock } = ctx
  const tc = await import('./tenant-costs.mjs')
  if (mock) {
    /* SPL-5309: the mock's 'alloc' scenarios read the splits Settings -> Cost allocation saved */
    const ca = /^alloc(:|$)/.test(tc.mockCostsScenario()) ? await import('./cost-allocations.mjs') : null
    return tc.mockTenantCosts(month, { me: mockMeGet(), currency: secondCurrency, locale, alloc: ca && ((sc, m, now, cur) => ca.mockCostAllocMonth(tc, sc, { month: m, now, currency: cur })) })
  }
  return live('/v1/tenant/costs' + tc.costsQuery(month, locale))
}

/**
 * Spec 123 13, row P05 (SPL-6117): GET /v1/tenant/costs/project?month= or
 * ?year=, the project's cost, its parts and the Human mask (rows P01, P03;
 * costs.read, 403 names it). The mock answers from cost-project.mjs, which
 * loads only here and on the project page. `secondCurrency` as getTenantCosts.
 */
async function getTenantCostsProject(ctx, period = {}, secondCurrency = '') {
  const { live, mock } = ctx
  const cp = await import('./cost-project.mjs')
  if (mock) return cp.mockCostProject(period, { me: mockMeGet(), currency: secondCurrency || 'EUR' })
  return live('/v1/tenant/costs/project' + cp.costProjectQuery(period))
}

/**
 * SPL-4187 (spec 123 5.5): GET /v1/tenant/costs/cloud?month=&project=, one
 * estate GCP project's month per day and service, the Cloud section's third
 * level (403 for anyone but the operator workspace's admin). The mock
 * spreads the mock month's parts of that project over its ended days.
 */
async function getCloudCostDays(ctx, month = '', project = '', secondCurrency = '') {
  const { live, mock } = ctx
  const cs = await import('./costs-sections.mjs')
  if (mock) {
    const [tc, mt] = await Promise.all([import('./tenant-costs.mjs'), import('./monitoring-tokens.mjs')])
    let op = null
    try { op = localStorage.getItem(mt.TOKENS_MOCK_OPERATOR_KEY) } catch { /* none */ }
    return cs.mockCloudDays(tc.mockTenantCosts(month, { me: mockMeGet(), currency: secondCurrency }), project, { operator: op === '1' })
  }
  return live('/v1/tenant/costs/cloud' + cs.cloudDaysQuery(month, project))
}

/**
 * Spec 140 4 (SPL-2322): GET /v1/operator/fleet-tokens?window=1h|today|24h,
 * the fleet's live token burn per kind and per lane (403 operator.workspaces
 * for anyone but an admin of the operator workspace). The mock answers from
 * monitoring-tokens.mjs, which loads only here and on the Tokens page.
 */
async function getFleetTokens(ctx, window = '') {
  const { live, mock } = ctx
  const mt = await import('./monitoring-tokens.mjs')
  if (mock) return mt.mockFleetTokens(window || mt.TOKENS_DEFAULT_WINDOW)
  return live('/v1/operator/fleet-tokens' + mt.tokensQuery(window))
}

/**
 * Spec 181 row B13 (gap G14), fleetPaid's invoice ops (no new stub in the
 * initial chunk):
 *   'invoices_overdue'            GET  /v1/operator/invoices/overdue, every
 *                                      private workspace's invoice unpaid past
 *                                      its due date
 *   'invoice_paid', workspace, month  POST /v1/operator/invoices/{id}/{month}/paid,
 *                                      the owner marks one invoice paid when its
 *                                      bank transfer arrives (audited by the hub;
 *                                      409 already_paid, 404 not_found)
 * 403 operator.workspaces for anyone but an admin of the operator workspace, as
 * getFleetTokens. The mock answers from monitoring-invoices.mjs, which loads
 * only here and on the Invoices page.
 */
async function fleetPaidInvoices(live, mock, op, workspace, month) {
  const mi = await import('./monitoring-invoices.mjs')
  if (op === 'invoices_overdue') return mock ? mi.mockOverdueInvoices() : live('/v1/operator/invoices/overdue')
  if (op !== 'invoice_paid') throw new Error('fleetPaid: unknown op ' + op)
  if (mock) return mi.mockMarkInvoicePaid(String(workspace || ''), String(month || ''))
  return live(mi.invoicePaidPath(workspace, month), { method: 'POST' })
}

/**
 * Spec 153 3.3 (SPL-3215, row B4): GET /v1/operator/fleet-lanes, the fleet's
 * active lanes, each with its discussion and issues (403 operator.workspaces
 * for anyone but an admin of the operator workspace, as getFleetTokens). With
 * `own` (3.6, row B6, SPL-3229): GET /v1/view/lanes, the lanes on this
 * workspace's own topics, for its owners and admins (403 for anyone else).
 * The mock answers from monitoring-lanes.mjs, which loads only here and on
 * the Lanes page. `ended` (3.32, SPL-6827): the fleet route's window of
 * ended lanes in hours, '0'..'168'; undefined = the hub's default.
 */
async function getFleetLanes(ctx, own = false, ended = undefined) {
  const { live, mock } = ctx
  if (mock && own) return mockOwnLanes(await import('./monitoring-lanes.mjs'))
  /* 3.31: the queue mode orders its queued rows by the priorities set in this mock */
  if (mock) return (await import('./monitoring-lanes.mjs')).mockFleetLanes(undefined, undefined, (ctx.state && ctx.state.priorities) || {}, ended, (ctx.state && ctx.state.pauses) || {})
  if (own) return live('/v1/view/lanes')
  if (!/^[0-9]{1,3}$/.test(String(ended ?? ''))) return live('/v1/operator/fleet-lanes')
  return live('/v1/operator/fleet-lanes?ended=' + ended)
}

/**
 * Spec 153 3.18 (SPL-4786): GET /v1/operator/fleet-roster, the boxes and
 * agents the other workspaces have on their own (403 operator.workspaces for
 * anyone but an admin of the operator workspace, as getFleetLoad). The mock
 * answers from fleet-roster.mjs when the e2e opted into the operator
 * (spool.mock.fleet_operator), else 403.
 */
async function getFleetRoster(ctx) {
  const { live, mock } = ctx
  if (mock) return (await import('./fleet-roster.mjs')).mockFleetRoster()
  return live('/v1/operator/fleet-roster')
}

/**
 * Spec 153 3.20 (SPL-4810): a lane's live console. `watch` is the POST that
 * asks the lane's box to capture (the dialog re-sends it every 20 s), else the
 * GET of the last capture. `own` picks the workspace door (/v1/lanes/console)
 * over the operator's (/v1/operator/lane-console), as getFleetLanes. The mock
 * answers from monitoring-lane-console.mjs, which loads only here and in the
 * lane dialog.
 * @param {{ own: boolean, watch: boolean, agentId: string, agentBox: string }} q
 */
async function laneConsole(ctx, q) {
  const { live, mock } = ctx
  const lc = await import('./monitoring-lane-console.mjs')
  if (mock) return lc.mockLaneConsole(q)
  const path = lc.laneConsolePath(q.own)
  if (!q.watch) return live(path + lc.laneConsoleQuery(q.agentId, q.agentBox))
  const body = JSON.stringify({ agent_id: q.agentId, agent_box: q.agentBox || '' })
  return live(path, { method: 'POST', headers: { 'content-type': 'application/json' }, body })
}

/**
 * Spec 160 3.4 (SPL-3888, row B5): GET /v1/view/file-streams, the
 * workspace's box file streams, for its owner or an admin (403 for anyone
 * else). The mock answers from monitoring-file-streams.mjs, which loads
 * only here and on the File streams page.
 */
async function getFileStreams(ctx) {
  const { live, mock } = ctx
  if (mock) {
    mockFileStreamsStaff('/v1/view/file-streams')
    return (await import('./monitoring-file-streams.mjs')).mockFileStreams()
  }
  return live('/v1/view/file-streams')
}

/**
 * Spec 160 3.4: GET /v1/view/file-streams/{id}/lines, one page of a stream's
 * lines, oldest first: after a seq, the newest before a seq, or the newest.
 * @param {string} id the stream id
 * @param {{ after?: number, before?: number, limit?: number }} [q]
 */
async function getFileStreamLines(ctx, id, q = {}) {
  const { live, mock } = ctx
  if (mock) {
    mockFileStreamsStaff(`/v1/view/file-streams/${encodeURIComponent(String(id))}/lines`)
    return (await import('./monitoring-file-streams.mjs')).mockFileStreamLines(String(id), q)
  }
  const p = new URLSearchParams()
  if (q.after !== undefined) p.set('after', String(q.after))
  if (q.before !== undefined) p.set('before', String(q.before))
  if (q.limit !== undefined) p.set('limit', String(q.limit))
  const qs = p.toString()
  return live(`/v1/view/file-streams/${encodeURIComponent(String(id))}/lines${qs ? '?' + qs : ''}`)
}

/**
 * Spec 160 3.8.3 (SPL-4695, row B12): the file globs typed in the page,
 * behind the read routes' gate (owner or admin of the workspace, else 403).
 *   'list'                       GET    /v1/view/file-streams/globs
 *   'add', {boxId, key, glob}    POST   /v1/file-streams/globs {box_id, key, glob}
 *   'remove', id                 DELETE /v1/file-streams/globs/{id}
 *   'audit', {before?, limit?}   GET    /v1/view/file-streams/globs/audit
 * Spec 160 3.10 (SPL-4979), a followed file out of the view, the same gate:
 *   'file_remove', id            DELETE /v1/file-streams/{id}
 *   'file_restore', id           POST   /v1/file-streams/{id}/restore
 * The mock answers from monitoring-file-streams.mjs with the hub's checks.
 */
async function fileStreamGlobs(ctx, op, arg) {
  const { live, mock } = ctx
  const fs = await import('./monitoring-file-streams.mjs')
  const a = /** @type {any} */ (arg || {})
  const body = op === 'add' ? JSON.stringify(fs.fileStreamGlobBody(a.boxId, a.key, a.glob)) : ''
  const id = op === 'remove' || op === 'file_remove' || op === 'file_restore' ? encodeURIComponent(String(arg || '')) : ''
  if (mock) {
    mockFileStreamsStaff(op === 'audit' ? '/v1/view/file-streams/globs/audit' : '/v1/view/file-streams/globs')
    if (op === 'list') return fs.mockFileStreamGlobs()
    if (op === 'add') return fs.mockAddFileStreamGlob(body)
    if (op === 'remove') return fs.mockRemoveFileStreamGlob(decodeURIComponent(id))
    if (op === 'file_remove') return fs.mockRemoveFileStream(decodeURIComponent(id))
    if (op === 'file_restore') return fs.mockRestoreFileStream(decodeURIComponent(id))
    if (op === 'audit') return fs.mockFileStreamGlobAudit(a)
    throw new Error('fileStreamGlobs: unknown op ' + op)
  }
  if (op === 'list') return live('/v1/view/file-streams/globs')
  if (op === 'add') return live('/v1/file-streams/globs', { method: 'POST', headers: { 'content-type': 'application/json' }, body })
  if (op === 'remove') return live('/v1/file-streams/globs/' + id, { method: 'DELETE' })
  if (op === 'file_remove') return live('/v1/file-streams/' + id, { method: 'DELETE' })
  if (op === 'file_restore') return live('/v1/file-streams/' + id + '/restore', { method: 'POST' })
  if (op === 'audit') return live('/v1/view/file-streams/globs/audit' + fs.fileStreamGlobAuditQuery(a))
  throw new Error('fileStreamGlobs: unknown op ' + op)
}

/**
 * Spec 162 3.2 (row B8, SPL-6766): a page of the Workspace log (GET
 * /v1/view/events, the workspace's owner or an admin, else 403
 * workspace.events) or the System log (GET /v1/operator/events, an admin of
 * the operator workspace, else 403 operator.workspaces), newest first;
 * `before` = the next_before of the page above. The mock answers from
 * event-log-scope.mjs behind the same gates.
 * @param {'workspace' | 'system'} scope
 * @param {{ limit?: number, before?: number }} [q]
 */
async function getLogEvents(ctx, scope, q = {}) {
  const { live, mock } = ctx
  const path = scope === 'system' ? '/v1/operator/events' : '/v1/view/events'
  if (mock) {
    mockLogGate(scope, path)
    return (await import('./event-log-scope.mjs')).mockLogPage(scope === 'system' ? 'system' : 'workspace', q)
  }
  const p = new URLSearchParams()
  if (Number(q.limit) > 0) p.set('limit', String(Math.trunc(Number(q.limit))))
  if (Number(q.before) > 0) p.set('before', String(Math.trunc(Number(q.before))))
  const qs = p.toString()
  return live(path + (qs ? '?' + qs : ''))
}

/**
 * Spec 162 3.2: POST .../events/delete {ids} (1..200) on the Workspace or
 * System log, the same gate as getLogEvents; answers {deleted: n} and the
 * hub writes one log.deleted row.
 * @param {'workspace' | 'system'} scope
 * @param {number[]} ids
 */
async function deleteLogEvents(ctx, scope, ids) {
  const { live, mock } = ctx
  const path = (scope === 'system' ? '/v1/operator/events' : '/v1/view/events') + '/delete'
  const list = (Array.isArray(ids) ? ids : []).map(Number)
  if (mock) {
    mockLogGate(scope, path)
    return (await import('./event-log-scope.mjs')).mockLogDelete(scope === 'system' ? 'system' : 'workspace', list)
  }
  return live(path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ ids: list }) })
}

/** The mock's gates of spec 162 3.2: an operator admin for System, a mock owner or admin for Workspace. */
function mockLogGate(scope, path) {
  if (scope === 'system') {
    mockOperatorList()
    return
  }
  const me = mockMeGet()
  if (!me || !['admin', 'biz_owner'].includes(me.role)) {
    throw mockRefused(path, Object.assign(new Error('only the workspace owner or an admin reads its log'), { status: 403, token: 'forbidden', permission: 'workspace.events' }))
  }
}

/**
 * The mock's gate of 3.4: a mock owner or admin (spool.mock.me), else the hub's 403, recorded for `path` (SPL-4453).
 * @param {string} path
 */
function mockFileStreamsStaff(path) {
  const me = mockMeGet()
  if (!me || !['admin', 'biz_owner'].includes(me.role)) {
    throw mockRefused(path, Object.assign(new Error('only the workspace owner or an admin reads file streams'), { status: 403, token: 'forbidden', permission: 'file_streams.staff' }))
  }
}

/**
 * The mock of spec 153 3.6: the mock fleet's lanes on this workspace's topics
 * (a title), no box name, for a mock owner or admin (spool.mock.me role
 * admin or biz_owner); anyone else gets the hub's 403.
 * @param {typeof import('./monitoring-lanes.mjs')} ml
 */
function mockOwnLanes(ml) {
  const me = mockMeGet()
  if (!me || !['admin', 'biz_owner'].includes(me.role)) {
    throw mockRefused('/v1/view/lanes', Object.assign(new Error('only the workspace owner or an admin sees its lanes'), { status: 403, token: 'forbidden', permission: 'workspace.lanes' }))
  }
  const store = { getItem: (k) => (k === ml.LANES_MOCK_OPERATOR_KEY ? '1' : globalThis.localStorage?.getItem(k) ?? null) }
  const all = ml.mockFleetLanes(store)
  return { ...all, lanes: all.lanes.filter((l) => l.topic_title).map((l) => ({ ...l, agent_box: '' })) }
}

/**
 * Spec 143 3.7 (SPL-2789): POST /v1/reporting/sql {query}, the Reporting SQL
 * tab's one call: a read-only query in this workspace, at most 2,000 rows
 * (403 admin_required for anyone but the workspace's owner or an admin; 400 names a refused
 * query's reason). The mock answers from reporting-sql.ts, which loads only
 * here and on the SQL page.
 */
async function reportingSql(ctx, query) {
  const { live, mock } = ctx
  if (mock) return (await import('./reporting-sql')).mockReportingSql(query)
  return live('/v1/reporting/sql', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ query: String(query || '') }),
  })
}

/** SPL-5433 step d: fleetPaid's worker-side live calls (hr_worker_rates*, hr_tax_card*, hr_payslip*), split out of fleetPaid to keep it short. */
const HR_WORKER_OPS = new Set(['hr_worker_rates', 'hr_worker_rates_set', 'hr_tax_cards', 'hr_tax_card_set', 'hr_tax_card_delete', 'hr_payslip_set', 'hr_payslip_delete'])
function fleetPaidHrWorker(live, json, op, a, b) {
  const enc = encodeURIComponent
  if (op === 'hr_worker_rates') return live('/v1/operator/hr-worker-rates?year=' + enc(a))
  if (op === 'hr_worker_rates_set' && b) return live('/v1/operator/hr-worker-rates/' + enc(a) + '/' + enc(b.kind), json('PUT', { bands: b.bands, source: b.source }))
  if (op === 'hr_tax_cards') return live('/v1/operator/hr-tax-cards?year=' + enc(a))
  if (op === 'hr_tax_card_set' && b) {
    return live('/v1/operator/hr-tax-cards/' + enc(b.person_id) + '/' + enc(a), json('PUT', { base_pct: b.base_pct, extra_pct: b.extra_pct, income_limit: b.income_limit, source: b.source }))
  }
  if (op === 'hr_tax_card_delete') return live('/v1/operator/hr-tax-cards/' + enc(b) + '/' + enc(a), { method: 'DELETE' })
  if (op === 'hr_payslip_set' && b) {
    const { person_id: pid, ...slip } = b
    return live('/v1/operator/hr-payslips/' + enc(a) + '/' + enc(pid), json('PUT', slip))
  }
  if (op === 'hr_payslip_delete' && b) return live('/v1/operator/hr-payslips/' + enc(a) + '/' + enc(b.person_id) + '?currency=' + enc(b.currency || 'EUR'), { method: 'DELETE' })
  throw new Error('fleetPaid: unknown op ' + op)
}

/**
 * Spec 140 3.8 (SPL-2567): the operator's paid items and the effective price
 * per token, one method so the initial client carries one stub name, not
 * five (ci_initial_gzip_kb sits at its ceiling). `op`:
 *   'list'                GET    /v1/operator/fleet-tokens/paid
 *   'create', body        POST   /v1/operator/fleet-tokens/paid
 *   'patch', id, body     PATCH  /v1/operator/fleet-tokens/paid/{id}
 *   'delete', id          DELETE /v1/operator/fleet-tokens/paid/{id}
 *   'effective'           GET    /v1/operator/fleet-tokens/effective (the hub's default range)
 *   'entries', type       GET    /v1/operator/cost-entries?type= (SPL-4382, Expenses)
 *   'entry_create', body  POST   /v1/operator/cost-entries
 *   'entry_delete', id    DELETE /v1/operator/cost-entries/{id}
 *   'entry_labels', id, b PATCH  /v1/operator/cost-entries/{id}/labels (SPL-5546)
 *   'hr_components'       GET    /v1/operator/hr-components (SPL-5433, the HR tab)
 *   'hr_people'           GET    /v1/operator/hr-people
 *   'hr_person_create', b POST   /v1/operator/hr-people
 *   'hr_period', month    GET    /v1/operator/cost-periods/{month}
 *   'hr_period_set', m, b POST   /v1/operator/cost-periods/{m}/{b.op} ({reason} on a reopen)
 *   'hr_rates', year      GET    /v1/operator/hr-rates?year= (SPL-5433 step c)
 *   'hr_rate_set', y, b   PUT    /v1/operator/hr-rates/{y}/{b.component} ({rate_pct, applies_to, source})
 *   'hr_rate_delete', y, c DELETE /v1/operator/hr-rates/{y}/{c}
 *   'hr_payroll', month   GET    /v1/operator/hr-payroll/{month}
 *   'hr_payroll_book', m  POST   /v1/operator/hr-payroll/{m}/book
 *   'hr_worker_rates', y  GET    /v1/operator/hr-worker-rates?year= (SPL-5433 step d)
 *   'hr_worker_rates_set', y, b PUT /v1/operator/hr-worker-rates/{y}/{b.kind} ({bands, source})
 *   'hr_tax_cards', y     GET    /v1/operator/hr-tax-cards?year=
 *   'hr_tax_card_set', y, b PUT  /v1/operator/hr-tax-cards/{b.person_id}/{y} ({base_pct, extra_pct, income_limit, source})
 *   'hr_tax_card_delete', y, p DELETE /v1/operator/hr-tax-cards/{p}/{y}
 *   'hr_payslip_set', m, b PUT   /v1/operator/hr-payslips/{m}/{b.person_id} ({currency, tyel_employee, ...})
 *   'hr_payslip_delete', m, b DELETE /v1/operator/hr-payslips/{m}/{b.person_id}?currency=
 *   'alloc', door, month  GET    /v1/<door>/cost-allocations?month= (SPL-5291)
 *   'alloc_put', door, b  PUT    /v1/<door>/cost-allocations
 * Operator admin only, as getFleetTokens; the alloc ops' door 'tenant' is a
 * customer workspace's admin (costs-allocation.md section 3). The mock
 * answers from monitoring-paid.mjs, cost-entries.mjs and cost-allocations.mjs,
 * which load only here and on their cards.
 */
async function fleetPaid(ctx, op, a, b) {
  const { live, mock } = ctx
  const base = '/v1/operator/fleet-tokens/paid'
  const one = (id) => base + '/' + encodeURIComponent(id)
  const json = (method, body) => ({ method, headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) })
  const entries = '/v1/operator/cost-entries'
  if (op.startsWith('invoice')) return fleetPaidInvoices(live, mock, op, a, b)
  if (op.startsWith('alloc')) {
    const door = a === 'tenant' ? 'tenant' : 'operator'
    if (mock) {
      const c = await import('./cost-allocations.mjs')
      if (op === 'alloc') return door === 'tenant' ? c.mockTenantCostAllocList(b) : c.mockCostAllocList(b)
      if (op === 'alloc_put') return door === 'tenant' ? c.mockTenantCostAllocPut(b) : c.mockCostAllocPut(b)
      throw new Error('fleetPaid: unknown op ' + op)
    }
    const path = '/v1/' + door + '/cost-allocations'
    if (op === 'alloc') return live(path + (b ? '?month=' + encodeURIComponent(b) : ''))
    if (op === 'alloc_put') return live(path, json('PUT', b))
    throw new Error('fleetPaid: unknown op ' + op)
  }
  if (op.startsWith('hr_')) {
    if (mock) {
      const h = await import('./hr-costs.mjs')
      const ops = { hr_components: () => h.mockHrComponents(), hr_people: () => h.mockHrPeople(), hr_person_create: () => h.mockHrPersonCreate(a), hr_period: () => h.mockHrPeriod(a), hr_period_set: () => h.mockHrPeriodSet(a, b && b.op, b && b.reason),
        hr_rates: () => h.mockHrRates(a), hr_rate_set: () => h.mockHrRateSet(a, b && b.component, b), hr_rate_delete: () => h.mockHrRateDelete(a, b),
        hr_payroll: () => h.mockHrPayroll(a), hr_payroll_book: () => h.mockHrPayrollBook(a),
        hr_worker_rates: () => h.mockHrWorkerRates(a), hr_worker_rates_set: () => h.mockHrWorkerRatesSet(a, b), hr_tax_cards: () => h.mockHrTaxCards(a),
        hr_tax_card_set: () => h.mockHrTaxCardSet(a, b), hr_tax_card_delete: () => h.mockHrTaxCardDelete(a, b),
        hr_payslip_set: () => h.mockHrPayslipSet(a, b), hr_payslip_delete: () => h.mockHrPayslipDelete(a, b) }
      if (!ops[op]) throw new Error('fleetPaid: unknown op ' + op)
      return ops[op]()
    }
    const period = '/v1/operator/cost-periods/' + encodeURIComponent(a)
    /* SPL-5546: a = the interface locale, the components' labels come in it */
    if (op === 'hr_components') return live('/v1/operator/hr-components' + (/^[a-z]{2}$/.test(String(a || '')) ? '?locale=' + a : ''))
    if (op === 'hr_people') return live('/v1/operator/hr-people')
    if (op === 'hr_person_create') return live('/v1/operator/hr-people', json('POST', a))
    if (op === 'hr_period') return live(period)
    if (op === 'hr_period_set' && b && (b.op === 'close' || b.op === 'reopen')) return live(period + '/' + b.op, json('POST', b.op === 'reopen' ? { reason: b.reason } : {}))
    const rate = (y, c) => '/v1/operator/hr-rates/' + encodeURIComponent(y) + '/' + encodeURIComponent(c)
    const payroll = '/v1/operator/hr-payroll/' + encodeURIComponent(a)
    if (op === 'hr_rates') return live('/v1/operator/hr-rates?year=' + encodeURIComponent(a))
    if (op === 'hr_rate_set' && b) return live(rate(a, b.component), json('PUT', { rate_pct: b.rate_pct, applies_to: b.applies_to, source: b.source }))
    if (op === 'hr_rate_delete') return live(rate(a, b), { method: 'DELETE' })
    if (op === 'hr_payroll') return live(payroll)
    if (op === 'hr_payroll_book') return live(payroll + '/book', json('POST', {}))
    if (HR_WORKER_OPS.has(op)) return fleetPaidHrWorker(live, json, op, a, b)
    throw new Error('fleetPaid: unknown op ' + op)
  }
  if (mock && op.startsWith('entr')) {
    const c = await import('./cost-entries.mjs')
    const ops = { entries: () => c.mockCostEntryList(a), entry_create: () => c.mockCostEntryCreate(a), entry_delete: () => c.mockCostEntryDelete(a), entry_labels: () => c.mockCostEntryLabels(a, b) }
    if (!ops[op]) throw new Error('fleetPaid: unknown op ' + op)
    return ops[op]()
  }
  if (mock) {
    const m = await import('./monitoring-paid.mjs')
    const ops = { list: () => m.mockPaidList(), create: () => m.mockPaidCreate(a), patch: () => m.mockPaidPatch(a, b), delete: () => m.mockPaidDelete(a), effective: () => m.mockPaidEffective() }
    if (!ops[op]) throw new Error('fleetPaid: unknown op ' + op)
    return ops[op]()
  }
  if (op === 'list') return live(base)
  if (op === 'create') return live(base, json('POST', a))
  if (op === 'patch') return live(one(a), json('PATCH', b))
  if (op === 'delete') return live(one(a), { method: 'DELETE' })
  if (op === 'effective') return live('/v1/operator/fleet-tokens/effective')
  if (op === 'entries') return live(entries + '?type=' + encodeURIComponent(a))
  if (op === 'entry_create') return live(entries, json('POST', a))
  if (op === 'entry_delete') return live(entries + '/' + encodeURIComponent(a), { method: 'DELETE' })
  if (op === 'entry_labels') return live(entries + '/' + encodeURIComponent(a) + '/labels', json('PATCH', b))
  throw new Error('fleetPaid: unknown op ' + op)
}

/**
 * Spec 123 5.4 (SPL-2199): GET /v1/tenant/fx/currencies, the codes the
 * costs' second currency may be ({default, currencies}), for the Settings ->
 * Appearance picker. Any signed-in member.
 */
async function getFxCurrencies(ctx) {
  const { live, mock } = ctx
  if (mock) return (await import('./tenant-costs.mjs')).mockFxCurrencies()
  return live('/v1/tenant/fx/currencies')
}

/** PATCH /v1/operator/fleet-load. A JSON null resets that field to the default. */
async function patchFleetLoad(ctx, patch = {}) {
  const { live, mock } = ctx
  if (mock) return mockFleetWrite(patch)
  return live('/v1/operator/fleet-load', {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(patch),
  })
}

/**
 * Topic e1f8f797: the topics / messages that the visible bodies link, as
 * preview cards resolved by the hub as this reader (view-v1 section 4.7,
 * POST /v1/view/previews). The mock answers from every mock row.
 */
async function previewLinks(ctx, ids) {
  const { live, mock, state } = ctx
  if (mock) return mockPreviews([...state.messages, ...(state.archived || [])], ids)
  return live('/v1/view/previews', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ ids }),
  })
}

/**
 * Spec 074 T008: the operator console. GET/POST /v1/operator/workspaces,
 * PATCH/DELETE /v1/operator/workspaces/{id}; 403 operator.workspaces for
 * anyone but an admin of the operator workspace. The mock answers that 403
 * unless the e2e opted in (spool.mock.operator_admin).
 */
async function listOperatorWorkspaces(ctx) {
  const { live, mock } = ctx
  if (mock) return mockOperatorList()
  return live('/v1/operator/workspaces')
}

async function createOperatorWorkspace(ctx, body = {}) {
  const { live, mock } = ctx
  if (mock) return mockOperatorCreate(body)
  return live('/v1/operator/workspaces', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

/** PATCH: { suspended: true } suspends, { suspended: false } resumes (and un-archives). */
async function patchOperatorWorkspace(ctx, id, patch = {}) {
  const { live, mock } = ctx
  if (mock) return mockOperatorPatch(id, patch)
  return live('/v1/operator/workspaces/' + encodeURIComponent(id), {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(patch),
  })
}

/** DELETE is soft on the hub: suspend + archive; nothing is purged. */
async function archiveOperatorWorkspace(ctx, id) {
  const { live, mock } = ctx
  if (mock) return mockOperatorArchive(id)
  return live('/v1/operator/workspaces/' + encodeURIComponent(id), { method: 'DELETE' })
}

/** Spec 158 V1: GET /v1/operator/workspaces/{id}/readiness. The pane reads it per row. */
async function operatorReadiness(ctx, id) {
  const { live, mock } = ctx
  if (mock) return mockOperatorReadiness(id)
  return live('/v1/operator/workspaces/' + encodeURIComponent(id) + '/readiness')
}

/**
 * Spec 147 (SPL-2676): per-workspace agent caps by vendor.
 *   'tenant'         GET /v1/tenant/agent-caps (any member: caps, live, can_edit)
 *   'get', id        GET /v1/operator/workspaces/{id}/agent-caps
 *   'put', id, body  PUT /v1/operator/workspaces/{id}/agent-caps ({caps: {vendor: n | null}})
 * The operator routes are 403 operator.workspaces for anyone but an admin of
 * the operator workspace. The mock loads with the call (utils/agent-caps.mjs).
 */
async function agentCaps(ctx, op, id, body) {
  const { live, mock } = ctx
  if (mock) {
    const m = await import('./agent-caps.mjs')
    if (op === 'tenant') return m.mockTenantAgentCaps()
    if (op === 'get') return m.mockOperatorAgentCaps(id)
    if (op === 'put') return m.mockOperatorPutAgentCaps(id, body)
    throw new Error('agentCaps: unknown op ' + op)
  }
  if (op === 'tenant') return live('/v1/tenant/agent-caps')
  const path = '/v1/operator/workspaces/' + encodeURIComponent(id) + '/agent-caps'
  if (op === 'get') return live(path)
  if (op === 'put') {
    return live(path, { method: 'PUT', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) })
  }
  throw new Error('agentCaps: unknown op ' + op)
}

/**
 * Spec 127 4.3 / spec 159 T7: the workspace's own agent vendor keys, write only.
 *   'list'                GET    /v1/vendor-keys
 *   'put', kind, body     PUT    /v1/vendor-keys/{kind} ({key, base_url?})
 *   'delete', kind        DELETE /v1/vendor-keys/{kind}
 *   'retry', kind         POST   /v1/vendor-keys/{kind}/retry (an exhausted key, spec 159 9)
 * vendor_keys.manage on every route. The mock loads with the call
 * (utils/vendor-keys.mjs) and keeps last4 only.
 */
async function vendorKeys(ctx, op, kind, body) {
  const { live, mock } = ctx
  if (mock) {
    const m = await import('./vendor-keys.mjs')
    if (op === 'list') {
      mockRecord403('vendor_keys.manage', '/v1/vendor-keys')
      return m.mockVendorKeys()
    }
    if (op === 'put') return m.mockPutVendorKey(kind, body)
    if (op === 'delete') return m.mockDeleteVendorKey(kind)
    if (op === 'retry') return m.mockRetryVendorKey(kind)
    throw new Error('vendorKeys: unknown op ' + op)
  }
  if (op === 'list') return live('/v1/vendor-keys')
  const path = '/v1/vendor-keys/' + encodeURIComponent(kind)
  if (op === 'put') {
    return live(path, { method: 'PUT', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) })
  }
  if (op === 'delete') return live(path, { method: 'DELETE' })
  if (op === 'retry') return live(path + '/retry', { method: 'POST' })
  throw new Error('vendorKeys: unknown op ' + op)
}

/**
 * Spec 181 B11: the web-UI sign-in relay to the CLI's login on the
 * workspace's private VM (utils/signin-relay.mjs).
 *   'start', null, {kind}   POST   /v1/signin-relay
 *   'get', id               GET    /v1/signin-relay/{relay}
 *   'input', id, {input}    POST   /v1/signin-relay/{relay}/input
 *   'end', id               DELETE /v1/signin-relay/{relay}
 */
async function signinRelay(ctx, op, id, body) {
  const { live, mock } = ctx
  if (mock) {
    const m = await import('./signin-relay.mjs')
    return m.mockSigninRelay(op, id, body)
  }
  const json = (method, path, b) => live(path, { method, headers: { 'content-type': 'application/json' }, body: JSON.stringify(b) })
  if (op === 'start') return json('POST', '/v1/signin-relay', body)
  const path = '/v1/signin-relay/' + encodeURIComponent(id)
  if (op === 'get') return live(path)
  if (op === 'input') return json('POST', path + '/input', body)
  if (op === 'end') return live(path, { method: 'DELETE' })
  throw new Error('signinRelay: unknown op ' + op)
}

/**
 * Spec 192 row L6: the AI vendors section (utils/vendor-logins.mjs).
 *   'list'                  GET  /v1/vendor-logins
 *   'op', kind, {op, box?}  POST /v1/vendor-logins/{kind}
 *   'label', acct, {name}   PUT  /v1/vendor-logins/labels/{account_label}
 * vendor_logins.manage on every route. The mock switch is the relay's.
 */
async function vendorLogins(ctx, op, kind, body) {
  const { live, mock } = ctx
  if (mock) {
    const m = await import('./vendor-logins.mjs')
    const r = await import('./signin-relay.mjs')
    if (op === 'list') mockRecord403('vendor_logins.manage', '/v1/vendor-logins')
    return m.mockVendorLogins(op, kind, body, r.mockKindsOn())
  }
  const json = (method, path, b) => live(path, { method, headers: { 'content-type': 'application/json' }, body: JSON.stringify(b) })
  if (op === 'list') return live('/v1/vendor-logins')
  if (op === 'op') return json('POST', '/v1/vendor-logins/' + encodeURIComponent(kind), body)
  if (op === 'label') return json('PUT', '/v1/vendor-logins/labels/' + encodeURIComponent(kind), body)
  throw new Error('vendorLogins: unknown op ' + op)
}

/**
 * SPL-9190, spec 192 row L9: the Token limits section (utils/vendor-limits.mjs).
 *   GET /v1/vendor-limits, vendor_logins.manage
 */
async function vendorLimits(ctx) {
  const { live, mock } = ctx
  if (mock) {
    mockRecord403('vendor_logins.manage', '/v1/vendor-limits')
    return (await import('./vendor-limits.mjs')).mockVendorLimits()
  }
  return live('/v1/vendor-limits')
}

/* the mock's uploaded bytes, per client (ctx) */
const mockBlobs = new WeakMap()
const blobsOf = (ctx) => {
  let m = mockBlobs.get(ctx)
  if (!m) mockBlobs.set(ctx, (m = new Map()))
  return m
}

/**
 * Upload one browser File / Blob (003 http-v1 §3: raw bytes, Bearer upload
 * token) -> { file_id, sha256, bytes }. Mock keeps the bytes in memory.
 * Lazy (SPL-2115): no first screen uploads.
 */
async function uploadFile(ctx, file, uploadToken = '') {
  /* SPL-2285: the POST, its stall limit and the e2e hook load with the upload, never with `/` (ci_home_gzip_kb) */
  return (await import('./upload-fail.mjs')).postFile(ctx, file, uploadToken, blobsOf(ctx))
}

/**
 * Download bytes for a blob file_id (mock: the in-memory copy). The hub
 * wants a caller credential (017 FR-SEC-002): the member session cookie,
 * so the view door's credentials ('include' in the `session` door).
 */
async function downloadFile(ctx, fileId) {
  const { mock, root, conn, hubFetch } = ctx
  const id = String(fileId || '')
  if (mock) {
    const b = blobsOf(ctx).get(id)
    if (!b) throw Object.assign(new Error('not in mock store'), { status: 404 })
    return b.arrayBuffer()
  }
  const res = await hubFetch(`${root}/v1/files/${encodeURIComponent(id)}`, { credentials: credentialsFor(conn.door) })
  if (!res.ok) throw Object.assign(new Error(`spool ${res.status} /v1/files`), { status: res.status })
  return res.arrayBuffer()
}

/* p21-01: the request ids and new task ids the three below mint */
function uuid() {
  if (typeof crypto !== 'undefined' && crypto.randomUUID) return crypto.randomUUID()
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0
    const v = c === 'x' ? r : (r & 0x3) | 0x8
    return v.toString(16)
  })
}

/**
 * p21-01, send over the WUI socket (wui-live-ws §4). Post into a channel
 * (`channel`), a DM (`peer`, no channel) or an existing topic (`task_id`); a
 * new post starts a new task. `parent_task_id` links a CHILD task
 * (channels-v1 §0), it does not topic a reply. Live: one wui-live-ws §4
 * `send` frame via the injected sender; resolves with the
 * flat message plus the ack's cursor / received_at.
 */
async function sendMessage(ctx, { channel, peer, text, task_id, parent_task_id, is_parent, files, from, msg_id, mc_id, forward_of } = {}) {
  const { mock, conn } = ctx
  if (forward_of) return forwardMessage(ctx, { channel, task_id, msg_id, forward_of, from })
  const parsed = parseMention(text)
  const peerId = peer ? String(peer).split('@')[0] : ''
  const to = peer ? peerId : parsed.to
  /* specs/058: the DM peer's box, or the one a leading @ID@box named */
  const toBox = peer ? (String(peer).includes('@') ? String(peer).split('@')[1] : undefined) : parsed.toBox
  const kind = 'note' /* owner 2026-09-26 (topic 1a9a8a84): a person's post is a note; re-type it from the card's kind badge */
  const body = peer ? String(text || '') : parsed.body
  if (mock) return (await ctx.answers()).mockSendMessage(ctx.state, { channel, task_id, parent_task_id, is_parent, files, msg_id, mc_id, to, toBox, kind, body }, uuid)
  const { send } = conn
  if (typeof send !== 'function') {
    throw Object.assign(new Error('live send needs the WUI socket (setSender)'), { status: 0, token: 'no_socket' })
  }
  const frame = { task_id: task_id || uuid(), kind, body, files: files || [] }
  if (msg_id) frame.msg_id = msg_id
  /* spec 186 7.1.1: one copy of a multicast; the same mc_id on every copy */
  if (mc_id) frame.mc_id = String(mc_id)
  if (to && to !== '@channel') frame.to = to
  // specs/058: a DM peer is <ID>@<box>; the box pins the route, because the
  // reserved ids CLE-001..003 run on every box (a bare id would be ambiguous_to_box).
  if (frame.to && toBox) frame.to_box = toBox
  if (channel) frame.channel = String(channel)
  if (parent_task_id) frame.parent_task_id = String(parent_task_id)
  if (is_parent === 0 || is_parent === 1) frame.is_parent = is_parent
  const ack = (await send(frame)) || {}
  return {
    v: 1,
    msg_id: ack.msg_id || msg_id || '',
    task_id: ack.task_id || frame.task_id,
    ts: ack.received_at || new Date().toISOString(),
    from: from || '',
    from_box: 'box-wui',
    to: frame.to || 'ALL-0',
    to_box: 'box-wui',
    kind,
    body,
    files: frame.files,
    channel: frame.channel || null,
    parent_task_id: frame.parent_task_id || null,
    ...(frame.is_parent === 0 || frame.is_parent === 1 ? { is_parent: frame.is_parent } : {}),
    cursor: ack.cursor,
    received_at: ack.received_at,
  }
}

/**
 * Spec 185 7.1.1 (row F3): forward the card `forward_of` into the EXISTING
 * topic `task_id`. The frame carries no body, files, `to`, `to_box` or
 * `mc_id`: the hub copies the source's body and files and routes the reply
 * as any reply in that topic. `channel` is the target topic's (absent for a
 * DM topic). Resolves with the stored copy (mock) or the ack's row (live).
 */
async function forwardMessage(ctx, { channel, task_id, msg_id, forward_of, from }) {
  const { mock, conn } = ctx
  const frame = { task_id: String(task_id || ''), forward_of: String(forward_of), is_parent: 0 }
  if (msg_id) frame.msg_id = String(msg_id)
  if (channel) frame.channel = String(channel)
  if (mock) return (await ctx.answers()).mockSendMessage(ctx.state, { ...frame, msg_id: frame.msg_id, kind: 'note' }, uuid)
  if (typeof conn.send !== 'function') {
    throw Object.assign(new Error('live send needs the WUI socket (setSender)'), { status: 0, token: 'no_socket' })
  }
  const ack = (await conn.send(frame)) || {}
  return {
    v: 1,
    msg_id: ack.msg_id || frame.msg_id || '',
    task_id: ack.task_id || frame.task_id,
    ts: ack.received_at || new Date().toISOString(),
    from: from || '',
    from_box: 'box-wui',
    to: 'ALL-0',
    to_box: 'box-wui',
    kind: 'note',
    body: '',
    files: [],
    channel: frame.channel || null,
    parent_task_id: null,
    is_parent: 0,
    cursor: ack.cursor,
    received_at: ack.received_at,
  }
}

/**
 * Spec 186 7.1.2 (row M3): the select phase's resolver. `topic_select`
 * names the ticked task ids and the title patterns exactly as typed; the hub
 * alone trims, compiles (RE2) and matches them and answers `topic_selected`
 * with the explicit topics. The WUI never evaluates a pattern (4.2). The mock
 * resolves the frame in its own code (spool-client-mock.mjs), standing in for
 * the hub; live, the socket's request half answers it (setRequester).
 */
async function topicSelect(ctx, { req_id, action, task_ids = [], patterns = [] } = {}) {
  const { mock, conn } = ctx
  const frame = { type: 'topic_select', req_id: String(req_id || uuid()), action: String(action || ''), task_ids: [...task_ids], patterns: [...patterns] }
  if (mock) return (await ctx.answers()).mockTopicSelect(ctx.state, frame)
  if (typeof conn.request !== 'function') {
    throw Object.assign(new Error('topic_select needs the WUI socket (setRequester)'), { status: 0, token: 'no_socket' })
  }
  return conn.request(frame)
}

/** spec 186 7.1.2: `multicast_check`, the dry run of one copy per task id; answers `multicast_checked` (never a pattern) */
async function multicastCheck(ctx, { req_id, task_ids = [], files = [], body = '' } = {}) {
  const { mock, conn } = ctx
  const frame = { type: 'multicast_check', req_id: String(req_id || uuid()), task_ids: [...task_ids], files: [...files], body: String(body) }
  if (mock) return (await ctx.answers()).mockMulticastCheck(ctx.state, frame)
  if (typeof conn.request !== 'function') {
    throw Object.assign(new Error('multicast_check needs the WUI socket (setRequester)'), { status: 0, token: 'no_socket' })
  }
  return conn.request(frame)
}

export const lazySpoolMethods = {
  sendMessage,
  topicSelect,
  multicastCheck,
  lookupIds,
  uploadFile,
  downloadFile,
  previewLinks,
  listFlow,
  markFlow,
  setChannelOrder,
  removeMember,
  listTenantUsers,
  inviteTenantUser,
  setTenantUserRoles,
  removeTenantUser,
  resetTenantUserPassword,
  auditClones,
  memberActivity,
  revokeTenantInvite,
  patchTenantUser,
  getTenantSettings,
  patchTenantSettings,
  getAgentSplit,
  getAgentModelReadings,
  patchAgentSplit,
  getTakeoverLadder,
  putTakeoverLadder,
  listAgentSenders,
  getBoxLock,
  createBoxLock,
  putAgentSenders,
  dropAgentSenders,
  getMarketingSwitch,
  patchMarketingSwitch,
  listMarketingPosts,
  publishMarketingPost,
  getMarketingShareLinks,
  manualPublishMarketingPost,
  listMarketingDrafts,
  createMarketingDraft,
  updateMarketingDraft,
  deleteMarketingDraft,
  publishMarketingDraft,
  listMetaPages,
  listMarketingChannels,
  connectFacebook,
  listXAccounts,
  connectX,
  listLinkedInPages,
  connectLinkedInPage,
  disconnectMarketingChannel,
  mintJoinToken,
  mintMyBox,
  listMyBox,
  revokeMyBox,
  listJoinTokens,
  revokeJoinToken,
  revokeSeat,
  listEmbeds,
  createEmbed,
  patchEmbed,
  newEmbedKey,
  listTenantChannels,
  setTenantChannelNoFallback,
  archiveTenantChannel,
  getPerfSummary,
  boxStats,
  refreshBoxStats,
  getFleetLoad,
  patchFleetLoad,
  getTenantCosts,
  getTenantCostsProject,
  getCloudCostDays,
  getFleetTokens,
  getFleetLanes,
  getFleetRoster,
  laneConsole,
  getFileStreams,
  getFileStreamLines,
  getLogEvents,
  deleteLogEvents,
  fileStreamGlobs,
  reportingSql,
  getFxCurrencies,
  fleetPaid,
  agentCaps,
  vendorKeys,
  signinRelay,
  vendorLogins,
  vendorLimits,
  listOperatorWorkspaces,
  createOperatorWorkspace,
  patchOperatorWorkspace,
  archiveOperatorWorkspace,
  operatorReadiness,
  editMessage,
  deleteMessage,
  mergeMessage,
  removeAttachment,
  archiveTopic: archiveTopicAndTell,
  setTopicPaused,
  setTopicPriority,
  setFleetAskPriority,
  setTopicFree,
  closeTopic,
  listTopicLoops,
  addTopicLoop,
  editTopicLoop,
  deleteTopicLoop,
  orderTopicLoops,
  listTopicLoopRuns,
  onMockTopicLoops,
  listTopicTags,
  addTopicTag,
  removeTopicTag,
  listTaggedMessages,
  topicSize,
  deleteTopic,
  moveTopic,
  moveMessage,
  mergeTopic,
  mergeUndo,
  promoteTopic,
  promoteUndo,
  moveInfo,
  listArchived,
  setMessageKind,
  makeBlockerIssue,
  setReaction,
  createChannel,
  listChannelMembers,
  addChannelMember,
  addChannelInvitee,
  addChannelInviteById,
  addChannelAgent,
  removeChannelMember,
  removeChannelAgent,
  setMembersOpenInvite,
  setChannelAIAgents,
  deleteChannel,
  archiveChannel,
  unarchiveChannel,
  listIssues,
  getIssue,
  getIssueHistory,
  getIssueComments,
  createIssue,
  updateIssue,
  deleteIssue,
  archiveIssue,
  unarchiveIssue,
  markIssueOpened,
  linkIssueDiscussion,
  unlinkIssueDiscussion,
  createIssueLabel,
  tasks,
  views,
  listPins,
  getChannelBoxPins,
  setChannelBoxPins,
  getTopicBoxPins,
  setTopicBoxPins,
  channelWorkspaceMoveProbe,
  channelWorkspaceMovePlan,
  channelWorkspaceMoveConfirm,
  channelMoveStatus,
}

/* spec 164 row B6 (SPL-5560): a channel's box pins (hub routes of row B2).
   No pin = the channel runs on any box of the workspace. */

/**
 * GET /v1/pins: the workspace's active box pins, { pins: [{ box_id, pubkey }] }.
 * The hub serves it only to the WS upload token (tokenTenant), never to the
 * view token, so the caller passes useLive().freshUploadToken().
 */
async function listPins(ctx, uploadToken) {
  const { live, mock, tenantMock } = ctx
  if (mock) return (await tenantMock()).pins()
  const tok = String(uploadToken || '')
  return live('/v1/pins', tok ? { headers: { authorization: `Bearer ${tok}` } } : undefined)
}

/** GET /v1/channels/{ch}/box-pins → { channel, box_pins, is_pinned }; box_pins [] = any box. */
async function getChannelBoxPins(ctx, channel) {
  const { live, mock, tenantMock } = ctx
  const ch = String(channel || '')
  if (mock) {
    const answers = await ctx.answers()
    answers.mockCountPinRead('channel ' + ch)
    return answers.mockChannelBoxPins(ch, await tenantMock())
  }
  return live(`/v1/channels/${encodeURIComponent(ch)}/box-pins`)
}

/**
 * PUT /v1/channels/{ch}/box-pins { box_pins } (tenant.settings); [] clears
 * the pin. The hub refuses a default channel (400 channel_default_unpinnable)
 * and a box not pinned to the workspace (400 unknown_box).
 */
async function setChannelBoxPins(ctx, channel, boxes) {
  const { live, mock, tenantMock } = ctx
  const ch = String(channel || '')
  const body = { box_pins: (Array.isArray(boxes) ? boxes : []).map((b) => String(b)) }
  if (mock) {
    const me = mockMeGet()
    if (me && !me.permissions.includes('tenant.settings')) {
      throw Object.assign(new Error('only a workspace admin pins a channel to boxes'), { status: 403, token: 'forbidden', permission: 'tenant.settings' })
    }
    return (await tenantMock()).setChannelBoxPins(ch, body.box_pins)
  }
  return live(`/v1/channels/${encodeURIComponent(ch)}/box-pins`, {
    method: 'PUT',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

/**
 * GET /v1/topics/{id}/box-pins (spec 164 11.3) → { task_id, channel, box_pins,
 * is_pinned, channel_box_pins, effective }; box_pins [] = the channel's list.
 */
async function getTopicBoxPins(ctx, taskId) {
  const id = String(taskId || '')
  if (ctx.mock) {
    const answers = await ctx.answers()
    answers.mockCountPinRead('topic ' + id)
    return answers.mockTopicBoxPins(ctx.state, id, await ctx.tenantMock())
  }
  return ctx.live(`/v1/topics/${encodeURIComponent(id)}/box-pins`)
}

/**
 * PUT /v1/topics/{id}/box-pins { box_pins } (tenant.settings); [] clears the
 * pin. Refused: 404 unknown_topic, 403 forbidden, 400 unknown_box, 400
 * topic_box_outside_channel.
 */
async function setTopicBoxPins(ctx, taskId, boxes) {
  const id = String(taskId || '')
  const body = { box_pins: (Array.isArray(boxes) ? boxes : []).map((b) => String(b)) }
  if (ctx.mock) return (await ctx.answers()).mockSetTopicBoxPins(ctx.state, id, body.box_pins, await ctx.tenantMock(), mockMeGet())
  return ctx.live(`/v1/topics/${encodeURIComponent(id)}/box-pins`, { method: 'PUT', headers: JSON_HEAD, body: JSON.stringify(body) })
}

/**
 * Spec 169 8.5.2 (row T18): GET /v1/channels/{ch}/workspace-move, the probe of
 * the channel row's Move to workspace item (hub route of row T14). 200
 * { allowed: true, targets: [{ slug, name }] } to the operator workspace's biz
 * owner; 403 / 400 to anyone else and on a default channel. The mock offers
 * no move unless the e2e wrote its fixture (T19).
 */
async function channelWorkspaceMoveProbe(ctx, channel) {
  const { live, mock } = ctx
  if (mock) return (await moveMock()).mockMoveProbe()
  return live(`/v1/channels/${encodeURIComponent(String(channel || ''))}/workspace-move`)
}

/* spec 169 T19: the mock answers only an e2e that wrote its fixture
   (channel-workspace-move.mjs, MOVE_MOCK_KEY); else the hub's 403 */
const moveMock = () => import('./channel-workspace-move.mjs')
const movePath = (channel) => `/v1/channels/${encodeURIComponent(String(channel || ''))}/workspace-move`

/**
 * Spec 169 8.5.4 (row T19): POST .../workspace-move/plan, body
 * { dst, keep, keep_emails, leave_hours }: the plan with .blocked (T14).
 */
async function channelWorkspaceMovePlan(ctx, channel, body) {
  const { live, mock } = ctx
  if (mock) return (await moveMock()).mockMovePlan(body)
  return live(movePath(channel) + '/plan', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

/**
 * Spec 169 8.5.5 (row T19): POST .../workspace-move, the confirm: the hub
 * writes the person's GO and runs P1 (T15). 200 { move_id, topic }; 409
 * move_blocked, 409 move_open (its detail names the open move id).
 */
async function channelWorkspaceMoveConfirm(ctx, channel, body) {
  const { live, mock } = ctx
  if (mock) return (await moveMock()).mockMoveConfirm(body)
  return live(movePath(channel), {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

/**
 * Spec 169 8.5.6 (row T19): GET /v1/channel-moves/{move_id}, where a move
 * stands (T17). 404 unknown_move to anyone but the operator workspace's biz
 * owner, and for a journal the page's workspace does not hold.
 */
async function channelMoveStatus(ctx, moveId) {
  const { live, mock } = ctx
  if (mock) return (await moveMock()).mockMoveStatus(moveId)
  return live(`/v1/channel-moves/${encodeURIComponent(String(moveId || ''))}`)
}
