#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

rootfs=${1:-$ROOTFS_DIR}
rootfs=$(realpath -m "$rootfs")
font_source=${ORGANIZED_FONTS_DIR:-"$PROJECT_DIR/../../organized_fonts"}
wallpaper_source=${PLANCK_WALLPAPER_DIR:-"$PROJECT_DIR/assets/wallpapers/HUAWEI"}
[[ -d $wallpaper_source ]] || die "wallpaper directory is missing: $wallpaper_source"
music_source=${PLANCK_MUSIC_FILE:-"$PROJECT_DIR/assets/music/Dream_It_Possible.mp3"}
[[ -f $music_source ]] || die "music file is missing: $music_source"
install -d "$rootfs/usr/lib/firmware" "$rootfs/usr/bin" \
	"$rootfs/usr/libexec" "$rootfs/etc/systemd/system" \
	"$rootfs/etc/udev/rules.d" "$rootfs/etc/modules-load.d" \
	"$rootfs/etc/systemd/journald.conf.d" \
	"$rootfs/etc/systemd/logind.conf.d" \
	"$rootfs/etc/systemd/sleep.conf.d" \
	"$rootfs/etc/systemd/system.conf.d" \
	"$rootfs/etc/NetworkManager/conf.d" \
	"$rootfs/etc/ssh/sshd_config.d" \
	"$rootfs/etc/initramfs-tools/hooks" "$rootfs/etc/dconf/profile" \
	"$rootfs/etc/dconf/db/local.d" "$rootfs/var/log/journal" \
	"$rootfs/etc/wireplumber/wireplumber.conf.d" \
	"$rootfs/usr/share/gnome-background-properties" \
	"$rootfs/usr/share/metainfo" \
	"$rootfs/usr/local/share/applications" "$rootfs/etc/xdg"

install -d "$rootfs/usr/share/backgrounds/HUAWEI"
install -D -m 0755 "$PROJECT_DIR/scripts/planck-install" "$rootfs/usr/local/sbin/planck-install"
install -D -m 0755 "$SERVICES_DIR/planck-powerkey-lock" \
	"$rootfs/usr/libexec/planck-powerkey-lock"
install -D -m 0755 "$PROJECT_DIR/scripts/planck-network-mac" \
	"$rootfs/usr/libexec/planck-network-mac"
install -D -m 0755 "$PROJECT_DIR/scripts/planck-swap" \
	"$rootfs/usr/libexec/planck-swap"
tar -C "$wallpaper_source" -cf - . | \
	tar -C "$rootfs/usr/share/backgrounds/HUAWEI" -xf -
install -m 0644 "$wallpaper_source/../planck-wallpapers.xml" \
	"$rootfs/usr/share/gnome-background-properties/planck-wallpapers.xml"
install -m 0644 "$SERVICES_DIR/mimeapps/planck-mimeapps.list" \
	"$rootfs/etc/xdg/mimeapps.list"
if [ -d "$SERVICES_DIR/metainfo" ]; then
	find "$SERVICES_DIR/metainfo" -maxdepth 1 -type f -name '*.metainfo.xml' -print0 |
		while IFS= read -r -d '' meta; do
			install -m 0644 "$meta" "$rootfs/usr/share/metainfo/$(basename "$meta")"
		done
fi

ext_src="$PROJECT_DIR/assets/gnome-shell-extensions"
if [[ -d $ext_src ]]; then
	install -d "$rootfs/usr/share/gnome-shell/extensions"
	while IFS= read -r -d '' ext; do
		uuid=$(basename "$ext")
		install -d "$rootfs/usr/share/gnome-shell/extensions/$uuid"
		tar -C "$ext" -cf - . | tar -C "$rootfs/usr/share/gnome-shell/extensions/$uuid" -xf -
		find "$rootfs/usr/share/gnome-shell/extensions/$uuid" -type d -exec chmod 755 {} +
		find "$rootfs/usr/share/gnome-shell/extensions/$uuid" -type f -exec chmod 644 {} +
		chown -R root:root "$rootfs/usr/share/gnome-shell/extensions/$uuid"
		if [[ -d $rootfs/usr/share/gnome-shell/extensions/$uuid/schemas ]]; then
			if command -v glib-compile-schemas >/dev/null 2>&1; then
				glib-compile-schemas "$rootfs/usr/share/gnome-shell/extensions/$uuid/schemas"
			elif [[ -x $rootfs/usr/bin/glib-compile-schemas && -x $rootfs/usr/bin/qemu-aarch64-static ]]; then
				chroot "$rootfs" /usr/bin/qemu-aarch64-static /usr/bin/glib-compile-schemas "/usr/share/gnome-shell/extensions/$uuid/schemas"
			fi
		fi
		if [[ -d $ext/schemas ]]; then
			install -d "$rootfs/usr/share/glib-2.0/schemas"
			find "$ext/schemas" -maxdepth 1 -type f -name '*.gschema.xml' -print0 |
				while IFS= read -r -d '' schema; do
					install -m 0644 "$schema" "$rootfs/usr/share/glib-2.0/schemas/$(basename "$schema")"
				done
		fi
	done < <(find "$ext_src" -mindepth 1 -maxdepth 1 -type d -print0)
fi

user_home="$rootfs/home/$ROOTFS_USER"
user_dirs_file="$user_home/.config/user-dirs.dirs"
[[ -r $user_dirs_file ]] || die "XDG user directories file is missing: $user_dirs_file"
user_uid=$(stat -c '%u' "$user_home")
user_gid=$(stat -c '%g' "$user_home")
localized_user_dirs="$SERVICES_DIR/xdg/${ROOTFS_LOCALE%%.*}/user-dirs.dirs"
if [[ -r $localized_user_dirs ]]; then
	install -o "$user_uid" -g "$user_gid" -m 0644 "$localized_user_dirs" "$user_dirs_file"
fi
while IFS='=' read -r _ user_dir; do
	user_dir=${user_dir#\"}
	user_dir=${user_dir%\"}
	case $user_dir in
	\$HOME/*) install -d -o "$user_uid" -g "$user_gid" "$user_home/${user_dir#\$HOME/}" ;;
	esac
done < "$user_dirs_file"
music_dir=$(awk -F= '$1 == "XDG_MUSIC_DIR" { gsub(/^"|"$/, "", $2); print $2; exit }' "$user_dirs_file")
case $music_dir in
\$HOME/*) music_dest="$user_home/${music_dir#\$HOME/}" ;;
/*) music_dest="$rootfs$music_dir" ;;
*) die "XDG_MUSIC_DIR is invalid: $music_dir" ;;
esac
[[ $music_dest == "$user_home/Music" ]] || rm -rf "$user_home/Music"
install -d "$music_dest"
install -m 0644 "$music_source" "$music_dest/Dream_It_Possible.mp3"
if [[ -f $rootfs/etc/passwd ]]; then
	uid=$(awk -F: -v user="$ROOTFS_USER" '$1 == user { print $3; exit }' "$rootfs/etc/passwd")
	gid=$(awk -F: -v user="$ROOTFS_USER" '$1 == user { print $4; exit }' "$rootfs/etc/passwd")
	[[ -n $uid && -n $gid ]] && chown "$uid:$gid" "$music_dest/Dream_It_Possible.mp3"
fi

install -d "$rootfs/usr/share/alsa/ucm2/Qualcomm/sdm850"
install -m 0644 "$PROJECT_DIR/ucm2/Qualcomm/sdm850"/*.conf \
	"$rootfs/usr/share/alsa/ucm2/Qualcomm/sdm850/"
install -d "$rootfs/usr/share/alsa/ucm2/conf.d/sdm845"
ln -sfn ../../Qualcomm/sdm850/HUAWEI-PAK_AL09-M1040.conf \
	"$rootfs/usr/share/alsa/ucm2/conf.d/sdm845/HUAWEIPAKAL09M1.conf"
ln -sfn ../../Qualcomm/sdm850/HUAWEI-PAK_AL09-M1040.conf \
	"$rootfs/usr/share/alsa/ucm2/conf.d/sdm845/HUAWEI-PAK_AL09-M1010-PAK_AL09_PCB.conf"

tar -C "$FIRMWARE_DIR" \
	--exclude=regulatory.db --exclude=regulatory.db.p7s -cf - . | \
	tar -C "$rootfs/usr/lib/firmware" -xf -
install -m 0644 "$FIRMWARE_DIR/qcom/sdm850/HUAWEI/AL09/Global_cal.acdb" \
	"$rootfs/usr/lib/firmware/qcom/sdm850/HUAWEI/AL09/Global_cal.acdb"
install -m 0755 "$PROJECT_DIR/build/userspace/tqftpserv/tqftpserv" "$rootfs/usr/bin/tqftpserv"
install -m 0755 "$PROJECT_DIR/build/userspace/rmtfs/rmtfs" "$rootfs/usr/bin/rmtfs"
"$PROJECT_DIR/scripts/install-factory-modem.sh" \
	"$PROJECT_DIR/firmware/factory-modem" "$rootfs"

for unit in "$SERVICES_DIR"/*.service; do
	[[ $(basename "$unit") == planck-audio-init.service ]] && continue
	install -m 0644 "$unit" "$rootfs/etc/systemd/system/$(basename "$unit")"
	dest="$rootfs/etc/systemd/system/multi-user.target.wants/$(basename "$unit")"
	install -d "$(dirname "$dest")"
	ln -sfn "/etc/systemd/system/$(basename "$unit")" "$dest"
done
install -m 0644 "$SERVICES_DIR/udev/rules.d/99-planck-rmtfs.rules" \
	"$rootfs/etc/udev/rules.d/99-planck-rmtfs.rules"
install -m 0644 "$SERVICES_DIR/systemd/modules-load.d/planck.conf" \
	"$rootfs/etc/modules-load.d/planck.conf"
install -m 0644 "$SERVICES_DIR/journald/planck-debug.conf" \
	"$rootfs/etc/systemd/journald.conf.d/planck-debug.conf"
install -m 0644 "$SERVICES_DIR/logind/planck.conf" \
	"$rootfs/etc/systemd/logind.conf.d/planck.conf"
install -m 0644 "$SERVICES_DIR/systemd/sleep.conf.d/planck.conf" \
	"$rootfs/etc/systemd/sleep.conf.d/planck.conf"
install -m 0644 "$SERVICES_DIR/systemd/system.conf.d/50-planck-wdt.conf" \
	"$rootfs/etc/systemd/system.conf.d/50-planck-wdt.conf"
install -m 0644 "$SERVICES_DIR/NetworkManager/10-planck-mac.conf" \
	"$rootfs/etc/NetworkManager/conf.d/10-planck-mac.conf"
install -m 0755 "$SERVICES_DIR/initramfs-tools/hooks/planck-firmware" \
	"$rootfs/etc/initramfs-tools/hooks/planck-firmware"
install -m 0755 "$SERVICES_DIR/initramfs-tools/hooks/planck-pdc" \
	"$rootfs/etc/initramfs-tools/hooks/planck-pdc"
install -m 0755 "$SERVICES_DIR/planck-modem-report" \
	"$rootfs/usr/libexec/planck-modem-report"
install -m 0644 "$SERVICES_DIR/planck-modem-report.service" \
	"$rootfs/etc/systemd/system/planck-modem-report.service"
install -d "$rootfs/etc/systemd/system/multi-user.target.wants"
ln -sfn /etc/systemd/system/planck-modem-report.service \
	"$rootfs/etc/systemd/system/multi-user.target.wants/planck-modem-report.service"
install -m 0644 "$SERVICES_DIR/ssh/10-planck.conf" \
	"$rootfs/etc/ssh/sshd_config.d/10-planck.conf"
install -m 0644 "$SERVICES_DIR/environment" \
	"$rootfs/etc/environment"
install -m 0644 "$SERVICES_DIR/dconf/profile/user" \
	"$rootfs/etc/dconf/profile/user"
install -m 0644 "$SERVICES_DIR/dconf/db/local.d/00-planck-input-sources" \
	"$rootfs/etc/dconf/db/local.d/00-planck-input-sources"
install -m 0644 "$SERVICES_DIR/dconf/db/local.d/10-planck-epiphany" \
	"$rootfs/etc/dconf/db/local.d/10-planck-epiphany"
install -m 0644 "$SERVICES_DIR/dconf/db/local.d/20-planck-wallpaper" \
	"$rootfs/etc/dconf/db/local.d/20-planck-wallpaper"
install -m 0644 "$SERVICES_DIR/dconf/db/local.d/30-planck-shell" \
	"$rootfs/etc/dconf/db/local.d/30-planck-shell"
install -m 0644 "$SERVICES_DIR/wireplumber/51-planck-audio.conf" \
	"$rootfs/etc/wireplumber/wireplumber.conf.d/51-planck-audio.conf"
if [[ -d $font_source ]]; then
	font_dest="$rootfs/usr/local/share/fonts/organized"
	install -d "$font_dest"
	while IFS= read -r -d '' font; do
		install -m 0644 "$font" "$font_dest/"
	done < <(find "$font_source" -type f \( -iname '*.ttf' -o -iname '*.ttc' -o -iname '*.otf' \) -print0)
	if [[ -x $rootfs/usr/bin/fc-cache && -x $rootfs/usr/bin/qemu-aarch64-static ]]; then
		chroot "$rootfs" /usr/bin/qemu-aarch64-static /usr/bin/fc-cache -f
	fi
fi
if [[ -x $rootfs/usr/bin/dconf && -x $rootfs/usr/bin/qemu-aarch64-static ]]; then
	chroot "$rootfs" /usr/bin/qemu-aarch64-static /usr/bin/dconf update
fi
if [[ -x $rootfs/usr/bin/glib-compile-schemas && -x $rootfs/usr/bin/qemu-aarch64-static ]]; then
	chroot "$rootfs" /usr/bin/qemu-aarch64-static /usr/bin/glib-compile-schemas /usr/share/glib-2.0/schemas
fi
rm -rf "$rootfs/var/lib/planck-display-test"
rm -f "$rootfs/usr/libexec/planck-display-test" \
	"$rootfs/etc/systemd/system/planck-display-test.service" \
	"$rootfs/etc/systemd/system/multi-user.target.wants/planck-display-test.service" \
	"$rootfs/usr/libexec/planck-start-modem" \
	"$rootfs/etc/systemd/system/planck-modem.service" \
	"$rootfs/etc/systemd/system/multi-user.target.wants/planck-modem.service" \
	"$rootfs/etc/systemd/system/rmtfs.service" \
	"$rootfs/etc/systemd/system/multi-user.target.wants/rmtfs.service"
