#!/usr/bin/env bash
# ==============================================================================
# CutefishOS Bootable Image Builder for Amlogic STB
# Supported: X96 Max+, H96 Max X3 (S905X3), HG680P & B860H V1/V2 (S905X), HG680-FJ (S905X2), Advan AT01/Akari AX810 (S905X4)
# Base: Armbian Debian 13 (Trixie) ARM64 from ophub/amlogic-s9xxx-armbian
# Desktop: Official CutefishOS APT repository (https://download.cutefish.org/debian)
# ==============================================================================
set -euo pipefail

# Defaults
BOARD="x96-max-plus"          # x96-max-plus | h96-max-x3 | hg680p | b860h | hg680-fj | advan-at01-ax810 | generic
KERNEL_SERIES="6.6"           # 6.6 (LTS, stabil untuk S905X3) | 6.12 | any
CUSTOM_KERNEL_DIR=""          # Path to custom ophub kernel folder (e.g. ./6.6.164)
CUSTOM_DTB=""
BASE_IMG_PATH=""
BASE_IMG_URL=""
OUTPUT_DIR="$(pwd)/output"
WORK_DIR="$(pwd)/work"
EXTRA_SPACE_MB=3072           # Extra space added to rootfs for cutefish-desktop & apps
ARMBIAN_REPO="ophub/amlogic-s9xxx-armbian"
SKIP_COMPRESS="false"

usage() {
  cat <<EOF
Usage: sudo $0 [OPTIONS]

Options:
  --board <name>        Target board: x96-max-plus (default), h96-max-x3, hg680p, b860h, hg680-fj, advan-at01-ax810, generic
  --kernel <series>     Preferred kernel series: 6.6 (default, LTS), 6.12, or any
  --custom-kernel <dir> Inject custom ophub kernel folder (boot/dtb-amlogic/modules/header .tar.gz)
  --dtb <filename>      Override DTB filename (e.g. meson-sm1-x96-max-plus-100m.dtb)
  --base-img <path>     Use a local Armbian Debian Trixie .img/.img.gz/.img.xz
  --base-url <url>      Download base image directly from a custom URL (e.g. devmfc S905X4)
  --output-dir <dir>    Directory for final bootable image (default: ./output)
  --extra-mb <MB>       Extra rootfs space in MB (default: 3072)
  --no-compress         Skip .xz compression of the final .img
  -h, --help            Show this help message

Examples:
  sudo $0 --board x96-max-plus
  sudo $0 --board h96-max-x3
  sudo $0 --board x96-max-plus --dtb meson-sm1-x96-max-plus-100m.dtb
EOF
}

log()  { echo -e "\033[1;34m[INFO]\033[0m $*" >&2; }
warn() { echo -e "\033[1;33m[WARN]\033[0m $*" >&2; }
err()  { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --board)       BOARD="$2"; shift 2 ;;
    --kernel)        KERNEL_SERIES="$2"; shift 2 ;;
    --custom-kernel) CUSTOM_KERNEL_DIR="$2"; shift 2 ;;
    --dtb)         CUSTOM_DTB="$2"; shift 2 ;;
    --base-img)    BASE_IMG_PATH="$2"; shift 2 ;;
    --base-url)    BASE_IMG_URL="$2"; shift 2 ;;
    --output-dir)  OUTPUT_DIR="$2"; shift 2 ;;
    --extra-mb)    EXTRA_SPACE_MB="$2"; shift 2 ;;
    --no-compress) SKIP_COMPRESS="true"; shift ;;
    -h|--help)     usage; exit 0 ;;
    *)             err "Unknown option: $1"; usage; exit 1 ;;
  esac
done

if [[ $EUID -ne 0 ]]; then
  err "Script ini harus dijalankan sebagai root (gunakan sudo)."
  exit 1
fi

resolve_soc() {
  case "$BOARD" in
    x96-max-plus|h96-max-x3|generic) echo "s905x3" ;;
    hg680p|b860h)                    echo "s905x" ;;
    hg680-fj)                        echo "s905x2" ;;
    advan-at01-ax810)                echo "s905x4" ;;
    *)
      err "Board tidak dikenal: $BOARD (pilih: x96-max-plus, h96-max-x3, hg680p, b860h, hg680-fj, advan-at01-ax810, generic)"
      exit 1
      ;;
  esac
}

resolve_dtb() {
  if [[ -n "$CUSTOM_DTB" ]]; then
    echo "$CUSTOM_DTB"
    return
  fi
  case "$BOARD" in
    x96-max-plus)     echo "meson-sm1-x96-max-plus.dtb" ;;
    h96-max-x3)       echo "meson-sm1-h96-max-x3.dtb" ;;
    hg680p)           echo "meson-gxl-s905x-p212.dtb" ;;
    b860h)            echo "meson-gxl-s905x-b860h.dtb" ;;
    hg680-fj)         echo "meson-g12a-s905x2-hg680-fj.dtb" ;;
    advan-at01-ax810) echo "meson-sc2-s905x4-akari-ax810.dtb" ;;
    generic)          echo "meson-sm1-s905x3.dtb" ;;
    *)
      err "Board tidak dikenal: $BOARD"
      exit 1
      ;;
  esac
}

# Auto-detect ./6.6.164 if --custom-kernel not explicitly set
if [[ -z "$CUSTOM_KERNEL_DIR" && -d "$(pwd)/6.6.164" ]]; then
  CUSTOM_KERNEL_DIR="$(pwd)/6.6.164"
fi

TARGET_SOC="$(resolve_soc)"
TARGET_DTB="$(resolve_dtb)"
log "Target board : $BOARD"
log "Target SoC   : $TARGET_SOC"
log "Target DTB   : $TARGET_DTB"
if [[ -n "$CUSTOM_KERNEL_DIR" ]]; then
  log "Custom Kernel: $CUSTOM_KERNEL_DIR"
fi
log "Base OS      : Armbian Debian 13 (Trixie) ARM64"
log "Desktop      : CutefishOS Official APT (trixie-nightly)"

REQUIRED_CMDS=(curl jq losetup parted resize2fs e2fsck mount umount xz gzip)
for cmd in "${REQUIRED_CMDS[@]}"; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    err "Perintah '$cmd' tidak ditemukan. Install: sudo apt-get install -y curl jq parted e2fsprogs xz-utils gzip"
    exit 1
  fi
done

HOST_ARCH="$(uname -m)"
if [[ "$HOST_ARCH" != "aarch64" && "$HOST_ARCH" != "arm64" ]]; then
  if ! command -v qemu-aarch64-static >/dev/null 2>&1; then
    err "Host bukan ARM64 ($HOST_ARCH) dan qemu-aarch64-static tidak ditemukan."
    err "Install: sudo apt-get install -y qemu-user-static binfmt-support"
    exit 1
  fi
  log "Mode cross-chroot via qemu-aarch64-static (host: $HOST_ARCH)"
else
  log "Mode native ARM64 (host: $HOST_ARCH)"
fi

mkdir -p "$WORK_DIR" "$OUTPUT_DIR"
MNT_ROOT="$WORK_DIR/mnt_root"
MNT_BOOT="$WORK_DIR/mnt_boot"
LOOP_DEV=""

cleanup() {
  set +e
  log "Membersihkan mount dan loop device..."
  for mp in "$MNT_ROOT/dev/pts" "$MNT_ROOT/dev" "$MNT_ROOT/proc" "$MNT_ROOT/sys" "$MNT_ROOT/run" "$MNT_BOOT" "$MNT_ROOT"; do
    if mountpoint -q "$mp" 2>/dev/null; then
      umount -lf "$mp" 2>/dev/null || true
    fi
  done
  if [[ -n "$LOOP_DEV" && -b "$LOOP_DEV" ]]; then
    losetup -d "$LOOP_DEV" 2>/dev/null || true
  fi
}
trap cleanup EXIT

# ------------------------------------------------------------------------------
# Step 1: Download Armbian Debian 13 (Trixie) generic base image for TARGET_SOC
# ------------------------------------------------------------------------------
download_base_image() {
  local download_url=""

  if [[ "$TARGET_SOC" == "s905x4" ]]; then
    log "Mencari release terbaru Debian 13 (Trixie) S905X4 di devmfc/debian-on-amlogic..."
    local devmfc_api="https://api.github.com/repos/devmfc/debian-on-amlogic/releases?per_page=10"
    download_url="$(curl -fsSL "$devmfc_api" | jq -r '.[] | .assets[] | .browser_download_url' | grep -iE 'Debian-Trixie.*meson64.*\.img\.(xz|gz)$' | head -n 1 || true)"
    if [[ -z "$download_url" ]]; then
      err "Gagal menemukan aset Debian-Trixie di devmfc/debian-on-amlogic."
      exit 1
    fi
  else
    log "Mencari release terbaru Armbian Debian 13 (Trixie) ${TARGET_SOC} di $ARMBIAN_REPO..."
    local api_url="https://api.github.com/repos/${ARMBIAN_REPO}/releases?per_page=50"
    local all_urls
    all_urls="$(curl -fsSL "$api_url" | jq -r '.[] | .assets[] | .browser_download_url' | grep -iE 'trixie' | grep -iE '\.img\.(gz|xz)$' || true)"

    local soc_urls=""
    soc_urls="$(echo "$all_urls" | grep -iE "amlogic_${TARGET_SOC}_" || true)"
    if [[ -z "$soc_urls" ]]; then
      soc_urls="$(echo "$all_urls" | grep -iE "amlogic_${TARGET_SOC}" || true)"
    fi
    if [[ -z "$soc_urls" ]]; then
      soc_urls="$(echo "$all_urls" | grep -iE "${TARGET_SOC}" || true)"
    fi

    if [[ "$KERNEL_SERIES" != "any" && -n "$soc_urls" ]]; then
      download_url="$(echo "$soc_urls" | grep -E "_${KERNEL_SERIES}\." | head -n 1 || true)"
    fi
    if [[ -z "$download_url" ]]; then
      download_url="$(echo "$soc_urls" | head -n 1 || true)"
    fi

    if [[ -z "$download_url" ]]; then
      err "Gagal menemukan aset Armbian Debian 13 (Trixie) ${TARGET_SOC} di $ARMBIAN_REPO."
      warn "Aset Trixie yang tersedia di 50 release terakhir:"
      echo "$all_urls" | xargs -r -n1 basename | head -n 30 | sed 's/^/  - /' >&2
      err "Jika ${TARGET_SOC} tidak tersedia di release ophub, unduh base image lalu jalankan dengan --base-img <file>"
      exit 1
    fi
  fi

  local filename
  filename="$(basename "$download_url")"
  local dest="$WORK_DIR/$filename"
  if [[ ! -f "$dest" ]]; then
    log "Mengunduh: $filename"
    curl -fL --progress-bar -o "$dest" "$download_url"
  else
    log "Menggunakan cache base image: $dest"
  fi
  echo "$dest"
}

if [[ -n "$BASE_IMG_PATH" ]]; then
  BASE_ARCHIVE="$BASE_IMG_PATH"
elif [[ -n "$BASE_IMG_URL" ]]; then
  local_name="$(basename "${BASE_IMG_URL%%\?*}")"
  BASE_ARCHIVE="$WORK_DIR/$local_name"
  log "Mengunduh base image dari custom URL: $BASE_IMG_URL"
  curl -fL --progress-bar -o "$BASE_ARCHIVE" "$BASE_IMG_URL"
else
  BASE_ARCHIVE="$(download_base_image)"
fi

BUILD_DATE="$(date +%Y%m%d)"
KERNEL_TAG=""
if [[ -n "$CUSTOM_KERNEL_DIR" ]]; then
  k_boot="$(ls -1 "$CUSTOM_KERNEL_DIR"/boot-*.tar.gz 2>/dev/null | head -n 1 || true)"
  if [[ -n "$k_boot" ]]; then
    KERNEL_TAG="$(basename "$k_boot" .tar.gz | sed 's/^boot-//')-"
  fi
fi
OUT_IMG_NAME="CutefishOS-Debian13-${KERNEL_TAG}arm64-${TARGET_SOC}-${BOARD}-${BUILD_DATE}.img"
WORK_IMG="$WORK_DIR/$OUT_IMG_NAME"

log "Menyiapkan working image: $WORK_IMG"
case "$BASE_ARCHIVE" in
  *.img.gz) gzip -dc "$BASE_ARCHIVE" > "$WORK_IMG" ;;
  *.img.xz) xz -dc "$BASE_ARCHIVE" > "$WORK_IMG" ;;
  *.img)    cp -f "$BASE_ARCHIVE" "$WORK_IMG" ;;
  *)        err "Format base image tidak didukung: $BASE_ARCHIVE"; exit 1 ;;
esac

# ------------------------------------------------------------------------------
# Step 2: Expand rootfs partition
# ------------------------------------------------------------------------------
log "Menambah kapasitas image sebesar ${EXTRA_SPACE_MB}MB..."
dd if=/dev/zero bs=1M count="$EXTRA_SPACE_MB" >> "$WORK_IMG" status=progress

LOOP_DEV="$(losetup --find --show --partscan "$WORK_IMG")"
log "Loop device terpasang: $LOOP_DEV"

PART_BOOT="${LOOP_DEV}p1"
PART_ROOT="${LOOP_DEV}p2"

log "Memperluas partisi rootfs ($PART_ROOT)..."
parted -s "$LOOP_DEV" resizepart 2 100%
e2fsck -f -y "$PART_ROOT" || true
resize2fs "$PART_ROOT"

mkdir -p "$MNT_ROOT" "$MNT_BOOT"
mount "$PART_ROOT" "$MNT_ROOT"
mount "$PART_BOOT" "$MNT_BOOT"

# ------------------------------------------------------------------------------
# Step 2.5: Inject custom kernel (e.g. 6.6.164-anjay) if CUSTOM_KERNEL_DIR is set
# ------------------------------------------------------------------------------
inject_custom_kernel() {
  [[ -n "$CUSTOM_KERNEL_DIR" && -d "$CUSTOM_KERNEL_DIR" ]] || return 0

  local boot_tar dtb_tar mod_tar hdr_tar kver
  boot_tar="$(ls -1 "$CUSTOM_KERNEL_DIR"/boot-*.tar.gz 2>/dev/null | head -n 1 || true)"
  dtb_tar="$(ls -1 "$CUSTOM_KERNEL_DIR"/dtb-amlogic-*.tar.gz 2>/dev/null | head -n 1 || true)"
  mod_tar="$(ls -1 "$CUSTOM_KERNEL_DIR"/modules-*.tar.gz 2>/dev/null | head -n 1 || true)"
  hdr_tar="$(ls -1 "$CUSTOM_KERNEL_DIR"/header-*.tar.gz 2>/dev/null | head -n 1 || true)"

  if [[ -z "$boot_tar" || -z "$mod_tar" ]]; then
    warn "Folder custom kernel ($CUSTOM_KERNEL_DIR) tidak lengkap (butuh boot-*.tar.gz & modules-*.tar.gz), dilewati."
    return 0
  fi

  kver="$(basename "$boot_tar" .tar.gz | sed 's/^boot-//')"
  log "Menyuntikkan custom kernel: $kver"

  # 1. Boot files (zImage + uInitrd)
  local tmp_boot="$WORK_DIR/kboot"
  rm -rf "$tmp_boot" && mkdir -p "$tmp_boot"
  tar -xzf "$boot_tar" -C "$tmp_boot"
  rm -f "$MNT_BOOT"/vmlinuz-* "$MNT_BOOT"/uInitrd-* "$MNT_BOOT"/initrd.img-* "$MNT_BOOT"/config-* "$MNT_BOOT"/System.map-*
  cp -af "$tmp_boot"/* "$MNT_BOOT/"
  [[ -f "$MNT_BOOT/vmlinuz-${kver}" ]] && cp -f "$MNT_BOOT/vmlinuz-${kver}" "$MNT_BOOT/zImage"
  [[ -f "$MNT_BOOT/uInitrd-${kver}" ]] && cp -f "$MNT_BOOT/uInitrd-${kver}" "$MNT_BOOT/uInitrd"
  rm -rf "$tmp_boot"

  # 2. Amlogic DTBs
  if [[ -n "$dtb_tar" ]]; then
    log "Mengekstrak DTB Amlogic: $(basename "$dtb_tar")"
    mkdir -p "$MNT_BOOT/dtb/amlogic"
    tar -xzf "$dtb_tar" -C "$MNT_BOOT/dtb/amlogic"
  fi

  # 3. Kernel modules
  log "Mengekstrak modules: $(basename "$mod_tar")"
  rm -rf "$MNT_ROOT/lib/modules/"*
  mkdir -p "$MNT_ROOT/lib/modules"
  tar -xzf "$mod_tar" -C "$MNT_ROOT/lib/modules"

  # 4. Kernel headers (optional)
  if [[ -n "$hdr_tar" ]]; then
    log "Mengekstrak headers: $(basename "$hdr_tar")"
    mkdir -p "$MNT_ROOT/usr/src/linux-headers-${kver}"
    tar -xzf "$hdr_tar" -C "$MNT_ROOT/usr/src/linux-headers-${kver}"
    ln -sfn "/usr/src/linux-headers-${kver}" "$MNT_ROOT/lib/modules/${kver}/build"
  fi

  log "Custom kernel $kver berhasil dipasang!"
}

inject_custom_kernel

# ------------------------------------------------------------------------------
# Step 3: Configure DTB for target board (with safe fallback)
# ------------------------------------------------------------------------------
configure_dtb() {
  local chosen_dtb="$TARGET_DTB"
  if [[ ! -f "$MNT_BOOT/dtb/amlogic/${chosen_dtb}" ]]; then
    warn "DTB ${chosen_dtb} tidak ditemukan, mencari fallback yang cocok..."
    case "$BOARD" in
      b860h)
        [[ -f "$MNT_BOOT/dtb/amlogic/meson-gxl-s905x-p212.dtb" ]] && chosen_dtb="meson-gxl-s905x-p212.dtb"
        ;;
      hg680-fj)
        for cand in meson-g12a-hg680-fj.dtb meson-g12a-x96-max.dtb meson-g12a-u200.dtb; do
          if [[ -f "$MNT_BOOT/dtb/amlogic/${cand}" ]]; then
            chosen_dtb="$cand"
            break
          fi
        done
        ;;
      advan-at01-ax810)
        for cand in meson-sc2-s905x4-akari-ax810.dtb meson-sc2-s905x4-advan-at01.dtb meson-sc2-s905x4-ah212.dtb meson-sc2-s905x4-x96-x4.dtb; do
          if [[ -f "$MNT_BOOT/dtb/amlogic/${cand}" ]]; then
            chosen_dtb="$cand"
            break
          fi
        done
        if [[ ! -f "$MNT_BOOT/dtb/amlogic/${chosen_dtb}" ]]; then
          local first_sc2
          first_sc2="$(ls -1 "$MNT_BOOT/dtb/amlogic/"*sc2*.dtb "$MNT_BOOT/dtb/amlogic/"*s905x4*.dtb 2>/dev/null | head -n 1 || true)"
          [[ -n "$first_sc2" ]] && chosen_dtb="$(basename "$first_sc2")"
        fi
        ;;
    esac
  fi

  local dtb_rel="dtb/amlogic/${chosen_dtb}"
  if [[ -f "$MNT_BOOT/$dtb_rel" ]]; then
    log "DTB digunakan: $dtb_rel"
  else
    warn "DTB $dtb_rel tidak ditemukan di $MNT_BOOT/dtb/amlogic/."
    ls -1 "$MNT_BOOT/dtb/amlogic/"*.dtb 2>/dev/null | head -n 20 | sed 's/^/  - /' || true
  fi

  if [[ -f "$MNT_BOOT/uEnv.txt" ]]; then
    log "Mengupdate FDT di uEnv.txt -> /${dtb_rel}"
    if grep -q '^FDT=' "$MNT_BOOT/uEnv.txt"; then
      sed -i "s|^FDT=.*|FDT=/${dtb_rel}|g" "$MNT_BOOT/uEnv.txt"
    else
      echo "FDT=/${dtb_rel}" >> "$MNT_BOOT/uEnv.txt"
    fi
    # S905X (Mali-450 / GLES 2.0 only): blacklist lima & use 720p for 2.25x faster llvmpipe rendering
    if [[ "$TARGET_SOC" == "s905x" ]]; then
      log "Optimasi S905X: menambahkan module_blacklist=lima & resolusi 1280x720@60e di uEnv.txt"
      grep -q "module_blacklist=lima" "$MNT_BOOT/uEnv.txt" || \
        sed -i "s|^APPEND=|APPEND=module_blacklist=lima |" "$MNT_BOOT/uEnv.txt"
      sed -i "s|video=HDMI-A-1:1920x1080@60e|video=HDMI-A-1:1280x720@60e|g" "$MNT_BOOT/uEnv.txt"
    fi
  fi

  if [[ -f "$MNT_BOOT/extlinux/extlinux.conf" ]]; then
    log "Mengupdate FDT di extlinux.conf -> /${dtb_rel}"
    sed -i "s|^\s*FDT .*|  FDT /${dtb_rel}|g" "$MNT_BOOT/extlinux/extlinux.conf"
  fi
}

configure_dtb

# ------------------------------------------------------------------------------
# Step 4: Install CutefishOS from official Debian 13 (Trixie) APT repo
# ------------------------------------------------------------------------------
if [[ "$HOST_ARCH" != "aarch64" && "$HOST_ARCH" != "arm64" ]]; then
  cp "$(command -v qemu-aarch64-static)" "$MNT_ROOT/usr/bin/"
fi

RESOLV_SYMLINK=""
if [[ -L "$MNT_ROOT/etc/resolv.conf" ]]; then
  RESOLV_SYMLINK="$(readlink "$MNT_ROOT/etc/resolv.conf")"
  rm -f "$MNT_ROOT/etc/resolv.conf"
fi
cp -L /etc/resolv.conf "$MNT_ROOT/etc/resolv.conf"
mount --bind /dev     "$MNT_ROOT/dev"
mount --bind /dev/pts "$MNT_ROOT/dev/pts"
mount -t proc proc    "$MNT_ROOT/proc"
mount -t sysfs sysfs  "$MNT_ROOT/sys"

cat > "$MNT_ROOT/tmp/install-cutefish-debian.sh" <<'CHROOT_EOF'
#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

echo "[CHROOT] Menyiapkan prerequisites & keyrings..."
apt-get update
apt-get install -y --no-install-recommends curl ca-certificates gnupg

echo "[CHROOT] Menambahkan repository resmi CutefishOS (trixie-nightly)..."
install -d -m 0755 /etc/apt/keyrings
curl -fsSLo /etc/apt/keyrings/cutefish.asc https://download.cutefish.org/debian/cutefish.asc
chmod 0644 /etc/apt/keyrings/cutefish.asc
echo "deb [signed-by=/etc/apt/keyrings/cutefish.asc] https://download.cutefish.org/debian trixie-nightly main" \
  > /etc/apt/sources.list.d/cutefish.list

echo "[CHROOT] Menginstall cutefish-desktop & komponen grafis/audio..."
apt-get update
apt-get install -y \
  cutefish-desktop \
  network-manager \
  mesa-vulkan-drivers libgl1-mesa-dri \
  pipewire pipewire-pulse wireplumber \
  fonts-noto fonts-noto-color-emoji \
  xwayland zram-tools

# Enable display manager & services (use systemd-logind, do NOT enable seatd as it conflicts with cutefish-dm VT switch)
systemctl enable NetworkManager || true
if [[ -f /usr/lib/systemd/system/cutefish-dm.service || -f /etc/systemd/system/cutefish-dm.service ]]; then
  systemctl enable cutefish-dm.service || true
fi
systemctl set-default graphical.target || true

# ------------------------------------------------------------------------------
# Optimasi performa untuk STB ARM64 (RAM 2GB-4GB)
# ------------------------------------------------------------------------------
echo "[CHROOT] Menerapkan optimasi ZRAM, sysctl, dan matikan service berat..."
cat > /etc/default/zramswap <<'ZRAM_EOF'
ALGO=lz4
PERCENT=50
PRIORITY=100
ZRAM_EOF
systemctl enable zramswap || true

cat > /etc/sysctl.d/99-stb-cutefish.conf <<'SYSCTL_EOF'
vm.swappiness=100
vm.vfs_cache_pressure=50
vm.dirty_background_ratio=5
vm.dirty_ratio=10
SYSCTL_EOF

# Disable unnecessary background timers/services to save RAM & CPU
systemctl disable apt-daily.timer apt-daily-upgrade.timer man-db.timer ModemManager.service 2>/dev/null || true

# Clean apt cache
apt-get autoremove -y
apt-get clean
rm -rf /var/lib/apt/lists/*
CHROOT_EOF

chmod +x "$MNT_ROOT/tmp/install-cutefish-debian.sh"
log "Memulai instalasi CutefishOS dari APT resmi di dalam chroot..."
chroot "$MNT_ROOT" /tmp/install-cutefish-debian.sh

# Blacklist buggy UART Bluetooth ONLY on HG680P
if [[ "$BOARD" == "hg680p" ]]; then
  log "Khusus HG680P: menonaktifkan Bluetooth UART (blacklist-amlogic-bt.conf)"
  cat > "$MNT_ROOT/etc/modprobe.d/blacklist-amlogic-bt.conf" <<'BT_EOF'
blacklist hci_uart
blacklist btbcm
blacklist btintel
blacklist btrtl
BT_EOF
fi

rm -f "$MNT_ROOT/tmp/install-cutefish-debian.sh"
if [[ -n "$RESOLV_SYMLINK" ]]; then
  rm -f "$MNT_ROOT/etc/resolv.conf"
  ln -s "$RESOLV_SYMLINK" "$MNT_ROOT/etc/resolv.conf"
fi
if [[ "$HOST_ARCH" != "aarch64" && "$HOST_ARCH" != "arm64" ]]; then
  rm -f "$MNT_ROOT/usr/bin/qemu-aarch64-static"
fi

# ------------------------------------------------------------------------------
# Step 5: Finalize and compress bootable image
# ------------------------------------------------------------------------------
sync
cleanup
trap - EXIT

FINAL_IMG="$OUTPUT_DIR/$OUT_IMG_NAME"
mv -f "$WORK_IMG" "$FINAL_IMG"

if [[ "$SKIP_COMPRESS" != "true" ]]; then
  log "Mengompres image ke .xz..."
  xz -T0 -6 -f "$FINAL_IMG"
  log "SELESAI! File bootable siap flash: ${FINAL_IMG}.xz"
else
  log "SELESAI! File bootable siap flash: ${FINAL_IMG}"
fi
