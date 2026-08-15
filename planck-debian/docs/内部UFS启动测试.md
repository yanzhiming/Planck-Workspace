# 内部 UFS 启动测试

## 1. 目的

本文用于定位 Huawei MateBook E 2019（Planck）从内部 UFS 启动后黑屏、且未进入
用户空间的问题。测试必须区分以下三个阶段：

1. UEFI 是否能加载 bootloader。
2. bootloader 是否能加载内核、DTB 和 initramfs。
3. 内核或 initramfs 是否能识别并挂载内部 rootfs。

不要通过重复写入同一镜像判断问题。每次测试只改变一个变量，并保存测试结果。

## 2. 已确认基线

- USB 系统从 `/dev/sda2` 启动正常。
- USB ESP 挂载于 `/efi`，设备为 `/dev/sda1`。
- 插入 USB 时，内部 UFS 用户 LUN 为 `/dev/sdb`，容量约 232.7 GiB。
- `/dev/sdc` 至 `/dev/sdg` 是 UFS 厂商或引导 LUN，禁止格式化或写入。
- 内部 ESP `/dev/sdb1` 为 512 MiB、4096 字节扇区 FAT32。
- 内部 root `/dev/sdb2` 为约 232.2 GiB ext4，并已通过 `e2fsck`。
- 当前已验证 USB 内核版本为
  `6.18.2-planck-g6edfac5e9b1c-dirty #13`。
- 已验证内核 `Image` SHA256：

  ```text
  ea8c7b2c39030ca94a6bd75bfd41f3db7ef9ff4170da4a4835453399e5abf76f
  ```

- 以下 UFS 依赖已内建：

  ```text
  CONFIG_SCSI_UFSHCD=y
  CONFIG_SCSI_UFS_QCOM=y
  CONFIG_PHY_QCOM_QMP=y
  CONFIG_PHY_QCOM_QMP_UFS=y
  ```

## 3. 安全检查

所有破坏性操作前执行：

```bash
findmnt -no SOURCE /
lsblk -o NAME,PATH,SIZE,MODEL,FSTYPE,LABEL,UUID,PARTUUID,MOUNTPOINTS
```

预期 USB root 为 `/dev/sda2`，内部目标为 `/dev/sdb`。如果设备编号不同，停止操作并
重新确认。本文档中的格式化命令只允许用于 `/dev/sdb1` 和 `/dev/sdb2`。

## 4. 测试矩阵

| 编号 | bootloader 来源 | 内核来源 | rootfs | initramfs | 目的 |
| --- | --- | --- | --- | --- | --- |
| A | USB ESP | USB | USB | 使用 | 已知可启动基线 |
| B | 内部 ESP | 内部 ext4 | 内部 | 使用 | 当前失败路径 |
| C | 内部 ESP | 内部 ext4 | 内部 | 不使用 | 判断 initramfs 是否阻塞 UFS root |
| D | USB ESP | USB | 内部 | 使用 | 绕过内部 ESP/GRUB，测试内部 root |
| E | USB ESP | USB | 内部 | 不使用 | 同时绕过内部 bootloader 和 initramfs |

测试顺序为 A、C、D、E。B 已知失败，不需要重复执行，除非启动文件发生变化。

## 5. 测试 A：USB 基线

保持 USB 插入并启动 USB Debian。进入系统后执行：

```bash
findmnt -no SOURCE /
uname -a
sha256sum /boot/Image
systemctl --failed
journalctl -b -k --no-pager | grep -E 'ufshcd|ufshc|\[sdb\]| sdb:'
```

通过条件：

- root 为 `/dev/sda2`。
- 内核为 `#13`。
- `Image` SHA256 与基线一致。
- 没有 failed system unit。
- 日志中内部 UFS 和 `sdb1 sdb2` 能在启动早期出现。

## 6. 测试 C：内部 GRUB 无 initramfs

从 USB 启动后挂载内部 root：

```bash
sudo mkdir -p /mnt/internal-root
sudo mount /dev/sdb2 /mnt/internal-root
sudo cp -a /mnt/internal-root/boot/grub/grub.cfg \
  /mnt/internal-root/boot/grub/grub.cfg.before-no-initrd
```

读取内部 root UUID：

```bash
sudo blkid -p /dev/sdb2
```

在 `/mnt/internal-root/boot/grub/grub.cfg` 中保留原启动项，并新增默认测试项：

```text
set default=0
set timeout=5

search --no-floppy --fs-uuid --set=root INTERNAL_ROOT_UUID

menuentry "Planck internal root without initramfs" {
    linux /boot/Image root=UUID=INTERNAL_ROOT_UUID rw rootwait console=tty0 console=ttyMSM0,115200n8 loglevel=7 ignore_loglevel systemd.unit=multi-user.target systemd.log_target=console
    devicetree /boot/sdm850-huawei-matebook-e-2019.dtb
}
```

将 `INTERNAL_ROOT_UUID` 替换为实际 UUID。不要添加 `initrd` 行，也不要使用
`oops=panic`。保存后执行：

```bash
sudo grub-script-check /mnt/internal-root/boot/grub/grub.cfg
sudo sync
sudo umount /mnt/internal-root
```

关机、拔掉 USB，再从内部 UFS 启动。

通过条件：出现文本登录界面，或网络上线且能 SSH。通过说明 initramfs 是主要故障点。

## 7. 测试 D：USB bootloader 加载内部 root

从 USB 启动后读取内部 UUID：

```bash
INTERNAL_UUID=$(sudo blkid -p -s UUID -o value /dev/sdb2)
printf '%s\n' "$INTERNAL_UUID"
```

在 USB ESP 新建 `/efi/loader/entries/planck-internal-root.conf`：

```text
title Planck internal root via USB kernel
linux /EFI/Linux/Image
initrd /EFI/Linux/initrd.img-6.18.2-planck-g6edfac5e9b1c-dirty
devicetree /EFI/Linux/sdm850-huawei-matebook-e-2019.dtb
options root=UUID=INTERNAL_ROOT_UUID rw rootwait console=tty0 console=ttyMSM0,115200n8 loglevel=7 ignore_loglevel systemd.unit=multi-user.target systemd.log_target=console
```

替换 UUID 后重启，保持 USB 插入，在 systemd-boot 中选择该测试项。

通过条件：实际 root 为内部 UFS：

```bash
findmnt -no SOURCE /
```

插入 USB 时通常应显示 `/dev/sdb2`。通过说明内部 rootfs 和 initramfs 可用，故障位于
内部 ESP、GRUB 或固件读取路径。

## 8. 测试 E：USB bootloader、内部 root、无 initramfs

复制测试 D 的 entry，删除 `initrd` 行，名称改为：

```text
title Planck internal root via USB without initramfs
```

其余参数保持一致。通过说明内核可直接挂载内部 UFS，而 initramfs 路径存在问题。

## 9. 结果判定

| 结果 | 判定 | 后续动作 |
| --- | --- | --- |
| C 通过 | 内部 bootloader 正常，initramfs 阻塞 root | 重建最小 initramfs，显式加入 UFS 依赖 |
| D 通过、C 失败 | 内部 ESP 或 GRUB 路径异常 | 优先使用 UKI，减少 ESP 上的独立加载文件 |
| E 通过、C/D 失败 | initramfs 和内部 bootloader 均需检查 | 使用 USB 加载无 initramfs 内核继续缩小范围 |
| C/D/E 全失败 | 内核未能从内部 UFS 挂载 root | 检查 UFS 初始化时序、root UUID 和内核日志 |
| 系统上线但屏幕黑 | root 和用户空间正常，属于 DRM/GDM 问题 | 通过 SSH 检查 GDM、Mutter 和 DRM 日志 |

## 10. 日志采集

测试失败后立即从 USB 启动，不要再次格式化内部盘。采集：

```bash
sudo find /sys/fs/pstore -maxdepth 1 -type f -print
sudo journalctl -b -k --no-pager > /tmp/usb-boot-kernel.log

sudo mkdir -p /mnt/internal-root
sudo mount -o ro /dev/sdb2 /mnt/internal-root
sudo journalctl --directory=/mnt/internal-root/var/log/journal \
  --list-boots --no-pager
sudo journalctl --directory=/mnt/internal-root/var/log/journal \
  -b -1 --no-pager > /tmp/internal-previous-boot.log
sudo umount /mnt/internal-root
```

如果内部 journal 为空，说明失败发生在 root 挂载之前。此时重点保存 pstore、启动项和
initramfs 内容：

```bash
lsinitramfs /boot/initrd.img-$(cat /boot/kernel.release) | \
  grep -E 'ufs|qmp|pinctrl|scsi'
```

## 11. 回滚

USB 上的已知可启动内核备份：

```text
/boot/Image.known-good
/efi/EFI/Linux/Image.known-good
```

恢复命令：

```bash
sudo cp -a /boot/Image.known-good /boot/Image
sudo cp -a /efi/EFI/Linux/Image.known-good /efi/EFI/Linux/Image
sudo sync
```

内部 GRUB 配置可从以下备份恢复：

```text
/boot/grub/grub.cfg.before-no-initrd
```

任何测试失败后都应先恢复可启动 USB，再继续修改内部 UFS。

## 12. 根因与修复记录（2026-08）

### 结论

问题已定位并修复：initramfs 缺少 `qcom-pdc` 模块，形成 PDC → pinctrl → UFS →
rootfs 环形依赖，内部 root 永远无法挂载。修复后测试矩阵 B（内部 ESP → 内部
rootfs）已通过，内部 UFS 可直接启动到图形界面。

### 根因

SDM845 的 TLMM pinctrl 节点带 `wakeup-parent = <&pdc_intc>`，探测时若 PDC
irqdomain 未注册会返回 `-EPROBE_DEFER`（`drivers/pinctrl/qcom/pinctrl-msm.c`）。
`qcom-pdc` 是模块（`CONFIG_QCOM_PDC=m`），且不在 initramfs 中，只能等 rootfs
挂载后由 systemd 加载。当 root 位于 UFS 时形成循环：

```text
initramfs 等待 UFS root
  └─ ufshcd 探测被延迟（supplier 3400000.pinctrl not ready）
      └─ pinctrl 探测被延迟（PDC irqdomain 未注册）
          └─ qcom-pdc 是模块，需要 rootfs 才能加载
```

USB 启动不受影响：root 在 USB 上，systemd 先启动并加载 `qcom-pdc`，UFS 直到
开机约 29.5 s 才出现（`scsi host1: ufshcd`），因此从 USB 启动时无法复现。

### 日志特征

- 内部 rootfs `var/log/journal` 为空 → 失败发生在 root 挂载之前。
- `dmesg` 特征：

  ```text
  platform 1d84000.ufshc: deferred probe pending: platform: supplier 3400000.pinctrl not ready
  platform 3400000.pinctrl: deferred probe pending: (reason unknown)
  ```

- UFS 出现时间：修复前约 29.5 s，修复后约 2.6 s。

### 修复

`services/initramfs-tools/hooks/planck-pdc` 通过 `manual_add_modules` 将
`qcom-pdc` 和 `reset_qcom_pdc` 打入 initramfs（`install-overlay.sh` 已注册该
hook），构建期自动生效。对已部署系统手工修复：

```bash
# 在设备上（arm64 原生，无需 QEMU）
sudo mount /dev/sdb2 /mnt/r2
printf '\nqcom-pdc\nreset_qcom_pdc\n' >> /mnt/r2/etc/initramfs-tools/modules
for d in proc sys dev; do sudo mount --bind /$d /mnt/r2/$d; done
sudo chroot /mnt/r2 update-initramfs -c -k "$(cat /mnt/r2/boot/kernel.release)"
for d in proc sys dev; do sudo umount /mnt/r2/$d; done
sudo mount /dev/sdb1 /mnt/e2
sudo cp /mnt/r2/boot/initrd.img-* /mnt/e2/EFI/Linux/
sudo umount /mnt/e2 /mnt/r2
```

### 验证结果

- UFS：`scsi host0: ufshcd` @ 2.8 s。
- 启动到图形界面约 46 s（固件 6.9 + loader 2.4 + 内核 8.6 + 用户空间 28.3）。
- `systemctl --failed`：0 个失败单元。

### 附带发现

- 本机固件未声明 `SetVariable` 运行时支持，内核将 efivarfs 强制只读，无法从
  Linux 创建或清理 UEFI NVRAM 启动项。启动依赖固件自动创建的启动项或
  fallback 路径 `\EFI\BOOT\BOOTAA64.EFI`（内部 ESP 已就位）。
- systemd-boot `loader.conf` 的 `timeout` 建议保持 ≥ 3 s（设备上已设为 5），
  便于首启观察启动项。
