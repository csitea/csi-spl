<!-- Spec 113 T006, the doc view, ported from Qto's view-doc (the owner, t1
     519a4ee9: "needs to look exactly how the qto did - a doc with titles and
     paragraphs"). One continuous document: per item a heading with its
     logical number (1 / 1.1 / 1.1.1) and its title, edited in place, the text
     as a paragraph below it, read as rendered markdown and edited in place as
     the raw markdown (t1 09a69b01), then the optional source block
     and image (attrs.src, attrs.img_http_path), both edited in place too: the
     menu's Add code block / Add image put them on the section, the image
     uploaded to the hub (POST /{doc}/images). The document's title is edited
     in place (the hub's rename; cleared, it is the default). Qto's dots control at the far
     left of every title opens the section menu (a click or a right-click, as
     does a right-click on the number or a contents entry): open the branch
     alone, open it as a list (the grid), export it to Markdown or a
     spreadsheet, print it, add a sibling / child / parent, indent, outdent,
     up, down, delete. A '#' permalink per heading, the numbered contents on
     the right (indented by level, collapsible, a click scrolls), and
     print (contents first, then a page break). One read of the whole document (/subtree with no item); every
     edit is one of the hub's ops with the doc rev it read, and a 412 sets
     the session stale (the page shows its reload prompt). No search box of
     its own: the omnibox is the only search, on a phone too (the owner, t1
     3cf88d1c). The preamble, the text before section 1, is the hidden root's
     body (SPL-1612): shown and edited above section 1 as a paragraph with no
     heading (the whole document only, not a branch), and the file menu's Export
     to Markdown puts it first, as `spool doctree export` does. Spec 138: a
     link opens the document at its section (-doc-anchor.ts: the item id, or a
     readable anchor resolved through its id suffix), the heading just below
     the sticky bar and kept there while the layout above it still grows;
     an unknown anchor opens the top with one status line. "Copy link to
     section" is in the section menu and on a long-press of the '#'. -->
<template>
  <div ref="rootEl" class="wsdoc wsdoc--headbar" :class="[{ 'wsdoc--toc': tocOpen }, 'wsdoc--bg-' + (background || 'auto')]" :data-doc-bg="background || 'auto'" data-test="ws-doc-view">
    <!-- SPL-2094 (owner t1 8f704763): the bar is in the page's header row,
         at its right end (WorkspaceDocsPage #wsdocs-head-tools). SPL-3233
         (owner t1 a1b42c34, msg 7caac933: "Remove the bar with the export
         and export to PDF ... as a separate menu somewhere at the top"): a
         phone too, so the document starts right under the header; Print
         (the browser's PDF) and Export to Markdown are one menu behind the
         dots, the contents toggle stays an icon. SPL-6083 (owner t1
         60bf4e56, msg ce88082a): that menu is the page's now
         (WorkspaceDocFileMenu, drawn in both views, with Outline / Grid);
         the contents toggle gets an icon of its own, an open book -->
    <Teleport to="#wsdocs-head-tools" defer>
    <div ref="barEl" class="wsdoc__bar wsdoc__bar--head" data-test="ws-doc-bar">
      <button
        type="button"
        class="wsdoc__tool"
        data-test="ws-doc-toc-toggle"
        aria-controls="ws-doc-toc"
        :aria-expanded="tocOpen ? 'true' : 'false'"
        @click="toggleToc"
        :aria-label="t('ws_doctree.toc')"
        :title="t('ws_doctree.toc')"
      >
        <UiIcon name="book-open" :size="16" />
      </button>
      <span class="wsdoc__status" role="status" data-test="ws-doc-status">{{ status }}</span>
    </div>
    </Teleport>

    <div v-if="branchItem" class="wsdoc__branch" data-test="ws-doc-branch">
      <span>{{ t('ws_doctree.branch_showing', { n: branchItem.outline, title: branchItem.title || t('ws_doctree.untitled') }) }}</span>
      <button type="button" class="btn ghost" data-test="ws-doc-branch-clear" @click="branch = ''">{{ t('ws_doctree.branch_all') }}</button>
    </div>
    <!-- SPL-8920: a prompt doc (/prompts/sys) the reader may not write (the hub's head says read_only): read only, no edit fields -->
    <p v-if="readOnly" class="wsdoc__readonly" role="note" data-test="ws-doc-read-only">{{ t('ws_doctree.read_only_prompt') }}</p>
    <p v-if="state === 'loading'" class="wsdoc__note muted">{{ t('ws_doctree.loading') }}</p>
    <p v-else-if="state === 'failed'" class="wsdoc__note" role="alert">{{ t('ws_doctree.load_failed') }}</p>
    <div v-else-if="!items.length" class="wsdoc__empty" data-test="ws-doc-empty">
      <p class="muted">{{ t('ws_doctree.empty_doc') }}</p>
      <button v-if="!readOnly" type="button" class="btn" data-test="ws-doc-add-first" :disabled="busy" @click="addFirst">
        <UiIcon name="plus" :size="16" /><span>{{ t('ws_doctree.add_first') }}</span>
      </button>
    </div>
    <div v-else class="wsdoc__cols">
      <article class="wsdoc__doc" data-test="ws-doc-doc" :lang="textLang || undefined" :dir="textDir" @focusin="trackEdit" @focusout="editMode.setEditing(false)" @copy="scrollToNextStep" @click.capture="scrollToNextStep">
        <!-- SPL-9823: a document locked to the reader shows a lock sign on its title line -->
        <span v-if="locked" class="wsdoc__lock" role="img" :aria-label="t('ws_doctree.lock.sign')" :title="t('ws_doctree.lock.sign')" data-test="ws-doc-lock-sign"><UiIcon name="lock" :size="18" /></span>
        <h2
          ref="docTitleEl"
          class="wsdoc__doctitle"
          data-test="ws-doc-doctitle"
          :contenteditable="readOnly ? 'false' : 'plaintext-only'"
          spellcheck="false"
          role="textbox"
          :aria-readonly="readOnly ? 'true' : undefined"
          :aria-label="t('ws_doctree.edit_doc_title')"
          @keydown.enter.prevent="($event.target as HTMLElement).blur()"
          @keydown.esc.prevent="revertDocTitle"
          @blur="renameDoc"
          v-text="title || t('ws_doctree.default_doc_title')"
        />
        <!-- the preamble (the hidden root, first in docRows) is a section with no heading -->
        <section
          v-for="it in docRows"
          :key="it.id"
          class="wsdoc__item"
          :data-test="it.id === root ? 'ws-doc-preamble' : 'ws-doc-row'"
          :data-id="it.id"
          :data-outline="it.outline"
          :data-depth="it.depth"
        >
          <h3 v-if="it.id !== root" :id="anchor(it.id)" class="wsdoc__h">
            <button
              type="button"
              class="wsdoc__dots"
              data-test="ws-doc-menu-btn"
              aria-haspopup="menu"
              :aria-label="t('ws_doctree.actions') + ' ' + it.outline"
              @click="openMenuAt(it, $event)"
              @contextmenu.prevent="openMenu(it, $event.clientX, $event.clientY)"
            >
              <UiIcon name="grip" :size="16" />
            </button>
            <a
              class="wsdoc__perma"
              :href="'#' + anchor(it.id)"
              data-test="ws-doc-permalink"
              :aria-label="t('ws_doctree.permalink')"
              @click.prevent="permaClick(it)"
              @pointerdown="pressStart(it)"
              @pointerup="pressEnd"
              @pointerleave="pressEnd"
              @pointercancel="pressEnd"
              @contextmenu.prevent
            >#</a>
            <span
              v-if="it.outline"
              class="wsdoc__num"
              data-test="ws-doc-num"
              @contextmenu.prevent="openMenu(it, $event.clientX, $event.clientY)"
            >{{ it.outline }}</span>
            <textarea
              class="wsdoc__title"
              data-test="ws-doc-title"
              rows="1"
              :readonly="readOnly"
              maxlength="1000"
              :value="it.title"
              :placeholder="t('ws_doctree.heading_placeholder', { n: it.outline })"
              :aria-label="t('ws_doctree.edit_title') + ' ' + it.outline"
              @input="grow($event.target as HTMLTextAreaElement)"
              @keyup.tab="($event.target as HTMLTextAreaElement).select()"
              @contextmenu.prevent="openMenu(it, $event.clientX, $event.clientY)"
              @keydown.enter.prevent="($event.target as HTMLTextAreaElement).blur()"
              @keydown.esc.prevent="revert($event.target as HTMLTextAreaElement, it.title)"
              @blur="commit(it, 'title', ($event.target as HTMLTextAreaElement).value.replace(/\s+/g, ' ').trim())"
            />
          </h3>
          <!-- a paragraph with text, read: its text runs rendered as markdown and its figures; a click, Enter or focus edits the raw text
               (on a phone a double tap: one tap reads, SPL-7706); a click or tap on a picture, video, diagram or code block enlarges it (SPL-7594) -->
          <div
            v-if="paras.get(it.id) && !paraEditing.has(it.id)"
            class="wsdoc__para"
            data-test="ws-doc-para"
            tabindex="0"
            role="group"
            :aria-label="t('ws_doctree.edit_body') + ' ' + it.outline"
            @mousedown="zoomer.down"
            @pointerdown="tapEdit.down"
            @pointerup="tapEdit.up"
            @pointercancel="tapEdit.up"
            @click="zoomPara($event, it) || onCodeTool($event) || (tapEdit.clickEdits($event, 'p:' + it.id) && editPara(it.id))"
            @keydown.enter.self.prevent="editPara(it.id)"
            @focus.self="tapEdit.focusEdits() && editPara(it.id)"
          >
            <template v-for="(r, i) in paras.get(it.id)" :key="i">
              <MdRun v-if="r.kind === 'text'" :text="r.text" />
              <!-- a picture the md page brought in, its link as written (SPL-2201): shown, no figure number -->
              <figure v-else-if="r.kind === 'asset'" class="wsdoc__pic" data-test="ws-doc-asset">
                <img v-if="imgUrl[assetRoute(session.source, r.path)]" loading="lazy" data-test="ws-doc-asset-img" :src="imgUrl[assetRoute(session.source, r.path)]" :alt="r.caption">
                <figcaption v-if="r.caption" class="wsdoc__figcap">{{ r.caption }}</figcaption>
              </figure>
              <!-- a video, audio file or picture of the media route: a signed URL from the hub, renewed while shown (spec 190 W2) -->
              <DocMediaFigure v-else-if="r.kind === 'media'" :session="session" :name="r.name" :shown="r.shown" :caption="r.caption" :gone="t('ws_doctree.media_gone')" />
              <!-- any other file of the media route: a download card, never shown inline; a click asks for a fresh URL (spec 190 W4, C10) -->
              <DocFileCard v-else-if="r.kind === 'file'" :session="session" :name="r.name" :ext="r.ext" :caption="r.caption" :text="fileCardText(r.ext)" />
              <figure v-else class="wsdoc__pic" data-test="ws-doc-pic">
                <img v-if="imgUrl[r.path]" loading="lazy" data-test="ws-doc-pic-img" :src="imgUrl[r.path]" :alt="r.caption">
                <figcaption class="wsdoc__figcap" @click.stop>
                  <span class="wsdoc__fignum" data-test="ws-doc-fig-num">{{ t('ws_doctree.figure', { n: r.n }) }}</span>
                  <input
                    class="wsdoc__caption"
                    data-test="ws-doc-pic-caption"
                    maxlength="500"
                    :readonly="readOnly"
                    :value="r.caption"
                    :placeholder="t('ws_doctree.picture_caption')"
                    :aria-label="t('ws_doctree.figure', { n: r.n })"
                    @keydown.enter.prevent="($event.target as HTMLInputElement).blur()"
                    @blur="commitCaption(it, r.k, ($event.target as HTMLInputElement).value)"
                  >
                </figcaption>
              </figure>
            </template>
          </div>
          <textarea
            v-else
            class="wsdoc__body"
            :class="{ 'wsdoc__body--closed': !paraShown(it) }"
            data-test="ws-doc-text"
            rows="1"
            :readonly="readOnly"
            :value="it.body"
            :placeholder="paraEditing.has(it.id) ? t('ws_doctree.body_placeholder') : ''"
            @focus="paraOpen.add(it.id); paraEditing.add(it.id); paraFocus = it.id"
            :aria-label="t('ws_doctree.edit_body') + ' ' + it.outline"
            @input="grow($event.target as HTMLTextAreaElement)"
            @keyup.tab="($event.target as HTMLTextAreaElement).select()"
            @keydown.esc.prevent="revert($event.target as HTMLTextAreaElement, it.body)"
            @paste="pastePic(it, $event)"
            @dragover="dragPic"
            @drop="dropPic(it, $event)"
            @blur="leavePara(it, $event.target as HTMLTextAreaElement)"
          />
          <div v-if="paraFocus === it.id" class="wsdoc__paratools">
            <button
              type="button"
              class="wsdoc__tool wsdoc__tool--label"
              data-test="ws-doc-insert-pic"
              :disabled="busy"
              @pointerdown.prevent
              @mousedown.prevent
              @click="pickPic(it)"
            >
              <UiIcon name="file-image" :size="16" /><span>{{ t('ws_doctree.insert_picture') }}</span>
            </button>
            <button
              type="button"
              class="wsdoc__tool wsdoc__tool--label"
              data-test="ws-doc-insert-table"
              :disabled="busy"
              @pointerdown.prevent
              @mousedown.prevent
              @click="insertTable(it)"
            >
              <UiIcon name="table" :size="16" /><span>{{ t('ws_doctree.insert_table') }}</span>
            </button>
            <button
              type="button"
              class="wsdoc__tool wsdoc__tool--label"
              data-test="ws-doc-insert-quote"
              :disabled="busy"
              @pointerdown.prevent
              @mousedown.prevent
              @click="insertQuote(it)"
            >
              <UiIcon name="quote-right" :size="16" /><span>{{ t('ws_doctree.insert_quote') }}</span>
            </button>
          </div>
          <p v-if="links(it.body).length" class="wsdoc__links" data-test="ws-doc-links">
            <a v-for="(u, i) in links(it.body)" :key="i" :href="u" target="_blank" rel="noopener noreferrer">{{ u }}</a>
          </p>
          <!-- a section code block (attrs.src), read: CodeBlock with copy and syntax highlighting; a click or tap on its lines
               enlarges it (SPL-7594); a click on its head, Enter, focus or the viewer's Edit edits (a phone: double tap on the head) -->
          <div
            v-if="attr(it, 'src') && !codeEditing.has(it.id)"
            class="wsdoc__src-view"
            data-test="ws-doc-src-view"
            tabindex="0"
            role="group"
            :aria-label="t('ws_doctree.edit_code') + ' ' + it.outline"
            @mousedown="zoomer.down"
            @pointerdown="tapEdit.down"
            @pointerup="tapEdit.up"
            @pointercancel="tapEdit.up"
            @click="zoomCode($event, it) || onCodeTool($event) || (tapEdit.clickEdits($event, 'c:' + it.id) && editCode(it.id))"
            @keydown.enter.self.prevent="editCode(it.id)"
            @focus.self="tapEdit.focusEdits() && editCode(it.id)"
          >
            <CodeBlock :text="attr(it, 'src')" :lang="attr(it, 'lang')" />
          </div>
          <textarea
            v-else-if="attr(it, 'src') || codeOpen.has(it.id)"
            class="wsdoc__src"
            data-test="ws-doc-src"
            rows="2"
            :readonly="readOnly"
            spellcheck="false"
            :value="attr(it, 'src')"
            :placeholder="t('ws_doctree.code_placeholder')"
            :aria-label="t('ws_doctree.edit_code') + ' ' + it.outline"
            @input="grow($event.target as HTMLTextAreaElement)"
            @keydown.esc.prevent="revert($event.target as HTMLTextAreaElement, attr(it, 'src'))"
            @blur="leaveCode(it, ($event.target as HTMLTextAreaElement).value)"
          />
          <figure v-if="attr(it, 'img_http_path')" class="wsdoc__fig" data-test="ws-doc-fig" @click="zoomPara($event, it)">
            <img v-if="imgUrl[attr(it, 'img_http_path')]" loading="lazy" data-test="ws-doc-img" :src="imgUrl[attr(it, 'img_http_path')]" :alt="attr(it, 'img_name') || it.title">
            <figcaption class="wsdoc__figcap">
              <span class="wsdoc__fignum" data-test="ws-doc-fig-num">{{ t('ws_doctree.figure', { n: figs.get(it.id)?.image ?? 0 }) }}</span>
              <input
                class="wsdoc__caption"
                data-test="ws-doc-img-name"
                maxlength="1000"
                :readonly="readOnly"
                :value="attr(it, 'img_name')"
                :placeholder="t('ws_doctree.image_caption')"
                :aria-label="t('ws_doctree.image_caption') + ' ' + it.outline"
                @keydown.enter.prevent="($event.target as HTMLInputElement).blur()"
                @blur="commitAttrs(it, { img_name: ($event.target as HTMLInputElement).value.trim() })"
              >
              <button v-if="!readOnly" type="button" class="icon-btn" data-test="ws-doc-img-remove" :aria-label="t('ws_doctree.image_remove')" :disabled="busy" @click="commitAttrs(it, { img_http_path: '', img_name: '' })">
                <UiIcon name="x" :size="16" />
              </button>
            </figcaption>
          </figure>
        </section>
      </article>
      <!-- v-if, not v-show (perf round 6 row 10): a narrow pane starts closed and mounts none of the contents' nodes -->
      <nav
        v-if="tocOpen"
        id="ws-doc-toc"
        class="wsdoc__toc"
        data-test="ws-doc-toc"
        :aria-label="t('ws_doctree.toc')"
        :style="{ '--wsdoc-toc-top': tocTop + 'px' }"
      >
        <div class="wsdoc__toc-head">
          <span>{{ t('ws_doctree.toc') }}</span>
          <button type="button" class="icon-btn" data-test="ws-doc-toc-close" :aria-label="t('ws_doctree.toc_hide')" @click="tocOpen = false">
            <UiIcon name="chevron-right" :size="16" />
          </button>
        </div>
        <ol class="wsdoc__toc-list">
          <li
            v-for="it in shown"
            :key="it.id"
            :style="{ '--wsdoc-depth': it.depth - 1 }"
            data-test="ws-doc-toc-item"
            @contextmenu.prevent="openMenu(it, $event.clientX, $event.clientY)"
          >
            <a :href="'#' + anchor(it.id)" @click.prevent="goTo(it.id)"><span v-if="it.outline" class="wsdoc__toc-num">{{ it.outline }}</span> {{ it.title || t('ws_doctree.heading_placeholder', { n: it.outline }) }}</a>
          </li>
        </ol>
      </nav>
    </div>

    <!-- SPL-7594: the full-screen viewers, lazy chunks loaded on the first click or tap: a picture or video opens the
         blog's (owner msg c844d92c), the doc's pictures and videos its set; a diagram or code block opens DocZoom -->
    <BlogLightbox v-if="zoomPics" :pictures="zoomPics.pictures" :start="zoomPics.start" @close="zoomer.close" />
    <DocZoom v-if="zoomItem" :item="zoomItem" :title="title" @close="zoomer.close" @edit="zoomer.edit" />
    <input
      ref="fileEl"
      type="file"
      class="sr-only"
      tabindex="-1"
      aria-hidden="true"
      data-test="ws-doc-img-file"
      :accept="DOC_IMAGE_TYPES.join(',')"
      @change="onImageFile"
      @cancel="pickCancel"
    >
    <UiPointMenu
      :open="Boolean(menu)"
      :x="menu?.x ?? 0"
      :y="menu?.y ?? 0"
      :items="menuItems"
      :label="t('ws_doctree.actions')"
      block="wsdoc-menu"
      testid="ws-doc-menu"
      data-test="ws-doc-menu"
      wide
      @close="menu = null"
      @escape="menu = null"
      @choose="choose"
    />
    <UiConfirm
      :open="Boolean(doomed)"
      :title="t('ws_doctree.delete_title')"
      testid="ws-doc-delete"
      :confirm-label="t('ws_doctree.delete_confirm')"
      :busy-label="t('ws_doctree.deleting')"
      :busy="busy"
      @update:open="(v: boolean) => { if (!v) doomed = null }"
      @confirm="confirmDelete"
    >
      <p>{{ t('ws_doctree.delete_body', { title: doomed?.title || t('ws_doctree.untitled') }) }}</p>
    </UiConfirm>
  </div>
</template>

<script setup lang="ts">
import { computed, defineAsyncComponent, nextTick, onBeforeUnmount, onMounted, ref, shallowRef, triggerRef, watch } from 'vue'
import CodeBlock from '~/components/CodeBlock.vue'
import UiPointMenu from '~/components/UiPointMenu.vue'
import UiConfirm from '~/components/UiConfirm.vue'
import { useEditModeStore } from '~/stores/editMode'
import {
  DOC_IMAGE_TYPES, editDocAttrs, editDocItem, removeDocItem,
  type DocHead, type DocItem, type DocSession,
} from './-doctree-api'
import { assetRoute, figureNumbers, paraRuns, type ParaRun } from './-doc-pics'
import { DocMediaFigure } from './-doc-media-view'
import { MdRun } from './-doc-md-run'
import { DocFileCard, type DocFileCardText } from './-doc-file-card'
import { previewLinks } from './-doc-blocks'
import { branchOf as branchIn } from './-doc-outline'
import type { DocBg } from './-doc-background'
import { anchorOf, sourceItem } from './-doc-anchor'
import { onCodeTool, scrollToNextStep } from './-doc-next-step'
import { useTapToEdit } from './-doc-tap-edit'
import { useDocHeadBar } from './-doc-headbar'
import { useDocInsert } from '~/composables/useDocInsert'
import { useDocPictures } from '~/composables/useDocPictures'
import { useDocLanding } from '~/composables/useDocLanding'
import { useDocPermalink } from '~/composables/useDocPermalink'
import { useDocItemMenu } from '~/composables/useDocItemMenu'
import { fenceOf, useDocZoom } from '~/composables/useDocZoom'
import { useSearchContentMarks } from '~/composables/useSearchContentMarks'

/* changed: the page counts a structural change made elsewhere (the tree's section drag, SPL-1892); each one reads the document again */
/* readOnly (SPL-8920): the hub's head said read_only, a prompt doc this reader may not write */
const props = defineProps<{ session: DocSession, root: string, title: string, textLang?: string, docs: DocHead[], changed?: number, background?: DocBg, readOnly?: boolean, locked?: boolean }>()
const emit = defineEmits<{ print: [item: DocItem | null], list: [outline: string], open: [doc: string, item: string], renamed: [title: string] }>()
const { t, locales } = useI18n({ useScope: 'global' })
/* textLang (spec 202): the text's language when it is not the page's: its direction is its own too */
const textDir = computed(() => (props.textLang ? locales.value.find((l) => l.code === props.textLang)?.dir ?? 'ltr' : undefined))

/* below this width the contents are a drawer over the document, closed at first */
const NARROW = 760

const rootEl = ref<HTMLElement | null>(null)
/* SPL-8860: a doc opened from the search panel marks the searched words too */
useSearchContentMarks(rootEl)
const { barEl, tocTop, markTocTop } = useDocHeadBar()
const items = shallowRef<DocItem[]>([])
/* the hidden root: its body is the preamble, the text before section 1 (SPL-1612) */
const preamble = shallowRef<DocItem | null>(null)
const state = ref<'loading' | 'ready' | 'failed'>('loading')
const busy = ref(false)
/* Qto's "open as doc": one branch shown alone ('' = the whole document) */
const branch = ref('')
/** paragraph text is optional at every level; level 1 shows none until asked (owner msgs 9debc0df, ab5b890e) */
const paraShown = (it: DocItem) => it.depth > 1 || Boolean(it.body) || paraOpen.has(it.id)
const docTitleEl = ref<HTMLElement | null>(null)
/* the hidden image file picker */
const fileEl = ref<HTMLInputElement | null>(null)
const editMode = useEditModeStore()
const tocOpen = ref(true)
const menu = ref<{ x: number, y: number, item: DocItem } | null>(null)
/* the paragraph in focus (its Insert picture control shows) */
const paraFocus = ref('')
const { fieldSizing, paraOpen, codeOpen, paraEditing, codeEditing, grow, growAll, textOf, revert, editPara: editParaField, editCode: editCodeField, openField, insertTable, insertQuote } = useDocInsert(rootEl)
/* a read-only doc (SPL-8920) opens no paragraph or code field */
const editPara = (id: string) => (props.readOnly ? undefined : editParaField(id))
const editCode = (id: string) => (props.readOnly ? undefined : editCodeField(id))
/* a finger reads a paragraph or code block; a double tap edits it (SPL-7706) */
const tapEdit = useTapToEdit()
const doomed = ref<DocItem | null>(null)
/* SPL-7594 (owner msg 36181bd7): a click on a picture, video, diagram or code block opens it full screen */
const DocZoom = defineAsyncComponent(() => import('./DocZoom.vue'))
const BlogLightbox = defineAsyncComponent(() => import('~/components/BlogLightbox.vue'))
const zoomer = useDocZoom(rootEl)
const zoomItem = zoomer.item
const zoomPics = zoomer.pics
/* a paragraph's markdown text runs, in the order its MdRun elements stand */
const textRuns = (id: string) => (paras.value.get(id) ?? []).flatMap((r) => (r.kind === 'text' ? [r.text] : []))
const zoomPara = (e: MouseEvent, it: DocItem) =>
  zoomer.click(e, it.title || props.title, (el) => fenceOf(el, textRuns(it.id)), () => editPara(it.id))
const zoomCode = (e: MouseEvent, it: DocItem) =>
  zoomer.click(e, it.title || props.title, () => ({ text: attr(it, 'src'), lang: attr(it, 'lang') }), () => editCode(it.id))
/* the bar's one status line: an unknown anchor, a copied link */
const status = ref('')
let statusTimer: ReturnType<typeof setTimeout> | undefined
const router = useRouter()

const byId = computed(() => new Map(items.value.map((it) => [it.id, it])))
/** parent id -> its children in order */
const byParent = computed(() => {
  const m = new Map<string, DocItem[]>()
  for (const it of items.value) {
    const sib = m.get(it.parent)
    if (sib) sib.push(it)
    else m.set(it.parent, [it])
  }
  for (const sib of m.values()) sib.sort((a, b) => a.ord - b.ord)
  return m
})

/** the preamble, then the items: the document as the CLI export reads it */
const withPreamble = computed(() => (preamble.value ? [preamble.value, ...items.value] : items.value))

/** every picture's figure number, counted through the whole document, the preamble's first (owner msg 3c874763) */
const figs = computed(() => figureNumbers(withPreamble.value, props.session.source))

/** per item with text: its read view, text runs (markdown) and figures; a blank body has none and stays its textarea */
const paras = computed(() => {
  const m = new Map<string, ParaRun[]>()
  for (const it of withPreamble.value) {
    const runs = paraRuns(it.body, props.session.source, figs.value.get(it.id)?.first ?? 1)
    if (runs) m.set(it.id, runs)
  }
  return m
})

/** a download card's words (spec 190 W4): its type is the stored extension */
const fileCardText = (ext: string): DocFileCardText => ({
  type: t('ws_doctree.file_type', { ext: ext.toUpperCase() }),
  download: t('ws_doctree.file_download'),
  gone: t('ws_doctree.media_gone'),
  failed: t('ws_doctree.file_download_failed'),
})

const branchItem = computed(() => (branch.value ? byId.value.get(branch.value) : undefined))

/** the item and everything under it, in document order (by depth: an unnumbered item has no outline, spec 137 T012a) */
function branchOf(it: DocItem): DocItem[] {
  return branchIn(items.value, it.id)
}

/** the items shown: the open branch, else the whole document */
const shown = computed(() => (branchItem.value ? branchOf(branchItem.value) : items.value))
/** the sections drawn: the shown items, the preamble first when the whole document is shown */
const docRows = computed(() => (branchItem.value || !preamble.value ? shown.value : [preamble.value, ...shown.value]))

const anchor = (id: string) => anchorOf(sourceItem(byId.value.get(id) ?? { id }))
/* Qto's lnkMayBe: the web links in a text, clickable under it (a quote's source line's are not) */
const links = previewLinks
const attr = (it: DocItem, k: string) => {
  const v = it.attrs?.[k]
  return typeof v === 'string' ? v : ''
}

/** the whole document, in document order, read as the root's subtree: the root (the preamble) first (false = it did not load) */
async function load(): Promise<boolean> {
  const s = props.session
  const r = await s.run(() => s.client.subtree(s.doc, props.root))
  if (!r) return false
  const top = r.items[0]
  preamble.value = top?.id === props.root ? top : null
  items.value = preamble.value ? r.items.slice(1) : r.items
  s.rev.value = r.rev
  resolveImages()
  await nextTick()
  growAll()
  return true
}

const { imgUrl, resolveImages, onImageFile, pickCancel, pickImage, pickPic, pastePic, dragPic, dropPic, leavePara, commitCaption } = useDocPictures({
  props, busy, docs: withPreamble, attr, commit, commitAttrs, fileEl, paraFocus, editor: { paraEditing, grow, textOf },
})

async function commit(it: DocItem, field: 'title' | 'body', value: string) {
  if (props.readOnly || it[field] === value) return
  if (await editDocItem(props.session, it, field, value)) {
    if (it === preamble.value) triggerRef(preamble)
    else items.value = [...items.value]
  }
  editMode.setEditing(false)
}

/** a code block or image edit: one attrs edit under the item's rev */
async function commitAttrs(it: DocItem, set: Record<string, string>) {
  if (props.readOnly) return
  if (await editDocAttrs(props.session, it, set)) {
    if ('src' in set && !set.src) codeOpen.delete(it.id)
    items.value = [...items.value]
    resolveImages()
    editMode.setEditing(false)
  }
}

/** leave the section code block editor: save src and return to the highlighted read view */
async function leaveCode(it: DocItem, value: string) {
  await commitAttrs(it, { src: value })
  codeEditing.delete(it.id)
}

function revertDocTitle() {
  const el = docTitleEl.value
  if (!el) return
  el.textContent = props.title || t('ws_doctree.default_doc_title')
  el.blur()
  editMode.setEditing(false)
}

/** the document's title, renamed in place under the doc rev; cleared, the hub gives the default */
async function renameDoc() {
  const el = docTitleEl.value
  if (!el || props.readOnly) return
  const typed = (el.textContent || '').replace(/\s+/g, ' ').trim()
  /* SPL-7215: the field shows the default when the title is unknown; that text left as it was is no rename */
  if (typed === (props.title || t('ws_doctree.default_doc_title'))) return
  const s = props.session
  const r = await s.run(() => s.client.rename(s.doc, s.rev.value, typed))
  if (!r) {
    el.textContent = props.title || t('ws_doctree.default_doc_title')
    return
  }
  s.rev.value = r.rev
  el.textContent = r.title
  emit('renamed', r.title)
}

/** the page's file menu (WorkspaceDocFileMenu, SPL-6083): Export to Markdown: the whole document, the preamble first, the file `spool doctree export` writes */
async function exportDoc() {
  const x = await import('./-doctree-export')
  const figure = (n: number) => t('ws_doctree.figure', { n })
  const md = x.branchToMarkdown(items.value, t('ws_doctree.untitled'), { doc: props.session.source, figs: figs.value, figure }, preamble.value ?? undefined)
  x.saveText(x.exportName(props.title || t('ws_doctree.default_doc_title'), '', 'md'), md, 'text/markdown;charset=utf-8')
}

/** focus the title of a new item, its text selected (Qto opens a new node for naming) */
async function editTitle(id: string) {
  await nextTick()
  const el = rootEl.value?.querySelector<HTMLTextAreaElement>(`[data-id="${id}"] [data-test=ws-doc-title]`)
  if (!el) return
  el.scrollIntoView({ block: 'nearest' })
  el.focus()
  el.select()
}

async function addFirst() {
  const s = props.session
  busy.value = true
  try {
    const r = await s.run(() => s.client.add(s.doc, s.rev.value, '', 'child', t('ws_doctree.untitled')))
    if (!r) return
    s.rev.value = r.rev
    await load()
    await editTitle(r.item)
  } finally {
    busy.value = false
  }
}

async function confirmDelete() {
  const it = doomed.value
  if (!it) return
  /* Qto lands on the item before the deleted one */
  const before = items.value[items.value.findIndex((x) => x.id === it.id) - 1]
  busy.value = true
  try {
    if (await removeDocItem(props.session, it)) {
      if (branch.value && (!byId.value.has(branch.value) || branchOf(it).some((x) => x.id === branch.value))) branch.value = ''
      await load()
      if (before && byId.value.has(before.id)) document.getElementById(anchor(before.id))?.scrollIntoView({ block: 'nearest' })
    }
  } finally {
    busy.value = false
    doomed.value = null
  }
}

function narrow() {
  return (rootEl.value?.clientWidth ?? 0) < NARROW
}

function toggleToc() {
  markTocTop()
  tocOpen.value = !tocOpen.value
  editMode.setEditing(false)
}

/** one line in the bar; a transient one (a copied link) clears after 3 s */
function say(text: string, transient = true) {
  status.value = text
  clearTimeout(statusTimer)
  if (transient) statusTimer = setTimeout(() => { status.value = '' }, 3000)
}

const { settleStop, openAnchor, goTo } = useDocLanding({ rootEl, barEl, items, anchor, say, narrow, tocOpen })
const { copyLink, pressStart, pressEnd, permaClick } = useDocPermalink({ props, router, say, goTo })
/* the section's point menu (r19-03): after copyLink, which it calls */
const { menuItems, openMenu, openMenuAt, choose } = useDocItemMenu({
  props, onList: (outline) => emit('list', outline), onPrint: (it) => emit('print', it), menu, doomed, busy, branch, rootEl,
  byId, byParent, figs, attr, paraShown, codeOpen, openField, pickImage, copyLink, load, branchOf, editTitle,
})

/* t1 b4dd79e2: a field of the document in focus is editing (the phone hides
   the omnibox); the dots and the links are not */
function trackEdit(e: FocusEvent) {
  const el = e.target as HTMLElement
  editMode.setEditing(el.isContentEditable || /^(INPUT|TEXTAREA)$/.test(el.tagName))
}

let ro: ResizeObserver | null = null
let lastWidth = 0
watch(() => props.changed, () => { void load() })

onMounted(async () => {
  tocOpen.value = !narrow()
  state.value = (await load()) ? 'ready' : 'failed'
  /* Qto's scrollToHash: a permalink opened from elsewhere lands on its heading */
  await nextTick()
  if (state.value === 'ready') openAnchor()
  if (!fieldSizing && typeof ResizeObserver !== 'undefined' && rootEl.value) {
    ro = new ResizeObserver(() => {
      const w = rootEl.value?.clientWidth ?? 0
      if (w !== lastWidth) {
        lastWidth = w
        growAll()
      }
    })
    ro.observe(rootEl.value)
  }
})
onBeforeUnmount(() => {
  editMode.setEditing(false)
  ro?.disconnect()
  settleStop()
  clearTimeout(statusTimer)
  pressEnd()
})

/* the page's file menu (SPL-6083): Export to Markdown, and nothing to print or export while the document is empty */
const empty = computed(() => !items.value.length)
defineExpose({ exportDoc, empty, say })
</script>

<style scoped>
.wsdoc { container-type: inline-size; position: relative; }
/* SPL-2094 / SPL-3233: the bar is in the header row, right-aligned, on every width */
.wsdoc__bar {
  display: flex;
  flex-wrap: nowrap;
  align-items: center;
  gap: 4px;
  margin-inline-start: auto;
}
/* the page's own icon buttons: no browser chrome (t1 28155201) */
.wsdoc__tool {
  appearance: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  box-sizing: border-box;
  width: 28px;
  height: 28px;
  padding: 0;
  margin: 0;
  border: 1px solid transparent;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--color-fg);
  cursor: pointer;
  line-height: 0;
}
.wsdoc__tool:hover:not(:disabled) { background: var(--color-surface-hover); border-color: var(--color-border); }
.wsdoc__tool:disabled { opacity: 0.5; cursor: default; }
/* SPL-8920: the read-only notice of a prompt doc the reader may not write */
.wsdoc__readonly { margin: 8px 12px 0; padding: 8px 12px; border: 1px solid var(--color-border); border-radius: var(--radius-md); background: var(--color-bg-2); font-size: 0.875rem; overflow-wrap: anywhere; }
.wsdoc__status { flex: 1 1 auto; min-width: 0; margin-inline-start: 8px; color: var(--color-muted); font-size: 0.875rem; overflow-wrap: anywhere; }
.wsdoc__status:empty { display: none; }
/* its status line left of the buttons */
.wsdoc__bar--head .wsdoc__status { order: -1; margin-inline: 0 8px; }
/* SPL-3233: the buttons are a full 44 px tap; in the phone's one strip the
   status line drops below the strip instead of squeezing the picker */
.wsdoc__bar--head .wsdoc__tool { width: var(--tap); height: var(--tap); }
@media (max-width: 820px) {
  .wsdoc__bar--head { position: relative; gap: 0; }
  .wsdoc__bar--head .wsdoc__status {
    position: absolute;
    top: 100%;
    inset-inline-end: 0;
    z-index: 3;
    width: max-content;
    max-width: calc(100vw - 24px);
    margin: 0;
    padding: 4px 8px;
    border: 1px solid var(--color-border);
    border-radius: var(--radius-sm);
    background: var(--color-bg);
  }
}
.wsdoc__branch {
  margin: 8px 12px 0;
  padding: 8px 12px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  background: var(--color-bg-2);
}
.wsdoc__branch { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 8px; }
.wsdoc__links { display: flex; flex-wrap: wrap; gap: 4px 12px; margin: 2px 0 0; padding: 0 8px; font-size: 0.875rem; }
.wsdoc__links a { color: var(--color-accent); overflow-wrap: anywhere; }
.wsdoc__note { padding: 12px 16px; }
.wsdoc__empty { display: grid; gap: 12px; justify-items: start; padding: 16px; }

.wsdoc__cols { display: grid; grid-template-columns: minmax(0, 1fr); align-items: start; }
.wsdoc--toc .wsdoc__cols { grid-template-columns: minmax(0, 1fr) minmax(12rem, 27%); }

/* the document: Qto's lft_body, one column of headings and paragraphs */
.wsdoc__doc { padding: 16px clamp(12px, 6%, 64px) 40vh; min-width: 0; }
.wsdoc__item { max-width: 52rem; }
.wsdoc__lock { float: inline-end; margin: 0.75rem 0 0 8px; color: var(--color-muted); line-height: 0; }
.wsdoc__doctitle {
  max-width: 52rem;
  margin: 0.5rem 0 0.25rem;
  color: var(--color-heading);
  font-size: 1.5rem;
  line-height: 1.3;
  overflow-wrap: anywhere;
}
.wsdoc__h {
  display: flex;
  align-items: flex-start;
  gap: 4px;
  margin: 1.25rem 0 0;
  font-size: 1rem;
  line-height: 1.5;
  /* spec 138: just below the sticky bar, its measured height (measureBar) */
  scroll-margin-top: var(--wsdoc-bar-h, 4rem);
}
/* the bar in the header (SPL-2094): the scroller's top edge is already below it */
.wsdoc--headbar .wsdoc__h { scroll-margin-top: 0; }
/* Qto's section control: the dots at the far left of every title, a click or a right-click opens the section menu */
.wsdoc__dots {
  flex: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1.5rem;
  height: 2rem;
  margin-inline-start: -2.75rem;
  padding: 0;
  border: 0;
  border-radius: var(--radius-sm);
  background: none;
  color: var(--color-muted);
  cursor: context-menu;
}
.wsdoc__dots:hover { color: var(--color-fg); background: var(--color-surface-hover); }
.wsdoc__perma {
  flex: none;
  width: 1.25rem;
  padding-top: 4px;
  color: var(--color-muted);
  text-decoration: none;
  text-align: center;
  opacity: 0;
  /* a long press copies the link (spec 138 G2): no phone link callout over it */
  -webkit-touch-callout: none;
  user-select: none;
}
.wsdoc__h:hover .wsdoc__perma, .wsdoc__perma:focus-visible { opacity: 1; }
.wsdoc__num {
  flex: none;
  padding: 4px 4px;
  color: var(--color-accent);
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}
.wsdoc__title, .wsdoc__body {
  display: block;
  width: 100%;
  min-width: 0;
  box-sizing: border-box;
  resize: none;
  overflow: hidden;
  field-sizing: content;
  border: 1px solid transparent;
  border-radius: var(--radius-sm);
  background: none;
  color: var(--color-fg);
  font: inherit;
}
.wsdoc__title {
  flex: 1;
  padding: 4px 6px;
  color: var(--color-heading);
  font-weight: 700;
  line-height: 1.5;
}
/* a level-1 section starts without a paragraph (owner msg 9debc0df); a click under the heading or "Add paragraph" opens one */
.wsdoc__body--closed:not(:focus) { block-size: 0.75rem; min-height: 0; padding-block: 0; cursor: text; }
.wsdoc__body {
  margin-top: 2px;
  padding: 6px 8px;
  line-height: 1.6;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  min-height: 2rem;
}
.wsdoc__title:hover, .wsdoc__body:hover, .wsdoc__title:focus, .wsdoc__body:focus { border-color: var(--color-border-strong); }
/* an empty title shows its placeholder (Heading 1.1), typed over in place; an empty text shows
   "Paragraph text" only while it is edited, never in read view (SPL-7497) */
.wsdoc__title::placeholder, .wsdoc__body::placeholder { color: var(--color-muted); opacity: 1; font-style: italic; }
.wsdoc__src-view {
  margin: 6px 0;
  border: 1px solid transparent;
  border-radius: var(--radius-sm);
  cursor: text;
}
.wsdoc__src-view:hover { border-color: var(--color-border-strong); }
.wsdoc__src {
  display: block;
  inline-size: 100%;
  box-sizing: border-box;
  resize: none;
  overflow: hidden;
  field-sizing: content;
  margin: 6px 0;
  padding: 10px 12px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg-2);
  color: var(--color-fg);
  font: 0.875rem/1.5 var(--font-mono);
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
.wsdoc__fig { margin: 8px 0 16px; color: var(--color-muted); font-size: 0.8rem; font-weight: 700; }
.wsdoc__src:focus { border-color: var(--color-border-strong); }
.wsdoc__fig { display: flex; flex-direction: column-reverse; }
.wsdoc__fig img { display: block; max-width: 100%; height: auto; margin-top: 6px; }
.wsdoc__figcap { display: flex; align-items: center; gap: 4px; }
.wsdoc__caption {
  flex: 1;
  min-width: 0;
  padding: 2px 6px;
  border: 1px solid transparent;
  border-radius: var(--radius-sm);
  background: none;
  color: inherit;
  font: inherit;
}
.wsdoc__caption:hover, .wsdoc__caption:focus { border-color: var(--color-border-strong); }
.wsdoc__fignum { flex: none; padding-inline-start: 6px; }
/* a paragraph with text, read: its markdown and figures, one column wide; a click edits the text */
.wsdoc__para {
  margin-top: 2px;
  padding: 6px 8px;
  border: 1px solid transparent;
  border-radius: var(--radius-sm);
  color: var(--color-fg);
  line-height: 1.6;
  cursor: text;
}
.wsdoc__para:hover { border-color: var(--color-border-strong); }
.wsdoc__run { overflow-wrap: anywhere; }
/* before the markdown chunk renders it, the run is its text as written */
.wsdoc__run--plain { white-space: pre-wrap; }
.wsdoc__pic { margin: 8px 0 12px; color: var(--color-muted); font-size: 0.8rem; font-weight: 700; line-height: 1.4; }
.wsdoc__pic img { display: block; max-width: 100%; height: auto; margin-bottom: 4px; }
/* a media file's player (DocMediaFigure, spec 190 W2): its own elements, so :deep */
.wsdoc__media :deep(img), .wsdoc__media :deep(video) { display: block; max-width: 100%; height: auto; margin-bottom: 4px; }
.wsdoc__media :deep(audio) { display: block; width: min(100%, 480px); margin-bottom: 4px; }
.wsdoc__media :deep(.wsdoc__figcap) { display: flex; align-items: center; gap: 4px; }
.wsdoc__media :deep(.wsdoc__media-gone) { margin: 0; font-style: italic; }
/* a file's download card (DocFileCard, spec 190 W4): its own elements, so :deep */
.wsdoc__para :deep(.wsdoc__file) { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 12px; max-width: 480px; margin: 8px 0 12px; padding: 8px 12px; border: 1px solid var(--color-border); border-radius: var(--radius-md); cursor: default; }
.wsdoc__para :deep(.wsdoc__file-ext) { flex: none; min-width: 3rem; padding: 4px 6px; border-radius: var(--radius-sm); background: var(--color-surface-hover); color: var(--color-muted); font-size: 0.75rem; font-weight: 700; text-align: center; }
.wsdoc__para :deep(.wsdoc__file-meta) { display: flex; flex: 1 1 160px; flex-direction: column; min-width: 0; }
.wsdoc__para :deep(.wsdoc__file-name) { overflow: hidden; color: var(--color-fg); font-weight: 600; text-overflow: ellipsis; white-space: nowrap; }
.wsdoc__para :deep(.wsdoc__file-type) { color: var(--color-muted); font-size: 0.8rem; }
.wsdoc__para :deep(.wsdoc__file-get) { min-height: var(--tap); padding: 4px 12px; border: 1px solid var(--color-border-strong); border-radius: var(--radius-sm); background: none; color: var(--color-fg); font: inherit; cursor: pointer; }
.wsdoc__para :deep(.wsdoc__file-get:disabled) { cursor: progress; opacity: 0.6; }
.wsdoc__para :deep(.wsdoc__file-note) { flex-basis: 100%; margin: 0; color: var(--color-muted); font-size: 0.8rem; font-style: italic; }
.wsdoc__paratools { display: flex; flex-wrap: wrap; gap: 4px; padding: 2px 8px 0; }
.wsdoc__tool--label { width: auto; gap: 4px; padding-inline: 8px; color: var(--color-muted); font-size: 0.8rem; }
/* on a phone (coarse pointer) the Insert picture control and a picture's caption are a full 44 px tap (SPL-1186) */
@media (pointer: coarse) {
  .wsdoc__tool--label { height: var(--tap); }
  .wsdoc__pic .wsdoc__caption { min-height: var(--tap); }
}
/* the double tap that edits never zooms, also on a touch laptop or tablet with a mouse (SPL-7706) */
@media (any-pointer: coarse) {
  .wsdoc__para, .wsdoc__src-view { touch-action: manipulation; }
}
.wsdoc__doctitle[contenteditable]:focus { outline: 1px solid var(--color-border-strong); outline-offset: 2px; border-radius: var(--radius-sm); }

/* the contents: Qto's rgt_side_nav, sticky beside the document */
.wsdoc__toc {
  position: sticky;
  top: 3.5rem;
  max-height: calc(100vh - 8rem);
  overflow-y: auto;
  margin: 12px 12px 12px 0;
  padding: 8px 4px 12px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  background: var(--color-bg-2);
  font-size: 0.875rem;
}
/* no sticky bar above it (SPL-2094): the contents stick at the scroller's top */
.wsdoc--headbar .wsdoc__toc { top: 12px; }
.wsdoc__toc-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 0 4px 6px 8px;
  color: var(--color-muted);
  font-weight: 700;
}
.wsdoc__toc-list { list-style: none; margin: 0; padding: 0; }
.wsdoc__toc-list li { padding-inline-start: calc(var(--wsdoc-depth, 0) * 0.9rem); }
.wsdoc__toc-list a {
  display: block;
  padding: 3px 8px;
  border-radius: var(--radius-sm);
  color: var(--color-fg);
  text-decoration: none;
  overflow-wrap: anywhere;
}
.wsdoc__toc-list a:hover { background: var(--color-surface-hover); }
.wsdoc__toc-num { color: var(--color-accent); font-variant-numeric: tabular-nums; }

@container (max-width: 760px) {
  .wsdoc--toc .wsdoc__cols { grid-template-columns: minmax(0, 1fr); }
  .wsdoc__doc { padding-inline: 2.75rem 8px; }
  .wsdoc__perma { opacity: 0.5; }
  .wsdoc__toc {
    position: fixed;
    top: var(--wsdoc-toc-top, 0px);
    right: 0;
    z-index: 30;
    width: min(20rem, 88vw);
    max-height: calc(100dvh - var(--wsdoc-toc-top, 0px) - 7rem);
    margin: 0;
    border-radius: var(--radius-md);
    border-width: 0 0 1px 1px;
    box-shadow: var(--focus-3d);
  }
}
/* SPL-7384 (owner HUM-10, t1 f516f9d9): on a phone the left white space is
   twice the right (28 px vs 14 px on the doc and paragraph box, 36 px vs 18 px
   with the 1 px border and inner padding), while the section dots stay on screen */
@media (max-width: 820px) {
  .wsdoc__doc { padding-inline: 28px 14px; }
  .wsdoc__dots { width: 22px; margin-inline-start: -24px; }
  .wsdoc__para, .wsdoc__body { padding-inline: 7px 3px; }
}
</style>

<!-- SPL-6139: the page background themes; not scoped, the default keys on the app theme on <html> -->
<style src="./-doc-background.css"></style>
