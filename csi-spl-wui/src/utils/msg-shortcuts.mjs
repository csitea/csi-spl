// csi-spl-wui/src/utils/msg-shortcuts.mjs
//
// HUM-10 (t1 #spool-hub-devel topic ae2e5093): Shift + a letter runs a quick
// action on the SELECTED message, desktop only. Owner, verbatim: "shift seems
// good, as long as it does not interfere with other typical OS and browser
// options". So a shortcut never fires while the caret is in a text field, a
// menu or a dialog is open, or Ctrl / Cmd / Alt is also held (those chords
// belong to the browser and the OS), nor on a phone width.
//
// Each key runs the SAME handler as its right-click menu item, and only when
// that item would be offered for that message: shortcutItem() picks the item
// from msgMenuItems(), so the permission check is the menu's own. Reply,
// Copy text and Kind are phone-sheet items (the desktop has them on the row's
// own buttons), so the offer is the union of both menus.
// Shift + R is the exception (HUM-10 t1 4c5161e3): it opens that menu on the
// selected row instead of running an item. Reply stays on the phone sheet.
//
// Shift + B and Shift + U are not menu items either (HUM-10 t1 29c3b055):
// they move the selection from a reply in the topic pane (3rd panel) to its
// topic's row in the centre list (2nd panel) and back (listRowFor /
// replyBack); outside the pane, or with no such row, inside the same feed
// (parentJump / backJump).
//
// Shift + X (SPL-3344, HUM-10 t1 2a9e18c7) runs Make it a task: a blocker
// becomes a task in one step, only where Kind -> Task is offered.
//
// Shift + N (spec 155 B8, SPL-4578) runs Add to note: the note picker, only
// while the person's notes are on (the menu's `note` flag).
//
// Shift + C is Copy link and Shift + L opens Discussion loops… on a topic
// card (HUM-10 t1 127f600b, msg 9eaac5cd, SPL-6590): "the discussion loops
// should be accessible via the Shift + L, when the topic is selected, and
// the current Copy Links should be accessible via Shift + C, if the Shift + C
// is reserved for something else, it should be deprived from it". So Copy
// text (the phone sheet's) has no key; issue rows and Flow lines follow.
//
// Shift + F (SPL-7655, HUM-10 t1 1d86cdd8, msg 0e42a9f1; spec 186 7.1.9)
// runs Free up resources on a live topic card the viewer may archive, using
// topic-pause's gate so topic-free.mjs stays off the first screen.
//
// Shift + I (SPL-9179, HUM-10 t1 0ee43db4, msg fa4c4092; spec 081 FR-019)
// runs the AI action Re-incarnate discussion on a topic card, from the middle
// pane or from anywhere in that topic's right panel.
//
// ArrowUp / ArrowDown and j / k move the selection; Shift + ? lists the keys.
// The key map and the matching rules live here so node can test them; the
// listener is composables/useMsgShortcuts.ts.
import { msgMenuItems } from './msg-menu.mjs'
import { inTypingOrOverlay } from './msg-shortcuts-core.mjs'
import { typedByAuthor } from './typed-by.mjs'

// SPL-7606: the switch and the field check live in msg-shortcuts-core.mjs
// (first-screen code reads them there); named here too for every other importer.
export { inTypingOrOverlay, shortcutsOn } from './msg-shortcuts-core.mjs'

/**
 * The keys, in the order the help list shows them. `items` are the menu item
 * ids the key may run, first offered wins (Move or merge: one picker,
 * whichever the message offers; Delete: the topic's or the message's - both
 * confirm first).
 */
export const MSG_SHORTCUTS = Object.freeze([
  { key: 'H', items: ['hide-flow'], labelKey: 'feed.msg_menu.hide_flow' },
  { key: 'R', items: [], labelKey: 'feed.shortcuts.open_menu' },
  { key: 'E', items: ['edit'], labelKey: 'feed.msg_menu.edit' },
  { key: 'A', items: ['archive'], labelKey: 'feed.msg_menu.archive' },
  { key: 'O', items: ['open'], labelKey: 'feed.msg_menu.open' },
  { key: 'P', items: ['parent'], labelKey: 'feed.msg_menu.open_parent' },
  { key: 'B', items: [], labelKey: 'feed.shortcuts.to_parent' },
  { key: 'U', items: [], labelKey: 'feed.shortcuts.back_to_reply' },
  { key: 'C', items: ['copy'], labelKey: 'feed.msg_menu.copy_link' },
  { key: 'L', items: ['topic-loops'], labelKey: 'feed.msg_menu.topic_loops' },
  { key: 'F', items: ['topic-free'], labelKey: 'feed.shortcuts.free_up' },
  { key: 'I', items: ['ai-reincarnate'], labelKey: 'feed.msg_menu.ai.reincarnate' },
  { key: 'N', items: ['add-to-note'], labelKey: 'feed.msg_menu.add_to_note' },
  { key: 'K', items: ['kind'], labelKey: 'feed.msg_menu.kind' },
  { key: 'X', items: ['make-task'], labelKey: 'feed.msg_menu.make_task' },
  { key: 'T', items: ['promote-topic'], labelKey: 'feed.msg_menu.promote_topic' },
  { key: 'M', items: ['move-channel', 'move-topic', 'merge-topic'], labelKey: 'feed.shortcuts.move' },
  { key: 'D', items: ['delete-topic', 'delete'], labelKey: 'feed.msg_menu.delete' },
].map((s) => Object.freeze({ ...s, items: Object.freeze(s.items) })))

/**
 * The other keys the help list names (not message actions), and the plain keys
 * of the Issues page (useIssueKeys.ts). `keys` are one chord (⇧ then W) or the
 * keys that do the same; 'Ctrl' is drawn by keyCap. The unit test fails while
 * the help page names a key that has no row here (SPL-10438, spec 081 FR-011).
 */
export const NAV_SHORTCUTS = Object.freeze([
  { keys: ['Ctrl', 'K'], labelKey: 'palette.input_label' },
  { keys: ['/'], labelKey: 'feed.shortcuts.search' },
  /* utils/pane-focus.ts; l / h are utils/vim-nav.mjs's, as are g g and ⇧G */
  { keys: ['F6', '⇧F6', 'l', 'h'], labelKey: 'feed.shortcuts.next_pane' },
  { keys: ['↑', '↓', 'j', 'k'], labelKey: 'feed.shortcuts.step' },
  { keys: ['Home', 'End', 'g g', '⇧G'], labelKey: 'feed.shortcuts.first_last' },
  { keys: ['Enter'], labelKey: 'feed.msg_menu.open' },
  { keys: ['Space', '⇧Space', 'x'], labelKey: 'topic_select.select' },
  { keys: ['e'], labelKey: 'feed.edit.label' },
  { keys: ['Delete', 'Backspace'], labelKey: 'feed.msg_menu.delete' },
  { keys: ['Ctrl', 'Enter'], labelKey: 'composer.send' },
  { keys: ['⇧', 'Enter'], labelKey: 'notes.checklist_add' },
  { keys: ['Esc'], labelKey: 'feed.shortcuts.close' },
  /* SPL-2552: the rightmost pane's X (utils/pane-close.mjs, useGlobalKeys.ts) */
  { keys: ['⇧', 'W'], labelKey: 'feed.shortcuts.close_pane' },
  { keys: ['⇧', '?'], labelKey: 'feed.shortcuts.help' },
].map((s) => Object.freeze({ ...s, keys: Object.freeze(s.keys) })))

export const ISSUE_PAGE_SHORTCUTS = Object.freeze([
  { keys: ['c'], labelKey: 'issues.new' },
  { keys: ['↑', '↓', '←', '→', 'j', 'k'], labelKey: 'feed.shortcuts.move_cells' },
  { keys: ['Enter'], labelKey: 'issues_menu.open' },
  { keys: ['x'], labelKey: 'topic_select.select' },
  { keys: ['s'], labelKey: 'issues.field_status' },
  { keys: ['p'], labelKey: 'topic.priority.label' },
  { keys: ['a'], labelKey: 'issues.field_assignee' },
  { keys: ['l'], labelKey: 'issues.field_labels' },
  { keys: ['e'], labelKey: 'issues_menu.edit' },
  { keys: ['/'], labelKey: 'issues.comment_placeholder' },
].map((s) => Object.freeze({ ...s, keys: Object.freeze(s.keys) })))

/** What the help list draws for one key: a Mac's Ctrl chords are its Cmd ones. */
export function keyCap(key, platform = '') {
  return key === 'Ctrl' && /^(Mac|iP)/.test(String(platform || '')) ? '⌘' : key
}

const BY_ITEM = new Map(MSG_SHORTCUTS.flatMap((s) => s.items.map((id) => [id, s.key])))

/** The hint a menu item shows on its right ("⇧H"), '' when it has no key. */
export function shortcutHint(itemId) {
  const k = BY_ITEM.get(String(itemId || ''))
  return k ? `⇧${k}` : ''
}

/** The Latin letter a Shift + key press names, '' when none (layout-independent fallback on `code`). */
function letterOf(ev) {
  const key = String(ev.key || '')
  if (/^[A-Za-z]$/.test(key)) return key.toUpperCase()
  const m = /^Key([A-Z])$/.exec(String(ev.code || ''))
  return m ? m[1] : ''
}

/**
 * What one keydown means for the message feed.
 *
 * @param {{ key?: string, code?: string, shiftKey?: boolean, ctrlKey?: boolean, metaKey?: boolean,
 *           altKey?: boolean, isComposing?: boolean, repeat?: boolean, defaultPrevented?: boolean,
 *           target?: unknown } | null | undefined} ev
 * @param {{ enabled?: boolean, phone?: boolean, overlayOpen?: boolean }} [ctx]
 * @returns {{ type: 'action', key: string } | { type: 'step', step: 1 | -1 } | { type: 'help' } | null}
 */
export function shortcutFor(ev, { enabled = true, phone = false, overlayOpen = false } = {}) {
  if (!ev || !enabled || phone || overlayOpen) return null
  if (ev.isComposing || ev.defaultPrevented) return null
  if (ev.ctrlKey || ev.metaKey || ev.altKey) return null
  if (inTypingOrOverlay(ev.target)) return null
  const key = String(ev.key || '')
  if (key === '?') return { type: 'help' }
  if (!ev.shiftKey) {
    if (key === 'j' || key === 'ArrowDown') return { type: 'step', step: 1 }
    if (key === 'k' || key === 'ArrowUp') return { type: 'step', step: -1 }
    return null
  }
  if (ev.repeat) return null
  const letter = letterOf(ev)
  return letter && MSG_SHORTCUTS.some((s) => s.key === letter) ? { type: 'action', key: letter } : null
}

/**
 * The ids of every menu item offered for a message with these menu flags
 * (MessageMenu's props), enabled ones only: the desktop menu and the phone
 * sheet together.
 *
 * @param {Parameters<typeof msgMenuItems>[0] & { reincarnate?: boolean }} flags
 * @returns {Set<string>}
 */
export function offeredItems(flags) {
  const f = flags && typeof flags === 'object' ? flags : {}
  const ids = new Set()
  for (const touch of [false, true]) {
    for (const it of msgMenuItems({ ...f, touch })) if (!it.disabled) ids.add(it.id)
  }
  /* SPL-7655 (spec 186 7.1.9): Free up resources shares topic-pause's exact gate
     (desktop live allowed topic card) without pulling topic-free.mjs into core. */
  if (ids.has('topic-pause')) ids.add('topic-free')
  /* SPL-9179: the AI actions group is the lazy menu's own (msg-ai-actions.mjs); the card says it (canReincarnate) */
  if (f.reincarnate) ids.add('ai-reincarnate')
  return ids
}

/**
 * SPL-9179: would `msg`'s menu offer Re-incarnate discussion? The rule of
 * msg-ai-actions.mjs aiMenuItems for a stored topic card, said here because
 * that module stays off the first screen; msg-shortcuts.test.mjs holds the
 * two equal.
 * @param {unknown} msg
 */
export function canReincarnate(msg) {
  const m = msg && typeof msg === 'object' ? /** @type {Record<string, any>} */ (msg) : null
  return Boolean(m && !m.pending && Number(m.is_parent) === 1 && m.msg_id && (m.task_id || m.parent_task_id) && typedByAuthor(m).id)
}

/**
 * The menu item a Shift + `key` runs on a message offering `offered`, '' when
 * that message's menu would not show it (then nothing happens).
 *
 * @param {string} key
 * @param {Set<string> | string[]} offered
 */
export function shortcutItem(key, offered) {
  const s = MSG_SHORTCUTS.find((x) => x.key === String(key || '').toUpperCase())
  if (!s) return ''
  const has = offered instanceof Set ? (id) => offered.has(id) : (id) => Array.from(offered || []).includes(id)
  return s.items.find(has) || ''
}

/**
 * @typedef {{ id: string, task: string, opener: boolean, ts?: string }} FeedRow
 * One card of a feed, in feed order: its msg_id, its task_id, whether it is
 * a level-1 line (is_parent not 0) and its timestamp.
 */

/** The topic's first message among `rows`: the earliest level-1 row of `task` ('' when none is held). */
function openerIn(rows, task) {
  let best = null
  for (const r of rows) {
    if (!r || !r.opener || r.task !== task) continue
    if (!best || String(r.ts || '') < String(best.ts || '')) best = r
  }
  return best ? best.id : ''
}

/**
 * Shift + B (HUM-10 t1 29c3b055): from a reply, the id of its topic's first
 * message. `fallbackId` is that opener's id when the feed does not hold it
 * (an old topic, paged out): the caller then reads it in the way a message
 * link does. null = nothing to do (the selected row is the opener, or has no
 * topic).
 *
 * @param {FeedRow[]} rows
 * @param {string} fromId
 * @param {string} [fallbackId]
 * @returns {{ parent: string, held: boolean } | null}
 */
export function parentJump(rows, fromId, fallbackId = '') {
  const list = Array.isArray(rows) ? rows : []
  const from = list.find((r) => r && r.id === fromId)
  if (!from || !from.task) return null
  const held = openerIn(list, from.task)
  if (held) return held === from.id ? null : { parent: held, held: true }
  /* no level-1 row held: a row that is one itself is taken as the opener */
  if (from.opener) return null
  const want = String(fallbackId || '')
  return want && want !== from.id ? { parent: want, held: false } : null
}

/**
 * Shift + U, the way back: from a topic's first message, the reply Shift + B
 * left (`memo`, while it names this opener), else the topic's latest reply
 * in the feed. '' = nothing to do (not an opener, or no reply).
 *
 * @param {FeedRow[]} rows
 * @param {string} fromId
 * @param {{ parent: string, reply: string } | null} [memo]
 * @returns {string}
 */
export function backJump(rows, fromId, memo = null) {
  const list = Array.isArray(rows) ? rows : []
  const from = list.find((r) => r && r.id === fromId)
  if (!from || !from.task || openerIn(list, from.task) !== from.id) return ''
  if (memo && memo.parent === from.id && memo.reply && memo.reply !== from.id) return String(memo.reply)
  let latest = null
  for (const r of list) {
    if (!r || r.task !== from.task || r.id === from.id) continue
    if (!latest || String(r.ts || '') >= String(latest.ts || '')) latest = r
  }
  return latest ? latest.id : ''
}

/**
 * @typedef {{ key: string, task: string }} ListRow
 * One row of the centre list (the 2nd panel): a message card (key = its
 * msg_id) or, in the topic view, a topic row (key = its task id).
 */

/**
 * Shift + B, corrected (HUM-10 t1 29c3b055): "it should select the topics
 * first msg, but in the 2nd panel". From a reply in the topic pane (the 3rd
 * panel) the target is the topic's own row in the centre list: the row whose
 * key is the topic (a #lobby message is the root of its own topic), else one
 * whose task is. '' = the list does not hold it.
 *
 * @param {ListRow[]} rows
 * @param {string} topic the reply's task id
 * @returns {string}
 */
export function listRowFor(rows, topic) {
  const list = Array.isArray(rows) ? rows : []
  const id = String(topic || '')
  if (!id) return ''
  const hit = list.find((r) => r && r.key === id) || list.find((r) => r && r.task === id)
  return hit ? hit.key : ''
}

/**
 * Shift + U from that centre row: back to the reply in the topic pane that
 * Shift + B left (`memo`, while it names this topic and the pane still holds
 * it), else the topic's latest reply there. '' = nothing to do.
 *
 * @param {FeedRow[]} paneRows
 * @param {string} topic
 * @param {{ topic: string, reply: string } | null} [memo]
 * @returns {string}
 */
export function replyBack(paneRows, topic, memo = null) {
  const list = Array.isArray(paneRows) ? paneRows : []
  const id = String(topic || '')
  if (!id) return ''
  if (memo && memo.topic === id && list.some((r) => r && r.id === memo.reply)) return String(memo.reply)
  const opener = openerIn(list, id)
  let latest = null
  for (const r of list) {
    if (!r || r.task !== id || r.id === opener || r.id === id) continue
    if (!latest || String(r.ts || '') >= String(latest.ts || '')) latest = r
  }
  return latest ? latest.id : ''
}

/**
 * One markdown table cell: the backslash is escaped before the pipe, so a
 * label ending in a backslash cannot cancel the pipe's escape and split the
 * row (CodeQL js/incomplete-sanitization, security round 1 row 9).
 *
 * @param {unknown} text
 * @returns {string}
 */
export function mdCell(text) {
  return String(text ?? '').replace(/\\/g, '\\\\').replace(/\|/g, '\\|')
}

/**
 * The "Message shortcuts" section of doc/help/keyboard-shortcuts.md.
 * The rows are MSG_SHORTCUTS, so the page cannot name a key the app does
 * not have, or miss one it does. `label(labelKey)` is the English action
 * name (the help pages are English). The unit test fails while the page
 * and this text disagree.
 *
 * @param {(labelKey: string) => string} label
 * @returns {string}
 */
export function messageShortcutsSection(label) {
  const name = typeof label === 'function' ? label : () => ''
  const rows = MSG_SHORTCUTS.map((s) => {
    const action = mdCell(name(s.labelKey))
    return `| **\`Shift + ${s.key}\`** | Selected message, desktop | ${action} |`
  })
  return [
    '## 7. Message shortcuts',
    '',
    'These keys act on the **selected message**. They work on a desktop. Turn them off under **Settings → Behaviour → Keyboard shortcuts**; while that setting is off, the keys do nothing.',
    '',
    '| Shortcut | Context | Action |',
    '|---|---|---|',
    ...rows,
  ].join('\n')
}

/**
 * HUM-10 (owner, t1 aedca86a, d8f61702): "the same shortcuts should work as
 * well. Shift+A should do archive". The selected issue row takes the message
 * keys for the same actions; each runs the issue menu's item (IssueRowMenu),
 * and only when that menu offers it for the row. Shift + K is KindKeyHost's
 * (the issue's opening message), listed here for the help only. Shift + H
 * (Hide from flow) has no issue counterpart: no hide action exists for an
 * issue, so the key does nothing on a row.
 */
export const ISSUE_SHORTCUTS = Object.freeze([
  { key: 'R', item: '', labelKey: 'feed.shortcuts.open_menu' },
  { key: 'E', item: 'edit', labelKey: 'issues_menu.edit' },
  { key: 'A', item: 'archive', labelKey: 'issues_menu.archive' },
  { key: 'O', item: 'open', labelKey: 'issues_menu.open' },
  { key: 'P', item: 'parent', labelKey: 'issues_menu.open_parent' },
  { key: 'C', item: 'copy', labelKey: 'issues_menu.copy_link' },
  { key: 'K', item: 'kind', labelKey: 'feed.msg_menu.kind' },
  { key: 'M', item: 'move', labelKey: 'issues_menu.move' },
  { key: 'D', item: 'delete', labelKey: 'issues_menu.delete' },
].map((s) => Object.freeze(s)))

/** The issue menu item's hint ("⇧A"), '' when it has no key. */
export function issueShortcutHint(itemId) {
  const id = String(itemId || '')
  const s = id ? ISSUE_SHORTCUTS.find((x) => x.item === id) : null
  return s ? `⇧${s.key}` : ''
}

/**
 * What one keydown means on the Issues list: Shift + a mapped letter, or
 * Shift + ? for the help. The same guards as shortcutFor (no modifier chord,
 * not while typing or over a menu / dialog, desktop only). Shift + K is left
 * to KindKeyHost.
 *
 * @returns {{ type: 'action', key: string } | { type: 'help' } | null}
 */
export function issueShortcutFor(ev, { enabled = true, phone = false } = {}) {
  if (!ev || !enabled || phone) return null
  if (ev.isComposing || ev.defaultPrevented || ev.repeat) return null
  if (ev.ctrlKey || ev.metaKey || ev.altKey) return null
  if (inTypingOrOverlay(ev.target)) return null
  if (String(ev.key || '') === '?') return { type: 'help' }
  if (!ev.shiftKey) return null
  const letter = letterOf(ev)
  if (!letter || letter === 'K') return null
  return ISSUE_SHORTCUTS.some((s) => s.key === letter) ? { type: 'action', key: letter } : null
}

/** The issue menu item Shift + `key` runs, '' when the row's menu does not offer it (R opens the menu: '' too). */
export function issueShortcutItem(key, offered) {
  const s = ISSUE_SHORTCUTS.find((x) => x.key === String(key || '').toUpperCase())
  if (!s || !s.item) return ''
  const has = offered instanceof Set ? offered.has(s.item) : Array.from(offered || []).includes(s.item)
  return has ? s.item : ''
}

/**
 * The "Issue row shortcuts" section of doc/help/keyboard-shortcuts.md, from
 * ISSUE_SHORTCUTS (the same contract as messageShortcutsSection).
 *
 * @param {(labelKey: string) => string} label
 * @returns {string}
 */
export function issueShortcutsSection(label) {
  const name = typeof label === 'function' ? label : () => ''
  const rows = ISSUE_SHORTCUTS.map((s) => {
    const action = mdCell(name(s.labelKey))
    return `| **\`Shift + ${s.key}\`** | Selected issue row, desktop | ${action} |`
  })
  return [
    '## 10. Issue row shortcuts',
    '',
    'On the **Issues** list these keys act on the **selected issue row**, the same keys the messages use for the same actions. Each runs the row\'s right-click menu item, and only when that menu offers it. They work on a desktop and follow **Settings → Behaviour → Keyboard shortcuts**. On a phone, swipe an issue card **left** to archive it (after a confirm) and **right** to open its menu, the same as a message card; a long press opens the menu too.',
    '',
    '| Shortcut | Context | Action |',
    '|---|---|---|',
    ...rows,
  ].join('\n')
}

/**
 * Spec 130 L2a, HUM-10 (owner, t1 1cde1dd4, f9300a98): "to the flow items,
 * the same shortcuts should apply as for the channels' communications", and
 * (f4b6977e) every Flow line has its right-click menu: "Open discussion,
 * Open issue, Open release lo[g], whatever there might be". ONE table for
 * both: each row is a menu entry of a folded Flow line (FlowList.vue), and
 * `key` is the message key of the same meaning, '' for an entry the message
 * keys have no letter for. A line offers a row by flow-fold.mjs
 * flowLineOffered; Shift + a key runs the first offered row with that key
 * (Shift + O: Open discussion on a topic line, Open release log on a release
 * line). Shift + R opens the menu, Shift + K stays KindKeyHost's (the line's
 * newest message). The message keys with no meaning on a folded line (it
 * folds a topic's day, not one message): H (hide one message), E (edit),
 * A (archive: a topic card's author or an admin only), P / B / U (thread
 * jumps), T (promote), M (move), D (delete), L (Discussion loops: a topic
 * card's). Copy text has no key (SPL-6590).
 */
export const FLOW_LINE_ACTIONS = Object.freeze([
  /* SPL-6781 (owner t1 4e4dc104 msgs 74ab7b3a, 22c8a872): Shift+O opens a topic
     line in its place, as the card menu's Open in channels view does (a DM
     line's menu names it Open in direct msg view, flow-fold.mjs flowLinePlace) */
  { id: 'place', key: 'O', icon: 'parent', labelKey: 'feed.msg_menu.open_in_channels' },
  { id: 'open', key: '', icon: 'messages', labelKey: 'flow.menu.open_discussion' },
  { id: 'issue', key: '', icon: 'issues', labelKey: 'flow.menu.open_issue' },
  { id: 'release', key: 'O', icon: 'tag', labelKey: 'flow.menu.open_release' },
  { id: 'copy', key: 'C', icon: 'copy', labelKey: 'feed.msg_menu.copy_link' },
  { id: 'copy-text', key: '', icon: 'copy', labelKey: 'feed.msg_menu.copy_text' },
  { id: 'read', key: '', icon: 'check', labelKey: 'flow.menu.mark_read' },
].map((s) => Object.freeze(s)))

/** The keys the Flow line help lists: Shift + R (the menu), every keyed action, Shift + K. */
export const FLOW_SHORTCUTS = Object.freeze([
  Object.freeze({ key: 'R', labelKey: 'feed.shortcuts.open_menu' }),
  ...FLOW_LINE_ACTIONS.filter((a) => a.key).map((a) => Object.freeze({ key: a.key, labelKey: a.labelKey })),
  Object.freeze({ key: 'K', labelKey: 'feed.msg_menu.kind' }),
])

/** The Flow line menu entry's hint ("⇧C"), '' when it has no key. */
export function flowShortcutHint(itemId) {
  const a = FLOW_LINE_ACTIONS.find((x) => x.id === String(itemId || ''))
  return a && a.key ? `⇧${a.key}` : ''
}

/**
 * What one keydown on the Flow list means: Shift + a Flow key (R included),
 * or Shift + ? for the help. The message guards (shortcutFor): no modifier
 * chord, not while typing or over a menu / dialog, desktop only, no repeat.
 * Shift + K is left to KindKeyHost; the arrows are the list's own walk.
 *
 * @returns {{ type: 'action', key: string } | { type: 'help' } | null}
 */
export function flowShortcutFor(ev, { enabled = true, phone = false } = {}) {
  if (!ev || !enabled || phone) return null
  if (ev.isComposing || ev.defaultPrevented || ev.repeat) return null
  if (ev.ctrlKey || ev.metaKey || ev.altKey) return null
  /* the Flow list is itself a listbox (SideHitList): the guard reads from its parent */
  const t = ev.target
  const from = t && typeof t.closest === 'function' && t.getAttribute?.('role') === 'listbox' ? t.parentElement : t
  if (inTypingOrOverlay(from)) return null
  if (String(ev.key || '') === '?') return { type: 'help' }
  if (!ev.shiftKey) return null
  const letter = letterOf(ev)
  if (!letter || letter === 'K') return null
  return FLOW_SHORTCUTS.some((s) => s.key === letter) ? { type: 'action', key: letter } : null
}

/** The action Shift + `key` runs on a line offering `offered`, '' when none (R opens the menu: '' too). */
export function flowShortcutItem(key, offered) {
  const k = String(key || '').toUpperCase()
  const has = offered instanceof Set ? (id) => offered.has(id) : (id) => Array.from(offered || []).includes(id)
  const a = k ? FLOW_LINE_ACTIONS.find((x) => x.key === k && has(x.id)) : null
  return a ? a.id : ''
}

/**
 * The "Flow line shortcuts" section of doc/help/keyboard-shortcuts.md, from
 * FLOW_SHORTCUTS (the same contract as messageShortcutsSection).
 *
 * @param {(labelKey: string) => string} label
 * @returns {string}
 */
export function flowShortcutsSection(label) {
  const name = typeof label === 'function' ? label : () => ''
  const rows = FLOW_SHORTCUTS.map((s) => {
    const action = mdCell(name(s.labelKey))
    return `| **\`Shift + ${s.key}\`** | Selected Flow line, desktop | ${action} |`
  })
  return [
    '## 11. Flow line shortcuts',
    '',
    'In the **Flow** list these keys act on the **selected line**, the same keys the messages use for the same actions. A line folds one topic\'s day (or one day of releases), so the keys that change one message (edit, archive, move, delete, the thread jumps) do nothing there. **Shift + O** and **Enter** open a topic line in its place, as a message card\'s **Open in channels view** does: the left panel switches to Channels (or Direct messages) with the channel selected, the topic and the message selected; on a release line Shift + O opens the release log. Right-click a line for its menu (on a phone, a long press or the line\'s **≡** menu button): Open in channels view (Open in direct msg view on a direct message line), Open discussion, Open issue when the topic has one, Open release log, Copy link, Copy text and Mark read. They follow **Settings → Behaviour → Keyboard shortcuts**.',
    '',
    '| Shortcut | Context | Action |',
    '|---|---|---|',
    ...rows,
  ].join('\n')
}
