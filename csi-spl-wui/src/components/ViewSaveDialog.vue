<!-- Spec 209 4.3 - 4.5 (row W2, SPL-8767): the one dialog of a saved view.
     `save`: a name for the search it shows; `rename`: the name alone; `edit`:
     the name, the search line and the order of its hits. Enter saves. It stays
     open on a refusal (a taken name, a line the hub cannot read) and says it.
     UiDialog owns the focus trap, Escape and the return of the focus. -->
<template>
  <UiDialog :open="true" :title="t(TITLES[mode])" size="sm" @update:open="emit('close')">
    <form :id="formId" class="view-dialog" data-testid="view-dialog" @submit.prevent="submit">
      <label class="view-dialog__field">
        <span>{{ t('views.name_label') }}</span>
        <input
          v-model="name"
          class="view-dialog__input"
          data-testid="view-dialog-name"
          data-autofocus
          type="text"
          maxlength="80"
          autocomplete="off"
          :aria-invalid="error ? 'true' : undefined"
          :aria-describedby="error ? errorId : undefined"
        >
      </label>
      <template v-if="mode === 'edit'">
        <label class="view-dialog__field">
          <span>{{ t('views.query_label') }}</span>
          <input
            v-model="line"
            class="view-dialog__input view-dialog__line"
            data-testid="view-dialog-q"
            type="text"
            dir="ltr"
            maxlength="512"
            autocomplete="off"
            spellcheck="false"
          >
        </label>
        <label class="view-dialog__field">
          <span>{{ t('views.sort_label') }}</span>
          <select v-model="order" class="view-dialog__input" data-testid="view-dialog-sort">
            <option value="newest">{{ t('views.sort_newest') }}</option>
            <option value="relevance">{{ t('views.sort_relevance') }}</option>
          </select>
        </label>
      </template>
      <p v-else-if="mode === 'save'" class="muted view-dialog__shown"><code dir="ltr">{{ q }}</code></p>
      <p v-if="error" :id="errorId" class="view-dialog__error" role="alert" data-testid="view-dialog-error">{{ error }}</p>
    </form>
    <template #footer>
      <div class="view-dialog__actions">
        <button type="button" class="btn ghost" data-testid="view-dialog-cancel" @click="emit('close')">{{ t('common.cancel') }}</button>
        <button type="submit" class="btn" :form="formId" :disabled="!ready" data-testid="view-dialog-save">{{ t('views.save') }}</button>
      </div>
    </template>
  </UiDialog>
</template>

<script setup lang="ts">
import { useViewsStore } from '~/stores/views'
import { picksKinds, viewNameFor, viewRefusal } from '~/utils/saved-views'
import type { SavedView } from '~/types/spool'

const props = defineProps<{
  mode: 'save' | 'rename' | 'edit'
  /** `save`: the search to keep, and its order ('' = the hub's default, newest) */
  q?: string
  sort?: string
  /** `rename`, `edit`: the view */
  view?: SavedView
}>()
const emit = defineEmits<{ close: [], saved: [name: string] }>()
const TITLES = { save: 'views.save_as_view', rename: 'views.rename', edit: 'views.edit' } as const

const { t } = useI18n({ useScope: 'global' })
const views = useViewsStore()
const formId = useId()
const errorId = formId + '-error'
const name = ref(props.view?.name ?? viewNameFor(props.q || ''))
const line = ref(props.view?.q ?? '')
const order = ref(props.view?.sort ?? 'newest')
const busy = ref(false)
const refused = ref<ReturnType<typeof viewRefusal> | null>(null)
const error = computed(() => (refused.value ? t(refused.value.key, refused.value.params) : ''))
const ready = computed(() => !busy.value && Boolean(name.value.trim()) && (props.mode !== 'edit' || Boolean(line.value.trim())))

function write(): Promise<SavedView> {
  const as = name.value.trim()
  if (!props.view) return views.save({ name: as, q: props.q || '', sort: props.sort === 'relevance' ? 'relevance' : 'newest' })
  if (props.mode === 'rename') return views.rename(props.view.view_id, as)
  const q = line.value.trim()
  /* the hub takes the kinds from one place: a line that names them wins (4.1) */
  const types = props.view.types && picksKinds(q) ? { types: null } : {}
  return views.edit(props.view.view_id, { name: as, q, sort: order.value, ...types })
}
async function submit() {
  if (!ready.value) return
  busy.value = true
  refused.value = null
  try {
    const v = await write()
    emit('saved', v.name)
    emit('close')
  } catch (e) {
    refused.value = viewRefusal(e)
  } finally {
    busy.value = false
  }
}
</script>

<style scoped>
.view-dialog { display: grid; gap: 12px; padding: 4px 24px; }
.view-dialog__field { display: grid; gap: 4px; min-width: 0; font-size: 0.875rem; }
.view-dialog__input {
  width: 100%;
  min-width: 0;
  min-height: 36px;
  padding: 4px 10px;
  box-sizing: border-box;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
  font: inherit;
  font-size: 0.875rem;
}
.view-dialog__input:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.view-dialog__line { font-family: var(--font-mono); }
.view-dialog__shown { margin: 0; overflow-wrap: anywhere; font-size: 0.8125rem; }
.view-dialog__error { margin: 0; color: var(--color-danger); font-size: 0.875rem; overflow-wrap: anywhere; }
.view-dialog__actions { display: flex; justify-content: flex-end; gap: 8px; }
/* spec 043: 44 px targets and a 16 px input (no iOS zoom) on a phone */
@media (max-width: 820px) {
  .view-dialog__input { min-height: var(--tap); font-size: 1rem; }
  .view-dialog__actions .btn { flex: 1 1 0; min-height: var(--tap); }
}
</style>
