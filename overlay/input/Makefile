# SPDX-License-Identifier: MPL-2.0
# Freestanding aarch64 build of the mapping engine helper.
CC = clang
TARGET ?= aarch64-linux-gnu
OUT ?= thor-input
CFLAGS := --target=$(TARGET) -ffreestanding -nostdlib -static -O2 \
          -fno-stack-protector -fuse-ld=lld -Wall -Wextra -Werror
SRCS := thor-input.c mapping.c discovery.c
HDRS := input.h

all: $(OUT)
$(OUT): $(SRCS) $(HDRS)
	$(CC) $(CFLAGS) -o $@ $(SRCS)

.PHONY: all check clean
check: all
	file $(OUT) | grep -q aarch64

clean:
	rm -f $(OUT)
