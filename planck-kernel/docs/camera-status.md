# Planck 摄像头状态速查(2026-08-24)

## 硬件与链路

| | 前摄 | 后摄 |
|---|---|---|
| Sensor | GalaxyCore GC5025 | Samsung S5K3L6XX |
| i2c | 17-0036 | 16-0010 |
| 链路 | csiphy1 → csid1 → vfe1_rdi0(video4) | csiphy0 → csid0 → vfe0_rdi0(video0) |
| Bayer | **SRGGB10(RGGB)** | **SGRBG8(GRBG)** |
| MCLK | 24 MHz | 24 MHz |
| link | 720 MHz(DTS) | 600 MHz |

> cam 编号不稳定:重启后前后摄的 cam -c 编号可能互换,测试前先 `cam --list`。

## 当前状态(2026-08-24 下午)

| 项目 | 状态 |
|---|---|
| 后摄出帧 | ✅ 19.1fps 稳定,600MHz link |
| 后摄颜色 | ✅ color bar 全对(白黄青绿品红红蓝黑),Bayer 正确 |
| 后摄开关流 | ✅ 5 次循环 8/8 帧;watchdog 0 误报 |
| 后摄卡死(watchdog) | ✅ 3s 无帧自动中止,不再永久阻塞 |
| pipewire 停止卡死 | ✅ 已修(stop 提前退出),5 次开关验证通过 |
| 切换红蓝 | ❌ 用户态问题:前后摄 Bayer 不同(RGGB vs GRBG),demosaic 残留假设 |
| 关闭后重开未响应 | ⚠️ 已修复内核侧,用户最新反馈待重测 |
| 撕裂 | ⚠️ 待查(可能软 demosaic 跟不上 19fps 全分辨率) |
| 前摄出帧 | ❌ 有 MCLK 时钟信号但 data lane 无数据,从未出帧 |
| GNOME 相机 | ⚠️ 后摄可用,切换/重开有上述问题 |

## 补丁清单(patches/,CNB 已推送)

| 补丁 | 内容 |
|---|---|
| 0001 | MateBook E 2019 基础支持(EC/触屏/相机 dts) |
| 0002 | 相机 720MHz + Windows 寄存器调试 |
| 0003 | s5k3l6xx 亮度默认值 |
| 0004 | gc5025 B0 MIPI 修复 |
| 0005 | camss csid1 前摄路由 |
| 0006 | camss 调试 settle |
| 0007 | 传感器 power cycle + 720MHz |
| 0008 | gc5025 Windows init 表 |
| 0009 | **s5k3l6xx Windows/upstream 寄存器表**(crop 8,8-4215,3127,hts/vts,op_pll 0x64→600MHz,common_regs) |
| 0010 | **camss frame watchdog + stop 永不提前退出**(3s 无帧中止,vb2_queue_error) |

CNB 提交:245ec54(0004-0008) → f143995(0009-0010) → 822596e(文档19章) → a181f8d(0010 stop修复) → fe3d49d(文档)

## 关键文件

- 驱动:src/drivers/media/i2c/s5k3l6xx.c、gc5025.c
- camss:src/drivers/media/platform/qcom/camss/(camss-video.c watchdog/stop、camss-vfe-17x.c jiffies)
- DTS:src/arch/arm64/boot/dts/qcom/sdm850-huawei-matebook-e-2019.dts
- Windows 固件:/home/siem/FileRepository/qccamrearsensor850.inf_arm64_23e1e37a845d53c1/(s5k3l6sensor.bin 等)
- 详细调试日志:docs/camera-debug-log.md(1-20 章)

## 下一步

1. [推荐] DTS 禁用前摄 gc5025,验证后摄单摄体验(红蓝/未响应是否消失)
2. 前摄 STANDBY 引脚(gpio13)定位/控制
3. 撕裂问题:禁用前摄后复测,必要时查 VFE 行同步
4. 后摄 s5k3l6xx 驱动可选补充:0x0101 mirror 与 Windows bin 对比(Windows 未设 mirror)

## 参考

- gaokun(华为 MateBook E Go / SC8280XP):https://github.com/right-0903/linux-gaokun
  → 平台不同、传感器不同、其后摄 S5K3L6XX 也未解决,不能照搬;仅借鉴"禁用调不好的传感器"思路
- Librem 5 S5K3L6 驱动 upstream 补丁(2026-06):patchew.org 20260626000715.1111803
