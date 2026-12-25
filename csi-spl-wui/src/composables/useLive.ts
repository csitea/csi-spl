import { cleanAs, tokenStale, wsUrl } from '~/utils/live-ws-core.mjs'
import { lazyLiveClient } from '~/utils/live-ws-lazy.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useSessionStore } from '~/stores/session'
import { authOrigin, createAuthClient } from '~/utils/auth-client-core.mjs'
import { MOCK_LOBBY_TASK_ID } from '~/utils/mock-ids'
import { REVISION_FETCH_MS } from '~/utils/fetch-timeouts.mjs'

/**
 * Identity for 2-session interop: ?as=HUM-2 (a v:1 agent id, wui-live-ws §2),
 * remembered for the tab. Absent/invalid → the hub assigns a guest GST-<n>; welcome.as wins.
 */
export const AS_KEY = 'spool.as'

function readAs(): string {
  if (!import.meta.client) return ''
  let q = ''
  let stored = ''
  try {
    q = new URLSearchParams(window.location.search).get('as') || ''
    stored = sessionStorage.getItem(AS_KEY) || ''
  } catch {
    /* memory only */
  }
  const name = cleanAs(q) || cleanAs(stored)
  try {
    if (name) sessionStorage.setItem(AS_KEY, name)
  } catch {
    /* memory only */
  }
  return name
}

type Listener = (m: Record<string, unknown>) => void

/* SPL-6342: the socket code (live-ws.mjs) loads with the first dial, not in
   the entry chunk; lazyLiveClient keeps the calls made before it arrives. */
type LiveClient = ReturnType<typeof import('~/utils/live-ws.mjs')['createLiveClient']>
type LiveOptions = Parameters<typeof import('~/utils/live-ws.mjs')['createLiveClient']>[0]
let live: LiveClient | null = null
const listeners = new Set<Listener>()
/** wui-live-ws §7: fired once per reconnect (an open after a drop), after the re-subscribes. */
const reconnectListeners = new Set<() => void>()
/** wui-live-ws §3 `presence` frames ({ peer, status }), and spec 096 `status` frames. */
const presenceListeners = new Set<Listener>()
/** CLE-3425 `channel` frames ({ channel, name, created_at }): a channel created in the tenant. */
const channelListeners = new Set<Listener>()
/** CLE-3445 `message_edited` frames: a REPLACEMENT for a row the screen already holds. */
const editedListeners = new Set<Listener>()
/** `message_deleted` frames: drop a row the screen is showing. */
const deletedListeners = new Set<Listener>()
/** SPL-983 `topic_archived` / `topic_deleted` frames. */
const topicListeners = new Set<Listener>()
/** `message_reaction` frames: replace the emoji list on a row already held. */
const reactionListeners = new Set<Listener>()
/** issues-v1 §5: an issue was created or updated in this tenant. */
const issueListeners = new Set<Listener>()
/** issues-v1 §5: a label was added to the tenant catalogue. */
const issueLabelListeners = new Set<Listener>()
/** spec 062 `flow` frames: the viewer's Flow counts (+ the new event), this member's sockets only. */
const flowListeners = new Set<Listener>()
/** spec 209 4.7 `views_changed` frames: this member's saved views changed. */
const viewsListeners = new Set<Listener>()
const state = ref('idle')
const identity = ref('')
const uploadToken = ref('')
const uploadTokenExpiresAt = ref('')
const lobbyFromHub = ref('')
/* the hub's welcome frame arrived: only then does an empty lobby id mean "none" */
const welcomed = ref(false)
let mockFan: Promise<void> | null = null

/**
 * The tab's one hub socket, with its frames fanned out to the listener sets.
 * The auth client is bound here, not via useAuthClient: ensure() also runs
 * outside setup.
 */
function dial(api: ReturnType<typeof useSpoolApi>, authBase: string) {
  const auth = createAuthClient({ base: authOrigin(authBase) })
  return lazyLiveClient({
    url: wsUrl(api.base),
    token: api.token || '',
    as: identity.value,
    onState: (s: string) => { state.value = s },
    isSignedOut: async () => (await auth.session()).state === 'out',
    // bug B (4ecb4b0d): the revision serving NEW requests; the socket's own is in its welcome.
    // May reject (a timeout included); live-ws checkRevision maps a rejection to ''.
    fetchRevision: async () => {
      const r = await fetch(`${String(api.base).replace(/\/+$/, '')}/v1/wui/revision`, { cache: 'no-store', signal: AbortSignal.timeout(REVISION_FETCH_MS) })
      if (!r.ok) return ''
      const j = await r.json() as { revision?: unknown }
      return typeof j.revision === 'string' ? j.revision : ''
    },
    // live-ws fires this after the re-subscribes (subscribe first, then read)
    onReconnected: () => {
      for (const fn of reconnectListeners) fn()
    },
    onPresence: (f) => {
      for (const fn of presenceListeners) fn(f as unknown as Record<string, unknown>)
    },
    onChannel: (f) => {
      for (const fn of channelListeners) fn(f as unknown as Record<string, unknown>)
    },
    onToken: (f: Record<string, unknown>) => {
      if (typeof f.upload_token === 'string') uploadToken.value = f.upload_token
      if (typeof f.upload_token_expires_at === 'string') uploadTokenExpiresAt.value = f.upload_token_expires_at
    },
    onWelcome: (w: Record<string, unknown>) => {
      if (typeof w.as === 'string' && w.as) {
        identity.value = w.as
        try { sessionStorage.setItem(AS_KEY, w.as) } catch { /* memory only */ }
      }
      if (typeof w.upload_token === 'string') uploadToken.value = w.upload_token
      if (typeof w.upload_token_expires_at === 'string') uploadTokenExpiresAt.value = w.upload_token_expires_at
      if (typeof w.lobby_task_id === 'string') lobbyFromHub.value = w.lobby_task_id
      welcomed.value = true
      if (typeof w.as === 'string' && w.as) identity.value = w.as
    },
    onMessage: (m: Record<string, unknown>) => {
      for (const fn of listeners) fn(m)
    },
    onEdited: (m: Record<string, unknown>) => {
      for (const fn of editedListeners) fn(m)
    },
    onDeleted: (m: Record<string, unknown>) => {
      for (const fn of deletedListeners) fn(m)
    },
    onTopic: (f: Record<string, unknown>) => {
      for (const fn of topicListeners) fn(f)
    },
    onReaction: (m: Record<string, unknown>) => {
      for (const fn of reactionListeners) fn(m)
    },
    onIssue: (f: Record<string, unknown>) => {
      for (const fn of issueListeners) fn(f)
    },
    onIssueLabel: (f: Record<string, unknown>) => {
      for (const fn of issueLabelListeners) fn(f)
    },
    onFlow: (f: Record<string, unknown>) => {
      for (const fn of flowListeners) fn(f)
    },
    onViews: (f: Record<string, unknown>) => {
      for (const fn of viewsListeners) fn(f)
    },
  } as LiveOptions, {
    // bug B: off a retired hub revision, and awake after the tab sleeps
    onLoad: (mod: typeof import('~/utils/live-ws.mjs'), client: LiveClient) => { mod.watchLive(client) },
  }) as LiveClient
}

/**
 * A listener set's `onX(fn)`: adds fn, and returns the call that removes it again.
 * SPL-8854: on the server it adds nothing. The server never dials (ensure()
 * returns null), so no frame can reach a listener there, and these sets live
 * as long as the server bundle: a listener a store adds during a render
 * (roster.ts, human-status.ts) kept that render's whole app alive - its
 * pinia, router and i18n messages - about 6.5 MB per prerendered page.
 */
function subscriber<T>(set: Set<T>) {
  if (!import.meta.client) return (_fn: T) => () => false
  return (fn: T) => {
    set.add(fn)
    return () => set.delete(fn)
  }
}

/**
 * SPL-4513: a settled signed-out visitor gets no socket (the hub refuses it
 * and the console logs the failed dial); a page asks again after sign-in.
 * Only creating or re-dialling is blocked: a socket opened while signed in
 * is still handed back, so the sign-out close path (stopHubSocket) can close
 * it (R7 W1).
 */
function signedOutTab(sessionState: string): boolean {
  if (sessionState !== 'out') return false
  if (!live) state.value = 'signed_out'
  return true
}

/* SPL-9232: the mock's frames from the browser's other tabs reach the same
   listeners, on every page: /issues opens no socket, so ensure() may never run there */
function listenMockFan(api: ReturnType<typeof useSpoolApi>) {
  if (!mockFan) mockFan = api.tasks('mockLive', { message: listeners, edited: editedListeners, deleted: deletedListeners, reaction: reactionListeners, issue: issueListeners })
}

/**
 * One hub WUI socket per tab (003 wui-live-ws.md) on the TENANT host.
 * Mock mode has no socket: sends are applied locally by the live store.
 */
export function useLive() {
  const api = useSpoolApi()
  const session = useSessionStore()
  const config = useRuntimeConfig()
  const lobbyTaskId = computed(() => lobbyFromHub.value || String(config.public.lobbyTaskId || '')
    || (api.mock ? MOCK_LOBBY_TASK_ID : ''))
  if (api.mock && import.meta.client) listenMockFan(api)

  function ensure() {
    if (!import.meta.client) return null
    if (!identity.value) identity.value = readAs()
    if (api.mock) {
      if (!identity.value) identity.value = 'HUM-1'
      state.value = 'mock'
      return null
    }
    if (signedOutTab(session.state)) return live
    if (live) {
      // parked after the hub refused a signed-out tab: a page asking again
      // (after a sign-in, say) dials again
      if (live.state === 'signed_out') live.connect()
      return live
    }
    if (!api.base) {
      state.value = api.configError || 'no_base'
      return null
    }
    live = dial(api, String(config.public.authBase || ''))
    live.connect()
    return live
  }

  /**
   * Upload token for POST /v1/files, refreshed via {type:"token"} when stale
   * (5 min TTL). `force` (CLE-77795) skips the freshness cache and redials onto
   * the live revision — the caller uses it after a 401 'door', where the token
   * looks fresh to us but the process now answering REST never minted it (a hub
   * redeploy). Returns '' when no token can be got (signed out / socket gone),
   * which the upload retry turns into the "session expired" prompt.
   * Signed out it is '' at once: the closed socket is never re-dialled (SPL-4775).
   */
  async function freshUploadToken(force = false): Promise<string> {
    if (session.state === 'out') return ''
    const client = ensure()
    if (!client) return ''
    if (!force && uploadToken.value && !tokenStale(uploadTokenExpiresAt.value)) return uploadToken.value
    try {
      const f = (force ? await client.redialForToken() : await client.requestToken()) as Record<string, unknown>
      return typeof f.upload_token === 'string' ? f.upload_token : uploadToken.value
    } catch {
      return ''
    }
  }

  const onMessage = subscriber(listeners)
  const onReconnected = subscriber(reconnectListeners)
  const onPresence = subscriber(presenceListeners)
  /** a channel created anywhere in the tenant, for the sidebar. */
  const onChannel = subscriber(channelListeners)
  /**
   * another session edited a message this one is showing. Kept
   * apart from onMessage because an edit is a replacement and every
   * onMessage listener merges by appending — see applyEdit in msg-edit.mjs.
   */
  const onEdited = subscriber(editedListeners)
  const onDeleted = subscriber(deletedListeners)
  const onTopic = subscriber(topicListeners)
  const onReaction = subscriber(reactionListeners)
  const onIssue = subscriber(issueListeners)
  const onIssueLabel = subscriber(issueLabelListeners)
  const onFlow = subscriber(flowListeners)
  const onViews = subscriber(viewsListeners)

  return { ensure, onMessage, onEdited, onDeleted, onTopic, onReaction, onIssue, onIssueLabel, onFlow, onViews, onReconnected, onPresence, onChannel, freshUploadToken, state, identity, uploadToken, lobbyTaskId, welcomed }
}
