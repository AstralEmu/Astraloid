/* SPDX-License-Identifier: MPL-2.0
 * Host tests for the pure part of thor-input. Every check is a real assertion
 * on a value produced by the engine, not a smoke test.
 */
#include <stdio.h>
#include <string.h>
#include "input.h"

/* ---- capture sink replacing the target's uinput writes ---- */
struct captured {
    int dev;
    u16 type;
    u16 code;
    s32 value;
};

static struct captured captured[8192];
static int captured_count;

void pl_emit(int dev, u16 type, u16 code, s32 value) {
    if (captured_count < (int)(sizeof(captured) / sizeof(captured[0]))) {
        captured[captured_count].dev = dev;
        captured[captured_count].type = type;
        captured[captured_count].code = code;
        captured[captured_count].value = value;
    }
    captured_count++;
}

static void cap_reset(void) { captured_count = 0; }

static int cap_has(int dev, int type, int code, int value) {
    int i;
    for (i = 0; i < captured_count; i++) {
        if (captured[i].dev == dev && captured[i].type == type
            && captured[i].code == code && captured[i].value == value) return 1;
    }
    return 0;
}

static int cap_count(int dev, int type, int code) {
    int i, n = 0;
    for (i = 0; i < captured_count; i++) {
        if (captured[i].dev == dev && captured[i].type == type
            && captured[i].code == code) n++;
    }
    return n;
}

/* ---- assertion framework ---- */
static int failures;
static int checks;

#define CHECK(cond) do { \
    checks++; \
    if (!(cond)) { \
        failures++; \
        printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    } \
} while (0)

#define CHECK_EQ(got, want) do { \
    long g_ = (long)(got), w_ = (long)(want); \
    checks++; \
    if (g_ != w_) { \
        failures++; \
        printf("FAIL %s:%d: %s == %ld, expected %ld\n", __FILE__, __LINE__, #got, g_, w_); \
    } \
} while (0)

/* ---- helpers ---- */
static void set_bit(u8 *bits, int code) {
    if (code >= 0 && code < CAP_BYTES * 8) bits[code >> 3] |= (u8)(1 << (code & 7));
}

static void caps_reset(struct pad_caps *c) {
    memset(c, 0, sizeof(*c));
}

static void make_xbox(struct pad_caps *c) {
    int code;
    caps_reset(c);
    strcpy(c->name, "Xbox Wireless Controller");
    for (code = BTN_GAMEPAD_FIRST; code <= BTN_GAMEPAD_LAST; code++) set_bit(c->keybits, code);
    set_bit(c->absbits, ABS_X);  set_bit(c->absbits, ABS_Y);
    set_bit(c->absbits, ABS_Z);  set_bit(c->absbits, ABS_RX);
    set_bit(c->absbits, ABS_RY); set_bit(c->absbits, ABS_RZ);
    set_bit(c->absbits, ABS_HAT0X); set_bit(c->absbits, ABS_HAT0Y);
    c->axis_count = 8;
    c->axes[0].code = ABS_X;    c->axes[0].minimum = -32767; c->axes[0].maximum = 32767;
    c->axes[0].fuzz = 16; c->axes[0].flat = 128;
    c->axes[1].code = ABS_Y;    c->axes[1].minimum = -32767; c->axes[1].maximum = 32767;
    c->axes[1].fuzz = 16; c->axes[1].flat = 128;
    c->axes[2].code = ABS_Z;    c->axes[2].minimum = 0; c->axes[2].maximum = 255;
    c->axes[3].code = ABS_RX;   c->axes[3].minimum = -32767; c->axes[3].maximum = 32767;
    c->axes[3].fuzz = 16; c->axes[3].flat = 128;
    c->axes[4].code = ABS_RY;   c->axes[4].minimum = -32767; c->axes[4].maximum = 32767;
    c->axes[4].fuzz = 16; c->axes[4].flat = 128;
    c->axes[5].code = ABS_RZ;   c->axes[5].minimum = 0; c->axes[5].maximum = 255;
    c->axes[6].code = ABS_HAT0X; c->axes[6].minimum = -1;  c->axes[6].maximum = 1;
    c->axes[7].code = ABS_HAT0Y; c->axes[7].minimum = -1;  c->axes[7].maximum = 1;
}

static void setup_mapping(struct mapping *m) {
    mapping_init(m);
    m->have_touch = 1;
    m->have_gp = 1;
    m->have_kb = 1;
    m->have_ms = 1;
    m->tf.swap = 0; m->tf.flipx = 0; m->tf.flipy = 0;
    m->tf.logw = 1080; m->tf.logh = 1920;
    m->tf.raww = 1080; m->tf.rawh = 1920;
}

static void cmd(struct mapping *m, const char *line) {
    struct command_result r;
    mapping_command(m, line, &r);
}

/* ---- tests ---- */
static void test_transform(void) {
    struct transform tf;
    long rx, ry;

    memset(&tf, 0, sizeof(tf));
    tf.logw = 1080; tf.logh = 1920; tf.raww = 1080; tf.rawh = 1920;

    transform_to_raw(&tf, 100, 200, &rx, &ry);
    CHECK_EQ(rx, 100); CHECK_EQ(ry, 200);

    tf.swap = 1;
    transform_to_raw(&tf, 100, 200, &rx, &ry);
    CHECK_EQ(rx, 200); CHECK_EQ(ry, 100);
    tf.swap = 0;

    tf.flipx = 1;
    transform_to_raw(&tf, 100, 200, &rx, &ry);
    CHECK_EQ(rx, 979); CHECK_EQ(ry, 200);
    tf.flipx = 0;

    tf.flipy = 1;
    transform_to_raw(&tf, 100, 200, &rx, &ry);
    CHECK_EQ(rx, 100); CHECK_EQ(ry, 1719);
    tf.flipy = 0;

    transform_to_raw(&tf, -5, -7, &rx, &ry);
    CHECK_EQ(rx, 0); CHECK_EQ(ry, 0);

    tf.raww = 100; tf.rawh = 50;
    transform_to_raw(&tf, 500, 500, &rx, &ry);
    CHECK_EQ(rx, 99); CHECK_EQ(ry, 49);

    tf.swap = 1; tf.flipx = 1; tf.flipy = 1;
    tf.logw = 1080; tf.logh = 1920; tf.raww = 1080; tf.rawh = 1920;
    transform_to_raw(&tf, 100, 200, &rx, &ry);
    /* swap -> (200,100); flipx -> 879; flipy -> 1819 */
    CHECK_EQ(rx, 879); CHECK_EQ(ry, 1819);
}

static void test_pad_score(void) {
    struct pad_caps c;
    int xbox, generic;

    make_xbox(&c);
    xbox = pad_score(&c);
    CHECK_EQ(xbox, 165); /* 100 + 15 gamepad buttons + 50 exact name */

    caps_reset(&c);
    strcpy(c.name, "Generic Gamepad");
    set_bit(c.keybits, 304); set_bit(c.keybits, 305);
    set_bit(c.absbits, ABS_X); set_bit(c.absbits, ABS_Y);
    generic = pad_score(&c);
    CHECK_EQ(generic, 117); /* 100 + 2 buttons + 15 name */
    CHECK(generic < xbox);

    caps_reset(&c);
    strcpy(c.name, "Some Controller");
    set_bit(c.keybits, 304); set_bit(c.keybits, 305);
    set_bit(c.absbits, ABS_X); set_bit(c.absbits, ABS_Y);
    CHECK_EQ(pad_score(&c), 122); /* 100 + 2 + 20 */

    caps_reset(&c);
    strcpy(c.name, "Odin Controller");
    set_bit(c.keybits, 304);
    set_bit(c.absbits, ABS_X); set_bit(c.absbits, ABS_Y);
    CHECK_EQ(pad_score(&c), 131); /* 100 + 1 + 20 + 10 */

    /* Touchscreen: BTN_TOUCH and MT axes only. */
    caps_reset(&c);
    strcpy(c.name, "fts_ts");
    set_bit(c.keybits, BTN_TOUCH);
    set_bit(c.absbits, ABS_MT_SLOT);
    set_bit(c.absbits, ABS_MT_POSITION_X);
    set_bit(c.absbits, ABS_MT_POSITION_Y);
    set_bit(c.absbits, ABS_MT_TRACKING_ID);
    CHECK_EQ(pad_score(&c), -1);

    /* Keyboard: no axes. */
    caps_reset(&c);
    strcpy(c.name, "gpio-keys");
    set_bit(c.keybits, 1);
    set_bit(c.keybits, 2);
    set_bit(c.keybits, 304); /* even a gamepad button is not enough without axes */
    CHECK_EQ(pad_score(&c), -1);

    /* Our own virtual gamepad must never be picked up. */
    make_xbox(&c);
    strcpy(c.name, "Thor Virtual Gamepad");
    CHECK_EQ(pad_score(&c), -1);

    /* Name alone is not a capability. */
    caps_reset(&c);
    strcpy(c.name, "Xbox Wireless Controller");
    CHECK_EQ(pad_score(&c), -1);

    /* One axis is not enough. */
    caps_reset(&c);
    strcpy(c.name, "Odd Pad");
    set_bit(c.keybits, 304);
    set_bit(c.absbits, ABS_X);
    CHECK_EQ(pad_score(&c), -1);
}

static void test_dirent(void) {
    CHECK_EQ(dirent_is_event("event0"), 1);
    CHECK_EQ(dirent_is_event("event6"), 1);
    CHECK_EQ(dirent_is_event("event123"), 1);
    CHECK_EQ(dirent_is_event("event"), 0);
    CHECK_EQ(dirent_is_event("eventx"), 0);
    CHECK_EQ(dirent_is_event("event6x"), 0);
    CHECK_EQ(dirent_is_event("mouse0"), 0);
    CHECK_EQ(dirent_is_event("by-id"), 0);
    CHECK_EQ(dirent_is_event(""), 0);
    CHECK_EQ(dirent_is_event("."), 0);
    CHECK_EQ(dirent_is_event(".."), 0);
}

static void test_gp_axis_plan(void) {
    struct pad_caps c;
    struct pad_axis out[MAX_PAD_AXES];
    int n, i, found3 = 0, found2 = 0, found_mt = 0, found64 = 0;

    make_xbox(&c);
    n = gp_axis_plan(&c, out, MAX_PAD_AXES);
    CHECK_EQ(n, 8);
    for (i = 0; i < n; i++) {
        if (out[i].code == ABS_RX) {
            found3 = 1;
            CHECK_EQ(out[i].minimum, -32767);
            CHECK_EQ(out[i].maximum, 32767);
            CHECK_EQ(out[i].fuzz, 16);
            CHECK_EQ(out[i].flat, 128);
        }
        if (out[i].code == ABS_Z) {
            found2 = 1;
            CHECK_EQ(out[i].minimum, 0);
            CHECK_EQ(out[i].maximum, 255);
        }
        if (out[i].code == ABS_MT_POSITION_X) found_mt = 1;
        if (out[i].code > ABS_MAX) found64 = 1;
    }
    CHECK(found3); /* right-stick X (ABS_RX=3) is mirrored */
    CHECK(found2); /* trigger (ABS_Z=2) is mirrored */
    CHECK(!found_mt);
    CHECK(!found64);

    /* Malformed and non-gamepad axes are dropped, valid ones survive. */
    c.axes[c.axis_count].code = ABS_RY;      c.axes[c.axis_count].minimum = 5;  c.axes[c.axis_count].maximum = 1;  c.axis_count++;
    c.axes[c.axis_count].code = ABS_RZ;      c.axes[c.axis_count].minimum = 7;  c.axes[c.axis_count].maximum = 7;  c.axis_count++;
    c.axes[c.axis_count].code = ABS_MT_SLOT; c.axes[c.axis_count].minimum = 0;  c.axes[c.axis_count].maximum = 9;  c.axis_count++;
    c.axes[c.axis_count].code = 64;          c.axes[c.axis_count].minimum = 0;  c.axes[c.axis_count].maximum = 9;  c.axis_count++;
    n = gp_axis_plan(&c, out, MAX_PAD_AXES);
    CHECK_EQ(n, 8);

    n = gp_axis_plan(&c, out, 3);
    CHECK_EQ(n, 3);
}

static void test_mapping_hold(void) {
    struct mapping m;
    setup_mapping(&m);
    cmd(&m, "e 1 304 h 100 200");
    CHECK_EQ(m.entry_count, 1);
    CHECK_EQ(m.entries[0].slot, 0);

    cap_reset();
    mapping_apply_event(&m, EV_KEY, 304, 1);
    CHECK_EQ(m.slot_active[0], 1);
    CHECK_EQ(m.active_count, 1);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_SLOT, 0));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, 1));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 100));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 200));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TOUCH_MAJOR, 24));
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 1));
    CHECK(cap_has(DEV_TOUCH, EV_SYN, SYN_REPORT, 0));

    cap_reset();
    mapping_apply_event(&m, EV_KEY, 304, 0);
    CHECK_EQ(m.slot_active[0], 0);
    CHECK_EQ(m.active_count, 0);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1));
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0));
    CHECK(cap_has(DEV_TOUCH, EV_SYN, SYN_REPORT, 0));
}

static void test_mapping_remap(void) {
    struct mapping m;

    setup_mapping(&m);
    cmd(&m, "e 1 304 b 305 0");
    cap_reset();
    mapping_apply_event(&m, EV_KEY, 304, 1);
    CHECK(cap_has(DEV_GP, EV_KEY, 305, 1));
    CHECK(cap_has(DEV_GP, EV_SYN, SYN_REPORT, 0));
    cap_reset();
    mapping_apply_event(&m, EV_KEY, 304, 0);
    CHECK(cap_has(DEV_GP, EV_KEY, 305, 0));

    setup_mapping(&m);
    cmd(&m, "e 1 306 k 30 0");
    cap_reset();
    mapping_apply_event(&m, EV_KEY, 306, 1);
    CHECK(cap_has(DEV_KB, EV_KEY, 30, 1));
    mapping_apply_event(&m, EV_KEY, 306, 0);
    CHECK(cap_has(DEV_KB, EV_KEY, 30, 0));

    setup_mapping(&m);
    cmd(&m, "e 1 307 c 272 0");
    cap_reset();
    mapping_apply_event(&m, EV_KEY, 307, 1);
    CHECK(cap_has(DEV_MS, EV_KEY, 272, 1));
    mapping_apply_event(&m, EV_KEY, 307, 0);
    CHECK(cap_has(DEV_MS, EV_KEY, 272, 0));

    /* A direction on an ABS source: only the matching half fires. */
    setup_mapping(&m);
    cmd(&m, "e 3 16 b 305 1");
    cap_reset();
    mapping_apply_event(&m, EV_ABS, 16, 1);
    CHECK(cap_has(DEV_GP, EV_KEY, 305, 1));
    mapping_apply_event(&m, EV_ABS, 16, 0);
    CHECK(cap_has(DEV_GP, EV_KEY, 305, 0));
    cap_reset();
    mapping_apply_event(&m, EV_ABS, 16, -1);
    CHECK_EQ(cap_count(DEV_GP, EV_KEY, 305), 0);
}

static void test_mapping_analog(void) {
    struct mapping m;
    setup_mapping(&m);
    cmd(&m, "e 3 0 a -32767 32767 4000 0 0 100 200");
    CHECK_EQ(m.entry_count, 1);
    CHECK_EQ(m.entries[0].cmin, -32767);
    CHECK_EQ(m.entries[0].cmax, 32767);
    CHECK_EQ(m.entries[0].dead, 4000);

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 0, 32767);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 100));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 200));
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 1));

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 0, 0);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 46));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 93));

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 0, -10000);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 30));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 60));

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 0, -32767);
    CHECK_EQ(m.slot_active[0], 0);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1));
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0));
}

static void test_mapping_circle(void) {
    struct mapping m;
    setup_mapping(&m);
    cmd(&m, "e 3 3 s -32767 32767 4000 500 500 100 4");
    CHECK_EQ(m.entry_count, 1);
    CHECK_EQ(m.entries[0].x1, 100);
    CHECK_EQ(m.entries[0].y1, 4);

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 3, 0);
    mapping_apply_event(&m, EV_ABS, 4, 0);
    CHECK_EQ(m.slot_active[0], 0);
    CHECK_EQ(cap_count(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X), 0);

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 3, 32767);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 556));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 500));

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 4, 32767);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 539));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 625));

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 3, 0);
    mapping_apply_event(&m, EV_ABS, 4, 0);
    CHECK_EQ(m.slot_active[0], 0);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1));
}

static void test_passthrough(void) {
    struct mapping m;

    /* Regression: ABS_RX/ABS_RY (3/4) must reach the virtual gamepad when no
     * layout entry claims them. The old fixed axis list swallowed them. */
    setup_mapping(&m);
    m.grab_want = 1;
    cap_reset();
    mapping_apply_event(&m, EV_ABS, ABS_RX, 12345);
    CHECK_EQ(m.gp_abs_pending, 1);
    CHECK(cap_has(DEV_GP, EV_ABS, ABS_RX, 12345));
    CHECK_EQ(cap_count(DEV_GP, EV_SYN, SYN_REPORT), 0); /* flushed at frame */

    cap_reset();
    mapping_apply_event(&m, EV_ABS, ABS_RY, -5000);
    CHECK(cap_has(DEV_GP, EV_ABS, ABS_RY, -5000));

    /* Not grabbed: physical events already reach Android, no mirror. */
    setup_mapping(&m);
    m.grab_want = 0;
    cap_reset();
    mapping_apply_event(&m, EV_ABS, ABS_RX, 12345);
    CHECK_EQ(cap_count(DEV_GP, EV_ABS, ABS_RX), 0);

    /* Unclaimed button mirrors to the virtual gamepad, with its own SYN. */
    setup_mapping(&m);
    m.grab_want = 1;
    cap_reset();
    mapping_apply_event(&m, EV_KEY, 309, 1);
    CHECK(cap_has(DEV_GP, EV_KEY, 309, 1));
    CHECK(cap_has(DEV_GP, EV_SYN, SYN_REPORT, 0));

    /* A claimed axis is fully absorbed, even when its state does not change. */
    setup_mapping(&m);
    m.grab_want = 1;
    cmd(&m, "e 3 3 m 0 10 100");
    cap_reset();
    mapping_apply_event(&m, EV_ABS, ABS_RX, 4000);
    CHECK_EQ(cap_count(DEV_GP, EV_ABS, ABS_RX), 0);
    CHECK_EQ(m.gp_abs_pending, 0);

    /* A whole-axis consumer absorbs the release too. */
    cap_reset();
    mapping_apply_event(&m, EV_ABS, ABS_RX, 0);
    CHECK_EQ(cap_count(DEV_GP, EV_ABS, ABS_RX), 0);

    /* A directional remap claims only its half: the opposite direction and the
     * centre still reach the virtual gamepad, so D-pad up does not swallow
     * D-pad down. */
    setup_mapping(&m);
    m.grab_want = 1;
    cmd(&m, "e 3 17 b 305 -1");  /* HAT0Y up (negative) -> B */
    cap_reset();
    mapping_apply_event(&m, EV_ABS, 17, -1);
    CHECK(cap_has(DEV_GP, EV_KEY, 305, 1));
    CHECK_EQ(cap_count(DEV_GP, EV_ABS, 17), 0);
    cap_reset();
    mapping_apply_event(&m, EV_ABS, 17, 1);
    CHECK(cap_has(DEV_GP, EV_ABS, 17, 1));
    CHECK(cap_has(DEV_GP, EV_KEY, 305, 0));
    cap_reset();
    mapping_apply_event(&m, EV_ABS, 17, 0);
    CHECK(cap_has(DEV_GP, EV_ABS, 17, 0));

    /* Same for a directional touch mapping on a stick axis. */
    setup_mapping(&m);
    m.grab_want = 1;
    cmd(&m, "e 3 0 p 100 200");  /* LS X positive half -> touch */
    cap_reset();
    mapping_apply_event(&m, EV_ABS, 0, 20000);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 100));
    CHECK_EQ(cap_count(DEV_GP, EV_ABS, 0), 0);
    cap_reset();
    mapping_apply_event(&m, EV_ABS, 0, -20000);
    CHECK(cap_has(DEV_GP, EV_ABS, 0, -20000));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1));
}

static void test_release_all(void) {
    struct mapping m;
    setup_mapping(&m);
    cmd(&m, "e 1 304 h 100 200");
    cmd(&m, "e 1 305 b 306 0");
    cmd(&m, "e 1 307 k 30 0");
    cmd(&m, "e 1 308 c 272 0");
    cmd(&m, "e 1 309 d 0 15 0");

    mapping_apply_event(&m, EV_KEY, 304, 1);
    mapping_apply_event(&m, EV_KEY, 305, 1);
    mapping_apply_event(&m, EV_KEY, 307, 1);
    mapping_apply_event(&m, EV_KEY, 308, 1);
    mapping_apply_event(&m, EV_KEY, 309, 1);

    cap_reset();
    mapping_release_all(&m);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1));
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0));
    CHECK(cap_has(DEV_GP, EV_KEY, 306, 0));
    CHECK(cap_has(DEV_KB, EV_KEY, 30, 0));
    CHECK(cap_has(DEV_MS, EV_KEY, 272, 0));
    CHECK_EQ(m.entries[0].down, 0);
    CHECK_EQ(m.entries[1].down, 0);
    CHECK_EQ(m.entries[2].down, 0);
    CHECK_EQ(m.entries[3].down, 0);
    CHECK_EQ(m.entries[4].down, 0);
    CHECK_EQ(m.active_count, 0);
}

static void test_commands(void) {
    struct mapping m;
    struct command_result r;
    setup_mapping(&m);

    mapping_command(&m, "t 1 0 0 800 600", &r);
    CHECK_EQ(m.tf.swap, 1);
    CHECK_EQ(m.tf.logw, 800);
    CHECK_EQ(m.tf.logh, 600);

    mapping_command(&m, "o norm 0", &r);
    CHECK_EQ(m.norm_dpad, 0);
    mapping_command(&m, "o norm 1", &r);
    CHECK_EQ(m.norm_dpad, 1);

    mapping_command(&m, "g 1", &r);
    CHECK_EQ(r.grab_set, 1);
    CHECK_EQ(r.grab_value, 1);
    mapping_command(&m, "g 0", &r);
    CHECK_EQ(r.grab_set, 1);
    CHECK_EQ(r.grab_value, 0);

    mapping_command(&m, "e 1 304 p 100 200", &r);
    CHECK_EQ(m.entries[0].mode, 'h');
    CHECK_EQ(m.entries[0].cond, 1);
    CHECK_EQ(m.entries[0].x0, 100);
    CHECK_EQ(m.entries[0].y0, 200);
    CHECK_EQ(m.entries[0].slot, 0);

    mapping_command(&m, "e 1 305 n 101 201", &r);
    CHECK_EQ(m.entries[1].mode, 'h');
    CHECK_EQ(m.entries[1].cond, 2);
    CHECK_EQ(m.entries[1].slot, 1);

    mapping_command(&m, "e 3 3 s -32767 32767 4000 500 500 100 4", &r);
    CHECK_EQ(m.entries[2].mode, 's');
    CHECK_EQ(m.entries[2].cmin, -32767);
    CHECK_EQ(m.entries[2].cmax, 32767);
    CHECK_EQ(m.entries[2].dead, 4000);
    CHECK_EQ(m.entries[2].x0, 500);
    CHECK_EQ(m.entries[2].y0, 500);
    CHECK_EQ(m.entries[2].x1, 100);
    CHECK_EQ(m.entries[2].y1, 4);
    CHECK_EQ(m.entries[2].slot, 2);

    mapping_command(&m, "e 3 8 m 8 200 1", &r);
    CHECK_EQ(m.entries[3].mode, 'm');
    CHECK_EQ(m.entries[3].x0, 8);
    CHECK_EQ(m.entries[3].y0, 200);
    CHECK_EQ(m.entries[3].dead, 1);
    CHECK_EQ(m.entries[3].slot, 0); /* non-touch mode does not consume a slot */

    mapping_command(&m, "e 1 306 b 305 1", &r);
    CHECK_EQ(m.entries[4].mode, 'b');
    CHECK_EQ(m.entries[4].x0, 305);
    CHECK_EQ(m.entries[4].y0, 1);

    mapping_command(&m, "l", &r);
    CHECK_EQ(m.entry_count, 0);
    CHECK_EQ(m.touch_slots, 0);
    CHECK_EQ(m.norm_dpad, 1);

    mapping_command(&m, "q", &r);
    CHECK_EQ(r.quit, 1);
}

static void test_tick_digital(void) {
    struct mapping m;

    setup_mapping(&m);
    cmd(&m, "e 1 304 d 0 15 0");  /* REL_X step 15 */
    cmd(&m, "e 1 305 d 1 15 0");  /* REL_Y step 15 */
    mapping_apply_event(&m, EV_KEY, 304, 1);
    mapping_apply_event(&m, EV_KEY, 305, 1);
    cap_reset();
    mapping_tick(&m);
    /* 15 * 181 / 256 == 10, so a digital diagonal is not faster. */
    CHECK(cap_has(DEV_MS, EV_REL, REL_X, 10));
    CHECK(cap_has(DEV_MS, EV_REL, REL_Y, 10));
    CHECK(cap_has(DEV_MS, EV_SYN, SYN_REPORT, 0));

    /* Analog source: scale by deflection, no diagonal normalisation. */
    setup_mapping(&m);
    cmd(&m, "e 3 0 d 0 15 0");
    cmd(&m, "e 3 1 d 1 15 0");
    mapping_apply_event(&m, EV_ABS, 0, 23170);
    mapping_apply_event(&m, EV_ABS, 1, 23170);
    cap_reset();
    mapping_tick(&m);
    /* 15 * 23170 / 32767 == 10 on both axes, full diagonal. */
    CHECK(cap_has(DEV_MS, EV_REL, REL_X, 10));
    CHECK(cap_has(DEV_MS, EV_REL, REL_Y, 10));

    /* A non-pointer REL target is emitted directly. */
    setup_mapping(&m);
    cmd(&m, "e 1 306 d 8 1 0");
    mapping_apply_event(&m, EV_KEY, 306, 1);
    cap_reset();
    mapping_tick(&m);
    CHECK(cap_has(DEV_MS, EV_REL, REL_WHEEL, 1));

    /* norm 0 keeps the raw diagonal step. */
    setup_mapping(&m);
    cmd(&m, "o norm 0");
    cmd(&m, "e 1 304 d 0 15 0");
    cmd(&m, "e 1 305 d 1 15 0");
    mapping_apply_event(&m, EV_KEY, 304, 1);
    mapping_apply_event(&m, EV_KEY, 305, 1);
    cap_reset();
    mapping_tick(&m);
    CHECK(cap_has(DEV_MS, EV_REL, REL_X, 15));
    CHECK(cap_has(DEV_MS, EV_REL, REL_Y, 15));
}

static void test_tick_wheel(void) {
    struct mapping m;
    int i, before;

    setup_mapping(&m);
    cmd(&m, "e 3 2 m 8 200 1"); /* ABS_Z -> REL_WHEEL, sensitivity 200, dead 1 */
    mapping_apply_event(&m, EV_ABS, 2, 100);
    cap_reset();
    mapping_tick(&m);
    CHECK(cap_has(DEV_MS, EV_REL, REL_WHEEL, 1));

    before = cap_count(DEV_MS, EV_REL, REL_WHEEL);
    for (i = 0; i < 4; i++) mapping_tick(&m); /* cool 4,3,2,1 */
    CHECK_EQ(cap_count(DEV_MS, EV_REL, REL_WHEEL), before);
    mapping_tick(&m); /* cool 0: one detent */
    CHECK_EQ(cap_count(DEV_MS, EV_REL, REL_WHEEL), before + 1);

    /* Negative sensitivity inverts the detent. */
    setup_mapping(&m);
    cmd(&m, "e 3 2 m 8 -200 1");
    mapping_apply_event(&m, EV_ABS, 2, 100);
    cap_reset();
    mapping_tick(&m);
    CHECK(cap_has(DEV_MS, EV_REL, REL_WHEEL, -1));
    setup_mapping(&m);
    cmd(&m, "e 3 2 m 8 200 1");
    mapping_apply_event(&m, EV_ABS, 2, -100);
    cap_reset();
    mapping_tick(&m);
    CHECK(cap_has(DEV_MS, EV_REL, REL_WHEEL, -1));

    /* Pointer axis divided by sensitivity, deadzone subtracted first. */
    setup_mapping(&m);
    cmd(&m, "e 3 3 m 0 10 100");
    mapping_apply_event(&m, EV_ABS, 3, 1000);
    cap_reset();
    mapping_tick(&m);
    CHECK(cap_has(DEV_MS, EV_REL, REL_X, 90));

    cap_reset();
    mapping_apply_event(&m, EV_ABS, 3, 50);
    mapping_tick(&m);
    CHECK_EQ(cap_count(DEV_MS, EV_REL, REL_X), 0);
}

static void test_touch_protocol(void) {
    struct touch_state st;
    int rc;

    touch_state_init(&st, 1080, 1920);
    rc = touch_command(&st, "t 1 0 0 1080 1920");
    CHECK_EQ(rc, 2);
    CHECK_EQ(st.tf.swap, 1);

    cap_reset();
    rc = touch_command(&st, "d 0 100 200");
    CHECK_EQ(rc, 0);
    CHECK_EQ(st.slot_active[0], 1);
    CHECK_EQ(st.active_count, 1);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_SLOT, 0));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, 1));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 200));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 100));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TOUCH_MAJOR, 24));
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 1));
    CHECK(cap_has(DEV_TOUCH, EV_SYN, SYN_REPORT, 0));

    cap_reset();
    touch_command(&st, "m 0 300 400");
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 400));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 300));

    cap_reset();
    touch_command(&st, "u 0");
    CHECK_EQ(st.slot_active[0], 0);
    CHECK_EQ(st.active_count, 0);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1));
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0));

    /* Clamping to the raw panel. */
    touch_state_init(&st, 1080, 1920);
    cap_reset();
    touch_command(&st, "d 0 -100 -100");
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, 0));
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, 0));

    /* c releases every slot. */
    touch_command(&st, "d 1 50 60");
    cap_reset();
    touch_command(&st, "c");
    CHECK_EQ(st.active_count, 0);
    CHECK_EQ(st.slot_active[0], 0);
    CHECK_EQ(st.slot_active[1], 0);
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0));

    /* q releases and asks the caller to stop. */
    touch_command(&st, "d 2 10 10");
    cap_reset();
    rc = touch_command(&st, "q");
    CHECK_EQ(rc, 1);
    CHECK_EQ(st.slot_active[2], 0);
    CHECK(cap_has(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1));
    CHECK(cap_has(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0));
}

int main(void) {
    test_transform();
    test_pad_score();
    test_dirent();
    test_gp_axis_plan();
    test_mapping_hold();
    test_mapping_remap();
    test_mapping_analog();
    test_mapping_circle();
    test_passthrough();
    test_release_all();
    test_commands();
    test_tick_digital();
    test_tick_wheel();
    test_touch_protocol();

    printf("%d checks, %d failure%s\n", checks, failures, failures == 1 ? "" : "s");
    return failures == 0 ? 0 : 1;
}
