#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CI 专用: 完整构建编排(内核 -> 双 rootfs -> 双镜像)。
# 在 CNB arm64 构建节点上原生执行(无需 QEMU 模拟)。

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$workspace"

export DEBIAN_FRONTEND=noninteractive
# 与 .cnb.yml runner.cpus 匹配(8 核): 内核编译与压缩并行度
export JOBS=8
export ZSTD_CLEVEL=19

echo "==> [0/6] 沙箱适配(busybox tar wrapper)"
bash scripts/ci/setup-sandbox.sh
echo "==> 沙箱能力探测"
bash scripts/ci/sandbox-probe.sh || echo "probe failed (non-fatal)"

echo "==> [1/6] 内核源码"
bash scripts/ci/fetch-kernel-src.sh

echo "==> [2/6] 内核构建"
# arm64 原生节点: 不交叉编译
export CROSS_COMPILE=""
make -C planck-kernel build
make -C planck-kernel package

echo "==> [3/6] 基础 rootfs"
# read-write 卷跨运行保留: 清理上次失败的 rootfs/userspace 残留
rm -rf planck-debian/build/rootfs planck-debian/build/rootfs-waydroid planck-debian/build/userspace
# CNB 沙箱适配(容器/环境准备): mknod 容忍 patch + 生成第二阶段适配脚本
# container/CNB_ROOTFS_ADAPT 由本脚本 export(父 shell), make 子进程继承
export container=mmdebstrap-unshare
export CNB_ROOTFS_ADAPT=1
bash scripts/ci/cnb-rootfs-adapt.sh
make -C planck-debian rootfs

echo "==> [4/6] Waydroid rootfs(副本 + 软件 + 镜像内嵌)"
rm -rf planck-debian/build/rootfs-waydroid
cp -a planck-debian/build/rootfs planck-debian/build/rootfs-waydroid
ROOTFS_DIR=planck-debian/build/rootfs-waydroid bash planck-debian/scripts/install-waydroid.sh planck-debian/build/rootfs-waydroid
bash scripts/ci/fetch-waydroid-images.sh planck-debian/build/waydroid-images
install -d planck-debian/build/rootfs-waydroid/var/lib/waydroid/images
install -m 0644 planck-debian/build/waydroid-images/system.img planck-debian/build/waydroid-images/vendor.img planck-debian/build/rootfs-waydroid/var/lib/waydroid/images/

echo "==> [5/6] 双镜像构建"
# 基础版 12G: 内容 ~4.2G + 4G swapfile 需留足余量(8G 会满盘导致 gdm 起不来)
IMAGE_SIZE=12G planck-debian/scripts/build-image.sh
# Waydroid 版 16G: 内容 ~7.4G(含内嵌 Android 镜像 3.2G)+ 4G swapfile
ROOTFS_DIR=build/rootfs-waydroid IMAGE_PATH=build/planck-debian-trixie-arm64-waydroid.img IMAGE_SIZE=16G planck-debian/scripts/build-image.sh

echo "==> [6/6] 产物汇总与压缩"
mkdir -p build/release
cp -a planck-kernel/build/planck-kernel-*.tar.zst* build/release/ 2>/dev/null || true
for img in planck-debian-trixie-arm64 planck-debian-trixie-arm64-waydroid; do
  src="planck-debian/build/$img.img"
  dst="build/release/$img.img.tar.zst"
  echo "==> compressing $img (zstd -T0)"
  # 16G 镜像压缩约 10 分钟, 期间 zstd 无输出会被 CNB 10 分钟超时强杀;
  # 后台运行 + 每 30 秒心跳输出进度。
  tar -I "zstd -T0 -q" -cf "$dst" -C planck-debian/build "$img.img" &
  tar_pid=$!
  while kill -0 "$tar_pid" 2>/dev/null; do
    if [[ -f $dst ]]; then
      echo "    ... $img: $(du -m "$dst" 2>/dev/null | cut -f1) MiB compressed"
    else
      echo "    ... $img: compressing"
    fi
    sleep 30
  done
  wait "$tar_pid"
  sha256sum "$dst" > "$dst.sha256"
  ls -la "$dst"
done
cp -a planck-debian/build/planck-debian-trixie-arm64.img.sha256 build/release/ 2>/dev/null || true
cp -a planck-debian/build/planck-debian-trixie-arm64-waydroid.img.sha256 build/release/ 2>/dev/null || true
ls -la build/release/
echo "==> build complete"

echo "==> [7/7] 发布 Release(描述 + 6 附件)"
# 描述在构建任务内生成(独立 stage 已移除); 上传脚本负责创建/复用
# Release 并上传全部附件 —— 流水线不再有后续步骤重建 Release 丢附件。
bash scripts/ci/release-notes.sh
bash scripts/ci/upload-attachments.sh
