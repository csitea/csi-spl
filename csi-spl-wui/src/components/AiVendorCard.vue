<!-- One vendor's card in Settings -> AI vendors (spec 192 section 8, row
     L6): a row per box of the workspace (components/AiVendorBoxRow.vue) and
     the ops that reach every box at once: Log in (one sign-in, then a copy
     to the other boxes, spec 7.1), Switch account (spec 6.1) and Log out,
     the last two after a confirm that names the boxes and the running seats
     they restart or stop (spec 6.2). Above the first button that starts a
     sign-in the card says whose subscription it is, who uses it, and who can
     read its files on a shared box (spec 159 4.3). A vendor whose switch is
     off shows "not switched on" and no button; Mistral and Qwen show their state and
     link to Agent keys [Q-5 B]; a vendor the split gives 0 is folded. -->
<template>
  <details class="avc" data-test="av-card" :data-kind="kind.kind" :data-switch="kind.switchOn ? 'on' : 'off'" :open="!folded">
    <summary class="avc-head">
      <strong>{{ t('tenant_settings.agent_keys.kind.' + kind.kind) }}</strong>
      <span v-if="folded" class="muted" data-test="av-folded">{{ t('tenant_settings.vendor_logins.folded') }}</span>
    </summary>
    <p v-if="kind.keyKind" class="muted avc-line" data-test="av-key-kind">
      {{ t('tenant_settings.vendor_logins.key_kind') }}
      <NuxtLink :to="localePath('/tenant-settings/agent-keys')" data-test="av-agent-keys-link">{{ t('tenant_settings.vendor_logins.key_link') }}</NuxtLink>
    </p>
    <p v-else-if="!kind.switchOn" class="muted avc-line" data-test="av-switch-off">{{ t('tenant_settings.vendor_logins.switch_off') }}</p>
    <div v-if="actions && canLogin" class="avc-notice" data-test="av-sub-notice">
      <p class="avc-line">{{ t('tenant_settings.vendor_logins.subscription_notice') }}</p>
      <p class="avc-line">{{ t('tenant_settings.vendor_logins.shared_box_notice') }}</p>
    </div>
    <div v-if="actions" class="avc-actions">
      <button v-if="canLogin" type="button" class="btn" :disabled="busy" data-test="av-login-all" @click="emit('op', kind.kind, 'login', '')">
        {{ t('tenant_settings.vendor_logins.login_all') }}
      </button>
      <button v-if="canLogin && signedBoxes.length" type="button" class="btn" :disabled="busy" data-test="av-switch" @click="asking = 'switch'">
        {{ t('tenant_settings.vendor_logins.switch') }}
      </button>
      <button v-if="signedBoxes.length" type="button" class="btn ghost" :disabled="busy" data-test="av-logout-all" @click="asking = 'logout'">
        {{ t('tenant_settings.vendor_logins.logout_all') }}
      </button>
    </div>
    <ul class="avc-rows">
      <AiVendorBoxRow
        v-for="row in rows"
        :key="row.box"
        :row="row"
        :kind="kind.kind"
        :actions="actions"
        :mine="isMine(row)"
        :label-name="row.login.account ? view.labels[row.login.account] || '' : ''"
        :busy="busy"
        @op="(op: string) => emit('op', kind.kind, op, row.box)"
        @label="(acct: string, name: string) => emit('label', kind.kind, acct, name)"
        @settled="emit('settled')"
      />
    </ul>
    <p v-if="error" class="avc-error avc-line" role="alert" data-test="av-error">{{ error }}</p>
    <UiConfirm
      :open="asking !== ''"
      :title="t('tenant_settings.vendor_logins.' + (asking || 'logout') + '_title', { kind: name })"
      testid="av-confirm"
      :confirm-label="t('tenant_settings.vendor_logins.' + (asking || 'logout') + '_yes')"
      :busy-label="t('tenant_settings.vendor_logins.busy')"
      :busy="busy"
      @update:open="(v: boolean) => { if (!v) asking = '' }"
      @confirm="confirm"
    >
      <p data-test="av-confirm-boxes">{{ t('tenant_settings.vendor_logins.confirm_boxes', { boxes: signedBoxes.join(', ') }) }}</p>
      <p data-test="av-confirm-seats">{{ seats.length ? t('tenant_settings.vendor_logins.' + (asking || 'logout') + '_seats', { seats: seats.join(', ') }) : t('tenant_settings.vendor_logins.no_seats', { kind: name }) }}</p>
    </UiConfirm>
  </details>
</template>

<script setup lang="ts">
import AiVendorBoxRow from '~/components/AiVendorBoxRow.vue'
import UiConfirm from '~/components/UiConfirm.vue'
import { runningSeats, vendorBoxRow } from '~/utils/vendor-logins.mjs'
import type { normalizeVendorLogins } from '~/utils/vendor-logins.mjs'

type View = ReturnType<typeof normalizeVendorLogins>
type Row = ReturnType<typeof vendorBoxRow>

const props = defineProps<{
  kind: View['kinds'][number]
  view: View
  people: Array<{ id: string, box: string, online: boolean }>
  folded: boolean
  opened: string[]
  busy: boolean
  error: string
}>()
const emit = defineEmits<{
  op: [kind: string, op: string, box: string]
  label: [kind: string, account: string, name: string]
  settled: []
}>()

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const asking = ref<'' | 'switch' | 'logout'>('')

const name = computed(() => t('tenant_settings.agent_keys.kind.' + props.kind.kind))
const rows = computed(() => props.view.boxes.map((b) => vendorBoxRow(b, props.kind.kind, props.view.audit)))
/* no button for a key vendor, nor while the vendor's switch is off (spec 8) */
const actions = computed(() => !props.kind.keyKind && props.kind.switchOn)
/* a fan-out sign-in needs a box whose CLI the relay can drive */
const canLogin = computed(() => rows.value.some((r) => r.box && !r.noRelay && ['none', 'done', 'failed', 'expired', 'limited'].includes(r.word)))
const signedBoxes = computed(() => rows.value.filter((r) => ['yes', 'expired', 'limited'].includes(r.login.signedIn)).map((r) => r.box))
const seats = computed(() => runningSeats(props.people, props.kind.kind, signedBoxes.value))

function isMine(row: Row): boolean {
  return Boolean(row.relay && (row.relay.mine || props.opened.includes(row.relay.relay)))
}

function confirm() {
  const op = asking.value
  asking.value = ''
  if (op) emit('op', props.kind.kind, op, '')
}
</script>

<style scoped>
.avc { display: flex; flex-direction: column; gap: 8px; padding: 10px 0; border-top: 1px solid var(--color-border); }
.avc-head { display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap; cursor: pointer; }
.avc-line { margin: 0; }
.avc-notice { display: flex; flex-direction: column; gap: 4px; margin-top: 6px; overflow-wrap: anywhere; }
.avc-actions { display: flex; gap: 8px; flex-wrap: wrap; margin: 6px 0; }
.avc-rows { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 6px; }
.avc-error { color: var(--color-danger); overflow-wrap: anywhere; }
</style>
