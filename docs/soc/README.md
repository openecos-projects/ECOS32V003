# ECOS32V003 SoC 总体架构设计规格书 v1.0

[阅读六页 PDF](SOC-architecture.pdf) · [架构源文件](SOC-architecture.tex) · [验收计划](acceptance.tex)

当前工程片已转向独立 MPW。见[第十二至十五阶段实现与验收](../../mpw/README.md)及[迁移前评估](MPW-assessment.md)。原 MPC 数据保留作历史对照。

[当前实现与 CH32V103C8T6 的对标差异](CH32V103-comparison.md) 采用 100 MHz 目标、40 GPIO、无 PSRAM 的实验配置。最新[备份域和外部接口验收](../../Peripheral/spinal/Soc/test/backup.md) 分别说明了 MPC 默认版、双时钟版和模拟前端验证版。见[第七至九阶段验收](../../Peripheral/spinal/Soc/test/c8.md)。[第六阶段的地址与实例资源分配](../../Peripheral/spinal/Soc/test/expansion/README.md) 记录了新 MMIO 和分组中断，以及多实例配置的验证范围。下方 v1.0 规格书保留早期的 80 MHz 和 PSRAM 规划。

本规格书记录 S01～S18 的设计决策。当前已接入[无缓存 Darch CPU](../../core/darch_cpu.sv)、AXI4 双主机互联、20 KiB 双 Bank SRAM、八通道 DMA 和 ATIM。功能回归见[整机测试结果](../atim/soc-test.md)。S18 列出验收计划，实际性能门槛待测量后评审。

| 页码 | 内容 |
|---|---|
| 1 | 系统目标、数据通路图与索引 |
| 2～4 | 处理器、互联、存储、外设、中断、启动和故障处理 |
| 5～6 | 功能验收用例与系统性能测量方法 |

## 本地编译

安装 XeLaTeX、latexmk、中文 TeX 支持及 TikZ 等排版依赖。未安装印水字体时使用 Fandol。排版文件与标志已随文档提供，无需检出其他分支。

```bash
cd docs/soc
latexmk SOC-architecture.tex
```

生成文件位于 `build/SOC-architecture.pdf`。更新发布版时，核对页码、链接与排版后，再将生成的 PDF 复制至本目录并随源码提交。
