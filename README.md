# OpenCode Live — Minimal Linux ISO

Build minimal, bootable live ISOs (**amd64** + **arm64**) that run **OpenCode**
(coding agent) + **llama.cpp** (local inference) with **no GUI**, multiple TTYs,
and **Netgear A7500 wifi** support. Boot live from RAM, or install to disk
Parrot-style.

## What you get

- **Hand-rolled rootfs** — no Debian, no apt, no debootstrap bloat
- **Self-built minimal Linux kernel** — only the drivers you need
- **BusyBox init** — tiny, gettys on tty1–6, no systemd
- **OpenCode** — self-contained binary, the package manager (pulls models/tools)
- **llama.cpp** — static `llama-server` + `llama-cli`
- **Netgear A7500 wifi** — MediaTek MT7921AU (`mt7921u`) driver + firmware + udev rule
- **Live-from-RAM** boot + **install-to-disk** (`opencode-install`)
- **Target size: ~150–300 MB** (no baked-in model)

## ⚠️ Build host requirements

**You cannot build this on Android/Termux.** You need a **real Linux host with
root**. The build requires:

- **Root** (mount, chroot, loop devices, mkfs, GRUB install)
- **~10 GB free disk** (kernel build + rootfs + ISO staging, per arch)
- **Host tools:** `git make cmake gcc curl cpio xz gzip mksquashfs xorriso grub-mkrescue`
- **For cross-arch (building arm64 on amd64 or vice versa):** `qemu-user-static` + `binfmt-support`

Install host deps (Debian/Ubuntu):
```bash
sudo apt install git make cmake gcc curl cpio xz-utils gzip squashfs-tools \
    xorriso grub-efi-amd64-bin grub-pc-bin qemu-user-static binfmt-support
```

## Build

```bash
# Build both architectures
sudo ./build.sh

# Build only one
sudo ./build.sh amd64
sudo ./build.sh arm64
```

Output ISOs land in `iso/`:
- `iso/opencode-live-amd64.iso`
- `iso/opencode-live-arm64.iso`

## Smoke test

```bash
./smoke-test.sh amd64    # or arm64
```
Boots the ISO in QEMU headless for 30s and shows kernel output. For full
interactive testing:
```bash
qemu-system-x86_64 -cdrom iso/opencode-live-amd64.iso -m 2048 -nographic
```

## Usage after boot

| Command | What it does |
|---|---|
| `opencode` | Run the OpenCode coding agent |
| `opencode-model-pull` | Download a small GGUF model (~400 MB) |
| `start-llama` | Start llama.cpp server on `:8080` |
| `start-wifi [ssid] [pass]` | Connect to wifi (A7500) |
| `opencode-install` | Install to disk (Parrot-style) |

**Login:** `opencode` / `opencode` (or `root` / `root`)

**TTYs:** `Ctrl+Alt+F1` … `Ctrl+Alt+F6`

> **Live session is ephemeral.** Changes are lost on reboot. Run
> `opencode-install` to persist to disk.

## Project layout

```
opencode-live/
├── build.sh                  # orchestrator (run as root)
├── smoke-test.sh             # QEMU boot test
├── lib/
│   ├── common.sh             # logging, arch detection, mount helpers
│   ├── kernel.sh             # self-build minimal kernel (mt7921u wifi)
│   ├── tools.sh              # busybox, llama.cpp, opencode
│   ├── rootfs.sh             # hand-assemble the rootfs
│   └── iso.sh                # squashfs + xorriso ISO
├── configs/
│   ├── overlay/              # merged into rootfs (welcome, scripts, etc)
│   │   ├── etc/profile.d/welcome.sh
│   │   └── usr/local/bin/{opencode-model-pull,start-llama,start-wifi}
│   └── udev/90-usb-0846-9065-mt7921u.rules   # A7500 binding rule
├── scripts/
│   └── opencode-install      # install-to-disk (baked into ISO)
├── work/                     # build artifacts (per arch)
├── iso/                      # output ISOs
└── cache/                    # downloaded sources
```

## The Netgear A7500 (wifi)

The A7500 (AX1800) uses a **MediaTek MT7921AU** chip, USB VID/PID `0846:9065`.
- Kernel **≥ 6.6** has the `mt7921u` driver; the VID/PID landed in **6.18**.
- This build uses **kernel 6.12.60** + the `mt7921u` module + **MediaTek MT7921
  firmware** + a **udev `new_id` rule** (`configs/udev/`) so the adapter binds
  even if the kernel's VID/PID table misses it.
- If wifi still doesn't bind, run `start-wifi` which loads `mt7921u` and
  registers the device ID manually.

## Version pins (edit `lib/common.sh`)

| Variable | Default | Notes |
|---|---|---|
| `LINUX_VERSION` | `6.12.60` | kernel.org longterm; has mt7921u |
| `BUSYBOX_VERSION` | `1.36.1` | |
| `LLAMA_CPP_REF` | `master` | pin a release tag for reproducibility |
| `OPENCODE_PKG` | `opencode-ai` | **verify:** `opencode` vs `opencode-ai` |
| `DEFAULT_MODEL_URL` | TinyLlama 1.1B Q4_K_M | small initial model |

## Known caveats

- **OpenCode binary URL** in `lib/tools.sh` is a best-guess; if the release
  asset name differs, the npm fallback kicks in (requires `node` on the host).
- **GRUB EFI generation** uses `grub-mkrescue`/`grub-mkstandalone`; if those
  aren't available for your host arch, the ISO may be BIOS-only or fail the EFI
  step (a warning is printed).
- **arm64 ISO** is UEFI-only (no BIOS boot on arm64).
- The build is **not reproducible** by default (floating refs). Pin versions in
  `lib/common.sh` if you need bit-for-bit reproducibility.

## License

MIT
