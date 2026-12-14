// SPDX-License-Identifier: MPL-2.0
// Runs the real thor-inputd.cpp against a fake uinput (linker --wrap) and the
// binder stubs of tests/input/stubs.
#define main thor_inputd_main
#include "thor-inputd.cpp"
#undef main

#include <cstdarg>
#include <map>
#include <set>

namespace {
std::mutex fake_mutex;
std::map<int, std::string> uinput_fds;  // fd -> device name
std::set<int> created;
std::map<int, struct input_id> uinput_ids;  // fd -> configured identity
int keyboard_creations = 0;
int failures = 0;

/* Fake source gamepad, with the identity the console's built-in pad reports. */
const struct input_id kSourceId = {BUS_VIRTUAL, 0x045e, 0x028e, 0x1234};
const char kSourceName[] = "Xbox Wireless Controller";
const int kPadKeys[] = {304, 305, 306, 307, 308, 309, 310, 311};
const int kPadAxes[] = {ABS_X, ABS_Y, ABS_RX, ABS_RY};
int fake_pad_fd = -1;

bool plugged(const char* name) {
    std::lock_guard<std::mutex> lock(fake_mutex);
    for (int fd : created) {
        if (uinput_fds[fd] == name) return true;
    }
    return false;
}
bool keyboard() { return plugged("Thor Virtual Keyboard"); }
void settle() { std::this_thread::sleep_for(kKeyboardLinger * 3); }
}  // namespace

extern "C" {
int __real_open(const char*, int, ...);
int __real_close(int);
int __real_ioctl(int, unsigned long, ...);

int __wrap_open(const char* path, int flags, ...) {
    if (std::strcmp(path, "/dev/input/event4") == 0) {
        int fd = __real_open("/dev/null", O_RDONLY);
        std::lock_guard<std::mutex> lock(fake_mutex);
        fake_pad_fd = fd;
        return fd;
    }
    if (std::strcmp(path, "/dev/uinput") != 0) return __real_open(path, flags);
    int fd = __real_open("/dev/null", O_RDWR);
    std::lock_guard<std::mutex> lock(fake_mutex);
    uinput_fds[fd] = "";
    return fd;
}
int __wrap_close(int fd) {
    {
        std::lock_guard<std::mutex> lock(fake_mutex);
        if (fd == fake_pad_fd) fake_pad_fd = -1;
        created.erase(fd);
        uinput_fds.erase(fd);
        uinput_ids.erase(fd);
    }
    return __real_close(fd);
}
int __wrap_ioctl(int fd, unsigned long request, ...) {
    va_list args;
    va_start(args, request);
    void* arg = va_arg(args, void*);
    va_end(args);
    std::lock_guard<std::mutex> lock(fake_mutex);
    if (fd == fake_pad_fd && fake_pad_fd >= 0) {
        const size_t name_size = sizeof(((struct pad_caps*)0)->name);
        if (request == THOR_EVIOCGNAME(name_size)) {
            std::memset(arg, 0, name_size);
            std::snprintf(static_cast<char*>(arg), name_size, "%s", kSourceName);
            return 0;
        }
        if (request == THOR_EVIOCGID) {
            *static_cast<struct input_id*>(arg) = kSourceId;
            return 0;
        }
        if (request == THOR_EVIOCGBIT(EV_KEY, CAP_BYTES)) {
            u8* bits = static_cast<u8*>(arg);
            std::memset(bits, 0, CAP_BYTES);
            for (int code : kPadKeys) bits[code >> 3] |= (u8)(1 << (code & 7));
            return 0;
        }
        if (request == THOR_EVIOCGBIT(EV_ABS, CAP_BYTES)) {
            u8* bits = static_cast<u8*>(arg);
            std::memset(bits, 0, CAP_BYTES);
            for (int code : kPadAxes) bits[code >> 3] |= (u8)(1 << (code & 7));
            return 0;
        }
        for (int code : kPadAxes) {
            if (request == THOR_EVIOCGABS(code)) {
                struct input_absinfo* info = static_cast<struct input_absinfo*>(arg);
                std::memset(info, 0, sizeof(*info));
                info->minimum = -32767;
                info->maximum = 32767;
                info->fuzz = 16;
                info->flat = 128;
                return 0;
            }
        }
        return 0;  /* EVIOCGRAB and any other ioctl the daemon asks of the pad */
    }
    if (uinput_fds.count(fd) == 0) return __real_ioctl(fd, request, arg);
    if (request == THOR_UI_DEV_SETUP) {
        struct uinput_setup* setup = static_cast<struct uinput_setup*>(arg);
        uinput_fds[fd] = setup->name;
        uinput_ids[fd] = setup->id;
    } else if (request == THOR_UI_DEV_CREATE) {
        created.insert(fd);
        if (uinput_fds[fd] == "Thor Virtual Keyboard") keyboard_creations++;
    } else if (request == THOR_UI_DEV_DESTROY) {
        created.erase(fd);
    }
    return 0;
}
DIR* __wrap_opendir(const char*) { return nullptr; }  // no gamepad on the host
}

#define CHECK(cond)                                                      \
    do {                                                                 \
        if (!(cond)) {                                                   \
            failures++;                                                  \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
        }                                                                \
    } while (0)

static void send(ThorInputService& service, std::initializer_list<const char*> lines) {
    for (const char* line : lines) CHECK(service.sendLine(line).isOk());
}

static bool running(ThorInputService& service) {
    bool value = false;
    CHECK(service.isRunning(&value).isOk());
    return value;
}

int main() {
    ThorInputService service;
    android::IBinder first, second, dead;

    // The keyboard exists only while the layout binds a key.
    CHECK(service.start(&first, "", 1080, 1920).isOk());
    CHECK(plugged("Thor Virtual Touchscreen"));
    CHECK(!keyboard());
    send(service, {"l", "e 1 304 h 10 10", "g 1"});
    settle();
    CHECK(!keyboard());
    send(service, {"l", "e 1 304 k 30 0"});
    settle();
    CHECK(keyboard());
    send(service, {"l", "e 1 305 k 31 0"});  // reload: no unplug in between
    settle();
    CHECK(keyboard());
    CHECK(keyboard_creations == 1);
    send(service, {"c", "l"});
    settle();
    CHECK(!keyboard());
    send(service, {"e 1 304 k 30 0"});
    settle();
    CHECK(keyboard());
    CHECK(service.stop().isOk());
    CHECK(!keyboard());
    CHECK(first.linked == nullptr);

    // A dead client's session is stopped and its devices removed.
    CHECK(service.start(&first, "", 1080, 1920).isOk());
    send(service, {"e 1 304 k 30 0"});
    settle();
    first.die();
    CHECK(!running(service));
    CHECK(!keyboard());
    CHECK(!plugged("Thor Virtual Touchscreen"));
    CHECK(service.start(&second, "", 1080, 1920).isOk());

    // A late notice from a former client leaves the current session alone.
    service.binderDied(android::wp<android::IBinder>(android::sp<android::IBinder>(&first)));
    CHECK(running(service));
    // A refused start does not take over the watch.
    CHECK(!service.start(&first, "", 1080, 1920).isOk());
    second.die();
    CHECK(!running(service));

    // The remap must act as the built-in pad: the virtual gamepad carries the
    // source's name and input_id, not a fixed "Thor Virtual Gamepad".
    android::IBinder third;
    CHECK(service.start(&third, "/dev/input/event4", 1080, 1920).isOk());
    {
        std::lock_guard<std::mutex> lock(fake_mutex);
        bool identity_checked = false;
        for (int fd : created) {
            if (uinput_fds[fd] != kSourceName) continue;
            const struct input_id& id = uinput_ids[fd];
            CHECK(id.bustype == kSourceId.bustype);
            CHECK(id.vendor == kSourceId.vendor);
            CHECK(id.product == kSourceId.product);
            CHECK(id.version == kSourceId.version);
            identity_checked = true;
        }
        CHECK(identity_checked);
    }
    CHECK(service.stop().isOk());

    // An already dead client gets no session.
    dead.dead = true;
    CHECK(!service.start(&dead, "", 1080, 1920).isOk());
    CHECK(!running(service));

    std::printf("daemon lifecycle: %d failure(s)\n", failures);
    return failures != 0;
}
