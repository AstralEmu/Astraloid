// SPDX-License-Identifier: MPL-2.0
// Dictionary of the config pack screen (tk-98547f). French strings use \u
// escapes for their accents: the repository guard refuses accented characters
// in tracked files. A missing key is a TypeScript error, not a fallback.

const en = {
  'pack.tab': 'Packs',
  'pack.title': 'Config packs',
  'pack.intro': 'Settings an app receives from the ROM, applied only when you agree.',
  'pack.empty': 'No pack configured.',
  'pack.check': 'Check again',
  'pack.checking': 'Checking the releases...',
  'pack.open': 'Review',
  'pack.close': 'Close',
  'pack.version': 'Version',
  'pack.app': 'App',
  'pack.files': 'files',
  'pack.conflicts': 'to decide',
  'pack.auto': 'Auto-apply',
  'pack.autoHint': 'Applies a pack on its own only when every file is absent or identical.',
  'pack.applyAll': 'Apply all',
  'pack.denyAll': 'Deny all',
  'pack.keepCurrent': 'Keep the current lines',
  'pack.takePack': 'Take the pack lines',
  'pack.limit': 'v1: shared storage only. An app private /data/data configuration is out of scope.',
  'pack.dest': 'Destination',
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
    "R\u00e9glages qu'une application re\u00e7oit de la ROM, appliqu\u00e9s seulement si vous acceptez.",
  'pack.empty': 'Aucun pack configur\u00e9.',
  'pack.check': 'V\u00e9rifier \u00e0 nouveau',
  'pack.checking': 'V\u00e9rification des versions...',
  'pack.open': 'Voir',
  'pack.close': 'Fermer',
  'pack.version': 'Version',
  'pack.app': 'Application',
  'pack.files': 'fichiers',
  'pack.conflicts': '\u00e0 d\u00e9cider',
  'pack.auto': 'Application auto',
  'pack.autoHint':
    "N'applique un pack seul que si chaque fichier est absent ou identique.",
  'pack.applyAll': 'Tout appliquer',
  'pack.denyAll': 'Tout refuser',
  'pack.keepCurrent': 'Garder les lignes actuelles',
  'pack.takePack': 'Prendre les lignes du pack',
  'pack.limit':
    'v1 : stockage partag\u00e9 uniquement. La configuration priv\u00e9e /data/data d\u2019une application est hors p\u00e9rim\u00e8tre.',
  'pack.dest': 'Destination',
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
