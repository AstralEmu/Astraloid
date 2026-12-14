// SPDX-License-Identifier: MPL-2.0
#pragma once
#include <binder/IBinder.h>
#include <utils/String16.h>
namespace android {
struct ServiceManagerStub {
    template <typename T>
    status_t addService(const String16&, const T&) { return OK; }
};
inline ServiceManagerStub* defaultServiceManager() {
    static ServiceManagerStub manager;
    return &manager;
}
inline bool checkPermission(const String16&, int, unsigned) { return true; }
}
