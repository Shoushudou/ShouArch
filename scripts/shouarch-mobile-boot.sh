#!/system/bin/sh

# ShouArch Mobile Hybrid Rooted Android Chroot Launcher (Path A)
# Compatible with Magisk / KernelSU / adb shell su.
#
# Usage:
#   sh shouarch-mobile-boot.sh start     [img_or_dir]
#   sh shouarch-mobile-boot.sh shell     [img_or_dir]
#   sh shouarch-mobile-boot.sh vnc       [img_or_dir]
#   sh shouarch-mobile-boot.sh x11       [img_or_dir]
#   sh shouarch-mobile-boot.sh sshd      [img_or_dir]
#   sh shouarch-mobile-boot.sh sshd-stop [img_or_dir]
#   sh shouarch-mobile-boot.sh status    [img_or_dir]
#   sh shouarch-mobile-boot.sh stop      [img_or_dir]
#
# Optional environment overrides:
#   SHOU_VNC_BIND=127.0.0.1    SHOU_VNC_PORT=5900
#   SHOU_SSH_PORT=2222         SHOU_PULSE_SERVER=127.0.0.1:4713
#   SHOU_TERMUX_PREFIX=/data/data/com.termux/files/usr
#   SHOU_VIRGL=0               SHOU_DISPLAY=:0

set -e

ACTION="${1:-start}"
SOURCE="${2:-/data/local/shouarch.img}"
MNT="/data/local/shouarch-mnt"

VNC_BIND="${SHOU_VNC_BIND:-127.0.0.1}"
VNC_PORT="${SHOU_VNC_PORT:-5900}"
SSH_PORT="${SHOU_SSH_PORT:-2222}"
PULSE_SRV="${SHOU_PULSE_SERVER:-127.0.0.1:4713}"
TERMUX_PREFIX="${SHOU_TERMUX_PREFIX:-/data/data/com.termux/files/usr}"
USE_VIRGL="${SHOU_VIRGL:-0}"
X11_DISPLAY="${SHOU_DISPLAY:-:0}"

if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Run this script as root (su)."
    exit 1
fi

if [ -d "$SOURCE" ]; then
    MNT="$SOURCE"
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
    elif [ ! -d "$SOURCE" ]; then
        echo "[ERROR] RootFS image or directory not found: $SOURCE"
        exit 1
    fi

    mkdir -p "$MNT/proc" "$MNT/sys" "$MNT/dev" "$MNT/dev/pts" "$MNT/dev/shm" \
             "$MNT/run" "$MNT/tmp" "$MNT/tmp/.X11-unix" "$MNT/sdcard"

    is_mounted "$MNT/proc"    || mount -t proc proc "$MNT/proc"
    is_mounted "$MNT/sys"     || mount -t sysfs sysfs "$MNT/sys"
    is_mounted "$MNT/dev"     || mount -o bind /dev "$MNT/dev"
    is_mounted "$MNT/dev/pts" || mount -t devpts devpts "$MNT/dev/pts"
    is_mounted "$MNT/dev/shm" || mount -t tmpfs -o size=256M,mode=1777 tmpfs "$MNT/dev/shm"
    is_mounted "$MNT/run"     || mount -t tmpfs -o size=64M,mode=0755 tmpfs "$MNT/run"

    chmod 1777 "$MNT/tmp" 2>/dev/null || true

    # Ensure standard Linux /dev symlinks exist
    [ -e "$MNT/dev/fd" ] || ln -s /proc/self/fd "$MNT/dev/fd" 2>/dev/null || true

    # Share Android storage so HyperOS/Blackmagic photos in /sdcard/DCIM are accessible
    if [ -d /sdcard ] && ! is_mounted "$MNT/sdcard"; then
        mount -o bind /sdcard "$MNT/sdcard" 2>/dev/null || true
    fi

    # Optionally bind Termux:X11 & VirGL sockets if available
    if [ -d "$TERMUX_PREFIX/tmp/.X11-unix" ] && ! is_mounted "$MNT/tmp/.X11-unix"; then
        mount -o bind "$TERMUX_PREFIX/tmp/.X11-unix" "$MNT/tmp/.X11-unix" 2>/dev/null || true
    fi

    # Runtime directories & chroot marker for shouarch-mode.sh
    mkdir -p "$MNT/run/sshd" "$MNT/run/dbus" "$MNT/run/shouarch-bridge"
    chmod 0755 "$MNT/run/sshd" 2>/dev/null || true
    echo "chroot" > "$MNT/run/shouarch-chroot"

    # DNS fallback (works without systemd-resolved inside chroot)
    cat > "$MNT/etc/resolv.conf" << 'EOF'
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
}

kill_pidfile() {
    pidfile="$1"
    label="$2"
    if [ -f "$pidfile" ]; then
        pid=$(cat "$pidfile" 2>/dev/null || true)
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            echo "[*] Stopping $label (PID $pid)..."
            kill "$pid" 2>/dev/null || true
            sleep 1
            kill -9 "$pid" 2>/dev/null || true
        fi
        rm -f "$pidfile"
    fi
}

stop_services() {
    kill_pidfile "$MNT/tmp/shouarch-wayvnc.pid" "wayvnc"
    kill_pidfile "$MNT/tmp/shouarch-hyprland.pid" "Hyprland"
    kill_pidfile "$MNT/run/shouarch-sshd.pid" "sshd"
    kill_pidfile "$MNT/run/sshd.pid" "sshd"
}

umount_rootfs() {
    stop_services
    for sub in "$MNT/tmp/.X11-unix" "$MNT/sdcard" "$MNT/run" "$MNT/dev/shm" "$MNT/dev/pts" "$MNT/dev" "$MNT/sys" "$MNT/proc"; do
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
        SHOUARCH_CHROOT=1 \
        SHOUARCH_MODE=chroot \
        PULSE_SERVER="$PULSE_SRV" \
        "$@"
}

start_sshd() {
    mount_rootfs
    echo "[*] Starting OpenSSH daemon inside chroot on port $SSH_PORT..."
    run_chroot /bin/bash -c "
        set -e
        mkdir -p /run/sshd
        if ! ls /etc/ssh/ssh_host_*_key >/dev/null 2>&1; then
            ssh-keygen -A
        fi
        /usr/bin/sshd -p ${SSH_PORT} -o PidFile=/run/shouarch-sshd.pid -o ListenAddress=127.0.0.1
    "
    echo "[*] sshd running on 127.0.0.1:${SSH_PORT} (connect: ssh -p ${SSH_PORT} shou@127.0.0.1)"
}

start_vnc() {
    mount_rootfs
    echo "[*] Starting headless Hyprland + wayvnc on ${VNC_BIND}:${VNC_PORT}..."
    echo "    (Tip: run Termux PulseAudio on ${PULSE_SRV} for audio out to phone speakers/BT)"
    run_chroot /bin/su - shou -c "
        export XDG_RUNTIME_DIR=/tmp/shou-runtime
        export PULSE_SERVER=${PULSE_SRV}
        export SHOUARCH_CHROOT=1
        export SHOUARCH_MODE=chroot
        mkdir -p \"\$XDG_RUNTIME_DIR\"
        chmod 700 \"\$XDG_RUNTIME_DIR\"
        export WLR_BACKENDS=headless
        export WLR_LIBINPUT_NO_DEVICES=1
        if command -v dbus-launch >/dev/null 2>&1; then
            eval \"\$(dbus-launch --sh-syntax)\"
        fi
        nohup Hyprland >/tmp/hyprland.log 2>&1 &
        echo \$! > /tmp/shouarch-hyprland.pid
        sleep 2
        echo \$\$ > /tmp/shouarch-wayvnc.pid
        exec wayvnc ${VNC_BIND} ${VNC_PORT}
    "
}

start_x11() {
    mount_rootfs
    echo "[*] Starting ShouArch session on Termux:X11 (${X11_DISPLAY})..."
    if [ ! -e "$MNT/tmp/.X11-unix/X0" ] && [ ! -e "$MNT/tmp/.X11-unix/X${X11_DISPLAY#:}" ]; then
        echo "[WARN] No X11 socket found in $MNT/tmp/.X11-unix."
        echo "       Start Termux:X11 first:  termux-x11 ${X11_DISPLAY} -ac &"
    fi
    VIRGL_ENV=""
    if [ "$USE_VIRGL" = "1" ]; then
        echo "[*] VirGL acceleration requested (GALLIUM_DRIVER=virpipe)"
        VIRGL_ENV="export GALLIUM_DRIVER=virpipe; export MESA_GL_VERSION_OVERRIDE=4.0;"
    fi
    run_chroot /bin/su - shou -c "
        export DISPLAY=${X11_DISPLAY}
        export XDG_RUNTIME_DIR=/tmp/shou-runtime
        export PULSE_SERVER=${PULSE_SRV}
        export SHOUARCH_CHROOT=1
        export SHOUARCH_MODE=chroot
        ${VIRGL_ENV}
        mkdir -p \"\$XDG_RUNTIME_DIR\"
        chmod 700 \"\$XDG_RUNTIME_DIR\"
        if command -v dbus-launch >/dev/null 2>&1; then
            eval \"\$(dbus-launch --sh-syntax)\"
        fi
        if command -v kitty >/dev/null 2>&1; then
            exec kitty
        else
            exec /bin/bash -l
        fi
    "
}

show_status() {
    echo "=== ShouArch Mobile Status ==="
    if is_mounted "$MNT"; then
        echo "RootFS:      mounted ($MNT)"
    else
        echo "RootFS:      not mounted ($MNT)"
    fi
    for sub in proc sys dev dev/pts dev/shm run sdcard tmp/.X11-unix; do
        if is_mounted "$MNT/$sub"; then
            echo "  - /$sub:   mounted"
        fi
    done
    if [ -f "$MNT/run/shouarch-sshd.pid" ] && kill -0 "$(cat "$MNT/run/shouarch-sshd.pid" 2>/dev/null)" 2>/dev/null; then
        echo "sshd:        running (PID $(cat "$MNT/run/shouarch-sshd.pid"), port $SSH_PORT)"
    else
        echo "sshd:        stopped"
    fi
    if [ -e "$TERMUX_PREFIX/tmp/.X11-unix/X0" ]; then
        echo "Termux:X11:  socket detected ($TERMUX_PREFIX/tmp/.X11-unix/X0)"
    else
        echo "Termux:X11:  not running"
    fi
    if is_mounted "$MNT"; then
        run_chroot /usr/local/bin/shouarch-android-bridge.sh status 2>/dev/null || true
    fi
}

case "$ACTION" in
    start|shell)
        mount_rootfs
        echo "[*] Entering ShouArch Mobile (Path A chroot) as user 'shou'..."
        run_chroot /bin/su - shou
        ;;
    vnc)
        start_vnc
        ;;
    x11)
        start_x11
        ;;
    sshd)
        start_sshd
        ;;
    sshd-stop)
        kill_pidfile "$MNT/run/shouarch-sshd.pid" "sshd"
        kill_pidfile "$MNT/run/sshd.pid" "sshd"
        ;;
    status)
        show_status
        ;;
    stop)
        umount_rootfs
        ;;
    *)
        echo "Usage: $0 {start|shell|vnc|x11|sshd|sshd-stop|status|stop} [rootfs.img|rootfs_dir]"
        exit 1
        ;;
esac
