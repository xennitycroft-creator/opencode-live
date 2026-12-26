#!/bin/bash
#
# lib/rootfs.sh — assemble the hand-rolled minimal rootfs
#
# No debootstrap. We build the rootfs directly from busybox + static tools
# + OpenCode + llama.cpp + the kernel modules + our overlay files.
#
# Expects: OVERLAY_DIR (configs/overlay contents merged in), ARCH paths.
#

assemble_rootfs() {
    local arch="$1"
    local rootfs="$WORK_DIR/$arch/rootfs"

    log_step "Assembling hand-rolled rootfs for $arch"
    fresh_dir "$rootfs"

    # ---- Basic directory skeleton ----
    mkdir -p "$rootfs"/{bin,sbin,etc,proc,sys,dev,run,tmp,mnt,root,home,usr,var,lib,opt,media}
    mkdir -p "$rootfs"/usr/{bin,sbin,local,share}
    mkdir -p "$rootfs"/etc/profile.d
    mkdir -p "$rootfs"/opt/{models,llama}
    mkdir -p "$rootfs"/var/{log,tmp,lib}

    # ---- BusyBox ----
    local bb="$WORK_DIR/$arch/busybox/busybox"
    [ -f "$bb" ] || die "busybox not built (run build_tools first)"
    cp "$bb" "$rootfs/bin/busybox"
    ln -sf busybox "$rootfs/bin/sh"
    # Install all applets
    for app in sh ls cat mount umount mkdir mknod rm cp mv ln chmod chown \
               echo sleep ping ip ifconfig hostname udhcpc dhcpcd route \
               modprobe insmod lsmod depmod awk grep sed tar gzip xz find xargs \
               chroot getty login passwd vi wget ps kill top free df du \
               uname dmesg wc head tail cut tr sort uniq env printenv \
               base64 md5sum sha256sum date uptime sync reboot poweroff \
               halt init swapoff swapon fdisk parted mkfs.ext4 mkfs.vfat; do
        ln -sf busybox "$rootfs/bin/$app" 2>/dev/null || true
    done

    # ---- Kernel modules ----
    local modsrc="$WORK_DIR/$arch/modules-stage/lib/modules"
    if [ -d "$modsrc" ]; then
        cp -a "$modsrc" "$rootfs/lib/"
        local modver
        modver="$(ls "$rootfs/lib/modules" | head -1)"
        log_info "Installing kernel modules ($modver)"
        depmod -b "$rootfs" "$modver" 2>/dev/null || true
    else
        log_warn "No kernel modules staged; wifi/USB may not work"
    fi

    # ---- OpenCode ----
    local opencode_dir="$WORK_DIR/$arch/opencode"
    if [ -d "$opencode_dir" ]; then
        cp -a "$opencode_dir" "$rootfs/opt/opencode"
        ln -sf /opt/opencode/opencode "$rootfs/bin/opencode"
    else
        log_warn "OpenCode not staged"
    fi

    # ---- llama.cpp ----
    local llama_dir="$WORK_DIR/$arch/llama"
    if [ -d "$llama_dir" ]; then
        cp "$llama_dir"/llama-server "$rootfs/opt/llama/" 2>/dev/null || true
        cp "$llama_dir"/llama-cli "$rootfs/opt/llama/" 2>/dev/null || true
        ln -sf /opt/llama/llama-server "$rootfs/bin/llama-server"
        ln -sf /opt/llama/llama-cli "$rootfs/bin/llama-cli"
    fi

    # ---- Overlay files (etc/, scripts, udev rules, welcome) ----
    if [ -d "$OVERLAY_DIR" ]; then
        log_info "Merging overlay files from $OVERLAY_DIR"
        cp -a "$OVERLAY_DIR"/. "$rootfs/" 2>/dev/null || true
    fi

    # ---- Users ----
    # busybox /etc/passwd
    cat > "$rootfs/etc/passwd" << 'PASSWD'
root:x:0:0:root:/root:/bin/sh
opencode:x:1000:1000:opencode:/home/opencode:/bin/sh
PASSWD
    cat > "$rootfs/etc/group" << 'GROUP'
root:x:0:0
opencode:x:1000:1000
GROUP
    # Set passwords: root/root, opencode/opencode (busybox-compatible)
    # We write pre-hashed entries. MD5 crypt for busybox.
    local root_hash opencode_hash
    root_hash="$(openssl passwd -6 root 2>/dev/null || echo '$1$root$root')"
    opencode_hash="$(openssl passwd -6 opencode 2>/dev/null || echo '$1$opencode$opencode')"
    cat > "$rootfs/etc/shadow" << SHADOW
root:${root_hash}:0:0:99999:7:::
opencode:${opencode_hash}:0:0:99999:7:::
SHADOW
    chmod 600 "$rootfs/etc/shadow"

    mkdir -p "$rootfs/home/opencode"
    chown 1000:1000 "$rootfs/home/opencode" 2>/dev/null || true

    # ---- /etc/inittab: gettys on tty1-6, autologin on tty1 ----
    cat > "$rootfs/etc/inittab" << 'INITTAB'
::sysinit:/bin/busybox --install -s
tty1::respawn:/sbin/getty -L 115200 tty1 vt100
tty2::respawn:/sbin/getty -L 115200 tty2 vt100
tty3::respawn:/sbin/getty -L 115200 tty3 vt100
tty4::respawn:/sbin/getty -L 115200 tty4 vt100
tty5::respawn:/sbin/getty -L 115200 tty5 vt100
tty6::respawn:/sbin/getty -L 115200 tty6 vt100
::ctrlaltdel:/sbin/reboot
::shutdown:/bin/umount -a -r
INITTAB

    # ---- Network: DHCP on eth0, wifi via wpa_supplicant ----
    cat > "$rootfs/etc/network/interfaces" << 'NETIF'
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp

# Wifi is brought up by scripts/start-wifi.sh using wpa_supplicant
NETIF

    # ---- resolv.conf (static placeholder; udhcpc updates it at runtime) ----
    cat > "$rootfs/etc/resolv.conf" << 'RESOLV'
nameserver 1.1.1.1
nameserver 8.8.8.8
RESOLV

    # ---- Hostname / hosts ----
    echo "opencode-live" > "$rootfs/etc/hostname"
    cat > "$rootfs/etc/hosts" << 'HOSTS'
127.0.0.1   localhost
127.0.1.1   opencode-live
::1         localhost ip6-localhost ip6-loopback
HOSTS

    # ---- fstab ----
    cat > "$rootfs/etc/fstab" << 'FSTAB'
proc            /proc           proc    defaults          0 0
sysfs           /sys            sysfs   defaults          0 0
tmpfs           /tmp            tmpfs   defaults          0 0
FSTAB

    # ---- Profile: welcome + PATH ----
    cat > "$rootfs/etc/profile" << 'PROFILE'
export PATH=/bin:/sbin:/usr/bin:/usr/local/bin:/opt/llama:/opt/opencode:$PATH
export HOME=/home/opencode
export USER=opencode
[ -f /etc/profile.d/welcome.sh ] && . /etc/profile.d/welcome.sh
PROFILE

    log_info "Rootfs assembled at $rootfs"
}
