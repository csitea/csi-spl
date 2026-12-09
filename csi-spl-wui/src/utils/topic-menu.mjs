// csi-spl-wui/src/utils/topic-menu.mjs
//
// CLE-77891 (HUM-24, csitea topic af0ffb8c): every topic card's menu has the
// same shape. "On some topics the menu has only three options, on others more"
// - a member on someone else's topic saw Open / Copy link / Archive, the
// starter saw Edit, Move, Merge, Archive and Delete too. The hub's rules stay
// as they are (edit.go, message_move.go, topic_merge.go, topic_archive.go: the
// author, the tenant owner or an admin; archive per the workspace setting), so
// an entry the viewer may not use is SHOWN DISABLED with the reason, never
// hidden. Pure: the Node tests import it.
//
// topicMenuLocks answers, per entry, '' (allowed, or not this menu's to show)
// or the i18n key of the reason it is disabled. utils/msg-menu.mjs
// msgMenuItems({ locks }) draws a locked entry disabled with that reason.
//
// Spec 196 3.2 (row T6): "Edit tags" follows the same shape. Any member who
// can read a channel topic may tag it (poll e659ae15 A), so its one reason is
// the place: a DM, the lobby, an issue discussion or an archived topic
// (`feed.msg_menu.why.tags_place`). The caller passes `tagsEditable`, the
// answer of utils/topic-tags.ts mayEditTopicTags (a .ts module this pure
// .mjs, imported by the Node tests, cannot load itself).

import { isTopicCard, mayArchiveTopic, mayChangeTopic, TOPIC_ADMIN_ROLES } from './topic-archive.mjs'
import { isMovableTopic, mayMoveTopic } from './move.mjs'

const WHY = 'feed.msg_menu.why.'

/** A demo visitor (role demo_user, also read in the role set; utils/topic-tags.ts isDemoVisitor, which this pure .mjs cannot import). */
function isDemoViewer(me) {
  if (!me || typeof me !== 'object') return false
  return me.role === 'demo_user' || (Array.isArray(me.roles) && me.roles.includes('demo_user'))
}

/** The tenant owner or an admin (`me` is utils/access.mjs normalizeMe). */
function isModerator(me) {
  if (!me || typeof me !== 'object') return false
  return me.tenantOwner === true || TOPIC_ADMIN_ROLES.includes(String(me.role || ''))
}

/**
 * Why each topic-card entry is disabled for this viewer ('' = not locked).
 * `editable` is the caller's canEdit(msg) answer (utils/msg-edit.mjs, the
 * hub's edit rule), so Edit is locked exactly when the editor would refuse.
 *
 * @param {unknown} msg the topic card
 * @param {string} viewerId
 * @param {{ role?: string | null, roles?: string[] | null, tenantOwner?: boolean, topicArchivePolicy?: string } | null} me
 * @param {{ editable?: boolean, lobbyTaskId?: string, tagsEditable?: boolean }} [opts]
 * @returns {{ edit: string, move: string, merge: string, archive: string, delete: string, loops: string, tags: string }}
 */
export function topicMenuLocks(msg, viewerId, me, { editable = false, lobbyTaskId = '', tagsEditable = false } = {}) {
  const none = { edit: '', move: '', merge: '', archive: '', delete: '', loops: '', tags: '' }
  if (!isTopicCard(msg)) return none
  const m = /** @type {Record<string, unknown>} */ (msg)
  const out = { ...none }
  if (!editable) {
    /* a moderator may edit any HUMAN message: what is left is an agent's */
    out.edit = isModerator(me) ? WHY + 'edit_agent' : WHY + 'edit'
  }
  /* a topic-list stand-in (topic_row) is not a message: no Move entries at all */
  if (!m.topic_row && !mayMoveTopic(m, viewerId, me, lobbyTaskId)) {
    const place = isMovableTopic(m, lobbyTaskId) ? '' : WHY + 'move_place'
    out.move = place || WHY + 'move'
    out.merge = place || WHY + 'merge'
  }
  if (!mayArchiveTopic(m, viewerId, me)) {
    const policy = me && typeof me === 'object' ? me.topicArchivePolicy : ''
    out.archive = policy === 'admins' ? WHY + 'archive_admins' : WHY + 'archive_starter'
    /* spec 182 answer 5 A: Discussion loops follow the same setting */
    out.loops = policy === 'admins' ? WHY + 'loops_admins' : WHY + 'loops_starter'
  }
  if (!mayChangeTopic(m, viewerId, me)) out.delete = WHY + 'delete'
  /* spec 196 T6: no author or role reason (e659ae15 A), only the place.
     SPL-7359 (3.2): a demo visitor is not offered Edit tags at all, so no
     lock (a lock would list it disabled with a false place reason, and on a
     phone put it in Open's slot). */
  if (!tagsEditable && !isDemoViewer(me)) out.tags = WHY + 'tags_place'
  return out
}

/**
 * The flags a clickable channel card passes to its menu (LiveFeed
 * open-button + clickable, MessageCard's topicMenu). The topic list on /t
 * passes these to the same MessageMenu, so the row does not keep a second
 * item list.
 *
 * "Open in channels view" / "Open in direct msg view" is a thread line's
 * item: MessageCard showParent is only when the row is not clickable. A
 * channel card does not show it, so neither does this.
 *
 * @param {unknown} msg the topic's opening card
 * @param {string} viewerId
 * @param {{ role?: string | null, tenantOwner?: boolean, topicArchivePolicy?: string } | null} me
 * @param {{ editable?: boolean, lobbyTaskId?: string, tagsEditable?: boolean }} [opts]
 */
export function topicCardMenuOpts(msg, viewerId, me, { editable = false, lobbyTaskId = '', tagsEditable = false } = {}) {
  const canEdit = Boolean(editable)
  const move = mayMoveTopic(msg, viewerId, me, lobbyTaskId)
  return {
    editable: canEdit,
    parent: false,
    topicArchive: mayArchiveTopic(msg, viewerId, me),
    topicDelete: mayChangeTopic(msg, viewerId, me),
    loops: mayArchiveTopic(msg, viewerId, me),
    moveChannel: move,
    mergeTopic: move,
    editTags: Boolean(tagsEditable),
    locks: topicMenuLocks(msg, viewerId, me, { editable: canEdit, lobbyTaskId, tagsEditable }),
  }
}
