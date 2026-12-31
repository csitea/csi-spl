<!-- Tenant settings -> General (specs/046 §4.5): the tenant's display name
     (the tenant switcher and the tab title, SPL-959), its default locale
     (the invite mail's language when the admin's own is not sent) and the
     issue key prefix (W16, spec 047), and who can archive topics (CLE-77819,
     owner 2026-09-30: a per-workspace setting, default everyone), and the
     marketing switch (spec 090 §15, MarketingSwitch.vue), the owner's
     Publish to LinkedIn list (SPL-1698, MarketingPublish.vue), the
     Facebook Pages and Instagram accounts (spec 090 T035,
     MarketingAccounts.vue), and "blocker to
     issue after N minutes" (BlockerIssueSetting.vue) and "stop a paused
     agent after N minutes" (PauseStopSetting.vue, SPL-7187), and the languages
     a document can be read in (spec 202 row W2). The hours keys
     (spec 107) are their own section, hours.vue.
     tenant.settings. -->
<template>
  <SettingsSection id="tenant-general" :title="t('tenant_settings.general_title')" data-test="tenant-settings-general">
    <p v-if="denied" class="muted" role="alert" data-test="tenant-section-forbidden">{{ t('tenant_settings.forbidden') }}</p>
    <p v-else-if="loading" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="loadError" class="ts-error" role="alert">{{ loadError }}</p>
    <form v-else class="ts-form" @submit.prevent="save">
      <label class="ts-field">
        <span>{{ t('tenant_settings.display_name') }}</span>
        <input
          v-model="name"
          type="text"
          maxlength="200"
          autocomplete="off"
          :placeholder="tenantId"
          data-test="tenant-general-name"
        >
        <small class="muted">{{ t('tenant_settings.display_name_hint', { id: tenantId }) }}</small>
      </label>
      <div class="ts-field">
        <span id="tenant-general-locale-label">{{ t('tenant_settings.default_locale') }}</span>
        <div class="ts-locale">
          <LocaleCombobox v-model="locale" test-prefix="tenant-general-locale" labelled-by="tenant-general-locale-label" />
          <button v-if="locale" type="button" class="btn ghost" data-test="tenant-general-locale-clear" @click="locale = ''">
            {{ t('tenant_settings.locale_clear') }}
          </button>
        </div>
        <small class="muted">{{ locale ? t('tenant_settings.default_locale_hint') : t('tenant_settings.default_locale_unset') }}</small>
      </div>
      <label v-if="stored?.issuePrefix" class="ts-field">
        <span>{{ t('tenant_settings.issue_prefix') }}</span>
        <input
          v-model="prefix"
          type="text"
          maxlength="10"
          autocomplete="off"
          spellcheck="false"
          class="ts-prefix"
          data-test="tenant-general-issue-prefix"
        >
        <small class="muted">{{ t('tenant_settings.issue_prefix_hint', { prefix: issuePrefixOf(prefix) || stored.issuePrefix }) }}</small>
      </label>
      <label class="ts-field">
        <span>{{ t('tenant_settings.archive_policy') }}</span>
        <select v-model="policy" class="ts-select" data-test="tenant-general-archive-policy">
          <option v-for="p in TOPIC_ARCHIVE_POLICY_OPTIONS" :key="p" :value="p">{{ t(`tenant_settings.archive_policy_${p}`) }}</option>
        </select>
        <small class="muted">{{ t('tenant_settings.archive_policy_hint') }}</small>
      </label>
      <div class="ts-actions">
        <button type="submit" class="btn" :disabled="busy || !dirty" data-test="tenant-general-save">{{ t('tenant_settings.save') }}</button>
        <p v-if="notice" class="ts-notice" role="status" data-test="tenant-general-notice">{{ notice }}</p>
        <p v-if="error" class="ts-error" role="alert" data-test="tenant-general-error">{{ error }}</p>
      </div>
    </form>
    <!-- spec 202 row W2: each box saves at once; hidden when the hub does not send the list -->
    <div v-if="!loading && !loadError && docLocales" class="ts-docs" role="group" :aria-busy="busy" aria-labelledby="tenant-doc-locales-title" aria-describedby="tenant-doc-locales-hint" data-test="tenant-doc-locales">
      <h4 id="tenant-doc-locales-title" class="ts-docs__title">{{ t('tenant_settings.doc_locales') }}</h4>
      <small id="tenant-doc-locales-hint" class="muted">{{ t('tenant_settings.doc_locales_hint') }}</small>
      <div class="ts-docs__list">
        <label v-for="l in locales" :key="l.code" class="ts-docs__row">
          <input
            type="checkbox"
            :checked="docLocales.includes(l.code)"
            :data-test="'tenant-doc-locale-' + l.code"
            @click="busy && $event.preventDefault()"
            @change="flipDoc(l.code, $event.target as HTMLInputElement)"
          >
          <span :lang="l.code">{{ l.name ?? l.code }}</span>
        </label>
      </div>
      <p v-if="docNotice" class="ts-notice" role="status" data-test="tenant-doc-locales-notice">{{ docNotice }}</p>
      <p v-if="docError" class="ts-error" role="alert" data-test="tenant-doc-locales-error">{{ docError }}</p>
    </div>
    <MarketingSwitch v-if="!loading && !loadError" @changed="mktKey++" />
    <MarketingPublish v-if="!loading && !loadError" :key="mktKey" />
    <!-- spec 090 T035: its own chunk; the wrapper keeps the async component off a bare v-if -->
    <div class="ts-contents">
      <MarketingAccounts v-if="!loading && !loadError" :key="mktKey" />
      <!-- spec 090 X row (SPL-5194): X accounts, their own chunk too -->
      <MarketingXAccounts v-if="!loading && !loadError" :key="mktKey" />
      <!-- spec 090 T041 (SPL-5258): LinkedIn company pages, their own chunk too -->
      <MarketingLinkedInPages v-if="!loading && !loadError" :key="mktKey" />
    </div>
    <BlockerIssueSetting v-if="!loading && !loadError" />
    <PauseStopSetting v-if="!loading && !loadError" />
  </SettingsSection>
</template>

<script setup lang="ts">
import SettingsSection from '~/components/SettingsSection.vue'
import LocaleCombobox from '~/components/LocaleCombobox.vue'
import MarketingSwitch from '~/components/MarketingSwitch.vue'
import MarketingPublish from '~/components/MarketingPublish.vue'
import BlockerIssueSetting from '~/components/BlockerIssueSetting.vue'
import PauseStopSetting from '~/components/PauseStopSetting.vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useTenantSectionGate } from '~/composables/useTenantSectionGate'
import { docLocalesPatch, issuePrefixOf, normalizeTenantSettings, tenantSettingsErrorKey, TOPIC_ARCHIVE_POLICY_OPTIONS } from '~/utils/tenant-settings.mjs'
import type { TenantSettings } from '~/utils/tenant-settings.mjs'

const MarketingAccounts = defineAsyncComponent(() => import('~/components/MarketingAccounts.vue'))
const MarketingXAccounts = defineAsyncComponent(() => import('~/components/MarketingXAccounts.vue'))
const MarketingLinkedInPages = defineAsyncComponent(() => import('~/components/MarketingLinkedInPages.vue'))
const { t, locales } = useI18n({ useScope: 'global' })
const api = useSpoolApi()

const stored = ref<TenantSettings | null>(null)
const tenantId = computed(() => stored.value?.tenantId || '')
const name = ref('')
const locale = ref('')
const prefix = ref('')
const policy = ref('everyone')
const loading = ref(true)
const mktKey = ref(0)
const loadError = ref('')
const busy = ref(false)
const error = ref('')
const notice = ref('')

const docLocales = computed(() => stored.value?.docLocales)
const docError = ref('')
const docNotice = ref('')

const prefixChanged = computed(() => {
  const s = stored.value
  if (!s?.issuePrefix) return false
  return prefix.value.trim().toUpperCase() !== s.issuePrefix
})
const dirty = computed(() => {
  const s = stored.value
  if (!s) return false
  return name.value.trim() !== s.displayName || locale.value !== s.defaultLocale || prefixChanged.value || policy.value !== s.topicArchivePolicy
})

function take(s: TenantSettings) {
  stored.value = s
  name.value = s.displayName
  locale.value = s.defaultLocale
  prefix.value = s.issuePrefix
  policy.value = s.topicArchivePolicy
}

async function load() {
  try {
    take(normalizeTenantSettings(await api.getTenantSettings()))
    loadError.value = ''
  } catch (e) {
    loadError.value = t(tenantSettingsErrorKey(e))
  } finally {
    loading.value = false
  }
}

async function save() {
  const s = stored.value
  if (!s || busy.value) return
  const patch: { display_name?: string, default_locale?: string, issue_prefix?: string, topic_archive_policy?: string } = {}
  if (name.value.trim() !== s.displayName) patch.display_name = name.value.trim()
  if (locale.value !== s.defaultLocale) patch.default_locale = locale.value
  if (policy.value !== s.topicArchivePolicy) patch.topic_archive_policy = policy.value
  if (prefixChanged.value) {
    const p = issuePrefixOf(prefix.value)
    if (!p) { error.value = t('tenant_settings.error.bad_prefix'); return }
    patch.issue_prefix = p
  }
  busy.value = true
  error.value = ''
  notice.value = ''
  try {
    take(normalizeTenantSettings(await api.patchTenantSettings(patch)))
    notice.value = t('tenant_settings.saved')
  } catch (e) {
    error.value = t(tenantSettingsErrorKey(e))
  } finally {
    busy.value = false
  }
}

/* one document language on or off; the unsaved fields of the form above stay as typed */
async function flipDoc(code: string, box: HTMLInputElement) {
  const s = stored.value
  if (!s?.docLocales || busy.value) return
  busy.value = true
  docError.value = ''
  docNotice.value = ''
  try {
    stored.value = { ...s, docLocales: normalizeTenantSettings(await api.patchTenantSettings(docLocalesPatch(s.docLocales, code, box.checked))).docLocales }
    docNotice.value = t('tenant_settings.saved')
  } catch (e) {
    box.checked = s.docLocales.includes(code)
    /* the hub's bad_setting line is about the workspace name */
    const key = tenantSettingsErrorKey(e)
    docError.value = t(key.endsWith('.bad_setting') ? 'tenant_settings.error.generic' : key)
  } finally {
    busy.value = false
  }
}

const { denied } = useTenantSectionGate('general', () => { void load() })
</script>

<style scoped>
.ts-contents { display: contents; }
.ts-form { display: flex; flex-direction: column; gap: 14px; }
.ts-field { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.ts-field input {
  max-width: 420px;
  min-width: 0;
  padding: 6px 8px;
  background: var(--color-surface);
  color: var(--color-fg);
  border: 1px solid var(--color-border-strong);
}
.ts-select {
  max-width: 420px;
  min-width: 0;
  padding: 6px 8px;
  background: var(--color-surface);
  color: var(--color-fg);
  border: 1px solid var(--color-border-strong);
}
.ts-prefix { max-width: 12ch; text-transform: uppercase; font-family: var(--font-mono, monospace); }
.ts-locale { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; }
.ts-docs { margin-top: 18px; padding-top: 14px; border-top: 1px solid var(--color-border); min-width: 0; }
.ts-docs__title { margin: 0 0 4px; font-size: 0.875rem; }
.ts-docs__list { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 9rem), 1fr)); gap: 0 12px; }
.ts-docs__row { display: flex; align-items: center; gap: 8px; min-height: var(--tap, 44px); min-width: 0; }
.ts-actions { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.ts-notice { margin: 0; color: var(--color-ok); }
.ts-error { margin: 0; color: var(--color-danger); overflow-wrap: anywhere; }
@media (max-width: 820px) {
  .ts-field input, .ts-select { max-width: none; min-height: var(--tap, 44px); }
  .ts-actions .btn, .ts-locale .btn { min-height: var(--tap, 44px); }
}
</style>
