# 第九阶段 SysTick 与 SYSINFO

[SysControl.scala](SysControl.scala) 的包名为 `CPU_TEST.peripheral.SysControl`。两个组件均使用 `noIoPrefix()`、32 位 AXI4-Lite 从端 `io.axi`，按完整字节地址译码。读、写各允许一笔在途，AW 和 W 可按任意顺序到达。AR 握手采样旧值，R/B 背压期间响应保持。未定义地址、非对齐访问、写只读寄存器均返回 SLVERR，错误读数据为零。可写字只接受全字写，WSTRB=0 成功且无副作用，其他部分写及保留位置 1 返回 SLVERR。

## AxiLite4SysTick()

基址 `0x40007000`，`io.irq` 为高有效电平，接 PLIC ID 29。除频率外复位值均为零。

| 偏移 | 寄存器 | 访问 | 含义 |
|---|---|---|---|
| 0x00 | CTRL | RW | bit 0 运行，bit 1 中断使能，bit 2 周期模式 |
| 0x04 | LOAD | RW | 32 位重装值 |
| 0x08 | VALUE | RO | 32 位当前计数 |
| 0x0C | STATUS | W1C | bit 0 超时挂起 |
| 0x10 | CLOCK_HZ | RO | 生成时所在时钟域的频率，单位 Hz |

运行位从 0 变 1 时装入 LOAD，每个输入时钟减一，到零后的下一拍触发。周期为 `LOAD + 1` 拍，范围 1～2³²。单次模式超时自动清运行位，周期模式同拍重装。运行中改 LOAD 在下一次重装时生效，恰好同拍重装仍用旧值。软件关闭运行位时当拍停表并保持计数，再启动从 LOAD 开始。时钟停止时无计时进展。

挂起独立于中断使能，重复超时合并，同拍置位优先于写 1 清除。`irq = STATUS[0] & CTRL[1]`。周期为一拍时应先停表再清源。领取后先清源，再向 PLIC 写回 29 完成。SysTick 不改变 CLINT 的 MTIME 和 MTIMECMP。

## AxiLite4SysInfo()

基址 `0x40017000`，全只读。计数描述 ECOS32V003 的目标配置。多字字段低位在低地址。

| 偏移 | 值 | 含义 |
|---|---|---|
| 0x00～0x08 | `534F4345 30563233 00003330` | 小端 ASCII `ECOS32V003`，补两个零字节 |
| 0x0C | `000A0000` | 默认 32 位 `buildVersion`，可在生成时覆盖 |
| 0x10 | 随构建变化 | 标称时钟 Hz，与 SysTick 同域时一致，无动态测频 |
| 0x14 | `40001101` | 与 Darch 的 `misa` 一致，RV32IMA。主线合入 RV32A 前的 RV32IM 检查点读 `40001100` |
| 0x18 | `00040014` | 低、高半字分别为 SRAM 20 KiB、ROM 4 KiB |
| 0x1C | `03010328` | 从低到高各字节为 GPIO 40、GTIM 3、ATIM 1、USART 3 |
| 0x20 | `10080202` | 从低到高各字节为 SPI 2、I2C 2、DMA 8、EXTI 16 |
| 0x24 | 默认 `00000001` | bit 0 支持 IWDG，bit 1 选用外部 LSI，bit 2 UID 有效 |
| 0x28～0x30 | 默认全零 | UID[31:0]、UID[63:32]、UID[95:64] |
| 0x34 | `00000007` 或 `0000003F` | 位 0～5 表示 RTC、BKP、PWR、ADC、TouchKey、USB 数字控制器存在。后三位仅在 SocWithFrontends 有效。该位图不代表 VBAT、ADC 模拟电路或 USB PHY 可用 |
| 0x38 | 32768 或 40000 | RTC 参考频率 Hz。同源使能为 32768，外部 LSI 配置标称 40000 |

个性化构建示例为 `AxiLite4SysInfo(uidValid = true, uid = BigInt("fedcba987654321001234567", 16), buildVersion = 0x89abcdefL, externalLsi = true)`。UID 和版本分别限制为 96、32 位无符号数。`uidValid = false` 时屏蔽全部 UID 字。UID 是综合常量，使用同一网表的芯片会读出同值。示例值仅供测试。`externalLsi` 只报告集成配置，需与实际看门狗时钟连接一致。

## 独立验证

从仓库根运行 `Peripheral/spinal/Peripheral/SysControl/test/check.sh`。脚本使用已有工具和 `LIBERTY`、`FAST_LIBERTY`，可回退至本地 `pr-env`，加锁生成 Verilog，复用 `Soc/test/io/axi.svh` 和 ATIM 的 ABC 约束。产物在 `test/out/`。各档 RTL 及 100 MHz 零延迟门级使用同一 [测试台](test/unit.sv)，检查分离握手、背压、复位、非法访问、计数边界、IRQ、只读字段及个性化数据。

| 配置 | 每档 RTL 检查数（50/80/100 MHz） | 100 MHz 门级检查数 | 面积 µm² | SS setup ns | FF hold ns |
|---|---:|---:|---:|---:|---:|
| SysTick | 231 | 231 | 2802.96 | 6.6373 | 0.0545 |
| SYSINFO 默认 | 125 | 125 | 539.64 | 7.4942 | 0.0544 |
| SYSINFO 个性化 | 125 | 125 | 660.24 | 7.3936 | 0.0526 |

[时序约束](test/timing.tcl) 使用 10 ns 理想时钟，建立/保持不确定度 0.20/0.05 ns，输入延迟 1 ns，输出最大/最小延迟 1/0 ns，负载 0.02。SS 为 1.08 V、125 °C，FF 为 1.32 V、−40 °C。表中列出端口及寄存器路径中的最小裕量，未计布线、时钟树及异步复位释放。

[sys.S](test/sys.S) 供 `Soc/test/atim.S` 在全局中断关闭时包含，依赖其 `put`、`check`、`failed`，自行装载基址，使用默认 SYSINFO 配置。轮询单次超时并检查 PLIC 领取、清源、完成，退出时 PLIC enable 和 SysTick CTRL 均为 0。独立脚本仅验证片段可汇编，CPU 与 PLIC 联动需由整机回归覆盖。
