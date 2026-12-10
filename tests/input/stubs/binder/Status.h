// SPDX-License-Identifier: MPL-2.0
#pragma once
namespace android {
namespace binder {
class Status {
public:
    enum { EX_SECURITY = -1, EX_ILLEGAL_ARGUMENT = -3, EX_ILLEGAL_STATE = -5 };
    static Status ok() { return Status(0); }
    static Status fromExceptionCode(int code, const char*) { return Status(code); }
    static Status fromServiceSpecificError(int code, const char*) { return Status(code); }
    bool isOk() const { return code_ == 0; }
private:
    explicit Status(int code) : code_(code) {}
    int code_;
};
}
}
