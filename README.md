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

The **ROCKNIX ABL** (what ROCKNIX and Armada install) starts the EFI program
`\EFI\BOOT\BOOTAA64.EFI` on the SD card (its debug output shows this: ABL mode
Debug, in its menu, Volume Down at power-on). It hands that program neither our
command line nor a devicetree we can count on, so it is **systemd-boot**, which
starts the kernel with ours:

- `\EFI\BOOT\BOOTAA64.EFI`: systemd-boot
- `\glyph\linux.efi`: the kernel
- `\dtbs\*.dtb`: the devicetrees
- `\loader\entries\glyph.conf`: kernel, devicetree and command line

No initramfs: the SD card, ext4 and the display are built into the kernel.

## Use it

1. Download `glyph-handheld-rp6-DATE.img.xz` from the release **rp6**.
2. Write it to an SD card (Raspberry Pi Imager, balenaEtcher, or `xzcat … | sudo dd of=/dev/sdX bs=4M`).
3. Put the card in and power on. The first start makes the system fill the card.

**Wi-Fi without a keyboard**: before starting, put a file `wifi.txt` on the
boot partition (GLYPH-BOOT) with the lines `SSID=…` and `PASSWORD=…`. The
RP6 connects, removes the file and writes its address to `wifi-result.txt`.
Then `ssh glyph@ADDRESS` works (password glyph): using `wifi.txt` turns SSH on.

**Remote access (SSH) is off** on a new handheld, because everyone has the same user and
password. Start → System → **Remote access** (`glyph-remote`) turns it on, shows the
`ssh glyph@…` line to type on your pc, and changes your password.

Glyph starts by itself as the user **glyph**, password **glyph** (for `sudo` and
the lock screen). Change it: `passwd`.

**Arcade** (Start → Arcade, or Super+G): your Lutris games in the Glyph look,
made for the gamepad, in handheld mode and in desktop mode. D-pad, A plays, B back,
X installs a game from lutris.net, Y searches, L1 the menu, R1 the category, L2/R2 by
letter, Select letters or Lutris' pictures. GOG games show their version and Steam
games when an update is ready. In its menu, *Start-up* opens it at login, also only in
handheld mode, like a console. `glyph-games-check` says whether everything is in place.
Only on the handheld image: it is not part of Glyph itself.

**Windows games**: Wine (Kron4ek's plain x86-64 build in the WoW64 mode, `WINE_VERSION` in
`assets.lock`) is in `/opt/wine`, and Box64 runs it on the ARM chip; `wine`, `winecfg` and the
rest are in `/usr/local/bin`. Lutris uses it as its Wine ("System"), so Windows games from
GOG and others install and start from Lutris and Arcade. Light and older games run well;
heavy new games are slow, and games with anti-cheat do not start.

**Steam**: Valve's own ARM64 Steam client (no emulation for Steam itself), from Valve's
update list: the public beta, the only channel that has it. It is not in the image (it is
big and updates itself): the first start of **Steam** (Start, or the Steam button in Arcade's
menu) opens a terminal that installs it in `~/.local/share/Steam`, without a password, and
then starts it. `glyph-steam` does this: the client is checked against the sha256 in Valve's
list, and the newest Proton-GE for ARM64 (with FEX in it) against its sha512. Windows games
run with Proton for ARM64: in Steam, a game's Properties → Compatibility → GE-Proton (aarch64)
or Proton Experimental (ARM64). Arcade's button opens Big Picture, made for the gamepad; the
gamepad mouse rests then, and while any Steam game runs. Lutris finds Steam and its games
through `steam` (`/usr/games/steam` starts glyph-steam), so they come in Arcade too.
`glyph-steam check` says whether the client finds all its libraries (they are Recommends of
the package), `glyph-steam proton` brings a newer Proton-GE, `glyph-steam remove` takes Steam
away and keeps your games and saves. Space: the client about 325 MB, Proton-GE about 2.1 GB. Native Linux games (built
for x86 PCs) run with Steam's FEX tool, which needs an x86 system: the install also brings FEX's
Ubuntu 24.04 RootFS (about 500 MB download, 1.4 GB unpacked, checked against its XXH3) to
`~/.local/share/fex-emu/RootFS` and links it where Steam looks (`/usr/share/guestos/fex-mesa`,
through `fex-link` with sudo, no password). `glyph-steam fex` brings a newer one. Docked, Glyph
makes the monitor the main screen for X11 programs, so games size themselves to it.

After a Glyph update (`glyph-update`), Glyph's fresh settings get the handheld's own lines back
at once (`/etc/glyph/setup-user.d/50-glyph-handheld` runs `user-config`, Glyph 1.0.23+): touch on
the built-in screen, the power button, Super+L. No new login needed.

**Updates without a new image**: Start → System → **Update handheld** (`glyph-handheld-update`,
also in Arcade's menu) brings everything up to date in one go, with one password:
- the package `glyph-handheld` (built from `package/` by `scripts/build-deb.sh`, put on the
  release **glyph-handheld-deb** by every change on main): Arcade, the gamepad mouse, the
  login script, glyph-steam, the device settings (`devices/*.conf`) and the fixed versions (`assets.lock`);
- Debian's updates (`apt full-upgrade`, your own changes to settings files kept);
- Lutris, Wine, Wine Mono and Gecko at the versions of `assets.lock`
- [Glyph Web](https://github.com/DRetro83/glyph-web) (Firefox in the Glyph look, without AI), its newest release; taken away with apt, it stays away
  (`/usr/lib/glyph-handheld/components`, the same script the image build uses);
- the device settings: settings under /sys at every start, PipeWire, the start-up options
  (`/usr/lib/glyph-handheld/apply-device`, run by the package);
- Glyph itself (`glyph-update`).

Once a day at login a message says when there is something new. Only the partitions, the
start-up screen and a first install of the kernel come with a new image.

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
- [x] the gamepad as a mouse on the desktop (glyph-padmouse): left stick moves,
  right stick scrolls, B click (after the D-pad: Enter, it chooses), A right click, X middle click, **Y** Start,
  **Home** (bottom left) the power menu, **Select+A** quick settings, **Select+L1/R1** the workspace before/after, **Select+Start** on/off,
  **Select+Y** shows or hides the on-screen keyboard, D-pad = arrow keys, Start = Enter,
  L1/R1 = back/forward (like the side buttons of a mouse)
- [ ] Start → System → **Gamepad buttons** (glyph-gamepad): every action on another button or Select+button,
  also Terug, M1/M2 (the back), L2/R2, L3/R3; it works at once; **Select+Start held 5 s** puts everything back
  own actions: **+ Keys** (a combination such as ctrl+c, alt+tab, f11) and **+ App** (an app from Start) on a button
- [ ] Arcade: `glyph-games-check` all OK; Arcade opens in both modes; Start-up in handheld mode opens it at login; Super+G with a keyboard
- [ ] the gamepad mouse rests while a game from Arcade (glyph-games) runs, and comes back when it is over
- [ ] `wine --version` answers; a Windows game from Lutris starts (Wine "System")
- [ ] Steam: the first start installs it (`glyph-steam check` all found); signing in; a
  Windows game with GE-Proton (aarch64) starts; Arcade's Steam button opens Big Picture and the
  gamepad works there; Lutris → Steam shows the installed Steam games
- [ ] the screen does not hang after some minutes (`cat /sys/devices/system/cpu/cpu0/cpuidle/state1/disable` is 1)
- [ ] handheld mode (glyph-mode; the first start in desktop mode, then the mode you had last: START_MODE in devices/rp6.conf): apps fill the screen, a start screen
  with big tiles, swipes from the edges; **Select+X** switches to the desktop and back
- [ ] the keyboard comes up by itself in a text field (glyph-osk)
- [ ] a second screen over USB-C: the desktop there, this screen as touchpad (glyph-dock)
- [ ] a PIN on the lock screen (Settings → Power & lock → Set a PIN)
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
| Boot | a FAT partition `glyph-boot` at 16 MiB (EFI kernel, devicetrees, cmdline.txt) and an ext4 partition `glyph-root` |

A new kernel installed with `apt` lands on the boot partition by itself, as
`\glyph\linux.efi` (`/etc/kernel/postinst.d/zz-glyph-boot` → `glyph-boot-update`).

**Kernel updates** come with `glyph-handheld-update`: every kernel build has its own
name (`rocknix.lock`: `KERNEL_BUILD`; 7.3.5-glyph, 7.3.5-glyph2 …) and is published on
the release `glyph-handheld-kernel-sm8550`. A handheld that does not have that build
installs it; `glyph-boot-update` keeps the kernel before as a reserve
(`\glyph\previous`, entry `glyph-previous.conf`) and starts the new one on trial
(`glyph+3.conf`: systemd-boot counts the tries down by renaming the file). Two minutes
after a start with Glyph running on it, `boot-good` confirms it (`glyph.conf`). When
the three tries run out, the entry goes last and the reserve starts. The RP6's firmware
gives Linux no EFI variables, so this is done with file names, not systemd's own boot
assessment. To ship a kernel: raise `KERNEL_BUILD` (or change the kernel), merge to main.

**Another device** with a chip ROCKNIX supports: add `devices/NAME.conf` with its
SoC, devicetree and screen.

## Licences

The scripts here: GPL-3.0, like Glyph. The kernel and ROCKNIX's patches: GPL-2.0.
Firmware files keep their own (often non-free) licences.
RetroArch's emulators ("cores") in the image come unchanged from buildbot.libretro.com; each keeps
its own licence (some are for non-commercial use only), the sources are at github.com/libretro.
