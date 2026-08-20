#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CI 专用: 准备内核源码树 planck-kernel/src/
#   1. git clone 上游 linux stable 仓库(指定版本 tag, 深度 1)
#      - CNB 容器(疑似 gVisor 沙箱)对 tar 解压的 open/mkdir 返回
#        ENOSYS, 无法解压 tarball, 故改用 git 传输
#   2. 依次应用 planck-kernel/patches/*.patch（不含 legacy/）
#
# 环境变量:
#   KERNEL_VERSION  内核版本（x.y.z），默认 6.18.2
#   KERNEL_GIT      git 镜像基址，默认 https://mirrors.tuna.tsinghua.edu.cn/git

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/../.." && pwd)
kernel="$workspace/planck-kernel"
version="${KERNEL_VERSION:-6.18.2}"
git_mirror="${KERNEL_GIT:-https://mirrors.tuna.tsinghua.edu.cn/git}"
src="$kernel/src"
patches="$kernel/patches"
dts="arch/arm64/boot/dts/qcom/sdm850-huawei-matebook-e-2019.dts"

[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || {
	echo "error: invalid KERNEL_VERSION: $version (expect x.y.z)" >&2
	exit 1
}
tag="v$version"
echo "==> kernel source: linux-$version (tag $tag)"

# 补丁集哈希(状态标记用): 仅对 patches/*.patch 做哈希, 毫秒级。
patch_state() {
	(cd "$kernel" && sha256sum patches/*.patch 2>/dev/null | sha256sum | awk '{print $1}')
}

echo "==> fetching via git"
if [[ -d $src/.git ]]; then
	# 内核源码已缓存(CNB volumes copy-on-write): 直接复用,
	# 保留 mtime 使 make 判定无需重编。
	echo "    kernel source cached, skipping clone"
	# 补丁状态不匹配时(补丁文件有改动): 重建干净树后重打。
	if [[ ! -f $src/.planck-patch-state || $(cat "$src/.planck-patch-state" 2>/dev/null) != $(patch_state) ]]; then
		echo "    patch state mismatch; refreshing source tree"
		git -C "$src" checkout -qf "$tag" 2>/dev/null || git -C "$src" checkout -qf FETCH_HEAD
		git -C "$src" clean -fdxq || true
		rm -f "$src/.planck-patch-state"
	fi
else
	# $src 可能是 CNB volume 挂载点(首次为空, 不可删除, rm 会 EBUSY):
	# 清空其内容而不是删除目录本身, 然后直接 clone 进该目录。
	if [[ -d $src ]]; then
		find "$src" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
	else
		mkdir -p "$kernel"
	fi
	for url in 	"$git_mirror/linux-stable.git" 	"https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git"; do
		echo "==> clone: $url"
		if git clone --depth 1 --branch "$tag" "$url" "$src" 2>/dev/null; then
			echo "    clone ok"
			break
		fi
		echo "    failed, trying next source"
	done
	[[ -d $src/.git ]] || {
		echo "error: failed to clone kernel source" >&2
		exit 1
	}
fi

echo "==> applying patches"
if [[ -f $src/.planck-patch-state && $(cat "$src/.planck-patch-state" 2>/dev/null) == $(patch_state) ]]; then
	echo "    patches already applied (state match), skipping"
else
	applied=0
	for p in "$patches"/*.patch; do
		[[ -f $p ]] || continue
		echo "    apply: $(basename "$p")"
		patch -d "$src" -p1 --forward --batch < "$p"
		applied=$((applied + 1))
	done
	if find "$src" -name '*.rej' | grep -q .; then
		echo "error: patch rejects remain (incomplete apply)" >&2
		find "$src" -name '*.rej' | sed 's/^/    reject: /' >&2
		exit 1
	fi
	[[ $applied -gt 0 ]] || {
		echo "error: no patches found in $patches" >&2
		exit 1
	}
	patch_state > "$src/.planck-patch-state"
	echo "    patch state recorded"
fi

[[ -f $src/Makefile ]] || {
	echo "error: kernel Makefile missing in $src" >&2
	exit 1
}
[[ -f $src/$dts ]] || {
	echo "error: Planck DTS missing after patches: $dts" >&2
	exit 1
}
echo "==> kernel source ready: $src (linux-$version + ${applied:-$(ls "$patches"/*.patch 2>/dev/null | wc -l)} patch file(s))"
