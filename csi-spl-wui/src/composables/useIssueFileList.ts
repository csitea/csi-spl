import type { Ref } from 'vue'
import { issueFileList, type IssueFile } from '~/utils/issue-files'
import { useMessageEdit } from '~/composables/useMessageEdit'
import type { IssueFiles } from '~/composables/useIssueFiles'
import type { SpoolMessage } from '~/types/spool'

export type IssueFileListOpts = {
  /** the open issue's stored description */
  text: () => string
  /** its comments that carry files */
  files: Pick<IssueFiles, 'rows' | 'state'>
  descEl: Ref<{ removeFile: (fileId: string) => Promise<void> } | null>
  talkTab: Ref<string>
  onEdited: (row: SpoolMessage) => void
}

/** SPL-9233: what the issue dialog's Attachments section lists and does. */
export function useIssueFileList(o: IssueFileListOpts) {
  const { canEdit, removeAttachment } = useMessageEdit()
  const list = computed(() => issueFileList(o.text(), o.files.rows.value))

  /* the rule of the X on a comment's file: the author of a comment that
     carries it; a file no comment carries is only a link in the description */
  function removable(f: IssueFile): boolean {
    if (!f.carriers.length) return f.inDescription
    return o.files.rows.value.some((m) => f.carriers.includes(m.msg_id) && canEdit(m))
  }
  function onDetached(rows: SpoolMessage[]) {
    for (const row of rows) o.onEdited(row)
  }
  /* the description's own X also takes the link out of its text */
  async function remove(f: IssueFile) {
    if (f.inDescription && o.descEl.value) await o.descEl.value.removeFile(f.key)
    else onDetached(await removeAttachment(f.key))
  }

  /** Scroll to a comment of the open dialog and mark it; false = it is not there. */
  async function showComment(msgId: string): Promise<boolean> {
    o.talkTab.value = 'discussion'
    await nextTick()
    const el = [...document.querySelectorAll<HTMLElement>('[data-test=issues-comment]')].find((c) => c.dataset.msgId === msgId)
    if (!el) return false
    el.scrollIntoView({ block: 'center' })
    el.classList.add('search-focus')
    setTimeout(() => el.classList.remove('search-focus'), 2400)
    return true
  }

  /* the section's props that come from here */
  const section = computed(() => ({ files: list.value, state: o.files.state.value, removable, remove, showComment }))
  return { section, onDetached }
}
