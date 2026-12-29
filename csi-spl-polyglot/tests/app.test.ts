import { afterEach, expect, test, vi } from 'vitest'
import { createApp, nextTick } from 'vue'
import App from '../src/App.vue'
import { parsePair } from '../src/pair'

afterEach(() => { vi.unstubAllGlobals(); localStorage.clear() })

function open() {
  const el = document.body.appendChild(document.createElement('div'))
  createApp(App).mount(el)
  const click = async (css: string, text = '') => {
    const hit = [...el.querySelectorAll<HTMLElement>(css)].find(e => e.textContent!.includes(text))!
    hit.dispatchEvent(new MouseEvent('mousedown', { bubbles: true })) // what a list option listens to
    hit.click()
    await nextTick()
  }
  return { el, click, langs: () => [...el.querySelectorAll<HTMLElement>('tbody tr:first-child td')].slice(0, 2).map(c => c.lang) }
}

test('first visit is en>nl; a pick and the swap turn both halves and are remembered', async () => {
  const p = open()
  expect(p.langs()).toEqual(['en', 'nl'])
  await p.click('.picker__button')
  await p.click('.picker__option', 'Български')
  expect(p.langs()).toEqual(['bg', 'nl'])
  await p.click('.swap')
  expect(p.langs()).toEqual(['nl', 'bg'])
  expect(localStorage.getItem('polyglot-pair')).toBe('nl>bg')
  expect(open().langs()).toEqual(['nl', 'bg'])
})

test('the table picker shows the other table', async () => {
  const { el } = open()
  expect(el.querySelector('td')!.textContent).toContain('I am')
  const select = el.querySelector('select')!
  select.value = '01-to-have'
  select.dispatchEvent(new Event('change'))
  await nextTick()
  expect(el.querySelector('td')!.textContent).toContain('I have')
})

test('blocked storage does not stop the page', async () => {
  const blocked = vi.fn(() => { throw new Error('blocked') })
  vi.stubGlobal('localStorage', { getItem: blocked, setItem: blocked })
  const p = open()
  await p.click('.swap')
  expect(p.langs()).toEqual(['nl', 'en'])
  expect(blocked).toHaveBeenCalledTimes(2)
})

test.each([[null], [''], ['bg'], ['bg>'], ['bg>xx'], ['bg>nl>fi'], ['bg>nl\n']])('a bad pair %j gives en>nl', raw =>
  expect(parsePair(raw)).toEqual(['en', 'nl']))
test('a good pair is read', () => expect(parsePair('fi>fi')).toEqual(['fi', 'fi']))
