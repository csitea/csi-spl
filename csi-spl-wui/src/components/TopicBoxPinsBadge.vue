<!-- Spec 164 11.7 (row D6 part 2, SPL-10223; owner HUM-10, t1 5457039c msg
     829c5b33: "As far as I can see, this is not visible on mobile"): the mark
     of a discussion pinned to boxes, on its Flow line, its card in a channel's
     list and the open discussion's header (`header`). The server icon and the
     box names, cut with an ellipsis where a row is short; the header has no
     hover on a phone, so there they wrap and show whole. With no box in both
     its list and the channel's it runs nowhere: the warning form, an icon and
     words, never the colour alone. For every reader; the menu entries stay
     with tenant.settings. -->
<template>
  <span
    v-if="own.length && te(LABEL_KEY)"
    class="box-pins"
    :class="{ 'box-pins--none': none, 'box-pins--head': header }"
    role="img"
    data-testid="topic-box-pins-badge"
    :data-state="none ? 'none' : 'pinned'"
    :aria-label="label"
    :title="label"
  >
    <UiIcon :name="none ? 'alert-triangle' : 'server'" :size="12" :stroke-width="2" />
    <bdi class="box-pins__names">{{ none ? t('topic.box_pins.badge_none') : names }}</bdi>
  </span>
</template>

<script setup lang="ts">
import { channelBoxPins, topicBoxPins } from '~/utils/topic-box-pin-state.mjs'
import { needChannelBoxPins, needTopicBoxPins } from '~/utils/box-pins-read.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { runsOnBoxes, sharesNoBox } from '~/utils/topic-box-pins.mjs'

const LABEL_KEY = 'topic.box_pins.badge'
const props = defineProps<{ taskId: string, channel?: string, header?: boolean }>()
const { t, te } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const lobbyTask = useLive().lobbyTaskId

const own = computed(() => topicBoxPins.get(props.taskId) || [])
const theirs = computed(() => channelBoxPins.get(props.channel || '') || [])
const none = computed(() => sharesNoBox(own.value, theirs.value))
const names = computed(() => (none.value ? own.value : runsOnBoxes(own.value, theirs.value)).join(', '))
const label = computed(() => (none.value ? `${t('topic.box_pins.no_box')} (${names.value})` : t(LABEL_KEY, { boxes: names.value })))

/* the lobby container is no discussion: its box-pins route answers 404 */
watch(() => props.taskId, (id) => {
  if (props.header && id !== lobbyTask.value) void needTopicBoxPins(api, id)
}, { immediate: true })
watch(() => (own.value.length ? props.channel || '' : ''), (ch) => { void needChannelBoxPins(api, ch) }, { immediate: true })
</script>

<style scoped>
.box-pins {
  display: inline-flex;
  align-items: center;
  align-self: center;
  gap: 3px;
  flex: 0 1 auto;
  min-width: 14px;
  max-width: 11rem;
  overflow: hidden;
  color: var(--color-muted);
  font-size: 0.6875rem;
  line-height: 1.4;
  white-space: nowrap;
}
.box-pins > :deep(svg) { flex: none; }
.box-pins__names { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
.box-pins--none { color: var(--color-danger); font-weight: 600; }
.box-pins--head { max-width: 100%; white-space: normal; }
.box-pins--head > .box-pins__names { overflow-wrap: anywhere; }
</style>
