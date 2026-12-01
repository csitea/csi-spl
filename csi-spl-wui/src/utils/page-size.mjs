/**
 * SPL-6933 (owner, t1 07de163f msg 31c9bdc6): "we should have a default
 * setting for page size in the personal settings of the users ... the default
 * should be 30 ... , but options should be any number between 1 and 999".
 *
 * The page size is the rows a paged list shows first and adds on each Load
 * more: the channel and DM feeds, the lobby and topic feeds, the topic pane's
 * replies, Issues, Flow, Events and the tagged topics. The hub keeps it per
 * workspace (PUT /api/v1/auth/preferences page_size, rdb 0078) and answers it
 * as the `page_size` session claim; never picked (null) = 30.
 */
export const PAGE_SIZE_DEFAULT = 30
export const PAGE_SIZE_MIN = 1
export const PAGE_SIZE_MAX = 999

/** The `page_size` claim as a page: a whole number 1..999, else the default 30. */
export function pageSizeOf(claim) {
  return Number.isInteger(claim) && claim >= PAGE_SIZE_MIN && claim <= PAGE_SIZE_MAX ? claim : PAGE_SIZE_DEFAULT
}

/** The Settings field's text as a page size: plain digits 1..999, else null (refused). */
export function pageSizeInput(text) {
  const s = String(text ?? '').trim()
  if (!/^[1-9][0-9]{0,2}$/.test(s)) return null
  return Number(s)
}
