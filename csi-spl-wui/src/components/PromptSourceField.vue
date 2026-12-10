<!-- Spec 204 §4 (row QL-3, SPL-7651): shared prompt source input mounted by
     TopicLoopsDialog, ScheduledTasksAction, and MulticastDialog. Strictly
     enforces inline text XOR Qto document link, resolves live via
     GET /v1/workspace/doctree/{doc}/prompt using createLatest(), and keeps
     0 B on the first screen (ON_DEMAND_COMPONENTS "idle", gated on te()). -->
<template>
  <div v-if="ready" class="prompt-src" data-test="prompt-source-field" :data-mode="mode">
    <div
      class="prompt-src__tabs"
      role="radiogroup"
      :aria-label="t('prompt_doc.source_label')"
      data-test="prompt-doc-tabs"
    >
      <button
        type="button"
        role="radio"
        class="prompt-src__tab"
        :class="{ 'prompt-src__tab--on': mode === 'text' }"
        :aria-checked="mode === 'text' ? 'true' : 'false'"
        :tabindex="mode === 'text' ? 0 : -1"
        :disabled="disabled"
        data-test="prompt-doc-mode-text"
        @click="switchMode('text')"
        @keydown="onTabKey"
      >
        {{ t('prompt_doc.mode_text') }}
      </button>
      <button
        type="button"
        role="radio"
        class="prompt-src__tab"
        :class="{ 'prompt-src__tab--on': mode === 'link' }"
        :aria-checked="mode === 'link' ? 'true' : 'false'"
        :tabindex="mode === 'link' ? 0 : -1"
        :disabled="disabled || linkDisabled"
        :title="linkDisabled ? t(gateKey) : undefined"
        data-test="prompt-doc-mode-link"
        @click="switchMode('link')"
        @keydown="onTabKey"
      >
        {{ t('prompt_doc.mode_link') }}
      </button>
    </div>

    <p v-if="linkDisabled" class="prompt-src__notice" role="note" data-test="prompt-doc-gate-notice">
      {{ t(gateKey) }}
    </p>

    <div v-if="mode === 'text'" class="prompt-src__panel">
      <textarea
        class="prompt-src__textarea"
        :value="prompt"
        :rows="rows"
        :maxlength="maxLength"
        :placeholder="textareaPlaceholder || t('prompt_doc.text_placeholder')"
        :disabled="disabled"
        :data-autofocus="autofocus ? '' : undefined"
        :data-testid="textareaTestId || undefined"
        :data-test="textareaTestId || 'prompt-doc-textarea'"
        @input="onTextInput"
        @paste="onTextPaste"
      />
      <div class="prompt-src__meta">
        <span class="prompt-src__count" data-test="prompt-doc-char-count">
          {{ t('prompt_doc.char_count', { count: promptChars, max: maxLength }) }}
        </span>
        <button
          v-if="pasteHint && !linkDisabled && !disabled"
          type="button"
          class="btn ghost prompt-src__hint"
          data-test="prompt-doc-paste-hint"
          @click="acceptPasteHint"
        >
          <UiIcon name="file-text" :size="14" />
          <span>{{ t('prompt_doc.paste_hint') }}</span>
        </button>
      </div>
    </div>

    <div v-else class="prompt-src__panel">
      <input
        class="prompt-src__url"
        type="url"
        inputmode="url"
        spellcheck="false"
        :value="linkInput"
        :placeholder="t('prompt_doc.link_placeholder')"
        :aria-label="t('prompt_doc.mode_link')"
        :disabled="disabled || linkDisabled"
        :data-autofocus="autofocus ? '' : undefined"
        data-test="prompt-doc-input"
        @input="onLinkInput"
        @paste="onLinkPaste"
        @blur="onLinkBlur"
      >

      <p v-if="loading" class="prompt-src__loading" role="status" data-test="prompt-doc-loading">
        {{ t('prompt_doc.loading') }}
      </p>

      <div v-else-if="resolved" class="prompt-src__badge" data-test="prompt-doc-badge">
        <div class="prompt-src__badge-head">
          <UiIcon name="file-text" :size="16" class="prompt-src__badge-icon" />
          <a
            class="prompt-src__badge-link"
            :href="docHref"
            target="_blank"
            rel="noopener noreferrer"
            :title="badgeTooltip"
            data-test="prompt-doc-link"
          >
            {{ t('prompt_doc.linked_badge', { title: resolved.title, rev: resolved.rev, sha: resolved.content_sha }) }}
          </a>
          <span class="prompt-src__badge-chars" data-test="prompt-doc-resolved-chars">
            {{ t('prompt_doc.chars_only', { count: resolved.chars }) }}
          </span>
          <button
            type="button"
            class="btn ghost prompt-src__unlink"
            :disabled="disabled"
            data-test="prompt-doc-unlink"
            @click="unlink"
          >
            {{ t('prompt_doc.unlink') }}
          </button>
        </div>
        <details class="prompt-src__preview" data-test="prompt-doc-preview">
          <summary class="prompt-src__preview-sum">{{ t('prompt_doc.preview_toggle') }}</summary>
          <pre class="prompt-src__preview-text" data-test="prompt-doc-preview-text">{{ resolved.text }}</pre>
        </details>
      </div>

      <p v-if="errorKey" class="prompt-src__error" role="alert" data-test="prompt-doc-error">
        {{ t(errorKey, { max: maxLength }) }}
      </p>
    </div>
  </div>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { createLatest } from '~/utils/latest-only.mjs'
import {
  PROMPT_DOC_DEBOUNCE_MS,
  PROMPT_DOC_ERRORS,
  fetchPromptDoc,
  isSinglePromptDocLink,
  parsePromptDocLink,
  promptDocErrorKey,
  promptDocErrorToken,
  promptDocHref,
} from '~/utils/prompt-doc.mjs'
import type { PromptDocClient, PromptDocResult, PromptSourceValidity } from '~/utils/prompt-doc'

const props = withDefaults(defineProps<{
  prompt: string
  promptDoc: string
  maxLength?: number
  rows?: number
  disabled?: boolean
  linkDisabled?: boolean
  linkDisabledReason?: string
  textareaPlaceholder?: string
  textareaTestId?: string
  autofocus?: boolean
}>(), {
  maxLength: 8000,
  rows: 5,
  disabled: false,
  linkDisabled: false,
  linkDisabledReason: '',
  textareaPlaceholder: '',
  textareaTestId: '',
  autofocus: false,
})

const emit = defineEmits<{
  'update:prompt': [string]
  'update:promptDoc': [string]
  resolved: [PromptDocResult | null]
  validity: [PromptSourceValidity]
}>()

const { t, te } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const latest = createLatest()

/* On-demand second-catalogue gate (Spec 204 §4.2): never renders raw keys before idle merge. */
const ready = computed(() => te('prompt_doc.mode_link'))
const gateKey = computed(() => props.linkDisabledReason || 'prompt_doc.ns2_gate_notice')

const mode = ref<'text' | 'link'>(props.promptDoc && !props.linkDisabled ? 'link' : 'text')
const linkInput = ref(props.promptDoc)
const loading = ref(false)
const resolved = ref<PromptDocResult | null>(null)
const errorKey = ref('')
const errorToken = ref('')
const pasteHint = ref('')

let debounceTimer: ReturnType<typeof setTimeout> | null = null
let pastedFromEmpty = false

const promptChars = computed(() => [...props.prompt].length)
const docHref = computed(() => (resolved.value ? promptDocHref(resolved.value.doc) : ''))
const badgeTooltip = computed(() => {
  const r = resolved.value
  if (!r) return ''
  return t('prompt_doc.badge_tooltip', { doc: r.doc, rev: r.rev, itemRev: r.item_rev, sha: r.content_sha })
})

function clearDebounce() {
  if (debounceTimer !== null) {
    clearTimeout(debounceTimer)
    debounceTimer = null
  }
}

function emitValidity() {
  if (mode.value === 'text') {
    const valid = props.prompt.trim().length > 0 && promptChars.value <= props.maxLength
    emit('validity', { mode: 'text', valid, loading: false, docId: '', errorToken: '' })
    return
  }
  const valid = Boolean(resolved.value) && !loading.value && !errorKey.value && !props.linkDisabled
  emit('validity', {
    mode: 'link',
    valid,
    loading: loading.value,
    docId: resolved.value?.doc || '',
    errorToken: errorToken.value,
  })
}

function resetLinkState() {
  clearDebounce()
  latest.next()
  loading.value = false
  resolved.value = null
  errorKey.value = ''
  errorToken.value = ''
  emit('resolved', null)
}

function switchMode(next: 'text' | 'link') {
  if (props.disabled || (next === 'link' && props.linkDisabled) || mode.value === next) return
  pasteHint.value = ''
  if (next === 'text') {
    resetLinkState()
    linkInput.value = ''
    emit('update:promptDoc', '')
    mode.value = 'text'
    emitValidity()
    return
  }
  emit('update:prompt', '')
  mode.value = 'link'
  emitValidity()
  if (linkInput.value.trim()) void resolveLink(linkInput.value)
}

function onTabKey(e: KeyboardEvent) {
  if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return
  e.preventDefault()
  switchMode(mode.value === 'text' ? 'link' : 'text')
}

function onTextPaste() {
  pastedFromEmpty = props.prompt.trim() === ''
}

function onTextInput(e: Event) {
  const value = (e.target as HTMLTextAreaElement).value
  emit('update:prompt', value)
  if (pastedFromEmpty && !props.linkDisabled && isSinglePromptDocLink(value)) {
    pasteHint.value = value.trim()
  } else if (!isSinglePromptDocLink(value)) {
    pasteHint.value = ''
  }
  pastedFromEmpty = false
}

function acceptPasteHint() {
  const raw = pasteHint.value
  if (!raw || props.linkDisabled || props.disabled) return
  pasteHint.value = ''
  linkInput.value = raw
  emit('update:prompt', '')
  mode.value = 'link'
  void resolveLink(raw)
}

function unlink() {
  switchMode('text')
}

function setLinkError(token: string, key: string) {
  loading.value = false
  resolved.value = null
  errorToken.value = token
  errorKey.value = key
  emit('resolved', null)
  emitValidity()
}

async function resolveLink(raw: string) {
  clearDebounce()
  const trimmed = raw.trim()
  if (!trimmed) {
    resetLinkState()
    emit('update:promptDoc', '')
    emitValidity()
    return
  }
  const parsed = parsePromptDocLink(trimmed)
  if (!parsed.ok) {
    latest.next()
    emit('update:promptDoc', '')
    setLinkError(PROMPT_DOC_ERRORS.INVALID_LINK, promptDocErrorKey(PROMPT_DOC_ERRORS.INVALID_LINK))
    return
  }
  const tok = latest.next()
  loading.value = true
  errorKey.value = ''
  errorToken.value = ''
  emit('update:promptDoc', parsed.docId)
  emitValidity()
  try {
    const res = await fetchPromptDoc(api as unknown as PromptDocClient, parsed.docId)
    if (!latest.isLatest(tok)) return
    if (res.chars > props.maxLength) {
      setLinkError(PROMPT_DOC_ERRORS.TOO_LONG, promptDocErrorKey(PROMPT_DOC_ERRORS.TOO_LONG))
      return
    }
    loading.value = false
    resolved.value = res
    emit('resolved', res)
    emitValidity()
  } catch (err) {
    if (!latest.isLatest(tok)) return
    const errTok = promptDocErrorToken(err) || 'load_failed'
    setLinkError(errTok, promptDocErrorKey(err))
  }
}

function onLinkInput(e: Event) {
  const val = (e.target as HTMLInputElement).value
  linkInput.value = val
  clearDebounce()
  if (!val.trim()) {
    resetLinkState()
    emit('update:promptDoc', '')
    emitValidity()
    return
  }
  debounceTimer = setTimeout(() => { void resolveLink(linkInput.value) }, PROMPT_DOC_DEBOUNCE_MS)
}

function onLinkPaste() {
  clearDebounce()
  queueMicrotask(() => { void resolveLink(linkInput.value) })
}

function onLinkBlur() {
  clearDebounce()
  if (linkInput.value.trim()) void resolveLink(linkInput.value)
}

watch(() => props.promptDoc, (next) => {
  if (next && !props.linkDisabled) {
    if (next !== linkInput.value && next !== resolved.value?.doc) linkInput.value = next
    if (mode.value !== 'link') mode.value = 'link'
    if (resolved.value?.doc !== next.trim().toLowerCase() && !loading.value) void resolveLink(next)
  } else if (!next && !linkInput.value && mode.value === 'link') {
    resetLinkState()
    mode.value = 'text'
    emitValidity()
  }
}, { immediate: true })

watch(() => props.prompt, () => {
  if (mode.value === 'text') emitValidity()
}, { immediate: true })

onBeforeUnmount(clearDebounce)
</script>

<style scoped>
.prompt-src { display: flex; flex-direction: column; gap: 0.5rem; min-width: 0; max-width: 100%; }
.prompt-src__tabs { display: inline-flex; gap: 0.25rem; padding: 0.1875rem; border: 1px solid var(--color-border); border-radius: var(--radius-sm); background: var(--color-bg-2); align-self: flex-start; max-width: 100%; flex-wrap: wrap; }
.prompt-src__tab { padding: 0.375rem 0.75rem; border: 1px solid transparent; border-radius: var(--radius-xs); background: transparent; color: var(--color-muted); font-size: 0.875rem; font-weight: 500; cursor: pointer; }
.prompt-src__tab--on { background: var(--color-surface); color: var(--color-fg); border-color: var(--color-border-strong); }
.prompt-src__tab:disabled { opacity: 0.5; cursor: not-allowed; }
.prompt-src__tab:focus-visible, .prompt-src__textarea:focus-visible, .prompt-src__url:focus-visible, .prompt-src__badge-link:focus-visible, .prompt-src__unlink:focus-visible, .prompt-src__hint:focus-visible, .prompt-src__preview-sum:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.prompt-src__notice { margin: 0; font-size: 0.8125rem; color: var(--color-muted); overflow-wrap: anywhere; }
.prompt-src__panel { display: flex; flex-direction: column; gap: 0.375rem; min-width: 0; }
.prompt-src__textarea { width: 100%; min-width: 0; resize: vertical; font-size: 0.9375rem; }
.prompt-src__url { width: 100%; min-width: 0; padding: 0.5rem 0.625rem; border: 1px solid var(--color-border); border-radius: var(--radius-xs); background: var(--color-bg-2); color: var(--color-fg); font-size: 0.875rem; font-family: var(--font-mono); }
.prompt-src__meta { display: flex; align-items: center; justify-content: space-between; gap: 0.5rem; flex-wrap: wrap; }
.prompt-src__count { font-size: 0.75rem; color: var(--color-muted); }
.prompt-src__hint { display: inline-flex; align-items: center; gap: 0.375rem; font-size: 0.8125rem; padding: 0.25rem 0.5rem; }
.prompt-src__loading { margin: 0; font-size: 0.8125rem; color: var(--color-muted); }
.prompt-src__badge { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.625rem 0.75rem; border: 1px solid var(--color-border-strong); border-radius: var(--radius-sm); background: var(--color-surface); min-width: 0; }
.prompt-src__badge-head { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; min-width: 0; }
.prompt-src__badge-icon { color: var(--color-accent); flex: none; }
.prompt-src__badge-link { flex: 1 1 10rem; min-width: 0; color: var(--color-accent); font-size: 0.875rem; font-weight: 500; text-decoration: none; overflow-wrap: anywhere; }
.prompt-src__badge-link:hover { text-decoration: underline; }
.prompt-src__badge-chars { font-size: 0.75rem; color: var(--color-muted); white-space: nowrap; }
.prompt-src__unlink { font-size: 0.8125rem; padding: 0.25rem 0.5rem; }
.prompt-src__preview { border-top: 1px solid var(--color-border); padding-top: 0.375rem; min-width: 0; }
.prompt-src__preview-sum { font-size: 0.8125rem; color: var(--color-muted); cursor: pointer; }
.prompt-src__preview-text { margin: 0.5rem 0 0; padding: 0.5rem; border-radius: var(--radius-xs); background: var(--color-bg-2); color: var(--color-fg); font-family: var(--font-mono); font-size: 0.8125rem; white-space: pre-wrap; overflow-wrap: anywhere; max-height: 14rem; overflow-y: auto; }
.prompt-src__error { margin: 0; font-size: 0.8125rem; color: var(--color-error); overflow-wrap: anywhere; }

@media (max-width: 600px) {
  .prompt-src__tabs { width: 100%; }
  .prompt-src__tab { flex: 1 1 auto; min-height: var(--tap, 44px); }
  .prompt-src__url, .prompt-src__unlink, .prompt-src__hint { min-height: var(--tap, 44px); }
  .prompt-src__preview-sum { min-height: var(--tap, 44px); display: flex; align-items: center; }
}
</style>
