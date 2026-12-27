#!/bin/bash
# Runs inside the new system while build-image.sh builds it.
set -euxo pipefail
G=/tmp/glyph
export DEBIAN_FRONTEND=noninteractive
. $G/glyph-handheld.conf

# 1. our own files: boot entry helper, first-start resize, greetd, fstab
cp -a $G/rootfs/. /
chmod 755 /usr/sbin/glyph-boot-update /usr/sbin/glyph-make-initrd /usr/lib/glyph-handheld/initrd-init /usr/sbin/glyph-boot-log /usr/sbin/glyph-wifi-from-boot /usr/sbin/glyph-grow-root /etc/kernel/postinst.d/zz-glyph-boot
cp $G/glyph-handheld.conf /etc/glyph-handheld.conf
cp $G/glyph-version.txt /etc/glyph-version.txt
echo glyph > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tglyph\n::1\t\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts

# 2. firmware: ROCKNIX's extra firmware for this SoC on top of Debian's,
#    and ROCKNIX's files for it (gamepad maps, hwdb)
cp -a $G/firmware/. /usr/lib/firmware/
[ -d $G/rocknix-files ] && cp -a $G/rocknix-files/. /
# sound profiles (ALSA UCM) with ROCKNIX's patches; kept from Debian's updates
if [ -d $G/ucm2 ]; then
  cp -a $G/ucm2/. /usr/share/alsa/ucm2/
  apt-mark hold alsa-ucm-conf
fi

# 3. a newer Mesa from backports when there is one (better Adreno support):
#    every Mesa package from there, now and with later updates, so they always match
mkdir -p /etc/apt/preferences.d
printf 'Package: src:mesa\nPin: release n=trixie-backports\nPin-Priority: 990\n' > /etc/apt/preferences.d/glyph-mesa
apt-get update
apt-get full-upgrade -y
dpkg-query -W -f='${Package} ${Version}\n' libgl1-mesa-dri mesa-vulkan-drivers

# 4. the kernel; its postinst hook writes the boot partition (/boot/efi here)
mkdir -p /boot/efi
GLYPH_IMAGE_BUILD=1 apt-get install -y $G/debs/linux-image-*.deb
GLYPH_IMAGE_BUILD=1 glyph-boot-update
ls -R /boot/efi/loader; cat /boot/efi/loader/entries/glyph.conf

# mmdebstrap installs no Recommends, and its setup file that says so is still there
# while this script runs (it goes at the end): so they are asked for by name here,
# else the image lacked what a normal install has (upower, cliphist, Steam's libraries)
REC="-o APT::Install-Recommends=true"

# 5. Glyph: labwc-glyph (arm64) and the desktop, kept on labwc-glyph like the ISO does
apt-get install -y --no-install-recommends $G/debs/labwc-glyph.deb
apt-get install -y $REC $G/debs/glyph-desktop.deb
# Glyph handheld's package: Arcade, the gamepad mouse, the login script, the updater
apt-get install -y $REC $G/debs/glyph-handheld.deb
# the SD slot's speed (SD_FAST) into the devicetree: /boot/efi is not a mount here
GLYPH_IMAGE_BUILD=1 glyph-sd-mode apply
case "$(dpkg-query -W -f='${Version}' labwc)" in *glyph*) ;; *) echo "labwc is not labwc-glyph" >&2; exit 1 ;; esac
mkdir -p /etc/apt/preferences.d
printf 'Package: labwc\nPin: version *glyph*\nPin-Priority: 1001\n' > /etc/apt/preferences.d/glyph-labwc
# labwc's own session is not offered
sed -i '/^\[Desktop Entry\]/a NoDisplay=true\nHidden=true' /usr/share/wayland-sessions/labwc.desktop 2>/dev/null || true

# 6. the user "glyph" (password "glyph"), signed in by itself with greetd
groups=$(for g in sudo video audio input render netdev bluetooth plugdev; do getent group $g >/dev/null && printf '%s,' $g; done)
useradd -m -s /bin/bash -G "${groups%,}" glyph
echo 'glyph:glyph' | chpasswd
for d in /etc/skel /home/glyph; do
  mkdir -p $d/.config/glyph
  # the built-in screen: turned and scaled (glyph-screens puts it back at every sign-in)
  echo "screen_${SCREEN}=on;;;${SCREEN_TRANSFORM};${SCREEN_SCALE}" >> $d/.config/glyph/glyph.conf
  # no password on the lock screen (no keyboard there); Settings -> Power & lock
  echo "lock_password=no" >> $d/.config/glyph/glyph.conf
  # the screen does not go off by itself (also the clock screen of the power button);
  # the power button turns it off. Settings -> Power & lock can set minutes again
  echo "screen_off=0" >> $d/.config/glyph/glyph.conf
  # the first start in desktop mode (then the mode you had last, unless START_MODE says one); Select+X: handheld mode
  echo "mode=desktop" >> $d/.config/glyph/glyph.conf
  # a second screen (USB-C): desktop there, this screen as touchpad (glyph-dock)
  echo "dock=touchpad" >> $d/.config/glyph/glyph.conf
done
chown -R glyph:glyph /home/glyph

# 7. language, services
sed -i 's/^# *\(en_US.UTF-8\)/\1/; s/^# *\(nl_BE.UTF-8\)/\1/' /etc/locale.gen
locale-gen
echo 'LANG=en_US.UTF-8' > /etc/default/locale
# the time zone (TIMEZONE in devices/DEVICE.conf; NTP sets the time itself)
if [ -n "${TIMEZONE:-}" ] && [ -f "/usr/share/zoneinfo/$TIMEZONE" ]; then
  ln -sf "/usr/share/zoneinfo/$TIMEZONE" /etc/localtime
  echo "$TIMEZONE" > /etc/timezone
fi
# greetd signs in through PAM (/etc/pam.d/greetd includes login)
[ -f /etc/pam.d/login ] && [ -f /etc/pam.d/greetd ] || { echo 'no PAM config for greetd' >&2; exit 1; }
systemctl enable greetd.service NetworkManager.service glyph-grow-root.service glyph-boot-log.service glyph-wifi-from-boot.service glyph-padmouse.service glyph-pad-layout.service glyph-powerd.service
# remote access (SSH) is off on a new handheld: everyone has the user glyph with the
# password glyph. Start -> System -> Remote access (glyph-remote) turns it on.
systemctl disable ssh.service ssh.socket 2>/dev/null || true
# greetd has tty1 for Glyph; no text login on it as well
systemctl mask getty@tty1.service
# power modes: glyph-powerd instead (power-profiles-daemon does nothing on ARM)
systemctl mask power-profiles-daemon.service
# keep the journal across starts
mkdir -p /var/log/journal
systemctl set-default graphical.target

# the RP6 has no battery-backed clock that Linux reads right (it started in
# April 2026): systemd moves the clock forward to this file's time at start,
# so it is never before the image was built (PAM refused 'password changed in
# future'); NTP sets it right once there is network
touch /usr/lib/clock-epoch

# extra programs for this device (EXTRA_APPS in devices/DEVICE.conf); one Debian
# does not have is skipped, not fatal
for app in ${EXTRA_APPS:-}; do
  apt-get install -y $REC "$app" && echo "extra: $app installed" || echo "extra: $app not available, skipped"
done

# RetroArch's emulators for every console, so old games play without internet on a new card.
# From RetroArch's own server, tried one by one (this runs on ARM64); one that does not come is
# fetched on the handheld with the first game for it, so it never stops the build
timeout 1800 runuser -u glyph -- env HOME=/home/glyph glyph-retro update --all ||
  echo "RetroArch: not every emulator is in this image"
runuser -u glyph -- env HOME=/home/glyph glyph-retro status || true
du -sh /home/glyph/.config/retroarch/cores || true

# Lutris, Wine with Mono and Gecko at the versions of assets.lock, from the files
# build-image.sh downloaded; the same script brings them up to date later
# (glyph-handheld-update). The device settings (SYSFS_AT_START, PIPEWIRE_QUANTUM)
# came with the package (its postinst runs apply-device).
/usr/lib/glyph-handheld/components install --from $G
/usr/lib/glyph-handheld/components status
cat /usr/lib/tmpfiles.d/glyph-device.conf 2>/dev/null || true

# Glyph's start-up screen (BOOT_SPLASH=yes): Plymouth with the theme from glyph's
# extras/boot, in Glyph's default colours (glyph-theme makes the palette)
if [ -d $G/boot-look ]; then
  apt-get install -y --no-install-recommends plymouth plymouth-label
  TH=$(mktemp -d)
  HOME=$TH XDG_CONFIG_HOME=$TH/.config glyph-theme --quick >/dev/null 2>&1 || true
  if [ -f $TH/.config/glyph/palette.env ]; then
    GLYPH_BOOT_SYSTEM=1 GLYPH_PALETTE=$TH/.config/glyph/palette.env GLYPH_BOOT_RES=1920x1080 \
      sh $G/boot-look/install-boot.sh plymouth || echo "boot look: install-boot.sh did not finish"
  else
    echo "boot look: no palette from glyph-theme"
  fi
  # without an initramfs of Debian's: only the theme setting, no rebuild
  [ -d /usr/share/plymouth/themes/glyph ] && plymouth-set-default-theme glyph
  echo "boot look: Plymouth theme $(plymouth-set-default-theme)"
  rm -rf "$TH" /var/lib/glyph-boot
fi

# what is in the image and why (also next to the image on the release)
mkdir -p /usr/share/glyph-handheld
python3 /tmp/glyph/package-report.py > /usr/share/glyph-handheld/packages.txt || true
apt-get clean
rm -rf /var/lib/apt/lists/*
