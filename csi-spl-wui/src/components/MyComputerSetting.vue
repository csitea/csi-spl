<!-- Settings -> Keys -> Connect my computer (SPL-7851). Any member makes
     the ONE line that connects her own computer to this workspace: the hub
     mints her a one-use join token bound to a box id of hers
     (POST /v1/me/box-install), the line runs the site's agent-install.sh
     with it. Her connected computers are listed with Disconnect. The token
     lives in this component only, until the line is copied or the page left. -->
<template>
  <section class="myc" data-test="my-computer">
    <h4>{{ t('my_computer.title') }}</h4>
    <p class="muted myc__hint">{{ t('my_computer.hint', brand) }}</p>
    <p v-if="enabled === false" class="muted" data-test="my-computer-off">{{ t('my_computer.off') }}</p>
    <template v-else-if="enabled">
      <div class="myc__row">
        <label class="myc__field">
          <span>{{ t('my_computer.label') }}</span>
          <input v-model="label" type="text" maxlength="12" autocomplete="off" spellcheck="false" placeholder="pc" data-test="my-computer-label">
        </label>
        <button type="button" class="btn" :disabled="busy" data-test="my-computer-make" @click="make">{{ t('my_computer.make') }}</button>
      </div>
      <template v-if="line">
        <div data-test="my-computer-line"><CodeBlock :text="line" lang="bash" /></div>
        <p class="muted myc__small" data-test="my-computer-once">{{ t('my_computer.once', { at: expires }) }}</p>
        <p class="muted myc__small">{{ t('my_computer.success', brand) }}</p>
      </template>
      <ul v-if="boxes.length" class="myc__boxes" data-test="my-computer-boxes">
        <li v-for="b in boxes" :key="b">
          <code>{{ b }}</code>
          <button type="button" class="btn" :disabled="busy" :data-test="`my-computer-disconnect-${b}`" @click="disconnect(b)">{{ t('my_computer.disconnect') }}</button>
        </li>
      </ul>
    </template>
    <p v-if="error" class="login-error" role="alert" data-test="my-computer-error">{{ error }}</p>
  </section>
</template>

<script setup lang="ts">
import CodeBlock from '~/components/CodeBlock.vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { isoDateTime } from '~/utils/date-iso.mjs'
import { myBoxLine } from '~/utils/my-box-install.mjs'

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
/* product names stay as they are in every language (placeholders, never translated) */
const brand = { app: 'Claude Code', tool: 'spool' }
const enabled = ref<boolean | null>(null)
const boxes = ref<string[]>([])
const label = ref('')
const line = ref('')
const expires = ref('')
const busy = ref(false)
const error = ref('')

function fail(e: unknown) {
  const err = e as { detail?: string, message?: string }
  error.value = err?.detail || err?.message || t('my_computer.failed')
}

async function load() {
  try {
    const r = await api.listMyBox()
    enabled.value = r.enabled !== false
    boxes.value = [...new Set((r.tokens || []).filter((x) => x.state === 'used' && x.consumed_box).map((x) => String(x.consumed_box)))]
  } catch (e) {
    fail(e)
  }
}

async function make() {
  if (busy.value) return
  busy.value = true
  error.value = ''
  try {
    const r = await api.mintMyBox(label.value.trim() ? { label: label.value.trim().toLowerCase() } : {})
    line.value = myBoxLine({ origin: window.location.origin, hub: r.hub, token: r.token, box: r.box_id })
    if (!line.value) throw new Error(t('my_computer.failed'))
    expires.value = isoDateTime(r.expires_at)
  } catch (e) {
    line.value = ''
    fail(e)
  } finally {
    busy.value = false
  }
}

async function disconnect(box: string) {
  if (busy.value) return
  busy.value = true
  error.value = ''
  try {
    await api.revokeMyBox(box)
    boxes.value = boxes.value.filter((b) => b !== box)
  } catch (e) {
    fail(e)
  } finally {
    busy.value = false
  }
}

onMounted(load)
onBeforeUnmount(() => { line.value = '' })
</script>

<style scoped>
.myc { display: flex; flex-direction: column; gap: 8px; margin-top: 24px; min-width: 0; }
.myc__hint, .myc__small { margin: 0; }
.myc__small { font-size: 0.8125rem; }
.myc__row { display: flex; flex-wrap: wrap; align-items: flex-end; gap: 10px; }
.myc__field { display: flex; flex-direction: column; gap: 4px; }
.myc__field input {
  padding: 6px 8px;
  background: var(--color-surface);
  color: var(--color-fg);
  border: 1px solid var(--color-border-strong);
  font-family: var(--font-mono, monospace);
}
.myc__boxes { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 6px; }
.myc__boxes li { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
@media (max-width: 820px) {
  .myc__field input, .myc .btn { min-height: var(--tap, 44px); }
}
</style>
