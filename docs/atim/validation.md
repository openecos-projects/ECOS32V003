# ECOS ATIM 独立 IP 验证记录

适用范围为功能规格 v0.16、微架构 v0.15 与 [独立实现](../../Peripheral/spinal/Peripheral/Atim/)。AXI4-Lite 顶层为 `AxiLite4Atim`，生成实例基址为 0，集成时可改为任意 4 KiB 对齐基址。本页记录独立 IP 的验证结果。实际 SoC 使用 `0x40008000`，见[整机测试](soc-test.md)。

## 复现

在仓库根目录运行。需要 JDK 17、sbt 1.10.2、Icarus Verilog 12.0 和 Yosys 0.52。Scala 及 SpinalHDL 版本由工程锁定。基础检查包含重新生成 Verilog、死区归纳证明、三档 RTL 仿真和通用综合结构检查。

```bash
Peripheral/spinal/Peripheral/Atim/test/check.sh
```

工艺验证还需要匹配的 `yosys-abc`、OpenSTA 2.0.17 和本地授权的 ICS55 9T SVT Liberty 文件。下面是本机目录示例。设置 `LIBERTY` 启用映射、建立时间和功能网表检查，另设 `FAST_LIBERTY` 启用快角保持时间检查。脚本使用 9T SVT 的缓冲器名称，路径使用无空格的绝对路径。

```bash
pdk=${ICS55_SVT_LIB_DIR:?请指定本地 ICS55 9T SVT Liberty 目录}
export LIBERTY=$pdk/ICsprout55_9TSVT_ss_v1p08_125c_basic_nldm.lib
export FAST_LIBERTY=$pdk/ICsprout55_9TSVT_ff_v1p32_-40c_basic_nldm.lib
Peripheral/spinal/Peripheral/Atim/test/check.sh
```

生成文件在 `verilog/AxiLite4Atim.v`，检查产物在 `Peripheral/spinal/target/atim/`。`proof.log`、`synth.log`、`timing.log`、`hold.log` 分别记录证明、综合、建立与保持检查。网表与由工艺库生成的功能模型只在本地使用。未设置相应工艺变量时不会刷新工艺报告。

## 实际运行结果

| 层次 | 判据 | 结果 |
|---|---|---|
| SpinalHDL 1.15.0 | 编译、展开、生成独立顶层，无 GTIM 依赖 | 通过 |
| 死区参考模型 | 0、1、2、40、255、256、32767、32768、65535 拍，双向切换、短脉冲、取消、运行中改写及随机激励 | 1,852,821 拍通过 |
| 死区安全属性 | 复位起始，允许任意方向、使能和 16 位延迟。归纳检查主互补互斥、导通方向及非零延迟首拍禁止 | Yosys SAT 归纳通过，精确等待时间由仿真核对 |
| 外设 RTL | 50、80、100 MHz 分别生成 RTL，含两轮六步换相、悬空相与停钟刹车 | 每档 69,323 个周期、17,755 项检查通过 |
| Yosys | 层级、逻辑一致性、锁存器检查 | 0 个结构问题 |
| 100 MHz 映射后功能 | AXI、32 位 CNT、死区、停钟 BKIN、BIF 中断定向用例，随后随机输入逐拍比对端口 | 2,048 拍一致，含 MOE 和过捕获输出，无未知输出 |

## 回归覆盖

| 文件 | 覆盖内容 |
|---|---|
| [atim_tb.sv](../../Peripheral/spinal/Peripheral/Atim/test/atim_tb.sv) | AW/W 先后与同拍、R/B 背压、SLVERR、DMAR 读写排序与越界、1/18 项回绕、保留字节、四组 IRQ 和七路 DMA、CNT 极值、中心对齐、RCR、PSC、OPM、预装载 |
| [inputs.svh](../../Peripheral/spinal/Peripheral/Atim/test/inputs.svh) | 16 档滤波乘三种 CKD、128 个共享采样相位、档位 2 的 16 个亚周期相位和三种脉宽、PWM 输入 1000/250 拍、四档捕获分频、TI1S、TRC、ETR、ITR、编码器双跳与反向 |
| [outputs.svh](../../Peripheral/spinal/Peripheral/Atim/test/outputs.svh) | 三对交错死区、CH4、两种 BKIN 极性、停钟保持、释放中再故障、AOE、手动恢复、512 组通道 1 输出控制组合、锁级、PWM、COM、快速输出、ETRF 清除；运行中重复触发及 OPM 停止同拍触发（PWM1/2，死区 0/2 拍，检查主、互补、CH4、TIF、IRQ、DMA） |
| [collisions.svh](../../Peripheral/spinal/Peripheral/Atim/test/collisions.svh) | 捕获与写 CNT 或复位同拍、预装载与更新同拍、SR 清除与新事件、故障期间 COM/UEV、256 次随机字节合并 |
| [deadtime_safety.v](../../Peripheral/spinal/Peripheral/Atim/test/deadtime_safety.v) | 独立死区模块的安全属性。证明在离散时钟模型中执行，未证明模拟异步路径或整块 ATIM 等价性 |
| [gate_tb.sv](../../Peripheral/spinal/Peripheral/Atim/test/gate_tb.sv) | 对 RTL 与综合网表重放相同序列，比较有效应答、握手、七路输出与使能、TRGO、IRQ 和 DMA |

## 工艺估算与时序预算

在 Yosys 0.72+141、OpenSTA 3.2.0 下复测，旧 8 ns ABC 配置从 AXI 读地址到 TRGO 的建立裕量为 −0.573 ns。当前[映射脚本](../../Peripheral/spinal/Peripheral/Atim/test/map.abc)使用两轮 `dc2`、四输入切割和 7.4 ns 的映射目标。固定生成 RTL 的相对路径，避免工作目录名影响映射。时钟、IO 延迟、负载与不确定度保持原值。SS 建立最差 +0.506 ns，寄存器间 +1.187 ns。FF 保持最差 +0.015 ns，寄存器间 +0.019 ns。面积 22,233.96 µm²。2,048 拍 RTL 和网表端口比对一致。

### 早期工具链记录

首次以 10 ns 映射目标运行时建立裕量为 −0.015 ns。将 ABC 优化目标收紧到 8 ns，保持 STA 约束不变，使用同一份 RTL 复测。

Yosys 和 ABC 在 SS 1.08 V、125 °C 映射，统计总标准单元面积 **22,346.28 µm²**，包含输入同步器及映射时增加的输出缓冲。面积不含布线、时钟树、PAD、填充和利用率余量。使用同一网表在 FF 1.32 V、−40 °C 检查保持时间。

| 100 MHz 预布局检查 | 最差裕量 | 寄存器间裕量 |
|---|---:|---:|
| SS 建立 | +0.521 ns | +1.516 ns |
| FF 保持 | +0.010 ns | +0.016 ns |

[时序脚本](../../Peripheral/spinal/Peripheral/Atim/test/timing.tcl) 采用 10 ns 理想时钟、建立不确定度 0.25 ns、保持不确定度 0.05 ns、同步输入延迟 1 ns、输出最大延迟 1 ns、最小延迟 −0.1 ns、20 fF 负载。以上为本次独立 IP 检查的假设。最差建立路径从 AXI 读地址到 TRGO，最差保持路径到 `dmaCapture[0]`。保持余量只有 10 ps，接入实际接收寄存器、时钟树和走线后必须重新分析。

## 回归发现与边界

- 半字写入测试发现初版 WSTRB 掩码顺序颠倒。已修正，并增加全部 16 种选通组合和保留字节不推进 DMAR 的检查。
- 映射仿真发现同时配置 BKE 和 BKP 会误锁存故障。改为先译码再分别寄存高、低有效使能，同一用例已通过。
- 无输出缓冲时，快角 DMA 输出保持裕量曾为 −0.040 ns。工艺映射为 AXI、DMA 和通道输出加入缓冲，保持原约束复测通过。单独使用生成的 RTL 不会自动插入这些工艺缓冲。
- Icarus 不支持厂商模型中的延迟引脚时序检查。门级仿真使用 Liberty 导出的零延迟功能模型，无 SDF。STA 使用 Liberty 时序表。
- Q1～Q5 中的系统条件仍待集成确认。未进行布局布线、全角签核、CDC/RDC 签核、MTBF 评估、异步引脚最小脉宽或 BKIN 至功率级的实测。DMA 采用逐拍请求，未验证实际 DMA 控制器的接收能力。当前数据不能作为量产频率或故障响应承诺。
