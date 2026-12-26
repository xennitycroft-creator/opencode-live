# OpenCode Live — Makefile
#
# One-command builds and common tasks. Run with `make <target>`.
#
#   make all          build both amd64 and arm64 ISOs (needs root)
#   make amd64        build only amd64
#   make arm64        build only arm64
#   make smoke        smoke-test the amd64 ISO in QEMU
#   make clean        remove build artifacts (work/, iso/, cache/)
#   make deps         install host dependencies (Debian/Ubuntu)
#   make help         show this help

SHELL := /bin/bash
ARCH  ?= all

.PHONY: all amd64 arm64 smoke clean deps help

help:
	@echo "OpenCode Live — build targets:"
	@echo "  make all       build both amd64 and arm64 (needs root)"
	@echo "  make amd64     build only amd64"
	@echo "  make arm64     build only arm64"
	@echo "  make smoke     smoke-test amd64 ISO in QEMU"
	@echo "  make clean     remove work/, iso/, cache/"
	@echo "  make deps      install host deps (Debian/Ubuntu)"

all:
	@sudo ./build.sh all

amd64:
	@sudo ./build.sh amd64

arm64:
	@sudo ./build.sh arm64

smoke:
	@./smoke-test.sh amd64

clean:
	@rm -rf work iso cache
	@echo "Cleaned."

deps:
	@sudo apt update
	@sudo apt install -y git make cmake gcc curl cpio xz-utils gzip \
		squashfs-tools xorriso grub-efi-amd64-bin grub-pc-bin \
		qemu-user-static binfmt-support
