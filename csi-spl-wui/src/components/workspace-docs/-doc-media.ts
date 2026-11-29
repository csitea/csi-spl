/* Media in the Qto docs (spec 190 v1.0 row W1, contracts C2/C3; owner HUM-10,
   t1 bc3df46d, msg 653f9c91: Q3 A, Q4 B). The editor checks a file here as
   the hub's POST /v1/workspace/doctree/{doc}/media checks it, before any
   byte leaves the browser. No imports, so the unit test runs it as is; the
   doctree client re-exports it. The `-` prefix keeps Nuxt from registering
   this file as a component. */

export type DocMediaKind = 'image' | 'video' | 'audio' | 'file'

/** the hub's media table (docMediaTypes, api hub/wsdoc_media_av.go), by the sent type: kind, stored extension, cap.
    tests/unit/doc-media-types.test.mjs reads both and fails when they differ */
export const DOC_MEDIA_TYPES: Record<string, { kind: Exclude<DocMediaKind, 'file'>, ext: string, max: number }> = {
  'image/png': { kind: 'image', ext: 'png', max: 5 << 20 },
  'image/jpeg': { kind: 'image', ext: 'jpg', max: 5 << 20 },
  'image/gif': { kind: 'image', ext: 'gif', max: 5 << 20 },
  'image/webp': { kind: 'image', ext: 'webp', max: 5 << 20 },
  'video/mp4': { kind: 'video', ext: 'mp4', max: 32 << 20 },
  'video/webm': { kind: 'video', ext: 'webm', max: 32 << 20 },
  'audio/mpeg': { kind: 'audio', ext: 'mp3', max: 32 << 20 },
  'audio/mp4': { kind: 'audio', ext: 'm4a', max: 32 << 20 },
  'audio/ogg': { kind: 'audio', ext: 'ogg', max: 32 << 20 },
  'audio/wav': { kind: 'audio', ext: 'wav', max: 32 << 20 },
}

/** the cap of any other file, kind 'file' (the hub's DocMediaMax) */
export const DOC_MEDIA_MAX = 32 << 20

/** the hub's default deny list (DefaultDocMediaDeny): refused by extension, case-folded */
export const DOC_MEDIA_DENY = ['exe', 'msi', 'bat', 'cmd', 'com', 'scr', 'ps1', 'vbs', 'js', 'jar', 'apk', 'dmg', 'app', 'sh']

/** the first bytes of a Windows PE, an ELF or a Mach-O binary (the hub's sniffExecutable) */
const EXECUTABLE = ['MZ', '\x7fELF', '\xfe\xed\xfa\xce', '\xfe\xed\xfa\xcf', '\xce\xfa\xed\xfe', '\xcf\xfa\xed\xfe', '\xca\xfe\xba\xbe']

export type DocMediaFile = { name: string, type: string, size: number }

/** a file the hub will take: its kind and the Content-Type it is sent as; else the i18n key that says why not */
export type DocMediaCheck = { kind: DocMediaKind, type: string } | { error: string }

/** the file's extension, lower case ('' = none) */
export function docMediaExt(name: string): string {
  const m = /\.([^./\\]+)$/.exec(name.trim())
  return m ? m[1].toLowerCase() : ''
}

/** A file checked as the hub checks it. A size is refused at the cap itself, not only above it: on Cloud Run a
    request body of exactly 32 MiB never reaches the hub (spec 190 section 9, G8 measured on dev 2026-11-21:
    33 554 432 bytes got the front end's own 413), so a video, audio or other file must be under 32 MiB. */
export function docMediaCheck(f: DocMediaFile): DocMediaCheck {
  const media = DOC_MEDIA_TYPES[f.type]
  if (media) {
    const over = media.kind === 'image' ? f.size > media.max : f.size >= media.max
    return over ? { error: 'ws_doctree.err_media_size' } : { kind: media.kind, type: f.type }
  }
  if (DOC_MEDIA_DENY.includes(docMediaExt(f.name))) return { error: 'ws_doctree.err_media_denied' }
  if (f.size >= DOC_MEDIA_MAX) return { error: 'ws_doctree.err_media_size' }
  return { kind: 'file', type: 'application/octet-stream' }
}

/** an executable's magic number in the file's first bytes: the hub refuses it as kind 'file' whatever its name, as a
    video or audio file whose bytes are not the type it says (415 bad_media) and as a picture (415 bad_image), so the
    editor refuses it for every kind, a picture too. A script's `#!` is refused for a picture, a video or an audio
    file only (their bytes are not the type they say, the hub answers 415): a kind 'file' is not sniffed for a type
    and the hub's sniffExecutable has no `#!`, so a .py that starts with `#!` is stored (spec 190 C3, W1 N2 review). */
export function docMediaExecutable(head: Uint8Array, kind: DocMediaKind = 'file'): boolean {
  const s = String.fromCharCode(...head.subarray(0, 4))
  return EXECUTABLE.some((m) => s.startsWith(m)) || (kind !== 'file' && s.startsWith('#!'))
}

/** the upload's query: a kind 'file' sends its name, from which the hub takes its extension */
export function docMediaQuery(kind: DocMediaKind, name: string): string {
  return kind === 'file' && name ? `?filename=${encodeURIComponent(name)}` : ''
}
