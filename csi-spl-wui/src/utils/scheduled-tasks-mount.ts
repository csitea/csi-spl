/*
 * Spec 187 6.2 (row S8, SPL-7559): mounts the one Scheduled tasks dialog,
 * once, into its own node with the app's context (the shape of
 * useAddToNote.ts). useScheduledTasksDialog (in useAddToNote.ts) imports this
 * module on the first open; it imports the dialog in turn, so the dialog's
 * chunk list (its preload map) lives here, off the first screen (R7 W1).
 * show(scope, issue) maps an issue or an epic row to its scope here
 * (issueTaskScope), for the same reason, and ignores an empty one.
 */
import { h, render, type AppContext } from 'vue'
import type { TaskScope } from '~/utils/scheduled-tasks'
import { issueTaskScope } from '~/utils/task-scope.mjs'

type TaskIssue = { key?: string, level?: number, top?: boolean } | null | undefined

export async function mountTasksDialog(ctx: AppContext): Promise<{ show(scope: TaskScope | null, issue?: TaskIssue): void }> {
  const m = await import('~/components/ScheduledTasksDialog.vue')
  const host = document.createElement('div')
  document.body.appendChild(host)
  const vnode = h(m.default)
  vnode.appContext = ctx
  render(vnode, host)
  const dialog = vnode.component!.exposed as unknown as { show(scope: TaskScope): void }
  return {
    show(scope, issue) {
      const s = scope || issueTaskScope(issue)
      if (s && s.id) dialog.show(s)
    },
  }
}
