> **本仓库已归档，不再维护。** 请前往主仓库：[https://cnb.cool/yanzhiming/planck](https://cnb.cool/yanzhiming/planck)

# Planck workspace

Huawei MateBook E 2019 (Planck) 的统一开发工作区。

## 项目边界

- `planck-kernel/`：内核构建包装层；`planck-kernel/src/` 是独立 Git 仓库，
  保留上游 Linux 历史和 Planck 移植分支。
- `planck-debian/`：Debian rootfs、固件、用户空间服务、桌面配置和镜像。

QRTR、rmtfs 和 tqftpserv 的源码已**内嵌**(vendored)在
`planck-debian/userspace/` 下(固定版本:qrtr v1.0-38、rmtfs v1.3、
tqftpserv v1.2),无需 submodule。rmtfs 的 Planck OEM FSG 改动位于
`planck-debian/userspace-overrides/rmtfs/`,同时在
`planck-debian/patches/` 保留可独立应用的补丁。

顶层 Git 仓库不跟踪内核源码树，以避免嵌套仓库冲突。内核源码当前分支为
`planck/6.18.2-port`（上游 v6.18.2 stable + `planck-kernel/patches/` 移植补丁）。

## 编译环境

项目维护**两套构建**，脚本边界清晰互不影响：

| 构建 | 环境 | 入口 | 产物 | 文档 |
| --- | --- | --- | --- | --- |
| **本地构建** | Fedora 44 x86_64 主机，交叉编译 arm64 | `make -C planck-kernel` / `make -C planck-debian`（`planck-kernel/scripts/`、`planck-debian/scripts/`） | 内核 / rootfs / 镜像 | 本文件 |
| **CNB 云构建** | CNB 云原生构建（cnb.cool），arm64 原生节点 | `.cnb.yml` tag_push → `scripts/ci/build-full.sh`（CNB 专属脚本全部位于 `scripts/ci/` 与 `containers/`） | 内核 + 双镜像 + Release 附件 | [docs/CNB云构建.md](docs/CNB云构建.md) |

共享脚本（`planck-*/scripts/`）只保留通用构建逻辑；CNB 沙箱适配（宿主内核
5.4 的 syscall 限制等）全部集中在 `scripts/ci/cnb-rootfs-adapt.sh`，本地构建不调用。

### 本地构建环境

参考验证环境：**Fedora 44 Workstation，x86_64 主机，交叉编译 arm64**。
rootfs 与镜像构建需要 `sudo`（debootstrap 与 QEMU 二阶段要求 root）。
镜像制作采用无挂载方案（`mkfs.ext4 -d` + mtools），不依赖 loop 设备。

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
| 镜像制作 | GPT 分区、无挂载文件系统（mkfs.ext4 -d）、FAT/ESP（mtools） | parted util-linux dosfstools e2fsprogs mtools |
| 其他 | rsync、cpio、perl（内核/initramfs 构建） | rsync cpio perl |

Fedora 一键安装：

```bash
sudo dnf install make bash coreutils git tar zstd bc flex bison kmod \
    elfutils-libelf-devel openssl-devel \
    gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
    systemd-devel libzstd-devel \
    debootstrap qemu-user-static curl unzip \
    parted util-linux dosfstools e2fsprogs mtools \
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
cp planck-kernel/project.env.example planck-kernel/project.env
cp planck-debian/project.env.example planck-debian/project.env
```

(qrtr/rmtfs/tqftpserv 源码已内嵌于仓库,无需 submodule 初始化)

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
| `make image` | `planck-debian/build/planck-debian-trixie-arm64.img(.sha256)` | GPT/UEFI 可刷写镜像（大小由 `IMAGE_SIZE` 控制，默认 12G） |
| `make package` | `...tar.zst` 及 SHA256 | rootfs 归档 |
| **CNB 云构建** | 内核 + 基础镜像 + Release 附件 | 推送版本 tag（见 [docs/CNB云构建.md](docs/CNB云构建.md)） |

## 启动链路与 DTS

### 启动链路

```text
SoC 内部 ROM → XBL（UFS 引导 LUN sdc/sdd）→ ABL/UEFI（ImageFv@LUN4）
→ ESP：systemd-boot（\EFI\BOOT\BOOTAA64.EFI）→ 内核 Image + initramfs + DTB → rootfs
```

UFS 芯片（KIOXIA KLUEG8U1EA-B0C1，256G）暴露 6 个硬件 LUN：LUN0 用户数据
（ESP + root）、LUN1/2 XBL 引导分区、LUN3 CDT/DDR 训练、LUN4 固件分区集、
LUN5 modem NVRAM。只操作 LUN0，其余为厂商固件分区。

### DTS 启动树

设备树：`arch/arm64/boot/dts/qcom/sdm850-huawei-matebook-e-2019.dts`
（基于 `sdm845.dtsi` + `sdm845-wcd9340.dtsi` + `pm8998.dtsi`）。关键节点：

| 子系统 | 节点 | 说明 |
| --- | --- | --- |
| 存储 | `ufs_mem_hc` / `ufs_mem_phy` | 内置 UFS（4K 扇区，内核内置驱动） |
| SD 卡 | `sdhc_2` | microSD 插槽 |
| 显示 | `mdss`/DPU、`mdss_dsi0` + `sn65dsi86` 桥 + eDP 面板（P120ZDG-BF1 2160x1440@60）、`mdss_dp`（USB-C DP） | 驱动为模块 |
| 输入 | HID-over-I2C 触摸屏/手写笔（27C6:0118）、键盘/触摸板 | 覆盖触摸、笔、键盘 |
| EC/电源 | `huawei-planck-ec`（I2C 0x76）、`huawei-planck-battery`、pm8998 pwrkey/resin/rtc | 电池、按键、UCSI 联动 |
| 摄像头 | `gc5025`（前摄）、`s5k3l6xx`（后摄）、`cn3927e` VCM、camss/cci | 新增驱动（本移植） |
| 无线 | `ath10k` WCN3990（18800000.wifi）、btqca WCN3990 蓝牙（ttyHS1） | WiFi 5G + BT |
| 基带 | `mss_pil`（MPSS）+ modem NVRAM | 依赖 rmtfs 提供校准数据 |
| 音频 | `wcd9340` codec + q6afe/q6asm/q6routing + `wsa881x` 扬声器 | ADSP 音频 |
| 高速 | `usb_1`/`usb_2` + DWC3 + QMP PHY + UCSI（华为 EC） | Type-C 数据/DP |
| DSP | `adsp_pas` / `cdsp_pas` / `slpi_pas` | ADSP/CDSP/SLPI remoteproc |

### 配置片段

```text
config/planck-minimal.config   构建时的裁剪片段（defconfig 合并此片段）
config/planck_defconfig        已生成配置的完整快照（参考用）
```

## 内核配置

构建方式：arm64 `defconfig` → `merge_config.sh -m` 合并 `planck-minimal.config`
→ `olddefconfig` → `Image`/modules/DTB。关键配置（`build/kernel/.config`）：

| 类别 | 配置 | 说明 |
| --- | --- | --- |
| 存储 | `SCSI_UFSHCD=y` `SCSI_UFS_QCOM=y` `PHY_QCOM_QMP_UFS=y` | UFS 全内置，root 挂载不依赖 initramfs 模块 |
| 显示 | `DRM_MSM=m`（DPU/DP/DSI）、`DRM_TI_SN65DSI86=m`、`DRM_PANEL_EDP=m` | 桌面显示为模块加载 |
| 电源/安全 | `QCOM_PDC=m`（initramfs 预载，防 UFS 启动死锁）、`QCOM_SCM=y`、`QCOM_QSEECOM=y` | 见「已知问题」 |
| 无线 | `ATH10K_SNOC=m`（WCN3990）、`BT_QCA=m`、`QRTR=m` | WiFi/BT/QRTR |
| 音频 | `SND_SOC_SDM845=m` + QDSP6 全套（AFE/ASM/ADM/ROUTING）、`SND_SOC_WCD934X=m`、`SND_SOC_WSA881X=m` | ADSP 音频栈 |
| remoteproc | `QCOM_Q6V5_ADSP=m`、`QCOM_Q6V5_MSS=m`、`QCOM_RMTFS_MEM=m` | DSP/基带 |
| USB | `USB_DWC3_QCOM=y`、`TYPEC_UCSI=m` | Type-C 数据/PD |
| 看门狗 | `QCOM_WDT=m` | /dev/watchdog |

已知配置限制：`BT_RFCOMM` 未启用，蓝牙 HFP 免提不可用（基础蓝牙正常）。

产物：`planck-kernel/build/artifacts/`（`Image`、`sdm850-huawei-matebook-e-2019.dtb`、
`modules/`、`config-<release>`、`Module.symvers`、`kernel.release`）。

## rootfs 预装与配置

Debian trixie arm64（清华镜像），`debootstrap` + QEMU 二阶段 + overlay 定制。

### 系统与桌面

- **桌面**：GNOME Shell + gdm3 + 全套 GNOME 应用（文件、设置、计算器、日历、
  天气、联系人、日志、磁盘、截屏、系统监视器等）
- **默认应用**：GNOME Web（Bing 搜索）、Rhythmbox（音频）、Showtime（视频）、
  Papers（PDF）、GDebi、Extension Manager、Power Profiles Daemon、家长控制
  （malcontent + GUI）
- **输入法**：ibus-rime（中文），Noto CJK 字体
- **用户**：`planck`/`planck`（sudo），`zh_CN.UTF-8` locale，`Asia/Shanghai` 时区
- **网络**：NetworkManager + ModemManager + BlueZ + wpasupplicant + openssh-server

### 用户空间组件与系统服务

- 交叉编译组件：`qrtr`（libqrtr）、`tqftpserv`（QRTR tftp）、`rmtfs`（modem 分区
  服务，含 Planck OEM FSG 覆盖补丁）
- systemd 服务：`rmtfs-dir`、`planck-rmtfs-storage`、`tqftpserv`、
  `planck-network-mac`（每机随机 WiFi MAC）、
  `planck-modem-report`、`planck-swap`（4G swapfile）、`planck-flatpak-flathub`、
  蓝牙延迟启动（等 ttyHS1 就绪）
- 电源策略：suspend/hibernate 禁用，合盖忽略，电源键短按锁屏（`services/logind/`、
  `services/systemd/sleep.conf.d/`）

### 固件与 initramfs

- 固件：ath10k WCN3990、`qcom/sdm850/HUAWEI/AL09/`（ADSP/CDSP/MPSS/GPU a630、
  ACDB 音频校准）、出厂 modem NV（factory-modem）
- initramfs hooks（`services/initramfs-tools/hooks/`）：`planck-firmware`（GPU
  固件 a630_gmu/sqe、qcdxkmsuc850）、`planck-pdc`（qcom-pdc 预载，UFS 启动死锁修复）

### 定制配置

- dconf：输入源、默认壁纸（Cream & Chocolate 柔和，HUAWEI 保留为可选）、
  GNOME Web Bing、Shell 布局与扩展（`services/dconf/db/local.d/`）
- 桌面主题：Cream & Chocolate（GNOME 48 移植）+ Grid + Icon Normalizer，
  详见 [Cream & Chocolate 主题集成](planck-debian/docs/Cream-Chocolate-主题集成.md)
- ALSA UCM2：`usr/share/alsa/ucm2/Qualcomm/sdm850/`（HUAWEI-PAK_AL09）
- udev：rmtfs 分区规则（`services/udev/rules.d/99-planck-rmtfs.rules`）
- 其余：modules-load.d、journald 调试、logind、SSH、flatpak Flathub、GJS OSK
  虚拟键盘扩展（`assets/gnome-shell-extensions/gjsosk@planck/`）

## 快速使用

### 一键构建(推荐)

```bash
sudo ./scripts/local-build.sh                 # 完整构建: 内核 + rootfs + 基础镜像(12G)
sudo ./scripts/local-build.sh --kernel-only   # 只构建内核
sudo ./scripts/local-build.sh --no-kernel     # 跳过内核(复用已有产物)
sudo ./scripts/local-build.sh --package       # 构建后生成 rootfs 归档
IMAGE_SIZE=16G sudo ./scripts/local-build.sh  # 自定义镜像大小
```

首次使用可先自动安装构建依赖(按发行版自动识别,支持 Fedora/dnf 与
Debian/Ubuntu/apt;Fedora 会顺带安装 debian-archive-keyring):

```bash
sudo ./scripts/local-build.sh --install-deps
```

脚本本体仅使用通用命令,无发行版限制;脚本自动完成:环境与工具检查、
`project.env` 初始化、Debian arm64 sysroot 创建(首次)、内核交叉编译、
rootfs(QEMU 二阶段)、镜像制作(无挂载方案)。与 CNB 云构建(`scripts/ci/`)
完全独立。

### 分步构建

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
