// SPDX-License-Identifier: MPL-2.0
// Renders every screen of the built Thor Assistant UI, in every locale, at the CSS viewport
// of the panel it lives on, and fails when a text leaves its box, wraps or is clipped
// (tk-f289bb). Panels: 1240x1080 (bottom) and 1920x1080 (top) at density 320, scale 2.
// usage: node render.mjs <built index.html> [report.json]
// exit: 0 all texts fit, 3 some do not, anything else: the test itself could not run.
import { spawn, spawnSync } from 'node:child_process'
import { mkdtempSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const [bundle, report] = process.argv.slice(2)
if (!bundle) throw new Error('usage: render.mjs <index.html> [report.json]')
const page = pathToFileURL(resolve(bundle)).href
const root = fileURLToPath(new URL('../..', import.meta.url))
const localeDir = process.env.LOCALE_DIR ?? join(root, 'overlay/thor-assistant/ui/src/lib/locales')
const locales = ['en-US', ...readdirSync(localeDir).map((f) => f.replace(/\.json$/, ''))]
const BOTTOM = { width: 620, height: 540 }
const TOP = { width: 960, height: 540 }

const browser = [process.env.CHROMIUM, 'chromium', 'chromium-browser', 'google-chrome']
  .filter(Boolean)
  .find((name) => spawnSync(name, ['--version']).status === 0)
if (!browser) throw new Error('no Chromium found: install one or set CHROMIUM')

/* Runs in the page before the bundle: the locale of the run and a ThorBridge whose answers
   fill every screen (pack rows in each state, one bound control per mapping mode). */
function fakeDevice() {
  const query = new URLSearchParams(location.search)
  const lang = query.get('lang') ?? 'en-US'
  Object.defineProperty(navigator, 'language', { get: () => lang })
  const pkg = 'com.example.game'
  const layout = {
    entries: [
      { type: 1, code: 304, mode: 'h', x0: 300, y0: 300 },
      { type: 1, code: 305, mode: 'b', x0: 307, y0: 0 },
      { type: 1, code: 307, mode: 'k', x0: 57, y0: 0 },
      { type: 1, code: 308, mode: 'c', x0: 272, y0: 0 },
    ],
  }
  const none = query.get('packs') === 'none'
  const failure = query.get('packs') === 'error'
  let rows = [
    { id: 'a', label: 'Game', state: 'pending', linked: true },
    { id: 'b', label: 'App', state: 'idle', linked: false, error: 'cannot reach the server' },
  ]
  if (none) rows = []
  if (failure) {
    rows = [{
      id: '',
      repo: 'owner/mirror',
      state: 'error',
      linked: false,
      label: '',
      icon: '',
      error: 'Unable to resolve host api.github.com',
      files: 0,
      changes: 0,
    }]
  }
  const files = ['create', 'update', 'unchanged', 'skip', 'large', 'keep', 'delete', 'gone'].map(
    (status) => ({ dest: status, status, kept: 12, updated: 34, added: 56 }),
  )
  const values = {
    getStatusBarInset: () => Number(query.get('inset') ?? 0),
    getConfigPacks: () => JSON.stringify(rows),
    getConfigPack: () => JSON.stringify({ id: 'a', version: '1', tag: 'v1', state: 'pending', files }),
    getConfigPackAuto: () => true,
    isConfigPacksLoading: () => false,
    getLayouts: () => JSON.stringify({ [pkg]: layout, [pkg + '--two']: layout }),
    getActiveLayout: () => 'two',
    getCurrentPackage: () => pkg,
    getSystemPalette: () => '{}',
    getControllerStyle: () => 'nintendo',
    getMeasuredFps: () => '120',
    getCpuTempC: () => 100,
    getCpuUsagePct: () => 100,
    getGpuBusyPct: () => 100,
    getCpuFreqHz: () => 3.2e9,
    getGpuClockHz: () => 680e6,
    getRamUsedBytes: () => 15e9,
    getRamTotalBytes: () => 16e9,
    getBatteryLevelPct: () => 100,
    getBatteryCurrentUa: () => 3e6,
    getBatteryVoltageUv: () => 4.4e6,
  }
  window.ThorBridge = new Proxy(values, { get: (target, name) => target[name] ?? (() => 0) })
}

/* Runs in the page: every visible text must be on one line, inside its element, its control,
   every clipping ancestor and the panel, and must not cover another text. */
function measure() {
  const problems = []
  const seen = []
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
  const sheet = document.querySelector('.fixed.inset-0')
  const menu = document.querySelector('[data-slot="dropdown-menu-content"]')
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const text = node.textContent.trim()
    const element = node.parentElement
    if (!text || ['SCRIPT', 'STYLE'].includes(element.tagName)) continue
    if (!element.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })) continue
    if (element.closest('[aria-hidden="true"]') && !menu) continue
    // A sheet or a menu covers the screen under it: only its own texts are on the panel.
    const layer = menu ?? sheet
    if (layer && !layer.contains(element)) continue
    const range = document.createRange()
    range.selectNodeContents(node)
    const rects = [...range.getClientRects()].filter((r) => r.width > 0)
    if (!rects.length) continue
    const box = range.getBoundingClientRect()
    const fail = (why) => problems.push(why + ': ' + JSON.stringify(text))
    if (rects.some((r) => Math.abs(r.top - rects[0].top) > r.height / 2)) fail('wraps')
    if (element.clientWidth && element.scrollWidth > element.clientWidth + 1) fail('overflows')
    const control = element.closest('button,[role="tab"],[role="menuitem"],label')
    if (control) {
      const c = control.getBoundingClientRect()
      if (box.left < c.left - 1 || box.right > c.right + 1) fail('leaves its control')
    }
    let scrolled = false
    for (let up = element; up && up !== document.body; up = up.parentElement) {
      const style = getComputedStyle(up)
      const r = up.getBoundingClientRect()
      if (/auto|scroll/.test(style.overflowX + style.overflowY)) {
        scrolled = true
        break
      }
      if (/hidden|clip/.test(style.overflowX) && (box.left < r.left - 1 || box.right > r.right + 1))
        fail('clipped')
    }
    if (
      !scrolled &&
      (box.left < -1 ||
        box.top < -1 ||
        box.right > innerWidth + 1 ||
        box.bottom > innerHeight + 1)
    )
      fail('outside the panel')
    if (!scrolled) seen.push({ box, text, element })
  }
  for (let i = 0; i < seen.length; i++)
    for (let j = i + 1; j < seen.length; j++) {
      const a = seen[i].box
      const b = seen[j].box
      if (seen[i].element === seen[j].element) continue
      if (
        Math.min(a.right, b.right) - Math.max(a.left, b.left) > 2 &&
        Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 4
      )
        problems.push('covers: ' + JSON.stringify(seen[i].text) + ' ' + JSON.stringify(seen[j].text))
    }
  // A row of controls that does not fit its column, unless the row scrolls by design.
  for (const group of document.querySelectorAll('[data-slot="toggle-group"],[role="tablist"]')) {
    const parent = group.parentElement.getBoundingClientRect()
    const items = [...group.children].map((c) => c.getBoundingClientRect())
    if (items.some((r) => r.right > parent.right + 1 || r.left < parent.left - 1))
      problems.push('control row too wide: ' + JSON.stringify(group.textContent))
  }
  return { problems, texts: seen.length }
}

const main = [
  { name: 'hardware' },
  { name: 'screen', click: ['[role="tab"]', 1] },
  { name: 'led', click: ['[role="tabpanel"] button[data-slot="button"]', 0] },
  { name: 'packs', reload: true, click: ['[role="tab"]', 2] },
  { name: 'pack detail', click: ['[role="tabpanel"] button.w-full', 0] },
  { name: 'no pack', reload: true, query: '&packs=none', click: ['[role="tab"]', 2] },
  { name: 'pack error', reload: true, query: '&packs=error', click: ['[role="tab"]', 2] },
]
const TABS = 'button.flex-1.h-12.font-mono'
const mapping = [
  { name: 'touch' },
  { name: 'remap', click: [TABS, 1] },
  { name: 'keys', click: [TABS, 2] },
  { name: 'mouse', click: [TABS, 3] },
  { name: 'rename', click: ['button.size-12.rounded-full.border', 0] },
  { name: 'profiles', reload: true, click: ['[data-slot="dropdown-menu-trigger"]', 0] },
]

const profile = mkdtempSync(join(tmpdir(), 'render-'))
// Its own process group: the helpers of the browser outlive the main process and
// keep writing into the profile, so the whole group is stopped before removing it.
const child = spawn(browser, [
  '--headless=new',
  '--remote-debugging-port=0',
  '--user-data-dir=' + profile,
  '--no-first-run',
  '--disable-gpu',
  // Runners that restrict unprivileged user namespaces (Ubuntu AppArmor) have
  // no usable sandbox. The only page loaded is the bundle built from this tree.
  '--no-sandbox',
  '--hide-scrollbars',
  '--allow-file-access-from-files',
], { detached: true })

const signalGroup = (signal) => {
  try {
    process.kill(-child.pid, signal)
    return true
  } catch (error) {
    if (error.code === 'ESRCH') return false
    throw error
  }
}
const stopBrowser = async () => {
  for (const signal of ['SIGTERM', 'SIGKILL']) {
    if (!signalGroup(signal)) return
    for (const end = Date.now() + 10000; Date.now() < end; ) {
      await new Promise((done) => setTimeout(done, 50))
      if (!signalGroup(0)) return
    }
  }
  throw new Error('the browser processes did not exit')
}
// A detached group does not receive the signals of the terminal or of the runner.
for (const signal of ['SIGINT', 'SIGTERM'])
  process.once(signal, () => {
    signalGroup('SIGKILL')
    process.kill(process.pid, signal)
  })
const failures = []
try {
  const endpoint = await new Promise((done, failed) => {
    let log = ''
    child.stderr.on('data', (data) => {
      log += data
      const found = log.match(/DevTools listening on (ws:\S+)/)
      if (found) done(found[1])
    })
    child.on('exit', () => failed(new Error(browser + ' exited: ' + log)))
  })
  const socket = new WebSocket(endpoint)
  await new Promise((done, failed) => {
    socket.onopen = done
    socket.onerror = failed
  })
  const pending = new Map()
  let last = 0
  socket.onmessage = ({ data }) => {
    const message = JSON.parse(data)
    const call = pending.get(message.id)
    if (!call) return
    pending.delete(message.id)
    if (message.error) call.failed(new Error(message.error.message))
    else call.done(message.result)
  }
  const send = (method, params = {}, sessionId) =>
    new Promise((done, failed) => {
      pending.set(++last, { done, failed })
      socket.send(JSON.stringify({ id: last, method, params, sessionId }))
    })

  const openTab = async () => {
    const { browserContextId } = await send('Target.createBrowserContext')
    const { targetId } = await send('Target.createTarget', {
      url: 'about:blank',
      browserContextId,
      newWindow: true,
    })
    const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true })
    const call = (method, params) => send(method, params, sessionId)
    await call('Page.enable')
    await call('Page.addScriptToEvaluateOnNewDocument', { source: '(' + fakeDevice + ')()' })
    const evaluate = async (expression) => {
      const out = await call('Runtime.evaluate', {
        expression,
        awaitPromise: true,
        returnByValue: true,
      })
      if (out.exceptionDetails) throw new Error(out.exceptionDetails.exception.description)
      return out.result.value
    }
    return { call, evaluate }
  }
  const settle =
    'document.fonts.ready.then(() => new Promise((r) => setTimeout(r, 400)))'

  const run = async (tab, locale, panel, viewport, states, query) => {
    await tab.call('Emulation.setDeviceMetricsOverride', {
      ...viewport,
      deviceScaleFactor: 2,
      mobile: false,
    })
    const load = async (extra) => {
      await tab.call('Page.navigate', { url: page + '?lang=' + locale + query + extra })
      // A page that never draws is a broken run: fail instead of waiting for ever.
      await tab.evaluate(
        'new Promise((done, failed) => { const end = Date.now() + 60000; ' +
          'const wait = () => document.readyState === "complete" && ' +
          'location.search.includes("lang=") && document.querySelector("#root > *") ? done() ' +
          ': Date.now() > end ? failed(new Error("the page did not load")) ' +
          ': setTimeout(wait, 20); wait() })',
      )
      await tab.evaluate('window.dispatchEvent(new Event("mappingEdit"))')
      await tab.evaluate(settle)
    }
    await load('')
    for (const state of states) {
      const where = locale + ' ' + panel + ' ' + state.name
      if (state.reload) await load(state.query ?? '')
      if (state.click) {
        const [selector, index] = state.click
        const at = await tab.evaluate(
          '(() => { const e = document.querySelectorAll(' + JSON.stringify(selector) + ')[' +
            index + ']; if (!e) return null; const r = e.getBoundingClientRect(); ' +
            'return { x: r.x + r.width / 2, y: r.y + r.height / 2 } })()',
        )
        if (!at) throw new Error(where + ': nothing to click at ' + selector)
        for (const type of ['mousePressed', 'mouseReleased'])
          await tab.call('Input.dispatchMouseEvent', { type, ...at, button: 'left', clickCount: 1 })
        await tab.evaluate(settle)
      }
      const { problems, texts } = await tab.evaluate('(' + measure + ')()')
      if (!texts) throw new Error(where + ': no text on screen')
      for (const problem of new Set(problems)) failures.push({ where, problem })
    }
  }

  const queue = [...locales]
  await Promise.all(
    Array.from({ length: 6 }, async () => {
      const tab = await openTab()
      for (let locale = queue.shift(); locale; locale = queue.shift()) {
        await run(tab, locale, 'bottom', BOTTOM, main, '&inset=24')
        await run(tab, locale, 'top', TOP, mapping, '&mode=mapping&pkg=com.example.game')
      }
    }),
  )
  socket.close()
} finally {
  await stopBrowser()
  rmSync(profile, { recursive: true, force: true })
}
failures.sort((a, b) => a.where.localeCompare(b.where))
if (report) writeFileSync(report, JSON.stringify(failures, null, 1))
if (failures.length) {
  for (const f of failures.slice(0, 40)) console.error(f.where + ': ' + f.problem)
  console.error('error: ' + failures.length + ' text(s) do not fit')
  process.exit(3)
}
console.log('render: every screen fits in ' + locales.length + ' locales')
