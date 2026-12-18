// SPDX-License-Identifier: MPL-2.0
package android.content;

public class Context {
    public static final int MODE_PRIVATE = 0;
    public java.io.File getFilesDir() { return null; }
    public SharedPreferences getSharedPreferences(String name, int mode) { return null; }
    public android.content.pm.PackageManager getPackageManager() { return null; }
    public android.content.res.Resources getResources() { return null; }
    public int getColor(int res) { return 0; }
    public <T> T getSystemService(Class<T> type) { return null; }
}
