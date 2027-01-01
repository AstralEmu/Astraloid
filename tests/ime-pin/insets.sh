#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The region the pinned keyboard claims (tk-fb2294): the shell key bar counts in the content and
# visible insets and in the touchable region, and it sits directly above the letters. The
# arithmetic class is cut out of the insets patch and run on the host; the layout and the
# service hook are checked on the pristine tree revision with every LatinIME patch applied.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/insets.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
dir=$root/overlay/branding/latinime
patch=$dir/shell-key-bar-zz-insets-secondary-display.patch
has() { grep -qF -- "$2" "$1" || die "$3: '$2' missing from $1"; }

[ -f "$patch" ] || die 'the shell key bar insets patch is missing from overlay/branding/latinime'
[ "$(tail -c 1 "$patch" | wc -l)" = 1 ] || die 'the insets patch has no final newline'
# Applied in sorted order by patch_latinime: it must come after the patch that creates the bar.
first=$(printf '%s\n' "$dir"/*.patch | LC_ALL=C sort | grep -n 'shell-key-bar-secondary-display' | cut -d: -f1)
second=$(printf '%s\n' "$dir"/*.patch | LC_ALL=C sort | grep -n 'shell-key-bar-zz-insets' | cut -d: -f1)
[ "$first" -lt "$second" ] || die 'the insets patch is applied before the patch that creates the bar'
first=$(printf '%s\n' "$dir"/*.patch | LC_ALL=en_US.UTF-8 sort 2>/dev/null | grep -n 'shell-key-bar-secondary-display' | cut -d: -f1)
second=$(printf '%s\n' "$dir"/*.patch | LC_ALL=en_US.UTF-8 sort 2>/dev/null | grep -n 'shell-key-bar-zz-insets' | cut -d: -f1)
[ "$first" -lt "$second" ] || die 'the insets patch is applied before the bar patch in a locale collation'

has "$patch" '+++ b/java/src/com/android/inputmethod/latin/shell/ShellInsets.java' 'the arithmetic class'
has "$patch" 'ShellInsets.visibleTop(' 'the service counts the bar'
has "$patch" 'ShellKeyBar.shownHeight()' 'the service asks the bar for its shown height'

javac=$(command -v javac || true)
[ -n "$javac" ] || die 'insets: no javac on this host, the insets arithmetic cannot be run'
mkdir -p "$tmp/src/com/android/inputmethod/latin/shell"
python3 - "$patch" "$tmp/src/com/android/inputmethod/latin/shell/ShellInsets.java" <<'PY'
import sys
patch, out = sys.argv[1:3]
lines = open(patch).read().split('\n')
start = next(i for i, l in enumerate(lines) if l == '+++ b/java/src/com/android/inputmethod/latin/shell/ShellInsets.java')
body = []
for l in lines[start + 2:]:
    if l.startswith('diff --git'):
        break
    if l.startswith('+'):
        body.append(l[1:])
open(out, 'w').write('\n'.join(body) + '\n')
PY
cp "$root/tests/ime-pin/InsetsTest.java" "$tmp/src/com/android/inputmethod/latin/shell/"
"$javac" -Xlint:all -d "$tmp/classes" "$tmp"/src/com/android/inputmethod/latin/shell/*.java \
    || die 'the insets arithmetic does not compile'
java -cp "$tmp/classes" com.android.inputmethod.latin.shell.InsetsTest \
    || die 'the insets arithmetic is wrong'

# The pristine revision of the synced tree, when this host has one: the whole patch set applies
# in build order, the bar sits between the strip and the letters, and the service counts it.
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree
lat=$tree/packages/inputmethods/LatinIME
if [ -e "$lat/.git" ]; then
    fix=$tmp/fix
    mkdir -p "$fix"
    git -C "$lat" archive HEAD | tar -x -C "$fix"
    git -C "$fix" init -q
    for p in $(printf '%s\n' "$dir"/*.patch | LC_ALL=C sort); do
        git -C "$fix" apply "$p" || die "the LatinIME patch $p does not apply in build order"
    done
    frame=$fix/java/res/layout/main_keyboard_frame.xml
    strip=$(grep -n 'android:id="@+id/suggestion_strip_view"' "$frame" | cut -d: -f1)
    bar=$(grep -n 'android:id="@+id/shell_key_bar"' "$frame" | cut -d: -f1)
    keys=$(grep -n 'android:id="@+id/keyboard_view"' "$frame" | cut -d: -f1)
    [ -n "$strip" ] && [ -n "$bar" ] && [ -n "$keys" ] || die 'the keyboard frame lost the strip, the bar or the keys'
    [ "$strip" -lt "$bar" ] && [ "$bar" -lt "$keys" ] \
        || die 'the bar is not directly above the letters: the strip slot would sit between them'
    has "$fix/java/src/com/android/inputmethod/latin/LatinIME.java" 'ShellInsets.visibleTop(' 'the service'
    if grep -q 'inputHeight - visibleKeyboardView.getHeight() - suggestionsHeight;' \
        "$fix/java/src/com/android/inputmethod/latin/LatinIME.java"; then
        die 'onComputeInsets still leaves the bar out of the visible top'
    fi
fi
has "$root/tests/test.sh" "bash \"\$root/tests/ime-pin/insets.sh\"" 'the runner runs the insets test'
printf 'insets: ok\n'
