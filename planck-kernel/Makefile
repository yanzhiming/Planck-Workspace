# SPDX-License-Identifier: GPL-2.0-only

SHELL := /bin/bash
PROJECT_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

.PHONY: all check build package clean help

all: build

check:
	"$(PROJECT_DIR)scripts/check.sh"

build:
	"$(PROJECT_DIR)scripts/build.sh"

package: build
	"$(PROJECT_DIR)scripts/package.sh"

clean:
	rm -rf "$(PROJECT_DIR)build"

help:
	@printf '%s\n' \
	  'make check    Validate kernel source and host tools' \
	  'make build    Build Image, modules and Planck DTB' \
	  'make package  Create kernel artifact archive' \
	  'make clean    Remove generated output'
