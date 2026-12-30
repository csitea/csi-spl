<!-- SPL-9006 (owner HUM-10, poll 33255a08 answer B): the small mark of the
     `system` workspace (the repository docs) next to its name in the
     workspace switcher: the desktop list (TenantDropBox) and the phone sheet
     (TopBarTenantSheet). It takes the row's own colour, so it stays readable
     on the filled current row too. Any other workspace: nothing. -->
<template>
  <span v-if="tenant === SYSTEM_TENANT_ID" class="system-ws-badge" data-testid="system-ws-badge">{{ t('sidebar.tenant_system') }}</span>
</template>

<script setup lang="ts">
import { SYSTEM_TENANT_ID } from '~/utils/tenant-switcher.mjs'

defineProps<{ tenant: string }>()
const { t } = useI18n({ useScope: 'global' })
</script>

<style scoped>
.system-ws-badge {
  flex: 0 0 auto;
  padding: 1px 6px;
  border: 1px solid currentcolor;
  border-radius: var(--radius-pill, 999px);
  font-size: 0.625rem;
  font-weight: 600;
  line-height: 1.3;
  white-space: nowrap;
}
</style>
