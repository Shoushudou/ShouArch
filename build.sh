#!/bin/bash

# ShouArch ISO Builder
# GitHub: https://github.com/Shoushudou/shouarch

set -e

# Config
ISO_NAME="ShouArch"
ISO_VERSION="1.0"
ISO_LABEL="SHOUARCH"
ARCHISO_BASEDIR="arch"
WORK_DIR="/tmp/shouarch-build"
ISO_DIR="$WORK_DIR/iso"
ROOTFS="$WORK_DIR/rootfs"
PACMAN_CONF="$WORK_DIR/pacman.conf"
PACKAGES_FILE="packages.txt"
OUTPUT_FILE="${ISO_NAME}-${ISO_VERSION}.iso"

# Use sudo when running as a non-root user; allow direct root in containers/CI
if [[ $EUID -eq 0 ]]; then
    SUDO=""
else
    SUDO="sudo"
fi

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Functions
print_status() {
    echo -e "${GREEN}[*]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[!]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_dependencies() {
    local deps=("arch-install-scripts" "squashfs-tools" "grub" "efibootmgr" "mtools" "dosfstools" "libisoburn")

    for dep in "${deps[@]}"; do
        if ! pacman -Qi "$dep" &>/dev/null; then
            print_status "Installing dependency: $dep"
            $SUDO pacman -Sy --noconfirm "$dep" || {
                print_error "Failed to install $dep"
                exit 1
            }
        fi
    done
}

cleanup() {
    print_status "Cleaning up..."
    if [[ -d "$WORK_DIR" ]]; then
        $SUDO rm -rf "$WORK_DIR"
    fi
}

prepare_directories() {
    print_status "Preparing directories..."
    mkdir -p "$ISO_DIR"/{boot/grub,"${ARCHISO_BASEDIR}/boot/x86_64","${ARCHISO_BASEDIR}/x86_64"}
    mkdir -p "$ROOTFS"
}

prepare_pacman_conf() {
    print_status "Preparing pacman configuration (with multilib)..."
    cp /etc/pacman.conf "$PACMAN_CONF"

    # Uncomment existing [multilib] block if present, otherwise append it
    if grep -q '^#\[multilib\]' "$PACMAN_CONF"; then
        sed -i '/^#\[multilib\]/{s/^#//;n;s/^#//}' "$PACMAN_CONF"
    elif ! grep -q '^\[multilib\]' "$PACMAN_CONF"; then
        cat >> "$PACMAN_CONF" << 'EOF'

[multilib]
Include = /etc/pacman.d/mirrorlist
EOF
    fi

    # Do not strip locales/manpages/etc. inside the built rootfs when running from a minimal container
    sed -i '/^NoExtract/d' "$PACMAN_CONF"
}

install_base_system() {
    print_status "Installing base system..."

    # Base packages untuk live environment
    local base_packages=(
        "base" "base-devel" "linux" "linux-firmware"
        "grub" "efibootmgr" "mkinitcpio-archiso" "openssh"
        "networkmanager" "sudo" "nano" "vim" "git" "curl" "wget"
        "bash-completion" "man-db" "man-pages"
    )

    $SUDO pacstrap -C "$PACMAN_CONF" -G -M "$ROOTFS" "${base_packages[@]}" || {
        print_error "Failed to install base system"
        exit 1
    }
}

install_custom_packages() {
    print_status "Installing custom packages from $PACKAGES_FILE..."

    if [[ ! -f "$PACKAGES_FILE" ]]; then
        print_error "Packages file not found: $PACKAGES_FILE"
        exit 1
    fi

    # Read packages from file (strip comments, blank lines, and CR)
    mapfile -t packages < <(sed 's/#.*$//' "$PACKAGES_FILE" | tr -d '\r' | awk 'NF {print $1}')

    if [[ ${#packages[@]} -eq 0 ]]; then
        print_warning "No packages found in $PACKAGES_FILE"
        return 0
    fi

    $SUDO pacstrap -C "$PACMAN_CONF" -G -M "$ROOTFS" "${packages[@]}" || {
        print_error "Failed to install custom packages"
        exit 1
    }
}

copy_configurations() {
    print_status "Copying configurations..."

    # Copy all configs (including dotfiles like .bashrc) to /etc/configs/
    if [[ -d "configs" ]]; then
        $SUDO mkdir -p "$ROOTFS/etc/configs/"
        $SUDO cp -r configs/. "$ROOTFS/etc/configs/" || {
            print_error "Failed to copy configs"
            exit 1
        }
        $SUDO chown -R root:root "$ROOTFS/etc/configs/"
    else
        print_warning "configs/ directory not found"
    fi

    # Copy scripts
    if [[ -d "scripts" ]]; then
        $SUDO mkdir -p "$ROOTFS/usr/local/bin/"
        $SUDO cp -r scripts/* "$ROOTFS/usr/local/bin/" || {
            print_error "Failed to copy scripts"
            exit 1
        }
        $SUDO chmod +x "$ROOTFS/usr/local/bin/"* || {
            print_error "Failed to make scripts executable"
            exit 1
        }
    else
        print_warning "scripts/ directory not found"
    fi

    # Copy themes
    if [[ -d "themes" ]]; then
        $SUDO mkdir -p "$ROOTFS/usr/share/themes/"
        $SUDO cp -r themes/* "$ROOTFS/usr/share/themes/" || {
            print_error "Failed to copy themes"
            exit 1
        }
    else
        print_warning "themes/ directory not found"
    fi
}

setup_user() {
    print_status "Setting up default user..."

    # Create user shou
    cat << 'EOF' | $SUDO arch-chroot "$ROOTFS" bash || { print_error "Failed to setup user"; exit 1; }
set -e
if ! id -u shou &>/dev/null; then
    useradd -m -G wheel -s /bin/bash shou
fi
echo "shou:130910" | chpasswd
echo "root:130910" | chpasswd

# Setup sudo
echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/wheel
chmod 0440 /etc/sudoers.d/wheel

# Create necessary directories and copy default user configs
mkdir -p /home/shou/.config/hypr /home/shou/.config/waybar /home/shou/.config/rofi
if [[ -f /etc/configs/.bashrc ]]; then
    cp /etc/configs/.bashrc /home/shou/.bashrc
fi
if [[ -f /etc/configs/hyprland.conf ]]; then
    cp /etc/configs/hyprland.conf /home/shou/.config/hypr/hyprland.conf
fi
if [[ -d /etc/configs/waybar ]]; then
    cp -r /etc/configs/waybar/. /home/shou/.config/waybar/
fi
if [[ -d /etc/configs/rofi ]]; then
    cp -r /etc/configs/rofi/. /home/shou/.config/rofi/
fi
chown -R shou:shou /home/shou
EOF
}

configure_system() {
    print_status "Configuring system..."

    # Live ISO uses archiso initramfs mounting; do not embed host disk UUIDs
    echo "# Static filesystem table for ShouArch live environment" | $SUDO tee "$ROOTFS/etc/fstab" >/dev/null

    # Set hostname
    echo "shouarch" | $SUDO tee "$ROOTFS/etc/hostname" >/dev/null || {
        print_error "Failed to set hostname"
        exit 1
    }

    # Enable multilib in target pacman.conf so pacman stays consistent
    if grep -q '^#\[multilib\]' "$ROOTFS/etc/pacman.conf"; then
        $SUDO sed -i '/^#\[multilib\]/{s/^#//;n;s/^#//}' "$ROOTFS/etc/pacman.conf"
    fi

    # Set locale
    $SUDO sed -i 's/^#en_US.UTF-8/en_US.UTF-8/' "$ROOTFS/etc/locale.gen" || {
        print_error "Failed to configure locale"
        exit 1
    }

    echo "LANG=en_US.UTF-8" | $SUDO tee "$ROOTFS/etc/locale.conf" >/dev/null || {
        print_error "Failed to set locale"
        exit 1
    }

    # Configure live-boot mkinitcpio with archiso hooks
    cat << 'EOF' | $SUDO tee "$ROOTFS/etc/mkinitcpio-archiso.conf" >/dev/null
MODULES=()
BINARIES=()
FILES=()
HOOKS=(base udev modconf archiso archiso_loop_mnt block filesystems keyboard)
COMPRESSION="zstd"
EOF

    # Enable services, generate locale, timezone, and build live initramfs
    cat << 'EOF' | $SUDO arch-chroot "$ROOTFS" bash || { print_error "Failed to configure system in chroot"; exit 1; }
set -e
systemctl enable NetworkManager
systemctl enable sshd
systemctl enable systemd-resolved

# Generate locale
locale-gen

# Set timezone
ln -sf /usr/share/zoneinfo/UTC /etc/localtime

# Build ArchISO live initramfs
mkinitcpio -c /etc/mkinitcpio-archiso.conf -k /boot/vmlinuz-linux -g /boot/initramfs-linux-live.img
EOF
}

create_squashfs() {
    print_status "Creating SquashFS..."

    # Check if rootfs exists and has content
    if [[ ! -d "$ROOTFS" ]] || [[ -z "$(ls -A "$ROOTFS")" ]]; then
        print_error "RootFS is empty or doesn't exist"
        exit 1
    fi

    local sfs_out="$ISO_DIR/${ARCHISO_BASEDIR}/x86_64/airootfs.sfs"
    $SUDO mksquashfs "$ROOTFS" "$sfs_out" -comp zstd -Xcompression-level 3 -b 1M -noappend -wildcards -e "var/cache/pacman/pkg/*" "boot/initramfs-linux-live.img" || {
        print_error "Failed to create SquashFS"
        exit 1
    }

    print_status "Generating SHA512 checksum for airootfs.sfs..."
    (cd "$ISO_DIR/${ARCHISO_BASEDIR}/x86_64" && sha512sum airootfs.sfs > airootfs.sha512)
}

setup_bootloaders() {
    print_status "Setting up bootloaders..."

    # Check if kernel and live initramfs exist
    if [[ ! -f "$ROOTFS/boot/vmlinuz-linux" ]]; then
        print_error "Kernel not found: $ROOTFS/boot/vmlinuz-linux"
        exit 1
    fi

    if [[ ! -f "$ROOTFS/boot/initramfs-linux-live.img" ]]; then
        print_error "Live initramfs not found: $ROOTFS/boot/initramfs-linux-live.img"
        exit 1
    fi

    # Copy kernel and live initramfs into archiso layout
    $SUDO cp "$ROOTFS/boot/vmlinuz-linux" "$ISO_DIR/${ARCHISO_BASEDIR}/boot/x86_64/vmlinuz-linux" || {
        print_error "Failed to copy kernel"
        exit 1
    }

    $SUDO cp "$ROOTFS/boot/initramfs-linux-live.img" "$ISO_DIR/${ARCHISO_BASEDIR}/boot/x86_64/initramfs-linux.img" || {
        print_error "Failed to copy initramfs"
        exit 1
    }

    # GRUB configuration (BIOS + UEFI + serial console support)
    cat > "$ISO_DIR/boot/grub/grub.cfg" << EOF
set timeout=5
set default=0

serial --speed=115200 --unit=0 --word=8 --parity=no --stop=1
terminal_input console serial
terminal_output console serial

menuentry "ShouArch Live" {
    linux /${ARCHISO_BASEDIR}/boot/x86_64/vmlinuz-linux archisobasedir=${ARCHISO_BASEDIR} archisolabel=${ISO_LABEL} boot=live quiet splash
    initrd /${ARCHISO_BASEDIR}/boot/x86_64/initramfs-linux.img
}

menuentry "ShouArch Live (Serial Console)" {
    linux /${ARCHISO_BASEDIR}/boot/x86_64/vmlinuz-linux archisobasedir=${ARCHISO_BASEDIR} archisolabel=${ISO_LABEL} boot=live console=tty0 console=ttyS0,115200n8
    initrd /${ARCHISO_BASEDIR}/boot/x86_64/initramfs-linux.img
}

menuentry "ShouArch Live (Safe Mode)" {
    linux /${ARCHISO_BASEDIR}/boot/x86_64/vmlinuz-linux archisobasedir=${ARCHISO_BASEDIR} archisolabel=${ISO_LABEL} boot=live systemd.unit=rescue.target console=tty0 console=ttyS0,115200n8
    initrd /${ARCHISO_BASEDIR}/boot/x86_64/initramfs-linux.img
}

menuentry "ShouArch Live (Debug Mode)" {
    linux /${ARCHISO_BASEDIR}/boot/x86_64/vmlinuz-linux archisobasedir=${ARCHISO_BASEDIR} archisolabel=${ISO_LABEL} boot=live systemd.log_level=debug systemd.log_target=console console=tty0 console=ttyS0,115200n8
    initrd /${ARCHISO_BASEDIR}/boot/x86_64/initramfs-linux.img
}
EOF
}

create_iso() {
    print_status "Creating hybrid BIOS/UEFI ISO with grub-mkrescue..."

    local sfs_out="$ISO_DIR/${ARCHISO_BASEDIR}/x86_64/airootfs.sfs"
    if [[ ! -f "$sfs_out" ]]; then
        print_error "SquashFS not found: $sfs_out"
        exit 1
    fi

    if [[ ! -f "$ISO_DIR/${ARCHISO_BASEDIR}/boot/x86_64/vmlinuz-linux" ]]; then
        print_error "Kernel not found in ISO directory"
        exit 1
    fi

    grub-mkrescue -o "$OUTPUT_FILE" "$ISO_DIR" -- -volid "$ISO_LABEL" -compliance iso_9660_level=3 || {
        print_error "Failed to create ISO"
        exit 1
    }

    print_status "ISO created: $OUTPUT_FILE"

    # Show size
    if [[ -f "$OUTPUT_FILE" ]]; then
        local size
        size=$(du -h "$OUTPUT_FILE" | cut -f1)
        print_status "ISO size: $size"
    else
        print_error "ISO file was not created"
        exit 1
    fi
}

main() {
    print_status "Starting ShouArch ISO build..."

    # Check if we're on Arch Linux
    if [[ ! -f "/etc/arch-release" ]]; then
        print_warning "This script is designed for Arch Linux. Proceed with caution."
    fi

    # Cleanup previous builds
    cleanup

    # Build steps
    check_dependencies
    prepare_directories
    prepare_pacman_conf
    install_base_system
    install_custom_packages
    copy_configurations
    setup_user
    configure_system
    create_squashfs
    setup_bootloaders
    create_iso

    print_status "Build completed successfully!"
    print_status "You can write the ISO to USB with:"
    echo "sudo dd if=$OUTPUT_FILE of=/dev/sdX bs=4M status=progress oflag=sync"
    echo ""
    print_status "Or test it in QEMU:"
    echo "qemu-system-x86_64 -m 4096 -cdrom $OUTPUT_FILE"
}

# Run main function
main "$@"