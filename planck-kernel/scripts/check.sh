#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

command -v make >/dev/null || die "GNU make is required"
command -v "${CROSS_COMPILE}gcc" >/dev/null || die "missing ${CROSS_COMPILE}gcc"
command -v "${CROSS_COMPILE}ld" >/dev/null || die "missing ${CROSS_COMPILE}ld"
[[ -f $SRC_DIR/Makefile ]] || die "kernel source is missing: $SRC_DIR"
[[ -f $SRC_DIR/$DTS_PATH ]] || die "Planck DTS is missing: $SRC_DIR/$DTS_PATH"
[[ -f $KERNEL_CONFIG_FRAGMENT ]] || die "Planck config fragment is missing: $KERNEL_CONFIG_FRAGMENT"

printf 'project: %s\nsource:  %s\noutput:  %s\ncross:   %s\ninputs:  ok\n' \
	"$PROJECT_DIR" "$SRC_DIR" "$OUTPUT_DIR" "$CROSS_COMPILE"
