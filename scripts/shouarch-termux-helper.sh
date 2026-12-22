#!/data/data/com.termux/files/usr/bin/bash

# ShouArch Termux Host Helper (runs in Termux on Android, NOT inside chroot)
# Bridges Android audio, Termux:X11, optional VirGL, and Termux:API commands
# into the ShouArch Mobile Path A chroot.
#
# Usage (in Termux):
#   bash shouarch-termux-helper.sh audio    # Start PulseAudio TCP on 127.0.0.1:4713
#   bash shouarch-termux-helper.sh x11      # Start Termux:X11 (:0) + PulseAudio
#   bash shouarch-termux-helper.sh virgl    # Start VirGL renderer for GPU accel
#   bash shouarch-termux-helper.sh bridge   # Run optional FIFO listener (requires root + Termux:API)
#   bash shouarch-termux-helper.sh stop     # Stop Termux helper daemons

set -euo pipefail

ACTION="${1:-audio}"
MNT="/data/local/shouarch-mnt"
FIFO="${MNT}/run/shouarch-bridge/cmd.fifo"

start_audio() {
    if ! command -v pulseaudio >/dev/null 2>&1; then
        echo "[!] pulseaudio not installed in Termux. Run: pkg install pulseaudio"
        exit 1
    fi
    pulseaudio --check 2>/dev/null || pulseaudio --start \
        --load="module-native-protocol-tcp auth-ip-acl=127.0.0.1 auth-anonymous=1" \
        --exit-idle-time=-1
    echo "[*] Termux PulseAudio TCP listening on 127.0.0.1:4713"
}

start_x11() {
    start_audio
    if ! command -v termux-x11 >/dev/null 2>&1; then
        echo "[!] termux-x11 not installed. Run: pkg install x11-repo && pkg install termux-x11-nightly"
        exit 1
    fi
    nohup termux-x11 :0 -ac >/dev/null 2>&1 &
    echo "[*] Termux:X11 started on :0 (open the Termux:X11 Android app)"
}

start_virgl() {
    if ! command -v virgl_test_server_android >/dev/null 2>&1; then
        echo "[!] virglrenderer-android not installed. Run: pkg install virglrenderer-android"
        exit 1
    fi
    nohup virgl_test_server_android >/dev/null 2>&1 &
    echo "[*] VirGL server started (launch chroot with: SHOU_VIRGL=1 sh shouarch-mobile-boot.sh x11)"
}

start_bridge() {
    echo "[*] Setting up optional Android bridge FIFO at $FIFO..."
    if ! command -v su >/dev/null 2>&1; then
        echo "[!] Root (su) is required to access $MNT."
        exit 1
    fi
    su -c "mkdir -p '$(dirname "$FIFO")' && ([ -p '$FIFO' ] || mkfifo '$FIFO') && chmod 666 '$FIFO'"
    echo "[*] Listening for ShouArch bridge commands (Ctrl+C to stop)..."
    while true; do
        line="$(su -c "cat '$FIFO'" 2>/dev/null || true)"
        [ -z "$line" ] && sleep 0.2 && continue
        cmd="${line%% *}"
        arg="${line#* }"
        [ "$cmd" = "$arg" ] && arg=""
        case "$cmd" in
            camera)
                pkg="${arg:-com.android.camera}"
                su -c "monkey -p '$pkg' -c android.intent.category.LAUNCHER 1" >/dev/null 2>&1 || \
                    su -c "am start -a android.media.action.IMAGE_CAPTURE" >/dev/null 2>&1 || true
                ;;
            volume)
                sub="${arg%% *}"
                case "$sub" in
                    up)   su -c "cmd media_session volume --stream 3 --adj raise" >/dev/null 2>&1 || true ;;
                    down) su -c "cmd media_session volume --stream 3 --adj lower" >/dev/null 2>&1 || true ;;
                    mute) su -c "cmd media_session volume --stream 3 --adj mute" >/dev/null 2>&1 || true ;;
                esac
                ;;
            brightness)
                sub="${arg%% *}"
                val="${arg#* }"
                case "$val" in ''|"$sub") val=5 ;; esac
                cur="$(su -c "settings get system screen_brightness" 2>/dev/null || echo 128)"
                case "$cur" in ''|*[!0-9]*) cur=128 ;; esac
                case "$sub" in
                    up)
                        next=$((cur + val * 255 / 100))
                        [ "$next" -gt 255 ] && next=255
                        ;;
                    down)
                        next=$((cur - val * 255 / 100))
                        [ "$next" -lt 1 ] && next=1
                        ;;
                    set)
                        next=$((val * 255 / 100))
                        [ "$next" -gt 255 ] && next=255
                        [ "$next" -lt 1 ] && next=1
                        ;;
                    *) next="$cur" ;;
                esac
                if command -v termux-brightness >/dev/null 2>&1; then
                    termux-brightness "$next" >/dev/null 2>&1 || true
                else
                    su -c "settings put system screen_brightness $next" >/dev/null 2>&1 || true
                fi
                ;;
            notify)
                if command -v termux-notification >/dev/null 2>&1; then
                    termux-notification --title "ShouArch" --content "$arg" >/dev/null 2>&1 || true
                fi
                ;;
        esac
    done
}

stop_all() {
    pkill -f "termux-x11" 2>/dev/null || true
    pkill -f "virgl_test_server_android" 2>/dev/null || true
    pulseaudio --kill 2>/dev/null || true
    echo "[*] Stopped Termux helper daemons."
}

case "$ACTION" in
    audio)  start_audio ;;
    x11)    start_x11 ;;
    virgl)  start_virgl ;;
    bridge) start_bridge ;;
    stop)   stop_all ;;
    *)
        echo "Usage: $0 {audio|x11|virgl|bridge|stop}"
        exit 1
        ;;
esac
