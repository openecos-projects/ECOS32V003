# ECOS32V003 与 CH32V103C8T6 对标差异

ECOS 基线为 `204038c`，使用 16 GPIO、20 KiB SRAM、无 PSRAM 的 ICS55 MPC 实验配置。WCH 侧按 [CH32V103 数据手册](https://www.wch.cn/downloads/CH32V103DS0_PDF.html) 表 1-1 的 C8T6 列及第 2 章引脚表、[系列规格](https://github.com/openwch/ch32v103/blob/ff367d8fec5c9f40029355b2806cd059d9508e4e/README_zh.md) 和 [EVT 软件包](https://github.com/openwch/ch32v103/tree/ff367d8fec5c9f40029355b2806cd059d9508e4e/EVT/EXAM) 核对。主对标型号为 LQFP48 的 C8T6。R8T6 仅作扩展参考。下表比较产品能力和已接入的实例，未计入预留地址、独立源码或未验证实验。

CPU 团队正在将 Darch 从 RV32IM 扩展到 RV32IMA。A 原子指令扩展尚未计入本版验证结果，C 压缩指令扩展暂不纳入开发和验收计划。

## 资源与功能

| 项目 | CH32V103C8T6 | ECOS32V003 当前配置 | 对应用的影响 |
|---|---|---|---|
| CPU | 青稞 V3A，RV32IMAC，最高 80 MHz，硬件乘除 | Darch RV32IM，无 I/D Cache，100 MHz 目标 | 频率目标高 25%。未测同一程序的实际执行速度。中断、启动和驱动需移植 |
| 程序存储 | 64 KiB 片上 CodeFlash | 外置 SPI NOR XIP，16 MiB 地址窗，4 KiB 片上启动 ROM | 外部 NOR 要占用 6 根专用信号和板级器件。容量取决于器件，ROM 不能替代可写程序区 |
| SRAM | 20 KiB | 20 KiB，8+12 KiB 两个独立 Bank | 容量相同。CPU、DMA 可在不同 Bank 并发 |
| DMA | 7 通道 | 8 通道，共享一个执行引擎 | 多 1 个通道。并发带宽受仲裁、外设和存储限制 |
| GPIO | 37 路，可映射到 16 条外部中断线 | 16 路，45 个复用槽位含断开码，边沿和电平中断共享 PLIC ID 1 | 少 21 路。槽位不增加物理引脚，当前用户宏不能配置 PAD 上下拉或驱动强度 |
| 高级定时器 | 1 | 1 × 32 位 ATIM，4 主通道、3 互补通道 | 数量相同，已测六步换相、死区、异步刹车。关断时间仍需物理验收 |
| 通用定时器 | 3 | 1 × 32 位 GTIM，4 通道 | 少 2 个独立时基。编码器、周期捕获和多组不同频率 PWM 可能竞争资源 |
| 系统节拍 | 1 × SysTick | CLINT 64 位 MTIME/MTIMECMP，1 MHz | 已测周期中断和低字回卷，SysTick 地址预留，需移植时基代码 |
| 看门狗 | WWDG、IWDG | 1 × WWDG | 可恢复 CPU 和总线卡死，槽时钟停振时无法继续计数 |
| RTC / 备份 | RTC、BKP | 未集成 | 缺少常开计时、掉电保持与相应时钟资源 |
| USART | 3 | 1，7/8/9 位、硬件流控、同步主机、半双工、DMA | 少 2 路，缺智能卡、IrDA 等高级模式。UART ISP 共用该实例 |
| SPI | 2 | 1 路通用主从 SPI，另有独立启动 Flash 接口 | 少 1 路通用 SPI。4 个片选共享同一条总线。100 MHz 数字模型中从机 16.67 MHz 通过、25 MHz 失败 |
| I²C | 2，含 SMBus/PMBus 支持 | 1，7/10 位寻址、拉伸、仲裁丢失、总线恢复、PEC | 少 1 路。完整多主机、SMBus/PMBus 仍未验证 |
| ADC / 触摸 | 12 位 ADC 10 通道、10 路 TouchKey | 无 ADC、无触摸检测，预留 ADC 触发 | 采样和触摸应用需要外置器件或后续模拟 IP |
| USB | 1 路 USB 2.0 主机/设备，全速与低速 | 无控制器和 PHY | 当前使用 UART 下载，不支持片上 USB 通信 |
| CRC / 标识 | CRC、96 位唯一 ID | CRC-32/ISO-HDLC、MPEG-2，未接入芯片唯一 ID | CPU 型号标识不能作为每颗芯片的序列号 |
| 中断和事件 | PFIC、EXTI、SysTick | PLIC、CLINT、35 源 5 目的事件矩阵 | 已测 18 路真实 PLIC 源、嵌套和定时器硬件级联，软件模型不同 |
| 时钟、电源 | 时钟安全机制、睡眠/停止/待机、POR/PDR、PVD | Frame 提供槽时钟和复位，共享 PLL、8 路外设门控 | CPU idle 未接入。没有独立常开时钟或已验证的电压监测、低功耗模式 |
| 调试和软件 | 双线 SDI，官方外设库、FreeRTOS、RT-Thread 示例 | UART ISP、SRAM 下载、外置 NOR 烧录、裸机验证固件 | 首版未计划硬件调试。缺完整 SDK、调试和 RTOS 验收 |
| 电气与交付 | 系列供电 2.7～5.5 V，GPIO 同步供电 | ICS55 MPC 数字用户宏 | 实际封装、供电、IO 容限、ESD、温度范围及量产可靠性均不能沿用 WCH 指标 |

C8T6 的 7 个定时器包括 1 个高级、3 个通用、1 个 SysTick 和 2 个看门狗，RTC 另计。CAN 和 PSRAM 均未列入该型号的资源表，不作为对标缺项。ECOS 的 109 位 Frame 接口包含保留和专用引脚，不代表有 109 路 GPIO。

## 实测边界

- [整机及工艺](../../mpc/README.md) 以 10 ns 约束完成两阶段修复，面积 0.392507 mm²，ECC 建立/保持 +0.230/+0.120 ns，电气违例 0。独立 FF 保持仅 +0.0154 ns，BKIN 在通用同步预算下 SS/FF 为 −4.2221/−2.9233 ns。尚无硅片、布局布线、板级实测或物理签核。ECC 功耗估算不能与 WCH 量产功耗直接比较。
- [外部 Flash](../../Peripheral/spinal/Peripheral/Flash/README.md) 四线 64 B 顺序读 150 拍，100 MHz 折合 42.67 MB/s。冷访问、分支及中断可能打断预取。建议对两端跑同一控制循环和中断延迟测试，ECOS 再对比 XIP 与 SRAM 执行。
- [启动与烧录](../../boot/flash/README.md) 在模型上验证了 4/8/16 MiB 三种匹配 JEDEC 和 SFDP 的配置。100 MHz、10 Mbaud 传输 20,739 B 后成功启动。入口字最后提交可缩短风险窗口，仍需 BOOT0 人工恢复，不具备双镜像原子回滚。
- [通信](../../Peripheral/spinal/Soc/test/io/README.md) 和 [系统回归](../../Peripheral/spinal/Soc/test/system.md) 已覆盖丰富的单实例功能。增加通道数时还要同步评估引脚、DMA 请求编号、中断、门控、地址分配及软件兼容。

## 建议顺序

1. 首次 MPC 先完成引脚与电气核对、NOR 实物验证、BKIN 关断预算、CDC/RDC 和物理时序。用 RTOS、控制循环及 UART/SPI 并发负载确认可用性。
2. 数字扩容优先根据实际应用绘制同时使用的引脚表。对齐 C8T6 的 GPIO、定时器及串行接口数量仍需增加 21 路 GPIO、2 个 GTIM、2 个 USART、1 个 SPI 和 1 个 I²C。该清单为差额，未冻结扩容方案。
3. 产品化另行确认片上可写非易失存储、ADC、USB PHY、独立低速时钟、电源监测和调试资源。外置方案可覆盖部分应用，会改变 BOM、引脚和软件要求。
