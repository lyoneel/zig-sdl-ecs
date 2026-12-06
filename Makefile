# On-demand toolchain: `make fetch-zig` installs into $(ZIG_DIR), then build with
# `make build ZIG="$(ZIG_DIR)/$(ZIG_NAME)/zig"`.
ZIG_VERSION ?= 0.17.0
ZIG_TARGET ?= x86_64-linux
ZIG_NAME := zig-$(ZIG_TARGET)-$(ZIG_VERSION)
ZIG_DIR ?= $(HOME)/.local/zig
ZIG ?= zig
ZIG_URL ?= https://ziglang.org/download/$(ZIG_VERSION)/$(ZIG_NAME).tar.xz

.PHONY: build build-system test smoke run fetch-zig

build:
	$(ZIG) build

build-system:
	$(ZIG) build -fsys=sdl

test:
	$(ZIG) build test

smoke:
	./scripts/smoke.sh

run:
	$(ZIG) build -fsys=sdl run -- $(ARGS)

fetch-zig:
	mkdir -p "$(ZIG_DIR)"
	curl -fL --retry 3 -o "$(ZIG_DIR)/$(ZIG_NAME).tar.xz" "$(ZIG_URL)"
	rm -rf "$(ZIG_DIR)/$(ZIG_NAME)"
	tar -xJf "$(ZIG_DIR)/$(ZIG_NAME).tar.xz" -C "$(ZIG_DIR)"
	rm -f "$(ZIG_DIR)/$(ZIG_NAME).tar.xz"
	test -x "$(ZIG_DIR)/$(ZIG_NAME)/zig"
	"$(ZIG_DIR)/$(ZIG_NAME)/zig" version
