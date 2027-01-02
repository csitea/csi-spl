/**
 * Gmail / GitHub `/` shortcut: focus the top Omnibox without inserting `/`.
 *
 * Pure helpers so the key policy is unit-tested without Vue. The TopBar
 * listener calls slashFocusAction and then focuses / restores.
 *
 * `/` is ignored while typing (input/textarea/select/contenteditable/
 * role=textbox|searchbox|combobox), with Ctrl/Cmd/Alt, inside an open
 * aria-modal dialog, on a phone (≤ MOBILE_MAX, the Omnibox is folded),
 * or when the Omnibox textarea already has the focus (so `/search` and
 * a literal slash still type). Escape after a `/` jump blurs and
 * returns focus to the previous element; pickers and the ``` composer
 * keep their own Escape.
 *
 * SPL-10412: in the open issue's dialog the same rules lead to its Comment
 * field (useIssueKeys.ts): `opts.dialog` is that dialog, `omniboxRoot` the
 * field's box. Another dialog or a pop-up over the issue still ignores `/`.
 */
import { MOBILE_STACK_MAX_PX } from './mobile-stack.mjs'
/* SPL-990: the Omnibox folds at 820 px now, with the mobile layout */
export const MOBILE_MAX = MOBILE_STACK_MAX_PX

const NON_TEXT_INPUT = new Set([
  'button', 'checkbox', 'radio', 'file', 'reset', 'submit', 'image', 'hidden', 'range', 'color',
])

function asElement(node) {
  if (!node) return null
  if (node.nodeType === 3) return node.parentElement || null
  return node
}

/** True when el is a place the reader is typing, so `/` must insert. */
export function isTypingTarget(el) {
  const node = asElement(el)
  if (!node || !node.tagName) return false
  const tag = String(node.tagName).toUpperCase()
  if (tag === 'TEXTAREA' || tag === 'SELECT') return true
  if (tag === 'INPUT') {
    const type = String(node.type || 'text').toLowerCase()
    return !NON_TEXT_INPUT.has(type)
  }
  if (node.isContentEditable) return true
  const role = typeof node.getAttribute === 'function' ? (node.getAttribute('role') || '') : (node.role || '')
  if (role === 'textbox' || role === 'searchbox' || role === 'combobox') return true
  if (typeof node.closest === 'function') {
    const host = node.closest('[contenteditable="true"], [contenteditable=""]')
    if (host) return true
  }
  return false
}

/* what may be open over a dialog without being one: menus and pickers */
const POPUPS = '.point-menu, .kind-picker, .emoji-picker, .issues-menu, [data-test=deadline-picker]'

/** True when root contains an open aria-modal dialog; with `own`, anything open over that one. */
export function isOpenModal(root, own = null) {
  if (!root || typeof root.querySelector !== 'function') return false
  if (own) return Boolean(root.querySelector(POPUPS)) || [...root.querySelectorAll('[aria-modal="true"]')].some((d) => d !== own)
  return Boolean(root.querySelector('[aria-modal="true"], [role="dialog"][aria-modal="true"]'))
}

/** True when width is a finite number at or under the phone fold. */
export function isMobileViewport(width, max = MOBILE_MAX) {
  if (typeof width !== 'number' || !Number.isFinite(width)) return false
  return width <= max
}

/** True when the event target is the Omnibox textarea, or inside it. */
export function eventInOmnibox(target, omniboxRoot) {
  if (!omniboxRoot || !target) return false
  const ta = typeof omniboxRoot.querySelector === 'function' ? omniboxRoot.querySelector('textarea') : null
  if (!ta) return false
  const node = asElement(target)
  if (!node) return false
  if (node === ta) return true
  return typeof ta.contains === 'function' && ta.contains(node)
}

/**
 * @returns {'focus' | 'restore' | 'ignore'}
 */
export function slashFocusAction(ev, ctx = {}) {
  if (!ev || ev.defaultPrevented || ev.isComposing || ev.repeat) return 'ignore'
  const key = ev.key
  if (key === 'Escape') {
    if (ctx.inOmnibox && ctx.hasRestore && !ctx.pickerOpen && !ctx.inCode) return 'restore'
    return 'ignore'
  }
  if (key !== '/') return 'ignore'
  if (ev.ctrlKey || ev.metaKey || ev.altKey) return 'ignore'
  if (ctx.isMobile) return 'ignore'
  if (ctx.inModal) return 'ignore'
  if (ctx.inOmnibox) return 'ignore'
  if (ctx.inTypingTarget) return 'ignore'
  return 'focus'
}

/**
 * Flags slashFocusAction reads: typing, modal, phone, omnibox,
 * picker, code fence, and whether Escape has somewhere to return.
 */
export function slashFocusContext(ev, opts = {}) {
  const root = opts.omniboxRoot || null
  const target = ev && ev.target
  const ta = root && typeof root.querySelector === 'function' ? root.querySelector('textarea') : null
  const inCode = Boolean(ta && ta.classList && ta.classList.contains('in-code'))
  const pickerOpen = Boolean(root && typeof root.querySelector === 'function' && root.querySelector('[role="listbox"]'))
  return {
    inOmnibox: eventInOmnibox(target, root),
    inTypingTarget: isTypingTarget(target),
    inModal: isOpenModal(opts.document, opts.dialog),
    isMobile: isMobileViewport(opts.viewportWidth),
    pickerOpen,
    inCode,
    hasRestore: Boolean(opts.hasRestore),
  }
}
