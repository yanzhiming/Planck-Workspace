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

# ---- 发行版检测与依赖安装 ----
# 脚本本体仅使用通用命令, 无发行版限制; 依赖安装按发行版包管理器进行。
detect_distro() {
	if [[ -f /etc/fedora-release ]]; then echo fedora
	elif grep -qi '^ID=debian' /etc/os-release 2>/dev/null; then echo debian
	elif grep -qi '^ID=ubuntu' /etc/os-release 2>/dev/null; then echo ubuntu
	else echo unknown; fi
}

# Fedora/RHEL 无 debian-archive-keyring 包; 从 Debian 镜像手动安装(README 同款命令)
install_debian_keyring() {
	[[ -f /usr/share/debootstrap/keyrings/debian-archive-keyring.gpg ]] && return 0
	step "安装 debian-archive-keyring(debootstrap 校验 Release 签名必需)"
	local deb work
	deb=$(mktemp); work=$(mktemp -d)
	curl -fsSL -o "$deb" https://mirrors.tuna.tsinghua.edu.cn/debian/pool/main/d/debian-archive-keyring/debian-archive-keyring_2025.1_all.deb
	( cd "$work" && ar x "$deb" && tar -xf data.tar.xz && \
		install -m 0644 usr/share/keyrings/debian-archive-keyring.gpg /usr/share/keyrings/ && \
		install -m 0644 usr/share/keyrings/debian-archive-keyring.gpg /usr/share/debootstrap/keyrings/ )
	rm -rf "$deb" "$work"
}

install_deps() {
	step "安装构建依赖(按发行版)"
	case $(detect_distro) in
	fedora)
		dnf -y install make bash coreutils git tar zstd bc flex bison kmod \
			elfutils-libelf-devel openssl-devel \
			gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
			systemd-devel libzstd-devel \
			debootstrap qemu-user-static curl unzip \
			parted util-linux dosfstools e2fsprogs mtools \
			rsync cpio perl
		install_debian_keyring
		;;
	debian|ubuntu)
		export DEBIAN_FRONTEND=noninteractive
		apt-get update -qq
		apt-get install -y -qq make bash coreutils git tar zstd xz-utils bc \
			flex bison kmod libelf-dev libssl-dev \
			gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
			libudev-dev libzstd-dev \
			debootstrap qemu-user-static curl unzip \
			parted fdisk dosfstools e2fsprogs mtools \
			rsync cpio perl debian-archive-keyring
		# binfmt 注册(qemu-user-static 安装后需启用)
		update-binfmts --enable qemu-aarch64 2>/dev/null || true
		;;
	*)
		die "不支持自动安装的发行版; 请按 README『编译环境』手动安装依赖"
		;;
	esac
	step "依赖安装完成"
}

# ---- 参数解析 ----
DO_KERNEL=1; DO_ROOTFS=1; DO_IMAGE=1; DO_PACKAGE=0; DO_WAYDROID=0; DO_INSTALL_DEPS=0; DO_CLEAN=0
for a in "$@"; do
	case $a in
		--kernel-only) DO_ROOTFS=0; DO_IMAGE=0 ;;
		--no-kernel) DO_KERNEL=0 ;;
		--waydroid) DO_WAYDROID=1 ;;
		--package) DO_PACKAGE=1 ;;
		--install-deps) DO_INSTALL_DEPS=1 ;;
		--clean) DO_CLEAN=1 ;;
		--help|-h)
			grep '^#' "$0" | sed 's/^# \?//' | head -24; exit 0 ;;
		*) die "未知参数: $a (--help 查看用法)" ;;
	esac
done

# ---- 清理旧产物 ----
# 终止上次失败运行残留的 debootstrap 孤儿进程(它们会持续写 rootfs 目录,
# 导致下次 --clean 时 'rootfs already exists' 与日志错乱)
pkill -f "debootstrap --arch=arm64" 2>/dev/null || true
sleep 1
trap 'pkill -f "debootstrap --arch=arm64" 2>/dev/null || true' EXIT
if [[ $DO_CLEAN == 1 ]]; then
	step "清理旧产物(保留 sysroot 与内核产物)"
	rm -rf planck-debian/build/rootfs planck-debian/build/rootfs-waydroid \
		planck-debian/build/userspace planck-debian/build/release
	rm -f planck-debian/build/*.img planck-debian/build/*.sha256 \
		planck-debian/build/*.tar.zst*
fi

# ---- 环境检查 ----
[[ $EUID -eq 0 ]] || die "需要 root 运行(sudo); debootstrap/QEMU 二阶段/镜像制作要求 root"
if [[ $DO_INSTALL_DEPS == 1 ]]; then
	install_deps
fi
missing=()
for c in make git debootstrap qemu-aarch64-static parted sfdisk mkfs.ext4 mkfs.vfat mformat mcopy blkid tar zstd; do
	command -v "$c" >/dev/null || missing+=("$c")
done
if [[ ${#missing[@]} -gt 0 ]]; then
	die "缺少工具: ${missing[*]}。请先运行: sudo $0 --install-deps(或按 README 手动安装)"
fi
# qemu binfmt 注册检查(arm64 二阶段必需)
if [[ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
	die "qemu-aarch64 binfmt 未注册; 请运行: sudo $0 --install-deps(或按 README 说明注册)"
fi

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
	ROOTFS_DIR=build/rootfs-waydroid IMAGE_PATH=build/planck-debian-trixie-arm64-waydroid.img IMAGE_SIZE=16G bash planck-debian/scripts/build-image.sh
fi

if [[ $DO_PACKAGE == 1 ]]; then
	step "rootfs 归档"
	make -C planck-debian package
fi

step "构建完成"
ls -la planck-kernel/build/planck-kernel-*.tar.zst planck-debian/build/*.img planck-debian/build/*.sha256 2>/dev/null || true
