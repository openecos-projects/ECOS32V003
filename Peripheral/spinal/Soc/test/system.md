# 第三、四阶段验证记录

本次以 `0acc2a3` 为基线，保持 16 GPIO、无 PSRAM 的实验配置、两个 SRAM 宏、Boot ROM、CPU 单 AXI4 主口和所有中断编号。`core/` 无改动。50、80、100 MHz 各自生成 RTL。以下数字为功能仿真检查数，含握手和重复采样，不能解释为覆盖率。

## 定时器和系统 IP

| 对象 | 三档 RTL 每档结果 | 100 MHz 独立映射和额外测试 |
|---|---|---|
| [GTIM](../../Peripheral/Gtim/README.md) | 10,076 项 | 门级同一套端口用例，17,536.68 µm²，SS/FF +4.0008/+0.0158 ns |
| [ATIM](../../../../docs/atim/validation.md) | 17,755 项 | 零延迟映射端口比对 2,048 拍，22,346.28 µm²，SS/FF +0.521/+0.010 ns |
| [RCC](../../Peripheral/Rcc/README.md) | 19,150 项 | 八路门控结构，256 组门控和 256 组访问保护组合，网表功能随 MPC 验证 |
| [DMA](../../Peripheral/Dma/README.md) | 2,545 项 | 门级同一套用例，33,609.60 µm²，SS/FF +2.442/+0.013 ns |
| [Event](../../Peripheral/Event/README.md) | 13,632 项 | 175 条路由、2,048 拍并发输入，门级相同用例 |
| [CRC](../../Peripheral/Crc/README.md) | 30,514 项 | 两种 CRC-32、2,048 个向量，门级相同用例 |

GTIM 检查 16 个滤波编码与三种 CKD 的全部组合、捕获分频、Hall 异或、正反编码和非法双跳、中心对齐与端点、预装载、比较事件、RCR 生效边界、OPM 和写 CNT 冲突、并发 DMAR、输入过捕获和读背压。GTIM 的独立 STA 使用 [AXI 边界和寄存器预算](io/timing.tcl)，不含异步引脚。ATIM 另以归纳验证死区安全属性，仿真核对 1,852,821 拍。新增的两轮六步换相检查三相输出、悬空相、COM 原子提交、死区和停钟刹车。物理关断和电机驱动板仍需实测。

## 系统固件与总线

[系统固件](system.S) 先验证 GTIM 外部中断被 UART 抢占，随后同时触发八个 DMA 通道，对每通道比较数据、状态、中断号和清源结果。配合既有用例观测全部 18 路真实 PLIC 源，详见[中断说明](interrupts.md)。CLINT 以高低高快照、分步更新比较值驱动四个连续 12 µs 期限。计时基于系统时钟，未验证独立失钟恢复或 RTOS 上下文切换。

GTIM 每 64 拍更新，ATIM 使用 ITR0 外部计数，每两次输入产生一次更新。矩阵路由 34 到 DMA 请求 21。软件只轮询进度，32 个 SRAM 字逐字比对。实测关停前 GTIM/ATIM/矩阵分别发出 65/32/32 次事件，最后一次 GTIM 计数尚未达到 ATIM 分频边界。另保留 GPIO13 同拍启动两个定时器，17/33 拍触发 DMA20/21 的测试。

[双主机压力测试](../../bench/xbar/test.sv) 在两个方向混合 4,096 笔 1～8 拍突发，模拟 AW/W 分拍、目标阻塞、主机背压、SLVERR、DECERR。加入逐拍断言后发现原 DECERR 背压期间 RDATA 会从 `100003C4` 变为 `100003C8`，另一主机可影响该总线。现在只对 DECERR 固定读数据为零，并逐拍检查两通道响应。256 拍等待上限是此有限激励的超时判据，不能作为任意对端背压下的仲裁保证。独立网表结果见[互联报告](README.md)。

[MMIO 检查](second_master.svh) 覆盖 GPIO、UART、MUX、GTIM、SPI、I2C 页内空洞、有效后接非法字的突发、后续合法访问、零掩码以及 R 响应阻塞期间的门控和复位。页内地址判定在 [RccPort](../../Peripheral/Rcc/Port.scala) 记录，范围由 [SoC](../Soc.scala) 提供。软件如探测未实现寄存器，现应处理 SLVERR。保留有效寄存器原有的字节合并、读清、只写和只读约定。新增寄存器时须同步更新范围和测试。

**超时处理** 使用既有 WWDG 复位整个系统。常规测试在 GPIO 读地址被接受后抑制 RVALID，附加的 100 MHz `SocWriteStall` 测试在 GPIO 写入后抑制 BVALID，确认输出已改变，再检查复位、重启和整套后续固件。前提是已启动 WWDG 且槽时钟持续运行。不能随意在已提交的 AXI 事务中途向主机返回错误并复用该事务槽，否则迟到响应可能被下一笔请求接收。没有加入每笔访问独立计时、强制取消或自动重试。复位不会撤销外部写副作用。

**CRC 范围** 保留 CRC-32/ISO-HDLC 和 MPEG-2。SPI 已带独立 CRC-16，I2C 已带 PEC。当前启动和下载没有额外多项式需求，未扩展通用 CRC 寄存器，也未放宽 DMA 白名单。DMA 先写入 SRAM，CPU 再校验数据；直接 DMA 写 CRC 仍不支持。

## 整机运行周期

| 频率 | Soc | SocWithMaster | CPU 运行期间并发突发对 | SRAM 全检字数 |
|---|---:|---:|---:|---:|
| 50 MHz | 94,079 | 29,564 | 1,095 | 5,120 |
| 80 MHz | 99,740 | 32,179 | 1,192 | 5,120 |
| 100 MHz | 103,628 | 34,010 | 1,260 | 5,120 |

周期统计到固件成功标记。两套固件工作量不同，本次新增中断、定时和 DMA 指令，不能直接与上版周期数比较。三档跨 Bank 256 B 搬运均为 637 拍，100 MHz 折合 40.19 MB/s。100 MHz 默认配置取指 AR 6,992 次，重复返回 2,863 次，失效丢弃 1,134 次。额外的 100 MHz 写应答故障注入独立运行。

## 复现

从仓库根目录执行，下列独立检查需要 Icarus、sbt、Yosys。设置 `LIBERTY` 和 `FAST_LIBERTY` 为 ICS55 SS/FF SVT 库绝对路径后可执行映射和 STA。整机另需 RISC-V binutils、sv2v、厂商宏。脚本共用生成目录，请顺序执行。

```bash
set -e
for ip in Gtim Atim Rcc Dma Event Crc; do
  Peripheral/spinal/Peripheral/"$ip"/test/check.sh
done
Peripheral/spinal/Soc/test/io/check.sh
Peripheral/spinal/Soc/test/check-atim.sh
Peripheral/spinal/Soc/test/map-fabric.sh
```

MPC 模板、烧录、整机 ECC、独立 BKIN 路径和门级验收另见 [MPC 说明](../../../../mpc/README.md)。
