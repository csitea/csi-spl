/**
 * Signed-out product screens go to /login. Only a settled 'out' qualifies
 * (isSignedOutVisitor): 'loading' is a probe in flight and 'unknown' is an
 * unreachable hub, so a redirect there would trap someone whose cookie is
 * still good. The mock tenant has no sign-in. Login, reset, verify and
 * checkout stay put so the redirect cannot loop.
 */
import { safeRedirect } from './auth-client-core.mjs'
import { isSignedOutVisitor } from './shell-bootstrap.mjs'

/** Shipped UI locales (nuxt.config I18N_LOCALES). `dm` is a route, not one of these. */
export const SIGNED_OUT_LOCALE_CODES = Object.freeze([
  'bg', 'fi', 'ru', 'en', 'sv', 'he', 'tr', 'mk', 'el',
  'lt', 'et', 'lv', 'sr', 'ro', 'uk', 'sk', 'pl', 'es', 'nl',
])

const LOCALE_CODES = new Set(SIGNED_OUT_LOCALE_CODES)

/**
 * Pathname with the locale prefix removed, no query or hash, no trailing slash.
 * @param {string} input
 * @returns {string}
 */
export function productPath(input) {
  const raw = String(input || '')
  let path = raw.split('#')[0].split('?')[0] || '/'
  if (path.length > 1 && path.endsWith('/')) path = path.slice(0, -1)
  if (!path.startsWith('/')) path = `/${path}`
  const parts = path.split('/')
  if (parts.length >= 2 && LOCALE_CODES.has(parts[1].toLowerCase())) {
    const rest = parts.slice(2).join('/')
    path = rest ? `/${rest}` : '/'
    if (path.length > 1 && path.endsWith('/')) path = path.slice(0, -1)
  }
  return path || '/'
}

const EXEMPT = [
  /^\/login(?:\/|$)/,
  /^\/reset-password(?:\/|$)/,
  /^\/verify-email(?:\/|$)/,
  /^\/checkout(?:\/|$)/,
]

/** @param {string} input */
export function isExemptScreen(input) {
  const p = productPath(input)
  return EXEMPT.some((re) => re.test(p))
}

/**
 * Roots of the product screens, each with everything below it. The member-only
 * pages (SPL-4513) used to mount for a visitor and read member endpoints (401
 * /v1/view/me, reporting, notes, archive, the hub socket). Keep in step with
 * the early script's roots (utils/signed-out-redirect-script.mjs).
 * /docs is not here: a doc marked public is read signed out, so the docs page
 * is its own door (pages/docs.vue, owner HUM-10 e3ce4c34). /releases waits for
 * the owner (SPL-4509 row 7). /calendar and /goals are not here either (SPL-4937):
 * /calendar sends a visitor to /public-calendar (pages/calendar.vue) and a goal
 * page reads a public roadmap signed out (composables/useRoadmapGoals.ts).
 */
export const PRODUCT_ROOTS = Object.freeze([
  '/channel', '/dm', '/t', '/settings',
  '/monitoring', '/reporting', '/notes', '/issues', '/archive', '/workspace/docs',
  '/agents', '/boxes', '/events', '/people', '/users', '/tenant-settings', '/views',
])

/** Product screens that replace themselves with /login once the session is 'out'. */
export function isProductScreen(input) {
  const p = productPath(input)
  if (isExemptScreen(p)) return false
  if (p === '/' || p === '/lobby' || p === '/search') return true
  return PRODUCT_ROOTS.some((root) => p === root || p.startsWith(`${root}/`))
}

/**
 * Login location for a settled signed-out visitor on a product screen.
 * Null means stay: not signed out, or this path must not redirect.
 * `redirect` is the path they asked for, passed through safeRedirect.
 * `ended` (HUM-10 fb8d109f): this browser held a session it did not sign
 * out of by hand (utils/session-recover.mjs), so the login page says the
 * session ended (`ended=1`) instead of greeting a stranger.
 * @param {string} fullPath
 * @param {unknown} sessionState
 * @param {boolean} [mock]
 * @param {boolean} [ended]
 * @returns {{ path: '/login', query: { redirect: string, ended?: '1' } } | null}
 */
export function signedOutLoginTarget(fullPath, sessionState, mock = false, ended = false) {
  if (!isSignedOutVisitor(sessionState, mock)) return null
  if (!isProductScreen(fullPath)) return null
  const query = { redirect: safeRedirect(String(fullPath || '/')) }
  return { path: '/login', query: ended ? { ...query, ended: '1' } : query }
}

/**
 * Address of the prerendered login document. `loginPath` is the locale-aware
 * path (`/login`, `/fi/login`). The redirect query is encoded once.
 * @param {string} loginPath
 * @param {string} redirect
 * @param {boolean} [ended]  add `ended=1` (see signedOutLoginTarget)
 * @returns {string}
 */
export function signedOutLoginHref(loginPath, redirect, ended = false) {
  const path = String(loginPath || '/login')
  const value = String(redirect || '')
  if (!value && !ended) return path
  const hashAt = path.indexOf('#')
  const hash = hashAt >= 0 ? path.slice(hashAt) : ''
  const before = hashAt >= 0 ? path.slice(0, hashAt) : path
  const joiner = before.includes('?') ? '&' : '?'
  const q = new URLSearchParams(value ? { redirect: value } : {})
  if (ended) q.set('ended', '1')
  return `${before}${joiner}${q.toString()}${hash}`
}
