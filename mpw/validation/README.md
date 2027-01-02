# ECOS32V003 数字系统和官方宏验证

[当前 RV32IMA 集成回归](integration.md)通过默认和流水线两套配置的 14 组整机测试，以及双模式零延迟综合后启动。[本次记录](../reports/validation/rv32ima.json)保留综合后时序违例及未完成的整片等价检查。当前回归与原 RV32IM 物理证据分开记录。后者的 [100 MHz 时序候选](../reports/validation/timing-driven/pwm/README.md) 已完成 9 份 SPEF 提取和 13 角 STA。独立 OpenSTA 的 52 组建立与保持检查通过。原厂库 ECC 的 4 个角仍有外部端口建立违例。参见[复现步骤](timing.md)与[第一轮 CTS 对照](../reports/validation/timing-driven/README.md)。下文保留旧版 CPU 诊断样本的运行记录。

换机请先阅读[仓库首页](../../README.md)。已有快照可以从 `preplace` 或 `rcx` 开始。重新生成的 Floorplan 请用 `--fresh` 校验本次输入。

本轮固定已有 MPW 功能和时钟配置。外部提供 POR、NRST、LSI 和参考时钟。保留两块 OpenECOS SRAM、`PLL_V02p2` 以及 ICS55 标准单元和 IO 库。与 [A-IP](aip.md) 的接口只做只读核对。ADC、TouchKey、USB 跑数字对端测试，不将其模拟部分计入本轮通过项。

## 两种启动配置

| 入口 | ROM 来源 | 测试用途 |
|---|---|---|
| `mpw/prepare.sh` | 原 1024×32 编译宏 | 复现已提交的 ChipTop 结构及历史 ECC 案例 |
| `mpw/prepare.sh --logic` | 同一份 `boot/isp.S` 作为常量译码和同步输出寄存器 | 没有可用 ROM 硬宏时验证完整数字启动，不下载或链接厂商 ROM |

两条路径均由原 CPU 私有译码访问，地址、BOOT0、R 通道停顿语义、写拒绝、4 KiB 容量和 115200 8N1 协议一致。逻辑版在生成 RTL 时嵌入小端镜像，空余字读零，不依赖运行时 `$readmemh`、Flash 或预写 SRAM。`mpw/validation/boot.sh` 单独检查全部 1024 字、错误请求和背压，再用 Yosys 综合复测，最后通过完整 ChipTop 双时钟模式 XIP 及 UART 启动测试。逻辑版与原版的硬件网表不同，原四宏后端结果只能用于原版。

## 验证层次

1. [PLL](pll.md) 校验固定文件摘要、两个 Verilog 视图、LEF、三个 Liberty 角，按具名端口验证使能、供电、分频、旁路、非法配置和恢复。另用 `mpw/test/clock.sh` 检查真实控制器与失钟注入。PLL 模型参考停振后可能继续输出，不能代替故障注入、锁定时间和抖动验证。
2. [SRAM](sram.md) 对每个深度检查全部 8 个角和三个 Verilog 视图。用厂商主模型验证端口 March C−、全部单比特写掩码、背靠背操作、禁用保持及故障检测。再经 AXI 适配器、CPU 和 DMA 做总线级和固件级交叉测试。
3. [破坏性 SRAM 固件](memory.S) 由模拟 NOR 启动，分别复制位置无关的 March 程序到对侧 Bank。先从 SRAM1 检查 SRAM0，再从 SRAM0 检查 SRAM1，最后在 `0x10001FFC` 与 `0x10002000` 做字节和半字掩码回读。GPIO C 依次给出 `61`、`62`、`63`，错误为 `EE`。仅用于独立测试，不可在有有效数据的应用中直接执行。
4. `boot/test` 和 `boot/flash` 复测原有串口协议、异常隔离、擦除、DMA 双缓冲写入与读回、重启 XIP。相关回归仍使用历史 MacroTop 仿真环境。ChipTop 的 PAD 验证另跑主程序和无 NOR 恢复程序，二者不能互相替代。
5. ECC 使用已有的 1.4 mm 工程检查点，不更改封装。预布局、放置及后续步骤分别记录退出状态、时序与结构。门级程序使用同样的 13 ns NOR 对端，检查双 Bank、GPIO 签名和 NRST 隔离。物理填充与角单元只有空端口，功能单元使用对应工艺模型。零延迟回归不包含 SDF。

## 本轮证据

- [官方宏与独立启动回归](../reports/validation/macros.rpt) 使用两个 SRAM 实例，正常用例共 742400 次操作，其中有效读 368640 次、单比特掩码写 327680 次。8 个独立故障均由数据比较检出。Darch 程序在两种时钟模式下都完成了全部 5120 个字的 March C−。逻辑 ROM 生成的 4096 字节填充镜像与原有 `boot/isp.S` 对应的工厂输入逐字相同，编译器输出的程序为 420 字节。两种模式分别从 BOOT0 启动，在没有 NOR 的情况下先拒绝错误 CRC，再接受重传，最后跳转到 SRAM 并通过 UART 输出 `K`。
- [数字回归](../reports/validation/digital.rpt) 汇总 16 个模块目录的独立测试、5 类 IO、互联、扩展资源、7 组 CPU、双看门狗、备份域、三类数字前端、三档 Flash 和 5/10 Mbaud 烧录。回归摘要按用例分段，检查数包含总线握手和多频率重复场景。历史 MacroTop 的串口烧录和独立 ChipTop 的无 NOR 救援分别验证，不能推断所有固件均已在所有网表和模式复测。
- 原四宏工程的 [Sizer](../reports/validation/preplace.json) 保留 138286 个实例，在 126 条网络上增加 510 个缓冲器，未移除或移动固定单元。[CPU 放置](../reports/validation/placement.json) 报告未放置标准单元数为 0，[放置预览](../reports/ChipTop_placement.png) 来自 ECC 原始输出。两个步骤都对 DEF 和电源环做了二次审计。`unplaced_io_pins=56` 是逻辑外部端口没有单独布线形状，固定信号 PAD 仍为 56 个。
- 第一轮 CTS 在静态时钟选择器处停止，仅识别 390 个普通端点和 0 个宏端点。`checkpoint.py` 从映射网表定位选择器，在其输出补建 `system` 时钟根，保留原 CLKIN、PLL、LSI 时钟。修正后的 [CTS](../reports/validation/cts.json) 覆盖 18432 个端点，含三块存储宏，插入 946 个时钟单元。[CTS 预览](../reports/ChipTop_cts.png) 与[合法化结果](../reports/validation/legalization.json) 仅用于工程检查。系统和外部时钟树偏斜分别为 1.7275 ns 与 0.1008 ns，均超过 0.08 ns 目标，核查脚本有意返回 1。PLL 和 LSI 子树分别为 0.0279 ns、0.0313 ns。此处偏斜为 CTS 内部模型，不能代替提取后的多角 STA。静态选择的路径关系、两种模式单独传播和异步域仍需签核。

### 布线和物理验证的适用范围

[门级回归](../reports/validation/gate.rpt) 对预布局和 CTS 后网表分别以直通、PLL 模式运行 CPU，全部验证 GPIO、双 Bank、QSPI 变速、NRST 隔离。[时钟端点](../reports/validation/macro-clock.csv) 由 ECC 本次 CTS 输出，覆盖全部存储时钟的双边沿。CTS、合法化与路由后 Verilog 解压后使用同一 SHA-256，门级结果仅说明零延迟功能。

| 检查 | 本次记录 | 范围 |
|---|---|---|
| [路由](../reports/validation/routing.json) | 活动网络连通，同网及跨网违例均为 0 | 由合法化检查点开始的诊断运行 |
| [填充](../reports/validation/filler.json) | 225295 个物理填充单元，未填位置为 0 | 填充版图与信号网络检查 |
| [ECC LVS](../reports/validation/lvs.rpt) | 365036 个实例，126187 条网络，56 个信号端口，信号及 VDD、VSS 开短路均为 0 | ECC 的 DEF 与网表比对，未做晶体管级 GDS LVS |
| [ECC DRC](../reports/validation/drc.json) | 0 项 | 工具内置规则，不替代代工厂检查 |
| [天线](../reports/validation/antenna.json) | 检出 0 项，15 个引脚缺少天线数据 | 需要完整宏数据复核 |
| [Kepler Formal](../reports/validation/post_route_lec.json) | `proven`，19145 个公共输入、54441 个公共输出 | 仅比较合法化与填充后网表，PDBSDU、PLL_TOP 等存在库函数缺口，不证明 RTL 至门级等价或宏内部模拟行为 |

[布线预览](../reports/ChipTop_routing.png) 和[填充预览](../reports/ChipTop_filler.png) 来自 ECC。另有 [KLayout 读取 GDS 渲染的金属层](../reports/ChipTop_filler.gds.png)，使用 `klayout` Python 包 0.30.14 和 `render.py`，仅显示 MET1～MET5、T4M2、RDL。渲染前检查 [merge 摘要](../reports/validation/filler.merge.json) 中的文件哈希。403 个单元已合入，两个 SRAM、原版 ROM 和 PLL 均缺 GDS，状态为 `partial`。该文件不能用于流片。厂商模型、PDK 和整片 GDS 均不入库。

### 整条网表链的补充复核

[额外的 Kepler 对比](../reports/validation/floorplan_to_filler.json) 以原 `post_floorplan` 为起点、填充后的网表为终点，覆盖 Sizer 插入缓冲、CPU 放置和 CTS 优化。原版 `PVDD2`、`PVSS2` 的 Liberty 未提供 VDDD/VSSD 物理引脚，首次加载失败。[脚本](lec.py) 仅在临时副本将 4 路 VDDD 和 4 路 VSSD 的纯供电连接转换为与 Sizer 输出一致的无信号端口形式，并核对转换数量和原网表哈希。功能逻辑对比返回 `proven`。这些供电网由 DEF/LEF 审计单独检查，不能从逻辑等价结论推出电气正确性。

### 本轮停止点

旧版诊断样本的正式 RCX 没有完成。8 线程时 4 GiB 交换空间仅剩约 31 MiB，单线程重跑在 `VarProcessor` 阶段仍只剩约 244 MiB，已停止以保护宿主机。没有产生可验收的 SPEF。提取后多角 STA、功耗、EMIR 和最终 harden 均未通过验收。当前 GDS、LVS 和 DRC 仅供工程诊断，两个时钟偏斜目标、时序优化、天线数据和宏视图缺口都需关闭。没有设置新时序例外。

## 复现

项目的 JDK、sbt、Icarus、Yosys、OpenSTA、Verilator、RISC-V binutils 和 ICS55 PDK 按 [MPW 说明](../README.md) 准备。`run.sh` 输出逐项日志及退出码。MMIO 形式验证需要 SymbiYosys、ABC 和 Boolector，RV32A 固件需要支持 `rv32ia_zicsr` 的 binutils。`SOC_JOBS` 默认为 1，可增加整机并行数。MPC 兼容检查使用 User Kit 指定的 Verilator 5.050、`pyslang==12.2.0` 和 zlib、lz4 开发库。所有测试只在本机仿真，不访问串口硬件。

```bash
mpw/validation/run.sh
```

只验证无 ROM 宏的启动和官方 PLL、SRAM 时，可直接使用以下子集。

```bash
source mpw/env.sh
mpw/validation/boot.sh
mpw/validation/pll.sh
mpw/validation/sram.sh
mpw/test/clock.sh
MPW_LOGIC_BOOT=1 mpw/validation/memory.sh
PLL_MODE=1 mpw/test/isp.sh --logic
```

### 继续已有物理检查点

使用与 `mpw/reports/die1400.json` 匹配的原始 `post_floorplan` 工作区及其对应的原始 `rtl/` 快照。`continue.py` 核对 DEF、RTL 和时序文件，并给 5 个数字角显式绑定 IO、存储和 PLL 视图。PLL 缺 −40°C 慢角和 125°C 快角专用库，WCL/ML 暂复用 max/min 管脚视图。缺失的 PLL 内部时序弧仍然缺失。工具使用固定的官方发行包和 SHA-256，`tools.sh` 只向本地 `target/` 安装。关闭离线回放数据捕获，保留步骤日志和检查。最初填充阶段附带时钟树可视化的 RCX 进程收到 SIGKILL。复测设置 `geometry.clock_tree=false`，填充、LVS、DRC、天线和 LEC 通过。正式 RCX 单独执行，未以可视化结果代替。

```bash
source mpw/env.sh
# 先加载 ECC 工具链并按首页步骤准备工作区。fp 指向新建工程的 default 目录。
fp="$run/chip/default"
python3 -B mpw/validation/continue.py "$fp" "$run/backend" --fresh --to diff_sizing
python3 -B mpw/validation/checkpoint.py "$run/backend/flow" diff_sizing tree
```

如果时序驱动布局的在线图数据超过本机内存，在 `preplace` 状态为 `Success` 后可单独运行下列诊断。该模式以 CPU 做放置，关闭放置过程的时序目标。`checkpoint.py` 要求来源步骤已成功且 DEF 审计通过。直接从放置进入 CTS 的试验未执行 `diff_sizing`，须单列，不能用作完整流程签核。

```bash
mpw/validation/cpu-place.sh "$run/backend"
python3 -B mpw/validation/checkpoint.py "$run/backend/cpu" placement tree
```

首轮时序驱动放置及差分尺寸优化均在大型在线时序图生成时持续换页，已中止，对应工作区保留失败状态。上述诊断未改变已有裸片大小、PAD 分配或宏位置。通过 `python3 -B mpw/validation/verify.py "$run/tree/flow" cts` 复核四棵时钟树，单独检查三个硬宏时钟归属。`timing_optimization` 的 Sizer 在外部 `clkin` 缺少可用布线形状时报 GRT-0042，随后报 EST-0005。该步骤未通过。可用 `python3 -B mpw/validation/checkpoint.py "$run/tree/flow" legalization routing` 单独测试合法化后的路由，不继承失败的时序优化结果。

路由阶段保留正式 RCX，低内存配置将 `rcx.thread_num` 设为 1。在已有合法化、路由和填充结果时，可运行 `python3 -B mpw/validation/lec.py "$fp" "$run/routing/flow" "$run/proof"` 复核两端的逻辑。用 `python3 mpw/validation/render.py "$run/routing/flow/02_filler_ecc/output/ChipTop_filler.gds" preview.png` 渲染。

在 Icarus 环境中对已成功的物理检查点执行 `STAGE=preplace mpw/test/gate.sh "$run/backend" flow` 或 `STAGE=cts mpw/test/gate.sh "$run/tree" flow`。默认同时验证直通和倍频两个模式。顶层引用的网表、CPU、固件、IO 库和时钟配置必须与被测版本一致。
