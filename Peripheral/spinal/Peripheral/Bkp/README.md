# BKP 备份域

从仓库根运行 `Peripheral/spinal/Peripheral/Bkp/test/check.sh`。脚本自动加载 `pr-env`，在共享 sbt 锁下分别生成 50、80、100 MHz RTL，运行 Icarus 自检，随后对 100 MHz 版本执行 ICS55 映射、零延时门级仿真和 OpenSTA SS/FF 检查。产物位于 `test/target/`。`max.log`、`min.log` 分别报告建立和保持时间，包含内部同步复位释放的恢复和移除检查。外部复位时序、异步 GPIO 输入到首级同步器以及布线寄生未纳入独立 IP 时序结论。整机布局时需保留同步链并复核保持裕量。

## 寄存器表

`CPU_TEST.peripheral.Bkp.AxiLite4Bkp()` 使用系统 `clk`。32 位 AXI4-Lite 基址 `0x40015000`，下表偏移为十六进制。全部寄存器冷复位值为 0，保留位读零、写忽略。

| 偏移 | 寄存器 | 位 | 访问及含义 |
|---|---|---|---|
| 0x04 … 0x28 | DR1 … DR10 | 15:0 | RW，DRn 位于基址 + 4×n，每项独立存放 16 位 |
| 0x2C | RTCCR | 6:0 CAL | RW，仅保存校准值，本 IP 不调整 RTC 频率 |
| | | 7 CCO | RW，选择 `calClock`，优先于 ASOE |
| | | 8 ASOE，9 ASOS | RW，ASOE=1 时 ASOS=0 选择 `alarm`，ASOS=1 选择 `second` |
| 0x30 | CR | 0 TPE，1 TPAL | RW，TPE=1 启用入侵检测，TPAL=0 高有效，1 低有效 |
| 0x34 | CSR | 0 CTE，1 CTI | 写 1 分别清 TEF、TIF，读零 |
| | | 2 TPIE | RW，入侵中断使能，清标志时须同时写回希望保留的使能值 |
| | | 8 TEF，9 TIF | RO，入侵状态及中断挂起，分别对应 `tamperFlag` 和受 TPIE 门控的 `irq` |

只接受表内字对齐地址，非法地址返回 SLVERR，非法读数据为零。AW 和 W 可任意先后，收齐后下一拍提交，按 WSTRB 更新低两个字节。提交时 `dbp=0` 忽略所有软件写并返回 OKAY。AR 握手采样读数据，与写提交同拍时读旧值。

`coldResetn` 异步拉低、两级同步释放。主域 `backupReset` 高一个上升沿即可清空全部寄存器，优先于写和入侵。普通 `resetn` 只复位总线，保留数据、配置和状态，检测继续工作。系统停钟期间无法采样入侵或同步复位。当前没有 VBAT 供电或电源切换电路，保持能力只覆盖不断电的系统复位。

`tamper` 接 MPC 逻辑输入 56（`user_io[63]`），经两级同步。RTC 输出映射到 MUX 槽 98，实际校准寄存器位于 RTC 的 `+0x18`。先设置引脚及空闲电平，待输入稳定至少两拍再开 TPE。关闭检测时输入变化无效。开启后若同步值已有效也会触发。有效期间每拍清空 DR、阻止 DR 写入并置 TEF，优先于 CTE。进入有效状态时若 TPIE 已开则置 TIF，优先于 CTI。CTI 可在有效期间消除挂起，输入恢复无效后仍禁止写 DR，须先用 CTE 清除 TEF 才能恢复写入。TPE 优先占用引脚，`rtcOe = !TPE && (CCO || ASOE)`，关闭输出时 `rtcOut=0`。RTC 三路输入直接组合选通，切换前宜关闭输出。
