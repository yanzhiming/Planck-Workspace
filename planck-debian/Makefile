# SPDX-License-Identifier: GPL-2.0-only

SHELL := /bin/bash
PROJECT_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

.PHONY: all check userspace rootfs image package clean help

all: rootfs

check:
	"$(PROJECT_DIR)scripts/check.sh"

userspace:
	"$(PROJECT_DIR)scripts/build-userspace.sh"

rootfs: check userspace
	"$(PROJECT_DIR)scripts/build-rootfs.sh"

image: rootfs
	"$(PROJECT_DIR)scripts/build-image.sh"

package: image
	"$(PROJECT_DIR)scripts/package.sh"

clean:
	rm -rf "$(PROJECT_DIR)build"

help:
	@printf '%s\n' \
	  'make check      Validate Debian project inputs' \
	  'make userspace  Build QRTR, tqftpserv and rmtfs' \
	  'make rootfs     Build Debian arm64 rootfs through QEMU' \
	  'make image      Create a GPT/UEFI flashable disk image' \
	  'make package    Create rootfs archive' \
	  'make clean      Remove generated output'
