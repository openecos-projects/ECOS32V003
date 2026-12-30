# MPC 看门狗时钟评估

首版 `mpc109-v1` 已实现 [WWDG](../Peripheral/spinal/Peripheral/Wwdg/README.md)。它使用槽时钟和时钟使能，独立于 CPU 指令执行、AXI 进度以及 17 路外设门控。若槽时钟停振，WWDG 会一起停。`Soc.scala` 中 `rcc.io.watchdogReset` 接收冷复位域寄存的看门狗请求。

第九阶段增加了 [IWDG 数字 IP](../Peripheral/spinal/Peripheral/Iwdg/README.md)。外接 LSI 的 `SocWithLsi` 仿真验证了主钟停振时的复位和复钟后启动。MPC 保留相同寄存器，但使用 40 kHz 同源计数使能。`SYSINFO+0x24` 的 bit 1 为零，明确指示没有独立参考。该配置不满足失钟验收项。

## 可用资源

- [User Kit 接口](https://github.com/openecos-projects/mpc-user-kit/blob/ab732c97a500801f79a5d60b8a6dfc41765342f1/docs/cn/macro-interface.md) 只提供一个可停止的 `clock`。当前 `2cca3c9` 的接口文档也没有第二时钟。不能擅自将 `io_in` 用作未声明的时钟或复位。
- [FrameTop](https://github.com/openecos-projects/mpc-frame/blob/777b7fc8d75cf9a5c38f88aa521fb1591943bb04/integration/rtl/FrameTop.sv) 的管理核和监测逻辑能用连续 50 MHz 板钟，但用户槽只得到已选择和门控的时钟。50 MHz 直通与 100 MHz 倍频不能作为两个同时可用的用户时钟。Frame 监测的是 PLL 活动，无法判断用户 CPU 是否卡死。
- 查阅 [工厂 IP 列表](https://factory.openecos.com/ip)、[IP 目录](https://github.com/openecos-projects/ip-catalog/tree/87b72282ec524b969edad3c0d6684135fa13025c/data/ip/clocking) 和 [ICS55 PDK](https://github.com/openecos-projects/icsprout55-pdk/tree/main/IP)，公开资料中未找到可由当前用户槽直接使用的独立低速 RC 宏。[RTC 控制器](https://github.com/openecos-projects/apb4-rtc-controller/blob/HEAD/rtl/apb4_rtc.sv) 本身需要 `rtc_clk_i`。
- 本地 `ics55-v2` 的 `IP/IO/cell_list/IC055L_GPIO3P3V_CDG.txt` 列出 `POSCXFR` 和 `POSCX`，分别带和不带内部电阻。两者是晶体振荡器 IO 单元，需要 XIN/XOUT 和外部晶体回路。不能据此认定支持 32.768 kHz。独立封装时需向工厂核实频率、起振、功耗和 PAD 规则。

## 仿真边界

在 `mpc/prepare.sh` 准备依赖后执行 `mpc/test/watchdog-clock.sh`。第一组为官方 `FramePllTb` 和原厂 PLL 行为模型，覆盖启动、停高、停低与重新启动。第二组对同一 `FramePllControl` 和 `FrameClockGate` 直接注入理想 50 MHz 板钟、100 MHz PLL 输出，避免依赖模拟模型在参考钟消失后的行为。两组均通过。第二组实测如下。

| 注入 | 观察 |
|---|---|
| 两钟同时停止 10 µs | 槽时钟没有新边沿，`failed=0`，槽复位未断言 |
| 仅恢复板钟，PLL 保持停振 | 本次在第 34 个板钟上升沿观察到故障和槽复位，约 0.68 µs |
| PLL 恢复后等待 100 个板钟周期 | 故障仍锁存，槽仍处于复位 |
| 撤销请求 24 个板钟周期后重新请求 | 槽重新启动并释放复位 |

[官方协议](https://github.com/openecos-projects/mpc-frame/blob/777b7fc8d75cf9a5c38f88aa521fb1591943bb04/integration/docs/cn/pll.md) 的判据是连续 32 个板钟周期无应答。恢复时同步链内可能尚有应答，34 是本次观测值，不是最大检测时间。测试只验证控制逻辑，不能推断真实 PLL 在失去参考钟后的波形。Frame 的槽复位走冷复位入口，不会自动产生 RCC 的看门狗原因位。

## 首版实现及验收

1. WWDG 放在 RCC 外设门控之前，以槽时钟计数。检查未启动、合法喂狗、过早、过晚、窗口边界和预警；禁止 DMA 代喂。预警支持轮询和 PLIC 外部中断，分配 ID 18。
2. 超时请求直接送 RCC，不能等待 AXI 响应。避免用 `systemResetn` 异步清除直接生成该请求的寄存器形成自清短脉冲。已用冷复位域寄存请求，验证复位脉宽、复位释放、`CAUSE[2]` 和重启后无反复复位。用 CPU 死循环、从设备永久背压、外设全部停钟分别测试。
3. [S16](../docs/soc/SOC-architecture.tex) 和 [F08](../docs/soc/acceptance.tex) 所需的独立失钟恢复仍未满足。若首版必须实现，需集成方提供与受监控时钟故障独立的计时与复位路径，或评估板级独立监控器与 Frame 复位连接。板级复位会影响共享 Frame，须先确认权限和其他槽位影响。单独引出同源板钟也覆盖不了板钟本身失效。不要把槽时钟分频标为 IWDG。
