// Page size (SPL-6933). Kept apart from mjs-shims.d.ts.
declare module '~/utils/page-size.mjs' {
  export const PAGE_SIZE_DEFAULT: number
  export const PAGE_SIZE_MIN: number
  export const PAGE_SIZE_MAX: number
  export function pageSizeOf(claim: unknown): number
  export function pageSizeInput(text: unknown): number | null
}
