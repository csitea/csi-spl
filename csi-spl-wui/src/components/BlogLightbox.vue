<template>
  <!-- HUM-10 csitea 779aef41 (SPL-7028): a click on any blog picture opens
       it here, at its own size. A modal <dialog>: the browser keeps the focus
       inside and Esc fires `cancel`. Never upscaled: a picture smaller than
       the screen shows at its natural size; a bigger one fits the screen
       until "Actual size" shows it 1:1 in a scrolling stage.
       SPL-7594: a Qto doc opens it too, for its pictures and videos (owner
       msg c844d92c: "clone it"); a video plays here with its own controls,
       from where the page's player was. -->
  <dialog
    ref="dlg"
    class="lb"
    :aria-label="current.alt || undefined"
    data-test="blog-lightbox"
    @cancel.prevent="close"
    @click="onBackdrop"
    @keydown="onKey"
    @touchstart.passive="onTouchStart"
    @touchend="onTouchEnd"
  >
    <div class="lb__stage" :class="{ 'is-actual': actual }" data-test="blog-lightbox-stage">
      <video
        v-if="current.video"
        :key="'v' + index"
        class="lb__img"
        :src="current.src"
        :aria-label="current.alt || undefined"
        controls
        playsinline
        data-test="blog-lightbox-video"
        @loadedmetadata="onVideoMeta"
      />
      <img
        v-else
        :key="current.src"
        class="lb__img"
        :src="current.src"
        :alt="current.alt"
        decoding="async"
        data-test="blog-lightbox-img"
      >
    </div>
    <div class="lb__bar">
      <button
        v-if="pictures.length > 1"
        type="button"
        class="lb__btn"
        :aria-label="t('blog.picture_prev')"
        :title="t('blog.picture_prev')"
        data-test="blog-lightbox-prev"
        @click="step(-1)"
      ><span aria-hidden="true">&larr;</span></button>
      <span v-if="pictures.length > 1" class="lb__count" data-test="blog-lightbox-count">{{ index + 1 }} / {{ pictures.length }}</span>
      <button
        v-if="pictures.length > 1"
        type="button"
        class="lb__btn"
        :aria-label="t('blog.picture_next')"
        :title="t('blog.picture_next')"
        data-test="blog-lightbox-next"
        @click="step(1)"
      ><span aria-hidden="true">&rarr;</span></button>
      <button
        v-if="!current.video"
        type="button"
        class="lb__btn lb__btn--text"
        :aria-pressed="actual"
        data-test="blog-lightbox-actual"
        @click="actual = !actual"
      >{{ t('blog.picture_actual') }}</button>
      <button
        type="button"
        class="lb__btn"
        :aria-label="t('common.close')"
        :title="t('common.close')"
        data-test="blog-lightbox-close"
        @click="close"
      ><span aria-hidden="true">&times;</span></button>
    </div>
  </dialog>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { nextIndex, swipeStep } from '~/utils/blog-lightbox.mjs'

/* a Qto doc's video (SPL-7594) plays from `time`, where the page's player was */
export interface LightboxPicture { src: string, alt: string, video?: boolean, time?: number }

const props = defineProps<{ pictures: LightboxPicture[], start: number }>()
const emit = defineEmits<{ close: [] }>()
const { t } = useI18n({ useScope: 'global' })

const dlg = ref<HTMLDialogElement | null>(null)
const index = ref(nextIndex(props.start, 0, props.pictures.length))
const actual = ref(false)
const current = computed(() => props.pictures[index.value] || { src: '', alt: '' })

function step(delta: number) {
  index.value = nextIndex(index.value, delta, props.pictures.length)
  actual.value = false
}

/* Back closes it: the open pushes one history entry (vue-router's own state
   kept, so the router sees the same page); a close by any other way pops it. */
let pushed = false
let closed = false
function close() {
  if (closed) return
  closed = true
  if (pushed) {
    pushed = false
    history.back()
  }
  emit('close')
}
function onPop() {
  pushed = false
  close()
}

/* a click on the dialog's own box (the dark backdrop) or the empty stage */
function onBackdrop(e: MouseEvent) {
  const el = e.target as HTMLElement
  if (el === dlg.value || el.classList.contains('lb__stage')) close()
}
function onKey(e: KeyboardEvent) {
  if ((e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') || props.pictures.length < 2) return
  e.preventDefault()
  step(e.key === 'ArrowLeft' ? -1 : 1)
}
function onVideoMeta(e: Event) {
  const at = current.value.time ?? 0
  if (at > 0) (e.target as HTMLVideoElement).currentTime = at
}
/* a finger on a video seeks it with its own bar: no swipe to the next one */
let touchX: number | null = null
function onTouchStart(e: TouchEvent) {
  touchX = (e.target as Element).closest?.('video') ? null : e.changedTouches[0]?.clientX ?? null
}
function onTouchEnd(e: TouchEvent) {
  const s = swipeStep(touchX, e.changedTouches[0]?.clientX ?? null)
  touchX = null
  if (s && props.pictures.length > 1) step(s)
}

onMounted(() => {
  dlg.value?.showModal()
  history.pushState({ ...(history.state || {}), blogLightbox: true }, '')
  pushed = true
  window.addEventListener('popstate', onPop)
})
onBeforeUnmount(() => window.removeEventListener('popstate', onPop))
</script>

<style scoped>
.lb {
  width: 100vw;
  max-width: none;
  height: 100dvh;
  max-height: none;
  margin: 0;
  padding: 0;
  border: 0;
  /* the theme's own page colours, so it reads in dark and in light */
  background: var(--color-bg);
  color: var(--color-fg);
}
.lb::backdrop { background: rgba(0, 0, 0, 0.6); }
.lb[open] { display: flex; flex-direction: column; }
.lb__stage {
  flex: 1;
  min-height: 0;
  display: flex;
  overflow: hidden;
  padding: 12px;
}
.lb__stage.is-actual { overflow: auto; }
/* margin:auto centres it and keeps every edge reachable when it overflows (1:1) */
.lb__img { display: block; margin: auto; max-width: 100%; max-height: 100%; width: auto; height: auto; object-fit: contain; }
.lb__stage.is-actual .lb__img { max-width: none; max-height: none; }
.lb__bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: center;
  gap: 8px;
  padding: 8px 12px calc(8px + env(safe-area-inset-bottom));
}
.lb__btn {
  min-width: 44px;
  height: 44px;
  padding: 0 12px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  background: var(--color-surface);
  color: var(--color-fg);
  font: inherit;
  font-size: 1.25rem;
  cursor: pointer;
}
.lb__btn--text { font-size: 0.875rem; }
.lb__btn:hover { background: var(--color-surface-hover); }
.lb__btn[aria-pressed="true"] { background: var(--color-selected); }
.lb__btn:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.lb__count { min-width: 4rem; text-align: center; font-size: 0.875rem; }
</style>
