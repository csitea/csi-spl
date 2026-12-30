// Glyph path data for UiIcon.vue (lucide-style, 24×24), the subset the WUI
// uses. Path-only so SSR output is plain markup — no <circle>/<rect>, no
// v-html. Dots are small filled path blobs, never hairlines that vanish at 18px.

/** Stroke d, or a filled disc. */
export type UiIconPath = string | { readonly d: string; readonly fill: true }

/** Path data per glyph. */
export const UI_ICON_PATHS = {
  x: ["M21 3 3 21", "M3 3l18 18"],
  search: ["M11 3a8 8 0 1 0 0 16a8 8 0 1 0 0-16z", "m21 21-4.3-4.3"],
  check: ["M22 4.5 8.25 18.25l-6.25 -6.25"],
  // Error/warning marker, so an error notice does not signal by colour alone.
  "alert-triangle": [
    "m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3",
    "M12 9v4",
    { d: "M12 15.9a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
  ],
  copy: [
    "M11 9h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H11a2 2 0 0 1-2-2V11a2 2 0 0 1 2-2z",
    "M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1",
  ],
  // Top-right user control (UserMenu.vue): signed-out silhouette + menu items.
  user: [
    "M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2",
    "M12 3a4 4 0 1 1 0 8 4 4 0 1 1 0-8z",
  ],
  // W14 (spec 047): the Help entry at the foot of the left rail (lucide circle-help).
  help: [
    "M12 2a10 10 0 1 0 0 20a10 10 0 1 0 0-20z",
    "M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3",
    { d: "M12 16.4a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
  ],
  settings: [
    "M12.22 2h-.44a2 2 0 0 0-2 2v.18a2 2 0 0 1-1 1.73l-.43.25a2 2 0 0 1-2 0l-.15-.08a2 2 0 0 0-2.73.73l-.22.38a2 2 0 0 0 .73 2.73l.15.1a2 2 0 0 1 1 1.72v.51a2 2 0 0 1-1 1.74l-.15.09a2 2 0 0 0-.73 2.73l.22.38a2 2 0 0 0 2.73.73l.15-.08a2 2 0 0 1 2 0l.43.25a2 2 0 0 1 1 1.73V20a2 2 0 0 0 2 2h.44a2 2 0 0 0 2-2v-.18a2 2 0 0 1 1-1.73l.43-.25a2 2 0 0 1 2 0l.15.08a2 2 0 0 0 2.73-.73l.22-.39a2 2 0 0 0-.73-2.73l-.15-.08a2 2 0 0 1-1-1.74v-.5a2 2 0 0 1 1-1.74l.15-.09a2 2 0 0 0 .73-2.73l-.22-.38a2 2 0 0 0-2.73-.73l-.15.08a2 2 0 0 1-2 0l-.43-.25a2 2 0 0 1-1-1.73V4a2 2 0 0 0-2-2z",
    "M12 9a3 3 0 1 1 0 6 3 3 0 1 1 0-6z",
  ],
  "log-in": ["M15 3h4a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-4", "m10 17 5-5-5-5", "M15 12H3"],
  "log-out": ["M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4", "m16 17 5-5-5-5", "M21 12H9"],
  // t1 ea0af569: "Change password" (lucide lock), account menu + own profile.
  lock: ["M5 11h14a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2z", "M7 11V7a5 5 0 0 1 10 0v4"],
  // "Open" affordance (lucide square-arrow-out-up-right): box + arrow out.
  // One glyph for every Open control — pane or dedicated page.
  open: [
    "M21 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h6",
    "m21 3-9 9",
    "M15 3h6v6",
  ],
  // the theme picker's button (lucide palette). The paint dots
  // are filled path discs, never <circle>, so they survive at 18px.
  palette: [
    "M12 22a1 1 0 0 1 0-20 10 9 0 0 1 10 9 5 5 0 0 1-5 5h-2.25a1.75 1.75 0 0 0-1.4 2.8l.3.4a1.75 1.75 0 0 1-1.4 2.8z",
    { d: "M13.5 5.4a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
    { d: "M17.5 9.4a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
    { d: "M6.5 10.4a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
    { d: "M8.5 5.4a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
  ],
  // The sidebar's one "add a channel" control, next to the Channels heading.
  plus: ["M12 5v14", "M5 12h14"],
  // Deadline picker (owner, topic 778ad161): opens the month grid.
  calendar: [
    "M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z",
    "M16 2v4",
    "M8 2v4",
    "M3 10h18",
  ],
  // Remove a person or an agent from a channel (Properties, People tab).
  minus: ["M5 12h14"],
  // Left-strip tab: direct messages (lucide "messages", two bubbles).
  messages: [
    "M14 9a2 2 0 0 1-2 2H6l-4 4V4a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2z",
    "M18 9h2a2 2 0 0 1 2 2v11l-4-4h-6a2 2 0 0 1-2-2v-1",
  ],
  // Left-strip tab: channels (lucide hash).
  hash: ["M4 9h16", "M4 15h16", "M10 3 8 21", "M16 3 14 21"],
  // Left-strip tab: topics (lucide rows-3).
  list: ["M3 6h18", "M3 12h18", "M3 18h18"],
  // Row menu on a left-pane object. Three bars, separate from the topics tab.
  menu: ["M4 6h16", "M4 12h16", "M4 18h16"],
  // Left-strip tab: the live flow (lucide waves).
  waves: [
    "M2 6c.6.5 1.2 1 2.5 1C7 7 7 5 9.5 5c2.6 0 2.4 2 5 2 2.5 0 2.5-2 5-2 1.3 0 1.9.5 2.5 1",
    "M2 12c.6.5 1.2 1 2.5 1 2.5 0 2.5-2 5-2 2.6 0 2.4 2 5 2 2.5 0 2.5-2 5-2 1.3 0 1.9.5 2.5 1",
    "M2 18c.6.5 1.2 1 2.5 1 2.5 0 2.5-2 5-2 2.6 0 2.4 2 5 2 2.5 0 2.5-2 5-2 1.3 0 1.9.5 2.5 1",
  ],
  // Left-strip tab: the admin's Users (lucide users), CLE-34969.
  users: [
    "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2",
    "M9 3a4 4 0 1 1 0 8 4 4 0 1 1 0-8z",
    "M22 21v-2a4 4 0 0 0-3-3.87",
    "M16 3.13a4 4 0 0 1 0 7.75",
  ],
  // CLE-77794: the Agents rail section (lucide bot) - an agent is a bot, told
  // apart from the People (users) section at a glance.
  bot: [
    "M12 8V4H8",
    "M6 8h12a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2z",
    "M2 14h2",
    "M20 14h2",
    "M15 13v2",
    "M9 13v2",
  ],
  // the tenant drop box's glyph (lucide building-2), in place of
  // the visible "Tenant" caption.
  building: [
    "M6 22V4a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v18z",
    "M6 12H4a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2h2",
    "M18 9h2a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-2",
    "M10 6h4",
    "M10 10h4",
    "M10 14h4",
    "M10 18h4",
  ],
  // Left-strip tab: the personal Event log, after Flow (lucide history), CLE-34990.
  history: [
    "M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8",
    "M3 3v5h5",
    "M12 7v5l4 2",
  ],
  // the notification control in the collapsed 72px sidebar rail,
  // where its label does not fit and must not be shown as wrapped text.
  // chime on/off (owner, 2026-09-26): lucide "music" - two notes on a beam
  music: [
    "M9 18V5l12-2v13",
    "M6 15a3 3 0 1 0 0 6a3 3 0 1 0 0-6",
    "M18 13a3 3 0 1 0 0 6a3 3 0 1 0 0-6",
  ],
  // chime off: the same two notes with bell-off's own slash path, so the
  // strike has the bell's stroke width and colour (owner, SPL-998).
  "music-off": [
    "M9 18V5l12-2v13",
    "M6 15a3 3 0 1 0 0 6a3 3 0 1 0 0-6",
    "M18 13a3 3 0 1 0 0 6a3 3 0 1 0 0-6",
    "M2 2 22 22",
  ],
  bell: [
    "M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9",
    "M13.73 21a2 2 0 0 1-3.46 0",
  ],
  // Row menu: mute is the bell with a slash; unmute is the plain bell.
  "bell-off": [
    "M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9",
    "M13.73 21a2 2 0 0 1-3.46 0",
    "M2 2 22 22",
  ],
  // Row menu: block (a circle with a slash) and unblock (person plus a check).
  ban: [
    "M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20z",
    "M4.9 4.9 19.1 19.1",
  ],
  "user-check": [
    "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2",
    "M9 11a4 4 0 1 0 0-8 4 4 0 1 0 0 8z",
    "m16 11 2 2 4-4",
  ],
  // Row menu: pin a person to the top of the list.
  pin: [
    "M12 17v5",
    "M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z",
  ],
  // Message menu, Open parent section (lucide corner-up-left): back up to
  // the channel or DM the thread lives in. CLE-34996.
  parent: [
    "m9 14-5-5 5-5",
    "M20 20v-7a4 4 0 0 0-4-4H4",
  ],
  // Message menu: two messages become one (a Y joining downward).
  merge: [
    "M8 4v6",
    "M16 4v6",
    "M8 10h8",
    "M12 10v10",
  ],
  // Add an emoji to a message (lucide smile). Path-only, like the rest.
  smile: [
    "M12 22c5.523 0 10-4.477 10-10S17.523 2 12 2 2 6.477 2 12s4.477 10 10 10z",
    "M8 14s1.5 2 4 2 4-2 4-2",
    { d: "M9 9.1a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
    { d: "M15 9.1a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
  ],
  // Message menu: edit this message (lucide pencil). Path-only.
  pencil: [
    "M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z",
    "m15 5 4 4",
  ],
  // Issues context menu: Edit (lucide square-pen) — open the issue dialog.
  edit: [
    "M12 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7",
    "M18.375 2.625a1 1 0 0 1 3 3l-9.013 9.014a2 2 0 0 1-.853.505l-2.873.84a.5.5 0 0 1-.62-.62l.84-2.873a2 2 0 0 1 .506-.852z",
  ],
  // Row menu: remove a person from the tenant.
  trash: [
    "M3 6h18",
    "M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6",
    "M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2",
    "M10 11v6",
    "M14 11v6",
  ],
  // SPL-6585: a Discussion loop row's Pause / Resume (lucide pause, play).
  pause: ["M8 4h1a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H8a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z", "M15 4h1a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1h-1a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1z"],
  play: ["M6 3l14 9-14 9V3z"],
  // SPL-983 (spec 041): the owner asked for Gmail's archive glyph (Material
  // Symbols "archive": a tray under a lid, an arrow going in). Stroke-drawn so
  // it matches the rest of the set. Also the left-rail Archive entry.
  archive: [
    "M4 3h16a1 1 0 0 1 1 1v3a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z",
    "M5 8v11a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8",
    "M12 11v6",
    "m9 14 3 3 3-3",
  ],
  // HUM-10 (t1 6fc56905): a reply's swipe-left strip - hide it here (lucide eye-off).
  "eye-off": [
    "M10.73 5.08A10.43 10.43 0 0 1 12 5c7 0 10 7 10 7a13.16 13.16 0 0 1-1.67 2.68",
    "M6.61 6.61A13.53 13.53 0 0 0 2 12s3 7 10 7a9.74 9.74 0 0 0 5.39-1.61",
    "M14.12 14.12a3 3 0 1 1-4.24-4.24",
    "m2 2 20 20",
  ],
  // Unarchive (Material "unarchive"): the same tray, the arrow going out.
  unarchive: [
    "M4 3h16a1 1 0 0 1 1 1v3a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z",
    "M5 8v11a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8",
    "M12 17v-6",
    "m9 14 3-3 3 3",
  ],
  // SPL-1024 (spec 045): Move to channel / topic (lucide folder-input): a
  // folder with an arrow going in.
  move: [
    "M2 9V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H20a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-1",
    "M2 13h10",
    "m9 16 3-3-3-3",
  ],
  // Delete a whole topic (Material "delete"): a plain can with its lid.
  delete: [
    "M4 6h16",
    "M9 6V4h6v2",
    "M6 6l1 14a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1l1-14",
  ],
  // Attach control (SPL-953): lucide paperclip. The button shows only this glyph.
  paperclip: [
    "m16 6-8.414 8.586a2 2 0 0 0 2.829 2.829l8.414-8.586a4 4 0 1 0-5.657-5.657l-8.379 8.551a6 6 0 1 0 8.485 8.485l8.379-8.551",
  ],
  // SPL-991 phone composer: take a photo (lucide camera).
  camera: [
    "M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z",
    "M12 10a3 3 0 1 1 0 6 3 3 0 1 1 0-6z",
  ],
  // SPL-991 long-press sheet: Reply (lucide reply) and Kind (lucide tag).
  reply: ["M20 18v-2a4 4 0 0 0-4-4H4", "m9 17-5-5 5-5"],
  // Spec 185 F3: Forward… on the card menu (lucide forward, the mirror of reply).
  forward: ["M4 18v-2a4 4 0 0 1 4-4h12", "m15 17 5-5-5-5"],
  tag: [
    "M12.586 2.586A2 2 0 0 0 11.172 2H4a2 2 0 0 0-2 2v7.172a2 2 0 0 0 .586 1.414l8.704 8.704a2.426 2.426 0 0 0 3.42 0l6.58-6.58a2.426 2.426 0 0 0 0-3.42z",
    { d: "M7.5 6.4a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
  ],
  // Attachment of no known type (lucide file).
  "file": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
  ],
  // Attachment: a document or a PDF (lucide file-text).
  "file-text": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
    "M10 9H8",
    "M16 13H8",
    "M16 17H8",
  ],
  // Attachment: a spreadsheet (lucide file-spreadsheet).
  "file-spreadsheet": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
    "M8 13h2",
    "M14 13h2",
    "M8 17h2",
    "M14 17h2",
  ],
  // Attachment: a slide deck.
  "file-slides": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
    "M8 12h8v5H8z",
  ],
  // Attachment: a picture that does not preview.
  // spec 137 T010: the Qto paragraph's Insert table (lucide table).
  table: [
    "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z",
    "M3 9h18",
    "M3 15h18",
    "M12 3v18",
  ],
  // spec 137 T011: the Qto paragraph's Insert quote (lucide quote).
  "quote-right": [
    "M16 3a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2 1 1 0 0 1 1 1v1a2 2 0 0 1-2 2 1 1 0 0 0-1 1v2a1 1 0 0 0 1 1 6 6 0 0 0 6-6V5a2 2 0 0 0-2-2z",
    "M5 3a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2 1 1 0 0 1 1 1v1a2 2 0 0 1-2 2 1 1 0 0 0-1 1v2a1 1 0 0 0 1 1 6 6 0 0 0 6-6V5a2 2 0 0 0-2-2z",
  ],
  "file-image": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
    "M10 10a1.5 1.5 0 1 1 0 3 1.5 1.5 0 1 1 0-3z",
    "m20 17-3-3-8 8",
  ],
  // Attachment: an archive (zip, tar, ...).
  "file-archive": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
    "M10 7V6",
    "M10 12v-2",
    "M10 17v-2",
  ],
  // Attachment: source code or structured text (lucide file-code).
  "file-code": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
    "m10 12-2 2 2 2",
    "m14 16 2-2-2-2",
  ],
  // Attachment: audio or video.
  "file-media": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
    "m10 11 5 3-5 3z",
  ],
  // Issues rail: a circle with a centre dot (Linear), third tab. GRK-3519.
  issues: [
    "M12 3a9 9 0 1 0 0 18 9 9 0 1 0 0-18z",
    { d: "M12 9.2a2.8 2.8 0 1 1 0 5.6 2.8 2.8 0 1 1 0-5.6z", fill: true },
  ],
  // SPL-952: the message kind badges (KindBadge.vue, utils/msg-kind.mjs).
  // note: three writing lines, no page and no folded corner.
  "kind-note": ["M6 7h12", "M6 12h12", "M6 17h8"],
  // task: a hammer and a screwdriver, crossed.
  "kind-task": [
    "M13.3 5.1 18.9 10.7 16.7 12.9 11.1 7.3z",
    "M4 20l9.9-9.9",
    "M15.8 13.2 20.8 18.2 18.2 20.8 13.2 15.8z",
    "M14.5 14.5 4 4",
  ],
  // blocker: a stop sign struck through (lucide octagon + a slash).
  "kind-blocker": [
    "M2.586 16.726A2 2 0 0 1 2 15.312V8.688a2 2 0 0 1 .586-1.414l4.688-4.688A2 2 0 0 1 8.688 2h6.624a2 2 0 0 1 1.414.586l4.688 4.688A2 2 0 0 1 22 8.688v6.624a2 2 0 0 1-.586 1.414l-4.688 4.688a2 2 0 0 1-1.414.586H8.688a2 2 0 0 1-1.414-.586z",
    "M5 19 19 5",
  ],
  // msg: a plain speech bubble (lucide message-square).
  "kind-msg": ["M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"],
  // result: a check in a circle (lucide circle-check).
  "kind-result": ["M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20z", "m8.5 12 2.5 2.5 4.5-4.5"],
  // reject: an x in a circle (lucide circle-x).
  "kind-reject": ["M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20z", "m15 9-6 6", "m9 9 6 6"],
  // spec 033 K.2 (SPL-5884): the seven kinds that route as a note.
  // feature: a puzzle piece (lucide puzzle).
  "kind-feature": [
    "M15.39 4.39a1 1 0 0 0 1.68-.474 2.5 2.5 0 1 1 3.014 3.015 1 1 0 0 0-.474 1.68l1.683 1.682a2.414 2.414 0 0 1 0 3.414L19.61 15.39a1 1 0 0 1-1.68-.474 2.5 2.5 0 1 0-3.014 3.015 1 1 0 0 1 .474 1.68l-1.683 1.682a2.414 2.414 0 0 1-3.414 0L8.61 19.61a1 1 0 0 0-1.68.474 2.5 2.5 0 1 1-3.014-3.015 1 1 0 0 0 .474-1.68l-1.683-1.682a2.414 2.414 0 0 1 0-3.414L4.39 8.61a1 1 0 0 1 1.68.474 2.5 2.5 0 1 0 3.014-3.015 1 1 0 0 1-.474-1.68l1.683-1.682a2.414 2.414 0 0 1 3.414 0z",
  ],
  // bug: lucide bug.
  "kind-bug": [
    "m8 2 1.88 1.88",
    "M14.12 3.88 16 2",
    "M9 7.13v-1a3.003 3.003 0 1 1 6 0v1",
    "M12 20c-3.3 0-6-2.7-6-6v-3a4 4 0 0 1 4-4h4a4 4 0 0 1 4 4v3c0 3.3-2.7 6-6 6",
    "M12 20v-9",
    "M6.53 9C4.6 8.8 3 7.1 3 5",
    "M6 13H2",
    "M3 21c0-2.1 1.7-3.9 3.8-4",
    "M20.97 5c0 2.1-1.6 3.8-3.5 4",
    "M22 13h-4",
    "M17.2 17c2.1.1 3.8 1.9 3.8 4",
  ],
  // alert: a siren (lucide siren); main.css fills its badge yellow.
  "kind-alert": [
    "M7 18v-6a5 5 0 1 1 10 0v6",
    "M5 21a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-1a2 2 0 0 0-2-2H7a2 2 0 0 0-2 2z",
    "M21 12h1",
    "M18.5 4.5 18 5",
    "M2 12h1",
    "M12 2v1",
    "m4.929 4.929.707.707",
    "M12 12v6",
  ],
  // question: a question mark in a circle (lucide circle-help).
  "kind-question": [
    "M12 2a10 10 0 1 0 0 20a10 10 0 1 0 0-20z",
    "M9.09 9a3 3 0 0 1 5.83 1c0 2-3 3-3 3",
    "M12 17h.01",
  ],
  // idea: a light bulb (lucide lightbulb).
  "kind-idea": [
    "M15 14c.2-1 .7-1.7 1.5-2.5 1-.9 1.5-2.2 1.5-3.5A6 6 0 0 0 6 8c0 1 .2 2.2 1.5 3.5.7.7 1.3 1.5 1.5 2.5",
    "M9 18h6",
    "M10 22h4",
  ],
  // decision: a balance (lucide scale).
  "kind-decision": [
    "m16 16 3-8 3 8c-.87.65-1.92 1-3 1s-2.13-.35-3-1Z",
    "m2 16 3-8 3 8c-.87.65-1.92 1-3 1s-2.13-.35-3-1Z",
    "M7 21h10",
    "M12 3v18",
    "M3 7h2c2 0 5-1 7-2 2 1 5 2 7 2h2",
  ],
  // docs: a page of text (lucide file-text).
  "kind-docs": [
    "M15 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V7z",
    "M14 2v4a2 2 0 0 0 2 2h4",
    "M10 9H8",
    "M16 13H8",
    "M16 17H8",
  ],
  // Card height modes (CardClipControl, SPL-941): one line / a clipped
  // paragraph / the whole card.
  "clip-titles": ["M4 12h16"],
  "clip-rows": ["M4 5h16", "M4 9.5h16", "M4 14h16", "M4 18.5h10"],
  "clip-full": ["M12 3v18", "m8 7 4-4 4 4", "m8 17 4 4 4-4"],
  // The omnibox's GO (SPL-977): a filled play triangle, sends or runs /search.
  go: [{ d: "M7 4.6v14.8a1 1 0 0 0 1.5.86l12-7.4a1 1 0 0 0 0-1.72l-12-7.4A1 1 0 0 0 7 4.6z", fill: true }],
  // Add a subtask (SPL-974): a tree (trunk + two children) with a plus.
  "subtask-add": ["M5 3v13a2 2 0 0 0 2 2h5", "M5 9h5", "M18 4v8", "M14 8h8", "M15 18h5"],
  // A post goes INTO the open thread (owner, t1 3d6d945d: "something like the
  // inverse F letter"): an F upside down = a trunk with a middle and a bottom
  // branch, the tree-view connector (lucide list-tree family).
  "thread-tree": ["M6 3v13a2 2 0 0 0 2 2h11", "M6 10h11"],
  // Left panel order (SPL-979): move one up / down, and the drag grip.
  // SPL-1596: the phone's Issues bar - Sort (lucide arrow-up-down) and Filter (lucide funnel)
  sort: ["m21 16-4 4-4-4", "M17 20V4", "m3 8 4-4 4 4", "M7 4v16"],
  filter: ["M22 3H2l8 9.46V19l4 2v-8.54L22 3z"],
  // Spec 153 3.16 (SPL-4730): Monitoring's Refresh (lucide rotate-cw) and
  // Clear filters (lucide funnel-x) as the phone's icon buttons
  refresh: ["M21 12a9 9 0 1 1-9-9c2.52 0 4.93 1 6.74 2.74L21 8", "M21 3v5h-5"],
  "filter-x": ["M13.013 3H2l8 9.46V19l4 2v-8.54l.9-1.055", "m22 3-5 5", "m17 3 5 5"],
  "chevron-up": ["m18 15-6-6-6 6"],
  "chevron-down": ["m6 9 6 6 6-6"],
  // Back one level on the phone top bar (SPL-990); rtl mirrors it in CSS.
  "chevron-left": ["m15 18-6-6 6-6"],
  // The Docs section's explorer: a closed folder points right (rtl mirrors it in CSS).
  "chevron-right": ["m9 18 6-6-6-6"],
  // Docs (the repo's markdown): the rail link (lucide book-open) and its tree's folders.
  "book-open": ["M2 3h6a4 4 0 0 1 4 4v14a3 3 0 0 0-3-3H2z", "M22 3h-6a4 4 0 0 0-4 4v14a3 3 0 0 1 3-3h7z"],
  folder: ["M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z"],
  // Phone topic header overflow (⋯): the card height and the status line.
  more: [
    { d: "M5 10.5a1.5 1.5 0 1 1 0 3 1.5 1.5 0 1 1 0-3z", fill: true },
    { d: "M12 10.5a1.5 1.5 0 1 1 0 3 1.5 1.5 0 1 1 0-3z", fill: true },
    { d: "M19 10.5a1.5 1.5 0 1 1 0 3 1.5 1.5 0 1 1 0-3z", fill: true },
  ],
  grip: [{ d: "M9 3.7a1.3 1.3 0 1 1 0 2.6 1.3 1.3 0 1 1 0-2.6z", fill: true }, { d: "M9 10.7a1.3 1.3 0 1 1 0 2.6 1.3 1.3 0 1 1 0-2.6z", fill: true }, { d: "M9 17.7a1.3 1.3 0 1 1 0 2.6 1.3 1.3 0 1 1 0-2.6z", fill: true }, { d: "M15 3.7a1.3 1.3 0 1 1 0 2.6 1.3 1.3 0 1 1 0-2.6z", fill: true }, { d: "M15 10.7a1.3 1.3 0 1 1 0 2.6 1.3 1.3 0 1 1 0-2.6z", fill: true }, { d: "M15 17.7a1.3 1.3 0 1 1 0 2.6 1.3 1.3 0 1 1 0-2.6z", fill: true }],
  // Boxes (CLE-77799): a rack server, two stacked units with a status LED
  // (lucide server). The rectangles are drawn as rounded-rect paths (no <rect>,
  // path-only for SSR) and the LEDs are filled discs so they survive at 18px.
  server: [
    "M4 2h16a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2z",
    "M4 14h16a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-4a2 2 0 0 1 2-2z",
    { d: "M6 4.9a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
    { d: "M6 16.9a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 1 1 0-2.2z", fill: true },
  ],
  // Monitoring (SPL-1991, t1 dbf2f39b): a pulse line (lucide activity), the
  // rail's one monitoring glyph; no gauge or dashboard glyph existed before.
  activity: ["M22 12h-4l-3 9L9 3l-3 9H2"],
  // Reporting (spec 143 1.1, SPL-2351): an axis with three bars (lucide
  // chart-column), the rail's one reporting glyph.
  "chart-column": ["M3 3v16a2 2 0 0 0 2 2h16", "M18 17V9", "M13 17V5", "M8 17v-3"],
  // Notes (spec 155 2.6, B5 SPL-4123): a sheet with a folded corner (lucide
  // sticky-note), the rail's one notes glyph.
  notes: ["M16 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V8Z", "M15 3v4a2 2 0 0 0 2 2h4"],
  // Expenses (spec 143 costs-redesign.md 3.8, SPL-4382): a torn-off bill
  // with its lines (lucide receipt), the rail's one expenses glyph.
  receipt: ["M4 2v20l2-1 2 1 2-1 2 1 2-1 2 1 2-1 2 1V2l-2 1-2-1-2 1-2-1-2 1-2-1-2 1Z", "M16 8h-6a2 2 0 1 0 0 4h4a2 2 0 1 1 0 4H8", "M12 17.5v-11"],
  // Views (spec 209, SPL-8766): a bookmark (lucide bookmark), the rail's one
  // glyph for saved searches and tags.
  bookmark: ["m19 21-7-4-7 4V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v16z"],
  // Maximize prompt (spec 182 v0.19, SPL-8580): two corner arrows pointing
  // out (lucide maximize-2), a loop's or a scheduled task's whole prompt.
  maximize: ["M15 3h6v6", "M9 21H3v-6", "m21 3-7 7", "m3 21 7-7"],
  // Discussion loops (spec 182 section 13, SPL-9876): the menu entry's loop
  // (refresh) with a plus in it = Add loop; a tray with an arrow down / up
  // (lucide download, upload) = Export loops, Import loops.
  "loop-add": ["M21 12a9 9 0 1 1-9-9c2.52 0 4.93 1 6.74 2.74L21 8", "M21 3v5h-5", "M12 8.5v7", "M8.5 12h7"],
  download: ["M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4", "m7 10 5 5 5-5", "M12 15V3"],
  upload: ["M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4", "m17 8-5-5-5 5", "M12 3v12"],
} as const

export type UiIconName = keyof typeof UI_ICON_PATHS
