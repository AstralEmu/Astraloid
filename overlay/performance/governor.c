// SPDX-License-Identifier: MPL-2.0
// Port of the "dynamic performance governor" of the old module's service.sh
// (L18). The control law is unchanged; the CPU clusters, their frequency range
// and the GPU power levels are read from sysfs. See docs/performance.md.
#include "governor.h"

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifdef __ANDROID__
#include <log/log.h>
#define LOGW(...) ((void)__android_log_print(ANDROID_LOG_WARN, "astraloid-perfd", __VA_ARGS__))
#else
#define LOGW(...) (fprintf(stderr, "astraloid-perfd: " __VA_ARGS__), fputc('\n', stderr))
#endif

/* Relative to the root prefix of struct governor. */
#define CPU_SYSFS "sys/devices/system/cpu"
#define PERF_LOCKS "sys/kernel/msm_performance/parameters"
#define KGSL_CLASS "sys/class/kgsl"

/* Governor hysteresis: walt from WALT_UP, schedutil below WALT_DOWN. */
#define WALT_UP 50
#define WALT_DOWN 35
#define WALT_UP_TICKS 2
#define WALT_DOWN_TICKS 10
/* Transition hold: keep the floors while a loading screen collapses the load. */
#define HOLD_TICKS 20
#define HOLD_TRIGGER 60
#define HOLD_DROP 35
#define DEAD_ZONE 3
/* The perf-hal releases are re-asserted every LOCK_TICKS ticks. */
#define LOCK_TICKS 100

static void join(char *out, const char *dir, const char *name)
{
    if (snprintf(out, PATH_MAX, "%s/%s", dir, name) >= PATH_MAX)
        out[0] = '\0'; /* an empty path fails to open and is reported */
}

static void report(struct governor *g, const char *path, const char *what, int error)
{
    for (int i = 0; i < g->nfailed; i++)
        if (strcmp(g->failed[i], path) == 0)
            return;
    if (g->nfailed == GOV_MAX_FAILED)
        return;
    char *copy = strdup(path);
    if (!copy)
        return;
    g->failed[g->nfailed++] = copy;
    LOGW("cannot %s %s: %s", what, path, strerror(error));
}

static bool read_node(struct governor *g, const char *path, char *buf, size_t size)
{
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        report(g, path, "read", errno);
        return false;
    }
    size_t used = 0;
    ssize_t n = 0;
    while (used < size - 1 && (n = read(fd, buf + used, size - 1 - used)) > 0)
        used += (size_t)n;
    int error = errno;
    close(fd);
    if (n < 0) {
        report(g, path, "read", error);
        return false;
    }
    buf[used] = '\0';
    return true;
}

static void write_node(struct governor *g, const char *dir, const char *name, const char *value)
{
    char path[PATH_MAX], line[1024];
    join(path, dir, name);
    int len = snprintf(line, sizeof(line), "%s\n", value);
    int fd = open(path, O_WRONLY | O_TRUNC | O_CLOEXEC);
    if (fd < 0) {
        report(g, path, "write", errno);
        return;
    }
    /* sysfs takes the whole value in one write. */
    if (write(fd, line, (size_t)len) != len)
        report(g, path, "write", errno);
    close(fd);
}

static void write_long(struct governor *g, const char *dir, const char *name, long value)
{
    char text[32];
    snprintf(text, sizeof(text), "%ld", value);
    write_node(g, dir, name, text);
}

/* Reads the non-negative numbers of a node, separated by anything else. */
static int read_numbers(struct governor *g, const char *dir, const char *name, long *out, int max)
{
    char path[PATH_MAX], buf[1024];
    join(path, dir, name);
    if (!read_node(g, path, buf, sizeof(buf)))
        return 0;
    int count = 0;
    for (char *p = buf; *p && count < max;) {
        if (!isdigit((unsigned char)*p)) {
            p++;
            continue;
        }
        out[count++] = strtol(p, &p, 10);
    }
    return count;
}

/* Highest value of an optional frequency list. */
static long list_max(struct governor *g, const char *dir, const char *name, long floor)
{
    char path[PATH_MAX];
    join(path, dir, name);
    if (access(path, F_OK) != 0)
        return floor;
    long values[128];
    int n = read_numbers(g, dir, name, values, 128);
    for (int i = 0; i < n; i++)
        if (values[i] > floor)
            floor = values[i];
    return floor;
}

static int policy_filter(const struct dirent *entry)
{
    return strncmp(entry->d_name, "policy", 6) == 0 && isdigit((unsigned char)entry->d_name[6]);
}

static int policy_order(const struct dirent **a, const struct dirent **b)
{
    return atoi((*a)->d_name + 6) - atoi((*b)->d_name + 6);
}

static void find_policies(struct governor *g)
{
    char base[PATH_MAX];
    join(base, g->root, CPU_SYSFS "/cpufreq");
    struct dirent **list = NULL;
    int n = scandir(base, &list, policy_filter, policy_order);
    if (n < 0)
        report(g, base, "list", errno);
    g->prime = -1;
    for (int i = 0; i < n; i++) {
        if (g->npolicies < GOV_MAX_CPUS) {
            struct gov_policy *p = &g->policy[g->npolicies];
            join(p->dir, base, list[i]->d_name);
            long cpus[GOV_MAX_CPUS], low = 0, high = 0;
            int ncpus = read_numbers(g, p->dir, "related_cpus", cpus, GOV_MAX_CPUS);
            p->ncpus = 0;
            for (int c = 0; c < ncpus; c++)
                if (cpus[c] < GOV_MAX_CPUS)
                    p->cpus[p->ncpus++] = (int)cpus[c];
            if (read_numbers(g, p->dir, "cpuinfo_min_freq", &low, 1) == 1 &&
                read_numbers(g, p->dir, "cpuinfo_max_freq", &high, 1) == 1) {
                p->min_khz = low;
                /* The boost step may only appear in the frequency lists. */
                high = list_max(g, p->dir, "scaling_available_frequencies", high);
                p->max_khz = list_max(g, p->dir, "scaling_boost_frequencies", high);
                if (g->prime < 0 || p->max_khz >= g->policy[g->prime].max_khz)
                    g->prime = g->npolicies;
                g->npolicies++;
            } else {
                LOGW("ignoring %s: no frequency range", p->dir);
            }
        }
        free(list[i]);
    }
    free(list);
    if (g->npolicies == 0)
        LOGW("no cpufreq policy: CPU floors disabled");
}

static void find_cpus(struct governor *g)
{
    char base[PATH_MAX];
    join(base, g->root, CPU_SYSFS);
    long range[GOV_MAX_CPUS];
    /* "0-7" or "0-3,5-7": the last number is the highest CPU. */
    int n = read_numbers(g, base, "present", range, GOV_MAX_CPUS);
    if (n > 0 && range[n - 1] < GOV_MAX_CPUS)
        g->ncpus = (int)range[n - 1] + 1;
}

static int descending(const void *a, const void *b)
{
    long x = *(const long *)a, y = *(const long *)b;
    return x < y ? 1 : x > y ? -1 : 0;
}

static void find_gpu(struct governor *g)
{
    char base[PATH_MAX];
    join(base, g->root, KGSL_CLASS);
    DIR *dir = opendir(base);
    if (!dir) {
        report(g, base, "list", errno);
        return;
    }
    struct dirent *entry;
    while (!g->gpu_levels && (entry = readdir(dir))) {
        char gpu[PATH_MAX], node[PATH_MAX];
        if (entry->d_name[0] == '.')
            continue;
        join(gpu, base, entry->d_name);
        join(node, gpu, "min_pwrlevel");
        if (access(node, F_OK) != 0)
            continue;
        g->gpu_levels = read_numbers(g, gpu, "gpu_available_frequencies", g->gpu_hz,
                                     GOV_MAX_GPU_LEVELS);
        if (g->gpu_levels)
            memcpy(g->gpu_dir, gpu, sizeof(g->gpu_dir));
    }
    closedir(dir);
    if (!g->gpu_levels) {
        LOGW("no kgsl GPU with a frequency table: GPU floor disabled");
        return;
    }
    qsort(g->gpu_hz, (size_t)g->gpu_levels, sizeof(g->gpu_hz[0]), descending);
}

/*
 * Clears the request lists of the vendor perf-hal (msm_performance), which pin
 * cluster floors and ceilings at boot. The format is strict: "0:v 1:v ... N:v"
 * and a newline, with no trailing space.
 */
static void release_locks(struct governor *g)
{
    static const struct { const char *node; long value; } locks[] = {
        { "cpu_min_freq", 0 },
        { "cpu_max_freq", INT_MAX },
    };
    char dir[PATH_MAX];
    join(dir, g->root, PERF_LOCKS);
    if (g->ncpus == 0)
        return;
    for (size_t l = 0; l < sizeof(locks) / sizeof(locks[0]); l++) {
        char value[1023];
        size_t used = 0;
        for (int c = 0; c < g->ncpus && used < sizeof(value); c++)
            used += (size_t)snprintf(value + used, sizeof(value) - used, "%s%d:%ld",
                                     c ? " " : "", c, locks[l].value);
        write_node(g, dir, locks[l].node, value);
    }
}

static void set_governor(struct governor *g, const char *name)
{
    for (int i = 0; i < g->npolicies; i++)
        write_node(g, g->policy[i].dir, "scaling_governor", name);
}

static void set_ceilings(struct governor *g)
{
    for (int i = 0; i < g->npolicies; i++)
        write_long(g, g->policy[i].dir, "scaling_max_freq", g->policy[i].max_khz);
}

static void set_gpu_level(struct governor *g, int level)
{
    write_long(g, g->gpu_dir, "min_pwrlevel", level);
    write_long(g, g->gpu_dir, "devfreq/min_freq", g->gpu_hz[level]);
}

void gov_init(struct governor *g, const char *root)
{
    memset(g, 0, sizeof(*g));
    snprintf(g->root, sizeof(g->root), "%s", root);

    find_cpus(g);
    find_policies(g);
    find_gpu(g);

    release_locks(g);
    if (g->gpu_levels)
        write_node(g, g->gpu_dir, "devfreq/governor", "msm-adreno-tz");

    /* Start on schedutil, floors at the hardware minimum, GPU fully dynamic. */
    set_governor(g, "schedutil");
    for (int i = 0; i < g->npolicies; i++)
        write_long(g, g->policy[i].dir, "scaling_min_freq", g->policy[i].min_khz);
    set_ceilings(g);
    if (g->gpu_levels) {
        g->gpu_level = g->gpu_levels - 1;
        set_gpu_level(g, g->gpu_level);
    }
}

/* Busy percentage since the previous sample, or -1 when no time has passed. */
static int load_since(struct gov_times *prev, struct gov_times now)
{
    long long total = now.total - prev->total;
    long long idle = now.idle - prev->idle;
    *prev = now;
    if (total <= 0)
        return -1;
    return (int)((total - idle) * 100 / total);
}

/* Parses the user..softirq columns of a /proc/stat cpu line. */
static struct gov_times parse_times(const char *columns)
{
    struct gov_times t = { 0, 0 };
    long long v[7] = { 0 };
    if (columns)
        sscanf(columns, "%lld %lld %lld %lld %lld %lld %lld", &v[0], &v[1], &v[2], &v[3], &v[4],
               &v[5], &v[6]);
    for (int i = 0; i < 7; i++)
        t.total += v[i];
    t.idle = v[3] + v[4];
    return t;
}

/* Columns of the "cpu " or "cpuN " line; NULL for an offline CPU. */
static const char *stat_line(const char *stat, const char *name)
{
    size_t len = strlen(name);
    for (const char *line = stat; line && *line; line = strchr(line, '\n')) {
        if (*line == '\n')
            line++;
        if (strncmp(line, name, len) == 0 && line[len] == ' ')
            return line + len;
    }
    return NULL;
}

static int gpu_load(struct governor *g)
{
    long load = 0;
    if (g->gpu_levels && read_numbers(g, g->gpu_dir, "devfreq/gpu_load", &load, 1) != 1)
        return 0;
    return (int)load;
}

static void smooth(struct governor *g, int raw)
{
    if (raw > g->demand) {
        g->demand = raw; /* instant rise */
        g->hold_left = 0;
    } else if (g->hold_left > 0) {
        g->hold_left--;
        g->demand = g->demand * 99 / 100 + raw / 100;
    } else if (g->demand >= HOLD_TRIGGER && raw <= HOLD_DROP) {
        g->hold_left = HOLD_TICKS;
        g->demand = g->demand * 99 / 100 + raw / 100;
    } else {
        g->demand = g->demand * 88 / 100 + raw * 12 / 100;
    }
    if (g->demand > 100)
        g->demand = 100;
}

static void switch_governor(struct governor *g)
{
    bool walt = g->walt;
    if (g->demand >= WALT_UP && !g->walt) {
        g->sched_ticks = 0;
        walt = ++g->walt_ticks >= WALT_UP_TICKS;
    } else if (g->demand < WALT_DOWN && g->walt) {
        g->walt_ticks = 0;
        walt = ++g->sched_ticks < WALT_DOWN_TICKS;
    } else {
        g->walt_ticks = 0;
        g->sched_ticks = 0;
    }
    if (walt != g->walt) {
        set_governor(g, walt ? "walt" : "schedutil");
        g->walt = walt;
    }
}

void gov_tick(struct governor *g)
{
    if (++g->lock_ticks >= LOCK_TICKS) {
        g->lock_ticks = 0;
        release_locks(g);
        /* A clamp that already happened stays until the ceiling is rewritten. */
        set_ceilings(g);
    }

    char path[PATH_MAX], stat[16384];
    join(path, g->root, "proc/stat");
    if (!read_node(g, path, stat, sizeof(stat)))
        return;
    int cpu_load = load_since(&g->all, parse_times(stat_line(stat, "cpu")));
    if (cpu_load < 0)
        return;

    /* The fastest cluster follows its own cores: a single busy thread there
     * barely shows in the average of all CPUs. */
    int prime_load = 0;
    if (g->prime >= 0) {
        const struct gov_policy *p = &g->policy[g->prime];
        for (int c = 0; c < p->ncpus; c++) {
            char name[16];
            snprintf(name, sizeof(name), "cpu%d", p->cpus[c]);
            int load = load_since(&g->cpu[p->cpus[c]], parse_times(stat_line(stat, name)));
            if (load > prime_load)
                prime_load = load;
        }
    }

    int gpu = gpu_load(g);
    smooth(g, cpu_load > gpu ? cpu_load : gpu);

    if (abs(g->demand - g->last_demand) < DEAD_ZONE)
        return;
    g->last_demand = g->demand;

    switch_governor(g);

    for (int i = 0; i < g->npolicies; i++) {
        const struct gov_policy *p = &g->policy[i];
        int demand = i == g->prime && prime_load > g->demand ? prime_load : g->demand;
        long floor = p->min_khz + (long)((long long)(p->max_khz - p->min_khz) * demand / 100);
        write_long(g, p->dir, "scaling_min_freq", floor);
    }

    if (g->gpu_levels) {
        int slowest = g->gpu_levels - 1;
        int level = slowest - g->demand * slowest / 100;
        if (level != g->gpu_level) {
            set_gpu_level(g, level);
            g->gpu_level = level;
        }
    }
}

void gov_free(struct governor *g)
{
    for (int i = 0; i < g->nfailed; i++)
        free(g->failed[i]);
    g->nfailed = 0;
}
