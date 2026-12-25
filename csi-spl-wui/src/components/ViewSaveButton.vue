<!-- Spec 209 4.3 (row W2, SPL-8767; owner HUM-10, t1 3d9033fa: "one shuld be
     able to save any search as a view"): Save as view, the one button of every
     surface that holds a search line. It opens ViewSaveDialog; the saved view
     is in Favorites at once. At the cap it is off and says why. `start` is the
     search panel's Ctrl / Cmd + S. Its words wait in the second catalogue
     (utils/i18n-first-screen.mjs): it renders once they are in. -->
<template>
  <span v-if="ready" class="view-save">
    <button
      type="button"
      class="icon-btn view-save__btn"
      :disabled="views.full"
      :data-testid="testid"
      :aria-label="label"
      :title="label"
      @click="start"
    >
      <UiIcon :name="saved ? 'check' : 'bookmark'" :size="16" />
    </button>
    <span class="sr-only" role="status">{{ saved && t('views.saved_status', { name: saved }) }}</span>
    <LazyViewSaveDialog v-if="open" mode="save" :q="q" :sort="sort" @close="open = false" @saved="onSaved" />
  </span>
</template>

<script setup lang="ts">
import { useViewsStore } from '~/stores/views'

const props = defineProps<{ q: string, sort?: string, testid: string }>()
const { t, te } = useI18n({ useScope: 'global' })
const ready = computed(() => te('views.save_as_view'))
const views = useViewsStore()
const open = ref(false)
const saved = ref('')
const label = computed(() => (views.full ? t('views.cap_reached') : t('views.save_as_view')))

function start() {
  if (!ready.value || views.full) return
  /* the cap is known once the list is; offline the save itself says what is wrong */
  if (!views.loaded) void views.load().catch(() => {})
  saved.value = ''
  open.value = true
}
function onSaved(name: string) {
  saved.value = name
}
/* the check mark and its sentence are about the search that was saved */
watch(() => [props.q, props.sort], () => { saved.value = '' })

defineExpose({ start })
</script>

<style scoped>
.view-save { display: inline-flex; flex: none; }
.view-save__btn:disabled { opacity: 0.5; cursor: default; }
@media (max-width: 820px) {
  .view-save__btn { width: var(--tap); height: var(--tap); }
}
</style>
