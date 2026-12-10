// SPL-7662 (owner HUM-10, t1 topic 8c4ce6ab, msgs 2bae893f, 702d6801,
// b101d58e): pure grouping rule for the topic header's linked-issue controls.
//
// Hub issue statuses (issues.mjs ISSUE_STATUSES): eval, todo, wip, diss,
// blocked, onhold, qas, done (legacy: backlog, in_progress, in_review,
// canceled, paused). Terminal / closed states (`done`, `diss`, legacy
// `canceled`) belong to the OK group; every open status belongs to the not-OK
// group. Kept free of issues.mjs so the lazy header chunk never pulls the mock
// issue store onto live builds.

export interface TopicLinkedIssue {
  key: string
  title: string
  status: string
  href: string
}

export interface TopicIssueGroups<T extends Pick<TopicLinkedIssue, 'key' | 'status'> = TopicLinkedIssue> {
  done: T[]
  notDone: T[]
  singleNotDone: T | null
  total: number
}

const DONE_STATUSES = new Set(['done', 'diss', 'canceled'])

/** True when an issue status is closed (done / discarded) for the topic header OK group. */
export function isDoneIssueStatus(status: unknown): boolean {
  return DONE_STATUSES.has(String(status || '').trim().toLowerCase())
}

/**
 * Partition linked issues into the topic header's OK (done/diss) and not-OK
 * (all open statuses) accordion groups. When exactly one not-done issue exists,
 * `singleNotDone` exposes it so the header shows it as a direct link between
 * the OK and not-OK icons.
 */
export function groupTopicIssues<T extends Pick<TopicLinkedIssue, 'key' | 'status'>>(
  items: readonly (T | null | undefined)[] | null | undefined,
): TopicIssueGroups<T> {
  const done: T[] = []
  const notDone: T[] = []
  for (const item of Array.isArray(items) ? items : []) {
    if (!item || !item.key) continue
    if (isDoneIssueStatus(item.status)) done.push(item)
    else notDone.push(item)
  }
  return {
    done,
    notDone,
    singleNotDone: notDone.length === 1 ? (notDone[0] ?? null) : null,
    total: done.length + notDone.length,
  }
}
