/**
 * The Issues rail count: how many open issues are assigned to the viewer, or
 * theirs to review (SPL-9229),
 * (owner HUM-10, t1 de3c2cf5 msg 26c89f60: an unanswered blocker "should
 * increase the counter on the issues. Whenever the person goes on the issue,
 * he will see how many things he will have to do"). Loaded by ChannelSidebar
 * with a dynamic import once signed in, so it never rides the initial JS.
 * Node tests import this file.
 */

/** Every status but done and diss (discarded) is still something to do. */
export const OPEN_ISSUE_STATUSES = Object.freeze(['eval', 'todo', 'wip', 'blocked', 'onhold', 'qas'])

/** How many of issues are open; a level-1 row (epic / feature) is not a task. */
export function openIssueCount(issues) {
  if (!Array.isArray(issues)) return 0
  return issues.filter((i) => i && OPEN_ISSUE_STATUSES.includes(String(i.status || ''))
    && i.kind !== 'epic' && i.kind !== 'feature').length
}

/**
 * SPL-1559 (owner HUM-10, t1 7edebc75 msg 7d76ce22: "I can see the counter,
 * but I cannot distinguish which issues are the new ones"): the tab counts
 * the open issues the viewer has not opened yet, exactly the rows the Issues
 * list marks (the hub's `unopened`, rdb 0184).
 */
export function newIssueCount(issues) {
  if (!Array.isArray(issues)) return 0
  return issues.filter(isNewIssue).length
}

/**
 * One row the tab counts: open, a task (not an epic / feature) and marked
 * unopened by the hub. The Issues filter "Unread" lists exactly these rows
 * (owner HUM-10, t1 27b3ab77 msg de869df4: "an option in the filter to
 * filter by unread issues"), so the list and the number never disagree.
 */
export function isNewIssue(i) {
  return Boolean(i) && i.unopened === true && openIssueCount([i]) === 1
}

/**
 * SPL-4800: the kinds the Issues list asks the hub for while Unread is on.
 * The count above takes every task, a subtask too (issues-v1 2.1: "not a
 * level-1 row"), so the Unread list must read subtasks as well: with the
 * sheet's default `kind=issue` an unopened subtask kept the badge at 1 over
 * an empty list (csitea HUM-24, 2026-11-03/04).
 */
export const NEW_ISSUE_KINDS = 'issue,subtask'

/** The window event the Issues page fires once it marked an issue opened. */
export const ISSUE_OPENED_EVENT = 'spool:issue-opened'

/**
 * Keeps count.value at the viewer's new (unopened) issues, to do or to review: one read
 * now, and one after any issue frame, a reconnect or an issue opened in this
 * tab (frames come in bursts, so a re-read waits `delay` ms for the last of
 * them). `loaded` runs once, after the first read settles (the sidebar's
 * unread swell waits for it, SPL-2815). Returns a stop function.
 */
export function startMyIssuesCount({ api, live, count, delay = 1000, loaded = undefined }) {
  let timer = null
  let stopped = false
  const load = async () => {
    try {
      const data = await api.listIssues({ filter: { mine: true } })
      if (!stopped) count.value = newIssueCount(data && data.issues)
    } catch { /* the count keeps its last value */ }
  }
  const soon = () => {
    clearTimeout(timer)
    timer = setTimeout(load, delay)
  }
  const offs = [live?.onIssue?.(soon), live?.onReconnected?.(soon)]
  if (typeof window !== 'undefined') {
    window.addEventListener(ISSUE_OPENED_EVENT, soon)
    offs.push(() => window.removeEventListener(ISSUE_OPENED_EVENT, soon))
  }
  void load().then(() => loaded?.())
  return () => {
    stopped = true
    clearTimeout(timer)
    for (const off of offs) if (typeof off === 'function') off()
  }
}
