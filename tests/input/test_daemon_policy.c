/* SPDX-License-Identifier: MPL-2.0
 * Host tests for the thor-inputd validation rules. These are the same functions
 * the device runs, so a boundary change is caught before a ROM build.
 */
#include <stdio.h>
#include <string.h>

#include "daemon_policy.h"

static int failures;

static void expect(int condition, const char *what) {
    if (condition) return;
    fprintf(stderr, "FAIL: %s\n", what);
    failures++;
}

int main(void) {
    /* Empty selects capability-based discovery; an explicit path must name an
     * event node. Anything else would let a caller open an arbitrary file. */
    expect(thor_input_path_allowed("") == 1, "empty path selects discovery");
    expect(thor_input_path_allowed("/dev/input/event0") == 1, "event0");
    expect(thor_input_path_allowed("/dev/input/event42") == 1, "event42");
    expect(thor_input_path_allowed("/dev/input/event") == 0, "prefix without index");
    expect(thor_input_path_allowed("/dev/input/eventx") == 0, "non-digit index");
    expect(thor_input_path_allowed("/dev/input/event0/extra") == 0, "suffix after index");
    expect(thor_input_path_allowed("/dev/input/mice") == 0, "not an event node");
    expect(thor_input_path_allowed("/dev/uinput") == 0, "uinput is not a source");
    expect(thor_input_path_allowed("../dev/input/event0") == 0, "relative traversal");
    expect(thor_input_path_allowed(NULL) == 0, "NULL path");

    expect(thor_input_dimensions_allowed(1, 1) == 1, "minimum size");
    expect(thor_input_dimensions_allowed(1080, 1920) == 1, "Thor panel size");
    expect(thor_input_dimensions_allowed(32768, 32768) == 1, "maximum size");
    expect(thor_input_dimensions_allowed(0, 1920) == 0, "zero width");
    expect(thor_input_dimensions_allowed(1080, 0) == 0, "zero height");
    expect(thor_input_dimensions_allowed(-1, 1920) == 0, "negative width");
    expect(thor_input_dimensions_allowed(32769, 1920) == 0, "oversized width");

    expect(thor_input_line_allowed("l 1 2", 5) == 1, "layout line");
    expect(thor_input_line_allowed("o norm", 6) == 1, "norm command");
    expect(thor_input_line_allowed("", 0) == 0, "empty line");
    expect(thor_input_line_allowed(NULL, 1) == 0, "NULL line");
    expect(thor_input_line_allowed("a\nb", 3) == 0, "newline");
    expect(thor_input_line_allowed("a\rb", 3) == 0, "carriage return");
    expect(thor_input_line_allowed("a\0b", 3) == 0, "embedded NUL");

    char line[513];
    memset(line, 'x', sizeof(line));
    expect(thor_input_line_allowed(line, 512) == 1, "512-byte line");
    expect(thor_input_line_allowed(line, 513) == 0, "513-byte line");

    if (failures != 0) {
        fprintf(stderr, "%d daemon policy checks failed\n", failures);
        return 1;
    }
    printf("daemon policy: all checks passed\n");
    return 0;
}
