#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

rootfs=${1:-$ROOTFS_DIR}
rootfs=$(realpath -m "$rootfs")
release_file="$KERNEL_ARTIFACTS/kernel.release"
[[ -f $release_file ]] || die "kernel.release is missing: $release_file"
release=$(<"$release_file")
[[ -n $release && $release != *$'\n'* ]] || die "invalid kernel.release"

modules="$KERNEL_ARTIFACTS/modules"
[[ -d $modules/lib/modules/$release ]] || die "kernel modules are missing: $modules"
[[ -f $KERNEL_ARTIFACTS/Image ]] || die "kernel Image is missing"
[[ -f $KERNEL_ARTIFACTS/Module.symvers ]] || die "Module.symvers is missing"
[[ -f $KERNEL_ARTIFACTS/config-$release ]] || die "kernel config is missing"

install -d "$rootfs/boot" "$rootfs/lib"
install -m 0644 "$KERNEL_ARTIFACTS/Image" "$rootfs/boot/Image"
install -m 0644 "$KERNEL_ARTIFACTS/config-$release" "$rootfs/boot/config-$release"
install -m 0644 "$KERNEL_ARTIFACTS/Module.symvers" "$rootfs/boot/Module.symvers-$release"
rm -rf "$rootfs/lib/modules/$release"
install -d "$rootfs/lib/modules/$release"
cp -a "$modules/lib/modules/$release/." "$rootfs/lib/modules/$release/"

for dtb in "$KERNEL_ARTIFACTS"/*.dtb; do
	[[ -f $dtb ]] || die "kernel DTB is missing"
	install -m 0644 "$dtb" "$rootfs/boot/$(basename "$dtb")"
done
printf '%s\n' "$release" > "$rootfs/boot/kernel.release"
