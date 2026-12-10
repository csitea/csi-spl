/**
 * Spec 204 §§2.2-2.5, §4 (row QL-3): Qto document link parser, provenance
 * formatter, error-token mapper, and lazy reader for PromptSourceField.vue
 * and every WUI surface that accepts a Qto document link as a prompt source.
 *
 * Kept pure (no Vue / DOM / Nuxt imports) so node unit tests import it
 * directly. Listed in i18n-first-screen.mjs ON_DEMAND_COMPONENTS ("idle"), so
 * none of the `prompt_doc.*` keys it names enter the first-screen catalogue.
 */

/** @typedef {import('./prompt-doc').PromptDocLinkResult} PromptDocLinkResult */
/** @typedef {import('./prompt-doc').PromptDocResult} PromptDocResult */
/** @typedef {import('./prompt-doc').PromptDocClient} PromptDocClient */

/** Hard UTF-8 byte cap enforced by hub promptdoc.PromptDocMaxBytes (Spec 204 §2.4, N5). */
export const PROMPT_DOC_MAX_BYTES = 59 * 1024

/** Debounce interval (ms) while typing a Qto doc link in PromptSourceField. */
export const PROMPT_DOC_DEBOUNCE_MS = 300

/** Second-catalogue gate key for PromptSourceField.vue (never quoted on first screen). */
export const PROMPT_DOC_READY_KEY = 'prompt_doc.mode_link'

/** Max namespace slug depth matching Go promptdoc.maxNamespaceDepth (Spec 137 §2.1). */
const MAX_NAMESPACE_DEPTH = 7

/** Machine-readable error tokens matching Go promptdoc & Spec 204 §§2.5, 3.2. */
export const PROMPT_DOC_ERRORS = Object.freeze({
  INVALID_LINK: 'prompt_doc_invalid_link',
  NOT_FOUND: 'prompt_doc_not_found',
  RESTRICTED: 'prompt_doc_restricted',
  TOO_LARGE: 'prompt_doc_too_large',
  WRITERS_TOO_WIDE: 'prompt_doc_writers_too_wide',
  AUDIENCE_TOO_WIDE: 'prompt_doc_audience_too_wide',
  EMPTY: 'prompt_empty',
  TOO_LONG: 'prompt_too_long',
  MISSING_HEADING: 'prompt_missing_heading',
  AMBIGUOUS_HEADING: 'prompt_ambiguous_heading',
  MISSING_BLOCK: 'prompt_missing_block',
  MULTIPLE_BLOCKS: 'prompt_multiple_blocks',
  UNCLOSED_FENCE: 'prompt_unclosed_fence',
  AUTHOR_NO_DOCS_READ: 'author_no_docs_read',
  DEMO_EXCLUDED: 'demo_excluded',
  FORBIDDEN: 'forbidden',
})

const UUID_RE = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/
const LOCALE_RE = /^[a-z]{2}(?:-[a-zA-Z]{2,4})?$/
const NS_SLUG_RE = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/
const HTTP_SCHEME_RE = /^https?:\/\//i

const INVALID = Object.freeze({ ok: false, docId: '', error: PROMPT_DOC_ERRORS.INVALID_LINK })

/** True when s contains ASCII control chars, whitespace, or DEL (matches Go hasBadChar). */
function hasBadChar(s) {
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i)
    if (c <= 0x20 || c === 0x7f) return true
  }
  return false
}

/** Validate raw un-decoded path segments against /[<locale>/]workspace/docs[/<ns>...]. */
function validDocPath(rawPath) {
  if (!rawPath || !rawPath.startsWith('/') || rawPath.includes('%')) return false
  const p = rawPath.length > 1 && rawPath.endsWith('/') ? rawPath.slice(0, -1) : rawPath
  let segs = p.slice(1).split('/')
  if (segs.length >= 3 && segs[0] !== 'workspace' && LOCALE_RE.test(segs[0])) {
    segs = segs.slice(1)
  }
  if (segs.length < 2 || segs[0] !== 'workspace' || segs[1] !== 'docs') return false
  const ns = segs.slice(2)
  if (ns.length > MAX_NAMESPACE_DEPTH) return false
  if (ns.length > 0 && ns[0].toLowerCase() === 'repo') return false
  return ns.every((seg) => NS_SLUG_RE.test(seg))
}

/** Decode a single form-urlencoded query key or value (matches Go url.ParseQuery). */
function decodeQueryPart(raw) {
  try {
    return decodeURIComponent(raw.replace(/\+/g, ' '))
  } catch {
    return null
  }
}

/** Extract single canonical doc UUID from raw query string; rejects fs!=workspace or duplicate doc=. */
function parseDocQuery(rawQuery) {
  if (!rawQuery) return INVALID
  const docs = []
  for (const pair of rawQuery.split('&')) {
    if (!pair) continue
    const eq = pair.indexOf('=')
    const k = decodeQueryPart(eq < 0 ? pair : pair.slice(0, eq))
    const v = decodeQueryPart(eq < 0 ? '' : pair.slice(eq + 1))
    if (k === null || v === null) return INVALID
    if (k === 'fs' && v !== '' && v.toLowerCase() !== 'workspace') return INVALID
    if (k === 'doc') docs.push(v)
  }
  if (docs.length !== 1 || !UUID_RE.test(docs[0])) return INVALID
  return { ok: true, docId: docs[0].toLowerCase(), error: '' }
}

/** Split path?query#fragment into { rawPath, rawQuery } without normalizing `..` or `%xx`. */
function splitRawPathQuery(tail) {
  const hash = tail.indexOf('#')
  const noFrag = hash < 0 ? tail : tail.slice(0, hash)
  const q = noFrag.indexOf('?')
  return q < 0
    ? { rawPath: noFrag, rawQuery: '' }
    : { rawPath: noFrag.slice(0, q), rawQuery: noFrag.slice(q + 1) }
}

/** Extract raw path and query from an http(s):// URL while rejecting userinfo and bad hosts. */
function parseHttpParts(s) {
  if (!HTTP_SCHEME_RE.test(s)) return null
  let u
  try {
    u = new URL(s)
  } catch {
    return null
  }
  if ((u.protocol !== 'http:' && u.protocol !== 'https:') || !u.host || u.username || u.password) return null
  const afterScheme = s.slice(s.indexOf('://') + 3)
  const slash = afterScheme.indexOf('/')
  if (slash <= 0) return null
  if (afterScheme.slice(0, slash).includes('@')) return null
  return splitRawPathQuery(afterScheme.slice(slash))
}

/**
 * Parse any accepted Qto document link form or bare RFC 4122 UUID (Spec 204 §2.2),
 * matching Go `promptdoc.ParseLink` 1:1. Never fetches the URL or trusts host/scheme.
 *
 * @param {unknown} raw
 * @returns {PromptDocLinkResult}
 */
export function parsePromptDocLink(raw) {
  if (typeof raw !== 'string') return INVALID
  const s = raw.trim()
  if (!s || hasBadChar(s)) return INVALID
  if (UUID_RE.test(s)) return { ok: true, docId: s.toLowerCase(), error: '' }
  const parts = s.startsWith('/')
    ? (s.startsWith('//') ? null : splitRawPathQuery(s))
    : parseHttpParts(s)
  if (!parts || !validDocPath(parts.rawPath)) return INVALID
  return parseDocQuery(parts.rawQuery)
}

/**
 * True only when the entire string is a single valid Qto doc link (used for
 * the non-destructive smart-paste hint on an empty prompt textarea).
 *
 * @param {unknown} raw
 * @returns {boolean}
 */
export function isSinglePromptDocLink(raw) {
  return parsePromptDocLink(raw).ok
}

/**
 * Canonical workspace Qto document URL for a doc UUID (Spec 204 §3.1, §4.1).
 *
 * @param {string} docId
 * @returns {string}
 */
export function promptDocHref(docId) {
  const s = String(docId || '').trim().toLowerCase()
  return UUID_RE.test(s) ? `/workspace/docs?doc=${encodeURIComponent(s)}&view=doc` : ''
}

/**
 * Canonical provenance string `doc:<id>@r<rev>/<sha12>` (Spec 204 §2.3, W4).
 *
 * @param {string} docId
 * @param {number} rev
 * @param {string} contentSha
 * @returns {string}
 */
export function promptDocProvenance(docId, rev, contentSha) {
  const id = String(docId || '').trim().toLowerCase()
  const r = Number(rev) || 0
  const sha = String(contentSha || '').trim().toLowerCase()
  return id ? `doc:${id}@r${r}/${sha}` : ''
}

const ERROR_TOKEN_KEYS = Object.freeze({
  prompt_doc_invalid_link: 'prompt_doc.err.invalid_link',
  prompt_doc_not_found: 'prompt_doc.err.not_found',
  prompt_doc_restricted: 'prompt_doc.err.restricted',
  prompt_doc_too_large: 'prompt_doc.err.too_large',
  prompt_doc_writers_too_wide: 'prompt_doc.err.writers_too_wide',
  prompt_doc_audience_too_wide: 'prompt_doc.err.audience_too_wide',
  prompt_empty: 'prompt_doc.err.empty',
  prompt_too_long: 'prompt_doc.err.too_long',
  prompt_missing_heading: 'prompt_doc.err.missing_heading',
  prompt_ambiguous_heading: 'prompt_doc.err.ambiguous_heading',
  prompt_missing_block: 'prompt_doc.err.missing_block',
  prompt_multiple_blocks: 'prompt_doc.err.multiple_blocks',
  prompt_unclosed_fence: 'prompt_doc.err.unclosed_fence',
  author_no_docs_read: 'prompt_doc.err.author_no_docs_read',
  demo_excluded: 'prompt_doc.err.demo_excluded',
  forbidden: 'prompt_doc.err.forbidden',
})

/**
 * Extract the machine-readable error token from a hub error or string.
 *
 * @param {unknown} err
 * @returns {string}
 */
export function promptDocErrorToken(err) {
  if (typeof err === 'string') return err.trim()
  if (err && typeof err === 'object') {
    const tok = /** @type {{ token?: unknown, error?: unknown }} */ (err)
    if (typeof tok.token === 'string' && tok.token) return tok.token
    if (typeof tok.error === 'string' && tok.error) return tok.error
  }
  return ''
}

/**
 * Map a hub error or Spec 204 §2.5 error token to its `prompt_doc.err.*` i18n key.
 *
 * @param {unknown} err
 * @returns {string}
 */
export function promptDocErrorKey(err) {
  const token = promptDocErrorToken(err)
  if (token && Object.hasOwn(ERROR_TOKEN_KEYS, token)) return ERROR_TOKEN_KEYS[token]
  if (err && typeof err === 'object' && /** @type {{ status?: number }} */ (err).status === 403) {
    return ERROR_TOKEN_KEYS.forbidden
  }
  return 'prompt_doc.err.load_failed'
}

/**
 * Normalize a raw `GET /v1/workspace/doctree/{doc}/prompt` JSON body into a
 * typed PromptDocResult (Spec 204 §2.4).
 *
 * @param {Record<string, unknown>} raw
 * @returns {PromptDocResult}
 */
export function normalizePromptDocResult(raw) {
  const r = raw && typeof raw === 'object' ? raw : {}
  const text = String(r.text ?? '')
  return {
    doc: String(r.doc ?? '').toLowerCase(),
    title: String(r.title ?? ''),
    rev: Number(r.rev) || 0,
    item_id: String(r.item_id ?? '').toLowerCase(),
    item_rev: Number(r.item_rev) || 0,
    content_sha: String(r.content_sha ?? '').toLowerCase(),
    text,
    chars: Number(r.chars) || [...text].length,
    bytes: Number(r.bytes) || new TextEncoder().encode(text).length,
  }
}

/**
 * Fetch live prompt-doc metadata and extracted text via the lazy client
 * (`api.tasks('promptDoc', docId)` -> `GET /v1/workspace/doctree/{doc}/prompt`).
 *
 * @param {PromptDocClient} api
 * @param {string} docId
 * @param {{ signal?: AbortSignal }} [opts]
 * @returns {Promise<PromptDocResult>}
 */
export async function fetchPromptDoc(api, docId, opts) {
  const parsed = parsePromptDocLink(docId)
  if (!parsed.ok) {
    throw Object.assign(new Error('invalid prompt doc link'), { status: 400, token: PROMPT_DOC_ERRORS.INVALID_LINK })
  }
  const raw = await api.tasks('promptDoc', parsed.docId, opts)
  return normalizePromptDocResult(raw)
}
