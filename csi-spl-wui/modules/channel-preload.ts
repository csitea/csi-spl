// SPL-9966: the message page asks for all its script files at once.
// Nuxt loads every file of <rootDir>/modules by itself (no nuxt.config line).
// The why and the script: src/utils/channel-preload.mjs.
import { readFileSync } from "node:fs"
import { join } from "node:path"
import { addVitePlugin, defineNuxtModule } from "@nuxt/kit"
import { firstScreenChunkGraph, firstScreenPageLayout } from "../src/utils/first-screen-hints.mjs"
import { addChannelPreload, channelPreloadFiles, channelPreloadProblem } from "../src/utils/channel-preload.mjs"

export default defineNuxtModule({
  meta: { name: "spool:channel-preload" },
  setup(_options, nuxt) {
    if (nuxt.options.dev) return
    let graph: ReturnType<typeof firstScreenChunkGraph> | null = null
    addVitePlugin({
      name: "spool:channel-preload-graph",
      apply: "build",
      generateBundle(_opts, bundle) {
        graph = firstScreenChunkGraph(bundle)
      },
    }, { server: false })
    nuxt.hook("nitro:init", (nitro) => {
      const base = nuxt.options.app.baseURL.replace(/\/*$/, "/")
      const defaultLocale = String(nuxt.options.runtimeConfig.public.defaultLocale)
      const page = join(nuxt.options.srcDir, "pages", "channel", "[name].vue")
      const wanted = () => {
        if (!graph) throw new Error("channel preload (SPL-9966): no client chunk graph")
        const layout = firstScreenPageLayout(readFileSync(page, "utf8"))
        return channelPreloadFiles(graph, [page, join(nuxt.options.srcDir, "layouts", `${layout}.vue`)])
      }
      nitro.hooks.hook("prerender:generate", (route) => {
        if (route.fileName !== "/200.html" || typeof route.contents !== "string") return
        route.contents = addChannelPreload(route.contents, wanted(), { base, defaultLocale })
      })
      // A throw inside prerender:generate only drops that document, so the
      // written file is what is checked, and a bad one fails the generate here.
      nitro.hooks.hook("prerender:done", () => {
        const html = readFileSync(join(nitro.options.output.publicDir, "200.html"), "utf8")
        const problem = channelPreloadProblem(html, wanted(), base)
        if (problem) throw new Error(`channel preload (SPL-9966): ${problem}`)
      })
    })
  },
})
