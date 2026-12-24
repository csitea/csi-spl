/**
 * SPL-959 tenant hosts: the hops on arrival (plugins/tenant-host.client.ts
 * loads this only when NUXT_PUBLIC_TENANT_HOSTS=1).
 *   1. apex + ?tenant=<t>: the sign-in return (the OAuth callbacks are
 *      registered on the apex) and a tenant-tagged link go to t's host.
 *   2. apex + an old link's topic / message uuid (?topic=, ?thread=, ?in=,
 *      /t/<uuid>) that belongs to another of the viewer's tenants: that
 *      tenant's host, same path (GET /v1/view/locate/{id}). An issue key on
 *      the apex keeps meaning t1.
 *   3. signed in, not a member of the page's tenant: on the apex, go to the
 *      last used tenant; on a tenant host, say "not a member" (never data:
 *      the hub answers 403 not_member either way).
 * 047 B5 (SPL-1161): a hop goes only to a host that is up. A new tenant's
 * host is provisioned after the create or the payment (workflow 40: custom
 * domain + DNS + certificate, 15-60 min: SPL-6439), and a hop before that
 * lands on NXDOMAIN.
 * SPL-9407: the hub says whether it is up (GET /v1/view/host/{tenant}, for a
 * workspace the signed-in viewer is a member of). The page cannot find out by
 * itself: its CSP names the mapped tenant hosts, never a hidden workspace's,
 * so the browser refuses the probe of a host that is up. Only when the hub does
 * not say "ready" (signed out, not a member, still waiting, an older hub) is
 * <host>/build.json read (no-cors: reaching it is the answer), which gets
 * through for a mapped host. Neither: the sign-in return (1) stays where it is
 * and is asked again once the viewer is signed in, and a signed-in hop (1, 2,
 * 3) shows "the address is not ready yet" (no payment wording: a demo tenant's
 * host can be pending too, c7b6e8db) and asks again every PENDING_POLL_MS.
 */
import { watch } from 'vue'
import { apiBaseFor, validTenant } from './tenant.mjs'
import { setLinkSite } from './link-target.mjs'
import { safeRedirect } from './auth-client-core.mjs'
import { homeTenant, oldLinkId, tenantParamHop, tenantUrl } from './tenant-host.mjs'
import { pageTenant } from './tenant-host-core.mjs'

export const PENDING_POLL_MS = 30000
const PROBE_TIMEOUT_MS = 8000

/**
 * true when url's host answers (any response; no-cors, so reaching it is
 * enough); false for a bad url, a thrown fetch, or no answer in `timeoutMs`.
 */
export async function hostAnswers(url, fetchFn = globalThis.fetch, { timeoutMs = PROBE_TIMEOUT_MS } = {}) {
  let origin
  try {
    origin = new URL(String(url || '')).origin
  } catch {
    return false
  }
  const ctl = typeof AbortController === 'function' ? new AbortController() : null
  const timer = ctl ? setTimeout(() => ctl.abort(), timeoutMs) : null
  try {
    await fetchFn(`${origin}/build.json`, { mode: 'no-cors', cache: 'no-store', credentials: 'omit', signal: ctl?.signal })
    return true
  } catch {
    return false
  } finally {
    if (timer) clearTimeout(timer)
  }
}

/**
 * The session's active tenant `t` when it is not the page's and the claims
 * carry no `tenants` list. A native sign-in adopts the login answer's claims,
 * which name `t` but not the list (GET /session adds it), so right after a
 * buyer signs in on the apex homeTenant() has nothing to go on (measured on
 * dev 2026-09-30, b5paid1: t=b5paid1, tenants=[]). A list, when present, is
 * the authority: then this answers ''.
 */
export function activeElsewhere(claims, page) {
  const c = claims && typeof claims === 'object' ? claims : {}
  if (Array.isArray(c.tenants) && c.tenants.length) return ''
  const t = typeof c.t === 'string' ? c.t.trim() : ''
  return validTenant(t) && t !== page ? t : ''
}

/** GET a hub view path as JSON; null on a refusal, a failure or no answer in PROBE_TIMEOUT_MS. */
async function hubView(ctx, path) {
  const { base } = apiBaseFor(String(ctx.pub.apiBase || ''), ctx.page)
  if (!base) return null
  const ctl = typeof AbortController === 'function' ? new AbortController() : null
  const timer = ctl ? setTimeout(() => ctl.abort(), PROBE_TIMEOUT_MS) : null
  try {
    const res = await ctx.fetchFn(`${base}/v1/view/${path}`, { credentials: 'include', cache: 'no-store', signal: ctl?.signal })
    return res.ok ? await res.json() : null
  } catch {
    return null
  } finally {
    if (timer) clearTimeout(timer)
  }
}

/** What the hub says of tenant's host: 'ready', 'waiting', or '' (signed out, not a member, failed). */
async function hubHostState(ctx, tenant) {
  const body = await hubView(ctx, `host/${encodeURIComponent(tenant)}`)
  return body && (body.host === 'ready' || body.host === 'waiting') ? body.host : ''
}

/** true when tenant's host (that of url) is up; the apex always is, so nothing is asked. */
async function tenantAnswers(ctx, url, tenant) {
  if (ctx.apexOrigin && String(url).startsWith(ctx.apexOrigin + '/')) return true
  return (await hubHostState(ctx, tenant)) === 'ready' || hostAnswers(url, ctx.fetchFn)
}

/** A signed-in hop: go now, or say the address is being prepared and retry. */
async function tenantHopWhenReady(ctx, url, tenant) {
  const { win, pollMs } = ctx
  if (await tenantAnswers(ctx, url, tenant)) {
    win.location.replace(url)
    return
  }
  ctx.notMember.value = { tenant, home: '', pending: new URL(url).host }
  const tick = async () => {
    if (await tenantAnswers(ctx, url, tenant)) {
      win.location.replace(url)
      return
    }
    win.setTimeout(tick, pollMs)
  }
  win.setTimeout(tick, pollMs)
}

/** The tenant that owns old-link id; '' when off, unknown, failed or slow. */
async function tenantLocate(ctx, id) {
  const body = await hubView(ctx, `locate/${id}`)
  return body && typeof body.tenant === 'string' ? body.tenant : ''
}

/**
 * Where a sign-in return that waited on the apex goes once signed in: the same
 * page, and for the sign-in page (nothing left to do there) its ?redirect=.
 */
function signedInHop(hop) {
  const u = new URL(hop)
  const at = /^(\/[a-z]{2}(?:-[a-z]{2,4})?)?\/login\/?$/i.exec(u.pathname)
  return at ? u.origin + safeRedirect(u.searchParams.get('redirect') || (at[1] || '') + '/') : hop
}

/** Signed in: a waiting sign-in return goes to its workspace; an apex old link to its tenant; else the home tenant, or "not a member". */
async function tenantSignedIn(ctx) {
  const { page, apex, site, session, win } = ctx
  const here = () => win.location.pathname + win.location.search + win.location.hash
  if (ctx.hop && await hubHostState(ctx, ctx.hopTenant)) {
    await tenantHopWhenReady(ctx, signedInHop(ctx.hop), ctx.hopTenant)
    return
  }
  if (page === apex) {
    const id = oldLinkId(here())
    const owner = id ? await tenantLocate(ctx, id) : ''
    if (owner && owner !== apex) {
      await tenantHopWhenReady(ctx, tenantUrl(owner, site, apex, here()), owner)
      return
    }
  }
  const home = homeTenant(session.claims, page) || activeElsewhere(session.claims, page)
  if (!home) return
  if (page === apex) {
    await tenantHopWhenReady(ctx, tenantUrl(home, site, apex, '/'), home)
    return
  }
  ctx.notMember.value = { tenant: page, home: tenantUrl(home, site, apex, '/'), pending: '' }
}

/** Wait for the session to be signed in, then act once. */
function tenantWatchSession(ctx) {
  if (!ctx.page) return
  let done = false
  watch(() => ctx.session.state, async (state) => {
    if (state !== 'in' || done) return
    done = true
    await tenantSignedIn(ctx)
  }, { immediate: true })
}

/** The browser's fetch; as a member of ctx it throws "Illegal invocation" (SPL-9407). */
const plainFetch = (url, opts) => globalThis.fetch(url, opts)

/** `href` is the address as the document loaded it: the sign-in return's ?tenant= is read from it. */
export function bootTenantHost({ pub, page, session, notMember, win = window, fetchFn = plainFetch, pollMs = PENDING_POLL_MS, href = win.location.href }) {
  const site = String(pub.siteUrl || '')
  const apex = String(pub.tenant || '')
  const apexOrigin = tenantUrl(apex, site, apex, '/').replace(/\/$/, '')
  const hop = tenantParamHop(href, site, apex)
  const hopTenant = hop ? pageTenant(new URL(hop).hostname, site, apex) : ''
  const ctx = { pub, page, session, notMember, win, fetchFn, pollMs, site, apex, apexOrigin, hop, hopTenant }
  setLinkSite(site)

  if (hop) {
    /* the sign-in return: to a host not known to be up it stays here, and the
       session watch below asks again, and says why, once the viewer is signed in */
    void tenantAnswers(ctx, hop, hopTenant).then((ok) => (ok ? win.location.replace(hop) : tenantWatchSession(ctx)))
    return
  }
  tenantWatchSession(ctx)
}
