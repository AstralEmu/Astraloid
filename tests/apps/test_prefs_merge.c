/* SPDX-License-Identifier: MPL-2.0
 * Host test of the merge the prefs helper applies on the device: the entries
 * the file lacks are added, an entry the app or the user already set keeps its
 * value, and a malformed file is refused instead of overwritten.
 */
#include "prefs-merge.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;

static void check(int condition, const char *what) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", what);
        failures++;
    }
}

int main(void) {
    const char *tpl =
        "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n"
        "<map>\n"
        "    <boolean name=\"flutter.welcomeShown\" value=\"true\" />\n"
        "    <string name=\"flutter.groupBy\">category</string>\n"
        "    <long name=\"flutter.updateInterval\" value=\"1440\" />\n"
        "</map>\n";
    const char *existing =
        "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n"
        "<map>\n"
        "    <string name=\"flutter.groupBy\">none</string>\n"
        "    <boolean name=\"flutter.firstRun\" value=\"false\" />\n"
        "</map>\n";
    char *merged = NULL, *again = NULL;

    check(prefs_merge(NULL, tpl, &merged) == 0, "merge without an existing file");
    check(merged != NULL && strcmp(merged, tpl) == 0,
          "without a file the template is installed verbatim");
    free(merged);
    merged = NULL;

    check(prefs_merge("", tpl, &merged) == 0, "merge with an empty file");
    check(merged != NULL && strcmp(merged, tpl) == 0,
          "an empty file is filled with the template");
    free(merged);
    merged = NULL;

    check(prefs_merge(existing, tpl, &merged) == 0, "merge into an existing file");
    check(merged != NULL && strstr(merged, "name=\"flutter.groupBy\">none") != NULL,
          "an entry already set keeps its value");
    check(merged != NULL && strstr(merged, "name=\"flutter.groupBy\">category") == NULL,
          "the template does not override an existing value");
    check(merged != NULL && strstr(merged, "flutter.updateInterval") != NULL,
          "a missing entry is appended");
    check(merged != NULL && strstr(merged, "flutter.welcomeShown") != NULL,
          "a missing boolean is appended");
    check(merged != NULL && strstr(merged, "flutter.firstRun") != NULL,
          "an unrelated entry is preserved");
    check(merged != NULL && strstr(merged, "</map>") != NULL, "the closing tag is kept");
    check(merged != NULL && strncmp(merged, existing, strlen("<map>\n")) == 0,
          "the existing header is preserved");
    check(prefs_merge(merged, tpl, &again) == 0 && again != NULL && strcmp(again, merged) == 0,
          "merging twice changes nothing");
    free(again);
    again = NULL;
    free(merged);
    merged = NULL;

    check(prefs_merge("<map>\n", tpl, &merged) != 0,
          "a malformed existing file is refused, not overwritten");
    check(prefs_merge(NULL, "<map>\n", &merged) != 0, "a malformed template is refused");
    check(merged == NULL, "a refused merge returns no buffer");

    if (failures != 0) {
        fprintf(stderr, "%d failure(s)\n", failures);
        return 1;
    }
    printf("prefs merge: all checks passed\n");
    return 0;
}
