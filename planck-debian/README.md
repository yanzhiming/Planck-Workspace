# planck-debian

Huawei MateBook E 2019（Planck）的 Debian arm64 rootfs 和可刷写镜像项目，默认
发行版为 Debian trixie。

## 职责边界

`planck-kernel` 只维护内核源码、Planck DTS、驱动、配置、补丁和内核构建
产物。`planck-debian` 负责 Debian rootfs、固件、QRTR、`tqftpserv`、`rmtfs`
以及 systemd/udev 集成。Debian 项目从相邻目录
`../planck-kernel/build/artifacts` 读取内核产物，不复制或编译内核。

## 构建

先安装主机工具：交叉编译器、Debian arm64 sysroot、`mmdebstrap` 或
`debootstrap`、`qemu-aarch64-static`、`zstd` 和 C 开发工具。没有可用的
交叉编译器默认 sysroot 时，在 `project.env` 中设置 `SYSROOT`。复制
`project.env.example` 为 `project.env` 后，可以修改 `ROOTFS_USER`、
`ROOTFS_PASSWORD`、`ROOTFS_LOCALE` 和 `ROOTFS_TIMEZONE`。

```bash
cd planck-kernel
make check
make build

cd ../planck-debian
make check
make userspace
make rootfs
make image
# 或者同时生成镜像和 rootfs 归档
make package
```

生成物：

- `build/rootfs/`：已安装 overlay 和内核的 arm64 rootfs
- `build/planck-debian-trixie-arm64.img`：GPT/UEFI 可刷写镜像（大小由
  `IMAGE_SIZE` 控制，默认 12G）
- `build/planck-debian-trixie-arm64.img.sha256`：镜像校验文件
- `build/planck-debian-trixie-arm64.tar.zst`：rootfs 归档（`make package`）

镜像制作采用**无挂载方案**（`mkfs.ext4 -d` + mtools），不依赖 loop 设备。

构建过程通过 QEMU 执行 arm64 rootfs 的第二阶段配置，不写入磁盘设备。
默认账户为 `planck`，默认密码只适合本地 bring-up，正式使用前必须通过
`project.env` 修改。

## 当前桌面配置

- GNOME Web 默认主页和搜索引擎为 Bing。
- 默认音频、视频和 PDF 应用分别为 Rhythmbox、Showtime 和 Papers。
- 预装 GDebi、家长控制、Extension Manager、Power Profiles Daemon 和 Flathub
  配置；不自动安装 Decibels、WPS、飞书或微信。
- 默认壁纸来自 `assets/wallpapers/HUAWEI/`，示例音乐安装到用户音乐目录。
- 三个定制 GNOME 扩展（统一规范见 `docs/扩展规范.md`）：
  屏幕旋转（`display-rotate@planck`，面板逆时针按钮）、虚拟键盘
  （`gjsosk@planck`）、应用托盘（`app-tray@planck`）。
- 虚拟键盘扩展位于 `assets/gnome-shell-extensions/gjsosk@planck/`，
  状态栏名称为“虚拟键盘”。
- GJS OSK 默认关闭声音和自动打开，使用紧凑型国际布局，支持中英文界面配置；
  按键带预览块（按住显示、松手消失，白字大 4px、背景为按键按下效果色，
  支持多指独立预览）。

## 刷写镜像

镜像内置的 GPT 和 ext4 UUID 在每次构建时会随机生成；安装器写入目标盘后还会再次
随机化 GPT、分区和 rootfs UUID，并同步修改 EFI loader 与 `fstab`，因此同一个镜像
同时用于 U 盘、移动硬盘和内部 UFS 时不会发生 root UUID 冲突。

安装器支持 USB/U 盘、移动硬盘和内部 UFS。必须指定整块磁盘，不能指定分区；默认会
把大于镜像的目标盘 root 分区扩展到磁盘末尾：

```bash
sudo /usr/local/sbin/planck-install \
  --image /path/to/planck-debian-trixie-arm64.img \
  --target /dev/sdX
```

开发树中也可以直接运行：

```bash
sudo planck-debian/scripts/planck-install \
  --image planck-debian/build/planck-debian-trixie-arm64.img \
  --target /dev/sdX
```

使用实际整盘路径替换 `/dev/sdX`，UFS 通常是 `/dev/sda` 或 `/dev/nvme0n1`，不要使用
已挂载的当前系统盘。脚本会显示目标盘信息并要求再次输入完整设备名确认；写入会清除
目标盘全部数据。写入完成后关机，拔出安装介质，再从目标盘启动。


内部 UFS 启动异常的分层测试、日志采集和回滚步骤见
[`docs/内部UFS启动测试.md`](docs/内部UFS启动测试.md)。

> **已知问题**：内部 UFS 启动黑屏已定位并修复（initramfs 缺少 `qcom-pdc` 导致
> PDC → pinctrl → UFS → rootfs 环形依赖），由
> `services/initramfs-tools/hooks/planck-pdc` 自动修复，详见
> [`docs/编译部署流程.md`](docs/编译部署流程.md) 第 7 节。

