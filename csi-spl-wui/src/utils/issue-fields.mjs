/**
 * The 11 fields of an issue (SPL-9355, spec 135 section 14.1), in the order
 * they are shown, each with the English name the AI subject writes (the desk
 * reads it; a person reads `issues.field_<field>`). A leaf of its own: the AI
 * actions load on pages that never load issues.mjs.
 */
const FIELD_LINES = {
  attr_context: 'Context / Why',
  attr_scope: 'Scope & Non-Goals',
  attr_acceptance: 'Acceptance Criteria',
  attr_anchor: 'Traceability anchor',
  attr_type: 'Type',
  dod_ac: 'AC verified',
  dod_review: 'Review passed',
  dod_go: 'GO given',
  dod_checks: 'Checks green',
  dod_trace: 'Traceability complete',
  dod_deploy: 'Deployed',
}
export const ISSUE_FIELDS = Object.keys(FIELD_LINES)

/** The 11 fields of a hub answer as strings; '' where it has none (a list row). */
export function pickIssueFields(raw) {
  return Object.fromEntries(ISSUE_FIELDS.map((f) => [f, String(raw?.[f] || '')]))
}

/** A field's text; '' when unset: blank, or the hub's `to be defined`. */
export function issueFieldText(value) {
  const v = String(value || '').trim()
  return v.toLowerCase() === 'to be defined' ? '' : v
}

/** `Name: value` of each set field that `description` does not already say on a line of its own. */
export function issueFieldLines(issue, description = '') {
  const lines = description.split('\n')
  return ISSUE_FIELDS.map((f) => [FIELD_LINES[f], issueFieldText(issue[f])])
    .filter(([name, v]) => v && !lines.some((l) => l.includes(name) && l.includes(v)))
    .map(([name, v]) => `${name}: ${v}`).join('\n')
}
