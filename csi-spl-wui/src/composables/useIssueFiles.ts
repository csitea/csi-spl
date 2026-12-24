import type { Ref } from 'vue'
import { applyEdit } from '~/utils/msg-edit.mjs'
import { withoutMsg } from '~/utils/feed.mjs'
import { restOfTopic } from '~/utils/issue-files'
import type { Issue } from '~/utils/issues.mjs'
import type { SpoolMessage } from '~/types/spool'

/** 'loading' and 'failed' = the rows are not all here: no count, no list. */
export type IssueFilesState = 'loading' | 'ok' | 'failed'
type TopicPage = { messages?: SpoolMessage[], next?: string | null }

/** The rows with files: those read, those that came live meanwhile, and the edits made meanwhile. */
function rowsRead(all: SpoolMessage[], during: SpoolMessage[], edits: SpoolMessage[] | null): SpoolMessage[] {
  const read = new Set(all.map((m) => m.msg_id))
  let out = [...all, ...during.filter((m) => !read.has(m.msg_id))]
  for (const row of edits || []) out = applyEdit(out, row) as SpoolMessage[]
  return out.filter((m) => m.files?.length)
}

/**
 * SPL-9233: the open issue's comments that carry files, ALL of them. The
 * dialog reads the first 50 comments only; when the hub says there are more
 * (`next`), the caller's read goes on to the topic's end, and only the rows
 * with files are kept. Live posts, edits and deletes are applied as
 * they are to the comments (useIssueComments calls each door).
 */
export function useIssueFiles() {
  const rows = ref<SpoolMessage[]>([]) as Ref<SpoolMessage[]>
  const state = ref<IssueFilesState>('loading')
  let open = ''
  let seq = 0
  /* what came live while a read was under way: the read may not hold it */
  let during: SpoolMessage[] = []
  /* the edits that came during it; null = no read under way */
  let edits: SpoolMessage[] | null = null
  /* the comments deleted since the issue was opened; the row is for the undo,
     absent while the read that holds it is under way */
  const deleted = new Map<string, SpoolMessage | undefined>()

  /** A read of the issue's comments starts; the ticket goes to fill / fail. */
  function start(issue: Issue | null): number {
    const task = String(issue?.task_id || '')
    if (task !== open || state.value !== 'ok') {
      rows.value = []
      state.value = 'loading'
    }
    if (task !== open) deleted.clear()
    open = task
    during = []
    edits = task ? [] : null
    return ++seq
  }

  function fail(ticket: number) {
    if (ticket !== seq) return
    edits = null
    rows.value = []
    state.value = 'failed'
  }

  /** The first page is read: the rest follows (`more`, by the page's `next`), then the rows are shown. */
  async function fill(ticket: number, first: TopicPage, more: (cursor: string) => Promise<TopicPage>) {
    try {
      const rest = await restOfTopic<SpoolMessage>(more, ticket === seq ? first.next : null)
      if (ticket !== seq) return
      const all = rowsRead([...(first.messages || []), ...rest], during, edits)
      for (const m of all) if (deleted.has(m.msg_id)) deleted.set(m.msg_id, m)
      rows.value = all.filter((m) => !deleted.has(m.msg_id))
      edits = null
      state.value = 'ok'
    } catch {
      fail(ticket)
    }
  }

  function arrived(row: SpoolMessage) {
    if (!row.files?.length) return
    during.push(row)
    if (!rows.value.some((m) => m.msg_id === row.msg_id)) rows.value = [...rows.value, row]
  }
  function edited(row: SpoolMessage) {
    edits?.push(row)
    rows.value = applyEdit(rows.value, row) as SpoolMessage[]
  }
  function removed(id: string) {
    const row = rows.value.find((m) => m.msg_id === id)
    /* not listed: still being read, or this is the hub's frame of a delete made here */
    if (row || !deleted.has(id)) deleted.set(id, row)
    rows.value = withoutMsg(rows.value, id) as SpoolMessage[]
  }
  /** Undo of a delete. */
  function restored(id: string) {
    const row = deleted.get(id)
    deleted.delete(id)
    if (row) rows.value = [...rows.value, row]
  }

  return { rows, state, start, fill, fail, arrived, edited, removed, restored }
}

export type IssueFiles = ReturnType<typeof useIssueFiles>
