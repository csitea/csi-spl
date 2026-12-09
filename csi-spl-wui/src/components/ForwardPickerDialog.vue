<!-- Spec 185 row F3 (SPL-7610): Forward… on a card's desktop menu. One
     filtered list of existing topics (owner Q3), newest first: the topics of
     every channel the viewer may post in (#channel as hint) and the viewer's
     DM topics (the peer's name as hint, Q5); the source's own topic is not
     offered. A pick that widens the audience asks once (4 step 3), then one
     wui-live-ws `send` frame with `forward_of` goes out (7.1.1). A refusal
     keeps the dialog open with the reason; success closes it with a toast.
     Loaded lazily (LazyForwardPickerDialog): only once the entry is picked.
     The rows and the widening rule are utils/forward-picker.ts. -->
<template>
  <UiDialog :open="open" :title="t('feed.forward.title')" size="md" @update:open="emit('update:open', $event)">
    <div ref="root" class="forward-picker" data-testid="forward-picker" @keydown="onListKey">
      <template v-if="ask">
        <p class="forward-picker__widen" data-testid="forward-picker-widen">{{ t('feed.forward.widen') }}</p>
        <p class="forward-picker__target">{{ ask.label }} <span class="muted">{{ ask.hint }}</span></p>
        <div class="forward-picker__actions">
          <button type="button" class="btn ghost" data-testid="forward-picker-back" :disabled="busy" @click="ask = null">{{ t('common.cancel') }}</button>
          <button type="button" class="btn primary" data-autofocus data-testid="forward-picker-confirm" :disabled="busy" @click="send(ask)">{{ t('feed.forward.confirm') }}</button>
        </div>
      </template>
      <template v-else>
        <input
          v-model="query"
          class="forward-picker__filter"
          type="search"
          data-autofocus
          data-testid="forward-picker-filter"
          autocomplete="off"
          :placeholder="t('feed.move.filter')"
          :aria-label="t('feed.move.filter')"
          @keydown.enter.prevent="pickFirst"
        >
        <p v-if="loading" class="muted forward-picker__empty">{{ t('common.loading') }}</p>
        <p v-else-if="!rows.length" class="muted forward-picker__empty" data-testid="forward-picker-empty">{{ t('feed.forward.none') }}</p>
        <ul v-else class="forward-picker__list">
          <li v-for="row in rows" :key="row.id">
            <button
              type="button"
              class="forward-picker__row"
              data-testid="forward-picker-row"
              :data-target="row.id"
              :data-kind="row.kind"
              :disabled="busy"
              @click="pick(row)"
            >
              <span class="forward-picker__label">{{ row.label }}</span>
              <span v-if="row.hint" class="muted forward-picker__hint">{{ row.hint }}</span>
            </button>
          </li>
        </ul>
      </template>
      <p v-if="error" class="forward-picker__error" role="alert" data-testid="forward-picker-error">{{ error }}</p>
    </div>
  </UiDialog>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { useMove } from '~/composables/useMove'
import { useHumanNames } from '~/composables/useHumanNames'
import { useChannelStore } from '~/stores/channel'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { moveChannelTargets } from '~/utils/move-apply.mjs'
import { topicOpening } from '~/utils/view-api.mjs'
import { forwardErrorKey, forwardRows, forwardSend, forwardSourcePlace, forwardWidensAudience, type ForwardRow } from '~/utils/forward-picker'
import type { SpoolMessage } from '~/types/spool'

type TopicRow = { task_id: string, channel?: string | null, subject?: string, last_ts?: string, participants?: string[] }

const props = defineProps<{
  open: boolean
  /** the card being forwarded */
  msg: SpoolMessage
}>()
const emit = defineEmits<{ 'update:open': [boolean] }>()
const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const live = useLive()
const move = useMove()
const people = useHumanNames()
const channel = useChannelStore()
const query = ref('')
const root = ref<HTMLElement | null>(null)
const loading = ref(false)
const busy = ref(false)
const error = ref('')
const ask = ref<ForwardRow | null>(null)
const channelTopics = ref<TopicRow[]>([])
const dmTopics = ref<TopicRow[]>([])
/* one client-minted msg_id per target: a resend after a lost ack re-acks (7.1.1) */
const sendIds = new Map<string, string>()

/* the cards of the channel on screen are known at once; the hub's topic lists add the rest */
const heldCards = computed<TopicRow[]>(() => channel.newestFirst.map((m) => ({
  task_id: String(m.task_id || ''),
  channel: m.channel || channel.active || '',
  subject: topicOpening(String(m.body || '')),
  last_ts: String((m as { last_ts?: string }).last_ts || m.received_at || m.ts || ''),
})))

const rows = computed(() => forwardRows({
  channels: channel.channels,
  channelTopics: [...heldCards.value, ...channelTopics.value],
  dmTopics: dmTopics.value,
  self: live.identity.value,
  sourceTask: String(props.msg.task_id || ''),
  query: query.value,
  lobbyTaskId: live.lobbyTaskId.value,
  nameOf: (peer: string) => people.label(peer.split('@')[0]!, peer.split('@')[1]),
}))

/* one page per channel the viewer may post in (SPL-4892, as MovePickerDialog) and one of DM topics */
const TOPICS_PER_PLACE = 50

async function load() {
  loading.value = true
  try {
    const ids = moveChannelTargets(channel.channels, '').map((c) => c.channel_id)
    const read = (opts: Record<string, unknown>) => withSessionRetry(api, () => api.listTopics({ ...opts, limit: TOPICS_PER_PLACE }))
      .then((page) => page.topics as TopicRow[], () => [] as TopicRow[])
    const [pages, dms] = await Promise.all([Promise.all(ids.map((id) => read({ channel: id }))), read({ dm: true })])
    channelTopics.value = pages.flat()
    dmTopics.value = dms
  } finally {
    /* a place whose read failed lists none; the held cards still list */
    loading.value = false
  }
}
onMounted(() => { if (props.open) void load() })
watch(() => props.open, (v) => { if (v) void load() })

function mintId(): string | undefined {
  return typeof crypto !== 'undefined' && crypto.randomUUID ? crypto.randomUUID() : undefined
}

/* 4 step 3: a pick that widens the audience asks first; any other sends at once */
function pick(row: ForwardRow) {
  if (busy.value) return
  error.value = ''
  const widens = forwardWidensAudience(forwardSourcePlace(props.msg, live.identity.value), row)
  if (widens) ask.value = row
  else void send(row)
}

/* 7.1.1: the frame names the target topic and the source; no body, files or `to`.
   Live: over the WUI socket; mock: the client's sendMessage (forwardSend). */
async function send(row: ForwardRow) {
  if (busy.value) return
  busy.value = true
  error.value = ''
  if (!sendIds.has(row.id)) sendIds.set(row.id, mintId() || '')
  try {
    await forwardSend(live.ensure(), api, {
      task_id: row.id,
      forward_of: String(props.msg.msg_id || ''),
      is_parent: 0,
      channel: row.channel || undefined,
      msg_id: sendIds.get(row.id) || undefined,
    })
    move.toast.value = { id: Date.now(), text: t('feed.forward.done', { topic: row.label }), undo: null, busy: false }
    emit('update:open', false)
  } catch (e) {
    /* the dialog stays open and says why (7.1.5) */
    ask.value = null
    error.value = t(forwardErrorKey(e))
  } finally {
    busy.value = false
  }
}

function pickFirst() {
  const first = rows.value[0]
  if (first) pick(first)
}

/* Arrows leave the filter for the rows and move between them (as MovePickerDialog) */
function onListKey(ev: KeyboardEvent) {
  if (ev.key !== 'ArrowDown' && ev.key !== 'ArrowUp') return
  const box = root.value
  if (!box) return
  const list = [...box.querySelectorAll<HTMLButtonElement>('[data-testid=forward-picker-row]:not([disabled])')]
  if (!list.length) return
  const at = list.findIndex((el) => el === document.activeElement)
  ev.preventDefault()
  if (ev.key === 'ArrowDown') {
    list[at < 0 ? 0 : Math.min(list.length - 1, at + 1)]!.focus()
    return
  }
  if (at <= 0) box.querySelector<HTMLElement>('[data-testid=forward-picker-filter]')?.focus()
  else list[at - 1]!.focus()
}
</script>

<style scoped>
.forward-picker { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.5rem 1rem 1rem; min-height: 0; }
.forward-picker__filter {
  width: 100%;
  padding: 0.5rem 0.75rem;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
  font: inherit;
}
.forward-picker__empty { margin: 0.5rem 0; }
.forward-picker__list { list-style: none; margin: 0; padding: 0; overflow-y: auto; max-height: min(60vh, 28rem); }
.forward-picker__row {
  display: flex;
  align-items: baseline;
  gap: 0.5rem;
  width: 100%;
  min-height: 2.5rem;
  padding: 0.5rem 0.75rem;
  border: 0;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--color-fg);
  font: inherit;
  text-align: start;
  cursor: pointer;
}
.forward-picker__row:hover,
.forward-picker__row:focus-visible { background: var(--color-surface-hover); outline: none; }
.forward-picker__label { min-width: 0; flex: 1 1 auto; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.forward-picker__hint { flex: none; font-size: 0.75rem; }
.forward-picker__widen { margin: 0.25rem 0; }
.forward-picker__target { margin: 0; font-weight: 600; }
.forward-picker__actions { display: flex; justify-content: flex-end; gap: 0.5rem; }
.forward-picker__error { margin: 0; color: var(--color-danger); }
</style>
