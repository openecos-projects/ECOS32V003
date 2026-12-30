# ECOS32V003 从 MPC 转到独立 MPW 的评估

本文为迁移前评估，后续进度见 [MPW 实施与验收](../../mpw/README.md)。评估基线为 `01ca926`，按继续使用 ICS55 v2 9T、100 MHz 目标、40 GPIO、20 KiB SRAM、4 KiB ROM 和外置 QSPI NOR 评估。方案尚未冻结。本文只做设计评估，未生成独立芯片网表或 GDS。

[开芯工厂 MPW 模板](https://factory.openecos.com/public-site-data/templates/templates.json) 列出最小尺寸 1 mm × 1 mm，提交单个 GDS，由平台提取顶层和版图边界。[封装说明](https://factory.openecos.com/templates) 支持裸片、默认封装或自选封装，按订单审核。具体批次、面积上限、边界计费、封装和验收分工以项目确认单为准。

## 1. 建议的首版边界

```text
外部 CLKIN ── 直通 / 可选本地 PLL ── 系统时钟 ── SoC ── GPIO、QSPI、启动与保护 PAD
外部复位监控 ─────── 冷复位与 IO 隔离 ────────┤
可选 NRST ─────────── RCC 系统复位 ────────┤
独立 40 kHz 输入 ──────────────── RTC / IWDG
```

- 沿用 Darch RV32IM、AXI、SRAM 双 Bank、PLIC/CLINT、DMA、外设编号、BOOT0 和 UART ISP。保留 MPC 工程作为旧版对照。独立芯片不实例化选槽、管理核、共享 PLL 或 109 位槽接口。
- 先以外部有源时钟直通建立可启动版本，100 MHz 输入需核对时钟 PAD 的适用频率、占空比和抖动。主频 100 MHz 与 XIP 频率分开验收。首板建议提供低速 XIP 档和无 Flash 的 BOOT0 救援路径。
- 若本地 PLL 交付条件满足，可用 25 MHz 参考、N=32、SELECT=0、OD=3 得到 800 MHz VCO 和 100 MHz 输出。若沿用 50 MHz 板钟，送 PLL 前先二分频。直通路径应绕开 PLL 本体，启动模式在复位时确定。`PLL_TOP` 没有 LOCK，15 µs 是典型启动时间。应验证起振等待、活动/频率检测、停高停低、复位隔离和失钟后重新启动。
- 预留独立 40 kHz 输入可复用已验证的双时钟 RTC/IWDG。外部信号必须在主时钟故障时仍能运行。改为 32.768 kHz 时要调整预分频、IWDG 时限和 SYSINFO。独立低速时钟不能提供 VBAT 掉电保持。没有确认 POR、PVD、LDO、独立 RC 等宏时，优先评估板级复位监督及分轨供电。
- ADC、TouchKey、USB 保留[数字验证版](../../Peripheral/spinal/Soc/test/backup.md)。接入前需分别确认模拟宏、通道复用、模拟 PAD 和 PHY 的电气、供电与时序条件，避免直接把数字模拟器接口引到封装上。延续工程片暂不增加 JTAG 和扫描链的决定，另核对本批测试要求，准备 SRAM 自检、UART 诊断、GPIO 回环和可观测时钟。

## 2. 封装与面积

| 管脚用途 | 数量 | 说明 |
|---|---:|---|
| 通用 GPIO | 40 | BOOT0=1 的 ISP TX/RX 和 RTC 输出已可复用，避免重复计数 |
| 外置 Flash | 6 | SCK、CS_n、DQ0～3，含片选和 WP/HOLD 的安全偏置 |
| 其他专用信号 | 5 | BOOT0、TAMPER、BKIN、两路 SPI 从机 CS_n |
| 基础时钟和复位 | 2 | 单端 CLKIN、一个外部复位输入 |
| 小计 | **53** | 保持[现有专用分配](../../mpc/rtl/MacroTop.sv)，未计电源、地和测试模式 |
| 可选增量 | 每项 +1 | 独立低速输入、额外 NRST、PLL 模式选择。若用晶体替换单端时钟，还要考虑 XOUT |

48 脚放不下原分配。64 脚在基础版只剩 11 脚，增加独立低速输入后剩 10 脚。80 脚可先做完整配置的试排。原 [Frame 电源环参考](https://github.com/openecos-projects/mpc-frame/blob/777b7fc8d75cf9a5c38f88aa521fb1591943bb04/integration/backend/io.json) 每边至少一组四个供电/接地单元，另有 POC。照搬四组并把 16 个电源地单元各单独键合，基础版就需要 69 个封装脚。该参考不规定 MPW 最少电源脚数。PAD 数、键合线数和封装引脚数须按封装图分别核算。若只能选 64 脚，可评估固定输入复用、减少外引 GPIO、封装允许的供地并接，需复核 BKIN、SPI CS 到 OE 的组合反馈以及同步开关噪声。

[100 MHz 修复后映射](../../mpc/README.md) 共 0.572275 mm²。按两块 SRAM 和一块 ROM 的 Liberty 面积拆为存储宏 0.118164 mm²、标准单元 0.454111 mm²。本地 PLL 另加 0.024000 mm²。下面仅借用 [Frame 的边缘预留](https://github.com/openecos-projects/mpc-frame/blob/777b7fc8d75cf9a5c38f88aa521fb1591943bb04/integration/backend/frame.toml)，每边横向 140 µm、纵向 140.4 µm。

`标准单元占用率 ≈ 0.454111 / [(边长 − 0.280) × (边长 − 0.2808) − 0.118164 − PLL 面积]`，长度单位 mm。

| 正方形候选裸片 | 面积 | 外部直通 | 加本地 PLL |
|---|---:|---:|---:|
| 1.0 × 1.0 mm | 1.00 mm² | 113.6% | 120.9% |
| 1.2 × 1.2 mm | 1.44 mm² | 62.4% | 64.6% |
| 1.3 × 1.3 mm | 1.69 mm² | 49.3% | 50.6% |
| 1.4 × 1.4 mm | 1.96 mm² | 40.0% | 40.9% |

建议同时试排 1.3 和 1.4 mm。上述模型沿用旧网表，未计新控制逻辑、宏隔离、供电阻塞、CTS、布线、密封环和划片边界。还要独立检查键合节距、角区禁布和封装最小裸片尺寸。PDK 中 `PDBSDU`、`PDISDU` 的 LEF 为 30 × 119.5 µm，`PCORNER` 为 119.5 × 119.5 µm。30 µm 为 IO 单元宽度，不能直接用作键合节距。

## 3. 代码与物理实施顺序

| 优先级 | 位置 | 改动和验收 |
|---|---|---|
| P0 | 工厂与封装 | 冻结工艺版本、金属栈、封装、pad map、电源和 ESD 规范、密封环、宏合并及重新签核责任 |
| P0 | [Soc.scala](../../Peripheral/spinal/Soc/Soc.scala) 和新芯片顶层 | 将 `frameClock` 与专用 BKIN/SPI CS、PLL 控制、外接低速时钟拆开。当前 `frameClock=true` 禁止外接 LSI，设为 false 又改走 MUX。独立绑定 PAD，检查读回、开漏、复位高阻和无组合环 |
| P0 | [RCC](../../Peripheral/spinal/Peripheral/Rcc/Rcc.scala) | `externalReset`、`pllLock` 仍接低。明确冷复位和 NRST 的保持语义，异步断言、各域同步释放。BOOT0 稳定后才释放 CPU。PLL 控制按实际能力上报，避免用活动检测冒充 LOCK |
| P0 | [QSPI](../../Peripheral/spinal/Peripheral/Common/QspiDriver.scala)、[Flash](../../Peripheral/spinal/Peripheral/Flash/Driver.scala) | 先确认 NOR 和板级负载。加入保守上电读速率、明确采样沿及可验证的高速档，覆盖初始化、QE、首字、连续突发、三态换向、复位及 ISP 恢复 |
| P1 | [Boot ROM](../../boot/isp.S)、CLINT、RTC、IWDG、UART | 现有 `RCC+0x30` 返回生成频率，CLINT、Flash 等也有静态参数。同一颗芯片若允许低频旁路，须保证报告频率、波特率、超时和分频匹配，验证旁路也能独立启动 |
| P1 | 全芯片 ECC | 替换槽接口 SDC，建立 CLKIN、PLL、低速、门控、外部 SCK 与数据约束。SS/FF 角核对 IO 数据及 OE、复位恢复移除、CDC/RDC 与跨域载荷。重新验证 [repair.py](../../mpc/repair.py) 的层级和负载假设，禁止原样套用旧网表修复 |
| P1 | 后端与交付 | IO 环、供电网、ESD/POC、宏摆放、时钟树、布线、提取、多角 STA、等价检查、门级启动、IR/EM、天线、密度、DRC/LVS 及最终 GDS 顶层和边界复核。按订单确认 XOR 等检查 |

**硬宏交付是首要依赖。** 本机有 9T 标准单元与 IO/PAD GDS，Frame 的 PDK 清单 34 项哈希匹配。当前两块 SRAM、ROM 和 PLL 本地包均未见 GDS。需确认由工厂在受控环境补齐还是项目自行合并，以及谁对合并后最终版图复核。[ROM 工厂说明](https://factory.openecos.com/ip/rom) 要求在订单备注中申请替换内容并生成对应版图，须核对 1024 字全量镜像，避免默认零内容。[PLL 公开仓库](https://github.com/openecos-projects/ics55_ecos_pll) 已列出 CDL，端口次序与 Verilog 不同。需另确认 GDS、使用许可、供电隔离和时序模型。三对供电为 AVDD/AVSS、DVDD/DVSS、DVDD_DRV/DVSS_DRV，额定均按 1.2 V 规划，不应接到 3.3 V IO 电源。

## 4. 需要提前关闭的两条时序风险

**外部 Flash 取指。** 现有 XIP SCK 等于系统频率。使用 [xip_tb.sv](../../Peripheral/spinal/Peripheral/Flash/test/xip_tb.sv) 临时测试副本，在 SCK 下降沿发出下一组数据，用非阻塞延迟模拟整个返回路径，保留原 AXI 主机期望值和突发检查，测试范围为 Flash 控制器，未运行 CPU 固件。三档分别用对应的生成 RTL。每个延迟点跑两遍，一遍对状态和数据同时延迟，另一遍把状态固定为 5 ns、仅延迟四线数据。

| 假设往返延迟 | 50 MHz | 80 MHz | 100 MHz |
|---|---|---|---|
| 9.5 ns | 通过 | 通过 | 通过 |
| 10.5 ns | 通过 | 通过 | 失败 |
| 13.0 ns | 通过 | 失败 | 失败 |
| 20.5 ns | 失败 | 失败 | 失败 |

每列每行的两种模式通过与否相同，共 24 次。100 MHz、10.5 ns 下，同时延迟时 QE 误读，测试期望 `0xEB` 而收到 `0x0B`。状态正常时首字 `0x56575455` 误读为 `0x75455505`。该实验仅扫描固定返回延迟，未模拟抖动、内部建立保持、PCB 和真实 NOR。以 ICS55 慢角 1.08/2.97 V、125°C 的 `PDBSDU` 为例，沿用 Frame 驱动档 011，A 端转换 0.314 ns、总负载 11.4451 pF 时，SCK 下降沿延迟约 3.44 ns。DQ 输入 ST=0、转换 2 ns、内部负载 0.108 pF 时，上升沿约 1.51 ns。仅这两段示例按未舍入数值相加已用去约 4.94 ns，剩余时间还要覆盖 NOR 输出延迟、板线、内部逻辑及裕量。需按实际器件和封装重算。

<details>
<summary>复核返回延迟实验的方法</summary>

复制测试台，在 `AxiFlash dut` 前加入下面的对端驱动，用 `((DATA_ONLY && frames<=6) ? status_dq : delayed_dq)` 替换 `dio_dio_i` 的输入。保留原测试台的协议检查。在每次编译时将 `RT_PS` 设为 9500、10500、13000、20500 之一，`DATA_ONLY` 设为 0 或 1。使用 [Flash 回归脚本](../../Peripheral/spinal/Peripheral/Flash/test/check.sh) 中的三档 `iverilog -s xip_tb` 命令，仅替换测试台路径，随后运行 `vvp`。`timescale` 为 1 ns / 1 ps。

```systemverilog
parameter integer RT_PS = 10500, DATA_ONLY = 1;
reg [3:0] peer, delayed_dq, status_dq;
always @(negedge sck or posedge cs) begin
  peer = 0;
  if (!cs && frames == 6 && edges == 14) peer[1] = 1;
  if (!cs && frames > 6 && quadN == 8 && dummyN >= 4)
    peer = octet(header[31:8] + (dummyN-4)/2) >> (dummyN[0] ? 0 : 4);
  delayed_dq <= #(RT_PS*0.001) peer;
  status_dq <= #(5.0) peer;
end
```

</details>

**BKIN 异步保护。** 旧网表 ECC 建立/保持 +0.091/+0.120 ns，电气违例 0，但独立 [OpenSTA](../../mpc/reports/backup-corners.rpt) 的 BKIN 通用同步预算仍为 −4.362/−2.967 ns。[原数字路径](../../mpc/reports/backup-bkin.rpt) 慢角数据最慢 2.162 ns、OE 1.973 ns。需制定从 BKIN PAD 到 PWM PAD 及功率驱动器的最大关断时间，在主钟停高、停低和复位时一并验证。
