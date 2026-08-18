#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Preinstall Waydroid into the rootfs.
#
# trixie has no waydroid package, so pull the needed .deb files from the
# sid suite of the configured Debian mirror (same version set that was
# validated on device) and install them inside the rootfs via dpkg.
# The Android system/vendor images are NOT bundled (about 2.9 GB);
# they are downloaded on first use with: waydroid init -s GAPPS -f

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

rootfs=${1:-$ROOTFS_DIR}
rootfs=$(realpath -m "$rootfs")
qemu=/usr/bin/qemu-aarch64-static
[[ -x $rootfs$qemu ]] || die "qemu-aarch64-static is missing in rootfs"

# sid packages (mirror + suite are fixed to the versions validated on device)
mirror=${DEBIAN_MIRROR:-https://mirrors.tuna.tsinghua.edu.cn/debian}
packages=(
  "libg/libglibutil/libglibutil1_1.0.81+ds-3_arm64.deb"
  "libg/libgbinder/libgbinder1_1.1.45+ds-2_arm64.deb"
  "p/python-gbinder/python3-gbinder_1.3.1+ds-1_arm64.deb"
  "w/waydroid/waydroid_1.6.3+ds-2_all.deb"
)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for pkg in "${packages[@]}"; do
  url="$mirror/pool/main/$pkg"
  echo "Fetching $url"
  curl --fail --location --retry 3 --output "$tmp/$(basename "$pkg")" "$url"
done

# runtime dependencies that come from the trixie suite
DEBIAN_FRONTEND=noninteractive chroot "$rootfs" "$qemu" /usr/bin/apt-get update -qq >/dev/null
DEBIAN_FRONTEND=noninteractive chroot "$rootfs" "$qemu" /usr/bin/apt-get install -y -qq   lxc dnsmasq-base iptables nftables >/dev/null

# install the sid .deb files (same suite as the rootfs tools, versions pinned)
chroot "$rootfs" "$qemu" /usr/bin/dpkg -i "$tmp"/*.deb

# make sure the container service is enabled and the user can talk to it
chroot "$rootfs" "$qemu" /usr/bin/systemctl enable waydroid-container.service >/dev/null 2>&1 || true
chroot "$rootfs" "$qemu" /usr/sbin/usermod -aG waydroid "$ROOTFS_USER" 2>/dev/null || true

echo "waydroid preinstalled"
