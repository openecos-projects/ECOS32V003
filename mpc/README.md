# ECOS32V003 用户槽验证

本目录以 `mpc109-v1` 为目标。`mpc/prepare.sh` 固定了官方 Frame 和 User Kit 的提交。本轮使用主线 `aa6541d` 的无 ICache CPU 及已修复的 PLIC、CLINT，包含 RCC、WWDG 和 MPC 集成。

```text
50 MHz 板钟 ──┬─ 直通 ──────────┐
             └─ 共享 PLL 100 MHz ─┴─ Frame 槽时钟与复位 → MacroTop → SoC / RCC
```

两个频率各自生成一份 RTL。Flash 初始化等待、片选间隔和编程分频依赖频率。一次装配选择一份宏，板上配置与所选版本匹配。50 MHz 用 `pll_en=0`，100 MHz 用 `pll_en=1, pll_cfg=001`。不支持在这两份 RTL 间运行时切换。硬接线测试使用 `slot_sel=1, mgmt_en=0`，复位保持 24 个板钟周期。RCC 仍控制外设门控和复位，`RCC+0x1c` 读零，写入不能启动本地 PLL。

## 接线草案

| 功能 | 宏逻辑位 | 板上 user_io |
|---|---:|---:|
| GPIO0、GPIO1（ISP TX、RX） | 0、1 | 7、8 |
| Flash SCK、CS_n、DQ0、DQ1 | 2–5 | 9–12 |
| 预留（原 PSRAM，输出及 OE 恒为零） | 6–11 | 13–18 |
| Flash DQ2、DQ3 | 12、13 | 19、20 |
| GPIO2–15 | 14–27 | 21–34 |
| ATIM BKIN 输入 | 28 | 35 |
| SPI1 从机 CS_n 输入 | 29 | 36 |
| BOOT0 输入（低为 Flash，高为 UART ISP） | 30 | 37 |
| GPIO16～39（B/C 组） | 31～54 | 38～61 |
| SPI2 从机 CS_n 输入 | 55 | 62 |
| BKP TAMPER 输入 | 56 | 63 |

外接 Flash 需要四根数据线，参考板双线位置之外还要接 DQ2 和 DQ3。BKIN 在测试中高有效，空闲保持低，两路 SPI 从机 CS_n 空闲保持高。三者在 MPC 版固定为输入，避免 GPIO 回读经异步保护或 MISO 使能产生组合反馈。MUX 41、23、90 的输入选择分别对它们无效，SPI 主机片选输出仍可复用。逻辑 28～30、55～108 的输出和使能恒为零，复位期间所有输出及使能均为零。实际批次的模板和板级接线仍需确认。

TAMPER 空闲电平应与 BKP 配置的极性匹配。测试固件按高有效接入，空闲拉低。RTC 闹钟、秒脉冲或参考频率 /64 可通过 MUX 槽 98 输出，启用入侵检测时释放该输出。`backup.sh` 使用 GPIO39，即逻辑位 54（`user_io[61]`）检查这一路。

## 100 MHz 第十阶段整机与第十一阶段验证版

`26e7829` 接入 [RTC、BKP 和 PWR](../Peripheral/spinal/Soc/test/backup.md)。保留 20 KiB SRAM、4 KiB ROM、40 路 GPIO 和 17 路外设门控。Frame 槽时钟产生平均 32768 Hz 使能，停钟后 RTC 暂停。备份数据可跨软件及看门狗复位保持，冷复位会清除。MPC 没有接入 VBAT、电压检测和独立低速振荡器。`1cceb06` 提供单独的 `SocWithFrontends` 顶层，以同步采样和包字节接口验证 ADC、TouchKey、USB。下表不含这三项、共享 PLL、Frame、PAD 或任何模拟前端。

| 指标 | 第九阶段修复后 | 本版直接综合 | 本版修复后 |
|---|---:|---:|---:|
| 映射面积，含三块存储宏（µm²） | 559152.69 | 540993.93 | 572275.05 |
| 标准单元数 | 121808 | 119524 | 124693 |
| ECC 功耗估算（mW） | 2.2759 | 1.8258 | 2.4494 |
| 建立裕量（ns） | +0.141 | −0.306 | +0.091 |
| 保持裕量（ns） | +0.126 | −0.419 | +0.120 |
| 电气违例 | 0 | 7754 | 0 |

与 `f656b90` 使用相同的 CPU 输入、ECC 配置和 10 ns 约束。对照两版修复后网表，映射面积增加 13122.36 µm²（2.35%），标准单元增加 2885 个（2.37%），估算功耗增加 7.62%。功耗未导入固件活动波形。面积未预留布局、布线和时钟树开销。见[直接综合](reports/backup-base.rpt)、[网表修复](reports/backup-fixed.rpt)、[整机 RTL](reports/backup-rtl.rpt)、[门级功能](reports/backup-gates.rpt)和[前端验证](reports/frontend-functional.rpt)。

本轮适配冷复位网名变化，单独缓冲 Flash 的 SCK、CS_n 输出使能。在备份复位请求分叉前插入一个 DEL2，再按快角报告补偿 1394 个短路径端点。修复后最紧的同步建立路径从 ATIM 死区计数器到 `io_out[16]`。[独立 OpenSTA](reports/backup-corners.rpt) 的最小 FF 保持裕量 +0.0155 ns，移除裕量 +0.0294 ns。RTL 重新综合后须重新执行修复并复核。

ECC `timing_max_in2out.rpt` 仍显示 `No constrained paths.`。独立检查中，BKIN 至 `io_out[16]` 的 SS/FF 同步预算裕量为 −4.3620/−2.9670 ns，`corners.sh` 返回 1。[逐引脚测量](reports/backup-bkin.rpt) 覆盖 40 个 GPIO 的数据与 OE，两个角共 160 条路径，SS/FF 数据最慢 2.1620/0.7670 ns，OE 最慢 1.9732/0.6731 ns。尚无系统关断预算，保留失败结果，后续还需计入布线、PAD 与外部功率级。以上均为布局前检查。

## 100 MHz 第七至九阶段整机

`525fca3` 的用户宏接入 40 GPIO、16 线 EXTI、3 GTIM、1 ATIM、3 USART、2 SPI、2 I²C、SysTick、IWDG 计数逻辑和 SYSINFO。见[寄存器与并发测试](../Peripheral/spinal/Soc/test/c8.md)。官方 Frame 仅提供一路槽时钟，不能验证独立失钟重启。外部 LSI 版本另在双时钟 SoC 上仿真。默认 UID 无效。

| 指标 | 第六阶段修复后 | 本版直接综合 | 本版修复后 |
|---|---:|---:|---:|
| 映射面积，含三块存储宏（µm²） | 396573.45 | 528725.49 | 559152.69 |
| 标准单元数 | 74508 | 116812 | 121808 |
| ECC 功耗估算（mW） | 1.6018 | 1.7026 | 2.2759 |
| 建立裕量（ns） | +0.222 | −0.323 | +0.141 |
| 保持裕量（ns） | +0.126 | −0.419 | +0.126 |
| 电气违例 | 0 | 7379 | 0 |

对照 `0c4c809`，CPU 和 10 ns 约束相同，MacroTop 端口宽度保持 109 位，新增 GPIO 和 SPI2 专用输入改变了引脚使用。修复后映射面积增加 41.00%，标准单元数增加 63.48%，ECC 估算功耗增加 42.08%。功耗未导入实际固件活动波形，不含共享 Frame、PAD 和布线寄生。面积不含时钟树、布线、填充及利用率余量，需与实际批次槽面积另行核对。见[直接综合](reports/c8-base.rpt)、[修复后](reports/c8-fixed.rpt)和[功能记录](reports/c8-functional.rpt)。

本次分离冷复位与 Flash OE 负载，对 IWDG 请求在 RCC 复位分叉前插入一个 DEL2，并根据 FF 检查补偿短路径。[独立 STA](reports/c8-corners.rpt) 最差 FF 保持 +0.0155 ns，移除检查 +0.0297 ns。ECC 的输入至输出报告为 `No constrained paths.`，独立复核结果列于下文。BKIN 在通用同步预算下 SS/FF 为 −4.2974/−2.9339 ns，`corners.sh` 保持失败。对 40 个逻辑 IO 各自的数据和 OE 共做 [160 条最大路径测量](reports/c8-bkin.rpt)，SS/FF 数据最慢 2.0974/0.7339 ns，OE 最慢 1.9295/0.6699 ns。没有给定关断预算，未屏蔽异步路径，以上结果不构成物理签核。

## 100 MHz 第六阶段资源扩展

`272597e` 将 MMIO 扩至 256 KiB，增加分组中断，并验证了多实例所需的 [RCC、DMA、MUX 与事件资源](../Peripheral/spinal/Soc/test/expansion/README.md)。整机仍接 16 GPIO、8 个门控域和原有外设数量。下表不包含将来新增的 GPIO、串口或定时器。与 `204038c` 使用相同 CPU、MacroTop、ECC DELAY 4 和 10 ns 约束，SHA-256 `205ac14a9f4577e867822424cd4b334ace6a90c6335a986cabc703d252d67cd5`。

| 阶段 | 建立裕量 ns | 保持裕量 ns | 电气违例 |
|---|---:|---:|---:|
| 上版修复后 | +0.230 | +0.120 | 0 |
| [本版直接综合](reports/expansion-base.rpt) | −0.185 | −0.419 | 4963 |
| 沿用上版修复 | −0.043 | +0.120 | 0 |
| [本版最终修复](reports/expansion-fixed.rpt) | +0.222 | +0.120 | 0 |

本版修复后含三块存储宏的面积为 396573.45 µm²（+1.04%），标准单元 74508 个（+1.18%），估算功耗 1.6018 mW（+2.10%）。功耗未使用固件活动波形，不含 Frame、PAD 或布线寄生。以上只比较相同 16 GPIO 顶层，扩展切片的成本另列。

原修复流程留下三条建立违例。对比两份补保持前的网表，新增的低阈值替换只涉及 ATIM 死区逻辑的 127 个组合单元。保持原寄存器、时钟和时序例外。独立 SS 最差寄存器至输出路径由 −0.0432 提至 +0.2225 ns。修复流程见 [repair.py](repair.py)，[功能记录](reports/expansion-functional.rpt) 包含三档扩展切片、七组 CPU 固件、MPC、启动和烧录结果。

[独立 OpenSTA](reports/expansion-corners.rpt) 最小 FF 保持裕量为 +0.0157 ns。ECC 的输入至输出报告仍为 `No constrained paths.`。BKIN 在通用同步预算下 SS/FF 为 −4.1484/−2.8789 ns，`corners.sh` 返回 1。[数字组合延迟](reports/expansion-bkin.rpt) 中数据最慢 1.9484/0.6789 ns，OE 最慢 1.6657/0.5949 ns。未确定异步关断上限，仍需 PAD、布线、功率级和多角物理验证。

## 100 MHz 启动与存储完善

`8e591cd`、`69275bd`、`78fb4e4` 保留原 CPU、20 KiB SRAM、4 KiB Boot ROM 和 16 GPIO，仍采用无 PSRAM 实验配置。相对 `a6b9ad3` 使用相同 CPU 网表输入、MacroTop、ECC DELAY 4、ICS55 和 10 ns 约束，SHA-256 `205ac14a9f4577e867822424cd4b334ace6a90c6335a986cabc703d252d67cd5`。详见 [Flash](../Peripheral/spinal/Peripheral/Flash/README.md)、[烧录实测](../boot/flash/results.txt)、[SRAM](../Peripheral/spinal/Peripheral/Sram/README.md) 和[功能记录](reports/storage-functional.rpt)。

| 指标 | 上版修复后 | 本版直接综合 | 本版修复后 |
|---|---:|---:|---:|
| 含三个存储宏的面积（µm²） | 393011.97 | 373430.13 | 392507.25 |
| 标准单元数 | 73283 | 70220 | 73638 |
| ECC 功耗估算（mW） | 1.5916 | 1.1369 | 1.5689 |
| 建立裕量（ns） | +0.172 | +0.135 | +0.230 |
| 保持裕量（ns） | +0.115 | −0.419 | +0.120 |
| 电气违例 | 0 | 4858 | 0 |

[直接综合](reports/storage-base.rpt) 需要网表修复。[修复后](reports/storage-fixed.rpt) 面积变化 −0.13%，单元数 +0.48%，含重新映射影响。功耗估算未导入固件波形或物理寄生。MacroTop、FrameTop、BOOT0 UART 就绪的零延迟门级测试通过。七组 CPU 仿真通过。增加唤醒与忙查询后，100 MHz 默认顶层取指 AR 到 R 最大间隔从 3,098 增至 3,633 拍。初始化后的四线连续读仍为 150 拍/64 字节。50/80/100 MHz 默认固件分别运行 95,169、101,476、105,856 拍，双主机分别为 29,808、32,560、34,529 拍。

[独立 OpenSTA](reports/storage-corners.rpt) 最小 FF 保持裕量为 +0.0154 ns。ECC `timing_max_in2out.rpt` 仍为 `No constrained paths.`。BKIN 通用同步预算的 SS/FF 裕量为 −4.2221/−2.9233 ns，`corners.sh` 返回 1。[逐引脚实测](reports/storage-bkin.rpt) 数据端最慢为 2.0221/0.7233 ns，OE 最慢为 1.6634/0.5863 ns。仍需系统关断指标和实际 PAD、布线验证。没有更改时序例外。

## 100 MHz 定时器和系统基础设施

`bc2b2b9` 和 `ce5d396` 基于 `0acc2a3`，使用同一 CPU、MacroTop、存储宏、DELAY 4 和 10 ns 约束（SHA-256 `205ac14a9f4577e867822424cd4b334ace6a90c6335a986cabc703d252d67cd5`）。参见[系统验收](../Peripheral/spinal/Soc/test/system.md)、[功能记录](reports/system-functional.rpt)、[原始 ECC](reports/system-base.rpt)、[修复 ECC](reports/system-fixed.rpt)。

| 指标 | 上版修复后 | 本版直接综合 | 本版修复后 |
|---|---:|---:|---:|
| 映射面积，含三块宏（µm²） | 392823.69 | 373935.21 | 393011.97 |
| 标准单元数 | 73303 | 69855 | 73283 |
| ECC 功耗估算（mW） | 1.5858 | 1.1591 | 1.5916 |
| 建立裕量（ns） | +0.281 | +0.062 | +0.172 |
| 保持裕量（ns） | +0.120 | −0.419 | +0.115 |
| 电气违例 | 0 | 4817 | 0 |

同样经过网表修复后，面积增加 188.28 µm²（0.05%），功耗估算增加 0.36%。估算未导入固件活动波形，不含 Frame、PAD 和真实寄生。直接综合仍需第二阶段保持及电气修复。修复后 MacroTop、FrameTop 和 BOOT0 UART 就绪的零延迟门级测试通过。50/100 MHz 官方模板及两档烧录回归通过。

[独立 OpenSTA](reports/system-corners.rpt) 的 FF 最小保持裕量 +0.0157 ns。ECC `timing_max_in2out.rpt` 仍显示 `No constrained paths.`。通用同步预算在输入和输出各扣除 6 ns，另扣 0.2 ns 建立不确定度，可用时间为 −2.2 ns。BKIN 对应 SS/FF 裕量为 −4.1767/−2.9018 ns，`corners.sh` 返回 1，未屏蔽路径。

另用 [BKIN 专项脚本](bkin.py) 在同一网表上逐个检查 `io_in[28]` 到 16 个可复用 IO 的数据和 OE 端点。两个角共 64 条[最大路径记录](reports/system-bkin.rpt)。扣除外部输入延迟后，数据最慢为 SS 1.9767 ns、FF 0.7018 ns（逻辑 26），OE 最慢为 SS 1.6601 ns、FF 0.5901 ns（逻辑 16）。该测量不覆盖 PAD、实际布线、驱动板、功率开关及异步最小脉宽。数字关断时间尚无已批准预算，未作物理签核结论。运行 `mpc/corners.sh` 生成 `corners.v` 后执行 `python3 mpc/bkin.py "$work/fixed"`。确定数字部分关断上限后，可添加 `--limit-ns` 和分配值检查超限。专项脚本保留原同步约束及原报告。

## 100 MHz 数字 IO 与串行外设完善

`0309006` 在 `a0cbbff` 无 PSRAM 实验配置上完善了 [GPIO、MUX、USART、SPI 和 I2C](../Peripheral/spinal/Soc/test/io/README.md)。使用相同的 CPU、存储宏、模板和 ECC DELAY 4 配置。10 ns 约束 SHA-256 为 `205ac14a9f4577e867822424cd4b334ace6a90c6335a986cabc703d252d67cd5`。固件增加了验证指令，两版执行周期不能直接比较。

| 指标 | 原版修复后 | 本版直接综合 | 本版修复后 |
|---|---:|---:|---:|
| 用户宏映射面积，含三块存储宏（µm²） | 372872.49 | 373926.93 | 392823.69 |
| 标准单元数 | 67614 | 69897 | 73303 |
| ECC 估算功耗（mW） | 1.5278 | 1.1572 | 1.5858 |
| 建立裕量（ns） | +0.168 | −0.127 | +0.281 |
| 保持裕量（ns） | +0.119 | −0.419 | +0.120 |
| 电气违例 | 0 | 4810 | 0 |

与同样经过修复的基线相比，面积增加 5.35%，单元数增加 8.41%，估算功耗增加 3.79%。功耗未使用固件活动波形，不含共享 Frame、PAD 和实际寄生。见[直接综合](reports/io-base.rpt)、[修复后](reports/io-fixed.rpt)和[功能记录](reports/io-functional.rpt)。重新综合原始 RTL 仍需按下文执行第二阶段。

[独立 OpenSTA 快慢角](reports/io-corners.rpt) 中 FF 最小保持裕量为 +0.0151 ns。ECC 的 `timing_max_in2out.rpt` 仍显示 `No constrained paths.`。OpenSTA 在输入、输出各 6 ns 和建立不确定度 0.2 ns 的通用预算下，BKIN `io_in[28]` 到 `io_out[16]`（SS）和 `io_out[17]`（FF）分别为 −4.0866、−2.8811 ns。去除输入延迟后，网表组合延迟分别为 1.8866、0.6811 ns。`mpc/corners.sh` 因此返回 1。未添加时序例外。需先确定异步刹车关断上限，再结合 PAD、布线和板级驱动验证，尚未物理签核。

## 100 MHz 对照实验（移除 PSRAM）

实验分支不实例化 PSRAM，保留 `Peripheral/spinal/Peripheral/Psram/` 源码。原 `0x30000000`～`0x307FFFFF` 窗口返回 DECERR，DMA 在产生数据访问前拒绝这一区间（CERR=3）。四个共享目标为两个独立 SRAM Bank、Flash XIP、MMIO。GPIO 仍为 16 路，原 PSRAM 六位不再驱动，其他引脚不变。若外板仍装有 PSRAM，应确保器件 CS_n 外部上拉。架构文档 S01 中的 PSRAM 选项待最终定版。

| 修复后用户宏 | 含 PSRAM | 无 PSRAM | 差异 |
|---|---:|---:|---:|
| 映射面积（含三块存储宏） | 383209.89 µm² | 372872.49 µm² | −2.70% |
| 标准单元数（不含三块宏） | 71465 | 67614 | −5.39% |
| ECC 估算功耗 | 1.6722 mW | 1.5278 mW | −8.64% |
| 最差建立裕量 | +0.168 ns | +0.168 ns | 0 |
| 最差保持裕量 | +0.123 ns | +0.119 ns | −0.004 ns |
| 电气违例 | 0 | 0 | 0 |

基线取 `12c138d` 对应的含 PSRAM ECC 报告，确认与实验起点 `a13e7bc` 的 100 MHz 输入 RTL 一致。两版均为 ICS55 9T、SS 1.08 V 125 °C、DELAY 4、10 ns，使用相同 CPU、8+12 KiB SRAM、4 KiB ROM 和固件。两版输出修复均隔离 QSPI OE 负载，实验版仅保留 Flash 两个控制信号。功耗为 ECC 内部、切换和漏电估算之和，未导入固件活动波形，不含外部器件、共享 Frame、PAD、真实时钟树和寄生。不能据此推算板级续航。面积包含重新映射变化，不能直接折算成裸片尺寸。

[完整对比](reports/psram-comparison.rpt) 包含直接综合与修复后的数值。用 `python3 mpc/compare-psram.py A/base A/fixed B/base B/fixed A/soc.log B/soc.log` 比较两版工作目录及 `check-atim.sh` 日志。脚本核对配置、CPU RTL、主时钟、存储宏数量和固件统计。100 MHz 默认固件均为 78,356 拍，取指 5,083 笔，跨 Bank 256 字节复制均为 637 拍。工作负载未使用外部 RAM，不覆盖依赖原 8 MiB 空间的程序。

[直接综合](reports/no-psram-base.rpt) 仍有 16 个建立、155 个保持及 4292 个电气违例。[修复网表](reports/no-psram-fixed.rpt) 通过 ECC 汇总检查。[OpenSTA 复查](reports/no-psram-corners.rpt) FF 最差保持 +0.0152 ns，BKIN 通用同步 IO 预算下 SS、FF 分别为 −4.1655 和 −2.8906 ns，`corners.sh` 返回 1。实际异步关断要求及物理签核待完成。[功能记录](reports/no-psram-functional.rpt) 包括地址保护、MPC、Flash 和 10 Mbaud 下载测试。

## 历史对比（含 PSRAM 和自研 Flash 擦写控制口）

[Flash 接口及镜像约定](../Peripheral/spinal/Peripheral/Flash/README.md) 使用 BOOT0 静态分配原 6 根引脚。XIP 模式读取标准小端 `.bin`，ISP 模式只允许显式命令。模拟 NOR 上用真实 CPU 通过 UART 下载 SRAM 测试程序，擦除、写入并回读 32 字节后复位，从新镜像执行。此项为 RTL 功能测试，详见[记录](reports/flash-functional.rpt)。

| ECC 输入 | 最差建立裕量 | 最差保持裕量 | 电气违例数 | 映射面积 µm² |
|---|---:|---:|---:|---:|
| [直接综合](reports/flash-base.rpt) | −0.135 ns | −0.419 ns | 4526 | 364936 |
| [网表修复后](reports/flash-fixed.rpt) | +0.168 ns | +0.123 ns | 0 | 383210 |

相同 10 ns 约束、SS 1.08 V 125 °C。使用 ICS55 `CLKMX2X1_9TSVT` 选择 Flash 时钟，要求选择在复位且两路 SCK 低时完成。网表修复包含 SCK 输出缓冲和 ROM CEB 延迟。直接导出 RTL 不包含修复。较 Boot ROM 版整机映射面积增加约 9.5%，包含 256 字节页缓冲及重新映射差异。[OpenSTA 复查](reports/flash-corners.rpt) FF 最差保持裕量 +0.0157 ns。ECC 未覆盖输入到输出组合路径，BKIN 在通用同步预算下 SS 和 FF 分别报告 −3.9830 ns、−2.8185 ns，`corners.sh` 仍返回 1。未验证实际器件、板级 SCK/DQ 时序、复位过程时钟完整性及布局后多角。

## 历史对比（含 Boot ROM，加入 Flash 擦写前）

[启动与下载说明](../boot/README.md) 包含绑带、协议、命令和工厂镜像交付要求。4 KiB ROM 使用 `ics55_ecos_rom_1024x32_m8_b1`，Liberty 标称面积 8294.24 µm²。50、100 MHz RTL 均在无 Flash 模型时通过错误长度、坏 CRC、重试及 SRAM 程序执行。100 MHz 修复后网表通过 Flash 模式的独立宏及 FrameTop 启动测试，ROM 模式验证到 UART 发出就绪字符。见[测试记录](reports/boot-functional.rpt)。

| ECC 输入 | 最差建立裕量 | 最差保持裕量 | 电气违例数 | 映射面积 µm² |
|---|---:|---:|---:|---:|
| [直接综合](reports/boot-base.rpt) | +0.073 ns | −0.419 ns | 3644 | 333868 |
| [修复网表后重新跑 ECC](reports/boot-fixed.rpt) | +0.334 ns | +0.116 ns | 0 | 349831 |

两次均为 SS 1.08 V 125 °C、10 ns。修复包括 ROM 地址引脚的短路径补偿及 QSPI OE 驱动隔离。只有修复后的网表通过 ECC 布局前检查。[OpenSTA 复查](reports/boot-corners.rpt) 的 FF 最差保持裕量为 +0.0153 ns。ECC 不覆盖 BKIN 至输出组合路径，通用同步 IO 预算下 SS、FF 分别报 −4.2663 ns 和 −2.8931 ns，`corners.sh` 仍返回 1。异步关断指标、寄生和多角签核仍待验证。

## 历史对比（含事件矩阵，加入 Boot ROM 前）

[事件矩阵](../Peripheral/spinal/Peripheral/Event/README.md) 位于 `0x4000D000`。默认整机固件验证 GPIO13 上升沿同时启动 GTIM 和 ATIM，两个更新事件分别启动 DMA 请求 20 和 21。MPC 启动程序使用软件触发 GTIM ITR1，由 GTIM 更新 TRGO 启动 DMA 请求 20，并检查状态位和跨 Bank 复制结果。见[功能记录](reports/event-functional.rpt)。

| ECC 输入 | 最差建立裕量 | 最差保持裕量 | 电气违例数 | 映射面积 µm² |
|---|---:|---:|---:|---:|
| [直接综合](reports/event-base.rpt) | −0.102 ns | −0.419 ns | 3631 | 324356 |
| [修复网表后重新跑 ECC](reports/event-fixed.rpt) | +0.313 ns | +0.127 ns | 0 | 340027 |

两次均为 SS 1.08 V 125 °C、10 ns，只有修复后的网表通过 ECC 布局前检查。独立矩阵的 SVT 映射面积为 2152.08 µm²。[OpenSTA 复查](reports/event-corners.rpt) 的 FF 最差保持裕量为 +0.0150 ns。ECC 不覆盖 BKIN 输入至输出组合路径，通用同步 IO 预算下 SS、FF 分别报 −4.1799 ns 和 −2.8790 ns，宏内传播延迟分别为 1.9799 ns 和 0.6790 ns。`corners.sh` 仍返回 1。独立异步关断指标、布线和多角签核待完成。

## 历史对比（含 CRC，加入事件矩阵前）

[CRC 模块](../Peripheral/spinal/Peripheral/Crc/README.md) 在 `0x4000C000`。启动程序在 WWDG 超时前留下非空结果，重新启动后先检查 CRC 清零，再用两次字写和一次字节写校验 `123456789`。仅在读回 `0xCBF43926` 后继续。独立测试、整机 RTL 和官方模板结果见[功能记录](reports/crc-functional.rpt)。

| ECC 输入 | 最差建立裕量 | 最差保持裕量 | 电气违例数 | 映射面积 µm² |
|---|---:|---:|---:|---:|
| [直接综合](reports/crc-base.rpt) | −0.045 ns | −0.419 ns | 3587 | 321574 |
| [修复网表后重新跑 ECC](reports/crc-fixed.rpt) | +0.345 ns | +0.115 ns | 0 | 337018 |

两次均为 10 ns、SS 1.08 V 125 °C。只有修复后的网表达到 ECC 布局前目标。独立 CRC 的 SVT 映射面积为 2365.2 µm²，整机净增还受其他逻辑重新映射影响。[OpenSTA 复查](reports/crc-corners.rpt) 的 FF 最差保持裕量为 +0.0156 ns。ECC 未约束输入至输出组合路径，BKIN 至 `io_out[21]` 在通用同步 IO 预算下 SS、FF 分别报告 −3.9507 ns 和 −2.8130 ns，宏内延迟分别为 1.7507 ns 和 0.6130 ns。`corners.sh` 仍返回 1。实际异步关断要求、布线与多角签核待完成。

## 历史对比（含 PLIC 和 CLINT，加入 CRC 前）

[中断接口与固件迁移](../Peripheral/spinal/Soc/test/interrupts.md) 说明 CPU 私有地址、中断源分配及握手限制。[功能记录](reports/irq-functional.rpt) 覆盖三档整机 RTL、两档 User Kit 导出和 Frame 导入。MPC 启动程序在看门狗超时前轮询并领取 ID 18，复位后检查 SRAM 标记、PLIC 使能复位和 CLINT 计时及 MSIP 读写。机器模式中断进入和返回另由整机 RTL 固件验证。

| ECC 输入 | 最差建立裕量 | 最差保持裕量 | 电气违例数 | 映射面积 µm² |
|---|---:|---:|---:|---:|
| [直接综合](reports/irq-base.rpt) | −0.270 ns | −0.419 ns | 3536 | 320940 |
| [修复网表后重新跑 ECC](reports/irq-fixed.rpt) | +0.291 ns | +0.108 ns | 0 | 336307 |

两次均为 10 ns 主时钟、SS 1.08 V 125 °C。只有修复后的网表达到 ECC 布局前目标。直接导出的 RTL 包未包含网表修复。[OpenSTA 复查](reports/irq-corners.rpt) 的 FF 最差保持裕量 +0.0155 ns。ECC 输入至输出报告显示 `No constrained paths`。BKIN 至 `io_out[24]` 在通用同步 IO 预算下 SS、FF 分别报告 −3.9731 ns 和 −2.8197 ns，宏内延迟为 1.7731 ns 和 0.6197 ns。`corners.sh` 返回 1，仍须确定异步关断要求并做物理验证。

## 历史对比（无 ICache，含 WWDG，尚未接入中断控制器）

[窗口看门狗](../Peripheral/spinal/Peripheral/Wwdg/README.md) 使用未门控的槽时钟。[停钟实验](watchdog.md) 说明它不能替代独立 IWDG。MPC 启动固件先关停八路外设，启动 WWDG 后进入死循环，复位重新取指且 `RCC.CAUSE=5` 后才继续 DMA 和 BKIN 测试。见[功能记录](reports/wwdg-functional.rpt)。

| ECC 输入 | 最差建立裕量 | 最差保持裕量 | 电气违例数 | 映射面积 µm² |
|---|---:|---:|---:|---:|
| [直接综合](reports/wwdg-base.rpt) | −0.072 ns | −0.419 ns | 3530 | 308418 |
| [修复网表后重新跑 ECC](reports/wwdg-fixed.rpt) | +0.363 ns | +0.119 ns | 0 | 323309 |

两次约束相同，SS 1.08 V 125 °C、10 ns。修复脚本在 WWDG 请求进入 RCC 共用复位门前插入一个 DEL2，两个同步寄存器的 [FF 移除裕量](reports/wwdg-removal.rpt) 均为 +0.0419 ns。[OpenSTA 复查](reports/wwdg-corners.rpt) FF 最差保持裕量 +0.0151 ns。BKIN 异步输入到输出未在 ECC 汇总中覆盖，套用下述 −2.2 ns 的同步 IO 预算时 SS、FF 仍分别报 −4.2061 ns 和 −2.8981 ns，宏内传播延迟分别为 2.0061 ns 和 0.6981 ns。`corners.sh` 仍返回 1。修复仅适用于映射网表，物理签核未完成。

## 历史对比（无 ICache，加入 WWDG 前）

| ECC 输入 | 最差建立裕量 | 最差保持裕量 | 电气违例数 | 映射面积 µm² |
|---|---:|---:|---:|---:|
| [直接综合](reports/uncached-base.rpt) | +0.120 ns | −0.419 ns | 3462 | 303997 |
| [修复网表后重新运行 ECC](reports/uncached-fixed.rpt) | +0.257 ns | +0.120 ns | 0 | 318783 |

两次使用相同的 10 ns 约束，SS 1.08 V 125 °C。修复前有 155 个保持违例。修复后 ECC 汇总的建立、保持及电气违例均为零。该结果只适用于修复后的用户宏网表。User Kit 导出的 RTL 包需要再执行网表修复步骤。

[整机 RTL 回归](reports/uncached-rtl.rpt) 覆盖 50、80、100 MHz 每档独立生成的 `Soc` 和 `SocWithMaster`。MPC Frame 和 User Kit 覆盖 50、100 MHz。[100 MHz 门级测试](reports/uncached-gate.rpt) 覆盖独立宏和共享 PLL 驱动的 FrameTop。两种均为零延迟功能仿真。

[OpenSTA 复查](reports/uncached-corners.rpt) 的 FF 最差保持裕量为 +0.0150 ns。ECC 的输入到输出报告仍显示 `No constrained paths`。BKIN 到输出的通用同步预算为 −2.2 ns，SS 和 FF 分别报告 −4.0316 ns 和 −2.8378 ns，宏内组合延迟分别为 1.8316 ns 和 0.6378 ns。该项未通过，`corners.sh` 返回 1。仍需实际异步关断指标、布局布线和多角验证。

## 历史对比（带 ICache，100 MHz）

| ECC 输入 | 最差建立裕量 | 最差保持裕量 | 电气违例数 | 映射面积 µm² |
|---|---:|---:|---:|---:|
| [原始版本](reports/final-100.rpt) | −1.284 ns | −0.419 ns | 3510 | 332076 |
| [调整 QSPI 时钟输出](reports/sck100.rpt) | +0.047 ns | −0.419 ns | 3495 | 331858 |
| [加网表修复并重新跑 ECC](reports/opt100.rpt) | +0.291 ns | +0.115 ns | 0 | 348702 |

三次均使用同一份 10 ns 约束，无新增时序例外。最后一行仅适用于修复后网表，面积比原始版本增加 5.0%。独立导出 User Kit 的 RTL 包只包含 QSPI 改动，直接重新综合不会自动得到最后一行。

- 两个 SCK 的使能寄存器已异步复位。宏顶层去掉时钟数据线上的重复复位门，全部 OE 保留异步隔离。修改后 50 和 100 MHz 的 FrameTop、User Kit 边界测试、导出及槽位导入通过。仅对 100 MHz 进行网表修复。
- `repair.py` 在 ECC/Yosys 映射结果中对高扇出网络分级缓冲，调整门控和 IO 驱动，给 GTIM 和 IO 复用逻辑选择低阈值单元。两块 SRAM 的 155 个命令、地址、写数据和掩码输入各串入三个 DEL4。`hold.py` 按 OpenSTA 快角报告给短路径终点补 DEL2。ECC 再次读取该网表，重新生成统计及 STA 报告。该流程依赖当前 Yosys 网表命名和格式。
- 最终网表通过零延迟 CPU 固件测试和官方 FrameTop 100 MHz 共享 PLL 仿真，包括 Flash XIP、跨 Bank DMA、BKIN 与复位隔离。没有进行形式等价验证或带 SDF 的时序仿真。

### 仍需确认的异步接口

ECC 的 `timing_max_in2out.rpt` 显示 `No constrained paths`。独立 OpenSTA 检查最终网表，FF 1.32 V −40 °C 的最差保持裕量为 +0.0156 ns。对 `io_in[28]` BKIN 到 `io_out[17]` 的组合路径，通用同步 IO 假设在一个 10 ns 周期里分配了输入 6 ns、输出 6 ns 和不确定度 0.2 ns，留给逻辑的时间为 −2.2 ns。SS、FF 分别报告 −4.0822 ns 和 −2.8766 ns，宏内组合延迟分别为 1.8822 ns 和 0.6766 ns。见 [OpenSTA 摘要](reports/corners.rpt)。这组预算即使零逻辑延迟也无法满足。未屏蔽这条路径，`corners.sh` 保留非零退出状态。实际 BKIN 到 PWM 数据和 OE 的关断上限需要结合板级安全要求、Frame、PAD 和布线验证。时钟树、寄生、复位释放和多角签核也仍待完成。

## 复现

使用仓库的 SpinalHDL 环境、sv2v、RISC-V binutils、Icarus、Python 3.11+、pyslang 12.2.0、Verilator 5.050 和 C++ 工具链。从仓库根目录运行下列命令。生成物保存在 `Peripheral/spinal/target/mpc/`，不要并行执行生成和导出。

```bash
mpc/prepare.sh
mpc/check.sh
# 加载 ECC、ICS55 PDK 和 OpenSTA 2.0.17 环境后，使用新工作目录
work=$(mktemp -d "$PWD/Peripheral/spinal/target/mpc/run-XXXXXX")
# 第一次运行有预期的保持和电气违例。确认 ECC 完成综合和 STA 后再进入下一步。
mpc/ecc.sh 100 "$work/base"
mpc/ecc.sh 100 "$work/fixed" "$work/base"
mpc/gate.sh 100 "$work/fixed"
mpc/frame.sh "$work/fixed"
boot/test/gate.sh "$work/fixed"
MODES=100gate NETLIST_DIR="$work/fixed" Peripheral/spinal/Soc/test/backup.sh
# 保留 BKIN 通用预算检查的失败状态，再逐引脚测量组合延迟。
corner_rc=0
mpc/corners.sh "$work/fixed" || corner_rc=$?
python3 mpc/bkin.py "$work/fixed"
test "$corner_rc" -eq 0
```

- `prepare.sh` 下载并校验 SRAM，编译启动程序，将程序字嵌入测试。仅在生成目录处理 sv2v 的扩位和作用域告警、RCC 复位状态同步采样告警、DMA 右移后的位宽和 SRAM 隐式线网。保留逐引脚反馈检查。复位跨域仍需独立审查。
- `check.sh` 运行官方工具自检、FrameTop 四态仿真、User Kit 边界测试、导出及 Frame 槽位导入检查。`50/dist/` 和 `100/dist/` 下的 tar 为 RTL 包。Frame 默认仅提供标准单元库，导入方还需配置同哈希的两个 SRAM 功能库和 Boot ROM 功能模型。包内不含厂商模型。
- `frame.sh` 使用本地槽 1 实例表、官方 Frame RTL、管理核和 ROM 功能模型、原厂 PLL 行为模型及 SRAM 模型，用户 RCC 用本地 ICG 功能模型。User Kit 使用 Frame 的三种阈值标准单元功能模型和 SRAM `_core.v`。两种测试都检查 CPU 通过模拟 Flash 取指、跨 Bank DMA、BKIN 关断和 GPIO 签名。边界测试另检查停钟时 BKIN 锁存、复位隔离和重启。Flash 模型预设 QE，未覆盖实物 Flash 的状态写入。当前分支不集成 PSRAM。
- `ecc.sh` 只评估用户宏，采用 DELAY 4、SS 1.08 V 125 °C、两块 SRAM 和一块 ROM 的慢角库。脚本只给主时钟周期，ECC 自动添加 IO 预算等默认约束，未按最终板级接口校准。发现时序或电气违例会返回非零。`gate.sh` 仅验证功能，不加载 SDF。共享 Frame、焊盘、布局布线、寄生和多角签核均不在此结果内。
