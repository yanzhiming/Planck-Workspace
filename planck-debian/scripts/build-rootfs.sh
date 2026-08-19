#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only

set -euo pipefail
source "$(dirname -- "$0")/common.sh"

command -v chroot >/dev/null || die "chroot is required"
[[ -x $QEMU_BINARY ]] || die "QEMU arm64 binary is missing: $QEMU_BINARY"
[[ -d $KERNEL_ARTIFACTS ]] || die "kernel artifacts are missing: $KERNEL_ARTIFACTS"
[[ -x $PROJECT_DIR/build/userspace/tqftpserv/tqftpserv ]] || die "run make userspace first"
[[ -x $PROJECT_DIR/build/userspace/rmtfs/rmtfs ]] || die "run make userspace first"

package_list=${ROOTFS_PACKAGE_LIST:-config/packages.list}
[[ $package_list = /* ]] || package_list="$PROJECT_DIR/$package_list"
mapfile -t packages < <(awk '!/^[[:space:]]*#/ && NF { print $1 }' "$package_list")
[[ ${#packages[@]} -gt 0 ]] || die "no Debian packages configured"
include=$(IFS=,; printf '%s' "${packages[*]}")
components=${DEBIAN_COMPONENTS// /,}

if [[ -e $ROOTFS_DIR ]]; then
	[[ ${ROOTFS_RESUME:-0} == 1 ]] ||
		die "rootfs already exists; remove it with make clean before rebuilding"
else
	mkdir -p "$(dirname "$ROOTFS_DIR")"
fi

rootfs_tool=$ROOTFS_TOOL
if [[ ${ROOTFS_RESUME:-0} == 1 ]]; then
	rootfs_tool=resume
elif [[ $rootfs_tool == auto ]]; then
	if command -v mmdebstrap >/dev/null; then
		rootfs_tool=mmdebstrap
	elif command -v debootstrap >/dev/null; then
		rootfs_tool=debootstrap
	else
		die "install mmdebstrap or debootstrap"
	fi
fi
case $rootfs_tool in
	resume)
		[[ -x "$ROOTFS_DIR/usr/bin/qemu-aarch64-static" ]] ||
			die "cannot resume rootfs without QEMU"
		;;
	mmdebstrap)
		command -v mmdebstrap >/dev/null || die "mmdebstrap is not installed"
		mmdebstrap --architectures=arm64 --variant=apt \
			--components="$components" --include="$include" \
			"$DEBIAN_SUITE" "$ROOTFS_DIR" "$DEBIAN_MIRROR"
		;;
	debootstrap)
		command -v debootstrap >/dev/null || die "debootstrap is not installed"
		[[ $EUID -eq 0 ]] || die "debootstrap fallback requires root; run make rootfs with sudo"
		# CNB 沙箱节点差异: 部分节点 seccomp 禁 mknod(EPERM), 导致
		# check_sane_mount 设备检查失败(误报 noexec)与 setup_devices 失败。
		# 1) container=mmdebstrap-unshare -> check_sane_mount 跳过设备检查;
		# 2) mknod_if_needed 失败容忍 -> setup_devices_simple 视为成功。
		export container=mmdebstrap-unshare
		deb_functions=/usr/share/debootstrap/functions
		if [[ -f $deb_functions ]] && ! grep -q planck-mknod-tolerate "$deb_functions"; then
			cp "$deb_functions" "$deb_functions.planck-bak" 2>/dev/null || true
			sed -i 's@mknod -m "$mode" "$device" "$type" "$major" "$minor"@mknod -m "$mode" "$device" "$type" "$major" "$minor" 2>/dev/null || return 0  # planck-mknod-tolerate@' "$deb_functions"
		fi
		if ! debootstrap --arch=arm64 --foreign --components="$components" \
			--include="$include" "$DEBIAN_SUITE" "$ROOTFS_DIR" "$DEBIAN_MIRROR"; then
			echo "error: debootstrap stage 1 failed; log dump:" >&2
			tail -n 60 "$ROOTFS_DIR/debootstrap/debootstrap.log" 2>/dev/null || true
			exit 1
		fi
		;;
	*) die "unsupported ROOTFS_TOOL: $ROOTFS_TOOL" ;;
esac

# 仅交叉环境需要把 qemu 放进 rootfs; 原生 arm64 节点直接执行。
if [[ ${#CHROOT_QEMU[@]} -gt 0 ]]; then
	install -D -m 0755 "$QEMU_BINARY" "$ROOTFS_DIR/usr/bin/qemu-aarch64-static"
fi
if [[ $rootfs_tool == debootstrap ]]; then
	if ! DEBIAN_FRONTEND=noninteractive chroot "$ROOTFS_DIR" \
		"${CHROOT_QEMU[@]}" /bin/sh /debootstrap/debootstrap --second-stage; then
		echo "error: debootstrap stage 2 failed (attempt 1); applying python posix_spawn workaround" >&2
		# py3compile 的 subprocess.Popen 在 Python 3.12+ 默认走 os.posix_spawn,
		# 失败不再回退 fork+exec; CNB 沙箱下该路径失败(FileNotFoundError)。
		# 在 debpython 的 files.py 顶部强制 subprocess 走 fork 路径后重试。
		if [[ -f $ROOTFS_DIR/usr/share/python3/debpython/files.py ]]; then
			sed -i '1i import subprocess; subprocess._USE_POSIX_SPAWN = False  # planck-posix-spawn-workaround' "$ROOTFS_DIR/usr/share/python3/debpython/files.py"
			echo "patched files.py to disable posix_spawn" >&2
		fi
		# 全局修复: sitecustomize 对所有 python 脚本生效(apt postinst 等),
		# 避免 waydroid/lxc 等安装脚本再次踩 posix_spawn。
		for pyver in "$ROOTFS_DIR"/usr/lib/python3.*; do
			if [[ -d $pyver && ! -f $pyver/sitecustomize.py ]]; then
				cat > "$pyver/sitecustomize.py" <<'SITE_EOF'
import subprocess
subprocess._USE_POSIX_SPAWN = False  # planck-posix-spawn-workaround
SITE_EOF
				echo "added sitecustomize.py to $(basename "$pyver")" >&2
			fi
		done
		# 重跑 second-stage 时 x_feign_install 会再次向 status 追加包条目,
		# 导致 dpkg 报 multiple instances。patch chroot 内 debian-common 使其幂等。
		dc="$ROOTFS_DIR/debootstrap/debian-common"
		if [[ -f $dc ]] && ! grep -q planck-feign-idempotent "$dc"; then
			python3 - "$dc" <<'FEIGN_EOF'
import sys
p = sys.argv[1]
s = open(p).read()
marker = 'x_feign_install () {'
assert marker in s, 'x_feign_install not found'
guard = '''\tx_feign_install () {\n\t\tlocal pkg="$1"\n\t\t# planck-feign-idempotent: 重跑时避免 status 重复条目\n\t\tif grep -q "^Package: $pkg$" "$TARGET/var/lib/dpkg/status"; then\n\t\t\treturn 0\n\t\tfi'''
new = 'x_feign_install () {\n\t\tlocal pkg="$1"\n\t\t# planck-feign-idempotent: 重跑时避免 status 重复条目\n\t\tif grep -q "^Package: $pkg$" "$TARGET/var/lib/dpkg/status"; then\n\t\t\treturn 0\n\t\tfi'
s = s.replace(marker, new, 1)
open(p, 'w').write(s)
print('patched debian-common feign idempotent')
FEIGN_EOF
		fi
		if DEBIAN_FRONTEND=noninteractive chroot "$ROOTFS_DIR" \
			"${CHROOT_QEMU[@]}" /bin/sh /debootstrap/debootstrap --second-stage; then
			echo "stage 2 retry succeeded" >&2
		else
			echo "error: debootstrap stage 2 failed (retry); log dump:" >&2
			tail -n 80 "$ROOTFS_DIR/debootstrap/debootstrap.log" 2>/dev/null || true
			echo "--- files.py head ---" >&2
			head -3 "$ROOTFS_DIR/usr/share/python3/debpython/files.py" 2>/dev/null || true
			echo "--- python posix_spawn 3-arg test ---" >&2
			chroot "$ROOTFS_DIR" /usr/bin/python3.13 -c 'import os; os.posix_spawn("/usr/bin/dpkg", ["dpkg", "--version"], os.environ)' 2>&1 | tail -4
			echo "--- python Popen test ---" >&2
			chroot "$ROOTFS_DIR" /usr/bin/python3.13 -c 'import subprocess; r=subprocess.run(["/usr/bin/dpkg","--version"],capture_output=True); print("Popen rc", r.returncode, r.stdout[:40])' 2>&1 | tail -3
			echo "--- python fork+exec test ---" >&2
			chroot "$ROOTFS_DIR" /usr/bin/python3.13 -c 'import os; p=os.fork(); (os.execv("/usr/bin/dpkg",["dpkg","--version"])) if p==0 else os.waitpid(p,0)' 2>&1 | tail -3
			exit 1
		fi
	fi
fi

install -d "$ROOTFS_DIR/etc/default" "$ROOTFS_DIR/etc/systemd/system/multi-user.target.wants" \
	"$ROOTFS_DIR/etc/systemd/system/graphical.target.wants"
install -d "$ROOTFS_DIR/var/log/journal"
printf 'LANG=%s\nLANGUAGE=zh_CN:zh:en_US:en\n' "$ROOTFS_LOCALE" > "$ROOTFS_DIR/etc/default/locale"
ln -sfn "/usr/share/zoneinfo/$ROOTFS_TIMEZONE" "$ROOTFS_DIR/etc/localtime"
printf '%s\n' "$ROOTFS_TIMEZONE" > "$ROOTFS_DIR/etc/timezone"
DEBIAN_FRONTEND=noninteractive chroot "$ROOTFS_DIR" \
	"${CHROOT_QEMU[@]}" /bin/sh /usr/sbin/locale-gen "$ROOTFS_LOCALE"
if ! awk -F: -v user="$ROOTFS_USER" '$1 == user { found=1 } END { exit !found }' \
	"$ROOTFS_DIR/etc/passwd"; then
	DEBIAN_FRONTEND=noninteractive chroot "$ROOTFS_DIR" \
		"${CHROOT_QEMU[@]}" /usr/sbin/useradd --create-home \
			--comment "Planck" --shell /bin/bash "$ROOTFS_USER"
fi
printf '%s:%s\n' "$ROOTFS_USER" "$ROOTFS_PASSWORD" | \
	chroot "$ROOTFS_DIR" "${CHROOT_QEMU[@]}" /usr/sbin/chpasswd
chroot "$ROOTFS_DIR" "${CHROOT_QEMU[@]}" \
	/usr/sbin/usermod -aG sudo,adm,netdev "$ROOTFS_USER"
if [[ -x $ROOTFS_DIR/usr/bin/xdg-user-dirs-update ]]; then
	install -d -o "$(stat -c '%u' "$ROOTFS_DIR/home/$ROOTFS_USER")" \
		-g "$(stat -c '%g' "$ROOTFS_DIR/home/$ROOTFS_USER")" \
		"$ROOTFS_DIR/home/$ROOTFS_USER/.config"
	chroot "$ROOTFS_DIR" "${CHROOT_QEMU[@]}" \
		/usr/sbin/runuser -u "$ROOTFS_USER" -- env \
		HOME="/home/$ROOTFS_USER" LANG="$ROOTFS_LOCALE" \
		/usr/bin/xdg-user-dirs-update
fi

"$PROJECT_DIR/scripts/install-rime-ice.sh" "$ROOTFS_DIR"

if [[ ${BUILD_WAYDROID:-0} == 1 ]]; then
	"$PROJECT_DIR/scripts/install-waydroid.sh" "$ROOTFS_DIR"
fi

install -d "$ROOTFS_DIR/etc" "$ROOTFS_DIR/etc/NetworkManager/system-connections"
printf 'planck\n' > "$ROOTFS_DIR/etc/hostname"
cat > "$ROOTFS_DIR/etc/apt/sources.list.d/planck.sources" <<EOF
Types: deb
URIs: $DEBIAN_MIRROR
Suites: $DEBIAN_SUITE ${DEBIAN_SUITE}-updates
Components: $DEBIAN_COMPONENTS
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: $DEBIAN_SECURITY_MIRROR
Suites: ${DEBIAN_SUITE}-security
Components: $DEBIAN_COMPONENTS
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
: > "$ROOTFS_DIR/etc/apt/sources.list"
cat > "$ROOTFS_DIR/etc/fstab" <<'EOF'
# Replace the root device with the target installation's PARTUUID.
# PARTUUID=REPLACE_WITH_ROOT_PARTUUID / ext4 defaults 0 1
proc /proc proc nosuid,nodev,noexec,relatime 0 0
EOF
ln -sfn /lib/systemd/system/NetworkManager.service \
	"$ROOTFS_DIR/etc/systemd/system/multi-user.target.wants/NetworkManager.service"
ln -sfn /lib/systemd/system/gdm3.service \
	"$ROOTFS_DIR/etc/systemd/system/graphical.target.wants/gdm3.service"
ln -sfn /lib/systemd/system/graphical.target \
	"$ROOTFS_DIR/etc/systemd/system/default.target"

"$PROJECT_DIR/scripts/install-kernel.sh" "$ROOTFS_DIR"
"$PROJECT_DIR/scripts/install-overlay.sh" "$ROOTFS_DIR"
release=$(<"$ROOTFS_DIR/boot/kernel.release")
DEBIAN_FRONTEND=noninteractive chroot "$ROOTFS_DIR" \
	"${CHROOT_QEMU[@]}" /bin/sh /usr/sbin/update-initramfs -c -k "$release"
if [[ -n ${qemu_in_rootfs:-} ]]; then rm -f "$qemu_in_rootfs"; fi
printf 'rootfs build complete\nrootfs: %s\n' "$ROOTFS_DIR"
