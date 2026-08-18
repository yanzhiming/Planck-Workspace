# Planck-Workspace 构建环境镜像
#
# 包含 arm64 交叉编译工具链（内核）与 rootfs/镜像构建工具（debootstrap、QEMU、
# parted 等），与 README「编译环境」章节的 Fedora 依赖清单保持一致。
#
# 本地构建:
#   docker build -t planck-build-env -f containers/build-env/Dockerfile .
# CI 中由 .cnb.yml 的 docker.build 动态构建（带缓存），发布时以版本 tag 推送
# 到 CNB Docker 制品库。

ARG FEDORA_VERSION=44
FROM fedora:${FEDORA_VERSION}

# CNB 沙箱(宿主内核 5.4)下 GNU tar 用 openat2 解包子目录文件会 ENOSYS,
# 解压类操作必须走 busybox tar(wrapper 见 tar-wrapper.sh)。
# 隐藏 dpkg-deb 让 debootstrap 走 ar+tar 提取路径(busybox tar 可解 xz)。
COPY tar-wrapper.sh /usr/local/bin/tar-wrapper.sh
RUN chmod 0755 /usr/local/bin/tar-wrapper.sh && \
    ln -sf /usr/local/bin/tar-wrapper.sh /usr/local/bin/tar

RUN dnf -y install \
        make bash coreutils git tar zstd bc \
        flex bison kmod \
        elfutils-libelf-devel openssl-devel \
        gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
        gcc binutils busybox \
        gcc binutils \
        systemd-devel libzstd-devel \
        debootstrap qemu-user-static curl unzip patch python3 \
        parted util-linux dosfstools e2fsprogs \
        rsync cpio perl \
    && dnf clean all \
    && rm -rf /var/cache/dnf \
    # CNB 沙箱(宿主内核 5.4): GNU tar 解包子目录文件 ENOSYS; \
    # 隐藏 dpkg-deb 让 debootstrap 走 ar+tar 路径(busybox tar 可解 xz) \
    && mv /usr/bin/dpkg-deb /usr/bin/dpkg-deb.disabled

WORKDIR /workspace
CMD ["/bin/bash"]
