# ATIM 顶层集成与 CPU 启动测试

[Soc.scala](../../Peripheral/spinal/Soc/Soc.scala) 将 ATIM 接在 AXI4 突发拆分器之后的 AXI4-Lite 总线上。ATIM 窗口为 `0x40008000`～`0x40008FFF`，`0x40002000` 在默认顶层接入 DMA，在 `SocWithMaster` 中保留空洞，`0x40007000`～`0x40007FFF` 预留给 SysTick，当前不译码到外设。顶层外部端口不变。

GTIM 与 ATIM 的 TRGO 分别接对方 ITR0，数据和事件类型一起寄存一拍，ITR1 接[事件矩阵](../../Peripheral/spinal/Peripheral/Event/README.md)的逐拍脉冲，ITR2、ITR3 接低。MMS=0、2、3（复位、更新、CC1 事件）每个有效拍都是一次事件；MMS=1、4～7（使能、OCxREF）只取上升沿。门控模式始终使用电平。ATIM 的 MSM 使 TRGO 和类型一起再延迟一拍；GTIM 的 MSM 仍延迟本地从模式动作。仅 SoC 实例启用 `withCascade`，独立 IP 默认仍对 ITR 检测上升沿。软件应避免互相循环触发。

## GPIO 分组与路由

第七至九阶段默认接入 40 路 GPIO。下表沿用 A 组原脚位，扩展实例及 B/C 组配置见[整机验收](../../Peripheral/spinal/Soc/test/c8.md)。

MUX 基址为 `0x40003000`。写 `4 × pad` 选择输出功能，写 `0x100 + 4 × slot` 选择输入引脚。写 `0xff` 断开。下表的引脚由测试程序配置，复位默认仍为 GPIO。

| 信号 | 功能号 | 测试引脚 |
|---|---|---|
| CH1～4 | 33～36 | GPIO0～3 输出，CH1 另从 GPIO9 捕获 |
| CH1N～3N | 37～39 | GPIO4～6 输出 |
| ETR | 40 | GPIO7 输入 |
| BKIN | 41 | GPIO8 输入 |

40 路 GPIO 的 [MUX](../../Peripheral/spinal/Peripheral/Mux/README.md) 共 98 个槽，29～31 为 RTS_n、CTS_n 和 CK，32 断开，42～44 为 SPI 额外片选。输出断开码固定为 `D = 32`，写 `D` 或 `0xff` 均释放输出并读回 `D`（默认 32）。ATIM 从 `D + 1` 起连续分配九个槽，原 UART、GTIM、SPI 和 I²C 编号不变。输入断开仍读回 16。UART RX、CTS_n 和 SPI CSN 未路由时为高。

先路由 BKIN 并确认无故障，再配置 BKE、BKP 和 MOE。未路由的 BKIN 默认为低，低有效时会触发刹车。

四组中断分别接入 [PLIC](../../Peripheral/spinal/Soc/test/interrupts.md) 的 ID 6～9。CPU 读取 `mcause` 确认机器外部中断，读取 claim 后再通过 `SR & DIER` 的低八位判源，清除外设标志后写回完成 ID。七路 ATIM 请求接入 DMA 的源 13～19，ATIM 过捕获事件另行通知 DMA。

## 执行与结果

从仓库根目录运行 `Peripheral/spinal/Soc/test/check-atim.sh`。依赖项目标准 JDK、sbt、sv2v 0.0.13、RISC-V GNU binutils、Icarus Verilog 12 和 Yosys 0.52。可通过 `RISCV_PREFIX` 选择交叉工具前缀，默认为 `riscv64-unknown-elf-`。将上述工具加入 PATH。层级检查使用 `Ecosip/` 下的 SRAM 桩，仿真仅编译同目录的厂商行为模型。

- 在 `Peripheral/spinal/target/atim-soc/{50,80,100}/` 分别生成 `Soc.v` 和 `SocWithMaster.v`，使用仓库 Darch CPU 及 AXI 展平封装。100 MHz 两个顶层的 Yosys 层级及 `check -assert` 均为 0 个问题，确认 ATIM、GTIM、CPU、IFU、仲裁器、SystemFabric 及两种 SRAM 各一个实例，无 `darch_icache`。首次运行前用 `Ecosip/fetch-sram.sh` 获取两种 SRAM 宏。
- [固件](../../Peripheral/spinal/Soc/test/atim.S) 从 `0x20000000` 启动，经 QSPI XIP 和 AXI 取指。50、80 和 100 MHz 各用匹配频率的 RTL 和仿真时钟。默认顶层覆盖 RCC 软件重启、WWDG 超时和过早喂狗重启、DMA、GTIM 读捕获边界、重复 CCR 读者拒绝及 SPI 在途帧中止重启。第二测试主机每档完成 5,120 字全地址验证。
- 验证 UART 分频寄存器及 TX/RX 路由、GTIM CH1 输入、GTIM 与 ATIM 地址隔离、七路输出及互补互斥。CH4 驱动时，另两路写 32 和 `0xff` 均读回 32，输出和使能均为 0。ARR=31、CCR1=12、死区 3 拍时，实测周期 32 拍，主侧导通 9 拍，互补侧 17 拍。
- 在时钟停振期间从 GPIO8 注入故障，确认七路关断并保持。复钟后 CPU 响应中断并手动重新使能。另验证 ETR 的 5 次计数、CH1 捕获 `0x80000001`、读清标志。刹车、更新、捕获比较、换相、触发累计进入处理程序 5 次。
- 在默认顶层，GPIO13 上升沿通过 ITR1 同时启动 GTIM 和 ATIM。两只定时器的更新 TRGO 分别送至 DMA 请求 20、21，测试检查两笔独立的跨 Bank 搬运以及 CPU 未在事件链期间发起写事务。
- 双向各验证两次 UG。另逐拍统计主端 TRGO 并与 CPU 读回的从端 CNT 比较：中心对齐 ARR=1 和 ARR=2 加 MSM 两种模式下，每个有效拍均计数一次。使能与强制 OC1REF 持续高时均只计一次；门控模式按高电平持续拍数计数。
- [测试平台](../../Peripheral/spinal/Soc/test/atim_soc_tb.sv) 使用简化 QSPI 只读模型和 ICS55 SRAM 厂商行为模型，PSRAM 未参与测试。未执行整机物理时序或功率级关断实测。SpinalHDL 对 SRAM 响应队列、UART 和 SPI FIFO 给出异步读写优先级警告。测试产物位于 `Peripheral/spinal/target/atim-soc/`。

## 无 ICache 取指回归

测试区分取指、CPU 数据访问和 DMA。检查取指使用 ID 0、32 位单拍 AXI 读，背压期间地址稳定，跳转或中断后丢弃失效响应，并逐条比对进入译码的 PC、指令和 ROM 内容。以下保留 `a0cbbff` 的无缓存历史基线。第一、二阶段见 [IO 回归](../../Peripheral/spinal/Soc/test/io/README.md)，第三、四阶段见 [定时器和系统回归](../../Peripheral/spinal/Soc/test/system.md)，周期统计截至固件写入成功标记。

| 频率 | Soc 周期 | SocWithMaster 周期 | 并发突发对 | 取指 AR 至 R 间隔（拍） |
|---|---:|---:|---:|---:|
| 50 MHz | 70,827 | 24,735 | 916 | 1～1,592 |
| 80 MHz | 75,302 | 26,271 | 973 | 1～2,495 |
| 100 MHz | 78,356 | 27,348 | 1,013 | 1～3,098 |

固件等待 CLINT 定时器中断的循环次数随频率改变。100 MHz 取指 AR、重复返回、丢弃响应次数在 `Soc` 上分别为 5,083、2,043、800，在 `SocWithMaster` 上分别为 1,933、592、267。以上为功能仿真，静态时序见 [MPC 评估](../../mpc/README.md)。

以下保留合入 RCC 前的历史对比，使用 50 MHz 参数生成的 RTL。

| 配置 | 原周期数（`bf800ff`，带 ICache） | 无 ICache 周期数 | 取指 AR 握手 | 重复地址有效返回 | 丢弃的旧响应 |
|---|---:|---:|---:|---:|---:|
| `Soc` | 37,450 | 50,491 | 4,222 | 1,893 | 656 |
| `SocWithMaster` | 11,695 | 19,679 | 1,562 | 501 | 223 |

两种配置的取指 AR 至 R 握手间隔均为 1～1,585 拍，包含启动过程。Flash 控制器仍保留单字缓存和顺序预取，CPU 重新发出 AXI 读不意味着必然开启新的 QSPI 帧。上述周期仅反映这两组固件及仿真负载。
