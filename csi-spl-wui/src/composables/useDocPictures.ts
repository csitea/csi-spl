/*
 * The doc view's pictures (r14-01, out of WorkspaceDocView; owner HUM-10, t1
 * 46d9c236): each image's src resolved once, an image checked as the hub
 * checks it and uploaded, then put into a paragraph (the file picker, a paste,
 * a drop) or set as the section's image. Spec 190 row W1 (owner HUM-10, t1
 * bc3df46d): the paragraph's picker, paste and drop also take a video, an audio
 * file or any other file, checked as the hub's media route checks it (C3) and
 * uploaded there (C2); a picture keeps the images route, which the view shows.
 */
import { nextTick, reactive, ref, type ComputedRef, type Ref } from 'vue'
import { DOC_IMAGE_MAX, DOC_IMAGE_TYPES, DocTreeError, docMediaCheck, docMediaExecutable, type DocItem, type DocMediaKind, type DocSession } from '~/components/workspace-docs/-doctree-api'
import { imagePaths, picToken, setPicCaption } from '~/components/workspace-docs/-doc-pics'

type Editor = { paraEditing: Set<string>, grow: (el: HTMLTextAreaElement) => void, textOf: (id: string) => HTMLTextAreaElement | null }

type PicView = {
  props: { session: DocSession }
  busy: Ref<boolean>
  /* the preamble, then the items */
  docs: ComputedRef<DocItem[]>
  attr: (it: DocItem, k: string) => string
  commit: (it: DocItem, field: 'body', value: string) => Promise<void>
  commitAttrs: (it: DocItem, set: Record<string, string>) => Promise<void>
  fileEl: Ref<HTMLInputElement | null>
  /* the paragraph in focus (its Insert picture control shows) */
  paraFocus: Ref<string>
  editor: Editor
}

/** the transfer's first file (a picture, a video, an audio file or any other), else none */
function fileOf(list: DataTransferItemList | undefined): File | null {
  for (const x of list ?? []) {
    if (x.kind === 'file') return x.getAsFile()
  }
  return null
}

function dragPic(e: DragEvent) {
  if (e.dataTransfer?.types.includes('Files')) e.preventDefault()
}

type InsertPic = (it: DocItem, file: File, value: string, start: number, end: number) => Promise<void>

/** a pasted or dropped file goes in at the textarea's cursor */
function fromTransfer(insert: InsertPic, it: DocItem, e: Event, list: DataTransferItemList | undefined) {
  const file = fileOf(list)
  if (!file) return
  e.preventDefault()
  const el = e.target as HTMLTextAreaElement
  void insert(it, file, el.value, el.selectionStart, el.selectionEnd)
}

/** the token put in place of the selection, on its own line; `at` = where the token starts */
function withToken(value: string, start: number, end: number, token: string) {
  const pre = value.slice(0, start)
  const post = value.slice(end)
  const before = pre && !pre.endsWith('\n') ? pre + '\n' : pre
  return { next: before + token + (post && !post.startsWith('\n') ? '\n' : '') + post, at: before.length }
}

/** The file's first bytes are an executable's (whatever type it says) or cannot be read: refused with the deny-list
    message. A script's `#!` in a picture, a video or an audio file is refused as the hub refuses it, a file whose
    bytes are not the type it says (415 bad_image / bad_media); in a kind 'file' it is sent (spec 190 C3: the hub
    stores it). Nothing is sent when refused (the W1 N1 review's N1..N3, and its review's W1 and N1, SPL-6152). */
async function refusedHead(s: DocSession, file: File, kind: DocMediaKind): Promise<boolean> {
  let key = 'ws_doctree.err_media_denied'
  try {
    const head = new Uint8Array(await file.slice(0, 4).arrayBuffer())
    if (docMediaExecutable(head)) key = 'ws_doctree.err_media_denied'
    else if (docMediaExecutable(head, kind)) key = kind === 'image' ? 'ws_doctree.err_image' : 'ws_doctree.err_media_type'
    else key = ''
  } catch { /* an unreadable file is refused with the deny-list message */ }
  if (key) s.error.value = key
  return key !== ''
}

/** one image checked here as the hub checks it (its first bytes too), then uploaded: its hub path ('' = refused) */
async function upload(s: DocSession, busy: Ref<boolean>, file: File): Promise<string> {
  if (!DOC_IMAGE_TYPES.includes(file.type) || file.size > DOC_IMAGE_MAX) {
    s.error.value = 'ws_doctree.err_image'
    return ''
  }
  if (await refusedHead(s, file, 'image')) return ''
  busy.value = true
  try {
    const up = await s.run(() => s.client.uploadImage(s.doc, file))
    if (!up) {
      if (s.error.value === 'ws_doctree.err_failed') s.error.value = 'ws_doctree.err_image'
      return ''
    }
    return up.img_http_path
  } finally {
    busy.value = false
  }
}

/* the media route's refusals (spec 190 C2) -> the key that says them */
const MEDIA_REFUSED: Record<string, string> = { denied_type: 'ws_doctree.err_media_denied', bad_media: 'ws_doctree.err_media_type', too_large: 'ws_doctree.err_media_size' }

/** A paragraph's file: a picture as before (the images route); a video, an audio file or any other file checked
    here as the hub checks it (type, cap, deny list, an executable's first bytes, whatever type it says), then
    sent to the media route. A picture's first bytes are checked on its own path (upload).
    Its hub path ('' = refused: nothing reached the hub, or the hub said no). */
async function uploadFile(s: DocSession, busy: Ref<boolean>, file: File): Promise<string> {
  const c = docMediaCheck(file)
  if ('error' in c) {
    s.error.value = c.error
    return ''
  }
  if (c.kind === 'image') return upload(s, busy, file)
  if (await refusedHead(s, file, c.kind)) return ''
  let refused = ''
  busy.value = true
  try {
    const up = await s.run(() => s.client.uploadMedia(s.doc, file, c.kind, c.type).catch((e) => {
      if (e instanceof DocTreeError) refused = MEDIA_REFUSED[e.code] || ''
      throw e
    }))
    if (refused) s.error.value = refused
    return up?.http_path || ''
  } finally {
    busy.value = false
  }
}

/** resolve each image's src once (the hub path is read with the session's credentials) */
function resolveInto(imgUrl: Record<string, string>, s: DocSession, docs: DocItem[], attr: PicView['attr']) {
  for (const it of docs) {
    for (const p of [attr(it, 'img_http_path'), ...imagePaths(it.body, s.doc)]) {
      if (p && !(p in imgUrl)) {
        imgUrl[p] = ''
        void s.client.imageSrc(p).then((u) => { imgUrl[p] = u })
      }
    }
  }
}

/** a file's token: its stem as the caption, else the default caption */
function picTokenOf(file: File, path: string, fallback: string) {
  const stem = file.name.replace(/\.[^.]+$/, '').trim()
  return picToken(stem && stem !== 'image' ? stem : fallback, path)
}

/** after the insert renders: the paragraph shows its new text, its caption selected to type over */
async function selectCaption(editor: Editor, it: DocItem, at: number, token: string) {
  await nextTick()
  const el = editor.textOf(it.id)
  if (!el) return
  el.value = it.body
  editor.grow(el)
  el.focus()
  el.setSelectionRange(at + 2, at + token.indexOf(']('))
}

/** the picker opens offering `accept` ('' = any file): the section's image takes a picture only */
function openPicker(fileEl: Ref<HTMLInputElement | null>, accept: string) {
  const el = fileEl.value
  if (!el) return
  el.accept = accept
  el.click()
}

export function useDocPictures(v: PicView) {
  const { t } = useI18n({ useScope: 'global' })
  /* an image's hub path -> the URL the <img> shows (an object URL of the bytes) */
  const imgUrl = reactive<Record<string, string>>({})
  /* the section the file picker adds an image to */
  const imageFor = ref<DocItem | null>(null)
  /* the picture the file picker inserts: the paragraph and its text and cursor when the picker opened */
  const picFor = ref<{ it: DocItem, value: string, start: number, end: number } | null>(null)
  /* the last paragraph save, awaited before a picture is inserted on top of it */
  let saving: Promise<unknown> = Promise.resolve()
  const resolveImages = () => resolveInto(imgUrl, v.props.session, v.docs.value, v.attr)

  /** the file picker's image: a picture into a paragraph, else the section's image */
  async function onImageFile(e: Event) {
    const input = e.target as HTMLInputElement
    const file = input.files?.[0]
    const it = imageFor.value
    const pic = picFor.value
    input.value = ''
    pickCancel()
    if (!file) return
    if (pic) return insertPic(pic.it, file, pic.value, pic.start, pic.end)
    if (!it) return
    const path = await upload(v.props.session, v.busy, file)
    if (path) await v.commitAttrs(it, { img_http_path: path, img_name: v.attr(it, 'img_name') || file.name.replace(/\.[^.]+$/, '') })
  }
  /** the picker closed: nothing waits for its file */
  const pickCancel = () => { imageFor.value = null; picFor.value = null }
  /** the menu's Add image: the picker sets the section's image */
  function pickImage(it: DocItem) {
    imageFor.value = it
    openPicker(v.fileEl, DOC_IMAGE_TYPES.join(','))
  }
  /** the Insert picture control: the picker opens for any file, the paragraph's text and cursor kept for the insert */
  function pickPic(it: DocItem) {
    const el = v.editor.textOf(it.id)
    if (!el) return
    picFor.value = { it, value: el.value, start: el.selectionStart, end: el.selectionEnd }
    openPicker(v.fileEl, '')
  }
  const pastePic = (it: DocItem, e: ClipboardEvent) => fromTransfer(insertPic, it, e, e.clipboardData?.items)
  const dropPic = (it: DocItem, e: DragEvent) => fromTransfer(insertPic, it, e, e.dataTransfer?.items)

  /** upload a file and put its token at the cursor, on its own line; the caption is then selected to type over */
  async function insertPic(it: DocItem, file: File, value: string, start: number, end: number) {
    const path = await uploadFile(v.props.session, v.busy, file)
    if (!path) return
    await saving
    const token = picTokenOf(file, path, t('ws_doctree.picture_caption'))
    const { next, at } = withToken(value, start, end, token)
    v.editor.paraEditing.add(it.id)
    await v.commit(it, 'body', next)
    resolveImages()
    await selectCaption(v.editor, it, at, token)
  }

  /** a figure's caption edited in place: the k-th picture's token rewritten */
  const commitCaption = (it: DocItem, k: number, caption: string) => v.commit(it, 'body', setPicCaption(it.body, v.props.session.doc, k, caption))
  /** a paragraph left: its text saved, then it reads again (rendered, never the old text first) unless
      the picker is about to insert into it, it was opened again meanwhile, or only the window lost
      the focus (another tab or window): the text stays open and the browser gives the focus back to it
      on return (SPL-7835: closed, that focus fell to the page) */
  function leavePara(it: DocItem, el: HTMLTextAreaElement) {
    const done = v.commit(it, 'body', el.value)
    saving = done
    if (picFor.value?.it.id === it.id) return
    if (!document.hasFocus()) return
    v.paraFocus.value = ''
    void done.finally(() => {
      if (v.paraFocus.value !== it.id) v.editor.paraEditing.delete(it.id)
    })
  }

  return { imgUrl, resolveImages, onImageFile, pickCancel, pickImage, pickPic, pastePic, dragPic, dropPic, leavePara, commitCaption }
}
