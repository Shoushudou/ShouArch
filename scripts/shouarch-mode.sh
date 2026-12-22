#!/bin/bash

# ShouArch Hybrid Runtime Mode Detector
# Detects whether ShouArch is running in:
#   - chroot  (Path A: rooted Android / HyperOS chroot)
#   - halium  (Path B: native Halium / LXC Android-vendor hybrid)
#   - native  (standalone Linux / desktop / mainline)

detect_has_systemd() {
    [[ -d /run/systemd/system ]] && [[ "$(cat /proc/1/comm 2>/dev/null || true)" == "systemd" ]]
}

detect_is_chroot() {
    # Explicit marker set by shouarch-mobile-boot.sh
    if [[ -f /run/shouarch-chroot || -n "${SHOUARCH_CHROOT:-}" ]]; then
        return 0
    fi
    # Standard Linux chroot check (requires root for /proc/1/root comparison)
    if [[ -r /proc/1/root && -r / ]]; then
        local p1_ino root_ino
        p1_ino=$(stat -Lc %d:%i /proc/1/root 2>/dev/null || true)
        root_ino=$(stat -Lc %d:%i / 2>/dev/null || true)
        if [[ -n "$p1_ino" && -n "$root_ino" && "$p1_ino" != "$root_ino" ]]; then
            return 0
        fi
    fi
    # Non-systemd PID 1 on an Android kernel strongly indicates chroot/proot
    if ! detect_has_systemd; then
        if [[ -d /sdcard && -f /etc/shouarch-device/deviceinfo ]]; then
            return 0
        fi
        if grep -qiE 'android|qcom|sm8635|peridot' /proc/version 2>/dev/null && [[ ! -d /run/systemd/system ]]; then
            return 0
        fi
    fi
    return 1
}

detect_is_halium() {
    if [[ -d /var/lib/lxc/android || -e /dev/hwbinder || -f /etc/halium-version ]]; then
        if detect_has_systemd || ! detect_is_chroot; then
            return 0
        fi
    fi
    return 1
}

get_mode() {
    if detect_is_halium; then
        echo "halium"
    elif detect_is_chroot; then
        echo "chroot"
    else
        echo "native"
    fi
}

check_tcp_port() {
    local host="$1"
    local port="$2"
    if command -v timeout &>/dev/null; then
        timeout 1 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null
    else
        bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null
    fi
}

has_pulse_bridge() {
    local host port target
    target="${PULSE_SERVER:-127.0.0.1:4713}"
    # Strip optional tcp: prefix
    target="${target#tcp:}"
    host="${target%%:*}"
    port="${target##*:}"
    [[ "$port" =~ ^[0-9]+$ ]] || port=4713
    [[ -n "$host" ]] && check_tcp_port "$host" "$port"
}

has_local_audio() {
    [[ -n "${XDG_RUNTIME_DIR:-}" && ( -S "${XDG_RUNTIME_DIR}/pulse/native" || -S "${XDG_RUNTIME_DIR}/pipewire-0" ) ]]
}

has_wayland() {
    [[ -n "${WAYLAND_DISPLAY:-}" && -n "${XDG_RUNTIME_DIR:-}" && -S "${XDG_RUNTIME_DIR}/${WAYLAND_DISPLAY}" ]]
}

has_x11() {
    local disp="${DISPLAY:-}"
    [[ -n "$disp" ]] || return 1
    local num="${disp#:}"
    num="${num%%.*}"
    [[ -S "/tmp/.X11-unix/X${num}" ]]
}

has_android_termux_api() {
    command -v termux-battery-status &>/dev/null || [[ -S /run/shouarch-bridge/api.sock ]]
}

case "${1:-mode}" in
    mode|"")
        get_mode
        ;;
    --has-systemd)
        detect_has_systemd
        ;;
    --is-chroot)
        detect_is_chroot
        ;;
    --is-halium)
        detect_is_halium
        ;;
    --has-pulse-bridge)
        has_pulse_bridge
        ;;
    --has-audio)
        has_local_audio || has_pulse_bridge
        ;;
    --has-wayland)
        has_wayland
        ;;
    --has-x11)
        has_x11
        ;;
    --env)
        MODE=$(get_mode)
        echo "export SHOUARCH_MODE=\"${MODE}\""
        if [[ "$MODE" == "chroot" ]]; then
            echo "export SHOUARCH_CHROOT=1"
            if has_pulse_bridge; then
                echo "export PULSE_SERVER=\"${PULSE_SERVER:-127.0.0.1:4713}\""
            fi
        fi
        ;;
    --json)
        MODE=$(get_mode)
        SD=false; detect_has_systemd && SD=true
        PB=false; has_pulse_bridge && PB=true
        LA=false; has_local_audio && LA=true
        WL=false; has_wayland && WL=true
        X11=false; has_x11 && X11=true
        DCIM=false; [[ -d /sdcard/DCIM ]] && DCIM=true
        DEV="$(uname -m)"
        cat <<EOF
{"mode":"${MODE}","arch":"${DEV}","systemd":${SD},"pulse_bridge":${PB},"local_audio":${LA},"wayland":${WL},"x11":${X11},"sdcard_dcim":${DCIM}}
EOF
        ;;
    -h|--help)
        echo "Usage: $(basename "$0") [mode|--env|--json|--has-systemd|--is-chroot|--is-halium|--has-pulse-bridge|--has-audio|--has-wayland|--has-x11]"
        ;;
    *)
        echo "Unknown option: $1" >&2
        exit 1
        ;;
esac
