// SPDX-License-Identifier: MPL-2.0
// Dictionary of the config pack screen (tk-98547f). French strings use \u
// escapes for their accents: the repository guard refuses accented characters
// in tracked files. A missing key is a TypeScript error, not a fallback.

const en = {
  'pack.tab': 'Packs',
  'pack.title': 'Config packs',
  'pack.intro': 'Settings an app receives from a pack. Lines you changed are never overwritten.',
  'pack.empty': 'No pack for the installed apps.',
  'pack.check': 'Check again',
  'pack.checking': 'Checking the releases...',
  'pack.open': 'Review',
  'pack.close': 'Close',
  'pack.version': 'Version',
  'pack.app': 'App',
  'pack.files': 'files',
  'pack.changes': 'files changed',
  'pack.auto': 'Auto-apply',
  'pack.autoHint':
    'Merges a pack as soon as it is available; a line you changed is never overwritten.',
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
  'pack.state.idle': 'Waiting',
  'pack.state.checking': 'Checking',
  'pack.state.uptodate': 'Up to date',
  'pack.state.pending': 'Review needed',
  'pack.state.applied': 'Applied',
  'pack.state.denied': 'Kept as is',
  'pack.state.error': 'Failed',
} as const

type Key = keyof typeof en

const fr: Record<Key, string> = {
  'pack.tab': 'Packs',
  'pack.title': 'Packs de configuration',
  'pack.intro':
    "R\u00e9glages qu'une application re\u00e7oit d'un pack. Les lignes que vous avez modifi\u00e9es ne sont jamais \u00e9cras\u00e9es.",
  'pack.empty': 'Aucun pack pour les applications install\u00e9es.',
  'pack.check': 'V\u00e9rifier \u00e0 nouveau',
  'pack.checking': 'V\u00e9rification des versions...',
  'pack.open': 'Voir',
  'pack.close': 'Fermer',
  'pack.version': 'Version',
  'pack.app': 'Application',
  'pack.files': 'fichiers',
  'pack.changes': 'fichiers modifi\u00e9s',
  'pack.auto': 'Application auto',
  'pack.autoHint':
    "Applique un pack d\u00e8s qu'il para\u00eet ; une ligne que vous avez modifi\u00e9e n'est jamais \u00e9cras\u00e9e.",
  'pack.applyAll': 'Tout appliquer',
  'pack.denyAll': 'Tout refuser',
  'pack.kept': 'conserv\u00e9es',
  'pack.updated': 'mises \u00e0 jour',
  'pack.added': 'ajout\u00e9es',
  'pack.file.create': 'Fichier \u00e9crit',
  'pack.file.update': 'Fusionn\u00e9',
  'pack.file.unchanged': 'Inchang\u00e9',
  'pack.file.skip': "Laiss\u00e9 tel quel (aucun pack ne l'avait appliqu\u00e9)",
  'pack.file.large': 'Laiss\u00e9 tel quel (trop volumineux pour une fusion s\u00fbre)',
  'pack.file.keep': 'Conserv\u00e9 (modifi\u00e9 par vous)',
  'pack.file.delete': 'Supprim\u00e9 (retir\u00e9 du pack)',
  'pack.file.gone': 'D\u00e9j\u00e0 absent',
  'pack.limit':
    'v1 : stockage partag\u00e9 uniquement. La configuration priv\u00e9e /data/data d\u2019une application est hors p\u00e9rim\u00e8tre.',
  'pack.state.idle': 'En attente',
  'pack.state.checking': 'V\u00e9rification',
  'pack.state.uptodate': '\u00c0 jour',
  'pack.state.pending': '\u00c0 valider',
  'pack.state.applied': 'Appliqu\u00e9',
  'pack.state.denied': 'Conserv\u00e9',
  'pack.state.error': '\u00c9chec',
}

const tag = (() => {
  try {
    const fromBridge = window.ThorBridge?.getLanguage?.()
    if (fromBridge) return fromBridge.toLowerCase()
  } catch {
    /* an older bundle without the method */
  }
  return (typeof navigator !== 'undefined' ? navigator.language : 'en').toLowerCase()
})()

const french = tag.startsWith('fr')

export function t(key: Key): string {
  return french ? fr[key] : en[key]
}

/** Label of a pack state reported by the service; an unknown state is shown as is. */
export function tState(state: string): string {
  const key = `pack.state.${state}` as Key
  return key in en ? t(key) : state
}

/** Label of what the merge did to one file; an unknown status is shown as is. */
export function tFile(status: string): string {
  const key = `pack.file.${status}` as Key
  return key in en ? t(key) : status
}
