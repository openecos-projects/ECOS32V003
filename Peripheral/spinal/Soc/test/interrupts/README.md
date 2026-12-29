# Darch 中断模块接入前检查

基于 `9850e84` 的 `core/` 源码。仓库根目录运行 `Peripheral/spinal/Soc/test/interrupts/check.sh`。使用 sv2v 0.0.13 和 Icarus 四态仿真，直接实例化两个模块和原生 `axi_if`。不定义 `VERILATOR`，测试 CLINT 的硬件计数路径。结果在 `Peripheral/spinal/target/interrupt-review/`。这是独立接入检查，尚未接入 SoC 或默认回归。当前返回 1，修复后各档应为 0 项失败。

| 检查 | 50 MHz | 80 MHz | 100 MHz |
|---|---|---|---|
| PLIC 复位后优先级 1 读零 | 失败 | 失败 | 失败 |
| PLIC 使能、领取、服务期间抑制、完成后重新挂起 | 通过 | 通过 | 通过 |
| PLIC 连续两个 AW 后发送两拍独立单字 W | 失败 | 失败 | 失败 |
| CLINT 复位后两个中断均为低 | 失败 | 失败 | 失败 |
| CLINT 写 MSIP 及初始写响应 | 通过 | 通过 | 通过 |
| CLINT BREADY 为低时保持 BVALID | 失败 | 失败 | 失败 |
| CLINT 10 µs 后 mtime | 10 | 9 | 10 |

## 建议先修复的行为

- `darch_plic.sv` 的 `awready` 恒为 1，只有 `!m_wready && !m_bvalid` 才保存地址。连续地址可以握手两次但只保存一次。单事务实现应按实际容量拉低 READY。`m_priority` 未复位，读回值不确定。建议定义零为初值，或明确软件初始化契约并验证初始化前不会产生误中断。
- `darch_clint.sv` 的 `msip` 和 `mtimecmp` 未复位。建议清零 `msip`，比较值初始为全 1。`WT_DONE` 应等 B 握手再离开。整数表达式 `1000/(1000/80)` 得 83，整数 MHz 下直接按每微秒的时钟数计数即可。DPI 导入应与仿真分支一起隔离，保证综合和仿真可选择同一硬件计数路径。
- 两个从机固定返回 ID 0，忽略 WSTRB。需要在入口保证单拍、对齐、完整 32 位写，或实现字节掩码。ID 恢复及非法请求拒绝应在有副作用的 claim/complete 之前处理。当前仅测试固定 ID 0 的整字访问。

## 接入建议（待确认）

保留主线单 AXI4 CPU 主口。`SystemMap` 当前没有 `0xE...` 地址窗口。给 `0xE0001000` CLINT 和 `0xE1000000` PLIC 单独译码，PLIC 还需覆盖 `0xE1200000` 阈值和 `0xE1200004` 领取/完成。保留空洞错误响应，禁止 DMA 访问。CPU 的 `darch_csr.sv` 已将外部、软件和定时器请求分别接到 `mip[11]`、`mip[3]`、`mip[7]`。

PLIC 沿用 32 槽、3 位优先级，0 号保留。建议 1～5 分配 GPIO、UART、GTIM、SPI、I2C，6～9 分配 ATIM 刹车、更新、捕获比较、触发换相，10～17 分配 DMA 通道 0～7。当前 `Soc.scala` 仍使用外部中断 OR 合并。切换前需同步更新启动代码和中断处理程序，验证多源并发、阈值、同级仲裁、claim/complete、跨低字回卷以及 RCC 软件复位。独立 SysTick 的需求待 CLINT 硬件计时验证后再评估。
