import { shallowRef, type ComputedRef, type Ref } from 'vue'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { applyEdit } from '~/utils/msg-edit.mjs'
import { applyReactions as patchReactions } from '~/utils/emoji.mjs'
import { withoutMsg } from '~/utils/feed.mjs'
import { descFileLink, uploadRefs, type IssueFileRef } from '~/utils/issue-files'
import { uploadWithFreshToken } from '~/utils/upload-retry.mjs'
import { ISSUE_CHANNEL } from '~/utils/parent-section.mjs'
import type { Issue } from '~/utils/issues.mjs'
import type { ReactionUpdate, SpoolMessage } from '~/types/spool'
import { useMentionPicker } from '~/composables/useMentionPicker'
import { useMentionPoke } from '~/composables/useMentionPoke'
import { useFileAttach } from '~/composables/useFileAttach'
import { useIssueFiles } from '~/composables/useIssueFiles'
import { onDeleteRestore } from '~/composables/useDeleteUndo'
import { useOmniboxStore } from '~/stores/omnibox'
import type { IssuesApi, IssuesLive } from '~/composables/issuesPageTypes'

/**
 * The open issue's discussion: its comments (live), the comment box, the
 * phone dock's GO and a description's attached files. Moved out of
 * pages/issues.vue (r13-06).
 */
/* an issue comment is the whole message row (MessageCard reads kind, to,
   reactions, edited_at ...), with the fields the page reads made safe; a
   mirrored one (spec 212 5.2, SPL-9441) is a message of another topic that
   names the issue's key, read-only here */
export type Note = SpoolMessage & { mirrored?: boolean, source_task_id?: string, source_topic_title?: string, source_channel?: string }
export type IssueCommentsOpts = {
  api: IssuesApi
  live: IssuesLive
  t: (key: string, named?: Record<string, unknown>) => string
  detail: Ref<Issue | null>
  creating: Ref<boolean>
  phone: ComputedRef<boolean>
  busy: Ref<boolean>
  saveError: Ref<string>
  failKey: (e: unknown) => string
  commentEl: Ref<HTMLTextAreaElement | null>
  commentFileEl: Ref<HTMLInputElement | null>
}

function asNotes(rows: unknown): Note[] {
  if (!Array.isArray(rows)) return []
  const out: Note[] = []
  for (const raw of rows) {
    if (!raw || typeof raw !== 'object') continue
    const m = raw as Record<string, unknown>
    const id = String(m.msg_id || '')
    /* SPL-9232: the #issues topic's derived "<KEY> <title>" line is the
       issue's own header here, never a comment */
    if (!id || m.opening) continue
    out.push({
      ...(m as unknown as SpoolMessage),
      msg_id: id,
      from: String(m.from || ''),
      from_box: String(m.from_box || ''),
      body: String(m.body || ''),
      ts: String(m.ts || m.received_at || ''),
    })
  }
  return out
}

type Change = (rows: Note[]) => Note[]

/* the comments and files of one opened issue, and all that changes them */
function issueWindowRows(issue: Issue) {
  const rows = ref<Note[]>([])
  /* SPL-9233: every comment with a file, also past the page read below */
  const files = useIssueFiles()
  /* the comments deleted since it opened, and where they were (-1 = not listed).
     CLE-77840: one deleted with the Delete key comes back there on Undo; until
     the Undo's time is over the hub still holds it, so a read leaves it out */
  const gone = new Map<string, number>()
  /* what came live during a read is newer than its answer: it is played again
     onto it; null = no read under way */
  let during: Change[] | null = null

  function change(fn: Change) {
    rows.value = fn(rows.value)
    during?.push(fn)
  }
  const readStarts = () => { during = [] }
  /** `answer` null: the read failed, what is on screen stays */
  function readEnds(answer: Note[] | null) {
    if (answer) rows.value = (during || []).reduce((held, fn) => fn(held), answer.filter((c) => !gone.has(c.msg_id)))
    during = null
  }
  function arrived(m: Record<string, unknown>) {
    /* SPL-9232: a reply written in the issue's #issues topic names the topic as its parent */
    if (String(m.task_id || '') !== issue.task_id && String(m.parent_task_id || '') !== issue.task_id) return
    const note = asNotes([m])[0]
    if (!note) return
    files.arrived(note)
    change((held) => (held.some((c) => c.msg_id === note.msg_id) ? held : [...held, note]))
  }
  function edited(row: SpoolMessage) {
    files.edited(row)
    change((held) => applyEdit(held, row) as Note[])
  }
  function reacted(update: ReactionUpdate) {
    change((held) => patchReactions(held, update) as Note[])
  }
  function removed(id: string) {
    files.removed(id)
    const at = rows.value.findIndex((c) => c.msg_id === id)
    /* not listed: the hub's own frame of a delete made here keeps its place */
    if (at >= 0 || !gone.has(id)) gone.set(id, at)
    change((held) => withoutMsg(held, id) as Note[])
  }
  function restored(row: SpoolMessage) {
    const id = String(row.msg_id || '')
    files.restored(id)
    const at = gone.get(id) ?? -1
    gone.delete(id)
    if (at < 0) return
    change((held) => (held.some((c) => c.msg_id === id) ? held : [...held.slice(0, at), row as Note, ...held.slice(at)]))
  }
  return { rows, files, arrived, edited, reacted, removed, restored, readStarts, readEnds }
}

/**
 * SPL-9244: one opened issue. It owns its comments, its files, its read, its
 * live subscription and the places an Undo puts a comment back to. It is made
 * when the issue opens and thrown away when it is not the open one any more
 * (useOpenIssue), so nothing is reset by hand: a late answer reaches an object
 * nobody shows, and a live frame or an Undo reaches the open one, which knows
 * only its own comments.
 */
function openIssueWindow(o: IssueCommentsOpts, issue: Issue) {
  const { readStarts, readEnds, ...list } = issueWindowRows(issue)
  const { files } = list
  let lastRead = 0

  /** The comments and the files from the hub; the last read wins. */
  async function read() {
    const seq = ++lastRead
    const stale = () => seq !== lastRead
    readStarts()
    /* a topic already followed is not asked for twice (live-ws) */
    o.live.ensure()?.subscribe(issue.task_id)
    /* SPL-9233 x SPL-9441: the Attachments read is its own read of the issue's
       topic, so its first page and its cursor are of one kind (getTopic), and a
       mirrored message of another topic is never an attachment of the issue */
    void readFiles(files.start(issue), stale)
    try {
      /* spec 212 5.2 (SPL-9441): the issue's own comments and the messages
         elsewhere that name its key, each once (the client dedupes), oldest first */
      const data = await withSessionRetry(o.api, () => o.api.getIssueComments(issue.key, { limit: 50 }))
      if (!stale()) readEnds(asNotes(data && data.messages))
    } catch {
      if (!stale()) readEnds(null)
    }
  }
  /* every file of the issue's own topic, page by page; the same read guard */
  async function readFiles(ticket: number, stale: () => boolean) {
    const more = (after: string) => withSessionRetry(o.api, () => o.api.getTopic(issue.task_id, { limit: 200, after }))
    try {
      const first = await withSessionRetry(o.api, () => o.api.getTopic(issue.task_id, { limit: 200 }))
      if (stale()) return
      await files.fill(ticket, first, more)
    } catch {
      if (!stale()) files.fail(ticket)
    }
  }
  function close() {
    lastRead++ /* a read under way is nobody's now */
    o.live.ensure()?.unsubscribe(issue.task_id)
  }
  return { taskId: issue.task_id, ...list, read, close }
}

/* The window of the issue on screen, or null. It follows what the page shows,
   not the steps that lead there: open, switch, close, New issue, Cancel and
   leaving the page all go through this one watch. */
function useOpenIssue(o: IssueCommentsOpts) {
  const open = shallowRef<ReturnType<typeof openIssueWindow> | null>(null)
  watch(() => (o.creating.value ? '' : o.detail.value?.task_id || ''), (taskId, _was, onClose) => {
    const issue = o.detail.value
    const win = taskId && issue ? openIssueWindow(o, issue) : null
    open.value = win
    if (win) onClose(win.close)
  }, { immediate: true, flush: 'sync' })
  return open
}
type OpenIssue = ReturnType<typeof useOpenIssue>

export function useIssueComments(o: IssueCommentsOpts) {
  const open = useOpenIssue(o)
  const comments = computed<Note[]>(() => open.value?.rows.value || [])
  const issueFiles = {
    rows: computed(() => open.value?.files.rows.value || []),
    state: computed(() => open.value?.files.state.value || 'loading'),
  }
  /* SPL-985 (spec 042 §3): whoever a stored description, comment or new issue
     newly mentions gets a DM asking them to act; issues are tenant-wide (K4) */
  const { poke } = useMentionPoke()
  const rows = useCommentRows(o, open)
  const post = useCommentPost(o, { open, poke })
  const box = useCommentBox(o, post)
  useDockComment(o, post)
  return { comments, poke, issueFiles, ...rows, ...post, ...box }
}

/* what a card, the hub's live frames and an Undo change, to the open issue's
   own copy of the comments; the card already told the stores */
function useCommentRows(o: IssueCommentsOpts, open: OpenIssue) {
  const onCommentEdited = (row: SpoolMessage) => open.value?.edited(row)
  const onCommentDeleted = (row: { msg_id?: string }) => open.value?.removed(String(row?.msg_id || ''))
  const onCommentReacted = (update: ReactionUpdate) => open.value?.reacted(update)
  const offs: (() => void)[] = [onDeleteRestore((row) => open.value?.restored(row))]
  onMounted(() => {
    offs.push(o.live.onMessage((m) => open.value?.arrived(m)))
    offs.push(o.live.onEdited((m) => onCommentEdited(m as unknown as SpoolMessage)))
    offs.push(o.live.onDeleted((m) => onCommentDeleted(m as { msg_id?: string })))
    offs.push(o.live.onReaction((m) => onCommentReacted(m as unknown as ReactionUpdate)))
  })
  onUnmounted(() => { for (const off of offs) off() })
  return { onCommentEdited, onCommentDeleted, onCommentReacted }
}

type CommentPostDeps = { open: OpenIssue, poke: ReturnType<typeof useMentionPoke>['poke'] }

function useCommentPost(o: IssueCommentsOpts, d: CommentPostDeps) {
  /* the comments read again, if `issue` is still the open one (a post that ends late) */
  async function loadComments(issue: Issue | null) {
    if (issue && d.open.value?.taskId === issue.task_id) await d.open.value.read()
  }
  /* the post itself - a comment, or an AI action picked on the issue's menu */
  async function sendToDiscussion(issue: Issue, text: string, files: IssueFileRef[] = []) {
    const sock = o.live.ensure()
    if (sock) {
      await sock.send({ task_id: issue.task_id, kind: 'note', body: text, files, channel: issue.channel || ISSUE_CHANNEL, is_parent: 0 })
    } else {
      await o.api.sendMessage({ text, task_id: issue.task_id, channel: issue.channel || ISSUE_CHANNEL, is_parent: 0, files })
    }
    if (text) void d.poke({ text, where: { issue: true, issueKey: issue.key } })
  }
  /* one comment into the issue's discussion (is_parent 0 on its task) - the
     discussion box and, on a phone, the bottom dock's GO */
  async function postComment(issue: Issue, text: string, files: IssueFileRef[] = []) {
    await sendToDiscussion(issue, text, files)
    await loadComments(issue)
  }
  /* each picked file up to the hub (POST /v1/files), as the composer's send does */
  const uploadFiles = (files: File[]) => uploadRefs(files, (f) => uploadWithFreshToken(o.api, o.live, f))
  /* HUM-10 (t1 43ebdf0b): a description's file. The hub serves a file only to a
     reader of a message that carries it (rdb 0028), so the file rides on a note
     in the issue's discussion and the description names it with a link to it
     (utils/issue-files.ts). */
  async function attachToDescription(files: File[]): Promise<string[]> {
    const issue = o.detail.value
    if (!issue || !issue.task_id) throw new Error('issue has no discussion')
    const refs = await uploadFiles(files)
    await sendToDiscussion(issue, '', refs)
    void loadComments(issue)
    return refs.map((r) => descFileLink(r, o.api.fileUrl(r.file_id)))
  }
  return { loadComments, sendToDiscussion, postComment, uploadFiles, attachToDescription }
}

type CommentPost = ReturnType<typeof useCommentPost>

function useCommentBox(o: IssueCommentsOpts, p: CommentPost) {
  const commentText = ref('')
  const commentMp = useMentionPicker({ text: commentText, el: o.commentEl })
  const commentFiles = useFileAttach(o.commentFileEl)
  const { picked: commentPicked, pickLost: commentPickLost } = commentFiles
  async function sendComment() {
    const issue = o.detail.value
    const text = commentMp.encode(commentText.value).trim()
    const picked = commentPicked.value.slice()
    if (!issue || !issue.task_id || (!text && !picked.length)) return
    o.busy.value = true
    o.saveError.value = ''
    try {
      await p.postComment(issue, text, await p.uploadFiles(picked))
      commentText.value = ''
      /* a file the picker delivered while this one was posted stays in the box */
      commentPicked.value = commentPicked.value.filter((f) => !picked.includes(f))
    } catch (e) {
      o.saveError.value = o.failKey(e)
    } finally {
      o.busy.value = false
    }
  }
  /* SPL-9505: only a focused box sends (Enter, or the blur below). A finger on
     the paperclip leaves the box unfocused, so its file sat there unsent: a
     pick focuses the box, once a post under way has ended. */
  let added = false
  watch([commentPicked, o.busy] as const, async ([list, busy], [was]) => {
    if (list.length > was.length) added = true
    if (!added || busy) return
    added = false
    await nextTick()
    o.commentEl.value?.focus({ preventScroll: true })
  })
  /* owner, prd t1 topic 110d842c: a comment saves when the box loses focus (a
     click elsewhere), like the issue description autosaves - not only on Enter.
     MentionList swallows its own mousedown, so picking a name keeps the focus
     and never blur-posts a half-typed @token. */
  function onCommentBlur() {
    if (o.busy.value) return
    /* the attach dialog's focus loss is not a click elsewhere */
    if (commentFiles.picking()) return
    if (!commentMp.encode(commentText.value).trim() && !commentPicked.value.length) return
    void sendComment()
  }
  return { commentText, commentMp, commentFiles, commentPicked, commentPickLost, sendComment, onCommentBlur }
}

/* (owner, prd t1 topic 110d842c: "In issues on mobile, clicking on
   the omnibox, typing and clicking the GO button does not create a
   comment"). /issues registered no omnibox send target, so the phone dock's
   GO had nowhere to send and did nothing. With an issue open on a phone
   (level 3) the dock now comments on it; the list stays search-only.
   Desktop keeps its Omnibox as search - the discussion box is on screen. */
function useDockComment(o: IssueCommentsOpts, p: CommentPost) {
  const omniboxStore = useOmniboxStore()
  const commentOwner = Symbol('issue-comment')
  async function sendDockComment(text: string, files: File[]) {
    const issue = o.detail.value
    if (!issue || !issue.task_id) return
    /* SPL-9505 (owner, t1 3217abc3: "Attaching files on mobile does not work
       ... for issues only"): the dock's paperclip is the one in reach on a
       phone, and a file from it was refused here. It goes up with the comment,
       as the comment box's does; a refused upload throws to the dock's notice. */
    const body = text.trim()
    if (!body && !files.length) return
    o.busy.value = true
    try {
      await p.postComment(issue, body, await p.uploadFiles(files))
    } finally {
      o.busy.value = false
    }
    /* another issue may have been opened during the upload */
    if (o.detail.value?.key !== issue.key) return
    /* the discussion is below the fold on a phone: without this the only sign
       of the post was an empty dock - the owner's "does not create a comment"
       again. Comments are oldest first, so the new one is the last card. */
    await nextTick()
    const cards = document.querySelectorAll('[data-test=issues-comment]')
    cards[cards.length - 1]?.scrollIntoView({ block: 'center' })
  }
  const dockComment = computed(() => Boolean(o.phone.value && o.detail.value && o.detail.value.task_id && !o.creating.value))
  watch(dockComment, (on) => {
    if (!on) { omniboxStore.unregister(commentOwner); return }
    omniboxStore.register({
      owner: commentOwner,
      placeholder: () => o.t('composer.target_comment', { target: o.detail.value?.key || '' }),
      dock: () => ({ reply: true, target: o.detail.value?.key || '', comment: true }),
      send: sendDockComment,
      busy: () => o.busy.value,
    })
  }, { immediate: import.meta.client })
  onBeforeUnmount(() => omniboxStore.unregister(commentOwner))
}
