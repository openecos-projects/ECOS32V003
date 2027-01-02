# DMA、Crossbar 与双 Bank SRAM 联合评审

**历史结果，含 PSRAM 端口。** 当前实验分支的测量顶层已去掉该端口，以下数值只适用于原配置。 本次使用修复 SPI 错误联动与捕获积压后的 RTL。测量顶层 [DmaSubsystem](../Subsystem.scala) 复用 DMA、MemoryFabric、两套 SRAM 控制器、真实 SRAM 宏和 MMIO 共享桥，保留 CPU、Flash、PSRAM 和七个外设端口作为测量边界。CPU 内核和外部从设备不计入面积。默认 `Soc` 的真实固件验证另见[整机回归](../../../Soc/test/README.md)。

## 同条件比较

使用 ECOS Chip Compiler v0.2.0-alpha.1、OSS CAD Suite 2026-12-28、ICS55 v2 9T、DELAY 4、80 MHz、`syn_sta`。两个工程均加载 2048×32 和 3072×32 SRAM 的 LEF 和 SS 1.08 V 125°C Liberty，各映射一个实例。ECC 自动生成的 `TYP_25_TYPICAL.tcl` 在两次运行中哈希相同，最大输出负载 200 fF，最大输入和输出延迟各占周期 60%。

| 条件 | 含宏面积 µm² | 建立 WNS / 违例路径 | 保持 WNS / 违例路径 | 电容 / 扇出 / 转换违例 | 估算总功耗 |
|---|---:|---:|---:|---:|---:|
| [原始映射](reports/joint-qor.rpt) | 169501.45 | −0.143 ns / 34 | −0.419 ns / 155 | 102 / 1 / 196 | [1.551 mW](reports/joint-power.rpt) |
| [工艺缓冲对照](reports/buf-qor.rpt) | 176541.97 | +1.136 ns / 0 | +0.075 ns / 0 | 0 / 1 / 0 | [1.640 mW](reports/buf-power.rpt) |

原始映射的 33 条输入到寄存器建立违例都从 CPU 读地址位 27 到 DMA 读响应寄存器，另有 1 条通往 CPU AWREADY。保持违例全部位于注册命令到 SRAM 输入，Bank 0 有 77 条，Bank 1 有 78 条。综合流程返回成功不能代替检查这些指标。

[缓冲对照脚本](buffer-cut.py) 仅在生成的实验副本上复用 `Soc/test/sram-hold.v`，对两个宏的动态命令输入共插入 310 个 DEL4X1，并用 BUFX8 隔离测量边界的输出负载。总面积增加约 4.15%。默认 SoC RTL 没有硬编码这些门。集成后应按实际负载、时钟偏斜和走线调整，检查剩余的 1 项扇出违例。本次无 SPEF、无实际活动文件，未覆盖 FF 快角或物理签核，功耗仅作对照。若使用缓冲对照作为后端起点，需验证组合等价和时钟门控等价。

[联合用例](joint_tb.sv) 分别在两组 RTL 与 ECC 导出的功能网表上运行。测试端通过真实 CPU 总线接口配置 DMA，搬运 16 字至 Bank 1 最后 64 字节，交错读取源数据，并检查中断、剩余计数、读回和写 1 清除。仿真使用厂商 SRAM 行为模型、Liberty 逻辑模型和 ICG 功能模型，无 SDF。默认 SoC 的 Darch CPU 回归还覆盖 SPI 越界后停发与恢复、ATIM 过捕获终止。

## 复现

将 `sbt`、`ecc`、`yosys`、`iverilog`、`vvp` 放入 PATH，设置 `ECC_PDK_ROOT`、`CHIPCOMPILER_OSS_CAD_DIR`。从仓库根目录执行，使用两个不存在的输出目录。`subsystem.sh` 保存真实 QoR 报告，退出码主要反映工具和报告是否正常生成，请检查报告的 `Summary` 和 `TDRC`。

```bash
Ecosip/fetch-sram.sh
d=Peripheral/spinal/Peripheral/Dma/ecc
out=$PWD/Peripheral/spinal/target/dma
"$d/subsystem.sh" "$out/ecc-joint"
ICS55_BUFFERS=1 "$d/subsystem.sh" "$out/ecc-buf"
"$d/joint-gate.sh" "$out/ecc-joint"
"$d/joint-gate.sh" "$out/ecc-buf"
```

旧版[独立 DMA 策略比较](README.md)保留为历史结果，不能直接与联合子系统的面积或时序比较。
