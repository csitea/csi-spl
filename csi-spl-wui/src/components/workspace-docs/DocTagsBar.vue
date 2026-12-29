<!-- Spec 196 section 9 (SPL-7830; owner HUM-10, t1 da6aac64: "Issues,
     discussions, QTO docs, everything"): the open Qto document's workspace
     tags, under the page header, shown and hidden by its +T (SPL-8073, the
     topics' TagAddButton), which also saves the typed text. Each chip reads #name and opens the search
     tag:<name>, which finds the documents, topics, issues and calendar
     entries carrying it; x removes it. The field adds one or more tags
     (Enter, or "a, b" pasted), the topic chips' rules: lower case, '#'
     stripped, at most 10. The hub decides every write (a member without
     docs.write gets its refusal line). A lazy chunk of the docs page. -->
<template>
  <div class="doc-tags" role="group" :aria-label="t('doc_tags.label')" data-test="doc-tags" @keydown.esc.prevent.stop="emit('close')">
    <ul class="doc-tags__chips">
      <li v-for="tag in tags" :key="tag" class="doc-tags__chip" data-test="doc-tag-chip" :data-tag="tag">
        <NuxtLink class="doc-tags__link" :to="localePath({ path: '/search', query: { q: 'tag:' + tag } })" :aria-label="t('topic_tags.chip_aria', { tag })">#{{ tag }}</NuxtLink>
        <button
          type="button"
          class="doc-tags__remove"
          data-test="doc-tag-remove"
          :aria-label="t('topic_tags.remove_aria', { tag })"
          :title="t('topic_tags.remove_aria', { tag })"
          :disabled="busy"
          @click="remove(tag)"
        ><UiIcon name="x" :size="12" /></button>
      </li>
    </ul>
    <input
      v-if="!full"
      ref="inputEl"
      v-model="query"
      class="doc-tags__input"
      data-test="doc-tag-input"
      type="text"
      :aria-label="t('topic_tags.placeholder')"
      :placeholder="t('topic_tags.placeholder')"
      maxlength="400"
      autocomplete="off"
      enterkeyhint="done"
      :disabled="busy"
      @keydown.enter.prevent="add"
    >
    <span class="doc-tags__note" :class="{ 'sr-only': !note }" role="status" data-test="doc-tag-note">{{ note }}</span>
  </div>
</template>

<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import { DocTreeError, type DocTreeClient } from './-doctree-api'
import { splitTagInput } from '~/utils/tag-match'

/** At most 10 tags on a document (spec 196 2.3, 9.2). */
const TAGS_MAX = 10
/** The hub's refusal tokens and the line each one shows. */
const ERROR_KEYS: Readonly<Record<string, string>> = Object.freeze({
  bad_tag: 'topic_tags.error_bad_tag',
  too_many_tags: 'doc_tags.limit_reached',
  forbidden: 'topic_tags.error_forbidden',
  repo_docs_read_only: 'topic_tags.error_forbidden',
  demo_read_only: 'topic_tags.error_forbidden',
})

const props = defineProps<{ doc: string, client: DocTreeClient }>()
const emit = defineEmits<{ close: [] }>()
const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()

const tags = ref<string[]>([])
const query = ref('')
const note = ref('')
const busy = ref(false)
const full = computed(() => tags.value.length >= TAGS_MAX)
const inputEl = ref<HTMLInputElement | null>(null)
/* shown on +T: ready to type, without moving the document */
const focusInput = () => inputEl.value?.focus({ preventScroll: true })
onMounted(focusInput)

function failed(e: unknown) {
  const token = e instanceof DocTreeError ? e.code : ''
  note.value = t(ERROR_KEYS[token] ?? 'topic_tags.error_generic')
}

async function load(doc: string) {
  tags.value = []
  note.value = ''
  if (!doc) return
  try {
    const got = await props.client.tags(doc)
    if (doc === props.doc) tags.value = got
  } catch { /* no tags shown: the document itself reports a failed read */ }
}
watch(() => props.doc, load, { immediate: true })

/* the field is emptied whatever the outcome, as on a topic (TopicTagsBar
   commit): text left in it would make the next +T save again, never hide */
async function add() {
  const typed = splitTagInput(query.value)
  const want = typed.filter((s) => !tags.value.includes(s))
  if (!want.length) {
    if (query.value.trim()) note.value = typed.length ? '' : t('topic_tags.error_bad_tag')
    query.value = ''
    void nextTick(focusInput)
    return
  }
  query.value = ''
  busy.value = true
  note.value = ''
  try {
    for (const s of want) {
      if (tags.value.length >= TAGS_MAX) {
        note.value = t('doc_tags.limit_reached')
        break
      }
      tags.value = (await props.client.addTag(props.doc, s)).tags
    }
  } catch (e) {
    failed(e)
  } finally {
    busy.value = false
    void nextTick(focusInput) /* a disabled field loses the focus */
  }
}

/** +T on the open tags: true when it takes the typed text, false when there is none (+T hides them) */
function save(): boolean {
  if (full.value || !query.value.trim()) return false
  void add()
  return true
}
defineExpose({ full, save })

async function remove(tag: string) {
  busy.value = true
  note.value = ''
  try {
    tags.value = (await props.client.removeTag(props.doc, tag)).tags
  } catch (e) {
    failed(e)
  } finally {
    busy.value = false
  }
}
</script>

<style scoped>
/* one row in the page's fixed slot: more chips scroll sideways, never a
   second row (a deep link's landing must not move) */
.doc-tags {
  display: flex;
  flex-wrap: nowrap;
  align-items: center;
  gap: 6px;
  height: 100%;
  min-width: 0;
  padding: 0 16px;
  overflow-x: auto;
  overflow-y: hidden;
  scrollbar-width: thin;
}
.doc-tags__chips {
  display: contents;
  list-style: none;
}
.doc-tags__chip {
  flex: 0 0 auto;
  display: inline-flex;
  align-items: center;
  max-width: 100%;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  background: var(--color-surface-hover);
  font-size: 0.75rem;
  line-height: 1.3;
}
.doc-tags__link {
  padding: 2px 8px;
  color: var(--color-fg);
  text-decoration: none;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.doc-tags__link:hover { text-decoration: underline; }
.doc-tags__remove {
  display: inline-flex;
  align-items: center;
  padding: 2px 6px 2px 0;
  border: 0;
  background: none;
  color: var(--color-muted);
  cursor: pointer;
  font: inherit;
}
.doc-tags__input {
  flex: 0 1 10rem;
  min-width: 6rem;
  padding: 2px 8px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  background: transparent;
  color: var(--color-fg);
  font-size: 0.75rem;
}
.doc-tags__note {
  flex: 0 0 auto;
  color: var(--color-muted);
  white-space: nowrap;
  font-size: 0.75rem;
}
:is(.doc-tags__link, .doc-tags__remove, .doc-tags__input):focus-visible {
  outline: var(--focus-ring-w) solid var(--focus-ring);
  outline-offset: 1px;
}
/* spec 043: 44 px targets and a 16 px input (no iOS zoom) on a phone, as the topic's tags */
@media (max-width: 820px) {
  .doc-tags { padding: 0 6px; }
  .doc-tags__link { display: inline-flex; align-items: center; min-height: var(--tap); }
  .doc-tags__remove { justify-content: center; min-width: var(--tap); min-height: var(--tap); padding: 0; }
  .doc-tags__input { min-height: var(--tap); font-size: 1rem; }
}
</style>
