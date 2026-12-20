/**
 * SPL-8738 (owner HUM-10, t1 4fc6ac7a msg 17ef396e): "drag and drop issues
 * form the right pane in the issues to the left epics pane". What a drop of an
 * issue row on an epic / feature row of the Epics panel means: the issue's
 * parent becomes that epic, the same body the epic picker saves
 * (useIssuePicker: `parent` is the epic). No browser here, so it is unit-tested.
 */
export type EpicDragIssue = { key: string, kind?: string, level?: number, epic?: string, archived_at?: string | null }

const TOP_KINDS = ['epic', 'feature']

/** An issue row that can join an epic by a drop: a live level-2 issue (not an epic, feature or subtask). */
export function canDragToEpic(issue: EpicDragIssue | null | undefined): boolean {
  if (!issue || !issue.key || issue.archived_at) return false
  if (TOP_KINDS.includes(issue.kind || '')) return false
  return issue.kind !== 'subtask' && (issue.level === undefined || issue.level === 2)
}

/** The update body a drop of `issue` on epic `epicKey` saves; null when the drop does nothing (same epic, itself, a row that cannot move). */
export function epicDropPatch(issue: EpicDragIssue | null | undefined, epicKey: string): { parent: string } | null {
  const want = String(epicKey || '').trim().toUpperCase()
  if (!want || !issue || !canDragToEpic(issue)) return null
  if (issue.key.toUpperCase() === want || (issue.epic || '').toUpperCase() === want) return null
  return { parent: want }
}
