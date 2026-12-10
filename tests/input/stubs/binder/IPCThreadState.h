// SPDX-License-Identifier: MPL-2.0
#pragma once
#include <sys/types.h>
namespace android {
struct IPCThreadState {
    static IPCThreadState* self() {
        static IPCThreadState state;
        return &state;
    }
    pid_t getCallingPid() { return 1; }
    uid_t getCallingUid() { return 1000; }
    void joinThreadPool() {}
};
}
