#!/bin/bash

# ShouArch Screenshot Utility

set -euo pipefail

if ! command -v grim &>/dev/null; then
    echo "[ERROR] grim is not installed (pacman -S grim)." >&2
    exit 1
fi

SCREENSHOT_DIR="$HOME/Pictures/Screenshots"
mkdir -p "$SCREENSHOT_DIR"

timestamp=$(date +"%Y%m%d_%H%M%S")

case "${1:-screen}" in
    "area")
        if ! command -v slurp &>/dev/null; then
            echo "[ERROR] slurp is not installed (pacman -S slurp)." >&2
            exit 1
        fi
        region="$(slurp)" || exit 0
        [[ -n "$region" ]] || exit 0
        filename="screenshot_area_${timestamp}.png"
        grim -g "$region" "$SCREENSHOT_DIR/$filename"
        ;;
    "window")
        if ! command -v hyprctl &>/dev/null || ! command -v jq &>/dev/null; then
            echo "[ERROR] hyprctl and jq are required for window screenshots." >&2
            exit 1
        fi
        geom="$(hyprctl activewindow -j | jq -r '"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"')"
        filename="screenshot_window_${timestamp}.png"
        grim -g "$geom" "$SCREENSHOT_DIR/$filename"
        ;;
    "screen"|*)
        filename="screenshot_${timestamp}.png"
        grim "$SCREENSHOT_DIR/$filename"
        ;;
esac

if command -v wl-copy &>/dev/null && [[ -f "$SCREENSHOT_DIR/$filename" ]]; then
    wl-copy < "$SCREENSHOT_DIR/$filename" || true
fi

if command -v notify-send &>/dev/null; then
    notify-send "Screenshot Captured" "Saved as $filename" -i "$SCREENSHOT_DIR/$filename" 2>/dev/null || true
fi

echo "Screenshot saved: $SCREENSHOT_DIR/$filename"