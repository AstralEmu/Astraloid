// SPDX-License-Identifier: MPL-2.0
#pragma once
namespace android {
struct ProcessState {
    static ProcessState* self() {
        static ProcessState state;
        return &state;
    }
    void startThreadPool() {}
};
}
