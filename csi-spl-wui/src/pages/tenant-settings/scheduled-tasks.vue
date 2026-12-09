<!-- Tenant settings -> Scheduled tasks (spec 187 6.2, row S8, SPL-7559): every
     task of the workspace for its admins (tenant.settings; Settings stays
     admin-only, D23: a member reaches tasks through the "Scheduled tasks"
     dialog of a channel, a topic, an issue or an epic). Below it the
     Instance section, shown only to the admins of the instance-admin
     workspace (t1, D10). Both load on demand: the route record's preload
     list is in the entry chunk, and a short one keeps it off the first
     screen's budget (R7 g-885 W1). -->
<template>
  <SettingsSection id="tenant-scheduled-tasks-section" :title="t('tasks.title')" data-test="tenant-settings-scheduled-tasks">
    <p v-if="denied" class="muted" role="alert" data-test="tenant-section-forbidden">{{ t('tenant_settings.forbidden') }}</p>
    <template v-else-if="allowed">
      <ScheduledTasksManager />
      <ScheduledTasksInstance />
    </template>
    <p v-else class="muted">{{ t('common.loading') }}</p>
  </SettingsSection>
</template>

<script setup lang="ts">
import SettingsSection from '~/components/SettingsSection.vue'
const ScheduledTasksManager = defineAsyncComponent(() => import('~/components/ScheduledTasksManager.vue'))
const ScheduledTasksInstance = defineAsyncComponent(() => import('~/components/ScheduledTasksInstance.vue'))
import { useTenantSectionGate } from '~/composables/useTenantSectionGate'

const { t } = useI18n({ useScope: 'global' })
const { allowed, denied } = useTenantSectionGate('scheduled-tasks')
</script>
