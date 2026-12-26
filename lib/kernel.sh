#!/bin/bash
#
# lib/kernel.sh — self-build a minimal Linux kernel for the ISO
#
# Produces a bzImage (amd64) or Image (arm64) plus a matching module tree,
# with the drivers required for the target hardware (incl. Netgear A7500 wifi).
#
# Expects: KERNEL_ARCH, LINUX_VERSION, LINUX_MIRROR from common.sh
# Builds into: $WORK_DIR/<arch>/kernel-src  ->  output at $WORK_DIR/<arch>/kernel/
#

build_kernel() {
    local arch="$1"
    local kdir="$WORK_DIR/$arch/kernel-src"
    local kout="$WORK_DIR/$arch/kernel"
    local kver="$LINUX_VERSION"

    log_step "Building Linux $kver for $arch (this is the slow part — be patient)"

    # 1. Fetch source if not cached
    local tarball="$CACHE_DIR/linux-$kver.tar.xz"
    if [ ! -f "$tarball" ]; then
        log_info "Downloading Linux $kver source..."
        mkdir -p "$CACHE_DIR"
        case "$arch" in
            amd64) url="$LINUX_MIRROR/linux-$kver.tar.xz" ;;
            arm64) url="$LINUX_MIRROR/linux-$kver.tar.xz" ;;
        esac
        curl -fL --retry 3 -o "$tarball" "$url" || die "Failed to download kernel source"
    else
        log_info "Using cached kernel source: $tarball"
    fi

    # 2. Extract
    log_info "Extracting kernel source..."
    tar xf "$tarball" -C "$WORK_DIR/$arch/" || die "Failed to extract kernel"
    # The tarball extracts to linux-$kver
    local ksrc="$WORK_DIR/$arch/linux-$kver"
    [ -d "$ksrc" ] || die "Kernel source directory not found: $ksrc"

    # 3. Configure
    log_info "Configuring kernel (defconfig + hardware drivers)..."
    pushd "$ksrc" >/dev/null

    make defconfig >/dev/null

    # --- Required drivers, enabled for the target hardware ---
    local cfg=(
        # --- Netgear A7500 (MediaTek MT7921AU) — the whole point ---
        "CONFIG_MT7921U=m"                # mt7921u USB wifi driver
        "CONFIG_MT7921U_MT7927=m"
        "CONFIG_MT7921_COMMON=y"
        "CONFIG_MT7921_LIB=y"
        "CONFIG_MT7921=m"
        "CONFIG_MT76=m"                   # mt76 core
        "CONFIG_MT76_CORE=m"
        "CONFIG_MT76_CONFBUS=m"
        "CONFIG_MT76x0U=m"
        "CONFIG_MT76x2U=m"
        "CONFIG_MT7921S=m"

        # --- USB (adapter is USB) ---
        "CONFIG_USB=y"
        "CONFIG_USB_SUPPORT=y"
        "CONFIG_XHCI_HCD=y"
        "CONFIG_XHCI_PCI=y"
        "CONFIG_EHCI_HCD=y"
        "CONFIG_OHCI_HCD=y"
        "CONFIG_USB_STORAGE=y"
        "CONFIG_UAS=y"

        # --- Wired NIC ---
        "CONFIG_E1000=y"
        "CONFIG_E1000E=y"
        "CONFIG_VIRTIO_NET=y"
        "CONFIG_VIRTIO_PCI=y"
        "CONFIG_VIRTIO_MMIO=y"
        "CONFIG_R8169=y"

        # --- Storage / filesystems for the rootfs ---
        "CONFIG_SQUASHFS=y"
        "CONFIG_SQUASHFS_XZ=y"
        "CONFIG_OVERLAY_FS=y"
        "CONFIG_EXT4_FS=y"
        "CONFIG_FAT_FS=y"
        "CONFIG_VFAT_FS=y"
        "CONFIG_ISO9660_FS=y"
        "CONFIG_BLK_DEV_LOOP=y"
        "CONFIG_BLK_DEV_LOOP_MIN_COUNT=8"

        # --- Initramfs / modules ---
        "CONFIG_INITRAMFS_SOURCE="
        "CONFIG_MODULES=y"
        "CONFIG_MODULE_UNLOAD=y"
        "CONFIG_MODULE_COMPRESS_XZ=y"
        "CONFIG_MODULE_SIG=n"             # we sign nothing; keep modules unsigned

        # --- Serial console (essential for headless / QEMU verify) ---
        "CONFIG_SERIAL_8250=y"
        "CONFIG_SERIAL_8250_CONSOLE=y"
        "CONFIG_SERIAL_AMBA_PL011=y"
        "CONFIG_SERIAL_AMBA_PL011_CONSOLE=y"

        # --- Microcode (per-arch) ---
        "CONFIG_MICROCODE=y"

        # --- Networking core ---
        "CONFIG_NET=y"
        "CONFIG_INET=y"
        "CONFIG_IPV6=y"
        "CONFIG_PACKET=y"
        "CONFIG_UNIX=y"
    )

    # arm64-specific
    if [ "$arch" = "arm64" ]; then
        cfg+=(
            "CONFIG_ARCH_CONFIGURE=y"
            "CONFIG_ARM64=y"
            "CONFIG_PCI=y"
            "CONFIG_PCIEARMION=y"
        )
    fi

    # Apply each CONFIG_ option via scripts/config (keeps it clean)
    for opt in "${cfg[@]}"; do
        key="${opt%%=*}"
        # strip CONFIG_ prefix for scripts/config
        scripts/config --disable "${key#CONFIG_}" 2>/dev/null || true
        scripts/config --enable  "${key#CONFIG_}" 2>/dev/null || true
    done
    # Set the =value ones
    scripts/config --set-val MT7921U m 2>/dev/null || true

    # 4. Build (cross or native)
    log_info "Compiling kernel with $(nproc) jobs..."
    local j="$(nproc)"
    if [ "$IS_CROSS" -eq 1 ]; then
        make ARCH="$KERNEL_ARCH" CROSS_COMPILE="$CROSS_PREFIX" -j"$j" || die "Kernel build failed"
    else
        make -j"$j" || die "Kernel build failed"
    fi

    # 5. Collect modules + kernel image
    fresh_dir "$kout"
    local img
    if [ "$arch" = "amd64" ]; then
        img="$kdir/arch/x86_64/boot/bzImage"
    else
        img="$kdir/arch/arm64/boot/Image"
    fi
    [ -f "$img" ] || die "Kernel image not produced at $img"
    cp "$img" "$kout/vmlinuz"

    # Install modules to a staging dir for later inclusion in the rootfs
    if [ "$IS_CROSS" -eq 1 ]; then
        make ARCH="$KERNEL_ARCH" CROSS_COMPILE="$CROSS_PREFIX" modules_install \
            INSTALL_MOD_PATH="$WORK_DIR/$arch/modules-stage" || die "modules_install failed"
    else
        make modules_install INSTALL_MOD_PATH="$WORK_DIR/$arch/modules-stage" || die "modules_install failed"
    fi

    # 6. Build an initramfs containing the modules + a minimal init
    log_info "Assembling initramfs..."
    build_initramfs "$arch" "$kout"

    popd >/dev/null
    log_info "Kernel build complete: $kout/vmlinuz"
}

# Build a tiny initramfs (initramfs.cpio) with modules + a busybox-ish init.
# This lets the kernel boot, mount the ISO's squashfs, and pivot into it.
build_initramfs() {
    local arch="$1"
    local kout="$2"
    local initrd="$WORK_DIR/$arch/initrd.img"
    local iramfs_root="$WORK_DIR/$arch/initramfs"

    fresh_dir "$iramfs_root"
    mkdir -p "$iramfs_root"/{bin,sbin,proc,sys,dev,run,mnt,root,lib/modules}

    # Copy the module tree in
    if [ -d "$WORK_DIR/$arch/modules-stage" ]; then
        cp -a "$WORK_DIR/$arch/modules-stage/lib/modules" "$iramfs_root/lib/"
    fi

    # Copy busybox in (built earlier in lib/tools.sh) if present
    local bb="$WORK_DIR/$arch/busybox/busybox"
    if [ -f "$bb" ]; then
        cp "$bb" "$iramfs_root/bin/busybox"
        # Link the common applets
        for app in sh ls cat mount umount mkdir mknod switch_root pivot_root \
                   sleep echo ping ip ifconfig hostname udhcpc modprobe insmod \
                   lsmod depmod awk grep sed tar gzip xz find xargs chroot; do
            ln -sf busybox "$iramfs_root/bin/$app"
        done
    else
        log_warn "busybox not found for initramfs; init will be minimal"
    fi

    # The init script: find the ISO, mount squashfs, overlayfs, switch_root
    cat > "$iramfs_root/init" << 'INITEOF'
#!/bin/busybox sh
# Minimal init: locate the live media, mount squashfs+overlay, switch_root.
export PATH=/bin:/sbin
/bin/busybox --install -s 2>/dev/null

mount -t proc proc /proc
mount -t sysfs sys /sys
mount -t devtmpfs dev /dev 2>/dev/null
mount -t tmpfs tmpfs /run

echo "OpenCode Live initramfs: locating live media..."

# Find the squashfs: try /cdrom, /run/archiso, /mnt/isodb, or scan.
LIVE=""
for d in /cdrom /run/mount /run/archiso/cowspace /mnt /media; do
    if [ -e "$d/live/filesystem.squashfs" ]; then LIVE="$d"; break; fi
    if [ -e "$d/filesystem.squashfs" ]; then LIVE="$d"; break; fi
done

# Scan block devices if not found
if [ -z "$LIVE" ]; then
    for dev in /dev/sr0 /dev/sr1 /dev/sda1 /dev/sda2 /dev/sda3 /dev/sda4 /dev/vda1; do
        [ -b "$dev" ] || continue
        mkdir -p /tmp/scan
        if /bin/busybox mount -t iso9660 -o ro "$dev" /tmp/scan 2>/dev/null; then
            if [ -e /tmp/scan/live/filesystem.squashfs ]; then LIVE=/tmp/scan; break; fi
            /bin/busybox umount /tmp/scan 2>/dev/null
        fi
    done
fi

[ -z "$LIVE" ] && { echo "FATAL: cannot find live media"; exec sh; }

mkdir -p /rootfs /cow
mount -t squashfs -o ro "$LIVE/live/filesystem.squashfs" /rootfs || { echo "squashfs mount failed"; exec sh; }
mount -t overlay overlay -olowerdir=/rootfs,upperdir=/cow,workdir=/cow/work /newroot 2>/dev/null || true

# Simple: just switch_root to the squashfs (read-only); persistence handled by installer.
exec /sbin/switch_root /rootfs /sbin/init
INITEOF
    chmod +x "$iramfs_root/init"

    # Create the cpio
    ( cd "$iramfs_root" && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$initrd" ) || die "initramfs creation failed"
    log_info "initramfs created: $initrd"
}
