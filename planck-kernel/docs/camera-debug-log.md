# MateBook E 2019 摄像头调试记录

## 1. 文档目的

记录 Huawei MateBook E 2019（SDM850）在 Planck Debian/Linux 下的前、后摄像头调试过程，避免重复测试，并为后续驱动、设备树和图像处理工作提供依据。

最后更新：2026-07-20（Asia/Shanghai）

## 2. 项目及测试环境

- 工作区：`/home/siem/文档/Projects/planck-workspace`
- 内核源码：`planck-workspace/planck-kernel/src`
- 远程测试设备：`10.0.0.118`
- 用户：`planck`
- 运行内核：`6.18.2-planck-ga49cccfa7c9c-dirty`
- Media Controller：`/dev/media0`
- 前摄传感器：GalaxyCore GC5025，I²C 地址 `17-0036`
- 后摄传感器：Samsung S5K3L6
- 前摄驱动：`drivers/media/i2c/gc5025.c`
- 前摄模块路径：`/lib/modules/6.18.2-planck-ga49cccfa7c9c-dirty/kernel/drivers/media/i2c/gc5025.ko`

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
