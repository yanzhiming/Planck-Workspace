# Waydroid 安装进度

状态：**进行中**（2026-08-17，暂停于内核 PSI 编译阶段）

## 目标

在 MateBook E 2019（SDM850，arm64，GNOME 48.7 Wayland）上运行 Waydroid，
容器化启动 Android 13（Lineage 20 arm64 镜像）。

## 已完成

### 1. 内核改造（planck-kernel，6.18.2-planck-00002-g6d629543f846）

已启用的配置（config/planck-minimal.config 追加）：

- **Android binder**：CONFIG_ANDROID=y、CONFIG_ANDROID_BINDER_IPC=y、
  CONFIG_ANDROID_BINDERFS=y、BINDER_DEVICES="binder,hwbinder,vndbinder"
  —— /dev/binderfs 挂载后生成 binder/hwbinder/vndbinder 节点 ✓
- **Netfilter / iptables**：CONFIG_NETFILTER、NF_CONNTRACK、NF_NAT、
  NETFILTER_XTABLES(_LEGACY)、IP_NF_IPTABLES(_LEGACY)、IP_NF_FILTER、
  IP_NF_MANGLE、IP_NF_NAT、IP_NF_TARGET_MASQUERADE、IP6 同族、
  NETFILTER_XT_TARGET_CHECKSUM、CONFIG_BRIDGE
  —— 注意 6.18 把 legacy iptables 拆为 IP_NF_IPTABLES_LEGACY，
    waydroid-net.sh 强制用 iptables-legacy，必须开 LEGACY 系列；
    CHECKSUM target 用于 mangle 表 DHCP 规则
- **Waydroid 运行时**：CONFIG_DMABUF_HEAPS(+SYSTEM+CMA)、CONFIG_VETH、
  CONFIG_FUSE_FS、CONFIG_OVERLAY_FS（均已内建 =y）
  —— /dev/dma_heap 出现 system/default_cma_region/reserved ✓
- **编译中（未刷写）**：CONFIG_PSI=y —— Android lmkd 读 /proc/pressure/，
  缺失会导致 lmkd 崩溃引发 init fatal

内核刷写流程（设备端）：/tmp 上传 → /boot + /lib/modules 安装 →
update-initramfs 重新生成 → ESP（/EFI/Linux/Image + initrd + dtb +
loader/entries/planck-debian.conf 的 initrd 行）→ 重启。
注意设备重启后 /tmp 会被清空，脚本和内核包需重新上传。

### 2. Waydroid 本体（Debian 13 trixie）

- trixie 仓库无 waydroid，从 **sid** 拉取安装：
  waydroid_1.6.3+ds-2_all、python3-gbinder_1.3.1+ds-1_arm64、
  libgbinder1_1.1.45+ds-2、libglibutil1_1.0.81+ds-3
- 补装 iptables 包（trixie 默认无 iptables 命令，waydroid-net 需要）
- 镜像：waydroid init 自动下载 arm64 lineage-20.0 VANILLA
  （system.img 1.98GB + vendor.img 421MB，/var/lib/waydroid/images）
- 配置：/var/lib/waydroid/waydroid.cfg（binder_protocol=aidl3，
  gralloc.gbm.device=/dev/dri/renderD128，egl=mesa，vulkan=freedreno）

### 3. 会话启动方式（SSH 场景）

容器由 systemd 服务 waydroid-container（root）管理；session start 必须
以用户身份 + 用户总线环境：

```
sudo bash -c 'nohup runuser -u planck -- env \
  DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
  XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0 \
  XDG_SESSION_TYPE=wayland waydroid session start > /tmp/wd-session.log 2>&1 &'
```

## 当前卡点

容器能启动（lxc-start 成功，/init 执行），但 Android 启动过程中多个关键
服务崩溃，init 检测到 fatal 后 "Reboot ending, jumping to kernel"（容器退出）：

1. **hwcomposer**（composer@2.1-service 加载 hwcomposer.waydroid.so）：
   Abort "Binder threadpool cannot be shrunk after starting"
   —— 栈：hwc_binder_thread → configureBinderRpcThreadpool(1) → libhidlbase
   setThreadPoolConfiguration 断言 maxThreads < mMaxThreads。
   waydroid hwc 只 configure(1) 一次，怀疑标准 composer 服务 main 先
   configure 了更大值（需抓容器 logcat 确认）。
2. **lmkd / audio-hal 等**：轮换崩溃，lmkd 与 PSI 缺失直接相关
   （/proc/pressure 不存在，CONFIG_PSI 未开 —— 编译中修复）。

### 已尝试的修复

- binder_protocol 改 aidl2：无效（hwcomposer 同样崩溃）→ 已改回 aidl3
- lxc 配置 cgroup:ro → cgroup:rw：createProcessGroup "Read-only file
  system" 错误消失（cgroup 问题解决），但 hwcomposer 仍崩

## 下一步

1. 等 CONFIG_PSI=y 内核编译完成 → 刷写 → 重启 → 重测
2. 若 hwcomposer 仍崩：在容器存活窗口内（崩溃前 ~60-90 秒）
   lxc-attach 抓 logcat -d，定位 binder 线程池配置来源
   （备选：检查 vendor 镜像是否应使用自定义 composer 服务而非标准服务）
3. 全部通过后：waydroid show-full-ui 验证 Android 桌面、
   安装应用、GPU 渲染（freedreno）与网络（waydroid0 网桥 + NAT）

## 备注

- 设备当前 IP 动态变化（10.0.0.249 / 172.20.10.3 / 192.168.67.160 等），
  需向用户确认
- 每次设备重启后 /tmp 清空：kern*.tgz、flash3.sh、wd-session.log 等
  均需重新上传
- 设备 apt 源为清华镜像（trixie），sid 包需手动下载安装
