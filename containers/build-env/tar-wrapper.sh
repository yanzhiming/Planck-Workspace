#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
#
# tar wrapper for the CNB build sandbox (host kernel 5.4).
#
# GNU tar 1.35 opens files below the top directory level with openat2(),
# which does not exist on kernel 5.4 -> ENOSYS and extraction fails.
# busybox tar uses classic syscalls and works.
#
# Rule: extraction (-x*/-t*) -> busybox tar (with a decode step for
# data.tar.zst, which busybox cannot handle); everything else
# (creation, -cf, -I zstd) -> GNU tar.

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
	# debootstrap ar path uses "tar -xaf data.tar.*"; busybox tar cannot
	# read zstd streams, so decode data.tar.zst in place first.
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

exec /usr/bin/tar "${args[@]}"
