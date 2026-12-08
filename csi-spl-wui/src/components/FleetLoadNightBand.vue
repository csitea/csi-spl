<!-- Fleet load, the night slot (rdb 0362, spec 074 section 14): the same
     band fields as the day band of FleetLoadCard.vue (low, high, runner CPU
     cap, CI runner CPUs, per-box bands), each empty = the day's value. The
     card owns the draft and the one Save; this component edits its
     v-model:night (a prop and an update:night emit, no defineModel). The box suggestions are the card's datalist tenant-fleet-suggest. -->
<template>
  <fieldset class="fl-field fl-slot" data-test="tenant-fleet-night">
    <legend>
      {{ t('tenant_settings.fleet_load_slot_night', { from: FLEET_NIGHT_FROM, to: FLEET_DAY_FROM }) }}
      <small v-if="now" class="fl-now" data-test="tenant-fleet-night-now">{{ t('tenant_settings.fleet_load_slot_now') }}</small>
    </legend>
    <small class="muted">{{ t('tenant_settings.fleet_load_slot_night_hint') }}</small>
    <div class="fl-slot__marks">
      <label v-for="f in FIELDS" :key="f.key" class="fl-band__f" :data-test="'tenant-fleet-night-' + f.test + '-field'">
        <span class="muted">{{ t(f.label) }}</span>
        <input
          :value="night[f.key]"
          type="number"
          :min="f.min"
          :max="f.max"
          step="1"
          inputmode="numeric"
          autocomplete="off"
          :placeholder="String(fallback[f.key])"
          :disabled="saving"
          :data-test="'tenant-fleet-night-' + f.test"
          @input="edit(f.key, ($event.target as HTMLInputElement).value)"
        >
      </label>
    </div>
    <span id="tenant-fleet-night-bands-label" class="muted">{{ t('tenant_settings.fleet_load_bands') }}</span>
    <ul v-if="night.boxes.length" class="fl-list" data-test="tenant-fleet-night-bands" aria-labelledby="tenant-fleet-night-bands-label">
      <li v-for="(b, i) in night.boxes" :key="b.box" class="fl-row fl-band" data-test="tenant-fleet-night-band" :data-box="b.box">
        <code class="fl-row__id">{{ b.box }}</code>
        <label v-for="f in BAND_FIELDS" :key="f.key" class="fl-band__f">
          <span class="muted">{{ t(f.label) }}</span>
          <input
            :value="b[f.key] ?? ''"
            type="number"
            :min="f.min"
            :max="f.max"
            step="1"
            inputmode="numeric"
            autocomplete="off"
            :aria-label="t(f.label) + ' ' + b.box"
            :disabled="saving"
            :data-test="'tenant-fleet-night-band-' + f.test"
            @input="editBand(i, f.key, ($event.target as HTMLInputElement).value)"
          >
        </label>
        <button
          type="button"
          class="icon-btn"
          :disabled="saving"
          :title="t('tenant_settings.remove')"
          :aria-label="t('tenant_settings.remove') + ' ' + b.box"
          data-test="tenant-fleet-night-band-remove"
          @click="removeBand(i)"
        >
          <UiIcon name="x" :size="16" />
        </button>
      </li>
    </ul>
    <p v-else class="muted" data-test="tenant-fleet-night-bands-empty">{{ t('tenant_settings.fleet_load_slot_bands_empty') }}</p>
    <div class="fl-add">
      <input
        v-model="bandBox"
        type="text"
        list="tenant-fleet-suggest"
        maxlength="32"
        autocomplete="off"
        spellcheck="false"
        :placeholder="t('tenant_settings.fleet_load_box_placeholder')"
        :aria-label="t('tenant_settings.fleet_load_bands') + ': ' + t('tenant_settings.fleet_load_box_placeholder')"
        :disabled="saving"
        data-test="tenant-fleet-night-band-input"
        @keydown.enter.prevent="addBand"
      >
      <button type="button" class="btn ghost" :disabled="saving || !bandBox.trim()" data-test="tenant-fleet-night-band-add" @click="addBand">
        {{ t('tenant_settings.add') }}
      </button>
    </div>
  </fieldset>
</template>

<script setup lang="ts">
import { FLEET_DAY_FROM, FLEET_NIGHT_FROM } from '~/utils/fleet-load-slots.mjs'
import { FLEET_BOX_MAX, FLEET_RUNNER_CPUS_MAX, validFleetBox } from '~/utils/fleet-load.mjs'
import type { FleetBoxBand, FleetNight } from '~/utils/fleet-load.mjs'

type Mark = 'low' | 'high' | 'runnerCpuPct' | 'runnerCpus'
type BandKey = 'low' | 'aim' | 'high' | 'runnerCpuPct' | 'runnerCpus'

const props = defineProps<{
  night: FleetNight
  /** what an empty field falls back to: the day band as edited */
  fallback: Record<Mark, number | string>
  saving: boolean
  /** the night slot is the one in force now */
  now: boolean
}>()
const emit = defineEmits<{ error: [string], 'update:night': [FleetNight] }>()
/* v-model:night by hand: defineModel pulls Vue's useModel into the vendor
   chunk every page loads (+0.4 KB gzip on `/`, ci_home_gzip_kb); this is the
   only component that used it. */
const night = computed<FleetNight>({
  get: () => props.night,
  set: (v) => emit('update:night', v),
})

const { t } = useI18n({ useScope: 'global' })
const bandBox = ref('')

const FIELDS: { key: Mark, test: string, label: string, min: number, max: number }[] = [
  { key: 'low', test: 'low', label: 'tenant_settings.fleet_load_low', min: 1, max: 99 },
  { key: 'high', test: 'high', label: 'tenant_settings.fleet_load_high', min: 2, max: 100 },
  { key: 'runnerCpuPct', test: 'cpu', label: 'tenant_settings.fleet_load_cpu', min: 1, max: 100 },
  { key: 'runnerCpus', test: 'cpus', label: 'tenant_settings.fleet_load_runner_cpus', min: 0, max: FLEET_RUNNER_CPUS_MAX },
]
const BAND_FIELDS: { key: BandKey, test: string, label: string, min: number, max: number }[] = [
  { key: 'low', test: 'low', label: 'tenant_settings.fleet_load_low', min: 1, max: 99 },
  { key: 'aim', test: 'aim', label: 'tenant_settings.fleet_load_aim', min: 1, max: 100 },
  { key: 'high', test: 'high', label: 'tenant_settings.fleet_load_high', min: 2, max: 100 },
  { key: 'runnerCpuPct', test: 'cpu', label: 'tenant_settings.fleet_load_cpu', min: 1, max: 100 },
  { key: 'runnerCpus', test: 'cpus', label: 'tenant_settings.fleet_load_runner_cpus', min: 0, max: FLEET_RUNNER_CPUS_MAX },
]

function num(v: string): number | '' {
  return v.trim() === '' ? '' : Number(v)
}

function edit(key: Mark, v: string) {
  night.value = { ...night.value, [key]: num(v) }
}

function editBand(i: number, key: BandKey, v: string) {
  const n = num(v)
  const val = key === 'low' || key === 'high' ? (n === '' ? 0 : n) : (n === '' ? null : n)
  const boxes = night.value.boxes.map((b, j): FleetBoxBand => (j === i ? { ...b, [key]: val } : b))
  night.value = { ...night.value, boxes }
}

function removeBand(i: number) {
  night.value = { ...night.value, boxes: night.value.boxes.filter((_, j) => j !== i) }
}

function addBand() {
  const id = bandBox.value.trim()
  const cur = night.value
  if (!validFleetBox(id) || cur.boxes.some((b) => b.box === id)) {
    emit('error', t('tenant_settings.fleet_load_bad_box'))
    return
  }
  if (cur.boxes.length >= FLEET_BOX_MAX) {
    emit('error', t('tenant_settings.fleet_load_full'))
    return
  }
  const low = Number(cur.low === '' ? props.fallback.low : cur.low)
  const high = Number(cur.high === '' ? props.fallback.high : cur.high)
  night.value = { ...cur, boxes: cur.boxes.concat({ box: id, low, high }) }
  bandBox.value = ''
  emit('error', '')
}
</script>

<style scoped>
.fl-slot { border: 0; padding: 0; margin: 0 0 14px; display: flex; flex-direction: column; align-items: flex-start; gap: 4px; min-width: 0; max-width: 100%; }
.fl-slot legend { padding: 0; font-weight: 600; }
.fl-now { margin-left: 8px; color: var(--color-ok); font-weight: 400; }
.fl-slot__marks { display: flex; flex-wrap: wrap; gap: 8px; align-items: flex-end; max-width: 100%; }
.fl-list { list-style: none; margin: 4px 0; padding: 0; display: flex; flex-direction: column; gap: 2px; max-width: 100%; }
.fl-row { display: flex; align-items: center; gap: 8px; min-height: 36px; min-width: 0; }
.fl-row__id { min-width: 0; overflow-wrap: anywhere; }
.fl-band { flex-wrap: wrap; align-items: flex-end; }
.fl-band .fl-row__id { flex: 1 1 8ch; }
.fl-band__f { display: inline-flex; flex-direction: column; gap: 2px; min-width: 0; }
.fl-slot input[type="number"] { width: 6em; min-width: 0; padding: 4px 6px; background: var(--color-surface); color: var(--color-fg); border: 1px solid var(--color-border-strong); }
.fl-add { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; max-width: 100%; }
.fl-add input { flex: 1 1 10em; width: 12em; max-width: 100%; min-width: 0; padding: 6px 8px; background: var(--color-surface); color: var(--color-fg); border: 1px solid var(--color-border-strong); }
@media (max-width: 820px) {
  .fl-slot input[type="number"] { width: 4.5em; min-height: var(--tap, 44px); }
  .fl-add input { width: 100%; min-height: var(--tap, 44px); }
  .fl-row { min-height: var(--tap, 44px); }
  .fl-row .icon-btn { width: var(--tap, 44px); height: var(--tap, 44px); }
  .fl-add .btn { min-height: var(--tap, 44px); }
}
</style>
