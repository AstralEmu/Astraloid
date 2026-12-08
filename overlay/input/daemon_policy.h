/* SPDX-License-Identifier: MPL-2.0
 * Pure validation rules of the thor-inputd daemon. Kept free of Android and
 * Linux headers so the host tests assert the same code the device runs.
 */
#ifndef THOR_DAEMON_POLICY_H
#define THOR_DAEMON_POLICY_H

#include <stddef.h>

/* An empty path selects capability-based discovery. An explicit path is only
 * accepted when it names an event node under /dev/input; the daemon must never
 * open an arbitrary file on behalf of a caller. */
int thor_input_path_allowed(const char *path);

/* Raw panel dimensions used to declare the virtual touchscreen. */
int thor_input_dimensions_allowed(long width, long height);

/* One mapping-protocol command: no newline, no NUL, bounded length. */
int thor_input_line_allowed(const char *line, size_t length);

#endif
