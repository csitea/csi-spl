<!-- Spec 182 v0.18 (SPL-7654): last-runs view for a silent discussion loop,
     mounted inside TopicLoopsDialog.vue when the user clicks Last runs.
     Registered in ON_DEMAND_COMPONENTS ("idle") so its strings add 0 B to the
     first screen. -->
<template>
  <div class="loop-runs" data-testid="topic-loops-runs-view">
    <div class="loop-runs__head">
      <button type="button" class="btn ghost loop-runs__back" data-testid="topic-loops-runs-back" @click="emit('back')">
        {{ t('feed.loop_silent.runs_back') }}
      </button>
      <div class="loop-runs__titles">
        <h3 class="loop-runs__title" data-testid="topic-loops-runs-title">{{ title }}</h3>
        <p class="loop-runs__sub muted">{{ t('feed.loop_silent.runs_title') }}</p>
      </div>
    </div>
    <p v-if="error" class="loop-runs__error" role="alert" data-testid="topic-loops-runs-error">{{ t(error) }}</p>
    <p v-else-if="loading" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="!runs.length" class="muted" data-testid="topic-loops-runs-empty">{{ t('feed.loop_silent.runs_empty') }}</p>
    <ul v-else class="loop-runs__list" data-testid="topic-loops-runs-list">
      <li
        v-for="r in runs"
        :key="r.run_id"
        class="loop-runs__row"
        data-testid="topic-loops-run-row"
        :data-outcome="r.outcome"
      >
        <div class="loop-runs__meta">
          <time class="loop-runs__time" :datetime="r.started_at">{{ isoDateTime(r.started_at) }}</time>
          <span class="loop-runs__badge" :class="'loop-runs__badge--' + r.outcome" data-testid="topic-loops-run-outcome">
            {{ t(outcomeKey(r.outcome)) }}
          </span>
          <span v-if="r.agent_id" class="muted">{{ r.agent_id }}</span>
          <span v-if="r.shown" class="loop-runs__shown" data-testid="topic-loops-run-shown">{{ t('feed.loop_silent.runs_shown') }}</span>
        </div>
        <details class="loop-runs__details" data-testid="topic-loops-run-details">
          <summary>{{ t('feed.loop_silent.runs_details') }}</summary>
          <div class="loop-runs__body">
            <p class="loop-runs__label">{{ t('feed.topic_loops.prompt') }}</p>
            <p class="loop-runs__text" data-testid="topic-loops-run-prompt">{{ r.prompt_text }}</p>
            <p class="loop-runs__label">{{ t('feed.loop_silent.runs_reply') }}</p>
            <p class="loop-runs__text" data-testid="topic-loops-run-reply">{{ r.reply_text || t('feed.loop_silent.runs_no_reply_text') }}</p>
          </div>
        </details>
      </li>
    </ul>
  </div>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { createLatest } from '~/utils/latest-only.mjs'
import { isoDateTime } from '~/utils/date-iso.mjs'
import { loopErrorKey } from '~/utils/topic-loops.mjs'
import type { TopicLoop, TopicLoopRun } from '~/utils/topic-loops'

const props = defineProps<{ taskId: string, loop: TopicLoop, title: string }>()
const emit = defineEmits<{ back: [] }>()
const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()

const runs = ref<TopicLoopRun[]>([])
const loading = ref(true)
const error = ref('')
const latest = createLatest()
function outcomeKey(o: string): string {
  return o === 'ok' || o === 'failed' || o === 'running' || o === 'no_reply' || o === 'no_target' ? `feed.loop_silent.run_outcome_${o}` : 'feed.loop_silent.run_outcome_running'
}

async function load() {
  const mine = latest.next()
  loading.value = true
  error.value = ''
  try {
    const out = await api.listTopicLoopRuns(props.taskId, props.loop.loop_id)
    if (!latest.isLatest(mine)) return
    runs.value = Array.isArray(out?.runs) ? out.runs : []
  } catch (e) {
    if (latest.isLatest(mine)) error.value = loopErrorKey(e)
  } finally {
    if (latest.isLatest(mine)) loading.value = false
  }
}

watch(() => [props.taskId, props.loop.loop_id], () => { void load() })
onMounted(() => { void load() })
</script>

<style scoped>
.loop-runs { display: flex; flex-direction: column; gap: 10px; min-width: 0; font-size: var(--omnibox-fs); }
.loop-runs__head { display: flex; align-items: flex-start; gap: 10px; min-width: 0; }
.loop-runs__titles { min-width: 0; flex: 1 1 auto; }
.loop-runs__title { margin: 0; font-size: 1rem; font-weight: 600; overflow-wrap: anywhere; }
.loop-runs__sub { margin: 2px 0 0; }
.loop-runs__error { color: var(--color-danger); margin: 0; }
.loop-runs__list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }
.loop-runs__row { border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 8px 12px; display: flex; flex-direction: column; gap: 6px; min-width: 0; }
.loop-runs__meta { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 10px; }
.loop-runs__time { font-variant-numeric: tabular-nums; font-weight: 600; }
.loop-runs__badge { padding: 1px 6px; border-radius: var(--radius-sm); border: 1px solid var(--color-border); font-weight: 600; }
.loop-runs__badge--failed, .loop-runs__badge--no_target { color: var(--color-danger); border-color: var(--color-danger); }
.loop-runs__badge--ok { color: var(--color-success, var(--color-fg)); }
.loop-runs__shown { color: var(--color-muted); }
.loop-runs__details summary { cursor: pointer; color: var(--color-accent); }
.loop-runs__details summary:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: 2px; }
.loop-runs__body { margin-top: 6px; display: flex; flex-direction: column; gap: 4px; }
.loop-runs__label { margin: 0; font-weight: 600; color: var(--color-muted); }
.loop-runs__text { margin: 0 0 4px; white-space: pre-wrap; overflow-wrap: anywhere; }
@media (max-width: 600px) {
  .loop-runs__back { min-height: var(--tap, 44px); }
  .loop-runs__details summary { min-height: var(--tap, 44px); display: flex; align-items: center; }
}
</style>
