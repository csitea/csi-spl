/* One text run of a Qto doc paragraph, rendered as markdown: MarkdownBlock's
   h() tree (never v-html), bare (a single newline is a line break) and with
   diagrams (a ```dot / ```graphviz block is drawn by DotDiagram). Until the
   lazy markdown chunk has rendered it, the run is its text as written.
   The read view (WorkspaceDocView) and the print and Export to PDF
   (WorkspaceDocPrint, SPL-7692) both render a run with this one component,
   so a printed body reads as the doc view shows it: there is no second
   markdown path. The `-` prefix keeps Nuxt from registering this file as a
   component. */
import { defineComponent, h, ref } from 'vue'
import MarkdownBlock from '~/components/MarkdownBlock.vue'

export const MdRun = defineComponent({
  name: 'MdRun',
  props: { text: { type: String, required: true } },
  setup(p) {
    const on = ref(false)
    return () => h('div', { class: ['wsdoc__run', { 'wsdoc__run--plain': !on.value }], 'data-test': 'ws-doc-md' }, [
      on.value ? null : p.text,
      h(MarkdownBlock, { text: p.text, bare: true, diagrams: true, onRendered: (v: boolean) => { on.value = v } }),
    ])
  },
})
