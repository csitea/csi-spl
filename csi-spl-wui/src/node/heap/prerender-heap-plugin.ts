// The app counter of the generate heap probe (SPL-8854), a server plugin that
// prerender-heap-probe.mjs adds only while WUI_HEAP_PROBE is set: it counts
// each render's app as made, and as freed once the GC has collected it. Made
// minus freed is how many rendered pages are still held in memory.
import { defineNuxtPlugin } from '#app'

type Probe = { made: number, freed: number, track: (o: object) => void }

export default defineNuxtPlugin({
  name: 'spool:prerender-heap-probe',
  enforce: 'post',
  setup(nuxtApp) {
    const g = globalThis as { __wuiHeapProbe?: Probe }
    if (!g.__wuiHeapProbe) {
      const probe: Probe = { made: 0, freed: 0, track: () => {} }
      const registry = new FinalizationRegistry(() => { probe.freed += 1 })
      probe.track = (o) => { probe.made += 1; registry.register(o, 0) }
      g.__wuiHeapProbe = probe
    }
    g.__wuiHeapProbe.track(nuxtApp)
  },
})
