// csi-spl-wui/src/utils/plain-error.mjs
//
// SPL-1839 (owner HUM-10, t1 659e3927, msg 4de3b04e): which ONE plain
// sentence a failure gets (components/PlainErrorNotice.vue, the snackbar row).
// The stores keep only the technical message ("spool 500 internal",
// "Failed to fetch"), so the class is read from it.
//
// Pure ES module, no Vue: the unit suite executes it under bare `node`.

/** A browser's whole words for "no HTTP answer" (Chrome, Firefox, Safari, RN). */
const OFFLINE_RE = /^(?:TypeError: )?(?:failed to fetch|load failed|network request failed|networkerror\b.*)$/i

/**
 * The HTTP status a failure carries: the rejection's `status`, else the
 * spool client's "spool <status> <token>" message. 0 = none known.
 * @param {unknown} message
 * @param {unknown} [error]
 * @returns {number}
 */
export function plainErrorStatus(message, error) {
  const s = Number(/** @type {{ status?: unknown } | null | undefined} */ (error)?.status)
  if (Number.isInteger(s) && s > 0) return s
  const m = /^spool (\d{3})\b/.exec(String(message || ''))
  return m ? Number(m[1]) : 0
}

/**
 * SPL-7023 (alert SPL-6957): a 403 that is a hub RULE, not the reader's
 * sign-in. HUM-10 got 13 `403 channel_box_mismatch` refusals in a pinned
 * channel and the WUI said "Try signing in again". These never say that.
 */
const NOT_AUTH_403 = new Set([
  'channel_box_mismatch', 'box_locked', 'sender_not_allowed', 'topic_archived', 'retired_id', 'unknown_agent',
])

/**
 * Refusals whose hub detail IS the sentence the reader needs: it names the
 * channel and the boxes it runs on ("#<channel> runs only on <boxes>; box
 * <box> is not one of them", internal/hub/channels.go channelBoxRefusal).
 */
const HUB_DETAIL_TOKENS = new Set(['channel_box_mismatch'])

/**
 * The hub's refusal token: `code` (a journal record's), else the
 * rejection's `token` (live-ws, the spool client) or `code`. '' = none.
 * @param {unknown} [error]
 * @param {unknown} [code]
 * @returns {string}
 */
export function plainErrorToken(error, code) {
  const e = /** @type {{ token?: unknown, code?: unknown } | null | undefined} */ (error)
  return [code, e?.token, e?.code].map((v) => (typeof v === 'string' ? v.trim() : '')).find(Boolean) || ''
}

/**
 * The hub's own detail, when the refusal is one whose detail tells the
 * reader what happened (HUB_DETAIL_TOKENS); else ''. Read from the
 * rejection's `detail`, its message, then `message` (a snackbar row's text);
 * a bare "spool <status> <token>" is not a detail.
 * @param {unknown} [error]
 * @param {unknown} [message]
 * @param {unknown} [code]
 * @returns {string}
 */
export function plainErrorDetail(error, message, code) {
  if (!HUB_DETAIL_TOKENS.has(plainErrorToken(error, code))) return ''
  const e = /** @type {{ detail?: unknown, message?: unknown } | null | undefined} */ (error)
  return [e?.detail, e?.message, message]
    .map((v) => (typeof v === 'string' ? v.trim() : ''))
    .find((v) => v && !/^spool \d{3}\b/.test(v)) || ''
}

/**
 * The plain_err.<kind> key a failure is told with:
 *   offline = no answer from the server (network, a dropped connection);
 *   slow    = the server or a gateway gave up (408, 503, 504);
 *   denied  = 401, or a 403 that is not a hub rule (NOT_AUTH_403);
 *   load    = this screen's content could not be read (what = 'load');
 *   other   = anything else.
 * @param {number} status
 * @param {unknown} message
 * @param {unknown} [error]
 * @param {'load' | 'other'} [what]
 * @returns {'offline' | 'slow' | 'denied' | 'load' | 'other'}
 */
export function plainErrorKind(status, message, error, what = 'other') {
  const said = [message, /** @type {{ message?: unknown } | null | undefined} */ (error)?.message]
  if (!status && said.some((m) => OFFLINE_RE.test(String(m || '').trim()))) return 'offline'
  if (status === 408 || status === 503 || status === 504) return 'slow'
  if (status === 401 || (status === 403 && !NOT_AUTH_403.has(plainErrorToken(error)))) return 'denied'
  return what === 'load' ? 'load' : 'other'
}

/**
 * SPL-1839 test hook (mock only): localStorage `spool.mock.read-fault` =
 * `{ status, token, detail, only }` makes the mock topic read (`only:
 * 'topic'`), the mock feed read (`only: 'list'`) or both fail as the hub
 * would, so an e2e drives the real store and pane path.
 * @param {'topic' | 'list'} scope
 */
export function mockReadFault(scope) {
  let f = null
  try { f = JSON.parse(globalThis.localStorage?.getItem('spool.mock.read-fault') || 'null') } catch { f = null }
  if (!f || typeof f !== 'object' || (f.only && f.only !== scope)) return
  const status = Number(f.status) || 0
  const msg = status ? `spool ${status} ${f.token || scope}` : 'Failed to fetch'
  throw Object.assign(status ? new Error(msg) : new TypeError(msg), {
    status, token: String(f.token || ''), detail: String(f.detail || ''), mockFault: true,
  })
}
