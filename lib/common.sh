#!/bin/bash
#
# lib/common.sh — shared logging, arch detection, mount helpers
# Sourced by build.sh and other modules. Not executed directly.
#
# shellcheck shell=bash

# ---- Colors (only if stdout is a TTY) ----
if [ -t 1 ]; then
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; CYAN=''; NC=''
fi

log_info()  { echo -e "${GREEN}[INFO]${NC}  $1"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1" >&2; }
log_step()  { echo -e "${CYAN}[STEP]${NC}  $1"; }

die() { log_error "$1"; exit 1; }

# ---- Project paths (set by build.sh, inherited) ----
# SCRIPT_DIR, WORK_DIR, ISO_DIR, CACHE_DIR, OVERLAY_DIR are exported by build.sh

# ---- Architecture detection ----
# $1 = target arch (amd64|arm64). Echoes the kernel defconfig family and
# cross-toolchain prefix, and whether we're cross-compiling.
detect_arch() {
    local arch="$1"
    case "$arch" in
        amd64|x86_64)
            KERNEL_ARCH="x86_64"
            CROSS_PREFIX=""
            GRUB_EFI="x86_64"
            ;;
        arm64|aarch64)
            KERNEL_ARCH="arm64"
            CROSS_PREFIX="aarch64-linux-gnu-"
            GRUB_EFI="arm64"
            ;;
        *)
            die "Unsupported architecture: $arch (use amd64 or arm64)"
            ;;
    esac

    local host_arch
    host_arch="$(uname -m)"
    case "$host_arch" in
        x86_64) host_arch="amd64" ;;
        aarch64|arm64) host_arch="arm64" ;;
    esac

    if [ "$host_arch" != "$arch" ]; then
        IS_CROSS=1
    else
        IS_CROSS=0
    fi
}

# ---- Root requirement ----
require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        die "This script must be run as root (building ISOs requires mount/chroot/loop)."
    fi
}

# ---- Host dependency check ----
# $1 = list of required host commands
check_host_deps() {
    local missing=()
    for dep in "$@"; do
        command -v "$dep" >/dev/null 2>&1 || missing+=("$dep")
    done
    if [ ${#missing[@]} -ne 0 ]; then
        log_error "Missing host dependencies: ${missing[*]}"
        log_error "Install them, e.g. on Debian/Ubuntu:"
        log_error "  sudo apt install ${missing[*]}"
        die "Host dependencies missing"
    fi
}

# ---- Mount a pseudo-fs into a chroot, idempotently ----
mount_chroot_fs() {
    local rootfs="$1"
    # Only bind-mount if not already mounted (avoids double-mount errors on resume)
    if ! mountpoint -q "$rootfs/dev" 2>/dev/null; then
        mount --bind /dev "$rootfs/dev"
    fi
    if ! mountpoint -q "$rootfs/dev/pts" 2>/dev/null; then
        mount --bind /dev/pts "$rootfs/dev/pts" 2>/dev/null || true
    fi
    mount -t proc proc "$rootfs/proc"
    mount -t sysfs sys "$rootfs/sys"
    mount -t tmpfs tmpfs "$rootfs/tmp" 2>/dev/null || true
    # DNS for chroot network
    cp -L /etc/resolv.conf "$rootfs/etc/resolv.conf" 2>/dev/null || true
}

umount_chroot_fs() {
    local rootfs="$1"
    umount "$rootfs/dev/pts" 2>/dev/null || true
    umount "$rootfs/dev" 2>/dev/null || true
    umount "$rootfs/proc" 2>/dev/null || true
    umount "$rootfs/sys" 2>/dev/null || true
    umount "$rootfs/tmp" 2>/dev/null || true
}

# ---- Run a command inside a chroot with all pseudo-fs mounted ----
# $1 = rootfs, rest = command
chroot_exec() {
    local rootfs="$1"; shift
    mount_chroot_fs "$rootfs"
    chroot "$rootfs" /bin/sh -c "$*"
    local rc=$?
    umount_chroot_fs "$rootfs"
    return $rc
}

# ---- Ensure a directory exists and is empty ----
fresh_dir() {
    rm -rf "$1"
    mkdir -p "$1"
}

# ---- Version pinning (kept at top so it's easy to bump) ----
LINUX_VERSION="${LINUX_VERSION:-6.12.60}"      # kernel.org longterm; has mt7921u
LINUX_MIRROR="${LINUX_MIRROR:-https://cdn.kernel.org/pub/linux/kernel/v6.x}"
LLAMA_CPP_REF="${LLAMA_CPP_REF:-master}"        # pin a release tag for reproducibility
OPENCODE_PKG="${OPENCODE_PKG:-opencode-ai}"     # verify: opencode vs opencode-ai
OPENCODE_NODE_VERSION="${OPENCODE_NODE_VERSION:-22}"
BUSYBOX_VERSION="${BUSYBOX_VERSION:-1.36.1}"
DEFAULT_MODEL_URL="${DEFAULT_MODEL_URL:-https://huggingface.co/TheBloke/TinyLlama-1.1B-Chat-v1.0-GGUF/resolve/main/tinyllama-1.1b-chat-v1.0.Q4_K_M.gguf}"
DEFAULT_MODEL_NAME="model.gguf"
