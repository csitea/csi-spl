<!-- SPL-9823 (owner HUM-10, t1 82af69da, poll 2b119609): "Lock to me" and
     "Unlock" of a Qto document, from the tree's right-click menu and the
     document's file menu. Lock first says in one line what it does (nobody
     else, no admin and no agent reads it, and it leaves their search and
     tree) and asks; Unlock runs at once. The call is -doc-lock.ts's
     setDocLock (a 412 reads the rev again and tries once); a refusal is said
     in plain words: in the dialog for a lock, through `failed` for an
     unlock. `done` tells the caller the new state. -->
<template>
  <UiDialog :open="Boolean(asking)" :title="t('ws_doctree.lock.title')" size="sm" @update:open="(v) => { if (!v) asking = '' }">
    <div class="wsdoc-lock" data-test="ws-doc-lock-dialog">
      <p data-test="ws-doc-lock-note">{{ t('ws_doctree.lock.note') }}</p>
      <p v-if="error" class="wsdoc-lock__error" role="alert" data-test="ws-doc-lock-error">{{ t(error) }}</p>
      <div class="wsdoc-lock__actions">
        <button type="button" class="btn ghost" :disabled="busy" @click="asking = ''">{{ t('common.cancel') }}</button>
        <button type="button" class="btn" data-autofocus data-test="ws-doc-lock-confirm" :disabled="busy" @click="apply(asking, true)">
          <UiIcon name="lock" :size="16" /><span>{{ t('ws_doctree.lock.lock') }}</span>
        </button>
      </div>
    </div>
  </UiDialog>
</template>

<script setup lang="ts">
import { ref } from 'vue'
import UiDialog from '~/components/UiDialog.vue'
import { setDocLock, type DocLockCalls, type DocLockEntry } from './-doc-lock'

const props = defineProps<{ client: DocLockCalls }>()
const emit = defineEmits<{ done: [doc: string, locked: boolean], failed: [key: string] }>()
const { t } = useI18n({ useScope: 'global' })

/* the document the lock dialog asks about, '' = closed */
const asking = ref('')
const busy = ref(false)
const error = ref('')

async function apply(doc: string, restricted: boolean) {
  if (!doc || busy.value) return
  busy.value = true
  error.value = ''
  const r = await setDocLock(props.client, doc, restricted)
  busy.value = false
  if ('error' in r) {
    if (asking.value) error.value = r.error
    else emit('failed', r.error)
    return
  }
  asking.value = ''
  emit('done', doc, restricted)
}

/** a menu's choice: Lock asks first, Unlock runs */
function run(doc: string, entry: DocLockEntry) {
  error.value = ''
  if (entry === 'lock') asking.value = doc
  else void apply(doc, false)
}

defineExpose({ run })
</script>

<style scoped>
.wsdoc-lock { display: grid; gap: 12px; }
.wsdoc-lock p { margin: 0; }
.wsdoc-lock__error { color: var(--color-danger); }
.wsdoc-lock__actions { display: flex; justify-content: flex-end; flex-wrap: wrap; gap: 8px; }
</style>
