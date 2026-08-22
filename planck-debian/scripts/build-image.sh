#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 生成 GPT 磁盘镜像(GPT + FAT32 ESP + ext4 root), 全程不挂载:
#   - root 文件系统用 mkfs.ext4 -d 直接从 rootfs 目录生成(e2fsprogs >= 1.47)
#   - ESP 用 mtools(mformat/mcopy)写入独立文件后 dd 到分区偏移
#   - 分区表用 parted
# 适配 CNB 沙箱(mount/losetup 不可用)。
#
# 用法: 见 Makefile image 目标; 环境变量 IMAGE_PATH/IMAGE_SIZE/EFI_SIZE_MIB。

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

[[ $EUID -eq 0 ]] || die "image creation requires root"
command -v parted >/dev/null || die "parted is required"
command -v mkfs.vfat >/dev/null || die "mkfs.vfat is required"
command -v mkfs.ext4 >/dev/null || die "mkfs.ext4 is required"
command -v mformat >/dev/null || die "mformat (mtools) is required"
command -v mcopy >/dev/null || die "mcopy (mtools) is required"
command -v blkid >/dev/null || die "blkid is required"
command -v sfdisk >/dev/null || die "sfdisk (util-linux) is required"
[[ -d $ROOTFS_DIR/etc ]] || die "rootfs is missing; run make rootfs first"
[[ -f $ROOTFS_DIR/boot/Image ]] || die "kernel Image is missing from rootfs"
[[ -f $ROOTFS_DIR/boot/kernel.release ]] || die "kernel.release is missing from rootfs"
[[ -f $ROOTFS_DIR/usr/lib/systemd/boot/efi/systemd-bootaa64.efi ]] ||
	die "ARM64 systemd-boot is missing; install systemd-boot-efi in the rootfs"
dtb_count=$(find "$ROOTFS_DIR/boot" -maxdepth 1 -name '*.dtb' | wc -l)
[[ $dtb_count -gt 0 ]] || die "Planck DTB is missing from rootfs"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$(dirname "$IMAGE_PATH")"
rm -f "$IMAGE_PATH" "$IMAGE_PATH.sha256"

# 1) GPT 分区表
truncate -s "$IMAGE_SIZE" "$IMAGE_PATH"
parted -s "$IMAGE_PATH" mklabel gpt
esp_end=$((1 + EFI_SIZE_MIB))MiB
parted -s "$IMAGE_PATH" mkpart ESP fat32 1MiB "$esp_end"
parted -s "$IMAGE_PATH" set 1 esp on
parted -s "$IMAGE_PATH" mkpart root ext4 "$esp_end" 100%
sync

# 2) 从分区表解析偏移(扇区, 512B)与 root 分区 PARTUUID
sf_parse() { # $1=image $2=分区号 $3=字段(start|uuid)
	sfdisk -d "$1" | awk -v n="$2" -v f="$3" '
		/: start=/ {
			p++
			if (p==n) {
				for (i=1;i<=NF;i++) {
					if ($i ~ ("^" f "=")) {
						x=$i
						# start= 的值可能在下一字段(sfdisk 对齐输出)
						if (x == (f "=")) x=$(i+1)
						gsub(/[, ]/, "", x)
						sub(("^" f "="), "", x)
						print x
					}
				}
			}
		}'
}
esp_start=$(sf_parse "$IMAGE_PATH" 1 start)
root_start=$(sf_parse "$IMAGE_PATH" 2 start)
root_size=$(sf_parse "$IMAGE_PATH" 2 size)
root_partuuid=$(sf_parse "$IMAGE_PATH" 2 uuid)
[[ -n $esp_start && -n $root_start && -n $root_size && -n $root_partuuid ]] ||
	die "failed to parse partition table"

# 3) fstab: 写入 root 分区 PARTUUID(在 mkfs 之前, 内容随后进入文件系统)
# sfdisk 输出大写 PARTUUID, 但 udev 的 /dev/disk/by-partuuid 链接是小写;
# 大写会导致 systemd-remount-fs 报 "can't find PARTUUID", 转小写后匹配。
if grep -q '^# PARTUUID=REPLACE_WITH_ROOT_PARTUUID ' "$ROOTFS_DIR/etc/fstab"; then
	root_partuuid_lc=$(printf '%s' "$root_partuuid" | tr '[:upper:]' '[:lower:]')
	sed -i "/^# PARTUUID=REPLACE_WITH_ROOT_PARTUUID /c\PARTUUID=$root_partuuid_lc / ext4 defaults 0 1" \
		"$ROOTFS_DIR/etc/fstab"
fi

# 4) root 文件系统: mkfs.ext4 -d 直接从目录生成(无需挂载)
root_fs="$work/root.fs"
# mke2fs 需要目标文件存在; 大小 = root 分区大小
root_bytes=$((root_size * 512))
truncate -s "$root_bytes" "$root_fs"
mkfs.ext4 -F -q -L PLANCK_ROOT -d "$ROOTFS_DIR" "$root_fs"
root_uuid=$(blkid -s UUID -o value "$root_fs")
dd if="$root_fs" of="$IMAGE_PATH" bs=512 seek="$root_start" conv=notrunc status=none
sync

# 5) ESP: mtools 写独立文件后 dd 到分区偏移
esp_fs="$work/esp.fs"
esp_bytes=$((EFI_SIZE_MIB * 1024 * 1024))
truncate -s "$esp_bytes" "$esp_fs"
mformat -i "$esp_fs" -F -v PLANCK_EFI
mmd -i "$esp_fs" ::/EFI
mmd -i "$esp_fs" ::/EFI/Linux
mmd -i "$esp_fs" ::/EFI/BOOT
mmd -i "$esp_fs" ::/loader
mmd -i "$esp_fs" ::/loader/entries
mcopy -i "$esp_fs" -m "$ROOTFS_DIR/boot/Image" "::/EFI/Linux/Image"
for dtb in "$ROOTFS_DIR"/boot/*.dtb; do
	mcopy -i "$esp_fs" -m "$dtb" "::/EFI/Linux/$(basename "$dtb")"
done
release=$(<"$ROOTFS_DIR/boot/kernel.release")
mcopy -i "$esp_fs" -m "$ROOTFS_DIR/boot/initrd.img-$release" "::/EFI/Linux/initrd.img-$release"
mcopy -i "$esp_fs" -m "$ROOTFS_DIR/usr/lib/systemd/boot/efi/systemd-bootaa64.efi" "::/EFI/BOOT/BOOTAA64.EFI"
# loader 配置(经临时目录写入)
install -d "$work/esp-tree/loader/entries"
cat > "$work/esp-tree/loader/loader.conf" <<'EOF'
default planck-debian.conf
timeout 3
console-mode max
EOF
dtb_name=$(basename "$ROOTFS_DIR"/boot/*.dtb)
cat > "$work/esp-tree/loader/entries/planck-debian.conf" <<EOF
title Huawei MateBook E 2019 (Planck) Debian
linux /EFI/Linux/Image
initrd /EFI/Linux/initrd.img-$release
devicetree /EFI/Linux/$dtb_name
options root=UUID=$root_uuid rw rootwait $KERNEL_OPTIONS
EOF
mcopy -i "$esp_fs" -m "$work/esp-tree/loader/loader.conf" "::/loader/loader.conf"
mcopy -i "$esp_fs" -m "$work/esp-tree/loader/entries/planck-debian.conf" "::/loader/entries/planck-debian.conf"
dd if="$esp_fs" of="$IMAGE_PATH" bs=512 seek="$esp_start" conv=notrunc status=none
sync

# 6) 校验与汇总
(
	cd "$(dirname "$IMAGE_PATH")"
	sha256sum "$(basename "$IMAGE_PATH")" > "$(basename "$IMAGE_PATH").sha256"
)
printf 'image: %s (ESP=%sMiB root=UUID=%s PARTUUID=%s)\n' \
	"$IMAGE_PATH" "$EFI_SIZE_MIB" "$root_uuid" "$root_partuuid"
