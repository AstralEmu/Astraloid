// SPDX-License-Identifier: MPL-2.0
#include "governor.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <time.h>

#ifdef __ANDROID__
#include <log/log.h>
#include <sys/system_properties.h>
#define LOGW(...) ((void)__android_log_print(ANDROID_LOG_WARN, "astraloid-perfd", __VA_ARGS__))
#else
/* Host builds (tests) compile the daemon but never run this wait. */
#define PROP_VALUE_MAX 92
static int __system_property_get(const char *name, char *value)
{
    (void)name;
    value[0] = '\0';
    return 0;
}
#define LOGW(...) (fprintf(stderr, "astraloid-perfd: " __VA_ARGS__), fputc('\n', stderr))
#endif

/* kernel-post-boot (init.kernel.post_boot.sh) writes the vendor's own
 * settings after boot_completed; a write before it ends with the vendor
 * values. Property changes of init.svc.* never dispatch property-trigger
 * actions on this ROM (tk-ef0a60), so the state is read directly, with a
 * bound that only ever degrades to the state before this daemon ran. */
#define KP_BOOT_TIMEOUT 120

static int wait_kernel_post_boot(void)
{
    int waited = 0;
    char value[PROP_VALUE_MAX];

    while (waited < KP_BOOT_TIMEOUT) {
        value[0] = '\0';
        __system_property_get("init.svc.kernel-post-boot", value);
        if (strcmp(value, "stopped") == 0)
            return 0;
        sleep(1);
        waited++;
    }
    LOGW("kernel-post-boot did not stop within %ds; governor writes skipped", KP_BOOT_TIMEOUT);
    return 1;
}

int main(void)
{
    static struct governor g;
    if (wait_kernel_post_boot() != 0)
        return 1;
    gov_init(&g, "");
    for (;;) {
        struct timespec tick = { 0, GOV_TICK_MS * 1000000L };
        while (nanosleep(&tick, &tick) != 0 && errno == EINTR) {
        }
        gov_tick(&g);
    }
}
