// csi-spl-wui/src/utils/msg-shortcuts-core.mjs
//
// SPL-7606 (spec 027, lazy-load study Batch 1 C3): the two checks first-screen
// code needs from the message shortcuts, without their key map. The layout's
// global keys (useGlobalKeys.ts) and the vim keys (vim-nav.mjs) only ask
// whether the switch is on and whether the caret is in a field or a menu;
// importing them from msg-shortcuts.mjs pulled that file, msg-menu.mjs,
// topic-open.mjs and topic-pause.mjs into every first download.
// msg-shortcuts.mjs re-exports both, so its other importers keep working.

/** The `keyboard_shortcuts` session claim: only a literal false turns them off (null = never picked = on). */
export function shortcutsOn(claim) {
  return claim !== false
}

const TYPING = 'input, textarea, select, [contenteditable=""], [contenteditable="true"], [contenteditable="plaintext-only"], [role="textbox"], [role="combobox"]'
const OVERLAY = '[role="menu"], [role="dialog"], [role="alertdialog"], [role="listbox"], dialog'

/** Is the caret in a text field (or inside an open menu / dialog)? */
export function inTypingOrOverlay(el) {
  if (!el || typeof el.closest !== 'function') return false
  if (el.isContentEditable) return true
  return Boolean(el.closest(TYPING) || el.closest(OVERLAY))
}
