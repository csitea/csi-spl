<!-- Spec 182 section 13 (SPL-9876): what an import would do, before anything
     is written: the loops to add in file order, the skipped ones each with
     its reason, then Cancel / Add loops. Shown in the loops dialog in place
     of the list; like LoopsFileButtons it knows no topic or channel. -->
<template>
  <section class="loops-import" :aria-label="t('feed.loops_file.import')" data-testid="loops-import-preview">
    <template v-for="g in groups" :key="g.id">
      <h3 class="loops-import__head" :data-testid="'loops-import-' + g.id">{{ g.title }}</h3>
      <ul v-if="g.rows.length" class="loops-import__list">
        <li v-for="(r, i) in g.rows" :key="i" :data-testid="'loops-import-' + g.id + '-row'">
          <strong v-if="r.title">{{ r.title }}</strong>
          <span class="loops-import__prompt">{{ r.prompt }}</span>
          <span v-if="r.paused" class="muted">{{ t('feed.topic_loops.state_paused') }}</span>
          <span v-if="r.reason" class="loops-import__reason">{{ r.reason }}</span>
        </li>
      </ul>
    </template>
    <div class="loops-import__actions">
      <button type="button" class="btn ghost" data-testid="loops-import-cancel" :disabled="busy" @click="emit('cancel')">{{ t('common.cancel') }}</button>
      <button ref="go" type="button" class="btn primary" data-testid="loops-import-confirm" :disabled="busy || !plan.add.length" @click="emit('confirm')">{{ t('feed.loops_file.confirm') }}</button>
    </div>
  </section>
</template>

<script setup lang="ts">
import { loopFirstLine, loopTitle } from '~/utils/topic-loops.mjs'
import type { LoopConfig, LoopImportPlan, LoopText } from '~/utils/loops-yaml.mjs'

const props = defineProps<{ plan: LoopImportPlan, busy: boolean }>()
const emit = defineEmits<{ cancel: [], confirm: [] }>()
const { t, locale } = useI18n({ useScope: 'global' })

const row = (c: LoopConfig, reason?: LoopText) => ({
  title: loopTitle(c, t, locale.value),
  prompt: loopFirstLine(c.prompt),
  paused: c.paused,
  reason: reason ? t(reason[0], reason[1]) : '',
})
const groups = computed(() => [
  { id: 'add', title: t('feed.loops_file.to_add', { n: props.plan.add.length }), rows: props.plan.add.map((x) => row(x.config)) },
  { id: 'skip', title: t('feed.loops_file.skipped', { n: props.plan.skip.length }), rows: props.plan.skip.map((x) => row(x.config, x.reason)) },
].filter((g) => g.id === 'add' || g.rows.length))

/* the list this replaces held the focus: give the keyboard the next step */
const go = ref<HTMLButtonElement | null>(null)
onMounted(() => go.value?.focus())
</script>

<style scoped>
.loops-import { display: flex; flex-direction: column; gap: 8px; min-width: 0; font-size: var(--omnibox-fs); }
.loops-import__head { margin: 0; font-size: var(--omnibox-fs); }
.loops-import__list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 6px; }
.loops-import__list li { display: flex; flex-direction: column; border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 6px 10px; overflow-wrap: anywhere; }
.loops-import__reason { color: var(--color-danger); }
.loops-import__actions { display: flex; flex-wrap: wrap; justify-content: flex-end; gap: 6px; }
@media (max-width: 600px) {
  .loops-import__actions { position: sticky; bottom: 0; margin-inline: -12px; padding: 8px 12px max(8px, env(safe-area-inset-bottom)); background: var(--color-surface); border-top: 1px solid var(--color-border); }
  .loops-import__actions .btn { min-height: var(--tap, 44px); flex: 1 1 0; }
}
</style>
