/**
 * SPL-7244 (owner HUM-10, t1 16a2d3e7): who an issue can be assigned to.
 */
import { isAgentId } from './agent-id.mjs'
import { BROWSER_BOX } from './view-api-core.mjs'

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
