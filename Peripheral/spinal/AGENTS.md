# ECOS32V003：给 AI 助手的 SpinalHDL 环境指南

目标是从当前仓库生成 `verilog/Soc.v`。先完成第 1、2 步；仅在需要 CPU 联编或整机检查时执行第 3 步。下文使用 Linux / WSL2 和 Bash，所有命令都从 **ECOS32V003 仓库根目录**开始执行。

## 1. 准备 JDK 和 sbt

使用 **JDK 17**、**sbt 1.10.2**、**Scala 2.13.14**、**SpinalHDL 1.15.0**。版本由 [project/build.properties](project/build.properties) 和 [build.sbt](build.sbt) 固定。sbt 自动解析 Scala、SpinalHDL core/lib 和 IDSL 编译器插件；不要单独安装 Scala、引入私有 shared 库或复制其他工程的构建缓存。

```bash
test -f Peripheral/spinal/build.sbt && test -f Peripheral/spinal/Soc/Soc.scala
java -version
javac -version
command -v sbt || command -v cs
```

如果缺少 JDK，在 Ubuntu 上经用户允许后执行 `sudo apt-get update && sudo apt-get install -y openjdk-17-jdk-headless ca-certificates curl gzip`。有多套 Java 时，将 `JAVA_HOME` 指向 JDK 17，并将 `$JAVA_HOME/bin` 放在 `PATH` 最前面。

已有 `sbt` 或 Coursier（`cs`）就跳过下面的安装。两者都没有时，可在用户确认后按 [Coursier 官方说明](https://get-coursier.io/docs/cli-installation) 安装；例如 Linux x86-64 下，在当前终端执行：

```bash
(
  set -euo pipefail
  test "$(uname -m)" = x86_64
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  curl -fL https://github.com/coursier/launchers/raw/master/cs-x86_64-pc-linux.gz -o "$tmp/cs.gz"
  gzip -d "$tmp/cs.gz"
  install -Dm755 "$tmp/cs" "$HOME/.local/bin/cs"
)
export PATH="$HOME/.local/bin:$PATH"
cs version
```

首次构建需要访问 Maven Central 等依赖源。下载失败时检查网络、证书、代理或已批准的镜像，不要关闭 TLS 校验或随意升级版本。

## 2. 生成并检查 SoC

```bash
(
  set -eu
  cd Peripheral/spinal
  if command -v sbt >/dev/null; then
    sbt compile 'runMain CPU_TEST.Soc.GenerateSoc'
  else
    cs launch sbt:1.10.2 -- compile 'runMain CPU_TEST.Soc.GenerateSoc'
  fi
  test -s ../../verilog/Soc.v
  grep -q '^module Soc ' ../../verilog/Soc.v
  sed -n '/^module Soc /,/^);/p' ../../verilog/Soc.v
)
```

确认本次命令退出码为 0、日志包含 `[Done]`，再检查顶层端口。不要将上次生成的文件当成本次成功的证据。当前实验顶层除 `clk/resetn` 外引出 `boot0`、Flash 和 16 路 GPIO。UART 通过 GPIO 交换矩阵接出，没有独立引脚。PSRAM IP 源码保留，不实例化。

- sbt 工程根是 `Peripheral/spinal/`。[SysConfig.scala](SysConfig.scala) 需要的 `spinal.project.root` 是上两级的 **ECOS32V003 仓库根目录**，已由 `build.sbt` 传给 fork 出来的 JVM。IDE 中建议直接调用上述 sbt 任务。
- 整机入口在 [Soc/Soc.scala](Soc/Soc.scala)。不要用 `run` 猜主类：[Main.scala](Main.scala) 的 `CPU_TEST.MyTopLevelApp` 只生成精简 UART。
- 单独生成外设时将主类替换为 `CPU_TEST.peripheral.Uart.UartGen`、`CPU_TEST.peripheral.Mux.MuxGen` 等。文件夹是 `Peripheral`，Scala 包名是小写 `peripheral`。各外设的 `Core.scala` 是必需的逻辑，不要排除。
- `target/`、`project/target/`、仓库根的 `verilog/` 和 `simWorkspace/` 是本地产物，不作为本目录的源码提交。

## 3. 可选：解析 CPU、ROM 和 SRAM 黑盒

`Soc.v` 实例化 `darch_cpu_flat`、`darch_irq_flat`、`ics55_ecos_rom_1024x32_m8_b1`、`ics55_ecos_sram_2048x32_m8`、`ics55_ecos_sram_3072x32_m8` 以及 ICS55 的 `CKGTX1_9TSVT`、`CLKMX2X1_9TSVT`、`BUFX8_9TSVT`，**不包含它们的实现**。仅生成 `Soc.v` 不需要下面的工具或 SRAM 文件。

CPU 使用仓库根的 `core/` 原生 SystemVerilog 和 [展平封装](BlackBox/rtl/darch_cpu_flat.sv)。装有 `sv2v` 时，按以下顺序转为 Verilog：

```bash
(
  set -eu
  mkdir -p verilog
  sv2v --top=darch_cpu_flat \
    core/{darch_decode_pkg,axi_if,darch_adder,darch_div,darch_lzc,darch_mul,darch_qtab,darch_alu,darch_arbiter,darch_csr,darch_exu}.sv \
    core/{darch_gpr,darch_idu,darch_ifu,darch_lsu,darch_cpu}.sv \
    Peripheral/spinal/BlackBox/rtl/darch_cpu_flat.sv > verilog/darch_cpu_flat.v
  Peripheral/spinal/BlackBox/rtl/irq-flat.sh >> verilog/darch_cpu_flat.v
  grep -q '^module darch_cpu_flat' verilog/darch_cpu_flat.v
  grep -q '^module darch_irq_flat' verilog/darch_cpu_flat.v
)
```

首次联编前在仓库根目录运行 `Ecosip/fetch-sram.sh` 和 `Ecosip/fetch-rom.sh` 获取宏。`boot/build.sh` 另行生成 ISP 的 `.romcode` 和仿真模型。Flash 模式将 `boot0` 接低。SRAM 使用 2048×32 与 3072×32 两个 Bank（共 20 KiB），视图位于仓库根下的 `Ecosip/`。层级检查只用 `_stub.v`；功能仿真改用厂商行为模型 `.v`；物理实现另需对应的工艺视图。同名模型不要一起编译，也不要把空桩用于功能验证。缺少模型时明确报告阻塞在哪一步。

以下 Yosys 检查默认使用 `Ecosip/` 下的桩文件，也可用 `SRAM0_STUB` 和 `SRAM1_STUB` 指定其他授权路径。此步骤只验证连接与层级，不替代仿真和时序检查。

```bash
(
  set -eu
  m0=ics55_ecos_sram_2048x32_m8
  m1=ics55_ecos_sram_3072x32_m8
  SRAM0_STUB=${SRAM0_STUB:-Ecosip/$m0/verilog/${m0}_stub.v}
  SRAM1_STUB=${SRAM1_STUB:-Ecosip/$m1/verilog/${m1}_stub.v}
  test -f "$SRAM0_STUB" && test -f "$SRAM1_STUB"
  rom=ics55_ecos_rom_1024x32_m8_b1
  yosys -p "read_verilog -lib Ecosip/$rom/verilog/${rom}_stub.v \"$SRAM0_STUB\" \"$SRAM1_STUB\"; read_verilog -sv Peripheral/spinal/Peripheral/Rcc/test/icg.v verilog/Soc.v verilog/darch_cpu_flat.v; hierarchy -check -top Soc; proc; check -assert; select -assert-count 1 t:$m0; select -assert-count 1 t:$m1"
)
```
