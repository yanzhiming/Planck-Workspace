# planck-kernel

Huawei MateBook E 2019 / Planck 的独立内核维护项目。

```bash
make check
make build
make package
```

构建产物位于 `build/artifacts/`。当前使用只针对 Planck 的
上游 `defconfig` 与 `config/planck-minimal.config` 配置片段，裁剪依据见
`docs/内核配置裁剪.md`。`config/planck_defconfig` 仅作为已生成配置快照。Debian rootfs、
QRTR、rmtfs、固件安装和磁盘部署由相邻的 `planck-debian` 项目负责。
