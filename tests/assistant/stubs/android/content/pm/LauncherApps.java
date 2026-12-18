// SPDX-License-Identifier: MPL-2.0
package android.content.pm;

import android.os.UserHandle;

public class LauncherApps {
    public abstract static class Callback {
        public abstract void onPackageRemoved(String pkg, UserHandle user);
        public abstract void onPackageAdded(String pkg, UserHandle user);
        public abstract void onPackageChanged(String pkg, UserHandle user);
        public abstract void onPackagesAvailable(String[] pkgs, UserHandle user, boolean replacing);
        public abstract void onPackagesUnavailable(String[] pkgs, UserHandle user, boolean replacing);
    }
    public void registerCallback(Callback callback) { }
    public void unregisterCallback(Callback callback) { }
}
