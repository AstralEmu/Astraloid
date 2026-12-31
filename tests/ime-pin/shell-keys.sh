#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The shell key bar of the pinned keyboard (tk-9088d9): the LatinIME patch, the keys the
# owner ordered, the way the bar is hosted by the input view, and the way the patch
# holds together with the other LatinIME patches on the pristine tree revision.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
# shellcheck source=scripts/lib.sh
source "$root/scripts/lib.sh"
TMPDIR=${TMPDIR:-$HOME/.cache/astraloid/tmp}
mkdir -p "$TMPDIR"
export TMPDIR
tmp=$(mktemp -d "$TMPDIR/shell-keys.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
b=$root/overlay/branding
bar=$b/latinime/shell-key-bar-secondary-display.patch
ime=$b/latinime/pin-keyboard-secondary-display.patch
mirror=$b/latinime/mirror-field-secondary-display.patch

has() { grep -qF -- "$2" "$1" || die "$3: '$2' missing from $1"; }

[ -e "$bar" ] || die 'the shell key bar patch is missing from overlay/branding/latinime'
[ "$(tail -c 1 "$bar" | wc -l)" = 1 ] || die 'the shell key bar patch has no final newline'

# Hosting: the bar is included in the main keyboard frame, beside the mirrored field,
# and the service binds itself to the bar when the input view is set.
has "$bar" '+++ b/java/src/com/android/inputmethod/latin/shell/ShellKeyBar.java' 'the bar class'
has "$bar" '+++ b/java/res/layout/shell_key_bar.xml' 'the bar layout'
has "$bar" '+++ b/java/res/values/shell_bar.xml' 'the bar labels, descriptions and dimens'
has "$bar" '+++ b/java/res/layout/main_keyboard_frame.xml' 'the bar joins the main keyboard frame'
has "$bar" '<com.android.inputmethod.latin.shell.ShellKeyBar' 'the bar is the included view'
has "$bar" 'ShellKeyBar.bind(this, view)' 'the service binds itself to the bar from setInputView'
has "$bar" 'android:id="@+id/shell_key_bar"' 'the bar carries an id'

# Events, not text commits: soft key events on the virtual keyboard device, with meta state.
has "$bar" '.sendKeyEvent(' 'the bar sends key events'
has "$bar" 'KeyCharacterMap.VIRTUAL_KEYBOARD' 'the events come from the virtual keyboard device'
has "$bar" 'KeyEvent.FLAG_SOFT_KEYBOARD | KeyEvent.FLAG_KEEP_TOUCH_MODE' 'soft keyboard events'
has "$bar" 'getCurrentInputConnection' 'the events go to the focused editor'
for meta in META_CTRL_ON META_ALT_ON META_ALT_LEFT_ON META_ALT_RIGHT_ON META_SHIFT_ON \
    META_SHIFT_LEFT_ON META_META_ON META_FUNCTION_ON; do
    has "$bar" "$meta" "the state $meta is carried by the bar"
done

# The letter keys of the keyboard itself take the sticky modifiers too (tk-fb2294).
has "$bar" 'ShellKeyBar.onSoftCodeInput(' 'the service offers the keyboard keys to the bar'
has "$bar" 'public static boolean onSoftCodeInput(final int codePoint)' 'the bar takes a keyboard key'
has "$bar" '+++ b/java/src/com/android/inputmethod/latin/LatinIME.java' 'the service is patched'

# Sticky modifiers: tap is a one shot, double tap is locked, off otherwise.
has "$bar" 'STATE_ONE_SHOT' 'a tapped sticky modifier is a one shot'
has "$bar" 'STATE_LOCKED' 'a double tapped sticky modifier is locked'
# Auto repeat: scheduled while held, stopped on release, with an incremented repeat count.
has "$bar" 'repeatCount' 'the repeated events increment the repeat count'
has "$bar" 'postDelayed' 'the auto repeat is scheduled while a key is held'
has "$bar" 'removeCallbacks' 'the auto repeat stops on release'

# The final bar layout (tk-fb2294, owner orders 2026-12-31): one row only. The bar button is
# the first cell; tapping it replaces the rest of the row with the choice of categories, the
# way the ?123 key switches the keyboard; tapping a choice brings the keys of its category
# back, the current one just returns. The letters are never covered: the keypad panel, the
# keyboard area wrapper and the forwarder neutralisation are gone, and a category switch
# touches nothing of the sticky state, so the armed modifiers survive it.
python3 - "$bar" <<'PY'
import re, sys
text = open(sys.argv[1]).read()

def hunk(name, context=False):
    # The added lines (with the untouched context on demand) of the section about name.
    i = text.index(name)
    j = text.find('diff --git', i)
    if j == -1:
        j = len(text)
    return chr(10).join(line[1:] for line in text[i:j].splitlines()
        if (line.startswith('+') or (context and line.startswith(' '))) and line.strip())

java = hunk('+++ b/java/src/com/android/inputmethod/latin/shell/ShellKeyBar.java')
layout = hunk('+++ b/java/res/layout/shell_key_bar.xml')
frame = hunk('+++ b/java/res/layout/main_keyboard_frame.xml', True)

def one_d(name):
    m = re.search(re.escape(name) + r'\s*=\s*new Spec\[\]\s*\{(.*?)\n    \};', java, re.S)
    assert m, name + ' is missing from the bar class'
    return re.findall(r'R\.string\.shell_bar_label_(\w+)', m.group(1))

bar = one_d('static final Spec[] CAT_BASE')
assert bar == ['esc', 'tab', 'ctrl', 'alt', 'left', 'down', 'up', 'right', 'home', 'end'], \
    'the Base row holds ' + str(bar)
edit = one_d('static final Spec[] CAT_EDIT')
want_edit = ['altgr', 'shift', 'super', 'fn', 'shift_tab', 'bksp', 'del', 'ins', 'enter',
    'pageup', 'pagedown', 'copy', 'paste', 'sel', 'ctrl_left', 'ctrl_up', 'ctrl_down',
    'ctrl_right', 'shift_pageup', 'shift_pagedown']
assert sorted(edit) == sorted(want_edit), 'the Edit row holds ' + str(edit)
fkeys = one_d('static final Spec[] CAT_FKEYS')
assert sorted(fkeys) == sorted('f%d' % n for n in range(1, 13)), 'the F-Keys row holds ' + str(fkeys)
syms = one_d('static final Spec[] CAT_SYMBOLS')
assert len(syms) == 30 and len(set(syms)) == 30, 'the Sym row holds ' + str(syms)
cmd = one_d('static final Spec[] CAT_COMMANDS')
assert len(cmd) == 17 and len(set(cmd)) == 17, 'the Cmd row holds ' + str(cmd)
assert java.count('static final Spec[] CAT_') == 5, 'unexpected category rows'
picks = one_d('static final Spec[] PICKER_SPECS')
assert picks == ['base', 'page_edit', 'page_fkeys', 'page_sym', 'page_cmd'], \
    'the choice row holds ' + str(picks)
assert 'static final Spec[][][]' not in java, 'the keypad pages of two rows are gone'
# No key lost and none left out of its row; the choice names and the bar button included.
every = set(bar) | set(edit) | set(fkeys) | set(syms) | set(cmd) \
    | {'bar', 'base', 'page_edit', 'page_fkeys', 'page_sym', 'page_cmd'}
labels = set(re.findall(r'R\.string\.shell_bar_label_(\w+)', java))
orphan = labels - every
assert not orphan, 'keys outside the rows: ' + str(sorted(orphan))
# Equal weights are gone: the keys take the width their label needs and the row
# scrolls; only the scroller keeps a weight, it fills the row after the fixed bar
# button (owner order 2027-01-01).
assert '0.8f' not in java, 'the bar row does not give every key the same width'
assert 'cellParams(gap, 1f)' not in java, 'the shrink-to-fit equal cells stay'
assert 'mScroller.addView(mPickerKey' not in java, 'the bar button must be outside the scroll'
# No keypad panel any more: the letters are never covered.
for token in ('buildPanel', 'toggleKeypad', 'keypadPanelShown', 'mPanel', 'keypad_area'):
    assert token not in java, 'the keypad panel remnants: ' + token
assert '+++ b/java/src/com/android/inputmethod/latin/InputView.java' not in text, \
    'the forwarder neutralisation patch came back'
assert 'keypadPanelShown' not in text, 'the panel state is still published'
assert 'keypad_area' not in frame, 'the keyboard area wrapper is still in the frame'
assert 'setAutoSizeTextTypeUniformWithConfiguration' not in java, 'the bar keeps autosize'
# One row only in the bar layout: the choice is the same row with other content, not a row more.
assert layout.count('android:layout_height="@dimen/shell_bar_row_height"') == 1, \
    'the bar layout is not a single row'
# The switch: the bar button rebuilds the same row in place, and a switch touches nothing of
# the sticky state, so the armed modifiers survive it.
for token in ('static final Spec[][] CATEGORIES', 'static final Spec[] PICKER_SPECS'):
    assert token in java, 'the categories are not a table the code walks: ' + token
m = re.search(r'private void buildRow\(\) \{(.*?)\n    \}', java, re.S)
assert m, 'buildRow is missing from the bar class'
for token in ('removeAllViews', 'mPicking ?', 'CATEGORIES[mCategory]', 'Spec.picker(',
        'refreshStickyVisuals()', 'mKeysRow.removeAllViews()', 'row.addView(mPickerKey',
        'new HorizontalScrollView(', 'scrollTo(0, 0)'):
    assert token in m.group(1), 'buildRow misses ' + token
assert 'consumeOneShots()' not in m.group(1), 'the switch must not consume the sticky state'
m = re.search(r'private void togglePicker\(\) \{(.*?)\n    \}', java, re.S)
assert m, 'togglePicker is missing from the bar class'
assert 'consumeOneShots()' not in m.group(1), 'the bar button must not consume the sticky state'
m = re.search(r'private void pickCategory\(final int category\) \{(.*?)\n    \}', java, re.S)
assert m, 'pickCategory is missing from the bar class'
for token in ('mCategory = category', 'mPicking = false', 'buildRow()'):
    assert token in m.group(1), 'pickCategory misses ' + token
assert 'consumeOneShots()' not in m.group(1), 'picking must not consume the sticky state'
for kind in ('KIND_PICKER', 'KIND_CATEGORY'):
    m = re.search(r'case Spec\.' + kind + r': \{(.*?)\n                \}', java, re.S)
    assert m, 'the ' + kind + ' case is missing from activate()'
    assert 'consumeOneShots()' not in m.group(1), kind + ' consumes the sticky state'
# The 48 dp cells, the one fixed label size and the swipe contract (owner order
# 2027-01-01): keys at least 48 dp wide and high, one readable size for every label,
# and a repeating key schedules its first fire on the touch down, so a swipe that
# takes the touch fires nothing while a tap and a hold still do.
for token in ('LABEL_SIZE_SP', 'COMPLEX_UNIT_SP', 'setMinimumWidth(',
        'R.dimen.shell_bar_key_min'):
    assert token in java, 'the 48 dp keys miss ' + token
for token in ('fitLabels(', 'labelsFit(', 'collectLabels(', 'barRow(', 'onSizeChanged',
        'LABEL_SIZE_STEP_SP', 'LABEL_SIZE_FLOOR_SP'):
    assert token not in java, 'the shrink-to-fit sizing stays: ' + token
m = re.search(r'private KeyView\(final Context context, final Spec spec, '
        r'final boolean stateful\) \{(.*?)\n        \}', java, re.S)
assert m, 'the KeyView constructor is missing from the bar class'
for token in ('setTextSize(TypedValue.COMPLEX_UNIT_SP, LABEL_SIZE_SP)', 'setMinimumWidth('):
    assert token in m.group(1), 'the KeyView 48 dp cell misses ' + token
m = re.search(r'case MotionEvent\.ACTION_DOWN:\n(.*?)\n                    return true;',
        java, re.S)
assert m, 'the touch DOWN case is missing from the bar class'
assert 'sendCode(' not in m.group(1), 'a swipe that starts on a key must not fire it'
assert 'mFirstFire' in m.group(1), 'the hold-to-repeat keys do not schedule the first fire'
m = re.search(r'case MotionEvent\.ACTION_CANCEL:\n(.*?)\n                    return true;',
        java, re.S)
assert m, 'the touch CANCEL case is missing from the bar class'
assert 'removeCallbacks(mFirstFire' in m.group(1),     'a scroll that takes the touch must not fire the scheduled key'
PY

# Theme: attributes, never literals. The keys are at least 48 dp and the row scrolls
# horizontally; the bar button stays fixed first (owner order 2027-01-01).
has "$bar" 'android.R.style.Theme_DeviceDefault_DayNight' 'the bar follows the light and dark theme'
has "$bar" 'android.R.attr.colorBackground' 'its background is a theme attribute'
has "$bar" 'HorizontalScrollView' 'the keys row scrolls horizontally'
has "$bar" '<dimen name="shell_bar_row_height">48dp</dimen>' 'the keys are 48 dp high'
has "$bar" '<dimen name="shell_bar_key_min">48dp</dimen>' 'the keys are at least 48 dp wide'
has "$bar" 'LABEL_SIZE_SP' 'one readable label size, fixed'
has "$bar" 'scrollTo(0, 0)' 'a switch scrolls the row back to its start'
! grep -qE 'FadingEdge' "$bar" || die 'decorative fading edges on the scrolled row'
! grep -qE '^\+.*(#[0-9a-fA-F]{6}|0x[0-9a-fA-F]{8}|Color\.(WHITE|BLACK|GRAY))' "$bar" \
    || die 'the shell key bar hardcodes a colour'
! grep -qE '^\+.*(displayId|DisplayId) *(==|=) *[0-9]' "$bar" \
    || die 'the shell key bar hardcodes a display id'
# A built-in panel is told by the connection of its product info, never by a name.
has "$bar" 'DeviceProductInfo.CONNECTION_TO_SINK_BUILT_IN' 'only a built-in panel shows the bar'

# Every key the owner ordered, as a resource the code really reads.
for k in esc tab shift_tab bksp del ins enter left up down right home end pageup pagedown \
    ctrl alt altgr shift super fn copy paste sel; do
    has "$bar" "R.string.shell_bar_label_$k" "the key R.string.shell_bar_label_$k is wired"
done
for k in ctrl_c ctrl_d ctrl_z ctrl_l ctrl_a ctrl_e ctrl_u ctrl_k ctrl_w ctrl_y ctrl_r ctrl_s \
    ctrl_q ctrl_backslash alt_b alt_f alt_dot ctrl_left ctrl_up ctrl_down ctrl_right \
    shift_pageup shift_pagedown; do
    has "$bar" "R.string.shell_bar_label_$k" "the combo key R.string.shell_bar_label_$k is wired"
done
for k in pipe slash backslash minus underscore tilde grave dollar ampersand semicolon colon \
    asterisk question exclamation number_sign equals less greater left_bracket \
    right_bracket left_brace right_brace left_paren right_paren apostrophe \
    double_quote circumflex percent at plus; do
    has "$bar" "R.string.shell_bar_label_$k" "the symbol R.string.shell_bar_label_$k is wired"
done
for f in 1 2 3 4 5 6 7 8 9 10 11 12; do
    has "$bar" "KEYCODE_F$f" "F$f is in the bar"
    has "$bar" "R.string.shell_bar_label_f$f" "the label of F$f is wired"
done

# The keys are pinned by label value and by resource reference, in one check.
python3 - "$bar" <<'PY'
import re, sys, xml.etree.ElementTree as ET
text = open(sys.argv[1]).read()
values, java, xmls = [], [], []
in_file = ""
for line in text.splitlines():
    if line.startswith('+++ '):
        in_file = line[4:]
        continue
    if line.startswith('+') and in_file in ('b/java/res/values/shell_bar.xml',
            'b/java/src/com/android/inputmethod/latin/shell/ShellKeyBar.java'):
        (values if in_file.endswith("shell_bar.xml") else java).append(line[1:])
    elif line.startswith('+') and in_file.endswith('.xml'):
        xmls.append(line[1:])
xml_text = '<root>' + '\n'.join(v for v in values if not v.startswith('<?xml')) + '</root>'
root = ET.fromstring(xml_text)
def aapt_value(rendered):
    # aapt2 escapes backslash, apostrophe and quote inside string resources; compare
    # the value the resource renders, not the source text.
    out = []
    i = 0
    while i < len(rendered):
        c = rendered[i]
        if c == chr(92) and i + 1 < len(rendered):
            out.append(rendered[i + 1])
            i += 2
        else:
            out.append(c)
            i += 1
    return ''.join(out)
S = {n.get("name"): aapt_value(n.text or "") for n in root.iter("string")}
symbols = ['|','/','\\','-','_','~','`','$','&',';',':','*','?','!','#','=','<','>',
    '[',']','{','}','(',')',"'",'"','^','%','@','+']
names = ['pipe','slash','backslash','minus','underscore','tilde','grave','dollar',
    'ampersand','semicolon','colon','asterisk','question','exclamation','number_sign',
    'equals','less','greater','left_bracket','right_bracket','left_brace','right_brace',
    'left_paren','right_paren','apostrophe','double_quote','circumflex','percent','at','plus']
assert sorted(S["shell_bar_label_" + n] for n in names) == sorted(symbols), "symbols differ"
for f in range(1, 13):
    assert S['shell_bar_label_f%d' % f] == 'F%d' % f, 'F labels differ'
expect = {
    'shell_bar_label_esc': 'Esc', 'shell_bar_label_tab': 'Tab',
    'shell_bar_label_shift_tab': '\u21e5', 'shell_bar_label_bksp': 'BkSp',
    'shell_bar_label_del': 'Del', 'shell_bar_label_ins': 'Ins',
    'shell_bar_label_enter': 'Enter', 'shell_bar_label_left': '\u2190',
    'shell_bar_label_up': '\u2191', 'shell_bar_label_down': '\u2193',
    'shell_bar_label_right': '\u2192', 'shell_bar_label_home': 'Home',
    'shell_bar_label_end': 'End', 'shell_bar_label_pageup': 'PgUp',
    'shell_bar_label_pagedown': 'PgDn', 'shell_bar_label_ctrl': 'Ctrl',
    'shell_bar_label_alt': 'Alt', 'shell_bar_label_altgr': 'AltGr',
    'shell_bar_label_shift': 'Shift', 'shell_bar_label_super': 'Super',
    'shell_bar_label_fn': 'Fn', 'shell_bar_label_copy': 'Copy',
    'shell_bar_label_paste': 'Paste', 'shell_bar_label_sel': 'Sel',
    'shell_bar_label_base': 'Base',
    'shell_bar_label_bar': 'Bar',
    'shell_bar_label_ctrl_c': 'Ctrl+C', 'shell_bar_label_ctrl_d': 'Ctrl+D',
    'shell_bar_label_ctrl_z': 'Ctrl+Z', 'shell_bar_label_ctrl_l': 'Ctrl+L',
    'shell_bar_label_ctrl_a': 'Ctrl+A', 'shell_bar_label_ctrl_e': 'Ctrl+E',
    'shell_bar_label_ctrl_u': 'Ctrl+U', 'shell_bar_label_ctrl_k': 'Ctrl+K',
    'shell_bar_label_ctrl_w': 'Ctrl+W', 'shell_bar_label_ctrl_y': 'Ctrl+Y',
    'shell_bar_label_ctrl_r': 'Ctrl+R', 'shell_bar_label_ctrl_s': 'Ctrl+S',
    'shell_bar_label_ctrl_q': 'Ctrl+Q', 'shell_bar_label_ctrl_backslash': 'Ctrl+\\',
    'shell_bar_label_alt_b': 'Alt+B', 'shell_bar_label_alt_f': 'Alt+F',
    'shell_bar_label_alt_dot': 'Alt+.',
    'shell_bar_label_ctrl_left': 'Ctrl+\u2190', 'shell_bar_label_ctrl_up': 'Ctrl+\u2191',
    'shell_bar_label_ctrl_down': 'Ctrl+\u2193', 'shell_bar_label_ctrl_right': 'Ctrl+\u2192',
    'shell_bar_label_shift_pageup': 'Shift+PgUp', 'shell_bar_label_shift_pagedown': 'Shift+PgDn',
}
for key, want in expect.items():
    assert S.get(key) == want, "%s is %s, wanted %s" % (key, S.get(key), want)
refs = set(re.findall(r'R\.(string|dimen|id)\.(\w+)', '\n'.join(java)))
wanted = set(expect) | set("shell_bar_label_" + n for n in names) | {"shell_bar_label_f%d" % f for f in range(1, 13)}
missing = [n for n in wanted if ('string', n) not in refs]
assert not missing, "labels the bar never reads: %s" % sorted(missing)
names_all = set(re.findall(r'<string name="(\w+)"', '\n'.join(values)))
bad = [n for n in names_all if ('<string name="%s" translatable="false"' % n) not in '\n'.join(values)]
assert not bad, "strings not marked translatable=false: %s" % sorted(bad)
declared = {'string': names_all,
    'dimen': set(re.findall(r'<dimen name="(\w+)"', '\n'.join(values))),
    'id': set(re.findall(r'@\+?id/(\w+)', '\n'.join(java)))
        | set(re.findall(r'@\+id/(\w+)', '\n'.join(xmls)))}
unbacked = [kind + "." + n for kind, n in refs if n not in declared[kind]]
assert not unbacked, "resources the code reads but the values lack: %s" % sorted(unbacked)
assert 'shell_bar_desc_bar' in names_all and 'shell_bar_desc_base' in names_all, 'the bar and base descriptions are missing'
assert len([n for n in names_all if n.startswith('shell_bar_desc_')]) >= 40, 'descriptions are missing'
PY

# The XML the patch creates is well formed: a malformed values file silently drops the
# resource at build time (tk-07c392).
targets=$(patch_targets "$bar")
while IFS= read -r path; do
    case $path in
        *.xml) python3 - "$bar" "$path" <<'PY'
import sys, xml.parsers.expat
# Read the patch file: the argument is a path, not the patch text itself.
patch = open(sys.argv[1]).read()
path = sys.argv[2]
out, in_file, full = [], False, False
for line in patch.splitlines():
    if line.startswith('+++ '):
        in_file = line[4:] == "b/" + path
        continue
    if in_file and line.startswith("+"):
        payload = line[1:]
        if not payload.startswith('<?xml'):
            out.append(payload)
        else:
            full = True
# A fragment of a modified file carries android: attributes without the root namespace
# declaration, and may hold several top-level elements that the upstream document wraps:
# this checks well formedness, not namespace resolution. A payload that is a whole
# resource file, marked by its xml declaration, stays one document.
if not full:
    out = ['<patch-fragment>'] + out + ['</patch-fragment>']
parser = xml.parsers.expat.ParserCreate()
parser.Parse("\n".join(out), True)
print(path + ": xml ok")
PY
        ;;
    esac
done <<EOF
$targets
EOF

# On the pristine revision of the synced tree, when this host has one: the bar alone
# applies, and it applies after the other LatinIME patches in the build order. git apply
# runs on a plain directory: the fixture holds no history, is only fed pristine copies of
# the tree files, and is wiped when the test exits.
tree=${ASTRALOID_HOME:-$HOME/.cache/astraloid}/tree
lat=$tree/packages/inputmethods/LatinIME
if [ -e "$lat/.git" ]; then
    head=$tmp/head
    pristine_targets() {
        {
            patch_targets "$bar"
            patch_targets "$ime"
            patch_targets "$mirror"
        } | sort -u | while IFS= read -r path; do
            [ -n "$path" ] || continue
            if git -C "$lat" cat-file -e "HEAD:$path" 2>/dev/null; then
                mkdir -p "$head/$(dirname "$path")"
                git -C "$lat" show "HEAD:$path" > "$head/$path"
            fi
        done
    }
    fetch_head() {
        rm -rf "$head"
        mkdir -p "$head"
        pristine_targets
    }
    fetch_head
    if git -C "$head" apply --check "$bar"; then
        git -C "$head" apply "$bar"
    else
        die 'the shell key bar does not apply to the synced tree: regenerate it'
    fi
    fetch_head
    if git -C "$head" apply "$mirror" && git -C "$head" apply "$ime"; then
        git -C "$head" apply "$bar"
    else
        die 'the shell key bar does not apply after the other LatinIME patches: regenerate it'
    fi
    # The bar class compiles against the tree own framework, with one stub of the
    # resource names the code reads.
    javac=$tree/prebuilts/jdk/jdk21/linux-x86/bin/javac
    fwjar=$tree/out/soong/.intermediates/frameworks/base/framework-minus-apex/android_common/combined/framework.jar
    if [ -x "$javac" ] && [ -f "$fwjar" ]; then
        src=$head/java/src/com/android/inputmethod/latin/shell/ShellKeyBar.java
        python3 - "$src" > "$tmp/R.java" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
used = set(re.findall(r'R\.(string|dimen|id)\.(\w+)', text))
print('package com.android.inputmethod.latin;')
print('public final class R {')
for kind in ('string', 'dimen', 'id'):
    # The nested R classes keep the Android names in lower case.
    print('    public static final class %s {' % kind)
    for name in sorted(n for k, n in used if k == kind):
        print("        public static final int %s = 1;" % name)
    print('    }')
print('}')
PY
        "$javac" -cp "$fwjar" -d "$tmp/classes" "$src" "$tmp/R.java" \
            || die 'the shell key bar does not compile against the tree framework'
        echo 'shell-keys: the bar compiles with the tree javac'
    else
        echo 'shell-keys: no tree javac or framework.jar here: the bar was not compiled'
    fi
    echo 'shell-keys: the patch applies alone and after the other LatinIME patches'
else
    echo 'shell-keys: no synced tree here: the patch was not applied to it'
fi

# The runner runs this file.
has "$root/tests/test.sh" "bash \"\$root/tests/ime-pin/shell-keys.sh\"" 'the runner runs the shell key bar tests'

printf 'shell-keys: ok\n'
