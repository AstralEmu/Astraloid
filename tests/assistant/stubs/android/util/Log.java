// SPDX-License-Identifier: MPL-2.0
package android.util;

public class Log {
    public static int i(String tag, String message) { return print(tag, message); }
    public static int w(String tag, String message) { return print(tag, message); }
    public static int e(String tag, String message, Throwable cause) { return print(tag, message); }

    private static int print(String tag, String message) {
        System.out.println(tag + ": " + message);
        return 0;
    }
}
