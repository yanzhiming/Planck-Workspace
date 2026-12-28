#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# 构建期安装 Cream & Chocolate 主题到 rootfs。只写系统级资源，不运行任何
# 面向当前桌面用户的交互脚本，也不依赖 GNOME/D-Bus/systemd --user。
set -euo pipefail
source "$(dirname -- "$0")/common.sh"
# 允许在离线模拟环境中覆盖 chroot 前缀（正式构建保持 common.sh 默认）
if [[ -n ${CHROOT_QEMU_CMD+x} ]]; then
	read -r -a CHROOT_QEMU <<<"$CHROOT_QEMU_CMD"
fi

rootfs=${1:-$ROOTFS_DIR}
rootfs=$(realpath -m "$rootfs")
assets="$PROJECT_DIR/assets/cream-chocolate"
ext_src="$PROJECT_DIR/assets/gnome-shell-extensions"

[[ -d $assets/themes/Cream-Chocolate ]] || die "cream-chocolate themes missing"
[[ -f $rootfs/usr/share/gnome-shell/gnome-shell-theme.gresource ]] ||
	die "GNOME Shell theme gresource is missing in rootfs; install gnome-shell first"

install -d "$rootfs/usr/share/themes" \
	"$rootfs/usr/share/backgrounds/cream-chocolate" \
	"$rootfs/usr/share/gnome-background-properties" \
	"$rootfs/usr/local/share/cream-chocolate" \
	"$rootfs/usr/local/share/cream-chocolate/gdm" \
	"$rootfs/usr/local/share/flatpak/overrides" \
	"$rootfs/usr/libexec"

# 1. 主题资源（/usr/share/themes），附加 GNOME 48 兼容覆盖。
for theme in Cream-Chocolate Cream-Chocolate-Dark; do
	src="$assets/themes/$theme"
	dst="$rootfs/usr/share/themes/$theme"
	[[ -d $src ]] || die "theme directory is missing: $src"
	install -d "$dst"
	tar -C "$src" -cf - . | tar -C "$dst" -xf -
	cat "$assets/gnome48-compat.css" >> "$dst/gnome-shell/gnome-shell.css"
	find "$dst" -type d -exec chmod 755 {} +
	find "$dst" -type f -exec chmod 644 {} +
	chown -R root:root "$dst"
done

# 2. GNOME Shell 主题资源覆盖：读取发行版自带 gresource 的浅/深基础样式，
#    追加主题样式，使锁屏（unlock-dialog 模式）与登录界面也能保持主题外观。
# 在 rootfs 内直接生成：gresource 读取本系统的主题资源。
# 只有 gresource 与实际样式资源都可用时才生成覆盖；任一失败即彻底跳过，
# 保证 GDM/锁屏保留发行版原生样式（含高对比度与安全回退）。
gdm_ready=0
if [[ -x $rootfs/usr/bin/gresource ]]; then
	rm -f "$rootfs"/usr/local/share/cream-chocolate/gdm/gnome-shell-*.css
	if chroot "$rootfs" "${CHROOT_QEMU[@]}" /bin/sh -c '
set -eu
gresource=/usr/share/gnome-shell/gnome-shell-theme.gresource
out_dir=/usr/local/share/cream-chocolate/gdm
for variant in light dark; do
  base=$(gresource extract "$gresource" "/org/gnome/shell/theme/gnome-shell-$variant.css")
  theme=Cream-Chocolate
  if [ "$variant" = dark ]; then
    theme=Cream-Chocolate-Dark
  fi
  css="/usr/share/themes/$theme/gnome-shell/gnome-shell.css"
  [ -s "$css" ] || exit 1
  if [ "$variant" = dark ]; then
    [ -s "/usr/share/themes/$theme/gnome-shell/gdm.css" ] || exit 1
  fi
  printf "%s\n" "$base" > "$out_dir/gnome-shell-$variant.css"
  cat "$css" >> "$out_dir/gnome-shell-$variant.css"
  if [ "$variant" = dark ]; then
    cat "/usr/share/themes/$theme/gnome-shell/gdm.css" >> "$out_dir/gnome-shell-dark.css"
  fi
done
'; then
		gdm_ready=1
	fi
fi
if (( gdm_ready )); then
	install -Dm0644 "$assets/session/cream-chocolate-gdm.conf" \
		"$rootfs/etc/systemd/user/org.gnome.Shell@gdm.service.d/cream-chocolate.conf"
	install -Dm644 "$assets/session/gdm-color-scheme.desktop" \
		"$rootfs/usr/share/gdm/autostart/LoginWindow/cream-chocolate-color-scheme.desktop"
	install -Dm644 "$assets/session/gdm-color-scheme.desktop" \
		"$rootfs/usr/share/gdm/greeter/autostart/cream-chocolate-color-scheme.desktop"
	install -Dm0755 "$assets/session/gdm-color-scheme.sh" \
		"$rootfs/usr/local/share/cream-chocolate/gdm/set-color-scheme.sh"
else
	# gresource 或所需样式资源不可用时保留原生回退，不写 GDM 覆盖
	printf 'warn: gresource extraction failed; keeping stock Shell/GDM styles\n' >&2
fi

# 3. 用户会话跟随服务：只提供 systemd user unit，不创建系统级 enable 链接，
#    由用户在会话内按需启用。
install -Dm0644 "$assets/session/theme-mode.mjs" \
	"$rootfs/usr/local/share/cream-chocolate/theme-mode.mjs"
install -Dm0644 "$assets/session/cream-chocolate.service" \
	"$rootfs/usr/lib/systemd/user/cream-chocolate.service"

# 4. 登录后用户会话初始化工具与 systemd user unit（用户级 gtk.css 导入、首次启用、
#    Flatpak 只读授权）；同样不做系统级自动启用。
install -Dm0755 "$PROJECT_DIR/services/planck-cream-chocolate-session" \
	"$rootfs/usr/libexec/planck-cream-chocolate-session"
install -Dm0644 "$PROJECT_DIR/services/planck-cream-chocolate-session.service" \
	"$rootfs/usr/lib/systemd/user/planck-cream-chocolate-session.service"

# 5. Flatpak 全局最小只读授权
install -Dm0644 "$assets/flatpak/cream-chocolate.override" \
	"$rootfs/usr/local/share/flatpak/overrides/cream-chocolate"

# 6. 两组原版壁纸，保留 HUAWEI 壁纸为可选项
install -m 0644 "$assets"/wallpapers/*.png "$rootfs/usr/share/backgrounds/cream-chocolate/"
install -Dm0644 "$assets/planck-wallpapers.xml" \
	"$rootfs/usr/share/gnome-background-properties/cream-chocolate.xml"

# 7. 扩展资产（UUID 目录名 + schema + 翻译），由 install-overlay.sh 统一编译 schema
for uuid in cream-chocolate@yanzhiming.com icon-normalizer@yanzhiming.com; do
	src="$ext_src/$uuid"
	dst="$rootfs/usr/share/gnome-shell/extensions/$uuid"
	[[ -d $src ]] || die "extension directory is missing: $src"
	install -d "$dst"
	tar -C "$src" -cf - . | tar -C "$dst" -xf -
	find "$dst" -type d -exec chmod 755 {} +
	find "$dst" -type f -exec chmod 644 {} +
	chown -R root:root "$dst"
done

# 8. 编译 Icon Normalizer 的中文翻译（构建期用宿主 msgfmt，不依赖 rootfs 内工具）
domain=icon-normalizer
po="$ext_src/icon-normalizer@yanzhiming.com/po/zh_CN.po"
mo="$rootfs/usr/share/gnome-shell/extensions/icon-normalizer@yanzhiming.com/locale/zh_CN/LC_MESSAGES/$domain.mo"
if command -v msgfmt >/dev/null 2>&1 && [[ -f $po ]]; then
	install -d "$(dirname "$mo")"
	msgfmt -o "$mo" "$po"
fi
