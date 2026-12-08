<!-- Fleet load (rdb 0118): low / high as a percent of a box's cores, and the
     order the boxes take a new agent. GET/PATCH /v1/operator/fleet-load.
     Shown only when that GET succeeds. A 403 operator.workspaces hides the
     card (the nav entry is hidden by the same probe in tenant-settings.vue).
     A reset sends JSON null, which is the hub's "back to the default".
     Per-box bands (rdb 0134): a box listed there uses its own low / high
     instead of the fleet band; the PATCH sends the whole map.
     Agent types (rdb 0149): one on/off per kind; no box starts a new agent
     of a kind that is off. A kind a box paused (its usage limit) shows
     "paused ... until"; Resume lifts it.
     Runner CPU cap (rdb 0152): the % of a box's cores CI runners plus agents
     may use, fleet-wide, and a band's own cap where set (empty = the fleet's).
     Every boxes PATCH carries each band's cap: the hub replaces the map.
     Each per-box box has a visible label above it (SPL-3876, t1 f456ecd5), and
     a band takes an Aim % (low <= aim <= high, empty = high): the level the
     box pick aims to keep that box at.
     CI overflow (rdb 0185): one on/off for CI overflowing to the box runners,
     and the cores those runners may take (0 = the cnf share), fleet-wide and
     a band's own where set (empty = the fleet's).
     Time slots (rdb 0362, spec 074 section 14): the band fields above the
     night section are the day slot, 08:00-20:00 UTC, which is also the band
     of any time without a slot; FleetLoadNightBand.vue is the night slot,
     20:00-08:00 UTC, each field empty = the day's. Box order, CI overflow
     and agent types are the same day and night. One Save sends it all. -->
<template>
  <div data-test="tenant-fleet-root" :data-state="state">
    <p v-if="state === 'loading'" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="state === 'error'" class="fl-error" role="alert" data-test="tenant-fleet-load-error">{{ loadError }}</p>
    <SettingsSection
      v-else-if="state === 'ready' && view"
      id="tenant-fleet-load"
      :title="t('tenant_settings.fleet_load_title')"
      data-test="tenant-settings-fleet-load"
    >
      <p class="muted fl-hint">{{ t('tenant_settings.fleet_load_hint') }}</p>
      <p class="fl-slot-h" data-test="tenant-fleet-day">
        {{ t('tenant_settings.fleet_load_slot_day', { from: FLEET_DAY_FROM, to: FLEET_NIGHT_FROM }) }}
        <small v-if="view.slot !== 'night'" class="fl-now" data-test="tenant-fleet-day-now">{{ t('tenant_settings.fleet_load_slot_now') }}</small>
      </p>
      <div class="fl-field">
        <label for="tenant-fleet-low">{{ t('tenant_settings.fleet_load_low') }}</label>
        <input
          id="tenant-fleet-low"
          :value="low"
          type="number"
          min="1"
          max="99"
          step="1"
          inputmode="numeric"
          autocomplete="off"
          data-test="tenant-fleet-low"
          :data-using-default="lowUsesDefault ? '1' : '0'"
          @input="editLow(($event.target as HTMLInputElement).value)"
        >
        <small class="muted" data-test="tenant-fleet-low-default">{{ t('tenant_settings.fleet_load_default', { n: view.defaults.low }) }}</small>
        <small v-if="lowUsesDefault" class="muted" data-test="tenant-fleet-low-using">{{ t('tenant_settings.fleet_load_using_default') }}</small>
        <button type="button" class="btn ghost" :disabled="saving || lowUsesDefault" data-test="tenant-fleet-low-reset" @click="resetToDefault('low')">
          {{ t('tenant_settings.fleet_load_reset') }}
        </button>
      </div>
      <div class="fl-field">
        <label for="tenant-fleet-high">{{ t('tenant_settings.fleet_load_high') }}</label>
        <input
          id="tenant-fleet-high"
          :value="high"
          type="number"
          min="2"
          max="100"
          step="1"
          inputmode="numeric"
          autocomplete="off"
          data-test="tenant-fleet-high"
          :data-using-default="highUsesDefault ? '1' : '0'"
          @input="editHigh(($event.target as HTMLInputElement).value)"
        >
        <small class="muted" data-test="tenant-fleet-high-default">{{ t('tenant_settings.fleet_load_default', { n: view.defaults.high }) }}</small>
        <small v-if="highUsesDefault" class="muted" data-test="tenant-fleet-high-using">{{ t('tenant_settings.fleet_load_using_default') }}</small>
        <button type="button" class="btn ghost" :disabled="saving || highUsesDefault" data-test="tenant-fleet-high-reset" @click="resetToDefault('high')">
          {{ t('tenant_settings.fleet_load_reset') }}
        </button>
      </div>

      <div class="fl-field">
        <label for="tenant-fleet-cpu">{{ t('tenant_settings.fleet_load_cpu') }}</label>
        <small class="muted">{{ t('tenant_settings.fleet_load_cpu_hint') }}</small>
        <input
          id="tenant-fleet-cpu"
          :value="cpu"
          type="number"
          min="1"
          max="100"
          step="1"
          inputmode="numeric"
          autocomplete="off"
          data-test="tenant-fleet-cpu"
          :data-using-default="cpuUsesDefault ? '1' : '0'"
          @input="editCpu(($event.target as HTMLInputElement).value)"
        >
        <small class="muted" data-test="tenant-fleet-cpu-default">{{ t('tenant_settings.fleet_load_default', { n: view.defaults.runnerCpuPct }) }}</small>
        <small v-if="cpuUsesDefault" class="muted" data-test="tenant-fleet-cpu-using">{{ t('tenant_settings.fleet_load_using_default') }}</small>
        <button type="button" class="btn ghost" :disabled="saving || cpuUsesDefault" data-test="tenant-fleet-cpu-reset" @click="resetToDefault('cpu')">
          {{ t('tenant_settings.fleet_load_reset') }}
        </button>
      </div>

      <div class="fl-field">
        <label for="tenant-fleet-cpus">{{ t('tenant_settings.fleet_load_runner_cpus') }}</label>
        <small class="muted">{{ t('tenant_settings.fleet_load_runner_cpus_hint') }}</small>
        <input
          id="tenant-fleet-cpus"
          :value="cpus"
          type="number"
          min="0"
          :max="FLEET_RUNNER_CPUS_MAX"
          step="1"
          inputmode="numeric"
          autocomplete="off"
          data-test="tenant-fleet-cpus"
          :data-using-default="cpusUseDefault ? '1' : '0'"
          @input="editCpus(($event.target as HTMLInputElement).value)"
        >
        <small class="muted" data-test="tenant-fleet-cpus-default">{{ t('tenant_settings.fleet_load_default', { n: view.defaults.runnerCpus }) }}</small>
        <small v-if="cpusUseDefault" class="muted" data-test="tenant-fleet-cpus-using">{{ t('tenant_settings.fleet_load_using_default') }}</small>
        <button type="button" class="btn ghost" :disabled="saving || cpusUseDefault" data-test="tenant-fleet-cpus-reset" @click="resetToDefault('cpus')">
          {{ t('tenant_settings.fleet_load_reset') }}
        </button>
      </div>

      <div class="fl-field">
        <span id="tenant-fleet-bands-label">{{ t('tenant_settings.fleet_load_bands') }}</span>
        <small class="muted">{{ t('tenant_settings.fleet_load_bands_hint') }}</small>
        <small v-if="bandsUseDefault" class="muted" data-test="tenant-fleet-bands-using">{{ t('tenant_settings.fleet_load_bands_default') }}</small>
        <ul v-if="bands.length" class="fl-list" data-test="tenant-fleet-bands" aria-labelledby="tenant-fleet-bands-label">
          <li v-for="(b, i) in bands" :key="b.box" class="fl-row fl-band" data-test="tenant-fleet-band" :data-box="b.box">
            <code class="fl-row__id">{{ b.box }}</code>
            <label class="fl-band__f" data-test="tenant-fleet-band-low-field">
              <span class="muted" data-test="tenant-fleet-band-label">{{ t('tenant_settings.fleet_load_low') }}</span>
              <input
                :value="b.low"
                type="number"
                min="1"
                max="99"
                step="1"
                inputmode="numeric"
                autocomplete="off"
                :aria-label="t('tenant_settings.fleet_load_low') + ' ' + b.box"
                data-test="tenant-fleet-band-low"
                @input="editBand(i, 'low', ($event.target as HTMLInputElement).value)"
              >
            </label>
            <label class="fl-band__f" data-test="tenant-fleet-band-aim-field">
              <span class="muted" data-test="tenant-fleet-band-label">{{ t('tenant_settings.fleet_load_aim') }}</span>
              <input
                :value="b.aim ?? ''"
                type="number"
                :min="b.low"
                :max="b.high"
                step="1"
                inputmode="numeric"
                autocomplete="off"
                :placeholder="String(b.high)"
                :title="t('tenant_settings.fleet_load_aim_box', { n: b.high })"
                :aria-label="t('tenant_settings.fleet_load_aim') + ' ' + b.box"
                data-test="tenant-fleet-band-aim"
                @input="editBand(i, 'aim', ($event.target as HTMLInputElement).value)"
              >
            </label>
            <label class="fl-band__f" data-test="tenant-fleet-band-high-field">
              <span class="muted" data-test="tenant-fleet-band-label">{{ t('tenant_settings.fleet_load_high') }}</span>
              <input
                :value="b.high"
                type="number"
                min="2"
                max="100"
                step="1"
                inputmode="numeric"
                autocomplete="off"
                :aria-label="t('tenant_settings.fleet_load_high') + ' ' + b.box"
                data-test="tenant-fleet-band-high"
                @input="editBand(i, 'high', ($event.target as HTMLInputElement).value)"
              >
            </label>
            <label class="fl-band__f" data-test="tenant-fleet-band-cpu-field">
              <span class="muted" data-test="tenant-fleet-band-label">{{ t('tenant_settings.fleet_load_cpu') }}</span>
              <input
                :value="b.runnerCpuPct ?? ''"
                type="number"
                min="1"
                max="100"
                step="1"
                inputmode="numeric"
                autocomplete="off"
                :placeholder="String(fleetCpu)"
                :title="t('tenant_settings.fleet_load_cpu_box', { n: fleetCpu })"
                :aria-label="t('tenant_settings.fleet_load_cpu') + ' ' + b.box"
                data-test="tenant-fleet-band-cpu"
                @input="editBand(i, 'runnerCpuPct', ($event.target as HTMLInputElement).value)"
              >
            </label>
            <label class="fl-band__f" data-test="tenant-fleet-band-cpus-field">
              <span class="muted" data-test="tenant-fleet-band-label">{{ t('tenant_settings.fleet_load_runner_cpus') }}</span>
              <input
                :value="b.runnerCpus ?? ''"
                type="number"
                min="0"
                :max="FLEET_RUNNER_CPUS_MAX"
                step="1"
                inputmode="numeric"
                autocomplete="off"
                :placeholder="String(fleetCpus)"
                :title="t('tenant_settings.fleet_load_runner_cpus_box', { n: fleetCpus })"
                :aria-label="t('tenant_settings.fleet_load_runner_cpus') + ' ' + b.box"
                data-test="tenant-fleet-band-cpus"
                @input="editBand(i, 'runnerCpus', ($event.target as HTMLInputElement).value)"
              >
            </label>
            <button
              type="button"
              class="icon-btn"
              :disabled="saving"
              :title="t('tenant_settings.remove')"
              :aria-label="t('tenant_settings.remove') + ' ' + b.box"
              data-test="tenant-fleet-band-remove"
              @click="removeBand(i)"
            >
              <UiIcon name="x" :size="16" />
            </button>
          </li>
        </ul>
        <p v-else class="muted" data-test="tenant-fleet-bands-empty">{{ t('tenant_settings.fleet_load_bands_empty') }}</p>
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
            data-test="tenant-fleet-band-input"
            @keydown.enter.prevent="addBand"
          >
          <button type="button" class="btn ghost" :disabled="saving || !bandBox.trim()" data-test="tenant-fleet-band-add" @click="addBand">
            {{ t('tenant_settings.add') }}
          </button>
          <button type="button" class="btn ghost" :disabled="saving || bandsUseDefault" data-test="tenant-fleet-bands-reset" @click="resetToDefault('boxes')">
            {{ t('tenant_settings.fleet_load_reset') }}
          </button>
        </div>
      </div>

      <FleetLoadNightBand
        v-model:night="night"
        :fallback="nightFallback"
        :saving="saving"
        :now="view.slot === 'night'"
        @error="formError = $event"
      />

      <p class="muted fl-shared" data-test="tenant-fleet-shared">{{ t('tenant_settings.fleet_load_slot_shared') }}</p>
      <div class="fl-field" data-test="tenant-fleet-overflow-field">
        <label class="fl-kind__switch">
          <input
            type="checkbox"
            role="switch"
            :checked="overflow"
            :disabled="saving"
            data-test="tenant-fleet-overflow"
            :data-using-default="overflowUsesDefault ? '1' : '0'"
            @change="editOverflow(($event.target as HTMLInputElement).checked)"
          >
          <span>{{ t('tenant_settings.fleet_load_ci_overflow') }}</span>
          <span class="muted">{{ overflow ? t('tenant_settings.fleet_load_kind_on') : t('tenant_settings.fleet_load_kind_off') }}</span>
        </label>
        <small class="muted">{{ t('tenant_settings.fleet_load_ci_overflow_hint') }}</small>
        <small v-if="overflowUsesDefault" class="muted" data-test="tenant-fleet-overflow-using">{{ t('tenant_settings.fleet_load_using_default') }}</small>
        <button type="button" class="btn ghost" :disabled="saving || overflowUsesDefault" data-test="tenant-fleet-overflow-reset" @click="resetToDefault('overflow')">
          {{ t('tenant_settings.fleet_load_reset') }}
        </button>
      </div>

      <div class="fl-field">
        <span id="tenant-fleet-boxes-label">{{ t('tenant_settings.fleet_load_boxes') }}</span>
        <small class="muted">{{ t('tenant_settings.fleet_load_boxes_hint') }}</small>
        <small class="muted" data-test="tenant-fleet-order-default">{{ t('tenant_settings.fleet_load_boxes_default') }}</small>
        <small v-if="orderUsesDefault" class="muted" data-test="tenant-fleet-order-using">{{ t('tenant_settings.fleet_load_using_default') }}</small>
        <ol v-if="boxes.length" class="fl-list" data-test="tenant-fleet-boxes" aria-labelledby="tenant-fleet-boxes-label">
          <li v-for="(id, i) in boxes" :key="id" class="fl-row" data-test="tenant-fleet-box" :data-box="id">
            <span class="fl-row__n">{{ i + 1 }}.</span>
            <code class="fl-row__id">{{ id }}</code>
            <button
              type="button"
              class="icon-btn"
              :disabled="i === 0 || saving"
              :title="t('tenant_settings.move_up')"
              :aria-label="t('tenant_settings.move_up') + ' ' + id"
              data-test="tenant-fleet-up"
              @click="move(i, -1)"
            >
              <UiIcon name="chevron-up" :size="16" />
            </button>
            <button
              type="button"
              class="icon-btn"
              :disabled="i === boxes.length - 1 || saving"
              :title="t('tenant_settings.move_down')"
              :aria-label="t('tenant_settings.move_down') + ' ' + id"
              data-test="tenant-fleet-down"
              @click="move(i, 1)"
            >
              <UiIcon name="chevron-down" :size="16" />
            </button>
            <button
              type="button"
              class="icon-btn"
              :disabled="saving"
              :title="t('tenant_settings.remove')"
              :aria-label="t('tenant_settings.remove') + ' ' + id"
              data-test="tenant-fleet-remove"
              @click="removeAt(i)"
            >
              <UiIcon name="x" :size="16" />
            </button>
          </li>
        </ol>
        <p v-else class="muted" data-test="tenant-fleet-boxes-empty">{{ t('tenant_settings.fleet_load_boxes_empty') }}</p>
        <div class="fl-add">
          <input
            v-model="candidate"
            type="text"
            list="tenant-fleet-suggest"
            maxlength="32"
            autocomplete="off"
            spellcheck="false"
            :placeholder="t('tenant_settings.fleet_load_box_placeholder')"
            :aria-label="t('tenant_settings.fleet_load_box_placeholder')"
            data-test="tenant-fleet-input"
            @keydown.enter.prevent="addBox"
          >
          <datalist id="tenant-fleet-suggest">
            <option v-for="id in offer" :key="id" :value="id" />
          </datalist>
          <button type="button" class="btn ghost" :disabled="saving || !candidate.trim()" data-test="tenant-fleet-add" @click="addBox">
            {{ t('tenant_settings.add') }}
          </button>
          <button type="button" class="btn ghost" :disabled="saving || orderUsesDefault" data-test="tenant-fleet-order-reset" @click="resetToDefault('order')">
            {{ t('tenant_settings.fleet_load_reset') }}
          </button>
        </div>
      </div>

      <fieldset class="fl-field fl-kinds" data-test="tenant-fleet-kinds">
        <legend>{{ t('tenant_settings.fleet_load_kinds') }}</legend>
        <small class="muted">{{ t('tenant_settings.fleet_load_kinds_hint') }}</small>
        <div
          v-for="k in FLEET_AGENT_KINDS"
          :key="k"
          class="fl-kind"
          data-test="tenant-fleet-kind"
          :data-kind="k"
          :data-on="kindOn(k) ? '1' : '0'"
        >
          <label class="fl-kind__switch">
            <input
              type="checkbox"
              role="switch"
              :checked="kindOn(k)"
              :disabled="saving || (kindOn(k) && kindsOn === 1)"
              :aria-describedby="pausedOf(k) ? 'tenant-fleet-paused-' + k : undefined"
              data-test="tenant-fleet-kind-toggle"
              @change="toggleKind(k, ($event.target as HTMLInputElement).checked)"
            >
            <code>{{ k }}</code>
            <span class="muted">{{ kindOn(k) ? t('tenant_settings.fleet_load_kind_on') : t('tenant_settings.fleet_load_kind_off') }}</span>
          </label>
          <template v-if="pausedOf(k)">
            <small :id="'tenant-fleet-paused-' + k" class="fl-paused" data-test="tenant-fleet-kind-paused">
              {{ t('tenant_settings.fleet_load_kind_paused', { reason: pausedOf(k)?.reason || '-', until: when(pausedOf(k)?.until || '') }) }}
            </small>
            <button
              type="button"
              class="btn ghost"
              :disabled="saving || lift.includes(k)"
              :aria-label="t('tenant_settings.fleet_load_kind_resume') + ' ' + k"
              data-test="tenant-fleet-kind-resume"
              @click="liftPause(k)"
            >
              {{ t('tenant_settings.fleet_load_kind_resume') }}
            </button>
          </template>
        </div>
      </fieldset>

      <div class="fl-actions">
        <button type="button" class="btn" :disabled="saving || !dirty" data-test="tenant-fleet-save" @click="save">
          {{ t('tenant_settings.save') }}
        </button>
        <p v-if="notice" class="fl-notice" role="status" data-test="tenant-fleet-notice">{{ notice }}</p>
        <p v-if="formError" class="fl-error" role="alert" data-test="tenant-fleet-form-error">{{ formError }}</p>
        <p v-if="status" class="fl-error" role="alert" data-test="tenant-fleet-error">{{ status }}</p>
      </div>
    </SettingsSection>
  </div>
</template>

<script setup lang="ts">
import SettingsSection from '~/components/SettingsSection.vue'
import FleetLoadNightBand from '~/components/FleetLoadNightBand.vue'
import { FLEET_DAY_FROM, FLEET_NIGHT_FROM, fleetNightOf } from '~/utils/fleet-load-slots.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useSessionStore } from '~/stores/session'
import { useAccessStore } from '~/stores/access'
import { useSettingSave } from '~/composables/useSettingSave'
import { useFleetLoadBoxes } from '~/composables/useFleetLoadBoxes'
import { useFleetLoadDefaults } from '~/composables/useFleetLoadDefaults'
import { isoDateTime } from '~/utils/date-iso.mjs'
import {
  FLEET_AGENT_KINDS,
  FLEET_RUNNER_CPUS_MAX,
  fleetAimOk,
  fleetBandOk,
  fleetCpuOk,
  fleetCpusOk,
  fleetKindsOk,
  fleetLoadForbidden,
  fleetLoadReadable,
  fleetLoadPatchBody,
  fleetLoadStatusDetail,
  fleetNightOk,
  normalizeFleetLoad,
  suggestFleetBoxes,
} from '~/utils/fleet-load.mjs'
import type { FleetBoxBand, FleetKindPause, FleetLoadView, FleetNight } from '~/utils/fleet-load.mjs'

type FleetApi = {
  mock: boolean
  getFleetLoad: () => Promise<unknown>
  patchFleetLoad: (patch: Record<string, unknown>) => Promise<unknown>
  boxStats: (opts?: { since?: string }) => Promise<unknown>
}

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi() as unknown as FleetApi
const session = useSessionStore()
const access = useAccessStore()
const { saving, status, run } = useSettingSave()

const state = ref<'loading' | 'forbidden' | 'error' | 'ready'>('loading')
const loadError = ref('')
const view = ref<FleetLoadView | null>(null)
const low = ref<number | ''>(50)
const high = ref<number | ''>(75)
const boxes = ref<string[]>([])
const resetLow = ref(false)
const resetHigh = ref(false)
const resetOrder = ref(false)
const bands = ref<FleetBoxBand[]>([])
const resetBoxes = ref(false)
const cpu = ref<number | ''>(80)
const resetCpu = ref(false)
const overflow = ref(true)
const resetOverflow = ref(false)
const cpus = ref<number | ''>(0)
const resetCpus = ref(false)
const bandBox = ref('')
const kindsOff = ref<string[]>([])
const lift = ref<string[]>([])
const candidate = ref('')
const suggestions = ref<string[]>([])
const notice = ref('')
const formError = ref('')
const night = ref<FleetNight>(fleetNightOf([]))

const kindsOn = computed(() => FLEET_AGENT_KINDS.length - kindsOff.value.length)
const kindOn = (k: string) => !kindsOff.value.includes(k)
const pausedOf = (k: string): FleetKindPause | undefined =>
  lift.value.includes(k) ? undefined : (view.value?.paused || []).find((p) => p.kind === k)
function when(iso: string) {
  return isoDateTime(iso) || iso
}

const offer = computed(() => suggestions.value.filter((id) => !boxes.value.includes(id)))

/* what an empty night field falls back to: the day band as edited */
const nightFallback = computed(() => ({ low: low.value, high: high.value, runnerCpuPct: fleetCpu.value, runnerCpus: fleetCpus.value }))
/* what an empty per-box core count falls back to: the fleet's as edited */
const fleetCpus = computed(() => (cpus.value === '' ? view.value?.runnerCpus ?? '' : cpus.value))
/* what an empty per-box cap falls back to: the fleet cap as edited */
const fleetCpu = computed(() => (cpu.value === '' ? view.value?.runnerCpuPct ?? '' : cpu.value))
const dirty = computed(() => {
  const s = view.value
  if (!s) return false
  return Object.keys(fleetLoadPatchBody(s, draft())).length > 0
})

function draft() {
  return {
    low: Number(low.value),
    high: Number(high.value),
    boxOrder: boxes.value.slice(),
    resetLow: resetLow.value,
    resetHigh: resetHigh.value,
    resetOrder: resetOrder.value,
    boxes: bands.value.map((b) => ({ ...b })),
    resetBoxes: resetBoxes.value,
    kindsOff: kindsOff.value.slice(),
    lift: lift.value.slice(),
    runnerCpuPct: cpu.value,
    resetCpu: resetCpu.value,
    ciOverflow: overflow.value,
    resetOverflow: resetOverflow.value,
    runnerCpus: cpus.value,
    resetCpus: resetCpus.value,
    night: night.value,
  }
}

function take(next: FleetLoadView) {
  view.value = next
  low.value = next.low
  high.value = next.high
  boxes.value = next.boxOrder.slice()
  resetLow.value = false
  resetHigh.value = false
  resetOrder.value = false
  bands.value = next.boxes.map((b) => ({ ...b }))
  resetBoxes.value = false
  kindsOff.value = next.kindsOff.slice()
  lift.value = []
  cpu.value = next.runnerCpuPct
  resetCpu.value = false
  overflow.value = next.ciOverflow
  resetOverflow.value = false
  cpus.value = next.runnerCpus
  resetCpus.value = false
  night.value = { ...next.night, boxes: next.night.boxes.map((b) => ({ ...b })) }
}

function toggleKind(k: string, on: boolean) {
  formError.value = ''
  const next = on ? kindsOff.value.filter((x) => x !== k) : kindsOff.value.concat(k)
  kindsOff.value = FLEET_AGENT_KINDS.filter((x) => next.includes(x))
}
function liftPause(k: string) {
  if (!lift.value.includes(k)) lift.value = lift.value.concat(k)
}

const {
  lowUsesDefault, highUsesDefault, orderUsesDefault, bandsUseDefault, cpuUsesDefault, overflowUsesDefault, cpusUseDefault,
  editLow, editHigh, editCpu, editOverflow, editCpus, resetToDefault,
} = useFleetLoadDefaults({
  view, low, high, cpu, overflow, cpus, boxes, bands,
  resetLow, resetHigh, resetOrder, resetBoxes, resetCpu, resetOverflow, resetCpus, formError,
})

const { editBand, removeBand, addBand, move, removeAt, addBox } = useFleetLoadBoxes({
  bands, boxes, resetBoxes, resetOrder, bandBox, candidate, formError, low, high, view, t,
})

async function persist(): Promise<{ ok: boolean, out?: { error: string, detail: string }, detail?: string }> {
  const s = view.value
  if (!s) return { ok: false }
  notice.value = ''
  const body = fleetLoadPatchBody(s, draft())
  if (Object.keys(body).length === 0) return { ok: true }
  try {
    take(normalizeFleetLoad(await api.patchFleetLoad(body)))
    notice.value = t('tenant_settings.saved')
    return { ok: true }
  } catch (e) {
    const detail = fleetLoadStatusDetail(e)
    const token = (e as { token?: string }).token || 'failed'
    return { ok: false, out: { error: token, detail }, detail }
  }
}

async function save() {
  if (!fleetKindsOk(kindsOff.value)) {
    formError.value = t('tenant_settings.fleet_load_kinds_all_off')
    return
  }
  const boxCpuBad = !resetBoxes.value && bands.value.some((b) => b.runnerCpuPct != null && !fleetCpuOk(b.runnerCpuPct))
  if ((!resetCpu.value && !fleetCpuOk(cpu.value)) || boxCpuBad) {
    formError.value = t('tenant_settings.fleet_load_cpu_bad')
    return
  }
  const boxCpusBad = !resetBoxes.value && bands.value.some((b) => b.runnerCpus != null && !fleetCpusOk(b.runnerCpus))
  if ((!resetCpus.value && !fleetCpusOk(cpus.value)) || boxCpusBad) {
    formError.value = t('tenant_settings.fleet_load_runner_cpus_bad')
    return
  }
  if (!resetBoxes.value && !bands.value.every(fleetAimOk)) {
    formError.value = t('tenant_settings.fleet_load_aim_bad')
    return
  }
  if (!resetBoxes.value && !bands.value.every(fleetBandOk)) {
    formError.value = t('tenant_settings.fleet_load_band_bad')
    return
  }
  if (!fleetNightOk(night.value, nightFallback.value)) {
    formError.value = t('tenant_settings.fleet_load_slot_bad')
    return
  }
  formError.value = ''
  let detail = ''
  let ran = false
  await run(async () => {
    ran = true
    const res = await persist()
    detail = res.detail || ''
    return res
  })
  if (!ran && api.mock) {
    const res = await persist()
    if (!res.ok) status.value = res.detail || t('settings.language.failed')
    return
  }
  if (detail) status.value = detail
}

let seq = 0
async function load() {
  const mine = ++seq
  state.value = 'loading'
  try {
    /* SPL-4514: a reader /v1/view/me names no operator admin is not read */
    if (!fleetLoadReadable(await access.ensure())) {
      if (mine !== seq) return
      state.value = 'forbidden'
      view.value = null
      return
    }
    const body = normalizeFleetLoad(await api.getFleetLoad())
    if (mine !== seq) return
    take(body)
    state.value = 'ready'
    loadError.value = ''
    try {
      suggestions.value = suggestFleetBoxes(await api.boxStats({ since: '7d' }))
    } catch {
      if (mine === seq) suggestions.value = []
    }
  } catch (e) {
    if (mine !== seq) return
    if (fleetLoadForbidden(e)) {
      state.value = 'forbidden'
      view.value = null
      return
    }
    const err = e as { detail?: string }
    loadError.value = err.detail || t('tenant_settings.error.generic')
    state.value = 'error'
  }
}

watch(() => session.state, (st) => {
  if (st === 'in' || api.mock) void load()
}, { immediate: true })
</script>

<style scoped>
.fl-hint { margin: 0 0 12px; }
.fl-slot-h { margin: 0 0 8px; font-weight: 600; }
.fl-now { margin-left: 8px; color: var(--color-ok); font-weight: 400; }
.fl-shared { margin: 0 0 12px; }
.fl-field { display: flex; flex-direction: column; align-items: flex-start; gap: 4px; min-width: 0; margin-bottom: 14px; }
.fl-field input[type="number"],
.fl-add input {
  width: 12em;
  max-width: 100%;
  min-width: 0;
  padding: 6px 8px;
  background: var(--color-surface);
  color: var(--color-fg);
  border: 1px solid var(--color-border-strong);
}
.fl-list { list-style: none; margin: 4px 0; padding: 0; display: flex; flex-direction: column; gap: 2px; max-width: 100%; }
.fl-row { display: flex; align-items: center; gap: 8px; min-height: 36px; min-width: 0; }
.fl-row__n { width: 2.5ch; color: var(--color-muted); flex: none; }
.fl-row__id { min-width: 0; overflow-wrap: anywhere; }
.fl-band { flex-wrap: wrap; align-items: flex-end; }
.fl-band .fl-row__id { flex: 1 1 8ch; }
.fl-band__f { display: inline-flex; flex-direction: column; gap: 2px; min-width: 0; }
.fl-band input { width: 6em; min-width: 0; padding: 4px 6px; background: var(--color-surface); color: var(--color-fg); border: 1px solid var(--color-border-strong); }
.fl-add { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; max-width: 100%; }
.fl-add input { flex: 1 1 10em; }
.fl-actions { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.fl-notice { margin: 0; color: var(--color-ok); }
.fl-error { margin: 0; color: var(--color-danger); overflow-wrap: anywhere; }
.fl-kinds { border: 0; padding: 0; margin: 0 0 14px; }
.fl-kinds legend { padding: 0; }
.fl-kind { display: flex; flex-wrap: wrap; align-items: center; gap: 4px 12px; min-height: 36px; min-width: 0; max-width: 100%; }
.fl-kind__switch { display: inline-flex; align-items: center; gap: 8px; cursor: pointer; }
.fl-kind__switch input { width: 1.125rem; height: 1.125rem; margin: 0; accent-color: var(--color-accent); }
.fl-paused { color: var(--color-warn); overflow-wrap: anywhere; min-width: 0; }
@media (max-width: 820px) {
  .fl-field input[type="number"],
  .fl-add input { width: 100%; min-height: var(--tap, 44px); }
  .fl-row { min-height: var(--tap, 44px); }
  .fl-row .icon-btn { width: var(--tap, 44px); height: var(--tap, 44px); }
  .fl-band input { width: 4.5em; min-height: var(--tap, 44px); }
  .fl-kind { min-height: var(--tap, 44px); }
  .fl-actions .btn, .fl-add .btn, .fl-field .btn { min-height: var(--tap, 44px); }
}
</style>
