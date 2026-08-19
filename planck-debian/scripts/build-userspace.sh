#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause

set -euo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"

cc=$(target_cc)
ar=$(target_ar)
command -v "$cc" >/dev/null || die "missing $cc"
command -v "$ar" >/dev/null || die "missing $ar"

user_build="$PROJECT_DIR/build/userspace"
qrtr_build="$user_build/qrtr"
tqftp_build="$user_build/tqftpserv"
rmtfs_build="$user_build/rmtfs"
mkdir -p "$qrtr_build" "$tqftp_build" "$rmtfs_build"

common_cflags=(-O2 -Wall -Wextra -D_GNU_SOURCE)
if [[ -n $SYSROOT && ! -d $SYSROOT ]]; then
	echo "warning: SYSROOT '$SYSROOT' not found; using native compiler defaults" >&2
	SYSROOT=""
fi
if [[ -n $SYSROOT ]]; then
	[[ -d $SYSROOT ]] || die "SYSROOT does not exist: $SYSROOT"
	common_cflags+=("--sysroot=$SYSROOT" "-isystem" "$SYSROOT/usr/include/aarch64-linux-gnu")
else
	if ! printf '#include <stdio.h>\n' | "$cc" -x c - -fsyntax-only >/dev/null 2>&1; then
		die "cross compiler has no usable C headers; set SYSROOT to a Debian arm64 sysroot"
	fi
fi

library_flags=()
linker_flags=()
# qrtr/rmtfs 使用 __atomic 内建: GCC 16 默认链接 -latomic_asneeded
# (多数 sysroot 没有该库), 需 -fno-link-libatomic 禁用;
# GCC 14 不认该选项, 但会自动链接标准 -latomic(Debian 提供)。
# 用 -fsyntax-only 探测(无需 sysroot/链接): GCC 16 接受该选项,
# GCC 14 报 unrecognized -> 不加, 链接时 gcc 14 自动 -latomic(Debian 有)。
if printf 'int main(void){return 0;}\n' | "$cc" -fno-link-libatomic -x c - -fsyntax-only - 2>/dev/null; then
	linker_flags+=(-fno-link-libatomic)
fi
if [[ -n $SYSROOT ]]; then
	library_flags+=("-L$SYSROOT/usr/lib/aarch64-linux-gnu" "-L$SYSROOT/lib/aarch64-linux-gnu")
	linker_flags+=("-B$SYSROOT/usr/lib/aarch64-linux-gnu/")
else
	# native build: cover both Debian multiarch and Fedora libdir layouts
	library_flags+=("-L/usr/lib/aarch64-linux-gnu" "-L/lib/aarch64-linux-gnu" "-L/usr/lib64" "-L/lib64")
fi

printf 'building libqrtr\n'
qrtr_objects=()
for source in "$PROJECT_DIR"/userspace/qrtr/lib/*.c; do
	object="$qrtr_build/$(basename "${source%.c}.o")"
	"$cc" "${common_cflags[@]}" -I"$PROJECT_DIR/userspace/qrtr/include" \
		-c "$source" -o "$object"
	qrtr_objects+=("$object")
done
"$ar" rcs "$qrtr_build/libqrtr.a" "${qrtr_objects[@]}"

printf 'building tqftpserv\n'
"$cc" "${common_cflags[@]}" -DHAVE_ZSTD \
	-I"$PROJECT_DIR/userspace/qrtr/include" \
	-I"$PROJECT_DIR/userspace/tqftpserv" \
	-c "$PROJECT_DIR/userspace/tqftpserv/translate.c" \
	-o "$tqftp_build/translate.o"
"$cc" "${common_cflags[@]}" -DHAVE_ZSTD \
	-I"$PROJECT_DIR/userspace/qrtr/include" \
	-I"$PROJECT_DIR/userspace/tqftpserv" \
	-c "$PROJECT_DIR/userspace/tqftpserv/tqftpserv.c" \
	-o "$tqftp_build/tqftpserv.o"
"$cc" "${common_cflags[@]}" -DHAVE_ZSTD \
	-I"$PROJECT_DIR/userspace/qrtr/include" \
	-I"$PROJECT_DIR/userspace/tqftpserv" \
	-c "$PROJECT_DIR/userspace/tqftpserv/zstd-decompress.c" \
	-o "$tqftp_build/zstd-decompress.o"

"$cc" "${linker_flags[@]}" ${SYSROOT:+--sysroot="$SYSROOT"} \
	-o "$tqftp_build/tqftpserv" \
	"$tqftp_build/translate.o" "$tqftp_build/tqftpserv.o" \
	"$tqftp_build/zstd-decompress.o" "$qrtr_build/libqrtr.a" \
	"${library_flags[@]}" \
	-lzstd -lpthread

printf 'building rmtfs\n'
rmtfs_sources=(qmi_rmtfs.c rmtfs.c rproc.c sharedmem.c storage.c util.c)
rmtfs_objects=()
for name in "${rmtfs_sources[@]}"; do
	source="$PROJECT_DIR/userspace/rmtfs/$name"
	if [[ -f $PROJECT_DIR/userspace-overrides/rmtfs/$name ]]; then
		source="$PROJECT_DIR/userspace-overrides/rmtfs/$name"
	fi
	object="$rmtfs_build/${name%.c}.o"
	"$cc" "${common_cflags[@]}" \
		-I"$PROJECT_DIR/userspace/qrtr/include" \
		-I"$PROJECT_DIR/userspace/rmtfs" \
		-c "$source" -o "$object"
	rmtfs_objects+=("$object")
done
"$cc" "${linker_flags[@]}" ${SYSROOT:+--sysroot="$SYSROOT"} -o "$rmtfs_build/rmtfs" \
	"${rmtfs_objects[@]}" "$qrtr_build/libqrtr.a" \
	"${library_flags[@]}" \
	-ludev -lpthread

mkdir -p "$STAGING_DIR/usr/bin"
install -m 0755 "$tqftp_build/tqftpserv" "$STAGING_DIR/usr/bin/tqftpserv"
install -m 0755 "$rmtfs_build/rmtfs" "$STAGING_DIR/usr/bin/rmtfs"
printf 'userspace build complete\n'
