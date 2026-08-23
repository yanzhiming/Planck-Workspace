---
name: planck-cnb-build
description: Planck(华为 MateBook E 2019)CNB 云构建流水线维护经验:沙箱适配、卷语义、Release 附件上传、无挂载镜像构建、超时防护。修改 .cnb.yml / scripts/ci/、排查 CNB 构建失败或 Release 附件问题时使用。
whenToUse: 涉及 .cnb.yml、scripts/ci/build-full.sh、upload-attachments.sh、CNB 构建日志排障、Release 发布验证、tag 触发构建时。
---

# Planck CNB 云构建经验

## 架构与边界(先读)

- 两套独立构建:**本地** = Fedora x86 交叉编译(scripts/local-build.sh, make -C planck-*);**CNB** = arm64 原生节点(tag_push → .cnb.yml → scripts/ci/build-full.sh)。两者共享 planck-*/scripts/ 通用逻辑。
- **边界约定**:CNB 专属 hack 全部在 scripts/ci/ 与 containers/,靠环境变量(CNB_ROOTFS_ADAPT=1、container=mmdebstrap-unshare)显式启用;本地构建不设置这些变量,行为不受影响。不要把 CNB hack 混入 planck-*/scripts/(仅保留通用钩子)。
- 流水线唯一入口:bash scripts/ci/build-full.sh 七步:
  [0/6] 沙箱适配+探测 → [1/6] 内核源码(缓存) → [2/6] 内核构建打包 → [3/6] 基础 rootfs → [4/6] Waydroid rootfs(镜像内嵌) → [5/6] 双镜像(无挂载) → [6/6] 压缩汇总到 build/release/ → [7/7] 发布 Release(描述+6 附件)。
- 产物目录:**工作区根 build/release/**(不是 planck-debian/build/release,后者曾是 rw 卷挂载点,路径错位曾导致 6 附件全 skip)。

## CNB 沙箱限制与适配(宿主内核 5.4.241,无特权)

- 缺 openat2/fchmodat2/faccessat2/clone3(ENOSYS):GNU tar 1.35 解压子目录文件失败 → busybox tar wrapper(经典 syscall)。
- Debian busybox 无 xz/zstd(tar: short read):wrapper 先解码 data.tar.{xz,zst,gz,bz2} 为纯 tar。
- mknod EPERM(节点差异):debootstrap 误报 noexec / setup_devices 失败 → container=mmdebstrap-unshare + mknod 容忍 patch(cnb-rootfs-adapt.sh)。
- mount 禁:无法挂载 /proc、loop → rootfs 二阶段容忍警告;镜像走无挂载方案。
- python 3.12+ posix_spawn 失败不回退:py3compile FileNotFoundError → files.py + sitecustomize.py 设 subprocess._USE_POSIX_SPAWN = False。
- dpkg-deb 不可用:debootstrap 解包失败 → 隐藏 dpkg-deb,走 ar+tar。

- tar wrapper 细节:只处理 /usr/sbin/tar(/bin、/sbin 是目录链接,动会自环);wrapper 内容必须**顶格**写(heredoc 缩进会坏 shebang);Debian /bin/sh=dash,数组语法会炸;解压类(-x*/-t*/x*/t*)走 busybox,创建类(-cf、-I zstd)走 GNU tar。
- 阶段二失败 → 应用 python 适配 + feign 幂等(防 status 重复)→ 重跑 --second-stage(debootstrap 幂等)。

## CNB 卷语义(最容易踩的坑)

- **cow 卷**(planck-kernel/src、planck-kernel/build):流水线**成功后合并**;构建任务内读写正常,但**独立任务/后续步骤看不到本次写入**(会看到缓存旧内容)。
- **rw 卷**:readdir/glob/find 异常(遍历空结果),但 stat/open+read 正常;跨运行残留会带属主问题(mkdir Permission denied)。
- **结论**:附件必须在**构建任务内**从**非卷普通目录**(build/release/)上传,不要依赖任何卷跨任务共享。当前 .cnb.yml 已不挂产物 rw 卷。

## Release 生命周期(血泪教训)

- **不要用 git:release 内置步骤**:它跑在构建任务之后,会**用新 id 重建 Release 清空附件**(实测:6 附件 uploaded: 成功后 Release 变空、id 变化)。Release 创建/描述/附件必须由构建任务内脚本独占(release-notes.sh + upload-attachments.sh)。
- 上传脚本逻辑:GET /releases/tags/$TAG 幂等复用(不存在则 POST 创建带 body;存在则 PATCH 刷新 body)→ 三段式上传(POST asset-upload-url → PUT 预签名 URL 直传 → POST verify_url)→ 6 个附件(内核 tar.zst+sha256、双镜像 img.tar.zst+sha256)。
- 环境变量:CNB_TOKEN/CNB_REPO_SLUG/CNB_BRANCH 自动注入;本地 git 令牌**无 repo-release:rw**(删 Release 403),删除需网页或带该 scope 的令牌。
- **已关联 Release 的 tag 不能删**(CNB hook 拒绝),须先删 Release。
- 重新构建 = git push -f origin v0.1.0(tag 指向新 commit),Release 被复用并覆盖附件(overwrite: true)。

## bash 陷阱(曾致内核附件 skip)

- release=$(<kernel.release 2>/dev/null || true) **恒返回空**:bash 的 $(<file) 快速路径仅限纯 $(<file),带重定向/|| 就变成"只有重定向的命令",子 shell 打开 fd 后直接退出、不输出内容。读文件用 cat 或 glob(build/release/planck-kernel-*.tar.zst 展开取实际文件名),不要用带修饰的 $(<...)。
- 附件缺失要**报错退出**,不要 skip missing 静默跳过(否则 45 分钟构建白跑,Release 空附件)。

## 无挂载镜像构建(build-image.sh)

- parted 写 GPT(ESP 512MiB + root)→ sfdisk -d 解析分区偏移(awk 匹配 /: start=/,start= 值可能在下一字段)→ fstab 写 PARTUUID → mkfs.ext4 -F -d ROOTFS_DIR root.fs(需先 truncate 目标文件存在,e2fsprogs≥1.47)→ mtools 写 ESP 到独立文件再 dd 到偏移;loader.conf 用 mcopy 逐文件拷(不能 -s 拷目录,会嵌套)。
- Debian 中 sfdisk 在独立 fdisk 包,Dockerfile 必须装 fdisk;还需要 parted/e2fsprogs/mtools/dosfstools/util-linux。

## 超时与心跳

- **Job 无输出 10 分钟 SIGKILL**:镜像下载(15s 心跳百分比)、压缩(30s 心跳 MiB)、上传(大文件 curl -T 加 --max-time 7200)都要防静默。
- 内核构建 cow 缓存命中可省 ~14 分钟;节点轮换缓存命中率约 1/3,未命中不是错误。

## 常用验证命令

- 查 Release 附件:curl -s -H "Authorization: Bearer $T" https://api.cnb.cool/yanzhiming/planck/Planck-Workspace/-/releases/tags/v0.1.0 | python3 -m json.tool(assets 应=6,关注 id 是否变化)。
- 删除 tag 被 hook 拒绝时先删 Release;git 令牌删 Release 403 时提示用户网页删。
- 构建失败先看日志尾部:[3/6] rootfs 失败看 debootstrap.log tail;[7/7] 看 uploaded: vs 报错;沙箱能力看 [0/6] sandbox-probe 输出。
