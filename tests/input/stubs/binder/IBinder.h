// SPDX-License-Identifier: MPL-2.0
#pragma once
#include <utils/Errors.h>
#include <utils/StrongPointer.h>
namespace android {
class IBinder {
public:
    class DeathRecipient {
    public:
        virtual ~DeathRecipient() = default;
        virtual void binderDied(const wp<IBinder>& who) = 0;
    };

    /* A remote client token that the test can kill. */
    status_t linkToDeath(const sp<DeathRecipient>& recipient) {
        if (dead) return DEAD_OBJECT;
        linked = recipient.get();
        return OK;
    }
    status_t unlinkToDeath(DeathRecipient*) {
        linked = nullptr;
        return OK;
    }
    void die() {
        dead = true;
        if (linked != nullptr) linked->binderDied(wp<IBinder>(sp<IBinder>(this)));
    }

    DeathRecipient* linked = nullptr;
    bool dead = false;
};
}
