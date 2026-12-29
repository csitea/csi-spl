import vue from '@vitejs/plugin-vue'
import { defineConfig } from 'vitest/config'

// Served under /polyglot/ of the WUI's site (spec 213 section 5).
export default defineConfig({ base: '/polyglot/', plugins: [vue()], test: { environment: 'happy-dom' } })
