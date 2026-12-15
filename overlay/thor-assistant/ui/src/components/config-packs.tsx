// SPDX-License-Identifier: MPL-2.0
// Config pack screen (tk-98547f, tk-99f2e6): the packs detected for the installed apps (the pack id is the Android package id), and the
// read-only report of the three-way merge. Each file shows how many of the
// user's lines the merge kept, how many lines the pack updated and how many it
// added; no line is chosen by hand and there is no per-line prompt. The two
// icon-only buttons at the top right apply or deny the whole pack. Colours come
// from the theme tokens --pack-del (lines the pack rewrote) and --pack-add
// (lines it added), so light and dark both work.

import { useCallback, useEffect, useState } from 'react'
import { HugeiconsIcon } from '@hugeicons/react'
import { Cancel01Icon, CheckmarkCircle02Icon } from '@hugeicons/core-free-icons'
import { Button } from '@/components/ui/button'
import { Checkbox } from '@/components/ui/checkbox'
import { t, tFile, tState } from '@/lib/i18n'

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
            <p className="truncate text-sm font-semibold text-foreground">{detail.id}</p>
            <p className="text-xs font-mono text-muted-foreground">
              {detail.version} ({detail.tag})
            </p>
          </div>
          <div className="flex shrink-0 gap-1">
            <Button
              variant="ghost"
              size="icon-sm"
              aria-label={t('pack.applyAll')}
              title={t('pack.applyAll')}
              disabled={!pending}
              onClick={applyAll}
            >
              <HugeiconsIcon icon={CheckmarkCircle02Icon} size={18} color="currentColor" />
            </Button>
            <Button
              variant="ghost"
              size="icon-sm"
              aria-label={t('pack.denyAll')}
              title={t('pack.denyAll')}
              disabled={!pending}
              onClick={denyAll}
            >
              <HugeiconsIcon icon={Cancel01Icon} size={18} color="currentColor" />
            </Button>
          </div>
        </div>
        <div className="flex-1 overflow-y-auto">
          {detail.files.length === 0 && (
            <p className="text-xs text-muted-foreground">{t('pack.empty')}</p>
          )}
          {detail.files.map((file) => (
            <div key={file.dest} className="mb-2 rounded-md border border-border p-2">
              <p className="truncate text-xs font-mono text-muted-foreground">{file.dest}</p>
              <p className="text-xs text-foreground">{tFile(file.status)}</p>
              <p className="flex gap-3 text-[10px] font-mono">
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
        <p className="text-[10px] text-muted-foreground">{t('pack.limit')}</p>
        <Button variant="outline" size="sm" onClick={() => setOpen(null)}>
          {t('pack.close')}
        </Button>
      </div>
    )
  }

  const checking = list.some((p) => p.state === 'checking')
  return (
    <div className="flex h-full flex-col gap-2 overflow-hidden p-3">
      <div className="flex items-center justify-between gap-2">
        <p className="text-sm font-semibold text-foreground">{t('pack.title')}</p>
        <Button
          variant="outline"
          size="sm"
          disabled={checking}
          onClick={() => {
            bridge()?.refreshConfigPacks()
            setList(readStatus())
          }}
        >
          {checking ? t('pack.checking') : t('pack.check')}
        </Button>
      </div>
      <p className="text-xs text-muted-foreground">{t('pack.intro')}</p>
      <label className="flex items-center gap-2 text-xs text-foreground">
        <Checkbox
          checked={auto}
          onCheckedChange={(checked: boolean) => {
            setAuto(checked)
            bridge()?.setConfigPackAuto(checked)
          }}
        />
        <span>
          {t('pack.auto')}
          <span className="block text-[10px] text-muted-foreground">{t('pack.autoHint')}</span>
        </span>
      </label>
      <div className="flex-1 overflow-y-auto">
        {list.length === 0 && <p className="text-xs text-muted-foreground">{t('pack.empty')}</p>}
        {list.map((pack) => (
          <div
            key={pack.id || pack.error}
            className="mb-2 flex items-center justify-between gap-2 rounded-md border border-border p-2"
          >
            <div className="min-w-0">
              <p className="truncate text-sm font-semibold text-foreground">{pack.id}</p>
              <p className="truncate text-xs font-mono text-muted-foreground">
                {pack.version} {pack.tag && `(${pack.tag})`}
              </p>
              <p className="text-xs text-foreground">
                {tState(pack.state)}
                {pack.changes > 0 && ` - ${pack.changes} ${t('pack.changes')}`}
              </p>
              {pack.error && (
                <p className="break-all text-xs text-destructive" role="alert">
                  {pack.error}
                </p>
              )}
            </div>
            <Button
              variant="outline"
              size="sm"
              disabled={pack.state === 'error' || pack.state === 'checking'}
              onClick={() => show(pack.id)}
            >
              {t('pack.open')}
            </Button>
          </div>
        ))}
      </div>
      <p className="text-[10px] text-muted-foreground">{t('pack.limit')}</p>
    </div>
  )
}
