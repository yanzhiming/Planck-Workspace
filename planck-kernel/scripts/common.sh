#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail

PROJECT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
ENV_FILE="$PROJECT_DIR/project.env"
if [[ -f $ENV_FILE ]]; then
	# shellcheck disable=SC1090
	source "$ENV_FILE"
fi

if [[ -z ${CROSS_COMPILE+x} ]]; then CROSS_COMPILE=aarch64-linux-gnu-; fi
: "${OUTPUT_DIR:=$PROJECT_DIR/build/kernel}"
: "${ARTIFACT_DIR:=$PROJECT_DIR/build/artifacts}"
: "${JOBS:=$(nproc)}"
: "${KERNEL_DEFCONFIG:=defconfig}"
: "${KERNEL_CONFIG_FRAGMENT:=config/planck-minimal.config}"
: "${DTB:=sdm850-huawei-matebook-e-2019.dtb}"

SRC_DIR="$PROJECT_DIR/src"
if [[ $OUTPUT_DIR != /* ]]; then OUTPUT_DIR="$PROJECT_DIR/$OUTPUT_DIR"; fi
if [[ $ARTIFACT_DIR != /* ]]; then ARTIFACT_DIR="$PROJECT_DIR/$ARTIFACT_DIR"; fi
OUTPUT_DIR=$(realpath -m "$OUTPUT_DIR")
ARTIFACT_DIR=$(realpath -m "$ARTIFACT_DIR")
DTB_PATH="arch/arm64/boot/dts/qcom/$DTB"
DTB_TARGET="qcom/$DTB"
DTS_PATH="arch/arm64/boot/dts/qcom/${DTB%.dtb}.dts"
if [[ $KERNEL_CONFIG_FRAGMENT != /* ]]; then
	KERNEL_CONFIG_FRAGMENT="$PROJECT_DIR/$KERNEL_CONFIG_FRAGMENT"
fi

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

kernel_make()
{
	make -C "$SRC_DIR" O="$OUTPUT_DIR" ARCH=arm64 \
		CROSS_COMPILE="$CROSS_COMPILE" -j"$JOBS" "$@"
}
