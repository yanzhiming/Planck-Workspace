# MateBook E 2019 摄像头调试记录

## 1. 文档目的

记录 Huawei MateBook E 2019（SDM850）在 Planck Debian/Linux 下的前、后摄像头调试过程，避免重复测试，并为后续驱动、设备树和图像处理工作提供依据。

最后更新：2026-08-23（Asia/Shanghai）

## 2. 项目及测试环境

- 工作区：`/home/siem/Planck-Workspace`（原 `/home/siem/文档/Projects/planck-workspace`）
- 内核源码：`planck-kernel/src`（独立 git 仓库，位于 Planck-Workspace 内）
- 远程测试设备：`10.0.0.142`（原 10.0.0.118）
- 用户：`planck`（已加入 `video` 组，否则 /dev/media* 权限拒绝）
- 运行内核：`6.18.2-planck-dirty`（2026-08-22 CNB 构建，v0.1.1）
- Media Controller：`/dev/media0`
- 前摄传感器：GalaxyCore GC5025，I²C 地址 `17-0036`（i2c-17）
- 后摄传感器：Samsung S5K3L6
- 前摄驱动：`drivers/media/i2c/gc5025.c`
- 前摄模块路径：`/lib/modules/6.18.2-planck-dirty/kernel/drivers/media/i2c/gc5025.ko`

> **重要：新内核（6.18.2-planck-dirty）的 video 节点编号与旧内核不同！**
>
> - `/dev/video0` = `msm_vfe0_video0`（前/后摄正确 RAW 输出节点）
> - `/dev/video2` = `msm_vfe0_video2`（旧文档误认为 video2 是 VFE0 video0）
>
> 使用 `/dev/video2` 会导致 STREAMON 返回 `-EPIPE`（video_check_format 取不到匹配格式）。

参考资料：

- `/home/siem/文档/Projects/MT6735&37_GC5025_Driver_20170512`
- `/home/siem/文档/Projects/matebooke2019/FileRepository`
- Windows 前摄驱动包：`qccamfrontsensor850.inf_arm64_33c1d135841ceed3`（`gc5025sensor.bin` 解码见 `gc5025-windows-decode.md`）

参考资料：

- `/home/siem/文档/Projects/MT6735&37_GC5025_Driver_20170512`
- `/home/siem/文档/Projects/matebooke2019/FileRepository`
- Windows 前摄驱动包：`qccamfrontsensor850.inf_arm64_33c1d135841ceed3`

## 3. 后摄状态

后摄已经能够采集图像，测试照片中可以辨认实际画面，但颜色不正确。

当前判断：

- 传感器、MIPI 链路和 RAW 数据采集基本可用。
- 颜色异常更可能与 Bayer 排列、RAW 解码参数、白平衡或 ISP 缺失有关。
- 后摄问题暂时搁置，优先处理完全无帧的前摄。

**2026-08-23 复测确认后摄在新内核下仍然出帧**（camss/PHY/VFE 全链路正常，问题特定于前摄 GC5025）：

```bash
media-ctl -d /dev/media0 -r
media-ctl -d /dev/media0 -l "msm_csiphy0:1 -> msm_csid0:0 [1]"
media-ctl -d /dev/media0 -l "msm_csid0:1 -> msm_vfe0_rdi0:0 [1]"
# s5k3l6xx 全部相关 pad 设 SGRBG8_1X8/2104x1560
timeout 8 v4l2-ctl -d /dev/video0 --set-fmt-video=width=2104,height=1560,pixelformat=GRBG \
  --stream-mmap=4 --stream-count=1 --stream-to=/tmp/rear.raw
# → 3294720 字节 = 2112(bytesperline 对齐) × 1560，出帧成功
```

## 4. 前摄拓扑及正确采集节点

已确认 `/dev/video0` 不是 CAMSS RAW 输出节点，它只提供 NV12/Q08C 等格式，不能用于当前 GC5025 RAW10 采集。

相关节点：

- VFE0 video0：`/dev/video2`
- VFE1 video0：`/dev/video6`

当前主要测试链路：

```text
gc5025 17-0036
  -> msm_csiphy1
  -> msm_csid0
  -> msm_vfe0_rdi0
  -> /dev/video2
```

链路格式统一设置为：

```text
SRGGB10_1X10/2592x1944
```

视频节点格式：

```text
width=2592,height=1944,pixelformat=pRAA
```

## 5. 标准前摄采集步骤

```bash
media-ctl -d /dev/media0 -r

media-ctl -d /dev/media0 \
  -l '"msm_csiphy1":1 -> "msm_csid0":0 [1]'

media-ctl -d /dev/media0 \
  -l '"msm_csid0":1 -> "msm_vfe0_rdi0":0 [1]'

media-ctl -d /dev/media0 \
  -V '"gc5025 17-0036":0 [fmt:SRGGB10_1X10/2592x1944]'
media-ctl -d /dev/media0 \
  -V '"msm_csiphy1":0 [fmt:SRGGB10_1X10/2592x1944]'
media-ctl -d /dev/media0 \
  -V '"msm_csiphy1":1 [fmt:SRGGB10_1X10/2592x1944]'
media-ctl -d /dev/media0 \
  -V '"msm_csid0":0 [fmt:SRGGB10_1X10/2592x1944]'
media-ctl -d /dev/media0 \
  -V '"msm_csid0":1 [fmt:SRGGB10_1X10/2592x1944]'
media-ctl -d /dev/media0 \
  -V '"msm_vfe0_rdi0":0 [fmt:SRGGB10_1X10/2592x1944]'
media-ctl -d /dev/media0 \
  -V '"msm_vfe0_rdi0":1 [fmt:SRGGB10_1X10/2592x1944]'

timeout 8 v4l2-ctl -d /dev/video2 \
  --set-fmt-video=width=2592,height=1944,pixelformat=pRAA \
  --stream-mmap=4 \
  --stream-count=1 \
  --stream-to=/tmp/planck-front.raw
```

当前结果：输出文件为 0 字节，采集等待超时。

## 6. 已确认的硬件和驱动状态

### 6.1 传感器通信

- GC5025 能通过 I²C 正常识别。
- `.s_stream()` 已确认被调用。
- 初始化后的多个寄存器可以正确回读。
- 已观察到的回读值：
  - Page 0 `0xf8 = 0x11`
  - Page 0 `0xfa = 0xa0`
  - Page 0 exposure high `0x03 = 0x07`
  - Page 3 `0x03 = 0x8e`
  - Page 3 `0x06 = 0x80`
  - Page 3 `0x21 = 0x10`
- 对 Page 0 `0x3f` 写入 `0x91` 后回读为 `0x00`。该寄存器可能不可正常回读，也可能表示流没有真正启动，尚不能单凭这一项定论。

### 6.2 时钟

采集过程中以下时钟均已启用：

- `cam_cc_mclk1_clk`：24 MHz
- `cam_cc_csiphy1_clk`：384 MHz
- `cam_cc_csi1phytimer_clk`：240 MHz
- `cam_cc_ife_0_csid_clk`：384 MHz
- `cam_cc_ife_0_clk`：320 MHz

因此目前没有发现 MCLK 或 CAMSS 主时钟未开启的问题。

### 6.3 CAMSS 中断

一次受控采集前后：

```text
CSIPHY1: 0   -> 0
CSID0:   17  -> 18
VFE0:    106 -> 108
```

CSID0 增加的 1 次中断对应启动/复位流程，VFE0 的少量中断也属于初始化过程；没有出现持续的逐帧中断。

当前结论：没有图像帧进入 VFE。问题位于 GC5025 MIPI 输出、物理链路或 CSIPHY/CSID 接收配置一侧，而不是用户态保存文件的环节。

## 7. 已执行实验

### 7.1 Link frequency

驱动初始化表注释称每 lane 数据率为 656 Mbps，对应 link frequency 约 328 MHz；设备树和驱动当前填写 432 MHz。

已经使用正确构建出的模块测试 328 MHz，结果仍为 0 字节，寄存器回读和原来一致。测试后已恢复原配置。

结论：432/328 MHz 不一致值得后续修正，但不是当前完全无帧问题的唯一原因。

### 7.2 `0x8b` 寄存器

Windows 初始化地址序列中发现 `0x8b`，Linux 当前初始化表没有该寄存器。已单独加入：

```text
Page 0, 0x8b = 0x00
```

结果：仍然没有帧，输出文件为 0 字节；该临时改动已撤销。

### 7.3 Media pipeline

- 已分别检查 VFE0/VFE1 相关节点。
- 已确认 `/dev/video2` 才是当前链路的正确 RAW 节点。
- 使用正确节点和完整 pad 格式配置后仍无帧。

因此早期使用 `/dev/video0` 的测试无效，但更正节点后仍能复现前摄底层问题。

## 8. Windows 驱动资料分析

Windows 文件仓库中存在 MateBook E 2019 原厂 Qualcomm 摄像头驱动资料。

已确认：

- `gc5025sensor.bin` 与 `com.qti.sensormodule.liteon_gc5025.bin` 内容一致。
- 驱动包可以根据 EEPROM 信息区分 Liteon 与 GinKang 模组。
- 二进制属于 Qualcomm CamX/Chromatix 结构，包含初始化寄存器、延时、上电配置、lane 配置、settle time 和 data rate 等字段。
- Windows 初始化中使用 `0xfe = 0x00`、`0x3f = 0x91` 启动数据流，与 Linux 的基本启动方式一致。
- Windows 侧也使用 24 MHz MCLK。
- 已定位到 `laneAssign`、`powerSetting`、`registerData`、`delayUs` 等结构名称，但尚未完整解析相应数值。

注意：通用 MT6735/MT6737 GC5025 驱动有助于解释寄存器，但 MateBook E 使用 Qualcomm SDM850，平台专属的电源和 CSI PHY 配置应优先以 Windows 原厂二进制为依据。

## 9. 设备树检查

设备树文件：

```text
arch/arm64/boot/dts/qcom/sdm850-huawei-matebook-e-2019.dts
```

前摄当前配置：

```dts
csiphy1_in: endpoint {
    data-lanes = <0 1>;
    remote-endpoint = <&gc5025_out>;
};

gc5025_out: endpoint {
    remote-endpoint = <&csiphy1_in>;
    data-lanes = <1 2>;
    link-frequencies = /bits/ 64 <432000000>;
};
```

后摄采用相同的 CAMSS 端零基编号与传感器端一基编号写法，并已经能够输出图像，因此尚无直接证据表明前摄的 `data-lanes` 写法错误。

前摄电源和复位资源：

- MCLK1：24 MHz
- RESET：TLMM GPIO 9，低有效
- AVDD：2.8 V
- DVDD：1.2 V
- DOVDD：1.8 V

## 10. 构建注意事项

外部模块构建命令：

```bash
make -C planck-workspace/planck-kernel/src \
  O=/home/siem/文档/Projects/planck-workspace/planck-kernel/build/kernel \
  ARCH=arm64 \
  CROSS_COMPILE=aarch64-linux-gnu- \
  M=drivers/media/i2c \
  gc5025.ko -j4
```

关键注意：虽然指定了 `O=.../build/kernel`，该外部模块实际输出在：

```text
planck-workspace/planck-kernel/src/drivers/media/i2c/gc5025.ko
```

不要再复制以下旧位置的模块：

```text
planck-workspace/planck-kernel/build/kernel/drivers/media/i2c/gc5025.ko
```

此前部分实验因复制了旧构建产物而无效，后续列为“正确构建测试”的实验均已使用源码目录内的新模块重新验证。

## 11. 当前恢复状态

- 本轮添加的 `0x8b` 和寄存器日志临时改动已经撤销。
- 工作区中的 `gc5025.c` 已与外层项目副本一致。
- `gc5025.c` 相对其 Git 仓库基线原本仍显示为已修改；不要误认为当前文件是上游原始版本，也不要覆盖用户已有修改。
- 远端已恢复此前备份的模块：

```text
SHA256: 87fbe8aa400e11147cdb56e8bb56253f01951d1d656ea0a3f3ac4a7b32b9bd29
```

## 12. 当前结论

已经排除或基本排除：

- 错误的视频节点是唯一原因。
- Media Controller 链路未建立。
- RAW10 分辨率或 pad 格式未统一。
- MCLK 未输出。
- CSIPHY/CSID/VFE 时钟未开启。
- `.s_stream()` 没有调用。
- 单纯把 link frequency 从 432 MHz 改为 328 MHz即可解决。
- 单独增加 Page 0 `0x8b = 0x00` 即可解决。

目前最可能的方向：

1. Windows 二进制中的初始化表与 Linux 初始化表仍有关键差异。
2. Windows 平台专属上电、复位或延时顺序尚未完整复现。
3. 前摄专属 CSI lane assignment、polarity、settle time 或 data rate 与当前设备树/驱动不一致。
4. 设备实际模组供应商可能不同，需要结合 EEPROM 判断 Liteon/GinKang，并选用对应参数。

## 13. 后续计划

1. 编写或完善 CamX 二进制解析工具，提取 `gc5025sensor.bin` 中的：
   - 完整 init/stream-on/stream-off 寄存器表
   - 每项 `delayUs`
   - power-up/power-down 顺序
   - `laneAssign` 与 lane mask
   - settle time
   - CSI data rate
2. 将提取结果与 `gc5025_global_regs` 做逐项差异表。
3. 优先进行一次只改变一个变量的测试，保留模块哈希和采集结果。
4. 如传感器仍无 CSI 输出，增加 CAMSS CSID/CSIPHY 中断状态日志，区分无物理信号、LP/HS 切换失败和 CSI-2 包错误。
5. 前摄出帧后，再统一处理前后摄 Bayer 排列、颜色校正和用户态预览。

## 14. 实验记录模板

后续每次测试追加以下内容：

```text
日期/时间：
测试目标：
源码改动：
模块 SHA256：
设备树改动：
采集命令：
输出文件及大小：
IRQ 前后变化：
dmesg 关键输出：
结果：
是否恢复：
结论：
```

## 15. Windows `gc5025sensor.bin` 完整解码（2026-07-20）

已经确认该文件使用固定 64 字节 schema 记录；每条记录末尾保存相对实际数据区 `0x8ad4` 的偏移。基于该结构已编写可重复运行的解码器：

```text
planck-kernel/scripts/decode-gc5025-qti-bin.py
```

生成文件：

- `docs/gc5025-windows-decode.md`：完整解码及 Linux 差异表
- `docs/gc5025-windows-registers.csv`：113 条 init、123 条 mode 和 stream-on/off 完整寄存器

已解码 CSI 参数：

- `laneAssign`：字段长度为 0，未显式配置，Windows 使用默认 lane mapping
- lane count：2
- D-PHY（`is3Phase=0`）
- settle time：96 ns
- output pixel clock：288 MHz
- line length：4800
- frame length：2000
- frame rate：30 fps
- RAW10

根据 Qualcomm 对 `outputPixelClock` 的定义，推导总数据率为 2.88 Gbit/s、每 lane 1.44 Gbit/s，对应 D-PHY link frequency 720 MHz。该数据率是根据已解码字段推导，而不是二进制内的独立 `dataRate` 字段。

Windows 上电顺序：

```text
VIO(0) -> VANA(0) -> VDIG(0) -> MCLK(24 MHz)
-> STANDBY(0) -> RESET(0) -> STANDBY(1) -> RESET(1)
```

所有步骤的 `delayMs` 都是 0。下电顺序为：

```text
STANDBY(0) -> RESET(0) -> MCLK(0) -> VDIG(0) -> VANA(0) -> VIO(0)
```

重要发现：Windows 明确控制两个不同的 GPIO 类型 `STANDBY` 和 `RESET`，Linux 设备树/驱动目前只控制一个 `reset-gpios`。即使 I²C 可以读取，缺少 STANDBY/PWDN 控制仍可能使 MIPI 输出级未进入工作状态。

Windows mode 表与 Linux `gc5025_global_regs` 有 36 个 page/register 最终值差异。最重要的差异包括：

- Windows 使用 no-double-reset 参数：`1c=2c, 2f=4d, 38=04, 39=02, 3c=08, 3d=0f, d3=c4, 43=08, 1d=00`
- Linux 使用 double-reset 参数：`1c=1c, 2f=4a, 38=02, 39=00, 3c=02, 3d=02, d3=cc, 43=03, 1d=13`
- Windows Page 0 `0x8b=0x39`，Linux 缺失；此前只测试过错误的猜测值 `0x00`
- Windows Page 1 `0x88=0x00`，Linux 为 `0xf7`
- Windows Page 3 `0x02=0x05`，Linux 为 `0x03`
- Windows 额外设置 Page 3 `0x12=0xa8, 0x13=0x0c`
- Windows 写入完整输出窗口 `0x93, 0x95..0x98`，Linux 缺失
- 多个模拟、增益和时序寄存器也不同，不能再用单寄存器实验代表原厂配置

Windows 流控制已确认：

```text
stream-on:  FE=00, 3F=91
stream-off: FE=00, 3F=00
```

下一次有意义的实验应整体应用 Windows 的 123 条 mode 表，并补齐独立 STANDBY GPIO；不应继续随机枚举 `0x8b`。

## 16. Windows 完整 mode 表与 720 MHz 实验（2026-07-20）

实验模块：

```text
SHA256: 88699df437138af8bbdefdbccf85c57e67e75a2aa3b7827ceeeb1002fd7efe49
```

本次严格应用 Windows 123 条 `mode-2592x1944` 表，逐 page/register 校验差异为 0，同时设置：

```text
link frequency = 720000000 Hz
pixel rate     = 288000000 pixel/s
```

由于 720 MHz 在原宏中执行 `720000000 * 2 * 2` 会产生 32 位整数溢出，实验模块临时将 link frequency 常量改为 `720000000LL`，构建后无警告。

采集结果：

```text
/tmp/front-windows-full.raw = 0 bytes
CSIPHY1 IRQ: 0   -> 0
CSID0 IRQ:   18  -> 19
VFE0 IRQ:    108 -> 110
```

仍然只有 CSID 复位和 VFE 初始化中断，没有 CSI-2 数据事件，与原配置表现完全一致。

结论：完整 Windows 寄存器表加正确推导速率仍不足以使前摄输出。寄存器/速率不是唯一根因，Windows 上电序列中的独立 `STANDBY` 控制成为首要待查项。

实验后已经恢复：

- 远端模块恢复为 `87fbe8aa400e11147cdb56e8bb56253f01951d1d656ea0a3f3ac4a7b32b9bd29`
- 本地 `gc5025.c` 与实验前副本一致
- 解码报告重新生成，继续反映 Windows 与日常 Linux 配置的真实差异

补充检查：驱动打印的 `GC5025 double reset on` 来自芯片标志寄存器 `0x26/0x27` 的探测结果。完整 Windows 表实验期间，stream-on 前没有代码再次写回 double-reset 参数，只有曝光控件可能按 `DR_State` 更新 `0xd9`，所以本次完整 mode 表实验仍然有效。

## 17. 前后摄 Windows 上电序列对照（2026-07-20）

为了判断前摄 `STANDBY` 是否确实代表 Linux 缺少的独立 GPIO，同样解码了已经可以出图的后摄 `s5k3l6sensor.bin`。

后摄 Windows power-up 同样包含：

```text
STANDBY=0 -> STANDBY=1 -> RESET=0 -> RESET=1
```

但 Linux 后摄设备树也只声明 `rstn-gpios = <&tlmm 23 GPIO_ACTIVE_LOW>`，没有独立 standby GPIO，后摄仍然可以采集图像。

因此修正判断：

- `STANDBY` 可能是 Qualcomm 通用 sensor XML 模板项。
- 它也可能在 Windows 平台层未映射、与 RESET 复用，或对具体模组无实际作用。
- 在没有 ACPI GPIO resource 映射证据前，不应猜测并翻转任意 GPIO。
- 前摄完整 Windows 表仍无任何 CSI 数据事件，下一优先级应是 CSIPHY 实例、lane mask/order/polarity 和实际硬件路由，而不是直接添加未知 standby GPIO。

## 18. Qualcomm Reference Drivers / Yoga C630 对照（2026-07-20）

参考 WOA-Project 的 Yoga C630 SDM850 驱动包，下载并解包了 `qccamplatform850.cab`、`qccammipicsi850.cab` 和 `qccamfrontsensor850.cab`（版本 200.0.19.0）。平台 INF 将 Camera Platform 设备绑定到 `ACPI\\QCOM026F`，前摄传感器驱动绑定到 `ACPI\\QCOM024A`；摄像头平台资源并不由 sensor INF 静态声明，而是通过 ACPI 配置由平台驱动读取。平台二进制明确包含 `ACPI GPIO ioctl`、CCI、MIPI CSI PHY、电源管理和 `CameraMipiCsiPowerOn/Open` 路径。

这说明 Windows 的 lane、PHY、GPIO 和电源资源很可能来自 MateBook 自己的 ACPI/固件资源，而不是 `gc5025sensor.bin` 单独决定。Yoga C630 前摄传感器型号不同（IMX258/OV5670），不能直接移植寄存器，但其平台分层结构支持当前判断：Linux 设备树若 CSIPHY 实例、lane 顺序/极性或 ACPI 等价资源映射不对，传感器 I2C 可正常探测，仍会完全没有 CSI 数据事件。

下一步应优先取得 MateBook 的 ACPI Camera Device/资源描述，或在 CAMSS CSIPHY stream-on 路径打印实际 lane mask、PHY 实例、link frequency 和 settle count，与后摄成功路径逐项对照；不再继续盲改 GC5025 寄存器。

## 19. MIPI CSI 平台包进一步确认（2026-07-20）

解包 Yoga C630 `qccammipicsi850.cab` 后，MIPI 驱动字符串显示它通过 ACPI 解析 `Component`、`Pstate_set`、`Pstate` 和 `Resource Name`，再建立 `PhyIndex`、PHY 基地址及中断；启动时还读取 `CSIPHY_CMN_CSI_COMMON_STATUS[n]`。因此 Windows 侧的 PHY 选择、时钟/电源状态和资源地址均来自 ACPI 平台配置，不能从 sensor bin 推导。

当前 MateBook DTS 中前摄 sensor endpoint 使用 `data-lanes = <1 2>`，CSIPHY1 输入端使用 `<0 1>`；后摄也采用同样的 sensor/receiver 编号转换，但后摄能出图。下一次实机调试应在 `csiphy_stream_on()` 和 `lanes_enable()` 打印前后摄最终 PHY index、lane mask、link frequency、settle count 及 common-status，而不是继续扩大 GC5025 寄存器试验范围。

已加入最小调试输出到 `camss-csiphy-3ph-1-0.c`，记录 `phy_cfg`、`num_data`、`lane_mask`、`link_freq`、`timer_clk` 和 `settle`，并成功交叉编译目标对象。该改动只增加日志，不改变寄存器写入或采集流程。
## 11. 2026-08-23 调试进展（10.0.0.142 / 6.18.2-planck-dirty）

### 11.1 当天完成的工作

1. **修正 video 节点编号**：新内核 /dev/video0 才是 msm_vfe0_video0，旧文档的 /dev/video2 是 vfe0_video2。使用正确节点后 STREAMON 的 -EPIPE（video_check_format）消失。
2. **STREAMON 阶段彻底打通**：media-ctl 必须设置链路全部 pad 的格式（gc5025/csiphy1/csid0/vfe0_rdi0 的 pad0+pad1），否则 v4l2_subdev_link_validate_default 因格式不一致返回 -EPIPE（camss-video.c 的 video_device_pipeline_alloc_start 失败）。配置完整后 STREAMON 成功，进入“等待帧超时”阶段。
3. **DTB 实际加载位置是 ESP 分区**：systemd-boot 从 /efi/EFI/Linux/sdm850-huawei-matebook-e-2019.dtb 加载 DTB，**不是 /boot/**。改 DTS 后必须同步替换 ESP 中的 DTB 并重启才生效（/proc/device-tree 验证）。
4. **link frequency 对齐 Windows 原厂 720 MHz**：gc5025sensor.bin 解码出 per-lane 1.44 Gbit/s（DDR 720 MHz，line_length 4800 × frame_length 2000 × 30fps × 10bit = 2.88 Gbit/s 吻合）。驱动 GC5025_LINK_FREQ_MHZ 与 DTS link-frequencies 均改为 720 MHz（含 ESP DTB）。camss 调试打印确认实际生效：3PH lanes_enable link_freq=720000000 timer=240000000 settle=15 lanes=2 lane_mask=0x83。
   - 注意：GC5025_PIXEL_RATE = 720000000 * 2ULL * 2 / 10（720M×4 会 int 溢出，必须 ULL）。
5. **寄存器表替换为 Windows 原厂表**：gc5025_global_regs 整体替换为 Windows mode-2592x1944 表（含 0x8b=0x39、0x91-0x98 MIPI 区、page3 0x02=0x05、0x12=0xa8/0x13=0x0c 等）。同时根据驱动检测 DR_State=true（“double reset on”，0x26&0x03≠1），把 9 个 doublereset 相关寄存器改回 doublereset 组（0x1c=0x1c、0x1d=0x13、0x2f=0x4a、0x38=0x02、0x39=0x00、0x3c=0x02、0x3d=0x02、0x43=0x03、0xd3=0xcc）。
6. **camss/gc5025 加调试打印并重编**（vermagic 对齐 6.18.2-planck-dirty）：
   - camss-video.c：s_stream 遍历打印（确认 vfe0_rdi0 → csid0 → csiphy1 → gc5025 全部 ret=0）；
   - camss-csiphy-3ph-1-0.c：lanes_enable 打印 link_freq/settle/lane_mask（sdm845 用 3ph，不是 2ph）；
   - camss-csid-4-7.c：CSID IRQ status 打印（sdm845 用 4-7，不是 4-1）；
   - gc5025.c：stream-on 后寄存器回读打印。
7. **传感器寄存器回读确认**（stream-on 后）：
   - 0x3f = 0x00：stream-on 命令写入 0x91 后回读 0x00（可能是 one-shot 命令寄存器，或流未真正启动，待定）；
   - 0x95=0x07、0x96=0x98、0x97=0x0a、0x98=0x20：Windows MIPI 配置全部写入生效；
   - 0x26=0x22：与 double reset on 检测一致。
8. **后摄对照测试确认链路正常**：s5k3l6xx（SGRBG8_1X8/2104x1560，pixelformat=GRBG）经 csiphy0→csid0→vfe0_rdi0→video0 成功出帧（3294720 字节）。结论：camss/PHY/VFE/中断全链路无问题，问题 100% 特定于 GC5025 的 MIPI 输出。

### 11.2 当前状态

- 前摄：STREAMON 成功，等待帧超时，/tmp/f.raw 0 字节；CSID 中断无帧/无错误（CSID IRQ status 打印从未出现）；sensor I²C 通信、寄存器表写入、时钟、电源均正常。
- 后摄：正常出帧（颜色问题未处理）。

### 11.3 下一步方向（按优先级）

1. **GC5025 STANDBY/PWDN 引脚**：Windows powerSetting 有 STANDBY 时序（VIO→VANA→VDIG→MCLK→STANDBY 0→RESET 0→STANDBY 1→RESET 1），Linux 驱动 pwdn_gpio 被注释、DTS 只有 reset-gpios（TLMM 9）。若硬件存在独立 PWDN 引脚且默认拉低，sensor 可能仅 I²C 存活而不出 MIPI。检查 TLMM 引脚表/原理图线索，DTS 加 pwdn-gpios 并补驱动时序。
2. **0x3f 语义确认**：对比后摄 s5k3l6xx 的 stream-on（0x0100 状态寄存器回读保持 0x01）；GC5025 0x3f 回读 0x00 需确认是 one-shot 命令寄存器还是写入被拒（可试写 0x3f=0x91 后延时 100ms 再读、或写 0x3f=0x01/0x00 对比）。
3. **MIPI 输出使能/时序寄存器排查**：GC5025 可能还有独立 MIPI 输出使能位（page3 0x90-0x98 之外），对照 Windows bin 的 registerData 与 Linux 表的差异逐项验证（已有对比表，剩 0x90-0x98 已补齐）。
4. **CSIPHY common-status 读取**：在 3ph csiphy_lanes_enable 后读 CSIPHY_CMN_CSI_COMMON_STATUS[n]，确认 PHY 是否检测到 clock lane HS 活动（区分 sensor 无输出 vs PHY 配置错误）。
5. **尝试 432 MHz 组合反向验证**：DTB 432 + 驱动 432 + Windows 表（disable-doublereset）再测一次，排除“720MHz 配置导致 sensor PLL 未锁定”的可能。

### 11.4 踩坑记录

- rmmod/modprobe qcom_camss 后 sensor 的 media link 丢失（gc5025 显示 0 link，media-ctl 格式设置 ENOENT），需重启恢复；后续测试避免 rmmod camss，直接重启。
- planck 不在 video 组时 /dev/media* 打开 EACCES（实际有 ACL user:planck:rw- 但 media-ctl 仍失败，加组后新 SSH 会话正常）。
- 内核模块交叉编译：make O=build/kernel ... LOCALVERSION= M=drivers/media/i2c 输出实际落在源码目录 drivers/media/i2c/gc5025.ko（不是 O 目录）；vermagic 需与设备一致（LOCALVERSION= 空字符串避免 “+” 后缀，CONFIG_LOCALVERSION="-planck-dirty"）。
- 修改 gc5025.c 注意：文件里有多个注释掉的 gc5025_global_regs 表，脚本替换必须用第三个匹配（真实定义），且反斜杠 n 转义在 python 脚本中易出错，建议直接用 edit 工具。
- 设备重启：SSH 断线后等待约 1-2 分钟再重连。

### 12. 后摄色彩亮度修复（2026-08-23）

**问题**：后摄默认曝光下几乎全黑（RAW mean=1.5）；色彩通道疑似错误。

#### 12.1 关键结论：VIDIOC_SUBDEV_S_FMT ioctl 号

- 之前用 `0xc0705604`（_IOWR('V',4,112)）报 ENOTTY —— **号算错了**。
- 6.18 内核 `struct v4l2_subdev_format` 实际布局（which u32 + pad u32 + v4l2_mbus_framefmt 48B + stream u32 + reserved[7] = **88 字节 0x58**）：
  - `VIDIOC_SUBDEV_G_FMT = _IOWR('V', 4, 88) = 0xc0585604`
  - `VIDIOC_SUBDEV_S_FMT = _IOWR('V', 5, 88) = 0xc0585605`
- python 直接 fcntl.ioctl + bytearray(88) 打包 which=1(ACTIVE)/pad/format 即可设置 subdev 格式，media-ctl -V 报 EINVAL 是因为用户态解析失败（strace 未见 SET_FMT）。
- 链路设置用 media-ctl -l 双引号转义：`media-ctl -l "\"msm_csiphy0\":1->\"msm_csid0\":0[1]"`。

#### 12.2 决定性实验：传感器 test pattern 标定真实 Bayer 排列

s5k3l6xx 驱动自带 test pattern 控件（test_pattern=1 Solid + red/green_red/blue/green_blue_pixel_value 各 0-1023）。分别设纯红/纯绿/纯蓝采集 RAW，按 (y&1,x&1) 四相位统计：

| 测试色 | ph00 | ph01 | ph10 | ph11 |
|--------|------|------|------|------|
| 纯红   | 16   | **241** | 16  | 16  |
| 纯绿   | **241** | 16 | 16 | **241** |
| 纯蓝   | 16   | 16  | **241** | 16  |

→ 真实排列：**GRBG**（ph00=G, ph01=R, ph10=B, ph11=G），即 **SGRBG8 (0x3002)**，与 Purism 驱动原始定义一致。

**教训**：此前按“中心区域 G 通道均匀性”推断 BGGR 并 sed 改成 SBGGR8 是错误方向（场景内容非中性色，统计不可靠）；test pattern 直接标定才是权威方法。

#### 12.3 亮度修复：驱动默认 exposure/gain

- 原默认：exposure=0x03de(990)、analogue_gain=0x20(1x) → 默认 RAW mean≈1.5（几乎全黑）。
- 修改 s5k3l6xx.c 控件默认值：
  - `V4L2_CID_EXPOSURE` 默认 0x03de → **0x07cc (1996)**；
  - `V4L2_CID_ANALOGUE_GAIN` 默认 0x20 → **0x100 (256=8x)**。
- stream-on 时 `v4l2_ctrl_handler_setup` 会把控件默认值写入 sensor，无需在 streamregs 加寄存器。
- 验证：默认采集 mean=45.45 / center=70.7 / max=255（正常）。

#### 12.4 部署与验证命令

```bash
# 设链路 + 全部 pad 格式（SGRBG8 0x3002）
media-ctl -d /dev/media0 -l "\"msm_csiphy0\":1->\"msm_csid0\":0[1]"
media-ctl -d /dev/media0 -l "\"msm_csid0\":1->\"msm_vfe0_rdi0\":0[1]"
# python /tmp/setfmt-all.py：subdev19(pad0), subdev0(pad0,1), subdev4(pad0,1), subdev7(pad0,1) 全部 2104x1560 code=0x3002
# 采集
v4l2-ctl -d /dev/video0 --set-fmt-video=width=2104,height=1560,pixelformat=GRBG
v4l2-ctl -d /dev/video0 --stream-mmap --stream-count=1 --stream-to=rear.raw
# 默认控件（应显示 exposure=1996, analogue_gain=256）
v4l2-ctl -d /dev/v4l-subdev19 --get-ctrl exposure,analogue_gain
```

#### 12.5 待办

- 白平衡：驱动无红/蓝增益独立控件（red/blue_pixel_value 是 test pattern 专用，不影响真实图像）；如需白平衡需在用户态做（当前中心 R/G=0.5, B/G=0.91 偏青，受场景影响，需实测确认）。

### 13. GNOME 相机(gnome-snapshot)找不到摄像头修复(2026-08-23)

**现象**:gnome-snapshot 打开后提示"未找到摄像头"。

#### 13.1 根因链

1. **缺 libcamera-ipa 包**(snapshot 通过 gstreamer1.0-libcamera 用 libcamera 访问摄像头;software ISP 需要 IPA 模块做 debayer):
   - `apt install libcamera-ipa libcamera-tools`(libcamera-tools 提供 cam 命令行工具)。
2. **/dev/dma_heap/* 权限 root-only**(默认 udev 规则没有):libcamera DmaBufAllocator 打不开 provider → software ISP 禁用 → 只有 RAW 输出无法协商格式 → "not-negotiated"。
   - 修复:创建 `/etc/udev/rules.d/60-libcamera-dma-heap.rules`,并 `usermod -aG video planck`。
3. **CMA heap 只有 48MB**(CONFIG_CMA_SIZE_MBYTES=32 实际 48MB),后摄全分辨率 4204x3120 ABGR8888 一帧 52MB → 分配失败:
   - libcamera DmaBufAllocator 硬编码 provider 顺序:linux,cma → **reserved(CMA)** → system → udmabuf,选第一个可打开的;
   - 对策:**把 reserved/default_cma_region 保持 root-only(0600)**,libcamera 打开失败自动 fallback 到 **system heap**(无大小限制)。实测后摄 cam 捕获成功 52465920 字节/帧。

#### 13.2 验证

```bash
cam --list   # 两个摄像头:1 front (gc5025), 2 back (s5k3l6xx)
cam -c 2 --capture=1 --file=/tmp/rear.raw   # 后摄出帧成功
gst-launch-1.0 libcamerasrc camera-name="/base/soc@0/cci@ac4a000/i2c-bus@0/rear-camera@10" ! video/x-raw,width=1280,height=960 ! fakesink
```

#### 13.3 注意

- 前摄 gc5025 无帧(保持现状),snapshot 默认可能选中前摄(黑屏),需在界面切换到 "Internal back camera"。
- 摄像头列表顺序:gc5025 先于 s5k3l6xx,由 media graph 顺序决定。
- 重启后 udev 规则使 system heap 0660/video 组(planck 已在 video 组),reserved 保持 0600。

### 14. GNOME 相机完整修复与对焦现状(2026-08-23 续)

#### 14.1 snapshot 走 PipeWire portal,需要 libspa-0.2-libcamera

- gnome-snapshot 48 通过 **xdg-desktop-portal Camera 接口**(OpenPipeWireRemote)→ PipeWire → libcamera SPA 插件访问摄像头,**不是 gstreamer libcamerasrc**。
- 除 libcamera-ipa/libcamera-tools 外,还需安装 **libspa-0.2-libcamera**(PipeWire 的 libcamera 插件,apt 安装),否则 snapshot 报"未找到摄像头"。
- 诊断方法:snapshot 日志中 `Calling method org.freedesktop.portal.Camera:OpenPipeWireRemote` 表明走 portal。

#### 14.2 wireplumber 占用 /dev/media0 导致 libcamera 枚举失败

- 现象:pipewire 日志 `Failed to setup link 'msm_csiphy0'[1] -> 'msm_csid0'[0]: 设备或资源忙`,`spa.libcamera: unknown camera id`,pw 摄像头节点为 0。
- 原因:wireplumber(session manager)持有 /dev/media0 未释放,同进程 libcamera 枚举 setup link 冲突。
- 修复:`systemctl --user restart wireplumber` 后节点恢复(2 个)。重启顺序:wireplumber → pipewire。

#### 14.3 pipewire.service RestrictNamespaces=yes 阻止 IPA 隔离

- 替换/重编 ipa_soft_simple.so 后签名无效(无 .sign),libcamera 0.4 对未签名模块**强制隔离模式**(unshare user/net namespace)。
- pipewire.service 默认 `RestrictNamespaces=yes` → unshare EPERM → `IPA init failed` → software ISP 禁用。
- 修复:创建 `~/.config/systemd/user/pipewire.service.d/override.conf`:
  ```
  [Service]
  RestrictNamespaces=no
  ```
- 注意:gst 直连 libcamerasrc(普通会话)不受影响,只有 pipewire 服务受限。

#### 14.4 重编 ipa_soft_simple.so(gamma 1.0 + AWB 增益受限)

- **背景**:libcamera 0.4 软件 ISP 的 debayer 依赖 Lut(gamma 表)和 Awb(gains)两个算法——**缺任何一个,对应表全零 → 输出全黑帧**(yaml 删算法会黑屏)。
- **雾蒙蒙**:Lut 硬编码 gamma=0.5(sqrt 提亮压对比度)→ 重编改为 **gamma=1.0**(线性)。
- **蓝红错乱**:未校准 AWB 强制场景中性化(R 增益拉到 1.7x+)→ 重编 AWB **增益 clamp 到 0.9~1.35**。
- 编译(设备上,Debian 源码):
  ```bash
  apt-get source libcamera   # 需 deb-src 源(deb822 格式 .sources 文件)
  cd libcamera-0.4.0
  # 修改 src/ipa/simple/algorithms/{lut.cpp,awb.cpp}
  meson setup build -Ddocumentation=disabled -Dpipelines=simple -Dipas=simple \
        -Dv4l2=false -Dgstreamer=disabled -Dpycamera=disabled -Dlc-compliance=disabled \
        -Dqcam=disabled -Dandroid=disabled
  ninja -C build src/ipa/simple/ipa_soft_simple.so
  sudo cp build/src/ipa/simple/ipa_soft_simple.so /usr/lib/aarch64-linux-gnu/libcamera/
  ```
- **签名**:原 .so 有 .sign(有效签名→非隔离);重编后无签名→隔离模式(见 14.3)。备份原 .so 为 .bak。

#### 14.5 最终 yaml(BL + Awb + Lut,禁 Agc)

```yaml
# /usr/share/libcamera/ipa/simple/s5k3l6xx.yaml
algorithms:
  - BlackLevel:
  - Awb:     # 必须保留:初始化 gains=1.0(patched .so 内 clamp,不产生色偏)
  - Lut:     # 必须保留:生成 gamma 表(patched .so 内 gamma=1.0)
...
```
- **Agc 必须禁用**(未校准 AGC 收敛到暗增益 + 逐帧 ±10% 导致闪烁)。

#### 14.6 画面表现(已验证)

- 帧 2+ 稳定输出 B=81 G=108 R=103(与传感器 RAW 比例一致,颜色自然)。
- 不闪烁、不雾、无蓝红错乱。帧 1 偶有过渡黑帧(正常)。

#### 14.7 对焦(未完成,搁置)

- 后摄带 VCM(cn3927e 驱动,focus_absolute 0-1023),手动 `v4l2-ctl -d /dev/v4l-subdev20 --set-ctrl focus_absolute=512` 近距清晰,**硬件工作正常**。
- libcamera lens 集成失败:日志 `'cn3927e 16-000c': Failed to open V4L2 device '': No such file or directory` → lens disabled。
  - media topology 确认:cn3927e 有 INTERFACE_LINK 和 ANCILLARY_LINK,实体/接口/udev 全部正常;
  - 根因未定位(疑似 libcamera udev 枚举器关联时序),导致 CameraLens 无法打开 subdev。
- **参考项目** [linux-gaokun](https://github.com/right-0903/linux-gaokun)(MateBook E Go,同为 s5k3l6xx 后摄):
  - 对 s5k3l6xx 仅删除了 MCLK 频率检查(`goto err_me`);
  - 明确表示 "poor image quality, no plan to extract downstream registers configuration"——**对方也没有画质/对焦方案**。
- **待办**:自动对焦(focus-scan.py 已写:VCM 扫描 + Tenengrad 对比度,未部署测试)、画质微调(色彩校准、gamma)。


## 15. 前摄盲测重大修正(2026-08-23)

### 15.1 两个关键错误修正

1. **cam 相机编号**:`cam --list` 显示 camera 1 = **前摄**(gc5025),camera 2 = **后摄**(s5k3l6xx)。
   此前所有盲测脚本用 `cam -c 2` 实际触发的是**后摄**!PLANCK 3PH STATUS 打印的是后摄 PHY 状态,
   前摄 STATUS 从未被真正观测过。**前摄必须用 `cam -c 1`**。

2. **libgpiod v2 语法**:设备 gpioset 是 v2.2.1,需要 `gpioset -c <chip> <line>=<value>`。
   此前所有盲测用 `gpioset gpiochip1 $g=1`(v1 语法)全部失败(`invalid line value`),
   错误被 `2>/dev/null` 吞掉,盲测从未真正拉高任何引脚。**此前"全无 HIT"结论作废**。

### 15.2 正确盲测结果(2026-08-23,blind7:cam -c 1 + gpioset -c)

- TLMM 6-150(未占用引脚)+ PMIC 0-25(未占用):逐个拉高,**全部无 HIT**(STATUS2 始终为 0,无帧)。
- 保留引脚 0-3、81-84 无法用 gpioset 操作(gpio-reserved-ranges,DTS 第 1120 行)。
- **尝试修改 DTS 删除 reserved-ranges 会导致系统无法启动**(两个系统都验证失败),
  这些引脚被 UEFI/固件占用,禁止解除保留。

### 15.3 PHY STATUS 位含义(3ph 1.0)

- 前摄流式基线:STATUS0=0x00000004(bit2 = PHY PLL 锁定/已配置),STATUS2=0x00000000。
- 后摄正常出帧:STATUS0=0x00000004 + STATUS2=0x00000080(bit7 = sensor MIPI 数据活动)。
- **判定标准:前摄 STATUS2 bit7 = 0 → sensor 无 MIPI 输出**。

### 15.4 电源/MCLK 已确认正常(2026-08-23)

- cam1_avdd_2v8(gpio62)、cam1_dvdd_1v2(gpio60)use_count=1(已使能)。
- cam_cc_mclk1_clk:24MHz,enable_count 流式中 234→235(已使能)。
- gpio14 = cam_mclk(前摄 MCLK1),gpio9 = reset,均正确配置。
- 排除项:寄存器表与 Allwinner/RK3588 一致、CSID gen2/CSIPHY 3ph 配置正确、
  DSDT/PEP/AOP 固件电源由固件控制(无 Linux PEP 驱动)。


## 15. 前摄盲测重大修正(2026-08-23)

### 15.1 两个关键错误修正

1. cam 相机编号:cam --list 显示 camera 1 = 前摄(gc5025),camera 2 = 后摄(s5k3l6xx)。
   此前所有盲测脚本用 cam -c 2 实际触发的是后摄!PLANCK 3PH STATUS 打印的是后摄 PHY 状态,
   前摄 STATUS 从未被真正观测过。前摄必须用 cam -c 1。

2. libgpiod v2 语法:设备 gpioset 是 v2.2.1,需要 gpioset -c <chip> <line>=<value>。
   此前所有盲测用 gpioset gpiochip1 $g=1(v1 语法)全部失败(invalid line value),
   错误被 2>/dev/null 吞掉,盲测从未真正拉高任何引脚。此前全无 HIT 结论作废。

### 15.2 正确盲测结果(2026-08-23,blind7:cam -c 1 + gpioset -c)

- TLMM 6-150(未占用引脚)+ PMIC 0-25(未占用):逐个拉高,全部无 HIT(STATUS2 始终为 0,无帧)。
- 保留引脚 0-3、81-84 无法用 gpioset 操作(gpio-reserved-ranges,DTS 第 1120 行)。
- 尝试修改 DTS 删除 reserved-ranges 会导致系统无法启动(两个系统都验证失败),
  这些引脚被 UEFI/固件占用,禁止解除保留。

### 15.3 PHY STATUS 位含义(3ph 1.0)

- 前摄流式基线:STATUS0=0x00000004(bit2 = PHY PLL 锁定/已配置),STATUS2=0x00000000。
- 后摄正常出帧:STATUS0=0x00000004 + STATUS2=0x00000080(bit7 = sensor MIPI 数据活动)。
- 判定标准:前摄 STATUS2 bit7 = 0 → sensor 无 MIPI 输出。

### 15.4 电源/MCLK 已确认正常(2026-08-23)

- cam1_avdd_2v8(gpio62)、cam1_dvdd_1v2(gpio60)use_count=1(已使能)。
- cam_cc_mclk1_clk:24MHz,enable_count 流式中 234→235(已使能)。
- gpio14 = cam_mclk(前摄 MCLK1),gpio9 = reset,均正确配置。
- 排除项:寄存器表与 Allwinner/RK3588 一致、CSID gen2/CSIPHY 3ph 配置正确、
  DSDT/PEP/AOP 固件电源由固件控制(无 Linux PEP 驱动)。

## 16. 前摄 GC5025 修复成功(2026-08-24)

### 16.1 根因

gc5025_global_regs 中 0xb0 寄存器值错误:0x4d → 0x58。
Allwinner/RK3588 驱动均为 {0xb0, 0x58}(注释 "96 20160527"),GC5025 的 0xb0 是
MIPI 输出使能/时序关键寄存器。0x4d 导致 sensor 进入 streaming(0x3f=0x91)但不输出 MIPI。

### 16.2 修复

- 驱动:gc5025.c 中 {0xb0, 0x4d} → {0xb0, 0x58}
- 提交:c36f46321 fix(camera): gc5025 0xb0=0x58 (MIPI output enable)
- 模块部署:匹配设备内核(6.18.2-planck-00002-g6d629543f846)的 gc5025.ko,
  vermagic 精确匹配(本地编译 + 二进制删 + 字符)

### 16.3 验证结果

- 连续 3 次 cam -c 1 全部出帧:bytesused=52465920,文件 size=52465920
- PHY:STATUS0=0x4 STATUS2=0x80(MIPI 数据活动正常)
- 帧内容非零,像素值有梯度(B 通道 50-59 分布),为真实图像数据

### 16.4 关键教训(前摄调试)

1. cam 相机编号:cam -c 1 = 前摄 gc5025,cam -c 2 = 后摄 s5k3l6xx!
   (此前所有用 cam -c 2 的盲测实际测的是后摄,结论作废)
2. libgpiod v2 语法:gpioset 需 -c 选项,且默认挂起保持输出(需 -p 0 或后台运行)
3. gpio-reserved-ranges 不可解除:0-3/81-84 是 UEFI 必需,删除会导致无法启动
4. 0xb0=0x58 是关键:与 Allwinner/RK3588 对照发现

## 17. GNOME 相机:前摄无画面 + 后摄红蓝(2026-08-24)

### 17.1 现象

- cam -c 1 前摄稳定出帧(0xb0 修复后),但 GNOME Snapshot 中前摄无画面。
- 后摄颜色红蓝错乱。

### 17.2 根因:libcamera simple pipeline 的 csid 路由冲突

- cam --list / wireplumber 枚举两个相机正常(内置前/后摄像头节点都在)。
- 但 libcamera 枚举时报:
  Failed to setup link 'msm_csiphy1'[1] -> 'msm_csid0'[0]: Device or resource busy
- libcamera simple pipeline 用 BFS 从 sensor 找最短路径到 capture 节点:
  gc5025 -> csiphy1 -> csid0(第一个)-> vfe0_rdi0。
- 后摄 s5k3l6xx 也用 csid0(csiphy0 -> csid0),两个相机争抢 csid0,
  simple pipeline 的 setupLinks 会互相禁用对方链路,导致:
  - 前摄打开时禁用后摄链路 -> 后摄红蓝/无画面
  - 后摄占用 csid0 时前摄无法建立链路 -> 前摄无画面

### 17.3 修复:camss 驱动跳过 csiphy1->csid0 媒体链接

camss.c camss_link_entities():在 csiphy->csid 全连接循环中,
跳过 csiphy1 -> csid0(仅 Planck),强制前摄走 csid1:

    if (i == 1 && j == 0)
            continue;

- 提交:b8935cef2 fix(camera): camss skip csiphy1-csid0 link, route front cam to csid1
- 补丁:patches/0005-arm64-qcom-planck-camss-csid1-front-camera.patch

### 17.4 相关修复与补丁

- gc5025 0xb0=0x58(MIPI 输出使能):提交 c36f46321,
  补丁 patches/0004-arm64-qcom-planck-gc5025-b0-mipi-fix.patch
- 部署:qcom-camss.ko 需重编并替换(vermagic 匹配 + 删除尾部 + 字符)

### 17.5 部署步骤(camss 模块)

1. 本地编译:make -C src O=../build/kernel ARCH=arm64 ... modules
2. 二进制删除 vermagic 尾部 + 字符(本地 git dirty 导致)
3. 设备:rmmod qcom_camss -> 替换 /lib/modules/.../qcom-camss.ko -> modprobe
4. 重启 wireplumber:systemctl --user restart wireplumber

## 18. 前后摄 power-cycle 修复 + 720MHz link(2026-08-24)

### 18.1 问题

- 前摄第一次能出帧,重复流式后 MIPI 输出停止(0x3f 读回 0x91 但 CSID 无数据)。
- 后摄切换一次后无画面/颜色错乱(蓝红)。

### 18.2 根因

- GC5025 / S5K3L6XX 在 soft-standby -> streaming 循环后传感器内部状态卡死,
  只有完整 power cycle(MCLK 关闭 + reset)才能恢复。
- 前摄 dovvdd 与后摄 vddio 共享 vreg_lvs1a_1p8,前摄禁用 regulator 会
  连带关闭后摄电源(切换后后摄失败)。
- 前摄 link frequency 328MHz 与 DTS/Windows 原厂 720MHz 不一致。

### 18.3 修复(src 提交 12b480bb9)

- gc5025 __gc5025_stop_stream:软 standby 后关闭 MCLK + reset 拉高,
  下次 stream-on 完整重新初始化。
- gc5025 __gc5025_power_off:不再禁用 regulator(共享 lvs1a 保护)。
- gc5025 GC5025_LINK_FREQ_MHZ:328MHz -> 720MHz(匹配 DTS/Windows)。
- s5k3l6xx s_stream(0):完整 power down(MCLK + reset)。
- camss:跳过 csid1 -> vfe0 链接,前摄走 vfe1_rdi0。

### 18.4 补丁

- patches/0006-arm64-qcom-planck-camss-debug-settle.patch(调试打印 + settle)
- patches/0007-arm64-qcom-planck-sensor-power-cycle-720mhz.patch

### 18.5 验证

- 前摄连续多次出帧(52465920 字节/帧),切后摄再切回仍出帧。
- 后摄独立正常。切换后后摄失败问题部分解决(共享 lvs1a 保护)。
- GNOME 相机:后摄首次正常,切换后颜色错乱(蓝红)仍待解决;
  前摄无画面(sensor 输出但 CSID 收不到数据,待进一步调查)。

### 18.6 重大澄清(2026-08-24 深夜)

- **cam 编号不稳定**:cam --list 顺序随重启变化(有时 1=前摄,有时 1=后摄)。
- **此前误判**:cam -c 1 的 52465920 字节帧实为**后摄**(s5k3l6xx)输出,
  不是前摄!前摄(cam -c 2)从未真正出帧。
- **前摄真实状态**:sensor 有 MIPI 时钟信号(PHY STATUS2=0x80),
  但 **data lane 无数据**(CSID 无 RDI 中断,csi2rx=0,仅 RESET_DONE 中断)。
- **结论**:前摄数据 lane 无输出的根因未解决——最大嫌疑是
  **STANDBY 引脚未释放**(Windows 时序 STANDBY 0->1 必需,疑似 PMIC gpio13,
  但 gpiod 无法控制,busy)。

### 18.7 已部署的修复(设备实测)

- gc5025 使用 **Windows 原厂 init 表**(0008 补丁):0x1a/0x1e/0x20/0x21/0x26/0x29/
  0x32/0x34/0x81/0xcd/0xd1/0xdd/0xe1/0xe4/0x8b 全部对齐 Windows,720MHz DDR link,
  强制 doublereset off,移除 init 阶段 0x3f=0x91。
- 前后摄 stream-off 完整 power cycle(MCLK off + reset,0007 补丁)。
- **后摄(cam -c 1)出帧正常**;GNOME 相机切换后颜色错乱/卡顿待查。

### 18.8 下一步(前摄)

- 定位并控制 STANDBY 引脚(PMIC gpio13 或其它);
- 或用逻辑分析仪/示波器确认前摄 MIPI 数据 lane 是否物理有信号。

## 第 19 章:后摄 S5K3L6XX 使用 Windows 原厂寄存器表(2026-08-24)

**背景**:后摄(s5k3l6xx)虽能出帧但:颜色红蓝错乱(libcamera 报 (+2,+2) 裁剪偏移)、
预览撕裂、移动设备后卡死、GNOME 相机重启无响应。

**根因分析**:
1. 本地驱动源自 Librem 5 下游,寄存器值与 Windows 原厂不符:
   - crop: 本地 (0,0)-(4200,3120),Windows 原厂 sensor.bin 是 (8,8)-(4215,3127)
     → Bayer 排列错位 → 红蓝互换;libcamera 算出的 (+2,+2) 偏移
   - hts: 本地 0x1980,官方 0x1320(1:4/1:2)/0x1ce0(1:1)
   - op_pll: 本地 0x36/0x53/0x6c,官方 0x56/0x64
   - 缺 common_regs(0x0300-0x030c PLL 配置 + 内部寄存器)和 0x0820 link rate
2. Windows 原厂固件确认:qccamrearsensor850 包内
   com.qti.sensormodule.liteon_S5K3L6.bin(s5k3l6sensor.bin),crop 4208x3120 用 (8,8)
3. 卡死:camss 无帧超时机制,传感器失锁后 DQBUF 永久阻塞

**修改**(0009/0010 补丁,已推送 CNB f143995):
- s5k3l6xx.c: 三模式寄存器表全部对齐官方 upstream Librem 5 驱动
  (MCLK 24MHz → op_pll=0x64 → 600MHz link,0x0820=1200)
- DTS: link-frequencies 324MHz → 600MHz
- camss: frame watchdog,3s 无新帧则 vb2_queue_error 中止流
  (SDM845 用 vfe_ops_170,last_frame_jiffies 在 camss-vfe-17x.c wm_done 更新)

**结果**:
- 后摄 19.1fps 稳定出帧,颜色正常(B=108/G=153/R=140 中性场景)
- 6 次连续开关流 6/6 成功
- 150+ 帧长时捕获无 watchdog 误报
- 前摄(gc5025)仍无帧,但 watchdog 3s 后优雅中止而非卡死

**注意**:cam 编号不稳定(重启后 1/2 可能互换前后摄),测试前先 cam --list

## 第 20 章:pipewire 停止卡死修复 + 红蓝问题定位 + gaokun 调研(2026-08-24 下午)

### 20.1 用户实测反馈(0009/0010 部署后)

- 后摄可出图,比之前流畅;
- **切换前后摄仍有红蓝**;
- **关闭相机后立即重开:未响应**(过一会才能重新打开);
- 正常使用一会后撕裂,然后卡死。

### 20.2 根因 1:camss stream stop 提前退出 → pipewire 卡死 90s

日志证据:pipewire.service "State 'stop-sigterm' timed out. Killing.",
随后 libcamera FATAL "No BufferCache available to queue";
内核侧 stop 时 `s5k3l6xx: i2c_write: error during transfer (-6)`。

**根因**:`camss-video.c video_stop_streaming()` 中,任意 subdev 的
`s_stream(0)` 返回错误就提前 `return`,跳过:
- 剩余 subdev 的停止;
- `video_device_pipeline_stop()`;
- `flush_buffers()`。

结果:vb2 buffer 永不回收 → libcamera 等待 request 完成 →
pipewire 停止阻塞 90 秒 → systemd SIGKILL → 期间相机"未响应"。

**修复**(0010 补丁更新,CNB a181f8d):stop 流程永不提前退出——
即使某 subdev 停止失败,也继续停止其余 subdev 并强制 flush buffers。

**验证**:重启后 5 次"打开-关闭-重开"循环全部 8/8 帧成功;
watchdog 0 次误报。

### 20.3 根因 2:切换红蓝 = 前后摄 Bayer 排列不同(用户态)

**严格验证:后摄 color bar 测试 100% 正确**:

| bar | 期望 | 实测 (B,G,R) | 判定 |
|-----|------|-------------|------|
| 0 白 | 255,255,255 | 254,254,254 | ✓ |
| 1 黄 | 255,255,0 | 254,254,63 | ✓ |
| 2 青 | 0,255,255 | 63,254,254 | ✓ |
| 3 绿 | 0,255,0 | 63,254,63 | ✓ |
| 4 品红 | 255,0,255 | 254,63,254 | ✓ |
| 5 红 | 255,0,0 | 254,63,63 | ✓ |
| 6 蓝 | 0,0,255 | 63,63,254 | ✓ |
| 7 黑 | 0,0,0 | 63,63,63 | ✓ |

→ 驱动/crop/Bayer 全部正确,红蓝不在内核层。

**真正的机制**:
- 前摄 gc5025 = **SRGGB10**(RGGB 排列);
- 后摄 s5k3l6xx = **SGRBG8**(GRBG 排列);
- GNOME 相机(pipewire + gstreamer)打开时先接触前摄,切换后摄时
  demosaic/format-converter 若残留 RGGB 假设,后摄 GRBG 数据按 RGGB
  解出 → 红蓝互换。这是 libcamera/pipewire 用户态问题。

### 20.4 gaokun 项目调研(用户提供 https://github.com/right-0903/linux-gaokun)

MateBook E Go(8cx Gen 3 / SC8280XP)Linux 适配项目,结论:**不能照搬**:

1. **平台不同**:SC8280XP vs SDM850,camss/CSID/CSIPHY/VFE/时钟/电源全不同;
2. **传感器不同**:E Go 前摄 hi846(补丁针对它),我们是 gc5025;
3. **E Go 的 S5K3L6XX 后摄同样没解决**:dts 注释明确写
   "poor image quality, no plan to extract downstream registers configuration",
   "This sensor has never been detected on 2023 model",用 4-lane +
   rotation=<180> /* FIXME */,方案是**放弃后摄只用前摄开会**。

可借鉴的唯一思路:调不好的 sensor 先禁用,保能用的。

### 20.5 下一步计划

1. **临时方案(推荐)**:DTS 禁用前摄 gc5025(status = "disabled"),
   让 GNOME 相机只有后摄:
   - 红蓝问题直接消失(无切换);
   - 无前摄 watchdog 中止干扰,未响应也可能改善。
2. 前摄 STANDBY 引脚(gpio13)问题后续单独攻。
3. 撕裂:若禁用前摄后仍存在,再查 VFE 行同步/帧率。
