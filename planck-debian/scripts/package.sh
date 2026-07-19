#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

[[ -d $ROOTFS_DIR/etc ]] || die "rootfs is missing; run make rootfs first"
mkdir -p "$PROJECT_DIR/build"
archive="$PROJECT_DIR/build/planck-debian-${DEBIAN_SUITE}-arm64.tar.zst"
tar --zstd --numeric-owner -cf "$archive" -C "$ROOTFS_DIR" .
sha256sum "$archive" > "$archive.sha256"
printf 'package: %s\nchecksum: %s\n' "$archive" "$archive.sha256"
