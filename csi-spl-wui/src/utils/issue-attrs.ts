/**
 * The required issue attributes, phase 1 (SPL-8203..8207, spec 135 section
 * 12): every new issue carries these `Name: value` lines in its description;
 * the hub checks a create for them (hub/issue_required_attrs.go,
 * IssueAttrLines). The names are a format the hub parses, the same in every
 * locale, so they are not translation keys.
 */
export const ISSUE_ATTR_LINES: readonly string[] = Object.freeze([
  'Context / Why', /* SPL-8203 */
  'Scope & Non-Goals', /* SPL-8204; for a bug: reproduction, expected vs actual */
  'Acceptance Criteria', /* SPL-8205; what must be true for it to be done */
  'Traceability anchor', /* SPL-8206; its epic, spec and discussion */
  'Type & Priority', /* SPL-8207; Feature, Bug or Chore, then its priority, e.g. `Bug, prio 2` */
])

/**
 * The new-issue draft's description: one empty `Name: ` line per attribute,
 * for the person to fill in. Once the doors call the check (step 2), the hub
 * refuses one left empty and names each.
 */
export function issueAttrsTemplate(): string {
  return ISSUE_ATTR_LINES.map((n) => `${n}: `).join('\n') + '\n'
}
