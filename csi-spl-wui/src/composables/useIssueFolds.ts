/* SPL-9230 (owner HUM-10, csitea CSI-193, msg 7dfc72d0): the issue dialog's
   description, right pane (the fields) and buttons collapse, "and when it
   collapses the discussion should get the full width and height of the modal
   dialog". The controls are the spec 050 triangles (IssueFoldToggle), in the
   dialog's header, so a collapsed part leaves no strip in the body. The state
   is kept on this device, like the shell's panes (spool.pane-collapsed).
   Only for an open issue with a discussion, above 820 px: a new issue needs
   its fields, and the phone's top bar has no room for three more 44 px taps.
   SPL-9233: the Attachments section is a fourth part, with the same control
   in its own heading, so it is on a phone too, collapsed there until the
   person opens it (`filesFolded`).
   SPL-9794 (owner HUM-10, t1 4e487bde, msg 136a81ae): on a phone the
   description and the fields fold too, each from a heading row of its own
   (IssueFoldRow), never from the top bar; the title stays. A phone's choice
   is kept apart from a computer's (`phoneFolded`, its own key): there `desc`
   folds the title, the description and the subtasks, here only the text. */
import { storageGetJson, storageSetJson } from '~/utils/prefs.mjs'

export type IssueFold = 'desc' | 'fields' | 'actions' | 'files'
/* `files` is stored once chosen; until then the screen's width decides */
type FoldMap = Record<Exclude<IssueFold, 'files'>, boolean> & { files?: boolean }

type PhoneMap = { desc: boolean, fields: boolean }

const ISSUE_FOLDS_KEY = 'spool.issue-dialog-collapsed'
const PHONE_FOLDS_KEY = 'spool.issue-phone-collapsed'
const PART: Record<IssueFold, string> = { desc: 'issues-part-desc', fields: 'issues-part-fields', actions: 'issues-part-actions', files: 'issues-part-files' }

function stored(): FoldMap {
  const raw = storageGetJson(ISSUE_FOLDS_KEY, null) as Partial<FoldMap> | null
  const files = typeof raw?.files === 'boolean' ? { files: raw.files } : {}
  return { desc: raw?.desc === true, fields: raw?.fields === true, actions: raw?.actions === true, ...files }
}

function storedPhone(): PhoneMap {
  const raw = storageGetJson(PHONE_FOLDS_KEY, null) as Partial<PhoneMap> | null
  return { desc: raw?.desc === true, fields: raw?.fields === true }
}

/** The part's field that holds a value it could not take, if any. */
function invalidField(part: IssueFold): HTMLElement | null {
  return document.getElementById(PART[part])?.querySelector<HTMLElement>('[aria-invalid="true"]') ?? null
}

/** `foldable`: an open issue whose parts may fold (on a computer also: with a discussion). */
export function useIssueFolds(foldable: () => boolean, phone: () => boolean = () => false) {
  const kept = ref<FoldMap>({ desc: false, fields: false, actions: false })
  const keptPhone = ref<PhoneMap>({ desc: false, fields: false })
  onMounted(() => { kept.value = stored(); keptPhone.value = storedPhone() })

  const on = computed(foldable)
  const desk = computed(() => on.value && !phone())
  const folded = computed<FoldMap>(() => ({
    desc: desk.value && kept.value.desc,
    fields: desk.value && kept.value.fields,
    actions: desk.value && kept.value.actions,
  }))
  const phoneFolded = computed<PhoneMap>(() => ({
    desc: on.value && phone() && keptPhone.value.desc,
    fields: on.value && phone() && keptPhone.value.fields,
  }))
  const filesFolded = computed(() => kept.value.files ?? phone())
  /* nothing beside or above the discussion: it is the dialog's whole body */
  const full = computed(() => folded.value.desc && folded.value.fields)
  /* a part a phone folds from its own heading row */
  const onPhone = (part: IssueFold): part is keyof PhoneMap => phone() && (part === 'desc' || part === 'fields')

  /* a part with a refused value stays open, its field focused: an error is
     never collapsed out of sight */
  function toggle(part: IssueFold) {
    const was = onPhone(part) ? keptPhone.value[part] : part === 'files' ? filesFolded.value : kept.value[part]
    const bad = was ? null : invalidField(part)
    if (bad) { bad.focus(); return }
    if (onPhone(part)) {
      keptPhone.value = { ...keptPhone.value, [part]: !was }
      storageSetJson(PHONE_FOLDS_KEY, keptPhone.value)
      return
    }
    kept.value = { ...kept.value, [part]: !was }
    storageSetJson(ISSUE_FOLDS_KEY, kept.value)
  }

  /** Open a part that needs the reader now; the stored choice stays. */
  async function show(part: IssueFold) {
    if (onPhone(part)) {
      if (!phoneFolded.value[part]) return
      keptPhone.value = { ...keptPhone.value, [part]: false }
      return nextTick()
    }
    if (!(part === 'files' ? filesFolded.value : folded.value[part])) return
    kept.value = { ...kept.value, [part]: false }
    await nextTick()
  }

  /** The description's save: one that fails opens the part, with the text and the error. */
  function showOnFail(save: (value: string) => Promise<boolean>) {
    return async (value: string) => {
      const ok = await save(value).catch(() => false)
      if (!ok) await show('desc')
      return ok
    }
  }

  return { on, folded, phoneFolded, filesFolded, full, toggle, show, showOnFail }
}
