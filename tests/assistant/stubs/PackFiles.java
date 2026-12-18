// SPDX-License-Identifier: MPL-2.0
package com.thor.assistant;

import android.content.Context;

/** Host stand-in for the pack writer client: no file exists, nothing is written. */
final class PackFiles {
    PackFiles(Context context) { }
    byte[] read(String app, String dest) { return null; }
    void write(String app, String dest, byte[] data) { }
    void delete(String app, String dest) { }
}
