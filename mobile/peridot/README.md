# ShouArch Mobile on Xiaomi Poco F6 (`xiaomi-peridot`)

> **Status: EXPERIMENTAL / WIP**
> - **Mainline Linux / postmarketOS** on `xiaomi-peridot` (Snapdragon 8s Gen 3 / `SM8635` / `palawan`) is currently **not booting** on the [postmarketOS wiki](https://wiki.postmarketos.org/wiki/Xiaomi_POCO_F6_/_Redmi_Turbo_3_(xiaomi-peridot)).
> - **Ubuntu Touch / UBports**: No official or public working Halium port exists for `peridot` yet.
> - Because your Poco F6 (12 GB RAM / 512 GB UFS 4.0) is **brand new with a locked bootloader**, follow the safety steps below carefully. **Never `fastboot flash` an untested boot image.**

---

## 1. Hardware Summary
| Spec | Value |
| --- | --- |
| Models | `24069PC21G` (Global), `24069PC21I` (India), `24069PC21C` (China / Redmi Turbo 3) |
| SoC / GPU | Snapdragon 8s Gen 3 (`SM8635` / `palawan`) / Adreno 735 |
| RAM / Storage | 12 GB LPDDR5X / 512 GB UFS 4.0 |
| Display | 6.67" AMOLED, `1220×2712` @ 120 Hz (446 PPI) |
| Partitions | A/B, dynamic (`super`) |
| Key images | `boot` (96M), `init_boot` (8M), `vendor_boot` (96M), `dtbo` (24M), `recovery` (100M), `vbmeta` (64K), `vbmeta_system` (64K) |
| Stock Kernel | Android 14 GKI 6.1 (`MiCode/Xiaomi_Kernel_OpenSource`, branch `peridot-u-oss`) |

---

## 2. Unlock Bootloader (UBL) on HyperOS
> **Warning:** Unlocking the bootloader **factory resets all data** on the phone and may affect warranty/banking apps (Play Integrity).

1. Complete initial setup and insert a SIM card with mobile data enabled.
2. Create/sign in to a Xiaomi Account and request bootloader unlock permission in the **Xiaomi Community** app (daily quota applies; set region to Global if using `24069PC21G`).
3. Enable **Developer options** (tap *OS version* 7×).
4. In Developer options: enable **OEM unlocking**, **USB debugging**, and open **Mi Unlock status** → turn off Wi-Fi, keep Mobile Data on → tap **Add account and device**.
5. Power off the phone, hold **Volume Down + Power** to enter `FASTBOOT`.
6. Run Xiaomi's **Mi Unlock Tool** on a PC. If it shows a waiting timer (commonly 72 hours), wait without re-binding or logging out, then unlock again.

---

## 3. Mandatory Backup Before Flashing Anything
After unlocking and before modifying any partition, download the **exact matching stock HyperOS Fastboot ROM** for your region (`peridot_global` / `peridot_in` / `peridot`) so you can always recover via `fastboot`.

If rooted with Magisk/KernelSU, also back up your active slot's partitions:
```bash
adb shell su -c '
mkdir -p /sdcard/peridot-backup
SLOT=$(getprop ro.boot.slot_suffix)
for p in boot init_boot vendor_boot dtbo vbmeta vbmeta_system recovery; do
    dd if=/dev/block/by-name/${p}${SLOT} of=/sdcard/peridot-backup/${p}${SLOT}.img bs=4M
done
'
adb pull /sdcard/peridot-backup/ ./peridot-backup/
```

---

## 4. Build ShouArch Mobile (`aarch64`) on a Linux PC
Requires `curl`, `tar`, `qemu-user-static` (on x86_64 hosts), `e2fsprogs` (`mkfs.ext4`), and root/`sudo`:

```bash
# Optional: set a strong password and embed your SSH public key
export SHOU_PASSWORD="your-strong-password"
export SHOU_SSH_PUBKEY="$HOME/.ssh/id_ed25519.pub"

# Build rootfs tarball + 8GB ext4 OS image
./build-mobile.sh --device peridot --image 8
```

Outputs:
- `ShouArch-Mobile-1.0-peridot-aarch64.tar.gz`
- `ShouArch-Mobile-1.0-peridot-aarch64.img` (8 GB ext4 image, label `SHOUARCH`)

---

## 5. Path A (Working Today After UBL + Root): Full ShouArch OS Chroot
Runs ShouArch Mobile directly on your Poco F6's working Android kernel — full 12 GB RAM, 512 GB UFS 4.0, Wi-Fi, 5G, audio, GPU, battery, and 120 Hz screen with minimal brick risk.

1. Root HyperOS with **Magisk** or **KernelSU** (patch `init_boot.img` from your matching stock ROM and flash `init_boot`).
2. Push the image and launcher script to the phone:
   ```bash
   adb push ShouArch-Mobile-1.0-peridot-aarch64.img /data/local/shouarch.img
   adb push scripts/shouarch-mobile-boot.sh /data/local/shouarch-mobile-boot.sh
   adb shell su -c 'chmod +x /data/local/shouarch-mobile-boot.sh'
   ```
3. Launch ShouArch Mobile:
   ```bash
   # CLI shell as user `shou`
   adb shell su -c 'sh /data/local/shouarch-mobile-boot.sh start'

   # Headless Hyprland + VNC on 127.0.0.1:5900 (connect with a VNC viewer app on Android)
   adb shell su -c 'sh /data/local/shouarch-mobile-boot.sh vnc'

   # Clean unmount
   adb shell su -c 'sh /data/local/shouarch-mobile-boot.sh stop'
   ```

*(With Termux:X11 or a Bluetooth keyboard/USB-C hub, you can also run `Hyprland` using `/etc/configs/hyprland-mobile.conf` tuned for `1220×2712 @ 120Hz`.)*

---

## 6. Path B (Experimental Bring-Up): Native Halium-14 / Standalone OS Port
> **For kernel/ROM developers only.** This path is **not yet tested on physical `peridot` hardware**.

To boot ShouArch Mobile directly (Ubuntu Touch / Halium-14 style) using `peridot`'s GKI 6.1 kernel:

1. **Clone Xiaomi's kernel source**:
   ```bash
   git clone --depth=1 -b peridot-u-oss https://github.com/MiCode/Xiaomi_Kernel_OpenSource.git kernel-peridot
   ```
2. **Merge the Halium/systemd fragment**:
   Merge [halium-kernel.config](halium-kernel.config) into your `peridot` GKI defconfig and validate it with Halium's `check-kernel-config` tool.
   > **Note on GKI KMI:** Because `peridot` uses Android 14 GKI 6.1 with frozen KMI vendor modules in `vendor_dlkm`, changing core structs/ABI requires rebuilding vendor modules or keeping changes KMI-safe.
3. **Package `halium-boot` + test with `fastboot boot` ONLY**:
   - Pack the compiled kernel + Halium initramfs (referencing `deviceinfo` partition/header layout) matching Android 14 `boot` / `init_boot` / `vendor_boot` split.
   - **Test in RAM first:**
     ```bash
     fastboot boot halium-boot-peridot.img
     ```
   - Never run `fastboot flash` until USB RNDIS/telnet/SSH comes up reliably and you can mount `ShouArch-Mobile-1.0-peridot-aarch64.img` from `/data/linux/rootfs.img`.
4. **Debugging failed boots**:
   If it reboots back to Android/recovery, capture kernel logs via `adb shell su -c 'cat /sys/fs/pstore/console-ramoops-0'`.

---

## 7. Recovery If Anything Goes Wrong
- Hold **Volume Down + Power** to re-enter `FASTBOOT`.
- Re-flash stock `boot`, `init_boot`, `vendor_boot`, and `dtbo` from your backup or official HyperOS Fastboot ROM (`flash_all.sh` / MiFlash — **never** select "clean all and lock" unless you are 100% back on pure stock ROM for your exact region!).
