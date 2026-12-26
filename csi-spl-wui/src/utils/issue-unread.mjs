/**
 * SPL-9453 (owner HUM-10, t1 9ae1bc6e: "the issues discussions must not
 * present every new msg as unread, but only those which are tagging directly
 * the person to answer something"): in #issues a message can be unread only
 * for a reader its text tags, "@<their id>". A comment that names nobody, a
 * tag of someone else or of a group, a line only addressed to them and an
 * agent's status line never count. Every other channel and the DMs count all.
 *
 * The numbers (row, rail, tab title, card) are the hub's `ch:issues` and
 * `t:<task_id>` Flow keys, which hold the same rule (store flowKeyedSQL), so
 * they agree after a reload and on every device; here is the open
 * discussion's "new" line, its jump and its unread-first order.
 */
import { mentionedIds } from './notify.mjs'
import { ISSUES_CHANNEL_ID } from './issue-channel.mjs'

/** A message or card of #issues. */
export function inIssues(msg) {
  return Boolean(msg) && msg.channel === ISSUES_CHANNEL_ID
}

/** May `msg` count as unread for the reader `selfId` (their read marks decide the rest)? */
export function countsUnread(msg, selfId) {
  return !inIssues(msg) || mentionedIds(msg.body).includes(String(selfId || ''))
}
