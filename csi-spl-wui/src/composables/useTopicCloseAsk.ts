/*
 * Spec 186 7.1.9 (SPL-7064): the one confirm of Close and Discard, for a
 * topic card's menu and the selection bar alike (the brief: "Destructive
 * ones (Discard, Close) confirm once with the count"). The shell
 * (layouts/default.vue) mounts TopicCloseConfirm while it is set; only this
 * small state rides in the shell's chunk.
 */
import { ref } from 'vue'

export type TopicCloseAct = 'close' | 'discard'

const ask = ref<{ act: TopicCloseAct, count: number, answer: (go: boolean) => void } | null>(null)

/** The pending confirm (null = none). */
export function useTopicCloseAsk() {
  return ask
}

/** Asks once for count topics; true = confirmed. A second ask while one is open answers the first no. */
export function confirmTopicClose(act: TopicCloseAct, count: number): Promise<boolean> {
  ask.value?.answer(false)
  return new Promise<boolean>((resolve) => {
    ask.value = {
      act,
      count,
      answer: (go) => {
        ask.value = null
        resolve(go)
      },
    }
  })
}
