import type React from 'react'
import { t } from '@/lib/i18n'

// Keyboard / mouse mapping view for the Keys tab.
//
// The target vocabulary is the original app's own: its built-in "Mouse" profile
// (global_mouse_mode_config.json) describes the mouse half exactly —
//   "Left joystick: move the pointer. Right joystick: mouse wheel.
//    A/B/X: Click/Back/middle mouse button. L1/R1: back/forward button."
// and TouchMapping.apk carries the KBD_* / MOUSE_* enum that this file mirrors.
// Linux key codes below match those names one for one.

export type KbdKey = { l: string; c: number; w?: number; gapBefore?: number }

// Main block is exactly 15 units wide, so the rows line up.
export const KBD_ROWS: KbdKey[][] = [
  [
    { l: 'Esc', c: 1 },
    { l: 'F1', c: 59, gapBefore: 1 },
    { l: 'F2', c: 60 },
    { l: 'F3', c: 61 },
    { l: 'F4', c: 62 },
    { l: 'F5', c: 63, gapBefore: 0.5 },
    { l: 'F6', c: 64 },
    { l: 'F7', c: 65 },
    { l: 'F8', c: 66 },
    { l: 'F9', c: 67, gapBefore: 0.5 },
    { l: 'F10', c: 68 },
    { l: 'F11', c: 87 },
    { l: 'F12', c: 88 },
  ],
  [
    { l: '`', c: 41 },
    { l: '1', c: 2 },
    { l: '2', c: 3 },
    { l: '3', c: 4 },
    { l: '4', c: 5 },
    { l: '5', c: 6 },
    { l: '6', c: 7 },
    { l: '7', c: 8 },
    { l: '8', c: 9 },
    { l: '9', c: 10 },
    { l: '0', c: 11 },
    { l: '-', c: 12 },
    { l: '=', c: 13 },
    { l: 'Backspace', c: 14, w: 2 },
  ],
  [
    { l: 'Tab', c: 15, w: 1.5 },
    { l: 'Q', c: 16 },
    { l: 'W', c: 17 },
    { l: 'E', c: 18 },
    { l: 'R', c: 19 },
    { l: 'T', c: 20 },
    { l: 'Y', c: 21 },
    { l: 'U', c: 22 },
    { l: 'I', c: 23 },
    { l: 'O', c: 24 },
    { l: 'P', c: 25 },
    { l: '[', c: 26 },
    { l: ']', c: 27 },
    { l: '\\', c: 43, w: 1.5 },
  ],
  [
    { l: 'Caps', c: 58, w: 1.75 },
    { l: 'A', c: 30 },
    { l: 'S', c: 31 },
    { l: 'D', c: 32 },
    { l: 'F', c: 33 },
    { l: 'G', c: 34 },
    { l: 'H', c: 35 },
    { l: 'J', c: 36 },
    { l: 'K', c: 37 },
    { l: 'L', c: 38 },
    { l: ';', c: 39 },
    { l: "'", c: 40 },
    { l: 'Enter', c: 28, w: 2.25 },
  ],
  [
    { l: 'Shift', c: 42, w: 2.25 },
    { l: 'Z', c: 44 },
    { l: 'X', c: 45 },
    { l: 'C', c: 46 },
    { l: 'V', c: 47 },
    { l: 'B', c: 48 },
    { l: 'N', c: 49 },
    { l: 'M', c: 50 },
    { l: ',', c: 51 },
    { l: '.', c: 52 },
    { l: '/', c: 53 },
    { l: 'Shift', c: 54, w: 2.75 },
  ],
  [
    { l: 'Ctrl', c: 29, w: 1.5 },
    { l: 'Alt', c: 56, w: 1.5 },
    { l: '', c: 57, w: 9 },
    { l: 'Alt', c: 100, w: 1.5 },
    { l: 'Ctrl', c: 97, w: 1.5 },
  ],
]

// Right-hand clusters, laid out as their own absolute grid beside the main block.
export const NAV_ROWS: KbdKey[][] = [
  [
    { l: 'Ins', c: 110 },
    { l: 'Home', c: 102 },
    { l: 'PgUp', c: 104 },
  ],
  [
    { l: 'Del', c: 111 },
    { l: 'End', c: 107 },
    { l: 'PgDn', c: 109 },
  ],
]

export const ARROW_ROWS: KbdKey[][] = [
  [{ l: '↑', c: 103, gapBefore: 1 }],
  [
    { l: '←', c: 105 },
    { l: '↓', c: 108 },
    { l: '→', c: 106 },
  ],
]

export const NUMPAD_ROWS: KbdKey[][] = [
  [
    { l: 'Num', c: 69 },
    { l: '/', c: 98 },
    { l: '*', c: 55 },
    { l: '-', c: 74 },
  ],
  [
    { l: '7', c: 71 },
    { l: '8', c: 72 },
    { l: '9', c: 73 },
    { l: '+', c: 78 },
  ],
  [
    { l: '4', c: 75 },
    { l: '5', c: 76 },
    { l: '6', c: 77 },
  ],
  [
    { l: '1', c: 79 },
    { l: '2', c: 80 },
    { l: '3', c: 81 },
    { l: 'Enter', c: 96 },
  ],
  [
    { l: '0', c: 82, w: 2 },
    { l: '.', c: 83 },
  ],
]

export const TOP_KEYS: KbdKey[] = [
  { l: 'PrtSc', c: 99 },
  { l: 'ScrLk', c: 70 },
  { l: 'Pause', c: 119 },
]

// Flat code → label lookups, so a saved binding can be named without the view.
export const KBD_LABEL: Record<number, string> = (() => {
  const m: Record<number, string> = {}
  for (const rows of [KBD_ROWS, NAV_ROWS, ARROW_ROWS, NUMPAD_ROWS]) {
    for (const row of rows) for (const k of row) if (k.l) m[k.c] = k.l
  }
  for (const k of TOP_KEYS) m[k.c] = k.l
  m[57] = t('key.space')
  return m
})()

export const MOUSE_BTN_LABEL: Record<number, string> = {
  0x110: t('mouse.left'),
  0x111: t('mouse.right'),
  0x112: t('mouse.middle'),
  0x116: t('mouse.back'),
  0x115: t('mouse.forward'),
}

export const MOUSE_AXIS_LABEL: Record<number, string> = {
  0: `${t('mouse.pointer')} ↔`,
  1: `${t('mouse.pointer')} ↕`,
  8: t('mouse.wheel'),
}

// Physical sources for the keys tab. Buttons reuse the same codes the Touch and
// Remap tabs already ship, so a gamepad button keeps one identity everywhere.
export type AxisSource = { id: string; label: string; type: number; code: number }

// prettier-ignore
export const AXIS_SOURCES: AxisSource[] = [
  { id: 'lsx', label: 'LS ↔', type: 3, code: 0 },   // ABS_X
  { id: 'lsy', label: 'LS ↕', type: 3, code: 1 },   // ABS_Y
  { id: 'rsx', label: 'RS ↔', type: 3, code: 3 },   // ABS_RX
  { id: 'rsy', label: 'RS ↕', type: 3, code: 4 },   // ABS_RY
]

// Mouse axis targets (mode 'd' — fixed REL step per 16 ms tick while pressed,
// mode 'm' — analog axis mapped to REL scroll).
export const MOUSE_AXES = [
  { id: 'ml', label: `${t('mouse.pointer')} ←`, rel: 0, sens: -10, dead: 0, mode: 'd' },
  { id: 'mr', label: `${t('mouse.pointer')} →`, rel: 0, sens: 10, dead: 0, mode: 'd' },
  { id: 'mu', label: `${t('mouse.pointer')} ↑`, rel: 1, sens: -10, dead: 0, mode: 'd' },
  { id: 'md', label: `${t('mouse.pointer')} ↓`, rel: 1, sens: 10, dead: 0, mode: 'd' },
  { id: 'mwu', label: `${t('mouse.wheel')} ↑`, rel: 8, sens: 200, dead: 1, mode: 'm' },
  { id: 'mwd', label: `${t('mouse.wheel')} ↓`, rel: 8, sens: -200, dead: 1, mode: 'm' },
]

// Touch targets: a key is 48 dp TALL on both panels, the Material minimum, and
// 40 dp wide. 19 columns of 48 dp need 1056 dp and the mapping popup has 928: a
// square key cannot fit without a scrollbar, so the key takes the proportion of
// a system keyboard (Gboard keys are narrower than tall) and the drawing is fitted
// to the room left rather than clipped (FitBox in App.tsx, console 156ea02).
const UNIT = 40
const GAP = 2
const ROW_H = 48
const ROW_GAP = 4

// Height of the full keyboard view — used to match mouse view height exactly.
export const KBD_HEIGHT = 6 * ROW_H + 5 * ROW_GAP // 308px

function Row({
  keys,
  bound,
  onPick,
  armedId,
}: {
  keys: KbdKey[]
  bound: Record<string, string>
  onPick: (id: string) => void
  armedId: string | null
}) {
  return (
    <div className="flex" style={{ gap: GAP, height: ROW_H }}>
      {keys.map((k) => {
        const id = `k:${k.c}`
        const src = bound[id]
        const isArmed = armedId === id
        return (
          <div key={k.c} className="flex" style={{ gap: GAP }}>
            {k.gapBefore ? <div style={{ width: k.gapBefore * UNIT }} /> : null}
            <button
              onClick={() => onPick(id)}
              className="rounded-lg font-mono text-sm leading-none border transition-colors whitespace-nowrap"
              style={{
                /* A label never gets cut: the key is at least its share of the row
                   and grows when its text needs more room. */
                minWidth: (k.w ?? 1) * UNIT,
                paddingLeft: 6,
                paddingRight: 6,
                height: '100%',
                background: src
                  ? 'var(--kb-key-bound)'
                  : isArmed
                    ? 'var(--kb-key-armed)'
                    : 'var(--kb-key)',
                borderColor: isArmed ? 'var(--kb-key-armed-border)' : 'var(--kb-key-border)',
                color: src
                  ? 'var(--kb-key-bound-text)'
                  : isArmed
                    ? 'var(--kb-key-armed-text)'
                    : 'var(--kb-key-text)',
              }}
              title={src ? t('key.boundFrom', { source: src }) : k.l || t('key.space')}
            >
              {k.l || t('key.space')}
            </button>
          </div>
        )
      })}
    </div>
  )
}

export function KeyboardView({
  bound,
  onPick,
  armedId,
}: {
  bound: Record<string, string>
  onPick: (id: string) => void
  armedId: string | null
}) {
  const cluster = (rows: KbdKey[][]) => (
    <div className="flex flex-col" style={{ gap: ROW_GAP }}>
      {rows.map((r, i) => (
        <Row key={i} keys={r} bound={bound} onPick={onPick} armedId={armedId} />
      ))}
    </div>
  )

  return (
    <div className="flex flex-col" style={{ gap: ROW_GAP }}>
      <div className="flex" style={{ gap: GAP }}>
        <Row keys={KBD_ROWS[0]} bound={bound} onPick={onPick} armedId={armedId} />
        <div style={{ width: 8 }} />
        <Row keys={TOP_KEYS} bound={bound} onPick={onPick} armedId={armedId} />
      </div>
      <div className="flex" style={{ gap: 10 }}>
        {cluster(KBD_ROWS.slice(1))}
        {cluster(
          [...NAV_ROWS, [{ l: '', c: -1, w: 0 }], ...ARROW_ROWS].map((r) =>
            r.filter((k) => k.c !== -1),
          ),
        )}
        {cluster(NUMPAD_ROWS)}
      </div>
    </div>
  )
}

export function MouseView({
  bound,
  onPick,
  armedId,
}: {
  bound: Record<string, string>
  onPick: (id: string) => void
  armedId: string | null
}) {
  const fill = (id: string) => {
    if (armedId === id) return 'var(--kb-key-armed)'
    return bound[id] ? 'var(--kb-key-bound)' : 'var(--kb-key)'
  }
  const bord = (id: string) =>
    armedId === id ? 'var(--kb-key-armed-border)' : 'var(--kb-key-border)'
  const pn: React.CSSProperties = { pointerEvents: 'none' }
  const zn = (id: string): React.SVGProps<SVGElement> => ({
    onClick: () => onPick(id),
    style: { cursor: 'pointer' },
  })

  // Body: rect x=25 y=8 w=150 h=170 rx=65
  // Upper (y=8..105): left/right buttons + scroll wheel overlaid at centre
  // Lower (y=108..178): digital ← ↑ → / ↓ buttons
  return (
    <svg width="100%" height="100%" viewBox="0 0 200 185" preserveAspectRatio="xMidYMid meet">
      <defs>
        <clipPath id="mc">
          <rect x="25" y="8" width="150" height="170" rx="65" />
        </clipPath>
      </defs>

      {/* Body background */}
      <rect x="25" y="8" width="150" height="170" rx="65" fill="var(--kb-shell)" />

      {/* Left button fill */}
      <path
        d="M 25 73 A 65 65 0 0 1 90 8 L 100 8 L 100 105 L 25 105 Z"
        fill={fill('c:272')}
        {...(zn('c:272') as React.SVGProps<SVGPathElement>)}
      />
      {/* Right button fill */}
      <path
        d="M 175 73 A 65 65 0 0 0 110 8 L 100 8 L 100 105 L 175 105 Z"
        fill={fill('c:273')}
        {...(zn('c:273') as React.SVGProps<SVGPathElement>)}
      />

      {/* Scroll wheel — overlaid on centre, mwu (top) / mwd (bottom) */}
      <rect
        x="87"
        y="18"
        width="26"
        height="33"
        rx="10"
        fill={fill('m:mwu')}
        {...(zn('m:mwu') as React.SVGProps<SVGRectElement>)}
      />
      <rect
        x="87"
        y="53"
        width="26"
        height="33"
        rx="10"
        fill={fill('m:mwd')}
        {...(zn('m:mwd') as React.SVGProps<SVGRectElement>)}
      />

      {/* Direction row 1: ← ↑ → */}
      <rect
        x="27"
        y="112"
        width="44"
        height="27"
        rx="8"
        fill={fill('m:ml')}
        clipPath="url(#mc)"
        {...(zn('m:ml') as React.SVGProps<SVGRectElement>)}
      />
      <rect
        x="76"
        y="112"
        width="48"
        height="27"
        rx="8"
        fill={fill('m:mu')}
        clipPath="url(#mc)"
        {...(zn('m:mu') as React.SVGProps<SVGRectElement>)}
      />
      <rect
        x="129"
        y="112"
        width="44"
        height="27"
        rx="8"
        fill={fill('m:mr')}
        clipPath="url(#mc)"
        {...(zn('m:mr') as React.SVGProps<SVGRectElement>)}
      />
      {/* Direction row 2: ↓ */}
      <rect
        x="62"
        y="147"
        width="76"
        height="27"
        rx="8"
        fill={fill('m:md')}
        clipPath="url(#mc)"
        {...(zn('m:md') as React.SVGProps<SVGRectElement>)}
      />

      {/* ── Outlines (pointer-events:none) ── */}
      <rect
        x="25"
        y="8"
        width="150"
        height="170"
        rx="65"
        fill="none"
        stroke={bord('body')}
        strokeWidth="1.5"
        style={pn}
      />
      <path
        d="M 25 73 A 65 65 0 0 1 90 8 L 100 8 L 100 105 L 25 105 Z"
        fill="none"
        stroke={bord('c:272')}
        strokeWidth="1"
        style={pn}
      />
      <path
        d="M 175 73 A 65 65 0 0 0 110 8 L 100 8 L 100 105 L 175 105 Z"
        fill="none"
        stroke={bord('c:273')}
        strokeWidth="1"
        style={pn}
      />
      <line x1="100" y1="10" x2="100" y2="100" stroke={bord('body')} strokeWidth="1" style={pn} />
      <line x1="27" y1="105" x2="173" y2="105" stroke={bord('body')} strokeWidth="1" style={pn} />
      {/* Wheel outer enclosure + divider */}
      <rect
        x="87"
        y="18"
        width="26"
        height="68"
        rx="10"
        fill="none"
        stroke={bord('body')}
        strokeWidth="1"
        style={pn}
      />
      <line x1="87" y1="52" x2="113" y2="52" stroke={bord('body')} strokeWidth="1" style={pn} />
      <rect
        x="87"
        y="18"
        width="26"
        height="33"
        rx="10"
        fill="none"
        stroke={bord('m:mwu')}
        strokeWidth="1"
        style={pn}
      />
      <rect
        x="87"
        y="53"
        width="26"
        height="33"
        rx="10"
        fill="none"
        stroke={bord('m:mwd')}
        strokeWidth="1"
        style={pn}
      />
      <rect
        x="27"
        y="112"
        width="44"
        height="27"
        rx="8"
        fill="none"
        stroke={bord('m:ml')}
        strokeWidth="1"
        clipPath="url(#mc)"
        style={pn}
      />
      <rect
        x="76"
        y="112"
        width="48"
        height="27"
        rx="8"
        fill="none"
        stroke={bord('m:mu')}
        strokeWidth="1"
        clipPath="url(#mc)"
        style={pn}
      />
      <rect
        x="129"
        y="112"
        width="44"
        height="27"
        rx="8"
        fill="none"
        stroke={bord('m:mr')}
        strokeWidth="1"
        clipPath="url(#mc)"
        style={pn}
      />
      <rect
        x="62"
        y="147"
        width="76"
        height="27"
        rx="8"
        fill="none"
        stroke={bord('m:md')}
        strokeWidth="1"
        clipPath="url(#mc)"
        style={pn}
      />

      {/* Labels */}
      <text x="62" y="73" textAnchor="middle" fontSize="14" fill="var(--kb-text)" style={pn}>
        L
      </text>
      <text x="138" y="73" textAnchor="middle" fontSize="14" fill="var(--kb-text)" style={pn}>
        R
      </text>
      <text x="100" y="39" textAnchor="middle" fontSize="14" fill="var(--kb-text)" style={pn}>
        ↑
      </text>
      <text x="100" y="73" textAnchor="middle" fontSize="14" fill="var(--kb-text)" style={pn}>
        ↓
      </text>
      <text x="49" y="130" textAnchor="middle" fontSize="14" fill="var(--kb-text)" style={pn}>
        ←
      </text>
      <text x="100" y="130" textAnchor="middle" fontSize="14" fill="var(--kb-text)" style={pn}>
        ↑
      </text>
      <text x="151" y="130" textAnchor="middle" fontSize="14" fill="var(--kb-text)" style={pn}>
        →
      </text>
      <text x="100" y="166" textAnchor="middle" fontSize="14" fill="var(--kb-text)" style={pn}>
        ↓
      </text>
    </svg>
  )
}
