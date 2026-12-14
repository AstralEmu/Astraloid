/* SPDX-License-Identifier: MPL-2.0 */
/* Dynamic CPU and GPU floor governor, ported from the old module (L18). */
#ifndef ASTRALOID_GOVERNOR_H
#define ASTRALOID_GOVERNOR_H

#include <limits.h>
#include <stdbool.h>

#define GOV_TICK_MS 300
#define GOV_MAX_CPUS 64
#define GOV_MAX_GPU_LEVELS 32
#define GOV_MAX_FAILED 64

struct gov_policy {
    char dir[PATH_MAX];
    int cpus[GOV_MAX_CPUS];
    int ncpus;
    long min_khz;
    long max_khz;
};

struct gov_times {
    long long total;
    long long idle;
};

struct governor {
    /* Prefix of /sys and /proc: empty on the device, a fake tree in the tests. */
    char root[PATH_MAX];

    struct gov_policy policy[GOV_MAX_CPUS];
    int npolicies;
    int prime; /* index of the fastest policy, -1 without any policy */
    int ncpus; /* present CPUs, for the perf-hal request lists */

    char gpu_dir[PATH_MAX]; /* empty without a usable GPU */
    long gpu_hz[GOV_MAX_GPU_LEVELS]; /* index = power level, 0 is the fastest */
    int gpu_levels;

    struct gov_times all;
    struct gov_times cpu[GOV_MAX_CPUS];
    int demand;
    int last_demand;
    bool walt;
    int walt_ticks;
    int sched_ticks;
    int lock_ticks;
    int hold_left;
    int gpu_level;

    char *failed[GOV_MAX_FAILED]; /* nodes already reported, to log them once */
    int nfailed;
};

/* Discovers the hardware under root and applies the boot settings. */
void gov_init(struct governor *g, const char *root);
/* One step of the control loop, to be called every GOV_TICK_MS. */
void gov_tick(struct governor *g);
void gov_free(struct governor *g);

#endif
