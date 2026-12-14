# CutefishOS Builder untuk Amlogic S905X3 (X96 Max+ & H96 Max X3)

Builder otomatis untuk membuat file image bootable (`.img.xz`) **CutefishOS** berbasis **Armbian Ubuntu 24.04 LTS (Noble) ARM64** untuk STB **X96 Max+** dan **H96 Max X3**.

## Cara 1: Build Otomatis via GitHub Actions (Direkomendasikan untuk Windows)

1. Push folder ini ke repository GitHub kamu.
2. Buka tab **Actions** → pilih **Build CutefishOS S905X3 (Ubuntu 24.04 LTS ARM64)** → klik **Run workflow**.
3. Pilih target board: `both` (membuat image untuk X96 Max+ dan H96 Max X3 sekaligus), `x96-max-plus`, atau `h96-max-x3`.
4. Setelah selesai, unduh file `.img.xz` dari bagian **Artifacts**.

## Cara 2: Build Lokal di Linux / WSL2

```bash
sudo apt-get update
sudo apt-get install -y curl jq parted e2fsprogs xz-utils gzip qemu-user-static binfmt-support

chmod +x build-s905x3-cutefish.sh

# Untuk X96 Max+ (Gigabit LAN)
sudo ./build-s905x3-cutefish.sh --board x96-max-plus

# Untuk X96 Max+ (varian 100M LAN)
sudo ./build-s905x3-cutefish.sh --board x96-max-plus --dtb meson-sm1-x96-max-plus-100m.dtb

# Untuk H96 Max X3
sudo ./build-s905x3-cutefish.sh --board h96-max-x3
```

## Cara Flash & Boot ke STB S905X3

1. Flash file `.img.xz` ke MicroSD atau USB Flashdisk menggunakan **BalenaEtcher** atau **Rufus**.
2. Masukkan MicroSD/USB ke STB (port USB 2.0/3.0).
3. **Boot pertama kali**: tekan dan tahan tombol reset di dalam lubang AV menggunakan tusuk gigi, colokkan adaptor listrik, tahan ~5 detik lalu lepas.
4. Login default Armbian: `root` / `1234` (lalu ikuti setup awal).
5. Jika ingin mengganti DTB tanpa rebuild, cukup edit file `uEnv.txt` di partisi `BOOT` (FAT32) pada baris `FDT=/dtb/amlogic/...`.
