#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

rootfs=${1:-$ROOTFS_DIR}
rootfs=$(realpath -m "$rootfs")
command -v curl >/dev/null || die "curl is required to install Rime Ice"
command -v unzip >/dev/null || die "unzip is required to install Rime Ice"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
archive="$tmp/full.zip"
curl --fail --location --retry 3 --output "$archive" \
	'https://github.com/iDvel/rime-ice/releases/latest/download/full.zip'
unzip -q "$archive" -d "$tmp/content"

source_dir="$tmp/content"
if [[ ! -f "$source_dir/rime_ice.schema.yaml" ]]; then
	source_dir=$(dirname "$(find "$tmp/content" -name rime_ice.schema.yaml -print -quit)")
fi
[[ -f "$source_dir/rime_ice.schema.yaml" ]] || die "Rime Ice archive has an unexpected layout"

for home in /etc/skel /home/"$ROOTFS_USER"; do
	install -d "$rootfs$home/.config/ibus/rime"
	cp -a "$source_dir"/. "$rootfs$home/.config/ibus/rime/"
done

uid=$(awk -F: -v user="$ROOTFS_USER" '$1 == user { print $3; exit }' "$rootfs/etc/passwd")
gid=$(awk -F: -v user="$ROOTFS_USER" '$1 == user { print $4; exit }' "$rootfs/etc/passwd")
if [[ -n $uid && -n $gid ]]; then
	chown -R "$uid:$gid" "$rootfs/home/$ROOTFS_USER/.config"
fi
install -d "$rootfs/etc/profile.d"
cat > "$rootfs/etc/profile.d/ibus.sh" <<'EOF'
export GTK_IM_MODULE=ibus
export QT_IM_MODULE=ibus
export XMODIFIERS=@im=ibus
EOF
