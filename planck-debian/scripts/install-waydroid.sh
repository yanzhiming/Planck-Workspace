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

# disable waydroid's own desktop-file generator: it hides system apps
# (NoDisplay) and corrupts files on reload; desktop files are managed by
# scripts/waydroid-gen-desktops.sh instead
python3 - "$rootfs" <<'PYPATCH'
import pathlib, sys
p = pathlib.Path(sys.argv[1]) / 'usr/lib/waydroid/tools/services/user_manager.py' 
s = p.read_text()
old1 = '''            appsList = platformService.getAppsInfo()
            for app in appsList:
                updateDesktopFile(app)'''
new1 = '''            appsList = platformService.getAppsInfo()
            # Planck: desktop files managed by waydroid-gen-desktops.sh
            # for app in appsList:
            #     updateDesktopFile(app)'''
assert old1 in s
s = s.replace(old1, new1, 1)
old2 = '''            else:
                appInfo = platformService.getAppInfo(packageName)
                updateDesktopFile(appInfo)'''
new2 = '''            else:
                pass  # Planck: desktop files managed by waydroid-gen-desktops.sh'''
assert old2 in s
s = s.replace(old2, new2, 1)
p.write_text(s)
PYPATCH

# desktop regeneration script
install -d "$rootfs/usr/local/bin"
install -m 0755 "$PROJECT_DIR/scripts/waydroid-gen-desktops.sh" "$rootfs/usr/local/bin/waydroid-gen-desktops"

# Waydroid launcher belongs to the system folder (package upgrade may reset)
sed -i 's|^Categories=X-WayDroid-App;Utility;$|Categories=X-WayDroid-System;Utility;|'   "$rootfs/usr/share/applications/Waydroid.desktop" || true

# make sure the container service is enabled and the user can talk to it
chroot "$rootfs" "$qemu" /usr/bin/systemctl enable waydroid-container.service >/dev/null 2>&1 || true
chroot "$rootfs" "$qemu" /usr/sbin/usermod -aG waydroid "$ROOTFS_USER" 2>/dev/null || true

echo "waydroid preinstalled"
