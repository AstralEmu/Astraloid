/* SPDX-License-Identifier: MPL-2.0
 * thor-inputd -- unprivileged system_ext daemon for the Thor mapping engine.
 *
 * It replaces the su-driven thor-input process: Thor Assistant binds the
 * unstable AIDL interface thor.input, asks for a mapping session, then sends
 * one protocol line per call. The daemon owns the physical gamepad, the
 * virtual uinput devices and their lifetime.
 *
 * Security:
 *   - init runs it as nobody:input,uhid with no capabilities;
 *   - SELinux confines it to the thor_input domain and the thor_input_service
 *     label;
 *   - every transaction checks com.thor.assistant.permission.CONTROL_INPUT
 *     (signature) against the calling pid/uid;
 *   - start() only accepts an empty path (capability discovery) or
 *     /dev/input/eventN, never an arbitrary file.
 */
#define LOG_TAG "thor-inputd"

extern "C" {
#include "daemon_policy.h"
#include "input.h"
}

#include "thor/input/BnThorInput.h"

#include <binder/IPCThreadState.h>
#include <binder/IServiceManager.h>
#include <binder/ProcessState.h>
#include <binder/Status.h>
#include <log/log.h>
#include <utils/Errors.h>
#include <utils/String16.h>
#include <utils/StrongPointer.h>

#include <dirent.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <deque>
#include <initializer_list>
#include <mutex>
#include <string>
#include <thread>

namespace {

constexpr const char* kControlPermission =
        "com.thor.assistant.permission.CONTROL_INPUT";
constexpr const char* kServiceName = "thor.input";
constexpr size_t kMaxQueuedLines = 4096;
constexpr auto kTickPeriod = std::chrono::milliseconds(16);
constexpr auto kReconnectPeriod = std::chrono::seconds(1);
/* A layout reload is 'l' followed by one transaction per entry: wait this long
 * before removing the keyboard so a reload does not unplug and replug it. */
constexpr auto kKeyboardLinger = std::chrono::milliseconds(200);

/* Linux input/uinput ioctls, derived from the ABI structs in input.h instead of
 * hardcoded numbers so the values stay correct if the struct layout is checked
 * on another 64-bit target. */
#define THOR_UI_DEV_CREATE _IO(0x55, 1)
#define THOR_UI_DEV_DESTROY _IO(0x55, 2)
#define THOR_UI_DEV_SETUP _IOW(0x55, 3, struct uinput_setup)
#define THOR_UI_ABS_SETUP _IOW(0x55, 4, struct uinput_abs_setup)
#define THOR_UI_SET_EVBIT _IOW(0x55, 100, int)
#define THOR_UI_SET_KEYBIT _IOW(0x55, 101, int)
#define THOR_UI_SET_RELBIT _IOW(0x55, 102, int)
#define THOR_UI_SET_ABSBIT _IOW(0x55, 103, int)
#define THOR_UI_SET_PROPBIT _IOW(0x55, 110, int)
#define THOR_EVIOCGID \
    _IOC(_IOC_READ, 'E', 0x02, sizeof(struct input_id))
#define THOR_EVIOCGNAME(len) _IOC(_IOC_READ, 'E', 0x06, (len))
#define THOR_EVIOCGBIT(ev, len) _IOC(_IOC_READ, 'E', 0x20 + (ev), (len))
#define THOR_EVIOCGABS(code) \
    _IOC(_IOC_READ, 'E', 0x40 + (code), sizeof(struct input_absinfo))
#define THOR_EVIOCGRAB _IOW('E', 0x90, int)

int g_touch_fd = -1;
int g_gp_fd = -1;
int g_kb_fd = -1;
int g_ms_fd = -1;

void close_device(int* fd) {
    if (*fd >= 0) {
        close(*fd);
        *fd = -1;
    }
}

}  // namespace

extern "C" void pl_emit(int dev, u16 type, u16 code, s32 value) {
    int fd = -1;
    switch (dev) {
        case DEV_TOUCH: fd = g_touch_fd; break;
        case DEV_GP:    fd = g_gp_fd;    break;
        case DEV_KB:    fd = g_kb_fd;    break;
        case DEV_MS:    fd = g_ms_fd;    break;
        default:        return;
    }
    if (fd < 0) return;

    struct input_event event;
    std::memset(&event, 0, sizeof(event));
    event.type = type;
    event.code = code;
    event.value = value;
    ssize_t written = write(fd, &event, sizeof(event));
    if (written != static_cast<ssize_t>(sizeof(event))) {
        ALOGW("short write to virtual device %d: %s", dev, std::strerror(errno));
    }
}

namespace {

void zero_bytes(void* data, size_t size) {
    std::memset(data, 0, size);
}

void copy_caps(struct pad_caps* dst, const struct pad_caps* src) {
    std::memcpy(dst, src, sizeof(*dst));
}

bool caps_equal(const struct pad_caps* a, const struct pad_caps* b) {
    /* The identity configures the virtual device: a changed pad rebuilds it. */
    if (std::memcmp(&a->id, &b->id, sizeof(a->id)) != 0) return false;
    if (std::strcmp(a->name, b->name) != 0) return false;
    if (a->axis_count != b->axis_count) return false;
    if (std::memcmp(a->keybits, b->keybits, CAP_BYTES) != 0) return false;
    if (std::memcmp(a->absbits, b->absbits, CAP_BYTES) != 0) return false;
    for (int i = 0; i < a->axis_count; i++) {
        if (a->axes[i].code != b->axes[i].code) return false;
        if (a->axes[i].minimum != b->axes[i].minimum) return false;
        if (a->axes[i].maximum != b->axes[i].maximum) return false;
        if (a->axes[i].fuzz != b->axes[i].fuzz) return false;
        if (a->axes[i].flat != b->axes[i].flat) return false;
        if (a->axes[i].resolution != b->axes[i].resolution) return false;
    }
    return true;
}

/* Identity of the virtual devices this daemon owns (not the gamepad mirror). */
void virtual_id(u16 vendor, u16 product, struct input_id* id) {
    zero_bytes(id, sizeof(*id));
    id->bustype = BUS_VIRTUAL;
    id->vendor = vendor;
    id->product = product;
    id->version = 1;
}

int dev_setup(int fd, const struct input_id* id, const char* name) {
    struct uinput_setup setup;
    zero_bytes(&setup, sizeof(setup));
    setup.id = *id;
    /* uinput_setup.name holds 80 bytes; a longer source name is truncated. */
    std::snprintf(setup.name, sizeof(setup.name), "%.*s",
                  static_cast<int>(sizeof(setup.name)) - 1, name);
    setup.ff_effects_max = 0;
    return ioctl(fd, THOR_UI_DEV_SETUP, &setup);
}

int abs_setup_range(int fd, u16 code, s32 minimum, s32 maximum) {
    struct uinput_abs_setup setup;
    zero_bytes(&setup, sizeof(setup));
    setup.code = code;
    setup.absinfo.minimum = minimum;
    setup.absinfo.maximum = maximum;
    return ioctl(fd, THOR_UI_ABS_SETUP, &setup);
}

int abs_setup_axis(int fd, const struct pad_axis* axis) {
    struct uinput_abs_setup setup;
    zero_bytes(&setup, sizeof(setup));
    setup.code = axis->code;
    setup.absinfo.minimum = axis->minimum;
    setup.absinfo.maximum = axis->maximum;
    setup.absinfo.fuzz = axis->fuzz;
    setup.absinfo.flat = axis->flat;
    setup.absinfo.resolution = axis->resolution;
    return ioctl(fd, THOR_UI_ABS_SETUP, &setup);
}

int open_uinput() {
    return open("/dev/uinput", O_RDWR | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
}

/* Virtual touchscreen, vendor 0x5448 product 0x0001. */
int touch_open(int raw_width, int raw_height) {
    g_touch_fd = open_uinput();
    if (g_touch_fd < 0) {
        ALOGE("cannot open /dev/uinput: %s", std::strerror(errno));
        return -1;
    }

    ioctl(g_touch_fd, THOR_UI_SET_EVBIT, EV_KEY);
    ioctl(g_touch_fd, THOR_UI_SET_EVBIT, EV_ABS);
    ioctl(g_touch_fd, THOR_UI_SET_EVBIT, EV_SYN);
    ioctl(g_touch_fd, THOR_UI_SET_KEYBIT, BTN_TOUCH);

    ioctl(g_touch_fd, THOR_UI_SET_ABSBIT, ABS_MT_SLOT);
    ioctl(g_touch_fd, THOR_UI_SET_ABSBIT, ABS_MT_TOUCH_MAJOR);
    ioctl(g_touch_fd, THOR_UI_SET_ABSBIT, ABS_MT_POSITION_X);
    ioctl(g_touch_fd, THOR_UI_SET_ABSBIT, ABS_MT_POSITION_Y);
    ioctl(g_touch_fd, THOR_UI_SET_ABSBIT, ABS_MT_TRACKING_ID);
    ioctl(g_touch_fd, THOR_UI_SET_PROPBIT, INPUT_PROP_DIRECT);

    int abs_failures = 0;
    if (abs_setup_range(g_touch_fd, ABS_MT_SLOT, 0, MAX_SLOTS - 1) < 0) abs_failures++;
    if (abs_setup_range(g_touch_fd, ABS_MT_TOUCH_MAJOR, 0, 255) < 0) abs_failures++;
    if (abs_setup_range(g_touch_fd, ABS_MT_POSITION_X, 0, raw_width - 1) < 0) abs_failures++;
    if (abs_setup_range(g_touch_fd, ABS_MT_POSITION_Y, 0, raw_height - 1) < 0) abs_failures++;
    if (abs_setup_range(g_touch_fd, ABS_MT_TRACKING_ID, 0, 65535) < 0) abs_failures++;
    if (abs_failures > 0) {
        ALOGE("%d touchscreen axes were not accepted by uinput", abs_failures);
        close_device(&g_touch_fd);
        return -1;
    }

    struct input_id touch_id;
    virtual_id(0x5448, 0x0001, &touch_id);
    if (dev_setup(g_touch_fd, &touch_id, "Thor Virtual Touchscreen") < 0) {
        ALOGE("cannot configure the virtual touchscreen: %s", std::strerror(errno));
        close_device(&g_touch_fd);
        return -1;
    }
    if (ioctl(g_touch_fd, THOR_UI_DEV_CREATE, 0) < 0) {
        ALOGE("cannot create virtual touchscreen: %s", std::strerror(errno));
        close_device(&g_touch_fd);
        return -1;
    }
    return 0;
}

void touch_destroy() {
    if (g_touch_fd < 0) return;
    ioctl(g_touch_fd, THOR_UI_DEV_DESTROY, 0);
    close_device(&g_touch_fd);
}

/* Virtual gamepad mirroring every key and axis of the source. */
int gp_create(const struct pad_caps* caps) {
    struct pad_axis axes[MAX_PAD_AXES];
    int axis_count = gp_axis_plan(caps, axes, MAX_PAD_AXES);

    g_gp_fd = open_uinput();
    if (g_gp_fd < 0) {
        ALOGE("cannot open /dev/uinput for the gamepad: %s", std::strerror(errno));
        return -1;
    }

    ioctl(g_gp_fd, THOR_UI_SET_EVBIT, EV_KEY);
    ioctl(g_gp_fd, THOR_UI_SET_EVBIT, EV_ABS);
    ioctl(g_gp_fd, THOR_UI_SET_EVBIT, EV_SYN);

    for (int code = 1; code <= KEY_MAX; code++) {
        if (bit_test(caps->keybits, code)) ioctl(g_gp_fd, THOR_UI_SET_KEYBIT, code);
    }

    int abs_failures = 0;
    for (int i = 0; i < axis_count; i++) {
        if (ioctl(g_gp_fd, THOR_UI_SET_ABSBIT, axes[i].code) < 0) abs_failures++;
    }
    /* The remap must act as the built-in pad: a different name or input_id is a
     * different controller for Android, games and emulators, which then drop
     * their built-in mapping. Mirror the source identity. uinput cannot set
     * uniq or phys, so only those two stay empty. */
    struct input_id gp_id = caps->id;
    if (gp_id.bustype == 0 && gp_id.vendor == 0 && gp_id.product == 0) {
        virtual_id(0x5448, 0x0002, &gp_id);
    }
    const char* gp_name =
            caps->name[0] != '\0' ? caps->name : "Thor Virtual Gamepad";
    if (dev_setup(g_gp_fd, &gp_id, gp_name) < 0) {
        ALOGE("cannot configure the virtual gamepad: %s", std::strerror(errno));
        close_device(&g_gp_fd);
        return -1;
    }
    for (int i = 0; i < axis_count; i++) {
        if (abs_setup_axis(g_gp_fd, &axes[i]) < 0) abs_failures++;
    }
    if (abs_failures > 0) ALOGW("%d gamepad axes were not accepted by uinput", abs_failures);

    if (ioctl(g_gp_fd, THOR_UI_DEV_CREATE, 0) < 0) {
        ALOGE("cannot create virtual gamepad: %s", std::strerror(errno));
        close_device(&g_gp_fd);
        return -1;
    }
    return 0;
}

void gp_destroy() {
    if (g_gp_fd < 0) return;
    ioctl(g_gp_fd, THOR_UI_DEV_DESTROY, 0);
    close_device(&g_gp_fd);
}

/* Virtual keyboard for key-mapping mode. Android treats it as a hardware
 * keyboard (configuration change, no touch keyboard by default), so it only
 * exists while the loaded layout binds a key. */
int kb_open() {
    g_kb_fd = open_uinput();
    if (g_kb_fd < 0) return -1;
    ioctl(g_kb_fd, THOR_UI_SET_EVBIT, EV_KEY);
    ioctl(g_kb_fd, THOR_UI_SET_EVBIT, EV_SYN);
    for (int code = 1; code <= KEY_MAX; code++) {
        ioctl(g_kb_fd, THOR_UI_SET_KEYBIT, code);
    }
    struct input_id kb_id;
    virtual_id(0x5448, 0x0003, &kb_id);
    if (dev_setup(g_kb_fd, &kb_id, "Thor Virtual Keyboard") < 0) {
        close_device(&g_kb_fd);
        return -1;
    }
    if (ioctl(g_kb_fd, THOR_UI_DEV_CREATE, 0) < 0) {
        close_device(&g_kb_fd);
        return -1;
    }
    return 0;
}

void kb_destroy() {
    if (g_kb_fd < 0) return;
    ioctl(g_kb_fd, THOR_UI_DEV_DESTROY, 0);
    close_device(&g_kb_fd);
}

/* Virtual mouse for mouse-axis and click mappings. */
int ms_open() {
    g_ms_fd = open_uinput();
    if (g_ms_fd < 0) return -1;
    ioctl(g_ms_fd, THOR_UI_SET_EVBIT, EV_KEY);
    ioctl(g_ms_fd, THOR_UI_SET_EVBIT, EV_REL);
    ioctl(g_ms_fd, THOR_UI_SET_EVBIT, EV_SYN);
    for (int code : {BTN_LEFT, BTN_RIGHT, BTN_MIDDLE, BTN_BACK, BTN_FORWARD}) {
        ioctl(g_ms_fd, THOR_UI_SET_KEYBIT, code);
    }
    for (int code : {REL_X, REL_Y, REL_WHEEL}) {
        ioctl(g_ms_fd, THOR_UI_SET_RELBIT, code);
    }
    struct input_id ms_id;
    virtual_id(0x5448, 0x0004, &ms_id);
    if (dev_setup(g_ms_fd, &ms_id, "Thor Virtual Mouse") < 0) {
        close_device(&g_ms_fd);
        return -1;
    }
    if (ioctl(g_ms_fd, THOR_UI_DEV_CREATE, 0) < 0) {
        close_device(&g_ms_fd);
        return -1;
    }
    return 0;
}

void ms_destroy() {
    if (g_ms_fd < 0) return;
    ioctl(g_ms_fd, THOR_UI_DEV_DESTROY, 0);
    close_device(&g_ms_fd);
}

void pad_query_caps(int fd, struct pad_caps* caps) {
    zero_bytes(caps, sizeof(*caps));
    ioctl(fd, THOR_EVIOCGNAME(sizeof(caps->name)), caps->name);
    caps->name[sizeof(caps->name) - 1] = 0;
    ioctl(fd, THOR_EVIOCGID, &caps->id);
    ioctl(fd, THOR_EVIOCGBIT(EV_KEY, CAP_BYTES), caps->keybits);
    ioctl(fd, THOR_EVIOCGBIT(EV_ABS, CAP_BYTES), caps->absbits);

    for (int code = 0; code < CAP_BYTES * 8; code++) {
        if (!bit_test(caps->absbits, code)) continue;
        struct input_absinfo info;
        zero_bytes(&info, sizeof(info));
        if (ioctl(fd, THOR_EVIOCGABS(code), &info) == 0 &&
                caps->axis_count < MAX_PAD_AXES) {
            struct pad_axis* axis = &caps->axes[caps->axis_count++];
            axis->code = static_cast<u16>(code);
            axis->minimum = info.minimum;
            axis->maximum = info.maximum;
            axis->fuzz = info.fuzz;
            axis->flat = info.flat;
            axis->resolution = info.resolution;
        }
    }
}

int pad_open_scored(const std::string& path, struct pad_caps* caps, int* score) {
    int fd = open(path.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) return -1;
    pad_query_caps(fd, caps);
    *score = pad_score(caps);
    if (*score < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

int pad_find(struct pad_caps* caps_out, std::string* path_out) {
    DIR* dir = opendir("/dev/input");
    if (dir == nullptr) {
        ALOGW("cannot enumerate /dev/input: %s", std::strerror(errno));
        return -1;
    }

    int best_fd = -1;
    int best_score = -1;
    struct pad_caps best_caps;
    std::string best_path;
    zero_bytes(&best_caps, sizeof(best_caps));

    struct dirent* entry;
    while ((entry = readdir(dir)) != nullptr) {
        if (!dirent_is_event(entry->d_name)) continue;
        std::string path = std::string("/dev/input/") + entry->d_name;
        struct pad_caps caps;
        int score = 0;
        int fd = pad_open_scored(path, &caps, &score);
        if (fd < 0) continue;
        if (score > best_score) {
            if (best_fd >= 0) close(best_fd);
            best_fd = fd;
            best_score = score;
            copy_caps(&best_caps, &caps);
            best_path = path;
        } else {
            close(fd);
        }
    }
    closedir(dir);

    if (best_fd >= 0) {
        copy_caps(caps_out, &best_caps);
        *path_out = best_path;
    }
    return best_fd;
}

class MappingSession {
public:
    enum class StartResult { kOk, kAlreadyRunning, kNoSuchPad, kNoDevices };
    enum class EnqueueResult { kOk, kInvalid, kNotRunning, kFull };

    ~MappingSession() { stop(); }

    StartResult start(const std::string& event_path, int width, int height);
    void stop();
    bool running();
    EnqueueResult enqueue(std::string line);

private:
    void loop();
    void read_pad();
    void try_reconnect();
    void prime_abs_entries();
    void set_grab(int on);
    void sync_keyboard(bool commands_applied);
    void destroy_devices();

    std::mutex state_mutex_;
    std::thread worker_;
    std::atomic<bool> running_{false};
    std::atomic<bool> stop_requested_{false};
    std::atomic<bool> stopping_{false};

    std::mutex queue_mutex_;
    std::deque<std::string> queue_;

    struct mapping mapping_;
    int pad_fd_ = -1;
    int grabbed_ = 0;
    bool quit_ = false;
    std::string explicit_path_;
    std::string pad_path_;
    struct pad_caps pad_caps_;
    std::chrono::steady_clock::time_point next_reconnect_;
    bool keyboard_unused_ = false;
    std::chrono::steady_clock::time_point keyboard_deadline_;
};

MappingSession::StartResult MappingSession::start(const std::string& event_path,
                                                  int width, int height) {
    std::lock_guard<std::mutex> lock(state_mutex_);
    if (worker_.joinable()) {
        if (running_) return StartResult::kAlreadyRunning;
        worker_.join();  /* a session that ended on 'q' without stop() */
    }

    mapping_init(&mapping_);
    mapping_.tf.raww = width;
    mapping_.tf.rawh = height;
    mapping_.tf.logw = width;
    mapping_.tf.logh = height;

    if (touch_open(width, height) != 0) {
        destroy_devices();
        return StartResult::kNoDevices;
    }
    mapping_.have_touch = 1;
    mapping_.have_ms = ms_open() == 0;

    explicit_path_ = event_path;
    pad_path_ = event_path;
    if (event_path.empty()) {
        pad_fd_ = pad_find(&pad_caps_, &pad_path_);
    } else {
        int score = 0;
        pad_fd_ = pad_open_scored(event_path, &pad_caps_, &score);
        if (pad_fd_ < 0) {
            ALOGE("explicit gamepad %s is missing or is not a gamepad", event_path.c_str());
            destroy_devices();
            return StartResult::kNoSuchPad;
        }
    }
    if (pad_fd_ >= 0) {
        mapping_.have_gp = gp_create(&pad_caps_) == 0;
        ALOGI("gamepad %s connected", pad_path_.c_str());
    } else {
        ALOGW("no gamepad found; waiting for one");
    }

    {
        std::lock_guard<std::mutex> queue_lock(queue_mutex_);
        queue_.clear();
    }
    quit_ = false;
    grabbed_ = 0;
    keyboard_unused_ = false;
    stop_requested_ = false;
    stopping_ = false;
    next_reconnect_ = std::chrono::steady_clock::now() + kReconnectPeriod;
    running_ = true;
    worker_ = std::thread(&MappingSession::loop, this);
    return StartResult::kOk;
}

void MappingSession::stop() {
    std::thread worker;
    {
        std::lock_guard<std::mutex> lock(state_mutex_);
        if (!worker_.joinable()) return;
        stopping_ = true;
        stop_requested_ = true;
        worker = std::move(worker_);
    }
    worker.join();
}

bool MappingSession::running() {
    std::lock_guard<std::mutex> lock(state_mutex_);
    return running_ && !stopping_ && worker_.joinable();
}

MappingSession::EnqueueResult MappingSession::enqueue(std::string line) {
    if (!thor_input_line_allowed(line.data(), line.size())) return EnqueueResult::kInvalid;
    if (!running_ || stopping_) return EnqueueResult::kNotRunning;
    std::lock_guard<std::mutex> lock(queue_mutex_);
    if (queue_.size() >= kMaxQueuedLines) return EnqueueResult::kFull;
    queue_.push_back(std::move(line));
    return EnqueueResult::kOk;
}

void MappingSession::loop() {
    auto next_tick = std::chrono::steady_clock::now();

    while (!stop_requested_.load()) {
        std::deque<std::string> pending;
        {
            std::lock_guard<std::mutex> lock(queue_mutex_);
            pending.swap(queue_);
        }
        for (const std::string& line : pending) {
            struct command_result result;
            mapping_command(&mapping_, line.c_str(), &result);
            if (result.grab_set) {
                if (result.grab_value && pad_fd_ >= 0) prime_abs_entries();
                set_grab(result.grab_value);
            }
            if (result.quit) {
                quit_ = true;
                break;
            }
        }
        if (quit_ || stop_requested_.load()) break;
        sync_keyboard(!pending.empty());

        auto now = std::chrono::steady_clock::now();
        if (pad_fd_ < 0 && now >= next_reconnect_) {
            try_reconnect();
            next_reconnect_ = now + kReconnectPeriod;
        }

        if (now >= next_tick) {
            mapping_tick(&mapping_);
            next_tick += kTickPeriod;
            if (next_tick <= now) next_tick = now + kTickPeriod;
        }

        auto remaining = std::chrono::duration_cast<std::chrono::milliseconds>(
                next_tick - std::chrono::steady_clock::now());
        int timeout_ms = static_cast<int>(remaining.count());
        timeout_ms = std::max(0, std::min(timeout_ms, 16));

        struct pollfd descriptor;
        descriptor.fd = pad_fd_;
        descriptor.events = POLLIN;
        descriptor.revents = 0;
        int ready = poll(pad_fd_ >= 0 ? &descriptor : nullptr,
                         pad_fd_ >= 0 ? 1 : 0, timeout_ms);
        if (ready < 0 && errno != EINTR) {
            ALOGW("poll failed: %s", std::strerror(errno));
        }
        if (pad_fd_ >= 0 &&
                (descriptor.revents & (POLLIN | POLLERR | POLLHUP | POLLNVAL))) {
            read_pad();
        }
    }

    mapping_release_all(&mapping_);
    set_grab(0);
    destroy_devices();
    running_ = false;
    ALOGI("mapping session stopped");
}

void MappingSession::read_pad() {
    struct input_event events[64];
    ssize_t bytes = read(pad_fd_, events, sizeof(events));
    if (bytes < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)) {
        return;
    }
    if (bytes <= 0) {
        ALOGI("gamepad %s went away", pad_path_.c_str());
        close_device(&pad_fd_);
        grabbed_ = 0;
        mapping_release_all(&mapping_);
        next_reconnect_ = std::chrono::steady_clock::now() + kReconnectPeriod;
        return;
    }

    int count = static_cast<int>(bytes / sizeof(struct input_event));
    for (int i = 0; i < count; i++) {
        if (events[i].type == EV_SYN) {
            if (mapping_.gp_abs_pending && mapping_.have_gp) {
                pl_emit(DEV_GP, EV_SYN, SYN_REPORT, 0);
                mapping_.gp_abs_pending = 0;
            }
            continue;
        }
        mapping_apply_event(&mapping_, events[i].type, events[i].code,
                            events[i].value);
    }
}

void MappingSession::try_reconnect() {
    struct pad_caps caps;
    std::string path;
    int fd = -1;

    if (explicit_path_.empty()) {
        fd = pad_find(&caps, &path);
    } else {
        int score = 0;
        fd = pad_open_scored(explicit_path_, &caps, &score);
        path = explicit_path_;
    }
    if (fd < 0) return;

    pad_fd_ = fd;
    if (g_gp_fd < 0 || !caps_equal(&pad_caps_, &caps)) {
        gp_destroy();
        copy_caps(&pad_caps_, &caps);
        mapping_.have_gp = gp_create(&pad_caps_) == 0;
    }
    pad_path_ = path;
    if (mapping_.grab_want && mapping_.have_gp) {
        ioctl(pad_fd_, THOR_EVIOCGRAB,
              static_cast<unsigned long>(mapping_.grab_want));
        grabbed_ = mapping_.grab_want;
    }
    ALOGI("gamepad %s reconnected", pad_path_.c_str());
}

void MappingSession::prime_abs_entries() {
    if (pad_fd_ < 0) return;
    for (int i = 0; i < mapping_.entry_count; i++) {
        if (mapping_.entries[i].type != EV_ABS) continue;
        struct input_absinfo info;
        zero_bytes(&info, sizeof(info));
        if (ioctl(pad_fd_, THOR_EVIOCGABS(mapping_.entries[i].code), &info) >= 0) {
            mapping_apply_event(&mapping_, EV_ABS, mapping_.entries[i].code,
                                info.value);
        }
    }
}

void MappingSession::set_grab(int on) {
    if (on && !mapping_.have_gp) {
        /* Grabbing without a virtual gamepad would make the physical buttons
         * disappear without a replacement; keep the device available. */
        ALOGW("refusing EVIOCGRAB without a virtual gamepad");
        on = 0;
    }
    mapping_.grab_want = on ? 1 : 0;
    if (pad_fd_ < 0) return;
    if (mapping_.grab_want == grabbed_) return;
    /* EVIOCGRAB takes the value, not a pointer. */
    if (ioctl(pad_fd_, THOR_EVIOCGRAB,
              static_cast<unsigned long>(mapping_.grab_want)) < 0) {
        ALOGW("EVIOCGRAB(%d) failed: %s", mapping_.grab_want, std::strerror(errno));
    }
    grabbed_ = mapping_.grab_want;
}

/* Creation is attempted only after new commands, so a failing uinput is not
 * retried (and logged) on every tick. */
void MappingSession::sync_keyboard(bool commands_applied) {
    if (mapping_needs_keyboard(&mapping_)) {
        keyboard_unused_ = false;
        if (g_kb_fd >= 0 || !commands_applied) return;
        mapping_.have_kb = kb_open() == 0;
        if (!mapping_.have_kb) ALOGW("cannot create the virtual keyboard");
        return;
    }
    if (g_kb_fd < 0) return;
    auto now = std::chrono::steady_clock::now();
    if (!keyboard_unused_) {
        keyboard_unused_ = true;
        keyboard_deadline_ = now + kKeyboardLinger;
    } else if (now >= keyboard_deadline_) {
        kb_destroy();
        mapping_.have_kb = 0;
        keyboard_unused_ = false;
    }
}

void MappingSession::destroy_devices() {
    touch_destroy();
    gp_destroy();
    kb_destroy();
    ms_destroy();
    close_device(&pad_fd_);
    grabbed_ = 0;
}

class ThorInputService final : public thor::input::BnThorInput,
                               public android::IBinder::DeathRecipient {
public:
    android::binder::Status start(const android::sp<android::IBinder>& client,
                                  const std::string& event_path, int32_t width,
                                  int32_t height) override {
        android::binder::Status permission = require_permission();
        if (!permission.isOk()) return permission;

        if (!thor_input_path_allowed(event_path.c_str())) {
            return android::binder::Status::fromExceptionCode(
                    android::binder::Status::EX_ILLEGAL_ARGUMENT,
                    "event path must be empty or /dev/input/eventN");
        }
        if (!thor_input_dimensions_allowed(width, height)) {
            return android::binder::Status::fromExceptionCode(
                    android::binder::Status::EX_ILLEGAL_ARGUMENT,
                    "panel dimensions out of range");
        }

        if (client == nullptr) {
            return android::binder::Status::fromExceptionCode(
                    android::binder::Status::EX_ILLEGAL_ARGUMENT,
                    "a client token is required");
        }

        std::lock_guard<std::mutex> lock(client_mutex_);
        switch (session_.start(event_path, width, height)) {
            case MappingSession::StartResult::kOk:
                release_client();
                if (client->linkToDeath(this) != android::OK) {
                    session_.stop();
                    return android::binder::Status::fromExceptionCode(
                            android::binder::Status::EX_ILLEGAL_STATE,
                            "cannot watch the client process");
                }
                client_ = client;
                return android::binder::Status::ok();
            case MappingSession::StartResult::kAlreadyRunning:
                return android::binder::Status::fromExceptionCode(
                        android::binder::Status::EX_ILLEGAL_STATE,
                        "a mapping session is already running");
            case MappingSession::StartResult::kNoSuchPad:
                return android::binder::Status::fromExceptionCode(
                        android::binder::Status::EX_ILLEGAL_ARGUMENT,
                        "the requested event node is missing or is not a gamepad");
            case MappingSession::StartResult::kNoDevices:
                return android::binder::Status::fromServiceSpecificError(
                        1, "cannot create the virtual input devices");
        }
        return android::binder::Status::ok();
    }

    android::binder::Status sendLine(const std::string& line) override {
        android::binder::Status permission = require_permission();
        if (!permission.isOk()) return permission;

        switch (session_.enqueue(line)) {
            case MappingSession::EnqueueResult::kOk:
                return android::binder::Status::ok();
            case MappingSession::EnqueueResult::kInvalid:
                return android::binder::Status::fromExceptionCode(
                        android::binder::Status::EX_ILLEGAL_ARGUMENT,
                        "one bounded protocol line without newline is expected");
            case MappingSession::EnqueueResult::kNotRunning:
                return android::binder::Status::fromExceptionCode(
                        android::binder::Status::EX_ILLEGAL_STATE,
                        "no mapping session is running");
            case MappingSession::EnqueueResult::kFull:
                return android::binder::Status::fromServiceSpecificError(
                        2, "the command queue is full");
        }
        return android::binder::Status::ok();
    }

    android::binder::Status stop() override {
        android::binder::Status permission = require_permission();
        if (!permission.isOk()) return permission;
        std::lock_guard<std::mutex> lock(client_mutex_);
        session_.stop();
        release_client();
        return android::binder::Status::ok();
    }

    android::binder::Status isRunning(bool* running) override {
        android::binder::Status permission = require_permission();
        if (!permission.isOk()) return permission;
        *running = session_.running();
        return android::binder::Status::ok();
    }

    /* A client that dies without stop() must not leave the pad grabbed and the
     * virtual devices plugged. A late notice from a replaced client is ignored. */
    void binderDied(const android::wp<android::IBinder>& who) override {
        std::lock_guard<std::mutex> lock(client_mutex_);
        if (client_ == nullptr || who != android::wp<android::IBinder>(client_)) return;
        ALOGW("client died; stopping its mapping session");
        session_.stop();
        client_ = nullptr;
    }

private:
    /* Caller holds client_mutex_. */
    void release_client() {
        if (client_ == nullptr) return;
        client_->unlinkToDeath(this);
        client_ = nullptr;
    }

    static android::binder::Status require_permission() {
        pid_t pid = android::IPCThreadState::self()->getCallingPid();
        uid_t uid = android::IPCThreadState::self()->getCallingUid();
        if (android::checkPermission(android::String16(kControlPermission), pid, uid)) {
            return android::binder::Status::ok();
        }
        ALOGW("caller pid %d uid %u lacks %s", pid, uid, kControlPermission);
        return android::binder::Status::fromExceptionCode(
                android::binder::Status::EX_SECURITY,
                "com.thor.assistant.permission.CONTROL_INPUT is required");
    }

    std::mutex client_mutex_;
    android::sp<android::IBinder> client_;
    MappingSession session_;
};

}  // namespace

int main() {
    android::ProcessState::self()->startThreadPool();

    android::sp<ThorInputService> service = new ThorInputService();
    android::status_t status = android::defaultServiceManager()->addService(
            android::String16(kServiceName), service);
    if (status != android::OK) {
        ALOGE("cannot publish %s: %s", kServiceName, std::strerror(-status));
        return 1;
    }

    ALOGI("%s ready", kServiceName);
    android::IPCThreadState::self()->joinThreadPool();
    return 0;
}
