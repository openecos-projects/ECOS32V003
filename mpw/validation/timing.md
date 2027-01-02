# 重建和复核 100 MHz 候选

[结果、负载和签核边界](../reports/validation/timing-driven/pwm/README.md)与[原始机器迁移说明](../../README.md)分开保存。以下示例从仓库根目录运行，使用 Bash、Python 3.11+、OpenSTA 3.2.0、ECC 0.2.0a1、ICS55 v2 和仓库固定的 Sizer、Kepler、Yosys、SpinalHDL 版本。`sta` 需要在 `PATH` 中。所有产品文件留在本机 `Peripheral/spinal/target/`。每次试验使用新目录。

## 1. 生成与验证 RTL

当前 `mpw/prepare.sh --timing` 使用主线 RV32IMA。按[集成指南](integration.md)核对该版 RTL。下文的 `brake24` 是 RV32IM 历史配置，直接使用最新 CPU 将产生不同的网表和布局。复核归档结果时，在独立目录使用 `7760309` 的 MMIO 和 GTIM 版本，还原 `8921a08` 的处理器、IRQ 转换工具和 SYSINFO。此配置仅用于检查归档证据，不含后续的 RCC 在途事务保护修复。已有匹配检查点时可直接使用第 4 节。

```bash
export ECC_PDK_ROOT=${ECC_PDK_ROOT:-$HOME/icsprout55-pdk}
source mpw/env.sh
source Peripheral/spinal/target/mpw/validation/ecc-env
# 在同一 Bash 终端运行后续章节。需要本地 Git 历史包含 8921a08 和 7760309。
legacy=$(mktemp -d)
git archive 7760309 | tar -xf - -C "$legacy"
git archive 8921a08 -- core Peripheral/spinal/BlackBox/rtl/irq-flat.sh \
  Peripheral/spinal/Peripheral/SysControl/SysControl.scala | tar -xf - -C "$legacy"
cd "$legacy"
mpw/prepare.sh --timing
rtl=$PWD/Peripheral/spinal/target/mpw-pwm/rtl
export MPW_SOC_RTL=$rtl/Soc.v
mpw/test/board.sh
mpw/test/isp.sh
(
  cd Peripheral/spinal
  sbt 'runMain CPU_TEST.peripheral.Gtim.GtimRegression'
  iverilog -g2012 -ISoc/test/io -DMHZ=100 -s tb -o target/mpw-pwm/timer/test \
    Peripheral/Gtim/test/Gtim.sv target/mpw-pwm/timer/AxiLite4Gtim.v
  vvp target/mpw-pwm/timer/test
  yosys -ql target/mpw-pwm/timer/equiv.log ../../mpw/test/gtim-equivalence.ys
)
```

`--timing` 使用单独的 `GenerateMpwPwm`。本轮 RV32IM 的 `Soc.v` SHA-256 为 `0202a261c712b0243f1692cb825183d16a62fa16311177d0d8915cfd729975c4`，`cpu.v` 为 `2a488576129ce2888b80cdee25116806c0a8d1e83b8818effb180dd02a0ff69b`。原版 MMIO 和 GTIM 的生成方式保持不变。只生成 MMIO 流水线的对照入口为 `CPU_TEST.Soc.GenerateMpwPipelined`。

## 2. 创建布图与时序优化检查点

```bash
run=$(mktemp -d "$PWD/Peripheral/spinal/target/timing-XXXXXX")
echo "$run"
python3 -B mpw/backend/project.py "$run/pwm" --side 1400 --rtl-dir "$rtl"
ecc check --project "$run/pwm"
ecc run --project "$run/pwm" --from synthesis --to post_floorplan --plain
python3 -B mpw/validation/continue.py "$run/pwm/default" "$run/pwm-backend" \
  --fresh --rtl-dir "$rtl" --to diff_sizing
python3 -B mpw/validation/checkpoint.py "$run/pwm-backend/flow" diff_sizing pwm-tree --to legalization
python3 -B mpw/validation/verify.py "$run/pwm-tree/flow" cts
python3 -B mpw/validation/verify.py "$run/pwm-tree/flow" legalization
python3 -B mpw/test/padpins.py "$run/pwm-tree/flow"/*_legalization_*/output/ChipTop_legalization.def.gz
python3 -B mpw/validation/checkpoint.py "$run/pwm-tree/flow" legalization pwm-opt --pad-pins --to timing_optimization
```

初始 CTS 的覆盖完整，但偏斜超限时 `verify.py` 会保留失败退出码。`--pad-pins` 在单独项目中为 56 个端口增加已验证的 MET4 形状。此处沿用 1.4 mm 的 IO 布局。`mpw/test/padpins.py` 的四个锚点只适用于该布局。

本轮取自 Sizer 已合法化的 `data/to/sizer_setup.def.gz`、`sizer_setup.v.gz` 和同一步的 `script/`。默认保持优化在数千轮后仍有相同违例，保留其未完成状态。后续改用独立的逐端点 ECO。若 ECC 完成时清理了工作目录，可在该步骤的 `log/hold_initial` 出现后，另存本次 setup 导出和相应脚本。不要将中间导出标为整步成功。

## 3. 建立 PWM 的首轮路由与 GPIO 试验

```bash
ws=$run/pwm-opt/flow
python3 -B mpw/validation/hold_eco.py "$ws" "$run/pwm-eco"
python3 -B mpw/validation/setup_eco.py "$ws" "$run/pwm-eco" "$run/pwm-sized" --drive-111
python3 -B mpw/validation/pin_access.py "$run/pwm-sized/second/eco.def" \
  "$run/pwm-sized/second/eco.v" "$run/pwm-safe" --project "$run/pwm-eco" --pwm
ecc run --project "$run/pwm-safe" --workspace flow --from routing --to rcx \
  --set rcx.thread_num=8 --plain
python3 -B mpw/validation/gpio_sizing.py "$run/pwm-safe" "$ws" \
  "$run/pwm-safe/seeded.def" "$run/pwm-safe/seeded.v" "$run/pwm-ranked"
```

`hold_eco.py` 和 `setup_eco.py` 遇到剩余负裕量时输出指标并返回 1，需检查 `metrics.json` 及已有 DEF 和网表。首次估算仍有违例，后续路由用于确定关键路径。物理输入和模板不匹配、网表单元清单不一致或工具异常时不要继续。`--drive-111` 将 S2 绑高，后续必须使用同样的驱动设置做等价检查。GPIO 试调只更新 OpenSTA 内存中的单元，使用现有寄生值筛选。实际采用前还要重新合法化与提取。

## 4. 重放已验证的改动

如果本机已经有 `pwm-opt/flow` 和 `pwm-ranked`，可从本节开始。重放使用特定布局的 SHA-256、单元型号、负载引脚与布线连接，入口 `pwm-ranked/legalized/eco.def` 的摘要为 `5d9395876828806f98f6f69c41ac627a2c4b9fcfa0fa11fc61540b88e89da039`。布局有差异时重放会中止。需要根据实际路径重新选择和验证替换，不能替换摘要强行重放。

```bash
mpw/validation/replay_timing.sh "$run/pwm-opt/flow" "$run/pwm-ranked" "$run/replay"
project=$run/replay/brake24
ecc run --project "$project" --workspace flow --from routing --to sta \
  --set rcx.thread_num=8 --set sta.max_parallel_corners=13 --plain
python3 -B mpw/validation/verify.py "$project/flow" routing
python3 -B mpw/validation/verify.py "$project/flow" filler
python3 -B mpw/validation/lec.py "$run/pwm/default" "$project/flow" "$run/proof" --drive-111
STAGE=filler mpw/test/gate.sh "$project" flow
```

物理 ECO 先重放 `pwmfast → board → bypass → refpair → refpairend → threshold_h`，调整 SPI 接收逻辑和短路径，补偿 54 个端点。移除 27 个内部数据缓冲器、将选择器 A 端接到同源 CLKIN 输入单元的 XC 输出、成对调整时钟缓冲级，再对 GPIO 关键路径做尺寸调整。交换 25 个等尺寸阈值型号后，依次重放 `lightclock → margin6 → final_svt → bkin → brake24`，调整转换时间、电容、同步器时钟延迟与 BKIN 分支。最后一段选择 `buffer24`，名义坐标为 (690, 1010) µm，合法化后为 (690, 1008) µm。各项目独立生成，原始网表和 PDK 保持不变。

## 5. 寄生提取后检查

```bash
export STA_JOBS=4
for load in 7 11.4451; do
  MPW_LOAD_PF=$load mpw/backend/extracted.sh "$project/flow"
  python3 -B mpw/validation/timing_report.py "$project/flow" --load-pf "$load" >"$run/stock-$load.json"
  MPW_LOAD_PF=$load mpw/backend/extracted.sh "$project/flow" --electrical
  python3 -B mpw/validation/electrical_report.py "$project/flow" --load-pf "$load" >"$run/limits-$load.json"
done
python3 -B mpw/validation/pad_arc_check.py "$project" "$run/drive111" --parallel-corners 6
python3 -B mpw/validation/compare_pad_arcs.py "$project/flow" "$run/drive111" --jobs 4
python3 -B mpw/validation/compare_pad_arcs.py "$project/flow" "$run/drive111" --summarize >"$run/arc-comparison.json"
```

`extracted.sh` 对两组模式逐角检查。存在黑盒、未标注驱动、未约束路径或负裕量会返回非零。`timing_report.py` 合并原厂 ECC 与 OpenSTA 结果，原厂 ECC 有违例时也会返回非零。保留 JSON 和日志供复核，不要仅按进程状态判断收敛。`pad_arc_check.py` 在独立目录按实际绑带生成条件弧诊断，`compare_pad_arcs.py` 在同一份 SPEF 上核对全套 OpenSTA 结果。诊断目录不能充当原厂报告的来源。

在资源足够的服务器可并行运行独立目录，使用 `STA_JOBS` 限制 OpenSTA 并发，`sta.max_parallel_corners` 控制 ECC 并发。本轮 8 线程单次 RCX 实测峰值约 71,207 MB，6 个并行 ECC STA 角峰值约 96,816 MB，13 个并行角的一次运行峰值约 202,065 MB。上面的 `sta.max_parallel_corners=13` 用于高内存服务器，低内存机器可设为 1。受布局和工具版本影响，运行前结合可用内存与磁盘余量调整。

单独检查传播时钟跨度和转换时间、电容时，可将下列命令中的 `PLL_MODE` 改为 1 覆盖 PLL 模式。

```bash
CORNER=ss PLL_MODE=0 MPW_LOAD_PF=7 MPW_PROPAGATED=1 MPW_ELECTRICAL=1 \
  NETLIST="$project/flow/sta-modes/extracted-7/mapped.v" \
  MPW_SPEF="$(realpath "$project/flow"/*_rcx_ecc/output/ChipTop_Cworst_125C.spef.gz)" \
  sta -no_init -exit mpw/backend/modes.tcl
```
