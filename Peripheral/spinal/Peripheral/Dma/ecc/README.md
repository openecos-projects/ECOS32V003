# ECOS Chip Compiler · DMA 独立评审（修复前历史基线）

以下 35 组对照使用修复前的独立 DMA。当前控制器与互联、SRAM 的测量见[联合评审](joint.md)，请勿把历史网表结果用于当前设计签核。

ECC v0.2.0-alpha.1（24aae67），OSS CAD Suite 2026-12-28（Yosys 0.72+141），ICS55 v2 9T standard 校验通过。两次 `syn_sta` 使用相同的 `DmaController.v`，SHA-256 为 `098c9d7da80e2585317890ec2a0031c2ec877b3247932398a48c339b4491f6a0`。未修改 RTL。

| 策略 | 单元数 | 面积 µm² | Setup WNS ns | Hold WNS ns | 建立违例路径 | 电气违例 CAP / FANOUT / TRAN | 估算总功耗 mW |
|---|---:|---:|---:|---:|---:|---|---:|
| [DELAY 4](reports/delay4-qor.rpt) | 9787 | 35501.40 | +0.502 | +0.106 | 0 | 39 / 1 / 53 | [0.2184](reports/delay4-power.rpt) |
| [AREA 0](reports/area0-qor.rpt) | 9230 | 27568.08 | −16.724 | +0.106 | 276 | 180 / 38 / 2741 | [0.1656](reports/area0-power.rpt) |

**建议保留 DELAY 4，暂缓冻结。** 该策略最差建立路径从 `axi_b_valid_reg_p:Q` 到 `axi_aw_ready`，首个单元弧约占 2.616 ns。先核对实际 Crossbar 接口负载及 AXI-Lite 应答背压路径，再检查输出驱动和时钟门控使能扇出。默认方案插入 103 个 ICG，建议后续做门控等价验证。AREA 0 最差路径从 `core_owner_2__reg_p:Q` 到 `mem_w_payload_data_0`，内部 CLK_clk 路径组也有 −2.946 ns 建立违例。两次命令退出码均为 0，仅说明执行成功。

ECC 综合后分析采用 SS 1.08 V 125°C Liberty 和自动生成的 `pre_CTS/TYP_25_TYPICAL.tcl`，主时钟 12.5 ns，默认最大 I/O 延迟各占周期 60%，最大输出负载 0.2 pF，最大扇出 32。保持值来自该次综合后分析，未覆盖 FF 快角。无 SPEF、无实际工作负载活动文件，功耗仅用于同流程相对比较。该结果不能代替多角签核或[独立功能回归](../REVIEW.md)。

## 全部 35 个策略

[两页评审 PDF](reports/ECOS-DMA-ECC.pdf) · [离线交互图](reports/sweep.html) · [完整数据 CSV](reports/sweep.csv)

ECC 版本 `24aae67` 的实际策略表包含 DELAY 0～13、AREA 0～12 与 BALANCE 0～7。14 个 DELAY 策略通过本次时序检查，其余 21 个有建立时间违例。全体均有电气违例。时序达标后按电气违例数排序，[DELAY 8](reports/delay8-qor.rpt) 最少（92 项）。其面积比 DELAY 4 大 5.34%，建立裕量多 0.160 ns，电气违例只减少 1 项。建议保留 DELAY 4 作为下一轮集成基线，同时保留 DELAY 8 对照。[DELAY 7](reports/delay7-qor.rpt) 的建立裕量最高（+0.730 ns），[DELAY 6](reports/delay6-qor.rpt) 的估算功耗在时序达标组中最低（216.13 µW）。

[独立的 20 fF 负载实验](reports/delay4-20ff-qor.rpt) 保留 DELAY 4 和其他约束，只用 [load20.tcl](load20.tcl) 在自动生成的 I/O 约束后覆盖最大和最小输出负载。去除注释行的仿真网表哈希一致。建立裕量增至 +2.067 ns，保持裕量 +0.106 ns。电容和转换时间违例均降至 0，仍有 1 项扇出违例。默认网表中 39 个输出由最大负载 47.6546 fF 的 DFFRNQX0P5_9TSVT 直接驱动，包括 32 个读数据输出。此实验支持优先测量实际负载的建议，不能代替整机约束。

35 个 ECC `*_synthesis_sim.v.gz` 网表各通过 `dma_tb.sv` 的 596 项显式检查。测试台对 resetn 施加显式下降沿以初始化门控寄存器。使用 Liberty 功能模型和手写 ICG 功能模型，无 SDF，未运行形式等价检查。DMA RTL 保持不变。

## 复现

从仓库根目录运行。使用 ECC 官方 CLI，将 `ECC_PDK_ROOT` 设为 ICS55 v2 根目录，`CHIPCOMPILER_OSS_CAD_DIR` 设为 OSS CAD Suite 根目录。工作区选择新目录以避免覆盖历史结果。

```bash
set -eu
(cd Peripheral/spinal && sbt 'runMain CPU_TEST.peripheral.Dma.DmaGen')
project=$(mktemp -d)
mkdir "$project/rtl"
cp verilog/DmaController.v "$project/rtl/"
cp Peripheral/spinal/Peripheral/Dma/ecc/{ecc.toml,timing_constraints_template.tcl} "$project/"
ecc pdk verify --profile standard --json
ecc check --project "$project"
ecc run --project "$project" --preset syn_sta
ecc run --project "$project" --workspace area0 --preset syn_sta --set 'synthesis.strategy=AREA 0'
```

复用上面两个工作区并补齐其他策略的命令如下。`sweep.py` 校验已有工作区的 RTL、时钟模板、实际策略、综合状态和分析产物，失败项需检查日志后另选新工作区重跑。`gate.sh` 需要 `yosys`、`iverilog`、`vvp` 和 `ECC_PDK_ROOT`，本次使用 OSS CAD Suite 2026-12-28。离线图由 Python 3 生成。

```bash
d=Peripheral/spinal/Peripheral/Dma/ecc
python3 "$d/sweep.py" "$project" --jobs 2
python3 "$d/dashboard.py" "$project/sweep.csv"
"$d/gate.sh" "$project" default delay{0..3} delay{5..13} balance{0..7} area{0..12}
```

在 `default` 和 `area0` 下分别查看 `01_synthesis_yosys/report/post_synthesis/qor_summary.rpt` 和 `power.rpt`。精确面积来自 `01_synthesis_yosys/feature/synthesis_stat.json`，关键路径来自 `feature/post_synthesis/timing_paths.json`。本次工作区位于 `Peripheral/spinal/target/dma/ecc/dma/`，工具放在上一级临时构建目录。
