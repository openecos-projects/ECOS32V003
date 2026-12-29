# ATIM 顶层集成与 CPU 启动测试

[Soc.scala](../../Peripheral/spinal/Soc/Soc.scala) 将 ATIM 接在 AXI4 突发拆分器之后的 AXI4-Lite 总线上。窗口为 `0x40007000`～`0x40007FFF`，保留 `0x40002000` 空洞。顶层外部端口不变。GTIM 与 ATIM 互接 TRGO 到对方 ITR0，各经过一级寄存器，ITR1～3 接低。软件应避免互相循环触发。

## 默认 16 路 GPIO 配置

MUX 基址为 `0x40003000`。写 `4 × pad` 选择输出功能，写 `0x100 + 4 × slot` 选择输入引脚。写 `0xff` 断开。下表的引脚由测试程序配置，复位默认仍为 GPIO。非默认 GPIO 数量时，首个 ATIM 槽为 `gpioLen + 13`。

| 信号 | 功能号 | 测试引脚 |
|---|---|---|
| CH1～4 | 29～32 | GPIO0～3 输出，CH1 另从 GPIO9 捕获 |
| CH1N～3N | 33～35 | GPIO4～6 输出 |
| ETR | 36 | GPIO7 输入 |
| BKIN | 37 | GPIO8 输入 |

先路由 BKIN 并确认无故障，再配置 BKE、BKP 和 MOE。未路由的 BKIN 默认为低，低有效时会触发刹车。功能数从 32 增至 38，旧软件应使用 `0xff` 断开输出，原数值 32 现在会选中 CH4。UART RX 未路由时仍为高。

四组中断与其他外设合并至 `plic_eip`。CPU 读取 `mcause` 确认机器外部中断，再通过 `SR & DIER` 的低八位判源。SoC 尚无通用 DMA 控制器，七路 ATIM 请求没有系统消费者。

## 执行与结果

从仓库根目录运行 `Peripheral/spinal/Soc/test/check-atim.sh`。依赖项目标准 JDK、sbt、sv2v 0.0.13、RISC-V GNU binutils、Icarus Verilog 12 和 Yosys 0.52。可通过 `RISCV_PREFIX` 选择交叉工具前缀，默认为 `riscv64-unknown-elf-`。将上述工具加入 PATH。层级检查使用 `Ecosip/` 下的 SRAM 桩，仿真仅编译同目录的厂商行为模型。

- 重新生成 `verilog/Soc.v`，使用仓库 Darch CPU 及 AXI 展平封装。Yosys 层级及 `check -assert` 为 0 个问题，确认 ATIM、GTIM、CPU、SRAM 各一个实例。
- [固件](../../Peripheral/spinal/Soc/test/atim.S) 从 `0x20000000` 启动，经过 QSPI、指令缓存和真实总线完成访问。50 MHz 和 80 MHz 均通过，每档 6,415 个运行周期。80 MHz 是改变测试时钟周期，生成时工程默认频率仍为 50 MHz。
- 验证 UART 分频寄存器及 TX/RX 路由、GTIM CH1 输入、GTIM 与 ATIM 地址隔离、七路输出及互补互斥。ARR=31、CCR1=12、死区 3 拍时，实测周期 32 拍，主侧导通 9 拍，互补侧 17 拍。
- 在时钟停振期间从 GPIO8 注入故障，确认七路关断并保持。复钟后 CPU 响应中断并手动重新使能。另验证 ETR 的 5 次计数、CH1 捕获 `0x80000001`、读清标志、两个方向各 2 次级联触发。刹车、更新、捕获比较、换相、触发累计进入处理程序 5 次。
- [测试平台](../../Peripheral/spinal/Soc/test/atim_soc_tb.sv) 使用简化 QSPI 只读模型和 ICS55 SRAM 厂商行为模型，PSRAM 未参与测试。未执行整机物理时序或功率级关断实测。SpinalHDL 对 SRAM 响应队列、UART 和 SPI FIFO 给出异步读写优先级警告。测试产物位于 `Peripheral/spinal/target/atim-soc/`。
