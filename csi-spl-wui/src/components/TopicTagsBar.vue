<!-- Spec 196 3.2 (row T6, SPL-7138): the open topic's tags, row 3 of the
     topic header (TopicPane, LiveTopicPane; lazy, like the priority bar).
     Each tag reads #name and opens /tag/<slug> (poll bdbd5ee3 #4 B). Every
     member who can read the topic adds and removes tags (poll e659ae15 A):
     "+ Add tag" opens a combobox whose matcher folds like the universal
     search (utils/tag-match.ts); an existing or near-duplicate tag is the
     top row and Enter picks it, a new tag is made only by the explicit
     "Create tag x" row (bdbd5ee3 #2 A). A write shows at once and is taken
     back, with the reason, when the hub refuses it. The topic card menu's
     "Edit tags" opens the editor here (composables/useTopicTagEdit.ts).
     SPL-7320 (owner HUM-10, t1 2c9c1224): the adder is a plus and a T, no
     word ("Add tag" stays its name), a little smaller, in the new-topic
     button's colour and shape (FeedHeader.vue .feed-header__new-topic). -->
<template>
  <div class="tag-bar" role="group" :aria-label="t('topic_tags.edit')" data-testid="topic-tags-bar">
    <ul class="tag-bar__chips">
      <li v-for="(tag, i) in shown" :key="tag" class="tag-bar__chip" data-testid="topic-tag-chip" :data-tag="tag" :data-pending="isPending(tag) ? 'true' : undefined">
        <NuxtLink class="tag-bar__link" :to="localePath('/tag/' + encodeURIComponent(tag))" :aria-label="t('topic_tags.chip_aria', { tag })">#{{ tag }}</NuxtLink>
        <button
          v-if="editable"
          :ref="(el) => { removeEls[i] = el as HTMLButtonElement | null }"
          type="button"
          class="tag-bar__remove"
          data-testid="topic-tag-remove"
          :aria-label="t('topic_tags.remove_aria', { tag })"
          :title="t('topic_tags.remove_aria', { tag })"
          @click="remove(tag)"
          @keydown="onRemoveKey($event, tag)"
        ><UiIcon name="x" :size="12" /></button>
      </li>
    </ul>
    <template v-if="editable">
      <button
        v-if="!editing"
        ref="addEl"
        type="button"
        class="tag-bar__add"
        data-testid="topic-tag-add-btn"
        :disabled="full"
        :title="full ? t('topic_tags.limit_reached') : t('topic_tags.add')"
        :aria-label="t('topic_tags.add')"
        @click="openEditor"
      ><UiIcon name="plus" :size="10" :stroke-width="2.5" /><span aria-hidden="true">T</span></button>
      <span v-else class="tag-bar__combo">
        <input
          ref="inputEl"
          v-model="query"
          class="tag-bar__input"
          data-testid="topic-tag-input"
          type="text"
          role="combobox"
          aria-autocomplete="list"
          :aria-expanded="listOpen ? 'true' : 'false'"
          :aria-controls="listId"
          :aria-activedescendant="listOpen ? optionId(active) : undefined"
          :aria-label="t('topic_tags.placeholder')"
          :placeholder="t('topic_tags.placeholder')"
          maxlength="40"
          autocomplete="off"
          enterkeyhint="done"
          @input="onInput"
          @keydown="onInputKey"
          @paste="onPaste"
          @blur="onBlur"
        >
        <ul v-if="listOpen" :id="listId" class="tag-bar__options" role="listbox" :aria-label="t('topic_tags.suggestions_label')" data-testid="topic-tag-options">
          <li
            v-for="(o, i) in hints.rows"
            :id="optionId(i)"
            :key="o.slug"
            role="option"
            class="tag-bar__option"
            data-testid="topic-tag-option"
            :data-tag="o.slug"
            :aria-selected="i === active ? 'true' : 'false'"
            @mousedown.prevent="pick(i)"
          >#{{ o.slug }} <span class="tag-bar__n" aria-hidden="true">{{ o.count }}</span></li>
          <li
            v-if="hints.create"
            :id="optionId(hints.rows.length)"
            role="option"
            class="tag-bar__option tag-bar__option--create"
            data-testid="topic-tag-create"
            :data-tag="hints.create"
            :aria-selected="active === hints.rows.length ? 'true' : 'false'"
            @mousedown.prevent="pick(hints.rows.length)"
          >{{ t('topic_tags.create', { tag: '#' + hints.create }) }}</li>
        </ul>
      </span>
    </template>
    <span class="tag-bar__note" :class="{ 'sr-only': !note }" role="status" data-testid="topic-tag-note">{{ note }}</span>
  </div>
</template>

<script setup lang="ts">
import { useTopicTagsStore } from '~/stores/topic-tags'
import { tagEditWanted, takeTagEdit } from '~/composables/useTopicTagEdit'
import { splitTagInput, tagSuggestions } from '~/utils/tag-match'

/** At most 10 tags on a topic (spec 196 2.3). */
const TAGS_MAX = 10
/** The hub's refusal tokens and the line each one shows (spec 196 2.5). */
const ERROR_KEYS: Readonly<Record<string, string>> = Object.freeze({
  bad_tag: 'topic_tags.error_bad_tag',
  too_many_tags: 'topic_tags.limit_reached',
  topic_archived: 'topic_tags.error_archived',
  forbidden: 'topic_tags.error_forbidden',
  demo_read_only: 'topic_tags.error_forbidden',
  unpaid: 'topic_tags.error_forbidden',
})

const props = defineProps<{ taskId: string, editable: boolean }>()
const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const store = useTopicTagsStore()
const listId = `topic-tag-options-${useId()}`
const optionId = (i: number) => `${listId}-${i}`

/* the topic's tags as the hub last said them; a write shows at once (adding / removing) */
const adding = ref<string[]>([])
const removing = ref<string[]>([])
const saved = computed(() => store.tagsByTask[props.taskId] || [])
const shown = computed(() => [...saved.value.filter((s) => !removing.value.includes(s)), ...adding.value.filter((s) => !saved.value.includes(s))])
const full = computed(() => shown.value.length >= TAGS_MAX)
const isPending = (tag: string) => adding.value.includes(tag)
watch(() => props.taskId, () => {
  adding.value = []
  removing.value = []
  note.value = ''
  closeEditor(false)
}, { immediate: false })

const editing = ref(false)
const listOpen = ref(false)
const query = ref('')
const active = ref(0)
const note = ref('')
const addEl = ref<HTMLButtonElement | null>(null)
const inputEl = ref<HTMLInputElement | null>(null)
const removeEls = ref<(HTMLButtonElement | null)[]>([])
const hints = computed(() => tagSuggestions(query.value, store.tags, shown.value))

function openEditor() {
  if (full.value) return
  editing.value = true
  listOpen.value = true
  active.value = hints.value.active
  if (!store.loaded) void store.loadTags().catch(() => {}) // no list: the Create row still works
  void nextTick(() => inputEl.value?.focus())
}
function closeEditor(refocus: boolean) {
  editing.value = false
  listOpen.value = false
  query.value = ''
  if (refocus) void nextTick(() => addEl.value?.focus())
}
function onInput() {
  listOpen.value = true
  active.value = hints.value.active
}
function onBlur() {
  listOpen.value = false
  if (!query.value.trim()) closeEditor(false)
}

/** The hub's refusal (or a dropped connection) as the line the bar shows. */
function refusal(e: unknown): string {
  const token = String((e as { token?: string })?.token || '')
  return t(ERROR_KEYS[token] || 'topic_tags.error_generic')
}

/** Add `slug` now and keep it when the hub agrees; take it back, with the reason, when it refuses. */
async function add(slug: string) {
  if (!slug || shown.value.includes(slug)) return
  if (full.value) {
    note.value = t('topic_tags.limit_reached')
    return
  }
  note.value = ''
  adding.value = [...adding.value, slug]
  try {
    await store.addTag(props.taskId, slug)
  } catch (e) {
    note.value = refusal(e)
  } finally {
    adding.value = adding.value.filter((s) => s !== slug)
  }
}
async function remove(slug: string) {
  if (removing.value.includes(slug)) return
  const at = shown.value.indexOf(slug)
  note.value = ''
  removing.value = [...removing.value, slug]
  void nextTick(() => (removeEls.value[at] || inputEl.value || addEl.value)?.focus())
  try {
    await store.removeTag(props.taskId, slug)
  } catch (e) {
    note.value = refusal(e)
  } finally {
    removing.value = removing.value.filter((s) => s !== slug)
  }
}

/** Row `i` of the list (rows, then the Create row) is chosen. */
function pick(i: number) {
  const h = hints.value
  const slug = i < h.rows.length ? h.rows[i]?.slug : h.create
  query.value = ''
  active.value = 0
  if (slug) void add(slug)
  else note.value = t('topic_tags.error_bad_tag')
}
/** Enter or ',': the active row, or the typed tag's refusal when there is nothing to pick. */
function commit() {
  const h = hints.value
  if (!query.value.trim()) return
  if (!h.rows.length && !h.create) {
    const typed = splitTagInput(query.value)
    note.value = typed.length && shown.value.includes(typed[0] as string) ? '' : t('topic_tags.error_bad_tag')
    query.value = ''
    return
  }
  pick(active.value)
}
function step(by: number) {
  const n = hints.value.rows.length + (hints.value.create ? 1 : 0)
  listOpen.value = true
  if (n) active.value = (active.value + by + n) % n
}
function onInputKey(e: KeyboardEvent) {
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault()
    step(e.key === 'ArrowDown' ? 1 : -1)
  } else if (e.key === 'Enter' || e.key === ',') {
    e.preventDefault()
    commit()
  } else if (e.key === 'Escape') {
    e.preventDefault()
    e.stopPropagation()
    closeEditor(true)
  } else if (e.key === 'Backspace' && !query.value && shown.value.length) {
    e.preventDefault()
    removeEls.value[shown.value.length - 1]?.focus()
  }
}
function onRemoveKey(e: KeyboardEvent, tag: string) {
  if (e.key !== 'Backspace' && e.key !== 'Delete') return
  e.preventDefault()
  void remove(tag)
}
/** A pasted `a, b, c` adds each tag (',' is never part of a slug, spec 196 D3). */
function onPaste(e: ClipboardEvent) {
  const text = e.clipboardData?.getData('text') || ''
  if (!text.includes(',')) return
  e.preventDefault()
  for (const slug of splitTagInput(text)) void add(slug)
  query.value = ''
}

/* the card menu's "Edit tags" (useTopicTagEdit): asked before or after this bar mounted */
watch(tagEditWanted, () => {
  if (props.editable && takeTagEdit(props.taskId)) openEditor()
}, { immediate: true })
</script>

<style scoped>
.tag-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 6px;
  min-width: 0;
}
.tag-bar__chips {
  display: contents;
  list-style: none;
}
.tag-bar__chip {
  display: inline-flex;
  align-items: center;
  max-width: 100%;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  background: var(--color-surface-hover);
  font-size: 0.75rem;
  line-height: 1.3;
}
.tag-bar__chip[data-pending] { opacity: 0.6; }
.tag-bar__link {
  padding: 2px 8px;
  color: var(--color-fg);
  text-decoration: none;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.tag-bar__link:hover { text-decoration: underline; }
.tag-bar__remove,
.tag-bar__add {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  border: 0;
  background: none;
  color: var(--color-muted);
  cursor: pointer;
  font: inherit;
}
.tag-bar__remove { padding: 2px 6px 2px 0; }
/* SPL-7320: FeedHeader.vue's .feed-header__new-topic fill, text colour,
   shadow and hover, as a pill 1.125rem tall (the + is 1.25rem); the light
   themes' text is --color-fg there too (its contrast note, SPL-6883 R7 W1) */
.tag-bar__add {
  position: relative;
  gap: 1px;
  height: 1.125rem;
  padding: 0 6px 0 4px;
  border-radius: var(--radius-pill);
  background: color-mix(in srgb, var(--color-accent) 55%, white);
  color: var(--color-on-accent);
  box-shadow: 0 1px 2px rgba(0, 0, 0, 0.25);
  font-size: 0.6875rem;
  font-weight: 700;
  line-height: 1;
  transition: box-shadow 0.15s ease, background-color 0.15s ease;
}
.tag-bar__add:hover:not(:disabled) {
  background: color-mix(in srgb, var(--color-accent) 75%, white);
  box-shadow: 0 2px 4px rgba(0, 0, 0, 0.28);
}
:root[data-theme^="light"] .tag-bar__add { color: var(--color-fg); }
@media (prefers-reduced-motion: reduce) {
  .tag-bar__add { transition: none; }
}
.tag-bar__add:disabled { cursor: not-allowed; opacity: 0.5; }
:is(.tag-bar__link, .tag-bar__remove, .tag-bar__add, .tag-bar__input):focus-visible {
  outline: var(--focus-ring-w) solid var(--focus-ring);
  outline-offset: 1px;
}
.tag-bar__combo {
  position: relative;
  display: inline-flex;
}
.tag-bar__input {
  width: 12rem;
  max-width: 100%;
  padding: 2px 8px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
  font-size: 0.8125rem;
}
.tag-bar__options {
  position: absolute;
  top: 100%;
  left: 0;
  z-index: 30;
  min-width: 100%;
  max-height: 16rem;
  margin: 2px 0 0;
  padding: 4px 0;
  overflow-y: auto;
  list-style: none;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-surface);
  box-shadow: 0 4px 12px rgb(0 0 0 / 0.15);
}
.tag-bar__option {
  padding: 4px 10px;
  font-size: 0.8125rem;
  white-space: nowrap;
  cursor: pointer;
}
.tag-bar__option[aria-selected="true"] { background: var(--color-surface-hover); }
.tag-bar__option--create { border-top: 1px solid var(--color-border); color: var(--color-accent); }
.tag-bar__n { color: var(--color-muted); font-size: 0.75rem; }
.tag-bar__note:not(.sr-only) { color: var(--color-error); font-size: 0.75rem; }
/* spec 043: 44 px targets and a 16 px input (no iOS zoom) on a phone */
@media (max-width: 820px) {
  .tag-bar__link,
  .tag-bar__remove { min-height: var(--tap); }
  /* the adder keeps its small pill; its 44 px tap box is an invisible ::before */
  .tag-bar__add::before {
    content: '';
    position: absolute;
    left: 50%;
    top: 50%;
    width: max(100%, var(--tap, 44px));
    height: max(100%, var(--tap, 44px));
    transform: translate(-50%, -50%);
  }
  .tag-bar__remove { min-width: var(--tap); padding: 0; }
  .tag-bar__link { display: inline-flex; align-items: center; }
  .tag-bar__input { min-height: var(--tap); font-size: 1rem; }
  .tag-bar__option { min-height: var(--tap); display: flex; align-items: center; gap: 6px; }
}
</style>
