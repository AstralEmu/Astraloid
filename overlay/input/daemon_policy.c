/* SPDX-License-Identifier: MPL-2.0
 * Pure validation rules of the thor-inputd daemon. No libc dependency beyond
 * the freestanding declarations in the header.
 */
#include "daemon_policy.h"

#define PATH_PREFIX "/dev/input/event"
#define PATH_MAX_LEN 127
#define DIM_MAX 32768L
#define LINE_MAX_LEN 512

static int digits_only(const char *s) {
    if (!*s) return 0;
    for (; *s; s++) {
        if (*s < '0' || *s > '9') return 0;
    }
    return 1;
}

int thor_input_path_allowed(const char *path) {
    size_t i;
    if (path == NULL) return 0;
    if (path[0] == '\0') return 1;
    for (i = 0; i <= PATH_MAX_LEN; i++) {
        if (path[i] == '\0') break;
    }
    if (i > PATH_MAX_LEN) return 0;
    if (i <= sizeof(PATH_PREFIX) - 1) return 0;
    for (i = 0; i < sizeof(PATH_PREFIX) - 1; i++) {
        if (path[i] != PATH_PREFIX[i]) return 0;
    }
    return digits_only(path + sizeof(PATH_PREFIX) - 1);
}

int thor_input_dimensions_allowed(long width, long height) {
    return width >= 1 && height >= 1 && width <= DIM_MAX && height <= DIM_MAX;
}

int thor_input_line_allowed(const char *line, size_t length) {
    size_t i;
    if (line == NULL || length == 0 || length > LINE_MAX_LEN) return 0;
    for (i = 0; i < length; i++) {
        char c = line[i];
        if (c == '\0' || c == '\n' || c == '\r') return 0;
    }
    return 1;
}
