<!-- Tenant settings -> Vendor split -> Code reviews (spec 115 section 13,
     SPL-7253; owner HUM-10, t1 c5f2991a msg cc80e1a0: "we need the settings
     for the code reviews here"). One row: the reviewer shares out of 100
     (the author's own vendor is never drawn) and the backup that takes a
     review none of them can; then the review policy: whether that backup
     may review an author of its own vendor, and how long an owner's per-row
     same-vendor exception lasts. Unset, it reads today's rule (owner msg
     10ce89de): agy 100, backup claude, no fallback, 24 h. Save stays off
     until a value differs from the stored one, so saving unchanged sends
     nothing. The checks that act on it are rows R2 and R3 of the section 13
     plan. tenant.settings. -->
<template>
  <SettingsSection id="tenant-split-reviews" :title="t('tenant_settings.split_reviews_title')" data-test="split-reviews">
    <p class="muted ts-hint" data-test="split-reviews-not-used">{{ t('tenant_settings.saved_not_used') }}</p>
    <p v-if="loading" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="loadError" class="ts-error" role="alert">{{ loadError }}</p>
    <form v-else-if="row" class="ts-form" @submit.prevent="save">
      <p class="muted ts-hint">{{ t('tenant_settings.split_reviews_hint') }}</p>
      <div class="sk-wrap">
        <table class="sk-table">
          <thead>
            <tr>
              <th scope="col">{{ t('tenant_settings.split_kind_col') }}</th>
              <th v-for="v in AGENT_SPLIT_KINDS" :key="v" scope="col">{{ t('tenant_settings.split_' + v) }}</th>
              <th scope="col">{{ t('tenant_settings.split_backup') }}</th>
              <th scope="col">{{ t('tenant_settings.split_main') }}</th>
            </tr>
          </thead>
          <tbody>
            <tr data-test="split-reviews-row">
              <th scope="row">
                {{ t('tenant_settings.split_kind_code_review') }}
                <span v-if="!anySet" class="sk-sub muted" data-test="split-reviews-default">{{ t('tenant_settings.split_default') }}</span>
              </th>
              <td v-for="v in AGENT_SPLIT_KINDS" :key="v">
                <input
                  v-model.number="row.weights[v]"
                  type="number" min="0" max="100" step="1" inputmode="numeric"
                  :aria-label="t('tenant_settings.split_kind_code_review') + ' ' + t('tenant_settings.split_' + v)"
                  :data-test="'split-reviews-' + v"
                  @input="notice = ''"
                >
              </td>
              <td>
                <select v-model="row.backup" :aria-label="t('tenant_settings.split_kind_code_review') + ' ' + t('tenant_settings.split_backup')" data-test="split-reviews-backup" @change="notice = ''">
                  <option v-for="v in AGENT_SPLIT_KINDS" :key="v" :value="v">{{ t('tenant_settings.split_' + v) }}</option>
                </select>
              </td>
              <td data-test="split-reviews-main">
                <span v-if="rule" class="ts-error" role="alert">{{ ruleText }}</span>
                <span v-else>{{ t('tenant_settings.split_' + main) }}</span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <label class="rv-check">
        <input v-model="fallback" type="checkbox" data-test="split-reviews-fallback" @change="notice = ''">
        <span>{{ t('tenant_settings.split_reviews_fallback') }}</span>
      </label>
      <label class="rv-hours">
        <span>{{ t('tenant_settings.split_reviews_hours') }}</span>
        <input v-model.number="hours" type="number" min="1" :max="REVIEW_POLICY_MAX_HOURS" step="1" inputmode="numeric" data-test="split-reviews-hours" @input="notice = ''">
      </label>
      <p v-if="hoursRule" class="ts-error" role="alert" data-test="split-reviews-hours-rule">{{ t('tenant_settings.split_rule_hours', { max: REVIEW_POLICY_MAX_HOURS }) }}</p>
      <div class="ts-actions">
        <button type="submit" class="btn" :disabled="busy || !dirty || !valid" data-test="split-reviews-save">{{ t('tenant_settings.save') }}</button>
        <button v-if="anySet" type="button" class="btn" :disabled="busy" data-test="split-reviews-reset" @click="reset">{{ t('tenant_settings.split_reset') }}</button>
        <p v-if="notice" class="ts-notice" role="status" data-test="split-reviews-notice">{{ notice }}</p>
        <p v-if="error" class="ts-error" role="alert" data-test="split-reviews-error">{{ error }}</p>
      </div>
    </form>
  </SettingsSection>
</template>

<script setup lang="ts">
import SettingsSection from '~/components/SettingsSection.vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useSessionStore } from '~/stores/session'
import { AGENT_SPLIT_KINDS, normalizeCodeReviews, REVIEW_POLICY_MAX_HOURS, reviewPolicyRule, SPLIT_REVIEW_KIND, splitKindRule, splitMainOf, tenantSettingsErrorKey } from '~/utils/tenant-settings.mjs'
import type { ReviewPolicy, SplitKindRow } from '~/utils/tenant-settings.mjs'

type EditRow = { weights: Record<string, number | string>, backup: string }

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const session = useSessionStore()

const stored = ref<{ row: SplitKindRow, policy: ReviewPolicy } | null>(null)
const row = ref<EditRow | null>(null)
const fallback = ref(false)
const hours = ref<number | string>(24)
const loading = ref(true)
const loadError = ref('')
const busy = ref(false)
const error = ref('')
const notice = ref('')

/** The row's weights as numbers; a blank or non-integer cell is -1 (the sum rule names it). */
function numbers(r: EditRow): Record<string, number> {
  const out: Record<string, number> = {}
  for (const v of AGENT_SPLIT_KINDS) {
    const raw = r.weights[v]
    const n = raw === '' ? NaN : Number(raw)
    out[v] = Number.isInteger(n) ? n : -1
  }
  return out
}

const hoursNum = computed(() => (hours.value === '' ? NaN : Number(hours.value)))
const rule = computed(() => (row.value ? splitKindRule(SPLIT_REVIEW_KIND, numbers(row.value), row.value.backup) : ''))
const hoursRule = computed(() => reviewPolicyRule(hoursNum.value))
const main = computed(() => (row.value ? splitMainOf(numbers(row.value)) : ''))
const ruleText = computed(() => {
  if (rule.value !== 'sum' || !row.value) return t('tenant_settings.split_rule_' + rule.value)
  const n = Object.values(numbers(row.value))
  return t('tenant_settings.split_sum', { n: n.some((x) => x < 0) ? '—' : String(n.reduce((a, b) => a + b, 0)) })
})
const anySet = computed(() => Boolean(stored.value && (stored.value.row.set || stored.value.policy.set)))

const rowDirty = computed(() => {
  const s = stored.value
  const r = row.value
  if (!s || !r) return false
  const n = numbers(r)
  return r.backup !== s.row.backup || AGENT_SPLIT_KINDS.some((v) => n[v] !== (s.row.weights as Record<string, number>)[v])
})
const policyDirty = computed(() => {
  const s = stored.value
  return Boolean(s && (fallback.value !== s.policy.sameVendorFallback || hoursNum.value !== s.policy.exceptionHours))
})
const dirty = computed(() => rowDirty.value || policyDirty.value)
const valid = computed(() => !rule.value && !hoursRule.value)

function take(body: unknown) {
  const s = normalizeCodeReviews(body)
  stored.value = s
  row.value = { weights: { ...s.row.weights }, backup: s.row.backup }
  fallback.value = s.policy.sameVendorFallback
  hours.value = s.policy.exceptionHours
}

async function load() {
  try {
    take(await api.getAgentSplit())
    loadError.value = ''
  } catch (e) {
    loadError.value = t(tenantSettingsErrorKey(e))
  } finally {
    loading.value = false
  }
}

async function send(kinds: Record<string, { weights: Record<string, number>, backup: string } | null>,
  policy: { same_vendor_fallback: boolean, exception_hours: number } | null | undefined) {
  busy.value = true
  error.value = ''
  notice.value = ''
  try {
    take(await api.patchAgentSplit(kinds, policy))
    notice.value = t('tenant_settings.saved')
  } catch (e) {
    error.value = t(tenantSettingsErrorKey(e))
  } finally {
    busy.value = false
  }
}

/** Only the changed part is sent: an unchanged row or policy stays as stored. */
async function save() {
  const r = row.value
  if (busy.value || !dirty.value || !valid.value || !r) return
  const kinds = rowDirty.value ? { [SPLIT_REVIEW_KIND]: { weights: numbers(r), backup: r.backup } } : {}
  const policy = policyDirty.value ? { same_vendor_fallback: fallback.value, exception_hours: hoursNum.value } : undefined
  await send(kinds, policy)
}

async function reset() {
  if (busy.value) return
  await send({ [SPLIT_REVIEW_KIND]: null }, null)
}

watch(() => session.state, (st) => {
  if (st === 'in' || api.mock) void load()
}, { immediate: true })
</script>

<style scoped>
.ts-form { display: flex; flex-direction: column; gap: 14px; }
.ts-hint { margin: 0; }
.sk-wrap { max-width: 100%; overflow-x: auto; }
.sk-table { border-collapse: collapse; font-size: 0.9em; }
.sk-table th, .sk-table td { padding: 4px 2px; text-align: left; vertical-align: middle; }
.sk-table thead th { font-weight: 600; white-space: nowrap; font-size: 0.85em; }
.sk-table tbody th { font-weight: 500; min-width: 6.5em; }
.sk-sub { display: block; font-size: 0.85em; font-weight: 400; }
.sk-table input, .rv-hours input {
  width: 3.4em;
  padding: 4px 4px;
  background: var(--color-surface);
  color: var(--color-fg);
  border: 1px solid var(--color-border-strong);
  appearance: textfield;
  -moz-appearance: textfield;
}
.sk-table input::-webkit-inner-spin-button,
.sk-table input::-webkit-outer-spin-button,
.rv-hours input::-webkit-inner-spin-button,
.rv-hours input::-webkit-outer-spin-button {
  -webkit-appearance: none;
  margin: 0;
}
.sk-table select {
  padding: 4px 4px;
  background: var(--color-surface);
  color: var(--color-fg);
  border: 1px solid var(--color-border-strong);
}
.rv-check, .rv-hours { display: flex; align-items: center; gap: 8px; }
.ts-actions { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.ts-notice { margin: 0; color: var(--color-ok); }
.ts-error { margin: 0; color: var(--color-danger); overflow-wrap: anywhere; }
@media (max-width: 820px) {
  .sk-table input, .sk-table select, .rv-hours input, .ts-actions .btn { min-height: var(--tap, 44px); }
}
</style>
