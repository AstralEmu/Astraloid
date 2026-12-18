#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Translations: every locale, same keys, same placeholders (tk-fe6926).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/i18n.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

command -v node >/dev/null 2>&1 || die 'node is required to test the UI locale mapping'
LOCALE_TS="$root/overlay/thor-assistant/ui/src/lib/locale.ts" node --input-type=module - <<'JS'
const { localeTag } = await import(process.env.LOCALE_TS)
const want = { 'en-US': null, 'fr-FR': 'fr', 'fr-CA': 'fr-CA', 'he-IL': 'iw', 'id-ID': 'in',
  'fil-PH': 'tl', 'zh-CN': 'zh-CN', 'zh-TW': 'zh-TW', 'zh-Hant-HK': 'zh-HK', 'sr-Latn-RS': 'sr-Latn',
  'sr-RS': 'sr', 'pt-BR': 'pt-BR', 'pt-AO': 'pt-PT', 'es-ES': 'es', 'es-MX': 'es-US', 'nb-NO': 'nb' }
for (const [language, tag] of Object.entries(want)) {
  if (localeTag(language) !== tag) throw new Error(language + ' -> ' + localeTag(language) + ', wanted ' + tag)
}
JS

python3 -I "$root/tests/i18n/check.py" "$root"

# Every resource directory compiles. A malformed values-<locale> file (a string appended
# after the root, an unescaped quote) drops that locale at build time, so aapt2 is run on
# the host tree when it is there; aapt2 compile needs no android.jar.
aapt2=${ASTRALOID_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/astraloid}/tree/out/host/linux-x86/bin/aapt2
if [ -x "$aapt2" ]; then
    count=0
    while IFS= read -r res; do
        "$aapt2" compile --dir "$res" -o "$tmp/res.zip" || die "aapt2 rejects $res"
        count=$((count + 1))
    done < <(find "$root/overlay" -path '*/res/values/*strings*.xml' -printf '%h\n' \
        | sed 's|/values$||' | sort -u)
    echo "i18n: $count resource directories compile"
else
    echo 'i18n: no aapt2 in the host tree: the resource directories were not compiled'
fi
echo 'i18n tests passed'
