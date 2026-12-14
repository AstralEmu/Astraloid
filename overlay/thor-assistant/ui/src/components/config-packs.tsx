// SPDX-License-Identifier: MPL-2.0
// Config pack screen (tk-98547f): the list of packs of the ROM, and the inline
// conflict choice. Unchanged lines are plain themed text; a line the pack would
// remove or replace sits on the red block, a line it would add on the green
// block, and tapping a block keeps that side for the hunk. Before any tap the
// current side is kept (deny). The two icon-only buttons at the top right apply
// or deny the whole pack. No colour is written here: --pack-del and --pack-add
// are theme tokens of index.css, so light and dark both work.

import { useCallback, useEffect, useState } from 'react'
import { HugeiconsIcon } from '@hugeicons/react'
import { Cancel01Icon, CheckmarkCircle02Icon } from '@hugeicons/core-free-icons'
import { Button } from '@/components/ui/button'
import { Checkbox } from '@/components/ui/checkbox'
import { t, tState } from '@/lib/i18n'

type Segment =
  | { same: true; lines: string[] }
  | { change: number; side: 'base' | 'pack'; base: string[]; pack: string[] }

type PackFile = { dest: string; state: string; segments: Segment[] }

type PackStatus = {
  id: string
  repo: string
  app: string
  version: string
  tag: string
  state: string
  error: string
  files: number
  conflicts: number
}

type PackDetail = {
  id: string
  app: string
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

  const choose = (dest: string, change: number, side: 'base' | 'pack') => {
    if (!open) return
    bridge()?.setConfigPackHunk(open, dest, change, side)
    setDetail(readDetail(open))
  }

  const applyAll = () => {
    if (!open || !detail) return
    for (const file of detail.files) {
      for (const segment of file.segments) {
        if ('same' in segment) continue
        if (segment.side !== 'pack')
          bridge()?.setConfigPackHunk(open, file.dest, segment.change, 'pack')
      }
    }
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
    return (
      <div className="flex h-full flex-col gap-2 overflow-hidden p-3">
        <div className="flex items-start justify-between gap-2">
          <div className="min-w-0">
            <p className="truncate text-sm font-semibold text-foreground">{detail.id}</p>
            <p className="text-xs font-mono text-muted-foreground">
              {detail.app} {detail.version}
            </p>
          </div>
          <div className="flex shrink-0 gap-1">
            <Button
              variant="ghost"
              size="icon-sm"
              aria-label={t('pack.applyAll')}
              title={t('pack.applyAll')}
              onClick={applyAll}
            >
              <HugeiconsIcon icon={CheckmarkCircle02Icon} size={18} color="currentColor" />
            </Button>
            <Button
              variant="ghost"
              size="icon-sm"
              aria-label={t('pack.denyAll')}
              title={t('pack.denyAll')}
              onClick={denyAll}
            >
              <HugeiconsIcon icon={Cancel01Icon} size={18} color="currentColor" />
            </Button>
          </div>
        </div>
        <div className="flex-1 overflow-y-auto">
          {detail.files.map((file) => (
            <div key={file.dest} className="mb-3">
              <p className="mb-1 truncate text-xs font-mono text-muted-foreground">{file.dest}</p>
              <pre className="whitespace-pre-wrap break-all rounded-md border border-border p-2 text-xs font-mono text-foreground">
                {file.segments.map((segment, index) =>
                  'same' in segment ? (
                    <span key={index}>{segment.lines.join('')}</span>
                  ) : (
                    <span key={index} className="my-1 block">
                      {segment.base.length > 0 && (
                        <span
                          role="button"
                          tabIndex={0}
                          aria-label={t('pack.keepCurrent')}
                          onClick={() => choose(file.dest, segment.change, 'base')}
                          onKeyDown={(e) => {
                            if (e.key === 'Enter' || e.key === ' ') {
                              e.preventDefault()
                              choose(file.dest, segment.change, 'base')
                            }
                          }}
                          className={`block cursor-pointer bg-pack-del/20 ${
                            segment.side === 'base' ? 'ring-1 ring-pack-del' : 'opacity-60'
                          }`}
                        >
                          {segment.base.join('')}
                        </span>
                      )}
                      {segment.pack.length > 0 && (
                        <span
                          role="button"
                          tabIndex={0}
                          aria-label={t('pack.takePack')}
                          onClick={() => choose(file.dest, segment.change, 'pack')}
                          onKeyDown={(e) => {
                            if (e.key === 'Enter' || e.key === ' ') {
                              e.preventDefault()
                              choose(file.dest, segment.change, 'pack')
                            }
                          }}
                          className={`block cursor-pointer bg-pack-add/20 ${
                            segment.side === 'pack' ? 'ring-1 ring-pack-add' : 'opacity-60'
                          }`}
                        >
                          {segment.pack.join('')}
                        </span>
                      )}
                    </span>
                  ),
                )}
              </pre>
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
                {pack.app} {pack.version}
              </p>
              <p className="text-xs text-foreground">
                {tState(pack.state)}
                {pack.conflicts > 0 && ` - ${pack.conflicts} ${t('pack.conflicts')}`}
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
