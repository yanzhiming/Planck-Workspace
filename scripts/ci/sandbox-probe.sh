#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# CNB 沙箱能力探测: 定位 ENOSYS("Function not implemented") 的具体操作。
# 输出到构建日志, 不影响后续步骤(除非显式退出)。
set -uo pipefail

echo "===== sandbox probe ====="
echo "user: $(id -un) uid=$(id -u)"
uname -sr
cat > /tmp/probe.c <<'CEOF'
#define _GNU_SOURCE
#include <stdio.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/sysmacros.h>
#include <linux/types.h>
#ifndef SYS_openat2
#define SYS_openat2 437
#endif
#ifndef SYS_fchmodat2
#define SYS_fchmodat2 452
#endif
#ifndef SYS_faccessat2
#define SYS_faccessat2 439
#endif
#ifndef SYS_clone3
#define SYS_clone3 435
#endif
#ifndef SYS_pidfd_open
#define SYS_pidfd_open 434
#endif
static void t(const char *name, long r) {
    printf("%-16s r=%ld errno=%d (%s)\n", name, r, errno, strerror(errno));
    errno = 0;
}
int main(void) {
    struct open_how { __u64 flags; __u64 mode; __u64 resolve; } how = {O_RDWR|O_CREAT, 0644, 0};
    t("openat2", syscall(SYS_openat2, AT_FDCWD, "/tmp/p2", &how, sizeof(how)));
    int fd = open("/tmp/p2", O_CREAT|O_RDWR, 0644);
    printf("open-create   fd=%d errno=%d (%s)\n", fd, errno, strerror(errno));
    errno = 0;
    t("fchmodat2", syscall(SYS_fchmodat2, AT_FDCWD, "/tmp/p2", 0600, 0));
    t("faccessat2", syscall(SYS_faccessat2, AT_FDCWD, "/tmp/p2", R_OK, 0));
    struct statx sx;
    t("statx", syscall(SYS_statx, AT_FDCWD, "/tmp/p2", 0, STATX_ALL, &sx));
    if (fd >= 0) {
        t("copy_file_range", syscall(SYS_copy_file_range, fd, NULL, fd, NULL, 1, 0));
        t("renameat2", syscall(SYS_renameat2, AT_FDCWD, "/tmp/p2", AT_FDCWD, "/tmp/p3", 0));
    }
    t("mkdirat", syscall(SYS_mkdirat, AT_FDCWD, "/tmp/pdir", 0755));
    t("linkat", syscall(SYS_linkat, AT_FDCWD, "/tmp/p3", AT_FDCWD, "/tmp/p4", 0));
    t("symlinkat", syscall(SYS_symlinkat, AT_FDCWD, "/tmp/p3", AT_FDCWD, "/tmp/p5"));
    t("mknodat", syscall(SYS_mknodat, AT_FDCWD, "/tmp/pnull", S_IFCHR|0600, makedev(1,3)));
    errno = 0;
    int tfd = open("/tmp", O_TMPFILE|O_RDWR, 0644);
    printf("O_TMPFILE     fd=%d errno=%d (%s)\n", tfd, errno, strerror(errno));
    errno = 0;
    t("clone3", syscall(SYS_clone3, NULL, 0));
    errno = 0;
    t("pidfd_open", syscall(SYS_pidfd_open, getpid(), 0));
    return 0;
}
CEOF
if gcc -o /tmp/probe /tmp/probe.c 2>/tmp/probe-build.err; then
    /tmp/probe
else
    echo "probe build failed:"; head -5 /tmp/probe-build.err
fi

echo "--- tar tests ---"
echo "tar resolves to: $(command -v tar)"
rm -rf /tmp/tar1 && mkdir -p /tmp/tar1/sub
echo a > /tmp/tar1/a.txt; echo b > /tmp/tar1/sub/b.txt
ln -s a.txt /tmp/tar1/soft; ln /tmp/tar1/a.txt /tmp/tar1/hard
(cd /tmp/tar1 && tar cf /tmp/t1.tar .)
rm -rf /tmp/tar2 && mkdir /tmp/tar2
tar xf /tmp/t1.tar -C /tmp/tar2 2>/tmp/tar2.err
echo "gnu-tar     rc=$? files=$(find /tmp/tar2 2>/dev/null | wc -l) enosys=$(grep -c 'Function not implemented' /tmp/tar2.err)"
echo "gnu-tar stderr: $(head -3 /tmp/tar2.err | tr '\n' ' ')"

echo "--- xz/zstd tar extraction ---"
rm -rf /tmp/xz1 /tmp/xz2 && mkdir -p /tmp/xz1 /tmp/xz2
echo data > /tmp/xz1/f.txt
(cd /tmp/xz1 && tar cf /tmp/d.tar . && tar cJf /tmp/d.tar.xz . && tar --zstd -cf /tmp/d.tar.zst . 2>/dev/null || true)
if [ -f /tmp/d.tar.xz ]; then
    busybox tar xf /tmp/d.tar.xz -C /tmp/xz2 2>/tmp/bx.err
    echo "busybox-tar-xz rc=$? files=$(find /tmp/xz2 2>/dev/null | wc -l) errs=$(head -1 /tmp/bx.err)"
fi
if [ -f /tmp/d.tar.zst ]; then
    rm -rf /tmp/xz3 && mkdir /tmp/xz3
    busybox tar xf /tmp/d.tar.zst -C /tmp/xz3 2>/tmp/bz.err
    echo "busybox-tar-zst rc=$? files=$(find /tmp/xz3 2>/dev/null | wc -l) errs=$(head -1 /tmp/bz.err)"
fi
if command -v busybox >/dev/null; then
    rm -rf /tmp/tar3 && mkdir /tmp/tar3
    busybox tar xf /tmp/t1.tar -C /tmp/tar3 2>/tmp/tar3.err
    echo "busybox-tar rc=$? files=$(find /tmp/tar3 2>/dev/null | wc -l) enosys=$(grep -c 'Function not implemented' /tmp/tar3.err)"
else
    echo "busybox-tar not installed"
fi

echo "--- dpkg-deb test ---"
if command -v dpkg-deb >/dev/null; then
    rm -rf /tmp/deb1 && mkdir -p /tmp/deb1/DEBIAN /tmp/deb1/usr/share/hello
    {
        echo "Package: probe-test"
        echo "Version: 1.0"
        echo "Architecture: arm64"
        echo "Maintainer: probe <p@x>"
        echo "Description: probe"
    } > /tmp/deb1/DEBIAN/control
    echo hi > /tmp/deb1/usr/share/hello/x.txt
    dpkg-deb -b /tmp/deb1 /tmp/probe-test.deb >/dev/null 2>&1
    rm -rf /tmp/deb2 && mkdir /tmp/deb2
    dpkg-deb -x /tmp/probe-test.deb /tmp/deb2 2>/tmp/deb2.err
    echo "dpkg-deb -x rc=$? files=$(find /tmp/deb2 2>/dev/null | wc -l) errs=$(head -2 /tmp/deb2.err | tr '\n' ' ')"

    echo "--- debootstrap-style ar+tar extraction ---"
    # 手工构造 deb: ar cr with data.tar.xz + control.tar.gz + debian-binary
    rm -rf /tmp/ar1 /tmp/ar2 && mkdir -p /tmp/ar1 /tmp/ar2
    echo hi > /tmp/ar1/payload.txt
    (cd /tmp/ar1 && tar czf /tmp/control.tar.gz --owner=0 --group=0 . && tar cJf /tmp/data.tar.xz --owner=0 --group=0 . && echo "2.0" > /tmp/debian-binary && ar cr /tmp/probe-hand.deb /tmp/debian-binary /tmp/control.tar.gz /tmp/data.tar.xz 2>/tmp/ar.err)
    echo "ar cr rc=$? errs=$(head -1 /tmp/ar.err)"
    if [ -f /tmp/probe-hand.deb ]; then
        cd /tmp/ar2 && ar x /tmp/probe-hand.deb 2>/tmp/arx.err
        echo "ar x rc=$? members=$(ls /tmp/ar2 | tr '\n' ' ')"
        busybox tar xf /tmp/ar2/data.tar.xz -C /tmp/ar2 2>/tmp/arx2.err
        echo "busybox-tar-data.xz rc=$? payload=$(ls /tmp/ar2/payload.txt 2>/dev/null) errs=$(head -1 /tmp/arx2.err)"
        rm -rf /tmp/ar3 && mkdir /tmp/ar3 && cd /tmp/ar3
        tar xf /tmp/ar2/data.tar.xz 2>/tmp/arx3.err
        echo "gnu-tar-data.xz rc=$? payload=$(ls /tmp/ar3/payload.txt 2>/dev/null) errs=$(head -1 /tmp/arx3.err)"
    fi
else
    echo "dpkg-deb not installed"
fi

echo "--- cp test ---"
rm -rf /tmp/cpdst && mkdir /tmp/cpdst
cp -a /tmp/tar1/. /tmp/cpdst/ 2>/tmp/cp.err
echo "cp -a rc=$? files=$(find /tmp/cpdst 2>/dev/null | wc -l) errs=$(head -2 /tmp/cp.err | tr '\n' ' ')"

echo "--- mount/loop probe ---"
losetup -f 2>&1 | head -1
mkdir -p /tmp/mnttest
mount -t tmpfs none /tmp/mnttest 2>&1 | head -1
umount /tmp/mnttest 2>/dev/null
ls /dev/loop-control /dev/loop0 2>&1 | head -3

echo "--- chroot probe ---"
rm -rf /tmp/chr && mkdir -p /tmp/chr
cp /bin/busybox /tmp/chr/busybox 2>/dev/null
if [ -x /tmp/chr/busybox ]; then
	ldd /bin/busybox 2>/dev/null | awk '/=>/ {print $3}' | while read -r lib; do
		[ -n "$lib" ] && { mkdir -p "/tmp/chr$(dirname "$lib")"; cp "$lib" "/tmp/chr$lib" 2>/dev/null || true; }
	done
	LD=$(ldd /bin/busybox 2>/dev/null | awk '/ld-linux/ {print $1}')
	[ -n "$LD" ] && { mkdir -p "/tmp/chr$(dirname "$LD")"; cp "$LD" "/tmp/chr$LD" 2>/dev/null || true; }
	chroot /tmp/chr /busybox echo chroot-ok 2>/tmp/chr.err
	echo "chroot-busybox rc=$? out=$(head -1 /tmp/chr.err)"
else
	echo "chroot probe: busybox copy failed"
fi
echo "===== probe done ====="
