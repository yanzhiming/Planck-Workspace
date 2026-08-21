#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CNB 流水线内直接上传附件到 Release(构建任务容器内执行, 文件全部可见)。
# 背景: attachments 插件任务运行在流水线成功前, 只能看到卷的共享副本,
# 本次构建写入的镜像产物对其不可见。改为在构建任务内用 CNB Release API
# (与 Waydroid-OTA 的 update.sh 相同模式) 上传全部附件。
#
# 产物位置: build-full.sh 的 [6/6] 把全部产物汇总到 workspace 根下的
# build/release/(普通目录, 与脚本 cwd 同源); 此前误读 planck-debian/build/release
# (rw 卷挂载点, 该处为空) 导致 6 个附件全部 skip。注意 bash 的 $(<file) 快速
# 路径只在纯 $(<file) 时生效, 带 2>/dev/null 或 || 会变成"只有重定向的命令"
# 恒返回空, 因此不要用 $(<file 2>/dev/null || true) 读 kernel.release。
#
# 依赖 CNB 自动注入的环境变量: CNB_TOKEN / CNB_REPO_SLUG / CNB_BRANCH

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$workspace"

API=https://api.cnb.cool
ORG_REPO="${CNB_REPO_SLUG:?missing CNB_REPO_SLUG}"
AUTH="Authorization: Bearer ${CNB_TOKEN:?missing CNB_TOKEN}"
TAG="${CNB_BRANCH:?missing CNB_BRANCH}"

# ---- Release 幂等创建/复用 ----
release_id=$(curl -s -H "$AUTH" -H "Accept: application/json" "$API/$ORG_REPO/-/releases/tags/$TAG" \
	| python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))' 2>/dev/null || true)
body=$(cat RELEASE_NOTES.md 2>/dev/null | head -c 4000 || true)
if [[ -z $release_id ]]; then
	release_id=$(curl -fsS -X POST "$API/$ORG_REPO/-/releases" \
		-H "$AUTH" -H "Content-Type: application/json" -H "Accept: application/json" \
		-d "$(python3 -c 'import json,sys; print(json.dumps({"tag_name":sys.argv[1],"name":sys.argv[1],"body":sys.argv[2],"target_commitish":"main"}))' "$TAG" "$body")" \
		| python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
else
	# 复用已存在 Release 时同步描述(重跑构建时 body 需要刷新)
	curl -fsS -X PATCH "$API/$ORG_REPO/-/releases/$release_id" \
		-H "$AUTH" -H "Content-Type: application/json" -H "Accept: application/json" \
		-d "$(python3 -c 'import json,sys; print(json.dumps({"body":sys.argv[1]}))' "$body")" \
		>/dev/null 2>&1 || true
fi
echo "release: $TAG (id=$release_id)"

# ---- 附件上传(预签名 URL 三段式) ----
upload() {
	local file=$1 fname fsize resp up verify
	if [[ ! -f $file ]]; then
		echo "ERROR: missing attachment: $file" >&2
		return 1
	fi
	fname=$(basename "$file"); fsize=$(stat -c%s "$file")
	echo "==> uploading $fname ($((fsize/1024/1024)) MiB)"
	resp=$(curl -fsS -X POST "$API/$ORG_REPO/-/releases/$release_id/asset-upload-url" \
		-H "$AUTH" -H "Content-Type: application/json" -H "Accept: application/json" \
		-d "$(python3 -c 'import json,sys; print(json.dumps({"asset_name":sys.argv[1],"size":int(sys.argv[2]),"overwrite":True}))' "$fname" "$fsize")")
	up=$(echo "$resp" | python3 -c 'import json,sys; print(json.load(sys.stdin)["upload_url"])')
	verify=$(echo "$resp" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verify_url"])')
	curl -fsS -X PUT --max-time 7200 -T "$file" "$up"
	curl -fsS -X POST -H "$AUTH" -H "Accept: application/json" "$verify"
	echo "uploaded: $fname"
}

# 产物汇总目录: 与 build-full.sh [6/6] 的 mkdir/cp/tar 输出保持一致
release_dir=build/release
[[ -d $release_dir ]] || { echo "ERROR: $release_dir missing; run build-full.sh first" >&2; exit 1; }

# 内核: [6/6] 已把 planck-kernel/build/planck-kernel-*.tar.zst* 复制进 release_dir;
# 用 glob 取实际文件名(普通目录 readdir 正常), 不依赖 kernel.release 内容
shopt -s nullglob
kernel_archives=("$release_dir"/planck-kernel-*.tar.zst)
if [[ ${#kernel_archives[@]} -ne 1 ]]; then
	echo "ERROR: expected exactly 1 kernel archive in $release_dir, found ${#kernel_archives[@]}" >&2
	exit 1
fi
kernel_archive=${kernel_archives[0]}
upload "$kernel_archive"
upload "$kernel_archive.sha256"
for img in planck-debian-trixie-arm64 planck-debian-trixie-arm64-waydroid; do
	upload "$release_dir/$img.img.tar.zst"
	upload "$release_dir/$img.img.tar.zst.sha256"
done

echo "==> attachments ready: https://cnb.cool/$ORG_REPO/-/releases/tag/$TAG"
