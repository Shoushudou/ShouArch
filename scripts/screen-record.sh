#!/bin/bash

# ShouArch Screen Recorder

set -euo pipefail

RECORDINGS_DIR="$HOME/Videos/Recordings"
PID_FILE="/tmp/shouarch_recording.pid"
mkdir -p "$RECORDINGS_DIR"

notify_msg() {
    if command -v notify-send &>/dev/null; then
        notify-send "$1" "${2:-}" 2>/dev/null || true
    fi
    echo "[$1] ${2:-}"
}

start_rec() {
    if ! command -v wf-recorder &>/dev/null; then
        echo "[ERROR] wf-recorder is not installed (pacman -S wf-recorder)." >&2
        exit 1
    fi
    if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE" 2>/dev/null)" 2>/dev/null; then
        notify_msg "Recording Already Active" "Use '$0 stop' or '$0 toggle' first."
        exit 0
    fi
    local timestamp filename
    timestamp=$(date +"%Y%m%d_%H%M%S")
    filename="recording_${timestamp}.mp4"
    if [[ "${1:-}" == "area" ]] && command -v slurp &>/dev/null; then
        local region
        region="$(slurp)" || exit 0
        [[ -n "$region" ]] || exit 0
        wf-recorder -g "$region" -f "$RECORDINGS_DIR/$filename" &
    else
        wf-recorder -f "$RECORDINGS_DIR/$filename" &
    fi
    echo $! > "$PID_FILE"
    notify_msg "Recording Started" "Saving to $filename"
}

stop_rec() {
    if [[ -f "$PID_FILE" ]]; then
        local pid
        pid="$(cat "$PID_FILE" 2>/dev/null || true)"
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            kill -SIGINT "$pid" 2>/dev/null || true
        fi
        rm -f "$PID_FILE"
        notify_msg "Recording Stopped" "Video saved to $RECORDINGS_DIR"
    else
        notify_msg "No active recording found"
    fi
}

case "${1:-toggle}" in
    "start")
        start_rec "${2:-area}"
        ;;
    "screen")
        start_rec "screen"
        ;;
    "stop")
        stop_rec
        ;;
    "toggle")
        if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE" 2>/dev/null)" 2>/dev/null; then
            stop_rec
        else
            start_rec "screen"
        fi
        ;;
    *)
        echo "Usage: $0 [start|screen|stop|toggle]"
        ;;
esac