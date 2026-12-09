/**
 * Spec 187 6.2 (D23, row S8, SPL-7559): an issue's or an epic's "Scheduled
 * tasks" scope, apart from scheduled-tasks.mjs. The open issue's buttons and
 * the issue menu run it on the first screen; importing it from
 * scheduled-tasks.mjs put that module and task-cron.mjs in the home preload
 * set (R7 W1, ci_home_gzip_kb). scheduled-tasks.mjs re-exports it.
 */

/**
 * The "Scheduled tasks" scope of an issue or an epic row: a level-1 row
 * (epic or feature) binds `epic:<KEY>`, any other `key:<KEY>` (6.2, D23).
 * @param {{ key?: string, level?: number, top?: boolean } | null | undefined} issue
 * @returns {{ kind: 'issue' | 'epic', id: string, title: string } | null} a TaskScope; written out, as an
 *   import() type here would make the i18n splitter (split-catalogue.mjs) reach scheduled-tasks.mjs
 *   and keep its tasks.* texts in the core catalogue
 */
export function issueTaskScope(issue) {
  const key = String((issue && issue.key) || '')
  if (!key) return null
  const top = issue.top === true || Number(issue.level) === 1
  return { kind: top ? 'epic' : 'issue', id: key, title: key }
}
