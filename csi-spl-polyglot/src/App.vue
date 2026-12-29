<template>
  <main>
    <h1>Polyglot</h1>
    <header>
      <LanguagePicker v-model="from" label="From" />
      <button class="swap" type="button" aria-label="Swap the two languages" @click="[from, to] = [to, from]">⇄</button>
      <LanguagePicker v-model="to" label="To" />
    </header>
    <label>Table <select v-model="tableId">
      <option v-for="t in TABLES" :key="t.id" :value="t.id">{{ t.expression.en }}</option>
    </select></label>
    <!-- One table row per person, so both halves always stay on the same line (D8). -->
    <table v-for="b in table.blocks" :key="b.form">
      <caption>{{ b.form.replaceAll('-', ' ') }}</caption>
      <thead><tr><th v-for="(l, i) in [from, to]" :key="i" scope="col" :lang="l">{{ table.expression[l] }}</th></tr></thead>
      <tbody>
        <tr v-for="r in b.rows" :key="r.id">
          <td v-for="(l, i) in [from, to]" :key="i" :lang="l"><b>{{ r.form[l] }}</b><br>{{ r.example[l] }}</td>
        </tr>
      </tbody>
    </table>
  </main>
</template>

<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import LanguagePicker from './LanguagePicker.vue'
import type { Code } from './languages'
import { loadPair, savePair } from './pair'

type Text = Record<Code, string>
interface Table { id: string, expression: Text, blocks: { form: string, rows: { id: string, form: Text, example: Text }[] }[] }
const TABLES = Object.values(import.meta.glob<Table>('./tables/*.json', { eager: true, import: 'default' }))

const [savedFrom, savedTo] = loadPair()
const from = ref(savedFrom)
const to = ref(savedTo)
watch([from, to], () => savePair([from.value, to.value]))

const tableId = ref(TABLES[0].id)
const table = computed(() => TABLES.find(t => t.id === tableId.value)!)
</script>

<style>
:root { color-scheme: light dark; font-family: system-ui, sans-serif; }
body { margin: 0; }
main { max-width: 60rem; margin: 0 auto; padding: 8px; }
header { display: flex; align-items: end; gap: 8px; margin-bottom: 12px; }
.swap, select { min-height: 44px; min-width: 44px; font: inherit; }
table { width: 100%; margin-top: 20px; table-layout: fixed; border-collapse: collapse; }
caption { font-weight: 600; text-align: start; text-transform: capitalize; }
th, td { padding: 6px 8px; text-align: start; vertical-align: top; overflow-wrap: anywhere; border-top: 1px solid GrayText; }
th + th, td + td { border-inline-start: 2px solid currentColor; }
</style>
