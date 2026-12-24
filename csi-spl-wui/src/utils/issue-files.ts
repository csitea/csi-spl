/**
 * Files in an issue's comments and description (owner HUM-10, t1 43ebdf0b:
 * Ctrl + V files in the issue descriptions and the comments, and an attach
 * button there too).
 *
 * A comment is a message row, so it carries its files like any message. A
 * description is a plain text field, and the hub serves a file only to a
 * reader of a message that carries it (store/file_door.go): an upload that no
 * message carries is refused after the upload grace. So a description's file
 * rides on a note in the issue's discussion, and the description names it
 * with a markdown link to /v1/files/<sha256>. That link is the reference; the
 * description view reads it back as a file card (descFileRefs).
 */
import type { FileRef } from '~/types/spool'

/** One stored file as the wire carries it (the channel store's toFileRefs shape). */
export interface IssueFileRef { mode: 'blob', kind: 'file', file_id: string, sha256: string, bytes: number, name: string }

/**
 * Upload each picked File and return the wire refs. `upload` is
 * uploadWithFreshToken bound to the client.
 */
export async function uploadRefs(
  files: File[],
  upload: (f: File) => Promise<{ file_id: string, sha256: string, bytes: number }>,
): Promise<IssueFileRef[]> {
  const refs: IssueFileRef[] = []
  for (const f of files || []) {
    const up = await upload(f)
    refs.push({ mode: 'blob', kind: 'file', file_id: up.file_id, sha256: up.sha256, bytes: up.bytes, name: f.name })
  }
  return refs
}

/** brackets and line breaks would end the link text early */
const cleanName = (name: unknown): string => String(name || 'file').replace(/[[\]\r\n]+/g, ' ').trim() || 'file'

/**
 * The markdown that names one stored file in a description:
 * `[name](<url>#bytes=<n>)`. The fragment never reaches the hub; it keeps the
 * size for the card. `url` is the client's fileUrl(file_id).
 */
export function descFileLink(ref: { name?: string, file_id?: string, sha256?: string, bytes?: number }, url: string): string {
  const n = Number(ref && ref.bytes)
  const frag = Number.isFinite(n) && n >= 0 ? `#bytes=${Math.floor(n)}` : ''
  return `[${cleanName(ref && ref.name)}](${url}${frag})`
}

const LINK = /\[([^\]\n]*)\]\(([^()\s]*\/v1\/files\/([0-9a-f]{64}))(?:#bytes=(\d+))?\)/g

/** The stored files a description names (descFileLink), once each, in order. */
export function descFileRefs(text: string): IssueFileRef[] {
  const out: IssueFileRef[] = []
  const seen = new Set<string>()
  for (const m of String(text || '').matchAll(LINK)) {
    const id = m[3]!
    if (seen.has(id)) continue
    seen.add(id)
    out.push({ mode: 'blob', kind: 'file', file_id: id, sha256: id, bytes: m[4] ? Number(m[4]) : 0, name: m[1] || id.slice(0, 12) })
  }
  return out
}

/** A message row as the list reads it (SpoolMessage, or the page's copy of one). */
export interface FileRow { msg_id: string, from?: string, ts?: string, files?: FileRef[] }

/** One file of an issue: who attached it, when, and every comment that carries it. */
export interface IssueFile {
  key: string
  file: FileRef
  /** the first comment that carries it; '' = only the description names it */
  msgId: string
  from: string
  ts: string
  inDescription: boolean
  carriers: string[]
}

const fileKey = (f: FileRef): string => String(f.file_id || f.sha256 || (f.path ? `${f.path}\n${f.name}` : ''))
const at = (ts: string | undefined): number => Date.parse(String(ts || '')) || 0

/**
 * SPL-9233: every file of an issue once, newest first: those its comments
 * carry and those its description names. A description's file rides on a note
 * in the discussion, so that note says who and when; a file two comments
 * carry is the first one's. One no comment carries any more has no date and
 * goes last.
 */
export function issueFileList(description: string, rows: readonly FileRow[]): IssueFile[] {
  const byKey = new Map<string, IssueFile>()
  for (const row of [...rows].sort((a, b) => at(a.ts) - at(b.ts))) {
    for (const file of row.files || []) {
      const key = fileKey(file)
      if (!key) continue
      const seen = byKey.get(key)
      if (seen) { seen.carriers.push(row.msg_id); continue }
      byKey.set(key, { key, file, msgId: row.msg_id, from: String(row.from || ''), ts: String(row.ts || ''), inDescription: false, carriers: [row.msg_id] })
    }
  }
  for (const file of descFileRefs(description)) {
    const seen = byKey.get(file.file_id)
    if (seen) seen.inDescription = true
    else byKey.set(file.file_id, { key: file.file_id, file, msgId: '', from: '', ts: '', inDescription: true, carriers: [] })
  }
  return [...byKey.values()].sort((a, b) => at(b.ts) - at(a.ts))
}

/**
 * The rows a paged topic read holds past its first page, to its end. It throws
 * when a page fails or the cursor stands still: a part of the rows is never
 * returned as all of them.
 */
export async function restOfTopic<T>(
  read: (cursor: string) => Promise<{ messages?: T[], next?: string | null }>,
  next: string | null | undefined,
): Promise<T[]> {
  const out: T[] = []
  const seen = new Set<string>()
  for (let cursor = next; cursor;) {
    if (seen.has(cursor)) throw new Error('topic cursor stands still')
    seen.add(cursor)
    const page = await read(cursor)
    out.push(...(page.messages || []))
    cursor = page.next
  }
  return out
}
