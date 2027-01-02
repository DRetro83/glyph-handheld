#!/bin/bash
# Build an SD card image: Debian 13 (arm64) + the ROCKNIX kernel + Glyph.
#   sudo scripts/build-image.sh DEVICE        (for example rp6)
# Needs: work/out/linux-image-*.deb (scripts/build-kernel.sh), mmdebstrap,
# dosfstools, mtools, e2fsprogs, fdisk, xz-utils, curl. On a PC (not arm64)
# also qemu-user-static and binfmt-support.
# Result: work/out/glyph-handheld-DEVICE-DATE.img.xz
set -euo pipefail
export LC_ALL=C
HERE=$(cd "$(dirname "$0")/.." && pwd)
DEVICE=${1:?usage: build-image.sh DEVICE}
CONF="$HERE/devices/$DEVICE.conf"
[ -f "$CONF" ] || { echo "no devices/$DEVICE.conf" >&2; exit 1; }
. "$CONF"
. "$HERE/rocknix.lock"
. "$HERE/assets.lock"
[ "$(id -u)" = 0 ] || { echo "run as root (sudo)" >&2; exit 1; }

OUT="$HERE/work/out"
W="$HERE/work/image-$DEVICE"
rm -rf "$W"; mkdir -p "$W/stage/debs" "$W/stage/firmware"

# 1. what goes into the system besides Debian
ls "$OUT"/linux-image-*.deb >/dev/null || { echo "no kernel in work/out (run build-kernel.sh $SOC)" >&2; exit 1; }
cp "$OUT"/linux-image-*.deb "$W/stage/debs/"

asset() {   # asset RELEASE PATTERN -> download URL of the newest matching asset
  curl -fsSL ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} \
    "https://api.github.com/repos/DRetro83/glyph/releases/tags/$1" |
    python3 -c 'import json,re,sys; a=[x for x in json.load(sys.stdin)["assets"] if re.fullmatch(sys.argv[1], x["name"])]; a.sort(key=lambda x: x["updated_at"]); print(a[-1]["browser_download_url"])' "$2"
}
# Glyph itself: built from the newest main (GLYPH_REF), so the image has every
# change, not only the last released package
GLYPH_REF=${GLYPH_REF:-main}
git clone -q --depth 1 -b "$GLYPH_REF" https://github.com/DRetro83/glyph "$W/glyph-src"
(cd "$W/glyph-src" && bash extras/deb/build.sh "$W/glyph-deb" >/dev/null)
cp "$W"/glyph-deb/glyph-desktop_*_all.deb "$W/stage/debs/glyph-desktop.deb"
echo "glyph: $(git -C "$W/glyph-src" log -1 --format='%h %s')" | tee "$W/stage/glyph-version.txt"
curl -fsSL -o "$W/stage/debs/labwc-glyph.deb" "$(asset labwc-glyph 'labwc_.*\+glyph[0-9]+_arm64\.deb')"

# firmware from upstream linux-firmware that Debian 13 does not have yet
# (the Adreno 740 GPU: a740_sqe.fw, gmu_gen70200.bin), the list ROCKNIX uses
FWLIST="$HERE/work/rocknix/projects/ROCKNIX/devices/$SOC/config/kernel-firmware.dat"
if [ -f "$FWLIST" ]; then
  LF="linux-firmware-$LINUX_FIRMWARE_VERSION"
  curl -fsSL --retry 3 -o "$W/$LF.tar.xz" "https://cdn.kernel.org/pub/linux/kernel/firmware/$LF.tar.xz"
  mapfile -t want < <(grep -vE '^[[:space:]]*(#|$)' "$FWLIST" | sed "s|^|$LF/|")
  tar -C "$W" -xJf "$W/$LF.tar.xz" --wildcards "${want[@]}" || echo "(some listed files are not in $LF)"
  cp -a "$W/$LF/." "$W/stage/firmware/"
  rm -rf "$W/$LF" "$W/$LF.tar.xz"
  echo "linux-firmware $LINUX_FIRMWARE_VERSION:"; (cd "$W/stage/firmware" && find . -type f -o -type l | sort)
fi

curl -fsSL -o "$W/extra-firmware.tar.gz" "https://github.com/ROCKNIX/extra-firmware/archive/$EXTRA_FIRMWARE_COMMIT.tar.gz"
echo "$EXTRA_FIRMWARE_SHA256  $W/extra-firmware.tar.gz" | sha256sum -c -
tar -C "$W" -xzf "$W/extra-firmware.tar.gz"
cp -a "$W/extra-firmware-$EXTRA_FIRMWARE_COMMIT/$SOC/." "$W/stage/firmware/"

# sound profiles (ALSA UCM): alsa-ucm-conf with ROCKNIX's patches for the SoC;
# only the parts those patches touch go over Debian's ucm2 (the rest of the
# newer tree may need a newer alsa-lib than Debian 13 has)
UP="$HERE/work/rocknix/projects/ROCKNIX/packages/audio/alsa-ucm-conf"
if [ -d "$UP/patches/$SOC" ]; then
  git clone -q --depth 1 -b "v$ALSA_UCM_CONF_VERSION" https://github.com/alsa-project/alsa-ucm-conf "$W/ucm"
  for p in "$UP"/patches/*.patch "$UP/patches/$SOC"/*.patch; do patch -s -d "$W/ucm" -p1 < "$p"; done
  [ -d "$UP/sources/ucm2" ] && cp -a "$UP/sources/ucm2/." "$W/ucm/ucm2/"
  mkdir -p "$W/stage/ucm2"
  for d in $(grep -h '^+++ b/ucm2/' "$UP/patches/$SOC"/*.patch | sed 's|^+++ b/ucm2/||' | cut -d/ -f1-2 | sort -u) \
           codecs/wcd938x codecs/qcom-lpass lib/card-init.conf lib/ctl-remap.conf; do
    [ -e "$W/ucm/ucm2/$d" ] || continue
    mkdir -p "$W/stage/ucm2/$(dirname "$d")"
    cp -a "$W/ucm/ucm2/$d" "$W/stage/ucm2/$(dirname "$d")/"
  done
  # the names this device's sound card gets (UCM_CARDS in devices/*.conf)
  for c in ${UCM_CARDS:-}; do ln -sf "../../${UCM_PROFILE:?}" "$W/stage/ucm2/conf.d/${c%%/*}/${c#*/}.conf"; done
  (cd "$W/stage/ucm2" && find . | sort)
fi

# Wine for Windows games (WINE=yes in devices/*.conf): x86-64, WoW64 mode; Box64 runs it
if [ "${WINE:-}" = yes ]; then
  WT="wine-$WINE_VERSION-amd64-wow64.tar.xz"
  curl -fL --retry 3 -o "$W/stage/wine.tar.xz" "https://github.com/Kron4ek/Wine-Builds/releases/download/$WINE_VERSION/$WT"
  echo "wine: $WT sha256 $(sha256sum "$W/stage/wine.tar.xz" | cut -d' ' -f1)"
  [ -z "${WINE_SHA256:-}" ] || echo "$WINE_SHA256  $W/stage/wine.tar.xz" | sha256sum -c -
  # Wine Mono (.NET) and Gecko (web view), the versions this Wine asks for
  curl -fL --retry 3 -o "$W/stage/wine-mono.tar.xz" \
    "https://github.com/madewokherd/wine-mono/releases/download/wine-mono-$WINE_MONO_VERSION/wine-mono-$WINE_MONO_VERSION-x86.tar.xz" ||
  curl -fL --retry 3 -o "$W/stage/wine-mono.tar.xz" \
    "https://dl.winehq.org/wine/wine-mono/$WINE_MONO_VERSION/wine-mono-$WINE_MONO_VERSION-x86.tar.xz"
  for a in x86_64 x86; do
    curl -fL --retry 3 -o "$W/stage/wine-gecko-$a.tar.xz" \
      "https://dl.winehq.org/wine/wine-gecko/$WINE_GECKO_VERSION/wine-gecko-$WINE_GECKO_VERSION-$a.tar.xz"
  done
  (cd "$W/stage" && sha256sum wine-mono.tar.xz wine-gecko-*.tar.xz)
fi

# Lutris: its own .deb (LUTRIS_VERSION) instead of Debian's; Python only, so also for ARM
if [ -n "${LUTRIS_VERSION:-}" ]; then
  curl -fL --retry 3 -o "$W/stage/lutris.deb" \
    "https://github.com/lutris/lutris/releases/download/v$LUTRIS_VERSION/lutris_${LUTRIS_VERSION}_all.deb" ||
  curl -fL --retry 3 -o "$W/stage/lutris.deb" \
    "https://download.opensuse.org/repositories/home:/strycore/Debian_13/all/lutris_${LUTRIS_VERSION}_all.deb"
  dpkg-deb -f "$W/stage/lutris.deb" Package Version
fi

# Glyph Web: Firefox in the Glyph look (GLYPH_WEB=yes), its newest release. An extra: without it
# the image is still made, and the first update on the handheld brings it
if [ "${GLYPH_WEB:-}" = yes ]; then
  curl -fL --retry 3 -o "$W/stage/glyph-web.deb" https://github.com/DRetro83/glyph-web/releases/latest/download/glyph-web.deb &&
    dpkg-deb -f "$W/stage/glyph-web.deb" Package Version || { rm -f "$W/stage/glyph-web.deb"; echo "Glyph Web: no release, left out"; }
fi

# Glyph's start-up screen (BOOT_SPLASH=yes): the Plymouth theme from glyph's extras/boot
if [ "${BOOT_SPLASH:-}" = yes ]; then
  cp -a "$W/glyph-src/extras/boot" "$W/stage/boot-look"
fi

# ROCKNIX's files for this SoC (inputplumber gamepad maps, udev hwdb)
[ -d "$HERE/work/rocknix/projects/ROCKNIX/devices/$SOC/filesystem" ] &&
  cp -a "$HERE/work/rocknix/projects/ROCKNIX/devices/$SOC/filesystem" "$W/stage/rocknix-files"

cp -a "$HERE/rootfs" "$W/stage/rootfs"
# Glyph handheld's own package (Arcade, padmouse, the login script): built from this
# checkout, so a branch's image has that branch's package; later updates come from
# the release "glyph-handheld-deb" (glyph-handheld-update)
"$HERE/scripts/build-deb.sh" "$W/hh-deb"
cp "$W"/hh-deb/glyph-handheld_*_all.deb "$W/stage/debs/glyph-handheld.deb"
cp "$CONF" "$W/stage/glyph-handheld.conf"
cp "$HERE/scripts/setup-in-chroot.sh" "$W/stage/"
cp "$HERE/scripts/package-report.py" "$W/stage/"

# 2. Debian 13 with what a handheld desktop needs
PKGS=(
  systemd-sysv udev dbus dbus-user-session polkitd sudo locales console-setup keyboard-configuration
  systemd-timesyncd systemd-zram-generator kmod linux-base
  network-manager wpasupplicant iw rfkill wireless-regdb bluez ca-certificates curl
  pipewire-audio wireplumber alsa-ucm-conf alsa-utils
  libgl1-mesa-dri libegl-mesa0 mesa-vulkan-drivers
  firmware-qcom-soc firmware-atheros firmware-misc-nonfree
  wvkbd python3-evdev openssh-server systemd-boot-efi busybox-static cpio login libpam-systemd greetd cloud-guest-utils e2fsprogs dosfstools exfatprogs ntfs-3g
  python3 xdg-utils fonts-dejavu-core less nano
)
MIRROR="http://deb.debian.org/debian"
COMP="main contrib non-free non-free-firmware"
mmdebstrap --arch=arm64 --variant=apt --components="$COMP" \
  --include="$(IFS=,; echo "${PKGS[*]}")" \
  --customize-hook='mkdir -p "$1/tmp/glyph"' \
  --customize-hook="sync-in '$W/stage' /tmp/glyph" \
  --customize-hook='chroot "$1" /bin/bash /tmp/glyph/setup-in-chroot.sh' \
  --customize-hook='rm -rf "$1/tmp/glyph"' \
  trixie "$W/rootfs" \
  "deb $MIRROR trixie $COMP" \
  "deb $MIRROR trixie-updates $COMP" \
  "deb $MIRROR trixie-backports $COMP" \
  "deb http://security.debian.org/debian-security trixie-security $COMP"

# 3. the SD card image, laid out like ROCKNIX's: a FAT partition at 16 MiB
#    (\KERNEL and loader\entries for the ROCKNIX ABL), then the system
BOOT_MB=512
ROOT_MB=$(( $(du -sm --exclude=./boot/efi "$W/rootfs" | cut -f1) * 12 / 10 + 1024 ))
truncate -s ${BOOT_MB}M "$W/boot.img"
mkfs.vfat -F 32 -n GLYPH-BOOT "$W/boot.img" >/dev/null
mcopy -s -i "$W/boot.img" "$W/rootfs/boot/efi/"* ::
find "$W/rootfs/boot/efi" -mindepth 1 -delete
mkfs.ext4 -q -L glyph-root -d "$W/rootfs" "$W/root.img" ${ROOT_MB}M

IMG="$W/glyph-handheld-$DEVICE-$(date -u +%Y%m%d).img"
truncate -s $(( 16 + BOOT_MB + ROOT_MB + 1 ))M "$IMG"
sfdisk -q "$IMG" <<EOF
label: gpt
start=16MiB, size=${BOOT_MB}MiB, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name=glyph-boot
start=$(( 16 + BOOT_MB ))MiB, size=${ROOT_MB}MiB, type=B921B045-1DF0-41C3-AF44-4C6F280D3FAE, name=glyph-root
EOF
dd if="$W/boot.img" of="$IMG" bs=1M seek=16 conv=notrunc status=none
dd if="$W/root.img" of="$IMG" bs=1M seek=$(( 16 + BOOT_MB )) conv=notrunc status=none
sfdisk -l "$IMG"

xz -T0 -6 -f "$IMG"
mv "$IMG.xz" "$OUT/"
# what is in it, how big, and why (scripts/package-report.py)
cp "$W/rootfs/usr/share/glyph-handheld/packages.txt" "$OUT/$(basename "$IMG" .img)-packages.txt" || true
ls -la "$OUT"
