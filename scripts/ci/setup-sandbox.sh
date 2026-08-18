#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CNB 沙箱适配: 宿主内核 5.4 缺 openat2, GNU tar 1.35 解压子目录文件
# 报 ENOSYS(Function not implemented); busybox tar 用经典 syscall 正常。
# 本脚本生成 /usr/local/bin/tar wrapper:
#   解压类(-x*/-t*) -> busybox tar(-xaf 归一为 -xf; data.tar.zst 先 zstd 解码)
#   创建类(-cf、-I zstd) -> GNU tar
# 并隐藏 dpkg-deb 让 debootstrap 走 ar+tar 提取路径。

set -uo pipefail

if command -v busybox >/dev/null; then
	# 保存一份 GNU tar(创建/压缩用)。注意 /usr/bin/tar 与 /usr/sbin/tar
	# 可能是硬链接: 只保留 /usr/bin/tar.gnu, 其余位置的旧目录项删除,
	# 统一链接到 /usr/bin/tar wrapper。
	if [[ -x /usr/bin/tar && ! -x /usr/bin/tar.gnu ]]; then
		mv /usr/bin/tar /usr/bin/tar.gnu
	fi
fi
if command -v busybox >/dev/null && [[ -x /usr/bin/tar.gnu ]]; then
	# 只处理 /usr/sbin/tar(Fedora usrmerge 下 /bin、/sbin 是目录符号链接,
	# 对 /bin/tar 做 ln 会落到 /usr/bin 下形成自环)。/usr/sbin 是真实目录,
	# 其中可能残留 GNU tar 硬链接, 删除后链接到 wrapper。
	rm -f /usr/sbin/tar
	ln -s /usr/bin/tar /usr/sbin/tar
	cat > /usr/bin/tar <<'WRAPPER_EOF'
	#!/bin/bash
	set -uo pipefail

	args=("$@")
	is_extract=0
	new=()
	for a in "${args[@]}"; do
		case "$a" in
			-x*|-t*) is_extract=1; a="-xf" ;;
		esac
		new+=("$a")
	done

	if [[ $is_extract -eq 1 ]]; then
		for ((i = 0; i < ${#new[@]}; i++)); do
			if [[ ${new[$i]} == data.tar.zst && -f data.tar.zst ]]; then
				if ! zstd -q -d -f data.tar.zst -o /tmp/data.tar.zst.dec; then
					echo "tar wrapper: zstd decode of data.tar.zst failed" >&2
					exit 1
				fi
				new[$i]=/tmp/data.tar.zst.dec
			fi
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
