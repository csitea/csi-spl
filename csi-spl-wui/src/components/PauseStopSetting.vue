<!-- "Stop a paused agent after N minutes", inside Tenant settings -> General
     under the blocker setting (SPL-7187, spec 179 3.3.2 step 5): a
     registered tenants.settings key (spec 098) saved through PATCH
     /v1/tenant/settings {settings: {...}}. A lane of a paused discussion
     still running N minutes after the pause has its work snapshotted and its
     agent process stopped (owner HUM-10, t1 8ed88c16: "let's put 17
     minutes", "configurable in the workspace settings level"); 1..1440,
     default 17. tenant.settings, like the page. Its own load and save, like
     BlockerIssueSetting. -->
<template>
  <div class="ps" data-test="tenant-pause-stop">
    <h4 class="ps-title">{{ t('tenant_settings.pause_stop_title') }}</h4>
    <p v-if="loading" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="loadError" class="ps-error" role="alert">{{ loadError }}</p>
    <form v-else class="ps-form" @submit.prevent="save">
      <label class="ps-field">
        <span>{{ t('tenant_settings.pause_stop_minutes') }}</span>
        <input v-model.number="form" type="number" inputmode="numeric" :min="PAUSE_STOP_RANGE.min" :max="PAUSE_STOP_RANGE.max" step="1" data-test="tenant-pause-stop-minutes">
        <small class="muted">{{ t('tenant_settings.pause_stop_hint', PAUSE_STOP_RANGE) }}</small>
      </label>
      <div class="ps-actions">
        <button type="submit" class="btn" :disabled="busy || !dirty" data-test="tenant-pause-stop-save">{{ t('tenant_settings.save') }}</button>
        <p v-if="notice" class="ps-notice" role="status" data-test="tenant-pause-stop-notice">{{ notice }}</p>
        <p v-if="error" class="ps-error" role="alert" data-test="tenant-pause-stop-error">{{ error }}</p>
      </div>
    </form>
  </div>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useSessionStore } from '~/stores/session'
import { tenantSettingsErrorKey } from '~/utils/tenant-settings.mjs'
import { PAUSE_STOP_DEFAULT, PAUSE_STOP_RANGE, pauseStopOf, pauseStopPatch } from '~/utils/pause-stop-settings.mjs'

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const session = useSessionStore()

const stored = ref(PAUSE_STOP_DEFAULT)
const form = ref<number | string>(PAUSE_STOP_DEFAULT)
const loading = ref(true)
const loadError = ref('')
const busy = ref(false)
const error = ref('')
const notice = ref('')

const dirty = computed(() => Object.keys(pauseStopPatch(stored.value, form.value)).length > 0)

function take(body: unknown) {
  stored.value = pauseStopOf((body as { settings?: unknown } | null)?.settings)
  form.value = stored.value
}

async function load() {
  try {
    take(await api.getTenantSettings())
    loadError.value = ''
  } catch (e) {
    loadError.value = t(tenantSettingsErrorKey(e))
  } finally {
    loading.value = false
  }
}

async function save() {
  if (busy.value || !dirty.value) return
  busy.value = true
  error.value = ''
  notice.value = ''
  try {
    take(await api.patchTenantSettings({ settings: pauseStopPatch(stored.value, form.value) }))
    notice.value = t('tenant_settings.saved')
  } catch (e) {
    error.value = t(tenantSettingsErrorKey(e))
  } finally {
    busy.value = false
  }
}

watch(() => session.state, (st) => {
  if (st === 'in' || api.mock) void load()
}, { immediate: true })
</script>

<style scoped>
.ps { display: flex; flex-direction: column; gap: 8px; margin-top: 18px; padding-top: 14px; border-top: 1px solid var(--color-border); min-width: 0; }
.ps-title { margin: 0 0 4px; font-size: 0.875rem; }
.ps-form { display: flex; flex-direction: column; gap: 14px; }
.ps-field { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.ps-field input {
  max-width: 10ch;
  min-width: 0;
  padding: 6px 8px;
  background: var(--color-surface);
  color: var(--color-fg);
  border: 1px solid var(--color-border-strong);
}
.ps-actions { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.ps-notice { margin: 0; color: var(--color-ok); }
.ps-error { margin: 0; color: var(--color-danger); overflow-wrap: anywhere; }
@media (max-width: 820px) {
  .ps-field input { max-width: none; min-height: var(--tap, 44px); }
  .ps-actions .btn { min-height: var(--tap, 44px); padding-block: 0; }
}
</style>
