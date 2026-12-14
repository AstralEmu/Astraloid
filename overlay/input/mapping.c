/* SPDX-License-Identifier: MPL-2.0
 * Pure mapping engine: layout commands, pad events, coordinate transform and
 * the 16 ms tick. No syscalls and no libc: the target platform implements
 * pl_emit(), the host tests capture the emitted events.
 */
#include "input.h"

/* ---- tiny parser (freestanding: no strtol) ---- */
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

static long clamp_long(long v, long lo, long hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static long isqrt_long(long rsq) {
    long x, y;
    if (rsq <= 0) return 0;
    x = rsq;
    y = (x + 1) >> 1;
    while (y < x) { x = y; y = (x + rsq / x) >> 1; }
    return x;
}

/* ---- output gate: never touch a virtual device that is not open ---- */
static void emit_dev(struct mapping *m, int dev, u16 type, u16 code, s32 value) {
    if (dev == DEV_TOUCH && !m->have_touch) return;
    if (dev == DEV_GP && !m->have_gp) return;
    if (dev == DEV_KB && !m->have_kb) return;
    if (dev == DEV_MS && !m->have_ms) return;
    pl_emit(dev, type, code, value);
}

static void emit_sync(struct mapping *m) {
    emit_dev(m, DEV_TOUCH, EV_SYN, SYN_REPORT, 0);
}

/* ---- coordinate transform ---- */
void transform_to_raw(const struct transform *tf, long lx, long ly, long *rx, long *ry) {
    long a = lx, b = ly;
    if (tf->swap) { long t = a; a = b; b = t; }
    if (tf->flipx) a = tf->logw - 1 - a;
    if (tf->flipy) b = tf->logh - 1 - b;
    if (a < 0) a = 0;
    if (b < 0) b = 0;
    if (a > tf->raww - 1) a = tf->raww - 1;
    if (b > tf->rawh - 1) b = tf->rawh - 1;
    *rx = a;
    *ry = b;
}

/* ---- touch slots shared by the mapping engine ---- */
static void slot_zero(struct mapping *m, int slot) {
    if (slot < 0 || slot >= MAX_SLOTS) return;
    if (m->slot_active[slot]) {
        emit_dev(m, DEV_TOUCH, EV_ABS, ABS_MT_SLOT, (s32)slot);
        emit_dev(m, DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1);
        m->slot_active[slot] = 0;
        if (m->active_count > 0) m->active_count--;
    }
}

static void touch_at(struct mapping *m, int slot, long lx, long ly, int down) {
    long rx, ry;
    if (slot < 0 || slot >= MAX_SLOTS) return;
    transform_to_raw(&m->tf, lx, ly, &rx, &ry);
    if (!down) {
        slot_zero(m, slot);
        return;
    }
    emit_dev(m, DEV_TOUCH, EV_ABS, ABS_MT_SLOT, (s32)slot);
    if (!m->slot_active[slot]) {
        m->slot_tid[slot] = m->next_tid++;
        if (m->next_tid > 65000) m->next_tid = 1;
        emit_dev(m, DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, m->slot_tid[slot]);
        m->slot_active[slot] = 1;
        m->active_count++;
    }
    emit_dev(m, DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, (s32)rx);
    emit_dev(m, DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, (s32)ry);
    emit_dev(m, DEV_TOUCH, EV_ABS, ABS_MT_TOUCH_MAJOR, 24);
}

static void gp_emit(struct mapping *m, u16 code, int value) {
    emit_dev(m, DEV_GP, EV_KEY, code, (s32)(value != 0));
    emit_dev(m, DEV_GP, EV_SYN, SYN_REPORT, 0);
}

static void kb_emit(struct mapping *m, u16 code, int value) {
    emit_dev(m, DEV_KB, EV_KEY, code, (s32)(value != 0));
    emit_dev(m, DEV_KB, EV_SYN, SYN_REPORT, 0);
}

static void ms_button(struct mapping *m, u16 code, int value) {
    emit_dev(m, DEV_MS, EV_KEY, code, (s32)(value != 0));
    emit_dev(m, DEV_MS, EV_SYN, SYN_REPORT, 0);
}

static void ms_rel(struct mapping *m, u16 code, long amount, long sens) {
    long step;
    if (sens == 0) sens = 1;
    step = amount / sens;
    if (step == 0) return;
    emit_dev(m, DEV_MS, EV_REL, code, (s32)step);
    emit_dev(m, DEV_MS, EV_SYN, SYN_REPORT, 0);
}

/* ---- mapping lifecycle ---- */
static void mapping_zero(struct mapping *m) {
    int i;
    for (i = 0; i < (int)sizeof(*m); i++) ((char *)m)[i] = 0;
    for (i = 0; i < MAX_SLOTS; i++) { m->slot_active[i] = 0; m->slot_tid[i] = 0; }
    m->next_tid = 1;
}

void mapping_init(struct mapping *m) {
    mapping_zero(m);
    m->norm_dpad = 1;
}

void mapping_release_all(struct mapping *m) {
    int i;
    for (i = 0; i < m->entry_count; i++) {
        if (!m->entries[i].down) continue;
        if (m->entries[i].mode == 'b') {
            gp_emit(m, (u16)m->entries[i].x0, 0);
        } else if (m->entries[i].mode == 'k') {
            kb_emit(m, (u16)m->entries[i].x0, 0);
        } else if (m->entries[i].mode == 'c') {
            ms_button(m, (u16)m->entries[i].x0, 0);
        } else if (m->entries[i].mode == 'd') {
            /* nothing to release: the tick just stops stepping */
        } else {
            slot_zero(m, m->entries[i].slot);
        }
        m->entries[i].down = 0;
    }
    emit_dev(m, DEV_TOUCH, EV_KEY, BTN_TOUCH, 0);
    emit_sync(m);
    m->active_count = 0;
}

/* Whether an entry consumes this event. A whole-axis consumer ('m', 'a', 's')
 * consumes every value of the axis. A directional entry claims only its half;
 * the opposite half and the centre must still reach the virtual gamepad, or a
 * remap of one direction would swallow the opposite one. */
static int entry_claims(const struct entry *e, u16 type, s32 value) {
    int dir = 0;
    if (e->mode == 'm' || e->mode == 'a' || e->mode == 's') return 1;
    if (type != EV_ABS) return 1;
    if (e->mode == 'h') {
        dir = (e->cond == 1) ? 1 : (e->cond == 2) ? -1 : 0;
    } else if (e->mode == 'b' || e->mode == 'k' || e->mode == 'c' || e->mode == 'd') {
        dir = (e->y0 > 0) ? 1 : (e->y0 < 0) ? -1 : 0;
    }
    if (dir == 0) return value != 0;
    return (dir > 0) ? (value > 0) : (value < 0);
}

int mapping_apply_event(struct mapping *m, u16 type, u16 code, s32 value) {
    int matched = 0;
    int has_entry = 0;
    int i;

    for (i = 0; i < m->entry_count; i++) {
        struct entry *e = &m->entries[i];
        int x_match = (e->type == type && e->code == code);
        int y_match = (e->mode == 's' && e->type == type && (u16)e->y1 == code);
        if (!x_match && !y_match) continue;
        if (entry_claims(e, type, value)) has_entry = 1;

        if (e->mode == 'b') {
            int want;
            if (type == EV_ABS && e->y0 != 0)
                want = (e->y0 < 0) ? (value < 0) : (value > 0);
            else
                want = (value != 0);
            if (want == e->down) continue;
            e->down = want;
            matched = 1;
            gp_emit(m, (u16)e->x0, want);
        } else if (e->mode == 'k') {
            int want;
            if (type == EV_ABS && e->y0 != 0)
                want = (e->y0 < 0) ? (value < 0) : (value > 0);
            else
                want = (value != 0);
            if (want == e->down) continue;
            e->down = want;
            matched = 1;
            kb_emit(m, (u16)e->x0, want);
        } else if (e->mode == 'c') {
            int want;
            if (type == EV_ABS && e->y0 != 0)
                want = (e->y0 < 0) ? (value < 0) : (value > 0);
            else
                want = (value != 0);
            if (want == e->down) continue;
            e->down = want;
            matched = 1;
            ms_button(m, (u16)e->x0, want);
        } else if (e->mode == 'm') {
            e->cur = value;
            matched = 1;
        } else if (e->mode == 'd') {
            int want;
            if (type == EV_ABS && e->y0 != 0)
                want = (e->y0 < 0) ? (value < 0) : (value > 0);
            else
                want = (value != 0);
            e->cur = value;
            if (want == e->down) continue;
            e->down = want;
            matched = 1;
        } else if (e->mode == 'h') {
            int want;
            if (e->cond == 1)      want = (value > 0);
            else if (e->cond == 2) want = (value < 0);
            else                   want = (value != 0);
            if (want == e->down) continue;
            e->down = want;
            matched = 1;
            if (want) {
                touch_at(m, e->slot, e->x0, e->y0, 1);
                emit_dev(m, DEV_TOUCH, EV_KEY, BTN_TOUCH, 1);
            } else {
                touch_at(m, e->slot, 0, 0, 0);
                if (m->active_count <= 0) emit_dev(m, DEV_TOUCH, EV_KEY, BTN_TOUCH, 0);
            }
            emit_sync(m);
        } else if (e->mode == 'a') {
            long span = e->cmax - e->cmin;
            long dead = e->dead;
            long v = value - e->cmin;
            long num, den, lx, ly;
            if (v < dead) {
                if (e->down) {
                    matched = 1;
                    e->down = 0;
                    touch_at(m, e->slot, 0, 0, 0);
                    if (m->active_count <= 0) emit_dev(m, DEV_TOUCH, EV_KEY, BTN_TOUCH, 0);
                    emit_sync(m);
                }
                continue;
            }
            num = clamp_long(v - dead, 0, span - dead);
            den = (span - dead) > 0 ? (span - dead) : 1;
            lx = e->x0 + (e->x1 - e->x0) * num / den;
            ly = e->y0 + (e->y1 - e->y0) * num / den;
            matched = 1;
            e->down = 1;
            touch_at(m, e->slot, lx, ly, 1);
            emit_dev(m, DEV_TOUCH, EV_KEY, BTN_TOUCH, 1);
            emit_sync(m);
        } else if (e->mode == 's') {
            long half, mid, ax, ay, abs_ax, abs_ay, hlim, R, lx, ly;
            long lw, rh;
            if (x_match) e->cur = value;
            else         e->cool = (int)value;
            half = (e->cmax - e->cmin) / 2;
            mid = e->cmin + half;
            ax = e->cur - mid;
            ay = (long)e->cool - mid;
            abs_ax = ax < 0 ? -ax : ax;
            abs_ay = ay < 0 ? -ay : ay;
            hlim = half > 0 ? half : 1;
            if (abs_ax < e->dead && abs_ay < e->dead) {
                if (e->down) {
                    matched = 1;
                    e->down = 0;
                    touch_at(m, e->slot, 0, 0, 0);
                    if (m->active_count <= 0) emit_dev(m, DEV_TOUCH, EV_KEY, BTN_TOUCH, 0);
                    emit_sync(m);
                }
                continue;
            }
            {
                long rsq = ax * ax + ay * ay;
                if (rsq > 0) {
                    long r = isqrt_long(rsq);
                    if (r > hlim) { ax = ax * hlim / r; ay = ay * hlim / r; }
                }
            }
            R = e->x1;
            lw = m->tf.logw > 0 ? m->tf.logw : 1;
            rh = m->tf.rawh > 0 ? m->tf.rawh : 1;
            lx = e->x0 + ax * R * lw / (hlim * rh);
            ly = e->y0 + ay * R * rh / (hlim * lw);
            matched = 1;
            e->down = 1;
            touch_at(m, e->slot, lx, ly, 1);
            emit_dev(m, DEV_TOUCH, EV_KEY, BTN_TOUCH, 1);
            emit_sync(m);
        }
    }

    /* Pass events through when no entry claims this event. Whole-axis
     * consumers ('m', 'a', 's') absorb every value, including the release;
     * a directional entry leaves the other half and the centre to the virtual
     * gamepad. */
    if (!has_entry && m->have_gp && m->grab_want) {
        if (type == EV_KEY) {
            gp_emit(m, code, value != 0);
        } else if (type == EV_ABS) {
            emit_dev(m, DEV_GP, EV_ABS, code, value);
            m->gp_abs_pending = 1;
        }
    }
    return matched;
}

/* ---- 16 ms tick: digital steps, analog pointer, wheel rate limit ---- */
void mapping_tick(struct mapping *m) {
    int i;
    if (m->have_ms) {
        long dx = 0, dy = 0;
        int dx_analog = 0, dy_analog = 0;
        for (i = 0; i < m->entry_count; i++) {
            struct entry *e = &m->entries[i];
            long magnitude, step;
            int is_abs;
            if (e->mode != 'd' || !e->down) continue;
            magnitude = e->cur < 0 ? -e->cur : e->cur;
            is_abs = (e->type == EV_ABS && magnitude > 128);
            step = is_abs ? (e->y0 * magnitude / 32767) : e->y0;
            if (e->x0 == REL_X)      { dx += step; if (is_abs) dx_analog = 1; }
            else if (e->x0 == REL_Y) { dy += step; if (is_abs) dy_analog = 1; }
            else {
                emit_dev(m, DEV_MS, EV_REL, (u16)e->x0, (s32)step);
                emit_dev(m, DEV_MS, EV_SYN, SYN_REPORT, 0);
            }
        }
        if (dx != 0 || dy != 0) {
            if (m->norm_dpad && dx != 0 && dy != 0 && !dx_analog && !dy_analog) {
                dx = dx * 181 / 256;
                dy = dy * 181 / 256;
            }
            if (dx) emit_dev(m, DEV_MS, EV_REL, REL_X, (s32)dx);
            if (dy) emit_dev(m, DEV_MS, EV_REL, REL_Y, (s32)dy);
            emit_dev(m, DEV_MS, EV_SYN, SYN_REPORT, 0);
        }
    }

    for (i = 0; i < m->entry_count; i++) {
        struct entry *e = &m->entries[i];
        long v, amount;
        if (e->mode != 'm') continue;
        v = e->cur;
        if (v < 0) v = -v;
        if (e->dead > 0 && v < e->dead) {
            e->cool = 0;
            continue;
        }
        amount = e->cur;
        if (e->dead > 0) amount -= (e->cur > 0 ? e->dead : -e->dead);
        if (e->x0 == REL_WHEEL) {
            long step;
            if (e->cool > 0) { e->cool--; continue; }
            step = (e->cur > 0) ? 1 : -1;
            if (e->y0 < 0) step = -step;
            emit_dev(m, DEV_MS, EV_REL, (u16)e->x0, (s32)step);
            emit_dev(m, DEV_MS, EV_SYN, SYN_REPORT, 0);
            e->cool = WHEEL_TICKS;
            continue;
        }
        ms_rel(m, (u16)e->x0, amount, e->y0);
    }
}

int mapping_needs_keyboard(const struct mapping *m) {
    int i;
    for (i = 0; i < m->entry_count; i++) {
        if (m->entries[i].mode == 'k') return 1;
    }
    return 0;
}

/* ---- layout protocol ---- */
int mapping_command(struct mapping *m, const char *line, struct command_result *r) {
    const char *p = line;
    char c;
    r->quit = 0;
    r->grab_set = 0;
    r->grab_value = 0;
    while (*p == ' ') p++;
    c = *p;
    if (c == 'q') {
        r->quit = 1;
        return 0;
    }
    if (c == 'l') {
        mapping_release_all(m);
        m->entry_count = 0;
        m->touch_slots = 0;
        m->norm_dpad = 1;
        return 0;
    }
    if (c == 'o') {
        p++;
        while (*p == ' ') p++;
        if (p[0] == 'n' && p[1] == 'o' && p[2] == 'r' && p[3] == 'm') {
            p += 4;
            m->norm_dpad = (parse_long(&p) != 0);
        }
        return 0;
    }
    if (c == 't') {
        p++;
        m->tf.swap  = (int)parse_long(&p);
        m->tf.flipx = (int)parse_long(&p);
        m->tf.flipy = (int)parse_long(&p);
        m->tf.logw  = parse_long(&p);
        m->tf.logh  = parse_long(&p);
        return 0;
    }
    if (c == 'g') {
        int want;
        p++;
        want = (parse_long(&p) != 0);
        r->grab_set = 1;
        r->grab_value = want;
        return 0;
    }
    if (c == 'c') {
        mapping_release_all(m);
        return 0;
    }
    if (c == 'e') {
        struct entry *e;
        long type, code;
        char mode;
        int j;
        p++;
        type = parse_long(&p);
        code = parse_long(&p);
        while (*p == ' ') p++;
        mode = *p;
        p++;
        if (m->entry_count >= MAX_ENTRIES) return 0;
        e = &m->entries[m->entry_count];
        for (j = 0; j < (int)sizeof(*e); j++) ((char *)e)[j] = 0;
        e->type = (u16)type;
        e->code = (u16)code;
        e->mode = (mode == 'p' || mode == 'n') ? 'h' : mode;
        e->cond = (mode == 'p') ? 1 : (mode == 'n') ? 2 : 0;
        if (mode == 'h' || mode == 'p' || mode == 'n' || mode == 'a' || mode == 's') {
            e->slot = m->touch_slots < MAX_SLOTS ? m->touch_slots++ : MAX_SLOTS - 1;
        } else {
            e->slot = 0;
        }
        e->down = 0;
        e->cur = 0;
        e->cool = 0;
        if (mode == 'a') {
            e->cmin = parse_long(&p);
            e->cmax = parse_long(&p);
            e->dead = parse_long(&p);
            e->x0 = parse_long(&p);
            e->y0 = parse_long(&p);
            e->x1 = parse_long(&p);
            e->y1 = parse_long(&p);
        } else if (mode == 'm') {
            e->x0 = parse_long(&p);
            e->y0 = parse_long(&p);
            e->dead = parse_long(&p);
            e->x1 = e->x0;
            e->y1 = e->y0;
        } else if (mode == 's') {
            e->cmin = parse_long(&p);
            e->cmax = parse_long(&p);
            e->dead = parse_long(&p);
            e->x0 = parse_long(&p);
            e->y0 = parse_long(&p);
            e->x1 = parse_long(&p);
            e->y1 = parse_long(&p);
        } else {
            e->x0 = parse_long(&p);
            e->y0 = parse_long(&p);
            e->x1 = e->x0;
            e->y1 = e->y0;
        }
        m->entry_count++;
        return 0;
    }
    return 0;
}

/* ---- touch-mode protocol ---- */
void touch_state_init(struct touch_state *st, long raw_w, long raw_h) {
    int i;
    for (i = 0; i < (int)sizeof(*st); i++) ((char *)st)[i] = 0;
    st->tf.raww = raw_w;
    st->tf.rawh = raw_h;
    st->tf.logw = raw_w;
    st->tf.logh = raw_h;
    st->next_tid = 1;
}

static void touch_emit_sync(void) {
    pl_emit(DEV_TOUCH, EV_SYN, SYN_REPORT, 0);
}

int touch_command(struct touch_state *st, const char *line) {
    const char *p = line;
    char c;
    while (*p == ' ') p++;
    c = *p;
    if (c == 'q') {
        int s;
        for (s = 0; s < MAX_SLOTS; s++) {
            if (st->slot_active[s]) {
                pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_SLOT, (s32)s);
                pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1);
                st->slot_active[s] = 0;
            }
        }
        st->active_count = 0;
        pl_emit(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0);
        touch_emit_sync();
        return 1;
    }
    if (c == 't') {
        p++;
        st->tf.swap  = (int)parse_long(&p);
        st->tf.flipx = (int)parse_long(&p);
        st->tf.flipy = (int)parse_long(&p);
        st->tf.logw  = parse_long(&p);
        st->tf.logh  = parse_long(&p);
        return 2;
    }
    if (c == 'd' || c == 'm') {
        long slot, lx, ly, rx, ry;
        p++;
        slot = parse_long(&p);
        lx = parse_long(&p);
        ly = parse_long(&p);
        if (slot < 0 || slot >= MAX_SLOTS) return 0;
        transform_to_raw(&st->tf, lx, ly, &rx, &ry);
        pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_SLOT, (s32)slot);
        if (!st->slot_active[slot]) {
            st->slot_tid[slot] = st->next_tid++;
            if (st->next_tid > 65000) st->next_tid = 1;
            pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, st->slot_tid[slot]);
            st->slot_active[slot] = 1;
            st->active_count++;
        }
        pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_X, (s32)rx);
        pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_POSITION_Y, (s32)ry);
        pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_TOUCH_MAJOR, 24);
        if (st->active_count > 0) pl_emit(DEV_TOUCH, EV_KEY, BTN_TOUCH, 1);
        touch_emit_sync();
        return 0;
    }
    if (c == 'u') {
        long slot;
        p++;
        slot = parse_long(&p);
        if (slot >= 0 && slot < MAX_SLOTS && st->slot_active[slot]) {
            pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_SLOT, (s32)slot);
            pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1);
            st->slot_active[slot] = 0;
            st->active_count--;
            if (st->active_count <= 0) {
                st->active_count = 0;
                pl_emit(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0);
            }
            touch_emit_sync();
        }
        return 0;
    }
    if (c == 'c') {
        int s;
        for (s = 0; s < MAX_SLOTS; s++) {
            if (st->slot_active[s]) {
                pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_SLOT, (s32)s);
                pl_emit(DEV_TOUCH, EV_ABS, ABS_MT_TRACKING_ID, -1);
                st->slot_active[s] = 0;
            }
        }
        st->active_count = 0;
        pl_emit(DEV_TOUCH, EV_KEY, BTN_TOUCH, 0);
        touch_emit_sync();
        return 0;
    }
    return 0;
}
