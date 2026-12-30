# 第 13 阶段 MPW 时钟子系统

`mpw/rtl/ClockSystem.sv` 只包含控制器。`ChipTop` 实例化 `PLL_TOP`，仅在 PLL 模式将 `clkin` 的 PAD 输出送至 `REFCLK`，将 `EN` 接 `pll_en`，将 `CKOUT1` 接 `pll_clk`。固定 `BP=0`、`N=8'd32`、`SELECT=0`、`OD=2'b11`，25 MHz × 32 / 8 = 100 MHz，VCO 为 800 MHz。

```systemverilog
ClockSystem clocks(
    .clkin(clkin), .por_n(por_n), .pll_mode(pll_mode), .pll_clk(pll_clk),
    .pll_en(pll_en), .sys_clk(sys_clk), .ready(ready), .fault(fault)
);
```

| 端口 | 方向 | 约定 |
| --- | --- | --- |
| `clkin` | 输入 | 直通时外部 100 MHz，PLL 模式下持续提供 25 MHz |
| `por_n` | 输入 | 低有效异步复位，上电必须施加 |
| `pll_mode` | 输入 | 静态绑带，释放 POR 前确定，运行期间保持。0 直通，1 选 PLL |
| `pll_clk` | 输入 | PLL 的 CKOUT1 |
| `pll_en` | 输出 | 高有效，直通、复位及故障时为低 |
| `sys_clk` | 输出 | 静态选择原始时钟，直通时始终等于 `clkin` |
| `ready` | 输出 | 高有效运行许可，在 `sys_clk` 域同步放行，POR 或故障时异步撤销 |
| `fault` | 输出 | PLL 监测失败后锁存为高，仅 POR 清除 |

顶层在选择器后用 `CKGTX1_9TSVT` 门控。只有 `ready` 有效时才向 SoC 送钟，POR、NRST、未就绪、PLL 故障或系统复位期间所有功能输出均释放。异步隔离不依赖 `sys_clk` 再出现边沿。禁止热切换和动态调频。直通时 PLL 的 EN 与 REFCLK 均为低。RCC+0x34 读回 2（直通）或 3（PLL），RCC+0x1C 禁止软件重配置。PLL 失效时触发系统复位并封锁输出，重新启动需 POR。直通模式下独立 IWDG 仍可在主时钟停振时复位系统并释放 IO。

## 启动与故障

- POR 在 `clkin` 域两级同步释放。直通模式直接进入放行流程。PLL 模式再等 8 个上升沿拉高 `pll_en`。
- 从使能起计 512 个参考周期（20.48 µs），再释放 PLL 域计数器复位。留出同步时间后在第 517 个周期取基准，连续检查 32 个周期。正常时第 549 个周期（21.96 µs）通过，随后经过两级 `sys_clk` 同步放行。
- PLL 域每个上升沿递增 10 位计数器，寄存格雷码，经两级同步到参考域后按模 1024 求差。每参考周期接受 3–5 个边沿，每 32 周期累计接受 127–129 个边沿。持续偏频可能跨两个窗口才检出。窗口允许采样误差，不能保证检出所有微小偏差或单个短脉冲。
- 启动检查失败或运行时越界都会锁存 `fault`、关闭 PLL 并异步撤销 `ready`。停高、停低均由仍在运行的 `clkin` 检测，仿真检查在 6 个参考周期内隔离。检测本身有采样延迟。若 `clkin` 也停止，需要外部 POR。该接口没有模拟锁定指示，无法检测共同比例漂移或测量占空比。

## CDC 与实现

采用静态 RTL 选择，无工艺单元仿真依赖。布局时按时钟路径处理选择器，按两种绑带值分别约束，PLL 输出建立相对参考的 4 倍生成时钟。保留同步链并紧邻放置，限制源端 `gray` 到 `sample_meta` 的数据路径延时及总线偏斜小于最快预期 PLL 周期，避免跨周期重叠。检查异步复位释放的恢复和移除时间。通用综合检查不覆盖物理时序或宏表征。

## 独立四态仿真

从仓库根目录运行 `bash mpw/test/clock.sh`。脚本加载 `Peripheral/spinal/target/atim-tools/pr-env`，使用 Icarus Verilog 的 `-g2012` 和 `vvp`，最后执行 Yosys 通用综合及 `check -assert`。临时产物在 `Peripheral/spinal/target/mpw/clock/`。

1. 默认编译 `mpw/test/clock_tb.sv` 和控制器。覆盖直通时 PLL 为 X、延迟起振、启动中复位、无活动、停高、停低、失速、超频、故障锁存和 POR 重启。
2. 增加 `-DCLOCK_OFFICIAL` 并同编 `Peripheral/spinal/target/mpw/pll/verilog/PLL_TOP.behavioral.v`。测试实例接通三组电源，检查启动、100 MHz 周期、PLL 断电和恢复。模型测量参考后即起振，未模拟典型 15 µs 启动时间。ECC 综合顶层时使用 PLL 物理库，行为模型只用于仿真。
