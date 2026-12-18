// SPDX-License-Identifier: MPL-2.0
// Maps the BCP 47 tag of the WebView to the translation file that serves it.
// The file names are the ones of tests/i18n/locales.txt: Android keeps the old
// codes iw and in, and writes Filipino as tl.
const ALIASES: Record<string, string> = { he: 'iw', id: 'in', fil: 'tl', no: 'nb' }

export function localeTag(language: string): string | null {
  const locale = new Intl.Locale(language)
  const base = ALIASES[locale.language] ?? locale.language
  const region = locale.region
  if (base === 'en') return null
  if (base === 'zh') {
    if (region === 'HK' || region === 'MO') return 'zh-HK'
    if (region === 'TW' || locale.script === 'Hant') return 'zh-TW'
    return 'zh-CN'
  }
  if (base === 'sr' && locale.script === 'Latn') return 'sr-Latn'
  if (base === 'pt') return region === undefined || region === 'BR' ? 'pt-BR' : 'pt-PT'
  if (base === 'es') return region === undefined || region === 'ES' ? 'es' : 'es-US'
  if (base === 'fr' && region === 'CA') return 'fr-CA'
  return base
}
