#!/usr/bin/env bash
# Builds glyph-handheld_<version>_all.deb: the parts of Glyph handheld that change
# often and can be updated without a new image (glyph-handheld-update):
#   Arcade (glyph-games, its page and words, glyph-games-check), the gamepad mouse
#   (glyph-padmouse and its service), the login script (glyph-session-logged), Steam
#   (glyph-steam, /usr/games/steam), the updater itself, and two system settings: no
#   suspend (sleep.conf.d), more memory mappings for games (sysctl.d), and a check a minute
#   after the start that the screen came up right (display-check), and the start-up screen
#   kept until Glyph draws (splash, plymouth-quit*.service.d, greetd.service.d and a
#   sudoers line for the hand-over). Everything in package/.
# The boot files, kernel, fstab, greetd, udev and polkit rules stay in rootfs/: only
# a new image changes those.
#
#   scripts/build-deb.sh [OUTDIR]        (default: work/out)
# Version: the time of the last commit and its short hash, e.g. 2026.12.05.1225+g032a8f2,
# so a newer commit is always a higher version.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(realpath -m "${1:-work/out}")
STAMP=$(TZ=UTC git -c safe.directory="$PWD" log -1 --date=format-local:%Y.%m.%d.%H%M --format=%cd 2>/dev/null || TZ=UTC date +%Y.%m.%d.%H%M)
HASH=$(git -c safe.directory="$PWD" rev-parse --short=7 HEAD 2>/dev/null || echo local)
VER="${STAMP}+g${HASH}"
PKG=$(mktemp -d)
trap 'rm -rf "$PKG"' EXIT

cp -a package/. "$PKG/"
# the boot partition writer (kept in rootfs/ for the image, which installs the kernel
# before this package): with the package too, so handhelds get its fixes (kernel
# updates: the reserve kernel and the trial start)
install -D -m 755 rootfs/usr/sbin/glyph-boot-update "$PKG/usr/sbin/glyph-boot-update"
# the power modes (kept in rootfs/ for the image too): with the package, so handhelds
# get its fixes (Saver on the charger, the screen off)
install -D -m 755 rootfs/usr/sbin/glyph-powerd "$PKG/usr/sbin/glyph-powerd"
# the device settings and the fixed versions (Lutris, Wine ...): an update brings them,
# apply-device and components use them
mkdir -p "$PKG/usr/share/glyph-handheld/devices"
cp devices/*.conf "$PKG/usr/share/glyph-handheld/devices/"
cp assets.lock "$PKG/usr/share/glyph-handheld/assets.lock"
find "$PKG" -name '__pycache__' -prune -exec rm -rf {} +
find "$PKG/usr/share" "$PKG/usr/lib/systemd" -type f -exec chmod 644 {} +
chmod 755 "$PKG/usr/bin/"* "$PKG/usr/sbin/"* "$PKG/usr/games/"* "$PKG/usr/lib/glyph-handheld/"*
# sudo ignores a sudoers file that others can write or read
chmod 755 "$PKG/etc" "$PKG/etc/sudoers.d"
chmod 440 "$PKG/etc/sudoers.d/"*
mkdir -p "$PKG/DEBIAN"

cat > "$PKG/DEBIAN/control" <<EOF
Package: glyph-handheld
Version: $VER
Architecture: all
Maintainer: DRetro83 <DRetro83@users.noreply.github.com>
Section: games
Priority: optional
Depends: python3, python3-evdev, python3-xlib, glyph-desktop, curl, xz-utils, device-tree-compiler, libnotify-bin,
 libgtk2.0-0t64, libsdl3-0, libsdl3-image0, libsdl3-ttf0, libibus-1.0-5, libva2, libopenal1, libvpx9,
 libgl1, libice6, libsm6, libxtst6, libnm0, libavif16, steam-devices, libeatmydata1,
 squashfs-tools, xxhash
Recommends: lutris, gir1.2-webkit2-4.1, foot, retroarch
Homepage: https://github.com/DRetro83/glyph-handheld
Description: Glyph handheld: Arcade, the gamepad mouse and the login
 Arcade (glyph-games) shows your Lutris games in the Glyph look, made for the
 gamepad. glyph-padmouse makes the built-in gamepad a mouse, and rests while a
 game runs. glyph-handheld-update brings newer versions from GitHub.
 glyph-steam installs and starts Valve's ARM64 Steam client (the Recommends are
 the libraries it needs).
EOF

cat > "$PKG/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = configure ]; then
  # the newest settings for this device (devices/DEVICE.conf in the package); the old
  # file stays next to it. Images before DEVICE= are found by their DEVICE_NAME.
  C=/etc/glyph-handheld.conf
  if [ -f "$C" ]; then
    dev=$(sed -n 's/^DEVICE=//p' "$C" | tr -d '"' | tail -1)
    if [ -z "$dev" ]; then
      name=$(sed -n 's/^DEVICE_NAME=//p' "$C" | tr -d '"' | tail -1)
      for f in /usr/share/glyph-handheld/devices/*.conf; do
        [ "$(sed -n 's/^DEVICE_NAME=//p' "$f" | tr -d '"' | tail -1)" = "$name" ] && dev=$(basename "$f" .conf)
      done
    fi
    new=/usr/share/glyph-handheld/devices/$dev.conf
    if [ -n "$dev" ] && [ -f "$new" ] && ! cmp -s "$new" "$C"; then
      cp "$C" "$C.old"
      cp "$new" "$C"
      echo "glyph-handheld: new device settings in $C (the old ones: $C.old)"
    fi
    /usr/lib/glyph-handheld/apply-device || echo "glyph-handheld: apply-device did not finish"
  fi
  # Firefox: its own title bar (browser.tabs.inTitlebar 0), so the window gets Glyph's frame; a
  # default only, a choice in Firefox's settings stays. Glyph Web has more settings (no AI): its
  # own installer then puts both in this one file, so a file that is there already is left alone.
  P=/etc/firefox/policies/policies.json
  if [ ! -e "$P" ]; then
    install -d -m 755 /etc/firefox /etc/firefox/policies
    install -m 644 /usr/share/glyph-handheld/firefox-policies.json "$P"
  fi
  if [ -x /usr/share/glyph-web/install.sh ]; then /usr/share/glyph-web/install.sh settings >/dev/null || true; fi
  # the SD slot's speed (SD_FAST, glyph-sd-mode) into the devicetree on the boot partition
  /usr/sbin/glyph-sd-mode apply || true
  # e2scrub_reap only cleans up LVM snapshots, which a handheld has none of: it held
  # the start up for ~7 s (systemd-analyze blame on the RP6)
  if [ ! -e /etc/systemd/system/e2scrub_reap.service ]; then
    ln -s /dev/null /etc/systemd/system/e2scrub_reap.service
  fi
  # an old copy of the gamepad rule made by hand in /etc (only the rsinput line) wins
  # over the package's /usr/lib/udev/rules.d/61-glyph-gamepad.rules and made the
  # volume-up button (gpio-keys) a joystick, so labwc ignored it: away with it
  f=/etc/udev/rules.d/61-glyph-gamepad.rules
  if [ -f "$f" ] && grep -q 'rsinput-gamepad' "$f" && ! grep -q 'gpio-keys' "$f"; then
    rm -f "$f"
    echo "glyph-handheld: removed the old $f (the package's rule takes over)"
  fi
  # the journal at most 32 MB (journald.conf.d/glyph-handheld.conf): shrink it now,
  # the limit itself counts from the next start
  if [ -d /run/systemd/system ] && command -v journalctl >/dev/null; then
    journalctl --vacuum-size=32M >/dev/null 2>&1 || true
  fi
  # (Glyph 1.0.31 no longer installs Blueman and glyph-retire removes it; this stays for
  # a handheld where something else still needs it)
  # blueman-mechanism (Bluetooth manager's helper) started with the system: ~28 s of
  # reading the SD card while Glyph starts (43.6 s -> 16.1 s without it on the RP6).
  # D-Bus starts it on its own when blueman needs it. Only once, so your own choice
  # (systemctl enable blueman-mechanism) stays.
  M=/var/lib/glyph-handheld/blueman-boot-off
  if [ ! -e "$M" ]; then
    systemctl disable blueman-mechanism.service >/dev/null 2>&1 || true
    mkdir -p /var/lib/glyph-handheld && touch "$M"
  fi
  # the gamepad as a joystick (61-glyph-gamepad.rules), at once on a running handheld
  if [ -d /run/udev ] && command -v udevadm >/dev/null; then
    udevadm control --reload 2>/dev/null || true
    udevadm trigger --action=change --subsystem-match=input 2>/dev/null || true
  fi
  # the processor's top speed writable for glyph (tmpfiles.d/glyph-handheld.conf):
  # the screen off uses little power; at once on a running handheld
  if [ -d /run/systemd/system ]; then
    systemd-tmpfiles --create /usr/lib/tmpfiles.d/glyph-handheld.conf >/dev/null 2>&1 || true
  fi
  # the start-up screen: Shutting down … / Restarting … instead of Starting …, and the
  # bar that fills while starting (the screen now stays until Glyph draws)
  /usr/lib/glyph-handheld/plymouth-modes || true
  # more memory mappings for Wine/Proton games (80-glyph-handheld.conf), at once
  if [ -d /proc/sys/vm ]; then
    sysctl -q -p /usr/lib/sysctl.d/80-glyph-handheld.conf 2>/dev/null || true
  fi
  # images before the package had the unit in /etc: the package's one takes over
  f=/etc/systemd/system/glyph-padmouse.service
  if [ -f "$f" ] && grep -q '/usr/sbin/glyph-padmouse' "$f"; then rm -f "$f"; fi
  if [ -d /run/systemd/system ]; then
    systemctl daemon-reload || true
    # first the gamepad's copy (glyph-pad-layout), then what reads it
    systemctl enable glyph-pad-layout.service >/dev/null 2>&1 || true
    systemctl restart glyph-pad-layout.service || true
    systemctl reenable glyph-padmouse.service >/dev/null 2>&1 || true
    systemctl restart glyph-padmouse.service || true
    systemctl enable --now glyph-display-check.timer >/dev/null 2>&1 || true
    systemctl enable glyph-handheld-fan.service >/dev/null 2>&1 || true
    systemctl restart glyph-handheld-fan.service || true
    systemctl try-restart glyph-powerd.service || true
  else
    # building an image (no systemd running): only switch it on
    systemctl enable glyph-padmouse.service >/dev/null 2>&1 || true
    systemctl enable glyph-pad-layout.service >/dev/null 2>&1 || true
    systemctl enable glyph-display-check.timer >/dev/null 2>&1 || true
    systemctl enable glyph-handheld-fan.service >/dev/null 2>&1 || true
  fi
fi
exit 0
EOF

cat > "$PKG/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = remove ] && cmp -s /usr/share/glyph-handheld/firefox-policies.json /etc/firefox/policies/policies.json; then
  rm -f /etc/firefox/policies/policies.json
fi
if [ "$1" = remove ] && [ -d /run/systemd/system ]; then
  systemctl stop glyph-padmouse.service || true
  systemctl disable --now glyph-pad-layout.service >/dev/null 2>&1 || true
  systemctl disable glyph-padmouse.service >/dev/null 2>&1 || true
  systemctl disable --now glyph-display-check.timer >/dev/null 2>&1 || true
  systemctl disable --now glyph-handheld-fan.service >/dev/null 2>&1 || true
fi
exit 0
EOF
chmod 755 "$PKG/DEBIAN/postinst" "$PKG/DEBIAN/prerm"

mkdir -p "$OUT"
dpkg-deb --root-owner-group -Zxz --build "$PKG" "$OUT/glyph-handheld_${VER}_all.deb" >/dev/null
echo "$OUT/glyph-handheld_${VER}_all.deb"
