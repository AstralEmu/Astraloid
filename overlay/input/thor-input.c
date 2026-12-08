/* SPDX-License-Identifier: MPL-2.0
 * thor-input -- root helper for the Thor mapping engine.
 *
 *   thor-input touch <rawW> <rawH>
 *       Creates a virtual multi-touch screen on /dev/uinput and injects the
 *       touches described by a line protocol on stdin.
 *
 *   thor-input pad [eventPath]
 *       Reads the built-in gamepad and writes its events to stdout as lines.
 *       Without a path the pad is found at runtime by name and capabilities.
 *
 *   thor-input map [eventPath] <rawW> <rawH>
 *       Owns both ends: grabs the gamepad while a layout is active and injects
 *       touches through uinput. Without a path (or with "-"/"auto") the pad is
 *       discovered at runtime, so no event number is ever fixed.
 *
 * Freestanding: built without a C library. Only the raw syscalls used below
 * are available. The pure engine lives in mapping.c and discovery.c so the
 * host tests can compile it natively; this file is the Linux/aarch64 platform.
 *
 * touch stdin protocol:
 *   t <swap> <flipX> <flipY> <logW> <logH>   coordinate transform + logical size
 *   d <slot> <x> <y>                        touch down  (logical coordinates)
 *   m <slot> <x> <y>                        touch move
 *   u <slot>                               touch up
 *   c                                      release every slot
 *   q                                      quit
 *
 * pad stdout protocol:
 *   name <device name>
 *   abs <code> <min> <max> <flat>
 *   ev <type> <code> <value>
 *   frame
 *   bye                                    device went away
 *
 * map stdin protocol: see mapping.c (l, o, t, g, c, e, q).
 */
#include "input.h"

/* ---- raw syscalls, aarch64 ---- */
#define SYS_ioctl          29
#define SYS_openat         56
#define SYS_close          57
#define SYS_getdents64     61
#define SYS_read           63
#define SYS_write          64
#define SYS_exit           93
#define SYS_exit_group     94
#define SYS_clock_gettime 113
#define SYS_ppoll          73
#define CLOCK_MONOTONIC     1

#define AT_FDCWD   (-100)
#define O_RDONLY   0
#define O_RDWR     2
#define O_NONBLOCK 0x800
#define O_DIRECTORY 0x10000

static inline long sc1(long n, long a) {
    register long x0 __asm__("x0") = a;
    register long x8 __asm__("x8") = n;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x8) : "memory");
    return x0;
}
static inline long sc2(long n, long a, long b) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x8 __asm__("x8") = n;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x8) : "memory");
    return x0;
}
static inline long sc3(long n, long a, long b, long c) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x8 __asm__("x8") = n;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory");
    return x0;
}
/* ppoll on arm64 takes a fourth argument; it must be a real 0, never garbage. */
static inline long sc4(long n, long a, long b, long c, long d) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x8 __asm__("x8") = n;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x3), "r"(x8) : "memory");
    return x0;
}

static long sys_write(int fd, const void *p, u64 n) { return sc3(SYS_write, fd, (long)p, (long)n); }
static long sys_read(int fd, void *p, u64 n)        { return sc3(SYS_read, fd, (long)p, (long)n); }
static long sys_open(const char *path, long flags) { return sc3(SYS_openat, AT_FDCWD, (long)path, flags); }
static long sys_close(int fd)                       { return sc1(SYS_close, fd); }
static long sys_ioctl(int fd, long req, long arg)   { return sc3(SYS_ioctl, fd, req, (long)arg); }
static long sys_getdents64(int fd, void *p, u64 n)  { return sc3(SYS_getdents64, fd, (long)p, (long)n); }
struct timespec { long sec; long nsec; };

static long sys_clock_gettime(int id, struct timespec *ts) {
    return sc2(SYS_clock_gettime, id, (long)ts);
}

/* ---- tiny string / output helpers ---- */
static u64 slen(const char *s) { u64 n = 0; while (s[n]) n++; return n; }
static void out(const char *s) { sys_write(1, s, slen(s)); }

static int scmp(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return (u8)*a - (u8)*b;
}

static void put_int(long v) {
    char buf[24];
    int i = 24;
    int neg = 0;
    unsigned long u;
    if (v < 0) { neg = 1; u = (unsigned long)(-v); } else u = (unsigned long)v;
    if (u == 0) buf[--i] = '0';
    while (u) { buf[--i] = (char)('0' + (u % 10)); u /= 10; }
    if (neg) buf[--i] = '-';
    sys_write(1, buf + i, (u64)(24 - i));
}

static long parse_long(const char **p) {
    const char *s = *p;
    int neg = 0;
    long v = 0;
    while (*s == ' ' || *s == '\t') s++;
    if (*s == '-') { neg = 1; s++; }
    while (*s >= '0' && *s <= '9') { v = v * 10 + (*s - '0'); s++; }
    *p = s;
    return neg ? -v : v;
}

static void copy_str(char *dst, int cap, const char *src) {
    int i = 0;
    while (src[i] && i < cap - 1) { dst[i] = src[i]; i++; }
    dst[i] = 0;
}

/* ---- uinput ioctls ---- */
#define UI_DEV_CREATE   0x5501
#define UI_DEV_DESTROY  0x5502
#define UI_SET_EVBIT    0x40045564
#define UI_SET_KEYBIT   0x40045565
#define UI_SET_RELBIT   0x40045566
#define UI_SET_ABSBIT   0x40045567
#define UI_SET_PROPBIT  0x4004556e
#define UI_ABS_SETUP    0x401C5504
#define UI_DEV_SETUP    0x405C5503

/* ---- input ioctls ---- */
#define EVIOCGBIT(ev, len) ((2UL << 30) | ((u64)(len) << 16) | (0x45UL << 8) | (0x20UL + (ev)))
#define EVIOCGNAME(len)    ((2UL << 30) | ((u64)(len) << 16) | (0x45UL << 8) | 0x06UL)
#define EVIOCGABS(code)    ((2UL << 30) | (24UL << 16) | (0x45UL << 8) | (0x40UL + (u64)(code)))
#define EVIOCGRAB          ((1UL << 30) | (4UL << 16) | (0x45UL << 8) | 0x90UL)

#define POLLIN    0x001
#define POLLERR   0x008
#define POLLHUP   0x010
#define POLLIN_OR_GONE (POLLIN | POLLERR | POLLHUP)

struct pollfd { int fd; short events; short revents; };

static int fd_touch = -1;
static int fd_gp = -1;
static int fd_kb = -1;
static int fd_ms = -1;

void pl_emit(int dev, u16 type, u16 code, s32 value) {
    struct input_event e;
    int fd = -1;
    if (dev == DEV_TOUCH) fd = fd_touch;
    else if (dev == DEV_GP) fd = fd_gp;
    else if (dev == DEV_KB) fd = fd_kb;
    else if (dev == DEV_MS) fd = fd_ms;
    if (fd < 0) return;
    e.sec = 0; e.usec = 0;
    e.type = type; e.code = code; e.value = value;
    sys_write(fd, &e, sizeof(e));
}

static void zero_bytes(void *p, int n) {
    int i;
    for (i = 0; i < n; i++) ((char *)p)[i] = 0;
}

/* ---- virtual touchscreen: uinput only, no vendor injection node ---- */
static void abs_setup_range(int fd, u16 code, s32 min, s32 max) {
    struct uinput_abs_setup s;
    s.code = code;
    s.pad = 0;
    s.absinfo.value = 0;
    s.absinfo.minimum = min;
    s.absinfo.maximum = max;
    s.absinfo.fuzz = 0;
    s.absinfo.flat = 0;
    s.absinfo.resolution = 0;
    sys_ioctl(fd, UI_ABS_SETUP, (long)&s);
}

static int abs_setup_axis(int fd, const struct pad_axis *a) {
    struct uinput_abs_setup s;
    s.code = a->code;
    s.pad = 0;
    s.absinfo.value = 0;
    s.absinfo.minimum = a->minimum;
    s.absinfo.maximum = a->maximum;
    s.absinfo.fuzz = a->fuzz;
    s.absinfo.flat = a->flat;
    s.absinfo.resolution = a->resolution;
    return (int)sys_ioctl(fd, UI_ABS_SETUP, (long)&s);
}

static int dev_setup(int fd, u16 vendor, u16 product, const char *name) {
    struct uinput_setup us;
    int i = 0;
    zero_bytes(&us, (int)sizeof(us));
    us.id.bustype = BUS_VIRTUAL;
    us.id.vendor = vendor;
    us.id.product = product;
    us.id.version = 1;
    while (name[i] && i < 79) { us.name[i] = name[i]; i++; }
    us.name[i] = 0;
    us.ff_effects_max = 0;
    return (int)sys_ioctl(fd, UI_DEV_SETUP, (long)&us);
}

/* The uinput device identifies as vendor 0x5448 / product 0x0001. Android
 * associates it with a display through an IDC file installed by the daemon
 * (for example Vendor_5448_Product_0001.idc with
 * touch.displayId=local:<display unique id>), not by the helper itself. */
static int touch_open_vendor(void) {
    fd_touch = (int)sys_open("/dev/rstouch", O_RDWR);
    if (fd_touch < 0) return -1;
    ui_is_rstouch = 1;
    return 0;
}

static int touch_open(int raw_w, int raw_h) {
    if (touch_open_vendor() == 0) return 0;
    ui_is_rstouch = 0;
    fd_touch = (int)sys_open("/dev/uinput", O_RDWR | O_NONBLOCK);
    if (fd_touch < 0) return -1;

    sys_ioctl(fd_touch, UI_SET_EVBIT, EV_KEY);
    sys_ioctl(fd_touch, UI_SET_EVBIT, EV_ABS);
    sys_ioctl(fd_touch, UI_SET_EVBIT, EV_SYN);
    sys_ioctl(fd_touch, UI_SET_KEYBIT, BTN_TOUCH);

    sys_ioctl(fd_touch, UI_SET_ABSBIT, ABS_MT_SLOT);
    sys_ioctl(fd_touch, UI_SET_ABSBIT, ABS_MT_TOUCH_MAJOR);
    sys_ioctl(fd_touch, UI_SET_ABSBIT, ABS_MT_POSITION_X);
    sys_ioctl(fd_touch, UI_SET_ABSBIT, ABS_MT_POSITION_Y);
    sys_ioctl(fd_touch, UI_SET_ABSBIT, ABS_MT_TRACKING_ID);
    sys_ioctl(fd_touch, UI_SET_PROPBIT, INPUT_PROP_DIRECT);

    abs_setup_range(fd_touch, ABS_MT_SLOT, 0, 9);
    abs_setup_range(fd_touch, ABS_MT_TOUCH_MAJOR, 0, 255);
    abs_setup_range(fd_touch, ABS_MT_POSITION_X, 0, raw_w - 1);
    abs_setup_range(fd_touch, ABS_MT_POSITION_Y, 0, raw_h - 1);
    abs_setup_range(fd_touch, ABS_MT_TRACKING_ID, 0, 65535);

    dev_setup(fd_touch, 0x5448, 0x0001, "Thor Virtual Touchscreen");
    if (sys_ioctl(fd_touch, UI_DEV_CREATE, 0) < 0) {
        sys_close(fd_touch);
        fd_touch = -1;
        return -1;
    }
    return 0;
}

static void touch_destroy(void) {
    if (fd_touch < 0) return;
    if (!ui_is_rstouch) sys_ioctl(fd_touch, UI_DEV_DESTROY, 0);
    sys_close(fd_touch);
    fd_touch = -1;
}

/* ---- virtual gamepad: mirror the source's keys, axes and ranges ---- */
static void caps_zero(struct pad_caps *c) {
    zero_bytes(c, (int)sizeof(*c));
}

static void caps_copy(struct pad_caps *dst, const struct pad_caps *src) {
    int i;
    zero_bytes(dst, (int)sizeof(*dst));
    for (i = 0; i < (int)sizeof(dst->name); i++) dst->name[i] = src->name[i];
    for (i = 0; i < CAP_BYTES; i++) { dst->keybits[i] = src->keybits[i]; dst->absbits[i] = src->absbits[i]; }
    dst->axis_count = src->axis_count;
    for (i = 0; i < src->axis_count && i < MAX_PAD_AXES; i++) {
        dst->axes[i].code = src->axes[i].code;
        dst->axes[i].minimum = src->axes[i].minimum;
        dst->axes[i].maximum = src->axes[i].maximum;
        dst->axes[i].fuzz = src->axes[i].fuzz;
        dst->axes[i].flat = src->axes[i].flat;
        dst->axes[i].resolution = src->axes[i].resolution;
    }
}

static int caps_equal(const struct pad_caps *a, const struct pad_caps *b) {
    int i;
    if (a->axis_count != b->axis_count) return 0;
    for (i = 0; i < CAP_BYTES; i++) {
        if (a->keybits[i] != b->keybits[i]) return 0;
        if (a->absbits[i] != b->absbits[i]) return 0;
    }
    for (i = 0; i < a->axis_count; i++) {
        if (a->axes[i].code != b->axes[i].code) return 0;
        if (a->axes[i].minimum != b->axes[i].minimum) return 0;
        if (a->axes[i].maximum != b->axes[i].maximum) return 0;
        if (a->axes[i].fuzz != b->axes[i].fuzz) return 0;
        if (a->axes[i].flat != b->axes[i].flat) return 0;
        if (a->axes[i].resolution != b->axes[i].resolution) return 0;
    }
    return 1;
}

static int gp_destroy(void) {
    if (fd_gp < 0) return 0;
    sys_ioctl(fd_gp, UI_DEV_DESTROY, 0);
    sys_close(fd_gp);
    fd_gp = -1;
    return 0;
}

static int gp_create(const struct pad_caps *caps) {
    struct pad_axis axes[MAX_PAD_AXES];
    int code, n, i, abs_fail = 0;

    fd_gp = (int)sys_open("/dev/uinput", O_RDWR | O_NONBLOCK);
    if (fd_gp < 0) { out("warn gp open\n"); return -1; }

    sys_ioctl(fd_gp, UI_SET_EVBIT, EV_KEY);
    sys_ioctl(fd_gp, UI_SET_EVBIT, EV_ABS);
    sys_ioctl(fd_gp, UI_SET_EVBIT, EV_SYN);

    /* Mirror every key the source declares. The old code registered 304..318,
     * which silently dropped any button outside that range. */
    for (code = 1; code <= KEY_MAX; code++) {
        if (bit_test(caps->keybits, code)) sys_ioctl(fd_gp, UI_SET_KEYBIT, code);
    }

    /* Mirror every axis and its range from EVIOCGABS. This is what makes the
     * right stick (ABS_RX/ABS_RY = 3/4) survive the grab instead of being
     * swallowed by a fixed 0/1/2/5/16/17 declaration. */
    n = gp_axis_plan(caps, axes, MAX_PAD_AXES);
    for (i = 0; i < n; i++) {
        if (sys_ioctl(fd_gp, UI_SET_ABSBIT, axes[i].code) < 0) abs_fail++;
    }

    dev_setup(fd_gp, 0x5448, 0x0002, "Thor Virtual Gamepad");
    for (i = 0; i < n; i++) {
        if (abs_setup_axis(fd_gp, &axes[i]) < 0) abs_fail++;
    }
    if (abs_fail) out("warn gp abs\n");

    if (sys_ioctl(fd_gp, UI_DEV_CREATE, 0) < 0) {
        out("warn gp create\n");
        sys_close(fd_gp);
        fd_gp = -1;
        return -1;
    }
    out("gp ok\n");
    return 0;
}

/* ---- virtual keyboard (EV_KEY only, for key-mapping mode) ---- */
static int kb_open(void) {
    fd_kb = (int)sys_open("/dev/uinput", O_RDWR | O_NONBLOCK);
    if (fd_kb < 0) return -1;
    sys_ioctl(fd_kb, UI_SET_EVBIT, EV_KEY);
    sys_ioctl(fd_kb, UI_SET_EVBIT, EV_SYN);
    for (int c = 1; c <= 255; c++) sys_ioctl(fd_kb, UI_SET_KEYBIT, (long)c);
    dev_setup(fd_kb, 0x5448, 0x0003, "Thor Virtual Keyboard");
    if (sys_ioctl(fd_kb, UI_DEV_CREATE, 0) < 0) {
        sys_close(fd_kb);
        fd_kb = -1;
        return -1;
    }
    return 0;
}

static void kb_destroy(void) {
    if (fd_kb < 0) return;
    sys_ioctl(fd_kb, UI_DEV_DESTROY, 0);
    sys_close(fd_kb);
    fd_kb = -1;
}

/* ---- virtual mouse (EV_REL axes + EV_KEY buttons) ---- */
static int ms_open(void) {
    fd_ms = (int)sys_open("/dev/uinput", O_RDWR | O_NONBLOCK);
    if (fd_ms < 0) return -1;
    sys_ioctl(fd_ms, UI_SET_EVBIT, EV_KEY);
    sys_ioctl(fd_ms, UI_SET_EVBIT, EV_REL);
    sys_ioctl(fd_ms, UI_SET_EVBIT, EV_SYN);
    sys_ioctl(fd_ms, UI_SET_KEYBIT, BTN_LEFT);
    sys_ioctl(fd_ms, UI_SET_KEYBIT, BTN_RIGHT);
    sys_ioctl(fd_ms, UI_SET_KEYBIT, BTN_MIDDLE);
    sys_ioctl(fd_ms, UI_SET_KEYBIT, BTN_BACK);
    sys_ioctl(fd_ms, UI_SET_KEYBIT, BTN_FORWARD);
    sys_ioctl(fd_ms, UI_SET_RELBIT, REL_X);
    sys_ioctl(fd_ms, UI_SET_RELBIT, REL_Y);
    sys_ioctl(fd_ms, UI_SET_RELBIT, REL_WHEEL);
    dev_setup(fd_ms, 0x5448, 0x0004, "Thor Virtual Mouse");
    if (sys_ioctl(fd_ms, UI_DEV_CREATE, 0) < 0) {
        sys_close(fd_ms);
        fd_ms = -1;
        return -1;
    }
    return 0;
}

static void ms_destroy(void) {
    if (fd_ms < 0) return;
    sys_ioctl(fd_ms, UI_DEV_DESTROY, 0);
    sys_close(fd_ms);
    fd_ms = -1;
}

/* ---- pad discovery: enumerate /dev/input, score names/capabilities ---- */
static void pad_query_caps(int fd, struct pad_caps *caps) {
    int code;
    caps_zero(caps);
    sys_ioctl(fd, EVIOCGNAME(96), (long)caps->name);
    caps->name[95] = 0;
    sys_ioctl(fd, EVIOCGBIT(EV_KEY, CAP_BYTES), (long)caps->keybits);
    sys_ioctl(fd, EVIOCGBIT(EV_ABS, CAP_BYTES), (long)caps->absbits);
    for (code = 0; code < CAP_BYTES * 8; code++) {
        struct input_absinfo ai;
        if (!bit_test(caps->absbits, code)) continue;
        zero_bytes(&ai, (int)sizeof(ai));
        if (sys_ioctl(fd, EVIOCGABS(code), (long)&ai) == 0
            && caps->axis_count < MAX_PAD_AXES) {
            struct pad_axis *a = &caps->axes[caps->axis_count++];
            a->code = (u16)code;
            a->minimum = ai.minimum;
            a->maximum = ai.maximum;
            a->fuzz = ai.fuzz;
            a->flat = ai.flat;
            a->resolution = ai.resolution;
        }
    }
}

static int pad_open_query(const char *path, struct pad_caps *caps, long flags) {
    int fd = (int)sys_open(path, flags);
    if (fd < 0) return -1;
    pad_query_caps(fd, caps);
    return fd;
}

static int pad_open_scored(const char *path, struct pad_caps *caps, long flags, int *score_out) {
    int fd = (int)sys_open(path, flags);
    if (fd < 0) return -1;
    pad_query_caps(fd, caps);
    *score_out = pad_score(caps);
    if (*score_out < 0) {
        sys_close(fd);
        return -1;
    }
    return fd;
}

static void build_event_path(char *dst, int cap, const char *name) {
    static const char prefix[] = "/dev/input/";
    int i = 0, j = 0;
    while (prefix[i] && i < cap - 1) { dst[i] = prefix[i]; i++; }
    while (name[j] && i < cap - 1) { dst[i++] = name[j++]; }
    dst[i] = 0;
}

struct linux_dirent64 {
    u64 d_ino;
    s64 d_off;
    u16 d_reclen;
    u8 d_type;
    char d_name[];
};

#define DIRENT_NAME_OFF 19

static int pad_find(struct pad_caps *caps_out, char *path_out, int path_cap, long flags) {
    static u64 dbuf[512]; /* 4 KiB, naturally aligned for the dirent struct */
    char *buf = (char *)dbuf;
    int dirfd = (int)sys_open("/dev/input", O_RDONLY | O_DIRECTORY);
    int best_fd = -1, best_score = -1;
    struct pad_caps best_caps;
    char best_path[128];
    long n;

    best_path[0] = 0;
    if (dirfd >= 0) {
        for (;;) {
            long off = 0;
            n = sys_getdents64(dirfd, buf, sizeof(dbuf));
            if (n <= 0) break;
            while (off < n) {
                struct linux_dirent64 *d = (struct linux_dirent64 *)(buf + off);
                const char *name;
                int fd, score;
                struct pad_caps c;
                char path[128];
                if (d->d_reclen == 0) break;
                name = (const char *)d + DIRENT_NAME_OFF;
                off += d->d_reclen;
                if (!dirent_is_event(name)) continue;
                build_event_path(path, (int)sizeof(path), name);
                fd = pad_open_scored(path, &c, flags, &score);
                if (fd < 0) continue;
                if (score > best_score) {
                    if (best_fd >= 0) sys_close(best_fd);
                    best_fd = fd;
                    best_score = score;
                    caps_copy(&best_caps, &c);
                    copy_str(best_path, (int)sizeof(best_path), path);
                } else {
                    sys_close(fd);
                }
            }
        }
        sys_close(dirfd);
    }
    if (best_fd >= 0) {
        caps_copy(caps_out, &best_caps);
        copy_str(path_out, path_cap, best_path);
    }
    return best_fd;
}

static int is_auto(const char *s) {
    return scmp(s, "auto") == 0 || scmp(s, "-") == 0;
}

static int pad_connect(const char *explicit_path, struct pad_caps *caps,
                       char *path_out, int path_cap, long flags) {
    int score;
    if (explicit_path && explicit_path[0] && !is_auto(explicit_path)) {
        int fd = pad_open_scored(explicit_path, caps, flags, &score);
        if (fd >= 0) {
            copy_str(path_out, path_cap, explicit_path);
            return fd;
        }
    }
    return pad_find(caps, path_out, path_cap, flags);
}

/* ---- pad mode: dump the device and stream its events ---- */
static int pad_run(const char *explicit_path) {
    struct pad_caps caps;
    char path[128];
    int fd, i;

    if (explicit_path) {
        /* Explicit path: diagnostics may target any input node, not only the
         * gamepad, so it is opened as asked. Auto mode scores candidates. */
        fd = pad_open_query(explicit_path, &caps, O_RDONLY);
        copy_str(path, (int)sizeof(path), explicit_path);
    } else {
        fd = pad_find(&caps, path, (int)sizeof(path), O_RDONLY);
    }
    if (fd < 0) { out("err open\n"); return 1; }

    if (caps.name[0]) {
        out("name ");
        out(caps.name);
        out("\n");
    }
    for (i = 0; i < caps.axis_count; i++) {
        out("abs ");
        put_int(caps.axes[i].code);
        out(" ");
        put_int(caps.axes[i].minimum);
        out(" ");
        put_int(caps.axes[i].maximum);
        out(" ");
        put_int(caps.axes[i].flat);
        out("\n");
    }
    out("ready\n");

    {
        struct input_event evs[64];
        for (;;) {
            long n = sys_read(fd, evs, sizeof(evs));
            int count;
            if (n <= 0) { out("bye\n"); sys_close(fd); return 0; }
            count = (int)(n / (long)sizeof(struct input_event));
            for (i = 0; i < count; i++) {
                if (evs[i].type == EV_SYN) {
                    if (evs[i].code == SYN_REPORT) out("frame\n");
                    continue;
                }
                if (evs[i].type != EV_KEY && evs[i].type != EV_ABS) continue;
                out("ev ");
                put_int(evs[i].type);
                out(" ");
                put_int(evs[i].code);
                out(" ");
                put_int(evs[i].value);
                out("\n");
            }
        }
    }
}

/* ---- mapping mode ---- */
static struct mapping M;
static struct pad_caps pad_caps;
static char pad_path[128];
static int pad_fd = -1;
static int grabbed = 0;

static void set_grab(int on) {
    M.grab_want = on ? 1 : 0;
    if (pad_fd < 0) return;
    if (M.grab_want == grabbed) return;
    /* EVIOCGRAB takes the VALUE (0 or 1), not a pointer. */
    sys_ioctl(pad_fd, (long)EVIOCGRAB, (long)M.grab_want);
    grabbed = M.grab_want;
}

static void prime_abs_entries(void) {
    int i;
    if (pad_fd < 0) return;
    for (i = 0; i < M.entry_count; i++) {
        struct input_absinfo ai;
        if (M.entries[i].type != EV_ABS) continue;
        zero_bytes(&ai, (int)sizeof(ai));
        if (sys_ioctl(pad_fd, EVIOCGABS(M.entries[i].code), (long)&ai) >= 0)
            mapping_apply_event(&M, EV_ABS, M.entries[i].code, ai.value);
    }
}

static int map_run(const char *explicit_path, int raw_w, int raw_h) {
    char buf[4096];
    int len = 0;
    struct input_event evs[64];
    int reconnect_cd = 0;
    int first_pad = 1;
    struct timespec tick_dl;

    mapping_init(&M);
    M.tf.raww = raw_w; M.tf.rawh = raw_h;
    M.tf.logw = raw_w; M.tf.logh = raw_h;

    if (touch_open(raw_w, raw_h) != 0) { out("err uinput\n"); return 1; }
    M.have_touch = 1;
    if (kb_open() == 0) M.have_kb = 1;
    if (ms_open() == 0) M.have_ms = 1;

    pad_fd = pad_connect(explicit_path, &pad_caps, pad_path, (int)sizeof(pad_path),
                         O_RDONLY | O_NONBLOCK);
    if (pad_fd >= 0) {
        if (gp_create(&pad_caps) == 0) M.have_gp = 1;
        out("pad "); out(pad_path); out("\n");
        first_pad = 0;
    } else {
        out("warn pad\n");
    }
    out("ready\n");

    sys_clock_gettime(CLOCK_MONOTONIC, &tick_dl);

    for (;;) {
        if (pad_fd < 0) {
            if (reconnect_cd <= 0) {
                struct pad_caps nc;
                char np[128];
                int fd = pad_connect(explicit_path, &nc, np, (int)sizeof(np),
                                     O_RDONLY | O_NONBLOCK);
                if (fd >= 0) {
                    pad_fd = fd;
                    if (fd_gp < 0 || !caps_equal(&pad_caps, &nc)) {
                        gp_destroy();
                        caps_copy(&pad_caps, &nc);
                        copy_str(pad_path, (int)sizeof(pad_path), np);
                        if (gp_create(&pad_caps) == 0) M.have_gp = 1;
                        else M.have_gp = 0;
                    } else {
                        copy_str(pad_path, (int)sizeof(pad_path), np);
                    }
                    if (M.grab_want) {
                        sys_ioctl(pad_fd, (long)EVIOCGRAB, (long)M.grab_want);
                        grabbed = M.grab_want;
                    }
                    out("pad "); out(pad_path); out("\n");
                    if (!first_pad) out("reconnected\n");
                    first_pad = 0;
                    reconnect_cd = 0;
                } else {
                    reconnect_cd = 63;
                }
            } else {
                reconnect_cd--;
            }
        }

        {
            struct timespec now;
            long remain;
            int need_tick = 0, i, nfds;
            struct pollfd fds[2];
            struct timespec ts;
            long r;

            sys_clock_gettime(CLOCK_MONOTONIC, &now);
            remain = (tick_dl.sec - now.sec) * 1000000000L
                   + (tick_dl.nsec - now.nsec);
            if (remain <= 0) {
                mapping_tick(&M);
                tick_dl.nsec += 16000000L;
                if (tick_dl.nsec >= 1000000000L) { tick_dl.sec++; tick_dl.nsec -= 1000000000L; }
                sys_clock_gettime(CLOCK_MONOTONIC, &now);
                remain = (tick_dl.sec - now.sec) * 1000000000L
                       + (tick_dl.nsec - now.nsec);
                if (remain < 0) {
                    tick_dl = now;
                    tick_dl.nsec += 16000000L;
                    if (tick_dl.nsec >= 1000000000L) { tick_dl.sec++; tick_dl.nsec -= 1000000000L; }
                    remain = 16000000L;
                }
            }

            for (i = 0; i < M.entry_count; i++) {
                if (M.entries[i].mode == 'm' || M.entries[i].mode == 'd') { need_tick = 1; break; }
            }

            fds[0].fd = 0; fds[0].events = POLLIN; fds[0].revents = 0;
            nfds = 1;
            if (pad_fd >= 0) {
                fds[1].fd = pad_fd; fds[1].events = POLLIN; fds[1].revents = 0;
                nfds = 2;
            }
            ts.sec = 0;
            ts.nsec = need_tick ? remain : 500000000L;
            r = sc4(SYS_ppoll, (long)fds, (long)nfds, (long)&ts, 0);
            if (r < 0) continue;

            if (pad_fd >= 0 && (fds[1].revents & POLLIN_OR_GONE)) {
                long n = sys_read(pad_fd, evs, sizeof(evs));
                if (n <= 0) {
                    sys_close(pad_fd);
                    pad_fd = -1;
                    grabbed = 0;
                    mapping_release_all(&M);
                    reconnect_cd = 63;
                } else {
                    int count = (int)(n / (long)sizeof(struct input_event));
                    for (i = 0; i < count; i++) {
                        if (evs[i].type == EV_SYN) {
                            if (M.gp_abs_pending && M.have_gp) {
                                pl_emit(DEV_GP, EV_SYN, SYN_REPORT, 0);
                                M.gp_abs_pending = 0;
                            }
                            continue;
                        }
                        mapping_apply_event(&M, evs[i].type, evs[i].code, evs[i].value);
                    }
                }
            }

            if (fds[0].revents & POLLIN_OR_GONE) {
                long n = sys_read(0, buf + len, sizeof(buf) - (u64)len - 1);
                int quit = 0;
                char *line;
                if (n <= 0) break;
                len += (int)n;
                buf[len] = 0;
                line = buf;
                for (;;) {
                    char *nl = line;
                    struct command_result cr;
                    while (*nl && *nl != '\n') nl++;
                    if (!*nl) break;
                    *nl = 0;
                    mapping_command(&M, line, &cr);
                    if (cr.grab_set) {
                        if (cr.grab_value && pad_fd >= 0) prime_abs_entries();
                        set_grab(cr.grab_value);
                    }
                    if (cr.quit) { quit = 1; break; }
                    line = nl + 1;
                }
                if (quit) break;
                {
                    int rest = len - (int)(line - buf);
                    if (rest > 0) { for (int i = 0; i < rest; i++) buf[i] = line[i]; len = rest; }
                    else len = 0;
                    if (len == (int)sizeof(buf) - 1) len = 0;
                }
            }
        }
    }

    mapping_release_all(&M);
    set_grab(0);
    touch_destroy();
    gp_destroy();
    kb_destroy();
    ms_destroy();
    if (pad_fd >= 0) sys_close(pad_fd);
    pad_fd = -1;
    return 0;
}

/* ---- touch mode loop ---- */
static int touch_run(int raw_w, int raw_h) {
    struct touch_state st;
    char buf[2048];
    int len = 0;

    touch_state_init(&st, raw_w, raw_h);
    for (;;) {
        long n = sys_read(0, buf + len, sizeof(buf) - (u64)len - 1);
        char *line;
        int quit = 0;
        if (n <= 0) break;
        len += (int)n;
        buf[len] = 0;
        line = buf;
        for (;;) {
            char *nl = line;
            int rc;
            while (*nl && *nl != '\n') nl++;
            if (!*nl) break;
            *nl = 0;
            rc = touch_command(&st, line);
            if (rc == 2) out("ok transform\n");
            if (rc == 1) { quit = 1; break; }
            line = nl + 1;
        }
        if (quit) break;
        {
            int rest = len - (int)(line - buf);
            if (rest > 0) { for (int i = 0; i < rest; i++) buf[i] = line[i]; len = rest; }
            else len = 0;
            if (len == (int)sizeof(buf) - 1) len = 0;
        }
    }
    return 0;
}

/* ---- entry point ---- */
int main(int argc, char **argv) {
    if (argc < 2) {
        out("usage: thor-input touch <rawW> <rawH> | pad [eventPath] | map [eventPath] <rawW> <rawH>\n");
        return 2;
    }
    if (scmp(argv[1], "touch") == 0) {
        const char *p2, *p3;
        long raw_w, raw_h;
        int rc;
        if (argc < 4) { out("err args\n"); return 2; }
        p2 = argv[2]; raw_w = parse_long(&p2);
        p3 = argv[3]; raw_h = parse_long(&p3);
        if (raw_w <= 0 || raw_h <= 0) { out("err size\n"); return 2; }
        if (touch_open((int)raw_w, (int)raw_h) != 0) { out("err touch\n"); return 1; }
        out("ready\n");
        rc = touch_run((int)raw_w, (int)raw_h);
        touch_destroy();
        return rc;
    }
    if (scmp(argv[1], "pad") == 0) {
        const char *path = argc >= 3 ? argv[2] : 0;
        if (path && is_auto(path)) path = 0;
        return pad_run(path);
    }
    if (scmp(argv[1], "map") == 0) {
        const char *path = 0, *pw, *ph;
        long raw_w, raw_h;
        if (argc >= 5) {
            path = argv[2];
            if (is_auto(path)) path = 0;
            pw = argv[3]; ph = argv[4];
        } else if (argc == 4) {
            pw = argv[2]; ph = argv[3];
        } else {
            out("err args\n");
            return 2;
        }
        raw_w = parse_long(&pw);
        raw_h = parse_long(&ph);
        if (raw_w <= 0 || raw_h <= 0) { out("err size\n"); return 2; }
        return map_run(path, (int)raw_w, (int)raw_h);
    }
    out("err mode\n");
    return 2;
}

__asm__(".globl _start\n"
        "_start:\n"
        "  mov x29, #0\n"
        "  ldr x0, [sp]\n"
        "  add x1, sp, #8\n"
        "  bl main\n"
        "  mov x0, #0\n"
        "  mov x8, #94\n"
        "  svc #0\n");
