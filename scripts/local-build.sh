#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 本地一键构建(交叉编译): 环境检查 -> 内核 -> rootfs -> 镜像(-> 打包)。
# 与 CNB 云构建(scripts/ci/)完全独立; 不依赖 CNB 任何脚本。
#
# 用法:
#   sudo ./scripts/local-build.sh                     # 完整构建(内核+rootfs+基础镜像)
#   sudo ./scripts/local-build.sh --kernel-only       # 只构建内核
#   sudo ./scripts/local-build.sh --no-kernel         # 跳过内核(复用已有产物)
#   sudo ./scripts/local-build.sh --waydroid          # 额外构建 Waydroid 版镜像
#                                                    #   (需 WAYDROID_IMAGES_DIR 指向含
#                                                    #    system.img/vendor.img 的目录)
#   sudo ./scripts/local-build.sh --package           # 构建后生成 rootfs 归档
#   IMAGE_SIZE=16G sudo ./scripts/local-build.sh      # 自定义镜像大小(默认 8G)
#
# 需要 root(sudo): debootstrap 与 QEMU 二阶段要求 root。

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$workspace"

step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31merror: %s\033[0m\n' "$*" >&2; exit 1; }

# ---- 参数解析 ----
DO_KERNEL=1; DO_ROOTFS=1; DO_IMAGE=1; DO_PACKAGE=0; DO_WAYDROID=0
for a in "$@"; do
	case $a in
		--kernel-only) DO_ROOTFS=0; DO_IMAGE=0 ;;
		--no-kernel) DO_KERNEL=0 ;;
		--waydroid) DO_WAYDROID=1 ;;
		--package) DO_PACKAGE=1 ;;
		--help|-h)
			grep '^#' "$0" | sed 's/^# \?//' | head -20; exit 0 ;;
		*) die "未知参数: $a (--help 查看用法)" ;;
	esac
done

# ---- 环境检查 ----
[[ $EUID -eq 0 ]] || die "需要 root 运行(sudo); debootstrap/QEMU 二阶段/镜像制作要求 root"
for c in make git debootstrap qemu-aarch64-static parted sfdisk mkfs.ext4 mkfs.vfat mformat mcopy blkid tar zstd; do
	command -v "$c" >/dev/null || die "缺少工具: $c (见 README 编译环境章节)"
done

# project.env 初始化
for p in planck-kernel planck-debian; do
	[[ -f $p/project.env ]] || { cp "$p/project.env.example" "$p/project.env"; step "已生成 $p/project.env(可编辑覆盖默认值)"; }
done

# 内核源码(独立 git 仓库, 不入顶层仓库)
[[ -d planck-kernel/src/.git ]] || die "内核源码缺失: planck-kernel/src 未初始化。\n\t请按 README 克隆 v6.18.2 并应用 patches/0001-*.patch(或检出 planck/6.18.2-port 分支)"

# Debian arm64 sysroot(交叉编译用户空间必需)
if [[ ! -f planck-debian/build/sysroot/usr/include/stdio.h ]]; then
	step "创建 Debian arm64 sysroot(build/sysroot)"
	debootstrap --arch=arm64 --variant=minbase \
		--include=libzstd-dev,libudev-dev,libc6-dev \
		--components=main,non-free-firmware \
		trixie planck-debian/build/sysroot \
		https://mirrors.tuna.tsinghua.edu.cn/debian
fi

# Waydroid 镜像内嵌目录检查
if [[ $DO_WAYDROID == 1 ]]; then
	[[ -n ${WAYDROID_IMAGES_DIR:-} ]] || die "--waydroid 需要 WAYDROID_IMAGES_DIR 指向含 system.img/vendor.img 的目录"
	[[ -f $WAYDROID_IMAGES_DIR/system.img && -f $WAYDROID_IMAGES_DIR/vendor.img ]] || die "WAYDROID_IMAGES_DIR 缺少 system.img/vendor.img"
fi

# ---- 1. 内核 ----
if [[ $DO_KERNEL == 1 ]]; then
	step "[1/3] 内核交叉编译"
	make -C planck-kernel check
	make -C planck-kernel build
	make -C planck-kernel package
fi

if [[ $DO_ROOTFS == 0 && $DO_IMAGE == 0 && $DO_WAYDROID == 0 ]]; then
	step "内核构建完成: planck-kernel/build/artifacts/"
	exit 0
fi

# ---- 2. rootfs ----
if [[ $DO_ROOTFS == 1 ]]; then
	step "[2/3] Debian rootfs(QEMU 二阶段)"
	make -C planck-debian check
	make -C planck-debian userspace
	make -C planck-debian rootfs
fi

# ---- 3. 镜像 ----
if [[ $DO_IMAGE == 1 ]]; then
	step "[3/3] 基础镜像(无挂载方案)"
	make -C planck-debian image
fi

if [[ $DO_WAYDROID == 1 ]]; then
	step "[3/3] Waydroid rootfs + 镜像"
	[[ -d planck-debian/build/rootfs ]] || die "基础 rootfs 不存在(--no-kernel/跳过 rootfs 时不可用 --waydroid)"
	rm -rf planck-debian/build/rootfs-waydroid
	cp -a planck-debian/build/rootfs planck-debian/build/rootfs-waydroid
	ROOTFS_DIR=build/rootfs-waydroid bash planck-debian/scripts/install-waydroid.sh planck-debian/build/rootfs-waydroid
	install -d planck-debian/build/rootfs-waydroid/var/lib/waydroid/images
	install -m 0644 "$WAYDROID_IMAGES_DIR/system.img" "$WAYDROID_IMAGES_DIR/vendor.img" planck-debian/build/rootfs-waydroid/var/lib/waydroid/images/
	ROOTFS_DIR=build/rootfs-waydroid IMAGE_PATH=build/planck-debian-trixie-arm64-waydroid.img IMAGE_SIZE=12G bash planck-debian/scripts/build-image.sh
fi

if [[ $DO_PACKAGE == 1 ]]; then
	step "rootfs 归档"
	make -C planck-debian package
fi

step "构建完成"
ls -la planck-kernel/build/planck-kernel-*.tar.zst planck-debian/build/*.img planck-debian/build/*.sha256 2>/dev/null || true
