# Planck-Workspace 构建环境镜像
#
# Debian trixie 基础: 与目标 rootfs 发行版同源, debootstrap/dpkg 行为一致,
# 避免 Fedora 移植版 debootstrap 在 --second-stage 下的兼容问题
# (python3-minimal postinst 找不到 /usr/bin/dpkg)。
#
# 包含 arm64 交叉编译工具链(内核, 本地 x86 构建用)与 rootfs/镜像构建工具
# (debootstrap、QEMU、parted 等)。
#
# 本地构建:
#   docker build -t planck-build-env -f containers/build-env/Dockerfile .
# CI 中由 .cnb.yml 的 docker.build 动态构建(带缓存)。
#
# 注意: CNB docker.build 构建上下文为空, 本 Dockerfile 不能使用 COPY/ADD
# 引用仓库文件; 运行期适配由 scripts/ci/setup-sandbox.sh 完成
# (busybox tar wrapper + 隐藏 dpkg-deb 让 debootstrap 走 ar+tar 路径)。

ARG DEBIAN_VERSION=trixie
FROM debian:${DEBIAN_VERSION}

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        make bash coreutils git tar zstd xz-utils bc \
        flex bison kmod libelf-dev libssl-dev \
        gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
        gcc binutils busybox \
        libzstd-dev libudev-dev \
        debootstrap qemu-user-static curl unzip patch python3 \
        parted util-linux fdisk dosfstools e2fsprogs mtools \
        rsync cpio perl ca-certificates file \
    && rm -rf /var/lib/apt/lists/* \
    # CNB 沙箱(宿主内核 5.4): GNU tar 解包子目录文件 ENOSYS;
    # 隐藏 dpkg-deb 让 debootstrap 走 ar+tar 提取路径(busybox tar 可解 xz)。
    && mv /usr/bin/dpkg-deb /usr/bin/dpkg-deb.disabled

WORKDIR /workspace
CMD ["/bin/bash"]
