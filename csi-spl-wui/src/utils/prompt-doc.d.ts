// Spec 204 row QL-3 (SPL-7651): types for prompt-doc.mjs and PromptSourceField.vue.

export interface PromptDocLinkResult {
  ok: boolean
  docId: string
  error: string
}

/** Wire response of GET /v1/workspace/doctree/{doc}/prompt (Spec 204 §2.4). */
export interface PromptDocResult {
  doc: string
  title: string
  rev: number
  item_id: string
  item_rev: number
  content_sha: string
  text: string
  chars: number
  bytes: number
}

/** Validity payload emitted by PromptSourceField.vue so forms gate Save cleanly. */
export interface PromptSourceValidity {
  mode: 'text' | 'link'
  valid: boolean
  loading: boolean
  docId: string
  errorToken: string
}

/** Minimal client contract consumed by fetchPromptDoc (satisfied by useSpoolApi()). */
export interface PromptDocClient {
  tasks: (op: string, ...args: unknown[]) => Promise<Record<string, unknown>>
}

export declare const PROMPT_DOC_MAX_BYTES: number
export declare const PROMPT_DOC_DEBOUNCE_MS: number
export declare const PROMPT_DOC_READY_KEY: string
export declare const PROMPT_DOC_ERRORS: Readonly<{
  INVALID_LINK: string
  NOT_FOUND: string
  RESTRICTED: string
  TOO_LARGE: string
  WRITERS_TOO_WIDE: string
  AUDIENCE_TOO_WIDE: string
  EMPTY: string
  TOO_LONG: string
  MISSING_HEADING: string
  AMBIGUOUS_HEADING: string
  MISSING_BLOCK: string
  MULTIPLE_BLOCKS: string
  UNCLOSED_FENCE: string
  AUTHOR_NO_DOCS_READ: string
  DEMO_EXCLUDED: string
  FORBIDDEN: string
}>

export declare function parsePromptDocLink(raw: unknown): PromptDocLinkResult
export declare function isSinglePromptDocLink(raw: unknown): boolean
export declare function promptDocHref(docId: string): string
export declare function promptDocProvenance(docId: string, rev: number, contentSha: string): string
export declare function promptDocErrorToken(err: unknown): string
export declare function promptDocErrorKey(err: unknown): string
export declare function normalizePromptDocResult(raw: Record<string, unknown>): PromptDocResult
export declare function fetchPromptDoc(api: PromptDocClient, docId: string, opts?: { signal?: AbortSignal }): Promise<PromptDocResult>
