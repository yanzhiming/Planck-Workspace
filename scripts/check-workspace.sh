#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail

workspace=$(cd -- "$(dirname -- "$0")/.." && pwd)
kernel="$workspace/planck-kernel"
debian="$workspace/planck-debian"

[[ -d $kernel/src/.git ]] || {
	printf 'error: kernel source Git repository is missing\n' >&2
	exit 1
}
[[ -f $kernel/config/planck-minimal.config ]] || {
	printf 'error: kernel config fragment is missing\n' >&2
	exit 1
}
[[ -f $debian/firmware/SHA256SUMS ]] || {
	printf 'error: Debian firmware checksums are missing\n' >&2
	exit 1
}

release_file="$kernel/build/artifacts/kernel.release"
rootfs_release="$debian/build/rootfs/boot/kernel.release"
if [[ -f $release_file && -f $rootfs_release ]]; then
	kernel_release=$(<"$release_file")
	installed_release=$(<"$rootfs_release")
	[[ $kernel_release == "$installed_release" ]] || {
		printf 'error: kernel/rootfs release mismatch: %s != %s\n' \
			"$kernel_release" "$installed_release" >&2
		exit 1
	}
	cmp -s "$kernel/build/artifacts/Image" "$debian/build/rootfs/boot/Image" || {
		printf 'error: rootfs kernel Image is stale\n' >&2
		exit 1
	}
	printf 'workspace: ok (%s)\n' "$kernel_release"
else
	printf 'workspace: inputs ok (artifacts not built yet)\n'
fi

