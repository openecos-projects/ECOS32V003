# 与 A-IP 的集成边界

只读核对 [XHTimmo/A-IP 27d2b81](https://github.com/XHTimmo/A-IP/tree/27d2b81002d37e9f56d9f69b7f2d6de1736ee4b5) 的公开接口和[覆盖计划](https://github.com/XHTimmo/A-IP/blob/27d2b81002d37e9f56d9f69b7f2d6de1736ee4b5/docs/phase1-ch32v103.md)。下表按该主库锁定的子模块版本记录。模拟设计由 A-IP 维护。本次未导入子模块、未修改上游、未运行上游前仿或联合签核。ECOS32V003 仍以 C8T6 的 10 个外部通道为对齐基准。

| 子库 | 当前接口 | 本项目的数字边界和后续核对 |
|---|---|---|
| [PMU 61c3e25](https://github.com/XHTimmo/ics55_pmu/tree/61c3e257efc724018806474776add55861f473c6) | `clk_aon`、`clk_core`、`mode_req`、`idle_ack`、`quiesce`、`isolate`、`core_reset_n` | PWR 现有三位独热请求需转换为两位模式。必须由 CPU 与互联共同确认空闲，不能把固定值当作应答。上电顺序、独立常开时钟、唤醒保持及复位域分离待联测 |
| [POR aa33ca7](https://github.com/XHTimmo/ics55_por/tree/aa33ca7ebf6fd082ddac7a0ea6643e589680498a) | `por_top` 的 `c/io/g` 电源端与 `clk/reset_n` | 现用外部 `por_n`。需分别验证掉电隔离、冷复位、系统复位和备份域保持，避免用受控时钟启动其自身的复位释放逻辑 |
| [PVD f8e39e5](https://github.com/XHTimmo/ics55_pvd/tree/f8e39e56007f6a3bc4248b020f0244977e9ea6d4) | `good_async`、`reference_ready`、`pls[2:0]`、`valid`、`undervoltage`、`pending`、`wake_request` | PWR 的 `pvdLow`、`powerGood` 当前仍为测试常量。后续须区分电源可用与门限检测有效，明确中断清除顺序，校准数字计时参数 |
| [TouchKey b92c790](https://github.com/XHTimmo/ics55_touchkey/tree/b92c7902616674def845989036b436743b684dff) | `touchkey_top` 为单通道 APB，含 `sense` | 当前 Touch 控制器使用十通道请求、标签和原始样本回传。不能直接连两个控制器。后续选择测量引擎接口或 APB 桥接，验证模拟开关互锁、超时、换通道残留和复位 |

A-IP 还包含 BGR、VREF、IREF、OTA、CMP、LDO、AnalogLib 与 Validation。其公开结果不计入本工程片的测试通过项。片内 LSI、ADC 模拟链、USB PHY 与 VBAT 仍需单独接入。PLL 与 SRAM 使用本项目锁定的 OpenECOS 版本，保留外部 POR、40 kHz LSI、NRST 和现有 PAD 模型作为测试边界。
