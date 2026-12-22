#!/bin/bash

# ShouArch System Dashboard (Hybrid: Desktop / Path A chroot / Path B Halium)

set -uo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m'

MODE="native"
if command -v shouarch-mode.sh &>/dev/null; then
    MODE="$(shouarch-mode.sh mode 2>/dev/null || echo native)"
fi

print_header() { echo -e "${MAGENTA}╔════════════════════════════════════════╗${NC}"; }
print_footer() { echo -e "${MAGENTA}╚════════════════════════════════════════╝${NC}"; }
print_divider() { echo -e "${CYAN}────────────────────────────────────────────${NC}"; }

show_system_info() {
    print_header
    echo -e "${MAGENTA}║${NC}      ${CYAN}SHOUARCH DASHBOARD [${MODE}]${NC}      ${MAGENTA}║${NC}"
    print_footer

    if command -v fastfetch &>/dev/null; then
        if [[ -f /etc/configs/fastfetch.conf ]]; then
            fastfetch --config /etc/configs/fastfetch.conf || fastfetch || true
        else
            fastfetch || true
        fi
    else
        echo -e "  Host:   $(uname -n) | $(uname -m) | Kernel $(uname -r)"
    fi

    print_divider
}

show_performance() {
    echo -e "${YELLOW}⚡ PERFORMANCE STATUS:${NC}"

    local cpu_usage="N/A"
    if command -v top &>/dev/null; then
        cpu_usage="$(top -bn1 2>/dev/null | awk '/Cpu\(s\)|%Cpu/{print $2; exit}' | tr -d '%' || echo N/A)"
    fi

    local cpu_temp="N/A"
    if command -v sensors &>/dev/null; then
        cpu_temp="$(sensors 2>/dev/null | awk '/Package id|Tctl|temp1/{print $4; exit}' | tr -d '+' || true)"
    fi
    if [[ -z "$cpu_temp" || "$cpu_temp" == "N/A" ]] && [[ -r /sys/class/thermal/thermal_zone0/temp ]]; then
        local raw_t
        raw_t="$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || true)"
        if [[ "$raw_t" =~ ^[0-9]+$ ]]; then
            cpu_temp="$((raw_t / 1000))°C"
        fi
    fi

    local mem_total mem_used mem_percent disk_usage batt
    mem_total="$(free -h 2>/dev/null | awk '/Mem:/{print $2}' || echo N/A)"
    mem_used="$(free -h 2>/dev/null | awk '/Mem:/{print $3}' || echo N/A)"
    mem_percent="$(free 2>/dev/null | awk '/Mem:/{if($2>0) printf "%.1f", $3/$2*100}' || echo 0)"
    disk_usage="$(df -h / 2>/dev/null | awk 'NR==2{print $5}' || echo N/A)"

    batt="N/A"
    if command -v shouarch-android-bridge.sh &>/dev/null; then
        batt="$(shouarch-android-bridge.sh battery 2>/dev/null || echo N/A)"
    fi

    echo -e "  CPU:     ${GREEN}${cpu_usage}%${NC} | Temp: ${cpu_temp:-N/A}"
    echo -e "  Memory:  ${GREEN}${mem_used}/${mem_total} (${mem_percent}%)${NC}"
    echo -e "  Disk:    ${GREEN}${disk_usage} used${NC} | Battery: ${GREEN}${batt}${NC}"

    print_divider
}

show_network_status() {
    echo -e "${BLUE}🌐 NETWORK STATUS:${NC}"

    local ip_addr="N/A" ssid="N/A" conn_status="${RED}Disconnected${NC}"
    if command -v ip &>/dev/null; then
        ip_addr="$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -1 || true)"
    fi
    if command -v nmcli &>/dev/null; then
        ssid="$(nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}' || true)"
    fi
    if command -v ping &>/dev/null && ping -c1 -W1 1.1.1.1 &>/dev/null; then
        conn_status="${GREEN}Connected${NC}"
    fi

    echo -e "  Status:   $conn_status"
    echo -e "  IP:       ${GREEN}${ip_addr:-N/A}${NC}"
    echo -e "  WiFi:     ${GREEN}${ssid:-Android Host / N/A}${NC}"

    print_divider
}

show_service_status() {
    echo -e "${CYAN}🛠️ SERVICE STATUS:${NC}"

    if command -v shouarch-mode.sh &>/dev/null && shouarch-mode.sh --has-systemd; then
        local services=("NetworkManager" "bluetooth" "docker" "sshd")
        for service in "${services[@]}"; do
            if systemctl is-active --quiet "$service" 2>/dev/null; then
                echo -e "  $service: ${GREEN}● Active${NC}"
            else
                echo -e "  $service: ${RED}○ Inactive${NC}"
            fi
        done
    else
        echo -e "  Mode:     ${YELLOW}${MODE} (no systemd PID 1)${NC}"
        if pgrep -x sshd >/dev/null 2>&1; then
            echo -e "  sshd:     ${GREEN}● Running${NC}"
        else
            echo -e "  sshd:     ${RED}○ Stopped${NC}"
        fi
        if command -v shouarch-mode.sh &>/dev/null && shouarch-mode.sh --has-audio; then
            echo -e "  Audio:    ${GREEN}● Connected (${PULSE_SERVER:-local})${NC}"
        else
            echo -e "  Audio:    ${RED}○ Unavailable${NC}"
        fi
    fi

    print_divider
}

show_quick_actions() {
    echo -e "${GREEN}🎮 QUICK ACTIONS:${NC}"
    echo -e "  ${YELLOW}1${NC} - System Monitor (btop)"
    echo -e "  ${YELLOW}2${NC} - Gaming Mode Status"
    echo -e "  ${YELLOW}3${NC} - Update System (pacman -Syu)"
    echo -e "  ${YELLOW}4${NC} - Hybrid Hardware Bridge Status"
    echo -e "  ${YELLOW}5${NC} - Open Camera / Gallery"
    echo -e "  ${YELLOW}Q${NC} - Exit Dashboard"
}

main_dashboard() {
    while true; do
        clear
        show_system_info
        show_performance
        show_network_status
        show_service_status
        show_quick_actions

        read -r -t 10 -n1 -p "Select action (1-5, Q to quit): " input || true
        echo ""
        case "${input:-}" in
            "1") command -v btop &>/dev/null && btop || top ;;
            "2") command -v game-mode.sh &>/dev/null && game-mode.sh status; read -r -p "Press Enter..." _ ;;
            "3") sudo pacman -Syu; read -r -p "Press Enter..." _ ;;
            "4") command -v shouarch-android-bridge.sh &>/dev/null && shouarch-android-bridge.sh status; read -r -p "Press Enter..." _ ;;
            "5") command -v shouarch-android-bridge.sh &>/dev/null && shouarch-android-bridge.sh camera gallery ;;
            "q"|"Q") break ;;
        esac
    done
}

main_dashboard