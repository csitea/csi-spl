<!-- One box's row of one vendor in Settings -> AI vendors (spec 192 7.2,
     5.3; row L6): its state word (done, waiting for the code, failed with
     the box's reason, offline, re-join needed ...), where the login came
     from (signed in here, or copied from another box), the account label
     with the name an admin gave it, the plan, the expiry ("renews itself")
     and the weekly use. While this member's sign-in waits for the code, the
     relay panel takes it (components/SigninRelayPanel.vue). The box's own
     ops: Log in, Renew (only when expired), Log out. A box whose CLI the
     relay cannot drive (no_relay, spec 5.2) says "sign in at the terminal"
     and offers no Log in, Switch account or Renew; Log out stays. -->
<template>
  <li class="avr" data-test="av-row" :data-box="row.box" :data-word="row.word" :data-no-relay="row.noRelay ? '1' : '0'">
    <div class="avr-head">
      <strong class="avr-box">{{ row.box }}</strong>
      <span data-test="av-word">{{ t('tenant_settings.vendor_logins.word.' + row.word, { reason: row.reason }) }}</span>
      <span v-if="row.word === 'done'" class="muted" data-test="av-source">{{ source }}</span>
    </div>
    <p v-if="row.noRelay" class="muted avr-line" data-test="av-no-relay">{{ t('tenant_settings.vendor_logins.no_relay') }}</p>
    <p v-if="facts" class="muted avr-line" data-test="av-facts">{{ facts }}</p>
    <AiVendorLabelName
      v-if="row.login.account"
      :account="row.login.account"
      :name="labelName"
      :editable="actions"
      @save="(name: string) => emit('label', row.login.account, name)"
    />
    <SigninRelayPanel v-if="mine && row.relay" :kind="kind" :relay="row.relay.relay" @settled="emit('settled')" />
    <div v-if="actions" class="avr-actions">
      <button v-if="canLogin" type="button" class="btn ghost" :disabled="busy" data-test="av-login" @click="emit('op', 'login')">
        {{ t('tenant_settings.vendor_logins.login') }}
      </button>
      <button v-if="canRenew" type="button" class="btn ghost" :disabled="busy" data-test="av-renew" @click="emit('op', 'renew')">
        {{ t('tenant_settings.vendor_logins.renew') }}
      </button>
      <button v-if="canLogout" type="button" class="btn ghost" :disabled="busy" data-test="av-logout" @click="emit('op', 'logout')">
        {{ t('tenant_settings.vendor_logins.logout') }}
      </button>
    </div>
  </li>
</template>

<script setup lang="ts">
import AiVendorLabelName from '~/components/AiVendorLabelName.vue'
import SigninRelayPanel from '~/components/SigninRelayPanel.vue'
import { isoDateTime } from '~/utils/date-iso.mjs'
import type { vendorBoxRow } from '~/utils/vendor-logins.mjs'

type Row = ReturnType<typeof vendorBoxRow>

const props = defineProps<{ row: Row, kind: string, actions: boolean, mine: boolean, labelName: string, busy: boolean }>()
const emit = defineEmits<{ op: [op: string], label: [account: string, name: string], settled: [] }>()

const { t } = useI18n({ useScope: 'global' })

const when = (iso: string) => isoDateTime(iso) || iso
const online = computed(() => !['offline', 'pending', 'rejoin_needed'].includes(props.row.word))
const canLogin = computed(() => online.value && !props.row.noRelay && ['none', 'failed'].includes(props.row.word))
const canRenew = computed(() => online.value && !props.row.noRelay && props.row.word === 'expired')
const canLogout = computed(() => online.value && ['yes', 'expired', 'limited'].includes(props.row.login.signedIn))

const source = computed(() => {
  if (props.row.source === 'here') return t('tenant_settings.vendor_logins.here')
  return props.row.from ? t('tenant_settings.vendor_logins.copied_from', { box: props.row.from }) : t('tenant_settings.vendor_logins.copied')
})

/* plan, expiry and weekly use, each only when the box reported it (5.3) */
const facts = computed(() => {
  const l = props.row.login
  if (l.signedIn !== 'yes' && l.signedIn !== 'limited') return ''
  const out = []
  if (l.plan) out.push(t('tenant_settings.vendor_logins.plan', { plan: l.plan }))
  if (l.expiresAt) out.push(t('tenant_settings.vendor_logins.expires', { at: when(l.expiresAt) }))
  if (l.weeklyPct === null) out.push(t('tenant_settings.vendor_logins.weekly_unknown'))
  else out.push(t('tenant_settings.vendor_logins.weekly', { pct: l.weeklyPct }))
  if (l.weeklyReset) out.push(t('tenant_settings.vendor_logins.weekly_reset', { at: when(l.weeklyReset) }))
  return out.join(' · ')
})
</script>

<style scoped>
.avr { display: flex; flex-direction: column; gap: 4px; padding: 6px 0 6px 12px; border-left: 2px solid var(--color-border); }
.avr-head { display: flex; align-items: baseline; gap: 10px; flex-wrap: wrap; }
.avr-box { overflow-wrap: anywhere; }
.avr-line { margin: 0; }
.avr-actions { display: flex; gap: 8px; flex-wrap: wrap; }
</style>
