// SPDX-License-Identifier: MPL-2.0
// One-shot boot helper for the AYN Thor fan.
//
// The pwm-fan driver creates /sys/class/hwmon/hwmonN with a dynamic index and
// a pwm1 attribute owned root:root, mode 0644. ueventd.rc cannot be extended
// from this repository, and the driver has no platform service, so the node is
// handed to the system UID here, once per boot. SELinux policy labels the
// device subtree thor_sysfs_fan and grants this domain setattr on it.

#include <dirent.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>
#include <string>

namespace {

// Android's AID_SYSTEM is a stable, documented UID (android_filesystem_config).
constexpr uid_t kSystemUid = 1000;
constexpr gid_t kSystemGid = 1000;
constexpr mode_t kMode = 0660;

// True when the hwmon device's parent is bound to the pwm-fan driver. The
// driver core creates device/driver links, and reading a sysfs symlink needs
// only the baseline sysfs lnk_file read grant, so no attribute file is opened.
bool IsPwmFan(const std::string& hwmon_dir) {
    char buf[PATH_MAX];
    ssize_t n = readlink((hwmon_dir + "/device/driver").c_str(), buf, sizeof(buf) - 1);
    if (n <= 0) return false;
    buf[n] = '\0';
    std::string driver(buf);
    size_t slash = driver.rfind('/');
    return driver.compare(slash == std::string::npos ? 0 : slash + 1,
                          std::string::npos, "pwm-fan") == 0;
}

}  // namespace

int main() {
    DIR* dir = opendir("/sys/class/hwmon");
    if (dir == nullptr) {
        perror("opendir /sys/class/hwmon");
        return 0;
    }

    int found = 0;
    while (dirent* entry = readdir(dir)) {
        if (strncmp(entry->d_name, "hwmon", 5) != 0) continue;
        std::string base = std::string("/sys/class/hwmon/") + entry->d_name;
        if (!IsPwmFan(base)) continue;

        std::string pwm = base + "/pwm1";
        if (chown(pwm.c_str(), kSystemUid, kSystemGid) != 0 ||
            chmod(pwm.c_str(), kMode) != 0) {
            perror(pwm.c_str());
            continue;
        }
        ++found;
    }
    closedir(dir);

    if (found == 0) {
        fprintf(stderr, "thor-hardware-permissions: no pwm-fan hwmon device\n");
    }
    return 0;
}
