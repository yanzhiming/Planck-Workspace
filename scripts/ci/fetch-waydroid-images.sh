#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CI 专用: 下载 Waydroid Android 镜像(system/vendor)用于内嵌进镜像。
# 云端网络快, 无需从设备拷贝。下载源与 waydroid init 一致(ota.waydro.id)。

set -euo pipefail

out_dir="${1:-$(pwd)/build/waydroid-images}"
out_dir=$(realpath -m "$out_dir")
mkdir -p "$out_dir"
cd "$out_dir"

ota=https://ota.waydro.id
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for kind in system vendor; do
  case $kind in
    system) json_url="$ota/system/lineage/waydroid_arm64/GAPPS.json" ;;
    vendor) json_url="$ota/vendor/waydroid_arm64/MAINLINE.json" ;;
  esac
  curl -fsSL "$json_url" -o "$work/$kind.json"
  url=$(python3 -c "import json; print(json.load(open('$work/$kind.json'))['response'][0]['url'])")
  size=$(python3 -c "import json; print(json.load(open('$work/$kind.json'))['response'][0]['size'])")
  echo "==> $kind: downloading $((size/1024/1024)) MiB"
  # CNB 对无输出任务有 10 分钟超时; 大镜像下载需心跳输出。
  curl -fsSL --retry 3 --connect-timeout 60 "$url" -o "$work/$kind.zip" &
  curl_pid=$!
  while kill -0 "$curl_pid" 2>/dev/null; do
    if [[ -f $work/$kind.zip ]]; then
      echo "    ... $kind: $(du -m "$work/$kind.zip" 2>/dev/null | cut -f1) MiB downloaded"
    else
      echo "    ... $kind: downloading"
    fi
    sleep 30
  done
  wait "$curl_pid"
  unzip -o -q "$work/$kind.zip" -d "$work/$kind"
  img=$(find "$work/$kind" -name '*.img' | head -1)
  [[ -n $img ]] || { echo "error: no .img in $kind archive" >&2; exit 1; }
  install -m 0644 "$img" "$out_dir/$kind.img"
  echo "==> $kind: $(basename "$img") -> $out_dir/$kind.img"
done

ls -la "$out_dir"
