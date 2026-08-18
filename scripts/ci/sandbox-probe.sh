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
    t("mkdir", syscall(SYS_mkdir, "/tmp/pdir", 0755));
    t("link", syscall(SYS_link, "/tmp/p3", "/tmp/p4"));
    t("symlink", syscall(SYS_symlink, "/tmp/p3", "/tmp/p5"));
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
rm -rf /tmp/tar1 && mkdir -p /tmp/tar1/sub
echo a > /tmp/tar1/a.txt; echo b > /tmp/tar1/sub/b.txt
ln -s a.txt /tmp/tar1/soft; ln /tmp/tar1/a.txt /tmp/tar1/hard
(cd /tmp/tar1 && tar cf /tmp/t1.tar .)
rm -rf /tmp/tar2 && mkdir /tmp/tar2
tar xf /tmp/t1.tar -C /tmp/tar2 2>/tmp/tar2.err
echo "gnu-tar     rc=$? files=$(find /tmp/tar2 2>/dev/null | wc -l) enosys=$(grep -c 'Function not implemented' /tmp/tar2.err)"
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
echo "===== probe done ====="
