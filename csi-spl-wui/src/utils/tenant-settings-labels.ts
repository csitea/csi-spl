/**
 * The catalogue key of each Tenant settings section's nav label, by section
 * id (tenant-settings-nav.ts). Apart from the nav module on purpose (perf
 * round 25 row 01): the sidebar and the avatar menu import that one into the
 * first screen, and the splitter keeps every key a literal prefixes, so the
 * Performance label alone kept its page's title, hint and window strings
 * in the first screen's catalogue. Only pages/tenant-settings.vue imports
 * this file; i18n-more.client.ts merges the rest catalogue before that page
 * resolves.
 */
export const TENANT_SECTION_LABELS: Readonly<Record<string, string>> = {
  members: 'tenant_settings.members',
  agents: 'tenant_settings.agents',
  split: 'tenant_settings.split',
  'ai-vendors': 'tenant_settings.ai_vendors',
  'vendor-limits': 'tenant_settings.vendor_limits_nav',
  'agent-keys': 'tenant_settings.agent_keys_nav',
  takeover: 'tenant_settings.takeover',
  channels: 'tenant_settings.channels',
  general: 'tenant_settings.general',
  posts: 'tenant_settings.posts',
  hours: 'tenant_settings.hours',
  performance: 'tenant_settings.performance',
  'scheduled-tasks': 'tenant_settings.scheduled_tasks',
  'fleet-load': 'tenant_settings.fleet_load',
  'cost-allocation': 'tenant_settings.section_cost_allocation',
}
