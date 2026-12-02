<!-- Settings -> AI vendors: who did what, when (spec 192 section 10; row
     L6). One line per box per op, newest first, as the hub sends it: the
     time, the member's name (the hub joins it), the vendor, the op, the box,
     the result word and the account label. No code, token, URL or email is
     ever in a row. -->
<template>
  <section class="ava" data-test="av-audit">
    <h3 class="ava-title">{{ t('tenant_settings.vendor_logins.audit_title') }}</h3>
    <p v-if="audit.length === 0" class="muted ava-line" data-test="av-audit-empty">{{ t('tenant_settings.vendor_logins.audit_empty') }}</p>
    <ul v-else class="ava-rows">
      <li v-for="(a, i) in audit" :key="i" class="ava-line" data-test="av-audit-row" :data-kind="a.kind" :data-op="a.op">
        {{ t('tenant_settings.vendor_logins.audit_row', {
          at: isoDateTime(a.at) || a.at, by: a.by, kind: t('tenant_settings.agent_keys.kind.' + a.kind),
          op: t('tenant_settings.vendor_logins.op.' + a.op), box: a.box, result: a.result,
        }) }}
        <code v-if="a.account">{{ a.account }}</code>
      </li>
    </ul>
  </section>
</template>

<script setup lang="ts">
import { isoDateTime } from '~/utils/date-iso.mjs'

defineProps<{ audit: Array<{ kind: string, box: string, op: string, by: string, at: string, result: string, account: string }> }>()

const { t } = useI18n({ useScope: 'global' })
</script>

<style scoped>
.ava { display: flex; flex-direction: column; gap: 6px; }
.ava-title { margin: 0; font-size: 1rem; }
.ava-rows { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 4px; }
.ava-line { margin: 0; overflow-wrap: anywhere; }
</style>
