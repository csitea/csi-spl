<!-- Spec 187 6.2 (D21, D23; row S8, SPL-7559): the ONE "Scheduled tasks"
     dialog, the same from a channel, a topic, an issue and an epic. It lists
     that object's tasks (GET /v1/tasks?channel=|topic=|issue=|epic=) with the
     workspace list's rows and actions under D3's rights, and its "New task"
     opens the editor with the scope bound to that object (D24). Mounted once
     by useScheduledTasksDialog (composables/useAddToNote.ts), which calls show(scope). Its strings are in
     the second catalogue (i18n-first-screen.mjs ON_DEMAND_COMPONENTS, idle):
     it renders once te('tasks.title') holds. -->
<template>
  <!-- spec 182 v0.19 (SPL-8580; HUM-10, t1 4111ef05 msg 49e29593): 90% of the screen both ways (xl) -->
  <UiDialog v-if="ready" v-model:open="open" :title="title" size="xl" draggable>
    <div class="sched-dialog" data-test="sched-dialog" :data-kind="scope?.kind" :data-id="scope?.id">
      <ScheduledTasksManager v-if="open && scope" :key="scope.kind + ':' + scope.id" :scope="scope" />
    </div>
  </UiDialog>
</template>

<script setup lang="ts">
import type { TaskScope } from '~/utils/scheduled-tasks'
import ScheduledTasksManager from '~/components/ScheduledTasksManager.vue'

const { t, te } = useI18n({ useScope: 'global' })
const ready = computed(() => te('tasks.title'))
const open = ref(false)
const scope = ref<TaskScope | null>(null)
const title = computed(() => (scope.value ? t(`tasks.dialog.title_${scope.value.kind}`, { name: scope.value.title || scope.value.id }) : t('tasks.title')))

function show(s: TaskScope) {
  scope.value = { ...s }
  open.value = true
}

defineExpose({ show })
</script>

<style scoped>
.sched-dialog { padding: 14px; min-width: 0; }
</style>
