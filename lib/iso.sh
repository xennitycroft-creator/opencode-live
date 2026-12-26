#!/bin/bash
#
# lib/iso.sh — squashfs the rootfs and build a bootable ISO
#
# Produces a hybrid ISO (BIOS + UEFI) using xorriso + GRUB.
#
# Expects: KERNEL_ARCH, GRUB_EFI, WORK_DIR, ISO_DIR, arch, IS_CROSS
#

create_squashfs() {
    local arch="$1"
    local rootfs="$WORK_DIR/$arch/rootfs"
    local sq="$WORK_DIR/$arch/filesystem.squashfs"

    log_step "Creating squashfs for $arch"
    [ -d "$rootfs" ] || die "rootfs missing: $rootfs"

    # -Xbcj x86 only helps on x86; skip for arm64
    local bcj=""
    [ "$arch" = "amd64" ] && bcj="-Xbcj x86"

    mksquashfs "$rootfs" "$sq" \
        -comp xz \
        -b 1M \
        $bcj \
        -noappend \
        -noI -noD -noF -noX 2>/dev/null \
        || mksquashfs "$rootfs" "$sq" -comp xz -b 1M $bcj -noappend

    log_info "squashfs created: $sq ($(du -h "$sq" | cut -f1))"
}

create_iso() {
    local arch="$1"
    local rootfs="$WORK_DIR/$arch/rootfs"
    local iso_name="opencode-live-$arch.iso"
    local iso_path="$ISO_DIR/$iso_name"
    local iso_root="$WORK_DIR/$arch/iso-root"

    log_step "Building ISO for $arch"

    # 1. squashfs
    create_squashfs "$arch"

    # 2. ISO staging tree
    fresh_dir "$iso_root"
    mkdir -p "$iso_root"/{boot/grub,live,EFI/boot}

    # 3. Kernel + initrd
    cp "$WORK_DIR/$arch/kernel/vmlinuz" "$iso_root/boot/vmlinuz"
    cp "$WORK_DIR/$arch/initrd.img"     "$iso_root/boot/initrd.img"

    # 4. squashfs
    cp "$WORK_DIR/$arch/filesystem.squashfs" "$iso_root/live/filesystem.squashfs"

    # 5. GRUB config
    cat > "$iso_root/boot/grub/grub.cfg" << GRUBCFG
set timeout=5
set default=0

menuentry "OpenCode Live ($arch)" {
    linux /boot/vmlinuz boot=live toram quiet net.ifnames=0
    initrd /boot/initrd.img
}

menuentry "OpenCode Live ($arch) — safe (nomodeset)" {
    linux /boot/vmlinuz boot=live toram quiet net.ifnames=0 nomodeset
    initrd /boot/initrd.img
}

menuentry "OpenCode Live ($arch) — debug (shell)" {
    linux /boot/vmlinuz boot=live toram net.ifnames=0 debug
    initrd /boot/initrd.img
}
GRUBCFG

    # 6. GRUB EFI binary + ISO
    if [ "$arch" = "amd64" ]; then
        build_iso_amd64 "$arch" "$iso_root" "$iso_path"
    else
        build_iso_arm64 "$arch" "$iso_root" "$iso_path"
    fi

    log_info "ISO created: $iso_path ($(du -h "$iso_path" | cut -f1))"
}

# ---- amd64: hybrid BIOS + UEFI ISO ----
build_iso_amd64() {
    local arch="$1" iso_root="$2" iso_path="$3"

    # Generate a GRUB EFI image
    local efi_img="$WORK_DIR/$arch/grub-efi.img"
    log_info "Generating GRUB EFI image (x86_64-efi)..."
    grub-mkrescue -o "$efi_img" "$iso_root" 2>/dev/null \
        || grub-mkstandalone -O x86_64-efi \
            -o "$WORK_DIR/$arch/efi/boot/bootx64.efi" \
            "boot/grub/grub.cfg=$iso_root/boot/grub/grub.cfg" 2>/dev/null \
        || log_warn "Could not generate GRUB EFI image; BIOS-only ISO"

    # Assemble with xorriso: hybrid MBR + El Torito + GPT
    log_info "Running xorriso (hybrid BIOS+UEFI)..."
    xorriso -as mkisofs \
        -iso-level 3 \
        -full-iso9660-filenames \
        -volid "OPENCODE_LIVE" \
        -partition_offset 16 \
        -o "$iso_path" \
        -b boot/grub/stage2_eltorito \
        -c boot.catalog \
        -no-emul-boot \
        -boot-load-size 4 \
        -boot-info-table \
        --grub2-mbr /usr/lib/grub/i386-pc/boot_hybrid.img \
        -eltorito-alt-boot \
        -e boot/grub/efi.img \
        -no-emul-boot \
        -isohybrid-gpt-basdat \
        "$iso_root" \
        || die "xorriso (amd64) failed"
}

# ---- arm64: UEFI ISO ----
build_iso_arm64() {
    local arch="$1" iso_root="$2" iso_path="$3"

    log_info "Generating GRUB EFI image (arm64-efi)..."
    mkdir -p "$iso_root/EFI/boot"
    grub-mkstandalone -O arm64-efi \
        -o "$iso_root/EFI/boot/bootaa64.efi" \
        "boot/grub/grub.cfg=$iso_root/boot/grub/grub.cfg" 2>/dev/null \
        || log_warn "Could not generate arm64 GRUB EFI image"

    log_info "Running xorriso (UEFI only)..."
    xorriso -as mkisofs \
        -iso-level 3 \
        -full-iso9660-filenames \
        -volid "OPENCODE_LIVE_ARM" \
        -o "$iso_path" \
        "$iso_root" \
        || die "xorriso (arm64) failed"
}
