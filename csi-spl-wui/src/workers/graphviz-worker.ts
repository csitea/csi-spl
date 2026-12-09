/* The Graphviz engine of a Qto diagram (SPL-7596, spec 190 section 10), run
   in its own dedicated Web Worker. @viz-js/viz 3.31.0 is Graphviz compiled
   to WebAssembly, and compiling WebAssembly needs the CSP source
   'wasm-unsafe-eval'. The pages' CSP does not carry it: only this worker's
   script does (its own Content-Security-Policy header, matched by the
   graphviz-worker glob in csi-spl-orc/src/bash/scripts/render-wui-firebase-json.sh),
   so no page may compile WebAssembly, only this file.

   In: { id, src } (the dot text). Out: { id, ok: true, svg } (SVG text, which
   the page sanitises before it shows it, dot-diagram.ts) or
   { id, ok: false, errors: [{ level, message }] }. */
import { instance } from '@viz-js/viz'

type In = { id: number, src: string }
type Out = { id: number, ok: true, svg: string } | { id: number, ok: false, errors: { level?: string, message: string }[] }

const scope = self as unknown as {
  onmessage: ((e: MessageEvent<In>) => void) | null
  postMessage(m: Out): void
}

let engine: ReturnType<typeof instance> | null = null

scope.onmessage = async (e) => {
  const { id, src } = e.data
  try {
    engine ??= instance()
    const r = (await engine).render(String(src), { format: 'svg' })
    scope.postMessage(r.status === 'success' ? { id, ok: true, svg: r.output } : { id, ok: false, errors: r.errors })
  } catch (err) {
    engine = null
    scope.postMessage({ id, ok: false, errors: [{ level: 'error', message: String((err as Error)?.message || err) }] })
  }
}
