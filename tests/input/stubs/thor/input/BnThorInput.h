// SPDX-License-Identifier: MPL-2.0
#pragma once
/* Mirrors the C++ backend output for IThorInput.aidl. */
#include <binder/IBinder.h>
#include <binder/Status.h>
#include <cstdint>
#include <string>
namespace thor {
namespace input {
class BnThorInput {
public:
    virtual ~BnThorInput() = default;
    virtual android::binder::Status start(const android::sp<android::IBinder>& client,
                                          const std::string& eventPath, int32_t width,
                                          int32_t height) = 0;
    virtual android::binder::Status sendLine(const std::string& line) = 0;
    virtual android::binder::Status stop() = 0;
    virtual android::binder::Status isRunning(bool* running) = 0;
};
}
}
