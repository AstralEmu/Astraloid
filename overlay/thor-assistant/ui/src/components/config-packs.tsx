// SPDX-License-Identifier: MPL-2.0
// Config pack tab (tk-98547f, tk-99f2e6, tk-e94ce2): one compact row per app that
// has a pack (the pack id is the Android package id): app icon, name and an
// action icon. A downloaded (linked) pack sits on top with the unlink icon, the
// others show the download icon. Auto updates only the downloaded packs. A
// linked pack waiting for review opens the read-only report of the three-way
// merge, per file: lines kept, updated, added; no line is chosen by hand.
// Colours come from the Material You palette of the system, with the theme
// tokens of index.css as the fallback.

import { useCallback, useEffect, useState, type CSSProperties } from 'react'
import { HugeiconsIcon } from '@hugeicons/react'
import {
  Cancel01Icon,
  CheckmarkCircle02Icon,
  Download01Icon,
  RefreshIcon,
  UnlinkIcon,
} from '@hugeicons/core-free-icons'
import { Button } from '@/components/ui/button'
import { t, tFile } from '@/lib/i18n'

type PackFile = {
  dest: string
  status: string
  kept: number
  updated: number
  added: number
}

type PackStatus = {
  id: string
  repo: string
  version: string
  tag: string
  state: string
  linked: boolean
  label: string
  icon: string
  error: string
  files: number
  changes: number
}

type PackDetail = {
  id: string
  version: string
  tag: string
  state: string
  error: string
  auto: boolean
  files: PackFile[]
}

const bridge = () => window.ThorBridge

// Material You tones handed over by the app (system accent and neutral
// palettes), turned into CSS variables. Without the bridge the theme tokens
// of index.css apply through the var() fallbacks.
type Palette = Record<string, Record<string, string>>

function readPalette(): Palette {
  try {
    return JSON.parse(bridge()?.getSystemPalette?.() ?? '{}') as Palette
  } catch {
    return {}
  }
}

function usePalette(): CSSProperties {
  const [palette] = useState(readPalette)
  const [dark, setDark] = useState(() => document.documentElement.classList.contains('dark'))
  useEffect(() => {
    const root = document.documentElement
    const observer = new MutationObserver(() => setDark(root.classList.contains('dark')))
    observer.observe(root, { attributes: true, attributeFilter: ['class'] })
    return () => observer.disconnect()
  }, [])
  const tone = (name: string, n: number) => palette[`system_${name}`]?.[String(n)]
  const pick = dark
    ? {
        row: tone('neutral1', 800),
        text: tone('neutral1', 100),
        muted: tone('neutral2', 300),
        accent: tone('accent1', 200),
        onAccent: tone('accent1', 900),
        linked: tone('accent1', 700),
        onLinked: tone('accent1', 100),
      }
    : {
        row: tone('neutral1', 100),
        text: tone('neutral1', 900),
        muted: tone('neutral2', 700),
        accent: tone('accent1', 600),
        onAccent: tone('accent1', 0),
        linked: tone('accent1', 200),
        onLinked: tone('accent1', 900),
      }
  const vars: Record<string, string> = {}
  if (pick.row) vars['--pack-row'] = pick.row
  if (pick.text) vars['--pack-text'] = pick.text
  if (pick.muted) vars['--pack-muted'] = pick.muted
  if (pick.accent) vars['--pack-accent'] = pick.accent
  if (pick.onAccent) vars['--pack-on-accent'] = pick.onAccent
  if (pick.linked) vars['--pack-linked'] = pick.linked
  if (pick.onLinked) vars['--pack-on-linked'] = pick.onLinked
  return vars as CSSProperties
}

function readStatus(): PackStatus[] {
  try {
    return JSON.parse(bridge()?.getConfigPacks() ?? '[]') as PackStatus[]
  } catch {
    return []
  }
}

function readDetail(id: string): PackDetail | null {
  try {
    return JSON.parse(bridge()?.getConfigPack(id) ?? 'null') as PackDetail | null
  } catch {
    return null
  }
}

export default function ConfigPacksView() {
  const [list, setList] = useState<PackStatus[]>(readStatus)
  const [open, setOpen] = useState<string | null>(null)
  const [detail, setDetail] = useState<PackDetail | null>(null)
  const palette = usePalette()
  const [auto, setAuto] = useState(() => bridge()?.getConfigPackAuto() ?? true)

  const load = useCallback(() => {
    setList(readStatus())
    if (open) setDetail(readDetail(open))
  }, [open])

  useEffect(() => {
    load()
  }, [load])

  // A check runs in the service; the panel follows it until every pack settled.
  useEffect(() => {
    if (!list.some((p) => p.state === 'checking')) return
    const timer = setInterval(load, 1200)
    return () => clearInterval(timer)
  }, [list, load])

  const show = (id: string) => {
    setOpen(id)
    setDetail(readDetail(id))
  }

  const applyAll = () => {
    if (!open) return
    bridge()?.applyConfigPack(open)
    setOpen(null)
    setDetail(null)
    setList(readStatus())
  }

  const denyAll = () => {
    if (!open) return
    bridge()?.denyConfigPack(open)
    setOpen(null)
    setDetail(null)
    setList(readStatus())
  }

  if (open && detail) {
    const pending = detail.state === 'pending'
    return (
      <div className="flex h-full flex-col gap-2 overflow-hidden p-3">
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0">
            <p className="truncate text-xl font-semibold text-foreground">{detail.id}</p>
            <p className="text-sm font-mono text-muted-foreground">
              {detail.version} ({detail.tag})
            </p>
          </div>
          <div className="flex shrink-0 gap-1">
            <Button
              variant="ghost"
              size="icon"
              className="size-16"
              aria-label={t('pack.applyAll')}
              title={t('pack.applyAll')}
              disabled={!pending}
              onClick={applyAll}
            >
              <HugeiconsIcon icon={CheckmarkCircle02Icon} size={30} color="currentColor" />
            </Button>
            <Button
              variant="ghost"
              size="icon"
              className="size-16"
              aria-label={t('pack.denyAll')}
              title={t('pack.denyAll')}
              disabled={!pending}
              onClick={denyAll}
            >
              <HugeiconsIcon icon={Cancel01Icon} size={30} color="currentColor" />
            </Button>
          </div>
        </div>
        <div className="flex-1 overflow-y-auto">
          {detail.files.length === 0 && (
            <p className="text-lg text-muted-foreground">{t('pack.empty')}</p>
          )}
          {detail.files.map((file) => (
            <div key={file.dest} className="mb-3 rounded-xl border border-border p-3">
              <p className="truncate text-sm font-mono text-muted-foreground">{file.dest}</p>
              <p className="text-base text-foreground">{tFile(file.status)}</p>
              <p className="flex gap-3 text-sm font-mono">
                <span className="text-foreground">
                  {file.kept} {t('pack.kept')}
                </span>
                <span className="text-pack-del">
                  {file.updated} {t('pack.updated')}
                </span>
                <span className="text-pack-add">
                  {file.added} {t('pack.added')}
                </span>
              </p>
            </div>
          ))}
        </div>
        <p className="text-sm text-muted-foreground">{t('pack.limit')}</p>
        <Button variant="outline" size="sm" className="h-16 text-lg" onClick={() => setOpen(null)}>
          {t('pack.close')}
        </Button>
      </div>
    )
  }

  const checking = list.some((p) => p.state === 'checking')
  const ordered = [...list].sort((a, b) => Number(b.linked) - Number(a.linked))

  const tap = (pack: PackStatus) => {
    if (!pack.id || pack.state === 'checking') return
    if (!pack.linked) bridge()?.downloadConfigPack(pack.id)
    else if (pack.state === 'pending') show(pack.id)
    else bridge()?.unlinkConfigPack(pack.id)
    setList(readStatus())
  }

  return (
    <div className="flex h-full flex-col gap-2 overflow-hidden p-2" style={palette}>
      <div className="flex items-center justify-between gap-3">
        <p className="truncate text-2xl font-semibold text-foreground">{t('pack.title')}</p>
        <div className="flex shrink-0 items-center gap-3">
          <Button
            size="sm"
            className={
              'h-16 px-6 text-lg ' +
              (auto
                ? 'rounded-full bg-[var(--pack-accent,var(--primary))] text-[var(--pack-on-accent,var(--primary-foreground))] hover:bg-[var(--pack-accent,var(--primary))]'
                : 'rounded-full bg-[var(--pack-row,var(--muted))] text-[var(--pack-muted,var(--muted-foreground))] hover:bg-[var(--pack-row,var(--muted))]')
            }
            aria-pressed={auto}
            aria-label={t('pack.auto')}
            title={t('pack.auto')}
            onClick={() => {
              setAuto(!auto)
              bridge()?.setConfigPackAuto(!auto)
            }}
          >
            {t('pack.auto')}
            <HugeiconsIcon icon={Download01Icon} size={22} color="currentColor" />
          </Button>
          <Button
            size="icon"
            className="size-16 rounded-full bg-[var(--pack-accent,var(--primary))] text-[var(--pack-on-accent,var(--primary-foreground))] hover:bg-[var(--pack-accent,var(--primary))]"
            aria-label={t('pack.refresh')}
            title={t('pack.refresh')}
            disabled={checking}
            onClick={() => {
              bridge()?.refreshConfigPacks()
              setList(readStatus())
            }}
          >
            <HugeiconsIcon icon={RefreshIcon} size={30} color="currentColor" />
          </Button>
        </div>
      </div>
      <div className="flex flex-1 flex-col gap-2 overflow-y-auto">
        {list.length === 0 && <p className="text-lg text-muted-foreground">{t('pack.empty')}</p>}
        {ordered.map((pack) => {
          const busy = pack.state === 'checking'
          const label = pack.label || pack.id
          return (
            <button
              key={pack.id || pack.error}
              type="button"
              disabled={busy || !pack.id}
              onClick={() => tap(pack)}
              aria-label={
                pack.id
                  ? `${label}: ${pack.linked ? t('pack.unlink') : t('pack.download')}`
                  : undefined
              }
              className={
                'flex h-18 w-full shrink-0 items-center gap-3 rounded-xl px-4 text-left text-lg transition-colors active:brightness-90 disabled:opacity-60 ' +
                (pack.linked
                  ? 'bg-[var(--pack-linked,var(--accent))] text-[var(--pack-on-linked,var(--accent-foreground))]'
                  : 'bg-[var(--pack-row,var(--muted))] text-[var(--pack-text,var(--foreground))]')
              }
            >
              {label &&
                (pack.icon ? (
                  <img
                    src={`data:image/png;base64,${pack.icon}`}
                    alt=""
                    className="size-11 shrink-0 rounded-lg"
                  />
                ) : (
                  <span className="flex size-11 shrink-0 items-center justify-center rounded-lg bg-[var(--pack-accent,var(--primary))] text-xl font-semibold text-[var(--pack-on-accent,var(--primary-foreground))]">
                    {label.slice(0, 1).toUpperCase()}
                  </span>
                ))}
              <span className="min-w-0 flex-1 truncate font-medium">{label}</span>
              {pack.error && (
                <span className="max-w-[40%] truncate text-base text-destructive" role="alert">
                  {pack.error}
                </span>
              )}
              {pack.state === 'pending' && (
                <span className="rounded-full bg-[var(--pack-accent,var(--primary))] px-3 py-1 text-base text-[var(--pack-on-accent,var(--primary-foreground))]">
                  {t('pack.review')}
                </span>
              )}
              {pack.id && (
                <span
                  className={
                    pack.linked
                      ? 'text-[var(--pack-accent,var(--primary))]'
                      : 'text-[var(--pack-muted,var(--muted-foreground))]'
                  }
                >
                  <HugeiconsIcon
                    icon={pack.linked ? UnlinkIcon : Download01Icon}
                    size={28}
                    color="currentColor"
                  />
                </span>
              )}
            </button>
          )
        })}
      </div>
    </div>
  )
}
