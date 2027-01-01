// SPDX-License-Identifier: MPL-2.0
// Config pack tab (tk-98547f, tk-99f2e6, tk-e94ce2): one compact row per app that
// has a pack (the pack id is the Android package id): app icon, name and an
// action icon. A downloaded (linked) pack sits on top with the unlink icon, the
// others show the download icon. Auto updates only the downloaded packs. A
// linked pack waiting for review opens the read-only report of the three-way
// merge, per file: lines kept, updated, added; no line is chosen by hand.
// Colours come from the Material You palette of the system, with the theme
// tokens of index.css as the fallback.

import { useCallback, useEffect, useState } from 'react'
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
import { pollDelay, retryOnOpen } from '@/lib/pack-sync'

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
  const [auto, setAuto] = useState(() => bridge()?.getConfigPackAuto() ?? true)

  const [loading, setLoading] = useState(() => bridge()?.isConfigPacksLoading() ?? false)
  const [failed, setFailed] = useState(() => bridge()?.isConfigPacksFailed?.() ?? false)

  const load = useCallback(() => {
    // Read the flag first: a pass ending between the two reads is polled once more.
    setLoading(bridge()?.isConfigPacksLoading() ?? false)
    setFailed(bridge()?.isConfigPacksFailed?.() ?? false)
    setList(readStatus())
    if (open) setDetail(readDetail(open))
  }, [open])

  useEffect(() => {
    load()
  }, [load])

  // The last pass failed and none runs (tk-211b50): opening the tab retries it,
  // ungated - a network that never validates needs this fallback.
  // The state is read again right after the request, so the polling below follows it.
  useEffect(() => {
    retryOnOpen(bridge(), load)
  }, [load])

  // A check runs in the service; the panel follows it until every pack settled.
  useEffect(() => {
    const delay = pollDelay({ loading, checking: list.some((p) => p.state === 'checking'), failed })
    if (delay === null) return
    const timer = setInterval(load, delay)
    return () => clearInterval(timer)
  }, [list, loading, failed, load])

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
      <div className="flex h-full flex-col gap-3 overflow-hidden p-4">
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0">
            <p className="truncate text-lg font-semibold text-foreground">{detail.id}</p>
            <p className="text-sm font-mono text-muted-foreground">
              {detail.version} ({detail.tag})
            </p>
          </div>
          <div className="flex shrink-0 gap-1">
            <Button
              variant="ghost"
              size="icon"
              className="size-12"
              aria-label={t('pack.applyAll')}
              title={t('pack.applyAll')}
              disabled={!pending}
              onClick={applyAll}
            >
              <HugeiconsIcon icon={CheckmarkCircle02Icon} size={24} color="currentColor" />
            </Button>
            <Button
              variant="ghost"
              size="icon"
              className="size-12"
              aria-label={t('pack.denyAll')}
              title={t('pack.denyAll')}
              disabled={!pending}
              onClick={denyAll}
            >
              <HugeiconsIcon icon={Cancel01Icon} size={24} color="currentColor" />
            </Button>
          </div>
        </div>
        <div className="flex-1 overflow-y-auto">
          {detail.files.length === 0 && (
            <p className="text-base text-muted-foreground">{t('pack.empty')}</p>
          )}
          {detail.files.map((file) => (
            <div key={file.dest} className="mb-3 rounded-2xl border border-border bg-card p-4">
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
        <Button
          variant="outline"
          size="sm"
          className="h-12 text-base"
          onClick={() => setOpen(null)}
        >
          {t('pack.close')}
        </Button>
      </div>
    )
  }

  const checking = loading || list.some((p) => p.state === 'checking')
  const ordered = [...list].sort((a, b) => Number(b.linked) - Number(a.linked))

  const tap = (pack: PackStatus) => {
    if (!pack.id || pack.state === 'checking') return
    if (!pack.linked) bridge()?.downloadConfigPack(pack.id)
    else if (pack.state === 'pending') show(pack.id)
    else bridge()?.unlinkConfigPack(pack.id)
    setList(readStatus())
  }

  return (
    <div className="flex h-full flex-col gap-2 overflow-hidden p-2">
      <div className="flex items-center justify-between gap-3">
        {/* Settings: a screen title is 22 sp, a list row title 16 sp. */}
        <p className="truncate text-xl font-semibold text-foreground">{t('pack.title')}</p>
        <div className="flex shrink-0 items-center gap-3">
          <Button
            size="sm"
            className={
              'h-12 px-4 text-base ' +
              (auto
                ? 'rounded-full bg-primary text-primary-foreground hover:bg-primary'
                : 'rounded-full bg-muted text-muted-foreground hover:bg-muted')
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
            <HugeiconsIcon icon={Download01Icon} size={24} color="currentColor" />
          </Button>
          <Button
            size="icon"
            className="size-12 rounded-full bg-primary text-primary-foreground hover:bg-primary"
            aria-label={t('pack.refresh')}
            title={t('pack.refresh')}
            disabled={checking}
            onClick={() => {
              bridge()?.refreshConfigPacks()
              load()
            }}
          >
            <HugeiconsIcon icon={RefreshIcon} size={24} color="currentColor" />
          </Button>
        </div>
      </div>
      {/* Settings groups its rows in one rounded card, 2 dp of the window between them. */}
      <div className="flex flex-1 flex-col gap-0.5 overflow-y-auto">
        {list.length === 0 && !checking && (
          <p className="flex flex-1 items-center justify-center px-3 text-center text-base text-muted-foreground">
            {t('pack.none')}
          </p>
        )}
        {ordered
          .filter((pack) => pack.id || pack.error)
          .map((pack) => {
            const busy = pack.state === 'checking'
            const label = pack.label || pack.id
            const source = !pack.id
            return (
              <button
                key={pack.id || pack.repo || pack.error || 'sources'}
                type="button"
                disabled={busy || !pack.id}
                onClick={() => tap(pack)}
                aria-label={
                  pack.id
                    ? `${label}: ${pack.linked ? t('pack.unlink') : t('pack.download')}`
                    : undefined
                }
                className={
                  'flex h-14 w-full shrink-0 items-center gap-3 px-3 text-left text-base first:rounded-t-[var(--radius)] last:rounded-b-[var(--radius)] transition-colors active:brightness-90 disabled:opacity-60 ' +
                  (pack.linked
                    ? 'bg-secondary text-secondary-foreground'
                    : 'bg-card text-card-foreground')
                }
              >
                {label &&
                  (pack.icon ? (
                    <img
                      src={`data:image/png;base64,${pack.icon}`}
                      alt=""
                      className="size-8 shrink-0 rounded-lg"
                    />
                  ) : (
                    <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-primary text-base font-semibold text-primary-foreground">
                      {label.slice(0, 1).toUpperCase()}
                    </span>
                  ))}
                {source ? (
                  <span className="min-w-0 flex-1 truncate text-destructive" role="alert">
                    {pack.repo ? pack.repo + ': ' + pack.error : pack.error}
                  </span>
                ) : (
                  <span className="min-w-0 flex-1 truncate font-medium">{label}</span>
                )}
                {!source && pack.error && (
                  <span
                    className="shrink-0 text-base text-destructive"
                    role="alert"
                    title={pack.error}
                  >
                    {t('pack.error')}
                  </span>
                )}
                {pack.state === 'pending' && (
                  <span className="rounded-full bg-primary px-3 py-1 text-sm text-primary-foreground">
                    {t('pack.review')}
                  </span>
                )}
                {pack.id && (
                  <span className={pack.linked ? 'text-primary' : 'text-muted-foreground'}>
                    <HugeiconsIcon
                      icon={pack.linked ? UnlinkIcon : Download01Icon}
                      size={20}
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
