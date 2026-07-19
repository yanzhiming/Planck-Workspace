#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail

source_dir=${1:?usage: import-mcfg.sh WINDOWS_MCFG_PACKAGE FIRMWARE_DIR}
firmware_dir=${2:?usage: import-mcfg.sh WINDOWS_MCFG_PACKAGE FIRMWARE_DIR}
inf="$source_dir/mcfg_subsys_ext850.inf"
payload_dir="$source_dir/MCFG"

[[ -f $inf ]] || { printf 'missing INF: %s\n' "$inf" >&2; exit 1; }
[[ -d $payload_dir ]] || { printf 'missing payload directory: %s\n' "$payload_dir" >&2; exit 1; }

mapping=$(mktemp)
trap 'rm -f "$mapping"' EXIT

iconv -f UTF-16LE -t UTF-8 "$inf" | perl -ne '
	if (/^;.*remote path \\rfs\\msm\\mpss\\readonly\\firmware\\image\\(.+)$/i) {
		$remote = $1;
		$remote =~ s/\r$//;
		$remote =~ s!\\!/!g;
	} elsif (/"Local".*\\MCFG\\(MCFG\.\d+)/i) {
		$local = $1;
		print "$local\t$remote\n";
	}
' > "$mapping"

[[ $(wc -l < "$mapping") -eq 160 ]] || {
	printf 'expected 160 MCFG mappings, found %s\n' "$(wc -l < "$mapping")" >&2
	exit 1
}

while IFS=$'\t' read -r source relative_path; do
	[[ -f $payload_dir/$source ]] || {
		printf 'missing payload: %s\n' "$payload_dir/$source" >&2
		exit 1
	}
	install -D -m 0644 "$payload_dir/$source" "$firmware_dir/$relative_path"
done < "$mapping"

printf 'imported 160 MCFG files into %s/modem_pr\n' "$firmware_dir"
