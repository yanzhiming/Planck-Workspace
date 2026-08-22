# CNB 云构建文档

华为 MateBook E 2019 (Planck) 的完整镜像通过 **CNB 云原生构建**(cnb.cool)在
**arm64 原生节点**上构建:内核、双 rootfs(基础 + Waydroid)、双镜像(基础版 12G +
Waydroid 版 16G),并自动发布到仓库 Release(内核包 + 双镜像压缩包 + SHA256)。

## 1. 与本地构建的关系

项目维护两套独立构建,共享的 `planck-*/scripts/` 只保留通用构建逻辑:

| | 本地构建 | CNB 云构建 |
| --- | --- | --- |
| 环境 | Fedora 44 x86_64 交叉编译 | CNB arm64 原生节点(8 核) |
| 入口 | `make -C planck-kernel` / `make -C planck-debian` | `.cnb.yml` tag_push → `scripts/ci/build-full.sh` |
| 内核 | 交叉工具链 + SYSROOT | 原生 gcc,`CROSS_COMPILE=""` |
| rootfs | debootstrap + QEMU 二阶段 | debootstrap 原生二阶段 + 沙箱适配 |
| 镜像 | 无挂载方案(与 CNB 相同实现) | 无挂载方案(mkfs.ext4 -d + mtools) |
| 专属脚本 | `planck-kernel/scripts/`、`planck-debian/scripts/` | `scripts/ci/`、`containers/`、`.cnb.yml` |

**边界约定**:CNB 沙箱适配(内核 5.4 syscall 限制、mknod 节点差异、python
posix_spawn 问题等)全部集中在 `scripts/ci/` 与 `containers/`,通过环境变量
(`CNB_ROOTFS_ADAPT=1` 等)显式启用;本地构建不设置这些变量,行为不受影响。

## 2. 触发方式

流水线由 `.cnb.yml` 声明:

- **main 分支 push**:只做工作区校验(脚本语法 + 关键输入检查),不构建。
- **任意 tag 推送**(如 `v0.1.0`、`v0.1.0-test41`):触发完整构建流水线。

```bash
git tag v0.1.0 && git push origin v0.1.0
```

## 3. 流水线配置(.cnb.yml)

```yaml
main:
  push:            # main 分支 push → 校验
    - name: 工作区校验
      runner: { cpus: 2 }
      git: { submodules: false }
      stages:
        - name: 脚本语法检查     # bash -n 全部 *.sh(排除 build/ 与内核源码树)
        - name: 关键输入检查     # 配置文件/补丁/固件校验和/Dockerfile 存在性

$:
  tag_push:        # 任意 tag 推送 → 完整构建
    - name: 发布完整镜像
      runner:
        tags: cnb:arch:arm64:v8   # arm64 原生节点
        cpus: 8                   # 降核省核时费(下载/压缩是瓶颈, 非 CPU)
      docker:
        build:                    # 动态构建构建环境镜像(按 Dockerfile 哈希缓存)
          dockerfile: containers/build-env/Dockerfile
        volumes:                  # 节点级缓存(见 §7)
          - /workspace/planck-kernel/src:copy-on-write
          - /workspace/planck-kernel/build:copy-on-write
          # 产物不挂 rw 卷: 附件由构建任务内 upload-attachments.sh 直接上传
      git: { submodules: false }
      env:
        KERNEL_VERSION: "6.18.2"
      stages:
        # 单 stage: Release 创建/描述/附件全部在构建任务内完成([7/7])。
        # 不用 git:release 内置任务: 它跑在构建任务之后且会重建 Release
        # (新 id + 附件清空), 实测导致已上传的 6 个附件全部丢失。
        - name: 完整构建(内核+双镜像+发布)   # bash scripts/ci/build-full.sh
```

## 4. 构建环境镜像(containers/build-env/Dockerfile)

**Debian trixie** 基础(与目标 rootfs 发行版同源,debootstrap/dpkg 行为一致):

- 构建基础:make、gcc/binutils(arm64 原生)、zstd、xz-utils、bc、git
- 内核工具:flex、bison、kmod、libelf-dev、libssl-dev、cpio、perl
- rootfs 工具:debootstrap、qemu-user-static(交叉场景备用)、busybox
- 用户空间链接库:libzstd-dev、libudev-dev
- 镜像工具:parted、util-linux、**fdisk**(Debian 中 sfdisk 在独立 fdisk 包)、
NaN
- 其他:curl、unzip、patch、python3、rsync、ca-certificates、file

构建阶段额外处理:隐藏 `/usr/bin/dpkg-deb`,使 debootstrap 在容器内使用
`ar + tar` 提取器(与沙箱适配配合,见 §6.3)。

> 注意:CNB 的 docker.build **构建上下文为空**(仅 Dockerfile 本身),Dockerfile
> 不能使用 `COPY`/`ADD` 引用仓库文件;所有运行期适配由 `scripts/ci/` 脚本完成。

## 5. 脚本结构(scripts/ci/)

| 脚本 | 职责 |
| --- | --- |
| `build-full.sh` | 全流程编排(7 步,见 §6);设置 CNB 环境变量并调用沙箱适配 |
| `setup-sandbox.sh` | 生成 busybox tar wrapper(解压类走 busybox,创建类走 GNU tar)并隐藏 dpkg-deb |
| `sandbox-probe.sh` | 沙箱能力探测(各 syscall errno、tar/busybox/cp/chroot 可用性)——排障用 |
| `fetch-kernel-src.sh` | 获取内核源码(git clone 清华镜像优先)+ 应用补丁 + 补丁状态跟踪 |
| `cnb-rootfs-adapt.sh` | **CNB 沙箱适配**:mknod 容忍 patch、container 环境变量、第二阶段失败适配脚本(禁 python posix_spawn + feign 幂等) |
| `fetch-waydroid-images.sh` | 从 ota.waydro.id 下载 Android system/vendor 镜像解压内嵌 |
| `release-notes.sh` | 生成 RELEASE_NOTES.md(Release 描述,由 [7/7] 构建任务内调用) |
| `upload-attachments.sh` | 构建任务内用 CNB Release API 上传 6 个附件(内核包+双镜像+SHA256,三段式预签名) |

## 6. 构建流程(build-full.sh 七步)

### [0/6] 沙箱适配与探测

1. `setup-sandbox.sh`:写入 `/usr/bin/tar` wrapper——解压类操作(`-x*`/`-t*`/`x*`/`t*`)
   交给 busybox tar(经典 syscall),创建类(`-cf`、`-I zstd`)交给 GNU tar;隐藏
   `/usr/bin/dpkg-deb` 迫使 debootstrap 走 ar+tar 提取路径。
2. `sandbox-probe.sh`:输出沙箱能力(排障参考,失败不阻塞)。

### [1/6] 内核源码

`fetch-kernel-src.sh`:优先复用缓存(见 §7),否则从清华镜像
`git clone --depth 1 --branch v6.18.2`(回退 kernel.org),然后应用
`planck-kernel/patches/0001-*.patch`(基于 v6.18.2 重建的完整差异,本地验证
100% 干净应用)。补丁应用状态记录在 `src/.planck-patch-state`(补丁集 SHA256):
状态一致则跳过重放,不一致则重建干净树后重打。

### [2/6] 内核构建

arm64 原生节点:`CROSS_COMPILE=""` 使用原生 gcc;`make -C planck-kernel build` +
`package`。产物:`planck-kernel/build/artifacts/`(Image、DTB、modules、config、
kernel.release)与 `planck-kernel-6.18.2-planck-dirty.tar.zst`。

### [3/6] 基础 rootfs

`make -C planck-debian rootfs`(debootstrap):

- 调用前 `cnb-rootfs-adapt.sh` 完成沙箱适配(见 §6.0 与 §8)。
- 第一阶段:`debootstrap --arch=arm64 --foreign`,经 ar+busybox tar 提取 base 包。
- 第二阶段:chroot 内原生执行 `/debootstrap/debootstrap --second-stage`。
  失败时若 `CNB_ROOTFS_ADAPT=1` 且适配脚本就绪,自动执行适配(禁 python
  posix_spawn、feign 幂等)后重试一次。
- 后续配置:locale、用户 planck、Rime、overlay、内核模块、initramfs、fstab。

### [4/6] Waydroid rootfs

1. `cp -a` 复制基础 rootfs 为 rootfs-waydroid。
2. `install-waydroid.sh`:apt 安装 lxc/dnsmasq/iptables/nftables/python3-dbus,
   dpkg 安装 sid 版 waydroid 系 deb(python3-dbus 依赖与 `dpkg -i || true` 容错),
   patch user_manager.py(桌面文件由 waydroid-gen-desktops.sh 管理)。
3. `fetch-waydroid-images.sh`:下载 Android system(1264 MiB)/vendor(140 MiB)
   镜像并解压。
4. 镜像内嵌到 `rootfs-waydroid/var/lib/waydroid/images/`(免首启下载)。

### [5/6] 双镜像构建(无挂载方案)

`build-image.sh` 全程不依赖 mount/losetup(沙箱不可用):

1. `parted` 写 GPT 分区表(ESP 512MiB + root)。
2. `sfdisk -d` 解析分区偏移与 PARTUUID。
3. fstab 写入 root 分区 PARTUUID。
4. root 文件系统:`mkfs.ext4 -F -d ROOTFS_DIR root.fs`(e2fsprogs ≥1.47 直接从
   目录生成,无需挂载)→ `dd` 到分区偏移。
5. ESP:mtools(`mformat`/`mmd`/`mcopy`)写独立 FAT 文件(EFI/Linux/Image、DTB、
   initrd、systemd-boot、loader 配置)→ `dd` 到分区偏移。
6. SHA256 汇总。

基础版 12G(`planck-debian-trixie-arm64.img`)+ Waydroid 版 16G
(`ROOTFS_DIR=build/rootfs-waydroid IMAGE_PATH=build/planck-debian-trixie-arm64-waydroid.img IMAGE_SIZE=16G`)。

### [6/6] 产物汇总与压缩

`tar -I "zstd -T0 -q"` 压缩双镜像为 `.img.tar.zst`(基础 ~1.7G、Waydroid ~2.8G)
并生成 SHA256,连同内核包汇总到 **工作区根 `build/release/`**(不是
`planck-debian/build/release` —— 后者曾是 rw 卷挂载点,路径错位曾导致
[7/7] 上传全部 skip)。

### [7/7] 发布 Release(描述 + 6 附件)

构建任务内(非流水线插件任务)完成全部发布动作,顺序:

1. `release-notes.sh` 生成 `RELEASE_NOTES.md`(构建号/提交/内核 SHA256)。
2. `upload-attachments.sh`:
   - Release 幂等创建/复用(GET `/releases/tags/$TAG`,不存在则 POST 创建并
     带描述;已存在则 PATCH 刷新 body)。
   - 上传 6 个附件:内核 `planck-kernel-*.tar.zst` + SHA256、双镜像
     `.img.tar.zst` + SHA256。文件全部来自 [6/6] 汇总目录
     `build/release/`,普通目录 stat/open 正常。
   - 上传为三段式:POST `asset-upload-url` 拿预签名 URL → PUT 直传文件 →
     POST `verify_url` 完成。

> **不要**在流水线里加 `git:release` 内置步骤:它运行在构建任务之后,
> 会用新 id 重建 Release 导致已上传附件全部丢失(实测:上传 6 个成功后
> 附件被清空,Release id 变化)。Release 生命周期必须由构建任务内脚本独占。

## 7. 缓存机制

CNB `docker.volumes` 提供**节点级**缓存(`copy-on-write`,流水线成功后合并):

- `/workspace/planck-kernel/src` + `build`:内核源码与产物缓存,命中时内核步骤
  秒过(源码复用保留 mtime → make 判定无需重编)。
产物目录 `build/release/`(工作区根)不挂任何卷:构建任务内直接可读,
无需跨任务共享(上传在构建任务内完成)。

局限:`docker.volumes` 仅在当前构建节点有效,流水线默认在 3 个固定节点间轮换,
缓存命中率约 1/3(节点扩缩容还会变化)。如需跨节点稳定缓存,可评估 CNB 的
`docker:cache` 内置任务(将缓存构建为镜像)。

## 8. CNB 沙箱限制与适配(关键)

CNB 构建节点宿主内核为 **5.4.241**,容器无特权,存在以下限制(均由
`scripts/ci/` 适配):

| 限制 | 表现 | 适配 |
| --- | --- | --- |
| 缺 openat2/fchmodat2/faccessat2/clone3(5.4 无,ENOSYS) | GNU tar 1.35 解压子目录文件失败(`Cannot open: Function not implemented`) | busybox tar wrapper(经典 syscall) |
| Debian busybox 未编译 xz/zstd | `tar: short read` | wrapper 先解码 `data.tar.{xz,zst,gz,bz2}` 为纯 tar |
| mknod 被禁(节点相关,EPERM) | debootstrap `check_sane_mount` 误报 `mounted with noexec`;`setup_devices` 失败 | `container=mmdebstrap-unshare` 跳过设备检查 + patch functions 使 mknod 失败容忍 |
| mount 被禁 | 无法挂载 /proc、loop 设备 | rootfs 二阶段容忍警告;镜像制作走无挂载方案 |
| python 3.12+ subprocess 走 posix_spawn 且失败不回退 | py3compile 崩溃(`FileNotFoundError: /usr/bin/dpkg`) | 适配脚本在 debpython files.py 与 sitecustomize.py 中设 `subprocess._USE_POSIX_SPAWN = False` |
| dpkg-deb 不可用(GNU tar 同源问题) | debootstrap 解包失败 | 隐藏 dpkg-deb,走 ar+tar 提取路径 |

**阶段二重试机制**:第二阶段失败 → 应用上述 python 适配 → 重跑 `--second-stage`
(debootstrap 对已安装包幂等);重跑前将 `x_feign_install` 打为幂等,避免 status
重复条目(`multiple non-coinstallable package instances`)。

## 9. 排错指南

- **观察日志**:每次构建的完整日志可在流水线页面查看,失败原因通常在日志尾部
  (`cnb.log` 或流水线控制台)。
- **沙箱能力**:[0/6] 的探测输出给出各 syscall 的 errno——对比
  `openat2 ENOSYS`、`mknodat EPERM`(节点差异)等即可判断环境。
- **rootfs 失败**:看 `debootstrap stage 2 failed` 后 dump 的
  `debootstrap.log`(tail 80 行)。python3-minimal 失败 = posix_spawn 问题,
  应已被自动重试覆盖。
- **镜像失败**:检查 `sfdisk`/`mkfs.ext4 -d`/`mformat` 是否就绪(fdisk、e2fsprogs、
  mtools 包),以及 ROOTFS_DIR 路径(相对路径相对 planck-debian 解析)。
- **附件缺失**:先看 [7/7] 日志是 `uploaded:` 还是 `skip missing`/报错。
  产物在**工作区根 `build/release/`**([6/6] 汇总目录);若读的是
  `planck-debian/build/release`(旧 rw 卷挂载点)则为空。另外 bash 的
  `$(<file 2>/dev/null || true)` 恒返回空(快速路径仅限纯 `$(<file)`),
  读内核版本请用 `cat` 或 glob。
- **日志显示 6 个 `uploaded:` 但 Release 页为空**:流水线里残留
  `git:release` 步骤会重建 Release 清空附件(见 §6 [7/7] 警示)。当前
  配置已移除该步骤;若再出现,检查 .cnb.yml stages 是否被改回。
- **内核缓存未命中**:节点轮换导致(见 §7),非错误。

## 10. 发布与验证

1. 推送版本 tag:`git tag v0.1.0 && git push origin v0.1.0`(tag 已存在时
   `git push -f origin v0.1.0` 更新并重新触发)。
2. 流水线完成后,Release 页面包含:内核 tar.zst + SHA256、双镜像
   `.img.tar.zst` + SHA256、发布说明(附件由构建任务内 [7/7] 上传)。
3. 下载镜像刷写设备验证(本地 `dd` 到 UFS LUN0 或经设备刷写流程)。

重发布/清理注意:

- 已关联 Release 的 tag **无法删除**(CNB hook 拒绝),需先删 Release。
- 删除 Release 需要 `repo-release:rw` 权限的令牌(git 令牌无此 scope,
  返回 403);可到仓库 Releases 页网页删除,或提供带该 scope 的令牌。
- 更新 tag 后重新构建即可,Release 会被构建任务复用并覆盖附件
  (`overwrite: true`)。

## 11. 维护约定

- 修改共享脚本(`planck-*/scripts/`)时保持**双环境兼容**:新增的沙箱依赖必须
  放入 `scripts/ci/` 并由环境变量开关控制,本地构建不得依赖 CNB 专有行为。
- 修改 `containers/build-env/Dockerfile` 会改变镜像缓存哈希,触发镜像重建。
- 补丁变更后,`fetch-kernel-src.sh` 的补丁状态检测会自动重建内核树(无需手动
  清缓存)。
