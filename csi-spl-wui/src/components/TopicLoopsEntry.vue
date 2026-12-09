<!-- Spec 182 "On a phone" (SPL-7622, owner HUM-10 t1 6b17215e msg 6b65f239:
     "Create the mobile interface for setting up the loops"). A topic card's
     Discussion loops… entry is desktop only (utils/msg-menu.mjs: the phone
     sheet is measured to fit whole, phone-card-menu.test.mjs, and has no
     free slot), so on a phone the open topic's header carries it: one 44 px
     icon button on row 2, beside the priority, for a viewer the workspace's
     "Who can archive topics" setting lets set loops (mayArchiveTopic on the
     opening card, as the card menu's entry). It opens the same
     TopicLoopsDialog, a full-screen sheet below 600 px (UiDialog). Mounted
     only on a phone (TopicPane, LiveTopicPane: LazyTopicLoopsEntry), so a
     desktop loads none of it; the dialog is lazy behind the tap. -->
<template>
  <span v-if="shown" class="topic-loops-entry" data-testid="topic-loops-entry">
    <button
      type="button"
      class="icon-btn topic-loops-entry__btn"
      data-testid="topic-loops-entry-btn"
      :aria-label="t('feed.msg_menu.topic_loops')"
      :title="t('feed.msg_menu.topic_loops')"
      aria-haspopup="dialog"
      @click="open = true"
    >
      <UiIcon name="refresh" :size="18" />
    </button>
    <LazyTopicLoopsDialog v-if="open" v-model:open="open" :task-id="taskId" />
  </span>
</template>

<script setup lang="ts">
import { useAccessStore } from '~/stores/access'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { mayArchiveTopic } from '~/utils/topic-archive.mjs'

const props = defineProps<{ taskId: string, card?: unknown }>()
const { t } = useI18n({ useScope: 'global' })
const access = useAccessStore()
const { viewerId } = useMessageEdit()
const open = ref(false)
/* the card menu's rule (MessageCard showTopicLoops); no card read yet = not shown */
const shown = computed(() => Boolean(props.taskId && props.card) && mayArchiveTopic(props.card, viewerId.value, access.me))
</script>

<style scoped>
.topic-loops-entry { order: 1; display: inline-flex; align-items: center; flex-shrink: 0; }
.topic-loops-entry__btn {
  display: inline-grid;
  place-items: center;
  min-width: var(--tap, 44px);
  min-height: var(--tap, 44px);
  padding: 0;
  color: var(--color-muted);
}
.topic-loops-entry__btn:hover,
.topic-loops-entry__btn:focus-visible { color: var(--color-fg); }
</style>
