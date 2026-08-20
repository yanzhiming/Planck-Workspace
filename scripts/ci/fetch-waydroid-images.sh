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
# CNB 镜像源(用户自建, 经 CNB Release 附件分发, 避免 ota.waydro.id 直连中断)
cnb_ota="https://ota.waydroid.yanzhiming.com/data.json"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for kind in system vendor; do
  case $kind in
    system) romtype=GAPPS ;;
    vendor) romtype=MAINLINE ;;
  esac
  url=""; size=0
  # 1) 优先 CNB 镜像源(data.json: items[] 按 arch/romtype/type 筛选)
  if curl -fsSL --max-time 30 "$cnb_ota" -o "$work/cnb.json" 2>/dev/null; then
    read -r url size < <(ROMTYPE=$romtype KIND=$kind python3 -c "
import json, os
for item in json.load(open('$work/cnb.json')).get('items', []):
    if item.get('arch') == 'arm64' and item.get('romtype') == os.environ['ROMTYPE'] and item.get('type') == os.environ['KIND']:
        print(item['url'], item['size']); break
")
  fi
  # 2) 回退官方源
  if [[ -z $url ]]; then
    echo "    cnb source unavailable, falling back to ota.waydro.id"
    case $kind in
      system) json_url="$ota/system/lineage/waydroid_arm64/GAPPS.json" ;;
      vendor) json_url="$ota/vendor/waydroid_arm64/MAINLINE.json" ;;
    esac
    curl -fsSL "$json_url" -o "$work/$kind.json"
    url=$(python3 -c "import json; print(json.load(open('$work/$kind.json'))['response'][0]['url'])")
    size=$(python3 -c "import json; print(json.load(open('$work/$kind.json'))['response'][0]['size'])")
  fi
  [[ -n $url ]] || { echo "error: no $kind url from any source" >&2; exit 1; }
  total_mib=$((size/1024/1024))
  echo "==> $kind: downloading $total_mib MiB"
  # CNB 对无输出任务有 10 分钟超时; 大镜像下载需心跳输出(每 15 秒显示进度百分比)。
  curl -fsSL --retry 3 --connect-timeout 60 "$url" -o "$work/$kind.zip" &
  curl_pid=$!
  while kill -0 "$curl_pid" 2>/dev/null; do
    if [[ -f $work/$kind.zip ]]; then
      cur=$(du -m "$work/$kind.zip" 2>/dev/null | cut -f1)
      pct=$((cur * 100 / total_mib))
      echo "    ... $kind: $cur/$total_mib MiB ($pct%)"
    else
      echo "    ... $kind: downloading (0%)"
    fi
    sleep 15
  done
  wait "$curl_pid"
  unzip -o -q "$work/$kind.zip" -d "$work/$kind"
  img=$(find "$work/$kind" -name '*.img' | head -1)
  [[ -n $img ]] || { echo "error: no .img in $kind archive" >&2; exit 1; }
  install -m 0644 "$img" "$out_dir/$kind.img"
  echo "==> $kind: $(basename "$img") -> $out_dir/$kind.img"
done

ls -la "$out_dir"
