#!/bin/bash
#
# smoke-test.sh — boot the built ISO in QEMU and verify basic functionality.
#
# Usage: ./smoke-test.sh [amd64|arm64]
#
# Requires: qemu-system-x86_64 or qemu-system-aarch64 on the host.
#

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ISO_DIR="$SCRIPT_DIR/iso"

ARCH="${1:-amd64}"
ISO="$ISO_DIR/opencode-live-$ARCH.iso"

[ -f "$ISO" ] || { echo "ERROR: ISO not found: $ISO"; exit 1; }

echo "Smoke-testing $ISO in QEMU..."

case "$ARCH" in
    amd64)
        QEMU="qemu-system-x86_64"
        QEMU_ARGS=(
            -cdrom "$ISO"
            -m 2048
            -nographic
            -netdev user,id=net0 -device e1000,netdev=net0
            -no-reboot
        )
        ;;
    arm64)
        QEMU="qemu-system-aarch64"
        QEMU_ARGS=(
            -cdrom "$ISO"
            -m 2048
            -nographic
            -machine virt
            -netdev user,id=net0 -device virtio-net-pci,netdev=net0
            -no-reboot
        )
        ;;
    *)
        echo "ERROR: unknown arch $ARCH"; exit 1
        ;;
esac

command -v "$QEMU" >/dev/null 2>&1 || { echo "ERROR: $QEMU not found"; exit 1; }

# Boot for 30 seconds, capture output, then kill.
# In a real test you'd interact via the serial console; here we just check
# that the kernel boots and the initramfs runs.
timeout 30 "$QEMU" "${QEMU_ARGS[@]}" 2>&1 | head -100 || true

echo
echo "Smoke test complete. If you see kernel boot messages above, the ISO boots."
echo "For full interactive testing, run: $QEMU ${QEMU_ARGS[*]}"
