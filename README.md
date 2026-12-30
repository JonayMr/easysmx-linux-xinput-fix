# EasySMX multi-mode controller: fix XInput over USB cable on Linux

Fix for EasySMX multi-mode gamepads that **work as XInput over the 2.4G wireless dongle but fall back to DInput (or fail to switch) when connected by USB cable** on Linux.

**Confirmed on:** EasySMX X10 (wired + 2.4G dongle). The same failure mode has been reported for other EasySMX / ShanWan multi-mode controllers (see References), so this may apply to more models.

> Keywords: EasySMX X10 XInput Linux USB cable wired not working DInput yellow LED xpad 045e:028e 3537:1023 057e:2009 hid_nintendo usbcore.quirks Arch Omarchy Ubuntu Steam Proton

## Symptoms

- Over the **2.4G dongle** the controller is detected as an Xbox 360 pad (XInput) and works.
- Over **USB cable** the controller is detected as a generic HID/DInput gamepad (yellow LED) instead of XInput, so games/Proton expecting XInput don't get triggers/rumble/Xbox mapping.
- Trying the mode-switch combo (e.g. `B + Start`, hold ~3 s) makes the LED flash blue briefly, then it goes back to yellow/DInput.

## What Linux sees (example: EasySMX X10)

Wired, in DInput mode (the fallback):

```
ID 3537:1023 EasySMX EasySMX X10
3 HID interfaces: Gamepad (js/event) + Consumer Control + Keyboard
(no xpad, no 045e:028e)
```

While pressing the mode-switch combo (`journalctl -kf`), the device cycles like this:

```
1. 3537:1023  EasySMX X10 (DInput/HID)                     — yellow LED
2. USB disconnect
3. 057e:2009  Nintendo Co., Ltd. Pro Controller (Switch)   — brief blue flash
4. "unable to read config index 0 descriptor/start: -19"    — descriptor read fails
5. back to 3537:1023 (DInput)                               — yellow LED
```

`045e:028e` (Microsoft Xbox 360 / XInput) never shows up over cable.

## Root cause

The controller *does* attempt the XInput-capable mode during the switch, but Linux fails to read the USB configuration descriptor mid-transition (`-19` / `-ENODEV` while the device is morphing). The controller firmware then falls back to its DInput mode (`3537:1023`). 

Two things get in the way on a stock Linux setup:

1. `hid_nintendo` matches `057e:2009` (Nintendo Switch Pro Controller), which the controller briefly enumerates as during the mode switch.
2. The USB core rejects/aborts the descriptor read during the mode morph because there is no settle delay.

This is the same class of issue described in the reference gist for an EasySMX ESM-9013 (which fell back to an Android-mode ID) — different fallback ID, same mechanism.

## Fix (tested, working)

This was applied on **Omarchy (Arch Linux), kernel 7.3.11, systemd-boot**. The modprobe + cmdline parts are generic; only the bootloader command differs per distro (see below).

### 1. Block `hid_nintendo` from claiming the Switch Pro ID

```bash
echo 'install hid_nintendo /bin/true' | sudo tee /etc/modprobe.d/blacklist-hid-nintendo.conf
```

> Note: this disables `hid_nintendo` globally. If you use a real Nintendo controller, do not use this workaround (or use a more specific udev/module approach).

### 2. Add usbcore quirks for the mode-switch and XInput IDs

```text
usbcore.quirks=057e:2009:ikg,045e:028e:ik
```

Quirk flags (from the kernel `usbcore.quirks` parameter):
- `i` = `USB_QUIRK_DEVICE_QUALIFIER` (ignore device_qualifier failures)
- `k` = `USB_QUIRK_NO_LPM` (disable USB Link Power Management)
- `g` = `USB_QUIRK_DELAY_INIT` (**the important one**: 2 s delay after reading the device descriptor, giving the controller time to finish mode-switching before the config descriptor is read)

#### Omarchy (systemd-boot)

```bash
sudo omarchy-boot-cmdline set x10-xinput usbcore.quirks=057e:2009:ikg,045e:028e:ik
sudo omarchy-boot-rebuild
```

Verify:

```bash
omarchy-boot-cmdline get x10-xinput
```

#### Other distros

- **GRUB (Ubuntu/Debian/etc.)**: add the parameter to `GRUB_CMDLINE_LINUX` in `/etc/default/grub`, then `sudo update-grub`.
  ```text
  GRUB_CMDLINE_LINUX="... usbcore.quirks=057e:2009:ikg,045e:028e:ik"
  ```
- **systemd-boot (generic)**: add it to your `/etc/kernel/cmdline` or the appropriate `/etc/cmdline.d/*.conf` / loader entry, then rebuild your UKI/initramfs as your distro requires.
- **Raspberry Pi OS**: append to `/boot/firmware/cmdline.txt` (single line).

### 3. Reboot

```bash
sudo reboot
```

## Verify

After reboot, plug the controller in over USB cable:

```bash
lsusb | grep -iE '045e|057e|3537'
# expected:
# Bus XXX Device YYY: ID 045e:028e Microsoft Corp. Xbox360 Controller
```

```bash
lsmod | grep xpad
# xpad + ff_memless loaded
```

`/proc/bus/input/devices` should show:

```text
I: Bus=0003 Vendor=045e Product=028e Version=0110
N: Name="Microsoft X-Box 360 pad"
H: Handlers=eventXX jsX
B: KEY=7cdb000000000000 0 0 0 0
B: ABS=3003f
B: FF=107030000 0
```

Observed successful dmesg sequence after the fix:

```text
usb 3-3: new full-speed USB device number 7 using xhci_hcd
usb 3-3: New USB device found: idVendor=057e, idProduct=2009 ... Product: Pro Controller (Nintendo)
input: Nintendo Co., Ltd. Pro Controller ...
usb 3-3: USB disconnect, device number 7
usb 3-3: new full-speed USB device number 8 using xhci_hcd
usb 3-3: New USB device found: idVendor=045e, idProduct=028e ... Product: Xbox Wireless controller (Microsoft)
input: Microsoft X-Box 360 pad as ...
usbcore: registered new interface driver xpad
```

Result: real XInput over cable (`xpad`), with analog triggers, rumble/force-feedback (`ff_memless`) and standard Xbox mapping for games/Proton/SDL.

## Rollback

### Omarchy

```bash
sudo omarchy-boot-cmdline unset x10-xinput
sudo rm -f /etc/modprobe.d/blacklist-hid-nintendo.conf
sudo omarchy-boot-rebuild
sudo reboot
```

### Generic

Remove the `usbcore.quirks=...` kernel parameter you added, remove `/etc/modprobe.d/blacklist-hid-nintendo.conf`, rebuild your boot config/initramfs as needed, and reboot.

## Troubleshooting / notes

- If it still falls back to `3537:1023`, capture the log and try adding `r` (`USB_QUIRK_WINDOWS_CONFIG_REQ_SIZE`, asks for a 255-byte config descriptor like Windows does) to the Switch ID quirk, e.g. `057e:2009:ikgr`.
- The controller may also briefly expose other mode IDs while switching; the key observation is the `unable to read config index 0 descriptor/start: -19` on `057e:2009` followed by fallback. Adjust the quirked IDs to match what your device enumerates as.
- This fix is for the **wired USB** case. The 2.4G dongle on this controller already presented as `045e:028e` (XInput) natively.
- If you use the 2.4G dongle and get "stuck/held inputs": that is a different problem (usually 2.4 GHz packet loss). USB 3.x ports/cables/enclosures emit 2.4 GHz RF noise by proximity (not by logical USB bus), so moving the dongle onto a USB 2.0 extension cable away from active USB 3 devices/cables can help. Also check battery/BT interference.

## References

- [cihantuncer/fix-gamepad-linux.txt](https://gist.github.com/cihantuncer/67ba302a518e5cad70b2d07de87ae300) — "Fix EasySMX Wireless Multi-Mode Gamepad Force Feedback (Haptic) on Linux (Xbox 360 Mode with Full Features)" (ESM-9013 / ShanWan; same mechanism, different fallback ID). The `hid_nintendo` blacklist idea is from the DimasSolar comment on that gist.
- Linux kernel docs: `usbcore.quirks` (`Documentation/admin-guide/kernel-parameters.txt`).
