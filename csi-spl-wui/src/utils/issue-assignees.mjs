/**
 * SPL-7244 (owner HUM-10, t1 16a2d3e7): who an issue can be assigned to.
 */
import { isAgentId } from './agent-id.mjs'
import { BROWSER_BOX } from './view-api-core.mjs'

/**
 * The assignee choices of the roster's people. An agent on a machine box is
 * `<id>@<box>`, the form the hub resolves (a bare id that two boxes announce
 * is ambiguous, 409), so c-002@box-a and c-002@box-b stay two choices; a member
 * stays its bare id.
 * @param {{ id: string, box?: string }[]} people
 * @param {(id: string) => string} person the shown name of an id
 * @returns {{ id: string, label: string }[]}
 */
export function assigneeChoices(people, person) {
  const seen = new Set()
  const out = []
  for (const p of Array.isArray(people) ? people : []) {
    const id = assigneeRef(p)
    if (!id || seen.has(id)) continue
    seen.add(id)
    out.push({ id, label: person(id) })
  }
  return out
}

/**
 * @param {{ id: string, box?: string } | null | undefined} p
 * @returns {string}
 */
function assigneeRef(p) {
  const id = String((p && p.id) || '')
  return p && p.box && p.box !== BROWSER_BOX && isAgentId(id) ? `${id}@${p.box}` : id
}
