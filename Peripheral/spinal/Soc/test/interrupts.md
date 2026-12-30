# ECOS32V003 机器模式中断

使用主线 `aa6541d` 的 [PLIC](../../../../core/darch_plic.sv) 和 [CLINT](../../../../core/darch_clint.sv)。CPU 仍只有一个 AXI4 主口。在 `Soc` 和 `SocWithMaster` 内，`SystemFabric` 仅给 CPU 增加一条私有路由。第二主机访问返回 DECERR，不能读取 claim 或清除中断。独立 `SystemFabric()`、`MemoryFabric()` 基准使用四个共享目标。

## 连接与寄存器

| 机器中断 | `mip` / `mie` 位 | RV32 `mcause` | 来源 |
|---|---:|---|---|
| 外部 | 11 | `0x8000000B` | PLIC `irq_cpu` |
| 软件 | 3 | `0x80000003` | CLINT `msip` |
| 定时器 | 7 | `0x80000007` | CLINT `mtime >= mtimecmp` |

三个信号也接入 RCC 唤醒请求。当前 CPU 尚无休眠握手。两模块共用未门控的系统时钟和系统复位，CLINT 的 `SYS_CLOCK_MHZ` 来自生成频率，要求整 MHz。硬件 MTIME 在槽时钟运行且频率匹配时每微秒加一。槽时钟停止时它也停。[SysTick](../../Peripheral/SysControl/README.md) 位于 `0x40007000`，可另行用作单次或周期 IRQ。

| PLIC ID | 来源 |
|---|---|
| 0 | 保留 |
| 1～5 | GPIO、UART、GTIM、SPI、I2C |
| 6～9 | ATIM 刹车、更新、捕获比较、触发与换相 |
| 10～17 | DMA 通道 0～7，`SocWithMaster` 中接低 |
| 18 | WWDG 预警 |
| 19～24 | USART2、USART3、SPI2、I²C2、GTIM2、GTIM3 |
| 25～28 | [分组控制器](expansion/README.md) 的四组输出，每组八个同步源，共用该组的 PLIC 优先级 |
| 29 | SysTick |
| 30～31 | GPIO B、GPIO C |

`0x40010000` 分组控制器输入 0～6 接矩阵事件，8～23 接 EXTI0～15，24～27 分别接 RTC 中断、RTC 闹钟、BKP 入侵、PWR 低压中断。`SocWithFrontends` 的 28～30 接 ADC、TouchKey、USB。7 和 31 接低，所有组可通过 SWSET 触发。上述 24～31 位均归 PLIC 28，处理程序应读取 ACTIVE 位图，逐源清设备标志、分组 PENDING，最后完成 PLIC。RTC 跨域清标志后先等忙位解除并确认 IRQ 已释放。EXTI IRQ 需要同时配置 EXTI IMR、对应组 ENABLE 和 PLIC。清除时先写 EXTI PR，再清分组 PENDING，最后写 PLIC 完成。EXTI0～7 对应 ID 26，EXTI8～15 对应 ID 27。

| 地址 | 功能 |
|---|---|
| `0xE0001000` / `0xE0001004` | MTIME 低、高字，只读 |
| `0xE0001008` / `0xE000100C` | MTIMECMP 低、高字，复位均为全 1 |
| `0xE0001010` | MSIP 位 0 |
| `0xE1000000 + 4 × ID` | 3 位优先级，0 号只读零 |
| `0xE1001000` | 挂起位图，只读 |
| `0xE1002000` | 使能位图，按 ID 置位，软件保持 bit 0 为零 |
| `0xE1200000` | 3 位阈值 |
| `0xE1200004` | 读领取、写完成，存在副作用 |

**固件迁移**：复位后优先级与使能均为零。旧版仅打开 CPU `mie.MEIE` 的程序不会再接收到外部中断。先配置 `mtvec`、中断源优先级和使能，再开启 CPU 中断。优先级必须大于阈值才通知 CPU，同级取较小 ID。读 claim 本身不受阈值限制；返回 0 表示没有可领取源。非零 ID 应先清外设状态，再将原 ID 写回完成。电平仍有效时会再次挂起。禁止用调试轮询反复读取 claim。RV32 读取 MTIME 应按高、低、高顺序确认未回卷。更新 MTIMECMP 可先写低字全 1，再写目标高字、低字，避免产生暂态小比较值。

## 总线约定与回归

[桥接 RTL](../../BlackBox/rtl/darch_irq_flat.sv) 在 `0xE0000000`～`0xE1FFFFFF` 内精确译码，未实现地址返回 DECERR。固定 ID 0 的 CPU 私有分支无需仲裁 ID 恢复。每方向允许一笔在途，写地址先握手，再接收数据。仅接受对齐、单拍、32 位 FIXED 或 INCR 访问，写掩码必须为 `0xF`。错误突发不触发外设，读返回指定拍数，写排空至 WLAST。部分写、只读寄存器写和超出 5 位的完成 ID 返回 SLVERR。假定主机遵守 AXI 的 WLAST 和有效信号稳定性要求。

运行 `Peripheral/spinal/Soc/test/check-atim.sh`。`irq_bus_tb.sv` 在 50、80、100 MHz 检查分频、同级仲裁、阈值、背压、非法访问无副作用、同时读写、复位丢弃在途请求。整机固件用 MSIP 与 MTIMECMP 分别触发真实 CPU 异常入口，检查 `mcause`、清源和 `mret`；另验证 ATIM 四组、DMA0 与 WWDG 的 claim/complete，第二主机检查私有窗口拒绝访问。仿真 Flash 镜像为 16 KiB。[系统固件](system.S) 与 [IO 用例](io/extended.S) 补齐 GTIM 和串行外设、GPIO 及八个 DMA 通道。[多实例固件](multi.S)、[GPIO40](gpio40.S) 和 [SysTick](../../Peripheral/SysControl/test/sys.S) 一起使测试台累计观察到 ID 1～31 的全部请求，包含软件触发的分组，包括 WWDG 触发复位前的请求。GTIM 处理程序保存 MEPC 和 MSTATUS，设置阈值 2，重新开中断，由优先级 6 的 UART 抢占，再完成两层返回。八路 DMA 使用同优先级，在所有通道同时挂起后按 ID 10～17 领取。部分源通过轮询领取，并未逐路测试嵌套。

CLINT 桥测试只在仿真中将 MTIME 预置到 `0xFFFFFFFF`，随后使用真实分频器跨低字回卷，检查比较器与高字更新。RV32 [固件](atim.S) 采用高低高快照和低字全 1 的三步比较值写入，以前一次绝对期限为基准重装，测量四次连续 MTIP 上升沿间隔。这是 RTOS 时基测试，未运行内核调度器。

`mpc/prepare.sh` 和整机回归共用 `BlackBox/rtl/irq-flat.sh`，针对 sv2v 0.0.13 的固定 32 槽展开消除多余的截位临时变量。改变槽位数、基址或工具版本后需复核。MPC 启动固件以轮询方式领取 WWDG ID 18，复位后从 SRAM 读取标记并检查 PLIC 使能清零和 CLINT 读写；真实中断入口由上述整机回归覆盖。
