# Planck workspace

Huawei MateBook E 2019 (Planck) 的统一开发工作区。

## 项目边界

- `planck-kernel/`：内核构建包装层；`planck-kernel/src/` 是独立 Git 仓库，
  保留上游 Linux 历史和 Planck 移植分支。
- `planck-debian/`：Debian rootfs、固件、用户空间服务、桌面配置和镜像。

QRTR、rmtfs 和 tqftpserv 作为 Git submodule 管理。rmtfs 的 Planck OEM FSG
改动位于 `planck-debian/userspace-overrides/rmtfs/`，同时在
`planck-debian/patches/` 保留可独立应用的补丁。

顶层 Git 仓库不跟踪内核源码树，以避免嵌套仓库冲突。内核源码当前分支为
`planck/6.18.2-port`（上游 v6.18.2 stable + `planck-kernel/patches/` 移植补丁）。

## 编译环境

参考验证环境：**Fedora 44 Workstation，x86_64 主机，交叉编译 arm64**。
rootfs 与镜像构建需要 `sudo`（debootstrap 与 loop 挂载要求 root）。

### 开发构建工具

| 用途 | 工具 | Fedora 包名 |
| --- | --- | --- |
| 基础 | make、bash、coreutils、git、tar、zstd、bc | make bash coreutils git tar zstd bc |
| Kconfig 生成器 | flex、bison | flex bison |
| 内核模块工具 | depmod（modules_install） | kmod |
| ELF 工具（BTF 等场景） | libelf | elfutils-libelf-devel |
| 签名工具（启用 MODULE_SIG 时） | openssl | openssl-devel |
| arm64 交叉编译器 | aarch64-linux-gnu-gcc | gcc-aarch64-linux-gnu |
| arm64 交叉 binutils | aarch64-linux-gnu-ld / ar | binutils-aarch64-linux-gnu |
| 用户空间链接库 | libudev（rmtfs）、libzstd（tqftpserv） | systemd-devel、libzstd-devel |
| rootfs 引导 | debootstrap（Fedora 仓库无 mmdebstrap） | debootstrap |
| rootfs 二阶段 | 静态 QEMU（qemu-aarch64-static） | qemu-user-static |
| rootfs 辅助 | Rime-Ice 下载解压 | curl unzip |
| 镜像制作 | GPT 分区、loop、文件系统 | parted util-linux dosfstools e2fsprogs |
| 其他 | rsync、cpio、perl（内核/initramfs 构建） | rsync cpio perl |

Fedora 一键安装：

```bash
sudo dnf install make bash coreutils git tar zstd bc flex bison kmod \
    elfutils-libelf-devel openssl-devel \
    gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
    systemd-devel libzstd-devel \
    debootstrap qemu-user-static curl unzip \
    parted util-linux dosfstools e2fsprogs \
    rsync cpio perl
```

Debian/Ubuntu 等价包名：`gcc-aarch64-linux-gnu`、`binutils-aarch64-linux-gnu`、
`libudev-dev`、`libzstd-dev`、`debootstrap` 或 `mmdebstrap`、`qemu-user-static`、
`debian-archive-keyring`、`parted`、`dosfstools`、`e2fsprogs`。

### Debian 归档密钥（仅 Fedora/RHEL 需要）

`debian-archive-keyring` 不在 Fedora 仓库中，但 debootstrap 校验 Release 签名
需要它：

```bash
curl -LO https://mirrors.tuna.tsinghua.edu.cn/debian/pool/main/d/debian-archive-keyring/debian-archive-keyring_2025.1_all.deb
ar x debian-archive-keyring_2025.1_all.deb && tar -xf data.tar.xz
sudo install -m 0644 usr/share/keyrings/debian-archive-keyring.gpg /usr/share/keyrings/
sudo install -m 0644 usr/share/keyrings/debian-archive-keyring.gpg /usr/share/debootstrap/keyrings/
```

### Debian arm64 sysroot（Fedora 交叉编译必需）

Fedora 的 `gcc-aarch64-linux-gnu` 默认 sysroot 为空（无 glibc 头文件），也没有
arm64 版 libzstd/libudev 交叉包。用户空间构建（qrtr/tqftpserv/rmtfs）必须准备
Debian arm64 sysroot，并在 `planck-debian/project.env` 中设置 `SYSROOT`：

```bash
sudo debootstrap --arch=arm64 --variant=minbase \
    --include=libzstd-dev,libudev-dev,libc6-dev \
    --components=main,non-free-firmware \
    trixie planck-debian/build/sysroot \
    https://mirrors.tuna.tsinghua.edu.cn/debian
```

说明：

- `planck-debian/.gitignore` 已忽略 `build/sysroot/`；`make clean` 会删除它，
  清理后需按上述命令重建。
- arm64 二阶段配置依赖 `qemu-user-static` 的 binfmt 注册
  （`/proc/sys/fs/binfmt_misc/qemu-aarch64`，Fedora 安装后自动注册）。
- 若使用 mmdebstrap（Debian/Ubuntu），可省略该步骤，直接由工具链默认 sysroot
  或 `--mode=unshare` 生成的 sysroot 代替。

### 工作区初始化

```bash
git submodule update --init --recursive   # qrtr / rmtfs / tqftpserv
cp planck-kernel/project.env.example planck-kernel/project.env
cp planck-debian/project.env.example planck-debian/project.env
```

`planck-kernel/src/` 为独立 Git 仓库（上游 v6.18.2 stable），需将
`planck-kernel/patches/0001-arm64-qcom-add-Huawei-MateBook-E-2019-Planck-support.patch`
应用到 `planck/6.18.2-port` 分支后方可构建（移植基准提交未公开，补丁按
v6.18.2 上下文手工调整过，见 `planck-kernel/docs/`）。

## 构建流程

| 命令 | 产物 | 说明 |
| --- | --- | --- |
| `make check` | — | 校验工具链、内核源码、固件校验和与仓库一致性 |
| `make kernel` | `planck-kernel/build/artifacts/`（Image、DTB、modules、config） | 交叉编译 arm64 内核 |
| `make rootfs` | `planck-debian/build/rootfs/` | debootstrap + QEMU 二阶段 + overlay + initramfs |
| `make image` | `planck-debian/build/planck-debian-trixie-arm64.img(.sha256)` | GPT/UEFI 可刷写镜像（大小由 `IMAGE_SIZE` 控制，默认 8G） |
| `make package` | `...tar.zst` 及 SHA256 | rootfs 归档 |

## 快速使用

```bash
cp planck-kernel/project.env.example planck-kernel/project.env
cp planck-debian/project.env.example planck-debian/project.env
make check
make kernel
make image
```

`build/`、`project.env` 和镜像等本机产物不会进入 Git。原始工作目录未被修改，
可作为现有构建产物的备份。

## 已知问题

- 内部 UFS 启动黑屏已修复：initramfs 必须包含 `qcom-pdc` 模块（见
  `planck-debian/services/initramfs-tools/hooks/planck-pdc` 与
  `planck-debian/docs/内部UFS启动测试.md` 第 12 节）。
- 本机固件不支持 UEFI `SetVariable`，Linux 内无法写 NVRAM 启动项；引导依赖
  固件自动创建的启动项或 fallback 路径 `\EFI\BOOT\BOOTAA64.EFI`。
