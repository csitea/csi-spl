/*
 * Spec 187 6.2 (row S8, SPL-7559): mounts the one Scheduled tasks dialog,
 * once, into its own node with the app's context (the shape of
 * useAddToNote.ts). Only composables/useScheduledTasksDialog.ts imports
 * it, dynamically, on the first open: the dialog's chunk list stays off
 * the first screen (R7 W1).
 */
import { h, render, type AppContext } from 'vue'
import type { TaskScope } from '~/utils/scheduled-tasks'
import ScheduledTasksDialog from '~/components/ScheduledTasksDialog.vue'

export function mountTasksDialog(ctx: AppContext): { show(scope: TaskScope): void } {
  const host = document.createElement('div')
  document.body.appendChild(host)
  const vnode = h(ScheduledTasksDialog)
  vnode.appContext = ctx
  render(vnode, host)
  return vnode.component!.exposed as unknown as { show(scope: TaskScope): void }
}
