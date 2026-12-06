<!-- SPL-7385 (owner HUM-10, t1 4aebdaf5): the Recent sub-panel of the
     Channels section, "the last 24 hours' most visited topics" of this
     reader, most opens first (GET /v1/me/visits, rdb 0363). A row is the
     topic's title (POST /v1/view/previews, which leaves out a topic the
     reader may no longer read) and its opens; a click opens /t/<topic>.
     Mounted lazily by ChannelSidebar.vue, the first time the tab opens. -->
<template>
  <div
    id="channels-subpanel-recent"
    class="sidebar-scroll recent-topics-panel"
    role="tabpanel"
    aria-labelledby="channels-subtab-recent"
    data-testid="channels-subpanel-recent"
  >
    <p v-if="shown.length === 0 && settled" class="muted recent-topics-empty" data-testid="recent-topics-empty">{{ t('sidebar.recent_empty') }}</p>
    <NuxtLink
      v-for="row in shown"
      :key="row.task_id"
      class="nav-item recent-topic-row"
      draggable="false"
      data-testid="recent-topic-row"
      :data-task="row.task_id"
      :class="{ active: isActive(row.task_id) }"
      :aria-current="isActive(row.task_id) ? 'page' : undefined"
      :title="row.title"
      :to="localePath('/t/' + row.task_id)"
    >
      <span class="label">{{ row.title }}</span>
      <span class="recent-topic-count" data-testid="recent-topic-count">
        <span aria-hidden="true">{{ row.visits }}</span>
        <span class="sr-only">{{ t('sidebar.recent_visits', { n: row.visits }) }}</span>
      </span>
    </NuxtLink>
  </div>
</template>

<script setup lang="ts">
import { useTopicStore } from '~/stores/topic'

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const route = useRoute()
const topic = useTopicStore()
/* previewLinks is a lazy client method (spool-client-lazy.mjs, view-v1 section 4.7), as LinkPreviews.vue reads it */
const api = useSpoolApi() as unknown as { previewLinks(ids: string[]): Promise<unknown> }
const { rows, loaded, load } = useRecentTopics()

/* task id -> title; null = the hub gave no card (unknown, or no longer readable) */
const titles = reactive<Record<string, string | null>>({})
const titling = ref(false)

type Preview = { task_id?: string, kind?: string, title?: string }

async function fetchTitles(ids: string[]) {
  const missing = ids.filter((id) => !(id in titles))
  if (!missing.length) return
  titling.value = true
  try {
    const out = await api.previewLinks(missing) as { previews?: Preview[] } | null
    const got = new Map((out?.previews || []).filter((p) => p.kind === 'topic').map((p) => [String(p.task_id), String(p.title || '')]))
    for (const id of missing) titles[id] = got.has(id) ? (got.get(id) || id.slice(0, 8)) : null
  } catch {
    /* no cards: show the ids rather than nothing, and ask again on the next change */
    for (const id of missing) if (!(id in titles)) titles[id] = id.slice(0, 8)
  } finally {
    titling.value = false
  }
}

watch(() => rows.value.map((r) => r.task_id), (ids) => { void fetchTitles(ids) }, { immediate: true })

const shown = computed(() => rows.value
  .filter((r) => typeof titles[r.task_id] === 'string')
  .map((r) => ({ ...r, title: titles[r.task_id] as string })))

const settled = computed(() => loaded.value && !titling.value && rows.value.every((r) => r.task_id in titles))

function isActive(id: string) {
  return topic.parentTaskId === id || route.path.endsWith('/t/' + id)
}

onMounted(() => { void load() })
</script>

<style scoped>
.recent-topic-row { gap: 8px; }
.recent-topic-row .label { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.recent-topic-count {
  margin-inline-start: auto;
  flex: none;
  padding: 0 6px;
  border-radius: var(--radius-pill);
  background: var(--color-surface-hover);
  color: var(--color-muted);
  font-size: 0.75rem;
  line-height: 1.5;
}
.recent-topics-empty { padding: 8px 12px; font-size: 0.875rem; }
</style>
