# 1.4 mm 四宏时序驱动布局与 CTS 对照

后续完成了 MMIO 流水线、GTIM 比较器和物理 ECO 试验。[最终候选与原厂库诊断](pwm/README.md)包含提取后多角 STA。此页记录初始对照，[中间版本比较](guard/comparison.json)单独保存。

基于 `8921a08` 从 RTL 重建，使用 ECC 0.2.0a1、ICS55 v2、100 MHz 约束。未增加时序例外。本目录独立于旧的 CPU 诊断样本。生成的 `cpu.v` 与交接清单匹配，`Soc.v` 的 SHA-256 为 `5b0a82187358be66f518a6e3f8248394587c490ab366aee27ee8a94f64668f60`，ROM 叶实例为 `ecosBootRom`。首次宏放置后用工作区 `macro.placements` 更正旧名，重跑宏放置和 Floorplan。现在 `project.py` 从 `Soc.v` 读取实例名。两种启动模式均通过 `mpw/test/board.sh` 和错误 NOR 数据恢复测试。

## 综合与布局

- [综合与 Floorplan](die1400.json) 的 setup WNS 为 −1.803 ns，最差路径为 `bkin` 到 `gpio_10`，其中 PAD 的 OE 到 PAD 延迟为 5.390 ns。hold WNS 为 −0.419 ns，155 个违例端点中 SRAM0 占 77 个、SRAM1 占 78 个。DEF 审计和 `mpw/test/audit.py` 负向测试通过。
- [预布局](preplace.json) 新增 506 个实例。实际布局密度下限为 0.558，工具忽略了更低的 0.55 请求。[布局](placement.json) 耗时 17 分 35 秒。中途修复调整 4,851 个单元，插入 8,100 个缓冲器。DreamPlace 内部估计的违例端点从 11,609 降至 7,733。
- [差分尺寸优化](diff_sizing.json) 耗时 17 分 50 秒，50 轮接受 13,261 次调整。优化器 WNS 从 −8,845.50 ps 提升至 −2,696.00 ps，但最终评估为 −21,044.25 ps。需复查提交后的转换时间和寄生模型，不能用最佳轮分数判断时序收敛。两个阶段均无标准单元漏放、宏重叠或重叠面积。56 个顶层信号端口无独立位置，`clkin` 仅连接 `p_clk/XIN`，后续全局布线估算仍有风险。

## 同一 diff_sizing 检查点的 CTS 对照

所有偏斜均为 CTS 内部估计，单位 ps。目标为 80 ps。转换上限同时作用于缓冲器和接收端。

| 工作区 | 电容上限 pF | 转换上限 ns | 缓冲器 | ext | pll | slow | system | system 主连通组 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| [flow](cts-flow.json) | 0.15 | 0.50 | 953 | 7.53 | 4.40 | 16.00 | 1820.71 | 296.70 |
| [cap12](cts-cap12.json) | 0.12 | 0.50 | 985 | 8.77 | 28.48 | 43.94 | 1584.92 | 797.19 |
| [cap10](cts-cap10.json) | 0.10 | 0.25 | 1039 | 42.12 | 39.46 | 22.22 | 1622.81 | 767.51 |
| [cap08](cts-cap08.json) | 0.08 | 0.50 | 1357 | 33.38 | 104.20 | 44.56 | 2067.02 | 962.97 |

四组最早端点均在 `clocks.run_sync_0__reg_p/CK` 所在的组。`cap12` 的系统全树偏斜最小，但主连通组恶化，保留原默认值。四组均未通过偏斜检查。后续应检查同步器与门控子树的插入延迟，以及主组内早晚端点。未完成本轮布线、RCX 和多角 STA。

按[仓库首页](../../../../README.md)从源码运行到 `diff_sizing` 后执行以下命令。`verify.py` 在覆盖完整但偏斜超限时写出 JSON 并返回 1。

```bash
python3 -B mpw/validation/checkpoint.py "$run/backend/flow" diff_sizing tree --to cts
for c in 08 12 10; do
  opts=(--set "cts.max_cap=0.$c")
  if [[ $c == 10 ]]; then opts+=(--set cts.max_sink_tran=0.25 --set cts.max_buf_tran=0.25); fi
  ecc run --project "$run/tree" --workspace "cap$c" --from cts --to cts "${opts[@]}" --plain
done
for w in flow cap08 cap12 cap10; do
  python3 -B mpw/validation/verify.py "$run/tree/$w" cts >"$run/cts-$w.json" || echo "检查 $w 的报告与错误输出"
done
```
