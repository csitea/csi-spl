/*
 * Spec 187 6.2 (row S8, SPL-7559): mounts the one Scheduled tasks dialog,
 * once, into its own node with the app's context (the shape of
 * useAddToNote.ts). composables/useScheduledTasksDialog.ts imports this
 * module on the first open; it imports the dialog in turn, so the dialog's
 * chunk list (its preload map) lives here, off the first screen (R7 W1).
 */
import { h, render, type AppContext } from 'vue'
import type { TaskScope } from '~/utils/scheduled-tasks'

export async function mountTasksDialog(ctx: AppContext): Promise<{ show(scope: TaskScope): void }> {
  const m = await import('~/components/ScheduledTasksDialog.vue')
  const host = document.createElement('div')
  document.body.appendChild(host)
  const vnode = h(m.default)
  vnode.appContext = ctx
  render(vnode, host)
  return vnode.component!.exposed as unknown as { show(scope: TaskScope): void }
}
