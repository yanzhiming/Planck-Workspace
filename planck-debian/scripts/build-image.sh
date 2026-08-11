#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

[[ $EUID -eq 0 ]] || die "image creation requires root for loop mounts; run sudo make image"
command -v parted >/dev/null || die "parted is required"
command -v losetup >/dev/null || die "losetup is required"
command -v mkfs.vfat >/dev/null || die "mkfs.vfat is required"
command -v mkfs.ext4 >/dev/null || die "mkfs.ext4 is required"
command -v mount >/dev/null || die "mount is required"
command -v umount >/dev/null || die "umount is required"
[[ -d $ROOTFS_DIR/etc ]] || die "rootfs is missing; run make rootfs first"
[[ -f $ROOTFS_DIR/boot/Image ]] || die "kernel Image is missing from rootfs"
[[ -f $ROOTFS_DIR/boot/kernel.release ]] || die "kernel.release is missing from rootfs"
[[ -f $ROOTFS_DIR/usr/lib/systemd/boot/efi/systemd-bootaa64.efi ]] ||
	die "ARM64 systemd-boot is missing; install systemd-boot-efi in the rootfs"

mkdir -p "$(dirname "$IMAGE_PATH")"
rm -f "$IMAGE_PATH" "$IMAGE_PATH.sha256"
truncate -s "$IMAGE_SIZE" "$IMAGE_PATH"
parted -s "$IMAGE_PATH" mklabel gpt
esp_end=$((1 + EFI_SIZE_MIB))MiB
parted -s "$IMAGE_PATH" mkpart ESP fat32 1MiB "$esp_end"
parted -s "$IMAGE_PATH" set 1 esp on
parted -s "$IMAGE_PATH" mkpart root ext4 "$esp_end" 100%

loopdev=$(losetup --find --show --partscan "$IMAGE_PATH")
espdev="${loopdev}p1"
rootdev="${loopdev}p2"
mount_root="$(mktemp -d)"
mount_esp="$(mktemp -d)"
cleanup()
{
	set +e
	umount "$mount_esp" 2>/dev/null
	umount "$mount_root" 2>/dev/null
	losetup -d "$loopdev" 2>/dev/null
	rmdir "$mount_esp" "$mount_root" 2>/dev/null
}
trap cleanup EXIT

udevadm settle 2>/dev/null || true
mkfs.vfat -F 32 -n PLANCK_EFI "$espdev"
mkfs.ext4 -F -L PLANCK_ROOT "$rootdev"
mount "$rootdev" "$mount_root"
mount "$espdev" "$mount_esp"
cp -a "$ROOTFS_DIR/." "$mount_root/"

root_uuid=$(blkid -s UUID -o value "$rootdev")
root_partuuid=$(blkid -s PARTUUID -o value "$rootdev")
if grep -q '^# PARTUUID=REPLACE_WITH_ROOT_PARTUUID ' "$mount_root/etc/fstab"; then
  sed -i "/^# PARTUUID=REPLACE_WITH_ROOT_PARTUUID /c\\PARTUUID=$root_partuuid / ext4 defaults 0 1" \
    "$mount_root/etc/fstab"
fi
install -D -m 0644 "$ROOTFS_DIR/boot/Image" "$mount_esp/EFI/Linux/Image"
for dtb in "$ROOTFS_DIR"/boot/*.dtb; do
	[[ -f $dtb ]] || die "Planck DTB is missing from rootfs"
	install -D -m 0644 "$dtb" "$mount_esp/EFI/Linux/$(basename "$dtb")"
done
release=$(<"$ROOTFS_DIR/boot/kernel.release")
install -D -m 0644 "$ROOTFS_DIR/boot/initrd.img-$release" \
	"$mount_esp/EFI/Linux/initrd.img-$release"
install -D -m 0644 "$ROOTFS_DIR/usr/lib/systemd/boot/efi/systemd-bootaa64.efi" \
	"$mount_esp/EFI/BOOT/BOOTAA64.EFI"
install -d "$mount_esp/loader/entries"
cat > "$mount_esp/loader/loader.conf" <<'EOF'
default planck-debian.conf
timeout 3
console-mode max
EOF
dtb_name=$(basename "$ROOTFS_DIR"/boot/*.dtb)
cat > "$mount_esp/loader/entries/planck-debian.conf" <<EOF
title Huawei MateBook E 2019 (Planck) Debian
linux /EFI/Linux/Image
initrd /EFI/Linux/initrd.img-$release
devicetree /EFI/Linux/$dtb_name
options root=UUID=$root_uuid rw rootwait $KERNEL_OPTIONS
EOF
sync
cleanup
trap - EXIT
(
	cd "$(dirname "$IMAGE_PATH")"
	sha256sum "$(basename "$IMAGE_PATH")" > "$(basename "$IMAGE_PATH").sha256"
)
printf 'image: %s\nchecksum: %s\n' "$IMAGE_PATH" "$IMAGE_PATH.sha256"
