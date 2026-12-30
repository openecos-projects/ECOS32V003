# PWR 数字控制

`CPU_TEST.peripheral.Pwr.AxiLite4Pwr()`，AXI4-Lite 基址 `0x40016000`。下表偏移为十六进制，未列位读零、写零。

| 偏移 | 名称 | 访问 | 复位值 | 位定义 |
|---|---|---|---|---|
| 00 | CR | RW | 0 | 0 DBP，1 PVDIE |
| 04 | WKEN | RW | FF | [7:0] 外部唤醒使能 |
| 08 | REQ | RW | 0 | [2:0] 0 取消，1 Sleep，2 Stop，4 Standby，其他值非法 |
| 0C | SR | RO | 实时 | 0 WUF，1 PVDF，2 同步后 pvdLow，3 同步后 powerGood，4 cpuIdle，5 dmaBusy，6 serialBusy，7 outputsEnabled，[10:8] 上一拍采样的 {standbyGrant, stopGrant, sleepGrant}，11 wake |
| 10 | CAUSE | W1C | 0 | [7:0] 外部原因，8 PVD 低，9 电源失效。逐位写 1 清除，置位优先 |
| 14 | BDRST | 命令，读零 | 0 | DBP=1 时整字写 `0xBACC0001` 产生一拍 backupReset，其他非空写返回 SLVERR |

WKEN 和 CAUSE 位 0 至 7 依次是 EXTI、RTC、ALARM、TAMPER、PLIC、MSIP、MTIP、SysTick。所有输入高有效，wakeSources 已同步。WUF 为 CAUSE 非零，PVDF 为 CAUSE[8]。`irq = PVDIE && PVDF`，外部原因（包括 PLIC）不会产生 PWR 中断。

仅支持对齐的 32 位整字访问。可写地址 WSTRB=0 为空操作。部分写、保留位非零、写只读、非法地址或命令返回 SLVERR 且不提交。读写并发时读取得到提交前的快照。AW/W 可乱序到达，各缓存一笔。两者齐备后在下一个上升沿提交，B 背压不会重复执行命令。R 数据在 AR 握手时采样，保持至响应取走。

## 集成与握手

- `dbp` 直接反映 CR[0]，供 RTC/BKP 作为写许可。先开 DBP，按需发送 BDRST，操作结束后软件重新关 DBP。复位命令不修改 CR，也不直接复位 PWR。
- `pvdLow`、`powerGood` 各用两级同步，高有效。复位释放后前两级采样完成前禁止授权，初始的同步器零值不会误记电源故障。电压低和电源失效不受 WKEN 屏蔽，PVDIE 只控制中断。模拟输入须保持足够长以便采样。
- `wake` 在任一已使能源有效、同步后电压低、电源失效或 CAUSE 非零时有效。新命中组合撤销授权，下一个上升沿锁存原因并清空 REQ，优先于同拍写请求和清标志。WKEN 写入当拍按原掩码采样，改掩码不清历史。软件先解除源，再对 CAUSE 写 1，确认清除后重新发起请求。PLIC 若因 PVD 置位，先清 PVDF 并完成中断处理，待 PLIC 撤销后再清原因位 4。
- REQ 保持至软件替换、取消或唤醒。三种授权互斥，均要求 CPU 空闲、电源正常、无唤醒、无备份复位且 PWR 总线无请求或未完成响应。访问 SR 本身会抑制授权，因此读取的是访问前一拍采样的授权。Sleep 只允许 CPU 休眠，外设继续运行。Stop、Standby 还要求 DMA、串行接口空闲且输出已禁用。暂时不安全时撤销授权，条件恢复可重新授权。
- 当前 SoC 约定 `cpuIdle=0`、`pvdLow=0`、`powerGood=1`，三种授权始终为低。授权只表示数字条件允许，不能直接与时钟相与。PWR 和唤醒路径需要持续时钟。本 IP 不实施停钟、掉电、状态保持或模拟电压检测。

## 独立验证

从仓库根执行 `Peripheral/spinal/Peripheral/Pwr/test/check.sh`。脚本加载 `pr-env`，通过 `flock target/c8-sbt.lock` 串行运行 `PwrGen`。所有本地网表、仿真和报告放在 `test/target/`。测试覆盖独立 AW/W、响应背压、非法访问、一次性复位、逐源屏蔽、置位与清除竞争、请求与唤醒竞争、忙状态组合、同步延迟和异常电源启动。

| 检查 | 本次结果 |
|---|---|
| 50 / 80 / 100 MHz RTL | 各 639 项通过 |
| 100 MHz ICS55 映射后零延迟功能仿真 | 639 项通过，含同步器的总库面积 1660.68 |
| SS 1.08 V 125 °C setup | 全局 +6.6933 ns，寄存器间 +7.6151 ns |
| FF 1.32 V −40 °C hold | 全局及寄存器间 +0.0158 ns |

OpenSTA 使用 10 ns 理想时钟，setup/hold 不确定度 0.2/0.05 ns，同步输入延时 1 ns，输出 max/min 延时 1/0 ns，负载 0.02 pF。异步复位及两个模拟输入端口设为假路径，同步器级间仍做时序检查。未包含布线寄生、实际时钟树或复位恢复检查，hold 余量较小，布局布线后需复核。
