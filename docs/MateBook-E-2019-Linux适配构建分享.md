# MateBook E 2019 (Planck) Linux 适配构建分享

## 设备情况

华为 MateBook E 2019,代号 Planck。硬件配置:

- SoC:高通骁龙 850 (SDM850),8 核 Kryo 385,集成 4G 基带
- 内存/存储:8GB LPDDR4X + 256GB UFS 2.1 (KIOXIA KLUEG8U1EA-B0C1)
- 屏幕:12 英寸 2160×1440 3:2 eDP 触控屏 (P120ZDG-BF1),支持手写笔
- 连接:WCN3990 WiFi 5 + 蓝牙 5、USB-C (数据/DP)、microSD
- 官方系统:定制 Windows 10,无第三方系统支持

目标:在这台设备上跑 Debian arm64 + GNOME 桌面,并构建可刷写的镜像。

## 项目组成

工作区包含两个项目:

- `planck-kernel`:Linux 6.18.2 stable 移植分支 (planck/6.18.2-port)。
  新增设备树 `sdm850-huawei-matebook-e-2019.dts`,覆盖 UFS、eDP 显示
  (SN65DSI86 桥)、触控/手写笔、EC、电池、Type-C UCSI、摄像头、WiFi/蓝牙、
  基带、音频、ADSP/CDSP/SLPI 等子系统。新增驱动:huawei-planck-ec、
  huawei-planck-battery、ucsi_huawei_planck、gc5025、s5k3l6xx、cn3927e。
- `planck-debian`:Debian trixie arm64 rootfs 与镜像。包含 qrtr、tqftpserv、
  rmtfs 用户空间组件 (rmtfs 含 OEM FSG 补丁)、WCN3990/AL09 固件、systemd
  服务编排、GNOME 桌面配置。

## 构建流程

### 主机环境 (Fedora 44 x86_64)

交叉编译 arm64。需要的工具:

```bash
sudo dnf install make bash coreutils git tar zstd bc flex bison kmod \
    elfutils-libelf-devel openssl-devel \
    gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
    systemd-devel libzstd-devel \
    debootstrap qemu-user-static curl unzip \
    parted util-linux dosfstools e2fsprogs \
    rsync cpio perl
```

注意点:

- Fedora 仓库没有 mmdebstrap,rootfs 用 debootstrap。
- `debian-archive-keyring` 不在 Fedora 仓库,需要从 Debian 镜像下载 .deb 提取
  gpg 密钥放到 /usr/share/keyrings 和 /usr/share/debootstrap/keyrings。
- Fedora 交叉工具链没有默认 sysroot,也没有 arm64 版 libzstd/libudev 交叉包。
  用户空间构建必须准备 Debian arm64 sysroot 并设置 SYSROOT:

```bash
sudo debootstrap --arch=arm64 --variant=minbase \
    --include=libzstd-dev,libudev-dev,libc6-dev \
    --components=main,non-free-firmware \
    trixie planck-debian/build/sysroot \
    https://mirrors.tuna.tsinghua.edu.cn/debian
```

### 构建步骤

```bash
git submodule update --init --recursive
cp planck-kernel/project.env.example planck-kernel/project.env
cp planck-debian/project.env.example planck-debian/project.env
make check    # 校验工具链、源码、固件校验和
make kernel   # 交叉编译内核,产物在 planck-kernel/build/artifacts/
make rootfs   # debootstrap + QEMU 二阶段 + overlay,产物在 planck-debian/build/rootfs/
make image    # GPT/UEFI 镜像,产物 build/planck-debian-trixie-arm64.img
```

内核配置方式:arm64 defconfig + merge_config.sh 合并 config/planck-minimal.config
片段。UFS 相关驱动 (SCSI_UFSHCD、SCSI_UFS_QCOM、PHY_QCOM_QMP_UFS) 全部内建,
root 挂载不依赖 initramfs 模块。

## 刷机流程

镜像先刷到 U 盘,用 U 盘启动设备后,再通过安装器刷写内置盘:

```bash
# 刷 U 盘
sudo planck-debian/scripts/planck-install \
    --image planck-debian/build/planck-debian-trixie-arm64.img --target /dev/sdX

# U 盘启动设备后,刷内置 UFS (设备上内置盘通常是 /dev/sda 或 /dev/sdb)
sudo /usr/local/sbin/planck-install \
    --image /path/to/image.img --target /dev/sdY
```

内置 UFS 是 4096 字节逻辑扇区,安装器会:

- 重建 GPT 与 4K 扇区 FAT32 ESP,并拷贝引导文件
- 将 root 分区扩展到整盘,resize2fs 扩展文件系统
- 随机化 GPT/分区/rootfs UUID,并同步 fstab 与 loader 配置

## 遇到的问题与解决

### 1. UFS 启动黑屏 (死锁)

现象:systemd-boot 菜单正常,回车后黑屏,内部 rootfs journal 为空。

原因:SDM845 的 TLMM pinctrl 节点带 wakeup-parent 属性,探测时若 PDC irqdomain
未注册会返回 EPROBE_DEFER;qcom-pdc 是内核模块且不在 initramfs 中,只能等 rootfs
挂载后加载。当 root 在 UFS 上时形成循环依赖:UFS 等 pinctrl,pinctrl 等 PDC,PDC 等
rootfs。

定位依据:同一内核从 U 盘启动正常,但日志中 UFS 设备在开机约 29.5 秒才出现
(systemd 加载 qcom-pdc 后探测重试成功);dmesg 有 `supplier 3400000.pinctrl not
ready` 的延迟探测记录。

修复:新增 initramfs hook (services/initramfs-tools/hooks/planck-pdc),通过
manual_add_modules 把 qcom-pdc 和 reset_qcom_pdc 打入 initramfs。修复后 UFS 在
约 2.6 秒出现,启动到图形界面约 46 秒。

### 2. UEFI NVRAM 不可写

现象:efibootmgr 创建启动项失败 (Read-only file system)。

原因:固件未声明 SetVariable 运行时支持,内核按设计将 efivarfs 挂载为只读
(fs/efivarfs/super.c 中 efivar_supports_writes() 为假时设置 SB_RDONLY)。

处理:不依赖 NVRAM 启动项,引导走 UEFI fallback 路径 \EFI\BOOT\BOOTAA64.EFI,正常。

### 3. 偶发断电与启动卡死

现象:设备空闲时偶发硬断电 (journal 无关机序列);断电后下一次启动可能在显示初始化
期间卡死,再次重启恢复正常。

分析:断电前无 panic、无热关断 (温度正常),系统电池供电,判定为硬件级断电
(电池/EC 层面)。卡死那次日志中有 10 次 SMMU 上下文故障 (iova 为 ABL 遗留的
cont-splash 区域)和 dsi_err_worker 错误,属于固件遗留显示状态与内核接管之间的
时序竞态。

缓解:内核命令行降噪 (loglevel=4,去掉 ignore_loglevel),减少显示初始化窗口期的
console 活动;建议交流电源供电。完整内核日志仍写入 journal,不影响排查。

## 当前可用状态

已可用:

- GNOME 桌面 (Wayland) + GDM
- 触控屏、手写笔、键盘、触摸板
- WiFi、蓝牙基础连接
- UFS 内置盘启动、microSD、USB-C 数据
- 中文输入法 (ibus-rime)、Flathub、家长控制
- 电源键锁屏、4G swapfile

未完成/已知问题:

- 扬声器 (WSA881x) 未发声,耳机正常
- 蓝牙 HFP (内核未启用 RFCOMM)
- 音频 DSP 缓冲分配偶发失败
- 4G 基带部分功能

## 构建与刷写复现

完整步骤见仓库 README(编译环境、工具链、sysroot)与 docs/ 目录(构建流程、
内部 UFS 启动测试、故障排查记录)。

项目地址:https://cnb.cool/yanzhiming/Planck-Workspace
