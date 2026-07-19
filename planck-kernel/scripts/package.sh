#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

[[ -d $ARTIFACT_DIR ]] || die "artifacts are missing; run make build first"
release=$(<"$ARTIFACT_DIR/kernel.release")
archive="$PROJECT_DIR/build/planck-kernel-$release.tar.zst"
tar --zstd -cf "$archive" -C "$ARTIFACT_DIR" .
sha256sum "$archive" > "$archive.sha256"
printf 'package: %s\nchecksum: %s\n' "$archive" "$archive.sha256"
