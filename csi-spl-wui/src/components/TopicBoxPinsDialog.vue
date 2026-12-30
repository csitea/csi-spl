<!-- Spec 164 11.7 (row D6, SPL-10183): behind "Pin to box…" in a
     discussion's menus. "Same as the channel (default)", or "Only these
     boxes" with the workspace's boxes (GET /v1/pins takes the upload token,
     never the view token) plus a pinned one that left it. When the channel is
     pinned, a box outside its list is greyed out (owner QD2, msg 80ecfc2d:
     "Only on boxes that are in both lists"); one still ticked can be taken
     off. Mounted once by useTopicBoxPins, which calls show(taskId). Its
     strings wait in the second catalogue (i18n-first-screen.mjs, idle). -->
<template>
  <UiDialog :open="open && ready" :title="t('topic.box_pins.title')" size="md" @update:open="open = $event">
    <div class="topic-boxes" data-testid="topic-boxes">
      <p v-if="!loaded" class="muted">{{ t('common.loading') }}</p>
      <template v-else-if="!failed">
        <p v-if="channel" class="muted topic-boxes__line" data-testid="topic-boxes-channel">{{ channelPins.length ? t('topic.box_pins.channel_runs', { channel: channelName, boxes: channelPins.join(', ') }) : t('topic.box_pins.channel_any', { channel: channelName }) }}</p>
        <label class="topic-boxes__check">
          <input v-model="any" type="radio" name="topic-boxes-mode" :value="true" :disabled="busy" data-testid="topic-boxes-same">
          <span>{{ t(channel ? 'topic.box_pins.same' : 'channels.properties.boxes_any') }}</span>
        </label>
        <label class="topic-boxes__check">
          <input v-model="any" type="radio" name="topic-boxes-mode" :value="false" :disabled="busy" data-testid="topic-boxes-some">
          <span>{{ t('channels.properties.boxes_some') }}</span>
        </label>
        <div v-if="!any" class="topic-boxes__list" role="group" :aria-label="t('channels.properties.boxes_some')" data-testid="topic-boxes-list">
          <label v-for="c in choices" :key="c.box" class="topic-boxes__check" :class="{ 'topic-boxes__check--off': c.outside }">
            <input v-model="ticked" type="checkbox" :value="c.box" :disabled="busy || (c.outside && !ticked.includes(c.box))" :data-testid="'topic-box-' + c.box">
            <span>{{ c.box }}<small v-if="c.gone || c.outside" class="muted topic-boxes__why">{{ t(c.gone ? 'topic.box_pins.gone' : 'topic.box_pins.outside') }}</small></span>
          </label>
          <p v-if="choices.length === 0" class="muted topic-boxes__line" data-testid="topic-boxes-none">{{ t('channels.properties.boxes_none') }}</p>
        </div>
        <p v-if="!any && sharesNoBox(ticked, channelPins)" class="topic-boxes__line topic-boxes__warn" role="status" data-testid="topic-boxes-no-box">{{ t('topic.box_pins.no_box') }}</p>
      </template>
      <p v-if="error" class="invite-error" role="alert" data-testid="topic-boxes-error">{{ t(error) }}</p>
    </div>
    <template #footer>
      <div class="topic-boxes__actions">
        <button type="button" class="btn ghost" data-testid="topic-boxes-cancel" @click="open = false">{{ t('common.cancel') }}</button>
        <button type="button" class="btn" :disabled="!savable" data-testid="topic-boxes-save" @click="save">{{ t('channels.properties.boxes_save') }}</button>
      </div>
    </template>
  </UiDialog>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'
import { noteTopicBoxPins } from '~/composables/useTopicBoxPins'
import { noteError } from '~/composables/errorJournal.mjs'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { channelBoxPinsBody, workspaceBoxIds } from '~/utils/tenant-settings.mjs'
import { PIN_CLEARED_KEY, PIN_SAVED_KEY, normalizeTopicBoxPins, sharesNoBox, topicBoxChoices, topicBoxPinsErrorKey, type TopicBoxChoice } from '~/utils/topic-box-pins.mjs'
import { useChannelStore } from '~/stores/channel'

const { t, te } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const live = useLive()
const channels = useChannelStore()
const { tell } = useTopicBulkNotice()
const ready = computed(() => te('topic.box_pins.title'))

const open = ref(false)
const taskId = ref('')
const loaded = ref(false)
const failed = ref(false)
const busy = ref(false)
const error = ref('')
const channel = ref('')
const channelPins = ref<string[]>([])
const choices = ref<TopicBoxChoice[]>([])
const saved = ref<string[]>([])
const any = ref(true)
const ticked = ref<string[]>([])
/* one show() at a time: an answer for an earlier discussion is dropped */
let ticket = 0

const channelName = computed(() => String(channels.channels.find((c) => String(c.channel_id || '') === channel.value)?.name || channel.value))
const wanted = computed(() => channelBoxPinsBody(any.value, ticked.value).box_pins)
const savable = computed(() => loaded.value && !failed.value && !busy.value && (any.value || wanted.value.length > 0) && wanted.value.join() !== saved.value.join())

/* the upload token; a 401 door redials for a fresh one once, as the channel's Boxes does */
async function readWorkspacePins() {
  try {
    return await api.listPins(await live.freshUploadToken())
  } catch (e) {
    if ((e as { status?: number })?.status !== 401) throw e
    return api.listPins(await live.freshUploadToken(true))
  }
}

async function show(id: string) {
  const my = ++ticket
  taskId.value = id
  loaded.value = false
  failed.value = false
  busy.value = false
  error.value = ''
  open.value = true
  try {
    const [own, all] = await Promise.all([withSessionRetry(api, () => api.getTopicBoxPins(id)), readWorkspacePins()])
    if (my !== ticket) return
    const pins = normalizeTopicBoxPins(own)
    channel.value = pins.channel
    channelPins.value = pins.channelPins
    saved.value = pins.boxPins
    ticked.value = [...pins.boxPins]
    any.value = pins.boxPins.length === 0
    choices.value = topicBoxChoices(workspaceBoxIds(all), pins.boxPins, pins.channelPins)
    noteTopicBoxPins(id, pins.boxPins)
  } catch (e) {
    if (my !== ticket) return
    failed.value = true
    error.value = topicBoxPinsErrorKey(e, true)
    noteError({ source: 'topic-box-pins', name: 'TopicBoxPinsDialog.show', message: error.value, error: e })
  } finally {
    if (my === ticket) loaded.value = true
  }
}

async function save() {
  if (!savable.value) return
  const my = ticket
  const id = taskId.value
  const boxes = wanted.value
  busy.value = true
  error.value = ''
  try {
    const got = normalizeTopicBoxPins(await withSessionRetry(api, () => api.setTopicBoxPins(id, boxes)))
    noteTopicBoxPins(id, got.boxPins)
    tell(got.boxPins.length ? PIN_SAVED_KEY : PIN_CLEARED_KEY, 1, 1)
    if (my === ticket) open.value = false
  } catch (e) {
    if (my === ticket) error.value = topicBoxPinsErrorKey(e)
  } finally {
    if (my === ticket) busy.value = false
  }
}

defineExpose({ show })
</script>

<style scoped>
.topic-boxes { display: flex; flex-direction: column; gap: 8px; padding: 14px; min-width: 0; }
.topic-boxes__line { margin: 0; overflow-wrap: anywhere; }
.topic-boxes__check { display: flex; align-items: center; gap: 8px; min-width: 0; }
.topic-boxes__check > span { min-width: 0; overflow-wrap: anywhere; }
.topic-boxes__check--off { color: var(--color-muted); }
.topic-boxes__why { display: block; }
.topic-boxes__list { display: flex; flex-direction: column; gap: 4px; padding-inline-start: 1.5rem; min-width: 0; }
.topic-boxes__warn { color: var(--color-danger); }
.topic-boxes__actions { display: flex; justify-content: flex-end; gap: 8px; }
@media (max-width: 820px) {
  .topic-boxes__check { min-height: var(--tap, 44px); }
  .topic-boxes__actions .btn { flex: 1 1 0; min-height: var(--tap, 44px); }
}
</style>
