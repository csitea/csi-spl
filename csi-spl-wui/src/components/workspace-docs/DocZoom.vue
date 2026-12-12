<!-- SPL-7594 (owner HUM-10, topic a07661cf, msg 36181bd7): "whenever
     one clicks on it it covers as much as possible the screen area without
     distorting the relations in the picture".

     The full-screen viewer for a diagram (svg.qto-diagram, drawn by
     SPL-7596; its viewBox is kept) or a code block of a read Qto doc; a
     picture or a video opens the blog's viewer instead (BlogLightbox, owner
     msg c844d92c). A diagram is drawn at the largest size that fits the
     viewport with its own width/height ratio (utils/doc-zoom.ts zoomFit);
     code keeps its line breaks, wraps (no sideways scroll) at a larger font
     and scrolls down inside the viewer. Esc, Back, a click on the backdrop
     or the X closes it; Tab stays inside; focus goes back to what was
     clicked (useDocZoom).
     A lazy chunk: WorkspaceDocView imports it with defineAsyncComponent. -->
<template>
  <Teleport to="body">
    <div
      ref="rootEl"
      class="doczoom"
      role="dialog"
      aria-modal="true"
      :aria-label="label"
      tabindex="-1"
      data-test="doc-zoom"
      :data-kind="item.kind"
      @mousedown.self="emit('close')"
      @keydown="onKeydown"
    >
      <div class="doczoom__bar">
        <button v-if="item.edit" type="button" class="btn" data-test="doc-zoom-edit" @click="emit('edit')">
          {{ t(item.kind === 'code' ? 'ws_doctree.edit_code' : 'ws_doctree.edit_body') }}
        </button>
        <button type="button" class="icon-btn doczoom__close" data-test="doc-zoom-close" :title="t('common.close')" :aria-label="t('common.close')" @click="emit('close')">
          <UiIcon name="x" :size="22" />
        </button>
      </div>
      <div v-if="item.kind === 'svg'" ref="svgHost" class="doczoom__box doczoom__svg" data-test="doc-zoom-box" :style="fitStyle" />
      <div v-else class="doczoom__code" data-test="doc-zoom-box" tabindex="0">
        <CodeLines :lines="lines" :lang="codeLang" wrap />
      </div>
    </div>
  </Teleport>
</template>

<script setup lang="ts">
import type { DocZoomItem } from '~/composables/useDocZoom'
import { zoomFit } from '~/utils/doc-zoom'

const props = defineProps<{ item: DocZoomItem, title: string }>()
const emit = defineEmits<{ close: [], edit: [] }>()
const { t } = useI18n({ useScope: 'global' })

const rootEl = ref<HTMLElement | null>(null)
const svgHost = ref<HTMLElement | null>(null)
const view = ref({ w: 0, h: 0 })
const size = ref({ w: 0, h: 0 })

const label = computed(() => {
  const it = props.item
  if (it.kind !== 'code') return it.label || props.title
  return it.lang ? t('code.block_label_lang', { lang: it.lang }) : t('code.block_label')
})
const codeText = computed(() => (props.item.kind === 'code' ? props.item.text : ''))
const codeLang = computed(() => (props.item.kind === 'code' ? props.item.lang : ''))
const { lines } = useCodeLines(codeText, codeLang)

const fitStyle = computed(() => {
  const f = zoomFit(size.value.w, size.value.h, view.value.w, view.value.h)
  return f ? { width: `${f.width}px`, height: `${f.height}px` } : undefined
})

function measure() {
  view.value = { w: window.innerWidth, h: window.innerHeight }
}

/* the diagram's copy fills its box; its viewBox and preserveAspectRatio (meet) keep the drawing's ratio */
function mountSvg() {
  if (props.item.kind !== 'svg' || !svgHost.value) return
  const n = props.item.node
  n.setAttribute('width', '100%')
  n.setAttribute('height', '100%')
  n.style.width = '100%'
  n.style.height = '100%'
  svgHost.value.replaceChildren(n)
}

function focusables(): HTMLElement[] {
  const sel = 'button:not([disabled]), [tabindex="0"]'
  return [...(rootEl.value?.querySelectorAll<HTMLElement>(sel) ?? [])]
}

/* Esc closes; Tab and Shift+Tab go round the viewer's own controls */
function onKeydown(ev: KeyboardEvent) {
  if (ev.key === 'Escape') {
    ev.preventDefault()
    ev.stopPropagation()
    emit('close')
    return
  }
  if (ev.key !== 'Tab') return
  const items = focusables()
  const at = items.indexOf(document.activeElement as HTMLElement)
  const next = ev.shiftKey ? (at <= 0 ? items.length - 1 : at - 1) : (at + 1) % items.length
  ev.preventDefault()
  items[next]?.focus()
}

/* Escape also when focus somehow left the viewer (a click on the backdrop's own media) */
function onWindowKeydown(ev: KeyboardEvent) {
  if (ev.key === 'Escape' && !ev.defaultPrevented) onKeydown(ev)
}

/* Back closes it, as it closes the blog's viewer: the open pushes one history
   entry (vue-router's own state kept); a close by any other way pops it */
let pushed = false
function onPop() {
  pushed = false
  emit('close')
}

let overflow = ''
onMounted(() => {
  const it = props.item
  if (it.kind !== 'code') size.value = { w: it.w, h: it.h }
  measure()
  mountSvg()
  window.addEventListener('resize', measure)
  window.addEventListener('keydown', onWindowKeydown)
  overflow = document.documentElement.style.overflow
  document.documentElement.style.overflow = 'hidden'
  history.pushState({ ...(history.state || {}), docZoom: true }, '')
  pushed = true
  window.addEventListener('popstate', onPop)
  void nextTick(() => (rootEl.value?.querySelector<HTMLElement>('.doczoom__close') ?? rootEl.value)?.focus())
})
onBeforeUnmount(() => {
  window.removeEventListener('resize', measure)
  window.removeEventListener('keydown', onWindowKeydown)
  window.removeEventListener('popstate', onPop)
  document.documentElement.style.overflow = overflow
  if (pushed) history.back()
})
</script>

<style scoped>
.doczoom {
  position: fixed;
  inset: 0;
  z-index: var(--z-modal);
  display: flex;
  align-items: center;
  justify-content: center;
  /* the same pads as zoomFit (utils/doc-zoom.ts ZOOM_PAD) */
  padding: 56px 16px 16px;
  background: rgb(0 0 0 / 0.82);
  overflow: hidden;
}
.doczoom:focus { outline: none; }
.doczoom__bar {
  position: absolute;
  inset: 8px 16px auto;
  display: flex;
  justify-content: flex-end;
  align-items: center;
  gap: 8px;
  pointer-events: none;
}
.doczoom__bar > * { pointer-events: auto; }
.doczoom__close {
  border-radius: var(--radius-pill);
  background: var(--color-surface);
  color: var(--color-fg);
}
.doczoom__box {
  display: block;
  max-width: none;
  max-height: none;
  flex: none;
  object-fit: contain;
  background: var(--color-bg-2);
}
/* a diagram drawn in currentColor reads in both themes */
.doczoom__svg {
  background: var(--color-surface);
  color: var(--color-fg);
}
.doczoom__code {
  width: 100%;
  max-width: 120ch;
  max-height: 100%;
  overflow-x: hidden;
  overflow-y: auto;
  border-radius: var(--radius);
  background: var(--color-bg-2);
  font-size: 1.125rem;
}
.doczoom__code :deep(.code-lines) {
  margin: 0;
  font-size: 1.125rem;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
</style>
