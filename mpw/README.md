# ECOS32V003 独立 MPW 工程片

[当前 RV32IMA 集成回归](validation/integration.md)覆盖两种 RTL 生成入口。归档的 [RV32IM 100 MHz 时序优化候选](reports/validation/timing-driven/pwm/README.md)已完成提取后的独立双模式验证。候选使用 MMIO 流水线和 GTIM 下一状态比较，`111` PAD 驱动由物理 ECO 设置。RTL 默认驱动仍为 `011`，详见[候选复现流程](validation/timing.md)。

最新[数字系统与官方 PLL、SRAM 验证](validation/README.md)记录了无编译 ROM 的独立功能配置、双模式 CPU March C−、预布局与 CTS 后门级启动，以及原四宏网表的后端诊断。已生成[实际 GDS 金属层预览](reports/ChipTop_filler.gds.png)，四个宏仍为抽象视图。以下为前期第十二至十五阶段基线。

第十二至十五阶段以 `ChipTop` 为交付顶层。目标工艺 ICS55 v2 9T，主频 100 MHz。数字输入版本 `e942eb9`。保留 `01ca926` 的 Darch RV32IM、20 KiB SRAM、4 KiB Boot ROM、外置 NOR、40 GPIO 和全部 17 路外设门控，无 PSRAM、无缓存。没有实例化 Frame、管理核、选槽、多用户接口、ADC、触摸模拟前端或 USB PHY。原 [MPC 工程](../mpc/README.md) 仅作兼容性参考。

## 12　独立芯片顶层

[ChipTop](rtl/ChipTop.sv) 和 [PadRing](rtl/PadRing.sv) 直接连接 56 个 CDG 信号单元。芯片外部低有效 POR、NRST 和两路时钟由板上提供。核心电源暂按 1.2 V，IO 电源暂按 3.3 V。封装为 80 个位置的试排方案，编号从下边左端开始逆时针，板级图纸冻结前还需封装厂确认视角、最小节距、键合线和散热条件。

| 边 | 信号 | 其他位置 |
|---|---|---|
| 下 | GPIO0～13，含 UART ISP TX0、RX1 | VDD、VSS、VSSIO、VDDIO 各 1，NC 2 |
| 右 | GPIO14～27 | 同上 |
| 上 | GPIO28～35、DQ0～3、SCK、CS_n | 同上 |
| 左 | GPIO36～39、SPI2/1 CS_n、BKIN、TAMPER、BOOT0、PLL_MODE、NRST_N、POR_N、LSI、CLKIN | 同上 |

- 40 个 GPIO 和 6 个 QSPI 信号使用 `PDBSDU`，读回开启，驱动档 011。9 个专用输入使用 `PDISDU`，CLKIN 使用 `POSCXFR` 的 XIN，XOUT 未接。静态输入、SPI CS、BKIN、TAMPER 和 Flash CS_n、WP、HOLD 需按有效极性提供安全偏置。内部上下拉关闭。未验证 5 V 容限和无源晶体工作条件。
- [SoC](../Peripheral/spinal/Soc/Soc.scala) 采用 `standalone=true, externalLsi=true`。保留专用 BKIN 和两路 SPI 从片选，避免 GPIO 回读形成异步组合反馈。POR、NRST、时钟尚未通过检测、PLL 故障和 RCC 系统复位时释放所有功能 PAD。外部独立复位经 RCC 系统复位分支，保持 RTC/BKP。POR 会清除这些状态，未设计独立后备供电。
- 56 个信号、16 个供电/接地单元各安排一根键合线，8 个 NC 没有对应的信号 PAD。POC、四个角单元、填充单元不分配封装引脚。CSV 的偏移是单元起点，尚未生成实际键合窗口或封装布线。

## 13　时钟与复位

| PLL_MODE | CLKIN | 片内 PLL | SYSCLK | RCC `+0x34` |
|---|---:|---|---:|---:|
| 0 | 100 MHz | EN=0，REFCLK=0 | 100 MHz | 2 |
| 1 | 25 MHz | N=32，SELECT=0，OD=3，VCO 800 MHz | 100 MHz | 3 |

板上须在 POR 释放前稳定模式、参考源和 BOOT0，运行时禁止切换。两个模式下 `RCC+0x30` 和 SYSINFO 均报告 100000000 Hz。直通仍须提供 100 MHz 外部时钟。只输入 25 MHz 并关闭 PLL 会使 UART、CLINT 与软件时限失配。没有动态调频功能。

[ClockSystem](clock.md) 检测 PLL 活动与频率比，首次放行前包含 20.48 µs 保护期。故障锁存到 POR。没有模拟 LOCK 信号。独立 40 kHz 输入供 RTC、IWDG 使用。PLL 监测依赖 CLKIN 继续工作。直通模式停主钟时，已启动的 IWDG 能异步请求复位并释放 PAD，主钟恢复后 Darch 重新从 XIP 启动。LSI 也停止时无独立失钟保证。

## 14　QSPI 安全启动

[Flash 控制器与寄存器](../Peripheral/spinal/Peripheral/Flash/README.md) 在 MPW 模式始终以 25 MHz 完成 NOR 初始化和首次取指。`0x4000E020` 默认 `0x001`，写 `0x100` 选择 50 MHz 并将接收采样推迟一个系统周期。仅 BOOT0=0 可整字配置，分频和相位整帧锁存。原引导 ROM、Flash 编程密钥、软件触发编号及编程端口不变。

[测试固件](test/board.S) 把切档代码复制到 SRAM，通过两个相距 64 B 的非顺序字校验新档。校验失败时先恢复 25 MHz 再返回 XIP。该程序用于板级开发验证，正式用户固件须主动调用对应流程。芯片没有自动鉴别损坏镜像或切换到备用镜像的功能。四线稳定顺序数据段在 25/50 MHz 分别为 32/16 系统拍每字，理论上限 12.5/25 MB/s，实际还包括命令和等待。

[RTL 测试摘要](reports/rtl.rpt) 覆盖以下边界。

1. 工艺 PAD 四态模型逐位检查 46 路输入、输出、释放、开漏和争用共 322 项。负例故意制造 46 次冲突，Icarus 的输入 PAD 转为 inout 提示来自工艺弱拉网络。
2. 两种时钟启动各验证冷启动、NRST 与 IWDG 三次取指。使用真实 CPU、两块 SRAM 行为模型、13 ns 数字返回延迟，检查 GPIO40、TAMPER 清除和备份保持。另注入高速读错，检查从 SRAM 恢复低速。独立 PLL 试验覆盖无活动、偏频、停高停低、失电和 POR 恢复。
3. 单线及四线 NOR 在 10.5 ns、13 ns 返回延迟下分别测试全部返回延迟和仅数据延迟，8 组均通过。50 MHz 过早采样的反例能检出错位。通过旧版 XIP、编程、WIP、超时和 BOOT0 恢复测试。
4. 直通模式无 NOR，真实 ROM 以 115200 8N1 就绪，坏 CRC 返回 NAK，重传后跳转 SRAM 并发送 `K`。另跑三档原 SoC、三档第二主机及 100 MHz 写阻塞共七组 CPU 回归。旧版 SoC 的 50/80 MHz 结果不代表 MPW 运行档位。

[零延迟门级回归](reports/gate.rpt) 使用完整映射的 ChipTop、工艺标准单元功能模型、真实 PAD 模型、PLL 行为模型及同一份 CPU 固件。直通和 PLL 分别在 168.458 µs 和 191.183 µs 验证完首轮启动、SRAM 切档校验、GPIO 签名及 NRST 隔离。PLL 电源仅在仿真中施加理想值。未加载 SDF，也未在门级重复全部三轮复位。

## 15　全芯片 ECC 综合和布局规划

采用 ECC v0.2.0a1、DELAY 4、ICS55 9T，使用本地 SS 1.08/2.97 V、125 °C 工艺库。使用原始 RTL 映射，结构检查报告 0 个问题。PLL、ROM 和两块 SRAM 以 LEF/Liberty 抽象宏计入。PLL 无完整内部时序弧。

| 映射组成 | 面积 µm² |
|---|---:|
| 124,523 个标准单元，含根门控和 17 个外设门控 | 449,376.84 |
| 两块 SRAM 与 ROM | 118,163.85 |
| 本地 PLL | 24,000.00 |
| 46 个双向、9 个输入、1 个时钟 PAD | 204,345.00 |
| 合计 | 795,885.69 |

技术映射面积包含信号 PAD，未计后端插入的供电 PAD、填充、物理间距及布线。ECC 无固件活动波形的功耗估算为 4.8518 mW，未包含完整 PLL 模拟功耗、封装和板级耗电。不能据此与历史 MPC 用户宏直接作功耗对比。

### 两种裸片试排

同一份映射网表按固定边长试排，禁止自动扩大版图。标准单元需求面积为 449376.84 µm²。总行占用率以 DEF 的所有行面积为分母，可用行占用率按 ECC 扣除固定单元等占用后的面积计算。选型采用后者。

| 指标 | 1.3 × 1.3 mm | 1.4 × 1.4 mm |
|---|---:|---:|
| 裸片面积 | 1.69 mm² | 1.96 mm² |
| 规划核心面积 | 1.039176 mm² | 1.251936 mm² |
| 可用行面积 | 0.859762 mm² | 1.068512 mm² |
| 总行占用率 | 50.73% | 40.91% |
| 可用行占用率 | 52.27% | 42.06% |
| 常规 PAD 中心间距 | 56 µm | 61 µm |
| 四宏重叠 / 越界 | 0 / 0 | 0 / 0 |
| 五条 MET4 环网逐网检查的邻接处 | 733 | 431 |
| VDD / VSS 水平 RDL 分段 | 12 / 11 | 13 / 12 |
| ECC 原始预览 | [PNG](reports/die1300.png) | [PNG](reports/die1400.png) |
| 试排结果 | [标注图](reports/die1300.svg) · [引脚](reports/die1300.csv) · [数据](reports/die1300.json) | [标注图](reports/die1400.svg) · [引脚](reports/die1400.csv) · [数据](reports/die1400.json) |

![1.4 mm 的 ChipTop 布局规划，基于实际 DEF](reports/die1400.svg)

图中绿色为 GPIO，橙色为 QSPI，紫色为专用输入与 PLL，深色为供电，蓝色块为存储宏，浅色横线为 RDL 示意。数字对应封装位置草案。后续优先用 1.4 mm 验证布线和供电余量，1.3 mm 可缩小 13.78% 面积，两者尚未经过详细布线与封装审批。

两版各有 12 个宏电源地端口、8 个核心供电 PAD 端口通过 ECC 连接检查，未解析项为零。四组供电共 16 个供电落点。审计逐个核对 56 个信号 PAD、供电位置、宏放置、环网 MET4 接触与 RDL 过孔。`unplaced_io_pins=56` 记录外部逻辑端口没有独立布线形状，实际对应的 56 个 PAD 实例已固定。`unplaced_std_cells=124523`，尚未执行标准单元放置。不能由这些检查推出完整物理导通或可布通。

首轮 MET4 间距 10 µm 的 1.3 mm 试排生成了 DEF，但后续几何快照占用过多内存，已中止。另一轮同时放宽多层间距的配置未完成供电生成，不作比较。最终两版统一采用 MET3、MET4、MET5、T4M2、RDL 间距 10.8、20、16、16、90 µm，宽度 1、1、1、6、35 µm。该网格的供电裕量仍须按实际负载复核。

### 时序和签核边界

- [ECC 综合报告](reports/synthesis.rpt) 的最差建立/保持为 −1.814/−0.419 ns，电气违例 8,800 项，其中电容 27、扇出 126、转换 8,647。输入至输出负裕量覆盖 40 条 BKIN 到 GPIO 以及 6 条 POR 到 Flash，寄存器到输出另有 ATIM 到 GPIO，最差 −0.620 ns。155 条寄存器保持违例在 SRAM 接口。未屏蔽路径，也没有套用旧 MPC 的层级修复脚本。
- [独立 OpenSTA](reports/modes.rpt) 将直通和 PLL 拆开，用 11.4451 pF 示例负载、SS/FF 两角、理想时钟检查。快角最差 −0.0351 ns，涉及 PLL 计数同步和复位释放等，慢角 BKIN 最差 −0.0140 ns。直通有 21 个未时钟化引脚、122 个未约束端点，PLL 模式有 91 个未约束端点。直通禁用 PLL 后部分监测寄存器没有活动时钟。仍须审查其他端点、同步链、异步复位和多位数据路径。脚本保留失败退出码。
- 这两组 IO 时序假设不同。后续按真实 NOR 输出延迟、PAD、封装及板级走线分别约束 QSPI 数据、SCK 和方向切换，分配 BKIN 关断上限。尚未完成标准单元布局、CTS、信号布线、寄生提取、DRC/LVS、EMIR、模拟隔离和工厂签核。
- `PLL_TOP` 的三对电源本次按共用 1.2 V 核心网试排，只验证几何连接可行性。是否允许共网、独立模拟供电、去耦、防护和隔离距离均需宏方确认。当前工厂包缺少 PLL、两块 SRAM 和 ROM 的 GDS。需确定宏合并及最终复核责任，按[工厂 ROM 说明](https://factory.openecos.com/ip/rom)申请写入与 `boot/build.sh` 生成的完整 `.romcode` 一致的版图。

## 复现

在仓库根目录加载项目的 SpinalHDL、Icarus、sv2v、RISC-V 工具和 ICS55 v2 PDK。`mpw/prepare.sh` 可用 `ICS55_PLL_ROOT` 读取已有授权视图，默认取 [PLL_V02p2 固定提交](https://github.com/openecos-projects/ics55_ecos_pll/tree/ada5bed6c7997c6737af173830a23ab1b43caf19) 并校验摘要。工艺库与生成物留在本机。保持大型 ECC 与门级仿真串行，避免峰值内存叠加。

```bash
source mpw/env.sh
mpw/prepare.sh
mpw/check.sh
Peripheral/spinal/Soc/test/check-atim.sh
work=$(mktemp -d "$PWD/Peripheral/spinal/target/mpw/run-XXXXXX")
# 当前环境需能调用 ecc、yosys 等工具，见仓库首页。
mpw/backend/run.sh "$work/chip"
mpw/test/gate.sh "$work/chip"
python3 -B mpw/test/audit.py "$work/chip/default/04_post_floorplan_ecc/output/ChipTop_post_floorplan.def.gz" "$work/chip/bond.csv"
mpw/backend/modes.sh "$work/chip"
```

对已有完整工作区，先核对工艺库和 RTL 输入摘要，再用 [trial.sh](backend/trial.sh) 从综合步骤之后创建新尺寸的工作区。脚本不会覆盖原有试验。详见 [DEF 审计方法](backend/audit.md)。
