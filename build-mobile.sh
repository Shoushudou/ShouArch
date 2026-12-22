#!/bin/bash

# ShouArch Mobile (ARM64 / aarch64) RootFS Builder
# Builds a ShouArch rootfs tarball and optional ext4 image for rooted Android chroot
# or experimental Halium-14 / postmarketOS bring-up (e.g., Xiaomi Poco F6 / peridot).

set -euo pipefail

# Defaults
OS_NAME="ShouArch-Mobile"
OS_VERSION="1.0"
DEVICE="peridot"
ARCH="aarch64"
ALARM_URL="http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"
WORK_DIR="/tmp/shouarch-mobile-build"
ROOTFS="$WORK_DIR/rootfs"
TARBALL_CACHE="$WORK_DIR/ArchLinuxARM-aarch64-latest.tar.gz"
PACKAGES_FILE="packages-mobile.txt"
OUTPUT_TAR="${OS_NAME}-${OS_VERSION}-${DEVICE}-${ARCH}.tar.gz"
OUTPUT_IMG="${OS_NAME}-${OS_VERSION}-${DEVICE}-${ARCH}.img"
BUILD_IMAGE_GB=0
INSTALL_PACKAGES=1
SHOU_PASSWORD="${SHOU_PASSWORD:-130910}"
SHOU_SSH_PUBKEY="${SHOU_SSH_PUBKEY:-}"
HOSTNAME="shouarch-${DEVICE}"

if [[ $EUID -eq 0 ]]; then
    SUDO=""
else
    SUDO="sudo"
fi

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

print_status()  { echo -e "${GREEN}[*]${NC} $1"; }
print_warning() { echo -e "${YELLOW}[!]${NC} $1"; }
print_error()   { echo -e "${RED}[ERROR]${NC} $1"; }

usage() {
    cat << EOF
Usage: $0 [options]

Options:
  --device NAME       Target device codename (default: peridot)
  --image SIZE_GB     Also create an ext4 image of SIZE_GB gigabytes (e.g. --image 8)
  --no-packages       Skip installing packages-mobile.txt (fast base rootfs build)
  --work-dir DIR      Build working directory (default: /tmp/shouarch-mobile-build)
  --help              Show this help message

Environment variables:
  SHOU_PASSWORD       Password for user 'shou' and 'root' (default: 130910; change on device!)
  SHOU_SSH_PUBKEY     Optional path to SSH .pub key to install into /home/shou/.ssh/authorized_keys
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --device)
                DEVICE="$2"
                HOSTNAME="shouarch-${DEVICE}"
                OUTPUT_TAR="${OS_NAME}-${OS_VERSION}-${DEVICE}-${ARCH}.tar.gz"
                OUTPUT_IMG="${OS_NAME}-${OS_VERSION}-${DEVICE}-${ARCH}.img"
                shift 2
                ;;
            --image)
                BUILD_IMAGE_GB="$2"
                shift 2
                ;;
            --no-packages)
                INSTALL_PACKAGES=0
                shift
                ;;
            --work-dir)
                WORK_DIR="$2"
                ROOTFS="$WORK_DIR/rootfs"
                TARBALL_CACHE="$WORK_DIR/ArchLinuxARM-aarch64-latest.tar.gz"
                shift 2
                ;;
            --help|-h)
                usage
                exit 0
                ;;
            *)
                print_error "Unknown option: $1"
                usage
                exit 1
                ;;
        esac
    done
}

check_host_tools() {
    print_status "Checking host build tools..."
    local required=(curl tar chroot)
    local host_arch
    host_arch=$(uname -m)

    if [[ "$BUILD_IMAGE_GB" -gt 0 ]]; then
        required+=(mkfs.ext4 truncate mount umount)
    fi

    for cmd in "${required[@]}"; do
        if ! command -v "$cmd" &>/dev/null; then
            print_error "Missing required host tool: $cmd"
            exit 1
        fi
    done

    if [[ "$host_arch" != "aarch64" && "$host_arch" != "arm64" ]]; then
        if ! command -v qemu-aarch64-static &>/dev/null; then
            print_error "Building on $host_arch requires qemu-aarch64-static (e.g. apt install qemu-user-static)."
            exit 1
        fi
    fi
}

cleanup_mounts() {
    for mnt in "$ROOTFS/dev/pts" "$ROOTFS/dev" "$ROOTFS/proc" "$ROOTFS/sys" "$WORK_DIR/img-mnt"; do
        if mountpoint -q "$mnt" 2>/dev/null; then
            $SUDO umount -lf "$mnt" 2>/dev/null || true
        fi
    done
}

trap cleanup_mounts EXIT

download_alarm_rootfs() {
    mkdir -p "$WORK_DIR"
    if [[ ! -f "$TARBALL_CACHE" ]]; then
        print_status "Downloading Arch Linux ARM (aarch64) base rootfs..."
        curl -fL --retry 3 -o "$TARBALL_CACHE" "$ALARM_URL"
    else
        print_status "Using cached rootfs tarball: $TARBALL_CACHE"
    fi
}

extract_rootfs() {
    print_status "Extracting rootfs to $ROOTFS..."
    $SUDO rm -rf "$ROOTFS"
    mkdir -p "$ROOTFS"
    $SUDO tar -xpf "$TARBALL_CACHE" -C "$ROOTFS"

    # Copy qemu-aarch64-static when cross-building from x86_64
    local host_arch
    host_arch=$(uname -m)
    if [[ "$host_arch" != "aarch64" && "$host_arch" != "arm64" ]]; then
        $SUDO cp "$(command -v qemu-aarch64-static)" "$ROOTFS/usr/bin/"
    fi
}

mount_chroot() {
    print_status "Mounting pseudo-filesystems for chroot..."
    $SUDO mount --bind /proc "$ROOTFS/proc"
    $SUDO mount --bind /sys "$ROOTFS/sys"
    $SUDO mount --bind /dev "$ROOTFS/dev"
    $SUDO mount --bind /dev/pts "$ROOTFS/dev/pts"
    $SUDO rm -f "$ROOTFS/etc/resolv.conf"
    $SUDO cp -L /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
}

init_pacman_and_packages() {
    print_status "Initializing Arch Linux ARM keyring..."
    $SUDO chroot "$ROOTFS" /bin/bash -c '
        set -e
        pacman-key --init
        pacman-key --populate archlinuxarm
    '

    if [[ "$INSTALL_PACKAGES" -eq 0 ]]; then
        print_warning "Skipping packages-mobile.txt (--no-packages)"
        return 0
    fi

    if [[ ! -f "$PACKAGES_FILE" ]]; then
        print_error "Package list not found: $PACKAGES_FILE"
        exit 1
    fi

    mapfile -t packages < <(sed 's/#.*$//' "$PACKAGES_FILE" | tr -d '\r' | awk 'NF {print $1}')
    if [[ ${#packages[@]} -eq 0 ]]; then
        print_warning "No packages found in $PACKAGES_FILE"
        return 0
    fi

    print_status "Updating system and installing ${#packages[@]} ARM64 packages..."
    $SUDO chroot "$ROOTFS" /bin/bash -c "
        set -e
        pacman -Syu --noconfirm
        pacman -S --needed --noconfirm ${packages[*]}
        pacman -Scc --noconfirm
    "
}

copy_shouarch_files() {
    print_status "Copying ShouArch configs and scripts..."
    if [[ -d "configs" ]]; then
        $SUDO mkdir -p "$ROOTFS/etc/configs/"
        $SUDO cp -r configs/. "$ROOTFS/etc/configs/"
        $SUDO chown -R root:root "$ROOTFS/etc/configs/"
    fi

    if [[ -d "scripts" ]]; then
        $SUDO mkdir -p "$ROOTFS/usr/local/bin/"
        $SUDO cp -r scripts/* "$ROOTFS/usr/local/bin/"
        $SUDO chmod +x "$ROOTFS/usr/local/bin/"*
    fi

    if [[ -d "mobile/${DEVICE}" ]]; then
        $SUDO mkdir -p "$ROOTFS/etc/shouarch-device/"
        $SUDO cp -r "mobile/${DEVICE}/." "$ROOTFS/etc/shouarch-device/"
    fi
}

configure_mobile_system() {
    print_status "Configuring ShouArch Mobile user and system..."
    echo "$HOSTNAME" | $SUDO tee "$ROOTFS/etc/hostname" >/dev/null
    echo "LANG=en_US.UTF-8" | $SUDO tee "$ROOTFS/etc/locale.conf" >/dev/null
    $SUDO sed -i 's/^#en_US.UTF-8/en_US.UTF-8/' "$ROOTFS/etc/locale.gen" || true

    # zram config (zstd compressed swap in RAM)
    $SUDO mkdir -p "$ROOTFS/etc/systemd"
    cat << 'EOF' | $SUDO tee "$ROOTFS/etc/systemd/zram-generator.conf" >/dev/null
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
EOF

    # Create Android-friendly networking GIDs (aid_inet=3003, aid_net_raw=3004)
    $SUDO chroot "$ROOTFS" /bin/bash -c "
        set -e
        groupadd -g 3003 -f aid_inet
        groupadd -g 3004 -f aid_net_raw
        groupadd -g 3005 -f aid_admin

        if ! id -u shou &>/dev/null; then
            useradd -m -G wheel,aid_inet,aid_net_raw -s /bin/bash shou
        else
            usermod -aG wheel,aid_inet,aid_net_raw shou
        fi

        echo 'shou:${SHOU_PASSWORD}' | chpasswd
        echo 'root:${SHOU_PASSWORD}' | chpasswd

        mkdir -p /etc/sudoers.d
        chmod 0750 /etc/sudoers.d
        echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/wheel
        chmod 0440 /etc/sudoers.d/wheel

        mkdir -p /home/shou/.config/hypr /home/shou/.config/waybar /home/shou/.config/rofi /home/shou/.ssh
        chmod 700 /home/shou/.ssh
        mkdir -p /sdcard /run/sshd /run/shouarch-bridge /tmp/.X11-unix
        chmod 1777 /tmp/.X11-unix
        [[ -f /etc/configs/.bashrc ]] && cp /etc/configs/.bashrc /home/shou/.bashrc
        if [[ -f /etc/configs/hyprland-mobile.conf ]]; then
            cp /etc/configs/hyprland-mobile.conf /home/shou/.config/hypr/hyprland.conf
        elif [[ -f /etc/configs/hyprland.conf ]]; then
            cp /etc/configs/hyprland.conf /home/shou/.config/hypr/hyprland.conf
        fi
        if [[ -d /etc/configs/waybar ]]; then
            cp -r /etc/configs/waybar/. /home/shou/.config/waybar/
            if [[ -f /etc/configs/waybar/config-mobile.jsonc ]]; then
                cp /etc/configs/waybar/config-mobile.jsonc /home/shou/.config/waybar/config.jsonc
            fi
        fi
        [[ -d /etc/configs/rofi ]] && cp -r /etc/configs/rofi/. /home/shou/.config/rofi/
        chown -R shou:shou /home/shou

        # Auto-detect hybrid runtime mode (Path A chroot vs Path B Halium/native) on login
        cat > /etc/profile.d/shouarch-mobile.sh << 'PROFILE_EOF'
if command -v shouarch-mode.sh >/dev/null 2>&1; then
    eval \"\$(shouarch-mode.sh --env 2>/dev/null || true)\"
fi
PROFILE_EOF
        chmod 644 /etc/profile.d/shouarch-mobile.sh

        locale-gen || true
        ln -sf /usr/share/zoneinfo/UTC /etc/localtime

        # Enable services (takes effect automatically under Path B systemd / Halium)
        systemctl enable NetworkManager sshd systemd-resolved 2>/dev/null || true
    "

    if [[ -n "$SHOU_SSH_PUBKEY" && -f "$SHOU_SSH_PUBKEY" ]]; then
        print_status "Installing SSH public key into /home/shou/.ssh/authorized_keys..."
        $SUDO cp "$SHOU_SSH_PUBKEY" "$ROOTFS/home/shou/.ssh/authorized_keys"
        $SUDO chmod 600 "$ROOTFS/home/shou/.ssh/authorized_keys"
        $SUDO chroot "$ROOTFS" chown shou:shou /home/shou/.ssh/authorized_keys
    fi

    # Remove qemu-aarch64-static binary from final rootfs
    $SUDO rm -f "$ROOTFS/usr/bin/qemu-aarch64-static"

    if [[ "$SHOU_PASSWORD" == "130910" ]]; then
        print_warning "Default password '130910' is set for 'shou' and 'root'. Change it immediately after first boot!"
    fi
}

package_tarball() {
    cleanup_mounts
    print_status "Creating rootfs tarball: $OUTPUT_TAR..."
    $SUDO tar --numeric-owner -czpf "$OUTPUT_TAR" -C "$ROOTFS" .
    print_status "Created $OUTPUT_TAR ($(du -h "$OUTPUT_TAR" | cut -f1))"
}

package_ext4_image() {
    if [[ "$BUILD_IMAGE_GB" -le 0 ]]; then
        return 0
    fi

    print_status "Creating ${BUILD_IMAGE_GB}G ext4 image: $OUTPUT_IMG..."
    rm -f "$OUTPUT_IMG"
    truncate -s "${BUILD_IMAGE_GB}G" "$OUTPUT_IMG"
    mkfs.ext4 -F -L "SHOUARCH" "$OUTPUT_IMG" >/dev/null

    local mnt="$WORK_DIR/img-mnt"
    mkdir -p "$mnt"
    $SUDO mount -o loop "$OUTPUT_IMG" "$mnt"
    $SUDO cp -a "$ROOTFS/." "$mnt/"
    sync
    $SUDO umount "$mnt"
    print_status "Created $OUTPUT_IMG ($(du -h "$OUTPUT_IMG" | cut -f1))"
}

main() {
    parse_args "$@"
    print_status "Building $OS_NAME $OS_VERSION for $DEVICE ($ARCH)..."
    check_host_tools
    download_alarm_rootfs
    extract_rootfs
    mount_chroot
    init_pacman_and_packages
    copy_shouarch_files
    configure_mobile_system
    package_tarball
    package_ext4_image
    print_status "Done! See mobile/${DEVICE}/README.md for flashing/chroot instructions."
}

main "$@"
