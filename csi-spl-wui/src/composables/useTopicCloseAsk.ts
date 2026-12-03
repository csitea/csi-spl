/*
 * Spec 186 7.1.9 (SPL-7064): the one confirm of Close and Discard, for a
 * topic card's menu and the selection bar alike (the brief: "Destructive
 * ones (Discard, Close) confirm once with the count"). The asker that
 * the ask names (`where`: a card's useTopicFree, or 'bar') mounts
 * TopicCloseConfirm while it is set, so the shell's first download carries
 * none of it (ci_home_gzip_kb).
 */
import { ref } from 'vue'

export type TopicCloseAct = 'close' | 'discard'

const ask = ref<{ act: TopicCloseAct, count: number, where: string, answer: (go: boolean) => void } | null>(null)

/** The pending confirm (null = none). */
export function useTopicCloseAsk() {
  return ask
}

/** Asks once for count topics, shown by `where`; true = confirmed. A second ask while one is open answers the first no. */
export function confirmTopicClose(act: TopicCloseAct, count: number, where: string): Promise<boolean> {
  ask.value?.answer(false)
  return new Promise<boolean>((resolve) => {
    ask.value = {
      act,
      count,
      where,
      answer: (go) => {
        ask.value = null
        resolve(go)
      },
    }
  })
}
