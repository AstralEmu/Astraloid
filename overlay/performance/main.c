// SPDX-License-Identifier: MPL-2.0
#include "governor.h"

#include <errno.h>
#include <time.h>

int main(void)
{
    static struct governor g;
    gov_init(&g, "");
    for (;;) {
        struct timespec tick = { 0, GOV_TICK_MS * 1000000L };
        while (nanosleep(&tick, &tick) != 0 && errno == EINTR) {
        }
        gov_tick(&g);
    }
}
