<template>
  <!-- spec 116 section 9 (SPL-10369): what spool-hub is, for AI bots. The
       text is /llms.txt itself, read at build time (nuxt.config
       llmsSectionModule), English on every language's page. Mounted as
       LazyLoginForBots: its own chunk, still in the prerendered HTML. -->
  <section id="for-ai-bots" class="lb" lang="en" dir="ltr" aria-labelledby="lb-title" data-test="login-for-bots">
    <h2 id="lb-title" class="lb__title">{{ TITLE }}</h2>
    <p class="lb__file"><a href="/llms.txt" data-test="login-for-bots-file">/llms.txt</a></p>
    <LlmsText />
  </section>
</template>

<script setup lang="ts">
import { h } from 'vue'
import { blocks } from '#build/llms-blocks.mjs'

/* as src/node/landing/llms-blocks.mjs makes them */
interface Part { s: string, code?: true, bold?: true, href?: string }
interface Block { tag: string, lines: Part[][] }

/* English by the spec, like the text under it: no translation key */
const TITLE = 'For AI bots'

function inline(parts: Part[]) {
  return parts.map((p) => {
    if (p.href) return h('a', { href: p.href }, p.s)
    return p.code ? h('code', p.s) : p.bold ? h('strong', p.s) : p.s
  })
}
const LlmsText = () => (blocks as Block[]).map((b) => h(b.tag, b.tag === 'ul' || b.tag === 'ol' ? b.lines.map((l) => h('li', inline(l))) : inline(b.lines[0]!)))
</script>

<style scoped>
.lb {
  box-sizing: border-box;
  width: 100%;
  min-width: 0;
  margin: 24px 0;
  padding: 18px 20px;
  border: 1px solid var(--color-border-strong);
  border-radius: var(--radius-md);
  background: var(--color-surface);
  color: var(--color-fg);
  text-align: start;
  font-size: 0.875rem;
  line-height: 1.55;
  overflow-wrap: anywhere;
}
.lb__title { margin: 0; font-size: 1.125rem; color: var(--color-heading); }
.lb__file { margin: 4px 0 0; }
.lb :deep(h3) { margin: 16px 0 6px; font-size: 1rem; color: var(--color-heading); }
.lb :deep(h4) { margin: 16px 0 4px; font-size: 0.9375rem; color: var(--color-heading); }
.lb :deep(p) { margin: 4px 0; }
.lb :deep(blockquote) { margin: 0; padding-inline-start: 12px; border-inline-start: 3px solid var(--color-accent); }
.lb :deep(ul),
.lb :deep(ol) { margin: 4px 0; padding-inline-start: 22px; }
.lb :deep(a) { color: var(--color-accent); }
.lb :deep(code) { font-family: var(--font-mono); font-size: 0.9em; }
@media (max-width: 480px) {
  .lb { padding: 14px; }
}
</style>
