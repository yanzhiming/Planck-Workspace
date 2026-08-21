#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# 发布流水线专用: 生成 RELEASE_NOTES.md，作为仓库 Release 的描述。
# 由 build-full.sh [7/7] 在构建任务内调用, 紧接着 upload-attachments.sh
# 用它作为 Release body(创建时 POST / 复用时 PATCH)。
# 依赖 CNB 内置环境变量（tag_push 事件）:
#   CNB_BRANCH / CNB_COMMIT / CNB_COMMIT_SHORT / CNB_BUILD_WEB_URL /
#   CNB_BUILD_ID / CNB_BUILD_USER / CNB_REPO_SLUG / CNB_DOCKER_REGISTRY /
#   CNB_REPO_SLUG_LOWERCASE

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$workspace"

version="${CNB_BRANCH:-unknown}"
commit="${CNB_COMMIT:-unknown}"
commit_short="${CNB_COMMIT_SHORT:-unknown}"
build_url="${CNB_BUILD_WEB_URL:-https://cnb.cool}"
build_id="${CNB_BUILD_ID:-unknown}"
builder="${CNB_BUILD_USER:-unknown}"
slug="${CNB_REPO_SLUG:-yanzhiming/Planck-Workspace}"
registry="${CNB_DOCKER_REGISTRY:-docker.cnb.cool}"
repo_lc="${CNB_REPO_SLUG_LOWERCASE:-$slug}"
image="$registry/$repo_lc/planck-build-env"

kernel_archive=""
kernel_sha=""
for f in planck-kernel/build/planck-kernel-*.tar.zst; do
	[[ -f $f ]] || continue
	kernel_archive="$f"
	break
done
if [[ -n $kernel_archive && -f $kernel_archive.sha256 ]]; then
	kernel_sha=$(awk '{print $1}' "$kernel_archive.sha256" 2>/dev/null || true)
fi

{
	echo "# Planck-Workspace $version"
	echo
	echo "自动构建于 [CNB 流水线]($build_url)（构建号 $build_id）。"
	echo
	echo "- 提交: ${commit_short}（${commit}）"
	echo "- 构建者: $builder"
	echo
	echo "## 内核产物"
	echo
	if [[ -n $kernel_archive ]]; then
		echo "- 归档: ${kernel_archive}"
		echo "- SHA256: ${kernel_sha}"
		echo "- 完整刷写镜像(.img)需要 root 与 loop 设备，请按 [README](https://cnb.cool/$slug) 在本地构建。"
	else
		echo "- 本版本未生成内核产物。"
	fi
	echo
	echo "## 构建环境镜像"
	echo
	echo '```bash'
	echo "docker pull $image:$version"
	echo '```'
	echo
	echo "> 镜像内含 arm64 交叉编译工具链与 rootfs/镜像构建工具，可离线复现本版本构建。"
} > RELEASE_NOTES.md

echo "release notes: RELEASE_NOTES.md ($(wc -c < RELEASE_NOTES.md) bytes)"
