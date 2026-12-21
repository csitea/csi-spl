<template>
  <div
    class="pane-divider"
    :data-pane="pane"
    :data-dragging="dragging ? '1' : undefined"
    :data-testid="'pane-divider-' + pane"
    :data-orientation="horizontal ? 'horizontal' : undefined"
    role="separator"
    :aria-orientation="horizontal ? 'horizontal' : 'vertical'"
    :aria-valuenow="Math.round(value)"
    :aria-valuemin="Math.round(min)"
    :aria-valuemax="Math.round(max)"
    :aria-label="t(horizontal ? 'pane.arrange.resize' : (RESIZE_LABEL_KEY[pane] ?? 'pane.resize_topic'))"
    :title="t('pane.resize_hint')"
    tabindex="0"
    @pointerdown="onDown"
    @pointermove="onMove"
    @pointerup="onUp"
    @pointercancel="onUp"
    @keydown="onKey"
    @dblclick.prevent="emit('reset')"
  ></div>
</template>

<script setup lang="ts">
import { applySeparatorKey, pointerDelta } from '~/utils/pane-widths.mjs'
import { stackDrag, stackKey } from '~/utils/pane-arrange'

const props = defineProps<{
  pane: 'sidebar' | 'topic' | 'issue' | 'search'
  value: number
  min: number
  max: number
  /* SPL-8708 (spec 078 3.6): the stacked arrangement's divider between pane 2
     (above) and pane 3 (below); value is pane 3's height, it grows upward */
  orientation?: 'vertical' | 'horizontal'
  /* SPL-8867: stacked with pane 3 on top: the divider is under pane 3, so
     moving it down grows pane 3 */
  topicTop?: boolean
}>()
const horizontal = computed(() => props.orientation === 'horizontal')

const emit = defineEmits<{
  input: [n: number]
  reset: []
}>()

const { t } = useI18n({ useScope: 'global' })

const RESIZE_LABEL_KEY: Record<'sidebar' | 'topic' | 'issue' | 'search', string> = {
  sidebar: 'pane.resize_sidebar',
  search: 'pane.resize_search',
  topic: 'pane.resize_topic',
  issue: 'pane.resize_issue',
}

const dragging = ref(false)
const moved = ref(false)
const startX = ref(0)
/* the pointer's axis at pointerdown: clientX, or clientY when horizontal */
const at = (e: PointerEvent) => (horizontal.value ? e.clientY : e.clientX)
const startW = ref(0)

function onDown(e: PointerEvent) {
  if (e.button !== 0) return
  // Do not preventDefault here: a prevented pointerdown swallows dblclick,
  // which is the reset gesture. touch-action: none already stops scroll.
  dragging.value = true
  moved.value = false
  startX.value = at(e)
  startW.value = props.value
  ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
}

function onMove(e: PointerEvent) {
  if (!dragging.value) return
  if (!moved.value && Math.abs(at(e) - startX.value) < 3) return
  if (!moved.value) {
    moved.value = true
    document.documentElement.classList.add(horizontal.value ? 'pane-dragging-h' : 'pane-dragging')
  }
  emit('input', horizontal.value ? stackDrag(startW.value, startX.value, at(e), props.topicTop) : pointerDelta(props.pane, startW.value, startX.value, at(e)))
}

const lastTapAt = ref(0)

function onUp(e: PointerEvent) {
  if (!dragging.value) return
  const wasMove = moved.value
  dragging.value = false
  document.documentElement.classList.remove('pane-dragging', 'pane-dragging-h')
  try {
    ;(e.currentTarget as HTMLElement).releasePointerCapture(e.pointerId)
  } catch {
    /* already released */
  }
  // Two taps without a drag = reset. Native dblclick is also wired; some
  // drivers (headless Chrome clickCount:2) never fire it after pointer capture.
  if (wasMove) {
    lastTapAt.value = 0
    return
  }
  const now = typeof performance !== 'undefined' ? performance.now() : Date.now()
  if (now - lastTapAt.value < 400) {
    lastTapAt.value = 0
    emit('reset')
    return
  }
  lastTapAt.value = now
}

function onKey(e: KeyboardEvent) {
  if (horizontal.value) {
    if (!['ArrowUp', 'ArrowDown', 'Home', 'End'].includes(e.key)) return
    e.preventDefault()
    emit('input', stackKey(e.key, props.value, props.min, props.max, props.topicTop))
    return
  }
  if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(e.key)) return
  e.preventDefault()
  emit('input', applySeparatorKey(props.pane, e.key, props.value, props.min, props.max))
}
</script>
