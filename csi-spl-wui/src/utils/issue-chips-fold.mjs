/* SPL-7853 (owner HUM-10, t1 8a5df2c8 msg 32558baa): "The issues bar should
   be collapsible. It just takes too much screen area." The linked-issue chips
   above a topic (components/TopicIssueChips.vue) start folded to one line each
   time a discussion is opened; nothing is stored (SPL-9810).
   SPL-9725 (owner HUM-10, t1 96cccb6b msg 821eda01): "what I want to see is how
   many are work in progress out of the total, and then drill down into how many
   have been done. Or have been archived". The line is "<k> in progress of <n>
   issues"; it opens into the groups of chipGroups. */

/* done and diss close an issue (utils/issues.mjs) */
const CLOSED = new Set(['done', 'diss'])

/* the groups of the opened row, in the order they are drawn */
const GROUPS = ['wip', 'unfinished', 'done']

/* an archived issue is done here, whatever its status; an unknown status is not finished */
function groupOf(chip) {
  const status = String(chip?.status || '')
  if (chip?.archived || CLOSED.has(status)) return 'done'
  return status === 'wip' ? 'wip' : 'unfinished'
}

/**
 * SPL-9716: the chips of the hub's issue list, every linked issue: open, done,
 * diss and archived. The hub's order, the archived ones last. `hrefOf(prefix,
 * key)` gives a chip its link; a key without one is no issue of this workspace.
 * @param {{ prefix?: string, issues?: any[] } | null | undefined} data
 * @param {(prefix: string, key: string) => string} hrefOf
 * @returns {{ key: string, status: string, archived: boolean, href: string }[]}
 */
export function chipsOf(data, hrefOf) {
  const prefix = data?.prefix || ''
  const chips = (data?.issues || [])
    .map((i) => ({ key: String(i.key || ''), status: String(i.status || ''), archived: Boolean(i.archived_at), href: hrefOf(prefix, i.key) }))
    .filter((c) => c.href)
  return [...chips.filter((c) => !c.archived), ...chips.filter((c) => c.archived)]
}

/**
 * The chips in their groups, the chips' own order kept in each; an empty group
 * is left out. Every chip is in exactly one group, so the counts add up.
 * @template {{ status: string, archived: boolean }} C
 * @param {C[] | null | undefined} chips
 * @returns {{ id: string, chips: C[] }[]}
 */
export function chipGroups(chips) {
  const list = Array.isArray(chips) ? chips : []
  return GROUPS.map((id) => ({ id, chips: list.filter((c) => groupOf(c) === id) })).filter((g) => g.chips.length)
}

/** { n, wip } of a chip list: how many issues, how many of them in progress */
export function chipsSummary(chips) {
  const list = Array.isArray(chips) ? chips : []
  return { n: list.length, wip: list.filter((c) => groupOf(c) === 'wip').length }
}
