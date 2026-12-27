// SPL-6413 (owner HUM-10, t1 bedfacca msg 3c421dd7): "the drop down of the
// workspaces MUST NOT BE VISIBLE in the login". The sign-in bar names the one
// workspace being signed into, never the list: the session's memberships fill
// the app shell's drop box only after the sign-in succeeded.
import { validTenant } from './tenant.mjs'

/** The name the sign-in bar shows on the apex (no workspace in the URL). */
export const LOGIN_APEX_LABEL = 'spool-hub'

/** Whether a Nuxt route name (with its `___<locale>` suffix) is the sign-in page. */
export function isLoginRoute(name) {
  return typeof name === 'string' && name.split('___')[0] === 'login'
}

/**
 * The workspace the sign-in bar names: the page host's tenant (a
 * `<t>.<apex>` host), else a valid `?tenant=`, else LOGIN_APEX_LABEL. The
 * apex tenant counts as the apex. Never a session's memberships: nothing
 * before a successful sign-in lists another workspace.
 *
 * @param {unknown} hostTenant the page host's tenant ('' = not a tenant host)
 * @param {unknown} queryTenant the ?tenant= value, or ''
 * @param {unknown} apexTenant the apex tenant (NUXT_PUBLIC_TENANT)
 * @returns {string}
 */
export function loginWorkspaceLabel(hostTenant, queryTenant, apexTenant) {
  const str = (v) => (typeof v === 'string' ? v.trim().toLowerCase() : '')
  const apex = str(apexTenant)
  for (const t of [str(hostTenant), str(queryTenant)]) {
    if (t && t !== apex && validTenant(t)) return t
  }
  return LOGIN_APEX_LABEL
}

/**
 * The browser tab's workspace name on the sign-in page (R7 W1): the bar's
 * label as "<label>.spool-hub", or plain "spool-hub" on the apex. Like the
 * label, never a session's memberships.
 *
 * @param {string} label loginWorkspaceLabel's result
 * @returns {string}
 */
export function loginTabName(label) {
  return !label || label === LOGIN_APEX_LABEL ? LOGIN_APEX_LABEL : `${label}.${LOGIN_APEX_LABEL}`
}

/**
 * SPL-9799: the workspace a sign-in on this page names to the hub (the
 * `tenant` of the social /start and of the password login, one value for
 * both). A valid `?tenant=` is an explicit choice and is sent as it is; the
 * page's workspace (a `<t>.<apex>` host, or this tab's remembered one) is
 * sent unless it is only the apex tenant the main page falls back to. On the
 * main page with nothing named it is '': the hub then binds the person's one
 * membership, or the workspace they are invited to (spec 026 FR-005), instead
 * of refusing every member of another workspace with "no access here yet"
 * (spec 010 FR-008 refuses a non-member of a NAMED workspace, and the main
 * page used to name the apex tenant for everyone).
 *
 * @param {unknown} queryTenant the ?tenant= value, or ''
 * @param {unknown} pageTenant the client's tenant (host, else remembered, else the apex)
 * @param {unknown} apexTenant the apex tenant (NUXT_PUBLIC_TENANT)
 * @returns {string}
 */
export function signInTenantFor(queryTenant, pageTenant, apexTenant) {
  const str = (v) => (typeof v === 'string' ? v.trim().toLowerCase() : '')
  const q = str(queryTenant)
  if (validTenant(q)) return q
  const p = str(pageTenant)
  return validTenant(p) && p !== str(apexTenant) ? p : ''
}
