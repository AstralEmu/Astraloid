import {
  CpuIcon,
  ChangeScreenModeIcon,
  BulbIcon,
  BatteryCharging01Icon,
  PencilEdit02Icon,
  Delete02Icon,
  PackageIcon,
} from '@hugeicons/core-free-icons'
import {
  useState,
  useRef,
  useEffect,
  useCallback,
  useSyncExternalStore,
  type ReactNode,
} from 'react'
import { HugeiconsIcon } from '@hugeicons/react'
import { Tabs, TabsList, TabsTrigger, TabsContent } from '@/components/ui/tabs'
import { Card, CardContent } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { ToggleGroup, ToggleGroupItem } from '@/components/ui/toggle-group'
import { Slider } from '@/components/ui/slider'
import { applyColorScheme, cssColor, useColorScheme } from './lib/palette'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import {
  KeyboardView,
  MouseView,
  AXIS_SOURCES,
  MOUSE_AXES,
  KBD_LABEL,
  MOUSE_BTN_LABEL,
  MOUSE_AXIS_LABEL,
} from '@/components/mapping-keys'
import { Checkbox } from '@/components/ui/checkbox'
import ConfigPacksView from '@/components/config-packs'
import { t } from '@/lib/i18n'

declare global {
  interface Window {
    ThorBridge?: {
      getCpuTempC(): number
      getStatusBarInset(): number
      getCpuFreqHz(): number
      getCpuUsagePct(): number
      getGpuBusyPct(): number
      getGpuClockHz(): number
      getRamUsedBytes(): number
      getRamTotalBytes(): number
      getBatteryLevelPct(): number
      getBatteryCurrentUa(): number
      getBatteryVoltageUv(): number
      getDisplayMode(): number
      setDisplayMode(mode: number): void
      getDisplayWidth(): number
      getDisplayHeight(): number
      getPeakRefreshRate(): number
      setPeakRefreshRate(hz: number): void
      getScreenFocusLock(): number
      setScreenFocusLock(mode: number): void
      getTriggerMode(): number
      setTriggerMode(mode: number): void
      getControllerStyle(): string | null
      setControllerStyle(style: string): void
      getFanMode(): number
      getMeasuredFps(): string
      getTopVolume(): number
      getTopVolumeMax(): number
      setTopVolume(level: number): void
      getBottomVolume(): number
      setBottomVolume(level: number): void
      getTopBrightness(): number
      setTopBrightness(level: number): void
      getBottomBrightness(): number
      setBottomBrightness(level: number): void
      getThemeMode(): number
      setThemeMode(mode: number): void
      getButtonMode(): boolean
      setButtonMode(enabled: boolean): void
      getCurrentPackage(): string
      getJoystickLightEnabled(): number
      setJoystickLightEnabled(enabled: number): void
      getJoystickLightColor(): number
      setJoystickLightColor(argb: number): void
      openLedSettings(): void
      dismiss(): void
      getLayouts(): string
      saveLayout(pkg: string, json: string): boolean
      setActiveLayout(pkg: string, slot: string): boolean
      getActiveLayout(pkg: string): string
      renameProfile(pkg: string, from: string, to: string): boolean
      deleteProfile(pkg: string, slot: string): boolean
      setMappingEnabled(enabled: boolean): void
      showTopOverlay(pkg: string): void
      hideTopOverlay(): void
      getConfigPacks(): string
      getConfigPack(id: string): string
      refreshConfigPacks(): boolean
      applyConfigPack(id: string): boolean
      denyConfigPack(id: string): boolean
      downloadConfigPack(id: string): boolean
      unlinkConfigPack(id: string): boolean
      getSystemPalette(): string
      getConfigPackAuto(): boolean
      isConfigPacksLoading(): boolean
      setConfigPackAuto(enabled: boolean): void
    }
  }
}

const bridge = () => window.ThorBridge

const TRIGGER_MAP: Record<number, string> = { 0: 'arrow', 2: 'normal' }
const TRIGGER_REV: Record<string, number> = { arrow: 0, normal: 2 }
const THEME_MAP: Record<number, string> = { 0: 'system', 1: 'dark', 2: 'light' }
const THEME_REV: Record<string, number> = { system: 0, dark: 1, light: 2 }

// Raw panel size in pixels, read from the Display through the bridge. The
// overlay covers the panel, so CSS coordinates scale linearly to it.
let panelCache: { w: number; h: number } | null = null
const panelSize = () => {
  if (panelCache) return panelCache
  const b = bridge()
  const w = b?.getDisplayWidth() ?? 0
  const h = b?.getDisplayHeight() ?? 0
  panelCache = w > 0 && h > 0 ? { w, h } : { w: window.innerWidth, h: window.innerHeight }
  return panelCache
}

type ButtonDef = {
  id: string
  label: string
  type: number
  code: number
  mode: string
  color: string
}

// prettier-ignore
const BUTTON_DEFS: ButtonDef[] = [
  // Face
  { id: 'a',   label: 'A',   type: 1, code: 304, mode: 'h', color: 'var(--pad-a)' },
  { id: 'b',   label: 'B',   type: 1, code: 305, mode: 'h', color: 'var(--pad-b)' },
  { id: 'x',   label: 'X',   type: 1, code: 306, mode: 'h', color: 'var(--pad-x)' },
  { id: 'y',   label: 'Y',   type: 1, code: 307, mode: 'h', color: 'var(--pad-y)' },
  // Shoulders
  { id: 'l1',  label: 'L1',  type: 1, code: 308, mode: 'h', color: 'var(--pad-l1)' },
  { id: 'r1',  label: 'R1',  type: 1, code: 309, mode: 'h', color: 'var(--pad-l1)' },
  { id: 'l2',  label: 'L2',  type: 1, code: 310, mode: 'h', color: 'var(--pad-l2)' },
  { id: 'r2',  label: 'R2',  type: 1, code: 311, mode: 'h', color: 'var(--pad-l2)' },
  // Stick clicks
  { id: 'l3',  label: 'L3',  type: 1, code: 317, mode: 'h', color: 'var(--pad-l3)' },
  { id: 'r3',  label: 'R3',  type: 1, code: 318, mode: 'h', color: 'var(--pad-l3)' },
  // Menu
  { id: 'sel', label: '-',   type: 1, code: 314, mode: 'h', color: 'var(--pad-l3)' },
  { id: 'sta', label: '+',   type: 1, code: 315, mode: 'h', color: 'var(--pad-l3)' },
  // D-pad
  { id: 'du',  label: 'D↑',  type: 3, code: 17,  mode: 'n', color: 'var(--pad-dpad)' },
  { id: 'dd',  label: 'D↓',  type: 3, code: 17,  mode: 'p', color: 'var(--pad-dpad)' },
  { id: 'dl',  label: 'D←',  type: 3, code: 16,  mode: 'n', color: 'var(--pad-dpad)' },
  { id: 'dr',  label: 'D→',  type: 3, code: 16,  mode: 'p', color: 'var(--pad-dpad)' },
  // Left stick directions
  { id: 'lsu', label: 'LS↑', type: 3, code:  1,  mode: 'n', color: 'var(--pad-ls)' },
  { id: 'lsd', label: 'LS↓', type: 3, code:  1,  mode: 'p', color: 'var(--pad-ls)' },
  { id: 'lsl', label: 'LS←', type: 3, code:  0,  mode: 'n', color: 'var(--pad-ls)' },
  { id: 'lsr', label: 'LS→', type: 3, code:  0,  mode: 'p', color: 'var(--pad-ls)' },
  // Right stick directions
  { id: 'rsu', label: 'RS↑', type: 3, code:  4,  mode: 'n', color: 'var(--pad-rs)' },
  { id: 'rsd', label: 'RS↓', type: 3, code:  4,  mode: 'p', color: 'var(--pad-rs)' },
  { id: 'rsl', label: 'RS←', type: 3, code:  3,  mode: 'n', color: 'var(--pad-rs)' },
  { id: 'rsr', label: 'RS→', type: 3, code:  3,  mode: 'p', color: 'var(--pad-rs)' },
  // Touch-only: analog stick zone indicators (drawn as circles on the game screen)
  { id: 'lsc', label: 'LS○', type: 3, code: -1,  mode: 's', color: 'var(--pad-ls)' },
  { id: 'rsc', label: 'RS○', type: 3, code: -2,  mode: 's', color: 'var(--pad-rs)' },
]

// Gamepad API index → button id (standard mapping)
const GAMEPAD_BTN: Record<number, string> = {
  0: 'a',
  1: 'b',
  2: 'x',
  3: 'y',
  4: 'l1',
  5: 'r1',
  6: 'l2',
  7: 'r2',
  8: 'sel',
  9: 'sta',
  10: 'l3',
  11: 'r3',
  12: 'du',
  13: 'dd',
  14: 'dl',
  15: 'dr',
}
// Gamepad API axis index → {type, code} for source binding in Keyboard/Mouse tabs
const GAMEPAD_AXIS_SRC: Record<number, { type: number; code: number }> = {
  0: { type: 3, code: 0 }, // LS X → ABS_X
  1: { type: 3, code: 1 }, // LS Y → ABS_Y
  2: { type: 3, code: 3 }, // RS X → ABS_RX
  3: { type: 3, code: 4 }, // RS Y → ABS_RY
  // D-pad NOT here: arrives as buttons 12-15 (key events) with dir from BUTTON_DEFS.mode
}
// Gamepad API axis index → directional button ids for palette clicks (Touch/Remap tabs)
const GAMEPAD_AXIS_DIR: Record<number, { pos: string; neg: string }> = {
  0: { pos: 'lsr', neg: 'lsl' },
  1: { pos: 'lsd', neg: 'lsu' },
  2: { pos: 'rsr', neg: 'rsl' },
  3: { pos: 'rsd', neg: 'rsu' },
  // D-pad NOT here: it arrives as both a key and a HAT axis, so the button path
  // already handles it — listing it here too would toggle the same palette
  // button twice per press and leave it deselected.
}

// ── Native pad input ────────────────────────────────────────────────────────
// navigator.getGamepads() is dead in this WebView: Chromium's Android backend
// reads the pad nodes straight out of /dev/input, and SELinux denies that to an
// app, so the list stays empty however the window is focused.  The pad events
// do land on the focused window as ordinary key and motion events;
// ThorTopOverlay.MappingWebView forwards them through these two globals, and
// the polling loop below reads the state they maintain.
const PAD_KEY_IDX: Record<number, number> = {
  96: 0, // BUTTON_A
  97: 1, // BUTTON_B
  99: 2, // BUTTON_X
  100: 3, // BUTTON_Y
  102: 4, // BUTTON_L1
  103: 5, // BUTTON_R1
  104: 6, // BUTTON_L2
  105: 7, // BUTTON_R2
  109: 8, // BUTTON_SELECT
  108: 9, // BUTTON_START
  106: 10, // BUTTON_THUMBL
  107: 11, // BUTTON_THUMBR
  19: 12, // DPAD_UP
  20: 13, // DPAD_DOWN
  21: 14, // DPAD_LEFT
  22: 15, // DPAD_RIGHT
}

const padButtons: boolean[] = new Array(16).fill(false)
const padAxes: number[] = [0, 0, 0, 0, 0, 0, 0, 0]

declare global {
  interface Window {
    __thorPadKey?: (keyCode: number, down: number) => void
    __thorPadAxis?: (index: number, value: number) => void
    __thorPadState?: { key: Record<number, number>; buttons: boolean[]; axes: number[] }
  }
}

window.__thorPadKey = (keyCode, down) => {
  const i = PAD_KEY_IDX[keyCode]
  if (i !== undefined) padButtons[i] = down !== 0
}
window.__thorPadAxis = (index, value) => {
  if (index >= 0 && index < padAxes.length) padAxes[index] = value
}
// Debug mirror of the live pad state, readable over ADB with
// `--es cmd eval --es js window.__thorPadState` (no parentheses: the shell
// strips them, and a plain property needs none).
window.__thorPadState = { key: PAD_KEY_IDX, buttons: padButtons, axes: padAxes }

type PlacedEntry = { defId: string; x0: number; y0: number }
type RemapEntry = { srcId: string; dstId: string }
type OverlayTab = 'touch' | 'remap' | 'keyboard' | 'mouse'

/**
 * A drawing that keeps its own aspect ratio: it is scaled down to the room it
 * has and centred. Empty space around it is the point; squeezing it is not.
 */
function FitBox({
  children,
  align = 'center',
}: {
  children: ReactNode
  align?: 'center' | 'start'
}) {
  const outer = useRef<HTMLDivElement>(null)
  const inner = useRef<HTMLDivElement>(null)
  const [scale, setScale] = useState(1)
  const [box, setBox] = useState({ w: 0, h: 0 })
  useEffect(() => {
    const o = outer.current
    const i = inner.current
    if (!o || !i) return
    const fit = () => {
      const w = i.offsetWidth
      const h = i.offsetHeight
      if (!w || !h) return
      /* Scale up as well as down: the drawing takes the room it can without
         changing its proportions. */
      const s = Math.min(o.clientWidth / w, o.clientHeight / h)
      setScale(s)
      setBox({ w: w * s, h: h * s })
    }
    fit()
    // The popup is laid out after the first paint: measure once more, then keep
    // following the container.
    const raf = requestAnimationFrame(fit)
    const later = setTimeout(fit, 150)
    const ro = new ResizeObserver(fit)
    ro.observe(o)
    ro.observe(i)
    return () => {
      cancelAnimationFrame(raf)
      clearTimeout(later)
      ro.disconnect()
    }
  }, [])
  return (
    <div
      ref={outer}
      className={
        'flex-1 min-h-0 w-full flex items-center overflow-hidden ' +
        (align === 'start' ? 'justify-start' : 'justify-center')
      }
    >
      {/* The drawn size is reserved, so the flexbox centres the picture itself and
          selecting a key never moves or shrinks it. */}
      <div style={{ width: box.w || undefined, height: box.h || undefined }}>
        <div
          ref={inner}
          style={{
            transform: `scale(${scale})`,
            transformOrigin: 'top left',
            width: 'fit-content',
          }}
        >
          {children}
        </div>
      </div>
    </div>
  )
}

// A Keys-tab binding. The target is a keyboard key, a mouse button, or a mouse
// axis; the source is a gamepad button (for the first two) or a stick axis.
type KeyBind =
  | { kind: 'key'; srcType: number; srcCode: number; key: number; dir?: number }
  | { kind: 'click'; srcType: number; srcCode: number; btn: number; dir?: number }
  | {
      kind: 'axis'
      srcType: number
      srcCode: number
      axisId: string
      rel: number
      sens: number
      dead: number
    }

// Same rule as LayoutProfiles.java: names are file names and JSON keys.
const PROFILE_NAME = /^[\p{L}\p{N}][\p{L}\p{N} _.-]{0,23}$/u

// ── MappingCanvas — full-screen overlay on display 0 (top screen) ──────────
//
// The root div IS the canvas and fills the full viewport.  No docked toolbar,
// so the coordinate mapping (clientX/Y ÷ innerWidth/Height) is exact at all
// screen positions.  Controls live in a floating popup opened by a small FAB.

function MappingCanvas({ pkg }: { pkg: string }) {
  const [ready, setReady] = useState(false)
  const [activeTab, setActiveTab] = useState<OverlayTab>('touch')
  const activeTabRef = useRef<OverlayTab>('touch')
  activeTabRef.current = activeTab
  const [popupOpen, setPopupOpen] = useState(true)
  /* Mouse tab: the drawing keeps its 600 x 555 proportions, and the air before
     it, between it and the speed control, and after the control are the SAME
     three widths (owner order 2, 2026-12-16). A flex-1 spacer before, between and
     after does that as soon as the drawing has its real width, so the width is
     measured from the row height instead of guessed by CSS. */
  const mouseRow = useRef<HTMLDivElement>(null)
  const [mouseDrawW, setMouseDrawW] = useState(0)
  // The drawing's own height: the mouse takes exactly the room of the keyboard,
  // so the popup is the same size on both tabs (owner, 2026-12-16).
  const [mouseDrawH, setMouseDrawH] = useState(0)
  // Open on the profile last validated with the check mark (tk-bdf9b4).
  const [currentSlot, setCurrentSlot] = useState(() => bridge()?.getActiveLayout(pkg) || 'default')
  const [renameTo, setRenameTo] = useState<string | null>(null)
  const [deleteArmed, setDeleteArmed] = useState(false)
  const [revision, setRevision] = useState(0)
  const [allSlots, setAllSlots] = useState<string[]>(['default'])

  // Touch tab state
  const [activeDef, setActiveDef] = useState('a')
  const [placed, setPlaced] = useState<PlacedEntry[]>([])
  const [dragging, setDragging] = useState<string | null>(null)
  // The palette control the physical pad just pressed, so a pad press is
  // visible in every tab (owner, 2026-12-16: the presses no longer showed).
  const [pressedDef, setPressedDef] = useState<string | null>(null)
  const dragOffset = useRef({ ox: 0, oy: 0 })

  // Remap tab state
  const [remaps, setRemaps] = useState<RemapEntry[]>([])
  const [remapSrc, setRemapSrc] = useState<string | null>(null)

  // Keys tab state — the target the user has armed, waiting for a source button
  const [binds, setBinds] = useState<KeyBind[]>([])
  const [armedTarget, setArmedTarget] = useState<string | null>(null)
  const [normDpad, setNormDpad] = useState(true)
  const [mouseSpeed, setMouseSpeed] = useState(10)

  const rootRef = useRef<HTMLDivElement>(null)

  useEffect(() => {
    document.documentElement.style.background = 'transparent'
    document.body.style.background = 'transparent'
    return () => {
      document.documentElement.style.background = ''
      document.body.style.background = ''
    }
  }, [])

  useEffect(() => {
    const handler = () => setReady(true)
    window.addEventListener('mappingEdit', handler)
    return () => window.removeEventListener('mappingEdit', handler)
  }, [])

  // Build the slot list for this pkg once on mount.
  // Slots stored as: pkg.json → "default", pkg--name.json → "name"
  useEffect(() => {
    const raw = bridge()?.getLayouts()
    if (!raw) return
    try {
      const all = JSON.parse(raw)
      const slots: string[] = ['default']
      const prefix = pkg + '--'
      Object.keys(all).forEach((k) => {
        if (k.startsWith(prefix)) slots.push(k.slice(prefix.length))
      })
      setAllSlots(slots)
    } catch {
      /* ignore */
    }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps

  // Load (or reload) the layout whenever ready or the selected slot changes
  useEffect(() => {
    if (!ready) return
    setPlaced([])
    setRemaps([])
    setBinds([])
    setNormDpad(true)
    setMouseSpeed(10)
    const raw = bridge()?.getLayouts()
    if (!raw) return
    try {
      const all = JSON.parse(raw)
      const key = currentSlot === 'default' ? pkg : pkg + '--' + currentSlot
      const layout = all[key]
      if (!layout) return
      const allEntries: any[] = layout.entries ?? []

      const touchLoaded: PlacedEntry[] = allEntries
        .filter((e: any) => e.mode !== 'b')
        .flatMap((e: any) => {
          const def = BUTTON_DEFS.find(
            (d) => d.type === e.type && d.code === e.code && d.mode === e.mode,
          )
          if (!def) return []
          return [{ defId: def.id, x0: e.x0, y0: e.y0 }]
        })
      setPlaced(touchLoaded)

      const remapLoaded: RemapEntry[] = allEntries
        .filter((e: any) => e.mode === 'b')
        .flatMap((e: any): RemapEntry[] => {
          // A source on an axis carries its half in y0, so D-pad up and D-pad
          // down on the same HAT axis stay two distinct remap sources.
          const srcDef =
            BUTTON_DEFS.find(
              (d) =>
                d.type === e.type &&
                d.code === e.code &&
                (e.y0 === 0 || (e.y0 < 0 ? d.mode === 'n' : d.mode === 'p')),
            ) ??
            BUTTON_DEFS.find((d) => d.type === e.type && d.code === e.code) ??
            BUTTON_DEFS.find((d) => d.code === e.code)
          // dst is always a type:1 button code stored in x0
          const dstDef =
            BUTTON_DEFS.find((d) => d.type === 1 && d.code === e.x0) ??
            BUTTON_DEFS.find((d) => d.code === e.x0)
          if (!srcDef || !dstDef) return []
          return [{ srcId: srcDef.id, dstId: dstDef.id }]
        })
      setRemaps(remapLoaded)

      const bindLoaded: KeyBind[] = allEntries.flatMap((e: any): KeyBind[] => {
        if (e.mode === 'k')
          return [
            {
              kind: 'key',
              srcType: e.type,
              srcCode: e.code,
              key: e.x0,
              dir: e.y0 !== 0 ? e.y0 : undefined,
            },
          ]
        if (e.mode === 'c')
          return [
            {
              kind: 'click',
              srcType: e.type,
              srcCode: e.code,
              btn: e.x0,
              dir: e.y0 !== 0 ? e.y0 : undefined,
            },
          ]
        if (e.mode === 'm' || e.mode === 'd') {
          const axis =
            MOUSE_AXES.find(
              (a) =>
                a.rel === e.x0 &&
                (a.mode ?? 'm') === e.mode &&
                (e.y0 === 0 || Math.sign(a.sens) === Math.sign(e.y0)),
            ) ??
            MOUSE_AXES.find((a) => a.rel === e.x0 && (a.mode ?? 'm') === e.mode) ??
            MOUSE_AXES.find((a) => a.rel === e.x0)
          const axisId = axis?.id ?? `rel${e.x0}`
          return [
            {
              kind: 'axis',
              srcType: e.type,
              srcCode: e.code,
              axisId,
              rel: e.x0,
              sens: axis?.sens ?? e.y0,
              dead: e.dead ?? 0,
            },
          ]
        }
        return []
      })
      setBinds(bindLoaded)
      setNormDpad(layout?.normDpad !== false)
      setMouseSpeed(typeof layout?.mouseSpeed === 'number' ? layout.mouseSpeed : 10)

      const first = BUTTON_DEFS.find((d) => !touchLoaded.some((p) => p.defId === d.id))
      if (first) setActiveDef(first.id)
    } catch {
      /* ignore malformed */
    }
  }, [ready, currentSlot, revision]) // eslint-disable-line react-hooks/exhaustive-deps

  // Picking a profile only shows it: the check mark alone changes the one the
  // game applies (tk-bdf9b4).
  const selectSlot = (slot: string) => {
    setDeleteArmed(false)
    setCurrentSlot(slot)
  }

  // A profile created in the menu has no file until it is validated.
  const isSaved = (slot: string) => {
    try {
      return JSON.parse(bridge()?.getLayouts() ?? '{}')[pkg + '--' + slot] !== undefined
    } catch {
      return false
    }
  }

  const applyRename = () => {
    const name = renameTo?.trim() ?? ''
    if (name !== currentSlot) {
      if (!PROFILE_NAME.test(name) || name === 'default' || allSlots.includes(name)) return
      if (isSaved(currentSlot) && !bridge()?.renameProfile(pkg, currentSlot, name)) return
      setAllSlots((prev) => prev.map((s) => (s === currentSlot ? name : s)))
      setCurrentSlot(name)
    }
    setRenameTo(null)
  }

  // Two taps: the first arms, the second deletes. "default" always stays; only
  // its mappings are cleared.
  const handleDelete = () => {
    if (!deleteArmed) {
      setDeleteArmed(true)
      return
    }
    setDeleteArmed(false)
    if (!bridge()?.deleteProfile(pkg, currentSlot)) return
    if (currentSlot === 'default') {
      setRevision((n) => n + 1)
      return
    }
    setAllSlots((prev) => prev.filter((s) => s !== currentSlot))
    setCurrentSlot(bridge()?.getActiveLayout(pkg) || 'default')
  }

  /* Mouse tab airs: the drawing takes the row height and keeps its 600 x 555
     proportions; its width is measured so that a flex-1 spacer before it, one
     between it and the speed control and one after the control split the rest of
     the row into three EQUAL parts (owner order 2, 2026-12-16). CSS cannot do it
     alone: a flex-1 drawing would swallow the free space instead of the airs. */
  useEffect(() => {
    const row = mouseRow.current
    if (!row || activeTab !== 'mouse') return
    const measure = () => {
      // The row is overlaid on the keyboard's room: its full height is the
      // drawing's, with no padding to subtract (it has none any more).
      const h = row.clientHeight
      setMouseDrawH(h > 0 ? Math.round(h) : 0)
      setMouseDrawW(h > 0 ? Math.round((h * 600) / 555) : 0)
    }
    measure()
    const ro = new ResizeObserver(measure)
    ro.observe(row)
    return () => ro.disconnect()
  }, [activeTab])

  // Native pad polling — when popup open, physical buttons trigger palette actions
  const gamepadActionRef = useRef<
    ((defId: string, type: number, code: number, dir?: number) => void) | null
  >(null)
  useEffect(() => {
    gamepadActionRef.current = (defId, type, code, dir = 0) => {
      const def = BUTTON_DEFS.find((d) => d.id === defId)
      // A pad press always lights its palette control, whatever the tab and
      // whatever state that control is in.
      const lit = def?.id ?? defOfSource(type, code, dir)?.id ?? null
      if (lit) setPressedDef(lit)
      if (!def && activeTab !== 'keyboard' && activeTab !== 'mouse') return
      if (activeTab === 'touch') handlePaletteClick(defId)
      else if (activeTab === 'remap') {
        if (def) handleRemapClick(def)
      } else if (activeTab === 'keyboard' || activeTab === 'mouse') handleKeyBind(type, code, dir)
    }
  })
  useEffect(() => {
    if (!popupOpen) return
    // Seeded from the live pad state so a button already held when the popup
    // opens is not mistaken for a fresh press.
    const prevBtns = new Map<number, boolean>()
    const prevAxes = new Map<number, number>()
    padButtons.forEach((down, i) => prevBtns.set(i, down))
    padAxes.forEach((val, i) => prevAxes.set(i, val))
    let rafId: number
    const poll = () => {
      padButtons.forEach((down, i) => {
        const was = prevBtns.get(i) ?? false
        if (down && !was) {
          const defId = GAMEPAD_BTN[i]
          if (defId) {
            const def = BUTTON_DEFS.find((d) => d.id === defId)
            if (def) {
              // For EV_ABS buttons (D-pad, stick directions) derive direction from mode
              const dir = def.type === 3 ? (def.mode === 'n' ? -1 : def.mode === 'p' ? 1 : 0) : 0
              gamepadActionRef.current?.(defId, def.type, def.code, dir)
            }
          }
        }
        if (!down && was) setPressedDef(null)
        prevBtns.set(i, down)
      })
      padAxes.forEach((val, i) => {
        const prev = prevAxes.get(i) ?? 0
        const THRESH = 0.7
        if (Math.abs(val) > THRESH && Math.abs(prev) <= THRESH) {
          const tab = activeTabRef.current
          const dir = val > 0 ? 1 : -1
          // Keybind: fire full-axis source with direction for key/click/axis binding
          window.setTimeout(() => setPressedDef(null), 250)
          if (tab === 'keyboard' || tab === 'mouse') {
            const src = GAMEPAD_AXIS_SRC[i]
            if (src) gamepadActionRef.current?.('', src.type, src.code, dir)
          }
          // Touch/Remap: click directional palette button
          if (tab === 'touch' || tab === 'remap') {
            const axisDir = GAMEPAD_AXIS_DIR[i]
            if (axisDir) {
              const defId = val > 0 ? axisDir.pos : axisDir.neg
              const def = BUTTON_DEFS.find((d) => d.id === defId)
              if (def) gamepadActionRef.current?.(defId, def.type, def.code, dir)
            }
          }
        }
        prevAxes.set(i, val)
      })
      rafId = requestAnimationFrame(poll)
    }
    rafId = requestAnimationFrame(poll)
    return () => {
      cancelAnimationFrame(rafId)
    }
  }, [popupOpen]) // eslint-disable-line react-hooks/exhaustive-deps

  // Coordinate helpers — root div fills the full viewport so clientX/Y are exact
  const toEntry = (cx: number, cy: number) => {
    const { w, h } = panelSize()
    return {
      x0: Math.round((cx / window.innerWidth) * w),
      y0: Math.round((cy / window.innerHeight) * h),
    }
  }

  const toCSS = (x0: number, y0: number) => {
    const { w, h } = panelSize()
    return {
      left: `${(x0 / w) * 100}%`,
      top: `${(y0 / h) * 100}%`,
    }
  }

  const handleCanvasDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!ready || activeTab !== 'touch') return
    // Ignore touches on FAB / popup / remap panel (they carry data-ui)
    if ((e.target as HTMLElement).closest('[data-ui]')) return
    e.preventDefault()
    const cx = e.clientX
    const cy = e.clientY
    const marker = (e.target as HTMLElement).closest('[data-defid]') as HTMLElement | null
    if (marker) {
      const defId = marker.dataset.defid!
      const entry = placed.find((p) => p.defId === defId)
      if (!entry) return
      const pos = toCSS(entry.x0, entry.y0)
      dragOffset.current = {
        ox: cx - (parseFloat(pos.left) / 100) * window.innerWidth,
        oy: cy - (parseFloat(pos.top) / 100) * window.innerHeight,
      }
      setDragging(defId)
    } else {
      const coords = toEntry(cx, cy)
      releaseUses(activeDef, 'place')
      const next = [...placed.filter((p) => p.defId !== activeDef), { defId: activeDef, ...coords }]
      setPlaced(next)
      const nextDef = BUTTON_DEFS.find(
        (d) => d.id !== activeDef && !next.some((p) => p.defId === d.id),
      )
      if (nextDef) setActiveDef(nextDef.id)
    }
  }

  const handleCanvasMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!dragging) return
    e.preventDefault()
    const coords = toEntry(e.clientX - dragOffset.current.ox, e.clientY - dragOffset.current.oy)
    setPlaced((prev) => prev.map((p) => (p.defId === dragging ? { ...p, ...coords } : p)))
  }

  const handlePaletteClick = (defId: string) => {
    if (placed.some((p) => p.defId === defId))
      setPlaced((prev) => prev.filter((p) => p.defId !== defId))
    setActiveDef(defId)
  }

  const handleRemapClick = (def: ButtonDef) => {
    if (!remapSrc) {
      setRemapSrc(def.id)
    } else {
      if (def.id !== remapSrc) {
        releaseUses(remapSrc, 'remap')
        setRemaps((prev) => [
          ...prev.filter((r) => r.srcId !== remapSrc),
          { srcId: remapSrc, dstId: def.id },
        ])
      }
      setRemapSrc(null)
    }
  }

  const removeRemap = (srcId: string) => setRemaps((prev) => prev.filter((r) => r.srcId !== srcId))

  // ── Keys tab ──────────────────────────────────────────────────────────────
  // A binding is picked in two taps, like the Remap tab: arm a target on the
  // keyboard or mouse drawing, then tap the pad button (or stick axis) it comes
  // from. Targets are addressed as "k:<key>" / "c:<btn>" / "m:<rel>".

  const targetId = (b: KeyBind) =>
    b.kind === 'key' ? `k:${b.key}` : b.kind === 'click' ? `c:${b.btn}` : `m:${b.axisId}`

  // Direction a definition stands for. A digital button (EV_KEY) has none; an
  // axis entry carries it in `mode` — 'n' is the negative half of the axis,
  // 'p' the positive half. The Keys tab stores it so both halves of one axis
  // can hold separate bindings.
  const dirOf = (def: ButtonDef) =>
    def.type === 3 ? (def.mode === 'n' ? -1 : def.mode === 'p' ? 1 : 0) : 0

  const sourceLabel = (type: number, srcCode: number, dir = 0) => {
    const byDir = BUTTON_DEFS.find(
      (d) =>
        d.type === type &&
        d.code === srcCode &&
        (dir === 0 || (dir < 0 ? d.mode === 'n' : d.mode === 'p')),
    )
    return (
      byDir?.label ??
      BUTTON_DEFS.find((d) => d.type === type && d.code === srcCode)?.label ??
      AXIS_SOURCES.find((a) => a.type === type && a.code === srcCode)?.label ??
      `t${type}c${srcCode}`
    )
  }

  const bindDir = (b: KeyBind) => (b.kind === 'axis' ? Math.sign(b.sens) : (b.dir ?? 0))

  const keyBound: Record<string, string> = {}
  for (const b of binds) keyBound[targetId(b)] = sourceLabel(b.srcType, b.srcCode, bindDir(b))

  const bindSourceLabel = (b: KeyBind) => sourceLabel(b.srcType, b.srcCode, bindDir(b))

  const bindTargetLabel = (b: KeyBind) => {
    if (b.kind === 'key') return KBD_LABEL[b.key] ?? t('key.fallback', { n: b.key })
    if (b.kind === 'click') return MOUSE_BTN_LABEL[b.btn] ?? t('mouse.fallback', { n: b.btn })
    return (
      MOUSE_AXES.find((a) => a.id === b.axisId)?.label ?? MOUSE_AXIS_LABEL[b.rel] ?? `rel ${b.rel}`
    )
  }

  /* Every use of a pad control, in every mode (owner order 2026-12-16: placing,
     remapping and binding run at the same time, so a control already taken must be
     visible from the four tabs and released from any of them). */
  const defOfSource = (type: number, code: number, dir = 0) =>
    BUTTON_DEFS.find(
      (d) =>
        d.type === type &&
        d.code === code &&
        (dir === 0 || (dir < 0 ? d.mode === 'n' : d.mode === 'p')),
    ) ?? BUTTON_DEFS.find((d) => d.type === type && d.code === code)

  type PadUse = {
    key: string
    defId: string
    label: string
    color: string
    mode: 'place' | 'remap' | 'bind'
    remove: () => void
  }
  const padUses: PadUse[] = [
    ...placed.map((p): PadUse => {
      const d = BUTTON_DEFS.find((x) => x.id === p.defId)
      return {
        key: `place:${p.defId}`,
        defId: p.defId,
        label: d?.label ?? p.defId,
        color: d?.color ?? 'var(--foreground)',
        mode: 'place',
        remove: () => setPlaced((prev) => prev.filter((q) => q.defId !== p.defId)),
      }
    }),
    ...remaps.map((r): PadUse => {
      const src = BUTTON_DEFS.find((d) => d.id === r.srcId)
      const dst = BUTTON_DEFS.find((d) => d.id === r.dstId)
      return {
        key: `remap:${r.srcId}`,
        defId: r.srcId,
        label: `${src?.label ?? r.srcId} → ${dst?.label ?? r.dstId}`,
        color: src?.color ?? 'var(--foreground)',
        mode: 'remap',
        remove: () => removeRemap(r.srcId),
      }
    }),
    ...binds.map((b, i): PadUse => {
      const d = defOfSource(b.srcType, b.srcCode, bindDir(b))
      return {
        key: `bind:${i}`,
        defId: d?.id ?? '',
        label: `${bindSourceLabel(b)} → ${bindTargetLabel(b)}`,
        color: d?.color ?? 'var(--foreground)',
        mode: 'bind',
        remove: () => setBinds((prev) => prev.filter((_, j) => j !== i)),
      }
    }),
  ]
  const usesOf = (defId: string) => padUses.filter((u) => u.defId === defId)

  // One control, one use (owner, 2026-12-16): the four modes run at the same
  // time, so taking a control in one of them releases it in the others instead
  // of letting the same button be assigned twice.
  const releaseUses = (defId: string, keep: string) => {
    usesOf(defId).forEach((u) => {
      if (u.mode !== keep) u.remove()
    })
  }

  const handleKeyPick = (id: string) => setArmedTarget((prev) => (prev === id ? null : id))

  const handleKeyBind = (srcType: number, srcCode: number, dir = 0) => {
    if (!armedTarget) return
    let next: KeyBind | null = null
    if (armedTarget.startsWith('k:')) {
      next = {
        kind: 'key',
        srcType,
        srcCode,
        key: Number(armedTarget.slice(2)),
        dir: dir !== 0 ? dir : undefined,
      }
    } else if (armedTarget.startsWith('c:')) {
      next = {
        kind: 'click',
        srcType,
        srcCode,
        btn: Number(armedTarget.slice(2)),
        dir: dir !== 0 ? dir : undefined,
      }
    } else if (armedTarget.startsWith('m:')) {
      const axisId = armedTarget.slice(2)
      const axis = MOUSE_AXES.find((a) => a.id === axisId)
      if (!axis) {
        setArmedTarget(null)
        return
      }
      next = {
        kind: 'axis',
        srcType,
        srcCode,
        axisId,
        rel: axis.rel,
        sens: axis.sens,
        dead: axis.dead,
      }
    }
    if (!next) {
      setArmedTarget(null)
      return
    }
    releaseUses(defOfSource(srcType, srcCode, dir)?.id ?? '', 'bind')
    setBinds((prev) => [
      ...prev.filter((b) => {
        if (targetId(b) === armedTarget) return false
        if (b.srcType !== srcType || b.srcCode !== srcCode) return true
        // Opposite-direction binds on same source are valid (LS-up vs LS-down)
        if (
          b.kind === 'axis' &&
          next?.kind === 'axis' &&
          Math.sign(b.sens) !== Math.sign(next.sens)
        )
          return true
        if (
          (b.kind === 'key' || b.kind === 'click') &&
          (next?.kind === 'key' || next?.kind === 'click') &&
          (b.dir ?? 0) !== 0 &&
          dir !== 0 &&
          Math.sign(b.dir ?? 0) !== Math.sign(dir)
        )
          return true
        return false
      }),
      next!,
    ])
    setArmedTarget(null)
  }

  const handleSave = () => {
    const touchData = placed.flatMap((p) => {
      const def = BUTTON_DEFS.find((b) => b.id === p.defId)
      if (!def) return []
      if (def.mode === 's') {
        // Circle: save with real axis codes + radius; sentinel code (-1/-2) is the
        // overlay reload key; ycode is the paired Y axis (ABS_Y=1 for LS, ABS_RY=4 for RS)
        const ycode = def.id === 'lsc' ? 1 : 4
        return [
          {
            type: def.type,
            code: def.code,
            mode: 's',
            x0: p.x0,
            y0: p.y0,
            r: 100,
            ycode,
            cmin: -32767,
            cmax: 32767,
            dead: 4000,
          },
        ]
      }
      if (def.code < 0) return []
      return [{ type: def.type, code: def.code, mode: def.mode, x0: p.x0, y0: p.y0 }]
    })
    const remapData = remaps.flatMap((r) => {
      const src = BUTTON_DEFS.find((d) => d.id === r.srcId)
      const dst = BUTTON_DEFS.find((d) => d.id === r.dstId)
      if (!src || !dst) return []
      // y0 is the source's axis half: without it, D-pad up and D-pad down
      // collapse onto one entry on HAT0Y and only the last one survives.
      return [{ type: src.type, code: src.code, mode: 'b', x0: dst.code, y0: dirOf(src) }]
    })
    const keyData = binds.map((b) => {
      if (b.kind === 'key')
        return { type: b.srcType, code: b.srcCode, mode: 'k', x0: b.key, y0: b.dir ?? 0 }
      if (b.kind === 'click')
        return { type: b.srcType, code: b.srcCode, mode: 'c', x0: b.btn, y0: b.dir ?? 0 }
      const axMode = MOUSE_AXES.find((a) => a.id === b.axisId)?.mode ?? 'm'
      const scaledSens =
        axMode === 'd' || axMode === 'm' ? Math.round((b.sens * mouseSpeed) / 10) : b.sens
      return {
        type: b.srcType,
        code: b.srcCode,
        mode: axMode,
        x0: b.rel,
        y0: scaledSens,
        dead: b.dead,
      }
    })
    const slotKey = currentSlot === 'default' ? pkg : pkg + '--' + currentSlot
    const { w: displayW, h: displayH } = panelSize()
    const payload: Record<string, unknown> = {
      pkg,
      displayW,
      displayH,
      entries: [...touchData, ...remapData, ...keyData],
    }
    if (!normDpad) payload.normDpad = false
    if (mouseSpeed !== 10) payload.mouseSpeed = mouseSpeed
    const json = JSON.stringify(payload)
    bridge()?.saveLayout(slotKey, json)
    // The slot just saved is the one the game applies on launch. pkg.json keeps
    // its own content: writing it here made every profile read back as the last
    // saved one, because the editor loads the default slot from pkg.json
    // (tk-c1fb85, owner on the console 2026-12-13).
    bridge()?.setActiveLayout(pkg, currentSlot)
    bridge()?.hideTopOverlay()
  }

  if (!ready) {
    return (
      <div className="w-screen h-screen flex items-center justify-center">
        <span className="text-sm font-mono text-muted-foreground">{pkg}</span>
      </div>
    )
  }

  return (
    <div
      ref={rootRef}
      className="w-screen h-screen relative select-none touch-none"
      onPointerDown={handleCanvasDown}
      onPointerMove={handleCanvasMove}
      onPointerUp={() => setDragging(null)}
      onPointerCancel={() => setDragging(null)}
    >
      {/* ── Touch markers ── */}
      {activeTab === 'touch' &&
        placed.map((p) => {
          const def = BUTTON_DEFS.find((d) => d.id === p.defId)!
          const pos = toCSS(p.x0, p.y0)
          const isCircle = def.mode === 's'
          return isCircle ? (
            // LS○ / RS○ — larger dashed ring indicating the analog stick zone
            <div
              key={p.defId}
              data-defid={p.defId}
              className="absolute rounded-full flex flex-col items-center justify-center"
              style={{
                left: pos.left,
                top: pos.top,
                width: 90,
                height: 90,
                marginLeft: -45,
                marginTop: -45,
                border: `2px dashed color-mix(in srgb, ${def.color} 73%, transparent)`,
                background: `color-mix(in srgb, ${def.color} 9%, transparent)`,
                color: def.color,
              }}
            >
              <div
                style={{
                  width: 28,
                  height: 28,
                  borderRadius: '50%',
                  background: `color-mix(in srgb, ${def.color} 60%, transparent)`,
                  color: def.color,
                  border: `2px solid ${def.color}`,
                  marginBottom: 2,
                }}
              />
              <span
                className="text-[9px] font-mono pointer-events-none text-current"
                style={{ color: def.color }}
              >
                {def.label}
              </span>
            </div>
          ) : (
            <div
              key={p.defId}
              data-defid={p.defId}
              className="absolute flex items-center justify-center rounded-full border-2"
              style={{
                left: pos.left,
                top: pos.top,
                width: 52,
                height: 52,
                marginLeft: -26,
                marginTop: -26,
                background: `color-mix(in srgb, ${def.color} 73%, transparent)`,
                borderColor: 'var(--md-on-surface)',
                color: 'var(--md-on-surface)',
              }}
            >
              <span className="text-xs font-bold font-mono pointer-events-none text-current">
                {def.label}
              </span>
            </div>
          )
        })}

      {/* ── Rename field: at the top, clear of the soft keyboard ── */}
      {renameTo !== null && (
        <form
          data-ui=""
          className="absolute top-4 left-4 right-4 rounded-2xl z-[70] flex gap-2 p-2 bg-popover border border-border text-popover-foreground"
          onPointerDown={(e) => e.stopPropagation()}
          onSubmit={(e) => {
            e.preventDefault()
            applyRename()
          }}
        >
          <input
            aria-label={t('ui.profileName')}
            autoFocus
            maxLength={24}
            value={renameTo}
            onChange={(e) => setRenameTo(e.target.value)}
            className="flex-1 min-w-0 h-12 rounded-lg border border-border bg-transparent px-3 text-base font-mono text-foreground"
          />
          <button
            type="button"
            aria-label={t('ui.cancelRename')}
            className="size-12 shrink-0 rounded-full border border-border text-sm text-muted-foreground"
            onClick={() => setRenameTo(null)}
          >
            ✕
          </button>
          <button
            type="submit"
            aria-label={t('ui.applyName')}
            className="size-12 shrink-0 rounded-full bg-primary text-sm font-semibold text-primary-foreground"
          >
            ✓
          </button>
        </form>
      )}

      {/* ── Floating action button (shown only when popup closed) ── */}
      {!popupOpen && (
        <button
          data-ui=""
          className="absolute bottom-4 right-4 size-12 rounded-full flex items-center justify-center z-[60] bg-popover border border-border text-popover-foreground shadow-lg"
          onPointerDown={(e) => e.stopPropagation()}
          onClick={() => setPopupOpen(true)}
        >
          <span className="text-lg leading-none">☰</span>
        </button>
      )}

      {/* ── Popup panel — full-width, FAB embedded bottom-right ── */}
      {popupOpen && (
        <div
          data-ui=""
          className="absolute bottom-4 left-4 right-4 rounded-2xl z-50 bg-popover border border-border text-popover-foreground shadow-2xl"
          onPointerDown={(e) => e.stopPropagation()}
        >
          {/* ☰ toggle — embedded in bottom-right corner of popup */}
          <button
            data-ui=""
            className="absolute bottom-3 right-3 size-12 rounded-full flex items-center justify-center z-[60] bg-primary text-primary-foreground border border-border shadow-lg"
            onPointerDown={(e) => e.stopPropagation()}
            onClick={() => setPopupOpen(false)}
          >
            <span className="text-lg leading-none">☰</span>
          </button>

          <div
            /* A height bound, not a scroll: the bound is what lets the drawing take
               the room left instead of sizing the popup to its own 555 css px. */
            className="pt-2.5 pb-3 flex flex-col gap-2 overflow-hidden max-h-[calc(100vh-2rem)]"
            style={{ paddingLeft: 12, paddingRight: 12 }}
          >
            {/* Single row: [pkg▼][rename][delete] | [Touch][Remap][Keys] | [✕][✓] */}
            <div className="flex items-center gap-1.5">
              {/* Layout slot selector — shadcn DropdownMenu, no native Android dialog */}
              <DropdownMenu>
                <DropdownMenuTrigger className="shrink-0 max-w-[100px] truncate">
                  {currentSlot} ▾
                </DropdownMenuTrigger>
                <DropdownMenuContent align="start" data-ui="">
                  {allSlots.map((slot) => (
                    <DropdownMenuItem
                      key={slot}
                      onClick={() => selectSlot(slot)}
                      className={slot === currentSlot ? 'font-semibold' : ''}
                    >
                      {slot}
                    </DropdownMenuItem>
                  ))}
                  <DropdownMenuSeparator />
                  <DropdownMenuItem
                    onClick={() => {
                      let n = allSlots.length + 1
                      let name = 'layout' + n
                      while (allSlots.includes(name)) {
                        n++
                        name = 'layout' + n
                      }
                      setAllSlots((prev) => [...prev, name])
                      selectSlot(name)
                    }}
                  >
                    + new slot
                  </DropdownMenuItem>
                </DropdownMenuContent>
              </DropdownMenu>
              <button
                aria-label={t('ui.renameProfile')}
                className="size-12 shrink-0 rounded-full border border-border flex items-center justify-center text-muted-foreground disabled:opacity-40"
                disabled={currentSlot === 'default'}
                onClick={() => {
                  setDeleteArmed(false)
                  setRenameTo(currentSlot)
                }}
              >
                <HugeiconsIcon icon={PencilEdit02Icon} size={24} />
              </button>
              <button
                aria-label={deleteArmed ? t('ui.confirmDelete') : t('ui.deleteProfile')}
                className={
                  deleteArmed
                    ? 'size-12 shrink-0 rounded-full border border-destructive bg-destructive text-destructive-foreground flex items-center justify-center'
                    : 'size-12 shrink-0 rounded-full border border-border flex items-center justify-center text-muted-foreground'
                }
                onClick={handleDelete}
              >
                <HugeiconsIcon icon={Delete02Icon} size={24} />
              </button>
              <div className="w-px h-6 shrink-0 bg-border" />
              {/* Tabs */}
              {(['touch', 'remap', 'keyboard', 'mouse'] as const).map((tab) => (
                <button
                  key={tab}
                  className={
                    'flex-1 h-12 rounded-full text-sm font-mono border ' +
                    (activeTab === tab
                      ? 'bg-primary text-primary-foreground border-primary'
                      : 'border-border text-muted-foreground')
                  }
                  onClick={() => {
                    setActiveTab(tab)
                    setRemapSrc(null)
                  }}
                >
                  {tab === 'touch'
                    ? t('ui.tabTouch')
                    : tab === 'remap'
                      ? t('ui.tabRemap')
                      : tab === 'mouse'
                        ? t('ui.mouse')
                        : t('ui.tabKeybind')}
                </button>
              ))}
              <div className="w-px h-6 shrink-0 bg-border" />
              <button
                className="h-12 px-4 rounded-full text-sm border border-border text-muted-foreground shrink-0"
                onClick={() => bridge()?.hideTopOverlay()}
              >
                ✕
              </button>
              <button
                className="h-12 px-4 rounded-full text-sm font-semibold shrink-0 bg-primary text-primary-foreground"
                onClick={handleSave}
              >
                ✓
              </button>
            </div>

            {/* ── One use list, shared by the four tabs (owner order 2026-12-16):
                placing, remapping and binding run at the same time, so a pad
                control taken in one mode is listed here from every tab, with the
                cross that releases it from the mode that took it. The row keeps its
                height whether or not a use exists, so nothing below it moves. ── */}
            <div className="h-12 shrink-0 flex items-center gap-2 min-w-0">
              {activeTab !== 'touch' && (
                <>
                  <Checkbox
                    id={activeTab === 'remap' ? 'norm-dpad-remap' : 'norm-dpad'}
                    checked={normDpad}
                    onCheckedChange={(v) => setNormDpad(v === true)}
                  />
                  <label
                    htmlFor={activeTab === 'remap' ? 'norm-dpad-remap' : 'norm-dpad'}
                    className="text-sm text-muted-foreground cursor-pointer select-none shrink-0"
                    title={t('ui.diagonalTitle')}
                  >
                    {t('ui.diagonalNorm')}
                  </label>
                </>
              )}
              <div className="flex-1 min-w-0 flex items-center justify-end gap-x-4 flex-nowrap overflow-x-auto">
                {padUses.map((u) => (
                  <div key={u.key} className="flex items-center gap-1.5 shrink-0">
                    <span className="text-xs font-mono" style={{ color: u.color }}>
                      {u.label}
                    </span>
                    <span className="text-[10px] font-mono text-muted-foreground uppercase">
                      {t(`mode.${u.mode}`)}
                    </span>
                    <button
                      className="flex size-12 shrink-0 items-center justify-center text-muted-foreground text-lg leading-none"
                      aria-label={t('ui.release', { label: u.label, mode: t(`mode.${u.mode}`) })}
                      onClick={u.remove}
                    >
                      ✕
                    </button>
                  </div>
                ))}
              </div>
            </div>

            {/* ── Keyboard content: the drawing keeps its own aspect ratio, is
                scaled to the room left and centred. It is never squeezed. ── */}
            {/* Only the keyboard and the mouse take this room: the keyboard sets
                the height, so the mouse popup is exactly the keyboard's and never
                runs under the status bar (owner, 2026-12-16). Touch and Remap keep
                the compact layout they always had: this wrapper does not exist
                there (owner, 2026-12-16). */}
            {(activeTab === 'keyboard' || activeTab === 'mouse') && (
              <div className="flex-1 min-h-0 relative flex flex-col">
                <FitBox>
                  <div
                    className={
                      activeTab === 'keyboard' ? '' : 'invisible pointer-events-none select-none'
                    }
                    aria-hidden={activeTab !== 'keyboard'}
                  >
                    <KeyboardView bound={keyBound} onPick={handleKeyPick} armedId={armedTarget} />
                  </div>
                </FitBox>

                {/* ── Mouse content: the mouse drawing, its speed and the binds.
                Same rule as the keyboard: its own aspect ratio, scaled down
                to the room left and centred. ── */}
                {activeTab === 'mouse' && (
                  /* Owner order 1, 2026-12-16: real air BEFORE the drawing, BETWEEN the
                 drawing and the speed control, and AFTER it, plus a margin above
                 the drawing so it no longer touches the tab row. The padding is the
                 before/after air, the gap is the middle one, and the row keeps the
                 last of the height for the two margins. The height drives the width:
                 the drawing keeps its proportions.
                 No items-center on the row: a centred flex item takes its content's
                 height, and FitBox would then measure its own growing picture and
                 scale it up again on every frame. The drawing stretches to the row
                 and FitBox reads the room it really has. */
                  <div
                    ref={mouseRow}
                    className="absolute inset-0 flex items-center overflow-hidden"
                  >
                    {/* One flex-1 air before the drawing, one after it, one after the
                    speed control: the three empty widths are equal by construction
                    (owner order 2, 2026-12-16). The drawing's own width comes from
                    the row height, so a flex-1 drawing cannot swallow the airs. */}
                    <div className="flex-1" />
                    <div
                      className="shrink-0"
                      style={{ width: mouseDrawW || undefined, height: mouseDrawH || undefined }}
                    >
                      <FitBox align="start">
                        <div style={{ width: 600, height: 555 }}>
                          <MouseView
                            bound={keyBound}
                            onPick={handleKeyPick}
                            armedId={armedTarget}
                          />
                        </div>
                      </FitBox>
                    </div>
                    <div className="flex-1" />
                    {/* Outside the FitBox: the speed control keeps its 48 dp target even
                    when the drawing is scaled down. */}
                    <div className="w-56 shrink-0 self-center flex flex-col justify-center gap-1">
                      <span className="text-sm font-mono text-muted-foreground text-center">
                        {t('ui.speed')}
                      </span>
                      <Slider
                        min={1}
                        max={30}
                        value={[mouseSpeed]}
                        onValueChange={(v) =>
                          setMouseSpeed(Array.isArray(v) ? (v as number[])[0] : (v as number))
                        }
                      />
                      <span className="text-sm font-mono text-muted-foreground text-center">
                        {mouseSpeed}
                      </span>
                    </div>
                    <div className="flex-1" />
                  </div>
                )}
              </div>
            )}

            {/* ── Bottom palette row — same non-circle buttons in all tabs ── */}
            {/* One line, scrolling sideways: two wrapped rows ate the room the
                keyboard and the mouse need (owner, console 156ea02). */}
            <div
              className="h-14 shrink-0 flex flex-nowrap items-center gap-1.5 pb-0.5 overflow-x-auto"
              /* The ☰ button sits at the bottom right corner: the row stops before it
                 instead of scrolling under it. */
              style={{ marginRight: 64 }}
            >
              {activeTab === 'touch' &&
                BUTTON_DEFS.map((def) => {
                  /* A control is taken when ANY mode uses it: the four modes run at
                     the same time (owner order 2026-12-16), so a button already
                     placed, remapped or bound is marked here too, and the tooltip
                     says which mode holds it. */
                  const uses = usesOf(def.id)
                  const isPlaced = uses.some((u) => u.mode === 'place')
                  const isActive = activeDef === def.id
                  const isCircle = def.mode === 's'
                  return (
                    <button
                      key={def.id}
                      className="flex-shrink-0 h-12 min-w-12 px-3 rounded-full text-sm font-bold font-mono border-2"
                      title={
                        uses.length > 0
                          ? uses.map((u) => t(`mode.${u.mode}`)).join(', ')
                          : undefined
                      }
                      style={{
                        background:
                          isActive && !isPlaced
                            ? def.color
                            : `color-mix(in srgb, ${def.color} 20%, transparent)`,
                        borderColor: isActive ? 'var(--md-on-surface)' : def.color,
                        color:
                          isActive && !isPlaced
                            ? 'var(--md-surface)'
                            : uses.length > 0
                              ? def.color
                              : 'var(--md-on-surface)',
                        opacity: uses.length > 0 ? 0.55 : 1,
                        textDecoration: uses.length > 0 ? 'line-through' : 'none',
                        borderStyle: isCircle ? 'dashed' : 'solid',
                        boxShadow:
                          pressedDef === def.id ? '0 0 0 3px var(--md-on-surface)' : undefined,
                      }}
                      onClick={() => handlePaletteClick(def.id)}
                    >
                      {def.label}
                    </button>
                  )
                })}
              {activeTab === 'remap' &&
                BUTTON_DEFS.filter((d) => d.mode !== 's').map((def) => {
                  const isSrc = remapSrc === def.id
                  const isDst = remapSrc !== null && remapSrc !== def.id
                  const isUsed = !remapSrc && usesOf(def.id).some((u) => u.mode !== 'remap')
                  return (
                    <button
                      key={def.id}
                      className="flex-shrink-0 h-12 min-w-12 px-3 rounded-full text-sm font-bold font-mono border-2"
                      style={{
                        background: isSrc
                          ? def.color
                          : `color-mix(in srgb, ${def.color} 20%, transparent)`,
                        borderColor: isSrc
                          ? 'var(--md-on-surface)'
                          : isDst
                            ? `color-mix(in srgb, ${def.color} 80%, transparent)`
                            : def.color,
                        color: isSrc ? 'var(--md-surface)' : 'var(--md-on-surface)',
                        opacity: isUsed ? 0.5 : 1,
                        boxShadow:
                          pressedDef === def.id ? '0 0 0 3px var(--md-on-surface)' : undefined,
                      }}
                      onClick={() => handleRemapClick(def)}
                    >
                      {def.label}
                    </button>
                  )
                })}
              {(activeTab === 'keyboard' || activeTab === 'mouse') &&
                BUTTON_DEFS.filter((d) => d.mode !== 's').map((def) => (
                  <button
                    key={def.id}
                    className="flex-shrink-0 h-12 min-w-12 px-3 rounded-full text-sm font-bold font-mono border-2"
                    style={{
                      background: `color-mix(in srgb, ${def.color} ${armedTarget ? 33 : 13}%, transparent)`,
                      borderColor: armedTarget
                        ? def.color
                        : `color-mix(in srgb, ${def.color} 40%, transparent)`,
                      color: 'var(--md-on-surface)',
                      boxShadow:
                        pressedDef === def.id ? '0 0 0 3px var(--md-on-surface)' : undefined,
                    }}
                    onClick={() => handleKeyBind(def.type, def.code, dirOf(def))}
                  >
                    {def.label}
                  </button>
                ))}
            </div>
          </div>
        </div>
      )}
    </div>
  )
}

// ── Shared UI helpers ─────────────────────────────────────────────────────────

function drawRing(canvas: HTMLCanvasElement | null, pct: number, color: string) {
  if (!canvas) return
  const ctx = canvas.getContext('2d')!
  const cx = 100,
    cy = 100,
    r = 78,
    lw = 16
  ctx.clearRect(0, 0, 200, 200)
  ctx.beginPath()
  ctx.arc(cx, cy, r, 0, Math.PI * 2)
  ctx.strokeStyle = cssColor('--md-outline-variant')
  ctx.lineWidth = lw
  ctx.stroke()
  if (pct > 0) {
    ctx.beginPath()
    ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + (Math.PI * 2 * pct) / 100)
    ctx.strokeStyle = cssColor(color)
    ctx.lineWidth = lw
    ctx.lineCap = 'round'
    ctx.stroke()
  }
}

// color is a CSS custom property name (--chart-*), resolved against the system palette
type RingData = { color: string; label: string; value: string; sub: string; pct: number }

const RINGS_STATIC: RingData[] = [
  { color: '--chart-cpu', label: 'CPU', value: '—', sub: '—', pct: 0 },
  { color: '--chart-gpu', label: 'GPU', value: '—', sub: '—', pct: 0 },
  { color: '--chart-ram', label: 'RAM', value: '—', sub: '—', pct: 0 },
  { color: '--chart-power', label: t('ui.power'), value: '—', sub: '—', pct: 0 },
]

function RingCard({ color, label, value, sub, pct }: RingData) {
  const ref = useRef<HTMLCanvasElement>(null)
  const scheme = useColorScheme()
  useEffect(() => {
    drawRing(ref.current, pct, color)
  }, [pct, color, scheme])
  return (
    <div className="flex-1 flex flex-col items-center">
      <div className="relative h-full max-w-full aspect-square">
        <canvas ref={ref} width={200} height={200} className="absolute inset-0 w-full h-full" />
        <div className="absolute inset-0 flex flex-col items-center justify-center pointer-events-none">
          <span
            className="text-xs font-bold font-mono leading-tight"
            style={{ color: `var(${color})` }}
          >
            {value}
          </span>
          <span className="text-xs font-mono text-muted-foreground leading-tight">{sub}</span>
          <span className="text-xs font-mono text-muted-foreground">{label}</span>
        </div>
      </div>
    </div>
  )
}

function SliderRow({
  label,
  value,
  onChange,
}: {
  label: string
  value: number[]
  onChange: (v: number[]) => void
}) {
  return (
    <div className="flex items-center gap-1">
      <span className="text-sm font-mono text-foreground w-16 shrink-0">{label}</span>
      <Slider
        value={value}
        onValueChange={(v) => onChange(Array.isArray(v) ? [...v] : [v])}
        className="flex-1"
      />
      <span className="text-sm font-mono text-muted-foreground w-8 text-right shrink-0">
        {value[0]}
      </span>
    </div>
  )
}

// A group header the way Settings draws one ("Applications ouvertes recemment",
// measured on the console, display 1): plain 14 sp medium text, no icon, in the
// on-surface-variant role. The section icons of the first revision were not part
// of Settings and are gone.
function SectionTitle({ children }: { children: ReactNode }) {
  return (
    <div className="flex items-center gap-1">
      <p className="text-sm font-medium text-muted-foreground">{children}</p>
    </div>
  )
}

// The LED takes an ARGB integer; its swatch preview is derived from that value so the
// colour is never written twice and no hue lives in this file.
function argbCss(argb: number) {
  const r = (argb >> 16) & 0xff
  const g = (argb >> 8) & 0xff
  const b = argb & 0xff
  return `rgb(${r}, ${g}, ${b})`
}

const LED_PRESETS = [
  { label: t('color.white'), argb: -1 },
  { label: t('color.red'), argb: -65536 },
  { label: t('color.green'), argb: -16711936 },
  { label: t('color.blue'), argb: -16776961 },
  { label: t('color.cyan'), argb: -16711681 },
  { label: t('color.yellow'), argb: -256 },
  { label: t('color.magenta'), argb: -65281 },
  { label: t('color.orange'), argb: -23296 },
  { label: t('color.purple'), argb: -7667457 },
] as const

const DISPLAY_MODE_MAP: Record<number, string> = { 0: 'dual', 1: 'top', 2: 'bottom' }
const DISPLAY_MODE_REV: Record<string, number> = { dual: 0, top: 1, bottom: 2 }
const FOCUS_LOCK_MAP: Record<number, string> = { 0: 'auto', 1: 'top', 2: 'bottom' }
const FOCUS_LOCK_REV: Record<string, number> = { auto: 0, top: 1, bottom: 2 }

// ── Main app (bottom-screen panel) ────────────────────────────────────────────

// Room the system status bar takes at the top of the panel, 0 while it is hidden.
const readStatusBarInset = () => window.ThorBridge?.getStatusBarInset() ?? 0
const watchStatusBarInset = (changed: () => void) => {
  window.addEventListener('statusBarInset', changed)
  return () => window.removeEventListener('statusBarInset', changed)
}

function MainApp() {
  const statusBarInset = useSyncExternalStore(
    watchStatusBarInset,
    readStatusBarInset,
    readStatusBarInset,
  )
  const [ctrl, setCtrl] = useState('nintendo')
  const [trig, setTrig] = useState('normal')
  const [fps, setFps] = useState('60Hz')
  const [display, setDisplay] = useState('dual')
  const [focus, setFocus] = useState('auto')
  const [theme, setTheme] = useState('dark')
  const [buttons, setButtons] = useState('android')
  const [vBoth, setVBoth] = useState([70])
  const [vTop, setVTop] = useState([70])
  const [vBot, setVBot] = useState([50])
  const [bBoth, setBBoth] = useState([80])
  const [bTop, setBTop] = useState([80])
  const [bBot, setBBot] = useState([60])

  const [rings, setRings] = useState<RingData[]>(RINGS_STATIC)
  const [battery, setBattery] = useState({ level: 0, currentW: 0 })
  const [cpuTemp, setCpuTemp] = useState(0)
  const [fan, setFan] = useState(0)
  const [measuredFps, setMeasuredFps] = useState('—')
  const [foregroundPkg, setForegroundPkg] = useState('')
  const [ledOpen, setLedOpen] = useState(false)
  const [ledEnabled, setLedEnabled] = useState(false)
  const [ledColor, setLedColor] = useState(-1)
  const [time, setTime] = useState(() => {
    const n = new Date()
    return `${n.getHours().toString().padStart(2, '0')}:${n.getMinutes().toString().padStart(2, '0')}`
  })

  const [activeTab, setActiveTab] = useState('hw')

  useEffect(() => {
    const tick = () => {
      const n = new Date()
      setTime(
        `${n.getHours().toString().padStart(2, '0')}:${n.getMinutes().toString().padStart(2, '0')}`,
      )
    }
    const id = setInterval(tick, 15000)
    return () => clearInterval(id)
  }, [])

  useEffect(() => {
    const handler = (e: Event) => setForegroundPkg((e as CustomEvent<string>).detail ?? '')
    window.addEventListener('foregroundApp', handler)
    const pkg = bridge()?.getCurrentPackage()
    if (pkg) setForegroundPkg(pkg)
    return () => window.removeEventListener('foregroundApp', handler)
  }, [])

  useEffect(() => {
    const b = bridge()
    if (!b) return
    setDisplay(DISPLAY_MODE_MAP[b.getDisplayMode()] ?? 'dual')
    setFocus(FOCUS_LOCK_MAP[b.getScreenFocusLock()] ?? 'auto')
    setFan(b.getFanMode())
    setFps(b.getPeakRefreshRate() >= 119 ? '120Hz' : '60Hz')
    setTrig(TRIGGER_MAP[b.getTriggerMode()] ?? 'normal')
    const cs = b.getControllerStyle()
    setCtrl(cs === 'mouse' || cs === 'xbox' ? cs : 'nintendo')
    setTheme(THEME_MAP[b.getThemeMode()] ?? 'dark')
    setButtons(b.getButtonMode() ? 'screens' : 'android')
    const volTop = Math.round((b.getTopVolume() * 100) / 15)
    const volBot = Math.round((b.getBottomVolume() * 100) / 15)
    setVTop([volTop])
    setVBot([volBot])
    setVBoth([Math.round((volTop + volBot) / 2)])
    const briTop = Math.round((b.getTopBrightness() * 100) / 255)
    const briBot = b.getBottomBrightness()
    setBTop([briTop])
    setBBot([briBot])
    setBBoth([Math.round((briTop + briBot) / 2)])
  }, [])

  useEffect(() => {
    const poll = () => {
      if (document.hidden) return // WebView backgrounded — skip sysfs reads
      const b = bridge()
      if (!b) return
      const cpuPct = b.getCpuUsagePct(),
        cpuFreq = b.getCpuFreqHz()
      const gpuPct = b.getGpuBusyPct(),
        gpuHz = b.getGpuClockHz()
      const ramUsed = b.getRamUsedBytes(),
        ramTot = b.getRamTotalBytes()
      const ramPct = ramTot > 0 ? Math.round((ramUsed / ramTot) * 100) : 0
      const batV = b.getBatteryVoltageUv() / 1e6,
        batI = b.getBatteryCurrentUa() / 1e6
      const powerW = Math.abs(batV * batI)
      setCpuTemp(b.getCpuTempC())
      setBattery({ level: b.getBatteryLevelPct(), currentW: batV * batI })
      setFan(b.getFanMode())
      setMeasuredFps(b.getMeasuredFps())
      const fp = b.getCurrentPackage()
      if (fp) setForegroundPkg(fp)
      const dm = DISPLAY_MODE_MAP[b.getDisplayMode()]
      if (dm) setDisplay(dm)
      setRings([
        {
          color: '--chart-cpu',
          label: 'CPU',
          pct: cpuPct,
          value: `${cpuPct}%`,
          sub: `${(cpuFreq / 1e9).toFixed(1)} GHz`,
        },
        {
          color: '--chart-gpu',
          label: 'GPU',
          pct: gpuPct,
          value: `${gpuPct}%`,
          sub: `${Math.round(gpuHz / 1e6)} MHz`,
        },
        {
          color: '--chart-ram',
          label: 'RAM',
          pct: ramPct,
          value: `${(ramUsed / 1e9).toFixed(1)}G`,
          sub: `${(ramTot / 1e9).toFixed(0)} GB`,
        },
        {
          color: '--chart-power',
          label: t('ui.power'),
          pct: Math.min(100, Math.round((powerW / 15) * 100)),
          value: `${powerW.toFixed(1)}W`,
          sub: 'TDP 15W',
        },
      ])
    }
    poll()
    const id = setInterval(poll, 2000)
    return () => clearInterval(id)
  }, [])

  const handleDisplayChange = useCallback((id: string) => {
    setDisplay(id)
    bridge()?.setDisplayMode(DISPLAY_MODE_REV[id] ?? 0)
  }, [])
  const handleFocusChange = useCallback((v: string[]) => {
    if (!v.length) return
    setFocus(v[0])
    bridge()?.setScreenFocusLock(FOCUS_LOCK_REV[v[0]] ?? 0)
  }, [])
  const handleFpsChange = useCallback((v: string[]) => {
    if (!v.length) return
    setFps(v[0])
    bridge()?.setPeakRefreshRate(v[0] === '120Hz' ? 120.0 : 60.0)
  }, [])
  const handleTrigChange = useCallback((v: string[]) => {
    if (!v.length) return
    setTrig(v[0])
    bridge()?.setTriggerMode(TRIGGER_REV[v[0]] ?? 2)
  }, [])
  const handleCtrlChange = useCallback((v: string[]) => {
    if (!v.length) return
    setCtrl(v[0])
    bridge()?.setControllerStyle(v[0])
  }, [])
  const handleThemeChange = useCallback((v: string[]) => {
    if (!v.length) return
    setTheme(v[0])
    const mode = THEME_REV[v[0]] ?? 1
    bridge()?.setThemeMode(mode)
    applyColorScheme(mode)
  }, [])
  const handleButtonsChange = useCallback((v: string[]) => {
    if (!v.length) return
    setButtons(v[0])
    bridge()?.setButtonMode(v[0] === 'screens')
  }, [])
  const handleLedOpen = useCallback(() => {
    const b = bridge()
    if (b) {
      setLedEnabled(b.getJoystickLightEnabled() === 1)
      setLedColor(b.getJoystickLightColor())
    }
    setLedOpen(true)
  }, [])
  const handleLedEnabled = useCallback((on: boolean) => {
    setLedEnabled(on)
    bridge()?.setJoystickLightEnabled(on ? 1 : 0)
  }, [])
  const handleLedColor = useCallback(
    (argb: number) => {
      setLedColor(argb)
      bridge()?.setJoystickLightColor(argb)
      if (!ledEnabled) {
        setLedEnabled(true)
        bridge()?.setJoystickLightEnabled(1)
      }
    },
    [ledEnabled],
  )
  const handleVolTop = useCallback((v: number[]) => {
    setVTop(v)
    bridge()?.setTopVolume(Math.round((v[0] * 15) / 100))
  }, [])
  const handleVolBot = useCallback((v: number[]) => {
    setVBot(v)
    bridge()?.setBottomVolume(Math.round((v[0] * 15) / 100))
  }, [])
  const handleVolBoth = useCallback((v: number[]) => {
    setVBoth(v)
    setVTop(v)
    setVBot(v)
    const nat = Math.round((v[0] * 15) / 100)
    bridge()?.setTopVolume(nat)
    bridge()?.setBottomVolume(nat)
  }, [])
  const handleBriTop = useCallback((v: number[]) => {
    setBTop(v)
    bridge()?.setTopBrightness(Math.round((v[0] * 255) / 100))
  }, [])
  const handleBriBot = useCallback((v: number[]) => {
    setBBot(v)
    bridge()?.setBottomBrightness(v[0])
  }, [])
  const handleBriBoth = useCallback((v: number[]) => {
    setBBoth(v)
    setBTop(v)
    setBBot(v)
    bridge()?.setTopBrightness(Math.round((v[0] * 255) / 100))
    bridge()?.setBottomBrightness(v[0])
  }, [])
  const displayModes = [
    { id: 'dual', label: t('ui.dual'), top: true, bot: true },
    { id: 'top', label: t('ui.top'), top: true, bot: false },
    { id: 'bottom', label: t('ui.bottom'), top: false, bot: true },
  ]
  const stats = [
    { label: 'FPS', value: measuredFps, unit: '', style: { color: 'var(--chart-cpu)' } },
    {
      label: t('ui.cpuTemp'),
      value: String(cpuTemp),
      unit: '°C',
      style: { color: 'var(--chart-gpu)' },
    },
    { label: t('ui.fan'), value: `${fan}%`, unit: '', style: { color: 'var(--chart-ram)' } },
    {
      label: t('ui.battery'),
      value: String(battery.level),
      unit: '%',
      style: { color: 'var(--chart-power)' },
    },
  ]

  return (
    <div
      className="w-screen h-screen bg-background flex flex-col overflow-hidden"
      style={{ paddingTop: statusBarInset }}
    >
      <div className="flex-1 flex flex-col overflow-hidden">
        {/* The status bar already shows the time and the battery. */}
        {statusBarInset === 0 && (
          <div className="flex items-center justify-between px-4 h-12 border-b border-border shrink-0">
            <span className="text-base font-semibold font-mono text-foreground">{time}</span>
            <div className="flex items-center gap-2 text-base font-mono text-muted-foreground">
              <HugeiconsIcon icon={BatteryCharging01Icon} size={24} color="currentColor" />
              <span>{battery.level > 0 ? `${battery.level}%` : '—'}</span>
            </div>
          </div>
        )}

        <Tabs
          value={activeTab}
          onValueChange={setActiveTab}
          className="flex-1 flex flex-col overflow-hidden"
        >
          <div className="flex items-center gap-1 px-4 border-b border-border shrink-0">
            <TabsList variant="line" className="h-12 p-0 gap-1 w-full justify-start bg-transparent">
              <TabsTrigger value="hw">
                <HugeiconsIcon icon={CpuIcon} size={24} color="currentColor" />
                {t('ui.tabGames')}
              </TabsTrigger>
              <TabsTrigger value="ctrl">
                <HugeiconsIcon icon={ChangeScreenModeIcon} size={24} color="currentColor" />
                {t('ui.tabScreen')}
              </TabsTrigger>
              <TabsTrigger value="packs">
                <HugeiconsIcon icon={PackageIcon} size={24} color="currentColor" />
                {t('pack.tab')}
              </TabsTrigger>
            </TabsList>
          </div>

          {/* ── Hardware & Games ── */}
          {/* No scroll anywhere in this dashboard (owner rule, 2026-12-16): the
              content is laid out to fit the panel, and the ring row takes the height
              it is given instead of forcing a square as tall as its column. */}
          <TabsContent
            value="hw"
            className="flex-1 min-h-0 overflow-hidden p-4 pt-2 flex flex-col gap-1"
          >
            <div className="flex flex-col gap-1">
              <SectionTitle>{t('ui.hardware')}</SectionTitle>
              <div className="flex gap-2 w-full h-[130px] shrink-0">
                {rings.map((r) => (
                  <RingCard key={r.label} {...r} />
                ))}
              </div>
            </div>
            <div className="h-2 shrink-0" />
            <div className="flex-1 flex flex-col gap-1">
              <SectionTitle>{t('ui.stats')}</SectionTitle>
              <div className="flex justify-between">
                {stats.map((s) => (
                  <div key={s.label}>
                    <p className="text-xs font-mono text-muted-foreground mb-0.5">{s.label}</p>
                    <p className="text-base font-bold font-mono" style={s.style}>
                      {s.value}
                      <span className="text-xs font-normal text-muted-foreground"> {s.unit}</span>
                    </p>
                  </div>
                ))}
              </div>
            </div>
            <div className="h-2 shrink-0" />
            <div className="grid grid-cols-2 gap-2">
              <div className="flex flex-col gap-1">
                <SectionTitle>{t('ui.keyMapping')}</SectionTitle>
                <Button
                  variant="outline"
                  className="w-full h-12 text-base"
                  onClick={() => {
                    if (foregroundPkg) bridge()?.showTopOverlay(foregroundPkg)
                  }}
                  disabled={!foregroundPkg}
                >
                  {foregroundPkg ? t('ui.editMapping') : t('ui.noApp')}
                </Button>
              </div>
              <div className="flex flex-col gap-1">
                <SectionTitle>{t('ui.controllerStyle')}</SectionTitle>
                <ToggleGroup className="w-full" value={[ctrl]} onValueChange={handleCtrlChange}>
                  <ToggleGroupItem
                    value="nintendo"
                    data-controller="nintendo"
                    className="flex-1 h-12 flex flex-col items-center justify-center gap-0 py-1"
                    title="Nintendo"
                  >
                    <svg viewBox="0 0 30 30" width="22" height="22">
                      <circle cx="15" cy="5" r="4.5" fill="var(--glyph-nintendo)" />
                      <circle cx="25" cy="15" r="4.5" fill="var(--glyph-nintendo)" />
                      <circle cx="5" cy="15" r="4.5" fill="var(--glyph-nintendo)" />
                      <circle cx="15" cy="25" r="4.5" fill="var(--glyph-nintendo)" />
                    </svg>
                  </ToggleGroupItem>
                  <ToggleGroupItem
                    value="xbox"
                    data-controller="xbox"
                    className="flex-1 h-12 flex flex-col items-center justify-center gap-0 py-1"
                    title="Xbox"
                  >
                    <svg viewBox="0 0 30 30" width="22" height="22">
                      <circle cx="15" cy="5" r="4.5" fill="var(--glyph-xbox)" />
                      <circle cx="25" cy="15" r="4.5" fill="var(--glyph-xbox)" />
                      <circle cx="5" cy="15" r="4.5" fill="var(--glyph-xbox)" />
                      <circle cx="15" cy="25" r="4.5" fill="var(--glyph-xbox)" />
                    </svg>
                  </ToggleGroupItem>
                  <ToggleGroupItem
                    value="mouse"
                    className="flex-1 h-12 flex flex-col items-center justify-center gap-0 py-1"
                    title={t('ui.mouse')}
                  >
                    <svg viewBox="0 0 20 28" width="16" height="22">
                      <rect
                        x="2"
                        y="6"
                        width="16"
                        height="20"
                        rx="8"
                        fill="none"
                        stroke="currentColor"
                        strokeWidth="1.8"
                      />
                      <line
                        x1="10"
                        y1="6"
                        x2="10"
                        y2="14"
                        stroke="currentColor"
                        strokeWidth="1.4"
                      />
                      <line
                        x1="2"
                        y1="14"
                        x2="18"
                        y2="14"
                        stroke="currentColor"
                        strokeWidth="1.4"
                      />
                      <rect x="8.5" y="7.5" width="3" height="5" rx="1.5" fill="currentColor" />
                    </svg>
                  </ToggleGroupItem>
                </ToggleGroup>
              </div>
              <div className="flex-1 flex flex-col gap-1">
                <SectionTitle>{t('ui.triggerMode')}</SectionTitle>
                <ToggleGroup className="w-full" value={[trig]} onValueChange={handleTrigChange}>
                  <ToggleGroupItem value="normal" className="flex-1 text-sm h-12">
                    {t('ui.normal')}
                  </ToggleGroupItem>
                  <ToggleGroupItem value="arrow" className="flex-1 text-sm h-12">
                    {t('ui.arrow')}
                  </ToggleGroupItem>
                </ToggleGroup>
              </div>
              <div className="flex-1 flex flex-col gap-1">
                <SectionTitle>FPS</SectionTitle>
                <ToggleGroup className="w-full" value={[fps]} onValueChange={handleFpsChange}>
                  <ToggleGroupItem value="60Hz" className="flex-1 text-sm h-12">
                    60Hz
                  </ToggleGroupItem>
                  <ToggleGroupItem value="120Hz" className="flex-1 text-sm h-12">
                    120Hz
                  </ToggleGroupItem>
                </ToggleGroup>
              </div>
            </div>
          </TabsContent>

          {/* ── Screen & Quick ── */}
          {/* No scroll (owner rule 2026-12-16): the whole tab is laid out to fit the
              panel, with 48 dp controls and a tighter vertical rhythm. */}
          <TabsContent
            value="ctrl"
            className="flex-1 min-h-0 overflow-hidden p-4 pt-2 flex flex-col gap-1"
          >
            <div className="flex-1 flex flex-col gap-1">
              <SectionTitle>{t('ui.displayMode')}</SectionTitle>
              <div className="grid grid-cols-3 gap-2">
                {displayModes.map((m) => (
                  // Settings marks a chosen tile with a tonal fill, not with a ring.
                  // A Display Mode tile is a control: 48 dp like every other
                  // one. Sized by its own padding alone it measured 44 dp on the
                  // console (156ea02), the only control under the minimum.
                  <Card
                    key={m.id}
                    size="sm"
                    className={
                      'h-12 cursor-pointer transition-colors' +
                      (display === m.id ? ' bg-secondary-container text-secondary-foreground' : '')
                    }
                    onClick={() => handleDisplayChange(m.id)}
                    onTouchEnd={(e) => {
                      e.preventDefault()
                      handleDisplayChange(m.id)
                    }}
                  >
                    <CardContent className="flex h-full flex-row items-center justify-center gap-2 py-0">
                      <div className="flex flex-col items-center">
                        <div
                          className={`h-3 w-7 rounded border border-border ${m.top ? 'bg-primary' : 'bg-muted'}`}
                        />
                        <div
                          className={`h-2 w-5 rounded border border-border ${m.bot ? 'bg-primary' : 'bg-muted'}`}
                        />
                      </div>
                      <span className="text-xs font-mono text-foreground">{m.label}</span>
                    </CardContent>
                  </Card>
                ))}
              </div>
            </div>
            <div className="flex-1 grid grid-cols-2 gap-2">
              {/* Three 48 dp slider rows with no gap of their own: the touch
                  targets stay 48 dp and the group keeps the height Settings gives it. */}
              <div className="flex flex-col">
                <SectionTitle>{t('ui.volume')}</SectionTitle>
                <SliderRow label={t('ui.both')} value={vBoth} onChange={handleVolBoth} />
                <SliderRow label={t('ui.top')} value={vTop} onChange={handleVolTop} />
                <SliderRow label={t('ui.bottom')} value={vBot} onChange={handleVolBot} />
              </div>
              <div className="flex flex-col">
                <SectionTitle>{t('ui.brightness')}</SectionTitle>
                <SliderRow label={t('ui.both')} value={bBoth} onChange={handleBriBoth} />
                <SliderRow label={t('ui.top')} value={bTop} onChange={handleBriTop} />
                <SliderRow label={t('ui.bottom')} value={bBot} onChange={handleBriBot} />
              </div>
            </div>
            <div className="grid grid-cols-2 gap-x-2 gap-y-1">
              <div className="flex flex-col">
                <SectionTitle>{t('ui.focusLock')}</SectionTitle>
                <ToggleGroup className="w-full" value={[focus]} onValueChange={handleFocusChange}>
                  <ToggleGroupItem value="auto" className="flex-1 text-sm h-12">
                    {t('ui.auto')}
                  </ToggleGroupItem>
                  <ToggleGroupItem value="top" className="flex-1 text-sm h-12">
                    {t('ui.top')}
                  </ToggleGroupItem>
                  <ToggleGroupItem value="bottom" className="flex-1 text-sm h-12">
                    {t('ui.bottomShort')}
                  </ToggleGroupItem>
                </ToggleGroup>
              </div>
              <div className="flex flex-col gap-1">
                <SectionTitle>{t('ui.ambientLight')}</SectionTitle>
                <Button variant="outline" className="w-full h-12 text-base" onClick={handleLedOpen}>
                  <HugeiconsIcon icon={BulbIcon} size={18} color="currentColor" />
                  {t('ui.ledSettings')}
                </Button>
              </div>
              <div className="flex flex-col gap-1">
                <SectionTitle>{t('ui.buttonMode')}</SectionTitle>
                <ToggleGroup
                  className="w-full"
                  value={[buttons]}
                  onValueChange={handleButtonsChange}
                >
                  <ToggleGroupItem value="android" className="flex-1 text-sm h-12">
                    Android
                  </ToggleGroupItem>
                  <ToggleGroupItem value="screens" className="flex-1 text-sm h-12">
                    {t('ui.perScreen')}
                  </ToggleGroupItem>
                </ToggleGroup>
              </div>
              <div className="flex flex-col gap-1">
                <SectionTitle>{t('ui.theme')}</SectionTitle>
                <ToggleGroup className="w-full" value={[theme]} onValueChange={handleThemeChange}>
                  <ToggleGroupItem value="dark" className="flex-1 text-sm h-12">
                    {t('ui.dark')}
                  </ToggleGroupItem>
                  <ToggleGroupItem value="light" className="flex-1 text-sm h-12">
                    {t('ui.light')}
                  </ToggleGroupItem>
                  <ToggleGroupItem value="system" className="flex-1 text-sm h-12">
                    {t('ui.auto')}
                  </ToggleGroupItem>
                </ToggleGroup>
              </div>
            </div>
          </TabsContent>

          {/* ── Config packs ── */}
          <TabsContent value="packs" className="flex-1 overflow-hidden">
            <ConfigPacksView />
          </TabsContent>
        </Tabs>
      </div>

      {/* LED panel — bottom sheet overlay */}
      {ledOpen && (
        <div
          className="fixed inset-0 z-50 flex flex-col justify-end"
          style={{
            background: 'color-mix(in srgb, var(--md-scrim) 60%, transparent)',
            paddingTop: statusBarInset,
          }}
          onClick={(e) => {
            if (e.target === e.currentTarget) setLedOpen(false)
          }}
        >
          <div className="bg-background rounded-t-[28px] p-4 flex flex-col gap-3">
            <div className="flex items-center justify-between">
              <SectionTitle>{t('ui.ambientLight')}</SectionTitle>
              <button
                className="flex size-12 items-center justify-center text-muted-foreground text-xl leading-none"
                onClick={() => setLedOpen(false)}
                aria-label={t('ui.close')}
              >
                &times;
              </button>
            </div>
            <div className="flex gap-1">
              <Button
                variant={ledEnabled ? 'default' : 'outline'}
                className="flex-1 h-12 text-base"
                onClick={() => handleLedEnabled(true)}
              >
                {t('ui.on')}
              </Button>
              <Button
                variant={!ledEnabled ? 'default' : 'outline'}
                className="flex-1 h-12 text-base"
                onClick={() => handleLedEnabled(false)}
              >
                {t('ui.off')}
              </Button>
            </div>
            <div className="grid grid-cols-9 gap-2">
              {LED_PRESETS.map((p) => (
                <button
                  key={p.label}
                  aria-label={p.label}
                  onClick={() => handleLedColor(p.argb)}
                  style={{
                    background: argbCss(p.argb),
                    outline:
                      ledColor === p.argb
                        ? '2px solid var(--md-on-surface)'
                        : '2px solid transparent',
                    outlineOffset: '2px',
                  }}
                  className="w-full aspect-square rounded-full"
                />
              ))}
            </div>
          </div>
        </div>
      )}
    </div>
  )
}

// ── Root — dispatch between normal app and top-screen overlay ─────────────────

export default function App() {
  const params = new URLSearchParams(window.location.search)
  if (params.get('mode') === 'mapping') {
    return <MappingCanvas pkg={params.get('pkg') ?? ''} />
  }
  return <MainApp />
}
