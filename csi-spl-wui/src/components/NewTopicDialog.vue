<!-- SPL-6883 (owner HUM-10, t1 0dc58c29, msgs 75b2dbf3 and 9365018d; spec
     189 section 9): the new-topic dialog the small plus beside the channel
     name opens. "a big modal diaglog ... similar to the size of the
     multicast prompt" (MulticastDialog.vue: UiDialog size md, its own
     MessageComposer), "which will actually be the input for the creation of
     the initial topic msg, aka the same thing could be don via 2 different
     ui paths". Its send is the composer's new-topic send: channel.send with
     no parent and is_parent 1, into the page's channel, so the hub sees the
     same request as a line typed into the composer with the topic pane
     closed. Esc, the close cross or Back on a phone (UiDialog's full-screen
     sheet) close it and nothing is sent. A refused send keeps it open with
     the text put back. Loaded lazily. -->
<template>
  <UiDialog :open="open" :title="t('new_topic.title', { channel: title })" size="md" @update:open="(v: boolean) => { if (!v) emit('close') }">
    <div class="nt" data-test="new-topic-dialog" :data-channel="title">
      <p class="nt__note" data-test="new-topic-label">{{ t('new_topic.label') }}</p>
      <div class="nt__composer" data-test="new-topic-composer">
        <MessageComposer :dock="false" :busy="sending" :placeholder="t('new_topic.placeholder')" @send="onSend" @ready="onReady" />
      </div>
      <p v-if="failed" class="nt__note issues-error" role="status" data-test="new-topic-error">{{ t('new_topic.failed') }}</p>
    </div>
  </UiDialog>
</template>

<script setup lang="ts">
import { useChannelStore } from '~/stores/channel'

const props = defineProps<{ open: boolean, title: string }>()
const emit = defineEmits<{ close: [] }>()
const { t } = useI18n({ useScope: 'global' })
const store = useChannelStore()
const sending = ref(false)
const failed = ref(false)
const box = ref<{ setText: (s: string) => void } | null>(null)

function onReady(b: { setText: (s: string) => void }) {
  box.value = b
}

watch(() => props.open, (v) => { if (v) failed.value = false })

/* the composer empties its box on emit: a refused send puts the text back.
   channelId is the composer's `in: #other` target (R7 N1), passed on as the
   page's composer does; none = this channel. */
async function onSend(text: string, _topic?: string, files?: File[], channelId?: string) {
  if (sending.value || !text.trim()) return
  sending.value = true
  failed.value = false
  try {
    const row = await store.send(text, undefined, files, channelId, 1)
    if (!row) throw new Error('not sent')
    emit('close')
  } catch {
    failed.value = true
    box.value?.setText(text)
  } finally {
    sending.value = false
  }
}
</script>

<style scoped>
.nt { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.5rem 1rem 1rem; min-height: 0; }
.nt__note { margin: 0; font-size: 0.875rem; }
</style>
