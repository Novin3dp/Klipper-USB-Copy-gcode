#!/usr/bin/env bash
# Offline-first installer for Novin3dp USB G-code Auto Copy.
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "============================================"
echo "  Novin3dp USB G-code Auto Copy installer"
echo "  Offline-first / no package downloads"
echo "============================================"

# Support both the classic CB1 non-root installer and FlyOS, where Klipper
# commonly runs as root and its data lives under /root/printer_data.
as_root() {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

for cmd in python3 systemctl udevadm findmnt mountpoint mount umount; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Required command is missing: $cmd"
        echo "No packages were installed. This installer does not download dependencies."
        exit 1
    fi
done

if [[ "$(id -u)" -ne 0 ]]; then
    if ! command -v sudo >/dev/null 2>&1; then
        echo "Required command is missing: sudo"
        exit 1
    fi
    echo "→ Administrator permission is required for system files."
    echo "  Enter the Linux password for user '$USER' (password typing is hidden)."
    if ! sudo -v; then
        echo "ERROR: sudo authentication failed. Check the Linux account password and sudo permissions."
        exit 1
    fi
fi
echo "  ✓ Administrator permission confirmed."

# Find the actual Klipper home instead of assuming it is under /home.
KLIPPER_HOME=""
CANDIDATES=()
if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
    CANDIDATES+=("/home/$SUDO_USER")
fi
if [[ -n "${HOME:-}" ]]; then
    CANDIDATES+=("${HOME%/}")
fi
CANDIDATES+=("/root")
for user_home in /home/*/; do
    [[ -d "$user_home" ]] && CANDIDATES+=("${user_home%/}")
done

for candidate in "${CANDIDATES[@]}"; do
    if [[ -n "$candidate" && -d "$candidate/printer_data/gcodes" ]]; then
        KLIPPER_HOME="$candidate"
        break
    fi
done

if [[ -z "$KLIPPER_HOME" ]]; then
    echo "Could not automatically find printer_data/gcodes."
    read -r -p "Enter the Klipper home directory (for example /root): " KLIPPER_HOME
    KLIPPER_HOME="${KLIPPER_HOME%/}"
    [[ -d "$KLIPPER_HOME/printer_data/gcodes" ]] || {
        echo "Directory $KLIPPER_HOME/printer_data/gcodes does not exist."
        exit 1
    }
fi

KLIPPER_USER="$(basename "$KLIPPER_HOME")"
echo "→ Klipper user: $KLIPPER_USER"
echo "→ Klipper home: $KLIPPER_HOME"
echo "→ Python: $(python3 --version)"
echo "→ Checking local USB filesystem support..."

if grep -qw vfat /proc/filesystems; then
    echo "  ✓ FAT32 support available"
else
    echo "  ! FAT32 kernel support was not detected"
fi
if grep -qw exfat /proc/filesystems; then
    echo "  ✓ exFAT kernel support available"
else
    echo "  ! exFAT kernel support not detected; FAT32 USB drives will still work"
    echo "    No exfatprogs package will be downloaded or installed."
fi
if grep -qw ntfs3 /proc/filesystems || command -v ntfs-3g >/dev/null 2>&1; then
    echo "  ✓ NTFS support available"
else
    echo "  ! NTFS support not detected; use FAT32/exFAT or install NTFS support separately"
fi

# Probe actual write access. FlyOS uses a read-only SquashFS root and
# provides writable application storage under /data.
can_write_dir() {
    local dir="$1"
    local probe="$dir/.usb-gcode-copy-write-test-$(date +%s)-$RANDOM"
    as_root mkdir -p "$dir" >/dev/null 2>&1 || return 1
    if as_root touch "$probe" >/dev/null 2>&1; then
        as_root rm -f "$probe" >/dev/null 2>&1 || true
        return 0
    fi
    return 1
}

if can_write_dir /usr/local/bin &&
   can_write_dir /usr/local/lib &&
   can_write_dir /var/lib &&
   can_write_dir /var/log &&
   can_write_dir /media; then
    PLATFORM="standard"
    BIN_DIR="/usr/local/bin"
    LIB_DIR="/usr/local/lib"
    STATE_DIR="/var/lib/usb-gcode-copy"
    LOG_FILE="/var/log/usb-gcode-copy.log"
    MOUNT_DIR="/media/usbgcode"
    echo "→ Platform profile: standard Linux (BTT Pi / CB1)"
elif can_write_dir /data; then
    PLATFORM="flyos"
    APP_DIR="/data/usb-gcode-copy"
    BIN_DIR="$APP_DIR"
    LIB_DIR="$APP_DIR"
    STATE_DIR="$APP_DIR/state"
    LOG_FILE="$APP_DIR/usb-gcode-copy.log"
    MOUNT_DIR="$APP_DIR/mnt"
    echo "→ Platform profile: read-only-root system with writable /data (FLY Mini Pad / FlyOS)"
else
    echo "ERROR: Standard paths are read-only and writable /data was not found."
    exit 1
fi

SCRIPT_PATH="$BIN_DIR/usb-gcode-copy.sh"
HTTP_HELPER_PATH="$LIB_DIR/usb-gcode-copy-http.py"
SERVICE_FILE="/etc/systemd/system/usb-gcode-copy@.service"

echo "→ Installing project files (offline; no apt or downloads)..."
as_root install -d -m 755 "$BIN_DIR" "$LIB_DIR" "$STATE_DIR" "$MOUNT_DIR" /etc/systemd/system /etc/udev/rules.d
as_root install -m 755 "$SRC_DIR/usb-gcode-copy.sh" "$SCRIPT_PATH"
as_root install -m 755 "$SRC_DIR/usb-gcode-copy-http.py" "$HTTP_HELPER_PATH"

as_root sed -i \
    -e "s|^USER_NAME=.*|USER_NAME=\"$KLIPPER_USER\"|" \
    -e "s|^USER_HOME=.*|USER_HOME=\"$KLIPPER_HOME\"|" \
    -e "s|^MNT=.*|MNT=\"$MOUNT_DIR\"|" \
    -e "s|^LOG=.*|LOG=\"$LOG_FILE\"|" \
    -e "s|^STATE_DIR=.*|STATE_DIR=\"$STATE_DIR\"|" \
    -e "s|^HTTP_HELPER=.*|HTTP_HELPER=\"$HTTP_HELPER_PATH\"|" \
    "$SCRIPT_PATH"

as_root install -m 644 "$SRC_DIR/usb-gcode-copy@.service" "$SERVICE_FILE"
as_root sed -i "s|__SCRIPT_PATH__|$SCRIPT_PATH|" "$SERVICE_FILE"
as_root install -m 644 "$SRC_DIR/99-usb-gcode.rules" /etc/udev/rules.d/99-usb-gcode.rules

as_root touch "$STATE_DIR/manifest" "$LOG_FILE"
as_root chmod 644 "$STATE_DIR/manifest" "$LOG_FILE"

as_root systemctl daemon-reload
as_root udevadm control --reload-rules
as_root udevadm trigger --subsystem-match=block --action=add >/dev/null 2>&1 || true

CFG="$KLIPPER_HOME/printer_data/config/printer.cfg"
NEED=""
if [[ -f "$CFG" ]]; then
    # Klipper configurations often provide these sections through mainsail.cfg
    # or fluidd.cfg included from printer.cfg.
    grep -RqsE '^[[:space:]]*\[display_status\]' "$(dirname "$CFG")" || NEED="$NEED [display_status]"
    grep -RqsE '^[[:space:]]*\[respond\]' "$(dirname "$CFG")" || NEED="$NEED [respond]"
else
    echo "!! printer.cfg was not found at $CFG"
fi

if [[ -n "$NEED" ]]; then
    echo
    echo "!! printer.cfg may be missing:$NEED"
    echo "   Add the missing sections (or confirm they are supplied by included files) and run FIRMWARE_RESTART."
fi

MCFG="$KLIPPER_HOME/printer_data/config/moonraker.conf"
if [[ -f "$MCFG" ]] && grep -q 'trusted_clients' "$MCFG"; then
    # Accept loopback CIDRs and all-IPv4 trust ranges that include 127.0.0.1.
    if ! grep -Eq '^[[:space:]]*(127\.0\.0\.1|127\.0\.0\.0/8|0\.0\.0\.0/0)([[:space:]]*(#.*)?)?$' "$MCFG"; then
        echo
        echo "!! moonraker.conf has trusted_clients but no entry covering 127.0.0.1."
        echo "   Local uploads may fail with HTTP 401/403."
    fi
fi

echo
echo "============================================"
echo "  Installation complete."
echo "  Platform: $PLATFORM"
echo "  Program:  $SCRIPT_PATH"
echo "  Log:      $LOG_FILE"
echo "  Target:   $KLIPPER_HOME/printer_data/gcodes/USB/"
echo "  No package manager or network was used."
echo "  Plug in a USB drive to test."
echo "============================================"
