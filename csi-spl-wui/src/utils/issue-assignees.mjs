/**
 * SPL-7244 (owner HUM-10, t1 16a2d3e7): who an issue can be assigned to, and
 * who can review it (SPL-9229).
 */
import { isAgentId, isNewAgentId } from './agent-id.mjs'
import { BROWSER_BOX } from './view-api-core.mjs'

const HUMAN_ID_RE = /^HUM-[0-9]+$/

/**
 * The assignee choices of the roster's people. An agent that two or more
 * machine boxes announce is `<id>@<box>`, the form the hub resolves (that bare
 * id is ambiguous, 409), so c-002@box-a and c-002@box-b stay two choices. An
 * agent on one box stays its bare id, as lanes store it (the hub's filter is
 * exact); a member stays its bare id.
 * @param {{ id: string, box?: string }[]} people
 * @param {(id: string) => string} person the shown name of an id
 * @returns {{ id: string, label: string }[]}
 */
export function assigneeChoices(people, person) {
  const rows = Array.isArray(people) ? people : []
  const boxes = new Map()
  for (const p of rows) {
    if (!onMachine(p)) continue
    const id = String(p.id)
    boxes.set(id, (boxes.get(id) || new Set()).add(p.box))
  }
  const seen = new Set()
  const out = []
  for (const p of rows) {
    const id = assigneeRef(p, boxes)
    if (!id || seen.has(id)) continue
    seen.add(id)
    out.push({ id, label: person(id) })
  }
  return out
}

/**
 * What the hub takes as a reviewer (ValidIssueReviewer): a member HUM-<n>, or
 * a new-grammar agent id, bare or <id>@<box>.
 */
export function isReviewerId(v) {
  const s = String(v || '')
  const [id, box, more] = s.split('@')
  return HUMAN_ID_RE.test(s) || (isNewAgentId(id) && more === undefined && (box === undefined || /^[a-z0-9][a-z0-9-]{0,31}$/.test(box)))
}

/**
 * The Reviewer choices (SPL-9229, owner msg 25d38f55: "HUMANS MUST be able to
 * be the reviewers of issues"): the members, then the roster's agents as
 * <id>@<box> where the box is known, then every reviewer the loaded rows name
 * (a queued seat may not be announced yet).
 * @param {{ id: string, box?: string }[]} people the roster
 * @param {(id: string) => string} person the shown name of an id
 * @param {{ reviewer: string }[]} issues the loaded rows
 * @returns {{ id: string, label: string }[]}
 */
export function reviewerChoices(people, person, issues) {
  const rows = Array.isArray(people) ? people : []
  const members = rows.filter((p) => p && HUMAN_ID_RE.test(String(p.id))).map((p) => p.id)
  const agents = rows.filter((p) => p && isNewAgentId(p.id)).map((p) => (p.box ? `${p.id}@${p.box}` : p.id))
  const ids = new Set([...members, ...agents, ...(issues || []).map((i) => i.reviewer)])
  return [...ids].filter(isReviewerId).map((id) => ({ id, label: person(id) }))
}

/**
 * @param {{ id: string, box?: string } | null | undefined} p
 * @returns {boolean} an agent on a machine box
 */
function onMachine(p) {
  return Boolean(p && p.box && p.box !== BROWSER_BOX && isAgentId(String(p.id || '')))
}

/**
 * @param {{ id: string, box?: string } | null | undefined} p
 * @param {Map<string, Set<string>>} boxes the machine boxes of each agent id
 * @returns {string}
 */
function assigneeRef(p, boxes) {
  const id = String((p && p.id) || '')
  return onMachine(p) && (boxes.get(id)?.size || 0) > 1 ? `${id}@${p.box}` : id
}
