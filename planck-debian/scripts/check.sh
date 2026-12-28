#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

command -v sha256sum >/dev/null || die "sha256sum is required"
command -v tar >/dev/null || die "tar is required"
command -v zstd >/dev/null || die "zstd is required"
command -v chroot >/dev/null || die "chroot is required"
[[ -x $QEMU_BINARY ]] || die "QEMU arm64 binary is missing: $QEMU_BINARY"
case $ROOTFS_TOOL in
	auto)
		command -v mmdebstrap >/dev/null || command -v debootstrap >/dev/null ||
			die "install mmdebstrap or debootstrap"
		;;
	mmdebstrap|debootstrap) command -v "$ROOTFS_TOOL" >/dev/null || die "$ROOTFS_TOOL is not installed" ;;
	*) die "unsupported ROOTFS_TOOL: $ROOTFS_TOOL" ;;
esac

[[ -f $FIRMWARE_DIR/SHA256SUMS ]] || die "firmware checksums are missing"
(cd "$PROJECT_DIR" && sha256sum -c firmware/SHA256SUMS >/dev/null) ||
	die "firmware checksum verification failed"

[[ -f $KERNEL_ARTIFACTS/kernel.release ]] || die "kernel artifacts are missing: $KERNEL_ARTIFACTS"
release=$(<"$KERNEL_ARTIFACTS/kernel.release")
[[ -n $release && $release != *$'\n'* ]] || die "kernel.release is invalid"
for artifact in Image Module.symvers "config-$release"; do
	[[ -f $KERNEL_ARTIFACTS/$artifact ]] || die "kernel artifact is missing: $artifact"
done
[[ -f $KERNEL_ARTIFACTS/modules/lib/modules/$release/modules.dep ]] ||
	die "installed module metadata is missing"

for source in \
	userspace/qrtr/meson.build \
	userspace/tqftpserv/meson.build \
	userspace/rmtfs/Makefile \
	services/rmtfs-dir.service \
	services/planck-rmtfs-storage.service \
	services/tqftpserv.service \
	services/udev/rules.d/99-planck-rmtfs.rules \
	services/systemd/modules-load.d/planck.conf; do
	[[ -f $PROJECT_DIR/$source ]] || die "project input is missing: $source"
done

"$PROJECT_DIR/scripts/check-cream-chocolate.sh"

printf 'project: %s\nkernel:  %s (%s)\ninputs:  ok\n' \
	"$PROJECT_DIR" "$KERNEL_ARTIFACTS" "$release"
