# ECOS32V003

面向 ICS55 v2 9T 独立 MPW 工程片的 RISC-V MCU。当前 RTL 集成无缓存 Darch RV32IMA、20 KiB 双 Bank SRAM、4 KiB Boot ROM、外置 QSPI XIP 和 40 路 GPIO。主频目标为 100 MHz。RV32IMA 流水线版已通过双模式零延迟综合后启动，综合后时序仍有违例，整片等价检查尚未完成。已归档的布线和提取结果基于先前的 RV32IM 版本。

| 入口 | 内容 |
|---|---|
| [芯片顶层](mpw/rtl/ChipTop.sv) · [SoC](Peripheral/spinal/Soc/Soc.scala) | 100 MHz 外部直通或 25 MHz 参考经本地 PLL 倍频，独立 40 kHz 低速输入 |
| [RV32IMA 集成回归](mpw/validation/integration.md) · [RV32IM 提取后时序](mpw/reports/validation/timing-driven/pwm/README.md) · [重放](mpw/validation/timing.md) | `brake24` 在 OpenSTA 两种模式、两套负载与 13 个角全部通过建立和保持检查。ECC 原厂库仍有外部端口建立违例 |
| [MPW 说明](mpw/README.md) · [验证与证据](mpw/validation/README.md) | 工艺宏、固件、门级、等价与后端检查 |
| [布线预览](mpw/reports/ChipTop_routing.png) · [GDS 金属层](mpw/reports/ChipTop_filler.gds.png) | 现有诊断路径。四个硬宏仍为抽象视图，不能交付流片 |
| [对标差异](docs/soc/CH32V103-comparison.md) · [启动与烧录](boot/README.md) · [A-IP 接口](mpw/validation/aip.md) | CH32V103C8T6、UART ISP、模拟 IP 对接边界 |

## 换机跑优化

从仓库根目录用 Bash 执行。下面是原始四宏基线的迁移流程。复核优化候选请按[时序验证指南](mpw/validation/timing.md)操作。原机器 7 GiB RAM 加 4 GiB swap 未能完成 RCX。新服务器 8 线程 RCX 峰值约 71,207 MB，6 角并行 ECC STA 峰值约 96,816 MB。可按内存余量调整并行度，同一工作区只运行一个 ECC 流程。

```bash
git clone https://github.com/openecos-projects/ECOS32V003.git
cd ECOS32V003
```

### 1. 初始化工具和工艺视图

准备 Python 3.11+、Git、curl、tar、bzip2、GNU Make、sha256sum、flock。已有 ICS55 v2 PDK 可直接指定 `ECC_PDK_ROOT`。首次安装参考 [PDK 官方说明](https://github.com/openecos-projects/icsprout55-pdk/tree/525ac37736bc43223259d853e20314f5bf60fe33)。需要三种阈值的 9T BASIC LEF/Liberty/GDS 和 CDG IO/PAD 库。请将 PDK 放在仓库外。

```bash
export ECC_PDK_ROOT="$HOME/PDK/icsprout55-pdk"
# 以下三行仅在尚未安装 PDK 时执行
git clone https://github.com/openecos-projects/icsprout55-pdk.git "$ECC_PDK_ROOT"
git -C "$ECC_PDK_ROOT" checkout --detach 525ac37736bc43223259d853e20314f5bf60fe33
make -C "$ECC_PDK_ROOT" unzip
```

已有 ECC、配套 OSS CAD Suite、Sizer 和 Kepler Formal 的环境可跳过 `bootstrap.sh`，确保 `ecc` 在 `PATH` 上并运行 `ecc doctor --plain`。否则用下列脚本在本地 `target/` 解压固定版本并验哈希，无需 sudo。工具链压缩包合计约 1.3 GB。

```bash
source mpw/env.sh
mpw/validation/bootstrap.sh
source Peripheral/spinal/target/mpw/validation/ecc-env
mpw/prepare.sh --views
```

`--views` 只拉取并校验官方 PLL、两块 SRAM 和原编译 ROM 视图，无需运行 Scala。新终端重新加载 `mpw/env.sh` 和 `ecc-env`。不要将 PDK、厂商包、网表、DEF 或 GDS 推到公开仓库。

### 2. 有旧机器的检查点时

检查点目录 `ECOS32V003-handoff` 通过内网或 SSH 单独复制。包含已验证的 1.4 mm Floorplan、填充后 DEF/网表、当时生成的 CPU/SoC RTL 和时钟约束。Git 中的 [SHA-256 清单](mpw/validation/handoff.sha256) 校验输入。无需复制旧机器的 `target/`、绝对路径或 ECC 数据库。以下命令中的 `OLD_HOST` 用旧机器的 SSH 地址或别名替换。

```bash
scp -r OLD_HOST:ECOS32V003-handoff "$HOME/"
snap="$HOME/ECOS32V003-handoff"
run=$(mktemp -d "$PWD/Peripheral/spinal/target/opt-XXXXXX")
echo "$run"
python3 -B mpw/validation/continue.py "$snap" "$run/plan" --snapshot preplace --to diff_sizing --dry-run
python3 -B mpw/validation/continue.py "$snap" "$run/backend" --snapshot preplace --to diff_sizing
```

`--dry-run` 会创建输入目录并验证 ECC 的执行计划。正式运行使用不同的新目录。完成 `diff_sizing` 后单独建立系统时钟树，避免静态时钟选择器后的端点漏检。只做时钟树试验时，给下方 `checkpoint.py` 命令追加 `--to cts`，在后续合法化和时序优化前检查覆盖率与偏斜。省略 `--to` 时默认运行到 `harden`。

```bash
python3 -B mpw/validation/checkpoint.py "$run/backend/flow" diff_sizing tree
python3 -B mpw/validation/verify.py "$run/tree/flow" cts
```

**只接着上次的寄生提取跑**时，可独立执行以下命令。它读取原有诊断版的填充后网表和 DEF，保留 CTS 后时钟约束，不需要重跑综合和布线。此结果不能代表重新优化后的设计。正式 RCX 默认 1 线程，STA 同时只跑一个角。

```bash
snap="$HOME/ECOS32V003-handoff"
run=$(mktemp -d "$PWD/Peripheral/spinal/target/extract-XXXXXX")
echo "$run"
python3 -B mpw/validation/continue.py "$snap" "$run/plan" --snapshot rcx --to sta --dry-run
python3 -B mpw/validation/continue.py "$snap" "$run/extract" --snapshot rcx --to sta
```

若中断，记录 `run` 的实际路径，再用 `ecc status --project "$run/extract" --workspace flow --plain` 检查，`ecc run --project "$run/extract" --workspace flow --resume --plain` 继续。前面的布局工程对应 `"$run/backend"`。新目录请避免空格。快照限定为原四宏测试版，修改生产 RTL 或切换 ROM 后应从源码重建。

### 3. 仅有 Git 仓库或已更改 RTL 时

额外需要 JDK 17、sbt 1.10.2、sv2v 0.0.13、RISC-V binutils（默认 `riscv64-unknown-elf-`）。SpinalHDL 1.15.0 和 Scala 2.13.14 由 sbt 管理。详见 [SpinalHDL 工程指南](Peripheral/spinal/AGENTS.md)。在上述 ECC 环境中执行以下命令，仅重建 1.4 mm 基线。`--fresh` 复核本次生成的 DEF、网表、RTL 和时序文件，不要求新运行与历史压缩文件逐字节相同。

```bash
mpw/prepare.sh
run=$(mktemp -d "$PWD/Peripheral/spinal/target/rebuild-XXXXXX")
echo "$run"
python3 -B mpw/backend/project.py "$run/chip" --side 1400
ecc check --project "$run/chip"
ecc run --project "$run/chip" --from synthesis --to post_floorplan --plain
python3 -B mpw/validation/continue.py "$run/chip/default" "$run/backend" --fresh --to diff_sizing
python3 -B mpw/validation/checkpoint.py "$run/backend/flow" diff_sizing tree
```

### 验证边界

- [主线 RV32A 实现](https://github.com/openecos-projects/ECOS32V003/pull/19) 在核内跟踪保留地址。软件须确保原子操作期间 DMA 不访问同一个字。SYSINFO `+0x14` 和 `misa` 均返回 `0x40001101`。
- 归档布线样本沿用原四宏配置。标准单元逻辑 ROM 版通过数字启动测试，尚未跑整条物理流程。只跑逻辑 ROM 功能时执行 `mpw/validation/boot.sh`，无需原厂 ROM。
- 旧样本因内存限制使用了 CPU 放置诊断模式并跳过 `diff_sizing`。CTS 的系统和外部时钟树偏斜超标。Sizer 在 `clkin` 上报告 `GRT-0042`，之后的路由从合法化检查点另行开始。新机器需检查这些问题，不能以路由完成替代时序收敛。
- 旧诊断样本没有完整 SPEF。新候选已生成 9 份 SPEF，通过 DEF 级 LVS、DRC 和网表等价检查。天线数据仍缺 15 个引脚，原版 ROM、PLL、两块 SRAM 尚缺实体 GDS。时钟偏斜、电气规则与 ECC 建模告警仍需处理。
- 完整功能回归见 [run.sh](mpw/validation/run.sh)。额外需要 Icarus、Yosys、SymbiYosys、Boolector、OpenSTA、Verilator、C++ 工具链和 `pyslang`。`SOC_JOBS` 控制 14 组整机仿真的并行数，默认 1。历史 MPC 测试仅用于兼容性。旧的 `spinal/` 目录不作为当前构建入口。
