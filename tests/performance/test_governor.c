// SPDX-License-Identifier: MPL-2.0
// Drives the governor over a fake /sys and /proc. argv[1] is an empty directory.
#include "governor.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static char root[PATH_MAX];
static int failures;
static long long busy, idle, busy7, idle7;

#define CHECK(cond) \
    do { \
        if (!(cond)) { \
            fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #cond); \
            failures++; \
        } \
    } while (0)

static void put(const char *path, const char *fmt, ...)
{
    char full[2 * PATH_MAX];
    snprintf(full, sizeof(full), "%s/%s", root, path);
    for (char *p = full + strlen(root) + 1; (p = strchr(p, '/')); p++) {
        *p = '\0';
        mkdir(full, 0700);
        *p = '/';
    }
    FILE *f = fopen(full, "w");
    if (!f) {
        perror(full);
        exit(1);
    }
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fclose(f);
}

/* Content of a node without its trailing newline. */
static const char *get(const char *path)
{
    static char buf[1024];
    char full[2 * PATH_MAX];
    snprintf(full, sizeof(full), "%s/%s", root, path);
    FILE *f = fopen(full, "r");
    if (!f)
        return "<missing>";
    size_t n = fread(buf, 1, sizeof(buf) - 1, f);
    fclose(f);
    if (n && buf[n - 1] == '\n')
        n--;
    buf[n] = '\0';
    return buf;
}

#define IS(path, want) CHECK(strcmp(get(path), want) == 0)
#define POLICY(n, node) "sys/devices/system/cpu/cpufreq/policy" #n "/" node
#define KGSL(node) "sys/class/kgsl/kgsl-3d0/" node
#define LOCK(node) "sys/kernel/msm_performance/parameters/" node

static void policy(int first, const char *cpus, long min, long max, const char *available)
{
    char dir[128], path[256];
    snprintf(dir, sizeof(dir), "sys/devices/system/cpu/cpufreq/policy%d", first);
#define NODE(name, fmt, value) \
    (snprintf(path, sizeof(path), "%s/%s", dir, name), put(path, fmt, value))
    NODE("related_cpus", "%s\n", cpus);
    NODE("cpuinfo_min_freq", "%ld\n", min);
    NODE("cpuinfo_max_freq", "%ld\n", max);
    NODE("scaling_available_frequencies", "%s \n", available);
    NODE("scaling_governor", "%s\n", "performance");
    NODE("scaling_min_freq", "%s\n", "0");
    NODE("scaling_max_freq", "%s\n", "0");
}

/* The Thor layout; the BIG boost step is only in the boost list. */
static void thor_tree(void)
{
    put("sys/devices/system/cpu/present", "0-7\n");
    policy(0, "0 1 2", 307200, 2016000, "307200 1459200 2016000");
    policy(3, "3 4 5 6", 499200, 2707200, "499200 2707200");
    put(POLICY(3, "scaling_boost_frequencies"), "2803200 \n");
    policy(7, "7", 595200, 3187200, "595200 3187200");
    put(KGSL("min_pwrlevel"), "2\n");
    put(KGSL("gpu_available_frequencies"),
        "680000000 615000000 550000000 475000000 401000000 348000000 295000000 220000000 "
        "124800000 \n");
    put(KGSL("devfreq/governor"), "simple_ondemand\n");
    put(KGSL("devfreq/min_freq"), "0\n");
    put(KGSL("devfreq/gpu_load"), "0\n");
    put(LOCK("cpu_min_freq"), "pinned\n");
    put(LOCK("cpu_max_freq"), "pinned\n");
}

static void stat_file(int with_cpu7)
{
    char cpu7[128] = "";
    if (with_cpu7)
        snprintf(cpu7, sizeof(cpu7), "cpu7 %lld 0 0 %lld 0 0 0 0 0 0\n", busy7, idle7);
    put("proc/stat", "cpu  %lld 0 0 %lld 0 0 0 0 0 0\ncpu0 1 0 0 1 0 0 0 0 0 0\n%sintr 1\n",
        busy, idle, cpu7);
}

/* One tick with the given loads over the elapsed interval, in percent. */
static void step(struct governor *g, int load, int load7, int gpu)
{
    busy += load;
    idle += 100 - load;
    busy7 += load7;
    idle7 += 100 - load7;
    stat_file(1);
    put(KGSL("devfreq/gpu_load"), "%d\n", gpu);
    gov_tick(g);
}

static void start(struct governor *g)
{
    busy = idle = busy7 = idle7 = 0;
    thor_tree();
    stat_file(1);
    gov_init(g, root);
}

static void boot_settings(void)
{
    struct governor g;
    start(&g);
    CHECK(g.npolicies == 3 && g.prime == 2 && g.gpu_levels == 9);
    IS(LOCK("cpu_min_freq"), "0:0 1:0 2:0 3:0 4:0 5:0 6:0 7:0");
    IS(LOCK("cpu_max_freq"), "0:2147483647 1:2147483647 2:2147483647 3:2147483647 "
                             "4:2147483647 5:2147483647 6:2147483647 7:2147483647");
    IS(POLICY(0, "scaling_governor"), "schedutil");
    IS(POLICY(7, "scaling_governor"), "schedutil");
    IS(POLICY(0, "scaling_min_freq"), "307200");
    IS(POLICY(0, "scaling_max_freq"), "2016000");
    IS(POLICY(3, "scaling_max_freq"), "2803200");
    IS(POLICY(7, "scaling_min_freq"), "595200");
    IS(KGSL("devfreq/governor"), "msm-adreno-tz");
    IS(KGSL("min_pwrlevel"), "8");
    IS(KGSL("devfreq/min_freq"), "124800000");
    gov_free(&g);
}

static void floors(void)
{
    struct governor g;
    start(&g);
    step(&g, 20, 90, 0);
    CHECK(g.demand == 20);
    IS(POLICY(0, "scaling_min_freq"), "648960");   /* 307200 + 1708800 * 20% */
    IS(POLICY(3, "scaling_min_freq"), "960000");   /* 499200 + 2304000 * 20% */
    IS(POLICY(7, "scaling_min_freq"), "2928000");  /* own load: 90% */
    IS(KGSL("min_pwrlevel"), "7");
    IS(KGSL("devfreq/min_freq"), "220000000");
    step(&g, 10, 10, 100); /* the GPU alone raises the demand */
    CHECK(g.demand == 100);
    IS(POLICY(0, "scaling_min_freq"), "2016000");
    IS(KGSL("min_pwrlevel"), "0");
    IS(KGSL("devfreq/min_freq"), "680000000");
    gov_free(&g);
}

static void governor_hysteresis(void)
{
    struct governor g;
    start(&g);
    step(&g, 50, 50, 0);
    IS(POLICY(0, "scaling_governor"), "schedutil"); /* one tick is not enough */
    step(&g, 60, 60, 0);
    IS(POLICY(0, "scaling_governor"), "walt");
    IS(POLICY(7, "scaling_governor"), "walt");
    int below = 0;
    for (int i = 0; i < 40 && g.walt; i++) {
        int last = g.last_demand;
        step(&g, 0, 0, 0);
        if (g.last_demand != last && g.demand < 35)
            below++;
        else
            CHECK(g.walt); /* only evaluated ticks below the threshold count */
    }
    CHECK(below == 10);
    IS(POLICY(3, "scaling_governor"), "schedutil");
    gov_free(&g);

    /* As in the old module: a steady demand stays in the dead zone, so the
     * second tick needed for walt is never counted. */
    start(&g);
    for (int i = 0; i < 5; i++)
        step(&g, 100, 100, 0);
    IS(POLICY(0, "scaling_governor"), "schedutil");
    gov_free(&g);
}

static void transition_hold(void)
{
    struct governor g;
    start(&g);
    step(&g, 100, 100, 0);
    step(&g, 10, 10, 0);
    CHECK(g.demand == 99 && g.hold_left == 20);
    for (int i = 0; i < 20; i++)
        step(&g, 10, 10, 0);
    CHECK(g.demand == 79 && g.hold_left == 0); /* about 1% per tick */
    step(&g, 10, 10, 0);
    CHECK(g.demand == 79 * 99 / 100 && g.hold_left == 20); /* still >= 60: re-armed */
    step(&g, 100, 100, 0);
    CHECK(g.demand == 100 && g.hold_left == 0); /* a burst cancels the hold */
    gov_free(&g);

    start(&g);
    step(&g, 59, 59, 0);
    step(&g, 0, 0, 0);
    CHECK(g.demand == 51 && g.hold_left == 0); /* below the trigger: 88% decay */
    gov_free(&g);
}

static void locks_are_reasserted(void)
{
    struct governor g;
    start(&g);
    put(LOCK("cpu_min_freq"), "pinned\n");
    put(POLICY(3, "scaling_max_freq"), "2707200\n");
    for (int i = 0; i < 99; i++)
        step(&g, 0, 0, 0);
    IS(LOCK("cpu_min_freq"), "pinned");
    IS(POLICY(3, "scaling_max_freq"), "2707200");
    step(&g, 0, 0, 0);
    IS(LOCK("cpu_min_freq"), "0:0 1:0 2:0 3:0 4:0 5:0 6:0 7:0");
    IS(POLICY(3, "scaling_max_freq"), "2803200");
    gov_free(&g);
}

static void offline_prime_core(void)
{
    struct governor g;
    start(&g);
    busy = 40;
    idle = 60;
    stat_file(0);
    gov_tick(&g);
    CHECK(g.demand == 40);
    IS(POLICY(7, "scaling_min_freq"), "1632000"); /* follows the global demand */
    gov_free(&g);
}

/* Last: removes nodes from the shared tree, then runs on an empty one. */
static void missing_nodes(const char *empty)
{
    struct governor g;
    start(&g);
    char path[2 * PATH_MAX];
    const char *gone[] = { LOCK("cpu_min_freq"), KGSL("min_pwrlevel"),
                           POLICY(0, "scaling_governor"), POLICY(7, "cpuinfo_max_freq") };
    gov_free(&g);
    for (size_t i = 0; i < sizeof(gone) / sizeof(gone[0]); i++) {
        snprintf(path, sizeof(path), "%s/%s", root, gone[i]);
        CHECK(unlink(path) == 0);
    }
    gov_init(&g, root);
    CHECK(g.npolicies == 2 && g.gpu_levels == 0);
    for (int i = 0; i < 3; i++) {
        busy += 80;
        idle += 20;
        stat_file(1);
        gov_tick(&g);
    }
    IS(POLICY(3, "scaling_min_freq"), "2342400"); /* what is left still works */
    CHECK(strcmp(get(LOCK("cpu_min_freq")), "<missing>") == 0); /* never created */
    gov_free(&g);

    gov_init(&g, empty);
    for (int i = 0; i < 101; i++)
        gov_tick(&g);
    CHECK(g.npolicies == 0 && g.gpu_levels == 0 && g.demand == 0);
    gov_free(&g);
}

int main(int argc, char **argv)
{
    if (argc != 3) {
        fprintf(stderr, "usage: %s <fake root> <empty root>\n", argv[0]);
        return 2;
    }
    snprintf(root, sizeof(root), "%s", argv[1]);
    boot_settings();
    floors();
    governor_hysteresis();
    transition_hold();
    locks_are_reasserted();
    offline_prime_core();
    missing_nodes(argv[2]);
    if (failures)
        return 1;
    puts("performance governor tests passed");
    return 0;
}
