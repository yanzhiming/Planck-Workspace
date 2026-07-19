#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

"$PROJECT_DIR/scripts/check.sh" >/dev/null
mkdir -p "$OUTPUT_DIR" "$ARTIFACT_DIR"

if [[ ! -f $OUTPUT_DIR/.config ]]; then
	if [[ $KERNEL_DEFCONFIG == allnoconfig ]]; then
		KCONFIG_ALLCONFIG="$KERNEL_CONFIG_FRAGMENT" kernel_make allnoconfig
	else
		kernel_make "$KERNEL_DEFCONFIG"
		"$SRC_DIR/scripts/kconfig/merge_config.sh" -m -O "$OUTPUT_DIR" \
			"$OUTPUT_DIR/.config" "$KERNEL_CONFIG_FRAGMENT"
		kernel_make olddefconfig
	fi
fi

kernel_make Image modules "$DTB_TARGET"
release=$(kernel_make -s kernelrelease)
rm -rf "$ARTIFACT_DIR"
mkdir -p "$ARTIFACT_DIR/modules"
kernel_make INSTALL_MOD_PATH="$ARTIFACT_DIR/modules" modules_install
cp -a "$OUTPUT_DIR/arch/arm64/boot/Image" "$ARTIFACT_DIR/Image"
cp -a "$OUTPUT_DIR/$DTB_PATH" "$ARTIFACT_DIR/$DTB"
cp -a "$OUTPUT_DIR/Module.symvers" "$ARTIFACT_DIR/Module.symvers"
cp -a "$OUTPUT_DIR/.config" "$ARTIFACT_DIR/config-$release"
printf '%s\n' "$release" > "$ARTIFACT_DIR/kernel.release"
printf 'kernel build complete\nrelease: %s\nartifacts: %s\n' "$release" "$ARTIFACT_DIR"
