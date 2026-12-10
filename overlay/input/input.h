/* SPDX-License-Identifier: MPL-2.0
 * Shared definitions for thor-input: Linux input ABI, the pure mapping engine
 * and the device-discovery helpers. No libc, no Linux headers: the target build
 * is freestanding, and the host tests compile this header natively.
 */
#ifndef THOR_INPUT_H
#define THOR_INPUT_H

typedef unsigned char  u8;
typedef unsigned short u16;
typedef unsigned int   u32;
typedef unsigned long  u64;
typedef signed int     s32;
typedef signed long    s64;

/* ---- input event ABI (Linux, stable) ---- */
struct input_event {
    u64 sec;
    u64 usec;
    u16 type;
    u16 code;
    s32 value;
};

struct input_absinfo {
    s32 value;
    s32 minimum;
    s32 maximum;
    s32 fuzz;
    s32 flat;
    s32 resolution;
};

struct input_id {
    u16 bustype;
    u16 vendor;
    u16 product;
    u16 version;
};

struct uinput_abs_setup {
    u16 code;
    u16 pad;
    struct input_absinfo absinfo;
};

struct uinput_setup {
    struct input_id id;
    char name[80];
    u32 ff_effects_max;
};

/* Event types and codes used by the engine. */
#define EV_SYN 0x00
#define EV_KEY 0x01
#define EV_REL 0x02
#define EV_ABS 0x03
#define SYN_REPORT 0x00

#define REL_X 0x00
#define REL_Y 0x01
#define REL_WHEEL 0x08

#define ABS_X 0x00
#define ABS_Y 0x01
#define ABS_Z 0x02
#define ABS_RX 0x03
#define ABS_RY 0x04
#define ABS_RZ 0x05
#define ABS_HAT0X 0x10
#define ABS_HAT0Y 0x11
#define ABS_MT_SLOT 0x2f
#define ABS_MT_TOUCH_MAJOR 0x30
#define ABS_MT_POSITION_X 0x35
#define ABS_MT_POSITION_Y 0x36
#define ABS_MT_TRACKING_ID 0x39
#define BTN_TOUCH 0x14a
#define BTN_LEFT 0x110
#define BTN_RIGHT 0x111
#define BTN_MIDDLE 0x112
#define BTN_FORWARD 0x115
#define BTN_BACK 0x116
#define BTN_GAMEPAD_FIRST 0x130
#define BTN_GAMEPAD_LAST 0x13e
#define KEY_MAX 0x2ff
#define ABS_MAX 0x3f
#define INPUT_PROP_DIRECT 0x01
#define BUS_VIRTUAL 0x06

/* Device roles for the platform emit function. */
#define DEV_TOUCH 0
#define DEV_GP 1
#define DEV_KB 2
#define DEV_MS 3

#define MAX_SLOTS 10
#define MAX_ENTRIES 64
#define MAX_PAD_AXES 64
#define CAP_BYTES 96 /* 768 bits: enough for EV_KEY and EV_ABS */

#define WHEEL_TICKS 4

/* ---- coordinate transform (shared by touch and mapping) ---- */
struct transform {
    int swap, flipx, flipy;
    long logw, logh;
    long raww, rawh;
};

void transform_to_raw(const struct transform *tf, long lx, long ly, long *rx, long *ry);

/* ---- touch mode: line protocol on stdin ---- */
struct touch_state {
    struct transform tf;
    int slot_active[MAX_SLOTS];
    int slot_tid[MAX_SLOTS];
    int next_tid;
    int active_count;
};

void touch_state_init(struct touch_state *st, long raw_w, long raw_h);
/* Returns 0 to continue, 1 to quit, 2 when a transform was loaded (caller acks). */
int touch_command(struct touch_state *st, const char *line);

/* ---- mapping engine ---- */
struct entry {
    u16 type;
    u16 code;
    char mode; /* 'h' hold, 'a' analog, 'b' button-remap, 'k' key, 'c' click,
                  'm' mouse-axis, 's' stick-circle, 'd' digital-direction */
    int cond;  /* hold trigger: 0 any non-zero, 1 positive, 2 negative */
    long x0, y0;
    long x1, y1;
    long cmin, cmax;
    long dead;
    long cur;
    int cool;
    int slot;
    int down;
};

struct mapping {
    struct entry entries[MAX_ENTRIES];
    int entry_count;
    struct transform tf;
    int slot_active[MAX_SLOTS];
    int slot_tid[MAX_SLOTS];
    int next_tid;
    int active_count;
    int norm_dpad;
    int touch_slots;
    int have_touch, have_gp, have_kb, have_ms;
    int grab_want;
    int gp_abs_pending;
};

struct command_result {
    int quit;
    int grab_set;
    int grab_value;
};

void mapping_init(struct mapping *m);
void mapping_release_all(struct mapping *m);
int mapping_apply_event(struct mapping *m, u16 type, u16 code, s32 value);
void mapping_tick(struct mapping *m);
int mapping_command(struct mapping *m, const char *line, struct command_result *r);
/* Whether a loaded entry sends a keyboard key. */
int mapping_needs_keyboard(const struct mapping *m);

/* ---- pad discovery and virtual-gamepad mirroring (pure) ---- */
struct pad_axis {
    u16 code;
    s32 minimum, maximum;
    s32 fuzz, flat, resolution;
};

struct pad_caps {
    struct input_id id;
    char name[96];
    u8 keybits[CAP_BYTES];
    u8 absbits[CAP_BYTES];
    int axis_count;
    struct pad_axis axes[MAX_PAD_AXES];
};

int bit_test(const u8 *bits, int code);
int pad_score(const struct pad_caps *caps);
int dirent_is_event(const char *name);
/* Copy the source axes that describe a usable range into out, ascending code.
 * Returns the number written. No device list: the caller passes the axes read
 * from EVIOCGABS. */
int gp_axis_plan(const struct pad_caps *caps, struct pad_axis *out, int max);

/* ---- platform layer (implemented by the target, stubbed by the tests) ---- */
void pl_emit(int dev, u16 type, u16 code, s32 value);

#endif
