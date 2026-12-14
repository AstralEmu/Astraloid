// SPDX-License-Identifier: MPL-2.0
// One-shot boot helper for the AYN Thor hardware nodes.
//
// WebView refuses to run in a system-UID process, so Thor Assistant runs at a
// normal app UID and receives the hardware nodes through the supplementary
// group named by its signature HARDWARE permission (overlay/config.fs defines
// the AID, permissions/astraloid-hardware-gid.xml maps the permission to it).
// The group is looked up at runtime, never hardcoded.
//
// The pwm-fan driver creates /sys/class/hwmon/hwmonN with a dynamic index and
// a pwm1 attribute owned root:root, mode 0644; ueventd.rc cannot be extended
// from this repository. The multicolor LED class and the panel backlight expose
// attributes owned by the system UID. The helper hands every attribute to the
// Thor hardware group once per boot, mode 0660, keeping the current owner so
// the system UID keeps access. SELinux policy labels the device subtrees and
// grants this domain setattr on them.

#include <dirent.h>
#include <fcntl.h>
#include <grp.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstring>
#include <string>

namespace {

constexpr mode_t kMode = 0660;
constexpr const char* kGroupName = "system_ext_astraloid_hw";

int g_applied;
int g_failed;

// Hands one attribute to the hardware group, keeping its current owner.
void HandOver(gid_t gid, const std::string& path) {
    if (chown(path.c_str(), static_cast<uid_t>(-1), gid) != 0 ||
        chmod(path.c_str(), kMode) != 0) {
        fprintf(stderr, "thor-hardware-permissions: %s: %s\n", path.c_str(),
                strerror(errno));
        ++g_failed;
        return;
    }
    ++g_applied;
}

// True for the AYN stick zones: <side>:stick:<index>.
bool IsStickZone(const char* name) { return strstr(name, ":stick:") != nullptr; }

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

// Hands one attribute of every stick LED zone to the group.
void HandOverStickLeds(gid_t gid) {
    static const char* const kAttributes[] = {"brightness", "multi_intensity"};
    DIR* dir = opendir("/sys/class/leds");
    if (dir == nullptr) {
        fprintf(stderr, "thor-hardware-permissions: opendir /sys/class/leds: %s\n",
                strerror(errno));
        ++g_failed;
        return;
    }
    int found = 0;
    while (dirent* entry = readdir(dir)) {
        if (!IsStickZone(entry->d_name)) continue;
        ++found;
        std::string base = std::string("/sys/class/leds/") + entry->d_name;
        for (const char* attribute : kAttributes) {
            HandOver(gid, base + "/" + attribute);
        }
    }
    closedir(dir);
    if (found == 0) {
        fprintf(stderr, "thor-hardware-permissions: no stick LED zone\n");
        ++g_failed;
    }
}

// Hands the brightness of every panel backlight to the group. The panel index
// is discovered from the class directory, never assumed.
void HandOverBacklights(gid_t gid) {
    DIR* dir = opendir("/sys/class/backlight");
    if (dir == nullptr) {
        fprintf(stderr, "thor-hardware-permissions: opendir /sys/class/backlight: %s\n",
                strerror(errno));
        ++g_failed;
        return;
    }
    int found = 0;
    while (dirent* entry = readdir(dir)) {
        if (entry->d_name[0] == '.') continue;
        std::string base = std::string("/sys/class/backlight/") + entry->d_name;
        struct stat info;
        if (stat(base.c_str(), &info) != 0 || !S_ISDIR(info.st_mode)) continue;
        ++found;
        HandOver(gid, base + "/brightness");
    }
    closedir(dir);
    if (found == 0) {
        fprintf(stderr, "thor-hardware-permissions: no panel backlight\n");
        ++g_failed;
    }
}

// Hands the trigger mode of the joystick driver to the group.
void HandOverTriggers(gid_t gid) {
    HandOver(gid, "/sys/class/moorechip-joystick/joystick/triggers");
}

}  // namespace

int main() {
    struct group* hardware = getgrnam(kGroupName);
    if (hardware == nullptr) {
        fprintf(stderr,
                "thor-hardware-permissions: group %s is missing; check overlay/config.fs\n",
                kGroupName);
        return 1;
    }
    const gid_t gid = hardware->gr_gid;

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

        HandOver(gid, base + "/pwm1");
        ++found;
    }
    closedir(dir);

    if (found == 0) {
        fprintf(stderr, "thor-hardware-permissions: no pwm-fan hwmon device\n");
        ++g_failed;
    }

    HandOverStickLeds(gid);
    HandOverBacklights(gid);
    HandOverTriggers(gid);

    fprintf(stderr, "thor-hardware-permissions: %d attribute(s) handed to %s, %d failure(s)\n",
            g_applied, kGroupName, g_failed);
    return g_failed == 0 ? 0 : 1;
}
