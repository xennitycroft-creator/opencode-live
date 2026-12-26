#!/bin/bash
#
# build.sh — OpenCode Live ISO builder (hand-rolled, no Debian)
#
# Builds minimal bootable live ISOs for amd64 and arm64 with:
#   - Self-built minimal Linux kernel (incl. Netgear A7500 / mt7921u wifi)
#   - BusyBox init (no systemd), multiple TTYs
#   - OpenCode (self-contained binary) + llama.cpp
#   - Hand-assembled rootfs (no debootstrap, no apt)
#   - Live-from-RAM boot + Parrot-style install-to-disk
#
# Usage:
#   ./build.sh            # build both amd64 and arm64
#   ./build.sh amd64      # build only amd64
#   ./build.sh arm64      # build only arm64
#
# Must be run as ROOT on a Linux host. See README.md for host requirements.
#

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$SCRIPT_DIR/work"
ISO_DIR="$SCRIPT_DIR/iso"
CACHE_DIR="$SCRIPT_DIR/cache"
OVERLAY_DIR="$SCRIPT_DIR/configs/overlay"

# Load shared helpers
. "$SCRIPT_DIR/lib/common.sh"
. "$SCRIPT_DIR/lib/tools.sh"
. "$SCRIPT_DIR/lib/kernel.sh"
. "$SCRIPT_DIR/lib/rootfs.sh"
. "$SCRIPT_DIR/lib/iso.sh"

# Host dependencies we need
HOST_DEPS=(git make cmake gcc curl cpio xz gzip mksquashfs xorriso grub-mkrescue)

# ---- Argument parsing ----
TARGET_ARCH="${1:-all}"
case "$TARGET_ARCH" in
    all|amd64|arm64) ;;
    *) die "Usage: $0 [all|amd64|arm64]" ;;
esac

# ---- Preflight ----
require_root

log_info "OpenCode Live ISO Builder"
log_info "Working dir:  $WORK_DIR"
log_info "Output dir:   $ISO_DIR"
log_info "Target arch:  $TARGET_ARCH"
echo

# Check host dependencies (warn, don't hard-fail, so partial builds can proceed)
missing=()
for dep in "${HOST_DEPS[@]}"; do
    command -v "$dep" >/dev/null 2>&1 || missing+=("$dep")
done
if [ ${#missing[@]} -ne 0 ]; then
    log_warn "Missing host tools: ${missing[*]}"
    log_warn "Install them before building, e.g.:"
    log_warn "  sudo apt install ${missing[*]}"
    echo
fi

mkdir -p "$WORK_DIR" "$ISO_DIR" "$CACHE_DIR"

# ---- Build loop ----
if [ "$TARGET_ARCH" = "all" ]; then
    ARCHS=(amd64 arm64)
else
    ARCHS=("$TARGET_ARCH")
fi

for arch in "${ARCHS[@]}"; do
    echo "=============================================================="
    log_info "BUILDING OpenCode Live for $arch"
    echo "=============================================================="

    detect_arch "$arch"
    log_info "arch=$arch kernel=$KERNEL_ARCH cross=$IS_CROSS"

    # Cross-arch needs qemu-user-static + binfmt for chroot
    if [ "$IS_CROSS" -eq 1 ]; then
        log_info "Cross-compiling — registering binfmt for $arch..."
        if command -v qemu-user-static >/dev/null 2>&1; then
            cp "$(command -v qemu-user-static)" /usr/local/bin/ 2>/dev/null || true
            update-binfmts --install "$arch" /usr/local/bin/qemu-user-static 2>/dev/null || \
                log_warn "Could not register binfmt; chroot steps may fail"
        else
            log_warn "qemu-user-static not found; cross chroot will fail"
        fi
    fi

    # 1. Build tools (busybox, llama.cpp, opencode)
    build_tools "$arch"

    # 2. Build kernel (slow)
    build_kernel "$arch"

    # 3. Assemble rootfs
    assemble_rootfs "$arch"

    # 4. Create ISO
    create_iso "$arch"

    echo
    log_info "DONE: $arch"
    echo
done

echo "=============================================================="
log_info "ALL BUILDS COMPLETE"
log_info "ISOs are in: $ISO_DIR/"
ls -lh "$ISO_DIR"/*.iso 2>/dev/null || true
echo "=============================================================="
