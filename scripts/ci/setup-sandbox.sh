#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CNB 沙箱适配: 宿主内核 5.4 缺 openat2, GNU tar 1.35 解压子目录文件
# 报 ENOSYS(Function not implemented); busybox tar 用经典 syscall 正常。
# 本脚本生成 /usr/bin/tar wrapper:
#   解压类(-x*/-t*/x*/t*) -> busybox tar(先解码 data.tar.{xz,zst,gz,bz2})
#   创建类(-cf、-I zstd) -> GNU tar(/usr/bin/tar.gnu)
# 并隐藏 dpkg-deb 让 debootstrap 走 ar+tar 提取路径。
#
# 注意: wrapper 内容必须顶格写入(无 tab 前缀): 首行 shebang 前不能有
# 空白, 否则内核不识别 shebang, Debian 的 /bin/sh(dash)会因数组语法
# 报错("Syntax error: '(' unexpected")。

set -uo pipefail

if command -v busybox >/dev/null; then
	# 清除历史误操作残留的自环符号链接(usrmerge 下对 /bin、/sbin 做 ln
	# 会落到 /usr/bin 下形成 /usr/bin/tar -> /usr/bin/tar)。
	[[ -L /usr/bin/tar ]] && rm -f /usr/bin/tar
	[[ -L /usr/sbin/tar ]] && rm -f /usr/sbin/tar
	# 保存一份 GNU tar(创建/压缩用)。
	if [[ -x /usr/bin/tar && ! -x /usr/bin/tar.gnu ]]; then
		mv /usr/bin/tar /usr/bin/tar.gnu
	fi
	# 兜底: /usr/bin/tar 丢失时从 /usr/sbin/tar 恢复 GNU(硬链接残留场景)
	if [[ ! -x /usr/bin/tar.gnu && -x /usr/sbin/tar ]]; then
		cp -a /usr/sbin/tar /usr/bin/tar.gnu
	fi
	# /usr/sbin 为真实目录时, 移除旧 tar 目录项并链接 wrapper;
	# 若 /usr/sbin 本身是目录符号链接(如 -> /usr/bin), 则 /usr/sbin/tar
	# 即 /usr/bin/tar, 已被 wrapper 覆盖, 跳过以免自环。
	if [[ ! -L /usr/sbin ]]; then
		rm -f /usr/sbin/tar
		ln -s /usr/bin/tar /usr/sbin/tar
	fi
fi

if command -v busybox >/dev/null && [[ -x /usr/bin/tar.gnu ]]; then
	# wrapper 内容顶格(首行 shebang 必须无前导空白; 见文件头注释)。
	cat > /usr/bin/tar <<'WRAPPER_EOF'
#!/bin/bash
set -uo pipefail

args=("$@")
is_extract=0
new=()
for a in "${args[@]}"; do
	case "$a" in
		-x*|-t*|x*|t*) is_extract=1; a="-xf" ;;
	esac
	new+=("$a")
done

if [[ $is_extract -eq 1 ]]; then
	# Debian busybox 未编译 xz/zstd 支持("short read"), 需要先把
	# debootstrap ar 路径的 data.tar.* 压缩流解码为纯 tar。
	for ((i = 0; i < ${#new[@]}; i++)); do
		case "${new[$i]}" in
			data.tar.xz|data.tar.zst|data.tar.gz|data.tar.bz2)
				dec=/tmp/data.tar.dec
				rm -f "$dec"
				case "${new[$i]}" in
					*.zst) zstd -q -d -f "${new[$i]}" -o "$dec" 2>/dev/null ;;
					*.xz)  xz -q -d -c "${new[$i]}" > "$dec" 2>/dev/null ;;
					*.gz)  gzip -q -d -c "${new[$i]}" > "$dec" 2>/dev/null ;;
					*.bz2) bzip2 -q -d -c "${new[$i]}" > "$dec" 2>/dev/null ;;
				esac
				if [[ ! -s $dec ]]; then
					echo "tar wrapper: decode of ${new[$i]} failed" >&2
					exit 1
				fi
				new[$i]=$dec
				;;
		esac
	done
	exec busybox tar "${new[@]}"
fi

exec /usr/bin/tar.gnu "${args[@]}"
WRAPPER_EOF
	chmod 0755 /usr/bin/tar
fi

if [[ -x /usr/bin/dpkg-deb ]]; then
	mv /usr/bin/dpkg-deb /usr/bin/dpkg-deb.disabled
	echo "sandbox: dpkg-deb hidden (debootstrap will use ar+tar)"
fi

echo "sandbox: tar wrapper ready ($(busybox tar --version 2>&1 | head -1))"
