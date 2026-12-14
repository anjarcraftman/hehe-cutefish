#!/usr/bin/env bash
# ==============================================================================
# CutefishOS Bootable Image Builder for Amlogic S905X3 (X96 Max+ & H96 Max X3)
# Base: Armbian Ubuntu 24.04 LTS (Noble) ARM64 from ophub/amlogic-s9xxx-armbian
# Desktop: https://github.com/cutefishos/cutefish
# ==============================================================================
set -euo pipefail

# Defaults
BOARD="x96-max-plus"          # x96-max-plus | h96-max-x3 | generic
CUSTOM_DTB=""
BASE_IMG_PATH=""
OUTPUT_DIR="$(pwd)/output"
WORK_DIR="$(pwd)/work"
EXTRA_SPACE_MB=8192           # Extra space added to rootfs for compiling & apps
ARMBIAN_REPO="ophub/amlogic-s9xxx-armbian"
CUTEFISH_ORG="https://github.com/cutefishos"
KEEP_SOURCE="false"
SKIP_COMPRESS="false"

# Cutefish repositories in dependency build order
CUTEFISH_CORE_REPOS=(
  "cutefish-toolkit"
  "cutefish-framework"
  "icons"
  "cutefish-core"
  "cutefish-dm"
  "cutefish-compositor"
  "wallpapers"
)

APP_REPOS=(
  "qt-plugins"
  "filemanager"
  "terminal"
  "xdg-desktop-portal-cutefish"
  "settings"
  "system-monitor"
  "text-editor"
  "video-player"
  "calendar"
  "calculator"
  "preview"
)

REPOS=("${CORE_REPOS[@]}" "${APP_REPOS[@]}")

usage() {
  cat <<EOF
Usage: sudo $0 [OPTIONS]

Options:
  --board <name>        Target board: x96-max-plus (default), h96-max-x3, or generic
  --dtb <filename>      Override DTB filename (e.g. meson-sm1-x96-max-plus-100m.dtb)
  --base-img <path>     Use a local Armbian .img or .img.gz/.img.xz instead of downloading
  --output-dir <dir>    Directory for final bootable image (default: ./output)
  --extra-mb <MB>       Extra rootfs space in MB (default: 4096)
  --keep-source         Keep /opt/cutefish-src inside the image after building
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
    --dtb)         CUSTOM_DTB="$2"; shift 2 ;;
    --base-img)    BASE_IMG_PATH="$2"; shift 2 ;;
    --output-dir)  OUTPUT_DIR="$2"; shift 2 ;;
    --extra-mb)    EXTRA_SPACE_MB="$2"; shift 2 ;;
    --keep-source) KEEP_SOURCE="true"; shift ;;
    --no-compress) SKIP_COMPRESS="true"; shift ;;
    -h|--help)     usage; exit 0 ;;
    *)             err "Unknown option: $1"; usage; exit 1 ;;
  esac
done

if [[ $EUID -ne 0 ]]; then
  err "Script ini harus dijalankan sebagai root (gunakan sudo)."
  exit 1
fi

# Resolve default DTB for selected board
resolve_dtb() {
  if [[ -n "$CUSTOM_DTB" ]]; then
    echo "$CUSTOM_DTB"
    return
  fi
  case "$BOARD" in
    x96-max-plus)
      # Default Gigabit LAN; untuk varian LAN 100M gunakan --dtb meson-sm1-x96-max-plus-100m.dtb
      echo "meson-sm1-x96-max-plus.dtb"
      ;;
    h96-max-x3)
      echo "meson-sm1-h96-max-x3.dtb"
      ;;
    generic)
      echo "meson-sm1-s905x3.dtb"
      ;;
    *)
      err "Board tidak dikenal: $BOARD (pilih: x96-max-plus, h96-max-x3, generic)"
      exit 1
      ;;
  esac
}

TARGET_DTB="$(resolve_dtb)"
log "Target board : $BOARD"
log "Target DTB   : $TARGET_DTB"
log "Base OS      : Armbian Ubuntu 24.04 LTS (Noble) ARM64"

# Check required host tools
REQUIRED_CMDS=(curl jq losetup parted resize2fs e2fsck mount umount xz gzip)
for cmd in "${REQUIRED_CMDS[@]}"; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    err "Perintah '$cmd' tidak ditemukan. Install dulu: sudo apt-get install -y curl jq parted e2fsprogs xz-utils gzip qemu-user-static binfmt-support"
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
# Step 1: Download or locate Armbian Ubuntu 24.04 LTS (Noble) S905X3 base image
# ------------------------------------------------------------------------------
download_base_image() {
  log "Mencari release terbaru Armbian Ubuntu 24.04 LTS (Noble) S905X3 di $ARMBIAN_REPO..."
  local api_url="https://api.github.com/repos/${ARMBIAN_REPO}/releases?per_page=15"
  local download_url=""

  download_url="$(curl -fsSL "$api_url" | jq -r '
    .[] | .assets[] | .browser_download_url
  ' | grep -iE 'amlogic_s905x3_' | grep -iE 'noble|24\.04' | grep -iE '\.img\.(gz|xz)$' | head -n 1 || true)"

  if [[ -z "$download_url" ]]; then
    err "Gagal menemukan aset Armbian Ubuntu 24.04 LTS (Noble) S905X3 secara otomatis."
    err "Silakan unduh manual dari https://github.com/${ARMBIAN_REPO}/releases lalu jalankan dengan --base-img <file>"
    exit 1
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

if [[ -z "$BASE_IMG_PATH" ]]; then
  BASE_ARCHIVE="$(download_base_image)"
else
  BASE_ARCHIVE="$BASE_IMG_PATH"
fi

BUILD_DATE="$(date +%Y%m%d)"
OUT_IMG_NAME="CutefishOS-Ubuntu24.04-arm64-s905x3-${BOARD}-${BUILD_DATE}.img"
WORK_IMG="$WORK_DIR/$OUT_IMG_NAME"

log "Menyiapkan working image: $WORK_IMG"
case "$BASE_ARCHIVE" in
  *.img.gz) gzip -dc "$BASE_ARCHIVE" > "$WORK_IMG" ;;
  *.img.xz) xz -dc "$BASE_ARCHIVE" > "$WORK_IMG" ;;
  *.img)    cp -f "$BASE_ARCHIVE" "$WORK_IMG" ;;
  *)        err "Format base image tidak didukung: $BASE_ARCHIVE"; exit 1 ;;
esac

# ------------------------------------------------------------------------------
# Step 2: Expand rootfs partition so there is room to compile & install Cutefish
# ------------------------------------------------------------------------------
log "Menambah kapasitas image sebesar ${EXTRA_SPACE_MB}MB..."
dd if=/dev/zero bs=1M count="$EXTRA_SPACE_MB" >> "$WORK_IMG" status=progress

LOOP_DEV="$(losetup --find --show --partscan "$WORK_IMG")"
log "Loop device terpasang: $LOOP_DEV"

# Armbian S905X3 layout: p1 = BOOT (FAT32), p2 = ROOTFS (ext4)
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
# Step 3: Configure DTB in uEnv.txt / extlinux.conf for X96 Max+ / H96 Max X3
# ------------------------------------------------------------------------------
configure_dtb() {
  local dtb_rel="dtb/amlogic/${TARGET_DTB}"
  if [[ -f "$MNT_BOOT/$dtb_rel" ]]; then
    log "DTB ditemukan di boot partition: $dtb_rel"
  else
    warn "DTB $dtb_rel tidak persis ditemukan di $MNT_BOOT/dtb/amlogic/."
    warn "Daftar DTB S905X3 yang tersedia:"
    ls -1 "$MNT_BOOT/dtb/amlogic/"*sm1* 2>/dev/null | sed 's/^/  - /' || true
  fi

  if [[ -f "$MNT_BOOT/uEnv.txt" ]]; then
    log "Mengupdate FDT di uEnv.txt -> /${dtb_rel}"
    if grep -q '^FDT=' "$MNT_BOOT/uEnv.txt"; then
      sed -i "s|^FDT=.*|FDT=/${dtb_rel}|g" "$MNT_BOOT/uEnv.txt"
    else
      echo "FDT=/${dtb_rel}" >> "$MNT_BOOT/uEnv.txt"
    fi
  fi

  if [[ -f "$MNT_BOOT/extlinux/extlinux.conf" ]]; then
    log "Mengupdate FDT di extlinux.conf -> /${dtb_rel}"
    sed -i "s|^\s*FDT .*|  FDT /${dtb_rel}|g" "$MNT_BOOT/extlinux/extlinux.conf"
  fi
}

configure_dtb

# ------------------------------------------------------------------------------
# Step 4: Prepare chroot and build CutefishOS inside Ubuntu 24.04 LTS ARM64 rootfs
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

cat > "$MNT_ROOT/tmp/install-cutefish.sh" <<'CHROOT_EOF'
#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
CUTEFISH_ORG="https://github.com/cutefishos"
SRC_DIR="/opt/cutefish-src"
BUILD_DIR="/opt/cutefish-build"
JOBS="$(nproc)"

echo "[CHROOT] Updating apt & installing build dependencies for Ubuntu 24.04 LTS (Noble)..."
apt-get update
apt-get install -y --no-install-recommends \
  git ca-certificates curl wget unzip pkg-config cmake ninja-build meson build-essential \
  libffi-dev libexpat1-dev libxml2-dev zlib1g-dev \
  clang lld python3 python3-pip \
  wayland-protocols libwayland-dev libdrm-dev libgbm-dev \
  libegl-dev libgles2-mesa-dev libgl1-mesa-dev libvulkan-dev mesa-vulkan-drivers \
  libinput-dev libxkbcommon-dev libpixman-1-dev libseat-dev libudev-dev \
  libdbus-1-dev libpolkit-gobject-1-dev libpam0g-dev libsystemd-dev \
  libfontconfig1-dev libfreetype-dev libharfbuzz-dev libicu-dev \
  libpng-dev libjpeg-dev libwebp-dev libtiff-dev libheif-dev libgif-dev libjxl-dev libavif-dev \
  libexif-dev libcurl4-openssl-dev libssl-dev libsqlite3-dev libarchive-dev \
  libsecret-1-dev libupower-glib-dev libasound2-dev \
  libavcodec-dev libavformat-dev libavutil-dev libswscale-dev libswresample-dev \
  libevdev-dev libmtdev-dev libcairo2-dev libpango1.0-dev \
  libpulse-dev libpipewire-0.3-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
  libnm-dev network-manager \
  qt6-base-dev qt6-declarative-dev qt6-wayland-dev qt6-svg-dev \
  qtbase5-dev qtdeclarative5-dev qttools5-dev libqt5svg5-dev \
  xwayland seatd dbus-x11 fonts-noto fonts-noto-color-emoji \
  pipewire pipewire-pulse wireplumber pavucontrol

# Install wlroots dev package (unversioned or versioned)
WLROOTS_PKG="$(apt-cache search '^libwlroots(-.*)?-dev$' | awk '{print $1}' | sort -V | tail -n 1 || true)"
if [[ -n "$WLROOTS_PKG" ]]; then
  echo "[CHROOT] Installing $WLROOTS_PKG..."
  apt-get install -y --no-install-recommends "$WLROOTS_PKG"
fi

mkdir -p "$SRC_DIR" "$BUILD_DIR"
cd "$SRC_DIR"

CORE_REPOS=(
  "cutefish-toolkit"
  "cutefish-framework"
  "icons"
  "cutefish-core"
  "cutefish-dm"
  "cutefish-compositor"
  "wallpapers"
)

APP_REPOS=(
  "qt-plugins"
  "filemanager"
  "terminal"
  "xdg-desktop-portal-cutefish"
  "settings"
  "system-monitor"
  "text-editor"
  "video-player"
  "calendar"
  "calculator"
  "preview"
)

REPOS=("${CORE_REPOS[@]}" "${APP_REPOS[@]}")

echo "[CHROOT] Cloning Cutefish repositories..."
for repo in "${REPOS[@]}"; do
  if [[ ! -d "$SRC_DIR/$repo" ]]; then
    git clone --depth 1 "${CUTEFISH_ORG}/${repo}.git" "$SRC_DIR/$repo" || \
      echo "[WARN] Repo $repo tidak tersedia/gagal clone, dilewati."
  fi
done

# Fetch bundled third-party dependencies (Skia / PDFium) if scripts exist
if [[ -x "$SRC_DIR/cutefish-toolkit/scripts/fetch-skia.sh" ]]; then
  echo "[CHROOT] Fetching Skia for ARM64..."
  (cd "$SRC_DIR/cutefish-toolkit" && ./scripts/fetch-skia.sh) || true
fi
if [[ -x "$SRC_DIR/cutefish-framework/scripts/fetch-pdfium.sh" ]]; then
  echo "[CHROOT] Fetching PDFium for ARM64..."
  (cd "$SRC_DIR/cutefish-framework" && ./scripts/fetch-pdfium.sh) || true
fi

# Build wayland 1.23.1 & wayland-protocols 1.41 (Ubuntu 24.04 ships 1.22.0, Cutefish requires >= 1.23 & protocols >= 1.39)
echo "[CHROOT] Building wayland 1.23.1 & wayland-protocols 1.41..."
mkdir -p /tmp/wayland-build && cd /tmp/wayland-build
curl -fsSL https://gitlab.freedesktop.org/wayland/wayland/-/releases/1.23.1/downloads/wayland-1.23.1.tar.xz | tar -xJ
meson setup wayland-1.23.1/build wayland-1.23.1 --prefix=/usr -Ddocumentation=false -Dtests=false
ninja -C wayland-1.23.1/build install
curl -fsSL https://gitlab.freedesktop.org/wayland/wayland-protocols/-/releases/1.41/downloads/wayland-protocols-1.41.tar.xz | tar -xJ
meson setup wayland-protocols-1.41/build wayland-protocols-1.41 --prefix=/usr -Dtests=false
ninja -C wayland-protocols-1.41/build install
ldconfig
rm -rf /tmp/wayland-build
cd "$SRC_DIR"

build_repo() {
  local repo="$1"
  [[ -d "$SRC_DIR/$repo" && -f "$SRC_DIR/$repo/CMakeLists.txt" ]] || return 0
  echo "[CHROOT] === Building $repo ==="
  cmake -S "$SRC_DIR/$repo" -B "$BUILD_DIR/$repo" \
    -G Ninja \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_TESTING=OFF
  cmake --build "$BUILD_DIR/$repo" --parallel "$JOBS"
  cmake --install "$BUILD_DIR/$repo"
  ldconfig
  rm -rf "$BUILD_DIR/$repo"
}

echo "[CHROOT] Building & installing Cutefish CORE stack..."
for repo in "${CORE_REPOS[@]}"; do
  build_repo "$repo"
done

echo "[CHROOT] Building & installing Cutefish APPS (non-fatal if optional app fails)..."
FAILED_APPS=()
for repo in "${APP_REPOS[@]}"; do
  if ! build_repo "$repo"; then
    echo "[WARN] Optional app '$repo' gagal di-build, dilewati."
    FAILED_APPS+=("$repo")
  fi
done
if [[ ${#FAILED_APPS[@]} -gt 0 ]]; then
  echo "[WARN] Daftar aplikasi opsional yang dilewati: ${FAILED_APPS[*]}"
fi

# Enable display manager & seatd
systemctl enable seatd || true
if [[ -f /usr/lib/systemd/system/cutefish-dm.service || -f /etc/systemd/system/cutefish-dm.service ]]; then
  systemctl enable cutefish-dm.service || true
fi
systemctl set-default graphical.target || true

# Clean apt cache
apt-get clean
rm -rf /var/lib/apt/lists/*
rm -rf "$BUILD_DIR"
CHROOT_EOF

chmod +x "$MNT_ROOT/tmp/install-cutefish.sh"
log "Memulai instalasi & kompilasi CutefishOS di dalam chroot..."
chroot "$MNT_ROOT" /tmp/install-cutefish.sh

rm -f "$MNT_ROOT/tmp/install-cutefish.sh"
if [[ -n "$RESOLV_SYMLINK" ]]; then
  rm -f "$MNT_ROOT/etc/resolv.conf"
  ln -s "$RESOLV_SYMLINK" "$MNT_ROOT/etc/resolv.conf"
fi
if [[ "$KEEP_SOURCE" != "true" ]]; then
  rm -rf "$MNT_ROOT/opt/cutefish-src"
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
  log "Mengompres image ke .xz (ini memakan waktu beberapa menit)..."
  xz -T0 -6 -f "$FINAL_IMG"
  log "SELESAI! File bootable siap flash: ${FINAL_IMG}.xz"
else
  log "SELESAI! File bootable siap flash: ${FINAL_IMG}"
fi
