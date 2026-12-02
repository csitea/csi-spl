<!-- Tenant settings -> AI vendors (spec 192 section 8, row L6; build plan
     v1.0 section 3.7): each agent vendor's login on every box of the
     workspace, for its biz owners and admins (vendor_logins.manage, Q-1 A).
     One card per vendor (components/AiVendorCard.vue), folded when the
     workspace's split gives the vendor 0; a row per box with its state, and
     Log in, Switch account, Renew and Log out (spec 5.1, 6). Mistral and Qwen
     take a key on Agent keys and only show their state here [Q-5 B]. The
     code the vendor shows is typed into the relay panel once and cleared;
     nothing on this page keeps it. Below, the audit: who did what, when
     (spec 10). The hub re-checks every call. -->
<template>
  <SettingsSection id="tenant-ai-vendors" :title="t('tenant_settings.vendor_logins.title')" data-test="tenant-settings-ai-vendors">
    <p v-if="forbidden" class="muted" role="alert" data-test="av-forbidden">{{ t('tenant_settings.vendor_logins.forbidden') }}</p>
    <p v-else-if="loading" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="loadError" class="av-error" role="alert" data-test="av-load-error">{{ loadError }}</p>
    <div v-else class="av">
      <p class="muted av-hint">{{ t('tenant_settings.vendor_logins.hint') }}</p>
      <p v-if="view.boxes.length === 0" class="muted av-hint" data-test="av-no-boxes">{{ t('tenant_settings.vendor_logins.no_boxes') }}</p>
      <AiVendorCard
        v-for="k in view.kinds"
        :key="k.kind"
        :kind="k"
        :view="view"
        :people="roster.people"
        :folded="split[k.kind] === 0"
        :opened="opened"
        :busy="busy === k.kind"
        :error="errors[k.kind] || ''"
        @op="runOp"
        @label="saveLabel"
        @settled="reload"
      />
      <AiVendorAudit :audit="view.audit" />
    </div>
  </SettingsSection>
</template>

<script setup lang="ts">
import SettingsSection from '~/components/SettingsSection.vue'
import AiVendorCard from '~/components/AiVendorCard.vue'
import AiVendorAudit from '~/components/AiVendorAudit.vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useTenantSectionGate } from '~/composables/useTenantSectionGate'
import { useRosterStore } from '~/stores/roster'
import { normalizeVendorLogins, vendorLoginsErrorKey } from '~/utils/vendor-logins.mjs'
import { normalizeTenantSettings } from '~/utils/tenant-settings.mjs'

type VendorLoginsApi = {
  vendorLogins: (op: 'list' | 'op' | 'label', kind?: string, body?: unknown) => Promise<unknown>
  getTenantSettings: () => Promise<unknown>
}

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi() as unknown as VendorLoginsApi
const roster = useRosterStore()

/* while a relay runs, the page reads the boxes again this often */
const POLL_MS = 3000
const view = ref(normalizeVendorLogins(null))
const split = ref<Record<string, number>>({})
const loading = ref(true)
const loadError = ref('')
const busy = ref('')
const errors = reactive<Record<string, string>>({})
/* the relays this member opened from here: the panel takes the code for those */
const opened = ref<string[]>([])
let timer: ReturnType<typeof setTimeout> | null = null

function stop() {
  if (timer) clearTimeout(timer)
  timer = null
}

/* a relay still running anywhere: read again soon */
function schedule() {
  stop()
  const running = view.value.boxes.some((b) => b.relays.some((r) => !['signed_in', 'signed_out', 'copied', 'ended', 'status', 'failed'].includes(r.state)))
  if (running) timer = setTimeout(() => { void reload() }, POLL_MS)
}

async function reload() {
  try {
    view.value = normalizeVendorLogins(await api.vendorLogins('list'))
    loadError.value = ''
  } catch (e) {
    loadError.value = t(vendorLoginsErrorKey(e))
  } finally {
    loading.value = false
  }
  schedule()
}

async function load() {
  /* the seats only name who restarts; a roster that fails to load leaves the names out */
  if (roster.people.length === 0) void roster.refresh().catch(() => {})
  try {
    split.value = normalizeTenantSettings(await api.getTenantSettings()).agentSplit as Record<string, number>
  } catch { /* no split read: every card stays open */ }
  await reload()
}

async function runOp(kind: string, op: string, box: string) {
  busy.value = kind
  errors[kind] = ''
  try {
    const ans = await api.vendorLogins('op', kind, box ? { op, box } : { op }) as { relays?: Record<string, string> } | null
    opened.value = [...opened.value, ...Object.values((ans && ans.relays) || {})]
    await reload()
  } catch (e) {
    errors[kind] = t(vendorLoginsErrorKey(e))
  } finally {
    busy.value = ''
  }
}

async function saveLabel(kind: string, account: string, name: string) {
  errors[kind] = ''
  try {
    await api.vendorLogins('label', account, { name })
    await reload()
  } catch (e) {
    errors[kind] = t(vendorLoginsErrorKey(e))
  }
}

const { denied: forbidden } = useTenantSectionGate('ai-vendors', () => { void load() })
onBeforeUnmount(stop)
</script>

<style scoped>
.av { display: flex; flex-direction: column; gap: 16px; }
.av-hint { margin: 0; }
.av-error { color: var(--color-danger); overflow-wrap: anywhere; }
</style>
