#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CNB 流水线内直接上传附件到 Release(构建任务容器内执行, 文件全部可见)。
# 背景: attachments 插件任务运行在流水线成功前, 只能看到卷的共享副本,
# 本次构建写入的镜像产物对其不可见。改为在构建任务内用 CNB Release API
# (与 Waydroid-OTA 的 update.sh 相同模式) 上传全部附件。
#
# 依赖 CNB 自动注入的环境变量: CNB_TOKEN / CNB_REPO_SLUG / CNB_BRANCH

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$workspace"

API=https://api.cnb.cool
ORG_REPO=${CNB_REPO_SLUG:?missing CNB_REPO_SLUG}
AUTH="Authorization: Bearer ${CNB_TOKEN:?missing CNB_TOKEN}"
TAG=${CNB_BRANCH:?missing CNB_BRANCH}

# ---- Release 幂等创建/复用 ----
release_id=$(curl -s -H "$AUTH" -H "Accept: application/json" "$API/$ORG_REPO/-/releases/tags/$TAG" \
	| python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))' 2>/dev/null || true)
if [[ -z $release_id ]]; then
	body=$(cat RELEASE_NOTES.md 2>/dev/null | head -c 4000 || true)
	release_id=$(curl -fsS -X POST "$API/$ORG_REPO/-/releases" \
		-H "$AUTH" -H "Content-Type: application/json" -H "Accept: application/json" \
		-d "$(python3 -c 'import json,sys; print(json.dumps({"tag_name":sys.argv[1],"name":sys.argv[1],"body":sys.argv[2],"target_commitish":"main"}))' "$TAG" "$body")" \
		| python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
fi
echo "release: $TAG (id=$release_id)"

# ---- 附件上传(预签名 URL 三段式) ----
upload() {
	local file=$1 fname fsize resp up verify
	[[ -f $file ]] || { echo "skip missing: $file"; return 0; }
	# CNB rw 卷 readdir/遍历异常但 stat/open 正常: 先复制到容器本地
	# /tmp(与压缩写入对称的 open+read), 再从本地副本上传, 绕开卷怪癖。
	mkdir -p /tmp/upload
	fname=$(basename "$file")
	cp "$file" "/tmp/upload/$fname"
	fsize=$(stat -c%s "/tmp/upload/$fname")
	echo "==> uploading $fname ($((fsize/1024/1024)) MiB)"
	resp=$(curl -fsS -X POST "$API/$ORG_REPO/-/releases/$release_id/asset-upload-url" \
		-H "$AUTH" -H "Content-Type: application/json" -H "Accept: application/json" \
		-d "$(python3 -c 'import json,sys; print(json.dumps({"asset_name":sys.argv[1],"size":int(sys.argv[2]),"overwrite":True}))' "$fname" "$fsize")")
	up=$(echo "$resp" | python3 -c 'import json,sys; print(json.load(sys.stdin)["upload_url"])')
	verify=$(echo "$resp" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verify_url"])')
	curl -fsS -X PUT --max-time 7200 -T "/tmp/upload/$fname" "$up"
	curl -fsS -X POST -H "$AUTH" -H "Accept: application/json" "$verify"
	rm -f "/tmp/upload/$fname"
	echo "uploaded: $fname"
}

# 显式文件列表(项目内文件名固定)。不用 glob/find: 两者在 rw 卷
# 挂载的 build/release 上遍历异常(glob 不展开 / find 空结果),
# 而 stat 具体路径(与 ls 同路径解析)正常。
release=$(<planck-kernel/build/artifacts/kernel.release 2>/dev/null || true)
[[ -n $release ]] || release=planck-dirty
kernel_archive="planck-kernel/build/planck-kernel-$release.tar.zst"
upload "$kernel_archive"
upload "$kernel_archive.sha256"
for img in planck-debian-trixie-arm64 planck-debian-trixie-arm64-waydroid; do
	upload "planck-debian/build/release/$img.img.tar.zst"
	upload "planck-debian/build/release/$img.img.tar.zst.sha256"
done

echo "==> attachments ready: https://cnb.cool/$ORG_REPO/-/releases/tag/$TAG"
