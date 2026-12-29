import sys,re,json
S='/tmp/claude-1004/s/468006579506/scratchpad';D=S+'/exp/csi-spl-wui/'
def sub(f,*prs):
  s=open(D+f).read()
  for a,b in prs:
    assert a in s,(f,a);s=s.replace(a,b)
  open(D+f,'w').write(s)
n=sys.argv[1]
if n=='lazyhyd':
  sub('src/layouts/default.vue',('<TopBar v-if="shellIn" />','<LazyTopBar v-if="shellIn" hydrate-on-idle />'),('<ChannelSidebar v-if="sidebarIn"','<LazyChannelSidebar hydrate-on-visible v-if="sidebarIn"'),("import TopBar from '@/components/TopBar.vue'\n",''))
if n=='rare':
  sub('src/components/MessageComposer.vue',('<MentionList :picker="mp" placement="inline" />','<LazyMentionList v-if="mp.open.value" :picker="mp" placement="inline" />') if 0 else ('<ComposerOpenAsk\n','<LazyComposerOpenAsk\n'),('<ClosableNotice ','<LazyClosableNotice '),('</ClosableNotice>','</LazyClosableNotice>'))
  s=open(D+'src/components/MessageComposer.vue').read()
  sub('src/components/ChannelSidebar.vue',('<UiDialog v-model:open="createOpen"','<LazyUiDialog v-if="createOpen" v-model:open="createOpen"'),('</UiDialog>','</LazyUiDialog>'),('<MentionList :picker="descMp" />','<LazyMentionList :picker="descMp" />'))
  sub('src/layouts/default.vue',('<MergeConfirmDialog v-if','<LazyMergeConfirmDialog v-if'))
  sub('src/components/TopBar.vue',('<ErrorNotice\n','<LazyErrorNotice\n'),('</ErrorNotice>','</LazyErrorNotice>'),("import ErrorNotice from '~/components/common/ErrorNotice.vue'\n",''))
if n=='late':
  sub('src/layouts/default.vue',("!(import.meta.client && isLobbyPath(window.location.pathname) && !window.matchMedia(MOBILE_STACK_QUERY).matches)","!(import.meta.client && /\\/channel\\//.test(window.location.pathname))"))
  sub('src/pages/channel/[name].vue',("const route = useRoute()\n","const route = useRoute()\nconst shellIn = useState<boolean>('shell-in')\nonMounted(() => { const go = () => { if (document.querySelector('article.msg[data-msg-id]')) whenPainted(() => { shellIn.value = true }); else requestAnimationFrame(go) }; go() })\nonBeforeUnmount(() => { shellIn.value = true })\n"),("import { useSubmitKey }","import { whenPainted } from '~/utils/feed-first.mjs'\nimport { useSubmitKey }"))
if n in('group','gmap','gmap2'):
  import os
  a=json.load(open(S+'/dist/attr-index.html.json'));e=json.load(open(S+'/dist/attr-200.html.json'))
  ids=[k for k in a if k not in e and k.startswith('src/')]
  json.dump(ids,open(D+'eval-group.json','w'))
  sub('nuxt.config.ts',('{ name: "app-initial",','{ name: (id: string) => EVAL_GROUP.some((k) => id.split("?")[0]!.endsWith("/csi-spl-wui/" + k)) ? "app-shell" : null, priority: 0 },\n                { name: "app-initial",'),('export default defineNuxtConfig({','const EVAL_GROUP: string[] = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), "eval-group.json"), "utf8"))\nexport default defineNuxtConfig({'))
if n in('cmap','cmap2','gmap','gmap2'):
  sub('nuxt.config.ts',('        minify: "terser",','        chunkImportMap: true,\n        minify: "terser",'))
if n in('edit','cmap2','gmap2'):
  sub('src/components/SettingsDialog.vue',('<template>','<template><!-- x -->'))
  s=open(D+'src/components/SettingsDialog.vue').read();i=s.index('<script setup');j=s.index('\n',i);open(D+'src/components/SettingsDialog.vue','w').write(s[:j]+"\nif (import.meta.client) (window as any).__evalEdit = 1"+s[j:])
