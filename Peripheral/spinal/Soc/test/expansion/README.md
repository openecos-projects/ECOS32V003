# 第六阶段 C8T6 多实例资源与兼容性

以下为 `272597e` 的历史配置。[第十、十一阶段](../backup.md) 增加备份域与 RTC 输出槽 98，并在单独配置验证 ADC、触摸和 USB。[第七至九阶段验收](../c8.md) 已将 40 路 GPIO、16 线 EXTI 和六个新增实例接入 SoC，扩展事件矩阵测试现覆盖 101 × 7。

[资源表](../../Resources.scala) 给出新地址、门控、中断、DMA 请求和 MUX 编号。当前 [Soc](../../Soc.scala) 实装 256 KiB MMIO、四组中断、RCC 全位图别名和固定复用槽。MPC 保留 16 个 GPIO、八路门控、原有串行外设和定时器数量。满配切片独立生成和验证，不计为已装入芯片的外设。CPU 仍使用单 AXI4 主口，`core/` 未改动。

| 资源 | 当前 SoC | 第六阶段独立扩展配置 |
|---|---|---|
| MMIO | `0x40000000`～`0x4003FFFF`，64 页 | 同一布局，4 KiB 一页 |
| RCC | 8 路，PRESENT=`0xff` | 32 个门控单元和独立复位位，PRESENT=`0xffffffff` |
| 中断 | PLIC 1～18 及分组 25～28 | 4 组 × 8 个同步输入，组内共享优先级 |
| DMA | 8 通道、5 位请求选择，CAPABILITY=`0x2008` | 8 通道、6 位请求选择，CAPABILITY=`0x4008`，32～51 为新增请求 |
| MUX | 16 × 45，含保留槽 32 | 40 × 98，含保留槽 32 |
| 事件矩阵 | 35 源、5 目的端 | 85 源、7 目的端 |

## 地址和信号编号

`0x4000xxxx` 维持旧窗口及寄存器约定。`0x4001xxxx` 为系统扩展区，`0x4002xxxx` 为多实例区，`0x4003xxxx` 为模拟及高速接口区。仅已接入的页参与二级译码，其余页返回 DECERR。系统未映射读数据固定为零。跨页 AXI 突发不合法。读保护按地址位 17:12 保持至上游 RLAST 握手，防止扩展页别名到低地址门控域。

| 基址 | 资源 | RCC 位 | PLIC | DMA | MUX |
|---|---|---:|---|---|---|
| `40010000` | 分组中断，已接入 | 主时钟 | 25～28 | — | — |
| `40011000` | GPIO B 预留 | 8 | 待接 EXTI | — | 45～60 |
| `40012000` | GPIO C 预留 | 9 | 待接 EXTI | — | 61～68 |
| `40013000` | EXTI 预留 | 10 | 待接分组 | — | — |
| `40014000`～`40017000` | RTC、BKP、PWR、SYSINFO 预留 | 待定 | 待定 | — | — |
| `40020000` | USART2 预留 | 11 | 19 | 32、33 | 79～83 |
| `40021000` | USART3 预留 | 12 | 20 | 34、35 | 84～88 |
| `40022000` | SPI2 预留 | 13 | 21 | 36、37 | 89～95 |
| `40023000` | I²C2 预留 | 14 | 22 | 38、39 | 96、97 |
| `40024000` | GTIM2 预留 | 15 | 23 | 40～45 | 69～73 |
| `40025000` | GTIM3 预留 | 16 | 24 | 46～51 | 74～78 |
| `40030000`～`40032000` | ADC、TouchKey、USB 预留 | 待定 | 待定 | 待定 | 待定 |

串行请求按 RX、TX 排列，GTIM 按更新、CC1～4、触发排列。GTIM 槽按 CH1～4、ETR，USART 按 TX、RX、RTS_n、CTS_n、CK，SPI 按 SCK、CS0_n、MOSI、MISO、CS1_n～3_n，I²C 按 SCL、SDA。现有启动串口 TX 槽 16、RX 槽 28 和 ATIM 槽 33～41 不移动。输出选择 32 或 `0xff` 释放，输入选择 16 或 `0xff` 断开。引脚 16～39 用输入编码 17～40，避免历史固件将断开意外解释为 GPIO16。详见 [MUX](../../../Peripheral/Mux/README.md)、[RCC](../../../Peripheral/Rcc/README.md)、[DMA](../../../Peripheral/Dma/README.md)、[事件矩阵](../../../Peripheral/Event/README.md)。

## 分组中断寄存器

基址 `0x40010000`，32 位对齐，支持字节选通。非法访问返回 SLVERR，读在 AR 握手时快照。上电使能和挂起均清零。

| 偏移 | 访问 | 功能 |
|---|---|---|
| `00` | RW | ENABLE，每位控制对应源的采集和上报 |
| `04` | W1C | PENDING，硬件或软件置位优先，关闭使能保留旧挂起 |
| `08` | WO | SWSET，写 1 触发已使能源，读零 |
| `0C` | RO | RAW，未经屏蔽的实时输入 |
| `10` | RO | ACTIVE，PENDING 与 ENABLE 按位相与 |

组号为源编号除以 8 向下取整。当前源 0～4 接事件矩阵的五个输出，其他硬件输入接低，SWSET 可用于全部 32 位自测。软件先配置 PLIC 优先级和使能，领取后读取 ACTIVE 对应字节，清除外设条件并写 PENDING 清位，最后向 PLIC 完成原 ID。持续电平会重新置位。同组脉冲只记录是否发生，不能计数。该结构保留原 PLIC、阈值和 claim/complete 地址，32 个新输入不各自占用独立 PLIC 优先级。

## 当前整机回归

| 频率 | 默认 Soc 周期 | SocWithMaster 周期 | 并发突发对 |
|---|---:|---:|---:|
| 50 MHz | 96,032 | 30,564 | 1,132 |
| 80 MHz | 102,254 | 33,314 | 1,234 |
| 100 MHz | 106,633 | 35,307 | 1,308 |

三档各自生成 RTL，三组双主机检查全部 5,120 个 SRAM 字。另有 100 MHz 写响应丢失后 WWDG 恢复用例。周期含新增检查，不能直接与上一版作性能比较。满配切片使用独立端口激励，六个预留外设同时接入和物理 IO 可用性仍需后续验证。

## 验证方法

从仓库根目录加载工程工具环境后顺序执行。`map.sh` 使用 `LIBERTY`、`FAST_LIBERTY` 和 ICG 功能模型。工具输出在 `Peripheral/spinal/target/expansion/`。

```bash
Peripheral/spinal/Soc/test/expansion/check.sh
Peripheral/spinal/Soc/test/expansion/map.sh
Peripheral/spinal/Peripheral/Dma/test/check.sh
Peripheral/spinal/Peripheral/Rcc/test/check.sh
Peripheral/spinal/Peripheral/Event/test/check.sh
Peripheral/spinal/Soc/test/io/check.sh
Peripheral/spinal/Soc/test/check-atim.sh
Peripheral/spinal/Soc/test/map-fabric.sh
```

| 扩展切片 | 50/80/100 MHz 每档 RTL 检查 | 100 MHz 零延迟门级检查 | 映射面积 µm² | SS 最大路径裕量 ns | FF 最小路径裕量 ns |
|---|---:|---:|---:|---:|---:|
| IrqGroups | 995 | 995 | 2,776.68 | +7.3659 | +0.0776 |
| RCC32 | 741 | 741 | 5,772.60 | +7.5624 | +0.0024 |
| DMA64 请求 | 3,570 | 3,570 | 35,668.44 | +2.305 | +0.013 |
| MUX 40 × 98 | 27,897 | 27,897 | 71,748.36 | +5.5346 | +0.0188 |
| Event 85 × 7 | 9,534 | 9,534 | 4,271.40 | +7.3488 | +0.0557 |

各切片含测试所需的全部端口和输出缓冲。DMA 使用独立 [DMA 时序脚本](../../../Peripheral/Dma/test/timing.tcl)，其他使用 [AXI 和内部寄存器预算](../io/timing.tcl)。不包含时钟树、布线、外部引脚和完整跨模块约束。RCC 最小值来自异步复位移除检查，寄存器间保持 +0.0158 ns。RCC 门级功能使用 ICG 锁存模型。独立面积不能直接相加作为产品面积。

- [边界测试](pins.sv) 另以 100 MHz 生成 1、8、15、16、17、32、37 引脚 MUX，检查断开编码和 UART 路由。40 引脚版本穷举 3,920 对路由，验证高组配置锁。扩展事件矩阵遍历 595 条路由。
- [DMA 用例](dma_extended.svh) 验证全部新增源、错误端点、低编号误触发、保留编码、两个新 GTIM 各三次 DMAR 连传、捕获丢失、SPI 双组中止隔离。已授权项在地址准备及检查阶段检测到过捕获时撤销，ARVALID 发出后遵守 AXI 排空规则。旧配置仍忽略 CMUX 位 5，软件必须先读取 CAPABILITY。
- [真实 CPU](../system.S) 使用事件矩阵触发组 0，软件触发组 1～3，领取 25～28、清源并完成。另验证新旧 RCC 位图相互可见、旧 DMA 能力字和保留位。[第二主机](../second_master.svh) 检查页内错误、三段高地址无 RCC 别名、最后四拍及首个窗外字。
