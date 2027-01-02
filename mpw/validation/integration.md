# RV32IMA 主线集成回归

**功能回归和两种模式的零延迟门级启动通过。整片等价检查未完成，100 MHz 综合后仍有时序违例。** [机器可读记录](../reports/validation/rv32ima.json)包含本轮 38 组分项检查、整机结果、固件及网表摘要。各检查在隔离目录中并行执行。

本轮将 `mpw/digital-validation` 的 `8921a08` 与主线 `76d2234` 合并。在[主线 RV32A 实现](https://github.com/openecos-projects/ECOS32V003/pull/19)上增加了除法器移位寄存器的复位，[SYSINFO](../../Peripheral/spinal/Peripheral/SysControl/README.md) 的 `+0x14` 和 CPU 的 `misa` 同为 `0x40001101`。DMA 没有向 CPU 通知其他主机写入的通道，软件必须避免 DMA 和 CPU 同时操作同一原子字。

## 两种生成配置

| 命令 | SpinalHDL 入口 | 访问时序 |
| --- | --- | --- |
| `mpw/prepare.sh` | `GenerateMpw` | 保留原有 MMIO 和 GTIM 配置 |
| `mpw/prepare.sh --timing` | `GenerateMpwPwm` | MMIO 五个 AXI 通道加入完整流水线，访问延迟改变。三个 GTIM 按 CNT、DIR、CCR 的下一状态锁存比较结果，保持 PWM 输出周期 |

`GenerateMpwPipelined` 仅启用 MMIO 流水线，供对照使用。所有入口默认仍使用 `011` 输出驱动。`111` 是历史布局上的物理 ECO。下列哈希对应本次 RV32IMA 构建，使用 SpinalHDL 1.15.0 和 sv2v 0.0.13。

| 文件（相对 `Peripheral/spinal/target/`） | SHA-256 |
| --- | --- |
| `mpw/rtl/cpu.v` 和 `mpw-pwm/rtl/cpu.v` | `ac77d69ebb3b20f7eefca3da8c0f9a57ee23643a501f8d95562ff33bee4c11fa` |
| `mpw/rtl/Soc.v` | `36e9e57fa6fc9f0bf3123c72e51d68b8d5668dcc281dc2bcdad5a5d1462d165d` |
| `mpw-pwm/rtl/Soc.v` | `28eb0f5c3f56024652c29edb52cf52d0b22fa21953371865a793f35088caf5e2` |

## 本次检查

- [独立 ATIM](../../docs/atim/validation.md) 在相同的 10 ns 时钟和 IO 约束下调整 ABC 映射，SS 建立裕量 +0.506 ns、FF 保持裕量 +0.015 ns，RTL 与映射网表的 2,048 拍端口比对一致。这是单个模块的预布局估算。
- [SysControl](../../Peripheral/spinal/Peripheral/SysControl/test/check.sh) 的 SysTick、默认 SYSINFO 和个性化 SYSINFO 在 50、80、100 MHz RTL 及 100 MHz 映射网表共 12 组通过。独立模块的建立和保持检查通过。
- [整机回归](../../Peripheral/spinal/Soc/test/check-atim.sh) 的默认版和流水线版各通过 7 组。`Soc`、`SocWithMaster` 各运行 50、80、100 MHz，`SocWriteStall` 运行 100 MHz。第二主机逐字核对 5,120 个字，在 CPU 运行时竞争 MMIO。流水线版实际观察到两个读 ID 同时在途及两个写 ID 同时在途。100 MHz 两版各另跑 24 个随机种子，新增 6,144 对 MMIO 突发读写。
- [固件](../../Peripheral/spinal/Soc/test/atim.S) 核对 `misa`，在相邻 SRAM Bank 末字和首字检查原子操作，验证重复 SC 和本核字节写入导致的保留失效。双主机固件的 144 个向量覆盖 9 种 AMO、4 种排序标志、两个 Bank 和两类输入。硬件 DMA 固件检查 CPU 在 64 字搬运期间对其他 SRAM 字执行 AMOADD 和 LR/SC。
- sv2v 展开的中断模块使用绝对层级引用时，Yosys 0.72+141 在按频率参数派生模块后报告 89 处无驱动信号。[转换脚本](../../Peripheral/spinal/BlackBox/rtl/irq-flat.sh) 改用同一模块内的 AXI 接口名。三档参数的 `check -assert`、无锁存器检查、PLIC 与 CLINT 的总线回归通过。
- 100 MHz GTIM 流水线配置通过 10,076 项检查。[Yosys 顺序等价](../test/gtim-equivalence.ys) 证明 3,217 个点，此项只验证 GTIM。默认和流水线版各通过直通、PLL 两种模式的 MPW 启动与错误 NOR 数据恢复。流水线版另在两种模式验证 ROM 下载、CRC 拒绝、重试和跳转 SRAM。
- [时钟测试](../test/clock_phase_tb.sv) 在 32 个相位执行 64 次 POR 释放，覆盖 Gray 计数回绕、停高、停低和故障保持。PLL 行为模型另测失电与恢复。数字相位测试不能模拟亚稳态，仍需 CDC/RDC 和布线后 Gray 总线偏斜检查。
- 本机独立维护的 ECOS SDK `4.0-dev` 适配固件在 Verilator 引脚模型上通过默认版 9 个 XIP 镜像、流水线版 18 个 XIP 和 3 个 SRAM 镜像。两种入口均验证芯片自检和 4,096 字节回显，SRAM 还验证 GPIO 的 20 个边沿。清单和固件摘要见[本次记录](../reports/validation/rv32ima.json)。芯片仓库的回归命令不依赖 SDK。

## 本轮查出的边界问题

1. `7760309` 在开启 MMIO 流水线时，ATIM 读响应被流水线接收后会提前解除停钟和复位保护。只启用 GTIM 优化时没有复现。[MmioGuard](../../Peripheral/spinal/Soc/MmioGuard.scala) 在互联侧按主机与方向跟踪页面，等主机实际接收 B 或 RLAST。软件复位等待在途读写排空，外部和看门狗复位仍可中断卡死的总线。双主机测试分别延迟最后一个 B 和最后一个 R。形式检查对任意页证明在途保护，在测试副本改为按 RVALID 提前回收时，第 3 步得到反例。
2. 本用例中 MMIO 流水线将 GTIM 捕获至 DMA 快照的间隔从 5 拍变为 6 拍。引脚测试核对实测拍数和相对快照的前一拍、同拍、后一拍，只有提前捕获允许报过捕获。两版都检查成功传输的时间差和错误时的 DMA 终止原因。
3. 流水线版首次综合后的零延迟仿真在约 42.6 µs 报 SRAM 片选未知。回溯发现 LUI 写回数据已有未知位，组合逻辑涉及未初始化的 `m_d_shft`。旧版独立除法器在复位后读取空闲余数路径会产生未知值。补齐复位后，4,136 个 DIV/DIVU/REM/REMU 和中途刷新检查通过。与 `76d2234` 比较，在请求保持到完成或刷新这一条件下，`ready` 及有效结果的归纳证明通过。该证明不要求空闲数据相同。

## 复现芯片仓库检查

按[首页](../../README.md)准备环境，从仓库根目录执行。`RISCV_PREFIX` 指向支持 `-march=rv32ia_zicsr` 的 GNU binutils 前缀，例如 `riscv-none-elf-`。本轮使用 xPack 15.2.0-1 配套工具。运行 `board.sh` 前取消旧的 `MPW_LOGIC_BOOT`、`MPW_SOC_RTL` 和 `MODES` 覆盖。

```bash
source mpw/env.sh
source Peripheral/spinal/target/mpw/validation/ecc-env
unset MPW_LOGIC_BOOT MPW_SOC_RTL MODES
bash Peripheral/spinal/Peripheral/SysControl/test/check.sh
# 需要 SymbiYosys、ABC、Boolector。--compare-reset 另需 Git 历史中的 76d2234。
mpw/test/divider.sh --compare-reset
Peripheral/spinal/Soc/test/check-mmio.sh
SOC_JOBS=4 Peripheral/spinal/Soc/test/check-atim.sh
mpw/prepare.sh
mpw/test/clock.sh
mpw/test/board.sh
for mode in 0 1; do PLL_MODE=$mode mpw/test/isp.sh; done
mpw/prepare.sh --timing
export MPW_SOC_RTL=$PWD/Peripheral/spinal/target/mpw-pwm/rtl/Soc.v
mpw/test/board.sh
mpw/validation/memory.sh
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

复查额外的随机种子时可复用上面生成的两个 100 MHz 仿真目录。每份固件保持原来的 ROM 镜像，奇数种子最后接收 B，偶数最后接收 RLAST。

```bash
(
  set -e
  for dir in Peripheral/spinal/target/atim-soc/{,timing/}100/SocWithMaster; do
    for i in {1..24}; do
      printf -v seed '%08x' "$((0xe3200000+i))"
      extra=()
      if ((i%2)); then extra+=(+reset_b_last); fi
      (cd "$dir" && timeout 300 vvp run +half=5 +mmio_seed="$seed" "${extra[@]}" >"$seed.log")
      grep -q '^PASS dual host:' "$dir/$seed.log"
    done
  done
)
```

## 物理证据的范围

本版 1.4 mm 流水线配置通过 ECC 0.2.0a1 综合，结构检查零问题。用厂商功能模型运行零延迟综合网表，直通和 PLL 均通过 GPIO40、双 Bank、NOR 切档和 NRST 隔离。100 MHz 综合后 `ext` 组仍有 46 个建立、155 个保持违例，最差分别为 −1.875 ns（BKIN 到 GPIO21）和 −0.419 ns（SRAM1 输入）。尚未对该版本完成布线、RCX 或 SDF 验证。

本轮在新工程的 `[flow]` 中显式加入 `insert_steps = ["lec@synthesis"]`。`synthesis` 成功，随后 `lec@synthesis` 为 `Incomplete`，整个流程返回非零。Kepler 直接读取 `cpu.v` 时有 19 处不支持的结构。单独试验中用 Yosys 展开进程与存储器并对齐顶层端口后，双向 PAD 仍使 46 路输出均无法比较。整片 RTL 与综合网表等价性未获证明。四个宏缺实体 GDS，CDC、异步复位、EMIR 和板级负载仍待签核。

在完成 RTL 生成和 `board.sh` 后，单独复核综合及零延迟门级启动可执行以下命令。要另外复现等价检查，需在第一次 `ecc run` 前按上文在新工程中加入 `insert_steps`。`--to synthesis` 会连同插入的步骤一起执行。检查对应步骤的退出码和状态。

```bash
work=$(mktemp -d "$PWD/Peripheral/spinal/target/rv32ima-XXXXXX")
python3 -B mpw/backend/project.py "$work/chip" --side 1400 --rtl-dir "$(dirname "$MPW_SOC_RTL")"
ecc check --project "$work/chip"
ecc run --project "$work/chip" --from synthesis --to synthesis --plain
mpw/test/gate.sh "$work/chip"
```

[归档的 `brake24`](../reports/validation/timing-driven/pwm/README.md) 使用 RV32IM。按[隔离重建步骤](timing.md)还原的 `cpu.v`、`Soc.v` 与该检查点逐字节一致。重查其布线、填充、原厂与固定驱动弧对照，以及两种负载的时序、电气报告，结果与归档一致。ECC 原厂库建立违例和时钟到达跨度超限仍触发失败，不能据此宣称 RV32IMA 已收敛或通过流片签核。
