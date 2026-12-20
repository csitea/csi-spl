import { ref } from 'vue'
import { epicDropPatch, type EpicDragIssue } from '~/utils/issue-epic-drop'

/**
 * SPL-8738: drag an issue row from the Issues list onto an epic / feature row
 * of the Epics panel (ChannelSidebar) = the issue joins that epic. The two
 * live in different components, so the drag is a module-level singleton (the
 * shape useIssueMenu uses): the page starts it, the panel highlights its drop
 * target and asks; the page owns the save (a bumped seq re-fires the same ask).
 */
const dragIssue = ref<EpicDragIssue | null>(null)
const dropEpic = ref('')
const dropRequest = ref<{ key: string, epic: string, seq: number } | null>(null)
let dropSeq = 0

export function useIssueEpicDrop() {
  function start(ev: DragEvent, issue: EpicDragIssue) {
    dragIssue.value = { key: issue.key, kind: issue.kind, level: issue.level, epic: issue.epic, archived_at: issue.archived_at }
    if (ev.dataTransfer) { ev.dataTransfer.effectAllowed = 'move'; ev.dataTransfer.setData('text/plain', issue.key) }
  }
  function end() {
    dragIssue.value = null
    dropEpic.value = ''
  }
  function onEpicDragOver(ev: DragEvent, epicKey: string) {
    if (!epicDropPatch(dragIssue.value, epicKey)) return
    ev.preventDefault()
    if (ev.dataTransfer) ev.dataTransfer.dropEffect = 'move'
    dropEpic.value = epicKey
  }
  function onEpicDragLeave(ev: DragEvent, epicKey: string) {
    const to = ev.relatedTarget
    if (dropEpic.value === epicKey && !(to instanceof Node && (ev.currentTarget as HTMLElement).contains(to))) dropEpic.value = ''
  }
  function onEpicDrop(ev: DragEvent, epicKey: string) {
    const issue = dragIssue.value
    end()
    if (!issue || !epicDropPatch(issue, epicKey)) return
    ev.preventDefault()
    dropSeq += 1
    dropRequest.value = { key: issue.key, epic: epicKey, seq: dropSeq }
  }
  return { dragIssue, dropEpic, dropRequest, start, end, onEpicDragOver, onEpicDragLeave, onEpicDrop }
}
