<!-- Tenant settings -> Agents (specs/046 §4.3): the agents seated in the
     tenant with their online state (GET /v1/view/roster), and the fallback
     responder list (SPL-997): the first online one takes a human post no
     other agent hears. tenant.settings.
     W12 (spec 047, SPL-1166): "Connect an agent" - the block to paste on the
     agent's machine (open while none is seated), and per seated agent an
     "Add to #lobby" (POST /v1/channels/lobby/agents), so the agent hears the
     tenant's lobby without a detour through the channel's properties.
     Spec 073 4.6 (108 T010): join tokens and Revoke seat, only with
     agents.join, loaded on demand (JoinTokensPanel).
     SPL-1018 (spec 044 FR-OS-017): who may message each agent (AgentSenders,
     loaded on demand).
     Spec 147 7.2 (SPL-2676): the workspace's agent caps per vendor, READ-ONLY
     (GET /v1/tenant/agent-caps): only the spool-hub admin sets them, in the
     operator console. Hidden when the hub does not answer the route. -->
<template>
  <SettingsSection id="tenant-agents" :title="t('tenant_settings.agents_title')" data-test="tenant-settings-agents">
    <p v-if="denied" class="muted" role="alert" data-test="tenant-section-forbidden">{{ t('tenant_settings.forbidden') }}</p>
    <p v-else-if="loading" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="loadError" class="ts-error" role="alert">{{ loadError }}</p>
    <template v-else>
      <p v-if="!seats.length" class="muted" data-test="tenant-agents-empty">{{ t('tenant_settings.agents_empty') }}</p>
      <ul v-else class="ts-list" data-test="tenant-agents-list">
        <li v-for="s in seats" :key="s.id + '@' + s.box" class="ts-row" data-test="tenant-agent-row" :data-agent="s.id">
          <span class="ts-dot" :class="{ 'ts-dot--on': s.online }" :title="s.online ? t('tenant_settings.online') : t('tenant_settings.offline')" />
          <code class="ts-row__main">{{ s.id }}</code>
          <span class="muted ts-row__sub">{{ s.box }}</span>
          <span class="ts-row__state" data-test="tenant-agent-state">{{ s.online ? t('tenant_settings.online') : t('tenant_settings.offline') }}</span>
          <span v-if="lobby[s.id + '@' + s.box] === 'ok'" class="ts-row__state ts-ok" data-test="tenant-agent-lobby-ok">{{ t('connect_agent.in_lobby') }}</span>
          <button
            v-else
            type="button"
            class="btn ghost ts-row__btn"
            :disabled="lobby[s.id + '@' + s.box] === 'busy'"
            data-test="tenant-agent-lobby-add"
            @click="addToLobby(s)"
          >{{ t('connect_agent.add_lobby') }}</button>
        </li>
      </ul>
      <p v-if="lobbyError" class="ts-error" role="alert" data-test="tenant-agent-lobby-error">{{ lobbyError }}</p>
      <ConnectAgentGuide class="ts-connect" :tenant="tenantId" :hub-url="hubUrl" :open="!seats.length" :may-join="mayJoin" />
      <JoinTokensPanel v-if="mayJoin" :seats="seats" :hub-url="hubUrl" @revoked="dropBox" />
    </template>
  </SettingsSection>

  <!-- SPL-1018: who may DM or @mention each agent, on demand -->
  <AgentSenders v-if="!loading && !loadError && seats.length" :seats="seats" />

  <SettingsSection v-if="capsView" id="tenant-agent-caps" :title="t('tenant_settings.caps_title')" data-test="tenant-settings-agent-caps">
    <p class="muted ts-hint">{{ t('tenant_settings.caps_note') }}</p>
    <table class="ts-caps" data-test="tenant-agent-caps-table">
      <thead>
        <tr>
          <th scope="col">{{ t('tenant_settings.caps_col_vendor') }}</th>
          <th scope="col">{{ t('tenant_settings.caps_col_cap') }}</th>
          <th scope="col">{{ t('tenant_settings.caps_col_live') }}</th>
          <th scope="col">{{ t('tenant_settings.caps_col_status') }}</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="r in capRows" :key="r.vendor" data-test="tenant-agent-cap-row" :data-vendor="r.vendor" :data-status="r.status">
          <td>{{ t('tenant_settings.split_' + r.vendor) }}</td>
          <td data-test="tenant-agent-cap">{{ r.cap === null ? t('tenant_settings.caps_unlimited') : r.cap }}</td>
          <td data-test="tenant-agent-cap-live">{{ r.live }}</td>
          <td><span class="ts-badge" :class="'ts-badge--' + r.status" data-test="tenant-agent-cap-status">{{ t('tenant_settings.caps_' + r.status) }}</span></td>
        </tr>
      </tbody>
    </table>
  </SettingsSection>

  <SettingsSection id="tenant-responders" :title="t('tenant_settings.responders_title')" data-test="tenant-settings-responders">
    <p class="muted ts-hint">{{ t('tenant_settings.responders_hint') }}</p>
    <ol v-if="responders.length" class="ts-list" data-test="tenant-responders-list">
      <li v-for="(id, i) in responders" :key="id" class="ts-row" data-test="tenant-responder-row" :data-agent="id">
        <span class="ts-row__n">{{ i + 1 }}.</span>
        <code class="ts-row__main">{{ id }}</code>
        <button
          type="button"
          class="icon-btn"
          :disabled="i === 0 || busy"
          :title="t('tenant_settings.move_up')"
          :aria-label="t('tenant_settings.move_up') + ' ' + id"
          data-test="tenant-responder-up"
          @click="responders = moveItem(responders, i, -1)"
        >
          <UiIcon name="chevron-up" :size="16" />
        </button>
        <button
          type="button"
          class="icon-btn"
          :disabled="i === responders.length - 1 || busy"
          :title="t('tenant_settings.move_down')"
          :aria-label="t('tenant_settings.move_down') + ' ' + id"
          data-test="tenant-responder-down"
          @click="responders = moveItem(responders, i, 1)"
        >
          <UiIcon name="chevron-down" :size="16" />
        </button>
        <button
          type="button"
          class="icon-btn"
          :disabled="busy"
          :title="t('tenant_settings.remove')"
          :aria-label="t('tenant_settings.remove') + ' ' + id"
          data-test="tenant-responder-remove"
          @click="responders = responders.filter((x) => x !== id)"
        >
          <UiIcon name="x" :size="16" />
        </button>
      </li>
    </ol>
    <p v-else class="muted" data-test="tenant-responders-empty">{{ t('tenant_settings.responders_empty') }}</p>
    <form class="ts-add" @submit.prevent="addResponder">
      <input
        v-model="candidate"
        type="text"
        list="tenant-responder-candidates"
        autocomplete="off"
        :placeholder="t('tenant_settings.responder_placeholder')"
        :aria-label="t('tenant_settings.responder_placeholder')"
        data-test="tenant-responder-input"
      >
      <datalist id="tenant-responder-candidates">
        <option v-for="id in candidates" :key="id" :value="id" />
      </datalist>
      <button type="submit" class="btn ghost" :disabled="busy || !candidate.trim()" data-test="tenant-responder-add">{{ t('tenant_settings.add') }}</button>
    </form>
    <div class="ts-actions">
      <button type="button" class="btn" :disabled="busy || !dirty" data-test="tenant-responders-save" @click="save">{{ t('tenant_settings.save') }}</button>
      <p v-if="notice" class="ts-notice" role="status" data-test="tenant-responders-notice">{{ notice }}</p>
      <p v-if="error" class="ts-error" role="alert" data-test="tenant-responders-error">{{ error }}</p>
    </div>
  </SettingsSection>
</template>

<script setup lang="ts">
import SettingsSection from '~/components/SettingsSection.vue'
import ConnectAgentGuide from '~/components/ConnectAgentGuide.vue'
import { boxHubUrl } from '~/utils/connect-agent'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { moveItem, normalizeTenantSettings, tenantSettingsErrorKey, validResponderId } from '~/utils/tenant-settings.mjs'
import { normalizeId } from '~/utils/agent-id.mjs'
import { useAccessStore } from '~/stores/access'
import { useTenantSectionGate } from '~/composables/useTenantSectionGate'
import { canJoinAgents } from '~/utils/join-tokens.mjs'
import { agentCapRows, normalizeAgentCaps } from '~/utils/agent-caps.mjs'

const JoinTokensPanel = defineAsyncComponent(() => import('~/components/JoinTokensPanel.vue'))
const AgentSenders = defineAsyncComponent(() => import('~/components/AgentSenders.vue'))

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const access = useAccessStore()
/* hidden until /v1/view/me answered, so a biz_owner never sees it flash */
const accessReady = ref(false)
const mayJoin = computed(() => accessReady.value && canJoinAgents(access.me))

type Seat = { id: string, box: string, online: boolean }
const seats = ref<Seat[]>([])
const tenantId = ref('')
const config = useRuntimeConfig()
const hubUrl = computed(() => boxHubUrl(String(config.public.apiBase || ''), import.meta.client ? window.location.origin : '', tenantId.value))
/* per seat (id@box): '' | 'busy' | 'ok' */
const lobby = ref<Record<string, string>>({})
const lobbyError = ref('')

async function addToLobby(s: Seat) {
  const k = s.id + '@' + s.box
  lobbyError.value = ''
  lobby.value = { ...lobby.value, [k]: 'busy' }
  try {
    await api.addChannelAgent('lobby', s.id, s.box)
    lobby.value = { ...lobby.value, [k]: 'ok' }
  } catch (e) {
    lobby.value = { ...lobby.value, [k]: '' }
    const token = (e as { token?: string })?.token || ''
    lobbyError.value = token === 'not_a_member' ? t('connect_agent.not_announced', { agent: s.id }) : t(tenantSettingsErrorKey(e))
  }
}
/* Revoke seat answered: the box's agents leave the list */
function dropBox(box: string) {
  seats.value = seats.value.filter((s) => s.box !== box)
}
/* spec 147: null until the hub answered GET /v1/tenant/agent-caps */
type CapsApi = { agentCaps: (op: 'tenant') => Promise<unknown> }
const capsView = ref<ReturnType<typeof normalizeAgentCaps> | null>(null)
const capRows = computed(() => agentCapRows(capsView.value))
async function loadCaps() {
  try {
    capsView.value = normalizeAgentCaps(await (api as unknown as CapsApi).agentCaps('tenant'))
  } catch {
    capsView.value = null
  }
}
const responders = ref<string[]>([])
const saved = ref<string[]>([])
const max = ref(20)
const candidate = ref('')
const loading = ref(true)
const loadError = ref('')
const busy = ref(false)
const error = ref('')
const notice = ref('')

const dirty = computed(() => responders.value.join(',') !== saved.value.join(','))
const candidates = computed(() => [...new Set(seats.value.map((s) => s.id))].filter((id) => !responders.value.includes(id)))

async function load() {
  loading.value = true
  try {
    const [roster, settings] = await Promise.all([api.listRoster(), api.getTenantSettings()])
    const r = roster as { roster?: Record<string, string[]>, online?: string[] }
    const online = new Set(r.online || [])
    const out: Seat[] = []
    for (const [box, ids] of Object.entries(r.roster || {})) {
      if (box === 'box-wui') continue
      for (const id of ids) out.push({ id, box, online: online.has(`${id}@${box}`) })
    }
    out.sort((a, b) => Number(b.online) - Number(a.online) || a.id.localeCompare(b.id) || a.box.localeCompare(b.box))
    seats.value = out
    const s = normalizeTenantSettings(settings)
    tenantId.value = s.tenantId
    responders.value = s.responders.slice()
    saved.value = s.responders.slice()
    max.value = s.maxResponders
    loadError.value = ''
  } catch (e) {
    loadError.value = t(tenantSettingsErrorKey(e))
  } finally {
    loading.value = false
  }
}

function addResponder() {
  const id = normalizeId(candidate.value) || candidate.value.trim().toUpperCase()
  error.value = ''
  if (!validResponderId(id)) {
    error.value = t('tenant_settings.error.bad_responder')
    return
  }
  if (responders.value.length >= max.value) {
    error.value = t('tenant_settings.responders_full', { n: max.value })
    return
  }
  if (!responders.value.includes(id)) responders.value = [...responders.value, id]
  candidate.value = ''
}

async function save() {
  if (busy.value) return
  busy.value = true
  error.value = ''
  notice.value = ''
  try {
    const s = normalizeTenantSettings(await api.patchTenantSettings({ responders: responders.value }))
    responders.value = s.responders.slice()
    saved.value = s.responders.slice()
    notice.value = t('tenant_settings.saved')
  } catch (e) {
    error.value = t(tenantSettingsErrorKey(e))
  } finally {
    busy.value = false
  }
}

/* SPL-4452: nothing is read before me() says tenant.settings */
const { denied } = useTenantSectionGate('agents', () => {
  accessReady.value = true
  void load()
  void loadCaps()
})
</script>

<style scoped>
.ts-list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 2px; }
.ts-row { display: flex; align-items: center; gap: 10px; min-height: 36px; padding: 2px 4px; min-width: 0; }
.ts-row__main { min-width: 0; overflow-wrap: anywhere; }
.ts-row__sub { flex: 1 1 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 0.8125rem; }
.ts-row__state { font-size: 0.8125rem; color: var(--color-muted); }
.ts-row__n { width: 2ch; color: var(--color-muted); }
.ts-row__btn { flex: none; padding: 2px 10px; font-size: 0.8125rem; }
.ts-ok { color: var(--color-ok); }
.ts-connect { margin-top: 14px; padding-top: 12px; border-top: 1px solid var(--color-border); }
.ts-caps { width: 100%; border-collapse: collapse; font-size: 0.875rem; }
.ts-caps th, .ts-caps td { text-align: start; padding: 4px 8px; border-bottom: 1px solid var(--color-border); }
.ts-caps th { color: var(--color-muted); font-weight: 500; }
.ts-badge { font-size: 0.75rem; padding: 1px 8px; border-radius: var(--radius-pill); border: 1px solid var(--color-border); color: var(--color-muted); }
.ts-badge--available { color: var(--color-ok); border-color: var(--color-ok); }
.ts-badge--at_limit { color: var(--color-warn); border-color: var(--color-warn); }
.ts-dot { flex: none; width: 8px; height: 8px; border-radius: 50%; background: var(--color-muted); }
.ts-dot--on { background: var(--color-ok); }
.ts-hint { margin: 0 0 10px; }
.ts-add { display: flex; gap: 8px; margin-top: 10px; flex-wrap: wrap; }
.ts-add input {
  flex: 1 1 160px;
  min-width: 0;
  padding: 6px 8px;
  background: var(--color-surface);
  color: var(--color-fg);
  border: 1px solid var(--color-border-strong);
}
.ts-actions { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; margin-top: 12px; }
.ts-notice { margin: 0; color: var(--color-ok); }
.ts-error { margin: 0; color: var(--color-danger); overflow-wrap: anywhere; }
@media (max-width: 820px) {
  .ts-row { min-height: var(--tap, 44px); }
  .ts-row .icon-btn { width: var(--tap, 44px); height: var(--tap, 44px); }
  .ts-add input { min-height: var(--tap, 44px); }
  .ts-actions .btn, .ts-add .btn { min-height: var(--tap, 44px); }
}
</style>
