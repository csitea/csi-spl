/*
 * Spec 187 6.2 (D21, D23; row S8, SPL-7559): the ONE "Scheduled tasks"
 * dialog, opened from four places: a channel row's and a topic card's
 * right-click menu (SidebarRowMenu, MessageMenu), an issue's and an epic's
 * menu (useIssueCtxMenu menuItemsFor) and the open issue's header buttons
 * (IssueDetailActions, which only emits, so pages/issues.vue needs no
 * wiring). Every entry calls open(scope); the dialog lists that object's
 * tasks and its "New task" binds the scope (bindTaskScope).
 *
 * In the shape of useAddToNote.ts: the dialog's chunk is fetched on the
 * first open and mounted once, into its own node with the app's context,
 * so the first screen pays nothing for it.
 */
import { h, render } from 'vue'
import type { TaskScope } from '~/utils/scheduled-tasks'

type TasksDialog = { show(scope: TaskScope): void }

let dialog: Promise<TasksDialog> | null = null

export function useScheduledTasksDialog() {
  const nuxt = useNuxtApp()

  function open(scope: TaskScope | null) {
    if (!import.meta.client || !scope || !scope.id) return
    dialog ||= import('~/components/ScheduledTasksDialog.vue').then((m) => {
      const host = document.createElement('div')
      document.body.appendChild(host)
      const vnode = h(m.default)
      vnode.appContext = nuxt.vueApp._context
      render(vnode, host)
      return vnode.component!.exposed as unknown as TasksDialog
    })
    void dialog.then((d) => d.show(scope)).catch(() => { dialog = null })
  }

  return { open }
}
