<!-- Spec 074 T008 (owner HUM-10, t1 aa35699c: "we need to create a new
     section on the right most pane"): the operator console. The third kind
     of the ONE right-pane section (utils/topic-pane.mjs), opened from the
     rail button only an admin of the operator workspace sees. It lists the
     instance's workspaces (search, status filter), creates one, suspends /
     resumes and archives (soft: suspend + archive, with a confirm).
     The hub's 403 operator.workspaces is the gate on every call; a 403 here
     hides the section. Loaded lazily: the shell's initial chunk stays put.
     Spec 147 7.1 (SPL-2676): per workspace, its agent caps by vendor (empty =
     unlimited, 0 = blocked), GET / PUT /v1/operator/workspaces/{id}/agent-caps. -->
<template>
  <aside
    v-if="ready"
    class="topic operator-pane"
    data-pane="topic"
    data-test="topic-section"
    data-section="operator"
    :aria-label="t('operator.title')"
  >
    <header>
      <MobileBack />
      <UiCloseButton side="start" class="icon-btn topic-close" data-test="operator-close" @click="pane.close()" />
      <strong class="topic-heading__title" data-test="operator-heading" :title="t('operator.title')">{{ t('operator.title') }}</strong>
      <UiCloseButton side="end" class="icon-btn topic-close" data-test="operator-close" @click="pane.close()" />
    </header>
    <div class="feed-body op-body" data-test="operator-section">
      <div class="op-tools">
        <input
          v-model="q"
          type="search"
          class="op-search"
          autocomplete="off"
          spellcheck="false"
          :placeholder="t('operator.search')"
          :aria-label="t('operator.search')"
          data-test="operator-search"
        >
        <select v-model="status" :aria-label="t('operator.status_label')" data-test="operator-status">
          <option value="">{{ t('operator.status_all') }}</option>
          <option v-for="s in OPERATOR_STATUSES" :key="s" :value="s">{{ t('operator.status_' + s) }}</option>
        </select>
        <button type="button" class="btn ghost" :aria-expanded="creating ? 'true' : 'false'" data-test="operator-create-open" @click="creating = !creating">
          {{ t('operator.new') }}
        </button>
      </div>

      <form v-if="creating" class="op-create" data-test="operator-create" @submit.prevent="create">
        <label class="op-field">
          <span>{{ t('operator.field_id') }}</span>
          <input v-model="draft.id" type="text" maxlength="32" autocomplete="off" spellcheck="false" required data-test="operator-create-id">
          <small class="muted">{{ t('operator.field_id_hint') }}</small>
        </label>
        <label class="op-field">
          <span>{{ t('operator.field_name') }}</span>
          <input v-model="draft.displayName" type="text" maxlength="80" autocomplete="off" data-test="operator-create-name">
        </label>
        <label class="op-field">
          <span>{{ t('operator.field_email') }}</span>
          <input v-model="draft.adminEmail" type="email" maxlength="320" autocomplete="off" data-test="operator-create-email">
        </label>
        <label class="op-field">
          <span>{{ t('operator.field_billing') }}</span>
          <select v-model="draft.billingStatus" data-test="operator-create-billing">
            <option v-for="b in OPERATOR_BILLING" :key="b" :value="b">{{ b }}</option>
          </select>
        </label>
        <div class="op-actions">
          <button type="submit" class="btn" :disabled="busy !== ''" data-test="operator-create-submit">{{ t('operator.create') }}</button>
          <button type="button" class="btn ghost" :disabled="busy !== ''" @click="creating = false">{{ t('operator.cancel') }}</button>
        </div>
      </form>

      <div v-if="rootKey" class="op-key" data-test="operator-root-key">
        <label class="op-field">
          <span>{{ t('operator.root_key') }}</span>
          <textarea :value="rootKey" readonly rows="2" spellcheck="false" />
        </label>
        <button type="button" class="btn ghost" @click="rootKey = ''">{{ t('operator.root_key_done') }}</button>
      </div>

      <p v-if="notice" class="op-notice" role="status" data-test="operator-notice">{{ notice }}</p>
      <p v-if="error" class="op-error" role="alert" data-test="operator-error">{{ error }}</p>
      <p v-if="loading && !pane.rows.length" class="muted">{{ t('common.loading') }}</p>

      <ul v-if="shown.length" class="op-list" data-test="operator-list">
        <li
          v-for="w in shown"
          :key="w.id"
          class="op-row"
          data-test="operator-row"
          :data-ws="w.id"
          :data-status="statusOf(w)"
        >
          <div class="op-row__head">
            <strong class="op-row__name">{{ w.displayName || w.id }}</strong>
            <span v-if="w.operator" class="op-badge op-badge--operator">{{ t('operator.operator_badge') }}</span>
            <span class="op-badge" :class="'op-badge--' + statusOf(w)" data-test="operator-row-status">{{ t('operator.status_' + statusOf(w)) }}</span>
          </div>
          <div class="op-row__meta muted">
            <code>{{ w.id }}</code>
            <span>{{ t('operator.billing', { status: w.billingStatus || '-' }) }}</span>
          </div>
          <div
            class="op-ready"
            role="group"
            :aria-label="t('operator.readiness')"
            data-test="operator-readiness"
            :data-ws="w.id"
          >
            <p v-if="readyKind(w.id) === 'loading'" class="op-ready__line muted">{{ t('operator.readiness_loading') }}</p>
            <p v-else-if="readyKind(w.id) === 'failed'" class="op-ready__line">{{ t('operator.readiness_failed') }}</p>
            <p v-else class="op-ready__line">
              <span
                v-for="s in readySteps(w.id)"
                :key="s.step"
                class="op-ready__step"
                :data-step="s.step"
                :data-state="s.state"
                :data-stuck="s.stuck"
              ><span>{{ t('operator.ready_step_' + s.step) }}</span><span>:</span><span>{{ s.label }}</span><template v-if="s.why"><span> — </span><span data-test="operator-readiness-why">{{ s.why }}</span></template></span>
            </p>
          </div>
          <div v-if="confirming === w.id" class="op-confirm" data-test="operator-archive-confirm">
            <p>{{ t('operator.archive_confirm', { name: w.displayName || w.id }) }}</p>
            <div class="op-actions">
              <button type="button" class="btn danger" :disabled="busy !== ''" data-test="operator-archive-yes" @click="archive(w)">{{ t('operator.archive') }}</button>
              <button type="button" class="btn ghost" :disabled="busy !== ''" data-test="operator-archive-no" @click="confirming = ''">{{ t('operator.cancel') }}</button>
            </div>
          </div>
          <div v-else-if="!w.operator" class="op-actions">
            <button
              v-if="statusOf(w) === 'active'"
              type="button"
              class="btn ghost"
              :disabled="busy !== ''"
              data-test="operator-suspend"
              @click="setSuspended(w, true)"
            >{{ t('operator.suspend') }}</button>
            <button
              v-else
              type="button"
              class="btn ghost"
              :disabled="busy !== ''"
              data-test="operator-resume"
              @click="setSuspended(w, false)"
            >{{ t('operator.resume') }}</button>
            <button
              v-if="statusOf(w) !== 'archived'"
              type="button"
              class="btn ghost danger"
              :disabled="busy !== ''"
              data-test="operator-archive"
              @click="confirming = w.id"
            >{{ t('operator.archive') }}</button>
          </div>
          <div class="op-actions">
            <button
              type="button"
              class="btn ghost"
              :disabled="busy !== ''"
              :aria-expanded="capsFor === w.id ? 'true' : 'false'"
              data-test="operator-caps-open"
              @click="toggleCaps(w)"
            >{{ t('operator.caps_open') }}</button>
          </div>
          <form v-if="capsFor === w.id" class="op-caps" data-test="operator-caps" @submit.prevent="saveCaps(w)">
            <p class="muted">{{ t('operator.caps_hint') }}</p>
            <label v-for="v in AGENT_CAP_VENDORS" :key="v" class="op-field">
              <span>{{ t(AGENT_CAP_VENDOR_LABELS[v]) }}</span>
              <input
                v-model="capsDraft[v]"
                type="number"
                min="0"
                step="1"
                inputmode="numeric"
                :placeholder="t('operator.caps_unlimited')"
                data-test="operator-caps-input"
                :data-vendor="v"
              >
            </label>
            <div class="op-actions">
              <button type="submit" class="btn" :disabled="busy !== ''" data-test="operator-caps-save">{{ t('operator.caps_save') }}</button>
              <button type="button" class="btn ghost" :disabled="busy !== ''" @click="capsFor = ''">{{ t('operator.cancel') }}</button>
            </div>
          </form>
        </li>
      </ul>
      <p v-else-if="!loading" class="muted" data-test="operator-empty">{{ t('operator.empty') }}</p>
    </div>
    <PaneCollapseToggle pane="threads" />
  </aside>
</template>

<script setup lang="ts">
import PaneCollapseToggle from '~/components/PaneCollapseToggle.vue'
import { useOperatorPane } from '~/stores/operator-pane'
import { useSpoolApi } from '~/composables/useSpoolApi'
import {
  OPERATOR_BILLING,
  OPERATOR_STATUSES,
  filterOperatorWorkspaces,
  normalizeOperatorWorkspaces,
  operatorCreateBody,
  normalizeOperatorReadiness,
  operatorForbidden,
  operatorRootKey,
  operatorWorkspaceStatus,
  readinessBagKind,
  readinessDetailText,
  readinessStuck,
  replaceOperatorWorkspace,
} from '~/utils/operator-console.mjs'
import type { OperatorWorkspace } from '~/utils/operator-console.mjs'
import { AGENT_CAP_VENDORS, AGENT_CAP_VENDOR_LABELS, agentCapsDraft, agentCapsPutBody, normalizeAgentCaps } from '~/utils/agent-caps.mjs'

type OperatorApi = {
  listOperatorWorkspaces: () => Promise<unknown>
  createOperatorWorkspace: (body: Record<string, string>) => Promise<unknown>
  patchOperatorWorkspace: (id: string, patch: Record<string, unknown>) => Promise<unknown>
  archiveOperatorWorkspace: (id: string) => Promise<unknown>
  operatorReadiness: (id: string) => Promise<unknown>
  agentCaps: (op: 'get' | 'put', id: string, body?: unknown) => Promise<unknown>
}

const { t, te } = useI18n({ useScope: 'global' })
/* SPL-7577: its words are in the second catalogue (i18n-first-screen
   ON_DEMAND_COMPONENTS); the pane renders once they are merged. The key is one no
   first-screen file quotes, or it would sit in the core catalogue and hold
   at first paint. */
const ready = computed(() => te('operator.title'))
const pane = useOperatorPane()
const api = useSpoolApi() as unknown as OperatorApi

const q = ref('')
const status = ref('')
const creating = ref(false)
const draft = reactive({ id: '', displayName: '', adminEmail: '', billingStatus: 'manual' })
const busy = ref('')
const loading = ref(false)
const confirming = ref('')
const notice = ref('')
const error = ref('')
const rootKey = ref('')
/* spec 147: the workspace whose caps form is open, and its draft ('' = unlimited) */
const capsFor = ref('')
const capsDraft = reactive<Record<string, string>>(agentCapsDraft(null))

const shown = computed(() => filterOperatorWorkspaces(pane.rows, { q: q.value, status: status.value }))
const statusOf = (w: OperatorWorkspace) => operatorWorkspaceStatus(w)
const nameOf = (w: OperatorWorkspace) => w.displayName || w.id

/* spec 158 V2: one line per workspace. A successful body is not fetched again. */
const readiness = reactive<Record<string, { pending?: boolean, error?: boolean, body?: ReturnType<typeof normalizeOperatorReadiness> }>>({})

function stateLabel(state: string) {
  const key = 'operator.ready_state_' + state
  return te(key) ? t(key) : state
}

function readyWhy(step: { detail: string, row: string }) {
  const parts: string[] = []
  const why = readinessDetailText(
    step.detail,
    (key: string, params?: Record<string, string>) => (params ? t(key, params) : t(key)),
    (key: string) => te(key),
  )
  if (why) parts.push(why)
  if (step.row) parts.push(t('operator.ready_row', { row: step.row }))
  return parts.join(' ')
}

function readyKind(id: string) {
  return readinessBagKind(readiness[id])
}

function readySteps(id: string) {
  const body = readiness[id] && readiness[id].body
  if (!body) return []
  return body.steps.map((s) => {
    const stuck = readinessStuck(s)
    return {
      step: s.step,
      state: s.state,
      stuck: stuck ? '1' : '0',
      label: stateLabel(s.state),
      why: stuck ? readyWhy(s) : '',
    }
  })
}

async function loadReadiness(id: string) {
  if (!id) return
  const bag = readiness[id]
  if (bag && (bag.pending || bag.error || bag.body)) return
  readiness[id] = { pending: true }
  try {
    readiness[id] = { body: normalizeOperatorReadiness(await api.operatorReadiness(id)) }
  } catch (e) {
    if (operatorForbidden(e)) {
      delete readiness[id]
      failed(e)
      return
    }
    readiness[id] = { error: true }
  }
}

function failed(e: unknown) {
  /* a 403 here means this session is no longer the operator admin: hide the section */
  if (operatorForbidden(e)) {
    pane.visible = false
    pane.close()
    return
  }
  const err = e as { detail?: string, message?: string }
  error.value = err?.detail || err?.message || t('operator.load_failed')
}

async function reload() {
  loading.value = true
  error.value = ''
  try {
    pane.rows = normalizeOperatorWorkspaces(await api.listOperatorWorkspaces())
    for (const w of pane.rows) void loadReadiness(w.id)
  } catch (e) {
    failed(e)
  } finally {
    loading.value = false
  }
}

/* one write at a time; its answer replaces that row */
async function write(id: string, call: () => Promise<unknown>, done: string) {
  busy.value = id
  notice.value = ''
  error.value = ''
  try {
    const body = await call() as { workspace?: unknown }
    if (body?.workspace) pane.rows = replaceOperatorWorkspace(pane.rows, body.workspace)
    notice.value = done
    return body
  } catch (e) {
    failed(e)
    return null
  } finally {
    busy.value = ''
  }
}

function setSuspended(w: OperatorWorkspace, suspended: boolean) {
  const done = t(suspended ? 'operator.suspended_notice' : 'operator.resumed_notice', { name: nameOf(w) })
  void write(w.id, () => api.patchOperatorWorkspace(w.id, { suspended }), done)
}

async function archive(w: OperatorWorkspace) {
  await write(w.id, () => api.archiveOperatorWorkspace(w.id), t('operator.archived_notice', { name: nameOf(w) }))
  confirming.value = ''
}

async function create() {
  const { body, error: bad } = operatorCreateBody(draft)
  if (!body) {
    error.value = t(bad || 'operator.error_id')
    return
  }
  rootKey.value = ''
  const out = await write(body.id || '', () => api.createOperatorWorkspace(body), `${t('operator.created', { id: body.id })} ${t('operator.created_host_wait')}`)
  if (!out) return
  rootKey.value = operatorRootKey(out)
  Object.assign(draft, { id: '', displayName: '', adminEmail: '', billingStatus: 'manual' })
  creating.value = false
  if (body.id) void loadReadiness(body.id)
}

async function toggleCaps(w: OperatorWorkspace) {
  if (capsFor.value === w.id) {
    capsFor.value = ''
    return
  }
  busy.value = w.id
  notice.value = ''
  error.value = ''
  try {
    Object.assign(capsDraft, agentCapsDraft(normalizeAgentCaps(await api.agentCaps('get', w.id))))
    capsFor.value = w.id
  } catch (e) {
    failed(e)
  } finally {
    busy.value = ''
  }
}

async function saveCaps(w: OperatorWorkspace) {
  const { body, error: bad } = agentCapsPutBody(capsDraft)
  if (!body) {
    error.value = t(bad || 'operator.caps_error')
    return
  }
  const out = await write(w.id, () => api.agentCaps('put', w.id, body), t('operator.caps_saved', { name: nameOf(w) }))
  if (out) capsFor.value = ''
}

onMounted(() => { void reload() })
</script>

<style scoped>
.op-body {
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 12px 14px;
  overflow-y: auto;
  min-height: 0;
  flex: 1 1 auto;
}
.op-tools { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.op-search { flex: 1 1 160px; min-width: 0; }
.op-tools input, .op-tools select, .op-field input, .op-field select {
  min-height: 36px;
  padding: 6px 10px;
  font-size: 0.875rem;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-surface);
  color: var(--color-fg);
}
.op-create, .op-key, .op-caps {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 12px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm, 8px);
  background: var(--color-bg-2);
}
.op-field { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.op-field input, .op-field select, .op-field textarea { width: 100%; min-width: 0; box-sizing: border-box; }
.op-key textarea { font-family: var(--font-mono); overflow-wrap: anywhere; resize: vertical; }
.op-actions { display: flex; flex-wrap: wrap; gap: 8px; }
.op-list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }
.op-row {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 10px 12px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm, 8px);
  min-width: 0;
}
.op-row__head { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; min-width: 0; }
.op-row__name { overflow-wrap: anywhere; min-width: 0; }
.op-row__meta { display: flex; flex-wrap: wrap; gap: 10px; overflow-wrap: anywhere; }
.op-badge {
  font-size: 0.75rem;
  padding: 1px 8px;
  border-radius: var(--radius-pill);
  border: 1px solid var(--color-border);
  color: var(--color-muted);
}
.op-badge--active { color: var(--color-ok); border-color: var(--color-ok); }
.op-badge--suspended { color: var(--color-warn); border-color: var(--color-warn); }
.op-badge--archived { color: var(--color-muted); }
.op-badge--operator { color: var(--color-fg); border-color: var(--focus-ring); }
.op-confirm p { margin: 0 0 8px; }
.op-notice { margin: 0; color: var(--color-ok); }
.op-error { margin: 0; color: var(--color-danger); overflow-wrap: anywhere; }
.op-ready__line {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 0.35rem 0.75rem;
  margin: 0;
  font-size: 0.75rem;
  overflow-wrap: anywhere;
}
.op-ready__step { min-width: 0; overflow-wrap: anywhere; }
</style>
