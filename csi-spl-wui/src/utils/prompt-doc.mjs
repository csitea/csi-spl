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
/** Exact Go unicode.IsSpace set (includes U+0085 NEL; excludes U+FEFF BOM). */
const GO_TRIM_RE = /^[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+|[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]+$/g
const HEX_PAIR_RE = /^[0-9a-fA-F]{2}$/
const OPT_PORT_RE = /^(?::[0-9]*)?$/
const INVALID_HOST_ASCII_RE = /[\\^`{|}]/
const IPV4_OCTET_RE = /^(?:0|[1-9][0-9]{0,2})$/
const IPV6_HEX_RE = /^[0-9a-fA-F]{1,4}$/

const INVALID = Object.freeze({ ok: false, docId: '', error: PROMPT_DOC_ERRORS.INVALID_LINK })

/** True when s contains ASCII control chars, whitespace, or DEL (matches Go hasBadChar). */
function hasBadChar(s) {
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i)
    if (c <= 0x20 || c === 0x7f) return true
  }
  return false
}

/** Validate %XX hex escapes (matches Go url.unescape for fragments: raw bytes allowed). */
function hasValidEscapes(s) {
  for (let i = 0; i < s.length; i++) {
    if (s.charCodeAt(i) === 0x25) {
      if (i + 2 >= s.length || !HEX_PAIR_RE.test(s.slice(i + 1, i + 3))) return false
      i += 2
    }
  }
  return true
}

/** Validate host/zone escapes & chars matching Go net/url unescape(encodeHost/encodeZone). */
function validHostUnescape(s, isZone) {
  let out = ''
  for (let i = 0; i < s.length; i++) {
    const ch = s[i]
    if (ch === '%') {
      const hex = s.slice(i + 1, i + 3)
      if (!HEX_PAIR_RE.test(hex)) return null
      const b = parseInt(hex, 16)
      if (!isZone) {
        if (b < 0x80 && b !== 0x25) return null
      } else if (b !== 0x25 && b !== 0x20) {
        if (b >= 0x80 || b <= 0x20 || b === 0x7f) return null
        const c = String.fromCharCode(b)
        if (INVALID_HOST_ASCII_RE.test(c) || '/?#@'.includes(c)) return null
      }
      out += String.fromCharCode(b)
      i += 2
    } else {
      if (ch.charCodeAt(0) < 0x80 && INVALID_HOST_ASCII_RE.test(ch)) return null
      out += ch
    }
  }
  return out
}

/** True when s is a valid dotted-quad IPv4 address (no leading zeros, matches netip.ParseAddr). */
function isValidIPv4(s) {
  const parts = s.split('.')
  if (parts.length !== 4) return false
  return parts.every((p) => IPV4_OCTET_RE.test(p) && Number(p) <= 255)
}

/** True when s is a valid IPv6 address (with optional embedded IPv4; matches netip.ParseAddr). */
function isValidIPv6Addr(s) {
  if (!s.includes(':')) return false
  const dc = s.indexOf('::')
  if (dc >= 0 && s.indexOf('::', dc + 2) >= 0) return false
  const halves = dc >= 0 ? [s.slice(0, dc), s.slice(dc + 2)] : [s]
  let groups = 0
  for (let h = 0; h < halves.length; h++) {
    const part = halves[h]
    if (!part) continue
    const segs = part.split(':')
    for (let i = 0; i < segs.length; i++) {
      const seg = segs[i]
      if (i === segs.length - 1 && h === halves.length - 1 && seg.includes('.')) {
        if (!isValidIPv4(seg)) return false
        groups += 2
      } else if (IPV6_HEX_RE.test(seg)) {
        groups += 1
      } else {
        return false
      }
    }
  }
  return dc >= 0 ? groups < 8 : groups === 8
}

/** Validate bracketed IPv6 literal + optional %25 zone + optional :port (matches Go parseHost). */
function validBracketedHost(host) {
  if (host.lastIndexOf('[') !== 0) return false
  const close = host.lastIndexOf(']')
  if (close <= 1) return false
  if (!OPT_PORT_RE.test(host.slice(close + 1))) return false
  const inner = host.slice(1, close)
  const zoneIdx = inner.indexOf('%25')
  let addrPart
  if (zoneIdx >= 0) {
    addrPart = validHostUnescape(inner.slice(0, zoneIdx), false)
    const zonePart = validHostUnescape(inner.slice(zoneIdx), true)
    if (addrPart === null || zonePart === null || zonePart.length <= 1) return false
  } else {
    addrPart = validHostUnescape(inner, false)
    if (addrPart === null) return false
  }
  return isValidIPv6Addr(addrPart)
}

/** Validate http(s) authority matching Go net/url parseAuthority + parseHost. */
function validHttpAuthority(authority) {
  if (!authority || authority.includes('@')) return false
  if (authority.includes('[')) return validBracketedHost(authority)
  const colon = authority.indexOf(':')
  if (colon >= 0 && !OPT_PORT_RE.test(authority.slice(colon))) return false
  return validHostUnescape(authority, false) !== null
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

/** Decode a single form-urlencoded query key or value as raw bytes (matches Go url.QueryUnescape). */
function unescapeQuery(raw) {
  let out = ''
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i]
    if (ch === '+') {
      out += ' '
    } else if (ch === '%') {
      const hex = raw.slice(i + 1, i + 3)
      if (!HEX_PAIR_RE.test(hex)) return null
      out += String.fromCharCode(parseInt(hex, 16))
      i += 2
    } else {
      out += ch
    }
  }
  return out
}

/** Extract single canonical doc UUID from raw query string (matches Go promptdoc.parseDocQuery). */
function parseDocQuery(rawQuery) {
  if (!rawQuery || rawQuery.includes(';')) return INVALID
  const docs = []
  for (const pair of rawQuery.split('&')) {
    if (!pair) continue
    const eq = pair.indexOf('=')
    const k = unescapeQuery(eq < 0 ? pair : pair.slice(0, eq))
    const v = unescapeQuery(eq < 0 ? '' : pair.slice(eq + 1))
    if (k === null || v === null) return INVALID
    if (k === 'fs' && v !== '' && v.toLowerCase() !== 'workspace') return INVALID
    if (k === 'doc') docs.push(v)
  }
  if (docs.length !== 1 || !UUID_RE.test(docs[0])) return INVALID
  return { ok: true, docId: docs[0].toLowerCase(), error: '' }
}

/** Split #fragment (validated) then ?query before extracting authority and path (matches Go url.Parse). */
function parseLinkParts(s) {
  const hash = s.indexOf('#')
  const beforeFrag = hash < 0 ? s : s.slice(0, hash)
  if (hash >= 0 && !hasValidEscapes(s.slice(hash + 1))) return null
  const q = beforeFrag.indexOf('?')
  const base = q < 0 ? beforeFrag : beforeFrag.slice(0, q)
  const rawQuery = q < 0 ? '' : beforeFrag.slice(q + 1)
  if (base.startsWith('/')) {
    if (base.startsWith('//')) return null
    return { rawPath: base, rawQuery }
  }
  if (!HTTP_SCHEME_RE.test(base)) return null
  const afterScheme = base.slice(base.indexOf('://') + 3)
  const slash = afterScheme.indexOf('/')
  if (slash <= 0) return null
  if (!validHttpAuthority(afterScheme.slice(0, slash))) return null
  return { rawPath: afterScheme.slice(slash), rawQuery }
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
  const s = raw.replace(GO_TRIM_RE, '')
  if (!s || hasBadChar(s)) return INVALID
  if (UUID_RE.test(s)) return { ok: true, docId: s.toLowerCase(), error: '' }
  const parts = parseLinkParts(s)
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
