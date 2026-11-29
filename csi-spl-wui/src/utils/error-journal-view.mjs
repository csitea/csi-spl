// csi-spl-wui/src/utils/error-journal-view.mjs
//
// The display half of the error journal: the origin scoping the DebugPanel
// groups by, and the one-line summary and clipboard formatters. Only the
// lazy DebugPanel.vue (and the unit tests) import it, by path, so it stays
// out of the entry chunk; the record-time redaction it reads stays in
// utils/error-journal-format.mjs (perf round 21, row 02).
// No state, no Vue, no DOM write, no network; nothing here throws.
//
// Relative imports only: `node tests/unit/*.test.mjs` executes this module
// with no Vite resolver (see the note in composables/errorJournal.mjs).
import { displayVersion } from './display-version.mjs'
import { redactPath } from './error-journal-format.mjs'

/** Longest one-line summary (the RUM sink caps `label` at 256 runes). */
const MAX_SUMMARY_CHARS = 200

// ── origin scoping ─────────────────────────────────────────────────────────
//
// Why this section exists: the buffer is per TAB and survives navigation, on
// purpose — an error recorded during a navigation that then redirects must
// still be readable on the page you land on. The cost of that, unaddressed, is
// that the panel replays a record from a page you left minutes ago as though
// this page were broken — one incident, reported twice from two pages.
//
// So NOTHING here drops, clears or hides a record. These are pure predicates
// the panel uses to SAY where and when a record came from. Every one of them
// is a plain function over a record array, so the unit suite can execute it
// under bare `node`, with no browser and no Vue.

/**
 * How recent a record has to be for the panel to treat it as "part of the
 * navigation that is happening right now".
 *
 * It exists for exactly one case: an error captured while leaving page A, on a
 * navigation that redirects, is attributed to A and lands the reader on B. The
 * panel must not tidy that away before it can be read. 15 s is longer than any
 * navigation on this site and shorter than the "I walked away and came back"
 * gap the scoping is for; when it is wrong it is wrong in the direction of
 * showing MORE, which is the only safe direction for a diagnostics panel.
 */
const RECENT_ERROR_MS = 15000

/**
 * Comparable form of a route path: redacted the same way a captured route is
 * (so a raw `useRoute().path` and a stored `record.route` end up the same
 * shape), with a trailing slash removed.
 *
 * @param {unknown} raw
 * @returns {string}
 */
function normaliseRoute(raw) {
  const s = redactPath(raw, 200)
  if (!s) return ''
  return s.length > 1 ? s.replace(/\/+$/, '') : s
}

/**
 * True when two route paths are the same page. An empty route never matches —
 * "we do not know where this came from" must not be read as "it came from
 * here".
 *
 * @param {unknown} a
 * @param {unknown} b
 * @returns {boolean}
 */
function isSameRoute(a, b) {
  const x = normaliseRoute(a)
  return !!x && x === normaliseRoute(b)
}

/**
 * Split the buffer into "recorded on the page you are looking at" and
 * "recorded elsewhere in this session". Both halves keep insertion order and
 * together they hold every record — this is a grouping, never a filter.
 *
 * @param {object[]} records
 * @param {unknown} currentRoute
 * @returns {{ here: object[], elsewhere: object[] }}
 */
export function groupByOrigin(records, currentRoute) {
  const here = []
  const elsewhere = []
  for (const r of Array.isArray(records) ? records : []) {
    if (isSameRoute(r && r.route, currentRoute)) here.push(r)
    else elsewhere.push(r)
  }
  return { here, elsewhere }
}

/**
 * Should the panel fall back to its collapsed one-line state now that the
 * reader has navigated to `currentRoute`?
 *
 * This is the ONLY behaviour change navigation causes, and it is deliberately
 * the mildest one available: the records stay in the buffer, the count stays
 * on screen, and one click reopens the list. It answers "stop shouting about
 * another page's failure" without answering "throw the failure away".
 *
 * It says no — keep the panel open — whenever ANY of these hold:
 *   * the buffer is empty (there is nothing to collapse away from);
 *   * a record was recorded on this very route;
 *   * a record is younger than RECENT_ERROR_MS, i.e. it belongs to the
 *     navigation that just happened — the redirect case;
 *   * a record has no readable timestamp, so its age cannot be ruled out.
 *
 * @param {object[]} records
 * @param {unknown} currentRoute
 * @param {number} [nowMs]
 * @param {number} [recentMs]
 * @returns {boolean}
 */
export function shouldCollapseOnRouteChange(records, currentRoute, nowMs, recentMs) {
  const list = Array.isArray(records) ? records : []
  if (!list.length) return false
  const now = Number.isFinite(nowMs) ? nowMs : Date.now()
  const fresh = Number.isFinite(recentMs) ? recentMs : RECENT_ERROR_MS
  for (const r of list) {
    if (isSameRoute(r && r.route, currentRoute)) return false
    const t = Date.parse(String((r && r.at) || ''))
    if (!Number.isFinite(t) || now - t < fresh) return false
  }
  return true
}

// ── presentation helpers (pure, so they are testable without a browser) ────

/**
 * One bounded line: what the beacon sends and what a person reads aloud.
 * @param {object} rec
 * @returns {string}
 */
export function summariseRecord(rec) {
  if (!rec || typeof rec !== 'object') return ''
  const parts = [
    // FIRST, deliberately. This line is what the `client_error` RUM beacon
    // sends as `label` and what the panel prints, and both are capped by
    // slicing the TAIL — so the one field an operator needs to join this to
    // a server log line must never be the field that falls off the end.
    rec.errorId || '',
    rec.method || '',
    rec.path || rec.origin || '',
    rec.status ? String(rec.status) : (rec.name || ''),
    rec.code || '',
    rec.ref ? `(${rec.ref})` : '',
  ].filter(Boolean)
  const line = parts.join(' ')
  return line.length > MAX_SUMMARY_CHARS ? line.slice(0, MAX_SUMMARY_CHARS - 1) + '…' : line
}

/**
 * The clipboard payload. Already-redacted fields only — this cannot widen what
 * the panel shows, because it reads the same records.
 *
 * `ctx.page` names the route the panel was READ on. Without it a pasted block
 * of records is ambiguous: every
 * record already carries the route it was recorded on, but nothing said which
 * of them was the page the reader was actually looking at.
 *
 * @param {object[]} recs
 * @param {{ version?: string, env?: string, page?: string }} [ctx]
 * @returns {string}
 */
export function formatRecords(recs, ctx) {
  const head = [
    `spool WUI diagnostics`,
    ctx && ctx.version ? `version ${displayVersion(ctx.version)}` : '',
    ctx && ctx.env ? `env ${ctx.env}` : '',
    ctx && ctx.page ? `read on ${normaliseRoute(ctx.page)}` : '',
  ].filter(Boolean).join(' · ')
  const body = (Array.isArray(recs) ? recs : []).map((r) => {
    const lines = [`${r.at} ${summariseRecord(r)}`]
    if (r.origin) lines.push(`  origin: ${r.origin}`)
    if (r.source) lines.push(`  source: ${r.source}`)
    if (r.route) lines.push(`  route:  ${r.route}`)
    if (r.message) lines.push(`  detail: ${r.message}`)
    if (r.count > 1) lines.push(`  count:  ${r.count} (last ${r.lastAt || r.at})`)
    return lines.join('\n')
  }).join('\n')
  return body ? `${head}\n${body}` : head
}
