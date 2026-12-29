/**
 * The five required attributes of an issue (spec 135 section 14, SPL-9355),
 * each a field of its own beside the description: the new-issue form has one
 * input per attribute (IssueAttrInput.vue) and the create sends the filled ones.
 */
export const ISSUE_ATTRS = ['attr_context', 'attr_scope', 'attr_acceptance', 'attr_anchor', 'attr_type'] as const
export type IssueAttrs = Record<typeof ISSUE_ATTRS[number], string>

/** The values the hub takes for attr_type, in its spelling (hub/issue_required_attrs.go). */
export const ISSUE_TYPES = ['Feature', 'Bug', 'Chore']

export function emptyIssueAttrs(): IssueAttrs {
  return { attr_context: '', attr_scope: '', attr_acceptance: '', attr_anchor: '', attr_type: '' }
}

/** The filled ones; the hub keeps one that is not sent as `to be defined`. */
export function filledIssueAttrs(attrs: IssueAttrs): Partial<IssueAttrs> {
  return Object.fromEntries(ISSUE_ATTRS.filter((f) => attrs[f].trim()).map((f) => [f, attrs[f]]))
}
