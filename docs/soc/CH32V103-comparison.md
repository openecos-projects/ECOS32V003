# ECOS32V003 与 CH32V103C8T6 对标差异

[ECOS MPW 工程片](../../mpw/README.md) 的数字基线为 `e942eb9`，使用 40 GPIO、20 KiB SRAM、无 PSRAM 的 ICS55 独立芯片配置。WCH 侧按 [CH32V103 数据手册](https://www.wch.cn/downloads/CH32V103DS0_PDF.html) 表 1-1 的 C8T6 列及第 2 章引脚表、[系列规格](https://github.com/openwch/ch32v103/blob/ff367d8fec5c9f40029355b2806cd059d9508e4e/README_zh.md) 和 [EVT 软件包](https://github.com/openwch/ch32v103/tree/ff367d8fec5c9f40029355b2806cd059d9508e4e/EVT/EXAM) 核对。主对标型号为 LQFP48 的 C8T6。R8T6 仅作扩展参考。下表比较产品能力和已接入的实例，未计入预留地址、独立源码或未验证实验。

主线 [#19](https://github.com/openecos-projects/ECOS32V003/pull/19) 已为无缓存 Darch 加入 RV32A。当前 `misa` 和 SYSINFO 均报告 RV32IMA。旧版 RV32IM 的物理验证数据只适用于当时的 CPU。A 扩展的保留状态由 CPU 本地维护，软件需避免 DMA 和 CPU 同时访问同一个原子操作字。C 压缩指令扩展暂不纳入验收。

## 资源与功能

| 项目 | CH32V103C8T6 | ECOS32V003 当前配置 | 对应用的影响 |
|---|---|---|---|
| CPU | 青稞 V3A，RV32IMAC，最高 80 MHz，硬件乘除 | Darch RV32IMA，无 I/D Cache，100 MHz 目标 | 频率目标高 25%。未测同一程序的实际执行速度。中断、启动和驱动需移植 |
| 程序存储 | 64 KiB 片上 CodeFlash | 外置 SPI NOR XIP，16 MiB 地址窗，4 KiB 片上启动 ROM | 外部 NOR 要占用 6 根专用信号和板级器件。容量取决于器件，ROM 不能替代可写程序区 |
| SRAM | 20 KiB | 20 KiB，8+12 KiB 两个独立 Bank | 容量相同。CPU、DMA 可在不同 Bank 并发 |
| DMA | 7 通道 | 8 通道，共享一个执行引擎 | 多 1 个通道。并发带宽受仲裁、外设和存储限制 |
| GPIO | 37 路，可映射到 16 条外部中断线 | 40 路，99 个复用槽位含断开码，16 条 EXTI，三组 GPIO 独立中断 | 数字 IO 多 3 路。槽位不增加物理引脚，当前 PAD 驱动强度固定，上下拉由板级提供 |
| 高级定时器 | 1 | 1 × 32 位 ATIM，4 主通道、3 互补通道 | 数量相同，已测六步换相、死区、异步刹车。关断时间仍需物理验收 |
| 通用定时器 | 3 | 3 × 32 位 GTIM，各 4 通道 | 已验证三组独立 PWM 时基和全部新增请求线 |
| 系统节拍 | 1 × SysTick | 32 位 SysTick 与 64 位 CLINT | SysTick 接 PLIC 29，CLINT 的 1 MHz 时基保持独立 |
| 看门狗 | WWDG、IWDG | WWDG、IWDG 数字控制器 | 外接 40 kHz LSI 版已验证主钟停振时 IWDG 复位 |
| RTC / 备份 | RTC、BKP | 32 位 RTC、10 × 16 位 BKP、入侵清除 | 与 IWDG 共用独立低速输入，普通复位保持，无 VBAT 掉电保持 |
| PWR | 睡眠、停止、待机及电压检测 | 三种请求、唤醒原因、DBP、备份域复位 | 缺 CPU 安全空闲握手、物理电源域及模拟 PVD |
| USART | 3 | 3，7/8/9 位、硬件流控、同步主机、半双工、DMA | 三路并发已测，缺智能卡、IrDA 等高级模式。UART ISP 共用首路 |
| SPI | 2 | 2 路通用主从 SPI，另有独立启动 Flash 接口 | 已测 SPI1 主机与 SPI2 从机互传。4 个片选共享同一条总线。100 MHz 数字模型中从机 16.67 MHz 通过、25 MHz 失败 |
| I²C | 2，含 SMBus/PMBus 支持 | 2，7/10 位寻址、拉伸、仲裁丢失、总线恢复、PEC | 已测一路拉伸时另一路继续传输。完整多主机、SMBus/PMBus 仍未验证 |
| ADC / 触摸 | 12 位 ADC 10 通道、10 路 TouchKey | 可选验证顶层有 10 通道 ADC 数字控制和 10 通道 TouchKey 控制 | 真实模拟采样、电容检测和模拟 PAD 未接入 ChipTop |
| USB | 1 路 USB 2.0 主机/设备，全速与低速 | 可选验证顶层带主机/设备包事务引擎 | 缺 PHY、线速和完整协议栈验证，工程片使用 UART 下载 |
| CRC / 标识 | CRC、96 位唯一 ID | CRC-32/ISO-HDLC、MPEG-2、96 位 UID 接口 | 默认 UID 无效且全零，尚无每颗芯片独立的个性化存储 |
| 中断和事件 | PFIC、EXTI、SysTick | PLIC、CLINT、EXTI、101 源 7 目的事件矩阵 | 已激励 PLIC 1～31（含分组）、嵌套和定时器硬件级联，软件模型不同 |
| 时钟、电源 | 时钟安全机制、睡眠/停止/待机、POR/PDR、PVD | 外部 100 MHz 直通或 25 MHz 经片内 PLL 到 100 MHz，独立低速输入，17 路外设门控 | 依赖外部电源监督。CPU idle、片内独立 RC 和模拟电压监测未接入 |
| 调试和软件 | 双线 SDI，官方外设库、FreeRTOS、RT-Thread 示例 | UART ISP、SRAM 下载、外置 NOR 烧录、裸机验证固件 | 首版未计划硬件调试。缺完整 SDK、调试和 RTOS 验收 |
| 电气与交付 | 系列供电 2.7～5.5 V，GPIO 同步供电 | ICS55 MPW，核心 1.2 V、IO 3.3 V，80 脚试排 | 实际封装、供电、IO 容限、ESD、温度范围及量产可靠性均不能沿用 WCH 指标 |

C8T6 的 7 个定时器包括 1 个高级、3 个通用、1 个 SysTick 和 2 个看门狗，RTC 另计。CAN 和 PSRAM 均未列入该型号的资源表，不作为对标缺项。MPW 的 56 个信号 PAD 包含 40 路 GPIO、6 路 QSPI 和 10 路专用输入。

## 实测边界

- [MPW 综合与布局规划](../../mpw/README.md) 包含 IO 和 PLL。[原 MPC 用户宏](../../mpc/README.md) 的时序修复结果仅适用于相应的旧网表。尚无硅片、布局布线、板级实测或物理签核。ECC 功耗估算不能与 WCH 量产功耗直接比较。
- [外部 Flash](../../Peripheral/spinal/Peripheral/Flash/README.md) MPW 安全档为 25 MHz，四线顺序数据每字 32 个系统周期，50 MHz 档为 16 拍。原 MPC 同频 XIP 的 64 B 顺序读 150 拍只适用于旧配置。冷访问、分支及中断可能打断预取。建议对两端跑同一控制循环和中断延迟测试，ECOS 再对比 XIP 与 SRAM 执行。
- [启动与烧录](../../boot/flash/README.md) 在模型上验证了 4/8/16 MiB 三种匹配 JEDEC 和 SFDP 的配置。100 MHz、10 Mbaud 传输 20,739 B 后成功启动。入口字最后提交可缩短风险窗口，仍需 BOOT0 人工恢复，不具备双镜像原子回滚。
- [通信](../../Peripheral/spinal/Soc/test/io/README.md) 和 [系统回归](../../Peripheral/spinal/Soc/test/system.md) 已覆盖丰富的单实例功能。增加通道数时还要同步评估引脚、DMA 请求编号、中断、门控、地址分配及软件兼容。

## 第十、十一阶段进展

[本轮数字验收](../../Peripheral/spinal/Soc/test/backup.md) 覆盖备份域、时钟中断、唤醒、入侵清零和三种模拟或 PHY 适配器的数字协议。默认 SoC、MPC 和外接 LSI 版本均不实例化 ADC、TouchKey 或 USB，三者只在 `SocWithFrontends` 验证。

MPC 的 MUX 增至 40 × 99，槽 98 用于 RTC 输出。TAMPER 使用单独输入 56。100 MHz [整机 ECC](../../mpc/README.md) 修复后映射面积 0.572275 mm²，建立和保持裕量 +0.091/+0.120 ns，电气违例为零。BKIN 异步关断仍缺独立预算和物理签核。

## 第七至九阶段进展

[多实例验收](../../Peripheral/spinal/Soc/test/c8.md) 使用实际 40 GPIO 顶层。17 路 RCC、64 个 DMA 请求编码、40 × 98 MUX、101 × 7 事件矩阵均已接入。三档真实 CPU 在数字模型中同时驱动两种速率的 SPI、三种波特率的 USART、两路 I²C 和三个不同 PWM 周期。

## 对标验收目标

每类 IP 分别检查缺失功能、已有功能质量和可同时工作的实例或通道数。三项都纳入对标范围。下表是目标配置，当前实测仍以上方基线为准。

| 资源 | 当前 | 目标 | 验收重点 |
|---|---:|---:|---|
| GPIO | 40 | 至少 37 | 已逐脚检查到 MPC 边界的输入、输出和 OE，覆盖 16 条可选 EXTI 线 |
| GTIM | 3 | 3 | 新增两套独立计数、捕获比较、级联、IRQ 和 DMA，三组不同时基并行运行 |
| USART | 3 | 3 | 三路独立波特率并发收发，首路保持 Boot ROM 和 ISP 兼容 |
| 通用 SPI | 2 | 2 | 两套独立时钟和数据路径并发，验证主从组合。专用 QSPI 和多个 CS 不计入 |
| I²C | 2 | 2 | 两组独立 SCL/SDA，测试一路拉伸或恢复时另一路继续传输 |
| ATIM / DMA / SRAM | 1 / 8 / 20 KiB | 保持 | DMA 已超过 7 通道基准，扩展请求映射并复测仲裁、错误隔离及带宽 |

### 接口兼容和后续缺口

1. 保留原寄存器地址、输出断开码 32、输入断开码 16、USART TX/RX 槽 16/28 及 DMA 软件触发 31。GPIO16～39 用输入编码 17～40。新请求 32～51 已接入并逐个验证。
2. IWDG、RTC、BKP、PWR、唯一 ID 需区分数字控制与独立时钟、供电、个性化存储能力。ADC 与 TouchKey 目标各 10 个通道，USB 目标 1 路主机/设备，片上可写程序存储目标 64 KiB。行为模型、外置器件及预留接口分别列明，不能计入片上实装数量。
3. 在同一配置上跑 50/80/100 MHz 逐档 RTL、真实 CPU 并发固件、原启动与烧录回归、MPW 双模式引脚检查和 100 MHz ECC。报告分别列出 RTL 实例数、可路由引脚数、并发验证结果和实板可用数。继续跟踪 BKIN、CDC/RDC、物理签核与 RTOS 验证。
