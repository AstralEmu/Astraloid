// SPDX-License-Identifier: MPL-2.0
#pragma once
#include <cstddef>
namespace android {
/* No reference counting: the test process owns every object until it exits. */
template <typename T>
class sp {
public:
    sp() = default;
    sp(std::nullptr_t) {}
    template <typename U>
    sp(U* p) : p_(p) {}
    template <typename U>
    sp(const sp<U>& o) : p_(o.get()) {}
    T* get() const { return p_; }
    T* operator->() const { return p_; }
    bool operator==(std::nullptr_t) const { return p_ == nullptr; }
private:
    T* p_ = nullptr;
};
template <typename T>
class wp {
public:
    wp(const sp<T>& o) : p_(o.get()) {}
    bool operator!=(const wp& o) const { return p_ != o.p_; }
private:
    T* p_;
};
}
