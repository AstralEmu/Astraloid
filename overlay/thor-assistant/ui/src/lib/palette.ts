// SPDX-License-Identifier: MPL-2.0
// The Android (Material You) palette and the light/dark class, applied at the
// document root before React renders. Every screen of the app (the main panel,
// the mapping overlay, the packs tab) then reads the same tokens as Settings:
// index.css maps --sys-<role>-light/dark to the shadcn variables and the
// drawing tokens.
//
// Roles are the resolved framework colours (system_surface_light,
// system_primary_dark, ...). The tone table (system_accent1_40, ...) cannot
// express M3 role tones such as surface 98 or primary 40: the framework only
// publishes the reference tones 0, 10, 50, 100..1000, and the role resources
// already carry the right tone for each of them.

import { useSyncExternalStore } from 'react'

type Role = { light?: string; dark?: string }
type Palette = { roles?: Record<string, Role> } & Record<string, unknown>
type Scheme = 'light' | 'dark'

type Bridge = {
  getSystemPalette?: () => string
  getThemeMode?: () => number
}

const bridge = (): Bridge | undefined =>
  (window as unknown as { ThorBridge?: Bridge } | undefined)?.ThorBridge

export function readSystemPalette(): Palette {
  try {
    return JSON.parse(bridge()?.getSystemPalette?.() ?? '{}') as Palette
  } catch {
    return {}
  }
}

/** Write the system roles as CSS variables; index.css picks the light or dark half. */
export function applySystemPalette(): void {
  if (typeof document === 'undefined') return
  const root = document.documentElement
  const palette = readSystemPalette()
  for (const [name, tones] of Object.entries(palette)) {
    if (name === 'roles' || !tones || typeof tones !== 'object') continue
    for (const [tone, value] of Object.entries(tones as Record<string, string>)) {
      if (typeof value === 'string') root.style.setProperty(`--sys-${name}-${tone}`, value)
    }
  }
  for (const [role, value] of Object.entries(palette.roles ?? {})) {
    if (value?.light) root.style.setProperty(`--sys-${role}-light`, value.light)
    if (value?.dark) root.style.setProperty(`--sys-${role}-dark`, value.dark)
  }
}

// The Theme control writes UiModeManager (0 system, 1 dark, 2 light).
export function applyColorScheme(mode = bridge()?.getThemeMode?.() ?? 0): void {
  if (typeof document === 'undefined') return
  const systemDark =
    typeof window !== 'undefined' &&
    typeof window.matchMedia === 'function' &&
    window.matchMedia('(prefers-color-scheme: dark)').matches
  const dark = mode === 1 || (mode === 0 && systemDark)
  document.documentElement.classList.toggle('dark', dark)
}

export function initSystemTheme(): void {
  applySystemPalette()
  applyColorScheme()
  if (typeof window !== 'undefined' && typeof window.matchMedia === 'function') {
    window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => {
      applyColorScheme()
    })
  }
}

let observer: MutationObserver | null = null
const listeners = new Set<() => void>()

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  if (!observer && typeof MutationObserver !== 'undefined') {
    observer = new MutationObserver(() => listeners.forEach((l) => l()))
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['class'] })
  }
  return () => {
    listeners.delete(listener)
    if (listeners.size === 0) {
      observer?.disconnect()
      observer = null
    }
  }
}

function snapshot(): Scheme {
  if (typeof document === 'undefined') return 'light'
  return document.documentElement.classList.contains('dark') ? 'dark' : 'light'
}

/** Re-render canvas drawings when the light/dark class changes. */
export function useColorScheme(): Scheme {
  return useSyncExternalStore(subscribe, snapshot, () => 'light')
}

/** Resolve a CSS custom property for canvas drawing (canvas cannot read var()). */
export function cssColor(name: string): string {
  if (typeof document === 'undefined') return ''
  return getComputedStyle(document.documentElement).getPropertyValue(name).trim()
}
