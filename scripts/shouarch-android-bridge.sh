#!/bin/bash

# ShouArch Hybrid Android Bridge (Path A chroot + Path B Halium + Desktop)
# Provides graceful fallbacks for hardware features that differ between
# Android chroot, Halium, and native Linux.

set -uo pipefail

MODE_BIN="$(command -v shouarch-mode.sh 2>/dev/null || echo /usr/local/bin/shouarch-mode.sh)"
if [[ -x "$MODE_BIN" ]]; then
    MODE="$("$MODE_BIN" mode 2>/dev/null || echo native)"
else
    MODE="native"
fi

# Optional command channel directory created by host helper (if configured)
BRIDGE_DIR="${SHOUARCH_BRIDGE_DIR:-/run/shouarch-bridge}"
BRIDGE_CMD_FIFO="${BRIDGE_DIR}/cmd.fifo"

# Send a line command to an optional Android-side host listener
# (e.g. a Termux script reading cmd.fifo and invoking termux-api / am).
send_bridge_cmd() {
    local cmd="$1"
    if [[ -p "$BRIDGE_CMD_FIFO" ]]; then
        printf '%s\n' "$cmd" > "$BRIDGE_CMD_FIFO" 2>/dev/null && return 0
    fi
    return 1
}

notify_user() {
    local title="$1"
    local body="${2:-}"
    if command -v notify-send &>/dev/null && [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
        notify-send "$title" "$body" 2>/dev/null && return 0
    fi
    if send_bridge_cmd "notify ${title}: ${body}"; then
        return 0
    fi
    echo "[$title] $body"
}

battery_info() {
    local cap="" status="" ps
    for ps in /sys/class/power_supply/battery /sys/class/power_supply/BAT0 /sys/class/power_supply/BAT1 /sys/class/power_supply/bms; do
        if [[ -r "$ps/capacity" ]]; then
            cap="$(cat "$ps/capacity" 2>/dev/null || true)"
            status="$(cat "$ps/status" 2>/dev/null || true)"
            break
        fi
    done

    if [[ -n "$cap" ]]; then
        echo "${cap}% (${status:-Unknown})"
        return 0
    fi
    if command -v termux-battery-status &>/dev/null; then
        termux-battery-status 2>/dev/null && return 0
    fi
    echo "N/A"
    return 1
}

camera_action() {
    local sub="${1:-open}"
    local dcim="/sdcard/DCIM/Camera"
    case "$sub" in
        open|blackmagic)
            if [[ "$MODE" == "chroot" ]]; then
                local pkg="com.android.camera"
                [[ "$sub" == "blackmagic" ]] && pkg="com.blackmagicdesign.android.blackmagiccam"
                if send_bridge_cmd "camera $pkg"; then
                    notify_user "Camera" "Launched $pkg on Android host"
                    return 0
                fi
                notify_user "Camera (Chroot Limit)" "Android owns the SM8635 camera HAL. Open HyperOS Camera or Blackmagic Camera on Android; photos appear in $dcim"
                return 0
            elif [[ "$MODE" == "halium" ]]; then
                if command -v gst-launch-1.0 &>/dev/null && gst-inspect-1.0 droidcamsrc &>/dev/null; then
                    notify_user "Camera (Halium)" "droidcamsrc detected — use a Halium camera frontend."
                    return 0
                fi
                notify_user "Camera (Halium)" "No droidcamsrc/libhybris camera bridge installed yet."
                return 1
            else
                if command -v snapshot &>/dev/null; then
                    snapshot &
                elif command -v cheese &>/dev/null; then
                    cheese &
                else
                    notify_user "Camera" "No Linux camera app installed (install snapshot or cheese)."
                    return 1
                fi
            fi
            ;;
        latest)
            if [[ -d "$dcim" ]]; then
                local latest
                latest="$(ls -1t "$dcim" 2>/dev/null | head -n 1 || true)"
                if [[ -n "$latest" ]]; then
                    echo "$dcim/$latest"
                    if [[ "${2:-}" == "--open" ]] && command -v imv &>/dev/null && [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
                        imv "$dcim/$latest" &
                    fi
                    return 0
                fi
            fi
            echo "No photos found in $dcim"
            return 1
            ;;
        gallery)
            local target="$dcim"
            [[ -d "$target" ]] || target="/sdcard/DCIM"
            [[ -d "$target" ]] || target="$HOME/Pictures"
            if command -v thunar &>/dev/null && [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
                thunar "$target" &
            else
                ls -lt "$target" 2>/dev/null | head -n 20 || echo "Directory not found: $target"
            fi
            ;;
        *)
            echo "Usage: $(basename "$0") camera {open|blackmagic|latest [--open]|gallery}"
            return 1
            ;;
    esac
}

volume_action() {
    local action="${1:-get}"
    local step="${2:-5}"
    case "$action" in
        up)
            if command -v pamixer &>/dev/null && pamixer -i "$step" 2>/dev/null; then
                notify_user "Volume" "$(pamixer --get-volume 2>/dev/null || echo '?')%"
            elif send_bridge_cmd "volume up $step"; then
                notify_user "Volume" "Android volume +${step}%"
            else
                notify_user "Volume" "No audio server (start Termux PulseAudio on 127.0.0.1:4713)"
                return 1
            fi
            ;;
        down)
            if command -v pamixer &>/dev/null && pamixer -d "$step" 2>/dev/null; then
                notify_user "Volume" "$(pamixer --get-volume 2>/dev/null || echo '?')%"
            elif send_bridge_cmd "volume down $step"; then
                notify_user "Volume" "Android volume -${step}%"
            else
                notify_user "Volume" "No audio server (start Termux PulseAudio on 127.0.0.1:4713)"
                return 1
            fi
            ;;
        mute)
            if command -v pamixer &>/dev/null && pamixer -t 2>/dev/null; then
                notify_user "Volume" "Toggled mute"
            elif send_bridge_cmd "volume mute"; then
                notify_user "Volume" "Toggled Android mute"
            else
                notify_user "Volume" "No audio server"
                return 1
            fi
            ;;
        get)
            if command -v pamixer &>/dev/null && pamixer --get-volume 2>/dev/null; then
                return 0
            fi
            echo "N/A"
            return 1
            ;;
        *)
            echo "Usage: $(basename "$0") volume {up|down|mute|get} [step]"
            return 1
            ;;
    esac
}

brightness_action() {
    local action="${1:-get}"
    local val="${2:-5}"
    case "$action" in
        up)
            if command -v brightnessctl &>/dev/null && brightnessctl set "+${val}%" &>/dev/null; then
                return 0
            elif send_bridge_cmd "brightness up $val"; then
                return 0
            else
                notify_user "Brightness" "Not directly writable in $MODE mode (adjust in Android quick settings or enable Termux bridge)"
                return 1
            fi
            ;;
        down)
            if command -v brightnessctl &>/dev/null && brightnessctl set "${val}%-" &>/dev/null; then
                return 0
            elif send_bridge_cmd "brightness down $val"; then
                return 0
            else
                notify_user "Brightness" "Not directly writable in $MODE mode (adjust in Android quick settings or enable Termux bridge)"
                return 1
            fi
            ;;
        set)
            if command -v brightnessctl &>/dev/null && brightnessctl set "${val}%" &>/dev/null; then
                return 0
            elif send_bridge_cmd "brightness set $val"; then
                return 0
            fi
            return 1
            ;;
        get)
            if command -v brightnessctl &>/dev/null; then
                local cur max
                cur=$(brightnessctl g 2>/dev/null || true)
                max=$(brightnessctl m 2>/dev/null || true)
                if [[ -n "$cur" && -n "$max" && "$max" -gt 0 ]]; then
                    echo "$((cur * 100 / max))%"
                    return 0
                fi
            fi
            echo "N/A"
            return 1
            ;;
        *)
            echo "Usage: $(basename "$0") brightness {up|down|set <pct>|get}"
            return 1
            ;;
    esac
}

show_info() {
    local pulse_ok="No (start Termux PulseAudio on 127.0.0.1:4713)"
    local bridge_ok="No (optional: run host listener on $BRIDGE_CMD_FIFO)"
    local sdcard_ok="No"
    local disp_ok="None"
    local sd_ok="No"
    local cam_ok="Android host only (HyperOS / Blackmagic Camera)"

    if [[ -x "$MODE_BIN" ]]; then
        "$MODE_BIN" --has-audio && pulse_ok="Yes (${PULSE_SERVER:-local})"
        "$MODE_BIN" --has-systemd && sd_ok="Yes"
        if "$MODE_BIN" --has-wayland; then
            disp_ok="Wayland (${WAYLAND_DISPLAY})"
        elif "$MODE_BIN" --has-x11; then
            disp_ok="X11 (${DISPLAY})"
        fi
    fi
    [[ -p "$BRIDGE_CMD_FIFO" ]] && bridge_ok="Yes ($BRIDGE_CMD_FIFO)"
    [[ -d /sdcard ]] && sdcard_ok="Yes (/sdcard mounted)"
    if [[ "$MODE" == "halium" ]]; then
        cam_ok="Halium/libhybris (requires droidcamsrc)"
    elif [[ "$MODE" == "native" ]]; then
        cam_ok="Linux V4L2/libcamera"
    fi

    cat <<EOF
ShouArch Hybrid Status
----------------------
Mode:           $MODE
Arch / Kernel:  $(uname -m) / $(uname -r)
systemd PID 1:  $sd_ok
Display:        $disp_ok
Audio:          $pulse_ok
Battery:        $(battery_info 2>/dev/null || true)
Shared /sdcard: $sdcard_ok
Android bridge: $bridge_ok
Camera:         $cam_ok
EOF
}

case "${1:-info}" in
    info|status)
        show_info
        ;;
    battery)
        battery_info
        ;;
    camera)
        shift || true
        camera_action "${@:-open}"
        ;;
    volume)
        shift || true
        volume_action "${@:-get}"
        ;;
    brightness)
        shift || true
        brightness_action "${@:-get}"
        ;;
    notify)
        shift || true
        notify_user "${1:-ShouArch}" "${2:-}"
        ;;
    -h|--help)
        cat <<EOF
Usage: $(basename "$0") <command>
Commands:
  info | status                  Show hybrid runtime & hardware bridge status
  battery                        Show battery percentage/status
  camera {open|blackmagic|latest [--open]|gallery}
  volume {up|down|mute|get} [step]
  brightness {up|down|set <pct>|get}
  notify <title> [body]
EOF
        ;;
    *)
        echo "Unknown command: $1" >&2
        exit 1
        ;;
esac
