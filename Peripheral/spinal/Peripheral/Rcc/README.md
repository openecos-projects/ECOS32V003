# ECOS32V003 RCC v1.0

[控制器](Rcc.scala) 位于 `0x40009000`，SysTick 位于 `0x40007000`，ATIM 位于 `0x40008000`。单主时钟、单电源域。CPU、Flash、SRAM、互联和 RCC 使用输入主时钟。整机 17 路门控外设各使用一只 ICS55 `CKGTX1_9TSVT`，测试使能固定为 0。寄存器数据与复位分支使用 `BUFX8_9TSVT`，ASIC 实现需要对应标准单元库。

## 接入边界

- 默认 [Soc](../../Soc/Soc.scala) 增加 `boot0` 启动选择输入，`resetn` 是合并的冷复位。CPU 保持同步复位接口，外围逻辑异步断言、同步释放。上电后各路时钟默认开，老固件可以直接运行。
- 独立 IP 提供异步 `externalReset` 和 `watchdogReset` 高有效输入，可在主时钟停止时使系统进入复位。主时钟恢复后才释放，复位原因保留到软件清除或冷复位。SoC 的 `watchdogReset` 接[窗口看门狗](../Wwdg/README.md)的冷复位域请求寄存器，依赖主时钟运行。默认测试版和 MPC 版的独立外部复位、PLL 锁定输入接低。[MPW 版](../../../../mpw/clock.md) 将低有效 NRST 与 PLL 监测故障接入外部系统复位。外部 40 kHz 时钟供 RTC/IWDG 使用。`pllEnable` 是请求输出，`pllLock` 经过同步和资格判断。没有切换主时钟、调频或自动失锁切源逻辑。
- `sleepGrant` 要求软件睡眠请求和 CPU 安全空闲指示都有效，`wake` 优先并取消请求。SoC 将 PLIC 外部中断、CLINT 软件与定时器中断、EXTI 和 PWR 唤醒请求接入 wake，`cpuIdle` 固定为低，CPU 暂不停钟。接入实际休眠需要 CPU 团队提供安全握手和唤醒验证。

## 寄存器

32 位 AXI4-Lite，小端，按字对齐。以下门控及复位位图的 bit 0～7 依次对应 GPIO、UART、DMA、MUX、GTIM、SPI、I²C、ATIM。普通命令只使用低字节，需选通 WSTRB[0]。未选中字节无副作用，非法地址或未对齐访问返回 SLVERR。只读寄存器的写入忽略，`CLOCK_HZ` 例外，写入返回 SLVERR。

| 偏移 | 名称 | 访问 | 行为 |
|---|---|---|---|
| `00` | EN | RW | 期望的时钟使能，复位 `0xff` |
| `04` | SET | WO | 写 1 开钟，其他位不变 |
| `08` | CLR | WO | 写 1 请求停钟，受在途事务和忙状态保护 |
| `0C` | RESET | RW | 写 1 请求对应模块两拍复位，读回当前复位位图 |
| `10` | REJECT | W1C | 被拒绝的复位位图，拒绝的命令不排队 |
| `14` | CAUSE | RW | 位 0～4 为冷复位、独立外部、WWDG、软件复位、IWDG。写 bit 0 为 1 清全部，新事件优先 |
| `18` | SYSRESET | WO | 全字写 `0x52535401`，错误密钥、非零部分选通或 DMA 活动时返回 SLVERR |
| `1C` | PLL | RW | 位 0 请求，位 1 合格锁定，位 2 失锁粘滞标志。写 bit 2 清标志，同时写回所需的位 0。[MPC 版](../../../../mpc/README.md) 使用 Frame 共享时钟，`withPllControl=false`，此寄存器读零、写入无效 |
| `20` | SLEEP | RW | 位 0 请求，位 1 许可，位 2 唤醒输入 |
| `24` | RUN | RO | 实际门控请求，ICG 在时钟低电平捕获 |
| `28` | BLOCK | RO | 当前不可复位位图 |
| `2C` | VERSION | RO | `0x52430100` |
| `30` | CLOCK_HZ | RO | 生成时的系统频率（Hz），供 Boot ROM 计算 UART 分频。不能测量运行时频率 |
| `34` | CLOCK_STRAP | RO | 仅 MPW 可读，2 为外部 100 MHz 直通，3 为 25 MHz 经 PLL 倍频。该值反映静态绑带，未测量频率和模拟锁定。`+0x1C` 在 MPW 读零，软件无权切源 |
| `40` / `44` / `48` | EN_ALL / SET_ALL / CLR_ALL | RW / WO / WO | 按 WSTRB 更新完整位图 |
| `4C` / `50` | RESET_ALL / REJECT_ALL | RW / W1C | 复位脉冲、拒绝位图，按 WSTRB 选通 |
| `54` / `58` / `5C` | RUN_ALL / BLOCK_ALL / PRESENT | RO | 运行、禁止复位、实例化位图。写入返回 SLVERR |

`gateCount` 允许 8～32，默认 SoC 为 17，PRESENT=`0x1ffff`。[前端验证版](../../Soc/test/backup.md) 为 20，PRESENT=`0xfffff`，位 17～19 依次为 ADC、TouchKey 和 USB。忙状态保持开钟，局部复位会同时复位对应的外部适配器。位 8～16 依次为 GPIO B、GPIO C、EXTI、USART2、USART3、SPI2、I²C2、GTIM2、GTIM3。SysTick 和 SYSINFO 使用系统时钟，IWDG 通过独立复位输入锁存原因，计时来源见 [IWDG](../Iwdg/README.md)。完整位图的 bit 0～7 与旧寄存器共享状态。即使旧地址整字写也不改变扩展位。新地址中未实现位读零、写无效，复位后已实现门均开启。详见[扩展回归](../../Soc/test/expansion/README.md)。

## 时序与软件约定

时钟使能写入与实际停钟间存在寄存延迟。停钟保留寄存器和引脚驱动。**访问已停钟的外设会临时唤醒它，也会推进其内部状态**。检查停钟请读 RCC.RUN。应用应先停止发送、确认对端不再发起传输，再申请停钟；停钟期不保证接收异步输入或外部触发。UART 在移位或 TX 队列非空时、SPI 忙时、I²C 忙或拉低总线时、ATIM 的 MOE 为 1 时保持时钟。定时器脉冲转发按源时钟实际推进过滤，防止冻结的事件被重复采纳。

[总线保护](Port.scala) 在常开侧保留读写进度，含只到达一个写通道的情况。首笔访问等待门控开启，局部复位期间不握手。[MMIO 保护逻辑](../../Soc/MmioGuard.scala)在互联侧按 CPU、DMA 两个 ID 各自跟踪一笔读和一笔写。地址握手后保护对应的 4 KiB 页，直到上游实际接收 RLAST 或 B。即使应答已进入流水线，只要主机还未接收，就不能停钟或复位该外设。此设计依赖互联每个 ID 每方向至多一笔在途事务，以及突发不跨 4 KiB 边界。复位按位接受或拒绝，软件应清除旧 REJECT、发命令再读 REJECT。复位会主动丢弃外设内部运行状态，不能用作无损暂停。ATIM 复位释放七路驱动，实际电平由 PAD 和板级偏置决定。MOE 或串口忙时禁止复位 MUX，防止意外改路由。

任一 DMA 通道使能或排空期间保守地强制所有已实例化的门控外设时钟运行，并禁止局部复位。访问 DMA 配置窗口期间也禁止局部复位。软件系统复位密钥生效后停止接收新的 MMIO 地址，继续排空已接收的读写和剩余写数据。排在密钥之后的 RCC 写入返回 SLVERR，不再产生副作用。上游接收所有 B 与 RLAST 后才触发复位。冷复位以外的原因位可累积。若从设备永久不响应，软件请求可能无法完成。已启动的 WWDG 在槽时钟仍运行时可超时复位。独立复位输入不依赖 AXI 进展。

## 验证与复现

在仓库根目录运行以下命令。独立测试需要 JDK 17、sbt、Icarus Verilog、Yosys。整机另需 sv2v、RISC-V GNU binutils、Python 3 和两份 SRAM 行为模型。

```bash
Peripheral/spinal/Peripheral/Rcc/test/check.sh
Ecosip/fetch-sram.sh
Peripheral/spinal/Soc/test/check-atim.sh
```

- [独立测试](test/rcc_tb.sv) 覆盖 256 种位图、八路独立复位、门控高相期间使能变化、分拍写、响应背压、无效命令、看门狗停钟脉冲、复位原因、PLL 指示与睡眠握手。另用 256 组访问与复位保护组合验证复位拒绝和请求不重放。50、80、100 MHz 分别生成 RTL，每档运行 7,104 拍，19,150 次值检查，逐档检查 CLOCK_HZ。下方独立 ECC 数据来自增加 CLOCK_HZ 之前的版本。
- [固件](test/rcc.S) 在真实 Darch RTL 上完成软件复位、重新取指、SRAM 标记保持、计数器冻结、UART 自动唤醒、独立复位。同期验证 MOE 防停钟、MUX 复位拒绝、ATIM 复位释放引脚、DMA 活动保护及 BKIN 异步关断。最新 50、80、100 MHz 的运行周期和并发统计见[整机回归记录](../../Soc/test/system.md)。
- `SocWithMaster` 在三档运行并发突发读写，随后校验 5,120 字。第二端保持 ATIM 读响应不握手，另一通道写 RCC 时钟和复位请求，核对原数据、拒绝标志、排空后停钟及唤醒。两种顶层 100 MHz 版本的 Yosys 结构检查均为 0 个问题。每档固件仿真都使用相应频率生成的 RTL。

## ECOS Chip Compiler 结果

独立顶层 `AxiLite4Rcc`，ECC v0.2.0-alpha.1，Yosys 0.72+141，ICS55 v2 9T，DELAY 4，`syn_sta`，12.5 ns。两组使用相同 ECC 约束。SS 1.08 V 125°C，自动生成的 TYP_25_TYPICAL 约束，最大/最小输出负载 200/100 fF。面积含功能 ICG 和驱动单元，不含整机互联、外设或时钟树。功耗未加载实际活动文件。

| 实现 | 面积 µm² | SS 建立 / 保持 ns | 电气违例 | 估算功耗 µW | 补充 FF 最小裕量 ns |
|---|---:|---:|---:|---:|---:|
| [默认 RTL](ecc/reports/final-qor.rpt) | 3133.80 | +3.778 / +0.013 | 0 | [58.86](ecc/reports/final-power.rpt) | [−0.0363](ecc/reports/final-ff.rpt) |
| [补偿实验](ecc/reports/hold-qor.rpt) | 3787.56 | +3.448 / +0.013 | 0 | [60.49](ecc/reports/hold-power.rpt) | [+0.0123](ecc/reports/hold-ff.rpt) |

额外用 OpenSTA 在 FF 1.32 V −40°C 对 ECC 网表检查。独立接口假设为 20 fF、输入延迟 1 ns、输出最小延迟 −0.1 ns、保持不确定度 0.05 ns。时钟输出不按数据端约束。默认版最差为 AXI 读数据输出，寄存器间保持为 +0.0187 ns。补偿实验在测量副本的非时钟、非系统复位输出加延迟和驱动单元，未合入通用 SoC。实际集成前需按接收端时序和布线重新优化。不能以此替代生成时钟、复位恢复/移除、CDC/RDC、CTS 及布线后全角签核。

配置 `ECC_PDK_ROOT`、`CHIPCOMPILER_OSS_CAD_DIR`，将 ECC、Yosys、Icarus、OpenSTA 加入 PATH。选择新输出目录。默认版的 `fast.sh` 会对负裕量返回非零。

```bash
d=Peripheral/spinal/Peripheral/Rcc/ecc
out=$PWD/Peripheral/spinal/target/rcc
"$d/run.sh" "$out/normal"
ICS55_HOLD=1 "$d/run.sh" "$out/compensated"
"$d/fast.sh" "$out/compensated"
"$d/fast.sh" "$out/normal"
```
