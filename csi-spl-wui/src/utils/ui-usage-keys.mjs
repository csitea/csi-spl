// csi-spl-wui/src/utils/ui-usage-keys.mjs
//
// The usage counter's allow-list (SPL-7607, spec 027 lazy-load study row L0).
// The hub stores ONLY these keys (store.UIFeatureKeys in
// csi-spl-api/src/go/spool-hub-api/internal/store/ui_feature_counts.go);
// tests/unit/ui-usage-counter.test.mjs holds the two lists equal.
//
// A key names a part of the UI, never a user, a topic, a message or a URL.
// The counter learns what was opened from markers the templates already
// carry (data-testid / data-test on the trigger), so no first-screen
// component changes to be counted: UI_MARKS maps a marker to its key.
// Loaded only by ui-usage-counter.mjs, after load and in an idle slot.

/** route:<seg> for these first path segments; any other segment is route:other. */
const ROUTE_SEGS = Object.freeze({
  '': 'home', lobby: 'lobby', login: 'login', channel: 'channel', dm: 'dm', t: 'topic',
  issues: 'issues', calendar: 'calendar', notes: 'notes', roadmap: 'roadmap', search: 'search',
  settings: 'settings', 'tenant-settings': 'tenant_settings', monitoring: 'monitoring',
  reporting: 'reporting', expenses: 'expenses', users: 'users', people: 'people',
  archive: 'archive', events: 'events', docs: 'docs', workspace: 'workspace', help: 'help',
  releases: 'releases', agents: 'agents', boxes: 'boxes', goals: 'goals', blog: 'blog',
  tag: 'tag', checkout: 'checkout',
})

/** data-testid / data-test value of a clicked trigger -> its key. */
export const UI_MARKS = Object.freeze({
  'create-channel': 'dialog:channel_create',
  'hours-timer-open': 'dialog:hours_timer',
  'users-invite-open': 'dialog:users_invite',
  'operator-create-open': 'dialog:operator_create',
  'top-bar-logo': 'dialog:logo',
  'user-menu-trigger': 'panel:user_menu',
  'sidebar-row-menu': 'panel:sidebar_row_menu',
  'msg-menu-btn': 'panel:msg_menu',
  'msg-emoji-btn': 'panel:emoji_picker',
  'top-bar-search': 'panel:search',
  'search-syntax-help': 'panel:search_syntax_help',
  'theme-picker': 'panel:theme_picker',
  'operator-console-open': 'panel:operator_console',
  'debug-panel-toggle': 'panel:debug',
  'status-open': 'panel:status_picker',
  'help-open': 'panel:help',
  'tenant-switcher': 'panel:tenant_switcher',
  'top-bar-tenant-name': 'panel:tenant_sheet',
  'msg-shortcuts-help': 'panel:shortcuts_help',
  'flow-shortcuts-help': 'panel:shortcuts_help',
  'issue-shortcuts-help': 'panel:shortcuts_help',
  'sidebar-panel-channels': 'panel:sidebar_channels',
  'sidebar-panel-dm': 'panel:sidebar_dm',
  'sidebar-panel-flow': 'panel:sidebar_flow',
  'sidebar-panel-issues': 'panel:sidebar_issues',
  'sidebar-panel-people': 'panel:sidebar_people',
  'qto-open': 'panel:qto',
  'notes-open': 'panel:notes',
  'channel-move': 'action:channel_move',
  'topic-pause-btn': 'action:topic_pause',
  'topic-tag-add-btn': 'action:topic_tag_add',
  'move-handle': 'action:drag_move',
  'md-block-toggle': 'action:md_block_toggle',
  'code-open': 'action:code_open',
  'topic-delete-archive': 'action:topic_archive',
  'user-menu-signout': 'action:sign_out',
  send: 'composer:send',
  attach: 'composer:attach',
})

/** Keys counted by other events than a marked click. */
export const UI_KEY_DRAG = 'action:drag_move'
export const UI_KEY_MENTION = 'composer:mention'

/** Every key the counter may send: the hub's allow-list. */
export const UI_FEATURE_KEYS = Object.freeze([...new Set([
  ...Object.values(ROUTE_SEGS).map((s) => 'route:' + s), 'route:other',
  ...Object.values(UI_MARKS), UI_KEY_DRAG, UI_KEY_MENTION,
])].sort())

const LOCALE_SEG = /^[a-z]{2}(?:-[a-z0-9]{2,4})?$/i

/**
 * The route key of a pathname: its first segment, after a locale prefix
 * (/fi/calendar is route:calendar). Only the segment's NAME is read, never
 * an id that follows it.
 * @param {string} path
 * @returns {string}
 */
export function uiRouteKey(path) {
  const segs = String(path || '/').split(/[?#]/)[0].split('/').filter(Boolean)
  let seg = segs[0] || ''
  if (!(seg in ROUTE_SEGS) && LOCALE_SEG.test(seg)) seg = segs[1] || ''
  return 'route:' + (Object.hasOwn(ROUTE_SEGS, seg) ? ROUTE_SEGS[seg] : 'other')
}
