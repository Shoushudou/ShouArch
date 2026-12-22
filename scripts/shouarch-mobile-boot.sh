#!/system/bin/sh

# ShouArch Mobile Rooted Android Chroot Launcher
# Usage (as root on Android via Magisk/KernelSU or adb shell su):
#   sh shouarch-mobile-boot.sh start [img_or_dir]
#   sh shouarch-mobile-boot.sh shell [img_or_dir]
#   sh shouarch-mobile-boot.sh vnc   [img_or_dir]
#   sh shouarch-mobile-boot.sh stop  [img_or_dir]

set -e

ACTION="${1:-start}"
SOURCE="${2:-/data/local/shouarch.img}"
MNT="/data/local/shouarch-mnt"

if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Run this script as root (su)."
    exit 1
fi

is_mounted() {
    grep -q " $1 " /proc/mounts 2>/dev/null
}

mount_rootfs() {
    mkdir -p "$MNT"
    if [ -f "$SOURCE" ]; then
        if ! is_mounted "$MNT"; then
            echo "[*] Mounting ext4 image $SOURCE -> $MNT..."
            mount -o loop,rw,noatime "$SOURCE" "$MNT"
        fi
    elif [ -d "$SOURCE" ]; then
        MNT="$SOURCE"
    else
        echo "[ERROR] RootFS image or directory not found: $SOURCE"
        exit 1
    fi

    mkdir -p "$MNT/proc" "$MNT/sys" "$MNT/dev" "$MNT/dev/pts" "$MNT/dev/shm" "$MNT/sdcard"

    is_mounted "$MNT/proc"    || mount -t proc proc "$MNT/proc"
    is_mounted "$MNT/sys"     || mount -t sysfs sysfs "$MNT/sys"
    is_mounted "$MNT/dev"     || mount -o bind /dev "$MNT/dev"
    is_mounted "$MNT/dev/pts" || mount -t devpts devpts "$MNT/dev/pts"
    is_mounted "$MNT/dev/shm" || mount -t tmpfs -o size=256M tmpfs "$MNT/dev/shm"
    if [ -d /sdcard ] && ! is_mounted "$MNT/sdcard"; then
        mount -o bind /sdcard "$MNT/sdcard" 2>/dev/null || true
    fi

    # DNS fallback (works even without systemd-resolved inside chroot)
    cat > "$MNT/etc/resolv.conf" << 'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
}

umount_rootfs() {
    if [ -d "$SOURCE" ]; then
        MNT="$SOURCE"
    fi
    for sub in "$MNT/sdcard" "$MNT/dev/shm" "$MNT/dev/pts" "$MNT/dev" "$MNT/sys" "$MNT/proc"; do
        if is_mounted "$sub"; then
            umount -l "$sub" 2>/dev/null || true
        fi
    done
    if [ -f "$SOURCE" ] && is_mounted "$MNT"; then
        umount -l "$MNT" 2>/dev/null || true
    fi
    echo "[*] Unmounted ShouArch Mobile cleanly."
}

run_chroot() {
    chroot "$MNT" /usr/bin/env -i \
        HOME=/home/shou \
        TERM="${TERM:-xterm-256color}" \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/bin:/bin \
        LANG=en_US.UTF-8 \
        "$@"
}

case "$ACTION" in
    start|shell)
        mount_rootfs
        echo "[*] Entering ShouArch Mobile as user 'shou'..."
        run_chroot /bin/su - shou
        ;;
    vnc)
        mount_rootfs
        echo "[*] Starting headless Hyprland + wayvnc on 127.0.0.1:5900..."
        run_chroot /bin/su - shou -c '
            export XDG_RUNTIME_DIR=/tmp/shou-runtime
            mkdir -p "$XDG_RUNTIME_DIR"
            chmod 700 "$XDG_RUNTIME_DIR"
            export WLR_BACKENDS=headless
            export WLR_LIBINPUT_NO_DEVICES=1
            nohup Hyprland >/tmp/hyprland.log 2>&1 &
            sleep 2
            exec wayvnc 127.0.0.1 5900
        '
        ;;
    stop)
        umount_rootfs
        ;;
    *)
        echo "Usage: $0 {start|shell|vnc|stop} [rootfs.img|rootfs_dir]"
        exit 1
        ;;
esac
