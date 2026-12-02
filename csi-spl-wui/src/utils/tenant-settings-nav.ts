/**
 * Tenant settings (SPL-1037, specs/046): the sections and the entry gate.
 * One entry per child route of pages/tenant-settings.vue, in nav order;
 * `label` is a catalogue key and `perm` the permission the hub checks on
 * that section's routes. Kept tiny: the sidebar and the avatar menu import
 * it into the initial chunk.
 *
 * Like tenant-users.mjs this gate does NOT fail open: the entry and a
 * section show only when /v1/view/me listed the permission. The hub
 * re-checks every call (046 §3); hiding is convenience. Node tests import
 * this file through importTs.
 *
 * Fleet load is not a /v1/view/me permission. It is the operator workspace's
 * admin (GET /v1/operator/fleet-load; 403 operator.workspaces hides it).
 * The settings page probes and passes fleetLoad: true only after a 200.
 *
 * Cost allocation (SPL-5291, spec 143 costs-allocation.md) is not one
 * either: the operator workspace's admin (GET /v1/operator/cost-allocations
 * 200), or a customer admin holding a share to split (GET
 * /v1/tenant/cost-allocations with an item). costAlloc: true after either.
 */

/** `also`: other permissions that open the section too (any one of them) */
export type TenantSection = { id: string, label: string, perm: string, also?: string[] }
export type TenantSectionsOpts = { mock?: boolean, fleetLoad?: boolean, costAlloc?: boolean }
type TenantMe = { permissions?: string[] | null } | null | undefined

export const TENANT_SETTINGS_SECTIONS: TenantSection[] = [
  { id: 'members', label: 'tenant_settings.members', perm: 'members.invite' },
  { id: 'agents', label: 'tenant_settings.agents', perm: 'tenant.settings' },
  { id: 'split', label: 'tenant_settings.split', perm: 'tenant.settings' },
  // spec 192 section 8: each vendor's login on every box, biz owners and admins
  { id: 'ai-vendors', label: 'tenant_settings.ai_vendors', perm: 'vendor_logins.manage' },
  { id: 'agent-keys', label: 'tenant_settings.agent_keys_nav', perm: 'vendor_keys.manage' },
  { id: 'takeover', label: 'tenant_settings.takeover', perm: 'tenant.settings' },
  { id: 'channels', label: 'tenant_settings.channels', perm: 'tenant.settings' },
  { id: 'general', label: 'tenant_settings.general', perm: 'tenant.settings' },
  { id: 'posts', label: 'tenant_settings.posts', perm: 'tenant.settings' },
  // spec 107 FR-41: hours.norm (the product owner) opens Hours for the average field alone
  { id: 'hours', label: 'tenant_settings.hours', perm: 'tenant.settings', also: ['hours.norm'] },
  { id: 'performance', label: 'tenant_settings.performance', perm: 'tenant.settings' },
]

/** Shown only when the fleet-load probe succeeded. Not a me() permission. */
export const FLEET_LOAD_SECTION = { id: 'fleet-load', label: 'tenant_settings.fleet_load' }
/** Shown only when the cost-allocation probe found a door. Not a me() permission. */
const COST_ALLOC_SECTION = { id: 'cost-allocation', label: 'tenant_settings.section_cost_allocation' }

/**
 * Sections the mock gates like the hub when an e2e plays a role
 * (spool.mock.me): Agent keys and AI vendors are biz_owner and admin only
 * (spec 159 T7, spec 192 Q-1 A).
 */
const MOCK_GATED = new Set(['agent-keys', 'ai-vendors'])

/**
 * `me` is normalizeMe()'s shape. The mock build plays an admin; a role it
 * plays (me with a permission list) still loses the MOCK_GATED sections it
 * lacks the permission for.
 */
export function tenantSettingsSections(me: TenantMe, opts: TenantSectionsOpts = {}): TenantSection[] {
  const mock = Boolean(opts.mock)
  const perms = me && Array.isArray(me.permissions) ? me.permissions : null
  const base: TenantSection[] = mock
    ? TENANT_SETTINGS_SECTIONS.filter((s) => !perms || !MOCK_GATED.has(s.id) || sectionPermitted(s, perms))
    : filterByPerm(me)
  if (opts.fleetLoad) base.push(FLEET_LOAD_SECTION as TenantSection)
  if (opts.costAlloc) base.push(COST_ALLOC_SECTION as TenantSection)
  return base
}

function filterByPerm(me: TenantMe): TenantSection[] {
  const perms = me && Array.isArray(me.permissions) ? me.permissions : []
  return TENANT_SETTINGS_SECTIONS.filter((s) => sectionPermitted(s, perms))
}

/** Whether a holder of `perms` may open `s`: its perm, or one of `also`. */
function sectionPermitted(s: TenantSection, perms: readonly string[]): boolean {
  return perms.includes(s.perm) || Boolean(s.also && s.also.some((p) => perms.includes(p)))
}

/** Whether the bottom-left icon / the avatar menu row shows. */
export function tenantSettingsVisible(me: TenantMe, opts?: TenantSectionsOpts): boolean {
  return tenantSettingsSections(me, opts).length > 0
}

/**
 * The section id of a route path ('/tenant-settings/general',
 * '/fi/tenant-settings/fleet-load/'), '' when not a known section.
 */
export function tenantSettingsSectionOf(path: unknown): string {
  const m = /\/tenant-settings\/([a-z]+(?:-[a-z]+)*)\/?$/.exec(String(path || '').split(/[?#]/)[0])
  if (!m) return ''
  const id = m[1]
  if (id === FLEET_LOAD_SECTION.id || id === COST_ALLOC_SECTION.id) return id
  return TENANT_SETTINGS_SECTIONS.some((s) => s.id === id) ? id : ''
}
