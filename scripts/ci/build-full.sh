#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CI 专用: 完整构建编排(内核 -> rootfs -> 基础镜像)。
# 在 CNB arm64 构建节点上原生执行(无需 QEMU 模拟)。
# 注: Waydroid 已取消, 仅保留内核 + 基础 Debian 镜像。

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$workspace"

export DEBIAN_FRONTEND=noninteractive
# 与 .cnb.yml runner.cpus 匹配(8 核): 内核编译与压缩并行度
export JOBS=8
export ZSTD_CLEVEL=19

echo "==> [0/5] 沙箱适配(busybox tar wrapper)"
bash scripts/ci/setup-sandbox.sh
echo "==> 沙箱能力探测"
bash scripts/ci/sandbox-probe.sh || echo "probe failed (non-fatal)"

echo "==> [1/5] 内核源码"
bash scripts/ci/fetch-kernel-src.sh

echo "==> [2/5] 内核构建"
# arm64 原生节点: 不交叉编译
export CROSS_COMPILE=""
make -C planck-kernel build
make -C planck-kernel package

echo "==> [3/5] 基础 rootfs"
# 清理上次失败的 rootfs/userspace 残留
rm -rf planck-debian/build/rootfs planck-debian/build/userspace
# CNB 沙箱适配(容器/环境准备): mknod 容忍 patch + 生成第二阶段适配脚本
# container/CNB_ROOTFS_ADAPT 由本脚本 export(父 shell), make 子进程继承
export container=mmdebstrap-unshare
export CNB_ROOTFS_ADAPT=1
bash scripts/ci/cnb-rootfs-adapt.sh
make -C planck-debian rootfs

echo "==> [4/5] 基础镜像构建"
# 12G: 内容 ~4.2G + 4G swapfile 需留足余量(8G 会满盘导致 gdm 起不来)
IMAGE_SIZE=12G planck-debian/scripts/build-image.sh

echo "==> [5/5] 产物汇总与压缩"
mkdir -p build/release
cp -a planck-kernel/build/planck-kernel-*.tar.zst* build/release/ 2>/dev/null || true
for img in planck-debian-trixie-arm64; do
  src="planck-debian/build/$img.img"
  dst="build/release/$img.img.tar.zst"
  echo "==> compressing $img (zstd -T0)"
  # 12G 镜像压缩约 5-10 分钟, 期间 zstd 无输出会被 CNB 10 分钟超时强杀;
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
ls -la build/release/
echo "==> build complete"

echo "==> [6/6] 发布 Release(描述 + 4 附件)"
# 描述在构建任务内生成; 上传脚本负责创建/复用 Release 并上传全部附件
# (内核 tar.zst+sha256、基础镜像 img.tar.zst+sha256)。
bash scripts/ci/release-notes.sh
bash scripts/ci/upload-attachments.sh
