#!/bin/bash
# Runs inside the new system while build-image.sh builds it.
set -euxo pipefail
G=/tmp/glyph
export DEBIAN_FRONTEND=noninteractive
. $G/glyph-handheld.conf

# 1. our own files: boot entry helper, first-start resize, greetd, fstab
cp -a $G/rootfs/. /
chmod 755 /usr/sbin/glyph-boot-update /usr/sbin/glyph-make-initrd /usr/lib/glyph-handheld/initrd-init /usr/sbin/glyph-boot-log /usr/sbin/glyph-wifi-from-boot /usr/sbin/glyph-padmouse /usr/bin/glyph-handheld-power /usr/lib/glyph-handheld/glyph-session-logged /usr/sbin/glyph-grow-root /etc/kernel/postinst.d/zz-glyph-boot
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

# 5. Glyph: labwc-glyph (arm64) and the desktop, kept on labwc-glyph like the ISO does
apt-get install -y --no-install-recommends $G/debs/labwc-glyph.deb
apt-get install -y $G/debs/glyph-desktop.deb
# lighter: Glyph apps this device does without (LEAVE_OUT), and what only they needed
if [ -n "${LEAVE_OUT:-}" ]; then
  apt-get purge -y $LEAVE_OUT || true
  apt-get autoremove --purge -y
  # and they stay out when Glyph updates itself
  mkdir -p /etc/apt/preferences.d
  printf 'Package: %s\nPin: release *\nPin-Priority: -1\n' "$LEAVE_OUT" > /etc/apt/preferences.d/glyph-handheld-leave-out
fi
mkdir -p /etc/xdg
printf '[Default Applications]\napplication/pdf=firefox-esr.desktop\n' > /etc/xdg/mimeapps.list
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
  # desktop mode at every start (START_MODE); Select+X: handheld mode
  echo "mode=desktop" >> $d/.config/glyph/glyph.conf
  # a second screen (USB-C): desktop there, this screen as touchpad (glyph-dock)
  echo "dock=touchpad" >> $d/.config/glyph/glyph.conf
done
chown -R glyph:glyph /home/glyph

# 7. language, services
sed -i 's/^# *\(en_US.UTF-8\)/\1/; s/^# *\(nl_BE.UTF-8\)/\1/' /etc/locale.gen
locale-gen
echo 'LANG=en_US.UTF-8' > /etc/default/locale
# greetd signs in through PAM (/etc/pam.d/greetd includes login)
[ -f /etc/pam.d/login ] && [ -f /etc/pam.d/greetd ] || { echo 'no PAM config for greetd' >&2; exit 1; }
systemctl enable greetd.service NetworkManager.service glyph-grow-root.service glyph-boot-log.service glyph-wifi-from-boot.service glyph-padmouse.service ssh.service
# greetd has tty1 for Glyph; no text login on it as well
systemctl mask getty@tty1.service
# nothing working in the background on the SD card: no automatic apt runs, no
# manual-page index (there are no manuals), no ext4 scrubbing
systemctl mask apt-daily.timer apt-daily-upgrade.timer man-db.timer e2scrub_all.timer e2scrub_reap.service 2>/dev/null || true
# keep the journal across starts
mkdir -p /var/log/journal
systemctl set-default graphical.target

# the RP6 has no battery-backed clock that Linux reads right (it started in
# April 2026): systemd moves the clock forward to this file's time at start,
# so it is never before the image was built (PAM refused 'password changed in
# future'); NTP sets it right once there is network
touch /usr/lib/clock-epoch

# firmware: only what this device uses (FIRMWARE_* in devices/DEVICE.conf)
. /etc/glyph-handheld.conf
before=$(du -sm /lib/firmware | cut -f1)
for top in ${FIRMWARE_PRUNE:-}; do
  for d in /lib/firmware/$top/*/; do
    [ -d "$d" ] || continue
    rel=${d#/lib/firmware/}; rel=${rel%/}
    case " ${FIRMWARE_KEEP:-} " in *" $rel "*) ;; *) rm -rf "$d" ;; esac
  done
done
for d in ${FIRMWARE_DROP:-}; do rm -rf "/lib/firmware/$d"; done
echo "firmware: ${before} MB -> $(du -sm /lib/firmware | cut -f1) MB"
ls /lib/firmware/qcom /lib/firmware/ath12k 2>/dev/null

# what is in the image and why (also next to the image on the release)
mkdir -p /usr/share/glyph-handheld
python3 /tmp/glyph/package-report.py > /usr/share/glyph-handheld/packages.txt || true
apt-get clean
rm -rf /var/lib/apt/lists/*
