#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail

PROJECT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
ENV_FILE="$PROJECT_DIR/project.env"
if [[ -f $ENV_FILE ]]; then
	# shellcheck disable=SC1090
	source "$ENV_FILE"
fi

: "${DEBIAN_SUITE:=trixie}"
: "${DEBIAN_MIRROR:=https://mirrors.tuna.tsinghua.edu.cn/debian}"
: "${DEBIAN_SECURITY_MIRROR:=https://mirrors.tuna.tsinghua.edu.cn/debian-security}"
: "${DEBIAN_UPDATES_MIRROR:=https://mirrors.tuna.tsinghua.edu.cn/debian}"
: "${DEBIAN_COMPONENTS:=main non-free-firmware}"
: "${ROOTFS_TOOL:=auto}"
: "${QEMU_BINARY:=/usr/bin/qemu-aarch64-static}"
: "${ROOTFS_USER:=planck}"
: "${ROOTFS_PASSWORD:=planck}"
: "${ROOTFS_LOCALE:=zh_CN.UTF-8}"
: "${ROOTFS_TIMEZONE:=Asia/Shanghai}"
: "${IMAGE_SIZE:=12G}" # 默认 12G: 内容 ~4.2G + 4G swapfile 需余量(8G 会满盘)
: "${EFI_SIZE_MIB:=512}"
: "${KERNEL_OPTIONS:=console=tty0 console=ttyMSM0,115200n8 loglevel=4 panic=0 oops=panic usbcore.autosuspend=-1 usb-storage.quirks=0bda:9210:u systemd.log_level=info systemd.log_target=journal}"
: "${IMAGE_PATH:=$PROJECT_DIR/build/planck-debian-${DEBIAN_SUITE}-arm64.img}"
: "${ROOTFS_DIR:=$PROJECT_DIR/build/rootfs}"
: "${STAGING_DIR:=$PROJECT_DIR/build/rootfs-overlay}"
: "${KERNEL_ARTIFACTS:=$PROJECT_DIR/../planck-kernel/build/artifacts}"
if [[ -z ${CROSS_COMPILE+x} ]]; then CROSS_COMPILE=aarch64-linux-gnu-; fi
# chroot 内执行 arm64 二进制的 QEMU 前缀; 原生 arm64 节点为空。
if [[ $(uname -m) == aarch64 ]]; then
	CHROOT_QEMU=()
else
	CHROOT_QEMU=(/usr/bin/qemu-aarch64-static)
fi
: "${SYSROOT:=}"
: "${JOBS:=$(nproc)}"

for var in ROOTFS_DIR STAGING_DIR KERNEL_ARTIFACTS; do
	value=${!var}
	if [[ $value != /* ]]; then value="$PROJECT_DIR/$value"; fi
	printf -v "$var" '%s' "$(realpath -m "$value")"
done
if [[ $IMAGE_PATH != /* ]]; then IMAGE_PATH="$PROJECT_DIR/$IMAGE_PATH"; fi
IMAGE_PATH=$(realpath -m "$IMAGE_PATH")
if [[ -n $SYSROOT && $SYSROOT != /* ]]; then SYSROOT="$PROJECT_DIR/$SYSROOT"; fi
if [[ -n $SYSROOT ]]; then SYSROOT=$(realpath -m "$SYSROOT"); fi
if [[ $QEMU_BINARY != /* ]]; then QEMU_BINARY="$PROJECT_DIR/$QEMU_BINARY"; fi

FIRMWARE_DIR="$PROJECT_DIR/firmware"
SERVICES_DIR="$PROJECT_DIR/services"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

target_cc() { printf '%sgcc' "$CROSS_COMPILE"; }
target_ar() { printf '%sar' "$CROSS_COMPILE"; }
