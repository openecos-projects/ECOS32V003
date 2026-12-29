# X01 · ECOS32V003 AXI4 互联选型实验

**推荐 Compact 作为集成候选。** 保留 SpinalHDL 1.15.0 的读写译码器、轮询仲裁器、写数据路由和错误响应。用 [Fabric.scala](Fabric.scala) 手动连接，在每个发起端每方向只允许一笔在途事务的前提下，写路由队列深度取 1。此目录保留旧地址布局的历史对照实验。正式互联见 [SystemFabric](../../Soc/SystemFabric.scala)，运行 [整机回归](../../Soc/test/README.md) 可验证新版地址和双 Bank。

## 比较范围

基线为 `33b7742`。单主机对照复现 `Soc.scala` 一级 AXI 译码，目标端口为 SRAM0、Flash、PSRAM、共享 MMIO 桥。五目标实验在 `0x10000800` 增加第二个 2 KiB SRAM。双主机原型对五个目标均建立读写连接，未实现访问权限裁剪。综合边界到目标 AXI 端口，不计 CPU、DMA、宏、目标控制器或 MMIO 桥。单主机保留原 1 位 ID 接口；双主机假设每端只有一个固定 ID（`idWidth=0`），目标侧 1 位 ID 标识来源。接入 CPU 时需适配并验证请求 ID 始终为 0，响应 ID 回填 0。不能直接丢掉变化的 ID。

源码依据为 [SpinalHDL 1.15.0 源码包](https://repo.maven.apache.org/maven2/com/github/spinalhdl/spinalhdl-lib_2.13/1.15.0/spinalhdl-lib_2.13-1.15.0-sources.jar) 中 `spinal/lib/bus/amba4/axi/` 下的 `Axi4Crossbar.scala`、`Axi4Decoder.scala`、`Axi4Arbiter.scala` 和 `Axi4ErrorSlave.scala`。

- 工厂默认 `pendingMax=7`，只允许同方向追加到同一目标。`lowLatency=false` 在译码至仲裁间插入地址有效信号流水级。工厂内写路由队列固定 4 项。
- 读地址与写地址分别轮询。写路由按已选主机排队，最后一个写数据拍握手后才释放，响应通过 ID 高位返回。轮询单位是地址事务，不保证等字节带宽或固定等待上界。
- `pendingMax=1` 限制的是每个主机每方向的在途数。目标端可能同时接受两个来源的请求。目标需原样返回 ID，AXI4-Lite 桥需保留来源直到响应。

## 同条件综合与 RTL 仿真

| 原型 | 端口 | `pendingMax` | 地址有效流水 | 写路由深度 | DFF | 面积 µm² | 建立裕量 ns | 32 次单字读 / 写周期 |
|---|---|---:|---|---:|---:|---:|---:|---:|
| Single4 | 1×4 | 1 | 无 | — | 27 | 963.00 | +8.979 | 64 / 96 |
| Single5 | 1×5 | 1 | 无 | — | 29 | 1042.92 | +8.905 | 64 / 96 |
| FactoryDefault | 2×5 | 7 | 有 | 4 | 176 | 8179.92 | +8.633 | 96 / 128 |
| FactoryOne | 2×5 | 1 | 有 | 4 | 164 | 7676.64 | +8.803 | 96 / 128 |
| FactoryFast | 2×5 | 1 | 无 | 4 | 144 | 7529.76 | +8.074 | 64 / 96 |
| Compact | 2×5 | 1 | 无 | 1 | 104 | 6679.80 | +7.849 | 64 / 96 |

ICS55 9T SVT SS 1.08 V 125 °C，Yosys 0.52、ABC、OpenSTA 2.0.17。周期 12.5 ns，输入、输出预算各 1 ns，时钟不确定度 0.25 ns，输出负载 20 fF。面积为标准单元之和。Compact 最差路径从 DMA AW 地址到 CPU AWREADY。此路径跨越模块边界，需连入实际 Master 和 Slave 后再查组合环路与时序。本实验没有布线寄生、保持时间或整机签核结论。

上表周期来自单笔等待应答的流量源和简化目标。默认工厂的多笔在途优势在此负载下未使用。每个双主机原型另测同目标 64 笔读和 64 笔写的交替授权、读写并发、1～8 拍突发、分拍 AW/W、响应背压、SLVERR 和 DECERR。每个原型的随机等待阶段为 640 笔事务。阻塞 Flash 的读响应时，另一主机仍能串行完成 8 组模拟 MMIO 读与 SRAM 写，默认版 56 拍，两个低延迟版本 40 拍。此项只检查通路进展，未实现 DMA 搬运器。

## 接入真实目标后的结果

FactoryFastSystem 和 CompactSystem 各接两份现有 `AxiSram` 与仓库内 ICS55 行为模型，再通过 ID 移除、突发拆分和二级译码接入 ATIM。主机仍为测试驱动，Flash 与 PSRAM 口停用。两种实现得到相同结果。

| 两个主机合计工作量 | 同一 Bank | 不同 Bank |
|---|---:|---:|
| 64 次单字读 | 129 拍 | 128 拍 |
| 64 次单字写 | 97 拍 | 96 拍 |
| 16 次各 16 字突发读 | 259 拍 | 152 拍 |

单字请求等待各自响应，现有 SRAM 流水线可交错服务，分 Bank 收益很小。长突发连续占用端口时，分 Bank 节省 41.3% 周期。两版均通过 SRAM 突发写回读、两个主机争用 ATIM 的 CCR1/CCR2、错误响应及 Yosys 连接检查。

**已复现的边界问题。** 从 `0x100007FC` 发起两拍 32 位 INCR 读，首拍 OKAY，第二拍 DECERR。2 KiB 边界在同一 4 KiB AXI 页内，译码器按首地址路由，现有控制器逐拍检查范围。若采用这种布局，主机或桥必须在 Bank 边界切分，写入更应在发起前检查范围。另一种做法是让每个独立目标的边界都按 4 KiB 对齐，并保证各主机遵守 AXI 突发限制。当前测试明确检查此限制，未实现切分。

## 复现

从仓库根目录运行。使用工程指定 JDK 17、sbt 1.10.2，另需 Python 3、Icarus Verilog 12 与 Yosys。`run.sh` 仅在该次 sbt 会话中添加实验源文件。生成物位于 `Peripheral/spinal/target/xbar/`。

```bash
Peripheral/spinal/bench/xbar/run.sh
```

提供本地 `LIBERTY` 绝对路径会启用工艺映射和建立时序检查，需要 `yosys-abc`、`sta` 以及 ICS55 9T SVT 库。使用仓库内 ATIM 的 `ics55.constr`，脚本假定路径无空格。

```bash
export LIBERTY="$ICS55_SVT_LIB_DIR/ICsprout55_9TSVT_ss_v1p08_125c_basic_nldm.lib"
Peripheral/spinal/bench/xbar/run.sh
```

生产接入前还要验证 DMA 权限与自访问隔离、CPU 实际 XIP 流量、慢速外设背压、复位中的未完成事务和完整 SoC 时序。若后续 DMA 需多笔并发，需重新评估队列深度和默认工厂吞吐量。
