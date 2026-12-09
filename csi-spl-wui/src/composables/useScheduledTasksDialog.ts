/*
 * Spec 187 6.2 (D21, D23; row S8, SPL-7559): the ONE "Scheduled tasks"
 * dialog, opened from four places: a channel row's and a topic card's
 * right-click menu (SidebarRowMenu, MessageMenu), an issue's and an epic's
 * menu (useIssueCtxMenu menuItemsFor) and the open issue's header buttons
 * (IssueDetailActions, which only emits, so pages/issues.vue needs no
 * wiring). Every entry calls open(scope), an issue or an epic openIssue(row);
 * the dialog lists that object's tasks and its "New task" binds the scope
 * (bindTaskScope).
 *
 * The first screen holds only this: the dialog is mounted by
 * utils/scheduled-tasks-mount.ts, fetched on the first open. That lazy
 * module carries the dialog's own import and its preload list, which here
 * would cost the home set ~0.5 KB gzip (R7 W1, ci_home_gzip_kb).
 */
import type { TaskScope } from '~/utils/scheduled-tasks'
import { issueTaskScope } from '~/utils/task-scope.mjs'

type TasksDialog = { show(scope: TaskScope): void }

let dialog: Promise<TasksDialog> | null = null

export function useScheduledTasksDialog() {
  const nuxt = useNuxtApp()

  function open(scope: TaskScope | null) {
    if (!import.meta.client || !scope || !scope.id) return
    dialog ||= import('~/utils/scheduled-tasks-mount').then((m) => m.mountTasksDialog(nuxt.vueApp._context))
    void dialog.then((d) => d.show(scope)).catch(() => { dialog = null })
  }

  /** an issue or an epic row (6.2, D23): a level-1 row binds epic:<KEY>, any other key:<KEY> */
  function openIssue(issue: { key?: string, level?: number, top?: boolean } | null | undefined) {
    open(issueTaskScope(issue))
  }

  return { open, openIssue }
}
