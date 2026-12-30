// The first screen of the WUI, for the catalogue split (perf round 3, P3-06).
//
// The build (src/node/i18n/split-catalogue.mjs) puts every message these pages
// can show, with everything they reach, into the core catalogue that loads
// with the entry. Every other message goes to a second catalogue per locale
// that src/plugins/i18n-more.client.ts loads before any other page and when
// the browser is idle. Shared by both, so the two can never disagree.

/** Nuxt route name (without the `___<locale>` suffix) -> its page file under src/. */
export const FIRST_SCREEN_PAGES = {
  index: "pages/index.vue",
  lobby: "pages/lobby.vue",
  login: "pages/login.vue",
  "t-task_id": "pages/t/[task_id].vue",
  "channel-name": "pages/channel/[name].vue",
  "dm-peer": "pages/dm/[peer].vue",
}

/**
 * Components the first screen mounts only behind a gate that the loader
 * awaits, so their strings can wait in the second catalogue: file -> the gate.
 */
export const ON_DEMAND_COMPONENTS = {
  // app.vue mounts it once ?settings=<section> is in the address.
  "components/SettingsDialog.vue": "settings",
  // SPL-7236: a channel row's Move to workspace dialog, mounted after the
  // targets probe answered; SPL-7598: it opens itself once te() of a key only
  // it quotes holds (see SPL-7577 below), so its ~0.8 KB of text stays off
  // ci_home_gzip_kb
  "components/ChannelWorkspaceMoveDialog.vue": "idle",
  // SPL-7577: three that open only on a click, so their text stays off
  // ci_home_gzip_kb. Each opens itself once te() of a key only it quotes
  // holds. Never write such a key here or in another first-screen file
  // (comments too: keysNamedBy reads every quoted key), or it stays in the
  // core catalogue and the gate holds before the words arrive.
  // A channel row's Properties dialog (its row menu).
  "components/ChannelPropertiesDialog.vue": "idle",
  // The operator console (the rail toggle is its only way in).
  "components/OperatorPane.vue": "idle",
  // The release notes modal (the version card, or /releases/<ref>, which
  // the loader awaits).
  "components/ReleaseNotesDialog.vue": "idle",
  // spec 096: both render once the second catalogue is merged (te() of their keys)
  "components/StatusPicker.vue": "idle",
  "components/ComposerStatusLine.vue": "idle",
  // spec 116 T3: the sign-in page shows it once GET /v1/demo answered AND the
  // second catalogue is merged (te('demo.intro.title')); its ~0.5 KB of text
  // stays off the first download of every first-screen page (ci_home_gzip_kb).
  "components/DemoIntro.vue": "idle",
  // SPL-1560: the attachment X and its confirm; FileAttachment mounts it once
  // te('feed.file_remove.label') holds, so the feed's first paint is unchanged
  "components/AttachmentRemoveX.vue": "idle",
  // SPL-1637: a ```poll form renders once te('poll.chat') holds (PollBody);
  // until then it shows as its fence text, so first paint is unchanged
  "components/PollBody.vue": "idle",
  "components/PollForm.vue": "idle",
  // spec 196 T6: the topic tag bar mounts once te('topic_tags.placeholder') holds
  // (TopicPane, LiveTopicPane); its editor text stays off ci_home_gzip_kb
  "components/TopicTagsBar.vue": "idle",
  // spec 209 W1 (SPL-8766): the Views section's list opens on a rail click or
  // on /views (a page the loader awaits) and renders once te() of its own key
  // holds; its text stays off ci_home_gzip_kb
  "components/SidebarViews.vue": "idle",
  // spec 209 W2 (SPL-8767): Save as view, on the search panel, a tag page and
  // the calendar search; the button renders once te() of its own key holds.
  // Its dialog and the Favorites list open only from here or SidebarViews
  "components/ViewSaveButton.vue": "idle",
  "components/ViewSaveDialog.vue": "idle",
  "components/SidebarViewsFavorites.vue": "idle",
  "utils/saved-views.ts": "idle",
  // SPL-1833: a failed search's plain sentence + Try again; it says the core
  // "Something went wrong" until its own keys are merged
  "components/SearchErrorNotice.vue": "idle",
  // SPL-1839: every other screen's plain error sentence + Try again, and the
  // snackbar row; it says the core "Something went wrong" until merged
  "components/PlainErrorNotice.vue": "idle",
  // SPL-1994: the hourglass on a post waiting for an agent; it renders once
  // te('await_reply.spin') holds, so first paint is unchanged
  "components/AwaitReply.vue": "idle",
  // SPL-2141: an empty channel's invitation to post; it says the core
  // "No messages yet." until its own strings are merged (a key literal here
  // would pull it into core)
  "components/FeedEmpty.vue": "idle",
  // SPL-2143: the composer's "Draft saved" line and its Clear; it renders
  // once its own strings are merged, so first paint is unchanged (a key
  // literal here would pull it into core)
  "components/ComposerDraftState.vue": "idle",
  // SPL-2145: the tablet channel strip names its expand button by the core
  // "Channels" until its own string is merged (a key literal here would
  // pull it into core)
  "components/TabletStrip.vue": "idle",
  // SPL-2149: the offline strip renders once its own strings are merged
  // (te()); app.vue mounts it only offline, so first paint is unchanged
  "components/OfflineBanner.vue": "idle",
  // spec 148 B7 (SPL-4750): the sign-in page mounts the local dev toolbar
  // only on local dev mode; the toolbar renders once its own strings are
  // merged (te()), so a deployed page's first download is unchanged. Never
  // name its keys in a first-screen file: the split would keep them in core
  "components/DevToolbar.vue": "idle",
  // SPL-7228: a topic card's Jump to lane (MessageMenu.vue) is listed once
  // te(JUMP_LANE_KEY) holds, so its words stay off the first
  // download (ci_home_gzip_kb); name its keys only in this file
  "utils/topic-lane.mjs": "idle",
  // spec 186 7.1.9 (SPL-7064): the Close / Discard confirm and the snackbar
  // lines of a done or refused Free up, Close lanes, Close or Discard show
  // only after a click on a card or bar menu entry (and, for the lines, the
  // hub's answer); a line or title shown before the idle merge re-renders
  // once it lands (SPL-4356). Keeps ~0.6 KB of text off ci_home_gzip_kb
  "components/TopicCloseConfirm.vue": "idle",
  "utils/topic-free-notice.mjs": "idle",
  // the card menu adds the four entries once te(FREE_READY_KEY) holds
  // (MessageMenu.vue); the bar's Free up menu opens only on ticked topics
  "utils/topic-free.mjs": "idle",
  // spec 164 11.7 (SPL-10183): Pin to box… / Unpin join the lazy card and
  // Flow menus once te(PIN_READY_KEY) holds; the dialog opens from them and
  // waits for its own title key, so their words stay off ci_home_gzip_kb
  "utils/topic-box-pins.mjs": "idle",
  "components/TopicBoxPinsDialog.vue": "idle",
  // SPL-10223: the badge draws once te() of its own label holds
  "components/TopicBoxPinsBadge.vue": "idle",
  // spec 187 S8: the one Scheduled tasks dialog (a channel row's and a topic
  // card's menu open it); it renders once its own title key holds, so its
  // list, editor and history text stays off ci_home_gzip_kb
  "components/ScheduledTasksDialog.vue": "idle",
  // spec 182 "On a phone" (SPL-7622): a loop's delete confirm on a phone; it
  // opens once te() of its own title key holds, so its text stays off
  // ci_home_gzip_kb
  "components/TopicLoopDeleteConfirm.vue": "idle",
  // spec 182 v0.18 (SPL-7654): Discussion loops dialog + silent last-runs
  // view open only on a user click; gating on te() keeps their keys off
  // ci_home_gzip_kb (0 B on the first screen)
  "components/TopicLoopsDialog.vue": "idle",
  "components/TopicLoopRuns.vue": "idle",
  // spec 182 section 13 (SPL-9876): the loops file's export, import and
  // preview, all inside the loops dialog (gated above)
  "components/LoopsFileButtons.vue": "idle",
  "components/LoopsImportPreview.vue": "idle",
  "utils/loops-yaml.mjs": "idle",
  // spec 182 v0.19 (SPL-8580): the formatted prompt and its maximize overlay,
  // shown only inside the loops and the scheduled tasks dialogs (both gated
  // above), so their words stay off ci_home_gzip_kb
  "components/PromptMarkdown.vue": "idle",
  "components/PromptMaximizeDialog.vue": "idle",
  // SPL-7596: a Qto doc's ```dot diagram (MarkdownBlock's `diagrams`, the
  // doc view only); DotDiagram shows its two labels once te() holds them, so
  // they stay off ci_home_gzip_kb (they put home at +67 B gzip in core)
  "components/DotDiagram.vue": "idle",
  // spec 204 row QL-3 (SPL-7651): shared prompt source field and its pure
  // helper wait for the second catalogue (te() gate in the component), so
  // their strings add 0 B to ci_home_gzip_kb (never name a key literal here)
  "components/PromptSourceField.vue": "idle",
  "utils/prompt-doc.mjs": "idle",
  // SPL-7606 (spec 027 lazy-load Batch 1 C1a): three hub clients the first
  // screen reaches only through a dynamic import() or a search, whose words
  // show only on another page or after a click and the hub's answer: the
  // admin, monitoring, event log and reporting calls (spool-client.mjs
  // imports them on their first use), the workspace checkout (Buy a
  // workspace imports it on a click) and the contact search results. A line
  // shown before the idle merge re-renders once it lands (SPL-4356).
  "utils/spool-client-lazy.mjs": "idle",
  "utils/checkout-client.ts": "idle",
  "utils/contacts-client.mjs": "idle",
}

/** True when the route renders a first-screen page (its strings are all in core). */
export function isFirstScreenRoute(route) {
  const name = typeof route?.name === "string" ? route.name.split("___")[0] : ""
  return Object.prototype.hasOwnProperty.call(FIRST_SCREEN_PAGES, name)
}
