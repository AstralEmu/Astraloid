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
  isNightMode?: () => boolean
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
//
// In System mode the platform's own resolved night bit answers, not the
// WebView media query: this window is created from the assistant service,
// whose theme is not the system DayNight one, so prefers-color-scheme reported
// "light" while Android was dark and the whole panel went white on a black
// system (console 156ea02, owner report 2026-12-16). The media query stays as
// the fallback for a page opened without the bridge (host preview).
export function applyColorScheme(mode = bridge()?.getThemeMode?.() ?? 0): void {
  if (typeof document === 'undefined') return
  const fromPlatform = bridge()?.isNightMode?.()
  const fromWebView =
    typeof window !== 'undefined' &&
    typeof window.matchMedia === 'function' &&
    window.matchMedia('(prefers-color-scheme: dark)').matches
  const systemDark = typeof fromPlatform === 'boolean' ? fromPlatform : fromWebView
  const dark = mode === 1 || (mode === 0 && systemDark)
  document.documentElement.classList.toggle('dark', dark)
}

export function initSystemTheme(): void {
  applySystemPalette()
  applyColorScheme()
  // The overlays call this when the platform configuration changes, so an open
  // panel follows a theme change without being closed and reopened.
  ;(window as unknown as { __thorTheme?: () => void }).__thorTheme = () => {
    applySystemPalette()
    applyColorScheme()
  }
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
