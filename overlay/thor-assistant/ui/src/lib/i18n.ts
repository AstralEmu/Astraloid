// SPDX-License-Identifier: MPL-2.0
// Strings of the whole UI. English is the source and the fallback; the other
// Android locales are generated data in ./locales/<tag>.json (machine written,
// non-ASCII as \u escapes). A missing key in the source is a TypeScript error,
// a missing key in a translation fails tests/i18n/test.sh.
import { localeTag } from './locale.ts'

const en = {
  'mode.place': 'place',
  'mode.remap': 'remap',
  'mode.bind': 'bind',
  'ui.hardware': 'Hardware',
  'ui.stats': 'Stats',
  'ui.keyMapping': 'Key Mapping',
  'ui.editMapping': 'Edit Mapping',
  'ui.noApp': 'No app detected',
  'ui.controllerStyle': 'Controller Style',
  'ui.mouse': 'Mouse',
  'ui.triggerMode': 'Trigger Mode',
  'ui.normal': 'Normal',
  'ui.arrow': 'Arrow',
  'ui.displayMode': 'Display Mode',
  'ui.dual': 'Dual',
  'ui.top': 'Top',
  'ui.bottom': 'Bottom',
  'ui.bottomShort': 'Bot',
  'ui.both': 'Both',
  'ui.volume': 'Volume',
  'ui.brightness': 'Brightness',
  'ui.focusLock': 'Focus Lock',
  'ui.auto': 'Auto',
  'ui.ambientLight': 'Ambient Light',
  'ui.ledSettings': 'LED Settings',
  'ui.buttonMode': 'Button Mode',
  'ui.perScreen': 'Per screen',
  'ui.theme': 'Theme',
  'ui.dark': 'Dark',
  'ui.light': 'Light',
  'ui.close': 'Close',
  'ui.on': 'On',
  'ui.off': 'Off',
  'ui.power': 'Power',
  'ui.cpuTemp': 'CPU Temp',
  'ui.fan': 'Fan',
  'ui.battery': 'Battery',
  'ui.speed': 'Speed',
  'ui.profileName': 'Profile name',
  'ui.cancelRename': 'Cancel rename',
  'ui.applyName': 'Apply name',
  'ui.renameProfile': 'Rename profile',
  'ui.confirmDelete': 'Confirm delete',
  'ui.deleteProfile': 'Delete profile',
  'ui.diagonalTitle': 'Diagonal normalization: turn it off for anti-cheat games',
  'ui.diagonalNorm': 'Diagonal norm',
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
  'key.boundFrom': 'Bound from {source}, tap to unbind',
  'key.fallback': 'key {n}',
  'mouse.fallback': 'mouse {n}',
  'mouse.left': 'Mouse L',
  'mouse.right': 'Mouse R',
  'mouse.middle': 'Mouse M',
  'mouse.back': 'Mouse Back',
  'mouse.forward': 'Mouse Fwd',
  'mouse.pointer': 'Pointer',
  'mouse.wheel': 'Wheel',
  'ui.tabGames': 'Hardware & Games',
  'ui.tabScreen': 'Screen & Quick',
  'ui.tabTouch': 'Touch',
  'ui.tabRemap': 'Remap',
  'ui.tabKeybind': 'Keybind',
  'ui.release': 'Release {label} ({mode})',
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
