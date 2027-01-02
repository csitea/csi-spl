<!-- Issues (topic 9c19bfe9). Two panes: the rail and this sheet.
     SPL-1027 (owner, prd t1 topic 89485c7a): the right pane is gone - above
     820 px an opened issue is a modal (IssueDetailFrame), and the sheet is
     fully CRUD in place (a new row on top, every cell edited, a row delete).
     Phones keep the level-3 full screen (SPL-992). A new issue's description
     is edited in the new row (SPL-8976); an existing one's in the opened issue.
     Deadline is a calendar with a time, stored UTC. The hub contract is
     issues-v1: GET /v1/view/issues, POST /v1/issues, PATCH. -->
<template>
  <div ref="pageEl" class="issues-page" data-test="issues-page">
    <div class="issues-list" data-test="issues-list">
      <!-- owner HUM-10 (t1 53ab04e7, msg 14b0e604): with a row checked the
           bulk bar takes the header's place (Gmail); lazy, and wrapped: a bare
           v-if on an async component threw insertBefore in the lobby -->
      <div v-if="bulkOn" class="issues-bulk-host">
        <LazyIssuesBulkBar
          :count="selected.length"
          :page-state="bulkPage"
          :shown="flatKeys.length"
          :total="matchTotal"
          :can-match-all="canMatchAll"
          :all-matching="allMatching"
          :selecting="selectingAll"
          :busy="bulkBusy"
          :phone="phone"
          :progress="bulkProgress"
          :result="bulkResult"
          @toggle-page="togglePage"
          @clear="clearSelection"
          @select-matching="selectAllMatching"
          @act="onBulkAct"
        />
      </div>
      <header v-else class="feed-header issues-head">
        <!-- SPL-992: on a phone the list is level 2; Back goes to the sections (level 1) -->
        <MobileBack class="issues-mback" data-test="issues-back" />
        <!-- SPL-5425 (owner HUM-10, t1 fc38e637 msg d93462e4: "remove the closing x
             from this view ... the users should use only the left sections bar to
             navigate"): no SectionClose on this header, at either end -->
        <h2 data-test="issues-heading">{{ epicTitle || t('issues.title') }}</h2>
        <!-- SPL-978: "just a button with + the google way": a round accent button, the plus only.
             SPL-992: on a phone it floats bottom right (CSS), and hides while an issue is open -->
        <button v-show="!(phone && form)" type="button" class="issues-fab" data-test="issues-new" :aria-label="t('issues.new')" :title="t('issues.new')" @click="startCreate()">
          <UiIcon name="plus" :size="22" :stroke-width="2.5" />
        </button>
        <!-- topic e5b17522 (owner): the highlighted view-toggle buttons sit
             ~1.5 cm (57px @96dpi) to the right of the + button, on the header
             row (SPL-1028 list / status views). Moving them up here vacates the
             old tools row below so the issues table rises by its height.
             Desktop only; the phone keeps its own bar. -->
        <div v-if="!phone" class="issues-views issues-head__views" role="radiogroup" :aria-label="t('issues_views.label')" data-test="issues-views">
          <button
            v-for="v in ISSUES_VIEWS"
            :key="v"
            type="button"
            role="radio"
            class="issues-views__opt"
            data-test="issues-view"
            :data-value="v"
            :aria-checked="viewBy === v ? 'true' : 'false'"
            @click="pickView(v)"
          >
            <UiIcon :name="v === 'list' ? 'list' : 'issues'" :size="16" />
            <span>{{ t('issues_views.' + v) }}</span>
          </button>
        </div>
        <!-- owner HUM-10 (t1 27b3ab77 msg de869df4): "an option in the filter to
             filter by unread issues" - exactly the rows the Issues tab counts -->
        <button v-if="!phone" type="button" class="btn ghost issues-head__clear" data-test="issues-filter-unread" :aria-pressed="unreadF ? 'true' : 'false'" :title="t('issues.filter_unread_hint')" @click="unreadF = !unreadF">{{ t('issues.filter_unread') }}</button>
        <button v-if="!phone && !noIssuesYet" type="button" class="btn ghost issues-head__clear" data-test="issues-filter-clear" @click="clearFilters">{{ t('issues.filter_clear') }}</button>
        <!-- SPL-8734: a moved column order comes back to the sheet's own -->
        <button v-if="!phone && !colOrderDefault" type="button" class="btn ghost issues-head__clear" data-test="issues-col-order-reset" @click="resetColOrder">{{ t('issues_view.col_order_reset') }}</button>
        <!-- SPL-6646 (owner HUM-10, t1 11d7836d: "make the selection for the
             issues work and behave as the selections for the topics", "they
             should not be shown be default"): no box by default; this select
             tick, as the topics' (FeedHeader row 2), enters the select phase
             by ticking exactly the issues listed (the filtered ones under a
             filter). In the phase the bulk bar holds the page box. -->
        <input
          v-if="!phone && flatKeys.length"
          type="checkbox"
          class="issues-check issues-head__select"
          data-test="issues-select-listed"
          :checked="false"
          :aria-label="t('issues_bulk.select_page')"
          :title="t('issues_bulk.select_page')"
          @click.prevent="togglePage"
        >
        <!-- owner b82f3853 (SPL-1226): the epic/feature actions button, on the
             title row next to the view toggle + Clear filters. It acts on the
             epic/feature being viewed (?epic=); disabled with a tooltip when the
             view is not filtered to one. Same menu component as the row's
             right-click, so Copy link / Archive / Delete behave identically. -->
        <button
          v-if="!phone"
          type="button"
          class="btn ghost issues-head__menu"
          data-test="issues-epic-menu"
          :aria-disabled="selectedEpic ? undefined : 'true'"
          :data-disabled="selectedEpic ? undefined : 'true'"
          :aria-haspopup="'menu'"
          :aria-label="selectedEpic ? t('issues_menu.epic_actions', { key: epicF }) : t('issues_menu.select_epic')"
          :title="selectedEpic ? t('issues_menu.epic_actions', { key: epicF }) : t('issues_menu.select_epic')"
          @click="openEpicMenu($event)"
        >
          <UiIcon name="menu" :size="16" />
        </button>
      </header>
      <p v-if="!phone" class="issues-shortcuts muted" data-test="issues-shortcuts">{{ t('issues_crud.shortcuts') }}</p>
      <!-- SPL-992 (epic SPL-988): a phone gets Filters (a bottom sheet), Sort (a
           menu) and the epics as a chip strip in place of the sheet's header rows -->
      <template v-if="phone">
        <!-- SPL-3026: with a row checked the bulk bar lies over this bar (same
             box, the list does not move); what it covers takes no focus -->
        <div class="issues-mbar" data-test="issues-mbar" :inert="bulkOn || undefined">
          <label v-if="!bulkOn && flatKeys.length" class="issues-check issues-check--page">
            <!-- SPL-6646: the phone's select tick (the topics' row 2 tick); the cards show no box until it or a card menu's Select starts the phase -->
            <input type="checkbox" data-test="issues-select-listed" :checked="false" :aria-label="t('issues_bulk.select_page')" :title="t('issues_bulk.select_page')" @click.prevent="togglePage">
          </label>
          <!-- SPL-1596 (owner, t1 27b3ab77): Sort and Filter are small icon
               buttons; the line before them says what the list is sorted by -->
          <span class="issues-mbar__sorted muted" data-test="issues-sorted-by" :data-sort="sortValue" :title="sortWords">{{ t('issues_mobile.sorted_by', { sort: sortWords }) }}</span>
          <button type="button" class="btn ghost issues-mbar__btn" data-test="issues-sort-open" :aria-label="t('issues_mobile.sort')" :title="t('issues_mobile.sort')" aria-haspopup="dialog" @click="sortOpen = true">
            <UiIcon name="sort" :size="20" />
          </button>
          <button type="button" class="btn ghost issues-mbar__btn" data-test="issues-filters-open" :data-active="filtersActive ? 'true' : 'false'" :aria-label="t('issues_mobile.filters')" :title="t('issues_mobile.filters')" aria-haspopup="dialog" @click="filtersOpen = true">
            <UiIcon name="filter" :size="20" /><i v-if="filtersActive" class="issues-mbar__dot" aria-hidden="true" />
          </button>
        </div>
        <nav v-if="epics.length" class="issues-chips" data-test="issues-epic-chips" :aria-label="t('sidebar.epics')">
          <button type="button" class="issues-chip" data-test="issues-epic-chip" data-key="" :aria-pressed="epicF ? 'false' : 'true'" @click="pickEpic('')">{{ t('issues_mobile.epics_all') }}</button>
          <button
            v-for="e in epics"
            :key="e.key"
            type="button"
            class="issues-chip"
            data-test="issues-epic-chip"
            :data-key="e.key"
            :aria-pressed="epicF === e.key ? 'true' : 'false'"
            :title="`${e.key} ${e.title}`"
            @click="pickEpic(e.key)"
          >{{ e.title }}</button>
        </nav>
        <p v-if="saveError && !form" class="issues-error issues-merror" role="alert" data-test="issues-list-error">{{ t(saveError, { reason: saveReason }) }}</p>
      </template>
      <!-- owner, topic e00da93b: "it should look like a gsheet with columns and a
           table". The list is a table: row 1 the column names, row 2 each
           column's filter (sticky, like a sheet's filter row), then one issue
           per row in the same columns. A header click sorts by that column
           (▲, ▼, then back to Updated newest first). On a phone the table
           scrolls sideways inside its pane. -->
      <!-- topic e5b17522 (owner): the SPL-1028 view toggle (list / by status)
           and Clear filters moved UP onto the title row; the tools row that
           held them is gone so the table rises by its height. Only the list
           error keeps a spot here, and it renders nothing unless there is one. -->
      <p v-if="!bulkOn && bulkResult" class="issues-bulk-done muted" role="status" data-test="issues-bulk-result" :data-failed="bulkResult.failed.join(',')">{{ t('issues_bulk.result_ok', { done: bulkResult.done, total: bulkResult.total }) }}</p>
      <p v-if="!phone && saveError && !modalOpen" class="issues-error issues-list-error" role="alert" data-test="issues-list-error">{{ t(saveError, { reason: saveReason }) }}</p>
      <div ref="scrollerEl" class="issues-scroll">
        <table v-if="!phone" class="issues-table" :class="colWidthClasses(colWidths)" :style="colWidthVars(colWidths)" :data-selecting="bulkOn ? 'true' : undefined" data-test="issues-table">
          <thead ref="theadEl" class="issues-filters" data-test="issues-filters">
            <tr class="issues-names">
              <th
                v-for="c in shownColumns"
                :key="c.col"
                scope="col"
                :class="c.cls"
                :data-col="c.col"
                :data-col-moving="colMoving === c.col ? 'true' : undefined"
                :data-col-drop="colDropMark(c.col)"
                :title="c.col === 'key' ? undefined : t('issues_view.col_move_hint', { col: c.name })"
                @pointerdown="onColDown($event, c.col)"
                :aria-sort="c.plain ? undefined : sheetSort.col === c.col ? (sheetSort.dir === 'asc' ? 'ascending' : 'descending') : 'none'"
              >
                <span v-if="c.plain" class="issues-colname" tabindex="0" :data-test="'issues-colname-' + c.col" @keydown="onColKey($event, c.col)">{{ c.name }}</span>
                <SheetSortButton
                  v-if="!c.plain"
                  :col="c.col"
                  :name="c.name"
                  :sort="sheetSort"
                  :test="'issues-sort-' + c.col"
                  @sort="toggleSort"
                  @keydown.alt.shift.left="onColKey($event, c.col)"
                  @keydown.alt.shift.right="onColKey($event, c.col)"
                  @keydown.alt.exact.left="onGripKey($event, c.col)"
                  @keydown.alt.exact.right="onGripKey($event, c.col)"
                />
                <!-- owner, topic beb4024f: drag the edge to resize; arrows on focus; double-click = automatic -->
                <span
                  v-if="!c.plain"
                  class="issues-col-grip"
                  role="separator"
                  aria-orientation="vertical"
                  tabindex="0"
                  :aria-label="t('issues_view.col_resize', { col: c.name })"
                  :aria-valuenow="colWidths[c.col] || undefined"
                  :aria-valuemin="colMin(c.col)"
                  :aria-valuemax="COLW_MAX"
                  :data-test="'issues-col-grip-' + c.col"
                  :data-resized="colWidths[c.col] ? 'true' : undefined"
                  @pointerdown="onGripDown($event, c.col)"
                  @keydown="onGripKey($event, c.col)"
                  @click.stop
                />
              </th>
              <!-- SPL-1027: the row actions (delete); no name, no sort -->
              <th scope="col" class="issues-c-act" :aria-label="t('issues_crud.delete')" />
            </tr>
            <tr class="issues-frow">
              <template v-for="col in colOrder" :key="'f-' + col">
                <th v-if="col === 'key'" data-col="key" class="issues-c-key">
                  <!-- HUM-10 (Gmail): every row shown checked, or none; a dash when some.
                       SPL-6646: only in the select phase (no box by default) -->
                  <input
                    v-if="bulkOn"
                    :ref="setPageBox"
                    type="checkbox"
                    class="issues-check"
                    data-test="issues-select-page"
                    :checked="bulkPage === 'all'"
                    :disabled="!rowCount"
                    :aria-label="t('issues_bulk.select_page')"
                    :title="t('issues_bulk.select_page')"
                    @click="togglePage"
                  >
                </th>
                <th v-else-if="col === 'title'" data-col="title" />
                <th v-else-if="col === 'status'" data-col="status">
                  <IssueFilterStatus :status="statusF" mode="row" :per-epic="perEpicMode" :open="statusOpen" @toggle="statusOpen = !statusOpen" @pick="pickStatus" />
                </th>
                <th v-else-if="col === 'priority'" data-col="priority">
                  <IssueFilterPriority v-model="priorityF" />
                </th>
                <th v-else-if="col === 'level'" data-col="level">
                  <select v-model="levelF" data-test="issues-filter-level" :aria-label="t('issues.filter_level')">
                    <option value="">{{ t('issues.filter_all') }}</option>
                    <option v-for="n in ISSUE_LEVELS" :key="'lv' + n" :value="String(n)" :title="t(levelKey(n))">{{ n }}</option>
                  </select>
                </th>
                <th v-else-if="col === 'assignee'" data-col="assignee">
                  <IssueFilterAssignee v-model="assigneeF" mode="row" :people="assigneeOptions" :title="assigneeTitle" />
                </th>
                <!-- SPL-7177: the R7 seat that reviews the issue -->
                <th v-else-if="col === 'reviewer'" data-col="reviewer">
                  <PersonPicker
                    v-model="reviewerF"
                    input-class="issues-filter-reviewer"
                    test="issues-filter-reviewer"
                    option-test="issues-filter-reviewer-opt"
                    :label="t('issues.filter_reviewer')"
                    :options="[{ id: '', label: t('issues.filter_all') }, { id: 'none', label: t('issues.no_reviewer') }, ...reviewerOptions]"
                  />
                </th>
                <th v-else-if="col === 'label'" data-col="label">
                  <IssueFilterLabel v-model="labelF" :labels="labels" />
                </th>
                <!-- owner, topic 778ad161: the calendar control, YYYY-MM-DD HH:MM; due on or before that minute -->
                <th v-else-if="col === 'deadline'" data-col="deadline" role="group" :aria-label="t('issues.field_deadline')" data-test="issues-filter-deadline">
                  <IssueFilterDeadline v-model="dueF" />
                </th>
                <th v-else-if="col === 'updated'" data-col="updated" />
              </template>
              <th class="issues-c-act" />
            </tr>
          </thead>
          <!-- SPL-1027 CREATE: the new issue is a row on top of the sheet, typed in
               place - the title, then any cell; Enter stores it, Esc drops it -->
          <tbody v-if="creating && !phone" class="issues-newbody">
            <tr class="issues-row issues-newrow" data-test="issues-newrow" :data-kind="draft.kind">
              <template v-for="col in colOrder" :key="'n-' + col">
                <td v-if="col === 'key'" data-col="key" class="issues-c-key">
                  <button type="button" class="issues-pill issues-newrow__kind" data-test="issues-kind" :data-kind="draft.kind" @click="toggleKind">{{ t('issues.kind_' + draft.kind) }}</button>
                </td>
                <td v-else-if="col === 'title'" data-col="title" class="issues-c-title">
                  <span class="issues-title-cell">
                    <input
                      :ref="setNewTitle"
                      v-model="draft.title"
                      class="issues-cell-input"
                      data-test="issues-newrow-title"
                      :placeholder="t('issues.title_placeholder')"
                      :aria-label="t('issues.title_placeholder')"
                      @keydown.enter.prevent="createIssue"
                      @keydown.esc.stop.prevent="cancelCreate"
                    >
                    <button v-if="!isTopKind(draft.kind)" type="button" class="issues-pill issues-epic-tag" data-test="issues-epic" :title="draft.epic ? epicLabel(draft.epic) : t('issues.no_epic')" @click="openMenu('epic', detailOrDraft(), $event)">{{ draft.epic ? epicTitleOf(draft.epic) : t('issues.no_epic') }}</button>
                  </span>
                </td>
                <td v-else-if="col === 'status'" data-col="status">
                  <button type="button" class="issues-iconbtn issues-row-status" data-test="issues-newrow-status" :data-status="draft.status" :aria-label="t('issues.filter_status')" :title="t(statusHintKey(draft.status))" @click="openMenu('status', detailOrDraft(), $event)">
                    <IssueGlyph :name="statusIcon(draft.status)" :size="14" :class="'issues-st issues-st--' + draft.status" />
                    <span class="issues-status-code">{{ statusLabel(draft.status) }}</span>
                  </button>
                </td>
                <td v-else-if="col === 'priority'" data-col="priority">
                  <select class="issues-cell-select issues-prio" :class="'issues-prio--' + draft.priority" data-test="issues-newrow-priority" :aria-label="t('issues.field_priority')" :value="String(draft.priority)" @keydown.stop @change="onDetailPriority">
                    <option v-for="n in ISSUE_PRIORITIES" :key="'np' + n" :value="String(n)">{{ n }}</option>
                  </select>
                </td>
                <td v-else-if="col === 'level'" data-col="level"><span class="issues-level" data-test="issues-newrow-level" :title="t(levelKey(isTopKind(draft.kind) ? 1 : 2))">{{ isTopKind(draft.kind) ? 1 : 2 }}</span></td>
                <td v-else-if="col === 'assignee'" data-col="assignee">
                  <button type="button" class="issues-person" data-test="issues-newrow-assignee" :aria-label="t('issues.field_assignee')" @click="openMenu('assign', detailOrDraft(), $event)">
                    <SpoolAvatar v-if="draft.assignee" :id="draft.assignee" :box="boxOf(draft.assignee)" :size="20" />
                    <HumanName v-if="draft.assignee" :id="draft.assignee" :box="boxOf(draft.assignee)" />
                    <span v-else class="muted">{{ t('issues.no_assignee') }}</span>
                  </button>
                </td>
                <td v-else-if="col === 'reviewer'" data-col="reviewer">
                  <button type="button" class="issues-person" data-test="issues-newrow-reviewer" :aria-label="t('issues.field_reviewer')" @click="openMenu('review', detailOrDraft(), $event)">
                    <HumanName v-if="draft.reviewer" :id="revId(draft.reviewer)" :box="revBox(draft.reviewer)" />
                    <span v-else class="muted">{{ t('issues.no_reviewer') }}</span>
                  </button>
                </td>
                <td v-else-if="col === 'label'" data-col="label">
                  <span class="issues-pills">
                    <button v-for="id in draft.labels" :key="id" type="button" class="issues-pill" data-test="issues-newrow-label" @click="openMenu('label', detailOrDraft(), $event)">
                      <i class="issues-dot" :style="dotStyle(id)" />{{ labelText(id) }}
                    </button>
                    <button v-if="!draft.labels.length" type="button" class="issues-cellbtn" data-test="issues-newrow-label-add" :aria-label="t('issues.add_label')" :title="t('issues.add_label')" @click="openMenu('label', detailOrDraft(), $event)">
                      <UiIcon name="plus" :size="14" />
                    </button>
                  </span>
                </td>
                <td v-else-if="col === 'deadline'" data-col="deadline">
                  <DeadlinePicker v-model="draft.deadlineLocal" :label="t('issues.field_deadline')" :hint="defaultDeadlineLocal()" test-id="issues-newrow-deadline" time-test-id="issues-newrow-deadline-time" />
                </td>
                <td v-else-if="col === 'updated'" data-col="updated" />
              </template>
              <td class="issues-c-act">
                <span class="issues-newrow__acts">
                  <button type="button" class="issues-iconbtn" data-test="issues-create" :disabled="busy || !canCreate" :aria-label="t('issues.create')" :title="t('issues.create')" @click="createIssue">
                    <UiIcon name="check" :size="16" />
                  </button>
                  <button type="button" class="issues-iconbtn" data-test="issues-newrow-cancel" :aria-label="t('common.cancel')" :title="t('common.cancel')" @click="cancelCreate">
                    <UiIcon name="x" :size="16" />
                  </button>
                </span>
              </td>
            </tr>
            <!-- SPL-8976: the description, or the "Turn into an issue" text
                 (SPL-8212), and the required attributes (SPL-9355) are shown
                 and edited here before Create; what is sent is what is seen -->
            <tr class="issues-newrow issues-newrow--desc" data-test="issues-newrow-description">
              <td colspan="11">
                <IssueDescription
                  :key="'new-' + newSeq"
                  :text="draft.description"
                  :save="saveDescription"
                  keep-open
                  @draft="onDescriptionDraft"
                  @submit="onDescriptionSubmit"
                />
                <div v-if="!isTopKind(draft.kind)" class="issues-new-attrs">
                  <IssueAttrInput v-for="f in ISSUE_ATTRS" :key="f + newSeq" v-model="draft.attrs[f]" :field="f" :required="f === 'attr_context'" @submit="onDescriptionSubmit" />
                </div>
              </td>
            </tr>
            <!-- SPL-1593: a new issue links at least one discussion -->
            <tr class="issues-newrow issues-newrow--disc" data-test="issues-newrow-discussions">
              <td colspan="11"><LazyIssueDiscussions v-model="draft.discussions" :default-discussion="defaultDiscussion" /></td>
            </tr>
          </tbody>
          <tbody v-if="(loading && !issues.length) || loadError || !rowCount">
            <tr>
              <td colspan="11" class="issues-note">
                <p v-if="loading && !rowCount" class="muted" data-test="issues-loading">{{ t('issues.loading') }}</p>
                <p v-else-if="loadError" class="issues-error" role="alert" data-test="issues-error">{{ t(loadError) }}</p>
                <IssuesEmpty v-else :none="noIssuesYet" :creating="creating" @create="startCreate()" />
              </td>
            </tr>
          </tbody>
          <tbody
            v-for="g in shownGroups"
            :key="g.status || 'all'"
            class="issues-group"
            data-test="issues-group"
            :data-status="g.status"
            :data-drop="g.status !== ISSUE_STATUS_ARCHIVED && dropStatus && dropStatus === g.status ? 'true' : undefined"
            @dragover="g.status !== ISSUE_STATUS_ARCHIVED && onGroupDragOver($event, g.status)"
            @dragleave="g.status !== ISSUE_STATUS_ARCHIVED && onGroupDragLeave($event, g.status)"
            @drop="g.status !== ISSUE_STATUS_ARCHIVED && onGroupDrop($event, g.status)"
          >
              <!-- SPL-1028: a status group's header - its glyph, name and count;
                   a click folds it, + files a new issue straight into it -->
              <tr v-if="g.status" class="issues-group__h" data-test="issues-group-h" :data-status="g.status" :data-count="g.count">
                <th colspan="11" scope="colgroup">
                  <span class="issues-group__hin">
                    <button
                      type="button"
                      class="issues-group__fold"
                      data-test="issues-group-fold"
                      :aria-expanded="folded.includes(g.status) ? 'false' : 'true'"
                      :title="t(folded.includes(g.status) ? 'issues_views.expand' : 'issues_views.collapse', { name: statusLabel(g.status) })"
                      @click="toggleFold(g.status)"
                    >
                      <UiIcon :name="folded.includes(g.status) ? 'chevron-down' : 'chevron-up'" :size="14" />
                      <UiIcon v-if="g.status === ISSUE_STATUS_ARCHIVED" name="archive" :size="14" class="issues-st issues-st--archived" />
                      <IssueGlyph v-else :name="statusIcon(g.status)" :size="14" :class="'issues-st issues-st--' + g.status" />
                      <span class="issues-status-code">{{ statusLabel(g.status) }}</span>
                      <span class="issues-group__n" data-test="issues-group-count">{{ g.count }}</span>
                    </button>
                    <button v-if="g.status !== ISSUE_STATUS_ARCHIVED" type="button" class="issues-cellbtn" data-test="issues-group-add" :aria-label="t('issues_views.add_in', { name: statusLabel(g.status) })" :title="t('issues_views.add_in', { name: statusLabel(g.status) })" @click="startCreate(g.status)">
                      <UiIcon name="plus" :size="14" />
                    </button>
                  </span>
                </th>
              </tr>
              <tr
                v-for="issue in (g.status && folded.includes(g.status) ? [] : g.issues)"
                :key="issue.key"
                class="issues-row"
                :class="{ 'issues-row--ai': issueByAgent(issue), 'issues-row--archived': Boolean(issue.archived_at) }"
                role="button"
                tabindex="0"
                :draggable="(viewBy === 'status' && !issue.archived_at) || canDragToEpic(issue) ? 'true' : undefined"
                data-test="issues-row"
                :data-key="issue.key"
                :data-archived="issue.archived_at ? 'true' : undefined"
                :data-ai="issueByAgent(issue) ? 'true' : undefined"
                :data-unopened="issue.unopened ? 'true' : undefined"
                :data-priority="issue.priority"
                :data-level="issue.level"
                :data-selected="cursorKey === issue.key ? 'true' : 'false'"
                :data-checked="selSet.has(issue.key) ? 'true' : undefined"
                :data-overdue="overdueAttr(issue)"
                @click="onRowActivate(issue)"
                @keydown.enter.self.prevent="choose(issue)"
                @contextmenu="onRowContext(issue, $event)"
                @pointerdown="onRowPointerDown(issue, $event)"
                @pointermove="rowPress.move($event)"
                @pointerup="rowPress.up()"
                @pointercancel="rowPress.cancel()"
                @dragstart="onIssueDragStart($event, issue)"
                @dragend="onIssueDragEnd"
              >
                <template v-for="col in colOrder" :key="'r-' + col">
                  <!-- HUM-10 (Gmail): the row's box; shift-click checks the run from the last box clicked -->
                  <td v-if="col === 'key'" class="issues-c-key" v-bind="cellAttrs(issue, 'key')">
                    <span class="issues-keycell">
                      <input
                        type="checkbox"
                        class="issues-check"
                        tabindex="-1"
                        data-test="issues-row-check"
                        :checked="selSet.has(issue.key)"
                        :aria-label="t('issues_bulk.select_row', { key: issue.key })"
                        @pointerdown.stop
                        @click.stop="onCheck(issue, $event)"
                      >
                      <span class="issues-key">{{ issue.key }}</span>
                    </span>
                  </td>
                  <!-- SPL-1027 UPDATE: the title is edited in place (the pencil, or
                       Enter on the cell); Enter or leaving saves, Esc cancels -->
                  <td v-else-if="col === 'title'" class="issues-c-title" v-bind="cellAttrs(issue, 'title')">
                    <input
                      v-if="titleEdit.key === issue.key"
                      v-model="titleEdit.text"
                      class="issues-cell-input"
                      data-test="issues-row-title-input"
                      :aria-label="t('issues_crud.edit_title')"
                      @click.stop
                      @keydown.stop="onRowTitleKey($event, issue)"
                      @blur="commitRowTitle(issue)"
                    >
                    <span v-else class="issues-title-cell issues-title-cell--edit">
                      <!-- SPL-1559: a new issue I have not opened carries the unread row's mark -->
                      <span class="issues-title" :title="issue.title"><span v-if="issue.unopened" class="unread-dot issues-unopened-dot" data-test="issues-row-unopened" aria-hidden="true" />{{ issue.title }}</span>
                      <IssueTopicLink :task-id="issue.task_id" :issue-key="issue.key" />
                      <span v-if="issue.archived_at" class="issues-pill issues-archived-pill" data-test="issues-row-archived">{{ t('issues.archived_badge') }}</span>
                      <button v-if="!issue.archived_at" type="button" class="issues-title-edit" data-test="issues-row-title-edit" :aria-label="t('issues_crud.edit_title')" :title="t('issues_crud.edit_title')" @click.stop="startTitleEdit(issue)">
                        <UiIcon name="pencil" :size="14" />
                      </button>
                      <button v-if="!epicF && issue.epic" type="button" class="issues-pill issues-epic-tag" data-test="issues-row-epic" :title="epicTitleOf(issue.epic)" @click.stop="openMenu('epic', issue, $event)">{{ epicTitleOf(issue.epic) }}</button>
                    </span>
                  </td>
                  <td v-else-if="col === 'status'" v-bind="cellAttrs(issue, 'status')">
                    <span v-if="issue.archived_at" class="issues-row-status issues-row-status--archived" data-test="issues-row-status" data-status="archived" :title="t(statusHintKey(ISSUE_STATUS_ARCHIVED))">
                      <UiIcon name="archive" :size="14" class="issues-st issues-st--archived" />
                      <span class="issues-status-code">{{ statusLabel(ISSUE_STATUS_ARCHIVED) }}</span>
                    </span>
                    <button v-else type="button" class="issues-iconbtn issues-row-status" data-test="issues-row-status" :data-status="issue.status" :aria-label="t('issues.filter_status')" :title="t(statusHintKey(issue.status))" @click.stop="openMenu('status', issue, $event)">
                      <IssueGlyph :name="statusIcon(issue.status)" :size="14" :class="'issues-st issues-st--' + issue.status" />
                      <span class="issues-status-code">{{ statusLabel(issue.status) }}</span>
                    </button>
                  </td>
                  <!-- owner, topic e0f6f074 (SPL-972): prio and level are select boxes in the sheet -->
                  <td v-else-if="col === 'priority'" v-bind="cellAttrs(issue, 'priority')" @click.stop>
                    <select
                      class="issues-cell-select issues-prio"
                      :class="'issues-prio--' + issue.priority"
                      data-test="issues-row-priority"
                      :data-priority="issue.priority"
                      :disabled="Boolean(issue.archived_at)"
                      :aria-label="t('issues.field_priority')"
                      :value="String(issue.priority)"
                      @keydown.stop
                      @change="onRowPriority(issue, $event)"
                    >
                      <option v-for="n in ISSUE_PRIORITIES" :key="n" :value="String(n)">{{ n }}</option>
                    </select>
                  </td>
                  <td v-else-if="col === 'level'" v-bind="cellAttrs(issue, 'level')" @click.stop>
                    <select
                      class="issues-cell-select"
                      data-test="issues-row-level"
                      :data-level="issue.level"
                      :disabled="Boolean(issue.archived_at)"
                      :aria-label="t('issues.field_level')"
                      :title="t(levelKey(issue.level))"
                      :value="String(issue.level)"
                      @keydown.stop
                      @change="onRowLevel(issue, $event)"
                    >
                      <option v-for="n in ISSUE_LEVELS" :key="'rl' + n" :value="String(n)" :title="t(levelKey(n))">{{ n }}</option>
                    </select>
                  </td>
                  <td v-else-if="col === 'assignee'" v-bind="cellAttrs(issue, 'assignee')">
                    <button type="button" class="issues-person" data-test="issues-row-assignee" :data-assignee="issue.assignee" :disabled="Boolean(issue.archived_at)" :aria-label="t('issues.field_assignee')" @click.stop="!issue.archived_at && openMenu('assign', issue, $event)">
                      <SpoolAvatar v-if="issue.assignee" :id="issue.assignee" :box="boxOf(issue.assignee)" :size="20" />
                      <HumanName v-if="issue.assignee" :id="issue.assignee" :box="boxOf(issue.assignee)" />
                      <span v-else class="muted">{{ t('issues.no_assignee') }}</span>
                    </button>
                  </td>
                  <td v-else-if="col === 'reviewer'" v-bind="cellAttrs(issue, 'reviewer')">
                    <button type="button" class="issues-person" data-test="issues-row-reviewer" :data-reviewer="issue.reviewer" :aria-label="t('issues.field_reviewer')" @click.stop="openMenu('review', issue, $event)">
                      <HumanName v-if="issue.reviewer" :id="revId(issue.reviewer)" :box="revBox(issue.reviewer)" />
                      <span v-else class="muted">{{ t('issues.no_reviewer') }}</span>
                    </button>
                  </td>
                  <td v-else-if="col === 'label'" v-bind="cellAttrs(issue, 'label')">
                    <span class="issues-pills">
                      <button v-for="id in issue.labels" :key="id" type="button" class="issues-pill" data-test="issues-row-label" :disabled="Boolean(issue.archived_at)" @click.stop="!issue.archived_at && openMenu('label', issue, $event)">
                        <i class="issues-dot" :style="dotStyle(id)" />{{ labelText(id) }}
                      </button>
                      <!-- an empty Labels cell still opens the picker -->
                      <button v-if="!issue.labels.length && !issue.archived_at" type="button" class="issues-cellbtn" data-test="issues-row-label-add" :aria-label="t('issues.add_label')" :title="t('issues.add_label')" @click.stop="openMenu('label', issue, $event)">
                        <UiIcon name="plus" :size="14" />
                      </button>
                    </span>
                  </td>
                  <td v-else-if="col === 'deadline'" v-bind="cellAttrs(issue, 'deadline')" :data-deadline-edit="deadlineEditKey === issue.key ? 'true' : undefined" @click.stop>
                    <DeadlinePicker
                      v-if="deadlineEditKey === issue.key"
                      :model-value="deadlineToLocalInput(issue.deadline)"
                      :label="t('issues.field_deadline')"
                      test-id="issues-row-deadline-input"
                      time-test-id="issues-row-deadline-time"
                      @update:model-value="onRowDeadline(issue, $event)"
                    />
                    <button v-else type="button" class="issues-cellbtn issues-cellbtn--when" data-test="issues-row-deadline" :disabled="Boolean(issue.archived_at)" :aria-label="t('issues_crud.set_deadline')" :title="t('issues_crud.set_deadline')" @click="!issue.archived_at && startDeadlineEdit(issue)">
                      <time v-if="issue.deadline" class="issues-when" :datetime="issue.deadline">{{ when(issue.deadline) }}</time>
                      <UiIcon v-else name="calendar" :size="14" />
                    </button>
                  </td>
                  <td v-else-if="col === 'updated'" v-bind="cellAttrs(issue, 'updated')"><time v-if="issue.updated_at" class="issues-when issues-updated" :datetime="issue.updated_at">{{ when(issue.updated_at) }}</time></td>
                </template>
                <!-- SPL-1027 DELETE: a row action and the one destructive confirm (SPL-1001) -->
                <td class="issues-c-act" v-bind="cellAttrs(issue, 'actions')">
                  <button v-if="!issue.archived_at" type="button" class="issues-iconbtn issues-row-delete" data-test="issues-row-delete" :aria-label="t('issues_crud.delete')" :title="t('issues_crud.delete')" @click.stop="askDelete(issue)">
                    <UiIcon name="delete" :size="16" />
                  </button>
                </td>
              </tr>
          </tbody>
        </table>
        <!-- SPL-992: the phone's list - one card per issue, a tap opens it full screen -->
        <ul v-else class="issues-cards" :class="{ 'issues-cards--selecting': bulkOn }" data-test="issues-cards" :data-selecting="bulkOn ? 'true' : undefined">
          <li v-if="(loading && !issues.length) || loadError || !rowCount" class="issues-note">
            <p v-if="loading && !rowCount" class="muted" data-test="issues-loading">{{ t('issues.loading') }}</p>
            <p v-else-if="loadError" class="issues-error" role="alert" data-test="issues-error">{{ t(loadError) }}</p>
            <IssuesEmpty v-else :none="noIssuesYet" :creating="creating" @create="startCreate()" />
          </li>
          <li v-for="issue in (rowCount ? flat : [])" :key="issue.key" class="issues-card-li" :data-checked="selSet.has(issue.key) ? 'true' : undefined">
            <!-- HUM-10 (Gmail): the card's box, a full tap target at its start.
                 SPL-6646: only in the select phase, as a topic card's on a phone -->
            <label v-if="bulkOn" class="issues-check issues-check--card" @pointerdown.stop>
              <input
                type="checkbox"
                data-test="issues-card-check"
                :data-key="issue.key"
                :checked="selSet.has(issue.key)"
                :aria-label="t('issues_bulk.select_row', { key: issue.key })"
                @click.stop="onCheck(issue, $event)"
              >
            </label>
            <!-- HUM-10 (t1 aedca86a, f83f73b9): a card swipes the way a message
                 card does - LEFT archives (the menu's Archive and its confirm),
                 RIGHT opens the card's menu; the strip shows what a lift does -->
            <span
              v-if="swipe.key === issue.key && swipe.dx !== 0"
              class="issues-swipe-reveal"
              :class="swipe.dir === 'menu' ? 'issues-swipe-reveal--start' : 'issues-swipe-reveal--end'"
              :data-testid="`issues-swipe-${swipe.dir}-reveal`"
              :data-armed="swipe.armed ? 'true' : undefined"
              :style="{ '--swipe-w': `${Math.abs(swipe.dx)}px` }"
              aria-hidden="true"
            >
              <UiIcon :name="swipe.dir === 'menu' ? 'menu' : 'archive'" :size="20" />
              <span v-if="swipe.armed && swipe.dir !== 'menu'">{{ t('feed.swipe_archive') }}</span>
            </span>
            <button
              type="button"
              class="issues-card"
              :class="{ 'issues-card--ai': issueByAgent(issue), 'issues-card--archived': Boolean(issue.archived_at), 'issues-card--swiping': swipe.key === issue.key && swipe.dx !== 0, 'issues-card--settle': swipe.key === issue.key && swipe.settle }"
              :style="swipe.key === issue.key && swipe.dx !== 0 ? { '--swipe-dx': `${swipe.dx}px` } : undefined"
              data-test="issues-card"
              :data-key="issue.key"
              :data-archived="issue.archived_at ? 'true' : undefined"
              :data-ai="issueByAgent(issue) ? 'true' : undefined"
              :data-unopened="issue.unopened ? 'true' : undefined"
              :data-priority="issue.priority"
              :data-selected="cursorKey === issue.key ? 'true' : 'false'"
              :data-overdue="overdueAttr(issue)"
              @click="onCardActivate(issue)"
              @contextmenu="onRowContext(issue, $event)"
              @pointerdown="onCardPointerDown(issue, $event)"
              @pointermove="onCardPointerMove($event)"
              @pointerup="onCardPointerUp()"
              @pointercancel="onCardPointerCancel()"
            >
              <span class="issues-card__top">
                <span class="issues-key" data-test="issues-card-key">{{ issue.key }}</span>
                <span class="issues-card__status" data-test="issues-card-status" :data-status="issue.archived_at ? ISSUE_STATUS_ARCHIVED : issue.status">
                  <UiIcon v-if="issue.archived_at" name="archive" :size="14" class="issues-st issues-st--archived" />
                  <IssueGlyph v-else :name="statusIcon(issue.status)" :size="14" :class="'issues-st issues-st--' + issue.status" />
                  <span class="issues-status-code">{{ statusLabel(issue.archived_at ? ISSUE_STATUS_ARCHIVED : issue.status) }}</span>
                </span>
                <span class="issues-prio" :class="'issues-prio--' + issue.priority" data-test="issues-card-priority" :aria-label="t('issues.field_priority')">{{ issue.priority }}</span>
                <time v-if="issue.deadline" class="issues-when issues-card__due" data-test="issues-card-deadline" :datetime="issue.deadline">{{ when(issue.deadline) }}</time>
              </span>
              <span class="issues-card__title" data-test="issues-card-title"><span v-if="issue.unopened" class="unread-dot issues-unopened-dot" data-test="issues-card-unopened" aria-hidden="true" />{{ issue.title }}</span>
              <span class="issues-card__meta">
                <span class="issues-card__who" data-test="issues-card-assignee" :data-assignee="issue.assignee">
                  <SpoolAvatar v-if="issue.assignee" :id="issue.assignee" :box="boxOf(issue.assignee)" :size="20" />
                  <HumanName v-if="issue.assignee" :id="issue.assignee" :box="boxOf(issue.assignee)" />
                  <span v-else class="muted">{{ t('issues.no_assignee') }}</span>
                </span>
                <span v-if="issue.reviewer" class="issues-pill issues-card__rev" data-test="issues-card-reviewer" :data-reviewer="issue.reviewer" :title="t('issues.field_reviewer')">{{ t('issues.reviewer_chip', { who: person(issue.reviewer) }) }}</span>
                <span v-if="issue.archived_at" class="issues-pill issues-archived-pill" data-test="issues-card-archived">{{ t('issues.archived_badge') }}</span>
                <span v-if="!epicF && issue.epic" class="issues-pill issues-epic-tag">{{ epicTitleOf(issue.epic) }}</span>
                <span v-for="id in issue.labels" :key="id" class="issues-pill"><i class="issues-dot" :style="dotStyle(id)" />{{ labelText(id) }}</span>
              </span>
            </button>
            <IssueTopicLink variant="card" :task-id="issue.task_id" :issue-key="issue.key" />
          </li>
          <!-- inside the list, above the room the + button keeps free -->
          <li v-if="nextCursor && !loadError">
            <button type="button" class="btn ghost issues-more" data-test="issues-load-more" :disabled="loadingMore" @click="loadMore()">
              {{ loadingMore ? t('feed.loading_older') : t('feed.load_more') }}
            </button>
          </li>
        </ul>
        <!-- t1 d5d00918: the first page of rows (the reader's page size, SPL-6933), then the other lists' Load more -->
        <button
          v-if="!phone && nextCursor && !loadError"
          type="button"
          class="btn ghost issues-more"
          data-test="issues-load-more"
          :disabled="loadingMore"
          @click="loadMore()"
        >{{ loadingMore ? t('feed.loading_older') : t('feed.load_more') }}</button>
      </div>
    </div>
    <!-- SPL-992: the filter row of the sheet, as a bottom sheet on a phone -->
    <template v-if="phone && (filtersOpen || sortOpen)">
      <div class="issues-scrim" data-test="issues-sheet-scrim" @pointerdown.stop @click="filtersOpen = false; sortOpen = false" />
      <section v-if="filtersOpen" class="issues-sheet" role="dialog" aria-modal="false" :aria-label="t('issues_mobile.filters')" data-test="issues-filter-sheet">
        <header class="issues-sheet__h">
          <!-- SPL-1133: the X at the chosen corner (Mac = start, the default) -->
          <UiCloseButton side="start" :size="20" class="icon-btn issues-sheet__x" data-test="issues-filter-sheet-close" @click="filtersOpen = false" />
          <h3>{{ t('issues_mobile.filters') }}</h3>
          <UiCloseButton side="end" :size="20" class="icon-btn issues-sheet__x" data-test="issues-filter-sheet-close" @click="filtersOpen = false" />
        </header>
        <!-- t1 27b3ab77: Unread, the rows the Issues tab counts -->
        <div class="issues-sheet__f">
          <div class="issues-sheet__st">
            <button type="button" class="issues-chip" data-test="issues-filter-unread-m" :aria-pressed="unreadF ? 'true' : 'false'" :title="t('issues.filter_unread_hint')" @click="unreadF = !unreadF">{{ t('issues.filter_unread') }}</button>
          </div>
        </div>
        <IssueFilterStatus :status="statusF" mode="sheet" :per-epic="perEpicMode" @pick="statusF = $event" />
        <label class="issues-sheet__f">
          <span>{{ t('issues.filter_priority') }}</span>
          <IssueFilterPriority v-model="priorityF" />
        </label>
        <label class="issues-sheet__f">
          <span>{{ t('issues.filter_level') }}</span>
          <select v-model="levelF" data-test="issues-filter-level" :aria-label="t('issues.filter_level')">
            <option value="">{{ t('issues.filter_all') }}</option>
            <option v-for="n in ISSUE_LEVELS" :key="'ml' + n" :value="String(n)">{{ n }} - {{ t(levelKey(n)) }}</option>
          </select>
        </label>
        <label class="issues-sheet__f">
          <span>{{ t('issues.filter_assignee') }}</span>
          <IssueFilterAssignee v-model="assigneeF" mode="sheet" :people="assigneeOptions" />
        </label>
        <label class="issues-sheet__f">
          <span>{{ t('issues.filter_reviewer') }}</span>
          <PersonPicker
            v-model="reviewerF"
            test="issues-filter-reviewer"
            option-test="issues-filter-reviewer-opt"
            tall
            :label="t('issues.filter_reviewer')"
            :options="[{ id: '', label: t('issues.filter_all') }, { id: 'none', label: t('issues.no_reviewer') }, ...reviewerOptions]"
          />
        </label>
        <label class="issues-sheet__f">
          <span>{{ t('issues.filter_label') }}</span>
          <IssueFilterLabel v-model="labelF" :labels="labels" />
        </label>
        <div class="issues-sheet__f" role="group" :aria-label="t('issues.field_deadline')" data-test="issues-filter-deadline">
          <span>{{ t('issues.field_deadline') }}</span>
          <IssueFilterDeadline v-model="dueF" />
        </div>
        <div class="issues-sheet__foot">
          <button v-if="!noIssuesYet" type="button" class="btn ghost" data-test="issues-filter-clear" @click="clearFilters">{{ t('issues.filter_clear') }}</button>
          <button type="button" class="btn" data-test="issues-filter-sheet-done" @click="filtersOpen = false">{{ t('picker.done') }}</button>
        </div>
      </section>
      <section v-if="sortOpen" class="issues-sheet" role="dialog" :aria-label="t('issues_mobile.sort')" data-test="issues-sort-sheet">
        <header class="issues-sheet__h">
          <UiCloseButton side="start" :size="20" class="icon-btn issues-sheet__x" data-test="issues-sort-sheet-close" @click="sortOpen = false" />
          <h3>{{ t('issues_mobile.sort') }}</h3>
          <UiCloseButton side="end" :size="20" class="icon-btn issues-sheet__x" data-test="issues-sort-sheet-close" @click="sortOpen = false" />
        </header>
        <!-- SPL-1596: the current sort once, in words; each column once below,
             the current one checked; Reverse flips the direction -->
        <div class="issues-sort-now">
          <p data-test="issues-sort-now">{{ sortWords }}</p>
          <button v-if="sheetSort.col" type="button" class="btn ghost" data-test="issues-sort-reverse" @click="pickSort(sheetSort.col, sheetSort.dir === 'asc' ? 'desc' : 'asc')">{{ t('issues_mobile.sort_reverse') }}</button>
        </div>
        <div role="listbox" :aria-label="t('issues_mobile.sort')">
          <button
            v-for="o in sortChoices"
            :key="o.value"
            type="button"
            role="option"
            class="issues-menu__opt issues-sort-opt"
            data-test="issues-sort-opt"
            :data-value="o.value"
            :aria-selected="o.value === sheetSort.col ? 'true' : 'false'"
            @click="pickSort(o.value)"
          ><span>{{ o.label }}</span><UiIcon v-if="o.value === sheetSort.col" name="check" :size="16" /></button>
        </div>
      </section>
    </template>
    <!-- SPL-1027: > 820 px the opened issue is a modal (UiDialog: Esc, X,
         backdrop, focus trapped and handed back); a phone keeps level 3 -->
    <IssueDetailFrame
      :modal="!phone"
      :open="phone ? Boolean(form) : modalOpen"
      :title="form && !creating ? form.key : ''"
      class="issues-detail"
      :aria-label="t('issues.title')"
      @close="closeDetail"
    >
      <!-- CLE-77806 (owner, topic 260d2cbb): the issue's actions live in the
           modal header, so Delete left the body. CLE-77854 (owner, topic
           643330e5): Copy link / Archive / Delete are separate buttons there,
           no ☰ menu. Desktop only; the phone header carries its own. -->
      <template v-if="!phone && detail && !creating" #tools>
        <!-- SPL-9230: the text, the fields and these buttons collapse
             (useIssueFolds); the title shows here while its field is away -->
        <span v-if="partFolded.desc" class="topic-heading__title is-whole issues-fold-title" data-test="issues-fold-title" :title="form?.title">{{ form?.title }}</span>
        <template v-if="foldsOn">
          <IssueFoldToggle v-for="part in (['desc', 'fields', 'actions'] as const)" :key="part" :part="part" :collapsed="partFolded[part]" @toggle="togglePart" />
        </template>
        <IssueDetailActions v-show="!partFolded.actions" id="issues-part-actions" :copied="copiedKey === detail.key" :note="detail" @copy="detailCopy" @archive="detailArchive" @delete="detailDelete" />
      </template>
      <div v-if="form" class="issues-detail-in" data-test="issues-detail" :data-modal="phone ? 'false' : 'true'" :data-fold-desc="partFolded.desc || undefined" :data-fold-fields="partFolded.fields || undefined" :data-fold-full="foldFull || undefined">
      <header v-if="phone" class="issues-detail__h">
        <!-- SPL-9793: Back and the title in one bar, the open discussion's (.topic-head__bar, main.css).
             SPL-992: level 3 on a phone - Back goes to the list, like browser Back and a swipe right.
             SPL-9841: the header stays on top on scroll; its second row goes with the bars (main.css) -->
        <div class="topic-head__bar">
          <MobileBack class="issues-mback" data-test="issues-detail-back" />
          <IssueTitleField ref="titleEl" :value="detailTitleEdit ?? form.title" @input="onDraftInput($event, 'title')" @change="onTitle" />
        </div>
        <div class="issues-detail__row2">
          <span class="issues-key" :class="{ 'issues-key--bar': !creating }" data-test="issues-detail-key">{{ creating ? t('issues.new') : form.key }}</span>
          <span class="issues-detail__hgap" />
          <IssueDetailActions v-if="detail && !creating" tap :copied="copiedKey === detail.key" :note="detail" @copy="detailCopy" @archive="detailArchive" @delete="detailDelete" />
        </div>
      </header>
      <IssueTopicLink v-if="phone && detail && !creating" variant="line" :task-id="detail.task_id" :issue-key="detail.key" />
      <!-- CLE-77806 (owner, topic 260d2cbb): two columns above 820 px - the
           left ~70% holds title + description + subtasks + discussion, the right
           ~30% is the property panel (one control per row, label|value aligned).
           On a phone the panel stacks below the description (single column). -->
      <div class="issues-detail-cols">
        <div id="issues-part-desc" class="issues-detail-main">
          <IssueTitleField v-if="!phone" class="issues-detail__title" :value="detailTitleEdit ?? form.title" @input="onDraftInput($event, 'title')" @change="onTitle" />
          <!-- SPL-975: rendered markdown; a click or `e` edits, a click elsewhere saves -->
          <IssueDescription
            ref="descEl"
            :key="form.key || 'new'"
            class="issues-detail-desc"
            :text="form.description"
            :save="saveDescriptionShown"
            :keep-open="creating"
            :attach="creating ? undefined : attachToDescription"
            :fold="phone && foldsOn ? (phoneFolded.desc ? 'collapsed' : 'open') : undefined"
            @fold="togglePart('desc')"
            @draft="onDescriptionDraft"
            @submit="onDescriptionSubmit"
            @detached="onFilesDetached"
          />
          <div v-if="creating && !isTopKind(draft.kind)" class="issues-new-attrs">
            <IssueAttrInput v-for="f in ISSUE_ATTRS" :key="f + newSeq" v-model="draft.attrs[f]" :field="f" :required="f === 'attr_context'" @submit="onDescriptionSubmit" />
          </div>
          <!-- SPL-9355: the 11 fields, each edited in place; on a phone they fold with the description -->
          <LazyIssueFields v-if="detail && !creating && !isTopKind(detail.kind)" v-show="!phoneFolded.desc" :key="detail.key" :issue="detail" :save="saveField" @failed="showPart('desc')" />
          <p v-if="saveError" class="issues-error" role="alert" data-test="issues-save-error">{{ t(saveError, { reason: saveReason }) }}</p>
          <button v-if="creating" type="button" class="btn issues-detail-create" data-test="issues-create" :disabled="busy || !canCreate" @click="createIssue">{{ busy ? t('issues.creating') : t('issues.create') }}</button>
        </div>
        <!-- the property panel: one property per row, label | control, aligned.
             CLE-77806: on a phone it stacks right under the description (owner:
             "the panel stacks below the description"), before the subtasks and
             discussion; on desktop CSS grid puts it in the right column. -->
        <!-- SPL-9794: a phone folds the fields from their own heading row -->
        <IssueFoldRow v-if="phone && foldsOn" part="fields" controls="issues-part-fields" :collapsed="phoneFolded.fields" @toggle="togglePart">{{ t('sidebar.row_menu.properties') }}</IssueFoldRow>
        <aside v-show="!phoneFolded.fields" id="issues-part-fields" class="issues-detail-side" data-test="issues-detail-side">
          <div class="issues-panel" data-test="issues-props">
            <!-- Parent (an epic for an issue/feature, the parent for a subtask) -->
            <div v-if="(!isTopKind(form.kind) && form.kind !== 'subtask') || (form.kind === 'subtask' && detail)" class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.parent_issue') }}</span>
              <button v-if="!isTopKind(form.kind) && form.kind !== 'subtask'" type="button" class="issues-pctl" data-test="issues-epic" @click="openMenu('epic', detailOrDraft(), $event)">
                <span class="issues-pctl__v">{{ form.epic ? epicLabel(form.epic) : t('issues.no_epic') }}</span>
              </button>
              <button v-else type="button" class="issues-pctl" data-test="issues-parent" @click="openParent">
                <span class="issues-pctl__v">{{ detail ? detail.parent : '' }}</span>
              </button>
            </div>
            <!-- Status -->
            <div class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.field_status') }}</span>
              <span v-if="detail?.archived_at" class="issues-pval" data-test="issues-detail-archived">
                <UiIcon name="archive" :size="16" class="issues-st issues-st--archived" />
                <span class="issues-status-code">{{ statusLabel(ISSUE_STATUS_ARCHIVED) }}</span>
                <span class="issues-pill issues-archived-pill">{{ t('issues.archived_badge') }}</span>
              </span>
              <button v-else type="button" class="issues-pctl issues-pctl--status" data-test="issues-status" @click="openMenu('status', detailOrDraft(), $event)">
                <IssueGlyph :name="statusIcon(form.status)" :size="16" />
                <span class="issues-status-host" :title="t(statusHintKey(form.status))">
                  <span class="issues-status-code">{{ statusLabel(form.status) }}</span>
                  <span class="issues-status-tip" role="tooltip">{{ t(statusHintKey(form.status)) }}</span>
                </span>
              </button>
            </div>
            <!-- Priority. owner, topic e0f6f074 (SPL-972): a select box on desktop;
                 SPL-992: on a phone a button that opens a bottom sheet -->
            <div class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.field_priority') }}</span>
              <button v-if="phone" type="button" class="issues-pctl" data-test="issues-priority-btn" :data-priority="form.priority" @click="openMenu('priority', detailOrDraft(), $event)">
                <span class="issues-prio" :class="'issues-prio--' + form.priority">{{ form.priority }}</span>
              </button>
              <select v-else class="issues-pctl issues-cell-select" data-test="issues-priority" :aria-label="t('issues.field_priority')" :value="String(form.priority)" @keydown.stop @change="onDetailPriority">
                <option v-for="n in ISSUE_PRIORITIES" :key="'dp' + n" :value="String(n)">{{ n }}</option>
              </select>
            </div>
            <!-- Level. SPL-949: derived from the tree; nobody picks it (a phone
                 without a sheet gets a button, SPL-992) -->
            <div class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.field_level') }}</span>
              <!-- CLE-77816: a level-1 row's level is fixed (1); no sheet, read-only -->
              <button v-if="phone && !creating && !isTopKind(form.kind)" type="button" class="issues-pctl" data-test="issues-level-btn" :data-level="form.level" @click="openMenu('level', detailOrDraft(), $event)">
                <span class="issues-level">{{ levelShort(form.level) }}</span>
              </button>
              <span v-else class="issues-pval" data-test="issues-level" :data-level="form.level" :title="t(levelKey(form.level))">
                <span class="issues-level">{{ levelShort(form.level) }}</span>
              </span>
            </div>
            <!-- Assignee -->
            <div class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.field_assignee') }}</span>
              <button type="button" class="issues-pctl" data-test="issues-assignee" @click="openMenu('assign', detailOrDraft(), $event)">
                <SpoolAvatar v-if="activeAssignee" :id="activeAssignee" :box="boxOf(activeAssignee)" :size="20" />
                <HumanName v-if="activeAssignee" :id="activeAssignee" :box="boxOf(activeAssignee)" />
                <span v-else class="issues-pctl__v">{{ t('issues.no_assignee') }}</span>
              </button>
            </div>
            <!-- Reviewer (SPL-7177): the R7 seat, set when the review is queued, or a member (SPL-9229) -->
            <div class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.field_reviewer') }}</span>
              <button type="button" class="issues-pctl" data-test="issues-reviewer" :data-reviewer="activeReviewer" @click="openMenu('review', detailOrDraft(), $event)">
                <HumanName v-if="activeReviewer" :id="revId(activeReviewer)" :box="revBox(activeReviewer)" />
                <span v-else class="issues-pctl__v">{{ t('issues.no_reviewer') }}</span>
              </button>
            </div>
            <!-- Kind. Editable while creating (SPL cycle epic/feature/issue).
                 CLE-77816: a level-1 row (epic / feature) stays editable in the
                 dialog - a button toggles the two; a level-2/3 issue is fixed
                 by the tree, so it is read-only. -->
            <div class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.field_kind') }}</span>
              <button v-if="creating" type="button" class="issues-pctl" data-test="issues-kind" :data-kind="draft.kind" @click="toggleKind">
                <span class="issues-pctl__v">{{ t('issues.kind_' + draft.kind) }}</span>
              </button>
              <button v-else-if="detail && isTopKind(form.kind)" type="button" class="issues-pctl" data-test="issues-kind" :data-kind="form.kind" :title="t('issues.kind_toggle')" @click="editKind">
                <span class="issues-pctl__v">{{ t('issues.kind_' + form.kind) }}</span>
              </button>
              <span v-else class="issues-pval" data-test="issues-kind" :data-kind="form.kind">
                <span class="issues-pctl__v">{{ t('issues.kind_' + form.kind) }}</span>
              </span>
            </div>
            <!-- Deadline. owner, topic 778ad161: a calendar plus a 24-hour time,
                 shown and typed as YYYY-MM-DD HH:MM in every locale.
                 SPL-2034 (design B, t1 edc177bc): a set deadline has "Show in
                 calendar" beside it, a real link; red once the deadline passed.
                 Labelled, not a second bare calendar icon next to the
                 picker's own; it wraps under the picker in a narrow panel. -->
            <div class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.field_deadline') }}</span>
              <div class="issues-deadline-row">
                <DeadlinePicker
                  class="issues-deadline"
                  :model-value="form.deadline"
                  :label="t('issues.field_deadline')"
                  :hint="creating ? defaultDeadlineLocal() : ''"
                  test-id="issues-deadline"
                  time-test-id="issues-deadline-time"
                  @update:model-value="applyDeadline"
                />
                <NuxtLink
                  v-if="detailCalendarHref"
                  :to="localePath(detailCalendarHref)"
                  class="issues-iconbtn issues-to-calendar"
                  :class="{ 'issues-to-calendar--overdue': detailOverdue }"
                  data-test="issues-show-in-calendar"
                  :data-overdue="detailOverdue ? 'true' : undefined"
                  :title="t(detailOverdue ? 'calendar_event.show_in_calendar_overdue' : 'calendar_event.show_in_calendar')"
                >
                  <UiIcon name="calendar" :size="16" /><span>{{ t('calendar_event.show_in_calendar') }}</span>
                </NuxtLink>
              </div>
            </div>
            <!-- Labels -->
            <div class="issues-prow">
              <span class="issues-prow__k">{{ t('issues.field_labels') }}</span>
              <!-- SPL-1633 (owner, t1 4b3e268a): a set label is a chip with an x;
                   Backspace on the field takes the last one off -->
              <div class="issues-pctl issues-labels-field" data-test="issues-labels-field">
                <span v-for="id in activeLabels" :key="id" class="issues-pill issues-label-chip" data-test="issues-label-chip" :data-value="id">
                  <i class="issues-dot" :style="dotStyle(id)" /><span class="issues-label-chip__t">{{ labelText(id) }}</span>
                  <button
                    type="button"
                    class="issues-label-chip__x"
                    data-test="issues-label-chip-remove"
                    :aria-label="t('issues.remove_label', { name: labelText(id) })"
                    :title="t('issues.remove_label', { name: labelText(id) })"
                    @click.stop="removeLabel(id)"
                  >
                    <UiIcon name="x" :size="12" />
                  </button>
                </span>
                <button
                  type="button"
                  class="issues-labels-add"
                  data-test="issues-labels"
                  :aria-label="t('issues.add_label')"
                  :title="t('issues.add_label')"
                  @click="openMenu('label', detailOrDraft(), $event)"
                  @keydown.backspace.prevent="removeLastLabel"
                >
                  <span v-if="!activeLabels.length" class="issues-pctl__v">{{ t('issues.add_label') }}</span>
                  <UiIcon v-else name="plus" :size="14" />
                </button>
              </div>
            </div>
          </div>
          <div v-if="!creating && (form.created_by || form.updated_by)" class="issues-detail-meta">
            <p v-if="form.created_by" class="muted issues-meta">{{ t('issues.created_by', { name: person(form.created_by) }) }}</p>
            <p v-if="form.updated_by" class="muted issues-meta">{{ t('issues.updated_by', { name: person(form.updated_by) }) }}</p>
          </div>
        </aside>
        <!-- SPL-9548: last in a phone's new-issue form, under Create and the
             panel: it loads after them, and above Create it moved the button
             away from under a tap -->
        <IssueDraftDiscussions v-if="creating && phone" v-model="draft.discussions" :default-discussion="defaultDiscussion" />
        <!-- SPL-18: a level-2 issue's subtasks (left column on desktop, below the panel on a phone) -->
        <section v-if="!creating && form.kind === 'issue'" class="issues-subs issues-detail-subs" data-test="issues-subtasks">
          <!-- SPL-974: one plus+hierarchy icon; the subtask UI is a modal -->
          <div class="issues-subs__h">
            <h3>{{ t('issues.subtasks') }}</h3>
            <button
              type="button"
              class="issues-sub-add"
              data-test="issues-subtask-open"
              :title="t('issues.add_subtask')"
              :aria-label="t('issues.add_subtask')"
              aria-haspopup="dialog"
              @click="subtaskOpen = true"
            >
              <UiIcon name="subtask-add" :size="18" />
            </button>
          </div>
          <button
            v-for="sub in subtasks"
            :key="sub.key"
            type="button"
            class="issues-sub"
            data-test="issues-subtask"
            :data-key="sub.key"
            :data-status="sub.status"
            @click="choose(sub)"
          >
            <IssueGlyph :name="statusIcon(sub.status)" :size="14" />
            <span class="issues-key">{{ sub.key }}</span>
            <span class="issues-title">{{ sub.title }}</span>
          </button>
          <!-- not Lazy: a click before a lazy chunk lands mounts the dialog
               already open, so UiDialog's open watch never runs (no focus, no trap) -->
          <IssueSubtaskDialog v-model:open="subtaskOpen" :parent-key="form.key" :assignees="assigneeOptions" :discussions="parentDiscussions" @created="onSubtaskCreated" />
        </section>
        <!-- SPL-9233: every file of the issue, from its description and its comments -->
        <LazyIssueAttachments
          v-if="!creating && form.task_id"
          :key="form.key"
          class="issues-detail-files"
          v-bind="filesSection"
          :collapsed="filesFolded"
          :name="person"
          :attach="attachToDescription"
          @toggle="togglePart('files')"
          @attached="showPart('files')"
          @retry="loadComments(detail)"
        />
        <section v-if="!creating && form.task_id" class="issues-talk issues-detail-talk" data-test="issues-talk">
          <!-- SPL-9230: the error line sits in the description's part; collapsed, it shows here -->
          <p v-if="partFolded.desc && saveError" class="issues-error issues-talk__error" role="alert" data-test="issues-fold-error">{{ t(saveError, { reason: saveReason }) }}</p>
          <!-- SPL-963: the discussion takes its titles / 5 rows / full -->
          <!-- rdb 0181 (owner t1 62e48cef): Discussion | History, Jira style -->
          <!-- SPL-2784 (plan issue-tabs-panel-plan.md row 02): only tabs in the
               tablist, arrows / Home / End move between them (roving tabindex);
               the clip control sits beside it, kept mounted and only hidden on
               History, so switching tabs moves nothing -->
          <div class="issues-talk__bar">
            <div class="issues-talk__h" role="tablist" :aria-label="t('issues.discussion')" data-test="issues-talk-tablist">
              <button
                v-for="tab in TALK_TABS"
                :id="'issues-talk-tab-' + tab"
                :key="tab"
                type="button"
                role="tab"
                class="issues-talk__tab"
                data-test="issues-talk-tab"
                :data-value="tab"
                :aria-selected="talkTab === tab ? 'true' : 'false'"
                :aria-controls="'issues-talk-panel-' + tab"
                :tabindex="talkTab === tab ? 0 : -1"
                @click="talkTab = tab"
                @keydown="onTalkTabKey"
              >
                {{ tab === 'history' ? t('issue_history.tab') : t('issues.discussion') }}
              </button>
            </div>
            <div class="issues-talk__actions" data-test="issues-talk-actions" :data-tab="talkTab">
              <!-- SPL-9244 (owner, msg f9e16425): reverses the comments, in this dialog only.
                   SPL-10413 (owner, msg 47fe9c2d): an icon beside the size controls, its words the tooltip.
                   mousedown.prevent: the comment box keeps the focus, so a half-typed
                   comment is not posted by its blur. keydown.enter.stop: on a phone the
                   page's own Enter (open the selected issue) would take the key -->
              <button
                v-if="comments.length"
                id="issues-comment-order"
                type="button"
                class="issues-comment-order"
                data-test="issues-comment-order"
                :data-value="commentsNewestLast ? 'newest-last' : 'newest-first'"
                :title="t(commentsNewestLast ? 'settings.message_order.newest_last' : 'settings.message_order.newest_first')"
                :aria-label="t(commentsNewestLast ? 'settings.message_order.newest_last' : 'settings.message_order.newest_first')"
                @mousedown.prevent
                @keydown.enter.stop
                @click="reverseComments"
              ><UiIcon name="sort" size="1em" /></button>
              <LazyCardClipControl pane="thread" />
            </div>
          </div>
          <div v-if="talkTab === 'history'" id="issues-talk-panel-history" role="tabpanel" aria-labelledby="issues-talk-tab-history">
            <LazyIssueHistory :issue-key="form.key" :stamp="historyStamp" :name="person" :label="labelText" :archived="Boolean(detail?.archived_at)" />
          </div>
          <div v-else id="issues-talk-panel-discussion" class="issues-talk__panel" role="tabpanel" aria-labelledby="issues-talk-tab-discussion">
          <div id="issues-comment-flow" class="issues-comment-flow" :data-order="commentsNewestLast ? 'newest-last' : 'newest-first'">
          <IssueCommentList :drawn="commentsNewestLast" :rows="shownComments" :clip-mode="clipMode" :can-edit="canEdit" @edited="onCommentEdited" @deleted="onCommentDeleted" @reacted="onCommentReacted" />
          <!-- SPL-5710 (HUM-24, topic bc7c22e1): the comment box sits right
               beside the newest comment (SPL-9244: under the comments with the
               newest at the bottom, above them with it at the top), with a
               visible "Comment" label; an unlabelled box below the discussions
               read as "no comment field" -->
          <div id="issues-compose" class="issues-compose">
          <label class="issues-field issues-comment-field" data-test="issues-comment-field">
            <span class="issues-comment-field__label" data-test="issues-comment-label">{{ t('issues.comment_placeholder') }}</span>
            <!-- owner, topic 593a804a (SPL-973): no Comment button. Which key
                 sends is Settings -> Behaviour -> "Text fields" (SPL-976) -->
            <!-- SPL-985: @ opens the shared picker; Enter / Tab pick while it is open -->
            <span class="mention-anchor">
              <textarea
                ref="commentEl"
                v-model="commentText"
                data-test="issues-comment-input"
                rows="2"
                :placeholder="t(sk('issues_view.comment_hint'))"
                :disabled="busy"
                @input="commentMp.sync"
                @click="commentMp.sync"
                @keyup="commentMp.sync"
                @paste="commentFiles.onPaste"
                @blur="commentMp.close(); onCommentBlur()"
                @keydown="commentMp.onKeydown($event) || onSubmitKey($event, sendComment)"
              />
              <MentionList :picker="commentMp" :placement="commentsNewestLast ? 'above' : 'below'" />
            </span>
          </label>
          <!-- HUM-10 (t1 43ebdf0b): a comment takes files like a message - Ctrl+V
               or the composer's Attach; they go up with the comment -->
          <div class="issues-comment-files">
            <ul v-if="commentPicked.length" class="issues-comment-files__list">
              <li v-for="(f, i) in commentPicked" :key="f.name + i" data-test="issues-comment-file">
                <UiIcon name="paperclip" :size="14" />
                {{ f.name }} <small>{{ t('composer.file_bytes', { n: f.size }) }}</small>
                <button
                  type="button"
                  class="icon-btn"
                  :aria-label="t('composer.remove_file', { name: f.name })"
                  :title="t('composer.remove_file', { name: f.name })"
                  @click="commentPicked.splice(i, 1)"
                ><UiIcon name="x" :size="14" /></button>
              </li>
            </ul>
            <ClosableNotice v-if="commentPickLost" class="muted" role="status" data-testid="attach-nothing" @close="commentPickLost = false">{{ t('composer.attach_nothing') }}</ClosableNotice>
            <button
              type="button"
              tabindex="-1"
              class="icon-btn issues-comment-files__attach"
              data-test="issues-comment-attach"
              :disabled="busy"
              :aria-label="t('composer.attach')"
              :title="t('composer.attach')"
              @mousedown.prevent
              @click="commentFiles.openFiles"
            ><UiIcon name="paperclip" :size="16" /></button>
            <input
              ref="commentFileEl"
              type="file"
              multiple
              hidden
              tabindex="-1"
              data-test="issues-comment-attach-input"
              @change="commentFiles.onFiles"
              @cancel="commentFiles.onPickCancel"
            >
          </div>
          </div>
          <IssueCommentList :drawn="!commentsNewestLast" :rows="shownComments" :clip-mode="clipMode" :can-edit="canEdit" @edited="onCommentEdited" @deleted="onCommentDeleted" @reacted="onCommentReacted" />
          </div>
          <!-- spec 155 2.12 (SPL-5769): the person's own notes that link this
               issue, under the comment box; nobody else's -->
          <LazyIssueMyNotes :issue-key="form.key" />
          <!-- SPL-1593 (owner t1 fcf09921, msg 9a8e4764): the discussions it
               links; below the comment box since SPL-5710 -->
          <LazyIssueDiscussions :issue-key="form.key" :stamp="historyStamp" />
          </div>
        </section>
      </div>
      </div>
    </IssueDetailFrame>
    <UiConfirm
      :open="Boolean(delTarget)"
      :title="t('issues_crud.delete_title', { key: delTarget ? delTarget.key : '' })"
      testid="issues-delete"
      :confirm-label="t('issues_crud.delete')"
      :busy-label="t('issues_crud.deleting')"
      :busy="delBusy"
      :error="delError"
      :body-attrs="{ 'data-key': delTarget ? delTarget.key : '' }"
      @update:open="onDeleteOpen"
      @confirm="confirmDelete"
    >
      <p class="issues-del-title">{{ delTarget ? delTarget.title : '' }}</p>
      <p>{{ t('issues_crud.delete_body') }}</p>
    </UiConfirm>
    <!-- SPL-1226: the right-click / long-press context menu, shared with the
         epics sidebar; the page owns the actions -->
    <IssueRowMenu
      :open="Boolean(ctxTarget)"
      :x="ctxPoint.x"
      :y="ctxPoint.y"
      :items="rowMenuItems"
      @close="onCtxClose"
      @choose="onRowMenuChoose"
    />
    <!-- SPL-1226: archive / delete a whole epic or feature, stating the count -->
    <UiConfirm
      :open="Boolean(actConfirm)"
      :title="actConfirm ? t(actConfirmTitleKey, { key: actConfirm.target.key, count: actConfirm.count }) : ''"
      testid="issues-cascade"
      :confirm-label="actConfirmLabel"
      :busy-label="t(actConfirm && actConfirm.action === 'archive' ? 'issues_menu.archiving' : 'issues_crud.deleting')"
      :busy="actBusy"
      :error="actError"
      :body-attrs="{ 'data-key': actConfirm ? actConfirm.target.key : '', 'data-count': actConfirm ? String(actConfirm.count) : '0' }"
      @update:open="onActConfirmOpen"
      @confirm="runAction"
    >
      <p class="issues-del-title">{{ actConfirm ? actConfirm.target.title : '' }}</p>
      <p v-if="actConfirm && actConfirm.count > 0 && !actConfirm.target.top">{{ t('issues_menu.has_subs_body', { key: actConfirm.target.key, count: actConfirm.count }, actConfirm.count) }}</p>
      <p v-else-if="actConfirm && actConfirm.count > 0">{{ t(actConfirm.action === 'archive' ? 'issues_menu.archive_cascade_body' : 'issues_menu.delete_cascade_body', { count: actConfirm.count }) }}</p>
      <p v-else>{{ t(actConfirm && actConfirm.action === 'archive' ? 'issues_menu.archive_body' : 'issues_crud.delete_body') }}</p>
    </UiConfirm>
    <!-- SPL-1643: closing an epic closes and archives its open issues - one confirm naming the count -->
    <UiConfirm
      :open="Boolean(epicClose)"
      :title="epicClose ? t('issues_epic_close.title', { key: epicClose.key, count: epicClose.count }, epicClose.count) : ''"
      testid="issues-epic-close"
      :confirm-label="t('issues_epic_close.confirm')"
      :busy-label="t('issues_epic_close.closing')"
      :busy="busy"
      :body-attrs="{ 'data-key': epicClose ? epicClose.key : '', 'data-count': epicClose ? String(epicClose.count) : '0' }"
      @update:open="onEpicCloseOpen"
      @confirm="runEpicClose"
    >
      <p>{{ t('issues_epic_close.body') }}</p>
    </UiConfirm>
    <!-- HUM-10: archive / delete the checked rows - one confirm naming the count -->
    <UiConfirm
      :open="Boolean(bulkConfirm)"
      :title="bulkConfirm ? t(bulkConfirm === 'archive' ? 'issues_bulk.archive_title' : 'issues_bulk.delete_title', { count: selected.length }) : ''"
      testid="issues-bulk-confirm"
      :confirm-label="bulkConfirm ? t(bulkConfirm === 'archive' ? 'issues_bulk.archive_confirm' : 'issues_bulk.delete_confirm', { count: selected.length }) : ''"
      :busy-label="t(bulkConfirm === 'archive' ? 'issues_menu.archiving' : 'issues_crud.deleting')"
      :busy="bulkBusy"
      :body-attrs="{ 'data-count': String(selected.length), 'data-action': bulkConfirm || '' }"
      @update:open="onBulkConfirmOpen"
      @confirm="runBulkConfirm"
    >
      <p>{{ t(bulkConfirm === 'archive' ? 'issues_bulk.archive_body' : 'issues_bulk.delete_body') }}</p>
    </UiConfirm>
    <!-- SPL-992: on a phone every picker is a bottom sheet over a scrim -->
    <div v-if="menu && phone" class="issues-scrim" data-test="issues-sheet-scrim" @pointerdown.stop @click="menu = null" />
    <!-- SPL-1027: over the issue modal the picker rides above the backdrop -->
    <Teleport to="body" :disabled="!menuOverModal">
    <div
      v-if="menu"
      class="issues-menu"
      :class="{ 'issues-menu--status': menu.kind === 'status', 'issues-menu--label': menu.kind === 'label', 'issues-menu--parent': parentMenu, 'issues-sheet': phone, 'issues-menu--modal': menuOverModal }"
      :role="menu.kind === 'assign' || menu.kind === 'review' || menu.kind === 'deadline' || parentMenu ? undefined : 'listbox'"
      data-test="issues-menu"
      :data-kind="menu.kind"
      :style="phone ? undefined : menuStyle"
      @click.stop
    >
      <!-- SPL-2213: the person menu is a keyboard drop box; Escape or a pick
           closes it and the focus goes back to the button that opened it -->
      <PersonPicker
        v-if="menu.kind === 'assign'"
        mode="list"
        test="issues-person-search"
        option-test="issues-menu-option"
        :tall="phone"
        :autofocus="!phone"
        :label="t('issues.field_assignee')"
        :model-value="menu.bulk ? '' : (issues.find((i) => i.key === menu?.key)?.assignee ?? activeAssignee)"
        :options="[{ id: '', label: t('issues.no_assignee') }, ...assigneeOptions]"
        @pick="applyMenu"
        @close="menu = null"
      />
      <PersonPicker
        v-if="menu.kind === 'review'"
        mode="list"
        test="issues-reviewer-search"
        option-test="issues-menu-option"
        :tall="phone"
        :autofocus="!phone"
        :label="t('issues.field_reviewer')"
        :model-value="menu.bulk ? '' : (issues.find((i) => i.key === menu?.key)?.reviewer ?? activeReviewer)"
        :options="[{ id: '', label: t('issues.no_reviewer') }, ...reviewerOptions]"
        @pick="applyMenu"
        @close="menu = null"
      />
      <!-- SPL-9423: the bulk bar's Deadline, set or cleared on every checked row -->
      <IssueBulkDeadline v-if="menu.kind === 'deadline'" @pick="applyMenu" />
      <!-- SPL-4610: the three parent pickers search the same way, focused on a phone too -->
      <PersonPicker
        v-if="parentMenu"
        :key="menu.kind"
        mode="list"
        test="issues-parent-search"
        option-test="issues-menu-option"
        :tall="phone"
        autofocus
        :label="t('issues.search')"
        :empty-text="t('search.no_results')"
        :model-value="parentCurrent"
        :options="parentOptions"
        @pick="applyMenu"
        @close="menu = null"
      />
      <button
        v-for="(opt, i) in menuOptions"
        :key="opt.value"
        type="button"
        role="option"
        class="issues-menu__opt"
        data-test="issues-menu-option"
        :data-value="opt.value"
        :aria-selected="i === menuIndex ? 'true' : 'false'"
        :data-checked="menu.kind === 'label' ? String(labelSet(opt.value)) : undefined"
        :title="opt.hint || undefined"
        @click="applyMenu(opt.value)"
      >
        <span class="issues-status-code">{{ opt.label }}</span>
        <UiIcon v-if="menu.kind === 'label' && labelSet(opt.value)" class="issues-menu__check" name="check" :size="14" />
        <span v-if="opt.hint" class="issues-status-tip" role="tooltip">{{ opt.hint }}</span>
      </button>
      <form v-if="menu.kind === 'label'" class="issues-menu__add" @submit.prevent="addLabel">
        <input v-model="labelName" data-test="issues-label-name" :placeholder="t('issues.label_name')" :aria-label="t('issues.label_name')" @keydown.backspace="onLabelNameBackspace">
        <button type="submit" class="btn" data-test="issues-label-add">{{ t('issues.add_label') }}</button>
      </form>
    </div>
    </Teleport>
  </div>
</template>

<script setup lang="ts">
import { useSubmitKey } from '~/composables/useSubmitKey'
import { useMessageEdit } from '~/composables/useMessageEdit'
import type { EpicSummary, Issue, IssueLabel } from '~/utils/issues.mjs'
import type { IssueMenuItem } from '~/components/IssueRowMenu.vue'
import { useSessionStore } from '~/stores/session'
import { currentPageRead } from '~/composables/usePageSize'
import { useRosterStore } from '~/stores/roster'
import { useTopicStore } from '~/stores/topic'
import { useLiveFeed } from '~/stores/live'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useHumanNames } from '~/composables/useHumanNames'
import { useLive } from '~/composables/useLive'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { scrollRowToTop } from '~/utils/pane-scroll.mjs'
import { useCardClip } from '~/composables/useCardClip'
import { useCopyText } from '~/composables/useCopyText'
import { useMobileStack } from '~/composables/useMobileStack'
import { ISSUES_VIEWS } from '~/utils/view-prefs.mjs'
import { useIssueColumnGrips } from '~/composables/useIssueColumnGrips'
import { useIssueColumnOrder } from '~/composables/useIssueColumnOrder'
import { useIssueGroupDrag } from '~/composables/useIssueGroupDrag'
import { useIssueEpicDrop } from '~/composables/useIssueEpicDrop'
import { canDragToEpic, epicDropPatch } from '~/utils/issue-epic-drop'
import { useIssueOpen } from '~/composables/useIssueOpen'
import { useIssuePicker } from '~/composables/useIssuePicker'
import { useIssueCells } from '~/composables/useIssueCells'
import { useIssueActConfirm } from '~/composables/useIssueActConfirm'
import { useIssueCtxMenu } from '~/composables/useIssueCtxMenu'
import { useIssueSwipe } from '~/composables/useIssueSwipe'
import { useIssueBulk } from '~/composables/useIssueBulk'
import { useIssueComments } from '~/composables/useIssueComments'
import { useIssueFileList } from '~/composables/useIssueFileList'
import { useIssueKeys } from '~/composables/useIssueKeys'
import { useIssueFilters } from '~/composables/useIssueFilters'
import { useIssueDetailForm } from '~/composables/useIssueDetailForm'
import { useIssueDraftEntry } from '~/composables/useIssueDraftEntry'
import { ISSUE_ATTRS } from '~/utils/issue-attrs'
import { TALK_TABS, useIssueTalkTabs } from '~/composables/useIssueTalkTabs'
import { useIssueDisplay } from '~/composables/useIssueDisplay'
import { useIssueUnopened } from '~/composables/useIssueUnopened'
import { COLW_MAX, colMin, colWidthClasses, colWidthVars } from '~/utils/issues-colw.mjs'
import { ISSUE_STATUS_ARCHIVED, createMockIssues, isTopKind, issueByAgent, issueOverdue, normalizeIssue, normalizeLabel } from '~/utils/issues.mjs'
import { useMinuteNow } from '~/composables/useMinuteNow'
import { isNewIssue } from '~/utils/my-issues-count.mjs'
import { epicCloseOpenCount, epicClosedKeys } from '~/utils/issue-epic-close.mjs'
import { CALENDAR_CHANGED_EVENT } from '~/utils/calendar-reminders.mjs'
import {
  ISSUE_LEVELS, ISSUE_PRIORITIES, applyIssueFrame, applyLabelFrame, deadlineToLocalInput, defaultDeadlineLocal, levelKey, statusHintKey, statusLabel, stepKey,
} from '~/utils/issues-view.mjs'

const STATUS_ICON: Record<string, string> = {
  eval: 'status-backlog',
  todo: 'status-todo',
  wip: 'status-progress',
  diss: 'status-canceled',
  blocked: 'status-blocked',
  onhold: 'status-onhold',
  qas: 'status-review',
  done: 'status-done',
}
function statusIcon(status: string): string {
  return STATUS_ICON[status] || 'status-backlog'
}

const { t } = useI18n({ useScope: 'global' })
/* SPL-976: every text field's Enter follows Settings -> Behaviour -> "Text fields" */
const { onKeydown: onSubmitKey, hintFor: sk } = useSubmitKey()
const { mode: clipMode } = useCardClip('thread')
const route = useRoute()
const router = useRouter()
const session = useSessionStore()
const roster = useRosterStore()
const people = useHumanNames()
const api = useSpoolApi()
if (api.mock) api.bindIssuesMock((me: string) => createMockIssues({ me }))
const live = useLive()
/* SPL-982: a comment is a message card like any other, so its own author may
   edit / delete it. Same gate as the channel feed (LiveFeed): the shared
   MessageCard menu, double-click and Delete key all follow this. */
const { canEdit } = useMessageEdit()

const issues = ref<Issue[]>([])
const labels = ref<IssueLabel[]>([])
const loading = ref(false)
/* t1 d5d00918 (owner msg c74e95d4): a page of rows, then Load more; a page
   is the reader's page size (SPL-6933), at most ISSUE_READ_MAX a read (the
   hub refuses more with a 400); nextCursor is the hub's next_cursor ('' = no more). loadSeq drops a
   page that a newer load (a filter or sort change) superseded. */
const nextCursor = ref('')
const ISSUE_READ_MAX = 500
/* the hub's count of every row the filter matches (the bulk bar's "Select all N") */
const matchTotal = ref(0)
const loadingMore = ref(false)
let loadSeq = 0
const busy = ref(false)
const loadError = ref('')
const saveError = ref('')
const cursorKey = ref('')
const openKey = ref('')
const creating = ref(false)
/* SPL-8976: a fresh new-row description editor for each new draft */
const newSeq = ref(0)
const detail = ref<Issue | null>(null)
/* the comment box and its file input (useIssueComments), the bulk bar's page box (useIssueBulk) */
const commentEl = ref<HTMLTextAreaElement | null>(null)
const commentFileEl = ref<HTMLInputElement | null>(null)
const pageBoxEl = ref<HTMLInputElement | null>(null)
/* rdb 0181 + SPL-2784: Discussion | History, and their keys */
const { talkTab, onTalkTabKey } = useIssueTalkTabs(openKey)
/* the History tab reads again when the issue or its discussion moved, a
   comment edit included (SPL-6480: each edit is a History row) */
const historyStamp = computed(() => `${detail.value?.updated_at || ''}|${comments.value.length}|${comments.value.map((c) => c.edited_at || '').join()}`)
const titleEl = ref<{ focus: () => void } | null>(null)
const newTitleEl = ref<HTMLInputElement | null>(null)
/* SPL-8734: both sit in a cell of the column loop, where a plain ref is an array */
const setPageBox = (el: unknown) => { pageBoxEl.value = (el as HTMLInputElement | null) || null }
const setNewTitle = (el: unknown) => { newTitleEl.value = (el as HTMLInputElement | null) || null }
const descEl = ref<{ edit: () => Promise<void>, removeFile: (fileId: string) => Promise<void> } | null>(null)
const scrollerEl = ref<HTMLElement | null>(null)
const theadEl = ref<HTMLElement | null>(null)
const pageEl = ref<HTMLElement | null>(null)
/* HUM-10 (t1 40c135cb): the hub's own reason for a refused write, shown when
   the page has no words of its own for it (issues.save_failed_reason) */
const saveReason = ref('')
const { copy: copyText, copied: copiedKey } = useCopyText()
/* SPL-1593: the workspace's default discussion (the hub's list answer); a
   new issue starts linked to it, and the member may link others instead */
const defaultDiscussion = ref('')
/* SPL-18: the epics of the tenant (the hub's summary), shared with the
   Issues tab's left-most panel (ChannelSidebar reads the same state). */
const epics = useState<EpicSummary[]>('issue-epics', () => [])
/* SPL-8739 (owner HUM-10, t1 a9b43eff msg 5fa61b0c): a row or card past its
   deadline, still open, is tinted red; the clock ticks once a minute so a
   row turns red while the page stays open */
const minuteNow = useMinuteNow()
const overdueAttr = (issue: Issue) => (issueOverdue(issue, minuteNow.value) ? 'true' : undefined)

/* who a row names, labels, times, levels, refused words: composables/useIssueDisplay */
const { boxOf, person, revId, revBox, labelText, dotStyle, when, levelShort, meId, errorKey, failKey, refusedText } = useIssueDisplay({
  roster, people, live, labels, saveReason, t,
})
/* SPL-1559: the unopened marks: composables/useIssueUnopened */
const { markOpened, checkUnopened } = useIssueUnopened({ api, issues, detail, meId })

/* SPL-992 (epic SPL-988): at <= 820 px the page is the phone's level 2 and
   the open issue its level 3 - M1's useMobileStack owns levels and history */
const stack = useMobileStack()
const phone = computed(() => stack.isMobile.value)
/* the filter row, the sort and their sheets: composables/useIssueFilters */
const {
  sheetSort, sortOpen, sheetColumns, serverOrder, toggleSort, sortChoices, sortValue, sortWords, pickSort, assigneeOptions, assigneeTitle, reviewerOptions,
  epicF, epicTitle, selectedEpic, epicLabel, epicTitleOf, pickEpic, viewBy, pickView, folded, toggleFold, rowCount, shownGroups, flat,
  perEpicMode, keepArchived, unreadF, statusF, statusOpen, priorityF, levelF, assigneeF, reviewerF, labelF, dueF,
  filtersOpen, filterRefs, filtersActive, noIssuesYet, serverFilter, pickStatus, clearFilters, forgetUnknown,
} = useIssueFilters({
  route, router, t, storedSort: () => session.claims?.issues_sort, people: () => roster.people, person, epics, reload: () => { void load() },
  peopleKnown: () => Object.keys(roster.roster).length > 0, storedKnown: () => session.state === 'in',
  issues, phone, signedIn: () => session.state === 'in', meId, labelText,
  listRead: () => session.state === 'in' && !loading.value && !loadError.value && !nextCursor.value,
})
/* the issue form's inputs and the new-issue draft: composables/useIssueDetailForm */
const {
  draft, activeAssignee, activeReviewer, activeLabels, form, parentDiscussions, detailCalendarHref, detailOverdue, detailOrDraft, canCreate, createIssue, resetDraft,
  detailTitleEdit, onDraftInput, onTitle, onDescriptionSubmit, onDescriptionDraft, saveDescription, saveField,
  toggleKind, editKind, onDetailPriority, applyDeadline, removeLabel, removeLastLabel,
  subtasks, subtaskOpen, loadSubtasks, onSubtaskCreated, openParent,
} = useIssueDetailForm({
  api, phone, detail, creating, busy, saveError, saveReason, epics, epicF, defaultDiscussion, failKey, save, hold,
  poke: (p) => poke(p), created: onCreated, openIssueKey: (key) => openIssueKey(key),
})
/* drag a row onto another status group: composables/useIssueGroupDrag */
const { dropStatus, onRowDragStart, onRowDragEnd, onGroupDragOver, onGroupDragLeave, onGroupDrop } = useIssueGroupDrag({
  enabled: () => viewBy.value === 'status',
  drop: (key, status) => {
    const issue = issues.value.find((i) => i.key === key)
    if (issue && !issue.archived_at && status !== ISSUE_STATUS_ARCHIVED && issue.status !== status) void save(issue.key, { status })
  },
})
/* SPL-8738: the same row also drags onto an epic / feature of the Epics panel
   (any view); the panel asks, the page saves the picker's own body */
const epicDrag = useIssueEpicDrop()
function onIssueDragStart(ev: DragEvent, issue: Issue) {
  onRowDragStart(ev, issue)
  if (canDragToEpic(issue)) epicDrag.start(ev, issue)
}
function onIssueDragEnd() {
  onRowDragEnd()
  epicDrag.end()
}
watch(epicDrag.dropRequest, (req) => {
  if (!req) return
  const issue = issues.value.find((i) => i.key === req.key)
  const body = epicDropPatch(issue, req.epic)
  if (issue && body) void save(issue.key, body)
})
/* resizable columns: composables/useIssueColumnGrips (owner, topic beb4024f) */
const { issueCols, colWidths, onGripDown, onGripKey } = useIssueColumnGrips({
  table: () => pageEl.value?.querySelector<HTMLElement>('.issues-table'),
})
/* SPL-8734 the column order (drag a header, Alt+Shift+arrows): composables/useIssueColumnOrder */
const { colOrder, colOrderDefault, colMoving, colDropMark, onColDown, onColKey, resetColOrder, orderedColumns } = useIssueColumnOrder()
const shownColumns = orderedColumns(sheetColumns)

/* the one picker (status, priority, assignee, label, epic, level): composables/useIssuePicker */
const { menu, menuIndex, menuPos, labelName, menuOptions, parentMenu, parentOptions, parentCurrent, menuStyle, openMenu, clampMenuIntoView, onRowLevel, applyMenu, labelSet, onLabelNameBackspace, addLabel } = useIssuePicker({
  api, t, phone, issues, labels, epics, detail, creating, draft, cursorKey, busy, saveError, failKey, save,
  runBulkPatch: (kind, value) => runBulkPatch(kind, value),
})
/* SPL-1027: above 820 px an opened issue is the modal; its pickers ride above it */
const modalOpen = computed(() => !phone.value && Boolean(detail.value) && !creating.value)
const menuOverModal = computed(() => import.meta.client && modalOpen.value && Boolean(menu.value))
/* opening an issue and its ?issue= history entry: composables/useIssueOpen */
const { choose, closeDetail, writeIssueQuery, cancelOpen, openIssueKey, openLinkedIssue } = useIssueOpen({
  api, route, router, phone, modalOpen, issues, detail, creating, openKey, cursorKey, menu, saveError, failKey, hold, listName: () => epicTitle.value || t('issues.title'),
})
stack.rightPanel(() => phone.value && Boolean(form.value), closeDetail)
/* SPL-994: each sheet is the top level while open - Back closes it first */
stack.overlay(() => phone.value && filtersOpen.value, () => { filtersOpen.value = false })
stack.overlay(() => phone.value && sortOpen.value, () => { sortOpen.value = false })
stack.overlay(() => phone.value && Boolean(menu.value), () => { menu.value = null })

async function load() {
  if (!api.mock && session.state !== 'in') {
    issues.value = []
    loadError.value = session.state === 'out' ? 'issues.signed_out' : ''
    loading.value = session.state === 'loading'
    return
  }
  loading.value = true
  loadError.value = ''
  const seq = ++loadSeq
  loadingMore.value = false
  try {
    const { sort, dir } = serverOrder.value
    /* Unread filters on the client, so it reads the whole list, as the badge does */
    const limit = unreadF.value ? undefined : currentPageRead(ISSUE_READ_MAX)
    const data = await withSessionRetry(api, () => api.listIssues({ filter: serverFilter(), sort, dir, limit }))
    if (seq !== loadSeq) return
    nextCursor.value = data.next_cursor || ''
    matchTotal.value = unreadF.value ? (data.issues || []).filter((row) => isNewIssue(normalizeIssue(row))).length : Number((data as { total?: number }).total) || 0
    issues.value = (data.issues || []).map((row) => normalizeIssue(row))
    labels.value = (data.labels || []).map((row) => normalizeLabel(row))
    epics.value = data.epics || []
    defaultDiscussion.value = String((data as { default_discussion?: string }).default_discussion || '')
    forgetUnknown(labels.value.map((l) => l.id))
    if (cursorKey.value && !flat.value.some((i) => i.key === cursorKey.value)) cursorKey.value = flat.value[0]?.key || ''
    void openLinkedIssue()
  } catch (e) {
    loadError.value = errorKey(e as { status?: number, token?: string }, 'list')
  } finally {
    /* a read a newer one replaced does not end the loading */
    if (seq === loadSeq) loading.value = false
  }
}

/* Load more: the next page after the last one read, appended; a row the
   tab already holds (a live frame, a deep link) is not added twice */
async function loadMore() {
  if (!nextCursor.value || loadingMore.value || loading.value) return
  const seq = loadSeq
  loadingMore.value = true
  try {
    const { sort, dir } = serverOrder.value
    const cursor = nextCursor.value
    const data = await withSessionRetry(api, () => api.listIssues({ filter: serverFilter(), sort, dir, limit: currentPageRead(ISSUE_READ_MAX), cursor }))
    if (seq !== loadSeq) return
    const held = new Set(issues.value.map((i) => i.key))
    const more = (data.issues || []).map((row) => normalizeIssue(row)).filter((i) => !held.has(i.key))
    issues.value = [...issues.value, ...more]
    nextCursor.value = data.next_cursor || ''
  } catch (e) {
    if (seq === loadSeq) loadError.value = errorKey(e as { status?: number, token?: string }, 'list')
  } finally {
    if (seq === loadSeq) loadingMore.value = false
  }
}

function startCreate(status = '') {
  cancelOpen()
  creating.value = true
  newSeq.value++
  openKey.value = ''
  detail.value = null
  writeIssueQuery('')
  resetDraft(status)
  menu.value = null
  saveError.value = ''
  cursorCol.value = ''
  /* SPL-1027: > 820 px the new issue is the sheet's top row */
  void nextTick(() => (phone.value ? titleEl.value : newTitleEl.value)?.focus())
}
function cancelCreate() {
  creating.value = false
  saveError.value = ''
  menu.value = null
}

function scrollSelected() {
  const scroller = scrollerEl.value
  const key = cursorKey.value
  if (!scroller || !key) return
  const row = scroller.querySelector(`[data-test=issues-row][data-key="${CSS.escape(key)}"]`)
  if (!row) return
  scrollRowToTop(scroller, row)
  /* the sticky names + filter rows cover the top of the scroller */
  scroller.scrollTop -= theadEl.value?.getBoundingClientRect().height || 0
}
async function move(delta: number) {
  /* J on the last row read reads the next page first, so the walk goes on */
  const rows = flat.value
  if (delta > 0 && nextCursor.value && rows.length && rows[rows.length - 1].key === cursorKey.value) await loadMore()
  const next = stepKey(flat.value, cursorKey.value, delta)
  if (!next) return
  cursorKey.value = next
  const issue = flat.value.find((i) => i.key === next)
  if (issue && openKey.value && !creating.value) choose(issue)
  void nextTick(scrollSelected)
}
function hold(issue: Issue) {
  issues.value = applyIssueFrame(issues.value, { type: 'issue', issue })
  refreshEpics()
  if (detail.value && detail.value.key === issue.key) detail.value = issue
}
async function save(key: string, body: Record<string, unknown>) {
  busy.value = true
  saveError.value = ''
  try {
    const data = await withSessionRetry(api, () => api.updateIssue(key, body))
    keepOrDrop(key, data)
    /* SPL-2034: a calendar open in this tab reads its deadlines again */
    if ('deadline' in body) window.dispatchEvent(new Event(CALENDAR_CHANGED_EVENT))
    return true
  } catch (e) {
    /* SPL-1643: an epic with open issues closes only once confirmed */
    const open = epicCloseOpenCount(e)
    if (open !== null) epicClose.value = { key, body, count: open }
    else saveError.value = failKey(e)
    return false
  } finally {
    busy.value = false
  }
}
/* an update's answer: the row, or (an epic closed) the keys it archived */
function keepOrDrop(key: string, data: { issue: Issue }) {
  const gone = epicClosedKeys(key, data)
  if (!gone.length) { hold(normalizeIssue(data.issue)); return }
  dropKeys(gone)
  refreshEpics()
}
const epicClose = ref<{ key: string, body: Record<string, unknown>, count: number } | null>(null)
function onEpicCloseOpen(open: boolean) {
  if (!open && !busy.value) epicClose.value = null
}
async function runEpicClose() {
  const c = epicClose.value
  if (!c) return
  await save(c.key, { ...c.body, cascade: true })
  epicClose.value = null
}
const localePath = useLocalePath()
function onRowPriority(issue: Issue, ev: Event) {
  const n = Number((ev.target as HTMLSelectElement).value)
  if (n && n !== issue.priority) void save(issue.key, { priority: n })
}
/* a created issue: > 820 px the row stays in the sheet and the cursor moves
   on to its cells (SPL-1027); a phone opens it */
function onCreated(created: Issue) {
  cursorKey.value = created.key
  if (!phone.value) {
    cursorCol.value = 'status'
    focusCell()
    return
  }
  openKey.value = created.key
  detail.value = created
  writeIssueQuery(created.key)
}

/* the delete and archive confirms: composables/useIssueActConfirm */
const { actConfirm, actBusy, actError, askAction, onActConfirmOpen, runAction, actConfirmLabel, actConfirmTitleKey, delTarget, delBusy, delError, askDelete, onDeleteOpen, confirmDelete } = useIssueActConfirm({
  api, t, issues, subtasks, epics, detail, cursorKey, flat, menu, closeDetail, refreshEpics, errorKey, refusedText, phone, reload: load, keepArchived,
})
/* the open issue's discussion: composables/useIssueComments */
const {
  comments, poke, issueFiles, onCommentEdited, onCommentDeleted, onCommentReacted, loadComments, sendToDiscussion, attachToDescription,
  commentText, commentMp, commentFiles, commentPicked, commentPickLost, sendComment, onCommentBlur, leaveComment, newestLast: commentsNewestLast, shownComments, reverseComments,
} = useIssueComments({ api, live, t, detail, creating, phone, busy, saveError, failKey, commentEl, commentFileEl })
const { section: filesSection, onDetached: onFilesDetached } = useIssueFileList({ text: () => form.value?.description || '', files: issueFiles, descEl, talkTab, onEdited: onCommentEdited })
/* the right-click / long-press menu: composables/useIssueCtxMenu */
const { ctxTarget, ctxPoint, ctxItems, keysOn, openCtxMenu, openEpicMenu, onCtxClose, onCtxChoose, runIssueShortcut, detailCopy, detailArchive, detailDelete } = useIssueCtxMenu({
  api, route, router, issues, subtasks, detail, cursorKey, flat, saveError, selectedEpic, menuPos, copyText,
  choose, openIssueKey, openMenu, askAction, askDelete, loadComments, sendToDiscussion, save,
})
/* a card's swipes and a row's long-press: composables/useIssueSwipe */
const { swipe, rowPress, onRowContext, onRowPointerDown, onRowActivate, onCardPointerDown, onCardPointerMove, onCardPointerUp, onCardPointerCancel, restSwipe, takeCardClick } = useIssueSwipe({
  stack, cursorKey, choose, openCtxMenu, askAction, selecting: () => bulkOn.value,
})
/* SPL-1027: the sheet's cells, in place: composables/useIssueCells */
const { cursorCol, cellAttrs, cellEl, focusCell, stepCol, editCell, titleEdit, deadlineEditKey, startTitleEdit, commitRowTitle, onRowTitleKey, startDeadlineEdit, onRowDeadline } = useIssueCells({
  pageEl, cursorKey, flat, menu, save, openMenu, askDelete, choose, cols: () => colOrder.value,
})
/* Gmail-style checkboxes and the bulk bar: composables/useIssueBulk */
const {
  selected, selSet, bulkOn, flatKeys, bulkPage, allMatching, selectingAll, canMatchAll, bulkBusy, bulkProgress, bulkResult, bulkConfirm,
  clearSelection, onCheck, togglePage, tickKey, toggleFocused, selectAllMatching, onBulkAct, onBulkConfirmOpen, runBulkConfirm, runBulkPatch,
} = useIssueBulk({
  api, issues, flat, nextCursor, matchTotal, loadError, cursorKey, menu, menuPos, menuIndex, pageBoxEl,
  filters: filterRefs,
  loadMore, clampMenuIntoView, dropKeys, keepOrDrop, refreshEpics,
})
/* SPL-6646 (t1 11d7836d): the topics' select phase. A row menu offers
   Select (spec 186 4.6, H4), right after Edit, which stays first (CLE-77816),
   and it ticks the row; on a phone a tap on a card toggles it while the
   phase is on, instead of opening the issue. */
const SELECT_ITEM: IssueMenuItem = { id: 'select', icon: 'check', labelKey: 'topic_select.select' }
const rowMenuItems = computed<IssueMenuItem[]>(() => {
  const key = ctxTarget.value?.key || ''
  const items = ctxItems.value
  if (!key || !flatKeys.value.includes(key) || selSet.value.has(key)) return items
  const at = items[0]?.id === 'edit' ? 1 : 0
  return [...items.slice(0, at), SELECT_ITEM, ...items.slice(at)]
})
function onRowMenuChoose(id: string) {
  if (id !== 'select') return onCtxChoose(id)
  const key = ctxTarget.value?.key || ''
  onCtxClose()
  tickKey(key, true)
}
function onCardActivate(issue: Issue) {
  if (!bulkOn.value) return onRowActivate(issue)
  if (takeCardClick()) return
  tickKey(issue.key)
}
/* SPL-6646 (R7 W1): the card swipes rest in the select phase; one under way snaps back */
watch(bulkOn, (on) => { if (on) restSwipe() })
/* SPL-9230: the dialog's three collapsible parts; `e` and a save that fails
   open the description's again */
const { on: foldsOn, folded: partFolded, phoneFolded, filesFolded, full: foldFull, toggle: togglePart, show: showPart, showOnFail } = useIssueFolds(() => Boolean(detail.value) && !creating.value && (phone.value || Boolean(form.value?.task_id)), () => phone.value)
const saveDescriptionShown = showOnFail(saveDescription)
const shownDescEl = computed(() => descEl.value && { edit: async () => { await showPart('desc'); await descEl.value?.edit() } })
/* the page's keyboard and the click outside a pop-up: composables/useIssueKeys */
useIssueKeys({
  route, pageEl, phone, modalOpen, creating, detail, form, flat, cursorKey, cursorCol, deadlineEditKey, filtersOpen, sortOpen, statusOpen,
  selected, keysOn, menu, menuIndex, menuOptions, descEl: shownDescEl, applyMenu, openMenu, cellEl, focusCell, stepCol, editCell, move, choose,
  closeDetail, startCreate, cancelCreate, clearSelection, toggleFocused, runIssueShortcut, detailOrDraft, talkTab, commentEl, leaveComment,
})

function dropKeys(keys: string[]) {
  const gone = new Set(keys)
  issues.value = issues.value.filter((i) => !gone.has(i.key))
  subtasks.value = subtasks.value.filter((i) => !gone.has(i.key))
  if (detail.value && gone.has(detail.value.key)) closeDetail()
  if (cursorKey.value && gone.has(cursorKey.value)) cursorKey.value = flat.value[0]?.key || ''
}
watch(() => session.state, () => { void load() }, { immediate: true })
/* SPL-8212: "Turn into an issue" on a message opens its prefilled draft
   here, after the list (and the epics) load */
useIssueDraftEntry({ loading, draft, start: () => startCreate() })
watch(detail, (issue) => {
  if (creating.value) return
  void loadComments(issue)
  void loadSubtasks(issue)
  void markOpened(issue)
})
/* SPL-18: a frame can move an issue between epics or change its status, so
   the left-most panel's counts are re-read (one light read, debounced). */
let epicsTimer: ReturnType<typeof setTimeout> | null = null
function refreshEpics() {
  if (epicsTimer) clearTimeout(epicsTimer)
  epicsTimer = setTimeout(async () => {
    epicsTimer = null
    try {
      const data = await withSessionRetry(api, () => api.listIssues({ filter: { kind: 'epic' } }))
      epics.value = data.epics || []
    } catch { /* the next load re-reads it */ }
  }, 400)
}
let offIssue = () => {}
let offLabel = () => {}
let offBack = () => {}
onMounted(() => {
  colWidths.value = { ...issueCols.widths.value }
  useTopicStore().close()
  useLiveFeed('pane').close()
  offIssue = live.onIssue((f) => {
    const before = issues.value
    issues.value = applyIssueFrame(issues.value, f, { keepArchived: keepArchived.value })
    void checkUnopened(before, f)
    refreshEpics()
    const fi = (f as { issue?: { parent?: string } }).issue
    if (detail.value && fi && fi.parent === detail.value.key) void loadSubtasks(detail.value)
  })
  offLabel = live.onIssueLabel((f) => { labels.value = applyLabelFrame(labels.value, f) })
  offBack = live.onReconnected(() => { void load() })
})
onUnmounted(() => {
  offIssue()
  offLabel()
  offBack()
})
</script>

<style scoped>
.issues-page {
  display: flex;
  flex: 1 1 auto;
  min-width: 0;
  min-height: 0;
  height: 100%;
  max-width: 100%;
  overflow: clip;
}
.issues-list {
  flex: 1 1 auto;
  min-width: 0;
  min-height: 0;
  display: flex;
  flex-direction: column;
  overflow: clip;
}
.issues-head { gap: 8px; }
/* topic e5b17522 (owner): the highlighted view toggle starts ~1.5 cm (57px
   @96dpi) to the right of the + button. The 8px header gap already sits
   between them, so the extra margin is 57 - 8 = 49px. Clear filters then flows
   right after the toggle with the normal header gap. */
.issues-head__views { margin-inline-start: 49px; }
.issues-head__clear { flex: 0 0 auto; }
/* t1 27b3ab77: Unread on reads as a chosen filter */
.issues-head__clear[aria-pressed="true"] { background: var(--color-selected); border-color: var(--color-accent); }
/* owner b82f3853: the epic/feature actions button (three-line menu glyph).
   "not next to it, but just 5 mm right from the screen edge" - it sits at the
   inline END of the title row, ~5 mm (19px @96dpi) from the content's right
   edge; margin-inline-* are logical, so RTL mirrors it to the left edge. It
   stays enabled-looking but dims and blocks its click when nothing is selected,
   so the tooltip explaining why still shows on hover (a real [disabled] button
   suppresses the title). */
.issues-head__menu { flex: 0 0 auto; margin-inline-start: auto; margin-inline-end: 19px; display: inline-flex; align-items: center; justify-content: center; padding-inline: 8px; }
.issues-head__menu[data-disabled='true'] { opacity: .45; cursor: default; }
/* SPL-978: Material-style round + (accent fill, elevation, hover lift, press ripple) */
.issues-fab {
  position: relative;
  flex: 0 0 auto;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2rem;
  height: 2rem;
  padding: 0;
  border: 0;
  border-radius: 50%;
  overflow: hidden;
  background: var(--color-accent);
  color: var(--color-on-accent);
  cursor: pointer;
  box-shadow: 0 1px 3px rgba(0, 0, 0, 0.3), 0 1px 2px rgba(0, 0, 0, 0.2);
  transition: box-shadow 0.15s ease, background-color 0.15s ease, transform 0.1s ease;
}
/* SPL-8729 (owner, t1 74cac3cf msg 263cdb76): "20% smaller" on desktop:
   2.5rem -> 2rem, the 22px plus -> 1.1rem (17.6px). The phone FAB keeps 56px. */
.issues-fab .ui-icon { width: 1.1rem; height: 1.1rem; }
.issues-fab:hover {
  background: var(--color-accent-pressed);
  box-shadow: 0 3px 6px rgba(0, 0, 0, 0.3), 0 2px 4px rgba(0, 0, 0, 0.22);
}
.issues-fab:active { transform: scale(0.96); }
.issues-fab::after {
  content: '';
  position: absolute;
  inset: 0;
  border-radius: 50%;
  background: currentColor;
  opacity: 0;
  transform: scale(0);
  transition: transform 0.3s ease, opacity 0.45s ease;
  pointer-events: none;
}
.issues-fab:active::after { opacity: 0.2; transform: scale(1); transition: none; }
@media (prefers-reduced-motion: reduce) {
  .issues-fab, .issues-fab::after { transition: none; }
  .issues-fab:active { transform: none; }
}
.issues-shortcuts {
  margin: 0;
  padding: 0 12px 6px;
  font-size: 0.75rem;
  min-width: 0;
}
.issues-tools {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-end;
  gap: 6px 10px;
  padding: 0 12px 8px;
  min-width: 0;
}
.issues-filters select,
.issues-filters input,
.issues-tools select,
:deep(.issues-status-dd__btn) {
  max-width: 100%;
  min-width: 0;
  background: var(--color-bg-2);
  color: var(--color-fg);
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  padding: 4px 8px;
  font: inherit;
}
/* owner, topic e00da93b: the closed Assignee control is as wide as its value,
   like prio / level, never wider than 13em; a long name ends in an ellipsis
   and reads in full on hover. The open list keeps its own width. Firefox has
   no field-sizing yet and just gets the cap. */
.issues-fcell { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.issues-fcell__name { font-size: 0.75rem; color: var(--color-muted); white-space: nowrap; }
.issues-filters select, .issues-tools select { field-sizing: content; }
.issues-filters :deep(.person-picker) { align-items: flex-start; }
.issues-filters :deep(.issues-filter-assignee),
.issues-filters :deep(.issues-filter-reviewer) {
  field-sizing: content;
  max-width: 13em;
  overflow: hidden;
  white-space: nowrap;
  text-overflow: ellipsis;
}
/* owner, topic e0f6f074 (SPL-972): prio / level cells are select boxes, the same box as the filter row's */
.issues-cell-select {
  min-width: 3.25rem;
  padding: 2px 6px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg-2);
  color: var(--color-fg);
  font: inherit;
  font-size: 0.875rem;
  font-variant-numeric: tabular-nums;
  cursor: pointer;
}
select.issues-cell-select.issues-prio { display: inline-block; min-width: 3.25rem; font-size: 0.875rem; text-align: start; }
.issues-prop--select { display: inline-flex; align-items: center; gap: 6px; cursor: default; }
.issues-row-status { display: inline-flex; align-items: center; gap: 4px; font-size: 0.75rem; white-space: nowrap; }
.issues-status-dd { position: relative; }
:deep(.issues-status-dd__btn) { cursor: pointer; text-align: start; }
/* the Status filter reads as the same control as the selects beside it
   (topic e00da93b); row 07: the selects draw the same chevron, so the four
   arrows sit on one line */
.issues-frow select,
.issues-frow :deep(.issues-status-dd__btn) {
  appearance: none;
  padding-inline-end: 22px;
  background-image: linear-gradient(45deg, transparent 50%, currentColor 50%), linear-gradient(135deg, currentColor 50%, transparent 50%);
  background-position: calc(100% - 12px) 55%, calc(100% - 8px) 55%;
  background-size: 4px 4px, 4px 4px;
  background-repeat: no-repeat;
}
:deep(.issues-status-dd__list) {
  position: absolute;
  z-index: 25;
  top: calc(100% + 4px);
  left: 0;
  min-width: 8rem;
  background: var(--color-surface);
  border: 1px solid var(--color-border-strong);
  border-radius: var(--radius-sm);
  padding: 4px;
  box-shadow: var(--focus-3d);
}
:deep(.issues-status-dd__opt),
.issues-menu__opt,
.issues-status-host { position: relative; }
:deep(.issues-status-dd__opt) {
  display: block;
  width: 100%;
  text-align: start;
  background: transparent;
  border: 0;
  color: inherit;
  font: inherit;
  padding: 4px 8px;
  cursor: pointer;
}
:deep(.issues-status-dd__opt[aria-selected="true"]) { background: var(--color-selected); }
.issues-status-tip,
:deep(.issues-status-tip) {
  display: none;
  position: absolute;
  left: calc(100% + 6px);
  top: 50%;
  transform: translateY(-50%);
  z-index: var(--z-popover);
  white-space: nowrap;
  pointer-events: none;
  padding: 2px 6px;
  font-size: 0.75rem;
  line-height: 1.3;
  color: var(--color-fg);
  background: var(--color-surface);
  border: 1px solid var(--color-border-strong);
  border-radius: var(--radius-sm);
  box-shadow: var(--focus-3d);
}
:deep(.issues-status-dd__opt:hover > .issues-status-tip),
:deep(.issues-status-dd__opt:focus-visible > .issues-status-tip),
.issues-menu__opt:hover > .issues-status-tip,
.issues-menu__opt:focus-visible > .issues-status-tip,
.issues-status-host:hover > .issues-status-tip,
.issues-status-host:focus-visible > .issues-status-tip { display: block; }
.issues-menu--status { overflow: visible; }
.issues-menu--status .issues-status-tip { left: auto; right: calc(100% + 6px); }
.issues-prop .issues-status-tip { left: auto; right: 0; top: calc(100% + 4px); transform: none; }
.issues-more { display: block; margin: 8px auto 12px; }
.issues-scroll {
  flex: 1 1 auto;
  min-height: 0;
  min-width: 0;
  overflow: auto;
}
/* owner, topic e00da93b: a sheet - gridlines, a sticky names + filter row */
.issues-table {
  border-collapse: separate;
  border-spacing: 0;
  min-width: 100%;
  font-size: 0.875rem;
}
.issues-table th,
.issues-table td {
  border-inline-end: 1px solid var(--color-border);
  border-bottom: 1px solid var(--color-border);
  padding: 4px 8px;
  text-align: start;
  vertical-align: middle;
  white-space: nowrap;
}
.issues-table thead th { position: sticky; z-index: 2; background: var(--color-bg); }
.issues-names th { top: 0; height: 1.75rem; font-size: 0.75rem; font-weight: 600; color: var(--color-muted); }
/* SPL-8734: a header drags to a new place (Key stays first); the dragged one
   dims and a bar marks where it lands */
.issues-names th:not(.issues-c-key) { cursor: grab; user-select: none; }
.issues-names th[data-col-moving='true'] { opacity: 0.55; cursor: grabbing; }
.issues-names th[data-col-drop]::before { content: ''; position: absolute; inset-block: 0; width: 2px; background: var(--focus-ring); pointer-events: none; }
.issues-names th[data-col-drop='before']::before { inset-inline-start: 0; }
.issues-names th[data-col-drop='after']::before { inset-inline-end: 0; }
.issues-frow th { top: 1.75rem; font-weight: normal; }
/* row 07 (plan issues-multiselect-panel-plan.md 3.6, t1 0f67a177): every
   filter control is one 36 px box - it was 34 px x5, the deadline field 24
   and its calendar button 44 - on one top edge */
.issues-frow { --frow-h: 36px; }
.issues-frow select,
.issues-frow :deep(.issues-status-dd__btn),
.issues-frow :deep(.issues-filter-assignee),
.issues-frow :deep(.issues-filter-reviewer),
.issues-frow :deep(.dlp__text),
.issues-frow :deep(.dlp__open) {
  box-sizing: border-box;
  height: var(--frow-h);
  min-height: var(--frow-h);
  vertical-align: middle;
}
.issues-frow :deep(.dlp__open) { min-width: var(--frow-h); }
.issues-c-key { width: 1%; }
/* owner HUM-10 (t1 53ab04e7): Gmail's boxes - one per row before its key, the
   page box in the filter row above them; a checked row is tinted */
.issues-bulk-host { display: contents; }
.issues-keycell { display: inline-flex; align-items: center; gap: 6px; }
.issues-check { width: 16px; height: 16px; margin: 0; flex: 0 0 auto; vertical-align: middle; accent-color: var(--color-accent); cursor: pointer; }
/* SPL-8739: past its deadline and still open: the reddish tint (opaque, so
   the sticky key cell takes it too); checked, hover and selected come later
   in this sheet with their own overdue fills (SPL-9005, below them) */
.issues-row[data-overdue='true'] > td { background: var(--color-overdue-row); }
.issues-row[data-checked='true'] > td, .issues-table .issues-row[data-checked='true'] > .issues-c-key { background: var(--color-selected); }
/* SPL-6646 (t1 11d7836d, "they should not be shown be default"): as a topic
   card's (spec 186 4.1 item 2), a row's box shows on hover and focus, and on
   every row once one is checked (the select phase) */
.issues-row .issues-check { opacity: 0; pointer-events: none; }
.issues-row:hover .issues-check,
.issues-row:focus-within .issues-check,
.issues-table[data-selecting='true'] .issues-row .issues-check { opacity: 1; pointer-events: auto; }
.issues-head__select { margin-inline-start: 4px; }
.issues-bulk-done { margin: 0; padding: 4px 20px; font-size: 0.875rem; }
/* owner, topic beb4024f: a resized column - the width the reader dragged,
   exactly (min = max), its body cells clipped with an ellipsis; header
   controls shrink with it. Unset columns keep the automatic layout. */
.issues-table.issues-w-key [data-col="key"] { width: var(--iw-key); min-width: var(--iw-key); max-width: var(--iw-key); }
.issues-table.issues-w-title [data-col="title"] { width: var(--iw-title); min-width: var(--iw-title); max-width: var(--iw-title); }
.issues-table.issues-w-status [data-col="status"] { width: var(--iw-status); min-width: var(--iw-status); max-width: var(--iw-status); }
.issues-table.issues-w-priority [data-col="priority"] { width: var(--iw-priority); min-width: var(--iw-priority); max-width: var(--iw-priority); }
.issues-table.issues-w-level [data-col="level"] { width: var(--iw-level); min-width: var(--iw-level); max-width: var(--iw-level); }
.issues-table.issues-w-assignee [data-col="assignee"] { width: var(--iw-assignee); min-width: var(--iw-assignee); max-width: var(--iw-assignee); }
.issues-table.issues-w-label [data-col="label"] { width: var(--iw-label); min-width: var(--iw-label); max-width: var(--iw-label); }
.issues-table.issues-w-deadline [data-col="deadline"] { width: var(--iw-deadline); min-width: var(--iw-deadline); max-width: var(--iw-deadline); }
.issues-table.issues-w-updated [data-col="updated"] { width: var(--iw-updated); min-width: var(--iw-updated); max-width: var(--iw-updated); }
.issues-table[class*="issues-w-"] td[data-col] { overflow: hidden; text-overflow: ellipsis; }
.issues-table[class*="issues-w-"] .issues-frow th[data-col] select { max-width: 100%; }
.issues-col-grip {
  position: absolute;
  inset-block: 0;
  inset-inline-end: -4px;
  width: 8px;
  cursor: col-resize;
  z-index: 4;
  touch-action: none;
}
.issues-col-grip::after {
  content: '';
  position: absolute;
  inset-block: 4px;
  inset-inline-start: 3px;
  width: 2px;
  border-radius: var(--radius-pill);
  background: transparent;
}
.issues-col-grip:hover::after,
.issues-col-grip:focus-visible::after,
.issues-col-grip[data-dragging="true"]::after { background: var(--color-accent, currentColor); }
/* a sheet's frozen first column: the key stays in view when the table scrolls sideways */
.issues-table .issues-c-key { position: sticky; inset-inline-start: 0; z-index: 1; background: var(--color-bg); }
.issues-table thead .issues-c-key { z-index: 3; }
.issues-table { width: 100%; }
/* the Title column takes what is left and gives it up first (owner screenshot,
   topic e00da93b): the cell asks for 100% of the table, and its grid's
   minmax(0, 1fr) makes its smallest width the 10rem floor, not the whole
   title - so Label / Deadline / Updated stay in view beside an open issue */
.issues-table td.issues-c-title { width: 100%; }
.issues-title-cell { display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: center; gap: 6px; min-width: 10rem; }
.issues-title-cell .issues-epic-tag { max-width: 8rem; }
/* SPL-1559: a new issue, not yet opened - the unread row's dot and bold title */
.issues-unopened-dot { margin-inline-end: 6px; vertical-align: middle; }
.issues-row[data-unopened] .issues-title, .issues-card[data-unopened] .issues-card__title { font-weight: 700; }
/* SPL-5350 (owner, t1 0ca07420): a list row's title wraps to a second line
   and stops at two, like the phone card; the full title reads on hover */
.issues-c-title .issues-title {
  display: -webkit-box;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  line-clamp: 2;
  white-space: normal;
  overflow-wrap: anywhere;
}
.issues-table .issues-person { max-width: 10rem; }
.issues-table .issues-pill { max-width: 7rem; }
/* the header sort button and its triangle: components/SheetSortButton.vue */
.issues-note { white-space: normal; }
.issues-note p { margin: 4px 0; }
.issues-group__cell { padding: 0; background: var(--color-bg); }
.issues-row { cursor: pointer; }
/* SPL-2120 (owner HUM-10, t1 28559e83 msg 68dd229e): the rows of a group
   alternate a lighter and a darker shade (the sticky key cell layers it over
   its opaque fill); hover, selected and checked paint over it. SPL-2173:
   an issue an AI agent filed carries no left bar. */
.issues-row:where(:nth-child(even of .issues-row)) > td { background: var(--color-row-alt); }
.issues-row:where(:nth-child(even of .issues-row)) > .issues-c-key { background: linear-gradient(var(--color-row-alt), var(--color-row-alt)), var(--color-bg); }
.issues-row:hover td { background: var(--color-surface-hover); }
.issues-row[data-selected="true"] td { background: var(--color-selected); }
.issues-row[data-selected="true"] td:first-child { box-shadow: inset var(--select-bar-w) 0 0 var(--focus-ring); }
/* SPL-9005 (owner HUM-10, t1 a9b43eff msg 13085324: "cannot see any reddish
   backround on the issue with 21st of December deadline", the row was
   selected): an overdue row stays red in every state - a red bar at its
   start (inside the selection bar when selected) and a deeper red fill when
   hovered, selected or checked */
.issues-row[data-overdue='true'] > td:first-child { box-shadow: inset var(--select-bar-w) 0 0 var(--color-danger); }
.issues-row[data-overdue='true']:hover > td { background: var(--color-overdue-row-hover); }
.issues-row[data-overdue='true'][data-selected="true"] > td,
.issues-row[data-overdue='true'][data-checked='true'] > td,
.issues-table .issues-row[data-overdue='true'][data-checked='true'] > .issues-c-key { background: var(--color-overdue-row-selected); }
.issues-row[data-overdue='true'][data-selected="true"] > td:first-child { box-shadow: inset var(--select-bar-w) 0 0 var(--focus-ring), inset calc(2 * var(--select-bar-w)) 0 0 var(--color-danger); }
.issues-key { flex: 0 0 auto; color: var(--color-muted); font-variant-numeric: tabular-nums; }
.issues-title {
  flex: 1 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.issues-iconbtn, .issues-level, .issues-pill, .issues-person, .issues-prop {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-width: 0;
  background: transparent;
  border: 0;
  color: inherit;
  font: inherit;
  cursor: pointer;
  padding: 2px;
}
.issues-person { max-width: 12rem; overflow: hidden; }
.issues-person :deep(.human-name__text) {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.issues-pills { display: flex; gap: 4px; min-width: 0; flex: 0 1 auto; overflow: hidden; }
.issues-pill {
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  padding: 0 6px;
  max-width: 8rem;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.issues-dot {
  width: 8px;
  height: 8px;
  border-radius: var(--radius-pill);
  background: var(--color-muted);
  display: inline-block;
}
.issues-when { flex: 0 0 auto; color: var(--color-muted); font-size: 0.75rem; }
.issues-level {
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  padding: 0 4px;
  font-size: 0.75rem;
}
.issues-prio {
  display: inline-block;
  min-width: 1.25rem;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  font-size: 0.75rem;
  font-variant-numeric: tabular-nums;
  text-align: center;
}
.issues-prio--1 { color: var(--color-danger); }
.issues-prio--2 { color: var(--color-warn); }
.issues-prio--3 { color: var(--color-accent); }
.issues-prio--4, .issues-prio--5 { color: var(--color-muted); }
.issues-st--wip { color: var(--color-warn); }
.issues-st--qas { color: var(--color-accent-2); }
.issues-st--done, .issues-st--eval { color: var(--color-ok); }
.issues-st--diss, .issues-st--todo { color: var(--color-muted); }
.issues-st--blocked { color: var(--color-danger); } /* the SPL-952 blocker red */
.issues-st--onhold, .issues-st--archived { color: var(--color-muted); }
/* SPL-7077: archived rows read as muted with a subtle pill */
.issues-row--archived, .issues-card--archived { opacity: 0.68; }
.issues-row--archived .issues-title, .issues-card--archived .issues-card__title { color: var(--color-muted); }
.issues-row-status--archived { color: var(--color-muted); cursor: default; }
.issues-archived-pill { font-size: 0.75rem; color: var(--color-muted); background: var(--color-bg-2); border-color: var(--color-border); cursor: default; }
/* SPL-1027: the frame (the phone's aside, or UiDialog's body) scrolls; the
   content is one column, capped for reading in the wide modal */
.issues-detail {
  min-width: 0;
  min-height: 0;
  overflow: auto;
  background: var(--color-bg);
}
.issues-detail-in {
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-width: 0;
  padding: 12px;
}
.issues-detail-in[data-modal="true"] { padding: 16px 20px 20px; max-width: 1040px; margin-inline: auto; box-sizing: border-box; width: 100%; }
/* CLE-77806 (owner, topic 260d2cbb): the modal is two columns above 820 px -
   description ~70% left, the property panel ~30% right. A phone (aside) keeps
   the single column, so this only shapes the modal. */
.issues-detail-in[data-modal="true"] .issues-detail-cols {
  display: grid;
  grid-template-columns: minmax(0, 1fr) clamp(240px, 30%, 320px);
  grid-template-areas: "main side" "subs side" "files side" "talk side";
  align-items: start;
  column-gap: 24px;
  row-gap: 12px;
}
.issues-detail-in[data-modal="true"] .issues-detail-main { grid-area: main; min-width: 0; }
.issues-detail-in[data-modal="true"] .issues-detail-subs { grid-area: subs; min-width: 0; }
.issues-detail-in[data-modal="true"] .issues-detail-files { grid-area: files; min-width: 0; }
.issues-detail-in[data-modal="true"] .issues-detail-talk { grid-area: talk; min-width: 0; }
.issues-detail-in[data-modal="true"] .issues-detail-side { grid-area: side; min-width: 0; border-inline-start: 1px solid var(--color-border); padding-inline-start: 20px; }
/* SPL-9230 (owner, msg 7dfc72d0): a collapsed part gives its room to the
   discussion. display: none, not v-if: an unsaved edit stays in its field.
   With the description and the fields away the discussion is the dialog's
   whole body: its panel is the one scroller, the comment box stays in view. */
.issues-detail-in[data-fold-desc] :is(.issues-detail-main, .issues-detail-subs),
.issues-detail-in[data-fold-fields] .issues-detail-side { display: none; }
.issues-detail-in[data-modal="true"][data-fold-desc] .issues-detail-cols { grid-template-areas: "files side" "talk side"; }
.issues-detail-in[data-modal="true"][data-fold-fields] .issues-detail-cols { grid-template-columns: minmax(0, 1fr); grid-template-areas: "main" "subs" "files" "talk"; }
/* SPL-9233: the discussion is the whole body here, so the attachments wait with the description */
.issues-detail-in[data-fold-full] .issues-detail-files { display: none; }
.issues-detail-in[data-modal="true"][data-fold-full] { height: 100%; max-width: none; padding: 0; }
.issues-detail-in[data-modal="true"][data-fold-full] .issues-detail-cols { flex: 1 1 0; min-height: 0; grid-template-areas: "talk"; grid-template-rows: minmax(0, 1fr); align-items: stretch; }
.issues-detail-in[data-fold-full] .issues-talk { min-height: 0; gap: 0; }
.issues-detail-in[data-fold-full] .issues-talk__bar { flex: 0 0 auto; padding-inline: 20px; }
.issues-detail-in[data-fold-full] .issues-talk__error { padding: 8px 20px 0; }
.issues-detail-in[data-fold-full] .issues-talk > [role="tabpanel"] { flex: 1 1 0; min-height: 0; overflow: auto; overscroll-behavior: contain; padding: 8px 20px 0; }
.issues-detail-in[data-fold-full] .issues-talk__panel > * { flex-shrink: 0; }
.issues-comment-flow, .issues-compose { display: flex; flex-direction: column; gap: 8px; min-width: 0; }
.issues-detail-in[data-fold-full] .issues-compose { gap: 4px; position: sticky; bottom: 0; z-index: 2; padding-block: 8px; background: var(--color-surface); }
.issues-detail-in[data-fold-full] .issues-comment-flow[data-order="newest-first"] .issues-compose { top: 0; bottom: auto; }
.issues-fold-title { flex: 0 1 auto; max-width: 30vw; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
/* the phone stacks one column, in DOM order: description, panel, subtasks, attachments, discussion */
.issues-detail-cols { display: flex; flex-direction: column; gap: 12px; }
.issues-detail-main { display: flex; flex-direction: column; gap: 12px; min-width: 0; }
.issues-detail-desc { min-height: 6.5rem; }
.issues-detail-desc[data-folded] { min-height: 0; }
.issues-detail-create { align-self: flex-start; }
.issues-new-attrs { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 18rem), 1fr)); gap: 8px 12px; min-width: 0; }
.issues-newrow .issues-new-attrs { margin-top: 8px; }
/* a phone: two to a row, so Create is on the first screen (SPL-9548) */
@media (max-width: 820px) {
  .issues-new-attrs { grid-template-columns: repeat(auto-fit, minmax(min(100%, 8.5rem), 1fr)); align-items: start; }
}
/* the property panel: one property per row, label | control aligned in a grid.
   Every row uses the same track sizes, so the label edges and the control left
   edges line up down the panel (owner: "vertically aligned").
   issues-06 (SPL-3072): one label column width (--issues-meta-k) for every row
   and the created/updated lines under it, 12 px between rows. The column
   geometry stays 5.5rem + 10 px: the pickers open right under their field
   (tests/e2e/issues-crud-modal.test.mjs M3). */
.issues-detail-side { --issues-meta-k: 5.5rem; --issues-meta-gap: 10px; }
.issues-panel { display: grid; grid-template-columns: minmax(0, 1fr); row-gap: 12px; min-width: 0; }
.issues-prow { display: grid; grid-template-columns: var(--issues-meta-k) minmax(0, 1fr); align-items: center; column-gap: var(--issues-meta-gap); min-width: 0; }
.issues-prow__k { font-size: 0.75rem; font-weight: 500; color: var(--color-muted); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.issues-pctl, .issues-pval {
  box-sizing: border-box;
  width: 100%;
  min-height: 34px;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 5px 9px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
  font: inherit;
  text-align: start;
  min-width: 0;
}
button.issues-pctl { cursor: pointer; }
button.issues-pctl:hover, select.issues-pctl:hover { border-color: var(--color-border-strong); }
button.issues-pctl:focus-visible, select.issues-pctl:focus-visible { border-color: var(--color-accent); outline: none; }
.issues-pval { cursor: default; background: transparent; }
.issues-pctl__v { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; }
select.issues-pctl { appearance: auto; }
/* the status tooltip drops under the control, like the old chip's (was .issues-prop) */
.issues-pctl--status { position: relative; }
.issues-pctl .issues-status-tip { left: auto; right: 0; top: calc(100% + 4px); transform: none; }
.issues-pctl .issues-status-host { min-width: 0; overflow: hidden; }
.issues-pctl .issues-status-code { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
/* the deadline picker fills its row's control column; the text input shrinks so
   the calendar button always stays inside the panel */
.issues-prow .issues-deadline { width: 100%; flex-wrap: nowrap; }
.issues-prow .issues-deadline :deep(.dlp__text) { flex: 1 1 auto; min-width: 0; }
/* created / updated by: under the panel, its text on the value column's edge */
.issues-detail-meta { margin-top: 12px; padding-top: 12px; padding-inline-start: calc(var(--issues-meta-k) + var(--issues-meta-gap)); border-top: 1px solid var(--color-border); display: grid; row-gap: 4px; min-width: 0; }
.issues-detail-meta .issues-meta { overflow-wrap: anywhere; }
.issues-detail__hgap { flex: 1 1 auto; }
/* SPL-1027: the sheet's CRUD cells */
.issues-c-act { width: 1%; white-space: nowrap; text-align: center; }
.issues-cell-input {
  width: 100%;
  min-width: 10rem;
  box-sizing: border-box;
  padding: 3px 6px;
  border: 1px solid var(--color-accent);
  border-radius: var(--radius-sm);
  background: var(--color-bg-2);
  color: var(--color-fg);
  font: inherit;
}
/* the pencil takes its own track: the cell grows by it, the title keeps its room */
.issues-title-cell--edit { grid-template-columns: minmax(0, 1fr) auto auto; gap: 4px; min-width: calc(10rem + 28px); }
.issues-title-edit, .issues-cellbtn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  min-width: 24px;
  min-height: 24px;
  padding: 0 4px;
  border: 1px solid transparent;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--color-muted);
  font: inherit;
  cursor: pointer;
}
.issues-cellbtn--when { color: inherit; }
.issues-cellbtn--when .ui-icon { color: var(--color-muted); }
.issues-title-edit { opacity: 0; }
.issues-row:hover .issues-title-edit,
.issues-row[data-selected="true"] .issues-title-edit,
.issues-title-edit:focus-visible { opacity: 1; }
.issues-title-edit:hover, .issues-cellbtn:hover, .issues-title-edit:focus-visible, .issues-cellbtn:focus-visible { color: var(--color-fg); border-color: var(--color-border); }
.issues-row-delete { color: var(--color-muted); }
.issues-row-delete:hover, .issues-row-delete:focus-visible { color: var(--color-danger); }
/* the cell cursor is the focused cell: the one global focus ring marks it */
.issues-newrow { background: var(--color-selected); }
.issues-newrow__acts { display: inline-flex; gap: 2px; }
.issues-newrow__kind { cursor: pointer; }
.issues-del-title { font-weight: 600; }
.issues-detail-del { align-self: flex-start; }
.issues-menu.issues-menu--modal { z-index: calc(var(--z-modal) + 1); }
/* SPL-1028: the view switch (a segmented control) and the status groups */
.issues-views { display: inline-flex; border: 1px solid var(--color-border); border-radius: var(--radius-sm); overflow: hidden; }
.issues-views__opt {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 10px;
  border: 0;
  background: transparent;
  color: var(--color-muted);
  font: inherit;
  cursor: pointer;
}
.issues-views__opt + .issues-views__opt { border-inline-start: 1px solid var(--color-border); }
.issues-views__opt[aria-checked="true"] { background: var(--color-selected); color: var(--color-fg); }
.issues-group__h th { padding: 0; text-align: start; background: var(--color-bg-2); position: static; }
.issues-group__hin { display: flex; align-items: center; gap: 6px; padding: 4px 8px; min-width: 0; }
.issues-group__fold {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 28px;
  padding: 0 6px;
  border: 0;
  border-radius: var(--radius-sm);
  background: transparent;
  color: inherit;
  font: inherit;
  font-weight: 600;
  cursor: pointer;
}
.issues-group__n { color: var(--color-muted); font-weight: 400; font-variant-numeric: tabular-nums; }
.issues-group[data-drop="true"] { outline: 2px dashed var(--color-accent); outline-offset: -2px; }
.issues-row[draggable="true"] { cursor: grab; }
.issues-detail__h { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-width: 0; }
.issues-field textarea, .issues-field input, .issues-menu__add input {
  width: 100%;
  max-width: 100%;
  min-width: 0;
  box-sizing: border-box;
  background: var(--color-bg-2);
  color: var(--color-fg);
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  padding: 6px 8px;
  font: inherit;
}
/* the title's look is the open discussion's (IssueTitleField, SPL-9793); pulled
   out by its padding + border (9 px) so its text starts on the description's
   label edge (issues-06) */
.issues-detail__title { margin-inline: -9px; }
.issues-field { display: flex; flex-direction: column; gap: 4px; min-width: 0; font-size: 0.8125rem; color: var(--color-muted); }
.issues-comment-field__label { font-weight: 600; color: var(--color-fg); }
.issues-props { display: flex; flex-wrap: wrap; align-items: flex-start; gap: 6px; min-width: 0; }
/* the deadline takes a row of its own: a chip beside it would stretch to its height */
.issues-props > .issues-field { flex-basis: 100%; }
.issues-prop { border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 4px 8px; }
.issues-prop--fixed { cursor: default; display: inline-flex; align-items: center; gap: 4px; }
.issues-meta { margin: 0; font-size: 0.75rem; }
.issues-talk { display: flex; flex-direction: column; gap: 8px; min-width: 0; }
.issues-comment-files { display: flex; flex-direction: column; align-items: flex-end; gap: 4px; min-width: 0; }
.issues-comment-files__list { align-self: stretch; list-style: none; margin: 0; padding: 0; display: flex; flex-wrap: wrap; gap: 6px; }
.issues-comment-files__list li { display: inline-flex; align-items: center; gap: 4px; padding: 2px 6px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); font-size: 0.8125rem; min-width: 0; overflow-wrap: anywhere; }
.issues-comment-files > p { margin: 0; align-self: stretch; font-size: 0.8125rem; }
.issues-deadline { display: flex; gap: 6px; flex-wrap: wrap; }
.issues-deadline-row { display: flex; flex-wrap: wrap; align-items: center; gap: 2px 6px; min-width: 0; }
/* SPL-2034: a 48 px target; red once the deadline passed */
.issues-to-calendar { flex: 0 0 auto; display: inline-flex; align-items: center; gap: 6px; min-height: 48px; padding: 0 8px; border-radius: var(--radius-sm); color: var(--color-accent); font-size: 0.875rem; text-decoration: none; }
.issues-to-calendar:hover { text-decoration: underline; }
.issues-to-calendar--overdue { color: var(--color-danger); background: color-mix(in srgb, var(--color-danger) 12%, transparent); }
.issues-deadline select { min-width: 5.5rem; }
.issues-subs { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.issues-subs h3 { margin: 8px 0 0; font-size: 0.875rem; }
.issues-sub { display: flex; align-items: center; gap: 8px; min-width: 0; padding: 4px 6px; border: 0; border-radius: var(--radius-sm); background: transparent; color: inherit; text-align: start; cursor: pointer; }
.issues-sub:hover { background: color-mix(in srgb, currentColor 8%, transparent); }
.issues-sub .issues-title { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.issues-subs__h { display: flex; align-items: center; gap: 8px; min-width: 0; }
.issues-sub-add { display: inline-flex; align-items: center; justify-content: center; min-width: 28px; min-height: 28px; margin-top: 8px; padding: 0; border: 1px solid transparent; border-radius: var(--radius-sm); background: transparent; color: var(--color-muted); cursor: pointer; }
.issues-sub-add:hover, .issues-sub-add:focus-visible { color: var(--color-fg); border-color: var(--color-border); }
.issues-talk h3 { margin: 8px 0 0; font-size: 0.875rem; }
/* SPL-2655 (owner t1 67d850ce, plan issue-tabs-panel-plan.md Option 1): 3D
   folder tabs. The selected tab marks its TOP edge in the focus outline's own
   colour (one colour when focused too) and takes the fill of the panel it
   joins, its bottom border in that fill, so it opens into the panel. The panel
   is the dialog on desktop, the page on a phone. SPL-10413 (owner msgs eba1cce2,
   6539251c: "20% less high", "this darker blues does not work"): the other tab
   has the panel's fill too, and the title bars' depth without a dark lower edge. */
.issues-talk__h { --issues-talk-panel: var(--color-bg); display: flex; align-items: flex-end; gap: 8px; min-width: 0; border-bottom: 1px solid var(--color-border); }
.issues-detail-in[data-modal='true'] .issues-talk__h { --issues-talk-panel: var(--color-surface); }
.issues-talk__tab { min-block-size: 2.2rem; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; margin: 8px 0 -1px; padding: 0.25rem 1rem; border: 1px solid transparent; border-bottom-color: var(--color-border); border-radius: var(--radius-sm) var(--radius-sm) 0 0; background: var(--issues-talk-panel); box-shadow: var(--title-shine), var(--title-drop); font-family: inherit; font-size: 0.875rem; font-weight: 500; color: var(--color-muted); cursor: pointer; }
.issues-talk__tab:hover { color: var(--color-fg); }
@media not all and (hover: none) and (pointer: coarse) {
  .issues-talk__tab[aria-selected='false']:hover { box-shadow: var(--title-shine-hover), var(--title-drop-hover); }
}
.issues-talk__tab[aria-selected='false']:active { box-shadow: var(--title-press); }
@media (prefers-reduced-motion: no-preference) {
  .issues-talk__tab { transition: box-shadow .12s ease; }
}
.issues-talk__tab[aria-selected='true'] { position: relative; z-index: 1; border-color: var(--color-border); border-bottom-color: var(--issues-talk-panel); background: var(--issues-talk-panel); box-shadow: inset 0 var(--select-bar-w) 0 var(--focus-ring), var(--bevel-shine); font-weight: 600; color: var(--color-fg); }
/* SPL-2784: the tablist holds only its tabs; the clip control beside it
   carries the same baseline and keeps its box on History (hidden, not removed).
   It is pinned to the end, so the bolder selected tab (row 01) changing the
   tablist's width by a pixel or two never moves it, even when the row is full */
.issues-talk__bar { display: flex; align-items: stretch; min-width: 0; }
.issues-talk__actions { flex: 1 0 auto; display: flex; align-items: flex-end; justify-content: flex-end; min-width: 0; padding-inline-start: 8px; border-bottom: 1px solid var(--color-border); }
.issues-talk__actions[data-tab='history'] > * { visibility: hidden; }
/* SPL-10413: the order icon, drawn as one cell of the size controls (CardClipControl.vue) */
.issues-comment-order { position: relative; box-sizing: border-box; flex: none; display: inline-flex; align-items: center; justify-content: center; width: 28px; height: 18px; margin-inline-start: auto; padding: 0; border: 1px solid var(--color-border); border-radius: var(--radius-pill); background: transparent; font-size: 0.75rem; color: var(--color-muted); cursor: pointer; }
.issues-comment-order:hover { color: var(--color-fg); }
.issues-talk__actions > .issues-comment-order + .card-clip-ctl { margin-inline-start: 0.5cm; }
.issues-talk__panel { display: flex; flex-direction: column; gap: 8px; min-width: 0; }
.mention-anchor { position: relative; display: flex; flex-direction: column; min-width: 0; }
.issues-error { color: var(--color-danger); margin: 0; }
.issues-menu {
  position: fixed;
  z-index: 30;
  min-width: 10rem;
  max-width: min(16rem, calc(100% - 16px));
  max-height: 16rem;
  overflow: auto;
  background: var(--color-surface);
  border: 1px solid var(--color-border-strong);
  border-radius: var(--radius-sm);
  padding: 4px;
  box-shadow: var(--focus-3d);
}
.issues-menu--parent { max-width: min(26rem, calc(100% - 16px)); }
.issues-menu__opt {
  display: block;
  width: 100%;
  text-align: start;
  background: transparent;
  border: 0;
  color: inherit;
  font: inherit;
  padding: 6px 8px;
  cursor: pointer;
}
.issues-menu__opt[aria-selected="true"] { background: var(--color-selected); }
.issues-menu__add { display: flex; gap: 4px; padding: 4px; min-width: 0; }
/* SPL-1633: a set label carries a check; the label row is a flex line */
.issues-menu--label .issues-menu__opt { display: flex; align-items: center; gap: 8px; }
.issues-menu__check { margin-inline-start: auto; flex: 0 0 auto; color: var(--color-accent); }
.issues-labels-field { flex-wrap: wrap; gap: 4px; padding-block: 3px; }
.issues-label-chip { display: inline-flex; align-items: center; gap: 4px; max-width: 100%; padding-inline-end: 2px; }
.issues-label-chip__t { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; }
.issues-label-chip__x {
  display: inline-flex; align-items: center; justify-content: center;
  width: 20px; height: 20px; padding: 0; border: 0; border-radius: var(--radius-pill);
  background: transparent; color: var(--color-muted); cursor: pointer; flex: 0 0 auto;
}
.issues-label-chip__x:hover { color: var(--color-fg); background: var(--color-selected); }
.issues-labels-add {
  display: inline-flex; align-items: center; gap: 4px; min-height: 24px; min-width: 24px;
  padding: 0 4px; border: 0; border-radius: var(--radius-sm); background: transparent;
  color: inherit; font: inherit; cursor: pointer; flex: 1 1 auto; justify-content: flex-start;
}
.sr-only {
  position: absolute; width: 1px; height: 1px; padding: 0; margin: -1px;
  overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; border: 0;
}
/* SPL-992 (epic SPL-988): phones and small tablets. The page is level 2 of
   M1's stack: a card list, Filters / Sort / epic chips on top, the + floating
   bottom right; an open issue is level 3, full screen; every picker is a
   bottom sheet. Targets are >= 44 px (--tap). Nothing here reaches > 820 px. */
@media (max-width: 820px) {
  .issues-head { min-height: var(--tap, 44px); }
  /* SPL-3026: the phone bulk bar is placed over the sort/filter bar from here */
  .issues-list { position: relative; }
  .issues-mback { flex: 0 0 auto; min-width: var(--tap, 44px); min-height: var(--tap, 44px); display: inline-flex; align-items: center; justify-content: center; }
  .issues-fab {
    position: fixed;
    inset-inline-end: 16px;
    /* SPL-1005: the composer dock is on every phone page now - stay above it */
    bottom: calc(16px + max(var(--composer-dock-h, 0px), env(safe-area-inset-bottom, 0px)));
    z-index: 15;
    width: 56px;
    height: 56px;
    box-shadow: 0 3px 5px rgba(0, 0, 0, 0.2), 0 6px 10px rgba(0, 0, 0, 0.14), 0 1px 18px rgba(0, 0, 0, 0.12);
  }
  .issues-fab .ui-icon { width: 22px; height: 22px; }
  .issues-mbar { flex: 0 0 auto; display: flex; gap: 8px; padding: 0 12px; min-width: 0; }
  .issues-mbar { align-items: center; }
  .issues-mbar__btn { position: relative; z-index: 0; flex: none; min-height: var(--tap, 44px); min-width: var(--tap, 44px); display: inline-flex; align-items: center; justify-content: center; padding: 0; }
  /* SPL-3190 (owner, t1 22e98a50: "a small overlap of the icons"): the bar's
     top is the tab rail's bottom border and the chip row tucks 8px under it
     (SPL-2527), so a square drawn on the whole 44px target touched the rail
     and covered the pills' top. Like the chips, the target stays 44px and the
     square is drawn 5px in on ::before: 5px clear of the rail, 2px of the pills */
  .issues-mbar__btn.btn.ghost, .issues-mbar__btn.btn.ghost:active { border: 0; background: transparent; }
  .issues-mbar__btn::before { content: ''; position: absolute; inset: 5px; z-index: -1; border: 1px solid var(--color-border); border-radius: var(--radius-sm); }
  .issues-mbar__btn:active::before { background: var(--color-selected); }
  .issues-mbar__sorted { flex: 1 1 auto; min-width: 0; font-size: 0.8125rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .issues-mbar__dot { position: absolute; top: 8px; inset-inline-end: 8px; width: 8px; height: 8px; border-radius: var(--radius-pill); background: var(--color-accent); }
  .issues-sort-now { display: flex; align-items: center; gap: 8px; padding: 4px 8px 8px; border-bottom: 1px solid var(--color-border); margin-bottom: 4px; }
  .issues-sort-now p { flex: 1 1 auto; min-width: 0; margin: 0; font-weight: 600; }
  .issues-sort-opt { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-height: var(--tap, 44px); }
  /* the strip scrolls inside itself; the page never scrolls sideways */
  /* flex: none - a scrolling row in the list's column would otherwise shrink
     under a long card list and the cards would cover the chips */
  .issues-chips {
    flex: 0 0 auto;
    display: flex;
    gap: 8px;
    padding: 0 12px;
    /* SPL-2527: the chip row tucks 8px under the bar - a 44px tap box each,
       the drawn pill inset 5px, so the header stack is 80px, not 104px */
    margin-top: -8px;
    min-width: 0;
    overflow-x: auto;
    overscroll-behavior-x: contain;
    scrollbar-width: none;
  }
  .issues-chip,
  :deep(.issues-chip) {
    flex: 0 0 auto;
    max-width: 14rem;
    min-height: var(--tap, 44px);
    padding: 0 14px;
    border: 1px solid var(--color-border);
    border-radius: var(--radius-pill);
    background: transparent;
    color: inherit;
    font: inherit;
    font-size: 0.875rem;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    cursor: pointer;
  }
  .issues-sheet__st,
  :deep(.issues-sheet__st) { display: flex; flex-wrap: wrap; gap: 8px; }
  .issues-chip[aria-pressed="true"], .issues-chip[aria-checked="true"], :deep(.issues-chip[aria-checked="true"]) { background: var(--color-selected); border-color: var(--color-accent); }
  /* the strip's chips draw their pill on ::before; the filter sheet's chips keep theirs */
  .issues-chips .issues-chip { position: relative; z-index: 0; border: 0; background: transparent; }
  .issues-chips .issues-chip::before { content: ''; position: absolute; inset: 5px 0; z-index: -1; border: 1px solid var(--color-border); border-radius: var(--radius-pill); }
  .issues-chips .issues-chip[aria-pressed="true"]::before { background: var(--color-selected); border-color: var(--color-accent); }
  .issues-merror { padding: 0 12px 8px; }
  .issues-cards { list-style: none; margin: 0; padding: 0 0 88px; min-width: 0; }
  .issues-cards .issues-note { padding: 8px 12px; }
  .issues-card {
    display: flex;
    flex-direction: column;
    gap: 4px;
    width: 100%;
    min-width: 0;
    min-height: var(--tap, 44px);
    padding: 10px 12px;
    border: 0;
    border-bottom: 1px solid var(--color-border);
    background: transparent;
    color: inherit;
    font: inherit;
    text-align: start;
    cursor: pointer;
  }
  /* SPL-2120: the cards alternate like the table's rows (SPL-2173: no agent bar) */
  .issues-card-li:where(:nth-child(even of .issues-card-li)) > .issues-card { background: var(--color-row-alt); }
  /* SPL-8739: the card past its deadline, still open; SPL-9005: it keeps a
     red bar and a deeper red fill when selected or checked */
  .issues-card[data-overdue='true'] { background: var(--color-overdue-row); box-shadow: inset var(--select-bar-w) 0 0 var(--color-danger); }
  .issues-card[data-selected="true"] { background: var(--color-selected); box-shadow: inset var(--select-bar-w) 0 0 var(--focus-ring); }
  .issues-card[data-overdue='true'][data-selected="true"] { background: var(--color-overdue-row-selected); box-shadow: inset var(--select-bar-w) 0 0 var(--focus-ring), inset calc(2 * var(--select-bar-w)) 0 0 var(--color-danger); }
  /* HUM-10 (t1 aedca86a): the swipe, MessageCard's look (.msg--swipe) */
  .issues-card-li { position: relative; overflow: hidden; }
  .issues-card { touch-action: pan-y; }
  /* HUM-10 (Gmail): the card's box is a full tap target at its start */
  .issues-check--card {
    position: absolute;
    inset-block-start: 0;
    inset-inline-start: 0;
    z-index: 1;
    width: var(--tap, 44px);
    height: var(--tap, 44px);
    display: flex;
    align-items: center;
    justify-content: center;
  }
  /* the box itself is the 44 px target (a phone control never shrinks under
     --tap); a 16 px box, the desktop row box's size, is drawn in its middle
     (HUM-10, t1 0a6b440f: Gmail's mobile list) */
  .issues-check--card input, .issues-check--page input {
    appearance: none;
    -webkit-appearance: none;
    position: relative;
    width: var(--tap, 44px);
    height: var(--tap, 44px);
    margin: 0;
    border: 0;
    background: transparent;
    cursor: pointer;
  }
  .issues-check--card input::before, .issues-check--page input::before {
    content: '';
    position: absolute;
    inset: 0;
    margin: auto;
    width: 16px;
    height: 16px;
    box-sizing: border-box;
    border: 2px solid var(--color-muted);
    /* SPL-2527: a square checkbox, not the status glyph's circle */
    border-radius: var(--radius-xs);
    background: var(--color-bg);
  }
  .issues-check--card input:checked::before, .issues-check--page input:checked::before { border-color: var(--color-accent); background: var(--color-accent); }
  .issues-check--card input:checked::after, .issues-check--page input:checked::after {
    content: '';
    position: absolute;
    left: 50%;
    top: 50%;
    width: 5px;
    height: 9px;
    border: solid var(--color-on-accent);
    border-width: 0 2px 2px 0;
    transform: translate(-50%, -60%) rotate(45deg);
  }
  .issues-check--card input:focus-visible, .issues-check--page input:focus-visible { outline: 2px solid var(--focus-ring); outline-offset: -8px; }
  .issues-cards--selecting .issues-card-li > .issues-card { padding-inline-start: var(--tap, 44px); }
  .issues-card-li[data-checked='true'] > .issues-card { background: var(--color-selected); }
  .issues-card-li[data-checked='true'] > .issues-card[data-overdue='true'] { background: var(--color-overdue-row-selected); }
  .issues-check--page { flex: 0 0 auto; display: inline-flex; align-items: center; justify-content: center; min-width: var(--tap, 44px); min-height: var(--tap, 44px); }
  .issues-bulk-done { padding: 0 12px 8px; }
  .issues-card--swiping, .issues-card--settle { transform: translateX(var(--swipe-dx, 0px)); }
  .issues-card--settle { transition: transform 0.18s ease-out; }
  html[dir="rtl"] .issues-card--swiping, html[dir="rtl"] .issues-card--settle { transform: translateX(calc(-1 * var(--swipe-dx, 0px))); }
  .issues-swipe-reveal {
    position: absolute;
    inset-block: 0;
    width: var(--swipe-w, 0px);
    display: flex;
    align-items: center;
    gap: 6px;
    padding-inline: 12px;
    overflow: hidden;
    white-space: nowrap;
    background: var(--color-selected);
    color: var(--color-muted);
    font-size: 0.8125rem;
    font-weight: 600;
    pointer-events: none;
  }
  .issues-swipe-reveal--start { inset-inline-start: 0; }
  .issues-swipe-reveal--end { inset-inline-end: 0; justify-content: flex-end; }
  .issues-swipe-reveal[data-armed] { background: var(--color-accent); color: var(--color-on-accent); }
  @media (prefers-reduced-motion: reduce) {
    .issues-card--settle { transition: none; }
  }
  .issues-card__top, .issues-card__meta { display: flex; align-items: center; gap: 8px; min-width: 0; flex-wrap: wrap; font-size: 0.8125rem; }
  /* SPL-9416: the corner the discussion link takes (IssueTopicLink.vue, card)
     stays free: the tags wrap before it, the title ends above it */
  .issues-card__meta { padding-inline-end: calc(var(--tap, 44px) - 4px); min-height: calc(var(--tap, 44px) - 12px); }
  .issues-card__status { display: inline-flex; align-items: center; gap: 4px; font-size: 0.75rem; }
  .issues-card__due { margin-inline-start: auto; }
  .issues-card__title { font-weight: 600; overflow-wrap: anywhere; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
  .issues-card__who { display: inline-flex; align-items: center; gap: 4px; min-width: 0; max-width: 60%; overflow: hidden; white-space: nowrap; }
  .issues-card .issues-prio { padding: 0 4px; }
  /* level 3: the issue, full screen under the top bar. It ends where the
     docked composer starts (its height, collapsed or grown, and the keyboard
     under it): a + at the bottom edge was under the dock and a tap opened no
     subtask dialog (t1 40c135cb) */
  .issues-detail {
    position: fixed;
    inset-inline: 0;
    top: var(--top-bar-h, 0px);
    bottom: calc(var(--composer-dock-h, 0px) + var(--kb-inset, 0px));
    width: 100%;
    max-width: 100%;
    z-index: 20;
    box-shadow: none;
    border-inline-start: 0;
    padding-bottom: calc(12px + env(safe-area-inset-bottom, 0px));
  }
  /* SPL-3785: the section strip stays on top at level 3 too - the issue
     fills the page under it (main.css: .spool-main is its box there) */
  .spool-shell[data-mobile-section="1"] .issues-detail { position: absolute; top: 0; }
  /* the bar of Back and the title is alone on its row, 1 mm from each screen edge as a discussion's
     (SPL-9793); under it the key and five 44 px buttons, on a second row when they do not fit, never off the screen */
  /* SPL-9841 (owner HUM-10, t1 88cf7e74 msg 0eb1eee2): the header sticks to the top of the issue, 4 px above
     and below the bar as a discussion's; ::after covers the text that passes under those edges. The header
     itself is see-through and lets a tap through: scrolled down its second row is only not painted (main.css),
     it keeps its height, so the text does not jump when it goes or comes back. z-index: over the fold
     triangles, under the issue's own popups (--z-popover) */
  .issues-detail { scroll-padding-top: calc(2 * var(--tap, 44px) + 16px); }
  .issues-detail__h { position: sticky; top: 0; z-index: 10; flex-wrap: wrap; gap: 4px 0; margin: -12px -12px 0; padding: 4px 1mm 0; pointer-events: none; }
  .issues-detail__h > * { pointer-events: auto; }
  .issues-detail__h > .topic-head__bar { position: relative; }
  .issues-detail__h > .topic-head__bar::after { content: ''; position: absolute; inset: -4px -1mm; z-index: -1; background: var(--color-bg); }
  .issues-detail__row2 { display: flex; flex-wrap: wrap; align-items: center; flex: 0 0 calc(100% + 2mm); box-sizing: border-box; min-width: 0; margin-inline: -1mm; padding-inline: 12px; background: var(--color-bg); }
  /* with the bars away nothing covers a notch (SPL-9798) */
  .app-frame[data-mobile-bars-hidden="1"] .issues-detail__h { padding-top: calc(4px + env(safe-area-inset-top, 0px)); }
  .app-frame[data-mobile-bars-hidden="1"] .issues-detail__h > .topic-head__bar::after { inset-block-start: calc(-4px - env(safe-area-inset-top, 0px)); }
  .issues-key--bar { font-size: 0.8125rem; }
  .issues-prop, .issues-pctl, .issues-pval, .issues-sub, .issues-sub-add, .issues-talk__tab { min-height: var(--tap, 44px); }
  /* room for the order icon beside the two tabs: the gaps shrink from 390 px to 360 px wide;
     a longer language ends in an ellipsis */
  .issues-talk__h { gap: 4px; }
  .issues-talk__tab { padding-inline: clamp(0.25rem, calc(6.7vw - 20px), 0.375rem); }
  .issues-talk__actions { padding-inline-start: 4px; }
  .issues-talk__actions > .issues-comment-order + .card-clip-ctl { margin-inline-start: clamp(8px, calc(36vw - 122px), 0.5cm); }
  /* drawn as high as the size controls, tapped on 44 x 44 px, as they are */
  .issues-comment-order { width: 37px; height: 32px; font-size: 0.875rem; }
  .issues-comment-order::before { content: ''; position: absolute; inset: 50% auto auto 50%; width: var(--tap); height: var(--tap); transform: translate(-50%, -50%); }
  .issues-sub-add { min-width: var(--tap, 44px); }
  .issues-label-chip__x, .issues-labels-add { min-width: var(--tap, 44px); min-height: var(--tap, 44px); }
  /* the sheets: filters, sort and every picker */
  .issues-scrim { position: fixed; inset: 0; z-index: 38; background: rgb(0 0 0 / .4); }
  .issues-sheet,
  .issues-menu.issues-sheet {
    position: fixed;
    inset-inline: 0;
    top: auto;
    bottom: 0;
    left: 0;
    z-index: 39;
    width: 100%;
    min-width: 0;
    max-width: 100%;
    max-height: 75vh;
    max-height: 75dvh;
    overflow: auto;
    box-sizing: border-box;
    display: flex;
    flex-direction: column;
    gap: 8px;
    padding: 8px 16px calc(16px + env(safe-area-inset-bottom, 0px));
    background: var(--color-surface);
    border: 1px solid var(--color-border-strong);
    border-bottom: 0;
    border-radius: var(--radius-md) var(--radius-md) 0 0;
    box-shadow: 0 -8px 24px rgb(0 0 0 / .3);
  }
  .issues-menu.issues-sheet { gap: 0; }
  .issues-sheet__h { display: flex; align-items: center; gap: 8px; }
  .issues-sheet__h h3 { flex: 1 1 auto; min-width: 0; margin: 0; font-size: 1rem; }
  .issues-sheet__x { min-width: var(--tap, 44px); min-height: var(--tap, 44px); display: inline-flex; align-items: center; justify-content: center; }
  .issues-sheet__f { display: flex; flex-direction: column; gap: 4px; min-width: 0; font-size: 0.8125rem; color: var(--color-muted); }
  .issues-sheet__f select,
  .issues-sheet__f :deep(.person-picker__input) {
    min-height: var(--tap, 44px);
    width: 100%;
    background: var(--color-bg-2);
    color: var(--color-fg);
    border: 1px solid var(--color-border);
    border-radius: var(--radius-sm);
    padding: 4px 8px;
    font: inherit;
    font-size: 1rem;
  }
  .issues-sheet__foot { display: flex; justify-content: flex-end; gap: 8px; }
  .issues-sheet__foot .btn { min-height: var(--tap, 44px); }
  .issues-sheet .issues-menu__opt { min-height: var(--tap, 44px); display: flex; align-items: center; gap: 8px; }
  .issues-sheet .issues-status-tip { display: inline; position: static; transform: none; border: 0; box-shadow: none; padding: 0; background: none; color: var(--color-muted); white-space: normal; }
  .issues-menu__add input, .issues-menu__add .btn { min-height: var(--tap, 44px); }
  .issues-talk textarea { font-size: 1rem; }
}
</style>
