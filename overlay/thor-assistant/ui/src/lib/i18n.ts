// SPDX-License-Identifier: MPL-2.0
// English dictionary of the config pack tab (tk-98547f, tk-e94ce2). The UI is
// English only; a missing key is a TypeScript error, not a fallback.

const en = {
  'pack.tab': 'Packs',
  'pack.title': 'Configurations Pack',
  'pack.empty': 'No pack',
  'pack.none': 'No compatible app on this device',
  'pack.auto': 'Auto',
  'pack.refresh': 'Refresh',
  'pack.download': 'Download',
  'pack.unlink': 'Unlink',
  'pack.review': 'Review',
  'pack.close': 'Close',
  'pack.applyAll': 'Apply all',
  'pack.denyAll': 'Deny all',
  'pack.kept': 'kept',
  'pack.updated': 'updated',
  'pack.added': 'added',
  'pack.file.create': 'Written (new file)',
  'pack.file.update': 'Merged',
  'pack.file.unchanged': 'Unchanged',
  'pack.file.skip': 'Left alone (no pack applied it before)',
  'pack.file.large': 'Left alone (too large to merge safely)',
  'pack.file.keep': 'Kept (you changed it)',
  'pack.file.delete': 'Removed (dropped by the pack)',
  'pack.file.gone': 'Already absent',
  'pack.limit': 'v1: shared storage only. An app private /data/data configuration is out of scope.',
} as const

type Key = keyof typeof en

export function t(key: Key): string {
  return en[key]
}

/** Label of what the merge did to one file; an unknown status is shown as is. */
export function tFile(status: string): string {
  const key = `pack.file.${status}` as Key
  return key in en ? t(key) : status
}
