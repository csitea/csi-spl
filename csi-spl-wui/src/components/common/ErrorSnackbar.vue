<!-- Sliding top error snackbar (topic 4335f075).

     Renders the queue in utils/error-snackbar.mjs — one source, the journal
     (subscribe via bindSnackbarToJournal). Newest on top, at most 3, count
     badge for coalesced repeats. About the top-bar height; slides in from
     the top; prefers-reduced-motion drops the slide.

     Owner, t1 topic e3e9ca61 (on a phone): the snackbar "froze so I couldn't
     do anything". It must never trap a phone: only a MOUSE hover holds a row
     (a finger's pointerenter has no reliable pointerleave), a tap anywhere
     outside it dismisses every row (utils/outside-tap.mjs), and it sits
     under the safe-area inset (the notch / status bar).

     SPL-1839 (owner HUM-10, t1 659e3927, msg 4de3b04e): a row says ONE plain
     sentence (PlainErrorNotice, compact); its text (item.text), HTTP status
     and error id show under it only with the Debug pane setting on.

     SPL-4524 (SPL-4419 row 2): PlainErrorNotice is a STATIC import, never
     its Lazy-prefixed form. On a tab older than the last deploy the first
     chunk error opens this snackbar, and a lazy child's chunk is gone too
     ("Failed to fetch dynamically imported module", 7 of 100 prd events), so
     the snackbar could not say anything. Same reason as ArchiveUndoToast. -->
<template>
  <div
    v-if="items.length"
    ref="rootEl"
    class="error-snackbar"
    role="region"
    :aria-label="t('snackbar.region')"
    data-test="error-snackbar"
  >
    <div
      v-for="item in items"
      :key="item.id"
      class="error-snackbar__item"
      role="alert"
      data-test="error-snackbar-item"
      :data-id="item.id"
      @pointerenter="onPointer(item.id, $event, true)"
      @pointerleave="onPointer(item.id, $event, false)"
      @focusin="hold(item.id, true)"
      @focusout="hold(item.id, false)"
    >
      <UiIcon class="error-snackbar__icon" name="alert-triangle" :size="18" />
      <div class="error-snackbar__body">
        <PlainErrorNotice
          compact
          what="other"
          :message="item.text"
          :status="item.status"
          :code="item.code"
          :error-id="item.errorId"
          test-id="error-snackbar-text"
        />
      </div>
      <span
        v-if="item.count > 1"
        class="error-snackbar__count"
        data-test="error-snackbar-count"
      >{{ t('snackbar.repeat', { n: item.count }) }}</span>
      <button
        type="button"
        class="icon-btn error-snackbar__dismiss"
        data-test="error-snackbar-dismiss"
        :aria-label="t('snackbar.dismiss')"
        :title="t('snackbar.dismiss')"
        @click="queue.dismiss(item.id)"
      >
        <UiIcon name="x" :size="16" />
      </button>
    </div>
  </div>
</template>

<script setup lang="ts">
import PlainErrorNotice from '@/components/PlainErrorNotice.vue'
import UiIcon from '@/components/UiIcon.vue'
import { getErrors, subscribeErrors } from '@/composables/errorJournal.mjs'
import {
  bindSnackbarToJournal,
  createSnackbarQueue,
  tickWhileShown,
} from '~/utils/error-snackbar'
import { isPhoneOrTouch, onOutsideTap } from '~/utils/outside-tap.mjs'

type SnackItem = {
  id: string
  errorId: string
  text: string
  source: string
  status: number
  /** the journal code: the hub's refusal token (SPL-7023) */
  code: string
  count: number
  at: string
  expiresAt: number
  held: boolean
}

const { t } = useI18n({ useScope: 'global' })
const queue = createSnackbarQueue()
const items = shallowRef<SnackItem[]>([])

function hold(id: string, on: boolean) {
  queue.hold(id, on)
}
/* hover is a mouse thing: a tap's pointerenter would hold the row forever */
function onPointer(id: string, ev: PointerEvent, on: boolean) {
  if (ev.pointerType === 'mouse') hold(id, on)
}
const rootEl = ref<HTMLElement | null>(null)

onMounted(() => {
  const unsub = queue.subscribe((next) => {
    items.value = next as SnackItem[]
  })
  items.value = queue.items() as SnackItem[]
  const unbind = bindSnackbarToJournal(queue, { getErrors, subscribeErrors })
  /* the SNACKBAR_TICK_MS clock runs only while a row shows (CLE-35075) */
  const stopTick = tickWhileShown(queue)
  /* e3e9ca61: on a phone a tap anywhere else clears it */
  const offOutside = isPhoneOrTouch()
    ? onOutsideTap(document, () => [rootEl.value], () => { if (items.value.length) queue.clear() })
    : () => {}
  onBeforeUnmount(() => {
    unsub()
    unbind()
    stopTick()
    offOutside()
  })
})
</script>

<style scoped>
.error-snackbar {
  position: fixed;
  top: 0;
  left: 50%;
  transform: translateX(-50%);
  z-index: var(--z-snackbar);
  display: flex;
  flex-direction: column;
  gap: 0.5rem;
  width: min(36rem, calc(100vw - 2rem));
  padding: 0.5rem;
  padding-top: calc(0.5rem + env(safe-area-inset-top, 0px));
  pointer-events: none;
}
.error-snackbar__item {
  pointer-events: auto;
  display: flex;
  align-items: center;
  gap: 0.5rem;
  min-height: var(--top-bar-h);
  padding: 0.5rem 0.75rem;
  border: 1px solid var(--color-danger);
  border-radius: var(--radius-sm);
  background: color-mix(in srgb, var(--color-danger) 12%, var(--color-surface));
  color: var(--color-fg);
  box-shadow: var(--focus-3d);
  animation: error-snackbar-in 0.28s ease-out;
}
.error-snackbar__icon { flex: none; color: var(--color-danger); }
.error-snackbar__body { min-width: 0; flex: 1 1 auto; font-size: 0.875rem; overflow-wrap: anywhere; }
.error-snackbar__count {
  flex: none;
  font-size: 0.75rem;
  font-weight: 600;
  padding: 0.1rem 0.4rem;
  border-radius: var(--radius-pill);
  background: color-mix(in srgb, var(--color-fg) 10%, transparent);
}
.error-snackbar__dismiss:focus-visible {
  outline: var(--focus-ring-w) solid var(--focus-ring);
  outline-offset: var(--focus-offset);
}
@keyframes error-snackbar-in {
  from { transform: translateY(-100%); opacity: 0; }
  to { transform: translateY(0); opacity: 1; }
}
@media (prefers-reduced-motion: reduce) {
  .error-snackbar__item { animation: none; }
}
</style>
