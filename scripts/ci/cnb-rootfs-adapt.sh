#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CNB 云构建专用: 沙箱环境适配(宿主内核 5.4 限制)。
# 由 scripts/ci/build-full.sh 在 rootfs 步骤前显式调用; 本地构建不使用。
# 共享脚本(planck-debian/scripts/*)保持纯构建语义, 不含以下 hack。

set -uo pipefail

# 1) debootstrap check_sane_mount: 部分 CNB 节点 seccomp 禁 mknod(EPERM),
#    设备检查误报 'mounted with noexec'。container=mmdebstrap-unshare
#    使 detect_container 跳过设备检查(仅保留 exec 检查)。
export container=mmdebstrap-unshare

# 2) mknod 容忍: patch 宿主 /usr/share/debootstrap/functions, 使
#    mknod_if_needed 失败时视为成功(setup_devices 不再走 bind mount 路径)。
deb_functions=/usr/share/debootstrap/functions
if [[ -f $deb_functions ]] && ! grep -q planck-mknod-tolerate "$deb_functions"; then
	cp "$deb_functions" "$deb_functions.planck-bak" 2>/dev/null || true
	sed -i 's@mknod -m "$mode" "$device" "$type" "$major" "$minor"@mknod -m "$mode" "$device" "$type" "$major" "$minor" 2>/dev/null || return 0  # planck-mknod-tolerate@' "$deb_functions"
	echo "cnb-rootfs-adapt: mknod tolerance patched"
fi

# 3) 第二阶段失败重试适配脚本(由 build-rootfs.sh 在 CNB_ROOTFS_ADAPT=1 时调用):
#    - python subprocess 禁用 posix_spawn(Python 3.12+ 失败不回退 fork+exec,
#      沙箱下 posix_spawn+file_actions 失败 -> py3compile 崩溃)
#    - x_feign_install 幂等(重跑 second-stage 避免 status 重复条目)
cat > /usr/local/bin/cnb-stage2-adapt.sh <<'ADAPT_EOF'
#!/usr/bin/env bash
# 由 build-rootfs.sh 在第二阶段失败时调用(仅 CNB 模式)。用法: cnb-stage2-adapt.sh ROOTFS_DIR
set -uo pipefail
rootfs="$1"
# 1) debpython: py3compile 的 Popen 走 fork 路径
if [[ -f $rootfs/usr/share/python3/debpython/files.py ]]; then
	sed -i '1i import subprocess; subprocess._USE_POSIX_SPAWN = False  # planck-posix-spawn-workaround' "$rootfs/usr/share/python3/debpython/files.py"
fi
# 2) sitecustomize 全局修复(对所有 python 进程生效, 覆盖 apt postinst 等)
for pyver in "$rootfs"/usr/lib/python3.*; do
	if [[ -d $pyver && ! -f $pyver/sitecustomize.py ]]; then
		cat > "$pyver/sitecustomize.py" <<'SITE_EOF'
import subprocess
subprocess._USE_POSIX_SPAWN = False  # planck-posix-spawn-workaround
SITE_EOF
	fi
done
# 3) feign 幂等: 重跑 second-stage 时避免 status 重复条目
dc="$rootfs/debootstrap/debian-common"
if [[ -f $dc ]] && ! grep -q planck-feign-idempotent "$dc"; then
	python3 - "$dc" <<'FEIGN_EOF'
import sys
p = sys.argv[1]
s = open(p).read()
marker = 'x_feign_install () {'
assert marker in s, 'x_feign_install not found'
new = 'x_feign_install () {\n\t\tlocal pkg="$1"\n\t\t# planck-feign-idempotent: 重跑时避免 status 重复条目\n\t\tif grep -q "^Package: $pkg$" "$TARGET/var/lib/dpkg/status"; then\n\t\t\treturn 0\n\t\tfi'
s = s.replace(marker, new, 1)
open(p, 'w').write(s)
FEIGN_EOF
fi
echo "cnb-stage2-adapt: applied"
ADAPT_EOF
chmod 0755 /usr/local/bin/cnb-stage2-adapt.sh
echo "cnb-rootfs-adapt: ready"
