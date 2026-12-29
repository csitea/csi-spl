export type MsgKind = 'task' | 'result' | 'note' | 'reject' | 'blocker' | 'msg'
  | 'feature' | 'bug' | 'alert' | 'question' | 'idea' | 'decision' | 'docs'

/** v:1 files[] entry (002 message-schema; internal/msg/msg.go Attachment). */
export interface FileRef {
  mode?: 'blob' | 'path'
  kind?: 'file' | 'dir'
  file_id?: string
  path?: string
  name: string
  bytes?: number
  sha256?: string
}

export interface SpoolMessage {
  v: 1 | 2
  msg_id: string
  task_id: string
  ts: string
  from: string
  to: string
  kind: MsgKind | string
  body: string
  files?: FileRef[]
  channel?: string | null
  parent_task_id?: string | null
  /** rdb 0034. 1 when sent outside the open topics pane. 0 when that pane is open and the topics tab is selected. */
  is_parent?: 0 | 1
  from_box?: string
  to_box?: string
  cursor?: string
  received_at?: string
  deliveries?: { to_box: string, state: string }[]
  /** 013 US7 FR-013: our own send, shown before the hub echo / ack confirms it. */
  pending?: boolean
  /** 080 T006 (FR-009): a pending send held for the network, resent on reconnect. */
  waiting?: boolean
  /**
   * message-edit-v1 §2. All three are OMITTED until a message has
   * been edited — `edited_at` is an RFC3339 UTC string and its PRESENCE is
   * the marker's test, `revision` counts bodies with the original included
   * (2 after the first edit). They ride at the element's top level, beside
   * `cursor`, not inside `env.msg`.
   */
  edited_at?: string
  edited_by?: string
  revision?: number
  /**
   * specs/036 FR-011 (rdb 0040): the HUM-* the hub VERIFIED typed this line
   * at the `from` agent's terminal. Omitted for every other row. The card
   * then shows the human, with a "via terminal <agent>" badge.
   */
  typed_by?: string
  /**
   * spec 068 (rdb 0110): the seat `<id>@<box>` that must deal with this
   * message. Omitted while nobody is; the card then shows nothing.
   */
  responsible?: string
  /**
   * spec 067 (rdb 0112): on a DM, the channel topic it is about (the WUI heads
   * it "about #channel / topic"); on a channel reply, the DM msg_id it was
   * copied from (the card shows "via DM"). Each omitted while NULL.
   */
  ref_task_id?: string
  mirror_of?: string
  /**
   * spec 042 "Note to self" (rdb 0278): a person's post tagged only to its
   * author (or the author's linked account). No agent was asked; the card
   * marks it. Omitted on every other line.
   */
  note_to_self?: boolean
  /** dc6d5e3f: a channel line shown in the DM view of its agent (utils/dm-pointer.mjs). */
  pointer?: boolean
  /**
   * SPL-9232 (spec 039): an #issues topic's opening line, "<KEY> <title>",
   * derived from the issue at each read and never stored (utils/issue-channel.mjs):
   * it links to the issue and takes no edit, reaction, file or move.
   */
  opening?: boolean
  issue_key?: string
  /** spec 212 M3: the message's own tags (slugs, sorted; absent = none) */
  tags?: string[]
  /** spec 212 M3: the cross-topic tag read names the message's topic */
  topic_title?: string
  issue_title?: string
  /**
   * Emoji added to this message (rdb 0037). Present on an opening message
   * (is_parent 1) and on a reply (is_parent 0). Empty when nobody has added one.
   */
  reactions?: MessageReaction[]
  /**
   * SPL-1024 move-v1 §5: present only while the row is not where its envelope
   * says (moved to another channel / topic). `moved_from_*` name its home.
   */
  moved_at?: string
  moved_by?: string
  moved_from_channel?: string
  moved_from_task?: string
}

/** One emoji and the members who added it. */
export interface MessageReaction {
  emoji: string
  actors: string[]
}

/** PUT/DELETE /v1/messages/{msg_id}/reactions, and the live message_reaction frame. */
export interface ReactionUpdate {
  msg_id: string
  task_id?: string
  reactions: MessageReaction[]
}

/** One topic list row (003 view-v1 §4.3, normalised by utils/view-api.mjs). */
export interface TopicRow {
  task_id: string
  /** Hub-envelope fields of the topic's first message (channels-v1 §2); null when absent. */
  parent_task_id?: string | null
  channel?: string | null
  first_ts: string
  last_ts: string
  count: number
  kinds: Record<string, number>
  participants: string[]
  subject: string
  /** t1 8fb802cd: set only on a row of an archived topic (lists leave those out); the row is marked */
  archived_at?: string
  /** spec 196 2.4: a channel topic's tags (canonical slugs, sorted); absent = none */
  tags?: string[]
}

/** spec 209 4.1: what a saved view keeps of a search */
export interface SavedViewFields {
  name: string
  q: string
  sort?: 'newest' | 'relevance'
  /** the share link's `type=`; null = the line's own kinds */
  types?: string | null
}
/** spec 209 4.6: one row of GET /v1/views, in the person's order */
export interface SavedView extends Required<SavedViewFields> {
  view_id: string
  /** spec 209 4.9: the hub's own "Unanswered polls", not stored: always first, never changed */
  builtin?: boolean
  /** shown before the hub answered the save: it has no id of its own yet */
  pending?: boolean
}

/** spec 196 2.5: one row of GET /v1/view/topic-tags, visible channel topics only */
export interface TopicTagRow {
  slug: string
  count: number
  /** SPL-8193: the tag's topics, each with its line count (absent from an older hub) */
  topics?: { task_id: string, count: number }[]
}

/** spec 196 2.5 / 2.6: the answer of a tag add or remove, and the `topic_tags` frame's body */
export interface TopicTagsChange {
  task_id: string
  channel?: string
  tags: string[]
  added?: string
  removed?: string
  set_by: string
  set_at: string
}

/** One channel (channels-v1 §5.2, normalised by utils/view-api.mjs channelsFromView). */
export interface ChannelRow {
  channel_id: string
  name: string
  /** What the channel is for, as its creator typed it (channels-v1 §5.1). */
  description?: string
  created_by?: string
  created_at?: string
  default?: boolean
  retention_days?: number
  count?: number
  /** Messages after the `read=` cursor sent with listChannels (else = count). */
  unread?: number
  last_ts?: string | null
  last_cursor?: string | null
  members?: { agents: number, boxes: number, posters: number }
}

/** view door (view-v1 §2): `session` makes the client send cookies (010 FR-009). */
export type ViewDoor = 'off' | 'token' | 'session' | ''

/** wui-live-ws §3.2 presence frame. `peer` = `<agent>@<box>`; last writer wins per peer. */
export interface PresenceFrame {
  type: 'presence'
  peer: string
  status: 'online' | 'offline'
}

/** wui-live-ws §3.2 ack frame. */
export interface AckFrame {
  type?: 'ack'
  msg_id: string
  task_id: string
  cursor?: string
  received_at?: string
  /**
   * What the hub did with it (contracts/flush.md): `sent` = handed to the
   * recipient's box, `queued` = the box is offline and it is held, `local`,
   * `pending`. This is the delivery RECEIPT - the evidence a human has that
   * their message arrived, ~83 ms after send, without waiting for a reply
   * that contains a model turn.
   */
  delivery?: string
  /** the box the hub routed it to */
  to_box?: string
}

/** wui-live-ws §4 send fields (the live-ws client adds type and msg_id). */
export interface SendFrame {
  task_id: string
  kind?: string
  body?: string
  files?: unknown[]
  to?: string
  /** specs/058: the box of `to` (an <ID>@<box> address) */
  to_box?: string
  channel?: string
  parent_task_id?: string
  is_parent?: 0 | 1
  msg_id?: string
  /** spec 186 7.1.1: the multicast id shared by every copy of one multicast */
  mc_id?: string
  /** spec 185 7.1.1: the msg_id this send forwards (no body, files, to or to_box; is_parent 0) */
  forward_of?: string
}
