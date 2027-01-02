# ECOS32V003 数字 IO 与串行外设验收

采用 `a0cbbff` 的 16 GPIO、20 KiB SRAM、无 PSRAM 实验配置，保留单 AXI4 CPU 主口、Boot ROM 和独立 Flash 控制器。下表列出相对 CH32V103 同类功能的工程范围。驱动仍按 ECOS 寄存器编写，未提供 WCH 二进制兼容性。

| IP 及寄存器说明 | 本轮验证重点 | 使用边界 |
|---|---|---|
| [GPIO](../../../Peripheral/Gpio/README.md) | 开漏、翻转、三次采样、上升下降和高低电平、W1C 竞态、锁定 | 16 位共享一个 PLIC ID。上下拉和输出速度由 PAD 决定 |
| [MUX](../../../Peripheral/Mux/README.md) | 16 × 45 路由、先释放再切换、断开、锁定和非法值 | 按槽独立选路。32 号由 SoC 固定为无驱动，独立集成也应将其数据和 OE 接零 |
| [USART](../../../Peripheral/Uart/README.md) | 18 种异步帧、分数分频、三点表决、RTS/CTS、水位、错误、单线、同步主机和 Break | 时钟仅覆盖数据位。未实现同步从机、智能卡、IrDA 或完整 LIN 协议 |
| [SPI](../../../Peripheral/Spi/README.md) | 四种模式、双位序、可变帧宽、主从对端、片选、FIFO、截帧和 CRC | CRC 固定多项式，软件比较。从机不能反压外部 SCK |
| [I2C](../../../Peripheral/I2c/README.md) | 7/10 位寻址、重复 START、拉伸、丢仲裁、恢复、DMA、PEC | 主机地址由软件发出，未覆盖全部多主机场景及 SMBus 功能 |

## 复现

在仓库根目录准备 sbt、Icarus、Yosys、OpenSTA、RISC-V binutils 及厂商宏。`LIBERTY` 指向 ICS55 9T SVT SS 库，`FAST_LIBERTY` 指向相应 FF 库。两个变量均设置时才完整执行映射与时序检查。未设置时仅有 RTL 和通用综合。不要并发启动生成任务。

```bash
Peripheral/spinal/Soc/test/io/check.sh
Peripheral/spinal/Soc/test/check-atim.sh
mpc/prepare.sh
mpc/check.sh
boot/test/check.sh
boot/flash/check.sh
```

[生成入口](../../IoRegression.scala) 逐档生成独立 IP 至 `Peripheral/spinal/target/io/{50,80,100}/`。[AXI4-Lite 驱动](axi.svh) 轮换 AW 早到、W 早到、同时到达，保持 VALID 直至握手，延迟接收 B 和 R 并检查响应稳定性。默认从端可以等到两路齐备才接受写。各 SV 用例另测寄存器、数据和引脚行为。检查数包括握手和轮询断言，不能作为功能覆盖率。

| 测试 | 50 / 80 / 100 MHz RTL 检查数 | 100 MHz 映射功能检查数 | 面积 µm² | SS setup ns | FF hold ns |
|---|---:|---:|---:|---:|---:|
| [GPIO](Gpio.sv) | 383 / 383 / 383 | 383 | 6,717.24 | +6.4517 | +0.0158 |
| [MUX](Mux.sv) | 5,874 / 5,874 / 5,874 | 5,874 | 19,410.48 | +5.7164 | +0.0188 |
| [USART](Uart.sv) | 963 / 963 / 963 | 963 | 8,446.32 | +6.0973 | +0.0186 |
| [SPI](Spi.sv) | 1,960 / 1,960 / 1,960 | 1,960 | 11,253.24 | +4.8827 | +0.0158 |
| [I2C](I2c.sv) | 37,291 / 54,475 / 65,971 | 65,971 | 6,257.88 | +6.2393 | +0.0186 |

Yosys/ABC 以 10 ns 目标映射，Icarus 使用 Liberty 转换的零延迟单元模型。独立 [OpenSTA 约束](timing.tcl) 使用理想时钟、setup/hold 不确定度 0.2/0.05 ns、AXI 输入 1 ns、输出最大/最小 1/0 ns、输出负载 0.02 pF，报告寄存器和 AXI 边界的最差余量。外部协议引脚、电气负载、异步释放、时钟树、布线、串扰与跨时钟域仍需单独核查。独立面积包含通用路由与总线逻辑，整机综合会折叠常量，不能直接相加估算面积增量。

## 引脚测量

| 系统时钟 | 标准模式 DIV，高/低拍数 | 快速模式 DIV，高/低拍数 | 快速模式 SCL |
|---|---|---|---:|
| 50 MHz | 124，250/250 | 41，42/84 | 396.8 kHz |
| 80 MHz | 199，400/400 | 66，67/134 | 398.0 kHz |
| 100 MHz | 249，500/500 | 83，84/168 | 396.8 kHz |

I2C 标准模式启用 CTRL[6]，三档均为 100 kHz。测量点为无拉伸的数据位，标准和快速模式分别检查高电平至少 4/0.6 µs、低电平至少 4.7/1.3 µs。SPI 从机主回归用每半周期 6 拍的外部激励。另以 100 MHz 独立 RTL 扫描 1、5、9 ns 三种相对系统上升沿的偏移。SCK 半周期 6、5、4、3 拍均通过，两拍均在 CPHA=0 发送时失败。可在运行 `check.sh` 后使用 `vvp Peripheral/spinal/target/io/Spi.run +halfCycles=3 +offsetNs=4` 复现 16.67 MHz、5 ns 偏移，改用 `+halfCycles=2` 可复现 25 MHz 失败。UART 在 16.5 拍/位、8N1 下测了独立对端位周期 ±2% 的单帧接收。上述数据限于数字模型。

## 整机

[CPU 扩展检查](extended.S) 在全局中断关闭时通过 PLIC 领取 GPIO、UART、SPI、I2C 请求，清源后完成并检查无剩余请求。另测 GPIO 和路由锁、非法路由、串行配置与 RCC 复位。[DMA 固件](../../../Peripheral/Dma/test/dma.S) 先检查原 SPI 单字回环，再切换到 Mode 3、16 位、LSB 优先、自动片选和 FIFO，用 DMA 通道 3/4 配对传输 8 帧，逐字检查独立 SRAM 目标和队列状态。随后使用 [外部 I2C 对端](../../../Peripheral/Dma/test/board.svh) 检查主机 DMA 写入、拉伸、重复起始、读取和自动 STOP。第二主机顶层不含 DMA，单独检查并发和完整 SRAM。

| 系统时钟 | Soc 固件周期 | SocWithMaster 固件周期 | 并发突发对 | 检查 SRAM 字数 |
|---|---:|---:|---:|---:|
| 50 MHz | 79,090 | 26,732 | 990 | 5,120 |
| 80 MHz | 83,533 | 28,183 | 1,044 | 5,120 |
| 100 MHz | 86,683 | 29,345 | 1,087 | 5,120 |

周期统计至成功标记。两套固件覆盖不同，且本次增加了测试指令，周期数不能直接用于评价性能变化。100 MHz 默认顶层取指 AR 共 5,720 次，重复 2,251 次，丢弃 893 次，AR 至 R 间隔 1～3,098 拍。独立 DMA 在 RTL 和映射网表各通过 1,863 次检查。

官方 50/100 MHz FrameTop、MacroTop、逐引脚检查、导出再导入均通过。二级烧录程序分别以 5 Mbaud 写入 515 B、10 Mbaud 写入 20,739 B，再复位从外部 Flash 模型取指。大镜像跨 82 页和 6 个扇区。两个场景均为数字仿真。整机 100 MHz 的 ECC 和独立快慢角结果见 [MPC 评估](../../../../../mpc/README.md)。
