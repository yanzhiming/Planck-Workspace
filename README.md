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
`planck/6.18.2-port`。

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
