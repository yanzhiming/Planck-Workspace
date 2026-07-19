SHELL := /bin/bash

.PHONY: check kernel rootfs image package status

check:
	$(MAKE) -C planck-kernel check
	@if [[ -f planck-kernel/build/artifacts/kernel.release ]]; then \
		$(MAKE) -C planck-debian check; \
	else \
		printf '%s\n' 'debian: kernel artifacts not built; input-only check'; \
	fi
	./scripts/check-workspace.sh

kernel:
	$(MAKE) -C planck-kernel build

rootfs: kernel
	$(MAKE) -C planck-debian rootfs

image: kernel
	$(MAKE) -C planck-debian image

package: kernel
	$(MAKE) -C planck-kernel package
	$(MAKE) -C planck-debian package

status:
	@git status --short --branch
	@git -C planck-kernel/src status --short --branch
