// SPDX-License-Identifier: MPL-2.0
// Strings of the whole UI. English is the source and the fallback; the other
// Android locales are generated data in ./locales/<tag>.json (machine written,
// non-ASCII as \u escapes). A missing key in the source is a TypeScript error,
// a missing key in a translation fails tests/i18n/test.sh.
import { localeTag } from './locale.ts'

const en = {
  'mode.place': 'touch',
  'mode.remap': 'remap',
  'mode.bind': 'key',
  'ui.hardware': 'Hardware',
  'ui.stats': 'Stats',
  'ui.keyMapping': 'Mapping',
  'ui.editMapping': 'Editor',
  'ui.noApp': 'No app',
  'ui.controllerStyle': 'Controller',
  'ui.mouse': 'Mouse',
  'ui.triggerMode': 'Triggers',
  'ui.normal': 'Normal',
  'ui.arrow': 'Arrows',
  'ui.displayMode': 'Screens',
  'ui.dual': 'Dual',
  'ui.top': 'Top',
  'ui.bottom': 'Bottom',
  'ui.bottomShort': 'Bot',
  'ui.both': 'Both',
  'ui.volume': 'Volume',
  'ui.brightness': 'Brightness',
  'ui.focusLock': 'Focus',
  'ui.auto': 'Auto',
  'ui.ambientLight': 'Lighting',
  'ui.ledSettings': 'LEDs',
  'ui.buttonMode': 'Buttons',
  'ui.perScreen': 'Per screen',
  'ui.theme': 'Theme',
  'ui.dark': 'Dark',
  'ui.light': 'Light',
  'ui.close': 'Close',
  'ui.on': 'On',
  'ui.off': 'Off',
  'ui.power': 'Power',
  'ui.cpuTemp': 'CPU temp',
  'ui.fan': 'Fan',
  'ui.battery': 'Battery',
  'ui.speed': 'Speed',
  'ui.profileName': 'Name',
  'ui.cancelRename': 'Cancel',
  'ui.applyName': 'OK',
  'ui.renameProfile': 'Rename',
  'ui.confirmDelete': 'Confirm',
  'ui.deleteProfile': 'Delete',
  'ui.diagonalNorm': 'Diagonal',
  'ui.newSlot': 'New',
  'color.white': 'White',
  'color.red': 'Red',
  'color.green': 'Green',
  'color.blue': 'Blue',
  'color.cyan': 'Cyan',
  'color.yellow': 'Yellow',
  'color.magenta': 'Magenta',
  'color.orange': 'Orange',
  'color.purple': 'Purple',
  'key.space': 'Space',
  'key.boundFrom': 'Source: {source}',
  'key.fallback': 'key {n}',
  'mouse.fallback': 'mouse {n}',
  'mouse.left': 'Mouse L',
  'mouse.right': 'Mouse R',
  'mouse.middle': 'Mouse M',
  'mouse.back': 'Back',
  'mouse.forward': 'Forward',
  'mouse.pointer': 'Pointer',
  'mouse.wheel': 'Wheel',
  'ui.tabGames': 'Games',
  'ui.tabScreen': 'Screen',
  'ui.tabTouch': 'Touch',
  'ui.tabRemap': 'Remap',
  'ui.tabKeybind': 'Keys',
  'ui.release': 'Remove {label} ({mode})',
  'pack.tab': 'Packs',
  'pack.title': 'Config packs',
  'pack.empty': 'No pack',
  'pack.none': 'No compatible app',
  'pack.auto': 'Auto',
  'pack.refresh': 'Refresh',
  'pack.download': 'Download',
  'pack.unlink': 'Unlink',
  'pack.review': 'Changes',
  'pack.close': 'Close',
  'pack.applyAll': 'Apply all',
  'pack.denyAll': 'Deny all',
  'pack.kept': 'kept',
  'pack.updated': 'updated',
  'pack.added': 'added',
  'pack.error': 'Error',
  'pack.file.create': 'New file',
  'pack.file.update': 'Merged',
  'pack.file.unchanged': 'Unchanged',
  'pack.file.skip': 'Skipped',
  'pack.file.large': 'Too large',
  'pack.file.keep': 'Your version',
  'pack.file.delete': 'Removed',
  'pack.file.gone': 'Absent',
  'pack.limit': 'Shared storage only',
} as const

type Key = keyof typeof en

const translations = import.meta.glob<Record<string, string>>('./locales/*.json', {
  eager: true,
  import: 'default',
})

const tag = localeTag(navigator.language)
const dictionary: Record<string, string> = (tag && translations[`./locales/${tag}.json`]) || en

export function t(key: Key, params: Record<string, string | number> = {}): string {
  return (dictionary[key] ?? en[key]).replace(/\{(\w+)\}/g, (all, name: string) =>
    String(params[name] ?? all),
  )
}

/** Label of what the merge did to one file; an unknown status is shown as is. */
export function tFile(status: string): string {
  const key = `pack.file.${status}` as Key
  return key in en ? t(key) : status
}
