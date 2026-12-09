// SPL-7606 (spec 027, lazy-load study Batch 1 C3): whether the Shift + ? list
// of keys (MsgShortcutsHelp in the layout) is open. Its own file, so the
// layout holds the flag without importing the shortcut listener
// (useMsgShortcuts.ts) and its key map into the first download; that listener
// sets it on Shift + ?.

const helpOpen = ref(false)

/** The Shift + ? list's open flag, one for the whole app. */
export function useMsgShortcutsHelp() {
  return helpOpen
}
