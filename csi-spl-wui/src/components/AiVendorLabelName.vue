<!-- An account label of Settings -> AI vendors (spec 192 5.3; row L6): the
     label acct-<8 hex> a box reports for a login, and the name an admin may
     give it (stored on the hub: 1 to 40 letters, digits, spaces, - or _). A
     name with @ or any other character is refused here and by the hub (400
     bad_label_name), so no email-shaped name reaches a table (R1). -->
<template>
  <form class="avl" data-test="av-label" :data-account="account" @submit.prevent="save">
    <span class="muted">{{ t('tenant_settings.vendor_logins.account') }}</span>
    <code data-test="av-account">{{ account }}</code>
    <span v-if="!editable && name" data-test="av-label-name">{{ name }}</span>
    <template v-if="editable">
      <input
        v-model="draft"
        type="text"
        maxlength="40"
        :aria-label="t('tenant_settings.vendor_logins.label_name')"
        :placeholder="t('tenant_settings.vendor_logins.label_name')"
        data-test="av-label-input"
      >
      <button type="submit" class="btn ghost" :disabled="draft === name" data-test="av-label-save">{{ t('tenant_settings.vendor_logins.label_save') }}</button>
    </template>
    <span v-if="bad" class="avl-error" role="alert" data-test="av-label-error">{{ t('tenant_settings.vendor_logins.error.bad_label_name') }}</span>
  </form>
</template>

<script setup lang="ts">
import { labelNameOK } from '~/utils/vendor-logins.mjs'

const props = defineProps<{ account: string, name: string, editable: boolean }>()
const emit = defineEmits<{ save: [name: string] }>()

const { t } = useI18n({ useScope: 'global' })
const draft = ref(props.name)
const bad = ref(false)

watch(() => props.name, (n) => { draft.value = n })

function save() {
  const n = draft.value.trim()
  bad.value = !labelNameOK(n)
  if (!bad.value) emit('save', n)
}
</script>

<style scoped>
.avl { display: flex; align-items: baseline; gap: 8px; flex-wrap: wrap; }
.avl input { max-width: 16rem; }
.avl-error { color: var(--color-danger); }
</style>
