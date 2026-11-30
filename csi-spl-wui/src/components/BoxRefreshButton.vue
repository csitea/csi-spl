<!-- Spec 071 7.3, 7.4, 7.6.4 and 8.5 (SPL-6239 row T15; owner HUM-10, t1
     78f0138c, msg cfc8ec2b: "the means to see the RAM and disk utilization
     rates on the boxes within 10s of a click on a refresh button"; poll
     1a89fe8b answer 1: B, "Measured again when I press Refresh, even if it
     takes 30-60 s"). One click sends POST /v1/tenant/box-stats/refresh
     (`box` = one box, else every box the page lists) and emits the answer.
     While it runs the button is disabled and says that htop, df and du are
     being measured, with the seconds so far, up to the hub's 45 s wait
     (8.3.4); after it, the time the last one ended. The page draws it only
     for tenant.settings (7.5); a 429 says the hour's limit is reached. -->
<template>
  <div class="brb" data-test="box-refresh-wrap">
    <button
      type="button"
      class="btn ghost brb__btn"
      data-test="box-refresh"
      :disabled="busy"
      :aria-busy="busy ? 'true' : 'false'"
      :data-busy="busy ? '1' : '0'"
      @click="refresh"
    >
      <span v-if="busy" class="brb__spin" aria-hidden="true" />
      {{ busy ? t('boxes.refresh_busy', { s: elapsed, max: REFRESH_MAX_S }) : t('boxes.refresh') }}
    </button>
    <span v-if="error" class="brb__note brb__note--err" role="alert" data-test="box-refresh-error">{{ error }}</span>
    <span v-else-if="lastAt" class="brb__note muted" data-test="box-refresh-last" :title="lastAt">{{ t('boxes.refresh_last', { time: snapshotTime(lastAt) }) }}</span>
  </div>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { snapshotTime } from '~/utils/box-summary.mjs'

/* the hub's wait cap, spec 071 8.3.4 (SPOOL_HUB_BOX_REFRESH_WAIT) */
const REFRESH_MAX_S = 45

const props = defineProps<{ box?: string }>()
const emit = defineEmits<{ answer: [body: unknown] }>()

type RefreshApi = { refreshBoxStats: (opts?: { box?: string }) => Promise<unknown> }

const { t } = useI18n({ useScope: 'global' })
const busy = ref(false)
const elapsed = ref(0)
const lastAt = ref('')
const error = ref('')
let tick: ReturnType<typeof setInterval> | null = null

function stopTick() {
  if (tick) clearInterval(tick)
  tick = null
}

async function refresh() {
  if (busy.value) return
  const api = useSpoolApi() as unknown as RefreshApi
  busy.value = true
  error.value = ''
  elapsed.value = 0
  const start = Date.now()
  tick = setInterval(() => { elapsed.value = Math.floor((Date.now() - start) / 1000) }, 1000)
  try {
    emit('answer', await api.refreshBoxStats(props.box ? { box: props.box } : {}))
  } catch (e) {
    const status = Number((e as { status?: number } | null)?.status)
    error.value = status === 429 ? t('boxes.refresh_limited') : t('boxes.refresh_failed')
  } finally {
    stopTick()
    busy.value = false
    lastAt.value = new Date().toISOString()
  }
}

onUnmounted(stopTick)
</script>

<style scoped>
.brb { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 6px; min-width: 0; }
.brb__btn { display: inline-flex; align-items: center; gap: 6px; font-size: 0.8125rem; }
.brb__note { font-size: 0.6875rem; overflow-wrap: anywhere; }
.brb__note--err { color: var(--color-danger); }
.brb__spin {
  width: 10px; height: 10px; border-radius: 50%;
  border: 2px solid var(--color-border); border-top-color: var(--color-accent);
  animation: brb-spin 0.9s linear infinite;
}
@keyframes brb-spin { to { transform: rotate(360deg); } }
@media (prefers-reduced-motion: reduce) { .brb__spin { animation: none; } }
</style>
