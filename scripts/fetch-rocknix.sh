#!/bin/bash
# Fetch the parts of ROCKNIX that the kernel build needs, at the pinned commit.
#   scripts/fetch-rocknix.sh SOC        (for example SM8550)
# Result: work/rocknix (a sparse checkout)
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
SOC=${1:?usage: fetch-rocknix.sh SOC}
. "$HERE/rocknix.lock"

D="$HERE/work/rocknix"
rm -rf "$D"; mkdir -p "$D"; cd "$D"
git init -q
git remote add origin https://github.com/ROCKNIX/distribution
git sparse-checkout init --no-cone
git sparse-checkout set \
  "/projects/ROCKNIX/devices/$SOC/" \
  "/projects/ROCKNIX/packages/linux/patches/" \
  "/projects/ROCKNIX/packages/linux/package.mk" \
  "/projects/ROCKNIX/packages/audio/alsa-ucm-conf/"
git fetch -q --depth 1 --filter=blob:none origin "$ROCKNIX_COMMIT"
git checkout -q FETCH_HEAD
echo "rocknix: $(git rev-parse --short HEAD) in $D"
ls "projects/ROCKNIX/devices/$SOC"
