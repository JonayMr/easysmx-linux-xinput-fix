#!/bin/bash
# Apply the wired-USB XInput fix for EasySMX multi-mode controllers (confirmed: X10).
# Target: Omarchy (systemd-boot) / Arch. For other distros see README.md.
# Requires sudo and a reboot.
set -euo pipefail

echo "=== EasySMX wired XInput fix (Linux) ==="
echo "  1) blacklist hid_nintendo (prevents it claiming 057e:2009 during mode switch)"
echo "  2) usbcore.quirks=057e:2009:ikg,045e:028e:ik (delay-init + no-LPM/device-qualifier)"
echo "  3) rebuild boot image (omarchy-boot-rebuild)"
echo

sudo bash -c '
set -euo pipefail
echo "install hid_nintendo /bin/true" > /etc/modprobe.d/blacklist-hid-nintendo.conf
echo "[OK] /etc/modprobe.d/blacklist-hid-nintendo.conf"
omarchy-boot-cmdline set x10-xinput "usbcore.quirks=057e:2009:ikg,045e:028e:ik"
echo "[OK] cmdline: $(omarchy-boot-cmdline get x10-xinput)"
omarchy-boot-rebuild
echo "[OK] Boot image rebuilt"
'

echo
echo "Done. Reboot, then verify with:"
echo "  lsusb | grep -iE \"045e|057e|3537\"   # expect: 045e:028e Microsoft Corp. Xbox360 Controller"
echo
read -rp "Reboot now? [y/N]: " ans
if [[ "$ans" == [yY] ]]; then
  sudo reboot
fi
