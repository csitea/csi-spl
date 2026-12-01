import { useSessionStore } from '~/stores/session'
import { pageSizeOf } from '~/utils/page-size.mjs'

/**
 * SPL-6933: the signed-in reader's page size in this workspace, their own
 * pick (the `page_size` claim, Settings -> Behaviour) else 30. Read it when a
 * page is read or revealed, not once at setup, so a new pick takes effect on
 * the next read with no reload.
 */
export function currentPageSize(): number {
  return pageSizeOf(useSessionStore().claims?.page_size)
}

/**
 * The `limit` of one hub read of a list whose endpoint refuses more than
 * `max` (a 400, not a clamp): the page size, at most `max`. A page size over
 * `max` gets `max` rows per read: Issues and Flow read once per Load more.
 */
export function currentPageRead(max: number): number {
  return Math.min(currentPageSize(), max)
}
