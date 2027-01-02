<template>
  <article
    ref="rowEl"
    class="msg"
    :class="{ selected, 'msg--ai': ai, 'msg--clickable': clickable, 'msg--movable': movable, 'msg--move-over': dropOver, 'msg--dragging': dragging, 'msg--swipe': swipeOn, 'msg--swiping': swipeDx !== 0, 'msg--swipe-armed': swipeArmed, 'msg--swipe-settle': swipeSettle, 'msg--prio': prioBadge, 'msg--selectable': topicSelect, 'msg--selecting': sel.selecting.value, 'msg--ticked': sel.ticked.value }"
    :style="swipeDx !== 0 ? { '--swipe-dx': `${swipeDx}px`, '--swipe-w': `${Math.abs(swipeDx)}px` } : undefined"
    :data-swipe-archive="swipeArchive ? 'true' : undefined"
    :data-swipe-hide="swipeLeft === 'hide' ? 'true' : undefined"
    :data-swipe-menu="swipeOn ? 'true' : undefined"
    tabindex="0"
    :data-msg-id="msg.msg_id || undefined"
    :data-ts="at || undefined"
    :data-task-id="msg.task_id || undefined"
    :data-opener="msg.is_parent !== 0 ? 'true' : undefined"
    :data-sent="msg.ts || undefined"
    :data-selected="selected ? 'true' : undefined"
    :data-ai="ai ? 'true' : undefined"
    :aria-current="selected ? 'true' : undefined"
    :aria-posinset="posinset || undefined"
    :aria-setsize="setsize || undefined"
    :aria-label="t('feed.card_aria', { who: whoOf(author), kind: kindLabel(String(msg.kind || 'note')) })"
    :aria-describedby="clickable ? 'feed-open-hint' : undefined"
    :data-movable="movable ? 'true' : undefined"
    :data-move-drop="topicMenu ? 'card' : undefined"
    :data-move-id="topicMenu ? (msg.task_id || undefined) : undefined"
    :data-move-ok="topicMenu && move.drag.value ? String(dropTarget) : undefined"
    :data-move-title="dropTarget ? title : undefined"
    :data-last-msg-id="lastMsgId || undefined"
    @click="onCardClick"
    @dblclick="onDblClick"
    @keydown="onCardKey"
    @contextmenu="onContextMenu"
    @pointerdown="onRowDown"
    @pointermove="onRowMove"
    @pointerup="onRowUp"
    @pointercancel="onRowCancel"
  >
    <!-- HUM-10 (owner, t1 topic 2d09e9c2): on mobile a swipe LEFT archives
         the topic, a swipe RIGHT opens the card's menu. The strip the card
         uncovers while it slides; armed (past the threshold) it says so.
         HUM-10 (t1 6fc56905): in the topic view a reply's LEFT hides it
         (this device only), so its strip shows the eye-off instead. -->
    <span
      v-if="swipeOn && swipeDx !== 0"
      class="msg-swipe-reveal"
      :class="swipeDir === 'menu' ? 'msg-swipe-reveal--start' : 'msg-swipe-reveal--end'"
      :data-testid="`swipe-${swipeDir}-reveal`"
      :data-armed="swipeArmed ? 'true' : undefined"
      aria-hidden="true"
    >
      <UiIcon :name="swipeDir === 'archive' ? 'archive' : swipeDir === 'hide' ? 'eye-off' : 'menu'" :size="20" />
      <span v-if="swipeArmed && swipeDir !== 'menu'" class="msg-swipe-reveal__text">{{ t(swipeDir === 'hide' ? 'feed.swipe_hide' : 'feed.swipe_archive') }}</span>
    </span>
    <!-- SPL-1134 (specs/045 §3.9): the drag handle, the card's first ~3 mm.
         A move starts from here only; the rest of the card clicks, selects
         and long-presses as before. -->
    <span
      v-if="movable && !sel.selecting.value"
      class="msg-move-handle"
      :class="{ 'msg-move-handle--denied': dragging && move.over.value && !move.over.value.ok }"
      data-testid="move-handle"
      :title="canMoveTopic ? t('feed.move.handle_channel') : t('feed.move.handle_topic')"
      aria-hidden="true"
      @pointerdown.stop="onHandleDown"
      @pointermove="handle.move"
      @pointerup="onHandleUp"
      @pointercancel="handle.cancel"
      @lostpointercapture="handle.cancel"
      @click.stop.prevent
      @contextmenu.stop.prevent
    />
    <!-- spec 186 4.1 / 4.6 (row M3): the select phase's box, at the card's
         left under the avatar, centred on the card's height (t1 a1329bac),
         on a channel's topic card only. A desktop shows it on
         hover and focus until one topic is ticked (H3), then on every card;
         a phone only once the selection is not empty (its menu's "Select"
         starts it, H4). SPL-6510: the box is 16 px; the label around it is
         its 24 px target (32 px on a phone): a click on the label's margin
         ticks the box, and neither reaches the card. -->
    <label
      v-if="topicSelect && (!mobile || sel.selecting.value)"
      class="msg-select-hit"
      data-test="topic-select-hit"
      @click.stop
      @pointerdown.stop
    >
      <input
        type="checkbox"
        class="msg-select-box"
        data-test="topic-select-box"
        :checked="sel.ticked.value"
        :aria-label="t('topic_select.select_row', { title })"
        :title="t('topic_select.select_row', { title })"
        @click.stop="sel.toggle($event)"
        @pointerdown.stop
      >
    </label>
    <!-- spec 150 B8b (SPL-9686): the discussion's priority, always, in the
         checkbox's place; it gives way to the checkbox while that shows -->
    <span v-if="prioBadge" class="msg-prio-at">
      <span
        class="msg-prio"
        role="img"
        data-testid="topic-priority-badge"
        :data-priority="priority"
        :aria-label="`${t('topic.priority.label')} ${t('topic.priority.badge', { n: priority })}`"
      >{{ t('topic.priority.badge', { n: priority }) }}</span>
    </span>
    <SpoolAvatar class="avatar" :id="author.id" :box="author.box" />
    <div class="msg-main">
      <!--
        the owner's settled row format, 2026-09-22: per message,
        sender -> recipient, and the arrow flips per row because BOTH ends are
        read from THIS message. A broadcast (ALL-0) has no recipient and shows
        the sender alone. SPL-981 (owner, 2026-09-26): so does a direct
        message (no channel): only the sender's avatar and name.
      -->
      <div class="msg-meta">
        <AgentBadge :id="author.id" :box="author.box || undefined" :split="mobile" />
        <!-- specs/036 FR-011: the human typed this at the agent's terminal -->
        <span
          v-if="author.via"
          class="msg-via-terminal"
          data-testid="msg-typed-by"
          :data-typed-by="author.id"
          :data-via="author.via"
          :title="t('feed.typed_by.title', { who: whoOf(author), agent: author.via })"
        >{{ t('feed.typed_by.badge', { agent: author.via }) }}</span>
        <!-- spec 067 rule 4: a channel copy of a person's DM answer -->
        <span
          v-if="msg.mirror_of"
          class="msg-via-terminal msg-via-dm"
          data-testid="msg-via-dm"
          :data-mirror-of="msg.mirror_of"
          :title="t('feed.via_dm')"
        >{{ t('feed.via_dm') }}</span>
        <!-- spec 042: tagged only to its author - no agent was asked -->
        <span
          v-if="msg.note_to_self"
          class="msg-via-terminal msg-note-to-self"
          data-testid="msg-note-to-self"
          :title="t('feed.note_to_self.title')"
        >{{ t('feed.note_to_self.badge') }}</span>
        <!-- one box on a phone (spec 086), no box of its own elsewhere -->
        <span v-if="recipient" class="msg-to">
          <span class="msg-to-arrow" aria-hidden="true">→</span>
          <SpoolAvatar class="avatar--to" :id="recipient.id" :box="recipient.box" :size="20" />
          <AgentBadge :id="recipient.id" :box="recipient.box || undefined" :split="mobile" />
        </span>
        <KindBadge :kind="String(msg.kind)" :msg="msg" :readonly="mirrored" />
        <!-- spec 179 B6: the topic's agents are paused (who, when, why on hover) -->
        <LazyPausedBadge v-if="cardPaused" :task-id="String(msg.task_id || '')" :card="msg" />
        <!-- spec 164 11.7: the boxes a pinned discussion runs on, on its card in the list -->
        <LazyTopicBoxPinsBadge v-if="cardPinned" :task-id="String(msg.task_id)" :channel="msg.channel || ''" />
        <!-- spec 189 D4 / C7: my own new topic, pinned at the list edge until I leave the channel -->
        <span
          v-if="pinnedNew"
          class="msg-prio msg-pinned-new"
          data-test="topic-pinned-new"
        >{{ t('feed.topic_list.pinned_new') }}</span>
        <!-- spec 068 L8: the seat that must deal with it; nothing while nobody is -->
        <span
          v-if="msg.responsible"
          class="msg-responsible"
          data-testid="msg-responsible"
          :data-responsible="msg.responsible"
          :title="t('feed.responsible.title', { seat: msg.responsible })"
        ><span aria-hidden="true">⚑ </span>{{ msg.responsible }}</span>
        <!-- bug B (4ecb4b0d): our own row is drawn the moment Send is pressed;
             until the hub's ack it says so, instead of a time that reads "posted" -->
        <span v-if="msg.pending" class="msg-time msg-time--sending" data-test="msg-sending" role="status" :data-waiting="msg.waiting ? 'network' : undefined">{{ msg.waiting ? t('composer.waiting_network') : t('composer.sending') }}</span>
        <!-- SPL-4731 (R7 W1): on a phone the date and HH:MM are two parts; a
             crowded line drops HH:MM whole (the title keeps the stamp). R7 W2:
             the hourglass is the last part, so it gives way whole first -->
        <span v-else-if="timeParts" class="msg-time msg-time--split" :data-test="sinceMs == null ? 'msg-iso-ts' : undefined" :title="timeTitle"><template v-if="timeParts.length > 1"><span class="msg-time__day">{{ timeParts[0] }}</span> <span class="msg-time__hm">{{ timeParts[1] }}</span></template><span v-else class="msg-time__hm">{{ timeParts[0] }}</span><LazyAwaitReply v-if="awaiting && !msg.waiting" :state="awaiting" /></span>
        <span v-else-if="!prioSorted" class="msg-time" :data-test="sinceMs == null ? 'msg-iso-ts' : undefined" :title="timeTitle">{{ time }}</span>
        <!-- SPL-1994 (owner, t1 72898ea2): no agent has answered yet; SPL-2026: from the
             click on Send, never on a send held for the network -->
        <LazyAwaitReply v-if="awaiting && !msg.waiting && !timeParts" :state="awaiting" />
        <span
          v-if="edited"
          class="msg-edited"
          data-test="msg-edited"
          :title="t('feed.edit.marker_title', { at: String(msg.edited_at) })"
        >{{ t('feed.edit.marker') }}</span>
        <!-- spec 080 FR-005: a reply draft waits for this topic -->
        <span
          v-if="hasDraft"
          class="msg-draft"
          data-testid="msg-draft"
          role="img"
          :title="t('composer.draft_mark')"
          :aria-label="t('composer.draft_mark')"
        ><UiIcon name="pencil" :size="12" /></span>
        <!-- Opening messages (is_parent 1) and replies (is_parent 0) are both
             this card. The emoji control is not gated on that flag. -->
        <span class="msg-actions">
          <!-- Tab: the card, then this link, then the menu. The emoji stays
               between them on screen (CSS order) and comes after the menu.
               The Open button paints immediately left of this link (order -1)
               and is reached after the emoji, so this link stays the first stop. -->
          <!-- SPL-982 (owner, topic 8296eeec): exactly "3 >>", no word; the
               name ("3 replies - Open topic") stays on aria-label and title -->
          <!-- CLE-77804 (topic 35053f95): the reader's own unread count before
               the total ("2/7 >>"); a plain total when none are unread ("7 >>"),
               never "0/7". SPL-2422 (owner, t1 89010926): the total counts the
               topic's first message too, which is 1 new for a reader who has not
               seen it ("1/1 >>"); "<new>/<total>" wears the channel row's badge
               (badge-unread), a step smaller and lighter. -->
          <button
            v-if="count > 0 || unreadCount > 0 || alwaysTopic"
            class="replies"
            type="button"
            data-test="topic-replies"
            :data-unread="unreadCount || undefined"
            :data-zero="count === 0 && unreadCount === 0 ? 'true' : undefined"
            :aria-label="repliesName"
            :title="repliesName"
            @click.stop="openReplies"
          >
            <span v-if="unreadCount > 0" class="badge-unread replies__new" data-test="topic-new"><span data-test="topic-unread">{{ unreadCount }}</span>/{{ total }}</span><template v-else>{{ total }}</template> &gt;&gt;
          </button>
          <button
            type="button"
            class="icon-btn msg-menu-btn"
            data-testid="msg-menu-btn"
            :aria-label="t('feed.msg_menu.label')"
            :title="t('feed.msg_menu.label')"
            :aria-expanded="menuOpen ? 'true' : 'false'"
            @click.stop="openMenuFromButton"
            @contextmenu.stop.prevent="openMenuFromButton"
          >
            <UiIcon name="menu" :size="16" />
          </button>
          <!-- SPL-1007 (owner, topic 70c82b54): on a phone the chips are half
               size, 3px after this glyph, INSIDE this button - one 44 px
               target that opens the emoji sheet (a pick there adds or
               removes), since two 44 px targets cannot sit 3px apart -->
          <button
            type="button"
            class="icon-btn"
            :class="{ 'msg-emoji-btn--chips': phoneChips }"
            data-testid="msg-emoji-btn"
            :aria-label="phoneChips ? emojiBtnName : t('feed.emoji.add')"
            :title="t('feed.emoji.add')"
            :aria-expanded="pickerOpen ? 'true' : 'false'"
            :disabled="!msg.msg_id || !!msg.pending || opening || mirrored"
            @click.stop="openPickerFromButton"
          >
            <UiIcon name="smile" :size="16" />
            <span v-if="phoneChips" class="msg-reactions msg-reactions--phone" data-testid="msg-reactions" aria-hidden="true">
              <span
                v-for="chip in chips"
                :key="chip.emoji"
                class="msg-reaction"
                data-testid="msg-reaction"
                :data-emoji="chip.emoji"
                :data-count="chip.count"
                :data-mine="chip.mine ? 'true' : undefined"
                :title="chipTitle(chip)"
              >
                <span>{{ chip.emoji }}</span>
                <span v-if="chip.showCount" class="msg-reaction__n">{{ chip.count }}</span>
              </span>
            </span>
          </button>
          <button
            v-if="topicLink && !titleOnly"
            class="icon-btn icon-btn--accent"
            type="button"
            data-test="open-topic"
            :aria-label="t('feed.open_topic')"
            :title="t('feed.open_topic')"
            @click="$emit('open-topic', msg)"
          >
            <UiIcon name="open" :size="16" />
          </button>
        </span>
        <!-- SPL-982 (owner, topic 8296eeec): the reactions sit in the header,
             3px after the Add-emoji icon; one chip per emoji, its count from 2
             people on, and its tooltip names who reacted.
             CLE-77873 (owner, t1 d6c9661e): the titles view keeps this header
             line and its smile, so it keeps the chips too. Hiding them there
             (an SPL-943 gate from when they were a strip under the body) made
             every pick a silent toggle: added, removed, added, nothing seen. -->
        <span v-if="chips.length && !mobile" class="msg-reactions" data-testid="msg-reactions">
          <button
            v-for="chip in chips"
            :key="chip.emoji"
            type="button"
            class="msg-reaction"
            data-testid="msg-reaction"
            :data-emoji="chip.emoji"
            :data-count="chip.count"
            :data-mine="chip.mine ? 'true' : undefined"
            :aria-label="chip.mine ? t('feed.emoji.mine', { emoji: emojiLabel(chip.emoji) }) : t('feed.emoji.chip', { emoji: emojiLabel(chip.emoji), n: chip.count })"
            :title="chipTitle(chip)"
            :disabled="busy || !msg.msg_id || !!msg.pending || mirrored"
            @click.stop="popChip($event, chip.emoji)"
          >
            <span aria-hidden="true">{{ chip.emoji }}</span>
            <span v-if="chip.showCount" class="msg-reaction__n">{{ chip.count }}</span>
          </button>
        </span>
        <span class="msg-meta-spacer" aria-hidden="true" />
      </div>
      <!-- spec 196 3.2 / 3.3 (row T5b, form 115fd5b2 #3A): a topic card's
           tags, read-only; a chip opens /tag/<slug> (never the topic). No
           + here: tags are edited in the open topic's header. Row T6
           (poll bdbd5ee3 #4 B): a tag reads #name, its name "Tag name". On /tag/ the
           card also names its channel, since the list spans channels. -->
      <!-- spec 212 M3 (5.2): a message's own tags in the same slot, on every card of an open
           topic (no is_parent gate), keyed by msg_id; a click filters the discussion by it -->
      <p v-if="channelPill || cardTags.length || msgTags.length" class="msg-tags" data-testid="topic-tag-chips">
        <NuxtLink
          v-if="channelPill"
          class="msg-tag msg-tag--channel"
          data-testid="topic-channel-pill"
          :data-channel="msg.channel"
          :to="localePath({ path: '/channel/' + msg.channel, query: { topic: msg.task_id } })"
          :aria-label="t('topic_tags.channel_link_aria', { channel: '#' + msg.channel })"
          :title="t('topic_tags.channel_link_aria', { channel: '#' + msg.channel })"
          @click.stop
        >#{{ msg.channel }}</NuxtLink>
        <NuxtLink
          v-for="tag in cardTags"
          :key="tag"
          class="msg-tag"
          data-testid="topic-tag-chip"
          :data-tag="tag"
          :to="localePath('/tag/' + encodeURIComponent(tag))"
          :aria-label="t('topic_tags.chip_aria', { tag })"
          @click.stop
        >#{{ tag }}</NuxtLink>
        <button
          v-for="tag in msgTags"
          :key="'m:' + msg.msg_id + ':' + tag"
          type="button"
          class="msg-tag msg-tag--msg"
          data-testid="msg-tag-chip"
          :data-tag="tag"
          :aria-pressed="msgTagStore.active.includes(tag)"
          :aria-label="t('message_tags.chip_aria', { tag })"
          :title="t('message_tags.chip_aria', { tag })"
          @click.stop="msgTagStore.add(tag)"
        >#{{ tag }}</button>
      </p>
      <!-- SPL-1024: a card moved to this channel names its home channel, a
           moved reply the topic it came from. Its own line under the author
           row: inside that no-wrap row a narrow pane squeezed it to nothing. -->
      <p
        v-if="movedText"
        class="msg-moved"
        data-testid="msg-moved"
        :data-moved-from="movedFrom"
        :title="movedText"
      >{{ movedText }}</p>
      <!-- spec 067 rule 3: a DM about a channel topic says which, linked to it -->
      <p
        v-if="dmRef"
        class="msg-moved msg-dm-ref"
        data-testid="msg-dm-ref"
        :data-ref-task-id="msg.ref_task_id"
      ><NuxtLink :to="localePath('/m/' + encodeURIComponent(String(msg.ref_task_id || '')))" :title="dmRefTip" @click.stop>{{ dmRefText }}</NuxtLink></p>
      <!-- dc6d5e3f: a channel line between the reader and this DM's agent, shown
           here as a pointer - one stored reply, opened in its topic -->
      <p
        v-if="msg.pointer && msg.channel"
        class="msg-moved msg-dm-ref"
        data-testid="msg-dm-pointer"
        :data-pointer-task-id="msg.task_id"
      ><NuxtLink :to="localePath(`/m/${msg.msg_id}`)" :title="pointerTip" @click.stop>{{ pointerText }}</NuxtLink></p>
      <!--
        the row BECOMES the box ("the msg becomes once again a
        textbox"), pre-filled with the old body. The rendered body is NOT
        replaced while saving and NOT replaced on failure — the new text
        reaches the screen only when the hub's answer arrives and the row
        itself changes underneath us (message-edit-v1 §5).
      -->
      <!--
        (specs/033 FR-020..FR-026): a level-1 card in the middle pane
        takes the pane's height mode. `titles` is the first 90 characters on one
        line; `rows` clips the body and its attachments (pictures and link
        previews too, SPL-2121) at 5 text rows, and a grip under it
        drags it taller (the omnibox's grip, re-drawn here, not shared); `full`
        and a host that passes no mode shows all of it.
      -->
      <div
        v-if="titleOnly"
        class="msg-title"
        data-testid="card-title"
      >
        <!-- SPL-9232: an #issues topic's opening line is one link to its issue (owner d649bfbd) -->
        <NuxtLink v-if="opening" class="msg-title__text msg-issue-open" data-test="issue-opening-link" :data-issue-key="msg.issue_key" :to="issueTo" :title="titleText" :aria-label="t('issues_channel.open_issue', { key: msg.issue_key })" @click.stop>{{ msg.body }}</NuxtLink>
        <span v-if="!opening" class="msg-title__text" :title="titleText"><MessageRuns :parts="titleParts" /></span>
        <FileAttachment
          v-for="(f, i) in files"
          :key="'title-' + String(f.file_id || f.path || i)"
          icon-only
          :file="f"
        />
      </div>
      <div
        v-else
        ref="clipEl"
        class="card-body"
        :class="{ 'card-clip': clipOn, 'card-clip--cut': clipOn && clipped }"
        :style="clipStyle"
        :data-clip="clipOn ? (clipped ? 'cut' : 'fits') : undefined"
        data-testid="card-body"
      >
        <div ref="clipInner" class="card-body__inner">
          <!-- SPL-985: @ opens the shared picker in the edit box too -->
          <div v-if="editing" class="mention-anchor">
            <!-- HUM-24 (CLE-77879): say it is an edit, not a new post -->
            <p class="msg-edit-mode" data-test="msg-edit-mode"><UiIcon name="pencil" :size="14" /><span>{{ t('feed.edit.mode') }}</span></p>
            <textarea
              ref="editEl"
              class="msg-edit-box"
              data-test="msg-edit-box"
              :value="draft"
              :rows="2"
              :disabled="saving"
              :aria-label="t('feed.edit.label')"
              :aria-describedby="editHintId"
              autocomplete="off"
              spellcheck="true"
              @input="draft = ($event.target as HTMLTextAreaElement).value; editMp.sync()"
              @click="editMp.sync"
              @keyup="editMp.sync"
              @blur="editMp.close"
              @keydown="onEditKey"
            />
            <MentionList :picker="editMp" />
          </div>
          <p v-else-if="opening" class="msg-issue-open__p"><NuxtLink class="msg-issue-open" data-test="issue-opening-link" :data-issue-key="msg.issue_key" :to="issueTo" :aria-label="t('issues_channel.open_issue', { key: msg.issue_key })" @click.stop>{{ msg.body }}</NuxtLink></p>
          <!-- SPL-9686: the empty click listener makes the text a touch target of
               its own. Without one Chrome moves a touch on the first line, up to
               about 10 px under a header button, onto that button, and a long
               press there selects no text -->
          <MessageBody v-else :body="String(msg.body || '')" :at="msg.ts" no-previews @click="() => {}" />
          <FileAttachment
            v-for="(f, i) in files"
            :key="String(f.file_id || f.path || i)"
            :file="f"
            :remove="filesRemovable ? () => removeFile(f) : undefined"
          />
          <!-- owner t1 c7ddbf83 ("5 rows should always be 5 rows in size"):
               the cards of the body's internal links sit INSIDE the clip box,
               so the 5-row clip, its fade and its grip count them like text
               (it replaces topic e1f8f797's "under the clip"); titles mode has
               no body, so no preview adds height there -->
          <LinkPreviewsLazy v-if="!editing && linkPreviews.length" :refs="linkPreviews" />
        </div>
      </div>
      <button
        v-if="clipOn && (clipped || userPx != null)"
        type="button"
        class="card-grip"
        data-testid="card-grip"
        :aria-label="t(clipped ? 'feed.clip.grip_more' : 'feed.clip.grip_less')"
        :title="t('feed.clip.grip_hint')"
        :aria-expanded="clipped ? 'false' : 'true'"
        @pointerdown="startGrip"
        @click.stop="onGripClick"
        @keydown="onGripKey"
      />
      <!-- SPL-2087: a card with no grip keeps the grip's room, so under the
           row cap a 1-row card ends where a cut card's grip ends -->
      <div v-else-if="clipOn" class="card-grip card-grip--room" aria-hidden="true" data-testid="card-grip-room" />
      <p v-if="editing" :id="editHintId" class="muted msg-edit-hint">
        {{ saving ? t('feed.edit.saving') : t('feed.edit.hint') }}
      </p>
      <!-- SPL-5057: a way out that needs no Esc key (a phone has none).
           SPL-7361 (owner HUM-10, t1 1b0cc8ad, msg f44c1cb7): icons, not
           text, the two of about the same size: the card toolbar's square
           icon-btn, its name on aria-label and title -->
      <div v-if="editing" class="msg-edit-actions">
        <button
          type="button"
          class="icon-btn"
          data-test="msg-edit-cancel"
          :aria-label="t('common.cancel')"
          :title="t('common.cancel')"
          :disabled="saving"
          @click.stop="cancelEdit"
        ><UiIcon name="x" :size="16" /></button>
        <button
          type="button"
          class="icon-btn icon-btn--accent"
          data-test="msg-edit-save"
          :aria-label="t('docs.ws.save')"
          :title="t('docs.ws.save')"
          :disabled="saving"
          @click.stop="save"
        ><UiIcon name="check" :size="16" /></button>
      </div>
      <p v-if="editError" class="msg-edit-error" role="alert" data-test="msg-edit-error">
        <UiIcon name="alert-triangle" :size="14" />
        <span>{{ t(editError) }}</span>
      </p>
      <p v-if="aiError" class="msg-edit-error" role="alert" data-testid="msg-ai-error">
        <UiIcon name="alert-triangle" :size="14" />
        <span>{{ t(aiError) }}</span>
      </p>
      <p v-if="reactError" class="msg-edit-error" role="alert" data-testid="msg-emoji-error">
        <UiIcon name="alert-triangle" :size="14" />
        <span>{{ reactError }}</span>
      </p>
    </div>
    <!-- mounted on open only: the menu is not in the initial JS (specs/027) -->
    <LazyMessageMenu
      v-if="menuOpen"
      :open="menuOpen"
      :x="menuPoint.x"
      :y="menuPoint.y"
      :editable="!!editable && !editing && !opening"
      :merge-prev="!!mergePrev"
      :merge-next="!!mergeNext"
      :parent="showParent"
      :parent-kind="parentKind"
      :topic-archive="showTopicArchive"
      :pane-archive="paneArchiveReply"
      :topic-delete="showTopicDelete"
      :kind="kindSettable"
      :move-channel="canMoveTopic"
      :merge-topic="canMoveTopic"
      :move-topic="canMoveMsg"
      :promote-topic="canPromoteMsg"
      :make-issue="canMakeIssue"
      :to-task="canMakeTask"
      :hide="menuHide"
      pdf
      forward
      :forward-lock="forwardLock"
      :topic-pdf="topicPdf"
      :loops="showTopicLoops"
      :tasks="showTopicTasks"
      :edit-tags="tagsEditable && !opening"
      :pause="menuPause"
      :topic-select="topicSelect"
      :unread="topicMenu && !inPane && unreadCount > 0"
      :locks="menuLocks"
      :readonly="mirrored"
      :ai-msg="msg"
      :ai-fail="onAiFail"
      @close="closeMenu()"
      @escape="rowEl?.focus({ preventScroll: true })"
      @open="onMenuOpen"
      @mark-read="onMarkRead"
      @parent="onMenuParent"
      @edit="onMenuEdit"
      @copy="copyMessageLink"
      @merge-prev="onMerge('previous')"
      @merge-next="onMerge('next')"
      @delete="onMenuDelete"
      @archive="onMenuArchive"
      @delete-topic="onMenuDeleteTopic"
      @reply="onMenuReply"
      @react="onMenuReact"
      @copy-text="copyBody"
      @kind="onMenuKind"
      @move-channel="openMovePicker('channel')"
      @move-topic="openMovePicker('topic')"
      @merge-topic="openMovePicker('merge')"
      @promote-topic="onPromote"
      @make-task="onMakeTask"
      @make-issue="onMakeIssue"
      @hide-flow="onMenuHide"
      @export-pdf="onExportPdf"
      @forward="forwardOpen = true"
      @export-topic-pdf="onExportTopicPdf"
      @topic-loops="loopsOpen = true"
      @edit-tags="onMenuEditTags"
      @topic-pause="cardPause.set(true)"
      @topic-resume="cardPause.set(false)"
      @topic-free="cardFree.run($event)"
      @topic-close="cardFree.close($event)"
      @topic-select="sel.toggle(null, true)"
    />
    <!-- spec 182 L3: Discussion loops…, mounted when picked -->
    <LazyTopicLoopsDialog
      v-if="loopsOpen"
      v-model:open="loopsOpen"
      :task-id="String(msg.task_id || '')"
      :channel="String(msg.channel || '')"
    />
    <!-- SPL-7064: Close / Discard's confirm, while this card asks it -->
    <LazyTopicCloseConfirm v-if="closeAsk?.where === cardFree.where" />
    <!-- SPL-1024: Move to channel… / Move to topic…, mounted when picked -->
    <LazyMovePickerDialog
      v-if="movePicker"
      :open="Boolean(movePicker)"
      :mode="movePicker"
      :msg="msg"
      :topic-task="moveCtx?.topic || ''"
      @update:open="(v: boolean) => { if (!v) movePicker = '' }"
    />
    <!-- spec 185 F3: Forward…, mounted when picked (its code is not in the initial JS) -->
    <LazyForwardPickerDialog v-if="forwardOpen" v-model:open="forwardOpen" :msg="msg" />
    <!-- SPL-983: mounted when Delete is picked on a topic card, not before.
         CLE-77840: eager code (not Lazy), as the Delete KEY opens it: a lazy
         chunk is gone on a tab older than the last deploy and the chunk-reload
         would reload the page instead of asking. -->
    <TopicDeleteDialog
      v-if="topicDeleteOpen"
      v-model:open="topicDeleteOpen"
      :msg-id="topicDeleteMsgId || String(msg.msg_id || '')"
      @deleted="onTopicDeleted"
    />
    <!-- SPL-1001: the menu's Delete asks first; mounted only when picked
         (eager code, CLE-77840, as above) -->
    <MessageDeleteDialog
      v-if="msgDeleteOpen"
      v-model:open="msgDeleteOpen"
      @confirm="onMsgDeleteConfirm"
    />
    <!-- mounted only while open (CLE-35075): a closed picker per card cost an
         overlay registration, a watcher and a Teleport on every card -->
    <LazyEmojiPicker
      v-if="pickerOpen"
      :open="pickerOpen"
      :x="pickerAt.x"
      :y="pickerAt.y"
      @close="pickerOpen = false"
      @choose="pickEmoji"
    />
  </article>
</template>

<script setup lang="ts">
/* r13-01: each part of the card is a composable (src/composables/useCard*.ts);
   the header and the menu flags stay here; r19-04: pointer / click routing is useCardPointer.ts. */
import { formatIsoTs, formatMsgListTs, formatTopicTs, headerRecipientOf, phoneCardTime, shownPerson } from '~/utils/channel-feed.mjs'
import { useMobileStack } from '~/composables/useMobileStack'
import { useHumanNames } from '~/composables/useHumanNames'
import { activityOf } from '~/utils/feed.mjs'
import { forwardLockKey } from '~/utils/msg-menu.mjs'
import { topicCounts } from '~/utils/topic-counts.mjs'
import { isEdited } from '~/utils/msg-edit.mjs'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { useDrafts } from '~/composables/useDrafts'
import { useMessageMenu } from '~/composables/useMessageMenu'
import { useAccessStore } from '~/stores/access'
import { useOmniboxStore } from '~/stores/omnibox'
import { isTopicCard, mayArchiveTopic, mayChangeTopic, paneArchiveOffer, paneArchiveSwipe } from '~/utils/topic-archive.mjs'
import { useTopicPause } from '~/composables/useTopicPause'
import { topicBoxPins } from '~/utils/topic-box-pin-state.mjs'
import { useTopicFree } from '~/composables/useTopicFree'
import { useTopicCloseAsk } from '~/composables/useTopicCloseAsk'
import { useDeleteUndo } from '~/composables/useDeleteUndo'
import { isAiMessage, typedByAuthor } from '~/utils/typed-by.mjs'
import { canMakeTask as mayMakeTask, canSetKind } from '~/utils/msg-kind.mjs'
import { ownerAllows } from '~/utils/access.mjs'
import { POLL_HOST } from '~/utils/poll-fence.mjs'
import { BODY_TIME_AT } from '~/utils/body-times.mjs'
import MessageRuns from '~/components/MessageRuns.vue'
import type { CardClipMode } from '~/composables/useCardClip'
import { LinkPreviewsLazy } from '~/composables/useLinkPreviewRefs'
import { useCardReactions } from '~/composables/useCardReactions'
import { playTapAnim } from '~/composables/useTapAnim'
import { useCardEdit } from '~/composables/useCardEdit'
import { useCardHeight, useCardTitle } from '~/composables/useCardHeight'
import { useCardMakeTask, useCardMessageActions, useCardTopicActions } from '~/composables/useCardTopicActions'
import { useCardExportPdf, useCardExportTopicPdf, useCardMenuActions } from '~/composables/useCardMenuActions'
import { useCardNotes } from '~/composables/useCardNotes'
import { useCardLongPress, useCardSwipe, useCardSwipeFlags } from '~/composables/useCardSwipe'
import { useCardMove, useCardMoveFlags } from '~/composables/useCardMove'
import { useCardTouchLift } from '~/composables/useCardTouchLift'
import { useCardClick, useCardRowPointer } from '~/composables/useCardPointer'
import { useCardKeys } from '~/composables/useCardKeys'
import { canReincarnate } from '~/utils/msg-shortcuts.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { noteError } from '~/composables/errorJournal.mjs'
import { useChannelStore } from '~/stores/channel'
import { TOPIC_PRIORITY_DEFAULT, topicPriority } from '~/utils/topic-list-order.mjs'
import { useCardTopicSelect } from '~/composables/useTopicSelect'
import { useTopicTagsStore } from '~/stores/topic-tags'
import { useMessageTagsStore } from '~/stores/message-tags'
import { afterSheetBack, requestTagEdit } from '~/composables/useTopicTagEdit'
import { productPath } from '~/utils/signed-out-redirect.mjs'

import type { FileRef, ReactionUpdate, SpoolMessage } from '~/types/spool'

const props = defineProps<{
  msg: SpoolMessage
  count?: number
  /** CLE-77804 (topic 35053f95): the reader's unread reply count for this topic. */
  unread?: number
  /** SPL-2422: the topic's first message is unseen by the reader (openerUnseen) - 1 more new. */
  openerNew?: boolean
  /** SPL-2506: the hub's unread for this topic (Flow key t:<task_id>); the card never shows fewer. */
  hubUnread?: number
  alwaysTopic?: boolean
  posinset?: number
  setsize?: number
  topicLink?: boolean
  /** the whole row opens its topic (pointer and keyboard). */
  clickable?: boolean
  /** the row the open topic is rooted at */
  selected?: boolean
  /** Date.now() at topic open (ticks while open): `yyyy-mm-dd HH:MM:SS sent <age>` */
  sinceMs?: number
  /** offer the `e` shortcut on this row (author-only; the host decides). */
  editable?: boolean
  /** The older message in this same thread, when this row may be folded into it. */
  mergePrev?: SpoolMessage | null
  /** The newer message in this same thread, when this row may be folded into it. */
  mergeNext?: SpoolMessage | null
  /** The task the list itself shows (#lobby), so a card's link names the right topic. */
  currentTaskId?: string | null
  /** titles / 5 rows / full. Omitted = show the whole card. */
  clipMode?: CardClipMode
  /** SPL-983: a middle-pane card, where Archive / Delete (the topic) may be offered. */
  topicMenu?: boolean
  /** SPL-1024: a thread row of an open topic, which may be moved to another
      topic (dragged onto a middle card, or Move to topic…). `channel` is the
      pane's channel for a row that names none, `opener` the card the pane
      was opened on (never movable), `topic` the pane's task. */
  moveCtx?: { channel?: string | null, opener?: string, topic?: string } | null,
  /** HUM-10 (owner, t1 7de82b71): a topic pane's latest message, the one
      whose left swipe archives the topic. Set only in a topic pane, with paneOpener. */
  lastMsgId?: string
  /** ... and that pane's opening card: the archive permission is the topic's,
      read on it, never on the reply. undefined outside a topic pane. */
  paneOpener?: SpoolMessage | null
  /** SPL-1994: this post (or this topic row's topic) waits for an agent's answer. */
  awaiting?: 'spin' | 'wait' | null
  /** spec 189 D4: the viewer's own new topic, pinned at the topic list's edge (the "new" badge). */
  pinnedNew?: boolean
  /** spec 186 7.1.6 (row M3): a channel's topic card the select phase may tick (LiveFeed decides). */
  topicSelect?: boolean
  /** spec 212 5.2 (SPL-9441): a message of another topic shown in the issue
      window; it offers reading, copying and opening its source, nothing that
      changes it (kind, task, issue, reactions, AI actions; editable is off) */
  mirrored?: boolean
  /** SPL-10430: a comment in an open issue, with the issue's names for its hide marks
      (its discussion, its key): a left swipe and the menu hide it on this device. */
  inIssue?: string[]
  /** spec 212 M3 (R7 W1): show the message's own tags as filter chips. Only a host with a
      MessageTagFilter passes it (TopicPane / LiveTopicPane via LiveFeed, the filter itself). */
  msgTagChips?: boolean
  /** SPL-9665 (spec 150 B8a): the sort of the channel's discussion list this card is
      drawn in (useTopicListChoice). Only MessageFeed passes it, through LiveFeed; every
      other host (an open topic, /tag/, search, Favorites, a DM) leaves it out. */
  listSort?: string
}>()
const emit = defineEmits<{ 'open-topic': [msg: SpoolMessage], edited: [msg: SpoolMessage], deleted: [msg: SpoolMessage], reacted: [update: ReactionUpdate] }>()

const repliesName = computed(() => {
  const base = `${t('feed.replies', { n: props.count ?? 0 }, props.count ?? 0)} - ${t('feed.open_topic')}`
  /* CLE-77804: announce the unread part the bold number shows visually */
  return unreadCount.value > 0 ? `${t('feed.replies_unread', { n: unreadCount.value })}, ${base}` : base
})
/** The replies link opens this topic on the right. The left tab stays as it was. */
function openReplies() {
  emit('open-topic', props.msg)
}
/* SPL-1637: the form in the body answers THIS message; its "Chat about this"
   opens the topic as Reply does (a thread line is already in it) */
provide(POLL_HOST, { msg: () => props.msg, open: () => { if (props.clickable) openReplies() } })
provide(BODY_TIME_AT, () => props.msg.ts)

const { t, te } = useI18n({ useScope: 'global' })
const people = useHumanNames()
function whoOf(p: { id?: string, box?: string } | null | undefined) {
  if (!p?.id) return t('feed.unknown_author')
  return shownPerson(p.id, p.box, people.names.value)
}
/** specs/036 FR-011: who the row is shown as (the typist, for a terminal line). */
const author = computed(() => typedByAuthor(props.msg))
/* HUM-24: an AI agent's row is tinted and badged (a typed-as-human line is not) */
const ai = computed(() => isAiMessage(props.msg))
/** v:1 kind in words (feed.kind.*); an unknown kind shows as sent. */
const kindLabel = (k: string) => (te('feed.kind.' + k) ? t('feed.kind.' + k) : k)
/* a topic card is ordered by its LAST activity, so it shows that
   moment — a card that sits above another must not print an older time. */
const at = computed(() => activityOf(props.msg))
/*
 * The message list prints `yyyy-mm-dd HH:MM`: no T, no seconds, no Z.
 * The thread pane keeps its own clock (`sinceMs`).
 */
const fullTime = computed(() => (
  props.sinceMs != null
    ? formatTopicTs(at.value, props.sinceMs, (when: string, age: string) => t('feed.time_sent', { at: when, age }))
    : formatMsgListTs(at.value)
))
/* SPL-1000 (owner, "on mobile only"): a phone drops this year's `2026-`;
   SPL-1007: and today's date too, so a message from today shows only its
   time. The hover keeps the whole value. Desktop prints fullTime unchanged. */
const mobile = useMobileStack().isMobile
const time = computed(() => (mobile.value ? phoneCardTime(fullTime.value, at.value) : fullTime.value))
/* SPL-4731 (R7 W1, c-002 send-back): a phone list card's "09-18 13:04" as
   [day, HH:MM]; R7 W2: today's "13:04" is the one part [HH:MM], with the
   same never-cut floor */
const timeParts = computed(() => {
  if (prioSorted.value || !mobile.value || props.sinceMs != null || !time.value) return null
  const i = time.value.lastIndexOf(' ')
  return i > 0 ? [time.value.slice(0, i), time.value.slice(i + 1)] : [time.value]
})
/* CLE-77840: always titled - the time may be cut short with an ellipsis */
const timeTitle = computed(() => (props.sinceMs == null ? formatIsoTs(at.value) : (time.value !== fullTime.value ? fullTime.value : time.value)))
/* SPL-981: a direct message shows only its sender; channel rows keep sender -> recipient */
const recipient = computed(() => headerRecipientOf(props.msg))
const files = computed(() => (Array.isArray(props.msg.files) ? props.msg.files : []) as FileRef[])
const count = computed(() => props.count || 0)
/* the unread replies are capped at the replies (a stale snapshot never shows n/less-than-n);
   SPL-2422: the first message is counted too; SPL-2506: never below the hub's t: key (topicCounts) */
const counts = computed(() => topicCounts(count.value, Number(props.unread) || 0, Boolean(props.openerNew), Number(props.hubUnread) || 0))
const unreadCount = computed(() => counts.value.unseen)
const total = computed(() => counts.value.total)
const edited = computed(() => isEdited(props.msg))
/* spec 150 B8 (panel D11): a topic's opening card shows its priority as a
   small badge. The client's last value for the topic
   (a list or topic read, a set, a live frame: topicPriorityOf, B7) first,
   else the hub's on the channel's topic totals (channel.priorityFor, B6). */
const prioApi = useSpoolApi()
const prioChannel = useChannelStore()
const prioNoted = ref(0)
const offPrio = prioApi.onTopicPriority((id) => { if (id === String(props.msg.task_id || '')) prioNoted.value++ })
onUnmounted(offPrio)
const priority = computed(() => {
  void prioNoted.value
  const id = String(props.msg.task_id || '')
  return id ? topicPriority(prioApi.topicPriorityOf(id) ?? prioChannel.priorityFor(id)) : TOPIC_PRIORITY_DEFAULT
})
/* SPL-9665 (owner, t1 8359ccff msg 5cbde351): a list sorted by priority shows no
   update time; Sending and the awaited mark stay (they are no update time).
   B8b (SPL-9686, msg 5ee7ac63): the label is on every opening card, in every
   sort, the default 3 too */
const prioSorted = computed(() => props.listSort === 'priority' && props.msg.is_parent !== 0)
const prioBadge = computed(() => props.msg.is_parent !== 0)
/* spec 196 (row T5b): the tags of a middle-pane topic card, from the tag
   store (a /tag/ read, a write, a topic_tags frame); the channel pill on /tag/ only */
/* SPL-9232 (spec 039): the derived opening of an #issues topic, "<KEY> <title>":
   a link to the issue, and no edit, emoji, move, kind, archive or delete (it is no stored message) */
const opening = computed(() => props.msg.opening === true && Boolean(props.msg.issue_key))
const issueTo = computed(() => localePath({ path: '/issues', query: { issue: String(props.msg.issue_key || '') } }))
const tagStore = useTopicTagsStore()
const tagCard = computed(() => Boolean(props.topicLink) && props.msg.is_parent !== 0 && Boolean(props.msg.task_id))
const cardPinned = computed(() => tagCard.value && Boolean(topicBoxPins.get(String(props.msg.task_id))?.length))
const cardTags = computed(() => (tagCard.value ? tagStore.tagsByTask[String(props.msg.task_id)] || [] : []))
/* spec 212 M3: the message's own tags, only where a tag filter can show them (R7 W1: the host
   opts in; never a middle-pane topic card, the Issues page or BornTopics) */
const msgTagStore = useMessageTagsStore()
const msgTags = computed(() => (!props.msgTagChips || props.topicLink || !Array.isArray(props.msg.tags) ? [] : props.msg.tags))
const cardRoute = useRoute()
const channelPill = computed(() => tagCard.value && Boolean(props.msg.channel) && /^\/tag\/[^/]+$/.test(productPath(cardRoute.path)))

/* spec 179 B6: a topic card shows its pause, and its menu offers Pause / Resume agents (3.1: who may archive) */
const cardPause = useTopicPause(() => String(props.msg.task_id || ''), () => props.msg, () => (props.msg as { archived_at?: string }).archived_at)
const cardPaused = computed(() => props.msg.is_parent !== 0 && Boolean(cardPause.pause.value))
/* no entry where the hub refuses whoever asks: the lobby task's own card, an archived topic (R7 W1, W2) */
const menuPause = computed(() => (props.topicMenu && !opening.value && isTopicCard(props.msg) && cardPause.offered.value ? { paused: cardPaused.value, allowed: cardPause.allowed.value } : undefined))
/* spec 186 7.1.9 (SPL-7064): the same entry gate offers Free up resources and Close lanes */
const cardFree = useTopicFree(() => String(props.msg.task_id || ''), () => String(props.msg.msg_id || ''))
const closeAsk = useTopicCloseAsk()

/* the template refs: the row, the edit box, and the clip box with its content */
const rowEl = ref<HTMLElement | null>(null)
const editEl = ref<HTMLTextAreaElement | null>(null)
const clipEl = ref<HTMLElement | null>(null)
const clipInner = ref<HTMLElement | null>(null)
const removing = ref(false)
const editError = ref('')
const localePath = useLocalePath()
const msgEdit = useMessageEdit()
const { canEdit, viewerId: editorId, removeAttachment } = msgEdit
const { editing, saving, emptyAsk, editHintId, draft, editMp, startEdit, closeEdit, onEditKey, save, cancel: cancelEdit } = useCardEdit({ props, emit, rowEl, editEl, editError }, msgEdit)
/* The same message can sit in the middle list and the topic pane at once.
   The menu id has to be this card, not the msg_id, or both menus open. */
const menuKey = useId()
const menu = useMessageMenu(() => menuKey)
const { open: menuOpen, point: menuPoint, openAt: openMenuAt, close: closeMenu } = menu
const {
  viewerId, pickerOpen, pickerAt, busy, reactError, chips, emojiLabel, chipTitle, phoneChips, emojiBtnName, openPickerFromButton, onReact,
} = useCardReactions(props, emit, rowEl, mobile, menu)
/* SPL-2714 (animations plan row 03): a tapped chip pops once, at the tap */
function popChip(ev: MouseEvent, emoji: string) {
  if (ev.currentTarget instanceof HTMLElement) playTapAnim(ev.currentTarget, 'pop')
  void onReact(emoji)
}
/* a pick from the emoji sheet (a phone's only way to react) pops its chip
   once the toggle is back; a removed last one has no chip and plays nothing */
async function pickEmoji(emoji: string) {
  await onReact(emoji)
  await nextTick()
  const chip = [...(rowEl.value?.querySelectorAll<HTMLElement>('.msg-reaction') || [])].find((el) => el.dataset.emoji === emoji)
  if (chip) playTapAnim(chip, 'pop')
}
function onMenuReact() {
  closeMenu()
  pickerAt.value = { x: 0, y: 0 }
  pickerOpen.value = true
}

/* spec 080 FR-005: a topic card whose topic holds the member's reply draft */
const drafts = useDrafts()
const hasDraft = computed(() => props.msg.is_parent !== 0 && Boolean(props.msg.task_id) && drafts.has('t:' + String(props.msg.task_id)))
/* SPL-1560: the X on each file card, for whoever may edit the message: its
   author only (SPL-5570; the hub checks the same rule). The
   changed row goes to every store; `edited` tells a host that holds its own
   copy (the issue comments). */
const filesRemovable = computed(() => Boolean(props.editable) && canEdit(props.msg))
async function removeFile(f: FileRef) {
  const rows = await removeAttachment(String(f.file_id || f.sha256 || ''))
  const row = rows.find((r) => r.msg_id === props.msg.msg_id)
  if (row) emit('edited', { ...props.msg, ...row })
}
/* SPL-983 (specs/041 §3.3) / CLE-77819: Delete is the author, the tenant owner
   or an admin; Archive also a member the card is addressed to. The hub
   re-checks; this only decides what the menu offers. */
const access = useAccessStore()
const showTopicDelete = computed(() => Boolean(props.topicMenu) && !opening.value && mayChangeTopic(props.msg, editorId.value, access.me))
/* HUM-10 (owner, t1 bb0091f1): in a topic pane every message's menu offers
   Archive topic, on the opener's permission; elsewhere the topic card does */
const inPane = computed(() => props.paneOpener !== undefined)
const showTopicArchive = computed(() => !opening.value && (inPane.value
  ? paneArchiveOffer(props.msg, props.paneOpener, editorId.value, access.me)
  : Boolean(props.topicMenu) && mayArchiveTopic(props.msg, editorId.value, access.me)))
/* ... the left swipe stays on the pane's latest message (t1 7de82b71) */
const swipeTopicArchive = computed(() => (inPane.value
  ? paneArchiveSwipe(props.msg, props.lastMsgId || '', props.paneOpener, editorId.value, access.me)
  : showTopicArchive.value))
/* ... on a reply (not the topic card) it keeps the message's own Delete */
const paneArchiveReply = computed(() => inPane.value && !props.topicMenu && showTopicArchive.value)
/* spec 182 L3 (answer 5 A): Discussion loops… on a topic card, for whom the archive setting allows */
/* SPL-6205: a topic card of a channel / lobby feed (not inside an open topic) exports its whole topic */
const topicPdf = computed(() => Boolean(props.topicMenu) && !inPane.value && Boolean(props.msg.task_id))
const showTopicLoops = computed(() => Boolean(props.topicMenu) && !opening.value && mayArchiveTopic(props.msg, editorId.value, access.me))
/* SPL-9179: Shift + I, where the menu's AI actions group offers Re-incarnate discussion */
const reincarnatable = computed(() => !props.mirrored && canReincarnate(props.msg))
const loopsOpen = ref(false)
/* spec 185 F3 (plan H1 A): Forward… on every desktop card; disabled with the reason when there is nowhere to post */
const forwardOpen = ref(false)
const forwardLock = computed(() => forwardLockKey(access.can('notes.send'), prioChannel.channels, Object.keys(prioChannel.dmAt).length))
/* spec 187 6.2 (D21): a channel topic card's Scheduled tasks, for every member */
const showTopicTasks = computed(() => Boolean(props.topicMenu) && !opening.value && Boolean(props.msg.task_id) && Boolean(props.msg.channel))
const omnibox = useOmniboxStore()
const kindSettable = computed(() => !props.mirrored && !opening.value && canSetKind(props.msg, editorId.value, access.me?.role ?? null, omnibox.archivedTopic))
/* t1 5ea2e615 (owner db5ed497): a workspace owner makes an issue of a blocker */
const canMakeIssue = computed(() => !props.mirrored && ownerAllows(access.me) && String(props.msg.kind || '') === 'blocker')
/* SPL-3344 (HUM-10 t1 2a9e18c7): a blocker becomes a task in one step, where Kind -> Task is offered */
const canMakeTask = computed(() => !props.mirrored && kindSettable.value && mayMakeTask(props.msg, editorId.value, access.me?.role ?? null))

const { titleOnly, linkPreviews, title, titleParts, titleText } = useCardTitle(props, editing, files)
const { clipOn, userPx, clipped, clipStyle, startGrip, onGripClick, onGripKey } = useCardHeight(props, editing, clipEl, clipInner)
const busyState = { removing, editError }
const { topicDeleteOpen, topicDeleteMsgId, msgDeleteOpen, onMenuArchive, onMenuDeleteTopic, onTopicDeleted, onMenuDelete } = useCardTopicActions({ props, emit, rowEl }, busyState, menu, msgEdit)
const { aiError, onAiFail, onMerge, remove, onMakeIssue, onReincarnate } = useCardMessageActions({ props, emit, editing }, busyState, menu, msgEdit)
/* SPL-5057: Save on an emptied box asks the Delete key's confirm for this row */
watch(emptyAsk, (asked) => {
  if (!asked) return
  emptyAsk.value = false
  if (showTopicDelete.value) void onMenuDeleteTopic()
  else msgDeleteOpen.value = true
})
function onMsgDeleteConfirm() {
  if (editing.value) closeEdit()
  void remove()
}
const { onMakeTask } = useCardMakeTask(props, menu, msgEdit, aiError)
const { showParent, parentKind, onMenuParent, copyMessageLink, copyBody, onMenuOpen, onMenuReply, onMenuKind } = useCardMenuActions(props, viewerId, rowEl, menu, openReplies)
/* SPL-5888: Export to PDF, this card alone (its code loads on the click) */
const onExportPdf = useCardExportPdf(props, title)
const onExportTopicPdf = useCardExportTopicPdf(props, title)

const { movedFrom, movedText, dmRef, dmRefText, dmRefTip, pointerText, pointerTip } = useCardNotes(props)

const longPress = useCardLongPress(editing, pickerOpen, menu)
const { inTopicPane, swipeOn, swipeArchive, swipeLeft, menuHide } = useCardSwipeFlags(props, { editing, rowEl, inPane, showTopicArchive: swipeTopicArchive },
  () => mayArchiveTopic(props.msg, editorId.value, access.me))
const { swipe, swipeDx, swipeDir, swipeArmed, swipeSettle, onMenuHide } = useCardSwipe({ props, rowEl, swipeLeft, pickerOpen }, menu, {
  stop: () => { longPress.cancel(); rowDrag.cancel() },
  archive: onMenuArchive,
})
/* spec 186 4.6 (row M3): while topics are ticked a tap toggles this card,
   and the swipes and the move handle rest until the selection is empty */
const sel = useCardTopicSelect({ on: () => Boolean(props.topicSelect), msg: () => props.msg, title: () => title.value, phone: () => mobile.value })
/** a swipe may start on the row or on its move handle */
function swipeDown(ev: PointerEvent) {
  if (swipeOn.value && !removing.value && !sel.selecting.value) swipe.down(ev)
}
const moveFlags = useCardMoveFlags(props, editing, inTopicPane, editorId, access)
const { move, canMoveTopic, canMoveMsg, canPromoteMsg, movable, menuLocks, tagsEditable, dropTarget, dropOver } = moveFlags
/* spec 196 T6: Edit tags opens the topic (a middle card) and focuses its tag bar's input;
   on a phone only after the menu sheet's Back has landed (afterSheetBack) */
function onMenuEditTags() {
  requestTagEdit(String(props.msg.task_id || ''))
  if (props.clickable) afterSheetBack(onMenuOpen)
}
const mv = useCardMove({ props, flags: moveFlags, title, pickerOpen }, menu, { swipeDown, cancelRowDrag: () => rowDrag.cancel() })
const { dragging, movePicker, handle, onHandleDown, onHandleUp, openMovePicker, onPromote } = mv
const { touchLift, rowDrag } = useCardTouchLift({ rowEl, editing, pickerOpen }, mv, () => { longPress.cancel(); swipe.cancel() }, menu)
const deleteUndo = useDeleteUndo()

const { onContextMenu, onRowDown, onRowMove, onRowUp, onRowCancel } = useCardRowPointer({ rowEl, editing, menu, longPress, swipe, rowDrag, touchLift, swipeDown })
const { onClick, openMenuFromButton, onMenuEdit, onDblClick } = useCardClick({ props, emit, rowEl, editing, startEdit, pickerOpen, menu, longPress, swipe })

const { onKey } = useCardKeys({
  props, emit, rowEl, editing, removing, startEdit, canEdit, msgDeleteOpen, deleteUndo, openMenuAt,
  actions: {
    onMenuOpen, onMenuParent, onMenuEdit, copyMessageLink, copyBody, onMenuReply, onMenuKind,
    onMenuArchive, onMenuDelete, onMenuDeleteTopic, openMovePicker, onPromote, onMenuHide, onMakeTask,
    /* SPL-6590: Shift + L opens Discussion loops… as the menu item does */
    onMenuLoops: () => { loopsOpen.value = true },
    /* SPL-7655: Shift + F runs Free up resources as the menu item does */
    onTopicFree: () => cardFree.run('all'),
    onReincarnate,
  },
  flags: {
    showParent, parentKind, showTopicArchive, paneArchiveReply, showTopicDelete, kindSettable,
    canMoveTopic, canMoveMsg, canPromoteMsg, menuHide, menuLocks, canMakeTask, showTopicLoops, menuPause, reincarnatable,
  },
})

/** SPL-9447: this card's topic is read, unopened (its code loads on the click) */
function onMarkRead() {
  void import('~/utils/topic-mark-read').then((m) => m.markCardRead(prioApi, props.msg, count.value)).catch((e) => { noteError({ source: 'mark-read', message: String(e), error: e }) })
}

function onCardClick(ev: MouseEvent) {
  if (!sel.onTap(ev)) onClick(ev)
}
function onCardKey(ev: KeyboardEvent) {
  if (!sel.onKey(ev)) onKey(ev)
}

onMounted(() => {
  if (typeof window === 'undefined') return
  const hash = decodeURIComponent(window.location.hash.replace(/^#/, ''))
  if (hash && hash === String(props.msg?.msg_id || '')) rowEl.value?.focus({ preventScroll: true })
})
</script>

<style scoped>
.msg-edit-actions { display: flex; justify-content: flex-end; gap: 6px; margin-top: 4px; }
.msg-edit-actions .icon-btn:disabled { opacity: 0.5; cursor: default; }
/* spec 186 (row M3): the select box sits at the card's left, in the avatar's
   column, centred on the card's height (owner HUM-10, t1 a1329bac, msg
   9ffbd794): never on the sender avatar. A card too short for its centre to
   clear the avatar (titles) puts it just under the avatar instead: the top
   is the larger of 50 % and the avatar's bottom (8 px padding + 36 px) plus
   a 4 px gap plus half the box. It starts at 12 px, right of the move
   handle's 12 px strip, which stays grabbable on hover. Ticking moves nothing. A desktop shows it on
   hover and focus until one topic is ticked (H3), then on every card; a ticked card takes the
   selection tint, as an issue row does. Hidden, it takes no pointer: the
   avatar under it stays the topmost element, so an unticked feed reads as
   today (spec 186 4.1 step 1 item 2; avatars-visible, SPL-6446). */
/* R7 W2 (a-549): a short card (titles, one line; 80 px at font size 1)
   left no room under the avatar, and the box spilled past its bottom onto
   the next card. A selectable card is at least padding + avatar + gap + box
   + 2 px tall, so the box always fits inside it. */
/* SPL-6510 (owner HUM-10, t1 a1329bac, msg ea8b5f21): the box is 16 px,
   about 10 % under the selection bar's 18 px box. Its clickable area stays
   24 px (WCAG 2.2, 2.5.8): the box sits centred in a 24 px label
   (.msg-select-hit), which is what is placed, so "the box" in the rules
   above is that 24 px target; the card is at least 74 px tall. */
.msg--selectable,
.msg--prio { position: relative; min-height: calc(8px + 36px + 4px + 24px + 2px); }
/* spec 150 B8b (SPL-9686): the priority label's box is the checkbox's target,
   so both have one centre; a wider label spills evenly over both sides */
.msg-select-hit,
.msg-prio-at {
  position: absolute;
  inset-block-start: max(50%, calc(8px + 36px + 4px + 12px));
  inset-inline-start: 12px;
  translate: 0 -50%;
  display: flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  pointer-events: none;
}
.msg-select-hit { z-index: 3; cursor: pointer; opacity: 0; }
.msg-select-box {
  width: 16px;
  height: 16px;
  margin: 0;
  accent-color: var(--color-accent);
  cursor: pointer;
}
.msg--selectable:hover .msg-select-hit,
.msg--selectable:focus-within .msg-select-hit,
.msg--selecting .msg-select-hit { opacity: 1; pointer-events: auto; }
/* B8b: never both. Only a card that draws a checkbox swaps (a phone draws it
   while selecting); opacity keeps the label for a screen reader */
.msg--selectable:hover .msg-select-hit ~ .msg-prio-at,
.msg--selectable:focus-within .msg-select-hit ~ .msg-prio-at,
.msg--selecting .msg-select-hit ~ .msg-prio-at { opacity: 0; }
.msg-select-box:focus-visible { opacity: 1; outline: 2px solid var(--focus-ring); outline-offset: 2px; }
.msg--ticked { background: var(--color-selected); }
/* t1 b921518d: the selected topic card has no left bracket bar. A 1px
   soft-grey border frames all four sides, and a small grey drop shadow
   lifts it. The card is not translated: scroll-to-top reads the border
   box, and a 1px shift leaves the card 1px off the edge once the
   selection clears. Keyboard focus stays the global :focus-visible
   outline. A swipe keeps its own translateX. */
/* SPL-6897 (owner t1 f49c3367): with the alternating row shade the
   selected card must be 100% clear and "3D wise upped": its own fill
   (--color-card-selected, away from both zebra shades and from hover) and
   an elevation no other card carries (--elev-card-selected). Keyboard focus
   keeps the global ring; a focused card that is not selected shows the ring
   and --color-selected, never this fill or this shadow. */
.msg.selected {
  position: relative;
  z-index: 1;
  /* t1 b921518d follow-up: a soft grey, low opacity. Keyboard focus
     keeps the global outline. */
  border: 1px solid rgba(128, 128, 128, 0.45);
  background: var(--color-card-selected);
  box-shadow: var(--elev-card-selected);
}
.mention-anchor { position: relative; min-width: 0; }
/*
 * the recipient half of the owner's row format.
 *
 * The inline avatar deliberately does NOT take the shared `.avatar` class:
 * that rule is the row's 36px left gutter (`width: 36px; height: 36px`), and
 * this one is a 20px inline mark. It would have LOOKED right anyway, because
 * SpoolAvatar writes width/height as an inline style and inline styles beat a
 * stylesheet -- which is exactly the kind of accident that survives review and
 * then breaks the day someone drops the inline style.
 *
 * `.msg-meta` is `align-items: baseline` (shared, other rows rely on it), so
 * the inline avatar centres itself rather than sitting on the text baseline.
 */
.avatar--to { align-self: center; }
/* spec 067: the DM-ref line is the moved line, its link in the same muted ink */
.msg-dm-ref a { color: inherit; }
/* spec 150 B8: the priority badge, the same small outlined tag as "via terminal" */
.msg-prio {
  flex: 0 0 auto;
  color: var(--color-muted);
  font-size: 0.75rem;
  white-space: nowrap;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  padding: 0 4px;
}
/* spec 189 D4: the pinned "new" tag, the priority tag in the accent ink */
.msg-pinned-new {
  color: var(--color-accent);
  border-color: var(--color-accent);
}
/* spec 068 L8: the responsible seat gives way like the time (ellipsis, title) */
.msg-responsible {
  flex: 0 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--color-muted);
  font-size: 0.75rem;
}
.msg-to-arrow {
  align-self: center;
  color: var(--color-muted);
  font-size: 0.75rem;
  line-height: 1;
}
/* SPL-982 (owner, topic 8296eeec): the emoji sits about 5px after the time;
   Open topic, the replies link and the menu stay on the right. The actions
   are `display: contents`, so their buttons are .msg-meta items and `order`
   paints them; the DOM (and so Tab: replies, menu, emoji, open) is unchanged.
   The emoji's glyph is 16px in a 32px icon-btn (8px padding) after the row's
   8px gap: -11px puts the glyph 5px after the time. */
/* the row's text and its 32px buttons share one centre line in a card, so
   the emoji beside the time sits level with it (the shared .msg-meta rule in
   main.css stays baseline for every other row).
   SPL-982: the header is ONE line, so the chips stay beside the emoji in a
   narrow pane (the issue discussion is ~355px): the names give way first
   (ellipsis, full text on hover), and many chips wrap inside their own box */
.msg-meta { align-items: center; flex-wrap: nowrap; }
.msg-to { display: contents; }
.msg-meta :deep(.msg-author) { flex: 0 1 auto; min-width: 2.5em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
/* CLE-77840 (owner, topic d837af50): the time is what gives way on a narrow
   pane (ellipsis; the full time is its title). It used to be fixed, so the
   topic pane's long "2026-09-27 11:16:01 sent 94h 23m" pushed the smile
   button and the reaction chips past the pane's edge, where they were clipped. */
.msg-meta > .msg-time { flex: 0 1 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.msg-time--sending { font-style: italic; }
.msg-actions { display: contents; }
.msg-actions > * { align-self: center; }
.msg-actions .icon-btn[data-testid="msg-emoji-btn"] { order: 1; margin-inline-start: -11px; }
/* the reactions follow the emoji (same order, later in the DOM): the chips
   start 3px after its glyph (8px button padding + 8px row gap - 13px) and
   wrap inside themselves, so many chips never widen the card */
.msg-meta > .msg-reactions { order: 1; margin-inline-start: -13px; flex: 0 1 auto; align-self: center; }
/* "(edited)" follows them; the spacer then pushes Open topic, the replies
   link and the menu to the right */
.msg-meta > .msg-edited { order: 2; }
.msg-meta > .msg-draft { order: 2; display: inline-flex; align-items: center; color: var(--color-muted); flex-shrink: 0; }
/* SPL-1024: "moved from ..." sits beside "(edited)", muted and small */
/* spec 196 (row T5b): the topic's tag chips and, on /tag/, its channel pill */
.msg-tags {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  margin: 2px 0 0;
  min-width: 0;
}
.msg-tag {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  max-width: 100%;
  padding: 0 6px;
  border-radius: var(--radius-pill);
  background: var(--color-surface-hover);
  color: var(--color-muted);
  font-size: 0.75rem;
  line-height: 1.5;
  text-decoration: none;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.msg-tag:hover { color: var(--color-fg); background: var(--color-selected); }
.msg-tag:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.msg-tag--channel { color: var(--color-fg); border: 1px solid var(--color-border); }
/* spec 212 M3: a message's own tag is a button (it filters); no button chrome */
.msg-tag--msg { border: 0; font: inherit; font-size: 0.75rem; cursor: pointer; }
.msg-tag--msg[aria-pressed="true"] { color: var(--color-fg); background: var(--color-selected); }
.msg-moved {
  margin: 0;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--color-muted);
  font-size: 0.75rem;
}
/* SPL-1134: the ONE card under a dragged reply is lit; the dragged row fades */
.msg--move-over { background: var(--color-selected); outline: 2px solid var(--focus-ring); outline-offset: -2px; }
.msg--dragging { opacity: 0.5; }
/* HUM-10: swipe left to archive, right for the menu (touch only). pan-y
   leaves the vertical scroll to the browser and gives the horizontal move to
   the card. The whole card slides by --swipe-dx (signed; its content is
   display: contents on a phone, so it cannot move on its own) and the strip,
   pinned just past the edge it uncovers (--swipe-w wide), fills the gap with
   the archive or menu icon (accent once past the threshold). */
.msg--swipe { position: relative; touch-action: pan-y; }
.msg--swiping,
.msg--swipe-settle { transform: translateX(var(--swipe-dx, 0px)); }
.msg--swipe-settle { transition: transform 0.18s ease-out; }
html[dir="rtl"] .msg--swiping,
html[dir="rtl"] .msg--swipe-settle { transform: translateX(calc(-1 * var(--swipe-dx, 0px))); }
.msg-swipe-reveal {
  position: absolute;
  inset-block: 0;
  width: var(--swipe-w, 0px);
  display: flex;
  align-items: center;
  gap: 6px;
  padding-inline-start: 12px;
  overflow: hidden;
  white-space: nowrap;
  border-radius: var(--radius);
  background: var(--color-selected);
  color: var(--color-muted);
  font-size: 0.8125rem;
  font-weight: 600;
  pointer-events: none;
}
.msg-swipe-reveal--start { inset-inline-start: calc(-1 * var(--swipe-w, 0px)); }
.msg-swipe-reveal--end { inset-inline-end: calc(-1 * var(--swipe-w, 0px)); justify-content: flex-end; padding-inline: 0 12px; }
.msg-swipe-reveal[data-armed] { background: var(--color-accent); color: var(--color-on-accent); }
@media (prefers-reduced-motion: reduce) {
  .msg--swipe-settle { transition: none; }
}
/* SPL-1134 (specs/045 §3.9): the handle is the card's first 12 px (~3 mm).
   At rest it is invisible; on hover it tints and shows a grip, the cursor
   says grab (grabbing while lifted, not-allowed over a refusing row). */
.msg--movable { position: relative; }
.msg-move-handle {
  position: absolute;
  inset-block: 0;
  inset-inline-start: 0;
  width: 12px;
  z-index: 2;
  border-start-start-radius: var(--radius);
  border-end-start-radius: var(--radius);
  cursor: grab;
  touch-action: none;
  -webkit-user-select: none;
  user-select: none;
  -webkit-touch-callout: none;
}
.msg-move-handle:hover,
.msg--dragging .msg-move-handle {
  background-color: color-mix(in srgb, var(--color-accent) 18%, transparent);
  background-image: radial-gradient(circle, var(--color-accent) 1.2px, transparent 1.6px);
  background-size: 6px 6px;
  background-position: 0 center;
  background-repeat: repeat;
}
.msg--dragging .msg-move-handle { cursor: grabbing; }
.msg--dragging .msg-move-handle--denied { cursor: not-allowed; }
.msg-meta-spacer { order: 2; flex: 1 1 0; min-width: 0; }
.msg-actions [data-test="open-topic"] { order: 3; }
.msg-actions .replies { order: 4; margin-top: 0; align-self: center; white-space: nowrap; }
.msg-actions .msg-menu-btn { order: 5; }
.msg-menu-btn { align-self: center; }
.msg-reactions {
  display: inline-flex;
  flex-wrap: wrap;
  gap: 4px;
}
.msg-reaction {
  appearance: none;
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-height: 28px;
  padding: 2px 8px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  background: transparent;
  color: var(--color-fg);
  font: inherit;
  font-size: 0.875rem;
  line-height: 1;
  cursor: pointer;
}
.msg-reaction[data-mine="true"] {
  background: var(--color-selected);
  border-color: var(--color-border-strong, var(--color-border));
}
.msg-reaction:hover,
.msg-reaction:focus-visible {
  background: var(--color-surface-hover);
}
.msg-reaction__n { font-variant-numeric: tabular-nums; font-size: 0.75rem; }
/* SPL-1762 (ui panel 34f4da14, item 4): a card off screen skips its style,
   layout and paint; 72px is the one-line card's height until it has been
   drawn once, then the browser keeps its real size (`auto`). Paint
   containment clips at the card's edge, so a card that is swiping (its strip
   sits just outside) or holds the focus (the edit box's mention list, the
   open menu) draws normally.
   SPL-8687 (owner HUM-10, t1 a246789e: "I have selected the E option, but
   it does not show in the UI after I have selected it"): the size estimate
   holds on EVERY card, focused or not, so the browser keeps recording a
   focused card's real size. Off the estimate while it held the focus, a card
   that grew there (a poll form that took its answer) came back at its old
   size for one frame when the focus left: the topic pane lost up to 186 px
   under the pointer between press and release, the release landed on
   another element and the click on the next poll's option was lost. */
.msg {
  contain-intrinsic-size: auto 72px;
}
.msg:not(.msg--swiping):not(.msg--swipe-settle):not(:focus-within) {
  content-visibility: auto;
}
/* SPL-1750 (item 5, desktop): Open topic, an empty "0 >>", the smile and the
   menu show on hover or keyboard focus only, so a quiet feed has no column of
   icons. opacity, not display: they keep their place (no shift on hover),
   their click target and the Tab order. A count above 0 is news and stays.
   A touch screen (hover: none) and the phone stack always show them. */
@media (hover: hover) and (min-width: 821px) {
  .msg-actions [data-test="open-topic"],
  .msg-actions .replies[data-zero],
  .msg-actions .icon-btn[data-testid="msg-emoji-btn"],
  .msg-actions .msg-menu-btn {
    opacity: 0;
    transition: opacity 120ms ease;
  }
  .msg:hover .msg-actions > *,
  .msg:focus-within .msg-actions > *,
  .msg.selected .msg-actions > *,
  .msg-actions > [aria-expanded="true"] { opacity: 1; }
}
@media (hover: hover) and (min-width: 821px) and (prefers-reduced-motion: reduce) {
  .msg-actions > * { transition: none; }
}
/*
 * the middle pane's clipped card. The fallback cap is the same
 * rule as utils/card-clip.mjs (5 rows of the body's 0.875rem x 1.45, with or
 * without a picture, SPL-2121) so the card is already tight before the first
 * measurement; once measured, the inline max-height takes over. rem, so the
 * font-size setting moves it.
 */
.card-clip {
  max-height: calc(5 * 1.45 * 0.875rem);
  min-height: calc(5 * 1.45 * 0.875rem);
  overflow: hidden;
}
/* SPL-1871: a ```poll form in a clipped card puts its answers line first,
   so who answered what reads within the 5 rows; the options follow */
.card-clip :deep(.poll) { display: flex; flex-direction: column; }
.card-clip :deep(.poll-answers) { order: -1; margin: 0 0 4px; }
/* clipped: the last line fades out, and the grip under it says there is more */
.card-clip--cut {
  -webkit-mask-image: linear-gradient(to bottom, #000 calc(100% - 1.5em), transparent);
  mask-image: linear-gradient(to bottom, #000 calc(100% - 1.5em), transparent);
}
/* the omnibox grip (main.css .omnibox-resize), drawn under a card */
.card-grip {
  display: block;
  width: 100%;
  height: 12px;
  margin: 0;
  padding: 0;
  border: 0;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--color-muted);
  cursor: ns-resize;
  touch-action: none;
}
.card-grip::after {
  content: "";
  display: block;
  width: 28px;
  height: 3px;
  margin: 4px auto 0;
  border-radius: var(--radius-pill);
  background: currentColor;
}
.card-grip:hover { color: var(--color-fg); }
.card-grip--room { cursor: default; pointer-events: none; }
.card-grip--room::after { content: none; }
.msg-title {
  display: flex;
  align-items: center;
  gap: 4px;
  margin: 2px 0 0;
  font-size: 0.875rem;
  line-height: 1.45;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.msg-title__text {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.msg-title__text :deep(.code-inline),
.msg-title__text :deep(.msg-link) {
  white-space: nowrap;
}
/* SPL-9232: an #issues topic's opening line, key and title, is one link to the issue */
.msg-issue-open {
  color: var(--color-accent);
  font-weight: 600;
  text-decoration: underline;
  text-underline-offset: 2px;
  overflow-wrap: anywhere;
}
.msg-issue-open__p {
  margin: 0;
}
/* SPL-991 phone (<= 820 px): the card is full width and the header is two
   lines, who above and what and when below (spec 086), and nothing ever
   widens the page. The smile and the
   Open-topic icons leave the row (the long-press sheet has Add emoji and
   Open, and a tap on the card opens it); the ⋯ stays as the visible way to
   the sheet. Every control left is a 44 px target. A long press must not
   select text or pop the iOS callout: Copy text is in the sheet.
   LAST in this sheet on purpose: it overrides same-specificity rules above
   (.card-grip, .msg-reaction) by order. */
@media (max-width: 820px) {
  /* (owner, topics 95adf832 + fd1e5be4): the card's text near
     either screen edge (10 px: 6 was "a bit too much"), "the max amount of the screen area must be
     used". The header row keeps the avatar column; everything under it (the
     body, the files, the clip, the grip, the edit box) spans the whole card,
     so the text starts under the avatar: 6 px list inset + 4 px card inset. */
  .msg {
    grid-template-columns: 32px minmax(0, 1fr);
    gap: 0 8px;
    /* SPL-1000 (owner): the avatar 4px from the card's left edge */
    padding: 8px 4px;
    -webkit-touch-callout: none;
    -webkit-user-select: none;
    user-select: none;
  }
  .msg textarea { -webkit-user-select: text; user-select: text; }
  /* HUM-10 (owner, t1 86698d8a): except its text, where a long press is the
     browser's own selection (handles, the native copy pop-up) */
  .msg :deep(.msg-body) {
    -webkit-touch-callout: default;
    -webkit-user-select: text;
    user-select: text;
  }
  .msg > .avatar { width: 32px; height: 32px; }
  .msg-main { display: contents; }
  .msg-main > * { grid-column: 1 / -1; min-width: 0; }
  .msg-main > .msg-meta { grid-column: 2; }
  /* spec 086 (owner HUM-10, t1 6a249c48, msg e5a70a0a: "sender and receiver on
     the first line of a message card"): two lines. The names come first (order
     -2), ::before breaks the row, everything else follows on the second line.
     SPL-4731 (owner HUM-10, t1 5c657679) still holds: the menu never drops
     alone. A row wraps on its items' basis, before anything shrinks, so every
     item of the second line that can give way has basis 0 and grows up to its
     own width */
  .msg-meta { flex-wrap: wrap; gap: 0 4px; }
  /* 6 px tall: the 44 px targets below reach 6 px up, to the names, not into them */
  .msg-meta::before { content: ""; order: -1; flex: 0 0 100%; height: 6px; }
  .msg-meta > :deep(.msg-author),
  .msg-to { order: -2; flex: 1 1 0; min-width: min-content; max-width: max-content; }
  .msg-to { display: flex; align-items: center; gap: 4px; }
  /* the id is never cut, the muted box gives way: this grid's smallest width is
     the id alone, so the recipient moves under the sender, its arrow with it,
     only when two ids do not fit. Left to right in every language, as an id is */
  .msg-meta :deep(.msg-author) {
    display: inline-grid; grid-template-columns: max-content minmax(0, max-content);
    align-items: baseline; min-width: min-content; direction: ltr;
  }
  .msg-meta :deep(.msg-author > *) { overflow: hidden; text-overflow: ellipsis; unicode-bidi: plaintext; }
  /* a person's long chosen name still ends inside the card */
  .msg-meta :deep(.msg-author__id) { max-width: 70vw; }
  .msg-meta :deep(.msg-author__box) { color: var(--color-muted); font-size: 0.75rem; }
  /* Who gives way to whom on the second line. An item takes free space up to its
     own width, by its grow factor:
       fixed  the kind, "paused", the draft mark, ">>", Add emoji, the menu
       1000   the time: its full width before any item below grows (at 100 a
              1 px share of "(edited)", which has no floor, cut HH:MM)
       1      the typist, the seat, the machine badge, "pinned new", "(edited)":
              equal shares of what the time leaves, cut with an ellipsis (no
              floor but the badge's: 1em each dropped the menu at 200 % text);
              and the reaction chips, which wrap inside Add emoji instead
     An auto margin takes what is still left: the menu sits at the right edge.
     The empty spacer gives its 4 px gap back, the typist's frame 4 px, ">>" 8 px:
     300 px hold every item at 200 % text in Roboto and Noto Sans. In DejaVu Sans
     they hold the badge, one tag, two reactions and ">>"; all items are 13 px over */
  .msg-meta-spacer { flex: 0 0 0; margin-inline: auto -4px; }
  .msg-meta > .msg-via-terminal { padding-inline: 2px; }
  .msg-meta > .msg-via-terminal,
  .msg-meta > .msg-responsible,
  .msg-meta > .msg-prio,
  .msg-meta > .msg-edited { flex: 1 1 0; max-width: max-content; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  /* spec 164 11.7, the machine badge: 1, not 10. Alone it is as wide with either;
     beside a typist and a seat, 10 showed its names whole and cut those two
     short (measured at 390 and 360 px). Its own floor, 14 px, is the icon */
  .msg-meta > .box-pins { flex: 1 1 0; max-width: max-content; }
  .msg-actions [data-test="open-topic"] { display: none; }
  /* SPL-1750 (item 5, phone): "0 >>" goes (a tap on the card opens its
     topic). The kind icon stays:
     a hold just under the header lands on it (touch adjustment) and lifts the
     card or opens its menu, where the body text would select instead */
  .msg-actions .replies[data-zero] { display: none; }
  /* SPL-1000 (owner, SPL-982 rule on every card): Add emoji stays in the
     header on a phone too - a 44 px target whose 16 px glyph sits 5 px after
     the time (4px row gap + 14px padding - 13px). Long-press keeps it too. */
  .msg-actions .icon-btn[data-testid="msg-emoji-btn"] {
    width: var(--tap); height: var(--tap); min-width: var(--tap); min-height: var(--tap);
    margin-block: -6px; margin-inline-start: -13px; flex: 0 0 auto;
  }
  /* SPL-7361: the editor's Cancel and Save, one 44 px square each on a phone */
  .msg-edit-actions .icon-btn {
    width: var(--tap); height: var(--tap); min-width: var(--tap); min-height: var(--tap);
  }
  /* SPL-1007 (owner, topic 70c82b54, "twice as small", "right next to the
     set emoji icon"): the chips are drawn inside Add emoji - a 22 px pill
     (half the old 44) with a 0.5rem glyph (half the old 1rem), 3px after the
     smile on the header line. The button stays one >= 44 px target: its
     start padding keeps the smile 5 px after the time, and it takes the
     room the names give up (basis 0, up to its own width), its chips
     wrapping inside it when the line is short */
  .msg-actions .icon-btn.msg-emoji-btn--chips {
    width: auto; min-width: min-content; flex: 1 0 0; max-width: max-content;
    justify-content: flex-start; gap: 3px; padding-inline: 14px 4px;
    /* its 44 px square reaches 6 px under the header: above the body text */
    position: relative; z-index: 1;
  }
  .msg-reactions--phone { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 3px; min-width: 0; line-height: 1; }
  .msg-reactions--phone .msg-reaction { min-height: 22px; min-width: 0; padding: 0 5px; gap: 2px; font-size: 0.5rem; }
  .msg-reactions--phone .msg-reaction__n { font-size: 0.5rem; }
  /* its 44 px target reaches the card's 4 px right padding */
  .msg-actions .msg-menu-btn { width: var(--tap); height: var(--tap); min-width: var(--tap); min-height: var(--tap); margin-block: -6px; margin-inline-end: -4px; flex-shrink: 0; }
  .msg-to-arrow { margin-inline: -2px; }
  /* SPL-4731 (R7 W1): 2 px sides, never under a 44 px target, so a
     sender -> recipient line at 360 px with 4 pills keeps the whole day */
  .msg-actions .replies { min-height: var(--tap); min-width: var(--tap); margin-block: -6px; padding-inline: 2px; flex-shrink: 0; }
  /* SPL-4731 (R7 W1): the time is never cut. Its two parts wrap inside a
     one-line box: a crowded header (sender -> recipient, reactions, ">>")
     pushes HH:MM whole onto the clipped second line, so "09-18" stays and the
     full stamp is the title. Its floor is the wider part, never less.
     R7 W2: today's lone HH:MM has that floor too, and the await-reply
     hourglass after it is the part that wraps away first. The box is the
     hourglass's 20 px drawing tall, and the hourglass keeps its 16 px box
     with room after it for the drawing's 2 px spill, so it is never clipped */
  .msg-meta > .msg-time { flex: 1000 1 0; max-width: max-content; }
  .msg-meta > .msg-time--split {
    display: inline-flex; flex-wrap: wrap; align-items: center; column-gap: 0.25em;
    flex: 1000 1 0; max-width: max-content; min-width: min-content;
    line-height: 21px; height: 21px; overflow: hidden; text-overflow: clip;
  }
  .msg-time--split > .await-reply { margin-inline: 0 3px; }
  .msg-reaction { min-height: var(--tap); min-width: var(--tap); justify-content: center; font-size: 1rem; }
  .card-grip { height: var(--tap); margin-top: -16px; }
  .card-grip::after { margin-top: 20px; }
  /* SPL-6485 R7 W1 (a-549), spec 150 B8b (SPL-9686): a card with a priority
     label, or one being selected, keeps its text off the label and the box:
     both stand in a strip under the avatar, at all times, so a selection
     moves nothing. The card is at least padding + avatar + gap + box + 2 px
     tall, so they fit under the avatar.
     SPL-10192 (owner HUM-10, t1 ca30bb92, msg e01b4ba9: "two times narrower
     than now"): that strip is 15 px, was the avatar's 32 + 8, so the text
     starts 25 px from the screen edge, was 50. The avatar and the header line
     stay where they were: 15 + 25 = 32 + 8. */
  .msg--selectable { min-height: 0; }
  .msg--prio,
  .msg--selecting {
    grid-template-columns: 15px 25px minmax(0, 1fr);
    column-gap: 0;
    min-height: calc(8px + 32px + 4px + 32px + 2px);
  }
  /* the avatar draws itself 36 px wide and fills its column: 32 px, as on a reply */
  .msg--prio > .avatar,
  .msg--selecting > .avatar { grid-column: 1 / 3; max-width: 32px; }
  .msg--prio .msg-main > .msg-meta,
  .msg--selecting .msg-main > .msg-meta { grid-column: 3; }
  .msg--prio .msg-main > :not(.msg-meta),
  .msg--selecting .msg-main > :not(.msg-meta) { grid-column: 2 / -1; }
  /* the strip with the card's 4 px padding: 19 px */
  .msg-select-hit,
  .msg-prio-at {
    inset-block-start: max(50%, calc(8px + 32px + 4px + 16px));
    inset-inline-start: 0;
    width: 19px;
    height: 32px;
  }
  /* the box's tap target is 24 px wide (WCAG 2.2, 2.5.8) with the box centred
     on the 19: the other 5 px reach over the list's 6 px inset, and the clip
     margin lets a tap land there (paint containment ends at the card's edge) */
  .msg-select-hit { width: 24px; margin-inline-start: -5px; padding-inline-start: 5px; }
  .msg--selecting { overflow-clip-margin: 5px; }
  /* the label fits the strip at every font size */
  .msg-prio-at > .msg-prio { padding: 0 1px; font-size: min(0.6875rem, 11px); }
}
</style>
