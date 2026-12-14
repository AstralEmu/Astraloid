// SPDX-License-Identifier: MPL-2.0
#pragma once
#include <cstdio>
#define ALOGE(...) (std::fprintf(stderr, __VA_ARGS__), std::fputc('\n', stderr))
#define ALOGW(...) ALOGE(__VA_ARGS__)
#define ALOGI(...) ALOGE(__VA_ARGS__)
