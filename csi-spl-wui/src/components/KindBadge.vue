<!-- SPL-952: a message's kind as an icon. The word stays as the hover title and
     the aria-label; a kind without a glyph shows as its word. Given a `msg`
     the viewer may re-type (the author, a biz_owner or an admin; nobody in an
     archived discussion, SPL-8561), the badge is a button that opens
     KindPicker, as the smile button opens EmojiPicker. -->
<template>
  <button
    v-if="settable"
    ref="btn"
    type="button"
    class="kind kind-btn"
    :class="['kind-' + shown, { 'kind--icon': icon }]"
    :data-kind="shown"
    data-testid="kind-badge-btn"
    :title="t('feed.kind_set.change', { kind: label })"
    :aria-label="t('feed.kind_set.change', { kind: label })"
    aria-haspopup="menu"
    :aria-expanded="open ? 'true' : 'false'"
    :disabled="busy"
    @click.stop.prevent="toggle"
    @keydown.enter.stop
    @keydown.space.stop
  >
    <UiIcon v-if="icon" :name="icon" :size="14" :stroke-width="2" />
    <template v-else>{{ label }}</template>
  </button>
  <span
    v-else
    class="kind"
    :class="['kind-' + shown, { 'kind--icon': icon }]"
    :data-kind="shown"
    :title="label"
    :role="icon ? 'img' : undefined"
    :aria-label="icon ? label : undefined"
  >
    <UiIcon v-if="icon" :name="icon" :size="14" :stroke-width="2" />
    <template v-else>{{ label }}</template>
  </span>
  <!-- mounted only while open (CLE-35075), like the card's EmojiPicker.
       p6-05: its own chunk, loaded on the first open, so the card chunk the
       home page preloads does not carry it. The v-if sits on a wrapper, not
       on the async component (a bare v-if on one threw insertBefore). -->
  <span v-if="settable && open" style="display: contents">
    <KindPicker
      :open="open"
      :x="at.x"
      :y="at.y"
      :current="shown"
      @close="onClose"
      @choose="setKind"
    />
  </span>
</template>

<script setup lang="ts">
import type { SpoolMessage } from '~/types/spool'
import type { UiIconName } from '~/utils/uiIcons'
import { canSetKind, kindFailure, kindIcon } from '~/utils/msg-kind.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useAccessStore } from '~/stores/access'
import { useOmniboxStore } from '~/stores/omnibox'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { noteError } from '~/composables/errorJournal.mjs'

const KindPicker = defineAsyncComponent(() => import('@/components/KindPicker.vue'))

/* readonly (spec 212 5.2, SPL-9441): a mirrored comment in the issue window
   shows its kind but never re-types the source message */
const props = defineProps<{ kind: string, msg?: SpoolMessage | null, readonly?: boolean }>()
const emit = defineEmits<{
  /** before the hub call, so a topic row can show the new kind at once */
  pending: [payload: { from: string, to: string }]
  /** the hub refused: the row puts the old kind back */
  revert: []
  /** the hub accepted */
  applied: [payload: { from: string, to: string }]
}>()
const { t, te } = useI18n({ useScope: 'global' })

/* the kind this badge shows: the row's, or the one just set while the hub's
   frame is on its way */
const pending = ref('')
watch(() => props.kind, () => { pending.value = '' })
const shown = computed(() => pending.value || props.kind)
const label = computed(() => (te('feed.kind.' + shown.value) ? t('feed.kind.' + shown.value) : shown.value))
const icon = computed(() => kindIcon(shown.value) as UiIconName | '')

/* Always, not only when `msg` was set on the first render. A topic row
   learns its opener after the click, and a composable called from setup
   cannot start on a later prop. With no msg, settable stays false. */
const access = useAccessStore()
const omnibox = useOmniboxStore()
const edit = useMessageEdit()
const settable = computed(() => Boolean(!props.readonly && props.msg
  && canSetKind(props.msg, edit.viewerId.value, access.me?.role ?? null, omnibox.archivedTopic)))

const open = ref(false)
/* SPL-8561: a menu closed by the archive does not come back with Unarchive */
watch(settable, (on) => { if (!on) open.value = false })
const busy = ref(false)
const at = ref({ x: 0, y: 0 })

function toggle(ev: MouseEvent) {
  if (open.value) {
    open.value = false
    return
  }
  const el = ev.currentTarget
  if (!(el instanceof HTMLElement)) return
  const r = el.getBoundingClientRect()
  at.value = { x: r.left, y: r.bottom + 4 }
  open.value = true
}

/* HUM-10 (t1 e47e0e7e): Enter or Esc in the menu puts the focus back on
   the message row, so Up / Down go on from the same message; a focus the
   reader moved elsewhere (a click outside) is left where it is */
const btn = ref<HTMLElement | null>(null)
function onClose() {
  const inMenu = Boolean((document.activeElement as HTMLElement | null)?.closest?.('.kind-picker'))
  open.value = false
  if (!inMenu) return
  void nextTick(() => {
    const a = document.activeElement
    if (a && a !== document.body) return
    const to = btn.value?.closest<HTMLElement>('article.msg') || btn.value
    to?.focus({ preventScroll: true })
  })
}

async function setKind(kind: string) {
  const m = props.msg
  if (!m || !m.msg_id || kind === shown.value || busy.value) return
  /* props.kind is the aggregate key the row rendered. Capture it before the
     parent paints the pending kind over this same badge. */
  const from = props.kind
  busy.value = true
  pending.value = kind
  emit('pending', { from, to: kind })
  try {
    const row = await useSpoolApi().setMessageKind(String(m.msg_id), kind)
    /* applied first: on a topic row, moving the counts can unmount this
       very badge (its key leaves the row), and the row must still hear it */
    emit('applied', { from, to: kind })
    edit.applyKind(from, row, m)
  } catch (err) {
    pending.value = ''
    emit('revert')
    noteError(kindFailure(err, t('feed.kind_set.failed')))
  } finally {
    busy.value = false
  }
}
</script>

<style scoped>
.kind-btn {
  cursor: pointer;
  font: inherit;
  font-size: 0.625rem;
  background: transparent;
}
.kind-btn.kind-blocker { background: var(--color-danger); }
.kind-btn:hover:not(:disabled) { filter: brightness(1.15); }
/* SPL-991 phone: the badge keeps its look; an invisible 44 px hit area
   around it takes the finger */
@media (max-width: 820px) {
  .kind-btn { position: relative; }
  .kind-btn::before {
    content: "";
    position: absolute;
    left: 50%;
    top: 50%;
    width: var(--tap);
    height: var(--tap);
    transform: translate(-50%, -50%);
    /* above a clipped card body: its mask makes it a z-0 layer painted after
       the header, which covered the lower edge (ef280108) */
    z-index: 1;
  }
}
</style>
