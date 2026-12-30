<!-- Spec 182 section 13 (SPL-9876; HUM-10, t1 4d943c08 msgs 81d8d4c5,
     274c9042, 233ea2ed): Export loops and Import loops, two icon buttons to
     the right of the loops dialog's Add loop. It knows a list of loops and a
     file name, never a topic or a channel: Export saves the list as YAML,
     Import reads a picked file and hands its entries (or why the file is
     refused) to the dialog, which shows the preview. -->
<template>
  <button
    type="button"
    class="icon-btn"
    data-testid="loops-export"
    :disabled="!loops.length || disabled"
    :aria-label="t('feed.loops_file.export')"
    :title="t('feed.loops_file.export')"
    @click="exportLoops"
  >
    <UiIcon name="download" :size="20" />
  </button>
  <button
    type="button"
    class="icon-btn"
    data-testid="loops-import"
    :disabled="!writable"
    :aria-label="t('feed.loops_file.import')"
    :title="lockTitle || t('feed.loops_file.import')"
    @click="picker?.click()"
  >
    <UiIcon name="upload" :size="20" />
  </button>
  <input ref="picker" type="file" hidden accept=".yaml,.yml" data-testid="loops-import-file" @change="pick">
</template>

<script setup lang="ts">
import { LOOPS_FILE_BYTES, LOOPS_FILE_MB, loopsFromYaml, loopsToYaml } from '~/utils/loops-yaml.mjs'
import type { LoopText } from '~/utils/loops-yaml.mjs'
import { saveBlob } from '~/utils/save-blob'

const props = defineProps<{ loops: readonly unknown[], fileName: string, writable: boolean, disabled?: boolean, lockTitle?: string }>()
const emit = defineEmits<{ read: [entries: unknown[]], refused: [why: LoopText] }>()
const { t } = useI18n({ useScope: 'global' })
const picker = ref<HTMLInputElement | null>(null)

async function exportLoops() {
  const name = props.fileName
  try {
    saveBlob(new Blob([await loopsToYaml(props.loops)], { type: 'application/yaml;charset=utf-8' }), name)
  } catch {
    /* the parser's chunk did not load */
    emit('refused', ['feed.topic_loops.err_failed', {}])
  }
}

async function pick() {
  const file = picker.value?.files?.[0]
  if (!file) return
  try {
    if (file.size > LOOPS_FILE_BYTES) return emit('refused', ['feed.loops_file.err_size', { mb: LOOPS_FILE_MB }])
    const { error, entries } = await loopsFromYaml(await file.text())
    if (error) emit('refused', error)
    else emit('read', entries)
  } catch {
    emit('refused', ['feed.topic_loops.err_failed', {}])
  } finally {
    /* the same file may be picked again */
    if (picker.value) picker.value.value = ''
  }
}
</script>
