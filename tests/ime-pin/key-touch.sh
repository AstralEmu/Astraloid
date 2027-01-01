#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The touch state machine of a shell key (tk-fb2294): the real ShellKeyBar.KeyView class is cut
# out of the LatinIME patch, compiled against small android stand-ins with a virtual clock, and
# driven with touch sequences. A tap fires one key event pair, a hold repeats, and a release, a
# cancel, a swipe out or a detach leaves no callback behind.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/key-touch.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
bar=$root/overlay/branding/latinime/shell-key-bar-secondary-display.patch
template=$root/tests/ime-pin/KeyTouchTest.java.in
[ -f "$bar" ] || die 'the shell key bar patch is missing'
[ -f "$template" ] || die 'the key touch test template is missing'

javac=$(command -v javac || true)
[ -n "$javac" ] || die 'key-touch: no javac on this host, the touch state machine cannot be run'

python3 - "$bar" "$template" "$tmp/KeyTouchTest.java" <<'PY'
import re, sys
patch, template, out = sys.argv[1:4]
lines = [l[1:] for l in open(patch).read().split('\n') if l.startswith('+') and not l.startswith('+++')]
text = '\n'.join(lines)
start = text.index('    private final class KeyView extends TextView {')
end = text.rindex('\n}')
view = text[start:end]
consts = []
for name in ('AUTO_REPEAT_FIRST_FIRE_MS', 'AUTO_REPEAT_DELAY_MS'):
    m = re.search(r'private static final long %s = (\d+);' % name, text)
    assert m, name + ' is missing from the patch'
    consts.append('    static final long %s = %s;' % (name, m.group(1)))
src = open(template).read()
assert '//@CONSTANTS@' in src and '//@KEYVIEW@' in src
open(out, 'w').write(src.replace('//@CONSTANTS@', '\n'.join(consts)).replace('//@KEYVIEW@', view))
PY
mapfile -t stubs < <(find "$root/tests/ime-pin/stubs" -name '*.java')
"$javac" -Xlint:all -d "$tmp/classes" "$tmp/KeyTouchTest.java" "${stubs[@]}" \
    || die 'the key touch test does not compile against the KeyView of the patch'
java -cp "$tmp/classes" KeyTouchTest || die 'the key touch state machine is wrong'
has() { grep -qF -- "$2" "$1" || die "$3: '$2' missing from $1"; }
has "$root/tests/test.sh" "bash \"\$root/tests/ime-pin/key-touch.sh\"" 'the runner runs the key touch test'
printf 'key-touch: ok\n'
