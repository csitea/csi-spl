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
import { useIssueCommentOrder } from '~/composables/useIssueCommentOrder'
import { useIssueFiles, type IssueFiles } from '~/composables/useIssueFiles'
import { onDeleteRestore, pendingDeleteId } from '~/composables/useDeleteUndo'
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
/* SPL-9244: the hub's most rows a read (viewLimitMax), its NEWEST: a plain read
   is the oldest rows, so a long discussion never showed its newest comments */
const COMMENTS_MAX = 200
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

/**
 * SPL-9244: one opened issue. It owns its comments, its files, its read, its
 * live subscription and the places an Undo puts a comment back to. Made when
 * the issue opens, thrown away when it is not the open one any more, so nothing
 * is reset by hand and nothing of it reaches the next issue.
 */
function openIssueWindow(o: IssueCommentsOpts, issue: Issue) {
  const comments = ref<Note[]>([])
  /* SPL-9233: every comment with a file, also past the page read below */
  const files = useIssueFiles()
  const rows = issueRows(issue, comments, files)
  return { taskId: issue.task_id, comments, files, ...rows, ...issueLoad(o, issue, files, rows) }
}
type IssueWindow = ReturnType<typeof openIssueWindow>

/* The window of the issue on screen, or null. It follows what the page shows,
   not the steps that lead there: open, switch, close, New issue, Cancel and
   leaving the page all go through this one watch. */
function useOpenIssue(o: IssueCommentsOpts) {
  const open = shallowRef<IssueWindow | null>(null)
  watch(() => (o.creating.value ? '' : o.detail.value?.task_id || ''), (taskId, _was, onClose) => {
    const issue = o.detail.value
    open.value = taskId && issue ? openIssueWindow(o, issue) : null
    if (open.value) onClose(open.value.close)
  }, { immediate: true, flush: 'sync' })
  return open
}

export function useIssueComments(o: IssueCommentsOpts) {
  const open = useOpenIssue(o)
  const comments = computed<Note[]>(() => open.value?.comments.value || [])
  /* SPL-985 (spec 042 §3): whoever a stored description, comment or new issue
     newly mentions gets a DM asking them to act; issues are tenant-wide (K4) */
  const { poke } = useMentionPoke()
  const issueFiles = {
    rows: computed(() => open.value?.files.rows.value || []),
    state: computed(() => open.value?.files.state.value || 'loading'),
  }
  const rows = useCommentRows(o, open)
  /* SPL-9244: the order the reader chose; the newest end into view once per
     opened issue (its window's read says when) and after an own comment */
  const { landNewest, ...order } = useIssueCommentOrder(comments, open)
  const post = useCommentPost(o, { open, poke, landNewest })
  const box = useCommentBox(o, post)
  useDockComment(o, post)
  return { comments, poke, issueFiles, ...rows, ...post, ...box, ...order }
}

/* the page's own copy of the comments; the card already told the stores */
function issueRows(issue: Issue, comments: Ref<Note[]>, files: IssueFiles) {
  /* what changed since the read under way began: its answer may be older, so
     it is played again onto it; null = no read under way */
  let during: ((held: Note[]) => Note[])[] | null = null
  /* the comments deleted since the issue opened, and where they were (-1 = not
     listed). CLE-77840: Undo (useDeleteUndo) puts one back there; the hub holds
     it until the Undo's time is over, so a read's answer may still name it */
  const gone = new Map<string, number>()
  function change(fn: (held: Note[]) => Note[]) {
    comments.value = fn(comments.value)
    during?.push(fn)
  }
  const readStarts = () => { during = [] }
  /** `answer` null: the read failed, what is on screen stays */
  function readEnds(answer: Note[] | null) {
    if (answer) {
      const held = (during || []).reduce((rows, fn) => fn(rows), answer)
      held.forEach((c, at) => { if (gone.has(c.msg_id)) gone.set(c.msg_id, at) })
      comments.value = held.filter((c) => !gone.has(c.msg_id))
    }
    during = null
  }
  function onCommentEdited(row: SpoolMessage) {
    files.edited(row)
    change((held) => applyEdit(held, row) as Note[])
  }
  function onCommentDeleted(row: { msg_id?: string }) {
    const id = String(row?.msg_id || '')
    files.removed(id)
    const at = comments.value.findIndex((c) => c.msg_id === id)
    /* not listed: the hub's own frame of a delete made here keeps its place */
    if (at >= 0 || !gone.has(id)) gone.set(id, at)
    comments.value = withoutMsg(comments.value, id) as Note[]
  }
  function onRestored(row: SpoolMessage) {
    const id = String(row.msg_id || '')
    files.restored(id)
    const at = gone.get(id) ?? -1
    gone.delete(id)
    if (at < 0) return
    change((held) => (held.some((c) => c.msg_id === id) ? held : [...held.slice(0, at), row as Note, ...held.slice(at)]))
  }
  function onCommentReacted(update: ReactionUpdate) {
    change((held) => patchReactions(held, update) as Note[])
  }
  function onMessage(m: Record<string, unknown>) {
    /* SPL-9232: a reply written in the issue's #issues topic names the topic as its parent */
    if (String(m.task_id || '') !== issue.task_id && String(m.parent_task_id || '') !== issue.task_id) return
    const note = asNotes([m])[0]
    if (!note) return
    files.arrived(note)
    change((held) => (held.some((c) => c.msg_id === note.msg_id) ? held : [...held, note]))
  }
  return { onCommentEdited, onCommentDeleted, onCommentReacted, onRestored, onMessage, readStarts, readEnds }
}

/* a card's change, a live frame and an Undo go to the open issue's window */
function useCommentRows(o: IssueCommentsOpts, open: Ref<IssueWindow | null>) {
  const onCommentEdited = (row: SpoolMessage) => open.value?.onCommentEdited(row)
  const onCommentDeleted = (row: { msg_id?: string }) => open.value?.onCommentDeleted(row)
  const onCommentReacted = (update: ReactionUpdate) => open.value?.onCommentReacted(update)
  const offs: (() => void)[] = [onDeleteRestore((row) => open.value?.onRestored(row))]
  onMounted(() => {
    offs.push(o.live.onMessage((m) => open.value?.onMessage(m)))
    offs.push(o.live.onEdited((m) => onCommentEdited(m as unknown as SpoolMessage)))
    offs.push(o.live.onDeleted((m) => onCommentDeleted(m as { msg_id?: string })))
    offs.push(o.live.onReaction((m) => onCommentReacted(m as unknown as ReactionUpdate)))
  })
  onUnmounted(() => { for (const off of offs) off() })
  return { onCommentEdited, onCommentDeleted, onCommentReacted }
}

type CommentPostDeps = { open: Ref<IssueWindow | null>, poke: ReturnType<typeof useMentionPoke>['poke'], landNewest: (own?: boolean) => Promise<void> }

/* the open issue's comments and its files from the hub, and its live subscription */
function issueLoad(o: IssueCommentsOpts, issue: Issue, files: IssueFiles, rows: ReturnType<typeof issueRows>) {
  /* SPL-9441 W1: the reads of the issue window are numbered, as IssueHistory's
     are; only the newest writes the list, none once the window is closed */
  let loadSeq = 0
  /* SPL-9244: this window's comments have been shown once (the newest end
     brought into view); a new window, a new issue opened, starts without */
  let landed = false
  /** true for the read that first fills this window: its newest end goes into view */
  async function read(): Promise<boolean> {
    const seq = ++loadSeq
    rows.readStarts()
    /* a topic already followed is not asked for twice (live-ws) */
    o.live.ensure()?.subscribe(issue.task_id)
    const ticket = files.start(issue)
    /* deleted here with its Undo still offered, maybe before the issue was
       closed and opened again: the hub still holds it */
    if (pendingDeleteId.value) rows.onCommentDeleted({ msg_id: pendingDeleteId.value })
    const stale = () => seq !== loadSeq
    /* SPL-9233 x SPL-9441: the Attachments read is its own read of the issue's
       topic, so its first page and its cursor are of one kind (getTopic), and a
       mirrored message of another topic is never an attachment of the issue */
    void readIssueFiles(ticket, stale)
    try {
      /* spec 212 5.2 (SPL-9441): the issue's own comments and the messages
         elsewhere that name its key, each once (the client dedupes), oldest first */
      const data = await withSessionRetry(o.api, () => o.api.getIssueComments(issue.key, { limit: COMMENTS_MAX, order: 'desc' }))
      if (stale()) return false
      /* newest first from the hub, held oldest first as before */
      rows.readEnds(asNotes(data && data.messages).reverse())
      const first = !landed
      landed = true
      return first
    } catch {
      if (!stale()) rows.readEnds(null)
      return false
    }
  }
  /* every file of the issue's own topic, page by page; the same read guard */
  async function readIssueFiles(ticket: number, stale: () => boolean) {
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
    loadSeq++
    o.live.ensure()?.unsubscribe(issue.task_id)
  }
  return { read, close }
}

function useCommentPost(o: IssueCommentsOpts, d: CommentPostDeps) {
  /* `issue` read again, if it is still the open one (a post that ends late) */
  async function loadComments(issue: Issue | null) {
    if (issue && d.open.value?.taskId === issue.task_id && await d.open.value.read()) void d.landNewest()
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
    /* without this the only sign of a post from the phone's dock was an empty dock */
    if (d.open.value?.taskId === issue.task_id) void d.landNewest(true)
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
    /* another issue may have been opened during the upload: its comments stay */
    if (o.detail.value?.key === issue.key) void loadComments(issue)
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
  /* SPL-10412: a text left unsent (leaveComment) stays with its issue and is
     never in the box of the next one, where a blur would post it */
  const drafts = new Map<string, { text: string, picked: File[] }>()
  watch(() => o.detail.value?.task_id || '', (now, was) => {
    if (was) drafts.set(was, { text: commentText.value, picked: commentPicked.value })
    commentText.value = drafts.get(now)?.text || ''
    commentPicked.value = drafts.get(now)?.picked || []
  }, { flush: 'sync' })
  async function sendComment() {
    const issue = o.detail.value
    const text = commentMp.encode(commentText.value).trim()
    const picked = commentPicked.value.slice()
    if (!issue || !issue.task_id || (!text && !picked.length)) return
    o.busy.value = true
    o.saveError.value = ''
    try {
      await p.postComment(issue, text, await p.uploadFiles(picked))
      drafts.delete(issue.task_id)
      if (o.detail.value?.task_id !== issue.task_id) return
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
  let leaving = false
  function onCommentBlur() {
    if (leaving || o.busy.value) return
    /* the attach dialog's focus loss is not a click elsewhere */
    if (commentFiles.picking()) return
    if (!commentMp.encode(commentText.value).trim() && !commentPicked.value.length) return
    void sendComment()
  }
  /** out of the box with its text left in it, not posted (Esc after the "/" jump) */
  function leaveComment() {
    leaving = true
    o.commentEl.value?.blur()
    leaving = false
  }
  return { commentText, commentMp, commentFiles, commentPicked, commentPickLost, sendComment, onCommentBlur, leaveComment }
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
    /* the discussion is below the fold on a phone: postComment brings the new
       comment into view, at the newest end of either order (SPL-9244) */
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
