/* SPL-3233 / SPL-6083: the header's file menu (Document actions). Print,
   then the doc view's (Outline's) own entries: Export to PDF, Export to
   Markdown, Background…; then the views, the current one checked. Print and
   both exports are disabled on an empty document.
   SPL-7119 (owner HUM-10, t1 60bf4e56, msg 06a6925f: "add the export to pdf
   option in the right click menu , which will NOT export the folder structure
   on the left , but only the current document"): export_pdf. Pure, so the
   Node tests import it; the `-` prefix keeps Nuxt from registering it. */
import type { PointMenuItem } from '~/components/UiPointMenu.vue'

export type DocPageView = 'doc' | 'grid'

/** the file menu's entries for the page's view; `empty` = the doc view holds no section */
export function docFileItems(view: DocPageView, empty: boolean): PointMenuItem[] {
  const off = view === 'doc' && empty
  const outline: PointMenuItem[] = view === 'doc'
    ? [
        { id: 'export_pdf', icon: 'file-text', labelKey: 'ws_doctree.menu.export_pdf', disabled: off },
        { id: 'export_md', icon: 'file-code', labelKey: 'ws_doctree.menu.export_md', disabled: off },
        { id: 'background', icon: 'palette', labelKey: 'ws_doctree.doc_bg.menu' },
      ]
    : []
  return [
    { id: 'print', icon: 'file-text', labelKey: 'ws_doctree.print_doc', disabled: off },
    ...outline,
    { id: 'view_doc', icon: view === 'doc' ? 'check' : 'list', labelKey: 'ws_doctree.view_doc', groupKey: 'ws_doctree.view_label' },
    { id: 'view_grid', icon: view === 'grid' ? 'check' : 'file-spreadsheet', labelKey: 'ws_doctree.view_grid' },
  ]
}
