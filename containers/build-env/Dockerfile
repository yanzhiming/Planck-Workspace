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
    && rm -rf /var/cache/dnf

WORKDIR /workspace
CMD ["/bin/bash"]
