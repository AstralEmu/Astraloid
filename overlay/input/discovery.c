/* SPDX-License-Identifier: MPL-2.0
 * Runtime pad discovery and virtual-gamepad mirroring, kept free of syscalls so
 * the host tests can feed it measured capability bitmaps and absinfo records.
 *
 * No event number is ever hardcoded: the caller enumerates /dev/input, reads
 * EVIOCGNAME/EVIOCGBIT/EVIOCGABS for each node, and scores the result here.
 * The same capability record drives UI_SET_* on the virtual gamepad, so every
 * axis and range of the physical source is mirrored instead of a fixed list.
 */
#include "input.h"

/* Multi-touch axes must never turn the virtual gamepad into a touch device. */
#define ABS_MT_FIRST 0x2f
#define ABS_MT_LAST  0x3a

static char lower_ascii(char c) {
    if (c >= 'A' && c <= 'Z') return (char)(c - 'A' + 'a');
    return c;
}

static int name_contains_ci(const char *haystack, const char *needle) {
    int i, j;
    for (i = 0; haystack[i]; i++) {
        for (j = 0; needle[j]; j++) {
            if (lower_ascii(haystack[i + j]) != lower_ascii(needle[j])) break;
        }
        if (!needle[j]) return 1;
    }
    return 0;
}

static int name_equals_ci(const char *a, const char *b) {
    int i = 0;
    for (;;) {
        char ca = lower_ascii(a[i]);
        char cb = lower_ascii(b[i]);
        if (ca != cb) return 0;
        if (!ca) return 1;
        i++;
    }
}

int bit_test(const u8 *bits, int code) {
    if (code < 0 || code >= CAP_BYTES * 8) return 0;
    return (bits[code >> 3] & (1 << (code & 7))) != 0;
}

int dirent_is_event(const char *name) {
    int i;
    static const char prefix[] = "event";
    for (i = 0; i < 5; i++) {
        if (name[i] != prefix[i]) return 0;
    }
    if (!name[5]) return 0;
    for (i = 5; name[i]; i++) {
        if (name[i] < '0' || name[i] > '9') return 0;
    }
    return 1;
}

/* A mapping source is a gamepad, not a touchscreen, keyboard or another
 * virtual pad:
 *   - at least one EV_KEY code in the BTN_GAMEPAD block (304..319),
 *   - at least two EV_ABS axes,
 *   - a name that is not one of the virtual devices this helper creates. */
int pad_score(const struct pad_caps *caps) {
    int code, gp_buttons = 0, abs_axes = 0, score;

    if (name_contains_ci(caps->name, "virtual")) return -1;
    if (name_contains_ci(caps->name, "touchscreen")) return -1;
    if (name_contains_ci(caps->name, "touch screen")) return -1;

    for (code = BTN_GAMEPAD_FIRST; code <= BTN_GAMEPAD_LAST; code++) {
        if (bit_test(caps->keybits, code)) gp_buttons++;
    }
    for (code = 0; code < CAP_BYTES * 8; code++) {
        if (bit_test(caps->absbits, code)) abs_axes++;
    }
    if (gp_buttons < 1 || abs_axes < 2) return -1;

    score = 100 + gp_buttons;
    if (name_equals_ci(caps->name, "Xbox Wireless Controller")) score += 50;
    else if (name_contains_ci(caps->name, "xbox")) score += 30;
    else if (name_contains_ci(caps->name, "controller")) score += 20;
    else if (name_contains_ci(caps->name, "gamepad")) score += 15;
    if (name_contains_ci(caps->name, "odin")) score += 10;
    return score;
}

int gp_axis_plan(const struct pad_caps *caps, struct pad_axis *out, int max) {
    int i, n = 0;
    for (i = 0; i < caps->axis_count && n < max; i++) {
        const struct pad_axis *a = &caps->axes[i];
        if ((int)a->code > ABS_MAX) continue;
        if (a->minimum >= a->maximum) continue;
        if ((int)a->code >= ABS_MT_FIRST && (int)a->code <= ABS_MT_LAST) continue;
        out[n].code = a->code;
        out[n].minimum = a->minimum;
        out[n].maximum = a->maximum;
        out[n].fuzz = a->fuzz;
        out[n].flat = a->flat;
        out[n].resolution = a->resolution;
        n++;
    }
    return n;
}
