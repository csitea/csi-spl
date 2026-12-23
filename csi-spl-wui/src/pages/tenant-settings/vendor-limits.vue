<!-- Tenant settings -> Token limits (SPL-9190, spec 192 row L9; owner
     HUM-10, t1 87d9662d msgs 90ee31b5 and 9b560746): every agent login of
     the workspace's boxes, one row per box, vendor and OS user, from
     GET /v1/vendor-limits: when its token expires, its weekly use, when the
     weekly limit resets, and when the box read it. Soonest expiry or reset
     first, each as a relative time ("in 2 h 10 min"); a row limited now,
     expired, or expiring within 24 h is marked. Biz owners and admins
     (vendor_logins.manage, as AI vendors); the hub re-checks the read. No
     token, key or email is on this page. -->
<template>
  <SettingsSection id="tenant-vendor-limits" :title="t('tenant_settings.vendor_limits.title')" data-test="tenant-settings-vendor-limits">
    <p v-if="forbidden" class="muted" role="alert" data-test="vlim-forbidden">{{ t('tenant_settings.vendor_limits.forbidden') }}</p>
    <p v-else-if="loading" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="loadError" class="vlim-error" role="alert" data-test="vlim-load-error">{{ loadError }}</p>
    <template v-else>
      <p class="muted vlim-hint">{{ t('tenant_settings.vendor_limits.hint') }}</p>
      <p v-if="view.rows.length === 0" class="muted vlim-hint" data-test="vlim-empty">{{ t('tenant_settings.vendor_limits.empty') }}</p>
      <div v-else class="vlim-wrap">
        <table class="vlim-table" data-test="vlim-table">
          <thead>
            <tr>
              <th scope="col">{{ t('tenant_settings.vendor_limits.col_box') }}</th>
              <th scope="col">{{ t('tenant_settings.vendor_limits.col_vendor') }}</th>
              <th scope="col">{{ t('tenant_settings.vendor_limits.col_user') }}</th>
              <th scope="col">{{ t('tenant_settings.vendor_limits.col_expires') }}</th>
              <th scope="col">{{ t('tenant_settings.vendor_limits.col_weekly') }}</th>
              <th scope="col">{{ t('tenant_settings.vendor_limits.col_reset') }}</th>
              <th scope="col">{{ t('tenant_settings.vendor_limits.col_read') }}</th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="r in shown"
              :key="r.box + '/' + r.kind + '/' + r.osUser"
              :class="{ 'vlim-alert': r.marks.alert }"
              data-test="vlim-row"
              :data-box="r.box"
              :data-kind="r.kind"
              :data-alert="r.marks.alert ? 'yes' : 'no'"
            >
              <td :data-label="t('tenant_settings.vendor_limits.col_box')">{{ r.box }}</td>
              <td :data-label="t('tenant_settings.vendor_limits.col_vendor')">{{ kindName(r.kind) }}</td>
              <td :data-label="t('tenant_settings.vendor_limits.col_user')">{{ r.osUser || t('tenant_settings.vendor_limits.status_row') }}</td>
              <td :data-label="t('tenant_settings.vendor_limits.col_expires')" :title="iso(r.expiresAt)">
                {{ relativeTime(t, r.expiresAt, now, locale) }}
                <span v-if="r.marks.expired" class="vlim-mark" data-test="vlim-expired">{{ t('tenant_settings.vendor_limits.expired') }}</span>
                <span v-else-if="r.marks.expiresSoon" class="vlim-mark" data-test="vlim-soon">{{ t('tenant_settings.vendor_limits.expires_soon') }}</span>
              </td>
              <td :data-label="t('tenant_settings.vendor_limits.col_weekly')">
                {{ r.weeklyPct === null ? t('tenant_settings.vendor_limits.unknown') : t('tenant_settings.vendor_limits.pct', { pct: r.weeklyPct }) }}
                <span v-if="r.marks.limited" class="vlim-mark" data-test="vlim-limited">{{ t('tenant_settings.vendor_limits.limited') }}</span>
              </td>
              <td :data-label="t('tenant_settings.vendor_limits.col_reset')" :title="iso(r.weeklyReset)">{{ relativeTime(t, r.weeklyReset, now, locale) }}</td>
              <td :data-label="t('tenant_settings.vendor_limits.col_read')" :title="iso(r.readAt)">{{ relativeTime(t, r.readAt, now, locale) }}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </template>
  </SettingsSection>
</template>

<script setup lang="ts">
import SettingsSection from '~/components/SettingsSection.vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useTenantSectionGate } from '~/composables/useTenantSectionGate'
import { normalizeVendorLimits, relativeTime, rowMarks, vendorLimitsErrorKey } from '~/utils/vendor-limits.mjs'

type VendorLimitsApi = { vendorLimits: () => Promise<unknown> }

const { t, te, locale } = useI18n({ useScope: 'global' })
const api = useSpoolApi() as unknown as VendorLimitsApi

/* the relative times move on this often; the rows are read again this often */
const TICK_MS = 30_000
const RELOAD_MS = 5 * 60_000
const view = ref(normalizeVendorLimits(null))
const loading = ref(true)
const loadError = ref('')
/* the hub's clock at the read, moved on by the page's own since then */
const readAt = ref(0)
const now = ref(Date.now())
let tick: ReturnType<typeof setInterval> | null = null
let reloads: ReturnType<typeof setInterval> | null = null

const shown = computed(() => view.value.rows.map((r) => ({ ...r, marks: rowMarks(r, now.value) })))

function kindName(kind: string): string {
  const key = 'tenant_settings.agent_keys.kind.' + kind
  return te(key) ? t(key) : kind
}

function iso(at: number | null): string {
  return at === null ? '' : new Date(at).toISOString()
}

async function reload() {
  try {
    view.value = normalizeVendorLimits(await api.vendorLimits())
    readAt.value = Date.now()
    now.value = view.value.now
    loadError.value = ''
  } catch (e) {
    loadError.value = t(vendorLimitsErrorKey(e))
  } finally {
    loading.value = false
  }
}

function start() {
  void reload()
  tick = setInterval(() => { now.value = view.value.now + (Date.now() - readAt.value) }, TICK_MS)
  reloads = setInterval(() => { void reload() }, RELOAD_MS)
}

const { denied: forbidden } = useTenantSectionGate('vendor-limits', start)
onBeforeUnmount(() => {
  if (tick) clearInterval(tick)
  if (reloads) clearInterval(reloads)
})
</script>

<style scoped>
.vlim-hint { margin: 0 0 10px; }
.vlim-error { color: var(--color-danger); overflow-wrap: anywhere; }
.vlim-wrap { overflow-x: auto; max-width: 100%; }
.vlim-table { width: 100%; border-collapse: collapse; font-size: 0.875rem; }
.vlim-table th, .vlim-table td { padding: 6px 8px; text-align: start; border-bottom: 1px solid var(--color-border); vertical-align: middle; overflow-wrap: anywhere; }
.vlim-table th { font-weight: 600; color: var(--color-muted); font-size: 0.8125rem; }
.vlim-alert td { background: color-mix(in srgb, var(--color-warn) 14%, transparent); }
.vlim-mark { display: inline-block; margin-inline-start: 6px; padding: 0 6px; border: 1px solid var(--color-warn); border-radius: var(--radius-xs); font-size: 0.75rem; font-weight: 600; }
/* phones: one card per login instead of a wide table */
@media (max-width: 820px) {
  .vlim-table thead { display: none; }
  .vlim-table, .vlim-table tbody, .vlim-table tr, .vlim-table td { display: block; width: 100%; }
  .vlim-table tr { border-bottom: 1px solid var(--color-border); padding: 8px 0; }
  .vlim-table td { border: 0; padding: 2px 0; }
  .vlim-table td::before { content: attr(data-label) ": "; color: var(--color-muted); font-weight: 600; }
}
</style>
