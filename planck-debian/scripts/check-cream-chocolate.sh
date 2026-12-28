#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# 可离线执行的构建期校验：验证主题/扩展资产、metadata、dconf、脚本语法，
# 以及（工具可用时）GSettings schema 与中文翻译编译。不依赖 GNOME/D-Bus/rootfs。
set -euo pipefail
source "$(dirname -- "$0")/common.sh"

assets="$PROJECT_DIR/assets/cream-chocolate"
ext_dir="$PROJECT_DIR/assets/gnome-shell-extensions"

fail() { printf 'cream-chocolate check failed: %s\n' "$*" >&2; exit 1; }
warn() { printf 'cream-chocolate check warn: %s\n' "$*" >&2; }

for file in \
	"$assets/themes/Cream-Chocolate/index.theme" \
	"$assets/themes/Cream-Chocolate/gnome-shell/gnome-shell.css" \
	"$assets/themes/Cream-Chocolate/gnome-shell/gdm.css" \
	"$assets/themes/Cream-Chocolate/gtk-3.0/gtk.css" \
	"$assets/themes/Cream-Chocolate/gtk-4.0/gtk.css" \
	"$assets/themes/Cream-Chocolate/gtk-4.0/adaptive.css" \
	"$assets/themes/Cream-Chocolate-Dark/index.theme" \
	"$assets/themes/Cream-Chocolate-Dark/gnome-shell/gnome-shell.css" \
	"$assets/gnome48-compat.css" \
	"$assets/planck-wallpapers.xml" \
	"$assets/session/cream-chocolate.service" \
	"$assets/session/cream-chocolate-gdm.conf" \
	"$assets/session/theme-mode.mjs" \
	"$assets/flatpak/cream-chocolate.override" \
	"$PROJECT_DIR/services/dconf/db/local.d/22-planck-cream-chocolate" \
	"$PROJECT_DIR/services/planck-cream-chocolate-session" \
	"$PROJECT_DIR/services/planck-cream-chocolate-session.service"; do
	[[ -f $file ]] || fail "missing $file"
done

for group in soft lines; do
	for variant in light dark; do
		[[ -s "$assets/wallpapers/cream-chocolate-$group-$variant.png" ]] ||
			fail "missing wallpaper $group-$variant"
	done
done

# GNOME 48 gresource 以 calendar-today.svg 提供日历事件点。
if grep -q 'calendar-today-light.svg' "$assets/themes/"*/gnome-shell/*.css "$assets/gnome48-compat.css"; then
	fail "CSS references calendar-today-light.svg not available in GNOME 48"
fi

# 扩展目录名必须与 metadata.uuid 一致，且 shell-version 支持 48。
for uuid in cream-chocolate@yanzhiming.com icon-normalizer@yanzhiming.com \
	gjsosk-planck app-tray display-rotate-planck@planck; do
	[[ -f "$ext_dir/$uuid/metadata.json" ]] || fail "missing extension $uuid"
done
for uuid in cream-chocolate@yanzhiming.com icon-normalizer@yanzhiming.com; do
	python3 - "$ext_dir/$uuid/metadata.json" "$uuid" <<'PY' || fail "metadata mismatch: $uuid"
import json, sys
data = json.load(open(sys.argv[1]))
assert data['uuid'] == sys.argv[2], (data.get('uuid'), sys.argv[2])
assert '48' in data['shell-version'], data['shell-version']
PY
	[[ -f "$ext_dir/$uuid/LICENSE" ]] || fail "missing MITNC license for $uuid"
done

# 所有 JS 语法可解析（node --check 兼容 GJS 的 ES module 语法）。
if command -v node >/dev/null 2>&1; then
	while IFS= read -r -d '' js; do
		node --check "$js" || fail "JS syntax error: $js"
	done < <(find "$ext_dir" "$assets/session" -type f \( -name '*.js' -o -name '*.mjs' \) -print0)
fi

# GSettings schema 严格编译（工具不存在时跳过，rootfs 构建期由 install-overlay.sh 编译）。
if command -v glib-compile-schemas >/dev/null 2>&1; then
	stage=$(mktemp -d)
	trap 'rm -rf -- "$stage"' EXIT
	for uuid in cream-chocolate@yanzhiming.com icon-normalizer@yanzhiming.com; do
		[[ -n $(find "$ext_dir/$uuid/schemas" -maxdepth 1 -name "*.gschema.xml" -print -quit) ]] ||
			fail "missing schema for $uuid"
		mkdir -p "$stage/$uuid"
		cp "$ext_dir/$uuid/schemas/"*.gschema.xml "$stage/$uuid/"
		glib-compile-schemas --strict --targetdir="$stage/$uuid" "$stage/$uuid" ||
			fail "invalid schema for $uuid"
	done
else
	warn "glib-compile-schemas not available; schema compile deferred to rootfs build"
fi
if command -v msgfmt >/dev/null 2>&1; then
	stage=$(mktemp -d)
	trap 'rm -rf -- "$stage"' EXIT
	msgfmt -o "$stage/icon-normalizer.mo" \
		"$ext_dir/icon-normalizer@yanzhiming.com/po/zh_CN.po" ||
		fail "invalid zh_CN.po"
else
	warn "msgfmt not available; zh_CN.mo compile deferred to build node"
fi

# dconf 默认值：Plugin 列表保留 Planck 原有扩展且启用主题与配套扩展。
grep -q "enabled-extensions=\['gjsosk@planck', 'app-tray@planck', 'display-rotate@planck'" \
	"$PROJECT_DIR/services/dconf/db/local.d/30-planck-shell" ||
	fail "Planck extensions were removed from enabled-extensions"
grep -q 'target-ratio=0.88' "$PROJECT_DIR/services/dconf/db/local.d/22-planck-cream-chocolate" ||
	fail "icon-normalizer target ratio is not 88%"

# GDM / Flatpak 只读权限边界。
grep -q '/org/gnome/shell/theme/gnome-shell-dark.css' "$assets/session/cream-chocolate-gdm.conf" ||
	fail "GDM dark resource overlay missing"
if grep -qE 'filesystems=.*(home|/root|:rw)' "$assets/flatpak/cream-chocolate.override"; then
	fail "Flatpak override is too broad"
fi

# 用户会话服务只提供 systemd user unit，不做系统级自动启用（wants 链接 / 系统级 enable-linger）。
installer="$PROJECT_DIR/scripts/install-cream-chocolate.sh"
if grep -qE 'graphical-session\.target\.wants|systemctl --user|loginctl enable-linger' "$installer"; then
	fail "user session service must not be system-level auto-enabled"
fi

# GDM 资源覆盖必须在 gresource 提取成功后才安装，否则应保留发行版原生登录界面。
python3 - "$installer" <<'PY' || fail "GDM overlay is not gated by successful gresource extraction"
import sys
text = open(sys.argv[1]).read()
if '&& ! chroot' in text:
    sys.exit(1)
gate = text.find('if (( gdm_ready )); then')
conf = text.find('cream-chocolate-gdm.conf', gate if gate >= 0 else 0)
assert gate >= 0 and conf > gate
assert 'gdm_ready=1' in text[:gate]
PY

for script in "$installer" \
	"$PROJECT_DIR/services/planck-cream-chocolate-session"; do
	bash -n "$script" || fail "shell syntax error: $script"
done

printf 'cream-chocolate: assets, metadata, dconf, scripts ok\n'
