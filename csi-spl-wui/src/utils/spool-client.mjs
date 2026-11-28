import { noteError } from '../composables/errorJournal.mjs'
import { isAbortError } from '../composables/apiHealth.mjs'
import { parseMention } from './channel-feed-core.mjs'
import { dmPointerRows } from './dm-pointer.mjs'
import {
  channelReadQuery,
  channelsFromView,
  normalizeTopicRow,
  normalizeViewMessage,
  rosterFromView,
} from './view-api-core.mjs'
import { storageGetJson } from './prefs.mjs'
import { MOCK_CHANNEL_ORDER_KEY, normalizeChannelOrder } from './channel-order.mjs'
import { noteLastData } from './last-data-core.mjs'
import { isOffline, offlineError } from './offline-queue.mjs'

/**
 * P3-30: the client methods that live in spool-client-lazy.mjs (writers,
 * admin, issues - no first screen calls one). Each is a stub here that loads
 * that chunk on its first call; the names match that module's one export.
 */
const LAZY_METHODS = [
  'lookupIds',
  'uploadFile',
  'downloadFile',
  'previewLinks',
  'setChannelOrder',
  'removeMember',
  'listTenantUsers',
  'inviteTenantUser',
  'setTenantUserRoles',
  'removeTenantUser',
  'resetTenantUserPassword',
  'auditClones',
  'memberActivity',
  'revokeTenantInvite',
  'patchTenantUser',
  'getTenantSettings',
  'patchTenantSettings',
  'getAgentSplit',
  'getAgentModelReadings',
  'patchAgentSplit',
  'getTakeoverLadder',
  'putTakeoverLadder',
  'listAgentSenders',
  'getBoxLock',
  'createBoxLock',
  'putAgentSenders',
  'dropAgentSenders',
  'getMarketingSwitch',
  'patchMarketingSwitch',
  'listMarketingPosts',
  'publishMarketingPost',
  'getMarketingShareLinks',
  'manualPublishMarketingPost',
  'listMarketingDrafts',
  'createMarketingDraft',
  'updateMarketingDraft',
  'deleteMarketingDraft',
  'publishMarketingDraft',
  'listMetaPages',
  'listMarketingChannels',
  'connectFacebook',
  'listXAccounts',
  'connectX',
  'listLinkedInPages',
  'connectLinkedInPage',
  'disconnectMarketingChannel',
  'mintJoinToken',
  'listJoinTokens',
  'revokeJoinToken',
  'revokeSeat',
  'listEmbeds',
  'createEmbed',
  'patchEmbed',
  'newEmbedKey',
  'listTenantChannels',
  'setTenantChannelNoFallback',
  'archiveTenantChannel',
  'getPerfSummary',
  'boxStats',
  'getFleetLoad',
  'getTenantCosts',
  'getTenantCostsProject',
  'getCloudCostDays',
  'getFleetTokens',
  'getFleetLanes',
  'getFleetRoster',
  'laneConsole',
  'getFileStreams',
  'getFileStreamLines',
  'getLogEvents',
  'deleteLogEvents',
  'fileStreamGlobs',
  'reportingSql',
  'getFxCurrencies',
  'fleetPaid',
  'patchFleetLoad',
  'listOperatorWorkspaces',
  'createOperatorWorkspace',
  'patchOperatorWorkspace',
  'archiveOperatorWorkspace',
  'operatorReadiness',
  'agentCaps',
  'vendorKeys',
  'signinRelay',
  'editMessage',
  'deleteMessage',
  'mergeMessage',
  'removeAttachment',
  'archiveTopic',
  'listTopicLoops',
  'addTopicLoop',
  'editTopicLoop',
  'deleteTopicLoop',
  'orderTopicLoops',
  'onMockTopicLoops',
  'topicSize',
  'deleteTopic',
  'moveTopic',
  'moveMessage',
  'mergeTopic',
  'mergeUndo',
  'promoteTopic',
  'promoteUndo',
  'moveInfo',
  'listArchived',
  'setMessageKind',
  'makeBlockerIssue',
  'setReaction',
  'createChannel',
  'listChannelMembers',
  'addChannelMember',
  'addChannelInvitee',
  'addChannelInviteById',
  'addChannelAgent',
  'removeChannelMember',
  'removeChannelAgent',
  'setMembersOpenInvite',
  'setChannelAIAgents',
  'deleteChannel',
  'archiveChannel',
  'unarchiveChannel',
  'listIssues',
  'getIssue',
  'getIssueHistory',
  'createIssue',
  'updateIssue',
  'deleteIssue',
  'archiveIssue',
  'unarchiveIssue',
  'markIssueOpened',
  'linkIssueDiscussion',
  'unlinkIssueDiscussion',
  'createIssueLabel',
  'listFlow',
  'markFlow',
  'listPins',
  'getChannelBoxPins',
  'setChannelBoxPins',
  'channelWorkspaceMoveProbe',
  'channelWorkspaceMovePlan',
  'channelWorkspaceMoveConfirm',
  'channelMoveStatus',
]

function uuid() {
  if (typeof crypto !== 'undefined' && crypto.randomUUID) return crypto.randomUUID()
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0
    const v = c === 'x' ? r : (r & 0x3) | 0x8
    return v.toString(16)
  })
}

export async function sha256Hex(buf) {
  const d = await globalThis.crypto.subtle.digest('SHA-256', buf)
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('')
}

/**
 * fetch credentials for a view door (view-v1 §2, 010 FR-009): the `session`
 * door rides the sign-in cookie, so it needs 'include' (credentialed CORS,
 * OQ-A1); `off` / `token` send no cookies (the token is a header).
 */
export function credentialsFor(door) {
  return door === 'session' ? 'include' : 'omit'
}

/**
 * Per-topic reads listMessages keeps in flight. The api host speaks HTTP/2,
 * so this is the client's own cap, not the browser's: at 6 a 20-topic page
 * went out in four serial waves (~70-100 ms each on dev).
 */
export const TOPIC_READS_IN_FLIGHT = 10

/** view-v1 §4.3 v0.6.1: the largest `per_topic` the hub accepts (hub/view.go perTopicMax). */
export const PER_TOPIC_MAX = 50

/**
 * spec 109 T004: how long after the client is made a settled roster or
 * topic-list read is reused (live). The prd first screen (W1) is ~5 s.
 */
export const FIRST_SCREEN_MS = 10000

/** The reads kept for the first screen: the roster and the topic list (not one topic). */
const FIRST_SCREEN_READ = /^\/v1\/view\/(roster$|topics\?)/

/*
 * perf round 5 P5-10 (SPL-1740): the reads that send back the ETag they
 * hold. The hub answers an unchanged GET /v1/view/channels 304 after one
 * stamp read, before any data read (hub view_stamp.go), but on prd 24 h no
 * conditional read ever reached it. The client now holds the tag and the
 * body of its last 200 per path and sends If-None-Match itself; a 304 hands
 * back a copy of the held body. The hub exposes ETag and allows the header.
 */
const VALIDATED_READ = /^\/v1\/view\/channels(\?|$)/
/** Held channels reads (one per read= mark set), oldest dropped first. */
const VALIDATED_MAX = 8
/** An entity tag as the hub sends it: W/"..." or "...". */
const ETAG_RE = /^(W\/)?"[^"]*"$/

/** One client's held validators (P5-10): path -> { tag, body } of its last 200. */
function heldValidators() {
  const held = new Map()
  return {
    /** The held entry of a conditional read, its tag set on headers; else null. */
    ask(opts, path, headers) {
      const method = String((opts && opts.method) || 'GET').toUpperCase()
      const h = method === 'GET' && VALIDATED_READ.test(path) ? held.get(path) : null
      if (h) headers['if-none-match'] = h.tag
      return h || null
    },
    /** Keeps a 200's tag and a copy of its body; returns the body. */
    keep(path, res, body) {
      if (!VALIDATED_READ.test(path)) return body
      const tag = String(res.headers.get('etag') || '').trim()
      held.delete(path)
      if (ETAG_RE.test(tag)) held.set(path, { tag, body: cloneBody(body) })
      while (held.size > VALIDATED_MAX) held.delete(held.keys().next().value)
      return body
    },
  }
}

/** The Error a hub answer that is not ok throws: status, token, detail, ... */
async function hubError(res, path) {
  let token = ''
  let detail = ''
  let permission = ''
  let pos
  let bad = ''
  let movedTo = ''
  try {
    const body = await res.json()
    token = (body && body.error) || ''
    detail = (body && body.detail) || ''
    if (body && typeof body.permission === 'string') permission = body.permission
    // search-v1 §5.1: bad_query points at the offending token
    if (body && Number.isInteger(body.pos)) pos = body.pos
    if (body && typeof body.token === 'string') bad = body.token
    // spec 169 W5: a moved topic's read names its new link (topic-moved.mjs)
    if (body && typeof body.moved_to === 'string') movedTo = body.moved_to
  } catch {
    /* not json */
  }
  const err = new Error(`spool ${res.status} ${token || path}`)
  err.status = res.status
  err.token = token
  err.detail = detail
  if (permission) err.permission = permission
  if (pos !== undefined) err.pos = pos
  if (bad) err.badToken = bad
  if (movedTo) err.movedTo = movedTo
  if (res.status === 429) err.retryAfter = Number(res.headers.get('retry-after')) || 0
  return err
}

/** A joiner's copy of a shared read (live): JSON-shaped bodies are cloned, the rest passed as is. */
function cloneBody(v) {
  if (v === null || typeof v !== 'object' || v instanceof ArrayBuffer) return v
  return typeof structuredClone === 'function' ? structuredClone(v) : JSON.parse(JSON.stringify(v))
}

/** Up to `n` async jobs at a time, results in input order. */
async function pool(items, n, job) {
  const out = new Array(items.length)
  let next = 0
  async function worker() {
    while (next < items.length) {
      const i = next++
      out[i] = await job(items[i])
    }
  }
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, worker))
  return out
}

/**
 * store.ChannelPublic: the default channels, and `issues` - the reserved id
 * every issue's discussion is stored under (spec 039 §3.4), which no channel
 * list shows. `general` is the lobby alias. #tasks is gone (SPL-68).
 */
const PUBLIC_CHANNELS = new Set(['lobby', 'alerts', 'feedback', 'public', 'issues'])

export function normalizeChannelId(channel) {
  const id = String(channel || '').replace(/^#/, '').trim().toLowerCase()
  return id === 'general' ? 'lobby' : id
}

export function isPublicChannel(channel) {
  return PUBLIC_CHANNELS.has(normalizeChannelId(channel))
}

/** Every id on the tenant roster, boxes in object order. */
export function rosterHumanIds(roster) {
  const out = []
  if (!roster || typeof roster !== 'object') return out
  for (const bag of Object.values(roster)) {
    if (!Array.isArray(bag)) continue
    for (const id of bag) out.push(String(id || ''))
  }
  return out
}

/**
 * Live mode talks to the tenant hub: the 003 viewer API (contracts/view-v1.md:
 * /v1/view/*, GET /v1/files/{file_id}, /v1/health — FR-023: Cloud Run shadows
 * /healthz), POST /v1/channels (channels-v1 §5.1), and sends over the WUI
 * socket (wui-live-ws §4) through an injected `sender` (live-ws `send`).
 * The view token rides in Authorization; cookies only for the `session`
 * door (credentialsFor).
 *
 * r12-05: the client is put together from the module steps below. They
 * take what they read as plain arguments, so the minified entry chunk keeps
 * its size: `conn` holds what the setters change (token, door, doorGuessed,
 * send), `mk` the mock tenant, which doubles as the lazy half's ctx
 * (mockHolder).
 */
export function createSpoolClient({
  base = '',
  fetchFn = globalThis.fetch,
  mock = true,
  token = '',
  tenant = '',
  configError = '',
  door = '',
  sender = null,
  firstScreenMs = FIRST_SCREEN_MS,
  now = Date.now,
} = {}) {
  const mk = mockHolder(mock)
  const root = String(base || '').replace(/\/+$/, '')
  /* doorGuessed: a door set from a signed-in session probe, not yet proven
     by a read. withSessionRetry takes it back if the hub refuses credentials. */
  const conn = { token: String(token || ''), door: String(door || ''), doorGuessed: false, send: sender, request: null }
  const hubFetch = stampedFetch(fetchFn)
  const live = liveReader({ conn, root, configError, hubFetch }, firstScreenMs, now)
  const api = sessionMethods({ tenant, mock, root, configError }, conn, live)
  const prio = topicPriorities(mock, mk, live)
  Object.assign(api, topicList(mock, mk, live, prio.note), topicReads(mock, mk, conn, live, prio.note), prio.methods, feedReads(api, mock, mk),
    shellReads(mock, mk, live), sendMethods(mock, mk, conn), selectMethods(mock, mk, conn), fileMethods(root))
  api.bindIssuesMock = mk.bindIssuesMock
  /* SPL-2115: uploadFile / downloadFile (lazy half) read these */
  Object.assign(mk, { live, root, configError, conn, hubFetch })
  installLazy(api, mk)
  if (mk.ready) gateMock(api, mk.ready)
  return api
}

/*
 * P3-15: the mock tenant's data loads with the first mock call, not in every
 * live first load; each async method waits for it (gateMock). Member access
 * only (data.<name>): a bare mock-data export name here makes Nuxt's utils/
 * auto-import add a STATIC import of mock-data.mjs
 * (tests/unit/initial-js-trims.test.mjs).
 */
function mockHolder(mock) {
  /* { live, mock, state, dir, tenantMock, issuesMock, root, configError, conn, hubFetch }: what spool-client-lazy.mjs reads (live is set by createSpoolClient) */
  const mk = { mock, state: null, ready: null }
  if (mock) {
    mk.ready = import('./mock-data.mjs').then((data) => {
      const state = data.cloneMock()
      /* test hook (mock only): an e2e adds lines to the mock feed with
         localStorage `spool.mock.extra-messages` (rows; archived_at = an archived card) */
      const extra = storageGetJson('spool.mock.extra-messages', [])
      if (Array.isArray(extra)) for (const m of extra) if (m && m.msg_id) (m.archived_at ? (state.archived ||= []) : state.messages).push(m)
      state.memberships = Object.create(null)
      state.openInvite = Object.create(null)
      state.agentMembers = Object.create(null)
      mk.state = state
    })
  }
  let mockIssues = null
  let mockFactory = null
  mk.bindIssuesMock = (factory) => { mockFactory = factory }
  mk.issuesMock = (fallback) => {
    if (!mockIssues) {
      if (typeof mockFactory !== 'function' && typeof fallback !== 'function') throw Object.assign(new Error('issues mock is not bound'), { status: 500, token: 'no_mock' })
      mockIssues = (typeof mockFactory === 'function' ? mockFactory : fallback)((mk.state && mk.state.me && mk.state.me.id) || 'HUM-1')
    }
    return mockIssues
  }
  let mockDir = null
  mk.dir = async () => (mockDir ||= (await import('./tenant-users-mock.mjs')).createMockDirectory())
  let mockTenant = null
  mk.tenantMock = async () => (mockTenant ||= (await import('./tenant-settings-mock.mjs')).createMockTenant())
  /* the mock's topic reads and send (spool-client-mock.mjs), out of the
     initial JS like act-as-mock.mjs; read as members, never bare names */
  mk.answers = () => import('./spool-client-mock.mjs')
  return mk
}

/** The injected fetch, stamping one number per hub 2xx or 304 (P5-10). Callers do not stamp themselves. */
function stampedFetch(rawFetch) {
  return async function hubFetch(url, init) {
    if (typeof rawFetch !== 'function') throw new Error('no fetch')
    const res = await rawFetch(url, init)
    if (res && (res.ok || res.status === 304)) noteLastData()
    return res
  }
}

/* Owner, 2026-09-25, prd v0.5.5: four "Failed to fetch" in the diagnostics
   (routes /dm/CLE-001, /dm/CLE-100, /channel/spool-hub-devel) and not one
   matching failure in the hub request log - every /v1/view read at those
   seconds answered 200. The browser's TypeError names no request, so the
   report could not be matched to anything. Now a transport failure is
   journaled with its method and path (errorJournal redacts both), and an
   idempotent GET gets ONE retry after a short pause: a dropped connection
   on a read never reaches the reader. A write is never retried - it may
   have landed. An abort is not a failure and is rethrown untouched.
   SPL-5743 / SPL-5757 (spec 162 F3): POST /v1/view/previews and
   /v1/view/ids only read (hub view.go; a POST for the id list in the body),
   so a dropped one is retried like a GET. */
const READ_ONLY_POST = /\/v1\/view\/(?:previews|ids)(?:\?|$)/
async function fetchOnce(fn, url, init) {
  const method = String((init && init.method) || 'GET').toUpperCase()
  try {
    return await fn(url, init)
  } catch (err) {
    if (isAbortError(err)) throw err
    if (method === 'GET' || (method === 'POST' && READ_ONLY_POST.test(url))) {
      await new Promise((r) => setTimeout(r, 400))
      try {
        return await fn(url, init)
      } catch (again) {
        if (isAbortError(again)) throw again
        noteError({ source: 'api', method, url, error: again })
        throw again
      }
    }
    noteError({ source: 'api', method, url, error: err })
    throw err
  }
}

/*
 * (perf P1, measured on dev 947635e7): one cold /lobby asked for
 * /v1/view/roster six times and channels / me / operators / the DM list
 * twice each, because the shell, the plugins and the page each read what
 * they need at the same moment. A GET that is identical to one already in
 * flight (same path, headers, door and token) now joins it instead of going
 * out again. The first caller gets the parsed body; every joiner gets its
 * own structured clone, so no caller can mutate another one's rows. A read
 * with an AbortSignal, and every write, always goes out on its own.
 *
 * (spec 109 T004, D7/D8): prd still read the roster twice per load and the
 * topic list twice per first screen, because the second caller started
 * after the first read had settled, so it had nothing to join. During the
 * first screen (firstScreenMs after the client is made) a settled roster or
 * topic-list read is kept and handed out as a clone. Any write drops it,
 * and after the first screen every read goes out as before.
 */
function liveReader({ conn, root, configError, hubFetch }, firstScreenMs, now) {
  /** GET reads in flight, by what makes them identical. */
  const inflight = new Map()
  /** First-screen reads that have settled, by the same key. */
  const settled = new Map()
  const validated = heldValidators()
  const bornAt = now()

  function inFirstScreen() {
    if (now() - bornAt < firstScreenMs) return true
    settled.clear()
    return false
  }

  /** A settled first-screen read as a promise, or null. */
  function keptRead(key) {
    return settled.has(key) && inFirstScreen() ? Promise.resolve(settled.get(key)) : null
  }

  async function liveOnce(path, opts) {
    const fn = hubFetch
    if (typeof fn !== 'function') throw new Error('no fetch')
    if (configError) {
      const err = new Error(`spool config ${configError}`)
      err.status = 0
      err.token = configError
      throw err
    }
    const headers = { accept: 'application/json', ...(opts && opts.headers) }
    // an explicit authorization wins: GET /v1/pins takes the upload token, not the view token (SPL-5560)
    if (conn.token && !headers.authorization) headers.authorization = `Bearer ${conn.token}`
    const held = validated.ask(opts, path, headers)
    const res = await fetchOnce(fn, `${root}${path}`, { credentials: credentialsFor(conn.door), ...opts, headers })
    if (held && res.status === 304) return cloneBody(held.body)
    if (!res.ok) throw await hubError(res, path)
    if (res.status === 204) return null
    const ct = res.headers.get('content-type') || ''
    if (ct.includes('application/json')) return validated.keep(path, res, await res.json())
    return res.arrayBuffer()
  }

  return function live(path, opts) {
    const method = String((opts && opts.method) || 'GET').toUpperCase()
    if (method !== 'GET' || (opts && opts.signal)) {
      settled.clear()
      return liveOnce(path, opts)
    }
    const key = [conn.door, conn.token, path, JSON.stringify((opts && opts.headers) || {})].join('\n')
    const hit = inflight.get(key) || keptRead(key)
    if (hit) return hit.then(cloneBody)
    const run = liveOnce(path, opts)
    inflight.set(key, run)
    const done = () => { if (inflight.get(key) === run) inflight.delete(key) }
    run.then(done, done)
    if (FIRST_SCREEN_READ.test(path) && inFirstScreen()) {
      run.then((body) => { if (inFirstScreen()) settled.set(key, cloneBody(body)) }, () => {})
    }
    return run
  }
}

/** The client's identity half (mode, tenant, view token and door, sender) and its small reads. */
function sessionMethods({ tenant, mock, root, configError }, conn, live) {
  return {
    mock: Boolean(mock),
    tenant: String(tenant || ''),
    base: root,
    get token() {
      return conn.token
    },
    configError: String(configError || ''),
    setToken(t) {
      conn.token = String(t || '')
    },
    get door() {
      return conn.door
    },
    /** view door (`off` | `token` | `session`); `session` → credentials 'include'. */
    setDoor(d) {
      conn.door = String(d || '')
      conn.doorGuessed = false
    },
    /**
     * set the door BEFORE the first read, from a signed-in session
     * probe, so a cold load does not spend one 401 per shell read discovering
     * it. Only an unset door is guessed; withSessionRetry takes the guess back
     * when a read under it fails without an HTTP status (a token door's CORS
     * refusing credentials) and falls back to discovering the door.
     */
    guessDoor(d) {
      if (conn.door) return
      conn.door = String(d || '')
      conn.doorGuessed = Boolean(conn.door)
    },
    get doorGuessed() {
      return conn.doorGuessed
    },
    get credentials() {
      return credentialsFor(conn.door)
    },
    /** fn(frame) → ack: the live-ws client's `send` (wui-live-ws §4). */
    setSender(fn) {
      conn.send = typeof fn === 'function' ? fn : null
    },
    /** spec 186 7.1.2: fn(frame) → the answer frame of a read-only request (`topic_select` → `topic_selected`), matched by req_id. */
    setRequester(fn) {
      conn.request = typeof fn === 'function' ? fn : null
    },
    hasToken() {
      return Boolean(conn.token)
    },
    async healthz() {
      if (mock) return { ok: true, mock: true }
      return live('/v1/health')
    },
    /**
     * SPL-1034: the lde mock's stored channel order (the live one rides
     * /v1/view/me `channel_order`). null = never set.
     */
    mockChannelOrder() {
      if (!mock) return null
      const raw = storageGetJson(MOCK_CHANNEL_ORDER_KEY, null)
      return Array.isArray(raw) ? normalizeChannelOrder(raw) : null
    },
  }
}

/* P3-30: the stubs of the lazy half. Read as a member: a bare name from a
   utils/ module here makes Nuxt's auto-import add a STATIC import of it. */
function installLazy(api, ctx) {
  let lazy = null
  const loadLazy = () => (lazy ||= import('./spool-client-lazy.mjs').then(
    (m) => m.lazySpoolMethods,
    (err) => { lazy = null; throw err },
  ))
  for (const name of LAZY_METHODS) api[name] = async (...args) => (await loadLazy())[name](ctx, ...args)
}

/** The topic list (view-v1 §4.3). */
function topicList(mock, mk, live, notePriority) {
  return {
    /**
     * view-v1 §4.3. `perTopic` (1..PER_TOPIC_MAX) asks the hub to inline each
     * topic's newest N messages (v0.6.1); a row then carries `inline` =
     * { messages, next }, exactly what getTopic(id, { order: 'desc', limit: N })
     * returns. A hub without it ignores the parameter and rows carry no
     * `inline` (callers read those topics one by one, as before).
     */
    async listTopics({ limit = 50, before, channel, dm, peer, agent, roots, perTopic = 0, dmCounts = false, dmRead = [], since, rx = [] } = {}) {
      if (mock) {
        const page = (await mk.answers()).mockListTopics(mk.state, { limit, channel, dm, peer })
        for (const row of page.topics) notePriority(row.task_id, row.priority)
        return page
      }
      const q = new URLSearchParams()
      if (limit) q.set('limit', String(limit))
      if (before) q.set('before', before)
      if (channel) q.set('channel', channel)
      if (dm) q.set('dm', 'true')
      if (peer) q.set('peer', peer)
      if (agent) q.set('agent', agent)
      if (roots === false) q.set('roots', 'false')
      const inlineN = Number(perTopic) || 0
      if (inlineN >= 1 && inlineN <= PER_TOPIC_MAX) q.set('per_topic', String(inlineN))
      /* DB payload cut 1: the hub counts the per-peer DM unread/total against our dm_read= cursors */
      if (dmCounts) {
        q.set('dm_counts', 'true')
        for (const mark of dmRead || []) q.append('dm_read', String(mark))
      }
      /* R2-2: a reconnect asks for the topics changed after its newest cursor */
      if (since) {
        q.set('since', String(since))
        for (const r of rx || []) q.append('rx', String(r))
      }
      const data = await live(`/v1/view/topics?${q}`)
      const rows = (data && data.topics) || []
      return {
        topics: rows.map((raw) => {
          const row = normalizeTopicRow(raw)
          if (raw && raw.dm && typeof raw.dm === 'object') row.dm = raw.dm
          /* spec 150 B3: 1..5, 3 when nobody set it */
          if (raw && raw.priority !== undefined) row.priority = notePriority(row.task_id, raw.priority)
          if (inlineN && raw && Array.isArray(raw.messages)) {
            row.inline = { task_id: row.task_id, messages: raw.messages.map((m) => normalizeViewMessage(m, row.task_id)), next: raw.messages_next || null }
          }
          return row
        }),
        next: (data && data.next) || null,
        /* R2-2: true = only the changed topics; false / absent = the full page */
        delta: !!(data && data.delta === true),
        goneTasks: (data && Array.isArray(data.gone_tasks) && data.gone_tasks) || [],
        goneMsgs: (data && Array.isArray(data.gone_msgs) && data.gone_msgs) || [],
        sync: (data && typeof data.sync === 'string' && data.sync) || '',
        /* dc6d5e3f: ?dm=true&peer= only - the channel lines between the reader and that agent */
        pointers: (data && Array.isArray(data.pointers) ? data.pointers : []).map((m) => normalizeViewMessage(m, '')),
      }
    },
  }
}

/** One topic (view-v1 §4.4) and the caller's role. */
function topicReads(mock, mk, conn, live, notePriority) {
  return {
    /**
     * view-v1 §4.4. Default: oldest first, `after=` for catch-up. With
     * `order: 'desc'`: the newest `limit` newest-first; `next` → pass as `before`
     * for the next older window (013 reverse prepend; hub 1dca945).
     */
    async getTopic(taskId, { limit = 200, after, order, before } = {}) {
      const id = String(taskId || '')
      if (!id) throw new Error('task_id required')
      if (mock) {
        const page = (await mk.answers()).mockGetTopic(mk.state, id, { limit, after, order, before, viewToken: conn.token })
        notePriority(id, page.priority)
        return page
      }
      const q = new URLSearchParams()
      if (order === 'desc') q.set('order', 'desc')
      if (limit) q.set('limit', String(limit))
      if (after) q.set('after', after)
      if (before) q.set('before', before)
      let data
      try {
        data = await live(`/v1/view/topics/${encodeURIComponent(id)}?${q}`)
      } catch (e) {
        // rdb 0028: a topic you may not read answers 404, exactly as one
        // that does not exist does - the hub will not tell a non-member
        // which of the two it is. An empty topic is the honest rendering;
        // an error toast would leak that something IS there. Spec 169 T7h:
        // a topic whose channel moved away keeps its new link (moved_to).
        if (e && e.status === 404) return { task_id: id, messages: [], next: null, ...(e.movedTo && e.token === 'topic_moved' ? { moved_to: e.movedTo } : {}) }
        throw e
      }
      const rows = (data && data.messages) || []
      const out = { task_id: id, messages: rows.map((m) => normalizeViewMessage(m, id)), next: (data && data.next) || null }
      /* t1 8fb802cd: a topic read by its id answers while archived; the stamp marks it */
      if (data && data.archived_at) Object.assign(out, { archived_at: String(data.archived_at), archived_by: String(data.archived_by || '') })
      /* spec 150 B3: the read carries the topic's priority (3 when nobody set it) */
      if (data && data.priority !== undefined) out.priority = notePriority(id, data.priority)
      return out
    },
    /**
     * specs/025 FR-006: the caller's role and permissions in the active
     * tenant. Mock / a hub without the route (404): null = unrestricted.
     */
    async me() {
      if (mock) {
        /* the mock answer (act-as, role + permissions, archive policy) lives
           in the lazy act-as-mock.mjs: none of it rides the initial JS */
        const { mockMe } = await import('./act-as-mock.mjs')
        return mockMe(mk.dir)
      }
      try {
        return await live('/v1/view/me')
      } catch (e) {
        if (e && e.status === 404) return null
        throw e
      }
    },
  }
}

/**
 * Spec 150 row B7: a discussion's priority, 1 (most urgent) .. 5. The client
 * keeps the last value a topic read, a set or a live `topic_priority` frame
 * gave each topic, and tells its listeners (TopicPriorityChooser), so the
 * chooser needs no read of its own. The mock's frames reach the other tabs
 * of the browser (spool-client-mock.mjs mockOnTopicPriority).
 */
function topicPriorities(mock, mk, live) {
  const known = new Map()
  const subs = new Set()
  let mockBound = false
  /** Keep one value; anything outside 1..5 is ignored. Returns the kept value or undefined. */
  function note(taskId, p) {
    const id = String(taskId || '')
    const n = Number(p)
    if (!id || !Number.isInteger(n) || n < 1 || n > 5) return undefined
    known.set(id, n)
    for (const fn of subs) fn(id, n)
    return n
  }
  return {
    note,
    methods: {
      topicPriorityOf: (taskId) => known.get(String(taskId || '')),
      noteTopicPriority: note,
      onTopicPriority(fn) {
        subs.add(fn)
        if (mock && !mockBound) {
          mockBound = true
          void mk.answers().then((m) => m.mockOnTopicPriority(note))
        }
        return () => { subs.delete(fn) }
      },
      /** PUT /v1/topics/{task_id}/priority (spec 150 3.3): 404 off the read door, 403 not_allowed by the archive policy. */
      async setTopicPriority(taskId, priority) {
        const id = String(taskId || '')
        if (!id) throw Object.assign(new Error('task_id required'), { status: 400, token: 'bad_json' })
        const out = mock
          ? (await mk.answers()).mockSetTopicPriority(mk.state, id, priority)
          : await live(`/v1/topics/${encodeURIComponent(id)}/priority`, {
            method: 'PUT',
            headers: { 'content-type': 'application/json' },
            body: JSON.stringify({ priority }),
          })
        note(id, out && out.priority)
        return out
      },
    },
  }
}

/** A channel's or a DM's flat feed: listMessages, built on listTopics + getTopic. */
/* `api` is the client itself: listMessages reads its (gated) listTopics / getTopic at call time. */
function feedReads(api, mock, mk) {
  return {
    /**
     * Flat messages of a channel (`?channel=`) or a DM peer (`?dm=true&peer=`),
     * oldest first, at most `limit`: one page of `topics` topics from the
     * view list (view-v1 §4.3), each read newest-first (§4.4) and merged.
     * `next` is the §4.3 cursor — pass it as `before` for the next older
     * window of topics, until `next` is null. Mock has no server pages.
     * `changedSince` + `rx` (R2-2, channel-feed catchUpQuery): only the topics
     * changed after that cursor; `delta` says whether the hub answered so.
     */
    async listMessages({ channel, peer, limit = 50, since, topics = 20, before, changedSince, rx } = {}) {
      if (mock) {
        /* SPL-2149: an offline browser reaches no hub - the mock's reads fail as a fetch would */
        if (isOffline()) throw offlineError()
        return (await mk.answers()).mockListMessages(mk.state, { channel, peer, limit, since })
      }
      const filter = channel ? { channel } : peer ? { dm: true, peer: String(peer) } : {}
      /* CLE-34984 / T122: one request for the whole page where the hub
         inlines each topic's newest `limit` messages; a topic the answer
         carries no messages for is read on its own, as before. */
      const delta = changedSince && !before ? { since: changedSince, rx } : {}
      const list = await api.listTopics({ limit: topics, before, perTopic: limit <= PER_TOPIC_MAX ? limit : 0, ...filter, ...delta })
      /* A topic is read newest first, so one with more messages than `limit`
         loses its opening line - and with it the middle card, because every
         later line may be is_parent 0. The oldest message is read on its own
         then. A page that already holds the whole topic costs nothing more. */
      const pages = await pool(list.topics, TOPIC_READS_IN_FLIGHT, async (t) => {
        const page = t.inline || await api.getTopic(t.task_id, { order: 'desc', limit })
        if (!(Number(t.count) > page.messages.length)) return page
        const first = await api.getTopic(t.task_id, { limit: 1 })
        return { ...page, messages: [...page.messages, ...first.messages] }
      })
      const seen = new Set()
      const out = []
      /* dc6d5e3f: a DM view's pointers - the channel lines between the reader
         and the agent - each a card of its own topic, never a copy */
      const pointed = peer ? [{ messages: dmPointerRows(list.pointers) }] : []
      for (const page of [...pages, ...pointed]) {
        for (const m of page.messages) {
          if (m.msg_id && seen.has(m.msg_id)) continue
          if (m.msg_id) seen.add(m.msg_id)
          if (since && !(String(m.ts) > since)) continue
          out.push(m)
        }
      }
      out.sort((a, b) => String(a.received_at || a.ts).localeCompare(String(b.received_at || b.ts)))
      /* The cap keeps the newest `limit` lines, but never drops a topic's
         opening line: that line is the topic's middle card. */
      const opener = new Set()
      const seenTask = new Set()
      for (const m of out) {
        if (!m.task_id || seenTask.has(m.task_id)) continue
        seenTask.add(m.task_id)
        opener.add(m)
      }
      const cut = out.length - limit
      /* SPL-1008: the cut drops an older topic's middle replies, so the card
         count comes from the hub's row (topicReplies), not from held lines. */
      const totals = {}
      for (const t of list.topics) {
        if (!t.task_id) continue
        totals[t.task_id] = { count: Number(t.count) || 0, last_ts: String(t.last_ts || '') }
        /* spec 150: the hub's priority rides along for the topic list's sort (row B6) */
        if (t.priority !== undefined) totals[t.task_id].priority = t.priority
      }
      return { messages: out.filter((m, i) => i >= cut || opener.has(m)), next: list.next || null, totals,
        delta: list.delta, goneTasks: list.goneTasks, goneMsgs: list.goneMsgs, sync: list.sync }
    },
  }
}

/** The mock tenant's search answer: its messages and channels, its Qto documents (spec 100 section 14) and, for in:contacts, its contacts (spec 154 2.3). */
async function mockSearchAnswer(mk, q) {
  const { mockSearch, mockSearchFault } = await import('./search-results.mjs')
  await mockSearchFault()
  const res = mockSearch(mk.state.messages, q, mk.state.channels)
  try {
    const { mockSearchDocs } = await import('../components/workspace-docs/-doctree-mock')
    const docs = mockSearchDocs(q)
    if (docs.length) res.groups.docs = { results: docs, next: null }
  } catch { /* no doctree mock here: no docs group */ }
  if (/(^|\s)in:contacts(\s|$)/i.test(q)) {
    const { mockContactHits } = await import('./contacts-client.mjs')
    res.groups.contacts = { results: mockContactHits(q), next: null }
  }
  return res
}

/** Channels, search and the roster: the shell's other first-screen reads. */
function shellReads(mock, mk, live) {
  return {
    /**
     * channels-v1 §5.2. `read` = { channel: last-read cursor } (client-held,
     * OQ-CH2) → repeated `read=<ch>~<cursor>`; rows keep unread / last_cursor /
     * retention_days.
     */
    async listChannels({ read } = {}) {
      if (mock) {
        if (isOffline()) throw offlineError()
        return mk.state.channels.slice()
      }
      const q = new URLSearchParams()
      for (const r of channelReadQuery(read)) q.append('read', r)
      const qs = q.toString()
      return channelsFromView(await live(`/v1/view/channels${qs ? `?${qs}` : ''}`))
    },
    /**
     * 022 global search: `GET /v1/view/search?q=<raw>` (search-v1.md, the hub
     * parses the grammar). → normalizeSearchResponse. Mock: the lde matcher.
     */
    async search({ q = '', cursor = '', limit = 0, sort = '' } = {}) {
      // The result half loads on the first search, never on the first paint (027 budget).
      const { normalizeSearchResponse } = await import('./search-results.mjs')
      if (mock) return normalizeSearchResponse(await mockSearchAnswer(mk, q))
      // 027 budget: the search grammar (search.mjs + its mention autocomplete)
      // rides the first search, not the initial chunk.
      const { searchApiQuery } = await import('./search.mjs')
      return normalizeSearchResponse(await live(`/v1/view/search?${searchApiQuery({ q, cursor, limit, sort })}`))
    },
    /** search-v1 §6 grammar-as-data → the autocomplete catalogue. */
    async searchOperators() {
      if (mock) {
        const { SEARCH_OPERATORS } = await import('./search.mjs')
        return SEARCH_OPERATORS
      }
      const { normalizeOperators } = await import('./search-results.mjs')
      return normalizeOperators(await live('/v1/view/search/operators'))
    },
    async listRoster() {
      // CLE-77794: the People/Agents sections read the per-member detail
      // (interests, last_seen, owner) and the per-box detail (online,
      // last_hello_at) alongside the mapped roster. rosterFromView stays the
      // pure mapper; the raw humans[]/boxes[] ride along unchanged.
      const { state } = mk
      if (mock) return { roster: state.roster, online: state.online, me: state.me, humans: state.humans || [], boxes: state.boxes || [] }
      const body = await live('/v1/view/roster')
      return {
        ...rosterFromView(body),
        humans: Array.isArray(body && body.humans) ? body.humans : [],
        boxes: Array.isArray(body && body.boxes) ? body.boxes : [],
      }
    },
    /**
     * The view-v1 §4.1 roster body as the hub sent it (`humans` included):
     * what the avatars and display names read. Same request as listRoster,
     * so the two join one read when they overlap (live).
     */
    async rosterView() {
      if (mock) return null
      return live('/v1/view/roster')
    },
  }
}

/** Send over the WUI socket (wui-live-ws §4). */
function sendMethods(mock, mk, conn) {
  return {
    /**
     * Post into a channel (`channel`), a DM (`peer`, no channel) or an existing
     * topic (`task_id`); a new post starts a new task. `parent_task_id` links a
     * CHILD task (channels-v1 §0), it does not topic a reply. Live: one
     * wui-live-ws §4 `send` frame via the injected sender; resolves with the
     * flat message plus the ack's cursor / received_at.
     */
    async sendMessage({ channel, peer, text, task_id, parent_task_id, is_parent, files, from, msg_id, mc_id } = {}) {
      const parsed = parseMention(text)
      const peerId = peer ? String(peer).split('@')[0] : ''
      const to = peer ? peerId : parsed.to
      /* specs/058: the DM peer's box, or the one a leading @ID@box named */
      const toBox = peer ? (String(peer).includes('@') ? String(peer).split('@')[1] : undefined) : parsed.toBox
      const kind = 'note' /* owner 2026-09-26 (topic 1a9a8a84): a person's post is a note; re-type it from the card's kind badge */
      const body = peer ? String(text || '') : parsed.body
      if (mock) return (await mk.answers()).mockSendMessage(mk.state, { channel, task_id, parent_task_id, is_parent, files, msg_id, mc_id, to, toBox, kind, body }, uuid)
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
    },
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
function selectMethods(mock, mk, conn) {
  return {
    /** Select by title can be offered: the mock answers topic_select itself; live needs the socket's request half (setRequester) */
    canTopicSelect() {
      return Boolean(mock) || typeof conn.request === 'function'
    },
    async topicSelect({ req_id, action, task_ids = [], patterns = [] } = {}) {
      const frame = { type: 'topic_select', req_id: String(req_id || uuid()), action: String(action || ''), task_ids: [...task_ids], patterns: [...patterns] }
      if (mock) return (await mk.answers()).mockTopicSelect(mk.state, frame)
      if (typeof conn.request !== 'function') {
        throw Object.assign(new Error('topic_select needs the WUI socket (setRequester)'), { status: 0, token: 'no_socket' })
      }
      return conn.request(frame)
    },
    /** spec 186 M11: the Multicast dialog's check can run (the mock answers it; live needs the request half) */
    canMulticastCheck() {
      return Boolean(mock) || typeof conn.request === 'function'
    },
    /** spec 186 7.1.2: `multicast_check`, the dry run of one copy per task id; answers `multicast_checked` (never a pattern) */
    async multicastCheck({ req_id, task_ids = [], files = [], body = '' } = {}) {
      const frame = { type: 'multicast_check', req_id: String(req_id || uuid()), task_ids: [...task_ids], files: [...files], body: String(body) }
      if (mock) return (await mk.answers()).mockMulticastCheck(mk.state, frame)
      if (typeof conn.request !== 'function') {
        throw Object.assign(new Error('multicast_check needs the WUI socket (setRequester)'), { status: 0, token: 'no_socket' })
      }
      return conn.request(frame)
    },
  }
}

/** Blob links (003 http-v1 §3); upload and download are in the lazy half. */
function fileMethods(root) {
  return {
    fileUrl(fileId) {
      return `${root}/v1/files/${encodeURIComponent(String(fileId || ''))}`
    },
  }
}

/** P3-15: every async method of a mock client first awaits the mock tenant's data. */
function gateMock(api, ready) {
  for (const [key, d] of Object.entries(Object.getOwnPropertyDescriptors(api))) {
    const fn = d.value
    if (typeof fn !== 'function' || fn[Symbol.toStringTag] !== 'AsyncFunction') continue
    api[key] = async function (...args) {
      await ready
      const out = await fn.apply(this, args)
      // Mock has no HTTP: a method that returns is the response the clock counts.
      noteLastData()
      return out
    }
  }
}
