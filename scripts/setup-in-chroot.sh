#!/bin/bash
# Runs inside the new system while build-image.sh builds it.
set -euxo pipefail
G=/tmp/glyph
export DEBIAN_FRONTEND=noninteractive
. $G/glyph-handheld.conf

# 1. our own files: boot entry helper, first-start resize, greetd, fstab
cp -a $G/rootfs/. /
chmod 755 /usr/sbin/glyph-boot-update /usr/sbin/glyph-make-initrd /usr/lib/glyph-handheld/initrd-init /usr/sbin/glyph-boot-log /usr/sbin/glyph-wifi-from-boot /usr/bin/glyph-handheld-power /usr/sbin/glyph-grow-root /etc/kernel/postinst.d/zz-glyph-boot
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
# Glyph handheld's package: Arcade, the gamepad mouse, the login script, the updater
apt-get install -y $G/debs/glyph-handheld.deb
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
systemctl enable greetd.service NetworkManager.service glyph-grow-root.service glyph-boot-log.service glyph-wifi-from-boot.service glyph-padmouse.service glyph-powerd.service ssh.service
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
  apt-get install -y "$app" && echo "extra: $app installed" || echo "extra: $app not available, skipped"
done

# Lutris' own .deb (LUTRIS_VERSION in assets.lock) over Debian's older one
if [ -f $G/lutris.deb ]; then
  apt-get install -y $G/lutris.deb
  dpkg-query -W lutris
fi

# PipeWire's smallest block for this sound chip (PIPEWIRE_QUANTUM in devices/DEVICE.conf)
if [ -n "${PIPEWIRE_QUANTUM:-}" ]; then
  mkdir -p /usr/share/pipewire/pipewire.conf.d /usr/share/pipewire/pipewire-pulse.conf.d
  printf '# glyph-handheld image (PIPEWIRE_QUANTUM)\ncontext.properties = {\n    default.clock.min-quantum = %s\n}\n' \
    "$PIPEWIRE_QUANTUM" > /usr/share/pipewire/pipewire.conf.d/50-glyph-handheld.conf
  printf '# glyph-handheld image (PIPEWIRE_QUANTUM)\npulse.properties = {\n    pulse.min.req = %s/48000\n    pulse.min.frag = %s/48000\n    pulse.min.quantum = %s/48000\n}\n' \
    "$PIPEWIRE_QUANTUM" "$PIPEWIRE_QUANTUM" "$PIPEWIRE_QUANTUM" > /usr/share/pipewire/pipewire-pulse.conf.d/50-glyph-handheld.conf
fi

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

# settings under /sys at every start (SYSFS_AT_START in devices/DEVICE.conf: path=value ...)
if [ -n "${SYSFS_AT_START:-}" ]; then
  { echo "# from devices/*.conf SYSFS_AT_START (glyph-handheld image)"
    for kv in $SYSFS_AT_START; do echo "w /sys/${kv%%=*} - - - - ${kv#*=}"; done
  } > /usr/lib/tmpfiles.d/glyph-device.conf
  cat /usr/lib/tmpfiles.d/glyph-device.conf
fi

# Windows games (WINE=yes): Wine x86-64 (WoW64) in /opt/wine, run on ARM by Box64
if [ -f $G/wine.tar.xz ]; then
  # Box64: the newer one from Debian testing (trixie's is old); only that package from there
  echo "deb http://deb.debian.org/debian forky main" > /etc/apt/sources.list.d/glyph-box64.list
  printf 'Package: box64\nPin: release n=forky\nPin-Priority: 990\n\nPackage: *\nPin: release n=forky\nPin-Priority: -1\n' > /etc/apt/preferences.d/glyph-box64
  apt-get update
  apt-get install -y box64 || apt-get install -y box64/trixie
  box64 --version || true
  # the ARM libraries Box64 hands Wine's x86-64 side (X11 through Xwayland, sound, Vulkan, fonts, TLS)
  for p in xwayland libx11-6 libxext6 libxrender1 libxrandr2 libxinerama1 libxcursor1 libxi6 libxcomposite1 \
           libxfixes3 libxxf86vm1 libfreetype6 libfontconfig1 libvulkan1 libgl1 libegl1 libasound2t64 \
           libpulse0 libgnutls30t64 libdbus-1-3 libudev1 libsdl2-2.0-0 fonts-liberation2; do
    apt-get install -y --no-install-recommends "$p" || echo "wine: $p not available, skipped"
  done
  apt-get install -y --no-install-recommends xz-utils
  rm -rf /opt/wine; mkdir -p /opt
  tar -C /opt -xJf $G/wine.tar.xz
  mv /opt/wine-*-amd64-wow64 /opt/wine
  # Wine Mono and Gecko shared in Wine's own data folder: no dialogs, nothing per prefix
  mkdir -p /opt/wine/share/wine/mono /opt/wine/share/wine/gecko
  [ -f $G/wine-mono.tar.xz ] && tar -C /opt/wine/share/wine/mono -xJf $G/wine-mono.tar.xz
  for a in x86_64 x86; do
    [ -f $G/wine-gecko-$a.tar.xz ] && tar -C /opt/wine/share/wine/gecko -xJf $G/wine-gecko-$a.tar.xz
  done
  ls /opt/wine/share/wine/mono /opt/wine/share/wine/gecko
  # wine, wineserver ...: Box64 runs the x86-64 programs; the small scripts (winecfg ...)
  # call the wine next to them, so they are linked
  for f in /opt/wine/bin/*; do
    n=$(basename "$f")
    if [ "$(head -c 4 "$f" | tail -c 3)" = ELF ]; then
      printf '#!/bin/sh\n# Wine (x86-64) on ARM through Box64 (glyph-handheld image); Box64 quiet unless asked\nexport BOX64_LOG="${BOX64_LOG:-0}" BOX64_NOBANNER="${BOX64_NOBANNER:-1}"\nexec box64 /opt/wine/bin/%s "$@"\n' "$n" > /usr/local/bin/$n
      chmod 755 /usr/local/bin/$n
    else
      ln -sf "$f" /usr/local/bin/$n
    fi
  done
  ls -l /usr/local/bin
  # x86-64 Linux programs started directly also go to Box64 (when its package has no rule)
  if ! ls /usr/lib/binfmt.d/*box64* /etc/binfmt.d/*box64* >/dev/null 2>&1; then
    mkdir -p /usr/lib/binfmt.d
    printf ':box64:M::\\x7fELF\\x02\\x01\\x01\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x02\\x00\\x3e\\x00:\\xff\\xff\\xff\\xff\\xff\\xfe\\xfe\\x00\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xff\\xfe\\xff\\xff\\xff:/usr/bin/box64:\n' > /usr/lib/binfmt.d/box64.conf
  fi
  # Lutris: this Wine ("System") for Windows games, also for the user made later
  for d in /etc/skel /home/glyph; do
    mkdir -p $d/.config/lutris/runners
    [ -f $d/.config/lutris/runners/wine.yml ] || printf 'wine:\n  version: system\n' > $d/.config/lutris/runners/wine.yml
  done
  chown -R glyph:glyph /home/glyph/.config
fi

# what is in the image and why (also next to the image on the release)
mkdir -p /usr/share/glyph-handheld
python3 /tmp/glyph/package-report.py > /usr/share/glyph-handheld/packages.txt || true
apt-get clean
rm -rf /var/lib/apt/lists/*
