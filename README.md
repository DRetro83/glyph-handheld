# Glyph handheld

**Debian 13 + the ROCKNIX kernel + [Glyph](https://github.com/DRetro83/glyph), on an SD card, for Qualcomm handhelds.**

ROCKNIX gives the hardware support: its kernel, patches, devicetrees and firmware.
Debian gives a normal system with `apt`. Glyph is the desktop on top.
Nothing of ROCKNIX's own system is used.

> **Status: first test builds.** The image is built automatically but has not
> been started on a device yet. Expect things to be missing.

## Devices

| Device | SoC | File |
|---|---|---|
| Retroid Pocket 6 | SM8550 (Snapdragon 8 Gen 2) | `devices/rp6.conf` |

## How it starts

The boot partition is laid out the way ROCKNIX lays out its own (release
20261101), so the **ROCKNIX ABL** (what ROCKNIX and Armada install) starts it:

- `\KERNEL`: a plain arm64 kernel Image
- `\loader\entries\glyph.conf`: the boot entry pointing at it, without a
  devicetree line
- `\dtbs\*.dtb`: the devicetrees, flat; the bootloader loads the one of the
  device model set in its menu (Volume Down at power-on)

No initramfs: the SD card, ext4 and the display are built into the kernel.
If ROCKNIX or Armada already starts from an SD card on your device, the
bootloader is in place: just write this image to an SD card instead.

## Use it

1. Download `glyph-handheld-rp6-DATE.img.xz` from the release **rp6**.
2. Write it to an SD card (Raspberry Pi Imager, balenaEtcher, or `xzcat … | sudo dd of=/dev/sdX bs=4M`).
3. Put the card in and power on. The first start makes the system fill the card.

Glyph starts by itself as the user **glyph**, password **glyph** (for `sudo` and
the lock screen). Change it: `passwd`.

## When it does not start

Put the SD card in a PC and open `glyph-log.txt` on the boot partition
(GLYPH-BOOT). It is written at every start, as soon as the system is up and
again a minute later. No file means it stopped before that: in the kernel or
while looking for the root partition.

## To test on the device

- [ ] it starts at all (OpenABL finds the entry, the kernel finds the root partition)
- [ ] the screen turned the right way (`screen_DSI-1` in `~/.config/glyph/glyph.conf`, or Settings → Display)
- [ ] GPU: `glxinfo -B` / `vulkaninfo --summary` show the Adreno 740
- [ ] touch, Wi-Fi, Bluetooth, sound (speakers, headphones), brightness, battery
- [ ] the gamepad (`evtest`); as mouse and keys on the desktop: still to be done
- [ ] suspend and wake up

## Build it yourself

On GitHub: **Actions → build → Run workflow**. Locally on Debian 13 (arm64, or a PC with cross tools):

```bash
scripts/fetch-rocknix.sh SM8550        # ROCKNIX's kernel parts, at the commit in rocknix.lock
scripts/build-kernel.sh SM8550         # -> work/out/linux-image-*.deb
sudo scripts/build-image.sh rp6        # -> work/out/glyph-handheld-rp6-*.img.xz
```

## How it is put together

| Part | Where it comes from |
|---|---|
| Kernel 7.3.5 | kernel.org, with ROCKNIX's patches applied in ROCKNIX's order |
| Kernel config, devicetrees | ROCKNIX `projects/ROCKNIX/devices/SM8550` (no built-in initramfs) |
| Firmware | Debian's `firmware-qcom-soc`, `firmware-atheros` + ROCKNIX `extra-firmware` |
| Gamepad maps, hwdb | ROCKNIX `devices/SM8550/filesystem` |
| System | Debian 13 (trixie) arm64, Mesa from backports when newer |
| Desktop | `glyph-desktop` and `labwc-glyph` (arm64) from the Glyph releases |
| Sign-in | greetd: Glyph starts by itself for the user glyph |
| Boot | a FAT partition `glyph-boot` at 16 MiB (`KERNEL`, boot entry, devicetrees) and an ext4 partition `glyph-root` |

A new kernel installed with `apt` lands on the boot partition by itself, as
`\KERNEL` (`/etc/kernel/postinst.d/zz-glyph-boot` → `glyph-boot-update`).

**Another device** with a chip ROCKNIX supports: add `devices/NAME.conf` with its
SoC, devicetree and screen.

## Licences

The scripts here: GPL-3.0, like Glyph. The kernel and ROCKNIX's patches: GPL-2.0.
Firmware files keep their own (often non-free) licences.
