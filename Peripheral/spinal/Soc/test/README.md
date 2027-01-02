# ECOS32V003 双主机互联和 20 KiB SRAM

`Soc` 增加 `boot0` 输入。低电平从 Flash 启动，高电平时 CPU 首个 XIP 页映射至 [Boot ROM](../../../../boot/README.md)。`MemoryFabric` 包含两个 SRAM 控制器及 `SystemFabric`。`SystemFabric` 对四个共享目标分别仲裁读地址和写地址，SoC 另为 CPU 启用 [PLIC/CLINT 私有分支](interrupts.md)，每个发起端每方向最多一笔在途，写数据路由深度为 1，写数据归属保持至 WLAST 握手。两个发起端都使用固定 ID 0，目标侧的 ID 位区分来源。CPU 封装将返回 ID 还原为 0，测试会检查 Darch 请求 ID。若 CPU 将来支持不同 ID，须一起修改封装和返回路由。

| 目标 | 地址区间 | 说明 |
|---|---|---|
| SRAM0 | `0x10000000`～`0x10001fff` | 2048×32，11 位字地址 |
| SRAM1 | `0x10002000`～`0x10004fff` | 3072×32，12 位字地址，最大有效索引 3071 |
| Boot ROM | `0x1FFF0000`～`0x1FFF0FFF` | CPU 私有，4 KiB 同步只读宏 |
| Flash XIP | `0x20000000`～`0x20ffffff` | BOOT0=0 时只读，写返回 SLVERR。BOOT0=1 时 CPU 首页访问 ROM，其他 XIP 请求返回 SLVERR |
| Flash 编程 | `0x4000E000`～`0x4000EFFF` | 仅 BOOT0=1 允许提交命令，使用 [24 位物理偏移](../../Peripheral/Flash/README.md) |
| 预留 | `0x30000000`～`0x307fffff` | 未接入 PSRAM，互联访问返回 DECERR，DMA 配置错误码为 3 |
| CLINT | `0xE0001000`～`0xE0001010` | CPU 私有，MTIME、MTIMECMP、MSIP |
| PLIC | `0xE1000000`～`0xE1200004` | CPU 私有，离散寄存器之间的空洞返回 DECERR |
| MMIO | `0x40000000`～`0x4003ffff` | 共享 ID 移除、突发拆分及二级译码，ATIM 位于 `0x40008000`，RCC 位于 `0x40009000`，[WWDG](../../Peripheral/Wwdg/README.md) 位于 `0x4000A000`，[CRC](../../Peripheral/Crc/README.md) 位于 `0x4000C000`，[事件矩阵](../../Peripheral/Event/README.md) 位于 `0x4000D000`，SysTick `0x40007000`，IWDG `0x4000B000`，RTC、BKP、PWR 依次位于 `0x40014000`、`0x40015000`、`0x40016000`，SYSINFO `0x40017000` |

SRAM1 的地址先检查范围再减去基址，避免把容量向上取整为 16 KiB。两组 SRAM 都保留单端口读写调度、寄存命令与寄存返回值。发起端须遵守 AXI 4 KiB 边界规则。当前边界均按 4 KiB 对齐，互联不拆分违例突发。旧 2 KiB 宏仅用于历史对照实验。

`Soc` 在 `0x40002000` 接入[八通道 DMA](../../Peripheral/Dma/README.md)，执行引擎在发起读取前检查源和目标。`SocWithMaster` 省略 DMA，保留该地址空洞并引出第二主机端口用于独立压力测试。

[RCC](../../Peripheral/Rcc/README.md) 为 17 个外设提供门控时钟和单独复位。系统复位后先同步释放，再启动 CPU。整机脚本包含门控和缓冲单元的仿真模型，生产综合使用 ICS55 标准单元库。默认固件另检查软件重启、隔离复位及 DMA 保护。测试主机还检查 MMIO 读响应背压期间复位拒绝和时钟保持。

## 回归

[第十、十一阶段](backup.md) 记录 RTC、BKP、PWR 和可选 ADC、TouchKey、USB 数字接口配置。当前默认 MPC 配置为 40 GPIO、99 槽 MUX、17 路门控，备份域使用逻辑保持，外部参考时钟和模拟适配器另行验证。

[第六阶段资源扩展](expansion/README.md) 说明 256 KiB MMIO、分组中断和多实例预留。当前已接入 GPIO B/C、EXTI、SYSINFO 和全部六个增量通信及定时器实例，参见[第七至九阶段验收](c8.md)。未实现页保持 DECERR。

[定时器和系统回归](system.md) 覆盖 GTIM、ATIM、18 路真实中断、嵌套、CLINT 连续节拍、DMA 和总线异常。主机返回口将 DECERR 的 RDATA 固定为零，避免另一主机的活动数据在背压期间透传。GPIO、UART、MUX、GTIM、SPI、I2C 页内的未映射寄存器字返回 SLVERR，未映射页返回 DECERR。混合有效和非法字的突发不会撤销已经提交的有效写。

[GPIO、MUX、USART、SPI 和 I2C 专项回归](io/README.md) 记录寄存器、外部对端、三档 RTL 和单独映射时序。整机固件另包含 [IO 与 PLIC 检查](io/extended.S)，在开启全局中断前依次检查 ID 1、2、4、5 的领取、清源、完成和 RCC 局部复位。

从仓库根目录运行。工具为 JDK 17、sbt 1.10.2、Python 3、sv2v、GNU RISC-V binutils、Icarus Verilog 和 Yosys。可通过 `RISCV_PREFIX` 指定交叉工具前缀。

```bash
Ecosip/fetch-sram.sh
Peripheral/spinal/Soc/test/check-atim.sh
```

- 生成 `Soc`、`SocWithMaster`、`SystemFabric` 和 `MemoryFabric`。用宏桩和真实 CPU 检查两个 SoC 层级，仿真使用 `Ecosip` 的两份厂商行为模型。
- `bench/xbar/sim.py --production` 对生成的互联检查读写轮询、4,096 笔随机等待事务及响应保持、突发、DECERR、SLVERR、阻塞 Flash 与独立访问。对含 SRAM 的系统测试交换主机读回、Bank 竞争与并行、原 2 KiB 分界及新 Bank 边界。
- 默认 `Soc` 先验证 GTIM 停钟期间的矩阵事件不重放，再从 GPIO13 同时启动两只定时器，由两个 TRGO 分别触发 DMA 请求 20、21。第二主机顶层没有 DMA，跳过该用例。默认配置预留 ADC 触发输出，`SocWithFrontends` 实际接入 ADC 数字控制器。
- `irq_bus_tb.sv` 和整机固件验证 [PLIC 和 CLINT](interrupts.md)。外部中断必须先配置 PLIC 优先级和使能。
- 固件从 16 KiB QSPI Flash 测试镜像启动，CPU 从 XIP 读取标准测试串，以字、半字、字节访问校验两种 CRC 模式，检查 Bank0 末字、Bank1 首尾字并执行 ATIM 回归。默认顶层先检查 WWDG 预警中断、DMA 代喂拒绝、GPIO 读阻塞和过早刷新后的两次复位，再运行 DMA 固件，包含 SPI 越界后停止与恢复、ATIM 过捕获终止测试。两套固件不同，周期不可直接对比。在 `SocWithMaster` 中，另一端在 CPU 运行期间交替读写两组 SRAM，随后检查 CPU 写入的数据。CPU 停在结束循环后，测试覆盖完整 5,120 个字、两个宏物理首尾、字节写掩码、非法区间、MMIO 空洞和设备错误。**全地址写入会覆盖固件邮箱，仅用于仿真。**
- 默认版和 MMIO + GTIM 流水线版分别位于 `target/atim-soc/` 和 `target/atim-soc/timing/`。两版均在 50、80、100 MHz 运行 `Soc`、`SocWithMaster`，在 100 MHz 另测 `SocWriteStall`，共 14 组。使用 `SOC_JOBS=4` 可并行仿真，默认串行，各组保留独立日志和固件。两版均在 100 MHz 检查 Yosys 层级。第二主机覆盖原 PSRAM 地址窗口首尾和突发 DECERR。
- [MMIO 监测器](mmio_monitor.sv) 检查五通道背压下的有效信号和负载稳定性、逐 ID 的请求与响应、突发长度和末拍。第二主机竞争 SYSINFO，流水线配置要求实际观察到两个读 ID 重叠和两个写 ID 重叠。随后用 `MMIO_SEED` 指定的非零十六进制种子执行 128 对 GTIM 突发读写，检查 ATIM 停钟、复位拒绝、GTIM 末拍背压及软件复位。80 MHz 最后接收 B，其余两档最后接收 RLAST。
- [AMO 向量生成器](amo_vectors.py) 用固定种子枚举 9 种 AMO、4 种排序标志、两个 Bank 和两组操作数。固件核对每次操作的旧值与内存新值。硬件 DMA 用例独立检查不同字并发。该组不测试跨主机同字原子性。
- `Peripheral/spinal/Soc/test/check-mmio.sh` 使用 SymbiYosys、ABC PDR 和 Boolector，检查任意页、两主机在途状态及软件复位期间的通道行为，另生成两个可达性见证。前提是每个 ID 每方向最多一笔在途，末拍及写响应对应已接受的事务。证明的对象为 [MmioGuard](../MmioGuard.scala)，协议上游的该项前提由整机监测器检查。

## ICS55 预布局验证

先执行以上生成和测试，再设置本地标准单元 Liberty 绝对路径并运行以下命令。依赖 Yosys ABC、OpenSTA，工艺文件路径不要包含空格。

```bash
export LIBERTY=$ICS55_SVT_LIB_DIR/ICsprout55_9TSVT_ss_v1p08_125c_basic_nldm.lib
export FAST_LIBERTY=$ICS55_SVT_LIB_DIR/ICsprout55_9TSVT_ff_v1p32_-40c_basic_nldm.lib
Peripheral/spinal/Soc/test/map-fabric.sh
```

| 综合网表 | 标准单元面积 µm² | SS 建立裕量 ns | FF 保持裕量 ns | SS 保持裕量 ns |
|---|---:|---:|---:|---:|
| SystemFabric | 5,725.80 | +5.183 | +0.010 | +0.189 |
| MemoryFabric（包含 SystemFabric） | 15,599.88 | +4.695 | +0.013 | +0.125 |

宏面积另计 45,073.815325 和 64,795.790325 µm²。含 MemoryFabric 合计约 0.125469 mm²，未计 CPU、其他外设、布线、时钟树和利用率余量。使用理想 10 ns 时钟，建立与保持不确定度分别 0.25/0.05 ns，输入延迟 1 ns，输出最大/最小延迟 1/−0.1 ns，输出负载 20 fF。SS 1.08 V 125°C 和 FF 1.32 V −40°C 均加载对应 SRAM Liberty。

本表为四目标互联独立测量，不含 CPU 私有分支。`sram-hold.v` 在工艺映射阶段给动态宏输入各插两级 DEL4X1，映射脚本另为部分互联输出加缓冲。单独生成的通用 RTL 不含这些工艺单元。需在 SoC 后端按实际时钟偏斜及寄生重新修复和签核，尤其关注独立互联仅 10 ps 的保持余量。脚本另以 Liberty 导出的逻辑模型运行两份网表功能测试，无 SDF。报告位于 `Peripheral/spinal/target/fabric/`，整机层级日志位于 `Peripheral/spinal/target/atim-soc/`。
