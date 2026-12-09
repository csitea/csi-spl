/*
 * Spec 155 2.3 (B8, SPL-4578): "Add to note" from anywhere. Every menu that
 * offers the item (MessageMenu, IssueRowMenu, IssueDetailActions,
 * SidebarRowMenu, CalendarEventDialog) calls this, and useRailOrder for the
 * Notes rail tab (section 6, SPL-4615):
 *
 *   offered  false once the hub answered 404 `notes_off` (section 6): the
 *            items and the tab hide. Unknown until the first read, and then
 *            offered.
 *   probe()  that read, once, in an idle slot after sign-in (useRailOrder) or
 *            when a menu with the item opens; the store's chunk is fetched
 *            then, so the first screen pays nothing for it (ci_initial_gzip_kb).
 *            From then on the items follow the store's every later read.
 *   open(l)  the note picker (AddToNotePicker.vue) for link `l`; its chunk is
 *            fetched on the first open and mounted once, into its own node
 *            with the app's context (the calendar reminder pop-up's way).
 *   workspace()  the page's workspace, the one a new link belongs to.
 *
 * The notes store is imported here only on demand, never statically.
 */
import { h, render } from 'vue'
import type { NoteLinkIn } from '~/stores/notes'
import { hostTenant, useSpoolApi } from '~/composables/useSpoolApi'
import { useSessionStore } from '~/stores/session'
import type { TaskScope } from '~/utils/scheduled-tasks'

type Picker = { show(link: NoteLinkIn): void }
type NotesState = 'unknown' | 'on' | 'off'

const notesState = ref<NotesState>('unknown')
let probing = false
let following = false
let picker: Promise<Picker> | null = null

/** The store's state as the items read it: off on `notes_off`, on once a list came back. */
export function noteNotesState(state: string) {
  if (state === 'off') notesState.value = 'off'
  else if (state === 'ready') notesState.value = 'on'
}

export function useAddToNote() {
  const nuxt = useNuxtApp()
  const api = useSpoolApi() as unknown as { tenant?: string }
  const session = useSessionStore()
  const offered = computed(() => notesState.value !== 'off')

  function workspace(): string {
    return hostTenant() || String(api.tenant || '') || String(session.claims?.t || '')
  }

  function probe() {
    if (!import.meta.client || probing || notesState.value !== 'unknown') return
    probing = true
    void import('~/stores/notes')
      .then(async (m) => {
        const store = await nuxt.runWithContext(() => m.useNotesStore())
        if (store.state === 'idle' || store.state === 'failed') await store.load()
        noteNotesState(store.state)
        if (!following) {
          following = true
          watch(() => store.state, (s) => noteNotesState(s))
        }
      })
      .catch(() => { /* unknown: the next menu asks again */ })
      .finally(() => { probing = false })
  }

  function open(link: NoteLinkIn | null) {
    if (!import.meta.client || !link) return
    picker ||= import('~/components/AddToNotePicker.vue').then((m) => {
      const host = document.createElement('div')
      document.body.appendChild(host)
      const vnode = h(m.default)
      vnode.appContext = nuxt.vueApp._context
      render(vnode, host)
      return vnode.component!.exposed as unknown as Picker
    })
    void picker.then((p) => p.show(link)).catch(() => { picker = null })
  }

  return { offered, probe, open, workspace }
}

/*
 * Spec 187 6.2 (D21, D23; row S8, SPL-7559): the ONE "Scheduled tasks"
 * dialog, opened from a channel row's and a topic card's menu
 * (SidebarRowMenu, MessageMenu), an issue's and an epic's menu
 * (useIssueCtxMenu) and the open issue's buttons (IssueDetailActions).
 * open(scope) lists that object's tasks; openIssue(row) binds epic:<KEY> for
 * a level-1 row, key:<KEY> for any other (task-scope.mjs, applied in the
 * lazy mount module, so the first screen carries no mapping).
 *
 * It lives in this module, not its own: every place that offers it already
 * loads this one on the first screen, and a module of its own was a home
 * chunk of 0.4 KB gzip (R7 g-885 W1, ci_home_gzip_kb). The dialog is mounted
 * by utils/scheduled-tasks-mount.ts, fetched on the first open, which holds
 * the dialog's import and its preload list.
 */
type TaskIssue = { key?: string, level?: number, top?: boolean } | null | undefined
let tasksDialog: Promise<{ show(scope: TaskScope | null, issue?: TaskIssue): void }> | null = null

export function useScheduledTasksDialog() {
  const nuxt = useNuxtApp()

  function open(scope: TaskScope | null, issue?: TaskIssue) {
    if (!import.meta.client) return
    tasksDialog ||= import('~/utils/scheduled-tasks-mount').then((m) => m.mountTasksDialog(nuxt.vueApp._context))
    void tasksDialog.then((d) => d.show(scope, issue)).catch(() => { tasksDialog = null })
  }

  return { open, openIssue: (issue: TaskIssue) => open(null, issue) }
}
