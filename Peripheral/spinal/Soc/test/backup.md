# 第十、十一阶段数字验收

当前有三个硬件配置。系统时钟以生成时指定的频率运行。所有数字结果均来自 RTL 或零延迟网表，未在实物电路上测量。

| 顶层 | RTC 参考 | 保持边界 | 前端接口 |
|---|---|---|---|
| `Soc`、`SocWithMaster`、`MacroTop` | 从槽钟产生平均 32768 Hz 使能 | 软件、WWDG、IWDG 系统复位 | 无，保留页返回 DECERR |
| `SocWithLsi` | 独立输入 40 kHz，与 IWDG 共享 | 主钟停止时 RTC 继续计数，系统复位保持 | 无 |
| `SocWithFrontends` | 与默认 `Soc` 相同 | 系统复位保持 | ADC 和触摸的采样接口、USB 包字节接口 |

## 第十阶段

| IP | 地址 | 接线与功能 |
|---|---|---|
| [RTC](../../Peripheral/Rtc/README.md) | `0x40014000` | 32 位计数和闹钟、20 位预分频、校准、秒和溢出事件。分组中断位 24 为 RTC IRQ，位 25 为闹钟 |
| [BKP](../../Peripheral/Bkp/README.md) | `0x40015000` | 10 个 16 位寄存器，分组位 26 为入侵中断。TAMPER 来自逻辑输入 56，映射到 Frame 的 `user_io[63]`。RTC 输出为 MUX 槽 98，原 0～97 不移动 |
| [PWR](../../Peripheral/Pwr/README.md) | `0x40016000` | DBP、备份复位、8 路唤醒和低功耗请求。分组位 27 为 PVD 中断，只有接入真实电压检测后才有实际用途 |

三者不受普通外设时钟门控。SYSINFO `+0x34` 位 0～2 均置位，`+0x38` 为参考频率。所列分组位共用 PLIC ID 28。响应中断时先清原设备，待 IRQ 释放再清 `0x40010004` 对应位，最后写 PLIC 完成。PWR 的唤醒原因单独 W1C。RTC 命令通过握手确认，外接 LSI 下需等 STAT.VALID 且 BUSY 清零。BKP 和 RTC 写入前先设置 PWR.DBP，操作完成后应重新上锁。

[CPU 固件](backup.S) 和[系统测试台](backup_tb.sv) 在真实 Darch XIP 上执行以下检查。

1. 冷启动时 DBP 关闭。打开后写满 10 个备份字，尝试以 DMA 绕过 RTC、BKP 和 PWR 的访问限制，三项均在发起外设访问前得到 CERR=3。
2. 写入 RTC 计数、闹钟、校准和分频值，触发软件复位。重启后检查 DBP 恢复锁定，十个备份字及 RTC 配置保留。另用 [WWDG 启动固件](../../../../mpc/test/boot.S) 和 [IWDG 故障固件](watchdog.S) 检查两种超时复位后的保持。
3. 将计数器预置为 `0xFFFFFFFE`、闹钟为零，使用 PRL=7 加速验证。主钟暂停 800 µs，外接 40 kHz 版产生四次计数脉冲，三档同源版均为零。另在 50/100 MHz 的 MacroTop 上从输入位 56 注入 TAMPER，并检查输出位 54 和 OE。复钟后检查回卷、秒、闹钟三种标志，PWR 唤醒原因、请求撤销、PLIC 28 领取与完成，以及 MUX 输出。该测试未将四个脉冲解释为四秒实际时间。
4. 启用 TAMPER，检查 RTC 输出释放、十个寄存器清零、入侵标志未清前拒绝重写，以及解除后恢复。最后用 `0xBACC0001` 请求备份域复位，确认 RTC、BKP 清空且系统复位原因保持。

同一份固件也在 100 MHz 修复后 [MacroTop 零延迟门级网表](../../../../mpc/reports/backup-gates.rpt) 运行通过。该测试只观察 SRAM 测试标志和宏的引脚，检查主钟暂停时闹钟输出保持低、复钟后逻辑位 54 报警、位 56 入侵信号触发清零、RTC 引脚释放和备份复位。RTL 与门级均在 1.3956 ms 结束，包含 800 µs 停钟时间。

MPC 没有独立备份供电，掉电与冷复位不保持数据。BKP 的入侵同步依赖运行中的系统时钟。PWR 连接 `cpuIdle=0`、`powerGood=1`、`pvdLow=0`，系统级不授权实际休眠或切断电源。独立 PWR 测试用输入激励验证授权、忙状态互锁、电压异常与唤醒竞争。没有实测电压、休眠功耗或晶振精度。

## 第十一阶段的外部接口验证版

使用 `Soc(withFrontends=true)`，独立生成 `SocWithFrontends`，不向官方 MPC 引脚注入虚构的模拟转换值。软件先读 SYSINFO `+0x34` 检查位 3～5，验证版返回 `0x3F`，MPC 返回 `0x07`。三路增量门控用 `RCC+0x40`～`+0x5C`，PRESENT 为 `0xFFFFF`。硬件适配器的所有输入和输出均以系统时钟为基准，必须遵守各 IP 的握手、时钟门控和复位约定。

| 控制器 | 基址 | RCC | 分组位 | 通路 |
|---|---|---:|---:|---|
| [ADC](../../Peripheral/Adc/README.md) | `0x40030000` | 17 | 28 | 10 通道、12 位数据、触发、规则和注入组、窗口告警、DMA 请求 52 |
| [TouchKey](../../Peripheral/Touch/README.md) | `0x40031000` | 18 | 29 | 10 通道基线、阈值、滞回、去抖、按下和释放事件 |
| [USB](../../Peripheral/Usb/README.md) | `0x40032000` | 19 | 30 | 单地址和端点上下文、主机及设备事务、64 字节、CRC、握手和重试识别 |

[CPU 固件](frontends.S) 通过 ATIM 更新和矩阵源 34 触发十个通道，DMA 52 逐字读取 DR 写入另一 SRAM Bank，CPU 校验每个值、注入转换和窗口告警。DMA 对反向访问、外设地址递增、8/16 位访问和误读注入数据寄存器均返回 CERR=3。CPU 随后仍可读出注入样本。两个通道同时申请 DMA52 时，第二路报 CERR=1，原通道保持使能。触摸模型完成 50 笔采样，先校准十个通道，再检查两次连续按下和释放。ADC 与触摸各有 8 位标签，返回时必须回送原标签。外部适配器在复位和标签回绕前必须排空旧应答。独立用例将过期响应插入下一次请求窗口，检查不能误提交。

[字节对端](frontends_tb.sv) 使用独立的 CRC 参考值验证 USB 主机 OUT、IN 以及设备端 EP0 GET_DESCRIPTOR。CPU 读取 8 字节 SETUP，返回 18 字节模拟设备描述符，完成零长状态阶段。示例标识仅限仿真。没有验证实际线速、PHY、枚举全流程、其他端点并发、SOF 调度或操作系统驱动。USB 接收、触摸自动扫描和 ADC 外部触发均需保持对应时钟开启。前端验证版不计入当前 MPC 资源和整机 ECC 指标。

另有三路并发故障测试。对端同时延迟 ADC 与触摸采样并对 USB IN 保持静默。CPU 请求关闭三路时钟，确认 RCC 的使能位均已清零，运行位仍全部有效。随后按 ADC、触摸的顺序复位，各自独立停钟。USB 一直运行到 16,384 拍超时，产生分组中断后停钟。测试台核对三路适配器复位引脚的顺序，CPU 检查其余两路配置、USB 超时原因、停钟访问自动唤醒和最后的重新开钟。三档结果见[前端回归记录](../../../../mpc/reports/frontend-functional.rpt)。

## 回归结果

| 配置 | 50 MHz | 80 MHz | 100 MHz |
|---|---:|---:|---:|
| 默认 SoC 固件周期 | 102,723 | 108,963 | 113,344 |
| 第二主机固件周期 | 32,912 | 35,667 | 37,607 |
| 并发 SRAM 突发对 | 1,219 | 1,321 | 1,393 |
| RTC/BKP/PWR CPU 专项 | 通过 | 通过 | 通过，另测外部 LSI |
| 前端验证版 CPU 专项 | 通过 | 通过 | 通过 |

[整机记录](../../../../mpc/reports/backup-rtl.rpt) 另有 100 MHz GPIO 写响应丢失与 WWDG 恢复测试。三档常规测试覆盖全部 31 个有效 PLIC ID，含分组软件触发，新增来源共用 ID 28。跨 Bank 256 B 仍需 637 拍。

| IP 独立切片 | 每档 RTL | 100 MHz 映射功能 | 面积 µm² | SS / FF 最小裕量 ns |
|---|---:|---:|---:|---:|
| MUX 40 × 99 | 28,177 | 28,177 | 69,942.96 | +6.1033 / +0.0188 |
| RTC 默认版 | 302 | 302 | 5,380.56 | +5.5819 / +0.0157 |
| RTC 外接 LSI | 5,058 | 未映射 | — | — |
| BKP | 794 | 794 | 4,250.52 | +4.9793 / +0.0158 |
| PWR | 639 | 639 | 1,660.68 | +6.6933 / +0.0158 |
| ADC | 402 | 402 | 5,494.32 | +6.517 / +0.013 |
| TouchKey | 498 | 498 | 12,790.44 | +3.4305 / +0.0560 |
| USB | 协议用例通过 | 同一套通过 | 28,670.76 | +4.888 / +0.008 |

各模块按自身测试脚本约束，使用理想时钟和零延迟门级模型。域外输入、跨域载荷、模拟时序和布局寄生未签核。USB 的独立快角最小裕量只有 8 ps。检查数包含总线握手，不代表功能覆盖率。

## 复现

先配置工具和 ICS55 SS/FF 库，准备 SRAM 和 ROM 工艺视图。下列脚本从仓库根目录顺序运行，避免同时改写生成目录。

```bash
set -e
for ip in Rtc Bkp Pwr Adc Touch Usb SysControl; do
  Peripheral/spinal/Peripheral/"$ip"/test/check.sh
done
mpc/prepare.sh
mpc/check.sh
Peripheral/spinal/Soc/test/check-atim.sh
Peripheral/spinal/Soc/test/watchdog.sh
Peripheral/spinal/Soc/test/expansion/check.sh
Peripheral/spinal/Soc/test/expansion/map.sh
Peripheral/spinal/Soc/test/backup.sh
Peripheral/spinal/Soc/test/frontends.sh
Peripheral/spinal/Soc/test/channels.sh
```

整机 ECC、启动和烧录脚本见 [MPC 验收说明](../../../../mpc/README.md)。
