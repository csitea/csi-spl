<!-- Spec 209 6.1 (row W3, SPL-8768): column 3 for a hit that is no topic. The
     search panel previews such a hit as its whole section page, or as an
     issue's dialog; here the page is column 2, so column 3 has this read-only
     preview: what the hit's row says, and an issue's or a Qto document's own
     text. Open is the jump to the section. A topic hit is the topic pane's. -->
<template>
  <aside class="view-preview" data-testid="view-preview" :data-type="hit.row.type" :aria-label="title">
    <header class="view-preview__head">
      <UiCloseButton side="start" class="icon-btn" data-testid="view-preview-close" @click="emit('close')" />
      <UiIcon v-if="hit.item.icon" :name="hit.item.icon" :size="16" />
      <h2 class="view-preview__title">{{ title }}</h2>
      <button v-if="hit.path" type="button" class="btn ghost" data-testid="view-preview-open" @click="emit('open')">{{ t('feed.msg_menu.open') }}</button>
      <UiCloseButton side="end" class="icon-btn" data-testid="view-preview-close" @click="emit('close')" />
    </header>
    <div class="view-preview__body">
      <p class="muted view-preview__meta">{{ meta }}</p>
      <p v-if="state === 'loading'" class="muted" aria-live="polite">{{ t('search.loading') }}</p>
      <LazyPlainErrorNotice v-else-if="state === 'failed'" :error="cause" retry source="view-preview" test-id="view-preview-error" @retry="load" />
      <template v-else>
        <section v-for="part in parts" :key="part.key" class="view-preview__part">
          <h3 v-if="part.title">{{ part.title }}</h3>
          <MessageBody v-if="part.text" :body="part.text" markdown no-previews no-poll />
          <pre v-if="part.code" dir="ltr"><code>{{ part.code }}</code></pre>
        </section>
        <p v-if="more" class="muted" data-testid="view-preview-more">{{ t('views.preview_more') }}</p>
      </template>
    </div>
  </aside>
</template>

<script setup lang="ts">
import type { ViewHit } from '~/components/ViewHitList.vue'
import { useDocTree } from '~/components/workspace-docs/-doctree-api'
import { isoDateTime } from '~/utils/date-iso.mjs'

const props = defineProps<{ hit: ViewHit }>()
const emit = defineEmits<{ close: [], open: [] }>()

type Part = { key: string, title: string, text: string, code: string }
/* a long document is read in its own section; this many of its parts show here */
const DOC_PARTS = 40

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const docs = useDocTree()
const state = ref<'loading' | 'ready' | 'failed'>('loading')
const cause = ref<unknown>(null)
const parts = ref<Part[]>([])
const more = ref(false)

const textOf = (v: unknown) => String((v && typeof v === 'object' ? (v as { text?: unknown }).text : v) ?? '')
const title = computed(() => textOf(props.hit.row.title) || textOf(props.hit.row.name) || textOf(props.hit.row.display_name) || props.hit.row.display.text)
const meta = computed(() => {
  const { row, item } = props.hit
  const at = (v: unknown) => (v ? isoDateTime(new Date(String(v))) : '')
  const when = row.type === 'calendars' ? [at(row.starts_at), at(row.ends_at)].filter(Boolean).join(' – ') : item.when
  return [item.group, row.type === 'issues' ? row.key.replace(/^issues:/, '') : '', item.where, when].filter(Boolean).join(' · ')
})

async function docParts(doc: string, item: string): Promise<Part[]> {
  const { items } = await docs.subtree(doc, item)
  return items.map((it) => ({ key: it.id, title: it.title, text: it.body, code: typeof it.attrs?.src === 'string' ? it.attrs.src : '' }))
    .filter((p) => p.title || p.text || p.code)
}
async function read(): Promise<Part[]> {
  const { row } = props.hit
  if (row.type === 'docs') return docParts(String(row.doc_id), row.top ? '' : String(row.item_id || ''))
  const text = row.type === 'issues'
    ? (await api.getIssue(row.key.replace(/^issues:/, ''))).issue.description
    : textOf(row.snippet)
  return [{ key: row.key, title: '', text, code: '' }]
}
async function load() {
  const { key } = props.hit.row
  state.value = 'loading'
  try {
    const all = await read()
    if (props.hit.row.key !== key) return // the walk moved on
    parts.value = all.slice(0, DOC_PARTS)
    more.value = all.length > DOC_PARTS
    state.value = 'ready'
  } catch (e) {
    if (props.hit.row.key !== key) return
    cause.value = e
    state.value = 'failed'
  }
}
watch(() => props.hit.row.key, load, { immediate: true })
</script>

<style scoped>
/* the topic pane's place and width (main.css .topic) */
.view-preview { flex: none; display: flex; flex-direction: column; width: min(var(--topic-w), 60%); min-width: 0; min-height: 0; border-inline-start: 1px solid var(--color-border); background: var(--color-surface); }
[data-pane-arrange="stacked"] .view-preview { width: auto; height: 45%; border-inline-start: 0; border-block: 1px solid var(--color-border); }
.view-preview__head { display: flex; align-items: center; gap: 8px; flex: none; padding: 12px 14px; border-bottom: 1px solid var(--color-border); }
.view-preview__title { flex: 1 1 auto; min-width: 0; margin: 0; font-size: 1rem; overflow-wrap: anywhere; }
.view-preview__body { flex: 1 1 auto; min-height: 0; overflow-x: clip; overflow-y: auto; overscroll-behavior: contain; padding: 12px 16px; overflow-wrap: anywhere; }
.view-preview__meta { margin: 0 0 12px; font-size: 0.8125rem; }
.view-preview__part > h3 { margin: 12px 0 4px; font-size: 0.9375rem; }
.view-preview__part > pre { white-space: pre-wrap; }
</style>
