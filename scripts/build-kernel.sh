#!/bin/bash
# Build the ROCKNIX kernel for one SoC as Debian packages (linux-image, linux-headers).
#   scripts/build-kernel.sh SOC        (for example SM8550)
# Needs work/rocknix (scripts/fetch-rocknix.sh). Result: work/out/linux-*.deb
# Builds natively on arm64, cross-compiles elsewhere (gcc-aarch64-linux-gnu).
set -euo pipefail
export LC_ALL=C
HERE=$(cd "$(dirname "$0")/.." && pwd)
SOC=${1:?usage: build-kernel.sh SOC}
. "$HERE/rocknix.lock"

R="$HERE/work/rocknix/projects/ROCKNIX"
PKG="$R/packages/linux"
DEV="$R/devices/$SOC"
[ -d "$DEV" ] || { echo "no ROCKNIX device $SOC in work/rocknix (run fetch-rocknix.sh $SOC)" >&2; exit 1; }
TARGET_CPU=$(sed -n 's/^ *TARGET_CPU="\(.*\)"/\1/p' "$DEV/options" | head -1)

W="$HERE/work/kernel"
mkdir -p "$W" "$HERE/work/out"
S="$W/linux-$KERNEL_VERSION"
rm -rf "$S"
if [ -n "${KERNEL_SRC:-}" ]; then
  # a kernel tree you already have (for example a git checkout of v$KERNEL_VERSION)
  rsync -a --exclude=.git "$KERNEL_SRC/" "$S/"
else
  TAR="$W/linux-$KERNEL_VERSION.tar.xz"
  if [ ! -f "$TAR" ]; then
    curl -fL --retry 3 -o "$TAR.part" "https://cdn.kernel.org/pub/linux/kernel/v${KERNEL_VERSION%%.*}.x/linux-$KERNEL_VERSION.tar.xz"
    mv "$TAR.part" "$TAR"
  fi
  echo "$KERNEL_SHA256  $TAR" | sha256sum -c -
  tar -C "$W" -xf "$TAR"
fi
[[ "$KERNEL_VERSION" != *.*.* ]] || grep -q "^SUBLEVEL = ${KERNEL_VERSION##*.}$" "$S/Makefile" || { echo "the kernel tree is not $KERNEL_VERSION" >&2; exit 1; }

# 1. ROCKNIX's patches, in the order its build applies them (scripts/unpack)
list=()
add() { for f in "$@"; do [ -f "$f" ] && list+=("$f"); done; return 0; }
add "$PKG"/patches/*.patch "$PKG"/patches/aarch64/*.patch
for d in $KERNEL_PATCH_DIRS; do add "$PKG/patches/$d"/*.patch; done
add "$PKG/patches/$KERNEL_VERSION"/*.patch "$PKG/patches/$KERNEL_VERSION/aarch64"/*.patch
for d in $KERNEL_PATCH_DIRS; do add "$DEV/patches/linux/$d"/*.patch; done
add "$DEV"/patches/linux/*.patch
echo "applying ${#list[@]} ROCKNIX patches"
for p in "${list[@]}"; do
  echo "  ${p#$HERE/work/rocknix/}"
  if grep -qE '^GIT binary patch$|^rename from|^rename to' "$p"; then
    git apply --directory="$S" -p1 --whitespace=nowarn --unsafe-paths <"$p"
  else
    sed -e "s#@TARGET_CPU@#$TARGET_CPU#g" -e "s#@DEVICE@#$SOC#g" "$p" | patch -s -d "$S" -p1
  fi
done

# 1b. our own patches for this SoC, on top of ROCKNIX's (patches/linux/SOC)
for p in "$HERE/patches/linux/$SOC"/*.patch; do
  [ -f "$p" ] || continue
  echo "  ${p#$HERE/}"
  patch -s -d "$S" -p1 < "$p"
done

# 2. ROCKNIX's devicetrees for this SoC, added to the kernel's list so that
#    "make dtbs" builds them (ROCKNIX names them on its make line instead)
rsync -a "$DEV/linux/dts/" "$S/arch/arm64/boot/dts/"
for f in "$DEV"/linux/dts/*/*.dts; do
  vendor=$(basename "$(dirname "$f")"); dtb=$(basename "$f" .dts).dtb
  mk="$S/arch/arm64/boot/dts/$vendor/Makefile"
  grep -qw "$dtb" "$mk" || echo "dtb-y += $dtb" >> "$mk"
done

# 3. ROCKNIX's config, made fit for Debian:
#    no built-in initramfs (Debian boots straight from the root partition),
#    the Wi-Fi regulatory database inside the kernel (cfg80211 is built in and
#    asks for it before the root partition is there), no debug info (small packages),
#    a built-in command line for when the bootloader passes none (it is used only then),
#    the display driver (msm) as a module: built in, it stops the RP6 before
#    userspace starts; as a module Debian loads it, and its log can be read
cp "$DEV/linux/linux.aarch64.conf" "$S/.config"
mkdir -p "$S/external-firmware"
cp /lib/firmware/regulatory.db /lib/firmware/regulatory.db.p7s "$S/external-firmware/"
cd "$S"
# each build its own name (rocknix.lock: KERNEL_BUILD): 7.3.5-glyph, 7.3.5-glyph2 …
LOCALV=-glyph; [ "${KERNEL_BUILD:-1}" -gt 1 ] && LOCALV="-glyph$KERNEL_BUILD"
scripts/config --set-str CONFIG_INITRAMFS_SOURCE "" \
               --set-str CONFIG_DEFAULT_HOSTNAME "glyph" \
               --set-str CONFIG_LOCALVERSION "$LOCALV" \
               --disable CONFIG_LOCALVERSION_AUTO \
               --set-str CONFIG_EXTRA_FIRMWARE "regulatory.db regulatory.db.p7s" \
               --set-str CONFIG_EXTRA_FIRMWARE_DIR "external-firmware" \
               --disable CONFIG_DEBUG_INFO \
               --disable CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT \
               --disable CONFIG_DEBUG_INFO_DWARF4 \
               --disable CONFIG_DEBUG_INFO_DWARF5 \
               --enable CONFIG_DEBUG_INFO_NONE \
               --module CONFIG_DRM_MSM \
               --set-str CONFIG_CMDLINE "root=PARTLABEL=glyph-root rw rootwait console=tty0 earlycon=efifb keep_bootcon loglevel=7"

MAKE=(make ARCH=arm64 -j"$(nproc)" DTC_FLAGS=-@)
[ "$(uname -m)" = aarch64 ] || MAKE+=(CROSS_COMPILE=aarch64-linux-gnu-)
"${MAKE[@]}" olddefconfig
grep -q '^CONFIG_INITRAMFS_SOURCE=""' .config
# -d: the build dependencies are checked by the workflow, not by dpkg (cross builds)
"${MAKE[@]}" KDEB_PKGVERSION="$KERNEL_VERSION-${KERNEL_BUILD:-1}" DPKG_FLAGS=-d bindeb-pkg

mv "$W"/linux-image-*.deb "$W"/linux-headers-*.deb "$HERE/work/out/"
rm -f "$W"/linux-libc-dev_*.deb "$W"/*-dbg_*.deb
ls -la "$HERE/work/out"
