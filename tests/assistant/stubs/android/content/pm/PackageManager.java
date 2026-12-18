// SPDX-License-Identifier: MPL-2.0
package android.content.pm;

public class PackageManager {
    public static class NameNotFoundException extends Exception {
        private static final long serialVersionUID = 1L;
    }
    public Object getPackageInfo(String pkg, int flags) throws NameNotFoundException { return pkg; }
    public ApplicationInfo getApplicationInfo(String pkg, int flags) throws NameNotFoundException {
        return new ApplicationInfo();
    }
    public android.graphics.drawable.Drawable getApplicationIcon(String pkg)
            throws NameNotFoundException {
        throw new NameNotFoundException();
    }
}
