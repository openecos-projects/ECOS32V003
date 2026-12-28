# ECOS32V003 SoC 总体架构设计规格书 v1.0

[阅读六页 PDF](SOC-architecture.pdf) · [架构源文件](SOC-architecture.tex) · [验收计划](acceptance.tex)

本规格书记录 S01～S18 的设计决策。文中“已接入”以 [ATIM 集成快照 33b7742](https://github.com/openecos-projects/ECOS32V003/commit/33b7742e2bf0992a87ed193f6fa1f9647dca5218) 为准，相关实现见 [PR #2](https://github.com/openecos-projects/ECOS32V003/pull/2)。双主机互联、双 Bank SRAM、无缓存 CPU 和 DMA 等属于目标架构。S18 列出验收计划，实际性能门槛待测量后评审。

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
