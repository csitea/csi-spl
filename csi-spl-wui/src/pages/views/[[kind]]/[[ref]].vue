<!-- Spec 209 section 2 (row W1, SPL-8766): the three addresses of the Views
     section: /views, /views/v/<view_id> and /views/t/<a>[,<b>] (a tag, or an
     AND of tags). One file, and only the address check in it: the first-load JS
     (ci_initial_gzip_kb) holds each route's record with every chunk its page
     imports, so the pane itself is lazy (components/ViewsPane.vue). -->
<template>
  <LazyViewsPane :kind="kind" :target="target" />
</template>

<script setup lang="ts">
const route = useRoute()
const kind = String(route.params.kind || '')
const target = String(route.params.ref || '')
if (kind && !(target && ['v', 't'].includes(kind))) throw createError({ statusCode: 404, fatal: true })
</script>
