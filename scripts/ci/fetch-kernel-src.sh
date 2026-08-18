#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CI 专用: 准备内核源码树 planck-kernel/src/
#   1. 下载上游 linux tarball（优先 ${KERNEL_MIRROR}，回退 kernel.org）
#   2. 解压到 planck-kernel/src/
#   3. 依次应用 planck-kernel/patches/*.patch（不含 legacy/）
#   4. git init，满足仓库脚本对 src/.git 的要求
#
# 环境变量:
#   KERNEL_VERSION  内核版本（x.y.z），默认 6.18.2
#   KERNEL_MIRROR   tarball 镜像基址，默认 https://mirrors.tuna.tsinghua.edu.cn/kernel

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/../.." && pwd)
kernel="$workspace/planck-kernel"
version="${KERNEL_VERSION:-6.18.2}"
mirror="${KERNEL_MIRROR:-https://mirrors.tuna.tsinghua.edu.cn/kernel}"
src="$kernel/src"
patches="$kernel/patches"
dts="arch/arm64/boot/dts/qcom/sdm850-huawei-matebook-e-2019.dts"
tarball="/tmp/linux-$version.tar.xz"

[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
	echo "error: invalid KERNEL_VERSION: $version (expect x.y.z)" >&2
	exit 1
}
major="${version%%.*}"
echo "==> kernel source: linux-$version (mirror: $mirror)"

if [[ ! -s $tarball ]]; then
	fetched=0
	for url in \
		"$mirror/v$major.x/linux-$version.tar.xz" \
		"https://cdn.kernel.org/pub/linux/kernel/v$major.x/linux-$version.tar.xz"; do
		echo "==> fetch: $url"
		if curl -fsSL --retry 3 --connect-timeout 30 -o "$tarball" "$url"; then
			fetched=1
			break
		fi
		echo "    failed, trying next source"
	done
	[[ $fetched -eq 1 ]] || {
		echo "error: failed to download linux-$version tarball" >&2
		exit 1
	}
fi
echo "==> tarball: $tarball ($(du -h "$tarball" | cut -f1))"

echo "==> extracting (workspace volume)"
rm -rf "$src" "$workspace/.kernel-extract"
mkdir -p "$workspace/.kernel-extract"
# 解压到工作区挂载卷(容器 /tmp 层在部分节点上文件系统受限,
# 会出现 open/mkdir 返回 ENOSYS 导致 tar 失败)
tar --no-same-owner --no-same-permissions -xJf "$tarball" -C "$workspace/.kernel-extract"
mv "$workspace/.kernel-extract/linux-$version" "$src"
rm -rf "$workspace/.kernel-extract"
git -C "$src" init -q

echo "==> applying patches"
applied=0
for p in "$patches"/*.patch; do
	[[ -f $p ]] || continue
	echo "    apply: $(basename "$p")"
	patch -d "$src" -p1 --forward --batch < "$p"
	applied=$((applied + 1))
done
[[ $applied -gt 0 ]] || {
	echo "error: no patches found in $patches" >&2
	exit 1
}

[[ -f $src/Makefile ]] || {
	echo "error: kernel Makefile missing in $src" >&2
	exit 1
}
[[ -f $src/$dts ]] || {
	echo "error: Planck DTS missing after patches: $dts" >&2
	exit 1
}
echo "==> kernel source ready: $src (linux-$version + $applied patch file(s))"
