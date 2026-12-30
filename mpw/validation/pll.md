# OpenECOS PLL_TOP 独立验证

在仓库根目录运行 `mpw/validation/pll.sh`。使用已准备好的 `Peripheral/spinal/target/mpw/pll` 中的 `PLL_V02p2`，脚本自行加载 `Peripheral/spinal/target/atim-tools/pr-env`。需要 Python 3、Icarus Verilog 和 GNU coreutils。仿真文件 `pll.vvp` 和日志 `pll.log` 位于 `Peripheral/spinal/target/mpw/validation/pll/`。不调用 `mpw/test/clock.sh`。

本次实跑通过。脚本先按 `mpw/pll.sha256` 核验 7 个文件，检查视图，单独编译黑盒，再用原厂行为模型运行 `pll_tb.sv`。成功时可见 `PASS PLL_TOP views`、`PASS PLL_TOP regression` 且脚本退出码为 0。负例会触发厂商的 `[WARNING]` 和 `[ERROR]`，脚本要求恰好 6 次非法启动配置、1 次非法在线重配，其他 `[ERROR]` 会导致失败。仿真时间上限为 200 µs，外部超时为 20 秒。

## 视图核对结果

`pll_views.py` 按当前发布包的格式检查。黑盒与行为模型均为 15 个端口，展开 `N[7:0]` 和 `OD[1:0]` 后共 23 位。名称、方向、位序与 LEF 和三角 Liberty 一致。两份 Verilog 声明顺序不同，实例应按名称连接。没有独立 RESET 或 LOCK 端口，启停和复位恢复通过 EN 验证。

LEF 尺寸为 200 × 120 µm，与 Liberty 的 `area=24000` 一致。AVDD、DVDD、DVDD_DRV 为 POWER，AVSS、DVSS、DVSS_DRV 为 GROUND，均为 MET5 上的 INOUT。三角 Liberty 均以普通 `pin` 的 `inout` 声明六路供电，未定义 `pg_pin`。行为模型只辨认数字电平，无法验证电压容差、供电网络连接或接地方案。

| 文件角 | 默认工作条件 | 标称电压 | 温度 | timing 组 |
| --- | --- | --- | --- | --- |
| min | ics55_min | 1.32 V | −40 °C | 0 |
| typ | ics55_typ | 1.20 V | 25 °C | 0 |
| max | ics55_max | 1.08 V | 125 °C | 0 |

三个角的标称值与各自工作条件一致，process 均为 1。缺少时序弧，无法据此完成 PLL 时序签核。行为仿真也没有随 PVT 变化的延迟。

## 仿真覆盖与实测限制

- 初始断电、上电禁用、EN 停启均通过。`rail[5:0]` 依次是 AVDD、AVSS、DVDD、DVSS、DVDD_DRV、DVSS_DRV。运行中每次仅反转一路，分别检查 PLL 与旁路输出停低，再恢复该路并保持 EN 有效，三路输出均恢复。停低检查留出 250 ns 排空在途事件，再连续监测 400 ns，未验证瞬时关断。
- 25 MHz、N=32、SELECT=0、OD=3 时，VCO 为 800 MHz，CKOUT1/2 均为 100 MHz，CKTST 为 12.5 MHz。每次对三个输出各检查 16 个连续半周期的电平和宽度，按模型 1 ps 精度舍入。首次 EN 在参考下降沿后 1 ps 拉高，64.999 ns 后出现首个 CKOUT1 上升沿。模型按两个参考上升沿测频，未模拟手册典型 15 µs 启动时间、锁定过程或抖动。
- 合法配置覆盖 5 和 40 MHz 参考、500 和 1200 MHz VCO、N=17 和 240、两种 SELECT、全部四档 OD。在线分别改变 OD、N、SELECT 后检查稳态。非法启动覆盖 N=16、4 和 50 MHz 参考、475 和 1225 MHz VCO，以及 N=255。虽然 N 字段允许到 255，最低参考 5 MHz 下 N=255 已使 VCO 至少达到 1275 MHz，因此合法组合的最大 N 为 240。
- 供电有效时，BP=1 在 EN=0 和 1 下均将 REFCLK 传至两个主输出。CKTST 在禁用时停低，使能后按 VCO/64 运行。EN=0 时在参考上升沿后 2 ns 撤销 BP，两个输出立即变低，原本 20 ns 的高脉冲被截短。切回 PLL 后检查完整周期，不能据此保证无毛刺切换。
- 在线将 N 从 32 改为 16 后输出停止，单独恢复 N=32 仍无输出，重新使能后恢复。运行中停止 REFCLK，模型在观测窗口中仍输出 100 MHz。恢复为 20 MHz 后仍输出 100 MHz，重新使能后才变为 80 MHz。最后恢复 25 MHz 并重新使能，输出回到 100 MHz。这些是当前数字模型的行为，不能推断硅上失锁或故障恢复特性。
