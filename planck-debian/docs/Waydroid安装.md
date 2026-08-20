# Waydroid 安装与配置

状态：**可用**（2026-08-18，网络/中文/Play Store/多窗口全部验证通过）

## 1. 概述

Waydroid 在 MateBook E 2019（SDM850，arm64，GNOME 48.7 Wayland）上以
LXC 容器运行 Android 13（Lineage 20，waydroid_arm64 镜像）。
软件随镜像预装（见第 3 节），Android 镜像首次初始化时下载。

## 2. 内核需求（planck-minimal.config 已包含）

| 功能 | 配置 | 说明 |
| --- | --- | --- |
| binder | CONFIG_ANDROID_BINDER_IPC=y、CONFIG_ANDROID_BINDERFS=y、BINDER_DEVICES="binder,hwbinder,vndbinder" | 容器挂载 /dev/binderfs |
| iptables | NETFILTER、NF_CONNTRACK、NF_NAT、NETFILTER_XTABLES(_LEGACY)、IP_NF_IPTABLES(_LEGACY)、IP_NF_FILTER、IP_NF_MANGLE、IP_NF_NAT、IP_NF_TARGET_MASQUERADE、IP6 同族、XT_TARGET_CHECKSUM、CONFIG_BRIDGE | waydroid-net.sh 强制 iptables-legacy；CHECKSUM 用于 mangle 表 DHCP 规则 |
| 渲染 | CONFIG_DMABUF_HEAPS=y + SYSTEM + CMA | Android gralloc 需要 /dev/dma_heap |
| 容器 | CONFIG_VETH=y、CONFIG_FUSE_FS=y、CONFIG_OVERLAY_FS=y（内建） | veth 网络 / lxcfs / overlay rootfs |
| 内存 | CONFIG_PSI=y | Android lmkd 读 /proc/pressure |
| 路由 | CONFIG_XFRM=y、CONFIG_XFRM_USER=y、CONFIG_IP_ADVANCED_ROUTER=y、CONFIG_IP_MULTIPLE_TABLES=y、CONFIG_IPV6_MULTIPLE_TABLES=y | netd 策略路由；**注意 6.18 符号是 IPV6_MULTIPLE_TABLES**（IP6_MULTIPLE_TABLES 不存在） |
| 其他 | CONFIG_NETFILTER_NETLINK(_LOG/_QUEUE)、XT_MATCH_COMMENT/CONNTRACK/OWNER/MULTIPORT、XT_TARGET_MARK/TCPMSS/CT、IP_NF_TARGET_REDIRECT | netd 防火墙/带宽控制 |

## 3. 预装（rootfs 构建集成，可选）

- **默认不装**。构建时设置 `BUILD_WAYDROID=1` 启用：
  `build-rootfs.sh` 条件调用 `scripts/install-waydroid.sh`。
- `install-waydroid.sh`：从 sid 拉取 4 个 deb（libglibutil1、
  libgbinder1、python3-gbinder、waydroid 1.6.3）dpkg 安装；
  依赖（lxc、dnsmasq-base、iptables、nftables）由脚本按需
  apt-get 安装（packages.list 不含，避免未启用时多余）；
  enable waydroid-container.service；用户加入 waydroid 组。
- **CNB 云构建的 Waydroid 版镜像已内嵌 Android 镜像**（system 2.9GB +
  vendor 0.4GB，与设备验证版本一致，免首启下载）；本地构建如需内嵌，
  将含 system.img/vendor.img 的目录放入
  `rootfs/var/lib/waydroid/images/` 后制作镜像即可（`waydroid init`
  检测到镜像会跳过下载）。

## 4. 首次初始化（设备上）

```bash
# 1) 下载并解压镜像（GAPPS 版，含 Play Store）
sudo waydroid init -s GAPPS -f

# 2) 启动会话（SSH 场景需用户总线环境）
sudo bash -c 'nohup runuser -u planck -- env \
  DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
  XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0 \
  XDG_SESSION_TYPE=wayland waydroid session start > /tmp/wd-session.log 2>&1 &'

# 3) 中文语言
sudo bash -c 'lxc-attach -P /var/lib/waydroid/lxc -n waydroid -- \
  /system/bin/setprop persist.sys.locale zh-CN; \
  lxc-attach -P /var/lib/waydroid/lxc -n waydroid -- \
  /system/bin/settings put system system_locales zh-CN,en-US'

# 4) 多窗口模式（官方方式）
env DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus XDG_RUNTIME_DIR=/run/user/1000 \
  WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland \
  waydroid prop set persist.waydroid.multi_windows true
# 重启会话生效：waydroid session stop && session start

# 5) 显示 UI
setsid env DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus XDG_RUNTIME_DIR=/run/user/1000 \
  WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland waydroid show-full-ui &
```

## 5. 桌面集成（应用快捷方式与文件夹）

- waydroid 自带的快捷方式生成器已禁用（install-waydroid.sh patch）：
  它会隐藏系统应用（NoDisplay）并在重载时损坏文件。桌面文件由
  `scripts/waydroid-gen-desktops.sh`（设备端
  /usr/local/bin/waydroid-gen-desktops）统一生成：从
  `waydroid app list` 读取应用（中文名 + 真实图标），按
  system_apps 清单分类打 `Categories`。
- GNOME 应用文件夹（30-planck-shell 配置，自动归类）：
  - `Android 系统`（categories=['X-WayDroid-System']）：
    waydroid 内置 + Google 预装（设置/浏览器/文件/图库/时钟/
    相机/录音机/音乐/日历/Play 商店/通讯录/电话/信息等）
  - `Android 应用`（categories=['X-WayDroid-App']）：用户安装
    （微信/应用宝/输入法等）
  - 顺序：Utilities → System → Android 系统 → Android 应用 →
    WPSOffice
- 安装/卸载 Android 应用后重新生成：
  `waydroid-gen-desktops`（需 waydroid session 运行中）。
- 手动启动应用：`waydroid app launch <包名>`。

## 6. 日常运维

- 状态：`waydroid status`（Session/Container/IP）
- 容器冻结（FROZEN）：`sudo lxc-unfreeze -P /var/lib/waydroid/lxc -n waydroid`
  （waydroid suspend_action=freeze，窗口关闭可能触发）
- 网络：waydroid0 网桥（192.168.240.1/24）+ dnsmasq DHCP + iptables MASQUERADE，
  由 `/usr/lib/waydroid/data/scripts/waydroid-net.sh start` 配置
- 容器内执行命令：`sudo lxc-attach -P /var/lib/waydroid/lxc -n waydroid -- <cmd>`

## 7. 排障记录（历史问题与修复）

| 问题 | 根因 | 修复 |
| --- | --- | --- |
| 容器起不来，init "Reboot ending" | 内核缺 DMABUF_HEAPS（gralloc 崩）、PSI（lmkd 崩） | 配置补齐（见第 2 节） |
| hwcomposer "Binder threadpool cannot be shrunk" | 系统级服务连锁崩溃（cgroup 只读 + 缺 PSI 等） | cgroup:rw + PSI；binder 协议 aidl2 无效保持 aidl3 |
| createProcessGroup Read-only file system | lxc.mount.auto cgroup:ro | 改 cgroup:rw |
| 容器无默认路由 | netd IPv6 规则失败（IPV6_MULTIPLE_TABLES 缺失） | 内核加 IPV6_MULTIPLE_TABLES |
| waydroid-net.sh "-I not found" | 设备无 iptables 命令 | apt 装 iptables |
| 设备重启后 /tmp 清空 | tmpfs | 刷写脚本与内核包需重传 |
| 刷写包 gzip 损坏 | 前台打包被会话超时中断（65s） | 后台打包并 gzip -t 校验 |
