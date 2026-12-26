#!/bin/bash
#
# lib/tools.sh — build busybox, llama.cpp, and stage OpenCode
#
# All produce static-ish artifacts in $WORK_DIR/<arch>/ that get copied
# into the hand-assembled rootfs.
#
# Expects: IS_CROSS, KERNEL_ARCH, CROSS_PREFIX, BUSYBOX_VERSION,
#          LLAMA_CPP_REF, OPENCODE_PKG from common.sh
#

# ---- BusyBox ----
build_busybox() {
    local arch="$1"
    local bdir="$WORK_DIR/$arch/busybox"
    local bsrc="$WORK_DIR/$arch/busybox-src"

    log_step "Building BusyBox $BUSYBOX_VERSION for $arch"

    local tarball="$CACHE_DIR/busybox-$BUSYBOX_VERSION.tar.bz2"
    if [ ! -f "$tarball" ]; then
        curl -fL --retry 3 -o "$tarball" \
            "https://busybox.net/downloads/busybox-$BUSYBOX_VERSION.tar.bz2" \
            || die "Failed to download BusyBox"
    fi

    fresh_dir "$bsrc"
    tar xf "$tarball" -C "$WORK_DIR/$arch/" || die "BusyBox extract failed"
    pushd "$WORK_DIR/$arch/busybox-$BUSYBOX_VERSION" >/dev/null

    # Minimal defconfig
    make defconfig >/dev/null 2>&1

    # Enable the applets we need
    local applets=(
        sh ls cat mount umount mkdir mknod rm cp mv ln chmod chown
        echo sleep ping ip ifconfig hostname
        udhcpc dhcpcd route
        modprobe insmod lsmod depmod
        awk grep sed tar gzip xz find xargs chroot
        getty login passwd
        vi wget
    )
    for a in "${applets[@]}"; do
        scripts/config --enable "$a" 2>/dev/null || true
    done

    if [ "$IS_CROSS" -eq 1 ]; then
        make ARCH="$KERNEL_ARCH" CROSS_COMPILE="$CROSS_PREFIX" -j"$(nproc)" || die "BusyBox build failed"
    else
        make -j"$(nproc)" || die "BusyBox build failed"
    fi

    mkdir -p "$bdir"
    cp busybox "$bdir/busybox"
    popd >/dev/null
    log_info "BusyBox ready: $bdir/busybox"
}

# ---- llama.cpp ----
build_llamacpp() {
    local arch="$1"
    local ldir="$WORK_DIR/$arch/llama"

    log_step "Building llama.cpp for $arch"

    # Fetch
    if [ ! -d "$WORK_DIR/$arch/llama.cpp" ]; then
        log_info "Cloning llama.cpp ($LLAMA_CPP_REF)..."
        git clone --depth 1 --branch "$LLAMA_CPP_REF" \
            https://github.com/ggml-org/llama.cpp.git \
            "$WORK_DIR/$arch/llama.cpp" || die "llama.cpp clone failed"
    fi

    local bdir="$WORK_DIR/$arch/llama.cpp/build"
    mkdir -p "$bdir"
    pushd "$bdir" >/dev/null

    # Configure. For a portable ISO we disable native arch tuning so the
    # binary runs on any CPU of the target arch.
    local cmake_args=(
        -DCMAKE_BUILD_TYPE=Release
        -DLLAMA_CURL=ON
        -DLLAMA_NATIVE=OFF
        -DBUILD_SHARED_LIBS=OFF
        -DLLAMA_BUILD_TESTS=OFF
        -DLLAMA_BUILD_EXAMPLES=ON
    )
    if [ "$IS_CROSS" -eq 1 ]; then
        cmake_args+=(
            -DCMAKE_C_COMPILER="${CROSS_PREFIX}gcc"
            -DCMAKE_CXX_COMPILER="${CROSS_PREFIX}g++"
            -DCMAKE_SYSTEM_NAME=Linux
        )
    fi

    cmake "${cmake_args[@]}" .. || die "llama.cpp cmake failed"
    make -j"$(nproc)" || die "llama.cpp build failed"

    mkdir -p "$ldir"
    cp llama-server llama-cli "$ldir/" 2>/dev/null || log_warn "llama-server/cli not found (check build)"
    popd >/dev/null
    log_info "llama.cpp ready: $ldir"
}

# ---- OpenCode ----
# OpenCode ships as a self-contained binary (or Node CLI). We fetch the
# published release. The package name is OPENCODE_PKG (verify: opencode vs
# opencode-ai). We download the platform binary if available, else install
# the npm package into a local prefix and bundle its node_modules.
stage_opencode() {
    local arch="$1"
    local odir="$WORK_DIR/$arch/opencode"

    log_step "Staging OpenCode ($OPENCODE_PKG) for $arch"

    mkdir -p "$odir"

    # Try the GitHub release binary first (most reliable, no node needed).
    # Adjust OPENCODE_RELEASE_URL if the project publishes elsewhere.
    local rel_url="https://github.com/sst/opencode/releases/latest/download/opencode-linux-$arch"
    if curl -fsSL --retry 2 -o "$odir/opencode" "$rel_url"; then
        chmod +x "$odir/opencode"
        log_info "OpenCode binary downloaded: $odir/opencode"
        return 0
    fi

    log_warn "Binary not found at $rel_url — falling back to npm install"
    # Fallback: npm pack into a local prefix, then bundle with node.
    # This requires node on the HOST to run npm pack; the artifact is portable.
    local prefix="$WORK_DIR/$arch/opencode-npm"
    mkdir -p "$prefix"
    npm install --prefix "$prefix" "$OPENCODE_PKG" --no-save --no-audit --no-fund \
        || die "Failed to npm-install $OPENCODE_PKG"

    # Find the node runtime to bundle. Prefer a static/system node.
    local node_bin
    node_bin="$(command -v node)"
    [ -n "$node_bin" ] || die "node not found on host; cannot bundle OpenCode npm package"

    cp "$node_bin" "$odir/node"
    # Copy the installed package
    mkdir -p "$odir/lib/node_modules"
    cp -a "$prefix/node_modules/$OPENCODE_PKG" "$odir/lib/node_modules/" 2>/dev/null \
        || cp -a "$prefix/node_modules/"* "$odir/lib/node_modules/" 2>/dev/null \
        || die "Could not copy OpenCode package into rootfs"

    # Create a launcher
    cat > "$odir/opencode" << 'LAUNCH'
#!/bin/sh
DIR="$(dirname "$(readlink -f "$0")")"
export NODE_PATH="$DIR/lib/node_modules"
exec "$DIR/node" "$DIR/lib/node_modules/opencode/bin/opencode" "$@"
LAUNCH
    chmod +x "$odir/opencode"
    log_info "OpenCode staged via npm + bundled node: $odir/opencode"
}

# Build all tools for an arch
build_tools() {
    local arch="$1"
    build_busybox "$arch"
    build_llamacpp "$arch"
    stage_opencode "$arch"
}
