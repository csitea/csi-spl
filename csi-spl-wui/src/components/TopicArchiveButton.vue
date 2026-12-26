<!-- SPL-7707 (owner HUM-10, t1 1ac0a6c0 msg 66be9522: "The archive action
     button should be where the current pause button is, the pause button
     should be where the current discussion loops button is"). On a phone the
     open topic's header carries Archive on row 1, in Pause's old place after
     the title; Pause moved to row 2, the slot Discussion loops left
     (SPL-7643). The owner then asked the same on a desktop (msg 02af97e3):
     Archive in the header where "Pause agents" was, Pause agents in the card
     menu (⋯) only. SPL-9685: both are on the issues row now, at every width
     (TopicHeadBand.vue). The pill and its label are Pause's (TopicPauseControl); on
     a phone it is the icon alone, with a 44 px tap area. Shown to whom the card
     menu's Archive is (mayArchiveTopic on the opening card), while the topic
     is live; once archived, the header's Archived badge unarchives. One tap
     archives, as the menu entry does: the same call (archiveTopic, which
     closes the pane through spool:topic-archived), the card leaves every
     feed, and the "Archived · Undo" note is offered. A refusal keeps its line
     under the button. Eager, as Pause was in this place: it paints with the
     title, so the title does not narrow when it mounts. -->
<template>
  <span v-if="shown" class="topic-archive" data-testid="topic-archive-control">
    <button
      type="button"
      class="topic-archive__btn"
      data-testid="topic-archive-btn"
      :disabled="busy"
      :aria-label="t('feed.msg_menu.archive')"
      :title="t('feed.msg_menu.archive')"
      @click="archive"
    >
      <UiIcon name="archive" :size="12" :stroke-width="2" />
      <span class="topic-archive__label">{{ t('feed.msg_menu.archive') }}</span>
    </button>
    <span class="topic-archive__note" :class="{ 'sr-only': !error }" role="status" data-testid="topic-archive-note">{{ error ? t(error) : '' }}</span>
  </span>
</template>

<script setup lang="ts">
import { useAccessStore } from '~/stores/access'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { useArchiveUndo } from '~/composables/useArchiveUndo'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { mayArchiveTopic, topicErrorKey } from '~/utils/topic-archive.mjs'
import type { SpoolMessage } from '~/types/spool'

const props = defineProps<{ taskId: string, card?: SpoolMessage | null, archivedAt?: string }>()
const { t } = useI18n({ useScope: 'global' })
const access = useAccessStore()
const { viewerId, dropEverywhere } = useMessageEdit()
const api = useSpoolApi()
const archiveUndo = useArchiveUndo()
const busy = ref(false)
const error = ref('')
/* the card menu's rule (MessageCard showTopicArchive); no card read yet = not shown */
const shown = computed(() => Boolean(props.taskId && props.card?.msg_id) && !props.archivedAt && mayArchiveTopic(props.card, viewerId.value, access.me))

async function archive() {
  const id = String(props.card?.msg_id || '')
  if (!id || busy.value) return
  busy.value = true
  error.value = ''
  try {
    await api.archiveTopic(id, true)
    dropEverywhere(id)
    archiveUndo.offerUndo(id, 'topic')
  } catch (e) {
    error.value = topicErrorKey(e, 'archive')
  } finally {
    busy.value = false
  }
}
</script>

<style scoped>
.topic-archive { display: inline-flex; align-items: center; gap: 6px; min-width: 0; }
.topic-archive__btn {
  position: relative;
  display: inline-flex;
  align-items: center;
  gap: 3px;
  padding: 1px 4px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  background: transparent;
  color: var(--color-muted);
  font-family: inherit;
  font-size: 0.75rem;
  line-height: 1.4;
  white-space: nowrap;
  cursor: pointer;
}
.topic-archive__btn::after {
  content: '';
  position: absolute;
  left: 50%;
  top: 50%;
  width: max(100%, var(--tap, 44px));
  height: max(100%, var(--tap, 44px));
  transform: translate(-50%, -50%);
}
.topic-archive__btn:hover { color: var(--color-fg); border-color: var(--color-fg); }
.topic-archive__btn:focus-visible { outline: 2px solid var(--color-accent, currentColor); outline-offset: 2px; }
.topic-archive__btn:disabled { cursor: progress; opacity: 0.6; }
/* as Pause was here (SPL-7320 / SPL-7386): the icon alone on a phone */
@media (max-width: 820px) {
  .topic-archive__btn { padding: 3px 3px; }
  .topic-archive__label { display: none; }
}
.topic-archive__note {
  color: var(--color-danger, var(--color-warn));
  font-size: 0.75rem;
}
</style>
