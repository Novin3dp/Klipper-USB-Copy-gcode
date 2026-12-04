#!/usr/bin/env bash
# Remove the USB G-code copy integration; copied G-code files are retained.
set -euo pipefail

as_root() {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

if [[ "$(id -u)" -ne 0 ]]; then
    command -v sudo >/dev/null 2>&1 || {
        echo "ERROR: sudo is required."
        exit 1
    }
    sudo -v
fi

echo "Removing Novin3dp USB G-code Auto Copy..."
as_root systemctl stop 'usb-gcode-copy@*.service' 2>/dev/null || true
as_root rm -f /etc/udev/rules.d/99-usb-gcode.rules
as_root rm -f /etc/systemd/system/usb-gcode-copy@.service
as_root systemctl daemon-reload
as_root udevadm control --reload-rules

# Remove application files from either supported layout.
as_root rm -f /usr/local/bin/usb-gcode-copy.sh
as_root rm -f /usr/local/lib/usb-gcode-copy-http.py
as_root rm -f /data/usb-gcode-copy/usb-gcode-copy.sh
as_root rm -f /data/usb-gcode-copy/usb-gcode-copy-http.py

read -r -p "Also delete the log and transfer history? [y/N]: " answer
if [[ "$answer" =~ ^[Yy]$ ]]; then
    as_root rm -f /var/log/usb-gcode-copy.log
    as_root rm -rf /var/lib/usb-gcode-copy
    as_root rm -f /data/usb-gcode-copy/usb-gcode-copy.log
    as_root rm -rf /data/usb-gcode-copy/state
fi

as_root rmdir /media/usbgcode 2>/dev/null || true
as_root rmdir /data/usb-gcode-copy/mnt 2>/dev/null || true
as_root rmdir /data/usb-gcode-copy 2>/dev/null || true

echo "Done. Files in printer_data/gcodes/USB/ were left untouched."
