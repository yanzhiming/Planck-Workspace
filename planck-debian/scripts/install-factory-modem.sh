#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail

backup_dir=${1:?usage: install-factory-modem.sh BACKUP_DIR ROOTFS}
rootfs=${2:?usage: install-factory-modem.sh BACKUP_DIR ROOTFS}
target="$rootfs/var/lib/rmtfs"

declare -A expected_sizes=(
	[modemst1.img]=2097152
	[modemst2.img]=2097152
	[fsg.img]=2097152
	[fsc.img]=131072
)

for image in "${!expected_sizes[@]}"; do
	[[ -f $backup_dir/$image ]] || {
		printf 'missing factory modem image: %s\n' "$backup_dir/$image" >&2
		exit 1
	}
	[[ $(stat -c %s "$backup_dir/$image") -eq ${expected_sizes[$image]} ]] || {
		printf 'unexpected size for factory modem image: %s\n' "$backup_dir/$image" >&2
		exit 1
	}
done

install -d -m 0755 "$target"
install -m 0600 "$backup_dir/modemst1.img" "$target/modem_fs1"
install -m 0600 "$backup_dir/modemst2.img" "$target/modem_fs2"
install -m 0600 "$backup_dir/fsg.img" "$target/modem_fsg"
install -m 0600 "$backup_dir/fsc.img" "$target/modem_fsc"

printf 'installed factory modem images into %s\n' "$target"
