# ECOS ATIM 高级控制定时器规格书

[独立 RTL 与验证记录](validation.md) 包含两档时钟回归、死区安全属性、ICS55 工艺映射、预布局时序和门级输出比对。实现位于 [Peripheral/spinal/Peripheral/Atim](../../Peripheral/spinal/Peripheral/Atim/)，已接入 [SoC 顶层](../../Peripheral/spinal/Soc/Soc.scala)。[整机验证记录](soc-test.md) 给出引脚、地址、中断和复现步骤。独立测试运行 [check.sh](../../Peripheral/spinal/Peripheral/Atim/test/check.sh) 可复现。

[输入处理阶段评估](ATIM-input-review.tex) 覆盖 I01～I08，首页为方案索引，末页为验收清单与决策栏。已采用 A、B、A、A、B、B、A、B。功能规格 v0.16 与微架构 v0.15 共用[输入规则](input-contract.tex)，[输入微架构](input-architecture.tex)给出逐拍时序与联合验收。在 `docs/atim` 执行 `latexmk ATIM-input-review.tex` 可从[评估主文件](ATIM-input-review.tex)和[时序与验收章节](input-timing.tex)生成。

[微架构设计 v0.15](ATIM-architecture.tex) 记录 M01～M05、T01～T06、I01～I08，以及[捕获比较、输出保护、主从同步、总线和验证](implementation.tex)的首版实现约定。进入 `docs/atim` 执行 `latexmk ATIM-architecture.tex`，输出为 `build/ATIM-architecture.pdf`。

v0.16 确定输入处理 I01～I08。五路两级同步，配对交叉后独立滤波，共享采样相位，先建立基线再产生边沿。ETR 先滤波再分频。重配同拍处理按首版实现约定验证。引脚裕量和 MTBF 待工艺数据确认。

v0.15 确定 T06.7 采用方案 A。Break 禁止七路输出并取消待导通请求，计数和捕获照常运行，UEV 与 COM 照常提交。恢复时按生效配置重新执行完整死区。

v0.14 确定 T06.6 采用方案 A。单脉冲停止优先于同拍触发启动，触发事件保留，启动请求不排队。

v0.13 确定 T06.5 采用 A + A2。SR 同拍置位优先。本通道读快照与新捕获同拍时返回旧值，保存新值并置 CCxIF，不新增 CCxOF。已有 CCxOF 仍需写 0 清除。

v0.12 确定 T06.4 采用方案 A。重载使用拍前 RCR，同拍写入的新值留至下次重载。

v0.11 确定 T06.3 采用方案 B。硬件输入捕获使用自然步进及边界处理后、从模式复位前的 CNT。无步进或有效写 CNT 时捕获拍前值。

v0.10 确定 T06.2 采用方案 B。UG 与自然更新同拍只提交一次，保留自然更新来源。URS=1 时仍可产生更新请求，UDIS=1 时只执行重初始化。

v0.9 确定 T06.1 采用方案 A。有效写 CNT 取消同拍自然步进及其派生事件，预分频器正常推进，独立事件仍按来源处理。

v0.8 确定 T05 采用 ATIM 内部 `PreloadRegister` Area。关闭 ARR 或输出 CCRx 预装载时立即同步，UDIS 不屏蔽此操作。

v0.7 确定 T04 采用 8 位递减重复计数器。运行中写 RCR 在下次重载时生效。UG 或从模式复位可提前重载。

v0.6 确定 BKIN 异步关断、同步恢复。停钟期间故障锁存并禁止七路输出。两级同步释放后，默认由软件重新使能，也可配置在有效更新事件自动恢复。互补通道重新执行完整死区。物理时限和引脚安全电平见 Q1。

v0.5 明确本阶段为 MPC 测试流片，暂不考虑 DFT。ATIM 无需扫描端口、测试旁路、扫描链插入或 ATPG。BKIN 关断和恢复的功能及时序验证仍在范围内，具体要求见 Q1。

v0.4 采用 16 位线性死区编码。`DEADTIME[15:0]` 直接表示 0～65535 个 IP 时钟周期，独立于 PSC 和 CKD。建议偏移 `0x50`，`BDTR[7:0]` 保留。

v0.3 确认只对标 CH32V103 TIM1 的功能。主计数、自动重载与四路捕获比较固定 32 位。ATIM 独立开发，SoC 中的 ATIM 和 GTIM 通过可选的事件标记区分连续脉冲与持续电平，默认独立接口不变。每对互补输出使用一个双向共用的死区倒计数器，三对独立运行。

在仓库根目录执行以下命令。输出为 `build/ATIM-spec.pdf`。

```sh
cd docs/atim
latexmk ATIM-spec.tex
```

自动重编译可用 `latexmk -pvc -view=none ATIM-spec.tex`。清理使用 `latexmk -C ATIM-spec.tex`。

需要 XeLaTeX、latexmk、ctex、xeCJK、geometry、fancyhdr、booktabs、tabularx、TikZ、lastpage、colortbl 和 hyperref。入口会优先选用印水字体，旧版 TeX Live 可用 Fandol。`assets/ecos-logo.pdf` 是由 ECOS 标志导出的矢量源图，构建时无需另装 SVG 转换器。

[主文件](ATIM-spec.tex) 定义版本、接口和评审状态。[计数与捕获](timer.tex)、[互补与保护](output.tex)、[寄存器与事件](registers.tex)、[验证](verification.tex) 可单独编辑。章节中的规则是 ECOS 设计提案。评审结论应同步更新字段、优先级和验收用例。
