<!-- SPL-9233 (owner HUM-10, t1 c7702f57, msg 6a2e8d6c: "we need to add a
     collapsable section for new section for issues the attachments"): every
     file of the open issue in one place, from its description and its
     comments, newest first, each once (utils/issue-files.ts issueFileList).
     It collapses with SPL-9230's control and stored state (IssueFoldToggle,
     useIssueFolds), collapsed at first on a phone; a file attached here opens
     it (SPL-9505), so the person sees the file. While the comments are
     still being read, or when that failed, it says so: no count and no list,
     never a part of the files as if it were all. Collapsed, the cards are not
     rendered, so no picture is downloaded. The attach button stores a file
     the way the description's does; the X is there for who may remove it. -->
<template>
  <section class="issue-files" data-test="issues-files" :data-state="state">
    <div class="issue-files__h">
      <h3>{{ t('issues_view.files') }} <span v-if="state === 'ok'" class="muted" data-test="issues-files-count">{{ files.length }}</span></h3>
      <IssueFoldToggle part="files" :collapsed="collapsed" @toggle="emit('toggle')" />
      <button
        type="button"
        class="icon-btn"
        data-test="issues-files-attach"
        :disabled="uploading"
        :aria-label="t('composer.attach')"
        :title="t('composer.attach')"
        @click="openFiles"
      ><UiIcon name="paperclip" :size="16" /></button>
      <input
        ref="fileEl"
        type="file"
        multiple
        hidden
        tabindex="-1"
        data-test="issues-files-attach-input"
        @change="onFiles"
        @cancel="onPickCancel"
      >
    </div>
    <ClosableNotice v-if="pickLost" class="muted" role="status" data-testid="attach-nothing" @close="pickLost = false">{{ t('composer.attach_nothing') }}</ClosableNotice>
    <p v-if="attachFailed" class="issue-files__error" role="alert" data-test="issues-files-attach-failed">{{ t('issues_view.files_attach_failed') }}</p>
    <div id="issues-part-files">
      <template v-if="!collapsed">
        <p v-if="state === 'loading'" class="muted" data-test="issues-files-loading">{{ t('issues_view.files_loading') }}</p>
        <p v-else-if="state === 'failed'" class="issue-files__error" role="alert" data-test="issues-files-failed">
          {{ t('issues_view.files_failed') }}
          <button type="button" class="btn ghost" data-test="issues-files-retry" @click="emit('retry')">{{ t('plain_err.retry') }}</button>
        </p>
        <ul v-else-if="files.length" class="issue-files__list">
          <li v-for="f in files" :key="f.key" class="issue-files__row" data-test="issues-files-row" :data-file="f.key">
            <FileAttachment :file="f.file" :remove="removable(f) ? () => remove(f) : undefined" />
            <p class="muted issue-files__meta">
              <span v-if="f.from" data-test="issues-files-who">{{ name(f.from) || f.from }}</span>
              <time v-if="f.ts" :datetime="f.ts" data-test="issues-files-when">{{ isoDateTime(f.ts) }}</time>
              <span v-if="f.inDescription" data-test="issues-files-in-desc">{{ t('issues.field_description') }}</span>
              <a v-else-if="f.msgId" :href="localePath('/m/' + encodeURIComponent(f.msgId))" data-test="issues-files-comment" @click="onComment($event, f)">{{ t('issues_view.files_comment') }}</a>
            </p>
          </li>
        </ul>
      </template>
    </div>
  </section>
</template>

<script setup lang="ts">
import { isoDateTime } from '~/utils/date-iso.mjs'
import { useFileAttach } from '~/composables/useFileAttach'
import type { IssueFilesState } from '~/composables/useIssueFiles'
import type { IssueFile } from '~/utils/issue-files'

const props = defineProps<{
  files: IssueFile[]
  state: IssueFilesState
  collapsed: boolean
  /** an actor id (HUM-3, CLE-07) as the page shows people */
  name: (id: string) => string
  attach: (files: File[]) => Promise<unknown>
  removable: (f: IssueFile) => boolean
  remove: (f: IssueFile) => Promise<unknown>
  /** scrolls to the comment in the dialog; false = it is not on screen here */
  showComment: (msgId: string) => Promise<boolean>
}>()
/* attached: a file from this section's button is stored */
const emit = defineEmits<{ toggle: [], retry: [], attached: [] }>()
const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()

const fileEl = ref<HTMLInputElement | null>(null)
const { picked, pickLost, openFiles, onPickCancel, onFiles } = useFileAttach(fileEl)
const uploading = ref(false)
const attachFailed = ref(false)
watch(picked, async (list) => {
  if (!list.length) return
  picked.value = []
  uploading.value = true
  attachFailed.value = false
  try {
    await props.attach(list)
    emit('attached')
  } catch {
    attachFailed.value = true
  } finally {
    uploading.value = false
  }
})

/* a plain click stays in the dialog when the comment is there; a comment past
   the ones the dialog shows opens in its place (/m/<id>), as a new tab does */
async function onComment(ev: MouseEvent, f: IssueFile) {
  if (ev.ctrlKey || ev.metaKey || ev.shiftKey || ev.altKey) return
  ev.preventDefault()
  if (!(await props.showComment(f.msgId))) await navigateTo(localePath('/m/' + encodeURIComponent(f.msgId)))
}
</script>

<style scoped>
.issue-files { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.issue-files__h { display: flex; align-items: center; gap: 8px; min-width: 0; }
.issue-files__h h3 { margin: 0; font-size: 0.875rem; }
.issue-files__list { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 24rem), 1fr)); gap: 8px 12px; }
.issue-files__row { min-width: 0; }
.issue-files__meta { display: flex; flex-wrap: wrap; align-items: center; gap: 2px 10px; margin: 2px 0 0; font-size: 0.75rem; }
.issue-files__error { margin: 0; color: var(--color-danger); }
@media (max-width: 820px) {
  .issue-files__h :is(.icon-btn, .issue-fold) { min-width: var(--tap, 44px); min-height: var(--tap, 44px); }
  .issue-files__meta a { display: inline-flex; align-items: center; min-height: var(--tap, 44px); }
}
</style>
