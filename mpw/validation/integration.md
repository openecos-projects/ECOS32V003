# RV32IMA 主线集成回归

本轮将 `mpw/digital-validation` 的 `8921a08` 与主线 `76d2234` 合并。`core/` 沿用[主线 RV32A 实现](https://github.com/openecos-projects/ECOS32V003/pull/19)，[SYSINFO](../../Peripheral/spinal/Peripheral/SysControl/README.md) 的 `+0x14` 和 CPU 的 `misa` 同为 `0x40001101`。DMA 没有向 CPU 通知其他主机写入的通道，软件必须避免 DMA 和 CPU 同时操作同一原子字。

## 两种生成配置

| 命令 | SpinalHDL 入口 | 访问时序 |
| --- | --- | --- |
| `mpw/prepare.sh` | `GenerateMpw` | 保留原有 MMIO 和 GTIM 配置 |
| `mpw/prepare.sh --timing` | `GenerateMpwPwm` | MMIO 五个 AXI 通道加入完整流水线，访问延迟改变。三个 GTIM 按 CNT、DIR、CCR 的下一状态锁存比较结果，保持 PWM 输出周期 |

`GenerateMpwPipelined` 仅启用 MMIO 流水线，供对照使用。所有入口默认仍使用 `011` 输出驱动。`111` 是历史布局上的物理 ECO。下列哈希对应本次 RV32IMA 构建，使用 SpinalHDL 1.15.0 和 sv2v 0.0.13。

| 文件（相对 `Peripheral/spinal/target/`） | SHA-256 |
| --- | --- |
| `mpw/rtl/cpu.v` 和 `mpw-pwm/rtl/cpu.v` | `0a25475a188ba1358c1453b87a8a511573ba98b101d5307e56138aab4ba89afb` |
| `mpw/rtl/Soc.v` | `2e776550c7045bd397bf6172ee22c25453a9f25b61780bc1bcf9e03ab8c5a6d3` |
| `mpw-pwm/rtl/Soc.v` | `63ef16b407f936edf4335ab85c6b608efb4fea42eabfb6748f82a582f66228bd` |

## 本次检查

- [SysControl](../../Peripheral/spinal/Peripheral/SysControl/test/check.sh) 的 SysTick、默认 SYSINFO 和个性化 SYSINFO 在 50、80、100 MHz RTL 及 100 MHz 映射网表共 12 组通过。独立模块的建立和保持检查通过。
- [整机回归](../../Peripheral/spinal/Soc/test/check-atim.sh) 的 `Soc`、`SocWithMaster` 各通过 50、80、100 MHz 三组，`SocWriteStall` 通过 100 MHz 一组。[固件](../../Peripheral/spinal/Soc/test/atim.S) 核对 `misa`，在相邻 SRAM Bank 末字和首字检查 `AMOADD.W` 的旧值与新值、`LR.W`、首次 `SC.W` 成功和再次 `SC.W` 失败。第二主机逐字核对 5,120 个字。
- sv2v 展开的中断模块使用绝对层级引用时，Yosys 0.72+141 在按频率参数派生模块后报告 89 处无驱动信号。[转换脚本](../../Peripheral/spinal/BlackBox/rtl/irq-flat.sh) 改用同一模块内的 AXI 接口名。三档参数的 `check -assert`、无锁存器检查、PLIC 与 CLINT 的总线回归通过。
- 100 MHz GTIM 流水线配置通过 10,076 项检查。[Yosys 顺序等价](../test/gtim-equivalence.ys) 证明 3,217 个点，此项只验证 GTIM。默认和流水线版各通过直通、PLL 两种模式的 MPW 启动与错误 NOR 数据恢复。流水线版另在两种模式验证 ROM 下载、CRC 拒绝、重试和跳转 SRAM。
- 用本机 ECOS SDK `4.0-dev` 的 ECOS32V003 适配固件，在 Verilator 上通过默认版 `hello`、`validate-ecos32v003`，流水线版再覆盖 `test-smoke`、`validate-gpio`、`spi-loopback`、`pwm-basic`、`crc-compute`、`backup-registers` 和 `i2c-at24c64`。这些是从 XIP 复位启动的引脚级数字模型用例。SDK 源码单独维护，下面的芯片仓库命令不依赖 SDK。

## 复现芯片仓库检查

按[首页](../../README.md)准备环境，从仓库根目录执行。`RISCV_PREFIX` 指向支持 `-march=rv32ia_zicsr` 的 GNU binutils 前缀，例如 `riscv-none-elf-`。本轮使用 xPack 15.2.0-1 配套工具。运行 `board.sh` 前取消旧的 `MPW_LOGIC_BOOT`、`MPW_SOC_RTL` 和 `MODES` 覆盖。

```bash
source mpw/env.sh
source Peripheral/spinal/target/mpw/validation/ecc-env
unset MPW_LOGIC_BOOT MPW_SOC_RTL MODES
bash Peripheral/spinal/Peripheral/SysControl/test/check.sh
bash Peripheral/spinal/Soc/test/check-atim.sh
mpw/prepare.sh
mpw/test/board.sh
mpw/prepare.sh --timing
export MPW_SOC_RTL=$PWD/Peripheral/spinal/target/mpw-pwm/rtl/Soc.v
mpw/test/board.sh
for mode in 0 1; do PLL_MODE=$mode mpw/test/isp.sh; done
(
  cd Peripheral/spinal
  sbt 'runMain CPU_TEST.peripheral.Gtim.GtimRegression'
  iverilog -g2012 -ISoc/test/io -DMHZ=100 -s tb -o target/mpw-pwm/timer/test \
    Peripheral/Gtim/test/Gtim.sv target/mpw-pwm/timer/AxiLite4Gtim.v
  vvp target/mpw-pwm/timer/test
  yosys -ql target/mpw-pwm/timer/equiv.log ../../mpw/test/gtim-equivalence.ys
)
python3 -B mpw/test/timing_eco.py -v
```

## 物理证据的范围

本版 1.4 mm 流水线 RTL 通过 `ecc check` 项目检查。PLL、ROM、两块 SRAM 仍缺实体 GDS。本版尚未重跑从综合到提取的物理流程。

[归档的 `brake24`](../reports/validation/timing-driven/pwm/README.md) 使用 RV32IM。按[隔离重建步骤](timing.md)还原的 `cpu.v`、`Soc.v` 与该检查点逐字节一致。重查其布线、填充、原厂与固定驱动弧对照，以及两种负载的时序、电气报告，结果与归档一致。ECC 原厂库建立违例和时钟到达跨度超限仍触发失败，不能据此宣称 RV32IMA 已收敛或通过流片签核。
